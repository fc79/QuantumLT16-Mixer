// The state of the main output, as confirmed by the card, and what the panel
// can do with it. Nothing is written unless one of the commands is called.

import DaemonLink
import Foundation
import Observation
import UCNetCore

@MainActor
@Observable
public final class OutputModel {
    public enum Look: Sendable { case stereo, mono, muted, notConnected }

    /// A change of the mixer that would surprise the ears: ask first.
    public enum Question: Equatable, Sendable {
        case turnOnWithOpenInputs(Int)
        case turnOffWhileMuted
        case turnOffWithFaderDown
    }

    public private(set) var status = LinkStatus.searching
    private var values: [String: Double] = [:]
    /// The control whose last change the card did not confirm.
    public private(set) var failure: Control?
    public private(set) var question: Question?
    public private(set) var meter = Meter()
    /// Where the fader is being moved, until the card confirms.
    private var target: Float?

    @ObservationIgnored private var link: DaemonLink!
    @ObservationIgnored private var lastTry: (control: Control, value: Float)?
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var ramp: Task<Void, Never>?
    @ObservationIgnored private var sender: Task<Void, Never>?
    @ObservationIgnored private var meterTimer: Timer?

    static let frame = 1.0 / 30
    static let rampSeconds = 1.0

    public init(settings: LinkSettings = LinkSettings(), found: @escaping @Sendable (Endpoint) -> Void = { _ in }) {
        link = DaemonLink(settings: settings) { [weak self] event in
            if case .found(let endpoint) = event { found(endpoint) }
            // The main queue keeps the order of the events.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(event) } }
        }
    }

    public func start() { link.start() }
    public func stop() { stopMoving(); link.stop() }
    public func reconnect() { link.retry() }

    // MARK: State

    public var isConnected: Bool { status == .connected }
    /// What is heard: with the mixer off the card keeps mute, mono and fader
    /// but applies none of them.
    public var isMuted: Bool { isMixerOn && isOn(.mute) }
    public var isMono: Bool { isMixerOn && isOn(.mono) }
    public var isMixerOn: Bool { isOn(.mixer) }
    public var canControlOutput: Bool { isConnected && isMixerOn }
    /// Confirmed, in dB.
    public var decibels: Double { FaderScale.decibels(at: volume) }
    public var isAtUnity: Bool { abs(decibels) < 0.05 }
    /// Where to draw the fader, 0...1.
    public var faderPosition: Float { target ?? volume }

    /// Inputs heard directly in the speakers when the mixer is on.
    public var openInputs: Int {
        (1...16).count { values["line/ch\($0)/mute"] == 0 && (values["line/ch\($0)/volume"] ?? 0) > 0 }
    }

    public var look: Look {
        if !isConnected { return .notConnected }
        if isMuted { return .muted }
        return isMono ? .mono : .stereo
    }

    private var volume: Float { Float(values[Control.volume.rawValue] ?? 0) }
    private func isOn(_ control: Control) -> Bool { isConnected && (values[control.rawValue] ?? 0) >= 0.5 }

    private func handle(_ event: LinkEvent) {
        switch event {
        case .status(let new):
            status = new
            if new != .connected {
                values = [:]
                question = nil
                failure = nil
                stopMoving()
            }
        case .state(let new):
            values = new
        case .change(let path, let value):
            values[path] = value
            if path == Control.volume.rawValue, !isDragging, ramp == nil, let sent = target, abs(Double(sent) - value) < 0.001 {
                target = nil
            }
            if path == failure?.rawValue { failure = nil }
            if path == Control.mixer.rawValue { question = nil; if value < 0.5 { stopMoving() } }
        case .notConfirmed(let control):
            if control == .volume { stopMoving() }
            if isConnected { failure = control }
        case .found:
            break
        }
    }

    // MARK: Commands

    public func toggleMute() { if canControlOutput { send(.mute, isMuted ? 0 : 1) } }
    public func toggleMono() { if canControlOutput { send(.mono, isMono ? 0 : 1) } }

