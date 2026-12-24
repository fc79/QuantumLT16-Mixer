// The meters of a strip. Drawn with layers, outside SwiftUI: about twenty of
// them moving thirty times a second made SwiftUI use a quarter of a core.

import AppKit
import OutputModel
import SwiftUI
import UCNetCore

struct StripMeter: NSViewRepresentable {
    let model: MixerModel
    /// One input, or two linked; or one output, which is stereo.
    let channels: [Channel]

    func makeNSView(context: Context) -> MeterBars { MeterBars(model: model, channels: channels) }
    func updateNSView(_ view: MeterBars, context: Context) { view.channels = channels }
}

/// A closed group: one bar, the level of its loudest open channel.
struct GroupMeter: NSViewRepresentable {
    let model: MixerModel
    let channels: [Channel]
    /// For the name below the bar.
    @Binding var loudest: Channel?

    func makeNSView(context: Context) -> MeterBars {
        let view = MeterBars(model: model, channels: channels, isGroup: true)
        view.onLoudest = { loudest = $0 }
        return view
    }
    func updateNSView(_ view: MeterBars, context: Context) { view.channels = channels }
}

final class MeterBars: NSView {
    private struct Bar {
        let back = CALayer(), green = CALayer(), amber = CALayer(), red = CALayer(), held = CALayer()
        var all: [CALayer] { [back, green, amber, red, held] }
    }

    private let model: MixerModel
    private let isGroup: Bool
    var onLoudest: (Channel?) -> Void = { _ in }
    private var loudest: Channel?
    private var loudestSince: TimeInterval = 0
    private var bars: [Bar] = []
    private var shown: [Meter.Channel] = []

    var channels: [Channel] {
        didSet { if channels != oldValue { rebuild() } }
    }

    init(model: MixerModel, channels: [Channel], isGroup: Bool = false) {
        self.model = model
        self.isGroup = isGroup
        self.channels = channels
        super.init(frame: .zero)
        wantsLayer = true
        rebuild()
        model.onMeters(self) { [weak self] in
            self?.update()
            self?.nameLoudest()
        }
    }

    /// A name stays for a second at least, or two similar levels would make it flicker.
    private func nameLoudest() {
        guard isGroup else { return }
        let new = model.loudest(of: channels)?.channel, now = ProcessInfo.processInfo.systemUptime
        guard new != loudest, loudest == nil || now - loudestSince > 1 else { return }
        loudest = new
        loudestSince = now
        onLoudest(new)
    }

    required init?(coder: NSCoder) { nil }

    private var levels: [Meter.Channel] {
        guard model.isConnected else { return [] }
        if isGroup { return [model.loudest(of: channels)?.meter ?? Meter.Channel()] }
        return channels.flatMap { id in
            if case .line = id { return [model[id].meter.left] }
            return [model[id].meter.left, model[id].meter.right]
        }
    }

    private func rebuild() {
        bars.flatMap(\.all).forEach { $0.removeFromSuperlayer() }
        let count = isGroup ? 1 : channels.reduce(0) { sum, id in if case .line = id { sum + 1 } else { sum + 2 } }
        bars = (0..<count).map { _ in Bar() }
        bars.flatMap(\.all).forEach { layer?.addSublayer($0) }
        paint()
        update(always: true)
    }

    override func layout() {
        super.layout()
        update(always: true)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for bar in bars {
                bar.back.backgroundColor = NSColor(Color.edge).withAlphaComponent(0.3).cgColor
                bar.green.backgroundColor = NSColor(Color(light: 0x2EA34A, dark: 0x4FBF62)).cgColor
                bar.amber.backgroundColor = NSColor(Color(light: 0xE08A00, dark: 0xE8962A)).cgColor
                bar.red.backgroundColor = NSColor(Color(light: 0xD5302A, dark: 0xE5483F)).cgColor
                bar.held.backgroundColor = NSColor.labelColor.cgColor
            }
        }
    }

    private func update(always: Bool = false) {
        let levels = levels
        guard always || levels != shown else { return }
        shown = levels
        let count = CGFloat(max(1, bars.count)), width = (bounds.width - (count - 1) * 2) / count, height = bounds.height
        func y(_ decibels: Double) -> CGFloat { height * (max(Meter.floor, decibels) - Meter.floor) / -Meter.floor }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            let x = CGFloat(i) * (width + 2)
            bar.back.frame = CGRect(x: x, y: 0, width: width, height: height)
            let level = i < levels.count ? levels[i].level : Meter.floor, held = i < levels.count ? levels[i].held : Meter.floor
            // Fixed colors by height.
            for (layer, from, to) in [(bar.green, Meter.floor, -6), (bar.amber, -6, -0.5), (bar.red, -0.5, 0)] {
                layer.frame = CGRect(x: x, y: y(from), width: width, height: max(0, y(min(to, level)) - y(from)))
            }
            bar.held.isHidden = held <= Meter.floor
            bar.held.frame = CGRect(x: x, y: max(0, y(held) - 2), width: width, height: 2)
        }
        CATransaction.commit()
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .levelIndicator }
    override func accessibilityLabel() -> String? {
        isGroup ? String(localized: "Picco del canale più forte") : String(localized: "Picco \(model[channels[0]].spokenName)")
    }
    override func accessibilityValue() -> Any? {
        guard let peak = levels.map(\.held).max(), peak > Meter.floor else { return String(localized: "silenzio") }
        return "\(Format.decibels(peak)) dB"
    }
}
