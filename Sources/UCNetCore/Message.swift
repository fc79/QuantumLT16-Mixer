// UCNet framing, as spoken between Universal Control and ucdaemon:
//
//   "UC" 00 01 | size u16 LE | code, 2 ASCII | from u16 LE | to u16 LE | payload
//   size = 6 + payload length
//
// Based on https://github.com/jpfaria/quantum-hd8 (MIT, see
// THIRD_PARTY_NOTICES.md), checked on a Quantum LT 16.

import Foundation

/// A complete message received from the daemon.
public struct Message: Equatable, Sendable {
    public let code: String
    /// Session addresses.
    public let from: UInt16
    public let to: UInt16
    public let payload: Data

    static let magic = Data([0x55, 0x43, 0x00, 0x01])

    package static func encode(code: String, from: UInt16, to: UInt16, payload: Data) -> Data {
        var data = magic
        data.appendLE(UInt16(6 + payload.count))
        data.append(contentsOf: code.utf8)
        data.appendLE(from)
        data.appendLE(to)
        data.append(payload)
        return data
    }
}

/// Cuts the TCP byte stream into messages; bytes outside a message are dropped.
public struct MessageDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func feed(_ data: Data) -> [Message] {
        buffer.append(data)
        var messages: [Message] = []
        while let start = buffer.range(of: Message.magic) {
            // Data keeps its indices when cut: rebase it to 0.
            buffer = Data(buffer[start.lowerBound...])
            guard buffer.count >= 6 else { return messages }
            let size = Int(buffer.u16LE(at: 4))
            guard buffer.count >= 6 + size else { return messages }
            let body = Data(buffer[6..<(6 + size)])
            buffer = Data(buffer[(6 + size)...])
            guard size >= 6, let code = String(bytes: body[0..<2], encoding: .ascii) else { continue }
            messages.append(Message(code: code, from: body.u16LE(at: 2), to: body.u16LE(at: 4), payload: Data(body[6...])))
        }
        // The magic may be split across two reads.
        buffer = Data(buffer.suffix(Message.magic.count - 1))
        return messages
    }
}

extension Data {
    /// Offsets are relative to the start; the caller checks the bounds.
    func u16LE(at offset: Int) -> UInt16 {
        let i = startIndex + offset
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }

    func floatLE(at offset: Int) -> Float {
        Float(bitPattern: u32LE(at: offset))
    }

    func u32LE(at offset: Int) -> UInt32 {
        UInt32(u16LE(at: offset)) | UInt32(u16LE(at: offset + 2)) << 16
    }

    mutating func appendLE(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    mutating func appendLE(_ value: UInt32) {
        appendLE(UInt16(truncatingIfNeeded: value))
        appendLE(UInt16(truncatingIfNeeded: value >> 16))
    }
}
