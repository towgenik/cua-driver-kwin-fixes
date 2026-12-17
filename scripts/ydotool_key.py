#!/usr/bin/env python3
"""ydotool explicit-hold injector: ydotool key CODE:1 -> sleep(hold_ms) -> ydotool key CODE:0.

Uses the running ydotoold (/run/ydotool_socket) and the same key-name/char mapping
as uinput_key.py.  Examples:
  ydotool_key.py --text one --hold-ms 120 --gap-ms 60
  ydotool_key.py --combo shift+6 --hold-ms 250
  ydotool_key.py --hold a --hold-ms 1500
"""
import argparse
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from uinput_key import code_for, char_to_combo  # noqa: E402

YDOTOOL = "/usr/bin/ydotool"


def ydo(*args):
    r = subprocess.run([YDOTOOL, *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(f"ydotool {' '.join(args)} failed rc={r.returncode}: {r.stderr.strip() or r.stdout.strip()}")
    return r


def tap(combo, hold_ms, gap_ms):
    codes = [code_for(c) for c in combo]
    mods, main = codes[:-1], codes[-1]
    for m in mods:
        ydo("key", f"{m}:1")
    if mods:
        time.sleep(0.02)
    t0 = time.monotonic()
    ydo("key", f"{main}:1")
    time.sleep(hold_ms / 1000.0)
    ydo("key", f"{main}:0")
    t1 = time.monotonic()
    for m in reversed(mods):
        ydo("key", f"{m}:0")
    time.sleep(gap_ms / 1000.0)
    return t0, t1


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--text")
    g.add_argument("--keys")
    g.add_argument("--combo")
    g.add_argument("--hold")
    ap.add_argument("--hold-ms", type=int, default=100)
    ap.add_argument("--gap-ms", type=int, default=60)
    ap.add_argument("--pre-ms", type=int, default=0)
    args = ap.parse_args()

    plan = []
    if args.text is not None:
        for ch in args.text:
            plan.append((char_to_combo(ch), args.hold_ms))
    elif args.keys is not None:
        for tok in [t.strip() for t in args.keys.split(",") if t.strip()]:
            plan.append((tok.split("+"), args.hold_ms))
    elif args.combo is not None:
        plan.append((args.combo.split("+"), args.hold_ms))
    elif args.hold is not None:
        plan.append(([args.hold], args.hold_ms))

    if args.pre_ms:
        time.sleep(args.pre_ms / 1000.0)
    try:
        for combo, hold in plan:
            t0, t1 = tap(combo, hold, args.gap_ms)
            print(f"{t0:.6f}..{t1:.6f} ({t1-t0:.3f}s) {'+'.join(combo)}", flush=True)
    except Exception as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
