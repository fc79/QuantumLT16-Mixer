// The whole mixer, as confirmed by the card, and what can be done with it.
// Nothing is written unless one of the commands is called.
//
// Channels linked in stereo: a Quantum HD 8 copies to both what is written to
// one. Not checked on an LT 16, so commands go to both (the second changes
// nothing if the first was copied). The pair is drawn from the left channel.

import DaemonLink
import Foundation
import Observation
import UCNetCore

@MainActor
@Observable
public final class MixerChannel: Identifiable {
    public let id: Channel
    /// Confirmed values.
    fileprivate(set) var numbers: [Field: Double] = [:]
    fileprivate var texts: [Field: String] = [:]
    /// Where faders and sliders are being moved, until the card confirms.
    fileprivate var targets: [Field: Float] = [:]
    /// The name printed on the card, "In 1".
    public fileprivate(set) var label = ""
    /// The same with the spaces of the card, "In  1": what goes back to it.
    fileprivate var printed = ""
    /// Not available at the current sample rate.
    public fileprivate(set) var isDisabled = false
    /// Not observed, as it moves all the time: see `MixerModel.onMeters`.
    @ObservationIgnored public fileprivate(set) var meter = Meter()
    public fileprivate(set) var hasClipped = false
    /// Of an output that clipped: how many dB to lower it, at most. Computed, as
    /// the card does not tell; nil if the sum of the channels does not explain it.
    public fileprivate(set) var excess: Double?
    /// The last sum close to the maximum: the card may say later that it clipped.
    @ObservationIgnored fileprivate var lastSum: (decibels: Double, at: TimeInterval)?

    fileprivate init(_ id: Channel) { self.id = id }

    public var name: String {
        let name = texts[.name] ?? ""
        return name.isEmpty ? label : name.singleSpaced
    }
    public var icon: String { texts[.icon] ?? "" }
    /// 0xAABBGGRR; nil when none is chosen.
    public var color: UInt32? {
        guard let value = numbers[.color], let color = UInt32(exactly: value), color >> 24 != 0 else { return nil }
        return color
    }

    public func isOn(_ field: Field) -> Bool { (numbers[field] ?? 0) >= 0.5 }
    /// Confirmed, 0...1.
    public func value(_ field: Field) -> Float { Float(numbers[field] ?? 0) }
    /// Where to draw it, 0...1.
    public func position(_ field: Field) -> Float { targets[field] ?? value(field) }
    public func decibels(_ field: Field) -> Double { FaderScale.decibels(at: value(field)) }

    fileprivate func raiseExcess(to decibels: Double) {
        // Less would be written as 0.
        if decibels >= 0.05, decibels > excess ?? 0 { excess = decibels }
    }

    fileprivate func forget() {
        numbers = [:]
        texts = [:]
        targets = [:]
        label = ""
        isDisabled = false
    }
}

/// One strip of the mixer: an input, or two linked in stereo.
public struct InputStrip: Identifiable, Equatable, Sendable {
    /// 1...26, odd when linked.
    public let number: Int
    public let isLinked: Bool
    public var id: Int { number }
    public var channel: Channel { .line(number) }
    public var partner: Channel? { isLinked ? .line(number + 1) : nil }

    public init(number: Int, isLinked: Bool) {
        self.number = number
        self.isLinked = isLinked
    }
}

@MainActor
@Observable
public final class MixerModel {
    public private(set) var status = LinkStatus.searching
    private(set) var isCardPresent = false
    public private(set) var isMixerOn = false
    /// The control whose last change the card did not confirm.
    public private(set) var failure: Control?
    /// What the input faders set: the main mix, or the sends to an output.
    public var faderMix = Channel.main
    public private(set) var copiedMix: (from: Channel, levels: [Int: Float])?
    /// The levels before the last paste.
    private var beforePaste: [Control: Float]?
    @ObservationIgnored public var meterStyle = Meter.Style()

    private let channels: [Channel: MixerChannel]

