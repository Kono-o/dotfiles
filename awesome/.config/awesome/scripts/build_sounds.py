#!/usr/bin/env python3
"""Builds the desktop's UI sounds (sounds/*.wav) from real desktop sound themes.

Sources (sounds/src/, licences next to them):
  Pop_*        Pop sound theme (System76)          — notifications, actions, power
  LinuxMint_*  Linux Mint's sound theme            — clicks, toggles, the soft whoosh
  freedesktop_ freedesktop.org sound theme          — key click (typing, ticks)
  Yaru_, deepin_                                    — a few odd ones (trash, capture)

Each UI event below picks a source and how to treat it: gain (dBFS peak), pitch (ratio),
reverse, trim (seconds). Everything is kept quiet: these are meant to be barely there.
Run:  python3 build_sounds.py   (needs ffmpeg). awesome loads the new set on restart.
"""
import os, subprocess, struct, wave, math

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "..", "sounds", "src")
OUT = os.path.join(HERE, "..", "sounds")

# name: (source, peak dBFS, pitch ratio, reverse, trim seconds)
MAP = {
    # clicks / typing
    "click":           ("LinuxMint_button-toggle-on",  -30, 1.00, False, None),
    "click_soft":      ("LinuxMint_button-toggle-on",  -34, 0.94, False, None),
    "tap":             ("LinuxMint_button-toggle-on",  -37, 0.90, False, None),
    "tick":            ("freedesktop_onboard-key-feedback", -36, 1.10, False, 0.08),
    "type":            ("freedesktop_onboard-key-feedback", -38, 1.00, False, 0.08),
    "drag":            ("freedesktop_onboard-key-feedback", -40, 1.25, False, 0.06),
    "toggle_on":       ("LinuxMint_button-toggle-on",  -28, 1.00, False, None),
    "toggle_off":      ("LinuxMint_button-toggle-off", -28, 1.00, False, None),
    # cards / launcher: the soft whoosh in, reversed out
    "open":            ("LinuxMint_window-slide",      -36, 1.10, False, 0.30),
    "close":           ("LinuxMint_window-slide",      -38, 1.15, True,  0.25),
    "peek":            ("LinuxMint_window-slide",      -46, 1.30, False, 0.15),
    "launcher_open":   ("LinuxMint_window-slide",      -33, 1.00, False, 0.40),
    "launcher_close":  ("LinuxMint_window-slide",      -36, 1.05, True,  0.30),
    "launch":          ("Pop_notification_complete",   -27, 1.00, False, None),
    "switch":          ("LinuxMint_window-slide",      -45, 1.35, False, 0.16),  # a faint swipe
    # processes
    "kill":            ("Pop_notification_device-removed", -26, 0.85, False, None),
    "pin":             ("Pop_action_camera-focus",     -30, 1.00, False, None),
    "unpin":           ("Pop_action_count-down",       -31, 0.95, False, None),
    # notifications
    "notify":          ("Pop_notification_message-new-instant", -23, 1.00, False, None),
    "notify_low":      ("Pop_notification_message",    -30, 1.00, False, None),
    "notify_critical": ("Pop_alert_software-update-urgent", -20, 1.00, False, None),
    "dismiss":         ("LinuxMint_window-slide",      -40, 1.25, True,  0.20),
    "clear":           ("Yaru_trash-empty",            -32, 1.00, False, None),
    # power
    "power_open":      ("Pop_notification_desktop-screen-lock", -26, 1.00, False, None),
    "shutdown":        ("Pop_notification_system-shutdown", -22, 1.00, False, None),
    "reboot":          ("Pop_notification_system-ready", -24, 1.00, False, None),
    "sleep":           ("Pop_notification_battery-full", -24, 0.90, False, None),
    "logout":          ("Pop_notification_power-unplug", -24, 1.00, False, None),
    "cancel":          ("LinuxMint_button-toggle-off", -32, 1.00, False, None),
    # volume (one tick; the pitch follows the level a little), mute
    "vol_boost":       ("Pop_action_audio-volume-change", -30, 1.30, False, None),
    "mute":            ("LinuxMint_button-toggle-off", -30, 1.00, False, None),
    "unmute":          ("LinuxMint_button-toggle-on",  -30, 1.00, False, None),
    # media
    "play":            ("LinuxMint_button-toggle-on",  -31, 1.05, False, None),
    "pause":           ("LinuxMint_button-toggle-off", -31, 1.00, False, None),
    "next":            ("freedesktop_onboard-key-feedback", -34, 1.15, False, 0.08),
    "prev":            ("freedesktop_onboard-key-feedback", -34, 0.95, False, 0.08),
    # network / results
    "connect":         ("Pop_notification_power-plug", -27, 1.00, False, None),
    "disconnect":      ("Pop_notification_power-unplug", -28, 1.00, False, None),
    "error":           ("Pop_alert_battery-low",       -26, 1.00, False, None),
    # windows (very frequent: barely audible)
    "win_open":        ("LinuxMint_window-slide",      -46, 1.20, False, 0.18),
    "win_close":       ("LinuxMint_window-slide",      -46, 1.20, True,  0.18),
    "minimize":        ("LinuxMint_window-slide",      -42, 0.95, True,  0.25),
    "screenshot":      ("Pop_action_screen-capture",   -28, 1.00, False, None),
}
for k in range(11):  # volume steps: the same tick, pitch rising gently with the level
    MAP["vol%d" % k] = ("Pop_action_audio-volume-change", -31, 0.88 + 0.03 * k, False, None)
for k in range(1, 10):  # workspaces: a faint swipe, a hair higher per workspace
    MAP["ws%d" % k] = ("LinuxMint_window-slide", -46, 1.25 + 0.02 * (k - 1), False, 0.16)


def build(name, src, peak, pitch, rev, trim):
    path = os.path.join(SRC, src + ".wav")
    tmp = os.path.join(OUT, "." + name + ".tmp.wav")
    filters = []
    if pitch != 1.0:  # resample-pitch (shifts tempo too, which suits these short sounds)
        filters += ["asetrate=%d" % int(44100 * pitch), "aresample=44100"]
    if trim:
        filters += ["atrim=0:%g" % trim, "afade=t=out:st=%g:d=%g" % (trim * 0.6, trim * 0.4)]
    if rev:
        filters += ["areverse", "afade=t=in:d=0.01"]
    cmd = ["ffmpeg", "-loglevel", "error", "-y", "-i", path, "-ac", "1", "-ar", "44100"]
    if filters: cmd += ["-af", ",".join(filters)]
    subprocess.run(cmd + [tmp], check=True)
    # normalise to the target peak
    with wave.open(tmp) as w:
        n = w.getnframes(); s = struct.unpack("<%dh" % n, w.readframes(n))
    pk = max(1, max(abs(v) for v in s))
    g = (10 ** (peak / 20)) * 32767 / pk
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(44100)
        w.writeframes(b"".join(struct.pack("<h", max(-32767, min(32767, int(v * g)))) for v in s))
    os.remove(tmp)


for f in os.listdir(OUT):  # drop the previous set (keeps src/)
    if f.endswith(".wav"): os.remove(os.path.join(OUT, f))
for name, spec in MAP.items():
    build(name, *spec)
print("built %d sounds into %s" % (len(MAP), os.path.normpath(OUT)))
