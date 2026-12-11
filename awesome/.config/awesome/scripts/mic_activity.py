#!/usr/bin/python3
# Reads raw mic audio from stdin (s16le mono 8 kHz, from parec) and prints "1" when you
# start speaking and "0" when you stop. Only loudness is computed; nothing is stored.
# Also prints "L <level> <threshold> <ratio> <room>" ten times a second (level, threshold and
# room noise level 0..1 on a dB scale) for the meter in the volume window. SENS_FILE holds either "ratio R" (saved
# setting) or "pos P" (the UI asking for the threshold to sit at meter position P).
import sys, array, math, collections, os
try:
    from audioop import rms as pcm_rms
except ImportError:  # Python 3.13 removed audioop.
    def pcm_rms(data, _):
        samples = array.array("h", data)
        return int(math.sqrt(sum(x * x for x in samples) / len(samples)))

CHUNK = 400      # 50 ms of samples
WINDOW = 60      # background level = low percentile of the last 3 s of chunk levels
ON_CHUNKS = 2    # loud chunks in a row needed to light up (ignores clicks)
HOLD = 6         # quiet chunks before going dark again (≈300 ms)
RATIO, OFFSET = 1.8, 150
SENS_FILE = os.path.join(os.getenv("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "awesome", "mic_sensitivity")
RATIO_MIN, RATIO_MAX = 1.05, 40.0  # just above the room noise … the top of the meter
sens_mtime = None
def to_meter(rms):  # -60 dBFS .. -6 dBFS → 0..1
    db = 20 * math.log10(max(rms, 1) / 32768)
    return max(0.0, min(1.0, (db + 60) / 54))
def from_meter(pos):
    return 32768 * 10 ** ((pos * 54 - 60) / 20)
def check_sens_file(floor):
    """Apply a new setting when the file changes; returns the ratio to use."""
    global sens_mtime
    try:
        mt = os.stat(SENS_FILE).st_mtime
    except OSError:
        return RATIO
    if mt == sens_mtime:
        return RATIO
    try:
        kind, val = open(SENS_FILE).read().split()
        val = float(val)
    except (OSError, ValueError):
        return RATIO
    if kind == "pos" and floor is None:
        return RATIO  # room level not measured yet; try again on the next check
    sens_mtime = mt
    if kind == "pos":  # place the threshold where the user dropped it, relative to the room
        ratio = (from_meter(val) - OFFSET) / max(floor or 100, 100)
        ratio = max(RATIO_MIN, min(RATIO_MAX, ratio))
        try:
            with open(SENS_FILE, "w") as f:
                f.write("ratio %.3f\n" % ratio)
            sens_mtime = os.stat(SENS_FILE).st_mtime
        except OSError:
            pass
        return ratio
    return max(RATIO_MIN, min(RATIO_MAX, val))
chunk_no = 0
floor = None
last_thr = None  # keep reporting the previous threshold while re-measuring the room
last_silence = None

recent = collections.deque(maxlen=WINDOW)
speaking, loud_run, quiet_run = False, 0, 0
inp = sys.stdin.buffer
while True:
    data = inp.read(CHUNK * 2)
    if not data or len(data) < 2:
        break
    if len(data) % 2:
        data = data[:-1]
    if sys.byteorder != "little":
        samples = array.array("h", data)
        samples.byteswap()
        data = samples.tobytes()
    rms = pcm_rms(data, 2)
    chunk_no += 1
    if chunk_no % 4 == 1:  # 5× a second: picks up drags on the meter quickly
        RATIO = check_sens_file(floor)
    if rms < 1:  # exact digital silence = muted: forget the old room level and start fresh
        recent.clear()
        floor = None
        if chunk_no % 2 == 0:
            thr = to_meter(last_thr) if last_thr is not None else 0.65
            line = "L 0 %.3f %.3f 0" % (thr, RATIO)
            if line != last_silence:
                print(line, flush=True)
                last_silence = line
        if speaking:
            speaking = False
            print("0", flush=True)
        continue
    last_silence = None
    recent.append(rms)
    if len(recent) < 10:  # half a second of warm-up after start/unmute before judging
        if chunk_no % 2 == 0:  # ...but keep the meter live meanwhile
            thr = last_thr if last_thr is not None else rms * RATIO + OFFSET
            print("L %.3f %.3f %.3f %.3f" % (to_meter(rms), to_meter(thr), RATIO, to_meter(rms)), flush=True)
        continue
    # 30th percentile adapts within seconds to any change (muting, louder room, gain),
    # while speech, which has pauses in it, barely moves it
    floor = sorted(recent)[len(recent) * 3 // 10]
    threshold = max(floor, 100) * RATIO + OFFSET
    last_thr = threshold
    loud = rms > threshold
    if chunk_no % 2 == 0:
        print("L %.3f %.3f %.3f %.3f" % (to_meter(rms), to_meter(threshold), RATIO, to_meter(max(floor, 100))), flush=True)
    if loud:
        loud_run, quiet_run = loud_run + 1, 0
        if not speaking and loud_run >= ON_CHUNKS:
            speaking = True
            print("1", flush=True)
    else:
        loud_run, quiet_run = 0, quiet_run + 1
        if speaking and quiet_run >= HOLD:
            speaking = False
            print("0", flush=True)
