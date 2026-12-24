// What macOS itself knows: is the service there, on which port, is the card plugged in.

import Foundation
import IOKit

enum Mac {
    static func isServiceInstalled() -> Bool {
        FileManager.default.fileExists(
            atPath: "/Library/Application Support/Presonus/universalcontrol/ucdaemon.bundle/Contents/MacOS/ucdaemon")
    }

    /// The local TCP ports ucdaemon listens on, from macOS' own list. (The
    /// daemon also announces itself with a network broadcast, but receiving
    /// it needs the Local Network permission, and a network.)
    static func daemonPorts() -> [UInt16] {
        let netstat = Process(), output = Pipe()
        netstat.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        netstat.arguments = ["-anv", "-p", "tcp"]
        netstat.standardOutput = output
        netstat.standardError = FileHandle.nullDevice
        guard (try? netstat.run()) != nil else { return [] }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        netstat.waitUntilExit()
        return ports(inNetstat: text)
    }

    static func ports(inNetstat text: String) -> [UInt16] {
        var ports: [UInt16] = []
        for line in text.split(separator: "\n") where line.contains("ucdaemon") && line.contains("LISTEN") {
            let columns = line.split(separator: " ")
            guard columns.count > 3, columns[3].hasPrefix("127.0.0.1."),
                  let port = UInt16(columns[3].dropFirst("127.0.0.1.".count)), !ports.contains(port) else { continue }
            ports.append(port)
        }
        return ports
    }
}

/// Told by macOS when the card is plugged in or out. Nothing is opened or sent,
/// and nothing runs in between.
final class CardWatcher: @unchecked Sendable {
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private var iterators: [io_iterator_t] = [0, 0]
    /// The registry entries of the card: during a restart of the bus the new
    /// one can come before the old one goes.
    private var present: Set<UInt64> = []
    private let changed: @Sendable (Bool) -> Void

    /// To be created and released on `queue`.
    init(on queue: DispatchQueue, changed: @escaping @Sendable (Bool) -> Void) {
        self.changed = changed
        IONotificationPortSetDispatchQueue(port, queue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        func watch(_ event: String, _ index: Int, _ callback: IOServiceMatchingCallback) {
            guard let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return }
            match["idVendor"] = 0x1ED8
            match["idProduct"] = 0x0206
            IOServiceAddMatchingNotification(port, event, match, callback, me, &iterators[index])
        }
        watch(kIOFirstMatchNotification, 0) { me, found in
            me.map { Unmanaged<CardWatcher>.fromOpaque($0).takeUnretainedValue().update(found, isPresent: true) }
        }
        watch(kIOTerminatedNotification, 1) { me, gone in
            me.map { Unmanaged<CardWatcher>.fromOpaque($0).takeUnretainedValue().update(gone, isPresent: false) }
        }
        // Reading them to the end also arms them.
        read(iterators[0]) { present.insert($0) }
        read(iterators[1]) { _ in }
        changed(!present.isEmpty)
    }

    deinit {
        iterators.forEach { if $0 != 0 { IOObjectRelease($0) } }
        IONotificationPortDestroy(port)
    }

    private func update(_ iterator: io_iterator_t, isPresent: Bool) {
        read(iterator) { if isPresent { present.insert($0) } else { present.remove($0) } }
        changed(!present.isEmpty)
    }

    private func read(_ iterator: io_iterator_t, _ use: (UInt64) -> Void) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS { use(id) }
            IOObjectRelease(service)
        }
    }
}
