#!/usr/bin/python3
"""Print RMS levels from the default output monitor as they arrive."""

import array
import math
import os
import select
import signal
import subprocess
import sys


def stop(*_):
    sys.exit(0)


signal.signal(signal.SIGTERM, stop)
with subprocess.Popen(
    [
        "/usr/bin/parec", "--device=@DEFAULT_MONITOR@", "--client-name=awesome-output-meter",
        "--raw", "--format=s16le", "--rate=8000", "--channels=2", "--latency-msec=35",
    ],
    stdout=subprocess.PIPE,
    stderr=subprocess.DEVNULL,
) as capture:
    try:
        monitor = capture.stdout.fileno()
        buffer = bytearray()
        while True:
            ready, _, _ = select.select([0, monitor], [], [])
            if 0 in ready:  # Awesome closes stdin when the volume panel closes
                break
            data = os.read(monitor, 3200)
            if not data:
                break
            buffer.extend(data)
            while len(buffer) >= 1600:  # 50 ms of stereo samples
                samples = array.array("h")
                samples.frombytes(buffer[:1600])
                del buffer[:1600]
                if sys.byteorder != "little":
                    samples.byteswap()
                rms = math.sqrt(sum(x * x for x in samples) / len(samples))
                db = 20 * math.log10(max(rms, 1) / 32768)
                print(f"{max(0, (db + 60) / 60):.3f}", flush=True)
    finally:
        if capture.poll() is None:
            capture.terminate()
