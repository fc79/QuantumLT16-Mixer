// Everything the app is able to say to the daemon. SAFETY: this closed list is
// what keeps the app from touching anything else on the card. Never add preset,
// reset, firmware or generic parameter messages.

import Foundation

/// The only four parameters the app can write.
public enum Control: String, CaseIterable, Sendable {
    case volume = "main/ch1/volume"
    case mute = "main/ch1/mute"
    case mono = "main/ch1/mono"
    case mixer = "global/mixerMode"
}

public enum Outgoing: Equatable, Sendable {
    /// UDP port on which to receive the meters.
    case meterPort(UInt16)
    case subscribe(clientName: String)
    case unsubscribe
    case keepAlive
    /// Normalized value, 0...1.
    case set(Control, Float)

    private static let clientID: UInt16 = 0x6A

    /// Nil when the value is not a number in 0...1.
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
            guard value.isFinite, (0...1).contains(value) else { return nil }
            var payload = Data(control.rawValue.utf8)
            payload.append(contentsOf: [0, 0, 0])
            payload.appendLE(value.bitPattern)
            return Message.encode(code: "PV", from: Self.clientID, to: device, payload: payload)
        }
    }

    private static func json(_ object: [String: Any], to device: UInt16) -> Data? {
        guard let body = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys) else { return nil }
        var payload = Data()
        payload.appendLE(UInt32(body.count))
        payload.append(body)
        return Message.encode(code: "JM", from: clientID, to: device, payload: payload)
    }
}
