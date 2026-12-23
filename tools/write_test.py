#!/usr/bin/env python3
"""Write test for the four main output controls of the Quantum LT 16.

Changes mute, mono, mixer mode and the main fader one at a time, checks each
change on a second, independent connection and in the settings file saved by
the daemon, and always restores the initial values. Only the paths in WRITABLE
can be written, and the fader never goes above 0 dB.
"""
import json
import socket
import struct
import time
import zlib

from read_state import MAGIC, CLIENT_ID, diff, find_device, messages, saved_settings, send

MUTE, MONO, FADER = "main/ch1/mute", "main/ch1/mono", "main/ch1/volume"
MIXER = "global/mixerMode"
UNITY = 0.735
WRITABLE = {MUTE: 1.0, MONO: 1.0, MIXER: 1.0, FADER: UNITY + 0.0001}
FADER_STEPS = (0.6, 0.4, 0.2, 0.1, 0.05)


class Link:
    def __init__(self, port, address, name):
        self.address, self.buffer, self.state, self.events = address, bytearray(), None, []
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=3)
        send(self.sock, "JM", address, {
            "id": "Subscribe", "clientName": name, "clientInternalName": "ucapp", "clientType": "Mac",
            "clientDescription": name, "clientIdentifier": name, "clientOptions": "", "clientEncoding": 23117})
        if not self.wait(lambda: self.state is not None, 3):
            raise SystemExit("no state received")

    def wait(self, done, timeout):
        end = time.monotonic() + timeout
        while not done():
            left = end - time.monotonic()
            if left <= 0:
                return False
            self.sock.settimeout(left)
            try:
                chunk = self.sock.recv(65536)
            except TimeoutError:
                return False
            if not chunk:
                raise ConnectionError("daemon closed the connection")
            self.buffer += chunk
            for code, _, payload in messages(self.buffer):
                if code == "ZM":
                    tree = json.loads(zlib.decompress(payload[4:]))
                    if tree.get("id") == "Synchronize":
                        self.state = tree["children"]
                elif code in ("PV", "PL"):
                    path, _, rest = payload.partition(b"\0")
                    self.events.append((path.decode(), struct.unpack_from("<f", rest, 2)[0]))
        return True

    def value(self, path):
        *groups, key = path.split("/")
        node = {"children": self.state}
        for g in groups:
            node = node["children"][g]
        return node["values"][key]

    def write(self, path, value):
        if not 0 <= value <= WRITABLE[path]:
            raise PermissionError(f"refused: {path} = {value}")
        payload = path.encode() + b"\0\0\0" + struct.pack("<f", value)
        self.events.clear()
        start = time.monotonic()
        self.sock.sendall(MAGIC + struct.pack("<H", 6 + len(payload)) + b"PV"
                          + struct.pack("<HH", CLIENT_ID, self.address) + payload)
        ok = self.wait(lambda: any(p == path and abs(v - value) < 1e-3 for p, v in self.events), 2)
        return ok, (time.monotonic() - start) * 1000

    def close(self):
        try:
            send(self.sock, "JM", self.address, {"id": "Unsubscribe"})
        finally:
            self.sock.close()


def fresh_value(port, address, path):
    link = Link(port, address, "quantum-check")
    try:
        return link.value(path)
    finally:
        link.close()


def saved(path):
    node = saved_settings()
    for key in path.split("/"):
        node = node[key]
    return node


def main():
    before = saved_settings()
    port, address = find_device()
    link = Link(port, address, "quantum-write-test")
    initial = {p: link.value(p) for p in WRITABLE}
    inputs = [link.value(f"line/ch{i}/mute") for i in range(1, 17)]
    print("initial:", initial, "| inputs muted:", int(sum(inputs)), "of 16")
    if initial[FADER] > WRITABLE[FADER]:
        raise SystemExit("main fader above 0 dB: not touching it")

    def step(path, value):
        ok, ms = link.write(path, value)
        seen = fresh_value(port, address, path)
        time.sleep(1.2)
        print(f"{path} = {value:.4f}: echo {'yes' if ok else 'NO'} ({ms:.0f} ms), "
              f"second connection {seen:.4f}, saved {saved(path)}")

    try:
        for path in (MUTE, MONO, MIXER):
            step(path, 1.0 - initial[path])
            step(path, initial[path])
        for value in FADER_STEPS:
            step(FADER, value)
    finally:
        # A new connection, so a broken one cannot prevent the restore.
        restore = Link(port, address, "quantum-restore")
        for path in (FADER, MUTE, MONO, MIXER):
            restore.write(path, initial[path])
        restore.close()
        link.close()
    time.sleep(2)
    final = {p: fresh_value(port, address, p) for p in WRITABLE}
    print("restored:", all(abs(final[p] - initial[p]) < 1e-4 for p in WRITABLE), final)
    print("saved settings changed:", diff(before, saved_settings()) or "no")


if __name__ == "__main__":
    main()
