// Everything the app is able to say to the daemon. SAFETY: a closed list, like
// the parameters in Control.swift. Never add preset, reset, firmware or generic
// parameter messages.
//
// Texts (PS) and colors (PC): as Universal Control sends them to a Quantum HD 8,
// recorded by https://github.com/triangulatedas/tormix (GPL-3). Not yet tried on
// an LT 16.

import Foundation

public enum Outgoing: Equatable, Sendable {
    /// UDP port on which to receive the meters.
    case meterPort(UInt16)
    case subscribe(clientName: String)
    case unsubscribe
    case keepAlive
    /// Normalized value, 0...1.
    case set(Control, Float)
    case setText(Control, String)
    /// As in the state: 0xAABBGGRR, 0 for no color.
    case setColor(Control, UInt32)

    /// Bytes. The real limit is not known.
    public static let longestText = 32

    private static let clientID: UInt16 = 0x6A

    /// Nil when the value does not suit the parameter.
    public func encoded(to device: UInt16) -> Data? {
        switch self {
        case .meterPort(let port):
            var payload = Data()
            payload.appendLE(port)
            return Message.encode(code: "UM", from: 0, to: device, payload: payload)
        case .subscribe(let name):
            return Self.json([
                "id": "Subscribe", "clientName": name, "clientInternalName": "ucapp",
                "clientType": "Mac", "clientDescription": name, "clientIdentifier": name,
                "clientOptions": "", "clientEncoding": 23117,
            ], to: device)
        case .unsubscribe:
            return Self.json(["id": "Unsubscribe"], to: device)
        case .keepAlive:
            return Message.encode(code: "KA", from: Self.clientID, to: device, payload: Data())
        case .set(let control, let value):
            guard control.kind == .number, value.isFinite, (0...1).contains(value) else { return nil }
            return Self.parameter("PV", control, to: device) { $0.appendLE(value.bitPattern) }
        case .setText(let control, let text):
            guard control.kind == .text, text.utf8.count <= Self.longestText,
                  !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
            return Self.parameter("PS", control, to: device) { $0.append(contentsOf: Array(text.utf8) + [0]) }
        case .setColor(let control, let color):
            guard control.kind == .color else { return nil }
            return Self.parameter("PC", control, to: device) { $0.appendLE(color) }
        }
    }

    private static func parameter(_ code: String, _ control: Control, to device: UInt16, value: (inout Data) -> Void) -> Data {
        var payload = Data(control.rawValue.utf8)
        payload.append(contentsOf: [0, 0, 0])
        value(&payload)
        return Message.encode(code: code, from: clientID, to: device, payload: payload)
    }

    private static func json(_ object: [String: Any], to device: UInt16) -> Data? {
        guard let body = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys) else { return nil }
        var payload = Data()
        payload.appendLE(UInt32(body.count))
        payload.append(body)
        return Message.encode(code: "JM", from: clientID, to: device, payload: payload)
    }
}