    /// Turns the mixer on or off, or sets `question` first.
    public func toggleMixer() {
        guard isConnected else { return }
        if isMixerOn {
            if isMuted { question = .turnOffWhileMuted; return }
            if decibels < -0.05 { question = .turnOffWithFaderDown; return }
        } else if openInputs > 0 {
            question = .turnOnWithOpenInputs(openInputs)
            return
        }
        send(.mixer, isMixerOn ? 0 : 1)
    }

    public func answer(_ yes: Bool) {
        guard let asked = question else { return }
        question = nil
        guard yes, isConnected else { return }
        if case .turnOnWithOpenInputs = asked { send(.mixer, 1) } else { send(.mixer, 0) }
    }

    public func retryLast() {
        guard let lastTry, isConnected else { return }
        send(lastTry.control, lastTry.value)
    }

    private func send(_ control: Control, _ value: Float) {
        failure = nil
        lastTry = (control, value)
        link.set(control, to: value)
    }

    // MARK: Fader

    /// While dragging: at most one message every 1/30 s, always the latest.
    public func dragFader(to position: Float) {
        guard canControlOutput else { return }
        ramp?.cancel()
        ramp = nil
        isDragging = true
        // A small catch at 0 dB.
        let position = min(1, max(0, position))
        target = abs(position - FaderScale.unity) < 0.012 ? FaderScale.unity : position
        guard sender == nil else { return }
        let first = target ?? position
        send(.volume, first)
        sender = Task { [weak self] in
            var sent = first
            while true {
                try? await Task.sleep(for: .seconds(Self.frame))
                guard !Task.isCancelled, let self else { return }
                guard let next = self.target, next != sent else { break }
                self.send(.volume, next)
                sent = next
            }
            self?.sender = nil
        }
    }

    public func endDrag() {
        isDragging = false
        if let target, abs(target - volume) < 0.001 { self.target = nil }
    }

    /// Steps of the keyboard and of VoiceOver.
    public func nudgeFader(by step: Double) {
        guard canControlOutput else { return }
        let halves = ((FaderScale.decibels(at: faderPosition) + step) * 2).rounded() / 2
        dragFader(to: FaderScale.position(of: halves))
        endDrag()
    }

    /// Back to 0 dB. Upwards it takes a second: no sudden jump in the speakers.
    public func returnToUnity() {
        guard canControlOutput, !isAtUnity else { return }
        stopMoving()
        let start = decibels
        guard start < 0 else { return send(.volume, FaderScale.unity) }
        ramp = Task { [weak self] in
            let begin = ContinuousClock.now
            while true {
                guard let self, !Task.isCancelled else { return }
                let part = (ContinuousClock.now - begin) / .seconds(Self.rampSeconds)
                let next = part < 1 ? FaderScale.position(of: start * (1 - part)) : FaderScale.unity
                self.target = next
                if part >= 1 { self.ramp = nil }
                self.send(.volume, next)
                if part >= 1 { return }
                try? await Task.sleep(for: .seconds(Self.frame))
            }
        }
    }

    /// Stops the return to 0 dB where it is.
    public func holdFader() {
        guard ramp != nil else { return }
        stopMoving()
    }

    private func stopMoving() {
        ramp?.cancel()
        ramp = nil
        sender?.cancel()
        sender = nil
        isDragging = false
        target = nil
    }

    // MARK: Meter

    /// The meter runs only while somebody can see it.
    public func setPanelVisible(_ visible: Bool) {
        link.setMetersEnabled(visible)
        meterTimer?.invalidate()
        meterTimer = nil
        guard visible else { return question = nil }
        let timer = Timer(timeInterval: Self.frame, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.meter.update(self.link.takePeaks(), at: ProcessInfo.processInfo.systemUptime)
            }
        }
        RunLoop.main.add(timer, forMode: .common)  // also while dragging
        meterTimer = timer
    }

    public func clearClip() { meter.clearClip() }
}
