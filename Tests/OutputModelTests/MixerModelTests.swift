import DaemonLink
import FakeDaemon
import Foundation
import Testing
import UCNetCore
@testable import OutputModel

@MainActor
private func eventually(_ timeout: TimeInterval = 4, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
@Suite("Mixer model")
struct MixerModelTests {
    let daemon = FakeDaemon()
    let model: MixerModel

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
        model = MixerModel(settings: settings) { _ in }
        model.start()
    }

    @Test func readsTheWholeMixerWithoutWriting() async {
        #expect(await eventually { model.isConnected })
        // 8 single inputs, then 9 pairs.
        #expect(model.inputStrips.count == 17 && model.inputStrips[8] == InputStrip(number: 9, isLinked: true))
        #expect(model[.line(1)].label == "In 1" && model[.line(1)].name == "In 1" && model[.line(1)].icon == "guitars/electric")
        #expect(model[.line(1)].color == 0xFFF01F11 && model[.main].color == nil)
        #expect(model[.line(19)].value(.send1) == 0.735 && abs(model[.line(17)].decibels(.volume)) < 0.05)
        model.setVisible(true)
        #expect(await eventually { model[.line(17)].meter.peak != nil && model[.output(4)].meter.peak != nil })
        model.setVisible(false)
        #expect(daemon.received == [])
        model.stop()
    }

    @Test func togglesASingleChannel() async {
        #expect(await eventually { model.isConnected })
        model.toggle(.line(3), .mute)
        model.toggle(.line(3), .solo)
        model.toggle(.output(2), .mono)
        #expect(await eventually { model[.line(3)].isOn(.mute) && model[.line(3)].isOn(.solo) && model[.output(2)].isOn(.mono) })
        #expect(!model[.line(4)].isOn(.mute) && model.soloStrips.map(\.number) == [3])
        #expect(daemon.received == ["line/ch3/mute=1.0", "line/ch3/solo=1.0", "aux/ch2/mono=1.0"])
        model.clearSolo()
        #expect(await eventually { model.soloStrips.isEmpty })
        // Not a parameter of the main output.
        model.toggle(.main, .solo)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(daemon.received.count == 4)
        model.stop()
    }

    @Test func aPairIsOneStrip() async {
        #expect(await eventually { model.isConnected })
        model.toggle(.line(9), .mute)
        #expect(await eventually { model[.line(9)].isOn(.mute) && model[.line(10)].isOn(.mute) })
        #expect(daemon.received == ["line/ch9/mute=1.0", "line/ch10/mute=1.0"])
        model.set(.line(9), .width, to: 0.5)
        #expect(await eventually { daemon.value("line/ch9/pan") == 0.25 && daemon.value("line/ch10/pan") == 0.75 })
        #expect(await eventually { model[.line(9)].value(.width) == 0.5 && model[.line(10)].value(.width) == 0.5 })
        model.stop()
    }

    @Test func linksAndSplits() async {
        #expect(await eventually { model.isConnected })
        daemon.change("line/ch3/volume", to: 0.4)
        #expect(await eventually { model[.line(3)].value(.volume) == Float(0.4) })
        model.toggleLink(4)  // from either side
        #expect(await eventually { model.inputStrips.contains(InputStrip(number: 3, isLinked: true)) })
        #expect(await eventually { model[.line(4)].value(.volume) == Float(0.4) && model[.line(4)].value(.pan) == 1 })
        model.toggleLink(3)
        #expect(await eventually { model.inputStrips.contains(InputStrip(number: 4, isLinked: false)) })
        model.stop()
    }

    @Test func splittingBringsThePansBack() async {
        #expect(await eventually { model.isConnected })
        func pans(_ n: Int) -> [Float] { [model[.line(n)].value(.pan), model[.line(n + 1)].value(.pan)] }
        daemon.change("line/ch3/pan", to: 0.3)
        #expect(await eventually { pans(3) == [0.3, 0.5] })
        model.toggleLink(3)
        #expect(await eventually { model[.line(3)].isOn(.link) && pans(3) == [0, 1] })
        model.toggleLink(3)
        #expect(await eventually { !model[.line(3)].isOn(.link) && pans(3) == [0.3, 0.5] })
        // Linked before the app started: not known.
        #expect(pans(9) == [0, 1])
        model.toggleLink(9)
        #expect(await eventually { pans(9) == [0.5, 0.5] })
        // Split by another program: nothing is written.
        let written = daemon.received.count
        daemon.change("line/ch11/link", to: 0)
        daemon.change("line/ch12/link", to: 0)
        #expect(await eventually { !model[.line(11)].isOn(.link) })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(daemon.received.count == written && pans(11) == [0, 1])
        model.stop()
    }

    @Test func linkingNeverMakesALevelJumpUp() async {
        daemon.change("line/ch6/volume", to: 0)
        #expect(await eventually { model.isConnected })
        let start = Date()
        model.toggleLink(5)
        #expect(await eventually { model.inputStrips.contains(InputStrip(number: 5, isLinked: true)) })
        #expect(Date().timeIntervalSince(start) > 1)
        #expect(model[.line(6)].value(.volume) == FaderScale.unity && model[.line(5)].value(.volume) == FaderScale.unity)
        let levels = daemon.received.filter { $0.hasPrefix("line/ch6/volume=") }
        #expect(levels.count > 10)
        model.stop()
    }

    @Test func linkedChannelsShareTheName() async {
        #expect(await eventually { model.isConnected })
        func names(_ n: Int) -> [String] { [model[.line(n)].name, model[.line(n + 1)].name] }
        model.rename(.line(9), to: "Tastiera")
        #expect(await eventually { names(9) == ["Tastiera", "Tastiera"] })
        model.rename(.line(9), to: "")
        #expect(await eventually { names(9) == ["In 9", "In 10"] })
        model.rename(.line(3), to: "Voce")
        #expect(await eventually { names(3) == ["Voce", "In 4"] })
        model.stop()
    }

    @Test func longNamesAreCutByBytes() async {
        #expect(await eventually { model.isConnected })
        model.rename(.line(2), to: String(repeating: "è", count: 20))
        #expect(await eventually { model[.line(2)].name == String(repeating: "è", count: 16) })
        model.stop()
    }

    @Test func loudestOpenChannel() async {
        #expect(await eventually { model.isConnected })
        let inputs = (1...16).map(Channel.line)
        model.setVisible(true)
        #expect(await eventually { model.loudest(of: inputs) != nil })
        let first = model.loudest(of: inputs)?.channel
        // Muted, it no longer counts.
        if let first {
            model.toggle(first, .mute)
            #expect(await eventually { !model.isOpen(first) && model.loudest(of: inputs)?.channel != first })
        }
        // Off in the main mix but sent to an output, it does.
        daemon.change("line/ch4/volume", to: 0)
        #expect(await eventually { !model.isOpen(.line(4)) })
        daemon.change("line/ch4/aux2", to: 0.5)
        #expect(await eventually { model.isOpen(.line(4)) })
        #expect(model.loudest(of: []) == nil)
        model.stop()
    }

    @Test func fadersAndSends() async {
        #expect(await eventually { model.isConnected })
        // Down at once.
        model.set(.line(1), .volume, to: FaderScale.position(of: -20))
        #expect(await eventually(1) { abs(model[.line(1)].decibels(.volume) + 20) < 0.1 })
        #expect(daemon.received.count == 1)
        // Up in a second.
        let start = Date()
        model.reset(.line(1), .volume)
        #expect(await eventually { model[.line(1)].value(.volume) == FaderScale.unity })
        #expect(Date().timeIntervalSince(start) > 0.9)
        model.nudge(.line(1), .send3, by: 0.5)
        model.nudge(.line(2), .pan, by: -5)
        #expect(await eventually { abs(model[.line(2)].value(.pan) - 0.45) < 0.001 && abs(model[.line(1)].decibels(.send3) + 59) < 0.1 })
        #expect(model[.line(2)].position(.pan) == model[.line(2)].value(.pan))
        model.stop()
    }

    @Test func dragsTwoControlsAtOnce() async {
        #expect(await eventually { model.isConnected })
        for step in 1...20 {
            model.drag(.line(1), .send1, to: Float(step) / 40)
            model.drag(.line(2), .volume, to: 0.7 - Float(step) / 40)
            try? await Task.sleep(for: .milliseconds(5))
        }
        model.endDrag(.line(1), .send1)
        model.endDrag(.line(2), .volume)
        #expect(await eventually { model[.line(1)].value(.send1) == 0.5 && abs(model[.line(2)].value(.volume) - 0.2) < 0.001 })
        #expect(daemon.received.count < 16)
        model.stop()
    }

    @Test func namesColorsAndIcons() async {
        #expect(await eventually { model.isConnected })
        model.rename(.line(1), to: "  Chitarra\n ")
        model.setColor(.line(1), to: 0xFF2AFC38)
        model.setIcon(.main, to: "other/headphones")
        #expect(await eventually { model[.line(1)].name == "Chitarra" && model[.line(1)].color == 0xFF2AFC38 })
        #expect(await eventually { model[.main].icon == "other/headphones" })
        // Empty: back to the name printed on the card.
        model.rename(.line(1), to: " ")
        model.setColor(.line(1), to: nil)
        #expect(await eventually { model[.line(1)].name == "In 1" && model[.line(1)].color == nil })
        model.stop()
    }

    @Test func copiesAMixAndUndoes() async {
        #expect(await eventually { model.isConnected })
        model.copyMix(.output(1))
        model.pasteMix(into: .output(2))
        #expect(await eventually { model[.line(19)].value(.send2) == 0.735 && model[.line(21)].value(.send2) == 0 })
        #expect(model.canUndoPaste)
        model.undoPaste()
        #expect(await eventually { model[.line(19)].value(.send2) == 0 && model[.line(21)].value(.send2) == 0.735 })
        #expect(!model.canUndoPaste)
        // Never touches anything but the levels of that mix.
        #expect(daemon.received.allSatisfy { $0.contains("/aux2=") })
        model.stop()
    }

    @Test func withTheMixerOffNothingIsWritten() async {
        #expect(await eventually { model.isConnected })
        model.reset(.line(1), .send1)
        model.setMixer(on: false)
        #expect(await eventually { !model.canControl })
        model.toggle(.line(1), .mute)
        model.set(.line(1), .volume, to: 0)
        model.drag(.line(1), .pan, to: 0)
        model.toggleLink(1)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(daemon.received == ["global/mixerMode=0.0"])
        model.stop()
    }

    @Test func reportsAWriteNotConfirmed() async {
        #expect(await eventually { model.isConnected })
        daemon.setConfirms(false)
        model.set(.line(5), .volume, to: 0)
        #expect(await eventually { model.failure == Control(.line(5), .volume) })
        #expect(model[.line(5)].position(.volume) == model[.line(5)].value(.volume) && model[.line(5)].value(.volume) > 0.7)
        model.stop()
    }

    @Test func theCardSaysThatItClipped() async {
        #expect(await eventually { model.isConnected })
        model.setVisible(true)
        daemon.change("line/ch7/clip", to: 1)
        #expect(await eventually { model[.line(7)].hasClipped })
        model.clearClip(.line(7))
        #expect(!model[.line(7)].hasClipped)
        model.stop()
    }

    @Test func anOutputTellsByHowMuchItClipped() async {
        #expect(await eventually { model.isConnected })
        // The music, -8 dB at most, raised by 10 twice.
        for path in ["line/ch17/volume", "line/ch18/volume", "main/ch1/volume"] { daemon.change(path, to: 1) }
        for n in 1...16 { daemon.change("line/ch\(n)/mute", to: 1) }
        #expect(await eventually { model[.line(16)].isOn(.mute) && model[.main].decibels(.volume) == 10 })
        model.setVisible(true)
        #expect(await eventually { abs((model[.main].excess ?? 0) - 12) < 0.3 })
        #expect(model[.main].hasClipped && model[.output(1)].excess == nil && model[.line(17)].excess == nil)
        daemon.change("main/ch1/volume", to: 0.2)
        #expect(await eventually { model[.main].decibels(.volume) < -31 })
        #expect(model[.main].excess != nil)  // until cleared
        try? await Task.sleep(for: .milliseconds(100))
        model.clearClip(.main)
        try? await Task.sleep(for: .milliseconds(700))
        #expect(!model[.main].hasClipped && model[.main].excess == nil)
        model.stop()
    }

    @Test func sumsTheWorstCase() async {
        #expect(await eventually { model.isConnected })
        for path in ["line/ch1/pan", "line/ch2/pan"] { daemon.change(path, to: 0) }
        #expect(await eventually { model[.line(2)].value(.pan) == 0 })
        func sum(_ levels: [Int: Float], in mix: Channel = .main) -> Double { model.loudestSum(in: mix, Peaks(lines: levels)) }
        #expect(abs(sum([1: 1])) < 0.05)
        #expect(abs(sum([1: 1, 2: 1]) - 6.02) < 0.05)
        #expect(abs(sum([3: 1]) + 3.01) < 0.05)  // in the center
        #expect(abs(sum([17: 1, 18: 1])) < 0.05)  // left and right do not add up
        #expect(sum([1: 1], in: .output(1)) == FaderScale.minDecibels)  // not sent there
        model.toggle(.line(1), .mute)
        #expect(await eventually { model[.line(1)].isOn(.mute) })
        #expect(abs(sum([1: 1, 2: 1])) < 0.05)
        model.toggle(.line(3), .solo)
        #expect(await eventually { model[.line(3)].isOn(.solo) })
        #expect(abs(sum([1: 1, 2: 1, 3: 1]) + 3.01) < 0.05)
        model.stop()
    }
}

@Suite("Typed values")
struct ValueTextTests {
    @Test(arguments: [("-3,5", FaderScale.position(of: -3.5)), ("\u{2212}3.5 dB", FaderScale.position(of: -3.5)), ("0", FaderScale.unity),
                      ("+10", 1), ("40", 1), ("spento", 0), ("-200", 0)] as [(String, Float)])
    func levels(_ text: String, _ position: Float) {
        #expect(ValueText.position(of: text, for: .volume) == position)
        #expect(ValueText.position(of: text, for: .send2) == position)
    }

    @Test func panAndWidth() {
        #expect(ValueText.position(of: "C", for: .pan) == 0.5 && ValueText.position(of: "S 100", for: .pan) == 0)
        #expect(ValueText.position(of: "r50", for: .pan) == 0.75 && ValueText.position(of: "80 %", for: .width) == 0.8)
    }

    @Test(arguments: ["", "abc", "nan", "inf", "3 4 x"])
    func refusesTheRest(_ text: String) {
        for field in [Field.volume, .pan, .width] { #expect(ValueText.position(of: text, for: field) == nil) }
    }
}
