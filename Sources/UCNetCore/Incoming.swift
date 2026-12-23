// What the app understands of the daemon's messages.

import Foundation

public enum Incoming: Equatable, Sendable {
    /// The whole parameter tree: path -> number (texts are left out).
    case state([String: Double])
    case change(path: String, value: Double)

    /// Nil for messages the app does not need, or cannot read.
    public init?(_ message: Message) {
        switch message.code {
        case "ZM":
            guard let values = Self.tree(message.payload) else { return nil }
            self = .state(values)
        case "PV", "PL":
            // path, 0, two bytes, float32 LE (PL: then a list of labels)
            let payload = message.payload
            guard let end = payload.firstIndex(of: 0), end + 7 <= payload.endIndex,
                  let path = String(bytes: payload[..<end], encoding: .utf8) else { return nil }
            let value = payload.floatLE(at: end - payload.startIndex + 3)
            guard value.isFinite else { return nil }
            self = .change(path: path, value: Double(value))
        default:
            return nil
        }
    }

    private static func tree(_ payload: Data) -> [String: Double]? {
        // 4 bytes, then a zlib stream; NSData wants it without the 2-byte header.
        guard payload.count > 6,
              let json = try? (Data(payload.dropFirst(6)) as NSData).decompressed(using: .zlib) as Data,
              let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              root["id"] as? String == "Synchronize" else { return nil }
        var values: [String: Double] = [:]
        func walk(_ node: [String: Any], _ prefix: String) {
            for (key, value) in node["values"] as? [String: Any] ?? [:] {
                if let number = value as? NSNumber { values[prefix + key] = number.doubleValue }
            }
            for (key, child) in node["children"] as? [String: Any] ?? [:] {
                if let child = child as? [String: Any] { walk(child, prefix + key + "/") }
            }
        }
        walk(root, "")
        return values
    }
}

/// The daemon's periodic UDP broadcast: where the card can be reached.
public struct Announcement: Equatable, Sendable {
    public let port: UInt16
    public let device: UInt16

    public init(port: UInt16, device: UInt16) {
        self.port = port
        self.device = device
    }

    /// Nil unless it announces a Quantum LT 16.
    public init?(packet: Data) {
        guard packet.count >= 12, packet.starts(with: Message.magic),
              packet.dropFirst(6).starts(with: Data("DA".utf8)),
              packet.range(of: Data("Quantum LT 16/".utf8)) != nil else { return nil }
        // In this message the "size" field carries the TCP port instead.
        self.init(port: packet.u16LE(at: 4), device: packet.u16LE(at: 8))
        guard port != 0 else { return nil }
    }
}

/// Peaks of the main output, linear 0...1.
public struct MainPeaks: Equatable, Sendable {
    public var left: Float
    public var right: Float

    public init(left: Float, right: Float) {
        self.left = left
        self.right = right
    }

    /// From a meter packet: count u16 LE at byte 18, the peaks u16 LE, then the
    /// number of sections (1 byte) and for each one its id, offset and count
    /// (u16 LE). Section 7 is the main output.
    public init?(packet: Data) {
        guard packet.count >= 20, packet.starts(with: Message.magic),
              packet.dropFirst(6).starts(with: Data("MS".utf8)) else { return nil }
        let count = Int(packet.u16LE(at: 18))
        let table = 20 + 2 * count
        guard packet.count > table else { return nil }
        for section in 0..<Int(packet[packet.startIndex + table]) {
            let entry = table + 1 + 6 * section
            guard entry + 6 <= packet.count else { return nil }
            guard packet.u16LE(at: entry) == 7 else { continue }
            let offset = Int(packet.u16LE(at: entry + 2))
            guard packet.u16LE(at: entry + 4) == 2, offset + 2 <= count else { return nil }
            self.init(left: Float(packet.u16LE(at: 20 + 2 * offset)) / 65535,
                      right: Float(packet.u16LE(at: 22 + 2 * offset)) / 65535)
            return
        }
        return nil
    }
}