    @ObservationIgnored private var link: DaemonLink!
    @ObservationIgnored private var lastTry: (control: Control, value: DaemonLink.Value)?
    @ObservationIgnored private var dragging: Set<Control> = []
    @ObservationIgnored private var ramps: [Control: Task<Void, Never>] = [:]
    @ObservationIgnored private var linking: [Channel: Task<Void, Never>] = [:]
    /// The pans of two channels before they were linked here, by the left one.
    @ObservationIgnored private var pansBefore: [Channel: (left: Float, right: Float)] = [:]
    /// Pairs being split here, until the card confirms.
    @ObservationIgnored private var splitting: Set<Channel> = []
    @ObservationIgnored private var senders: [Control: Task<Void, Never>] = [:]
    @ObservationIgnored private var meterViews: [MeterView] = []
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored var changed: (_ path: String?) -> Void = { _ in }

    static let frame = 1.0 / 30
    static let rampSeconds = 1.0
    /// How far a confirmed value can be from the one sent.
    private static let tolerance = 0.006

    init(settings: LinkSettings, found: @escaping @Sendable (Endpoint) -> Void) {
        channels = Dictionary(uniqueKeysWithValues: Channel.all.map { ($0, MixerChannel($0)) })
        link = DaemonLink(settings: settings) { [weak self] event in
            if case .found(let endpoint) = event { found(endpoint) }
            // The main queue keeps the order of the events.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(event) } }
        }
    }

    func start() { link.start() }
    func stop() { stopMoving(); link.stop() }
    public func reconnect() { link.retry() }

    // MARK: State

    public var isConnected: Bool { status == .connected }
    /// With the mixer off the card keeps the values but applies none of them.
    public var canControl: Bool { isConnected && isMixerOn }

    public subscript(_ channel: Channel) -> MixerChannel { channels[channel]! }

    public var inputStrips: [InputStrip] {
        var strips: [InputStrip] = []
        for left in stride(from: 1, to: Channel.lineCount, by: 2) {
            if self[.line(left)].isOn(.link) {
                strips.append(InputStrip(number: left, isLinked: true))
            } else {
                strips += [InputStrip(number: left, isLinked: false), InputStrip(number: left + 1, isLinked: false)]
            }
        }
        return strips
    }

    /// The strips in solo: in the main mix all the others are silent.
    public var soloStrips: [InputStrip] { inputStrips.filter { self[$0.channel].isOn(.solo) } }

    /// Not muted, and sent somewhere: to the speakers or, an input, to an output.
    public func isOpen(_ channel: Channel) -> Bool {
        let state = self[channel]
        if state.isOn(.mute) || state.isDisabled { return false }
        guard case .line = channel else { return state.value(.volume) > 0 }
        return ([.volume] + Field.sends).contains { state.value($0) > 0 }
    }

    /// The open channel with the highest peak, nil if all are silent.
    public func loudest(of ids: [Channel]) -> (channel: Channel, meter: Meter.Channel)? {
        guard isConnected else { return nil }
        var best: (channel: Channel, meter: Meter.Channel)?
        for id in ids where isOpen(id) {
            var meter = self[id].meter.left
            // An input has one level only.
            if case .line = id {} else if self[id].meter.right.held > meter.held { meter = self[id].meter.right }
            if meter.held > max(Meter.floor, best?.meter.held ?? Meter.floor) { best = (id, meter) }
        }
        return best
    }

    /// The parameter of an input that sets its level in a mix.
    public static func levelField(in mix: Channel) -> Field {
        if case .output(let n) = mix { return Field.sends[n - 1] }
        return .volume
    }

    /// The parameter moved by the input faders.
    public var faderField: Field { Self.levelField(in: faderMix) }

