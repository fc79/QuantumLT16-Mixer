// "Open at login". macOS owns the setting (it can be changed in System
// Settings too), so its state is read again every time the mixer opens.

import Foundation
import Observation
import ServiceManagement

@MainActor
@Observable
final class LoginItem {
    enum State {
        case off, on
        /// Asked, but to be allowed in System Settings.
        case needsApproval
        /// macOS remembers where the app is: first it must be in its final place.
        case notInstalled
    }

    private(set) var state = State.off
    private(set) var hasFailed = false

    init() { refresh() }

    /// A fixed state, for the snapshots.
    init(showing state: State) { self.state = state }

    func refresh() {
        guard Bundle.main.bundlePath.contains("/Applications/") else { return state = .notInstalled }
        state = switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off  // `.notFound` too: it is also the answer before the first request
        }
    }

    func toggle() {
        guard state != .notInstalled else { return }
        do {
            if state == .off { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            hasFailed = false
        } catch {
            hasFailed = true
        }
        refresh()
        if state == .needsApproval { hasFailed = false }  // `register` throws in this case
    }

    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
