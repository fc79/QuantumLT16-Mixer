// What macOS itself knows: is the card plugged in, is the service there, on which port.

import Foundation
import IOKit

enum Mac {
    /// Looks the card up in the I/O registry: nothing is opened or sent.
    static func isCardPresent() -> Bool {
        guard let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return false }
        match["idVendor"] = 0x1ED8
        match["idProduct"] = 0x0206
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard service != 0 else { return false }
        IOObjectRelease(service)
        return true
    }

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