    private func handle(_ event: LinkEvent) {
        switch event {
        case .status(let new):
            status = new
            if isCardPresent != (new != .cardNotConnected) { isCardPresent.toggle() }
            if new != .connected {
                stopMoving()
                channels.values.forEach { $0.forget() }
                isMixerOn = false
                failure = nil
                beforePaste = nil
            }
            changed(nil)
        case .state(let numbers, let texts):
            for (path, value) in numbers { store(value, at: path) }
            for (path, text) in texts { store(text, at: path) }
            pansBefore = pansBefore.filter { self[$0.key].isOn(.link) }
        case .change(let path, let value):
            store(value, at: path)
            if let control = Control(rawValue: path) {
                settle(control, value)
                if control == failure { failure = nil }
                if control == .mixer, value < 0.5 { stopMoving() }
                if control.field == .link, value < 0.5, let channel = control.channel { restorePans(channel) }
            }
            changed(path)
        case .text(let path, let text):
            store(text, at: path)
            if path == failure?.rawValue { failure = nil }
        case .notConfirmed(let control):
            stop(control)
            if control.field == .link, let channel = control.channel { splitting.remove(channel) }
            if isConnected { failure = control }
        case .found:
            break
        }
    }

    private static let byPath = Dictionary(uniqueKeysWithValues: Channel.all.map { ($0.path, $0) })

    private static func split(_ path: String) -> (channel: Channel, key: String)? {
        guard let slash = path.lastIndex(of: "/"), let channel = byPath[String(path[..<slash])] else { return nil }
        return (channel, String(path[path.index(after: slash)...]))
    }

    private func store(_ value: Double, at path: String) {
        if path == Control.mixer.rawValue { isMixerOn = value >= 0.5 }
        guard let (id, key) = Self.split(path) else { return }
        let channel = self[id]
        if let field = Field(rawValue: key) {
            if channel.numbers[field] != value { channel.numbers[field] = value }
        } else if key == "disabled" {
            channel.isDisabled = value >= 0.5
        } else if key == "clip", value >= 0.5 {
            channel.meter.markClip()
            channel.hasClipped = true
            if let sum = channel.lastSum, ProcessInfo.processInfo.systemUptime - sum.at < 0.5 { channel.raiseExcess(to: sum.decibels) }
        }
    }

    private func store(_ text: String, at path: String) {
        guard let (id, key) = Self.split(path) else { return }
        if let field = Field(rawValue: key) { self[id].texts[field] = text }
        if key == "chnum" {
            self[id].label = text.singleSpaced
            self[id].printed = text
        }
    }

    // MARK: Commands

    public func toggle(_ channel: Channel, _ field: Field) {
        guard canControl, let control = Control(channel, field) else { return }
        send(control, .number(self[channel].isOn(field) ? 0 : 1))
    }

    func setMixer(on: Bool) {
        guard isConnected else { return }
        send(.mixer, .number(on ? 1 : 0))
    }

