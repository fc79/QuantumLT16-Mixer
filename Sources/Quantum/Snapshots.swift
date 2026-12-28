// Debug only: `Quantum --snapshots <folder>` draws the mixer in its main states
// against the fake daemon, without showing windows or touching the card.

#if DEBUG
import AppKit
import DaemonLink
import FakeDaemon
import OutputModel
import SwiftUI
import UCNetCore

/// Switches are drawn in color only in the key window.
private final class ActiveWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc(hasKeyAppearance) var hasKeyAppearance: Bool { true }
    @objc(_hasKeyAppearance) var hasKeyAppearancePrivate: Bool { true }
}

@MainActor
enum Snapshots {
    /// `only:<text>`: only the pictures with this in their name.
    private static let filter = CommandLine.arguments.last.flatMap { $0.hasPrefix("only:") ? String($0.dropFirst(5)) : nil }

    static func write(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let mute = Control.mute.rawValue, mixer = Control.mixer.rawValue
        icons(folder)
        let changes: (FakeDaemon) -> Void = {
            $0.change("line/ch2/mute", to: 1)
            $0.change("line/ch3/pan", to: 0.3)
            $0.change("line/ch1/aux1", to: 0.6)
            $0.change("line/ch4/volume", to: 0.45)
        }
        let name: (OutputModel) -> Void = {
            $0.mixer.rename(.line(1), to: "Chitarra di Marta")
            $0.mixer.setColor(.main, to: 0xFF2A2AFF)
            $0.mixer.setIcon(.output(1), to: "other/headphones")
        }
        let (inputs, usb, outputs) = (MixerSetting.inputsOpen, MixerSetting.usbOpen, MixerSetting.outputsOpen)
        let solo: (FakeDaemon) -> Void = { changes($0); $0.change("line/ch3/solo", to: 1); $0.change("line/ch1/clip", to: 1)
            $0.change("line/ch3/volume", to: 1); $0.change("main/ch1/volume", to: 1); $0.change("aux/ch4/volume", to: 1); $0.change("line/ch17/aux4", to: 1) }
        shot("mixer", folder, prepare: changes, act: name)
        shot("mixer-all", folder, settings: [usb: true, outputs: true], prepare: solo, act: name)
        shot("mixer-dark-sends", folder, dark: true, settings: [outputs: true, MixerSetting.showSends: true],
             prepare: changes, act: { name($0); $0.mixer.faderMix = .output(1) })
        shot("mixer-usb", folder, settings: [inputs: false, usb: true], prepare: solo, act: name)
        shot("mixer-closed", folder, dark: true, settings: [inputs: false], prepare: changes, act: name)
        let none: [String: Any] = [inputs: false, MixerSetting.showSends: true]
        shot("narrow", folder, settings: none, prepare: changes, act: name)
        shot("narrow-solo", folder, dark: true, settings: none, prepare: solo, act: name)
        shot("narrow-outputs", folder, settings: [inputs: false, outputs: true], prepare: solo, act: name)
        shot("narrow-off", folder, settings: none, prepare: { $0.change(mixer, to: 0) }, act: name)
        shot("narrow-no-card", folder, hasCard: false, settings: none)
        shot("narrow-not-confirmed", folder, settings: none, prepare: { $0.setConfirms(false) }, act: { $0.mixer.toggle(.main, .mono) })
        shot("narrow-question", folder, settings: none, prepare: { $0.change(mute, to: 1) }, act: { $0.toggleMixer() })
        shot("readme", folder, prepare: {
            for (path, value) in ["line/ch1/pan": 0.35, "line/ch2/pan": 0.65, "line/ch3/volume": 0.62, "line/ch4/volume": 0.55,
                                  "line/ch5/mute": 1, "line/ch6/volume": 0.45, "line/ch9/volume": 0.66] { $0.change(path, to: value) }
        }, act: { model in
            let names = ["Guitar", "Bass", "Vocals", "Synth", "Talk"], colors: [UInt32] = [0xFF4FA3F5, 0xFF5BC27A, 0xFFE09A4F, 0xFFD07AC0, 0xFF9A9A9A]
            for (i, name) in names.enumerated() {
                model.mixer.rename(.line(i + 1), to: name)
                model.mixer.setColor(.line(i + 1), to: colors[i])
            }
            model.mixer.rename(.line(9), to: "Drums")
        })
        shot("mixer-off", folder, dark: true, prepare: { $0.change(mixer, to: 0) }, act: name)
        shot("mixer-question", folder, settings: [inputs: false], prepare: { $0.change(mute, to: 1) }, act: { $0.toggleMixer() })
        shot("mixer-no-card", folder, hasCard: false)
        shot("mixer-not-confirmed", folder, prepare: { $0.setConfirms(false) }, act: { $0.mixer.toggle(.main, .mono) })
        shot("editor", folder, act: name) { AnyView(ChannelEditor(model: $0.mixer, channel: .line(1), close: {})) }
    }

    private static func shot(
        _ name: String, _ folder: URL, dark: Bool = false, hasCard: Bool = true,
        settings shown: [String: Any] = [:], prepare: (FakeDaemon) -> Void = { _ in }, act: (OutputModel) -> Void = { _ in },
        view: ((OutputModel) -> AnyView)? = nil
    ) {
        if let filter = Self.filter, !name.contains(filter) { return }
        // As if given on the command line: nothing is saved.
        UserDefaults.standard.setVolatileDomain(shown, forName: UserDefaults.argumentDomain)
        let daemon = FakeDaemon()
        daemon.start()
        prepare(daemon)
        var settings = LinkSettings()
        settings.findPorts = { daemon.ports }
        settings.watchCard = daemon.cable.watch
        daemon.cable.setPlugged(hasCard)
        settings.isServiceInstalled = { true }
        settings.confirmTimeout = 0.2
        let model = OutputModel(settings: settings)
        model.start()
        model.setVisible(true)
        var size: CGSize?
        let content = view?(model) ?? AnyView(MixerView(output: model, login: LoginItem(showing: .on), screen: MixerScreen()) { size = $0 })
        let host = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
        let window = ActiveWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        wait(1)
        act(model)
        wait(0.6)
        host.setFrameSize(size ?? host.fittingSize)
        host.layoutSubtreeIfNeeded()
        wait(0.1)
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            save(bitmap, name, folder)
        }
        model.setVisible(false)
        model.stop()
        daemon.stop()
    }

    private static func icons(_ folder: URL) {
        let looks: [OutputModel.Look] = [.stereo, .mono, .muted, .notConnected]
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 480, pixelsHigh: 110, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 480, height: 110).fill()
        for (i, look) in looks.enumerated() {
            OutputIcon.image(for: look, width: 22).draw(at: NSPoint(x: 6 + i * 120, y: 10), from: .zero, operation: .sourceOver, fraction: 1)
            OutputIcon.image(for: look, width: 80).draw(at: NSPoint(x: 34 + i * 120, y: 10), from: .zero, operation: .sourceOver, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()
        save(bitmap, "icons", folder)
    }

    private static func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private static func save(_ bitmap: NSBitmapImageRep, _ name: String, _ folder: URL) {
        try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
    }
}
#endif
