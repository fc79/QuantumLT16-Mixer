// Imitates the part of ucdaemon the app uses, on loopback only: state,
// echo of the changes, meters. For tests and for trying the app
// without the card (see `QUANTUM_FAKE` in the app).

import DaemonLink
import Foundation
import UCNetCore

public final class FakeDaemon: @unchecked Sendable {
    public static let device: UInt16 = 0x67

    /// Used on `queue` only.
    private final class Client: @unchecked Sendable {
        var channel: Channel?
        var decoder = MessageDecoder()
        var subscribed = false
        var meterPort: UInt16?
    }

    private let queue = DispatchQueue(label: "FakeDaemon")
    private let output = Socket.udp()!
    private var listener: Socket?
    private var port: UInt16 = 0
    private var clients: [Client] = []
    private var timers: [DispatchSourceTimer] = []
    private var state: [String: Double]
    private var writes: [String] = []
    private var confirms = true
    private var isListed = true
    private var started = Date()

    public init() {
        state = ["global/mixerMode": 1, "main/ch1/mute": 0, "main/ch1/mono": 0, "main/ch1/volume": 0.735]
        for i in 1...26 {
            state["line/ch\(i)/mute"] = 0
            state["line/ch\(i)/volume"] = 0.735
        }
    }

    public func start() {
        queue.sync {
            guard let socket = Socket.listen() else { return }
            port = socket.port
            listener = socket
            let accept = DispatchSource.makeTimerSource(queue: queue)
            accept.schedule(deadline: .now(), repeating: 0.01)
            accept.setEventHandler { [weak self] in
                while let new = socket.accept() { self?.add(new) }
            }
            let meters = DispatchSource.makeTimerSource(queue: queue)
            meters.schedule(deadline: .now(), repeating: 0.01)
            meters.setEventHandler { [weak self] in self?.sendMeters() }
            timers = [accept, meters]
            timers.forEach { $0.resume() }
        }
    }

    public func stop() {
        queue.sync {
            timers.forEach { $0.cancel() }
            timers = []
            listener = nil
            clients = []
        }
    }

    /// Where it can be reached.
    public var endpoint: Endpoint { queue.sync { Endpoint(port: port, device: Self.device) } }
    /// Every write received, as "path=value".
    public var received: [String] { queue.sync { writes } }
    public var clientCount: Int { queue.sync { clients.count } }
    public func setConfirms(_ on: Bool) { queue.sync { confirms = on } }
    /// For `LinkSettings.findPorts`.
    public var ports: [UInt16] { queue.sync { isListed && listener != nil ? [port] : [] } }
    public func setListed(_ on: Bool) { queue.sync { isListed = on } }
    public func remove(_ path: String) { queue.sync { state[path] = nil } }
    public func dropConnections() { queue.sync { clients = [] } }

    /// A change made elsewhere: Universal Control, or the Direct button.
    public func change(_ path: String, to value: Double) {
        queue.sync {
            state[path] = value
            broadcast(path, value)
        }
    }

    private func add(_ socket: Socket) {
        let client = Client()
        client.channel = Channel(socket, on: queue) { [weak self, weak client] read in
            guard let self, let client else { return }
            switch read {
            case .data(let data): client.decoder.feed(data).forEach { self.handle($0, from: client) }
            case .closed: self.clients.removeAll { $0 === client }
            case .nothing: break
            }
        }
        clients.append(client)
    }

    private func handle(_ message: Message, from client: Client) {
        guard message.to == Self.device else { return }  // as the real one: silence
        switch message.code {
        case "UM":
            client.meterPort = message.payload.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self)) }
        case "JM" where message.payload.range(of: Data("\"Subscribe\"".utf8)) != nil:
            client.subscribed = true
            send("ZM", stateMessage(), to: client)
        case "PV":
            guard case .change(let path, let value)? = Incoming(message) else { return }
            writes.append("\(path)=\(Float(value))")
            guard confirms else { return }
            // The real one takes up to 50 ms: later writes overtake the echo.
            queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.state[path] = value
                self?.broadcast(path, value)
            }
        default:
            break
        }
    }

    private func broadcast(_ path: String, _ value: Double) {
        let bits = Float(value).bitPattern
        let payload = Data(path.utf8) + Data([0, 0, 0]) + withUnsafeBytes(of: bits.littleEndian) { Data($0) }
        for client in clients where client.subscribed { send("PV", payload, to: client) }
    }

    private func send(_ code: String, _ payload: Data, to client: Client) {
        _ = client.channel?.socket.send(Message.encode(code: code, from: Self.device, to: 0x6A, payload: payload))
    }

    private func stateMessage() -> Data {
        var children: [String: [String: [String: Double]]] = [:]  // group -> channel -> key
        var global: [String: Double] = [:]
        for (path, value) in state {
            let parts = path.split(separator: "/").map(String.init)
            if parts.count == 2 { global[parts[1]] = value } else { children[parts[0], default: [:]][parts[1], default: [:]][parts[2]] = value }
        }
        var tree: [String: Any] = children.mapValues { ["children": $0.mapValues { ["values": $0] }] }
        tree["global"] = ["values": global]
        let json = try! JSONSerialization.data(withJSONObject: ["id": "Synchronize", "children": tree])
        return Data([0, 0, 0, 0, 0x78, 0x9C]) + (try! (json as NSData).compressed(using: .zlib) as Data)
    }

    /// Simulated music, after fader and mute.
    private func sendMeters() {
        let t = Date().timeIntervalSince(started)
        // The card's meters keep running with the mixer off. That mute and
        // fader do not count then is an assumption.
        let gain = state["global/mixerMode"] == 0 ? 1 : state["main/ch1/mute"] == 1 ? 0 : pow(10, FaderScale.decibels(at: Float(state["main/ch1/volume"] ?? 0)) / 20)
        let beat = pow(10, (-22 + 14 * exp(-t.truncatingRemainder(dividingBy: 0.5) / 0.13)) / 20) * gain
        func raw(_ x: Double) -> Data { withUnsafeBytes(of: UInt16(min(65535, x * 65535)).littleEndian) { Data($0) } }
        let body = Data(count: 6) + Data([36, 0]) + Data(count: 68) + raw(beat) + raw(beat * 0.8)
            + Data([3, 0, 0, 0, 0, 26, 0, 4, 0, 26, 0, 8, 0, 7, 0, 34, 0, 2, 0])
        let packet = Message.encode(code: "MS", from: Self.device, to: 0x6A, payload: body)
        for client in clients { if let port = client.meterPort { output.send(packet, toLocalPort: port) } }
    }
}