    /// An empty name goes back to the one printed on the card. Linked channels
    /// share the name, or Universal Control would show it on one only.
    public func rename(_ channel: Channel, to name: String) {
        guard isConnected else { return }
        var clean = name.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces)
        while clean.utf8.count > Outgoing.longestText { clean.removeLast() }
        if clean == self[channel].label { clean = "" }
        var ids = [channel]
        if case .line(let n) = channel, self[channel].isOn(.link) { ids.append(.line(n % 2 == 1 ? n + 1 : n - 1)) }
        for id in ids {
            let text = clean.isEmpty ? self[id].printed : clean
            if text.singleSpaced != self[id].name, let control = Control(id, .name) { send(control, .text(text)) }
        }
    }

    public func setIcon(_ channel: Channel, to icon: String) {
        guard isConnected, icon != self[channel].icon, let control = Control(channel, .icon) else { return }
        send(control, .text(icon))
    }

    /// 0xAABBGGRR; nil for none.
    public func setColor(_ channel: Channel, to color: UInt32?) {
        guard isConnected, color != self[channel].color, let control = Control(channel, .color) else { return }
        send(control, .color(color ?? 0))
    }

    /// Links or splits an input and its neighbour. The right channel first takes
    /// the levels of the left one: what is drawn is then true for both.
    public func toggleLink(_ number: Int) {
        let left = Channel.line((number - 1) / 2 * 2 + 1), right = Channel.line((number - 1) / 2 * 2 + 2)
        guard canControl, let control = Control(left, .link) else { return }
        linking[left]?.cancel()
        linking[left] = nil
        if self[left].isOn(.link) {
            splitting.insert(left)
            return send(control, .number(0))
        }
        pansBefore[left] = (self[left].value(.pan), self[right].value(.pan))
        let levels = [.volume] + Field.sends
        let rises = levels.contains { self[left].value($0) > self[right].value($0) }
        for field in levels { set(right, field, to: self[left].value(field)) }
        guard rises else { return send(control, .number(1)) }
        // Like any level going up, the right one takes a second: link after it.
        linking[left] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.rampSeconds + 0.2))
            guard !Task.isCancelled, let self, self.canControl else { return }
            self.linking[left] = nil
            // Moved in the meantime: linking now would make one of them jump.
            guard levels.allSatisfy({ abs(self[left].value($0) - self[right].value($0)) < 0.01 }) else { return }
            self.send(control, .number(1))
        }
    }

    /// A pair leaves one channel at the far left and one at the far right: back
    /// to where they were, or to the center if not known. Only once split, as
    /// the card sets the pans of a pair by itself; and only if split here.
    private func restorePans(_ left: Channel) {
        guard case .line(let n) = left, n % 2 == 1 else { return }
        let pans = pansBefore.removeValue(forKey: left) ?? (0.5, 0.5)
        guard splitting.remove(left) != nil else { return }
        if let pan = Control(left, .pan) { link.set(pan, to: .number(pans.left)) }
        if let pan = Control(.line(n + 1), .pan) { link.set(pan, to: .number(pans.right)) }
    }

    public func clearSolo() {
        guard canControl else { return }
        for strip in soloStrips { toggle(strip.channel, .solo) }
    }

    public func retryLast() {
        guard let lastTry, isConnected else { return }
        send(lastTry.control, lastTry.value)
    }

    func send(_ control: Control, _ value: DaemonLink.Value) {
        failure = nil
        beforePaste = nil
        lastTry = (control, value)
        link.set(control, to: value)
        guard let field = control.field, case .line(let n)? = control.channel, self[.line(n)].isOn(.link) else { return }
        let left = (n - 1) / 2 * 2 + 1
        // The link is one for both; names and positions are of each channel.
        if ![.link, .name, .pan].contains(field), let other = Control(.line(n == left ? left + 1 : left), field) {
            link.set(other, to: value)
        }
        // The width is also in the positions, as Universal Control writes it.
        if field == .width, case .number(let width) = value {
            if let pan = Control(.line(left), .pan) { link.set(pan, to: 0.5 - width / 2) }
            if let pan = Control(.line(left + 1), .pan) { link.set(pan, to: 0.5 + width / 2) }
        }
    }

    // MARK: Copying a mix

    /// The levels of all the inputs in a mix.
    public func copyMix(_ mix: Channel) {
        guard isConnected else { return }
        let field = Self.levelField(in: mix)
        copiedMix = (mix, Dictionary(uniqueKeysWithValues: (1...Channel.lineCount).map { ($0, self[.line($0)].value(field)) }))
    }

    public func pasteMix(into mix: Channel) {
        guard canControl, let copiedMix else { return }
        let field = Self.levelField(in: mix)
        var before: [Control: Float] = [:]
        for strip in inputStrips {
            guard let control = Control(strip.channel, field), let level = copiedMix.levels[strip.number] else { continue }
            let current = self[strip.channel].value(field)
            guard abs(current - level) > 0.0005 else { continue }
            before[control] = current
            glide(control, to: level, every: 0.1)
        }
        beforePaste = before.isEmpty ? nil : before
    }

    public var canUndoPaste: Bool { canControl && beforePaste != nil }

    public func undoPaste() {
        guard canControl, let levels = beforePaste else { return }
        for (control, level) in levels { glide(control, to: level, every: 0.1) }
        beforePaste = nil
    }

    // MARK: Faders and sliders

    /// While dragging: at most one message every 1/30 s for each control,
    /// always the latest.
    public func drag(_ channel: Channel, _ field: Field, to position: Float) {
        guard canControl, let control = Control(channel, field), position.isFinite else { return }
        ramps.removeValue(forKey: control)?.cancel()
        dragging.insert(control)
        // A small catch at the standard value.
        let position = min(1, max(0, position))
        let standard: Float = field == .pan ? 0.5 : FaderScale.unity
        let catches = field != .width && abs(position - standard) < 0.012
        let target = catches ? standard : position
        self[channel].targets[field] = target
        guard senders[control] == nil else { return }
        send(control, .number(target))
        senders[control] = Task { [weak self] in
            var sent = target
            while true {
                try? await Task.sleep(for: .seconds(Self.frame))
                guard !Task.isCancelled, let self else { return }
                guard let next = self[channel].targets[field], next != sent else { break }
                self.send(control, .number(next))
                sent = next
            }
            self?.senders[control] = nil
        }
    }

    public func endDrag(_ channel: Channel, _ field: Field) {
        guard let control = Control(channel, field) else { return }
        dragging.remove(control)
        settle(control, Double(self[channel].value(field)))
    }

    /// Steps of the keyboard and of VoiceOver: dB for levels, percent otherwise.
    public func nudge(_ channel: Channel, _ field: Field, by step: Double) {
        guard canControl else { return }
        let position = self[channel].position(field)
        if field.isLevel {
            // The curve reaches silence just below -59 dB: in and out of it in one step.
            let halves = ((max(-59.5, FaderScale.decibels(at: position)) + step) * 2).rounded() / 2
            drag(channel, field, to: halves < -59 ? 0 : FaderScale.position(of: halves))
        } else {
            drag(channel, field, to: Float(((Double(position) * 100 + step).rounded()) / 100))
        }
        endDrag(channel, field)
    }

    /// The standard value: 0 dB for faders, off for sends, center, full width.
    public static func standard(_ field: Field) -> Float {
        switch field {
        case .volume: FaderScale.unity
        case .pan: 0.5
        case .width: 1
        default: 0
        }
    }

    public func reset(_ channel: Channel, _ field: Field) { set(channel, field, to: Self.standard(field)) }

    /// Goes to a value, 0...1. A level going up takes a second: no sudden jump
    /// in the speakers.
    public func set(_ channel: Channel, _ field: Field, to value: Float) {
        guard canControl, value.isFinite, let control = Control(channel, field),
              abs(self[channel].position(field) - value) > 0.0005 else { return }
        glide(control, to: min(1, max(0, value)), every: Self.frame)
    }

    private func glide(_ control: Control, to end: Float, every pace: TimeInterval) {
        guard let id = control.channel, let field = control.field else { return }
        stop(control)
        let channel = self[id]
        let start = channel.value(field)
        channel.targets[field] = end
        guard field.isLevel, start < end else { return send(control, .number(end)) }
        let from = FaderScale.decibels(at: start), to = FaderScale.decibels(at: end)
        // From silence, the part below -60 dB would only be a wait.
        let floor = max(from, min(-60, to))
        ramps[control] = Task { [weak self] in
            let begin = ContinuousClock.now
            while true {
                guard let self, !Task.isCancelled else { return }
                let part = (ContinuousClock.now - begin) / .seconds(Self.rampSeconds)
                let next = part < 1 ? FaderScale.position(of: floor + (to - floor) * part) : end
                channel.targets[field] = next
                if part >= 1 { self.ramps[control] = nil }
                let undo = self.beforePaste  // a glide is not a new command
                self.send(control, .number(next))
                self.beforePaste = undo
                if part >= 1 { return }
                try? await Task.sleep(for: .seconds(pace))
            }
        }
    }

    /// Stops a glide where it is.
    public func hold(_ channel: Channel, _ field: Field) {
        guard let control = Control(channel, field), ramps[control] != nil else { return }
        stop(control)
    }

    /// The control has arrived: from now on it follows the card.
    private func settle(_ control: Control, _ value: Double) {
        guard let id = control.channel, let field = control.field, !dragging.contains(control), ramps[control] == nil,
              let target = self[id].targets[field], abs(Double(target) - value) < Self.tolerance else { return }
        self[id].targets[field] = nil
    }

    private func stop(_ control: Control) {
        ramps.removeValue(forKey: control)?.cancel()
        senders.removeValue(forKey: control)?.cancel()
        dragging.remove(control)
        if let id = control.channel, let field = control.field, self[id].targets[field] != nil { self[id].targets[field] = nil }
    }

    private func stopMoving() {
        splitting = []
        linking.values.forEach { $0.cancel() }
        linking = [:]
        for control in Control.all { stop(control) }
    }

    // MARK: Meters

    /// The meters run only while somebody can see them.
    public func setVisible(_ visible: Bool) {
        link.setMetersEnabled(visible)
        guard visible != (meterTimer != nil) else { return }
        meterTimer?.invalidate()
        meterTimer = nil
        guard visible else { return }
        let timer = Timer(timeInterval: Self.frame, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMeters() }
        }
        RunLoop.main.add(timer, forMode: .common)  // also while dragging
        meterTimer = timer
    }

    private func updateMeters() {
        let peaks = link.takePeaks()
        let now = ProcessInfo.processInfo.systemUptime
        for channel in channels.values {
            let new: StereoPeaks? = switch channel.id {
            case .line(let n): peaks.map { StereoPeaks(left: $0.line(n), right: 0) }
            case .output(let n): peaks?.output(n)
            case .main: peaks?.main
            }
            channel.meter.update(new, at: now, style: meterStyle)
            if let peaks, let new { sumChannels(into: channel, peaks, reaching: max(new.left, new.right), at: now) }
            if channel.meter.hasClipped != channel.hasClipped { channel.hasClipped = channel.meter.hasClipped }
        }
        meterViews.removeAll { $0.owner == nil }
        meterViews.forEach { $0.update() }
    }

    private func sumChannels(into output: MixerChannel, _ peaks: Peaks, reaching peak: Float, at now: TimeInterval) {
        if case .line = output.id { return }
        guard peak > 0.9 else { return }
        let sum = loudestSum(in: output.id, peaks)
        output.lastSum = (sum, now)
        if 20 * log10(Double(peak)) >= Meter.full { output.raiseExcess(to: sum) }
    }

    /// The level an output would reach, in dB, if the peaks of all its channels
    /// fell together: the worst case. Exact with one channel only.
    /// Pan of constant power, -3 dB in the center, as measured on an HD 8; on
    /// the LT 16 checked at the far left and right.
    func loudestSum(in mix: Channel, _ peaks: Peaks) -> Double {
        let field = Self.levelField(in: mix), output = self[mix]
        let hasSolo = mix == .main && (1...Channel.lineCount).contains { self[.line($0)].isOn(.solo) }
        var left = 0.0, right = 0.0
        for n in 1...Channel.lineCount {
            let channel = self[.line(n)]
            guard channel.value(field) > 0, !channel.isOn(.mute), !channel.isDisabled, !hasSolo || channel.isOn(.solo) else { continue }
            let level = Double(peaks.line(n)) * pow(10, channel.decibels(field) / 20)
            let angle = Double(channel.value(.pan)) * .pi / 2
            left += level * cos(angle)
            right += level * sin(angle)
        }
        guard max(left, right) > 0, output.value(.volume) > 0, !output.isOn(.mute) else { return FaderScale.minDecibels }
        return 20 * log10(max(left, right)) + output.decibels(.volume)
    }

    private struct MeterView {
        weak var owner: AnyObject?
        let update: () -> Void
    }

    /// Calls back at each new reading of the meters, as long as `owner` lives.
    public func onMeters(_ owner: AnyObject, _ update: @escaping () -> Void) {
        meterViews.append(MeterView(owner: owner, update: update))
    }

    public func clearClip(_ channel: Channel) {
        self[channel].meter.clearClip()
        self[channel].hasClipped = false
        self[channel].excess = nil
    }
}

private extension String {
    /// The card pads its names: "In  1".
    var singleSpaced: String { split(separator: " ").joined(separator: " ") }
}
