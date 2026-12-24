import Foundation
import Testing
@testable import UCNetCore

private func hex(_ text: String) -> Data {
    let digits = text.filter { !$0.isWhitespace }
    return Data(stride(from: 0, to: digits.count, by: 2).map { i in
        let start = digits.index(digits.startIndex, offsetBy: i)
        return UInt8(digits[start..<digits.index(start, offsetBy: 2)], radix: 16)!
    })
}

@Suite("Framing")
struct FramingTests {
    let first = Message.encode(code: "PV", from: 0x67, to: 0x6A, payload: Data("abc".utf8))
    let second = Message.encode(code: "KA", from: 0x67, to: 0x6A, payload: Data())

    @Test func decodesAtAnySplit() {
        let stream = Data("junk".utf8) + first + second
        for cut in 0...stream.count {
            var decoder = MessageDecoder()
            let messages = decoder.feed(stream.prefix(cut)) + decoder.feed(stream.dropFirst(cut))
            #expect(messages.map(\.code) == ["PV", "KA"], "cut at \(cut)")
            #expect(messages.first?.payload == Data("abc".utf8))
        }
    }

    @Test func survivesATooShortSize() {
        var decoder = MessageDecoder()
        #expect(decoder.feed(hex("55430001 0200 5056") + second).map(\.code) == ["KA"])
    }
}

@Suite("Outgoing messages")
struct OutgoingTests {
    @Test func setIsExactlyWhatTheCardAccepted() {
        // Same bytes as tools/write_test.py, confirmed by the card.
        #expect(Outgoing.set(.mute, 1).encoded(to: 0x67)
            == hex("55430001 1a00 5056 6a00 6700 6d61696e2f6368312f6d757465 000000 0000803f"))
    }

    @Test func meterPortAndKeepAlive() {
        #expect(Outgoing.meterPort(0x1234).encoded(to: 0x67) == hex("55430001 0800 554d 0000 6700 3412"))
        #expect(Outgoing.keepAlive.encoded(to: 0x67) == hex("55430001 0600 4b41 6a00 6700"))
    }

    @Test(arguments: [-0.01, 1.01, .nan, .infinity] as [Float])
    func refusesValuesOutOfRange(value: Float) {
        #expect(Outgoing.set(.volume, value).encoded(to: 0x67) == nil)
    }

    /// Recorded from Universal Control by tormix, on a Quantum HD 8.
    @Test func textsAndColorsAreWhatUniversalControlSends() throws {
        let name = try #require(Control(.line(23), .name)), color = try #require(Control(.line(23), .color))
        #expect(Outgoing.setText(name, "Test13").encoded(to: 0x66)?.dropFirst(12)
            == hex("6c696e652f636832332f757365726e616d65 000000 54657374313300"))
        #expect(Outgoing.setColor(color, 0xFFF01CD2).encoded(to: 0x66)?.dropFirst(12)
            == hex("6c696e652f636832332f636f6c6f72 000000 d21cf0ff"))
    }

    @Test func refusesTheWrongKindOfValue() throws {
        let name = try #require(Control(.line(1), .name)), color = try #require(Control(.main, .color))
        #expect(Outgoing.set(name, 1).encoded(to: 0x67) == nil && Outgoing.set(color, 1).encoded(to: 0x67) == nil)
        #expect(Outgoing.setText(.mute, "a").encoded(to: 0x67) == nil && Outgoing.setColor(.mixer, 0).encoded(to: 0x67) == nil)
        #expect(Outgoing.setText(name, "a\0b").encoded(to: 0x67) == nil)
        #expect(Outgoing.setText(name, String(repeating: "a", count: 33)).encoded(to: 0x67) == nil)
    }

    /// Safety: exactly the paths the app can write, spelled out here on purpose.
    @Test func onlyTheMixerCanBeWritten() {
        var paths: Set = ["global/mixerMode"]
        for n in 1...26 {
            for key in ["volume", "mute", "solo", "pan", "stereopan", "link", "aux1", "aux2", "aux3", "aux4", "username", "icon_id", "color"] {
                paths.insert("line/ch\(n)/\(key)")
            }
        }
        for output in ["aux/ch1", "aux/ch2", "aux/ch3", "aux/ch4", "main/ch1"] {
            for key in ["volume", "mute", "mono", "username", "icon_id", "color"] { paths.insert("\(output)/\(key)") }
        }
        #expect(Set(Control.all.map(\.rawValue)) == paths && Control.all.count == paths.count)
        for path in ["global/msdEnabled", "line/ch27/mute", "line/ch1/mono", "main/ch1/solo", "aux/ch5/mute", "line/ch1/chnum", ""] {
            #expect(Control(rawValue: path) == nil)
        }
        #expect(Control(.line(27), .mute) == nil && Control(.main, .pan) == nil)
    }
}

