// Entry point: a menu-bar-only app (LSUIElement in Info.plist).

import AppKit
import DaemonLink
import FakeDaemon
import OutputModel
import UCNetCore

@main
enum QuantumApp {
    @MainActor
    static func main() {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--snapshots"), i + 1 < CommandLine.arguments.count {
            return Snapshots.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        }
        #endif
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: OutputModel?
    private var statusItem: StatusItemController?
    private var fake: FakeDaemon?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var settings = LinkSettings()
        settings.lastKnown = LastEndpoint.load()
        var found: @Sendable (Endpoint) -> Void = { LastEndpoint.save($0) }
        #if DEBUG
        // QUANTUM_FAKE=1: a pretend card, to try the app without touching the real one.
        if ProcessInfo.processInfo.environment["QUANTUM_FAKE"] == "1" {
            let daemon = FakeDaemon()
            daemon.start()
            fake = daemon
            settings.lastKnown = nil
            settings.findPorts = { daemon.ports }
            settings.watchCard = daemon.cable.watch
            settings.isServiceInstalled = { true }
            found = { _ in }
        }
        // QUANTUM_FAKE=unplugged: no card at all, to measure what the app uses then.
        let unplugged = FakeCable()
        if ProcessInfo.processInfo.environment["QUANTUM_FAKE"] == "unplugged" {
            unplugged.setPlugged(false)
            settings.watchCard = unplugged.watch
        }
        #endif
        NSApp.mainMenu = AppMenu.make()
        let model = OutputModel(settings: settings, found: found)
        self.model = model
        statusItem = StatusItemController(model: model)
        model.start()
        #if DEBUG
        if CommandLine.arguments.contains("--check-mixer"), fake != nil, let statusItem { MixerCheck(model: model.mixer, item: statusItem, cable: fake!.cable).run() }
        if CommandLine.arguments.contains("--mixer") { statusItem?.openAnyway() }
        #endif
    }

    /// Opened again from the Finder: the only way in without the card, when there
    /// is no icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem?.openAnyway()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stop()
    }
}

/// The daemon's address, remembered between launches.
enum LastEndpoint {
    static func load() -> Endpoint? {
        let defaults = UserDefaults.standard
        guard let port = UInt16(exactly: defaults.integer(forKey: "daemon.port")), port > 0,
              let device = UInt16(exactly: defaults.integer(forKey: "daemon.device")), device > 0 else { return nil }
        return Endpoint(port: port, device: device)
    }

    static func save(_ endpoint: Endpoint) {
        UserDefaults.standard.set(Int(endpoint.port), forKey: "daemon.port")
        UserDefaults.standard.set(Int(endpoint.device), forKey: "daemon.device")
    }
}
