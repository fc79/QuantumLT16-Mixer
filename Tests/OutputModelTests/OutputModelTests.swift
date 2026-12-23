import DaemonLink
import FakeDaemon
import Foundation
import Testing
import UCNetCore
@testable import OutputModel

@MainActor
private func eventually(_ timeout: TimeInterval = 3, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
@Suite("Output model")
struct OutputModelTests {
    let daemon = FakeDaemon()
    let model: OutputModel

    init() {
        daemon.start()
        var settings = LinkSettings()
        let daemon = daemon
        settings.findPorts = { daemon.ports }
        settings.isCardPresent = { true }
        settings.isServiceInstalled = { true }
        settings.tick = 0.05
        settings.searchPace = 0.05
        settings.confirmTimeout = 0.2
        model = OutputModel(settings: settings)
        model.start()
    }

    @Test func startsWithoutWriting() async {
        #expect(model.look == .notConnected)
        #expect(await eventually { model.isConnected })
        #expect(model.look == .stereo && model.isMixerOn && model.isAtUnity && model.openInputs == 16)
        model.setPanelVisible(true)
        #expect(await eventually { model.meter.peak != nil })
        model.setPanelVisible(false)
        #expect(daemon.received == [])
        model.stop()
    }

    @Test func muteAndMono() async {
        #expect(await eventually { model.isConnected })
        model.toggleMono()
        #expect(await eventually { model.look == .mono })
        model.toggleMute()
        #expect(await eventually { model.look == .muted })
        #expect(daemon.received == ["main/ch1/mono=1.0", "main/ch1/mute=1.0"])
        model.stop()
    }

    @Test func showsOnlyConfirmedValues() async {
        #expect(await eventually { model.isConnected })
        daemon.setConfirms(false)
        model.toggleMute()
        #expect(await eventually { model.failure == .mute })
        #expect(!model.isMuted)
        daemon.setConfirms(true)
        model.retryLast()
        #expect(await eventually { model.isMuted && model.failure == nil })
        model.stop()
    }

    @Test func anUnconfirmedFaderGoesBack() async {
        #expect(await eventually { model.isConnected })
        daemon.setConfirms(false)
        model.dragFader(to: 0.3)
        #expect(model.faderPosition == 0.3)
        #expect(model.isAtUnity)  // the number does not follow
        model.endDrag()
        #expect(await eventually { model.failure == .volume && model.faderPosition == 0.735 })
        model.stop()
    }

    @Test func dragSendsTheLastPosition() async {
        #expect(await eventually { model.isConnected })
        for i in 0...50 { model.dragFader(to: 0.7 - Float(i) / 100) }
        model.endDrag()
        #expect(await eventually { abs(model.decibels - FaderScale.decibels(at: 0.2)) < 0.01 })
        #expect(daemon.received.count <= 3)  // not 51
        for i in 0...40 {  // a slow drag, about 60 moves a second
            model.dragFader(to: 0.2 + Float(i) / 100)
            #expect(abs(model.faderPosition - 0.2 - Float(i) / 100) < 0.001)
            try? await Task.sleep(for: .milliseconds(16))
        }
        model.endDrag()
        try? await Task.sleep(for: .milliseconds(400))
        #expect(model.failure == nil && abs(model.faderPosition - 0.6) < 0.001)
        #expect(abs(model.decibels - FaderScale.decibels(at: 0.6)) < 0.01)
        model.dragFader(to: 0.74)
        #expect(model.faderPosition == 0.735)  // catch at 0 dB
        model.stop()
    }

    @Test func returnsToUnityGradually() async {
        #expect(await eventually { model.isConnected })
        daemon.change("main/ch1/volume", to: 0.2)
        #expect(await eventually { model.decibels < -31 })
        let start = Date()
        model.returnToUnity()
        #expect(await eventually { model.isAtUnity })
        #expect(Date().timeIntervalSince(start) > 0.8)
        let sent = daemon.received.compactMap { Float($0.split(separator: "=")[1]) }
        #expect(sent == sent.sorted() && sent.last == 0.735 && sent.count > 10)
        // Late echoes leave neither a false alarm nor a fader out of place.
        try? await Task.sleep(for: .milliseconds(400))
        #expect(model.failure == nil && model.isAtUnity && model.faderPosition == 0.735)
        model.stop()
    }

    @Test func returnsToUnityAtOnceFromAbove() async {
        #expect(await eventually { model.isConnected })
        daemon.change("main/ch1/volume", to: 1)
        #expect(await eventually { model.decibels == 10 })
        model.returnToUnity()
        #expect(await eventually { model.isAtUnity })
        #expect(daemon.received == ["main/ch1/volume=0.735"])
        model.stop()
    }

    @Test func turningTheMixerOffStopsTheRamp() async {
        #expect(await eventually { model.isConnected })
        daemon.change("main/ch1/volume", to: 0.1)
        #expect(await eventually { model.decibels < -39 })
        model.returnToUnity()
        try? await Task.sleep(for: .milliseconds(200))
        daemon.change("global/mixerMode", to: 0)
        #expect(await eventually { !model.isMixerOn })
        let count = daemon.received.count
        try? await Task.sleep(for: .milliseconds(200))
        #expect(daemon.received.count <= count + 1)
        model.stop()
    }

    @Test func asksBeforeTurningTheMixerOff() async {
        #expect(await eventually { model.isConnected })
        model.toggleMute()
        #expect(await eventually { model.isMuted })
        model.toggleMixer()
        #expect(model.question == .turnOffWhileMuted)
        model.answer(false)
        #expect(model.question == nil && model.isMixerOn)
        model.toggleMixer()
        model.answer(true)
        #expect(await eventually { !model.isMixerOn })
        // Mute, mono and fader do nothing with the mixer off.
        daemon.change("main/ch1/mono", to: 1)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.look == .stereo && !model.isMono && !model.isMuted)
        let sent = daemon.received
        model.toggleMute(); model.toggleMono(); model.dragFader(to: 0.1); model.nudgeFader(by: 1); model.returnToUnity()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(daemon.received == sent)
        model.stop()
    }

    @Test func asksBeforeTurningTheMixerOnWithOpenInputs() async {
        daemon.change("global/mixerMode", to: 0)
        #expect(await eventually { model.isConnected })
        model.toggleMixer()
        #expect(model.question == .turnOnWithOpenInputs(16))
        for i in 1...16 { daemon.change("line/ch\(i)/mute", to: 1) }
        #expect(await eventually { model.openInputs == 0 })
        model.answer(false)
        model.toggleMixer()
        #expect(model.question == nil)
        #expect(await eventually { model.isMixerOn })
        model.stop()
    }

    @Test func theMeterRunsWithTheMixerOff() async {
        daemon.change("global/mixerMode", to: 0)
        #expect(await eventually { model.isConnected })
        model.setPanelVisible(true)
        #expect(await eventually { model.meter.peak != nil })
        model.setPanelVisible(false)
        model.stop()
    }

    @Test func forgetsTheValuesWhenDisconnected() async {
        #expect(await eventually { model.isConnected })
        model.toggleMono()
        #expect(await eventually { model.isMono })
        daemon.stop()
        #expect(await eventually { !model.isConnected })
        #expect(!model.isMono && !model.canControlOutput && model.look == .notConnected)
        model.stop()
    }
}

@Suite("Meter")
struct MeterTests {
    @Test func risesAtOnceAndFallsSlowly() {
        var meter = Meter()
        meter.update(MainPeaks(left: 0.5, right: 0), at: 10)
        #expect(abs(meter.left.level + 6.02) < 0.01 && meter.right.level == -60)
        meter.update(nil, at: 10.5)
        #expect(abs(meter.left.level + 26.02) < 0.01)
        #expect(abs((meter.peak ?? 0) + 6.02) < 0.01)  // held
        meter.update(nil, at: 13)
        #expect(meter.left.level == -60 && meter.peak == nil)
        #expect(!meter.hasClipped)
    }

    @Test func clipStaysUntilCleared() {
        var meter = Meter()
        meter.update(MainPeaks(left: 0.99, right: 0.99), at: 0)
        #expect(!meter.hasClipped)
        meter.update(MainPeaks(left: 0, right: 1), at: 1)
        meter.update(nil, at: 100)
        #expect(meter.hasClipped)
        meter.clearClip()
        #expect(!meter.hasClipped)
    }
}
