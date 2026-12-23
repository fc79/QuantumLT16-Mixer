#!/usr/bin/env python3
"""Read-only probe: peak meters that ucdaemon sends over UDP for the LT 16.

Uses the guarded `send` of read_state.py: it cannot change any setting.
Packet layout from https://github.com/jpfaria/quantum-hd8 (MIT): at byte 18 a
uint16 LE count, then the uint16 LE peaks, then a big-endian section table.
"""
import json
import math
import socket
import struct
import time

from read_state import find_device, send

SECONDS = 8


def db(raw):
    return f"{20 * math.log10(raw / 65535):.1f}" if raw else "-inf"


def main():
    port, address = find_device()
    udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    udp.bind(("127.0.0.1", 0))
    udp.settimeout(0.5)
    peaks, times, footers, sizes = [], [], set(), set()
    with udp, socket.create_connection(("127.0.0.1", port), timeout=3) as sock:
        send(sock, "UM", address, payload=struct.pack("<H", udp.getsockname()[1]))
        name = "quantum-read-meters"
        send(sock, "JM", address, {
            "id": "Subscribe", "clientName": name, "clientInternalName": "ucapp", "clientType": "Mac",
            "clientDescription": name, "clientIdentifier": name, "clientOptions": "", "clientEncoding": 23117})
        end, keepalive = time.monotonic() + SECONDS, 0.0
        while time.monotonic() < end:
            if time.monotonic() >= keepalive:
                send(sock, "KA", address)
                keepalive = time.monotonic() + 1
            try:
                packet = udp.recv(4096)
            except TimeoutError:
                continue
            if packet[6:8] != b"MS":
                continue
            count, = struct.unpack_from("<H", packet, 18)
            peaks.append(struct.unpack_from(f"<{count}H", packet, 20))
            times.append(time.monotonic())
            footers.add(packet[20 + 2 * count:].hex(" "))
            sizes.add((len(packet), count))
        send(sock, "JM", address, {"id": "Unsubscribe"})
    if not peaks:
        raise SystemExit("no meter packets")
    print("packets:", len(peaks), "| rate:", round((len(times) - 1) / (times[-1] - times[0]), 1), "per second")
    print("(bytes, values):", sizes, "| section table:", footers)
    for i, column in enumerate(zip(*peaks)):
        if max(column):
            print(f"value {i}: max {db(max(column))} dBFS, last {db(column[-1])}, distinct {len(set(column))}")
    print("first packets, last four values:", json.dumps([p[-4:] for p in peaks[:5]]))


if __name__ == "__main__":
    main()