@Suite("Incoming messages")
struct IncomingTests {
    @Test func readsTheStateTree() throws {
        let json = #"{"id":"Synchronize","children":{"global":{"values":{"mixerMode":1.0,"buildNumber":"v1"}},"main":{"children":{"ch1":{"values":{"mute":0.0,"volume":0.735}}}}}}"#
        let deflated = try (Data(json.utf8) as NSData).compressed(using: .zlib) as Data
        let payload = hex("00000000 789c") + deflated + hex("00000000")
        #expect(Incoming(Message(code: "ZM", from: 0, to: 0, payload: payload))
            == .state(["global/mixerMode": 1, "main/ch1/mute": 0, "main/ch1/volume": 0.735], texts: ["global/buildNumber": "v1"]))
    }

    @Test func readsAChange() {
        let payload = Data("main/ch1/mute".utf8) + hex("000000 0000803f")
        #expect(Incoming(Message(code: "PV", from: 0, to: 0, payload: payload)) == .change(path: "main/ch1/mute", value: 1))
    }

    @Test func readsTextsAndColors() {
        let name = Data("line/ch1/username".utf8) + hex("000000 4b69636b 00")
        #expect(Incoming(Message(code: "PS", from: 0, to: 0, payload: name)) == .text(path: "line/ch1/username", value: "Kick"))
        let color = Data("line/ch1/color".utf8) + hex("000000 38fc2aff")
        #expect(Incoming(Message(code: "PC", from: 0, to: 0, payload: color)) == .change(path: "line/ch1/color", value: 0xFF2AFC38))
    }

    @Test(arguments: ["", "00", "6162", "616200", "6162000000 0000"])
    func ignoresBrokenChanges(payload: String) {
        #expect(Incoming(Message(code: "PV", from: 0, to: 0, payload: hex(payload))) == nil)
    }

    @Test func ignoresABrokenState() {
        #expect(Incoming(Message(code: "ZM", from: 0, to: 0, payload: hex("00000000 789c 010203"))) == nil)
        #expect(Incoming(Message(code: "ZM", from: 0, to: 0, payload: Data())) == nil)
    }
}

@Suite("Meter packets")
struct PacketTests {
    /// 36 values and the section table sent by the card.
    func meters(left: String, right: String) -> Data {
        hex("55430001 bbc1 4d53 6700 6a00 6c65766c 0000 2400") + Data(count: 68) + hex(left + right)
            + hex("03 0000 0000 1a00 0400 1a00 0800 0700 2200 0200")
    }

    @Test func readsTheMainPeaks() {
        let packet = meters(left: "ffff", right: "0000")
        #expect(packet.count == 111)  // as the real ones
        let peaks = Peaks(packet: packet)
        #expect(peaks?.main == StereoPeaks(left: 1, right: 0))
        #expect(peaks?.line(26) == 0 && peaks?.output(4) == StereoPeaks(left: 0, right: 0))
    }

    @Test func survivesTruncatedPackets() {
        let packet = meters(left: "ffff", right: "0000")
        for length in 0..<packet.count { #expect(Peaks(packet: packet.prefix(length)) == nil) }
    }
}

@Suite("Fader scale")
struct FaderScaleTests {
    /// Measured on the LT 16 (tools/fader_scale.py).
    @Test(arguments: [(0.6, -5.094), (0.5135, -8.36), (0.4, -15.526), (0.2, -31.316), (0.735, 0)] as [(Float, Double)])
    func agreesWithTheCard(position: Float, decibels: Double) {
        #expect(abs(FaderScale.decibels(at: position) - decibels) < 0.03)
    }

    @Test func goesThereAndBack() {
        for i in 1...100 {
            let x = Float(i) / 100
            #expect(abs(FaderScale.position(of: FaderScale.decibels(at: x)) - x) < 1e-5)
        }
    }

    @Test func limits() {
        #expect(FaderScale.decibels(at: 0) == -96)
        #expect(FaderScale.decibels(at: 1) == 10)
        #expect(FaderScale.decibels(at: .nan) == -96)
        #expect(FaderScale.position(of: 0) == 0.735)
        #expect(FaderScale.position(of: -200) == 0)
        #expect(FaderScale.position(of: 50) == 1)
    }
}
