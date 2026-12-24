// The link to ucdaemon: finds it, reads the state, follows the changes and
// reconnects by itself. It writes only when `set` is called, never at launch.
//
// Everything runs on one serial queue; events are delivered on it. Without the
// card nothing runs at all: macOS tells when it is plugged in.
//
// Meters use a second connection, open only while they are wanted: the daemon
// sends about 350 packets a second for as long as the connection lives.

import Foundation
import UCNetCore
import os

public enum LinkStatus: Equatable, Sendable {
    case searching
    case cardNotConnected
    case serviceMissing
    case serviceNotResponding
    /// The daemon answers, but without the controls we know.
    case unsupported
    case connected
}

public enum LinkEvent: Equatable, Sendable {
    case status(LinkStatus)
    /// Where the card answered: worth remembering for the next launch.
    case found(Endpoint)
    /// All the values, right before `.status(.connected)`.
    case state([String: Double], texts: [String: String])
    case change(path: String, value: Double)
    case text(path: String, value: String)
    /// The card did not confirm the last value sent.
    case notConfirmed(Control)
}

public struct LinkSettings: Sendable {
    public var findPorts: @Sendable () -> [UInt16] = { Mac.daemonPorts() }
    /// Tried first: skips the search when the daemon has not restarted.
    public var lastKnown: Endpoint?
    /// Says on the queue whether the card is plugged in: at once, then at every
    /// change, for as long as the result lives.
    public var watchCard: @Sendable (DispatchQueue, @escaping @Sendable (Bool) -> Void) -> AnyObject = { CardWatcher(on: $0, changed: $1) }
    public var isServiceInstalled: @Sendable () -> Bool = { Mac.isServiceInstalled() }
    /// Pace of keep-alives and checks.
    public var tick: TimeInterval = 1
    /// Ticks without an answer before saying so (the search goes on).
    public var ticksToGiveUp = 12
    public var answerTimeout: TimeInterval = 1
    /// Pause between groups of addresses during a search.
    public var searchPace: TimeInterval = 0.2
    public var confirmTimeout: TimeInterval = 1

    public init() {}
}

public final class DaemonLink: @unchecked Sendable {
    private let settings: LinkSettings
    private let onEvent: @Sendable (LinkEvent) -> Void
    private let queue = DispatchQueue(label: "Quantum.DaemonLink", qos: .userInitiated)
    private let log = Logger(subsystem: "com.federicociapi.Quantum", category: "link")

    // Confined to `queue`.
    private var cardWatcher: AnyObject?
    /// Runs only with the card plugged in.
    private var timer: DispatchSourceTimer?
    private var status: LinkStatus?
    private var search: SocketChannel?
    private var searchDecoder = MessageDecoder()
    private var control: SocketChannel?
    private var decoder = MessageDecoder()
    private var endpoint: Endpoint?
    private var lastKnown: Endpoint?
    private var ticksSearching = 0
    private var pending: [Control: (value: Value, id: Int)] = [:]
    /// The last values received.
    private var numbers: [String: Double] = [:]
    private var texts: [String: String] = [:]
    private var lastID = 0
    private var wantsMeters = false
    private var meterControl: SocketChannel?
    private var meterInput: SocketChannel?

    private let peaks = OSAllocatedUnfairLock<Peaks?>(initialState: nil)

    public init(settings: LinkSettings = LinkSettings(), onEvent: @escaping @Sendable (LinkEvent) -> Void) {
        self.settings = settings
        self.onEvent = onEvent
        lastKnown = settings.lastKnown
    }

    public func start() {
        queue.async { [self] in
            guard cardWatcher == nil else { return }
            cardWatcher = settings.watchCard(queue) { [weak self] in self?.cardChanged(isPresent: $0) }
        }
    }

