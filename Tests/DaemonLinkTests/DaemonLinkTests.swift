@testable import DaemonLink
import FakeDaemon
import Foundation
import Testing
import UCNetCore
import os

/// Collects the events of a link.
private final class Events: Sendable {
    private let list = OSAllocatedUnfairLock<[LinkEvent]>(initialState: [])
    func add(_ event: LinkEvent) { list.withLock { $0.append(event) } }
    var all: [LinkEvent] { list.withLock { $0 } }
    var statuses: [LinkStatus] { all.compactMap { if case .status(let s) = $0 { s } else { nil } } }
}

private func eventually(_ timeout: TimeInterval = 2, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@Suite("Link with the daemon", .serialized)
struct DaemonLinkTests {
    private let daemon = FakeDaemon()
    private let events = Events()

    init() {
        daemon.start()
    }

    private func makeLink(_ change: (inout LinkSettings) -> Void = { _ in }) -> DaemonLink {
        var settings = LinkSettings()
        let daemon = daemon
        settings.findPorts = { daemon.ports }
        settings.searchPace = 0.05
        settings.watchCard = daemon.cable.watch
        settings.isServiceInstalled = { true }
        settings.tick = 0.05
        settings.answerTimeout = 0.5
        settings.confirmTimeout = 0.3
        change(&settings)
        let events = events
        let link = DaemonLink(settings: settings) { events.add($0) }
        link.start()
        return link
    }

    @Test func connectsAndReadsWithoutWriting() async throws {
        let link = makeLink()
        #expect(await eventually { events.statuses == [.searching, .connected] })
        let state = events.all.compactMap { if case .state(let v, _) = $0 { v } else { nil } }.first
        #expect(state?["global/mixerMode"] == 1)
        #expect(state?.count == 396)
        try await Task.sleep(for: .milliseconds(300))  // several keep-alives
        link.stop()
        #expect(daemon.received == [])
        #expect(await eventually { daemon.clientCount == 0 })
    }

    @Test func writesAndGetsTheEcho() async {
        let link = makeLink()
        #expect(await eventually { events.statuses.last == .connected })
        link.set(.mute, to: 1)
        #expect(await eventually { events.all.contains(.change(path: "main/ch1/mute", value: 1)) })
        try? await Task.sleep(for: .milliseconds(400))
        #expect(!events.all.contains(.notConfirmed(.mute)))
        #expect(daemon.received == ["main/ch1/mute=1.0"])
        link.stop()
    }

    @Test func writesTextsAndColors() async throws {
        let link = makeLink()
        #expect(await eventually { events.statuses.last == .connected })
        link.set(try #require(Control(.line(1), .name)), to: .text("Voce è"))
        link.set(try #require(Control(.main, .color)), to: .color(0xFF2AFC38))
        #expect(await eventually { events.all.contains(.text(path: "line/ch1/username", value: "Voce è")) })
        #expect(await eventually { events.all.contains(.change(path: "main/ch1/color", value: 0xFF2AFC38)) })
        link.stop()
    }

    /// The daemon stays silent when nothing changes: it is not a failure.
    @Test func aValueTheCardAlreadyHasIsConfirmed() async {
        let link = makeLink()
        #expect(await eventually { events.statuses.last == .connected })
        link.set(.mute, to: 0)
        #expect(await eventually { events.all.contains(.change(path: "main/ch1/mute", value: 0)) })
        #expect(!events.all.contains(.notConfirmed(.mute)))
        link.stop()
    }

    @Test func reportsAMissingEcho() async {
        let link = makeLink()
        #expect(await eventually { events.statuses.last == .connected })
        daemon.setConfirms(false)
        link.set(.mono, to: 1)
        #expect(await eventually { events.all.contains(.notConfirmed(.mono)) })
        link.stop()
    }

    @Test func refusesToWriteWhenNotConnected() async {
        daemon.setListed(false)
        let link = makeLink()
        link.set(.mute, to: 1)
        #expect(await eventually { events.all.contains(.notConfirmed(.mute)) })
        link.stop()
        #expect(daemon.received == [])
    }

    @Test func followsChangesMadeElsewhere() async {
        let link = makeLink()
        #expect(await eventually { events.statuses.last == .connected })
        daemon.change("global/mixerMode", to: 0)
        #expect(await eventually { events.all.contains(.change(path: "global/mixerMode", value: 0)) })
        link.stop()
    }

    @Test func reconnectsAfterARestart() async {
        let link = makeLink()
        #expect(await eventually { events.statuses.last == .connected })
        daemon.stop()
        #expect(await eventually { events.statuses.last == .searching })
        daemon.start()  // on another port
        #expect(await eventually { events.statuses == [.searching, .connected, .searching, .connected] })
        #expect(daemon.received == [])
        link.stop()
    }

    @Test func subscribesAgainWhenTheDaemonForgetsIt() async {
        let link = makeLink()
        #expect(await eventually { events.statuses.last == .connected })
        daemon.loseSubscriptions()
        #expect(await eventually { events.statuses == [.searching, .connected, .searching, .connected] })
        daemon.change("main/ch1/mute", to: 1)
        #expect(await eventually { events.all.contains(.change(path: "main/ch1/mute", value: 1)) })
        #expect(daemon.received == [])
        link.stop()
    }

    @Test func followsTheCable() async {
        let searches = OSAllocatedUnfairLock(initialState: 0)
        let daemon = daemon
        let link = makeLink { $0.isServiceInstalled = { searches.withLock { $0 += 1 }; return true } }
        #expect(await eventually { events.statuses.last == .connected })
        daemon.cable.setPlugged(false)
        #expect(await eventually { events.statuses.last == .cardNotConnected })
        #expect(await eventually { daemon.clientCount == 0 })
        // Without the card nothing runs, not even a check.
        let count = searches.withLock { $0 }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(searches.withLock { $0 } == count)
        daemon.cable.setPlugged(true)
        #expect(await eventually { events.statuses.last == .connected })
        #expect(daemon.received == [])
        link.stop()
    }

    @Test func saysWhenTheServiceIsMissingOrSilent() async {
        daemon.setListed(false)
        let missing = makeLink { $0.isServiceInstalled = { false } }
        #expect(await eventually { events.statuses.last == .serviceMissing })
        missing.stop()
        let silent = makeLink { $0.ticksToGiveUp = 3 }
        #expect(await eventually { events.statuses.last == .serviceNotResponding })
        // It keeps looking.
        daemon.setListed(true)
        #expect(await eventually { events.statuses.last == .connected })
        silent.stop()
    }

    @Test func goesStraightToTheLastKnownAddress() async {
        let endpoint = daemon.endpoint
        let link = makeLink { $0.lastKnown = endpoint; $0.searchPace = 10 }
        #expect(await eventually { events.statuses.last == .connected })
        #expect(daemon.clientCount == 1)
        link.stop()
    }

    @Test func readsThePortsFromNetstat() {
        let text = """
        tcp4 0 0 127.0.0.1.49595 127.0.0.1.53508 ESTABLISHED 407 146 ucdaemon:2405 00182
        tcp4 0 0 127.0.0.1.49595 *.* LISTEN 131072 131072 ucdaemon:2405 00180
        tcp4 0 0 192.168.1.2.49595 *.* LISTEN 131072 131072 ucdaemon:2405 00180
        tcp4 0 0 127.0.0.1.631 *.* LISTEN 131072 131072 cupsd:10 00180
        """
        #expect(Mac.ports(inNetstat: text) == [49595])
    }

    @Test func aStaleAddressDoesNotBlockTheSearch() async {
        let stale = Endpoint(port: daemon.endpoint.port, device: 0x01)
        let link = makeLink { $0.lastKnown = stale }
        #expect(await eventually { events.statuses.last == .connected })
        #expect(events.all.contains(.found(daemon.endpoint)))
        link.stop()
    }

    @Test func refusesAnUnknownState() async {
        daemon.remove("main/ch1/mono")
        let endpoint = daemon.endpoint
        let link = makeLink { $0.lastKnown = endpoint }
        #expect(await eventually { events.statuses.last == .unsupported })
        link.set(.mute, to: 1)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(events.statuses.last == .unsupported)
        #expect(daemon.received == [])
        link.stop()
    }

    /// Another PreSonus card, or a new version, met during the search.
    @Test func doesNotConnectToAnotherCard() async {
        daemon.change("line/ch27/mute", to: 0)
        let link = makeLink { $0.ticksToGiveUp = 3 }
        #expect(await eventually { events.statuses.last == .serviceNotResponding })
        #expect(!events.statuses.contains(.connected))
        link.stop()
    }

    @Test func metersOnlyWhileWanted() async {
        let link = makeLink()
        #expect(await eventually { events.statuses.last == .connected })
        #expect(daemon.clientsWithoutMeterPort == 0)
        try? await Task.sleep(for: .milliseconds(100))  // packets nobody reads
        #expect(link.takePeaks() == nil)
        link.setMetersEnabled(true)
        var peaks: Peaks?
        #expect(await eventually { peaks = link.takePeaks() ?? peaks; return (peaks?.main.left ?? 0) > 0.05 })
        #expect((peaks?.line(17) ?? 0) > (peaks?.line(18) ?? 1))
        #expect(daemon.clientCount == 1)
        link.setMetersEnabled(false)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(link.takePeaks() == nil)
        #expect(events.statuses.last == .connected)
        link.setMetersEnabled(true)
        #expect(await eventually { link.takePeaks() != nil })
        link.stop()
    }
}
