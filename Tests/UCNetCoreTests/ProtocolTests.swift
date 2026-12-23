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

    /// Safety: the paths the app can write.
    @Test func onlyFourControls() {
        #expect(Set(Control.allCases.map(\.rawValue))
            == ["main/ch1/volume", "main/ch1/mute", "main/ch1/mono", "global/mixerMode"])
    }
}

@Suite("Incoming messages")
struct IncomingTests {
    @Test func readsTheStateTree() throws {
        let json = #"{"id":"Synchronize","children":{"global":{"values":{"mixerMode":1.0,"buildNumber":"v1"}},"main":{"children":{"ch1":{"values":{"mute":0.0,"volume":0.735}}}}}}"#
        let deflated = try (Data(json.utf8) as NSData).compressed(using: .zlib) as Data
        let payload = hex("00000000 789c") + deflated + hex("00000000")
        #expect(Incoming(Message(code: "ZM", payload: payload))
            == .state(["global/mixerMode": 1, "main/ch1/mute": 0, "main/ch1/volume": 0.735]))
    }

    @Test func readsAChange() {
        let payload = Data("main/ch1/mute".utf8) + hex("000000 0000803f")
        #expect(Incoming(Message(code: "PV", payload: payload)) == .change(path: "main/ch1/mute", value: 1))
    }

    @Test(arguments: ["", "00", "6162", "616200", "6162000000 0000"])
    func ignoresBrokenChanges(payload: String) {
        #expect(Incoming(Message(code: "PV", payload: hex(payload))) == nil)
    }

    @Test func ignoresABrokenState() {
        #expect(Incoming(Message(code: "ZM", payload: hex("00000000 789c 010203"))) == nil)
        #expect(Incoming(Message(code: "ZM", payload: Data())) == nil)
    }
}

@Suite("UDP packets")
struct PacketTests {
    /// Start of a real announcement, with a made-up serial number.
    let announcement = hex("55430001 bbc1 4441 6700 0000 02000080 a69be7cbb8b0f34e9a31c0f290509067")
        + Data("Quantum LT 16/257\0AUD\0SERIAL\0\0".utf8)

    @Test func readsTheAnnouncement() {
        #expect(Announcement(packet: announcement) == Announcement(port: 49595, device: 0x67))
    }

    @Test func ignoresOtherDevices() {
        #expect(Announcement(packet: announcement.prefix(32) + Data("Quantum HD 8/771\0".utf8)) == nil)
        #expect(Announcement(packet: Data()) == nil)
    }

    /// 36 values and the section table sent by the card.
    func meters(left: String, right: String) -> Data {
        hex("55430001 bbc1 4d53 6700 6a00 6c65766c 0000 2400") + Data(count: 68) + hex(left + right)
            + hex("03 0000 0000 1a00 0400 1a00 0800 0700 2200 0200")
    }

    @Test func readsTheMainPeaks() {
        let packet = meters(left: "ffff", right: "0000")
        #expect(packet.count == 111)  // as the real ones
        #expect(MainPeaks(packet: packet) == MainPeaks(left: 1, right: 0))
    }

    @Test func survivesTruncatedPackets() {
        let packet = meters(left: "ffff", right: "0000")
        for length in 0..<packet.count { #expect(MainPeaks(packet: packet.prefix(length)) == nil) }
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
