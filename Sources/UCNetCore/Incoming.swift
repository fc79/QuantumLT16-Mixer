// What the app understands of the daemon's messages.

import Foundation

public enum Incoming: Equatable, Sendable {
    /// The whole parameter tree: path -> number, path -> text.
    case state([String: Double], texts: [String: String])
    /// A color is a number too: 0xAABBGGRR.
    case change(path: String, value: Double)
    case text(path: String, value: String)
    /// No more changes will come: the daemon heard no keep-alive for 6 seconds.
    case subscriptionLost

    /// Nil for messages the app does not need, or cannot read.
    public init?(_ message: Message) {
        switch message.code {
        case "ZM":
            guard let (values, texts) = Self.tree(message.payload) else { return nil }
            self = .state(values, texts: texts)
        case "PV", "PL", "PC", "PS":
            // path, 0, two bytes, then: float32 LE (PL: and a list of labels),
            // or color u32 LE (PC), or text and 0 (PS)
            let payload = Data(message.payload)
            guard let end = payload.firstIndex(of: 0), end + 3 <= payload.count,
                  let path = String(bytes: payload[..<end], encoding: .utf8) else { return nil }
            let rest = Data(payload[(end + 3)...])
            if message.code == "PS" {
                guard let text = String(bytes: rest.prefix { $0 != 0 }, encoding: .utf8) else { return nil }
                self = .text(path: path, value: text)
                return
            }
            guard rest.count >= 4 else { return nil }
            let value = message.code == "PC" ? Double(rest.u32LE(at: 0)) : Double(rest.floatLE(at: 0))
            guard value.isFinite else { return nil }
            self = .change(path: path, value: value)
        case "JM" where message.payload.range(of: Data("\"SubscriptionLost\"".utf8)) != nil:
            self = .subscriptionLost
        default:
            return nil
        }
    }

    private static func tree(_ payload: Data) -> ([String: Double], [String: String])? {
        // 4 bytes, then a zlib stream; NSData wants it without the 2-byte header.
        guard payload.count > 6,
              let json = try? (Data(payload.dropFirst(6)) as NSData).decompressed(using: .zlib) as Data,
              let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              root["id"] as? String == "Synchronize" else { return nil }
        var values: [String: Double] = [:], texts: [String: String] = [:]
        func walk(_ node: [String: Any], _ prefix: String) {
            for (key, value) in node["values"] as? [String: Any] ?? [:] {
                if let number = value as? NSNumber { values[prefix + key] = number.doubleValue }
                if let text = value as? String { texts[prefix + key] = text }
            }
            for (key, child) in node["children"] as? [String: Any] ?? [:] {
                if let child = child as? [String: Any] { walk(child, prefix + key + "/") }
            }
        }
        walk(root, "")
        return (values, texts)
    }
}

/// Where the card can be reached: a TCP port on this Mac, and the card's
/// session address in the daemon. Both change when the daemon restarts.
public struct Endpoint: Equatable, Sendable {
    public let port: UInt16
    public let device: UInt16

    public init(port: UInt16, device: UInt16) {
        self.port = port
        self.device = device
    }
}

/// Two peaks, linear 0...1.
public struct StereoPeaks: Equatable, Sendable {
    public var left: Float
    public var right: Float

    public init(left: Float, right: Float) {
        self.left = left
        self.right = right
    }
}

/// The peaks of the whole mixer: inputs before their fader, then the outputs.
public struct Peaks: Equatable, Sendable {
    private var lines: [Float]
    private var outputs: [Float]
    public private(set) var main: StereoPeaks

    /// 1...26
    public func line(_ number: Int) -> Float { lines[number - 1] }
    /// 1...4
    public func output(_ number: Int) -> StereoPeaks {
        StereoPeaks(left: outputs[2 * number - 2], right: outputs[2 * number - 1])
    }

    /// Only inputs, by number; the others are silent.
    public init(lines: [Int: Float]) {
        self.lines = (1...Channel.lineCount).map { lines[$0] ?? 0 }
        outputs = Array(repeating: 0, count: 2 * Channel.outputCount)
        main = StereoPeaks(left: 0, right: 0)
    }

    /// The highest of the two, value by value.
    public mutating func merge(_ other: Peaks) {
        for i in lines.indices { lines[i] = max(lines[i], other.lines[i]) }
        for i in outputs.indices { outputs[i] = max(outputs[i], other.outputs[i]) }
        main = StereoPeaks(left: max(main.left, other.main.left), right: max(main.right, other.main.right))
    }

    /// From a meter packet: count u16 LE at byte 18, the peaks u16 LE, then the
    /// number of sections (1 byte) and for each one its id, offset and count
    /// (u16 LE). Sections: 0 inputs, 4 outputs, 7 main output.
    public init?(packet: Data) {
        guard packet.count >= 20, packet.starts(with: Message.magic),
              packet.dropFirst(6).starts(with: Data("MS".utf8)) else { return nil }
        let count = Int(packet.u16LE(at: 18))
        let table = 20 + 2 * count
        guard packet.count > table else { return nil }
        var sections: [UInt16: [Float]] = [:]
        for section in 0..<Int(packet[packet.startIndex + table]) {
            let entry = table + 1 + 6 * section
            guard entry + 6 <= packet.count else { return nil }
            let offset = Int(packet.u16LE(at: entry + 2)), length = Int(packet.u16LE(at: entry + 4))
            guard offset + length <= count else { return nil }
            sections[packet.u16LE(at: entry)] = (offset..<offset + length).map { Float(packet.u16LE(at: 20 + 2 * $0)) / 65535 }
        }
        guard let lines = sections[0], lines.count == Channel.lineCount,
              let outputs = sections[4], outputs.count == 2 * Channel.outputCount,
              let main = sections[7], main.count == 2 else { return nil }
        self.lines = lines
        self.outputs = outputs
        self.main = StereoPeaks(left: main[0], right: main[1])
    }
}
