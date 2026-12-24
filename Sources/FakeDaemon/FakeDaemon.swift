// Imitates the part of ucdaemon the app uses, on loopback only: state,
// echo of the changes, meters. For tests and for trying the app
// without the card (see `QUANTUM_FAKE` in the app).
//
// The first state is that of a real LT 16. How linked channels follow each
// other, and the silence after a value that changes nothing, are what others
// saw on a Quantum HD 8 (tormix, quantum-hd8): not checked on an LT 16.

import DaemonLink
import Foundation
import UCNetCore
import os

/// The USB cable of the pretend card.
public final class FakeCable: Sendable {
    private final class Watcher: Sendable {
        let call: @Sendable (Bool) -> Void
        init(_ call: @escaping @Sendable (Bool) -> Void) { self.call = call }
    }
    private struct Weak: Sendable { weak var watcher: Watcher? }
    private let state = OSAllocatedUnfairLock<(isPlugged: Bool, watchers: [Weak])>(initialState: (true, []))

    public init() {}

    public func setPlugged(_ isPlugged: Bool) {
        let watchers = state.withLock { state in
            state.isPlugged = isPlugged
            return state.watchers.compactMap(\.watcher)
        }
        watchers.forEach { $0.call(isPlugged) }
    }

    /// For `LinkSettings.watchCard`.
    @Sendable public func watch(on queue: DispatchQueue, changed: @escaping @Sendable (Bool) -> Void) -> AnyObject {
        let watcher = Watcher { isPlugged in queue.async { changed(isPlugged) } }
        let isPlugged = state.withLock { state in
            state.watchers.append(Weak(watcher: watcher))
            return state.isPlugged
        }
        changed(isPlugged)
        return watcher
    }
}

public final class FakeDaemon: @unchecked Sendable {
    public static let device: UInt16 = 0x67
    public let cable = FakeCable()

    /// Used on `queue` only.
    private final class Client: @unchecked Sendable {
        var channel: SocketChannel?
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
    private var texts: [String: String]
    private var writes: [String] = []
    private var confirms = true
    private var isListed = true
    private var started = Date()

    public init() {
        (state, texts) = Self.lt16()
    }

