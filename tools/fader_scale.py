#!/usr/bin/env python3
"""Measure the main fader scale: normalized value -> dB saved by the daemon.

Only lowers the main fader, then restores it (see write_test.py for limits).
"""
import time

from read_state import find_device
from write_test import FADER, Link, saved

POINTS = (0.6, 0.4, 0.2)
MAX_WAIT = 15


def main():
    port, address = find_device()
    link = Link(port, address, "quantum-fader-scale")
    initial = link.value(FADER)
    try:
        for value in POINTS:
            old = saved(FADER)
            link.write(FADER, value)
            start = time.monotonic()
            while saved(FADER) == old and time.monotonic() - start < MAX_WAIT:
                link.wait(lambda: False, 0.5)
            print(f"{value}: {saved(FADER)} dB (saved after {time.monotonic() - start:.1f} s)", flush=True)
    finally:
        restore = Link(port, address, "quantum-restore")
        print("restored:", restore.write(FADER, initial)[0])
        restore.close()
        link.close()


if __name__ == "__main__":
    main()
