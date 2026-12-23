#!/usr/bin/env python3
"""Read-only probe: reads the Quantum LT 16 mixer state from ucdaemon.

It listens for the daemon's UDP announcement (TCP port + device address), opens
one local connection, subscribes, reads the state and unsubscribes. It has no
code path that sends a parameter, preset or reset message: `send` refuses
anything outside ALLOWED.

Message framing based on https://github.com/jpfaria/quantum-hd8 (MIT),
measured there on a Quantum HD 8. The address found in the announcement is
our own finding.

Usage: read_state.py [--out state.json]
"""
import argparse
import glob
import json
import re
import socket
import struct
import subprocess
import time
import zlib

MAGIC = b"UC\x00\x01"
ANNOUNCE_PORT = 47809
MODEL = b"Quantum LT 16/"
CLIENT_ID = 0x6A
HOLD_SECONDS = 5
ALLOWED = {("UM", None), ("KA", None), ("JM", "Subscribe"), ("JM", "Unsubscribe")}
SETTINGS = "/Library/Application Support/Presonus/Quantum LT 16/*.settings"


def redact(text):
    return re.sub(r"QL3A\d+", "<serial>", text)


def find_device(timeout=12):
    """(TCP port, device address) from the daemon's periodic announcement."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
        s.bind(("", ANNOUNCE_PORT))
        deadline = time.monotonic() + timeout
        while (left := deadline - time.monotonic()) > 0:
            s.settimeout(left)
            try:
                data, _ = s.recvfrom(4096)
            except TimeoutError:
                break
            if data[:4] == MAGIC and data[6:8] == b"DA" and MODEL in data:
                port, = struct.unpack_from("<H", data, 4)
                address, = struct.unpack_from("<H", data, 8)
                return port, address
    raise SystemExit("No Quantum LT 16 announcement received")


def send(sock, code, address, obj=None, payload=b""):
    if (code, obj["id"] if obj else None) not in ALLOWED:
        raise PermissionError(f"refused: {code} {obj}")
    if obj:
        body = json.dumps(obj).encode()
        payload = struct.pack("<I", len(body)) + body
    source = 0 if code == "UM" else CLIENT_ID
    sock.sendall(MAGIC + struct.pack("<H", 6 + len(payload)) + code.encode()
                 + struct.pack("<HH", source, address) + payload)


def messages(buffer):
    """Pop complete messages from the bytearray `buffer`."""
    while (i := buffer.find(MAGIC)) >= 0:
        del buffer[:i]
        if len(buffer) < 6:
            return
        size, = struct.unpack_from("<H", buffer, 4)
        if len(buffer) < 6 + size:
            return
        body = bytes(buffer[6:6 + size])
        del buffer[:6 + size]
        yield body[:2].decode("latin1"), body[2:6], body[6:]


def sleep_blocks():
    out = subprocess.run(["pmset", "-g", "assertions"], capture_output=True, text=True).stdout
    return sorted(set(re.findall(r"pid \d+\(.*?\).*?(PreventUserIdle\w+ named: \".*?\")", redact(out))))


def saved_settings():
    return json.load(open(glob.glob(SETTINGS)[0]))


def diff(a, b, path=""):
    if isinstance(a, dict) and isinstance(b, dict):
        return [d for k in sorted(a.keys() | b.keys()) for d in diff(a.get(k), b.get(k), f"{path}/{k}")]
    return [] if a == b else [f"{path}: {a} -> {b}"]


def main():
    args = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    args.add_argument("--out")
    args = args.parse_args()

    settings_before, blocks_before = saved_settings(), sleep_blocks()
    port, address = find_device()
    print(f"daemon port {port}, device address {address:#x}")
    state, blocks_during, buffer = None, None, bytearray()
    udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    udp.bind(("127.0.0.1", 0))
    with udp, socket.create_connection(("127.0.0.1", port), timeout=3) as sock:
        send(sock, "UM", address, payload=struct.pack("<H", udp.getsockname()[1]))
        send(sock, "JM", address, {
            "id": "Subscribe", "clientName": "quantum-read-state", "clientInternalName": "ucapp",
            "clientType": "Mac", "clientDescription": "quantum-read-state",
            "clientIdentifier": "quantum-read-state", "clientOptions": "", "clientEncoding": 23117})
        end = time.monotonic() + HOLD_SECONDS
        next_keepalive = 0.0
        while time.monotonic() < end:
            if time.monotonic() >= next_keepalive:
                send(sock, "KA", address)
                next_keepalive = time.monotonic() + 1
            sock.settimeout(0.3)
            try:
                chunk = sock.recv(65536)
            except TimeoutError:
                continue
            if not chunk:
                print("daemon closed the connection")
                break
            buffer += chunk
            for code, route, payload in messages(buffer):
                text = ""
                if code in ("ZM", "ZB"):
                    text = zlib.decompress(payload[4:]).decode("utf-8", "replace")
                    if code == "ZM" and '"Synchronize"' in text[:200]:
                        state = json.loads(redact(text))
                        blocks_during = sleep_blocks()
                elif code == "JM":
                    text = payload[4:].decode("utf-8", "replace")
                print(f"<- {code} {route.hex(' ')} {len(payload)} bytes {redact(text)[:160]!r}")
        try:
            send(sock, "JM", address, {"id": "Unsubscribe"})
        except OSError:
            pass
        udp.setblocking(False)
        try:
            packet = udp.recv(4096)
            print(f"meters: first packet {len(packet)} bytes, type {packet[6:8]!r}")
        except BlockingIOError:
            print("meters: no packet")

    time.sleep(1)
    print("saved settings changed:", diff(settings_before, saved_settings()) or "no")
    print("new sleep blocks while connected:",
          [b for b in blocks_during or [] if b not in blocks_before] or "none")
    if state is None:
        raise SystemExit("no state received")
    if args.out:
        with open(args.out, "w") as f:
            json.dump(state, f, indent=1)
    children = state["children"]
    print("global:", json.dumps(children["global"].get("values")))
    main_out = children["main"]["children"]["ch1"]
    print("main:", json.dumps({k: main_out.get(k) for k in ("values", "ranges", "strings")})[:1500])


if __name__ == "__main__":
    main()