    /// An LT 16 as read on 24 December 2026.
    private static func lt16() -> ([String: Double], [String: String]) {
        var state: [String: Double] = ["global/mixerMode": 1, "global/msdEnabled": 1]
        var texts = ["global/buildNumber": "v1.01"]
        func add(_ channel: Channel, _ label: String, _ values: [String: Double]) {
            for (key, value) in values.merging(["mute": 0, "volume": 0.735, "color": 0, "clip": 0, "disabled": 0], uniquingKeysWith: { a, _ in a }) {
                state["\(channel.path)/\(key)"] = value
            }
            texts["\(channel.path)/chnum"] = label
            texts["\(channel.path)/username"] = label
            texts["\(channel.path)/icon_id"] = ""
        }
        let colors: [Double] = [0xFFF01F11, 0xFF1CF0D7, 0xFF1CF0D7, 0xFF1CF0D7, 0xFF2AFC38, 0xFF29C731, 0xFF3E914C, 0xFF306836]
        for n in 1...26 {
            let isLinked = n > 8, isLeft = n % 2 == 1
            var values: [String: Double] = [
                "solo": 0, "pan": isLinked ? (isLeft ? 0 : 1) : 0.5, "stereopan": isLinked ? 1 : 0, "link": isLinked ? 1 : 0,
                // Not always the left one.
                "linkmaster": isLinked && isLeft == (n > 16) ? 1 : 0,
                "aux1": 0, "aux2": 0, "aux3": 0, "aux4": 0,
            ]
            if n <= 16 { values["color"] = colors[(n - 1) / 2] }
            if n > 18 { values["volume"] = 0 }
            switch n {
            case 17, 18: values["aux4"] = 0.5135
            case 19...26: values["aux\((n - 17) / 2)"] = 0.735
            default: break
            }
            add(.line(n), n <= 16 ? "In  \(n)" : n <= 24 ? "USB  \(n - 16)" : isLeft ? "Virtual L" : "Virtual R", values)
        }
        for (n, label) in ["Out  3/4", "Out  5/6", "Out  7/8", "Loopback  1"].enumerated() { add(.output(n + 1), label, ["mono": 0]) }
        add(.main, "Main L/R", ["mono": 0])
        for (n, icon) in ["guitars/electric", "guitars/bass", "vocals/microphone", "keyboards/synth"].enumerated() {
            texts["line/ch\(n + 1)/icon_id"] = icon
        }
        return (state, texts)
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
    /// Subscribers without a meter port: the real daemon's memory grows with them.
    public var clientsWithoutMeterPort: Int { queue.sync { clients.count { $0.subscribed && $0.meterPort == nil } } }
    public func setConfirms(_ on: Bool) { queue.sync { confirms = on } }
    /// For `LinkSettings.findPorts`.
    public var ports: [UInt16] { queue.sync { isListed && listener != nil ? [port] : [] } }
    public func setListed(_ on: Bool) { queue.sync { isListed = on } }
    public func remove(_ path: String) { queue.sync { state[path] = nil } }
    public func dropConnections() { queue.sync { clients = [] } }

    /// As after 6 seconds without a keep-alive: the connections stay open, silent.
    public func loseSubscriptions() {
        queue.sync {
            let json = Data(#"{"id": "SubscriptionLost"}"#.utf8)
            for client in clients where client.subscribed {
                send("JM", withUnsafeBytes(of: UInt32(json.count).littleEndian) { Data($0) } + json, to: client)
                client.subscribed = false
            }
        }
    }

    /// A change made elsewhere: Universal Control, or the Direct button.
    public func change(_ path: String, to value: Double) {
        queue.sync {
            state[path] = value
            broadcast(path)
        }
    }

    public func value(_ path: String) -> Double? { queue.sync { state[path] } }
    public func text(_ path: String) -> String? { queue.sync { texts[path] } }

    private func add(_ socket: Socket) {
        let client = Client()
        client.channel = SocketChannel(socket, on: queue) { [weak self, weak client] read in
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
        case "PV", "PC", "PS":
            guard let change = Incoming(message) else { return }
            switch change {
            case .change(let path, let value): writes.append("\(path)=" + (message.code == "PC" ? "\(UInt32(value))" : "\(Float(value))"))
            case .text(let path, let value): writes.append("\(path)=\(value)")
            case .state, .subscriptionLost: return
            }
            guard confirms else { return }
            // The real one takes up to 50 ms: later writes overtake the echo.
            queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.apply(change) }
        default:
            break
        }
    }

    private func apply(_ change: Incoming) {
        switch change {
        case .change(let path, let value):
            for (path, value) in consequences(path, value) where state[path] != value {
                state[path] = value
                broadcast(path)
            }
        case .text(let path, let value):
            for path in path.hasSuffix("/icon_id") ? [path, partner(of: path)].compactMap({ $0 }) : [path] where texts[path] != value {
                texts[path] = value
                broadcast(path)
            }
        case .state, .subscriptionLost:
            break
        }
    }

    /// The same parameter of the other channel of a linked pair.
    private func partner(of path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 3, parts[0] == "line", let n = Int(parts[1].dropFirst(2)), state["line/ch\(n)/link"] == 1 else { return nil }
        return "line/ch\(n % 2 == 1 ? n + 1 : n - 1)/\(parts[2])"
    }

    private func consequences(_ path: String, _ value: Double) -> [(String, Double)] {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.first == "line", let n = Int(parts[1].dropFirst(2)) else { return [(path, value)] }
        let left = "line/ch\(n - (n + 1) % 2)/", right = "line/ch\(n + n % 2)/"
        if parts[2] == "link" {
            guard value == 1 else { return [(left + "link", 0), (right + "link", 0), (left + "linkmaster", 0), (right + "linkmaster", 0)] }
            let mute = state["line/ch\(n)/mute"] ?? 0
            return [(left + "link", 1), (right + "link", 1), ("line/ch\(n)/linkmaster", 1), (left + "pan", 0), (right + "pan", 1),
                    (left + "stereopan", 1), (right + "stereopan", 1), (left + "mute", mute), (right + "mute", mute)]
        }
        let isShared = parts[2] != "pan"
        return [(path, value)] + (isShared ? partner(of: path).map { [($0, value)] } ?? [] : [])
    }

    private func broadcast(_ path: String) {
        let code: String, bytes: Data
        if let text = texts[path] {
            (code, bytes) = ("PS", Data(text.utf8) + [0])
        } else if path.hasSuffix("/color") {
            (code, bytes) = ("PC", withUnsafeBytes(of: UInt32(state[path] ?? 0).littleEndian) { Data($0) })
        } else {
            (code, bytes) = ("PV", withUnsafeBytes(of: Float(state[path] ?? 0).bitPattern.littleEndian) { Data($0) })
        }
        let payload = Data(path.utf8) + Data([0, 0, 0]) + bytes
        for client in clients where client.subscribed { send(code, payload, to: client) }
    }

    private func send(_ code: String, _ payload: Data, to client: Client) {
        _ = client.channel?.socket.send(Message.encode(code: code, from: Self.device, to: 0x6A, payload: payload))
    }

    private func stateMessage() -> Data {
        var children: [String: [String: [String: Any]]] = [:]  // group -> channel -> key
        var global: [String: Any] = [:]
        for (path, value) in state.mapValues({ $0 as Any }).merging(texts, uniquingKeysWith: { a, _ in a }) {
            let parts = path.split(separator: "/").map(String.init)
            if parts.count == 2 { global[parts[1]] = value } else { children[parts[0], default: [:]][parts[1], default: [:]][parts[2]] = value }
        }
        var tree: [String: Any] = children.mapValues { ["children": $0.mapValues { ["values": $0] }] }
        tree["global"] = ["values": global]
        let json = try! JSONSerialization.data(withJSONObject: ["id": "Synchronize", "children": tree])
        return Data([0, 0, 0, 0, 0x78, 0x9C]) + (try! (json as NSData).compressed(using: .zlib) as Data)
    }

    /// Simulated: music from the Mac (USB 1/2), a voice and a guitar.
    private func sendMeters() {
        let t = Date().timeIntervalSince(started)
        func value(_ path: String) -> Double { state[path] ?? 0 }
        func gain(_ path: String) -> Double { pow(10, FaderScale.decibels(at: Float(value(path))) / 20) }
        func beat(_ loud: Double, every period: Double) -> Double {
            pow(10, (loud - 14 + 14 * exp(-t.truncatingRemainder(dividingBy: period) / 0.13)) / 20)
        }
        var lines = [Double](repeating: 0, count: 26)
        lines[0] = beat(-14, every: 0.75)
        lines[2] = beat(-20, every: 1.3)
        lines[16] = beat(-8, every: 0.5)
        lines[17] = lines[16] * 0.8
        // The card's meters keep running with the mixer off. That mute and
        // fader do not count then is an assumption.
        let isOn = value("global/mixerMode") != 0
        let hasSolo = (1...26).contains { value("line/ch\($0)/solo") == 1 }
        func mix(_ level: String, output: String, solo: Bool) -> [Double] {
            guard isOn else { return [lines[16], lines[17]] }
            var sum = [0.0, 0.0]
            for n in 1...26 where lines[n - 1] > 0 && value("line/ch\(n)/mute") == 0 && !(solo && hasSolo && value("line/ch\(n)/solo") == 0) {
                let pan = value("line/ch\(n)/pan"), level = lines[n - 1] * gain("line/ch\(n)/\(level)")
                sum[0] += level * min(1, 2 - 2 * pan) * 0.9
                sum[1] += level * min(1, 2 * pan) * 0.9
            }
            let isMuted = value("\(output)/mute") == 1
            return sum.map { isMuted ? 0 : $0 * gain("\(output)/volume") }
        }
        let values = lines + (1...4).flatMap { mix("aux\($0)", output: "aux/ch\($0)", solo: false) } + mix("volume", output: "main/ch1", solo: true)
        let body = Data(count: 6) + Data([36, 0]) + values.reduce(into: Data()) { data, x in
            withUnsafeBytes(of: UInt16(min(65535, x * 65535)).littleEndian) { data.append(contentsOf: $0) }
        } + Data([3, 0, 0, 0, 0, 26, 0, 4, 0, 26, 0, 8, 0, 7, 0, 34, 0, 2, 0])
        let packet = Message.encode(code: "MS", from: Self.device, to: 0x6A, payload: body)
        for client in clients { if let port = client.meterPort { output.send(packet, toLocalPort: port) } }
    }
}