    private func cardChanged(isPresent: Bool) {
        guard isPresent else {
            timer?.cancel()
            timer = nil
            disconnect()
            ticksSearching = 0
            return report(.cardNotConnected)
        }
        guard timer == nil else { return }
        if status == .cardNotConnected { report(.searching) }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: settings.tick, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    /// Returns once the daemon has been told.
    public func stop() {
        queue.sync {
            cardWatcher = nil
            timer?.cancel()
            timer = nil
            disconnect()
            status = nil
        }
    }

    /// Starts searching again at once.
    public func retry() {
        queue.async { [self] in
            guard timer != nil, control == nil || status != .connected else { return }
            disconnect()
            report(.searching)
            tick()
        }
    }

    public enum Value: Equatable, Sendable {
        /// 0...1
        case number(Float)
        case text(String)
        case color(UInt32)

        func message(for target: Control) -> Outgoing {
            switch self {
            case .number(let value): .set(target, value)
            case .text(let text): .setText(target, text)
            case .color(let color): .setColor(target, color)
            }
        }
    }

    /// Asks the card for a new value. The outcome is a `.change`, a `.text` or
    /// `.notConfirmed`.
    public func set(_ target: Control, to value: Value) {
        queue.async { [self] in
            guard status == .connected, let control, let endpoint,
                  let data = value.message(for: target).encoded(to: endpoint.device)
            else { return onEvent(.notConfirmed(target)) }
            lastID += 1
            let id = lastID
            pending[target] = (value, id)
            guard control.socket.send(data) else {
                log.error("Write failed")
                return lostConnection()
            }
            queue.asyncAfter(deadline: .now() + settings.confirmTimeout) { [weak self] in
                guard let self, self.pending[target]?.id == id else { return }
                self.pending[target] = nil
                // The daemon says nothing about a value it already has.
                guard self.has(value, target) else { return self.onEvent(.notConfirmed(target)) }
                let path = target.rawValue
                if let number = self.numbers[path] { self.onEvent(.change(path: path, value: number)) }
                if let text = self.texts[path] { self.onEvent(.text(path: path, value: text)) }
            }
        }
    }

    public func set(_ target: Control, to value: Float) { set(target, to: .number(value)) }

    private func has(_ value: Value, _ target: Control) -> Bool {
        switch value {
        case .number(let number): numbers[target.rawValue].map { abs($0 - Double(number)) < 0.006 } ?? false
        case .text(let text): texts[target.rawValue] == text
        case .color(let color): numbers[target.rawValue] == Double(color)
        }
    }

    public func setMetersEnabled(_ enabled: Bool) {
        queue.async { [self] in
            guard wantsMeters != enabled else { return }
            wantsMeters = enabled
            updateMeters()
        }
    }

    /// The highest peaks since the last call; nil if no packet has arrived.
    public func takePeaks() -> Peaks? {
        peaks.withLock { value in
            defer { value = nil }
            return value
        }
    }

    // MARK: Finding the daemon

    private func tick() {
        if let endpoint, let control, status == .connected {
            guard send(.keepAlive, on: control, to: endpoint) else { return lostConnection() }
            if let meterControl, !send(.keepAlive, on: meterControl, to: endpoint) { closeMeters() }
            return updateMeters()
        }
        guard control == nil, search == nil, status != .unsupported else { return }  // waiting for an answer
        guard settings.isServiceInstalled() else { return report(.serviceMissing) }
        if status == .serviceMissing || status == nil { report(.searching) }
        ticksSearching += 1
        if ticksSearching >= settings.ticksToGiveUp { report(.serviceNotResponding) }
        // Less often once it is clear that something is wrong.
        if status == .serviceNotResponding, ticksSearching % 5 != 0 { return }
        let ports = settings.findPorts()
        if let known = lastKnown, ports.contains(known.port) {
            lastKnown = nil  // one attempt, then the search
            connect(to: known)
        } else if !ports.isEmpty {
            startSearch(on: ports[ticksSearching % ports.count])
        }
    }

    /// Asks one address after the other for its state, starting from the usual
    /// ones: addresses that do not exist stay silent.
    private func startSearch(on port: UInt16) {
        guard let socket = Socket.connect(port: port) else { return }
        searchDecoder = MessageDecoder()
        let channel = SocketChannel(socket, on: queue) { [weak self] read in
            guard let self, case .data(let data) = read else { return }
            for message in self.searchDecoder.feed(data) {
                guard self.search != nil, case .state(let values, _)? = Incoming(message), Self.isKnownCard(values)
                else { continue }
                // Found: a clean connection, to this address only.
                self.search = nil
                self.connect(to: Endpoint(port: port, device: message.from))
            }
        }
        search = channel
        let addresses = Array(0x60...0x7F) + Array(0x01...0x5F) + Array(0x80...0xFF)
        ask(addresses.map(UInt16.init), port: port, on: channel)
    }

    private func ask(_ addresses: [UInt16], port: UInt16, on channel: SocketChannel) {
        for address in addresses.prefix(32) {
            _ = send(.subscribe(clientName: "Quantum"), on: channel, to: Endpoint(port: port, device: address))
        }
        queue.asyncAfter(deadline: .now() + settings.searchPace) { [weak self, weak channel] in
            guard let self, let channel, self.search === channel else { return }
            let rest = Array(addresses.dropFirst(32))
            if rest.isEmpty { self.search = nil } else { self.ask(rest, port: port, on: channel) }
        }
    }

    /// Every control of an LT 16, and its 26 channels, no more.
    private static func isKnownCard(_ values: [String: Double]) -> Bool {
        Control.all.allSatisfy { $0.kind == .text || values[$0.rawValue] != nil } && values["line/ch27/mute"] == nil
    }

    private func connect(to target: Endpoint) {
        guard control == nil, status != .unsupported, let socket = Socket.connect(port: target.port) else { return }
        decoder = MessageDecoder()
        endpoint = target
        let channel = SocketChannel(socket, on: queue) { [weak self] read in self?.received(read) }
        control = channel
        guard send(.subscribe(clientName: "Quantum"), on: channel, to: target) else { return lostConnection() }
        queue.asyncAfter(deadline: .now() + settings.answerTimeout) { [weak self, weak channel] in
            guard let self, let channel, self.control === channel, self.status != .connected else { return }
            self.lostConnection()
        }
    }

    private func received(_ read: Socket.Read) {
        guard case .data(let data) = read else {
            if case .closed = read { lostConnection() }
            return
        }
        for message in decoder.feed(data) {
            switch Incoming(message) {
            case .state(let values, let texts):
                guard Self.isKnownCard(values) else {
                    log.error("The state lacks known controls")
                    disconnect()
                    return report(.unsupported)
                }
                ticksSearching = 0
                if let endpoint, status != .connected {
                    lastKnown = endpoint
                    onEvent(.found(endpoint))
                }
                numbers = values
                self.texts = texts
                onEvent(.state(values, texts: texts))
                report(.connected)
                updateMeters()
            case .change(let path, let value):
                numbers[path] = value
                confirm(path)
                onEvent(.change(path: path, value: value))
            case .text(let path, let value):
                texts[path] = value
                confirm(path)
                onEvent(.text(path: path, value: value))
            case nil:
                break
            }
        }
    }

    private func confirm(_ path: String) {
        guard let target = Control(rawValue: path), let sent = pending[target], has(sent.value, target) else { return }
        pending[target] = nil
    }

    // MARK: Leaving

    private func lostConnection() {
        disconnect()
        if status == .connected {
            log.info("Connection lost")
            report(.searching)
        }
    }

    private func disconnect() {
        closeMeters()
        if let control, let endpoint { _ = send(.unsubscribe, on: control, to: endpoint) }
        control = nil
        search = nil
        endpoint = nil
        pending = [:]
        if status == .connected || status == .unsupported { ticksSearching = 0 }
    }

    // MARK: Meters

    private func updateMeters() {
        guard wantsMeters, status == .connected, let endpoint else { return closeMeters() }
        guard meterControl == nil, let input = Socket.udp(), let socket = Socket.connect(port: endpoint.port)
        else { return }
        meterInput = SocketChannel(input, on: queue) { [weak self] read in
            guard case .data(let packet) = read, let new = Peaks(packet: packet) else { return }
            self?.peaks.withLock { value in
                if value == nil { value = new } else { value?.merge(new) }
            }
        }
        let channel = SocketChannel(socket, on: queue) { [weak self] read in
            if case .closed = read { self?.closeMeters() }  // retried at the next tick
        }
        meterControl = channel
        if !send(.meterPort(input.port), on: channel, to: endpoint)
            || !send(.subscribe(clientName: "Quantum meters"), on: channel, to: endpoint) { closeMeters() }
    }

    private func closeMeters() {
        if let meterControl, let endpoint { _ = send(.unsubscribe, on: meterControl, to: endpoint) }
        meterControl = nil
        meterInput = nil
        peaks.withLock { $0 = nil }
    }

    // MARK: Helpers

    private func send(_ message: Outgoing, on channel: SocketChannel, to target: Endpoint) -> Bool {
        message.encoded(to: target.device).map(channel.socket.send) ?? false
    }

    private func report(_ new: LinkStatus) {
        guard new != status else { return }
        status = new
        log.info("Status: \(String(describing: new), privacy: .public)")
        onEvent(.status(new))
    }
}

/// A socket read whenever it has data, until released.
package final class SocketChannel: @unchecked Sendable {
    package let socket: Socket
    private let source: DispatchSourceRead

    package init(_ socket: Socket, on queue: DispatchQueue, received: @escaping @Sendable (Socket.Read) -> Void) {
        self.socket = socket
        source = DispatchSource.makeReadSource(fileDescriptor: socket.descriptor, queue: queue)
        source.setEventHandler { received(socket.read()) }
        // Keeps the descriptor open until the source has let go of it.
        source.setCancelHandler { _ = socket }
        source.resume()
    }

    deinit { source.cancel() }
}
