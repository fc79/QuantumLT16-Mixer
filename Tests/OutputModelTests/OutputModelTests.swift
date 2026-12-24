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
        settings.watchCard = daemon.cable.watch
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
        #expect(model.look == .stereo && model.isMixerOn && (abs(model.decibels) < 0.05))
        model.setVisible(true)
        #expect(await eventually { model.mixer[.main].meter.peak != nil })
        model.setVisible(false)
        #expect(daemon.received == [])
        model.stop()
    }

    @Test func muteAndMono() async {
        #expect(await eventually { model.isConnected })
        model.mixer.toggle(.main, .mono)
        #expect(await eventually { model.look == .mono })
        model.mixer.toggle(.main, .mute)
        #expect(await eventually { model.look == .muted })
        #expect(daemon.received == ["main/ch1/mono=1.0", "main/ch1/mute=1.0"])
        model.stop()
    }

    @Test func showsOnlyConfirmedValues() async {
        #expect(await eventually { model.isConnected })
        daemon.setConfirms(false)
        model.mixer.toggle(.main, .mute)
        #expect(await eventually { model.mixer.failure == .mute })
        #expect(!model.isMuted)
        daemon.setConfirms(true)
        model.mixer.retryLast()
        #expect(await eventually { model.isMuted && model.mixer.failure == nil })
        model.stop()
    }

    @Test func anUnconfirmedFaderGoesBack() async {
        #expect(await eventually { model.isConnected })
        daemon.setConfirms(false)
        model.mixer.drag(.main, .volume, to: 0.3)
        #expect(model.mixer[.main].position(.volume) == 0.3)
        #expect((abs(model.decibels) < 0.05))  // the number does not follow
        model.mixer.endDrag(.main, .volume)
        #expect(await eventually { model.mixer.failure == .volume && model.mixer[.main].position(.volume) == 0.735 })
        model.stop()
    }

    @Test func dragSendsTheLastPosition() async {
        #expect(await eventually { model.isConnected })
        for i in 0...50 { model.mixer.drag(.main, .volume, to: 0.7 - Float(i) / 100) }
        model.mixer.endDrag(.main, .volume)
        #expect(await eventually { abs(model.decibels - FaderScale.decibels(at: 0.2)) < 0.01 })
        #expect(daemon.received.count <= 3)  // not 51
        for i in 0...40 {  // a slow drag, about 60 moves a second
            model.mixer.drag(.main, .volume, to: 0.2 + Float(i) / 100)
            #expect(abs(model.mixer[.main].position(.volume) - 0.2 - Float(i) / 100) < 0.001)
            try? await Task.sleep(for: .milliseconds(16))
        }
        model.mixer.endDrag(.main, .volume)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(model.mixer.failure == nil && abs(model.mixer[.main].position(.volume) - 0.6) < 0.001)
        #expect(abs(model.decibels - FaderScale.decibels(at: 0.6)) < 0.01)
        model.mixer.drag(.main, .volume, to: 0.74)
        #expect(model.mixer[.main].position(.volume) == 0.735)  // catch at 0 dB
        model.stop()
    }

    @Test func returnsToUnityGradually() async {
        #expect(await eventually { model.isConnected })
        daemon.change("main/ch1/volume", to: 0.2)
        #expect(await eventually { model.decibels < -31 })
        let start = Date()
        model.mixer.reset(.main, .volume)
        #expect(await eventually { (abs(model.decibels) < 0.05) })
        #expect(Date().timeIntervalSince(start) > 0.8)
        let sent = daemon.received.compactMap { Float($0.split(separator: "=")[1]) }
        #expect(sent == sent.sorted() && sent.last == 0.735 && sent.count > 10)
        // Late echoes leave neither a false alarm nor a fader out of place.
        try? await Task.sleep(for: .milliseconds(400))
        #expect(model.mixer.failure == nil && (abs(model.decibels) < 0.05) && model.mixer[.main].position(.volume) == 0.735)
        model.stop()
    }

    @Test func returnsToUnityAtOnceFromAbove() async {
        #expect(await eventually { model.isConnected })
        daemon.change("main/ch1/volume", to: 1)
        #expect(await eventually { model.decibels == 10 })
        model.mixer.reset(.main, .volume)
        #expect(await eventually { (abs(model.decibels) < 0.05) })
        #expect(daemon.received == ["main/ch1/volume=0.735"])
        model.stop()
    }

    @Test func turningTheMixerOffStopsTheRamp() async {
        #expect(await eventually { model.isConnected })
        daemon.change("main/ch1/volume", to: 0.1)
        #expect(await eventually { model.decibels < -39 })
        model.mixer.reset(.main, .volume)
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
        model.mixer.toggle(.main, .mute)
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
        model.mixer.toggle(.main, .mute); model.mixer.toggle(.main, .mono); model.mixer.drag(.main, .volume, to: 0.1); model.mixer.nudge(.main, .volume, by: 1); model.mixer.reset(.main, .volume)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(daemon.received == sent)
        model.stop()
    }

    @Test func turnsTheMixerOnWithoutAsking() async {
        daemon.change("global/mixerMode", to: 0)
        #expect(await eventually { model.isConnected })
        model.toggleMixer()
        #expect(model.question == nil)
        #expect(await eventually { model.isMixerOn })
        model.stop()
    }

    @Test func theMeterRunsWithTheMixerOff() async {
        daemon.change("global/mixerMode", to: 0)
        #expect(await eventually { model.isConnected })
        model.setVisible(true)
        #expect(await eventually { model.mixer[.main].meter.peak != nil })
        model.setVisible(false)
        model.stop()
    }

    @Test func knowsWhetherTheCardIsPluggedIn() async {
        #expect(!model.isCardPresent)  // not known yet: no icon
        #expect(await eventually { model.isConnected && model.isCardPresent })
        daemon.cable.setPlugged(false)
        #expect(await eventually { !model.isCardPresent && !model.isConnected })
        daemon.cable.setPlugged(true)
        #expect(await eventually { model.isCardPresent && model.isConnected })
        model.stop()
    }

    @Test func forgetsTheValuesWhenDisconnected() async {
        #expect(await eventually { model.isConnected })
        model.mixer.toggle(.main, .mono)
        #expect(await eventually { model.isMono })
        daemon.stop()
        #expect(await eventually { !model.isConnected })
        #expect(!model.isMono && !model.mixer.canControl && model.look == .notConnected)
        model.stop()
    }
}

@Suite("Meter")
struct MeterTests {
    @Test func risesAtOnceAndFallsSlowly() {
        var meter = Meter()
        meter.update(StereoPeaks(left: 0.5, right: 0), at: 10)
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
        meter.update(StereoPeaks(left: 0.99, right: 0.99), at: 0)
        #expect(!meter.hasClipped)
        meter.update(StereoPeaks(left: 0, right: 1), at: 1)
        meter.update(nil, at: 100)
        #expect(meter.hasClipped)
        meter.clearClip()
        #expect(!meter.hasClipped)
    }
}
