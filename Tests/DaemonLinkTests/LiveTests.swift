// Read-only check with the real card: QUANTUM_LIVE=1 swift test --filter LiveTests

import DaemonLink
import Foundation
import Testing
import os

@Suite("Real card, read only", .enabled(if: ProcessInfo.processInfo.environment["QUANTUM_LIVE"] == "1"))
struct LiveTests {
    @Test func readsStateAndMeters() async throws {
        let events = OSAllocatedUnfairLock<[LinkEvent]>(initialState: [])
        let link = DaemonLink { event in events.withLock { $0.append(event) } }
        link.start()
        link.setMetersEnabled(true)
        try await Task.sleep(for: .seconds(7))
        let peaks = link.takePeaks()
        link.stop()
        let all = events.withLock { $0 }
        #expect(all.contains(.status(.connected)))
        for case .state(let values) in all {
            print("LIVE", values.filter { $0.key.hasPrefix("global/mixer") || $0.key.hasPrefix("main/ch1/") })
        }
        print("LIVE peaks", peaks.map { "\($0)" } ?? "none")
        #expect(peaks != nil)
    }
}
