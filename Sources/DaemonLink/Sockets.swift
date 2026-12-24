// Minimal non-blocking BSD sockets, on this Mac only (IPv4 loopback).

import Darwin
import Foundation

package final class Socket: @unchecked Sendable {
    package let descriptor: Int32

    private init(_ descriptor: Int32) {
        self.descriptor = descriptor
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
    }

    deinit { close(descriptor) }

    /// `receiveBuffer`: bytes that can wait to be read; the rest is dropped.
    package static func udp(receiveBuffer: Int32? = nil) -> Socket? {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        if var receiveBuffer {
            setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &receiveBuffer, socklen_t(MemoryLayout<Int32>.size))
        }
        let result = Socket(fd)
        return result.bindToAnyPort() ? result : nil
    }

    /// TCP to this Mac. Connecting to loopback succeeds or fails at once.
    package static func connect(port: UInt16) -> Socket? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = Self.address(port)
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        let result = Socket(fd)
        var on: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
        return status == 0 ? result : nil
    }

    package static func listen() -> Socket? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let result = Socket(fd)
        return result.bindToAnyPort() && Darwin.listen(fd, 8) == 0 ? result : nil
    }

    package func accept() -> Socket? {
        let fd = Darwin.accept(descriptor, nil, nil)
        return fd >= 0 ? Socket(fd) : nil
    }

    package var port: UInt16 {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        return UInt16(bigEndian: address.sin_port)
    }

    /// False unless everything was sent.
    package func send(_ data: Data) -> Bool {
        data.withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress, $0.count, 0) } == data.count
    }

    package func send(_ data: Data, toLocalPort port: UInt16) {
        var address = Self.address(port)
        _ = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(descriptor, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    package enum Read {
        case data(Data)
        case nothing
        case closed
    }

    package func read() -> Read {
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = recv(descriptor, &buffer, buffer.count, 0)
        if count > 0 { return .data(Data(buffer[..<count])) }
        if count < 0, [EAGAIN, EWOULDBLOCK, EINTR].contains(errno) { return .nothing }
        return .closed
    }

    private func bindToAnyPort() -> Bool {
        var address = Self.address(0)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }

    private static func address(_ port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        return address
    }
}
