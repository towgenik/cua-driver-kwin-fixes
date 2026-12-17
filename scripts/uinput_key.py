#!/usr/bin/env python3
"""Direct /dev/uinput virtual-keyboard injector (Linux evdev, python-evdev).

Creates a temporary virtual keyboard, injects real EV_KEY events with explicit
down -> sleep(hold_ms) -> up timing, then destroys the device.

Examples:
  uinput_key.py --text one --hold-ms 100 --gap-ms 60
  uinput_key.py --combo shift+6 --hold-ms 200
  uinput_key.py --keys f1,f4,w,a,s,d,1,space --hold-ms 120
  uinput_key.py --hold a --hold-ms 1500        # long held key (repeat test)

Exit codes: 0 ok, 2 bad argument, 3 cannot open /dev/uinput.
"""
import argparse
import sys
import time

from evdev import UInput, ecodes

MASK = 0xFFFFFFFF
EV_KEY = ecodes.EV_KEY
EV_SYN = ecodes.EV_SYN
SYN_REPORT = ecodes.SYN_REPORT


def code_for(name: str) -> int:
    """Resolve a key name to an evdev keycode."""
    n = name.strip()
    low = n.lower()
    # friendly aliases
    aliases = {
        "space": "KEY_SPACE", "spc": "KEY_SPACE",
        "enter": "KEY_ENTER", "return": "KEY_ENTER",
        "esc": "KEY_ESC", "escape": "KEY_ESC",
        "tab": "KEY_TAB", "backspace": "KEY_BACKSPACE", "bksp": "KEY_BACKSPACE",
        "up": "KEY_UP", "down": "KEY_DOWN", "left": "KEY_LEFT", "right": "KEY_RIGHT",
        "shift": "KEY_LEFTSHIFT", "lshift": "KEY_LEFTSHIFT", "rshift": "KEY_RIGHTSHIFT",
        "ctrl": "KEY_LEFTCTRL", "control": "KEY_LEFTCTRL", "lctrl": "KEY_LEFTCTRL",
        "alt": "KEY_LEFTALT", "lalt": "KEY_LEFTALT",
        "super": "KEY_LEFTMETA", "meta": "KEY_LEFTMETA",
        "capslock": "KEY_CAPSLOCK", "delete": "KEY_DELETE", "del": "KEY_DELETE",
        "home": "KEY_HOME", "end": "KEY_END", "pageup": "KEY_PAGEUP", "pagedown": "KEY_PAGEDOWN",
    }
    if low in aliases:
        k = aliases[low]
    elif low.startswith("key_"):
        k = low.upper()
    elif low.startswith("f") and low[1:].isdigit() and 1 <= int(low[1:]) <= 24:
        k = "KEY_F" + low[1:]
    elif low in ("-", "minus"):
        k = "KEY_MINUS"
    elif low in ("=", "equal"):
        k = "KEY_EQUAL"
    elif low in (",", "comma"):
        k = "KEY_COMMA"
    elif low in (".", "dot", "period"):
        k = "KEY_DOT"
    elif low in ("/", "slash"):
        k = "KEY_SLASH"
    elif low in (";", "semicolon"):
        k = "KEY_SEMICOLON"
    elif low in ("'", "apostrophe"):
        k = "KEY_APOSTROPHE"
    elif low in ("[", "leftbrace"):
        k = "KEY_LEFTBRACE"
    elif low in ("]", "rightbrace"):
        k = "KEY_RIGHTBRACE"
    elif low in ("\\", "backslash"):
        k = "KEY_BACKSLASH"
    elif low in ("`", "grave"):
        k = "KEY_GRAVE"
    else:
        k = "KEY_" + low.upper()
    if k not in ecodes.ecodes:
        raise KeyError(f"no evdev keycode for {name!r} ({k})")
    return ecodes.ecodes[k]


def char_to_combo(ch: str):
    """Map a printable character to one or more key names (with shift)."""
    if "a" <= ch <= "z":
        return [ch]
    if "A" <= ch <= "Z":
        return ["shift", ch.lower()]
    if "0" <= ch <= "9":
        return [ch]
    shifted = {
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6",
        "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=",
        "{": "[", "}": "]", "|": "\\", ":": ";", '"': "'", "<": ",", ">": ".",
        "?": "/", "~": "`",
    }
    if ch in shifted:
        return ["shift", shifted[ch]]
    if ch in "-=[]\\;',./`":
        return [ch]
    if ch == " ":
        return ["space"]
    raise KeyError(f"unsupported character {ch!r}")


class Injector:
    def __init__(self, device_name="cua-test-uinput"):
        # Capability: every keyboard key.  EV_SYN is implicit but include it for clarity.
        keys = [k for k in ecodes.KEY if isinstance(k, int) and 0 < k < 0x2FF]
        self.ui = UInput({EV_KEY: keys}, name=device_name, vendor=0x1234, product=0x5678,
                         version=1, bustype=0x03)
        time.sleep(0.15)  # let the compositor hotplug the device

    def syn(self):
        self.ui.write(EV_SYN, SYN_REPORT, 0)

    def key_down(self, code):
        self.ui.write(EV_KEY, code, 1)
        self.syn()

    def key_up(self, code):
        self.ui.write(EV_KEY, code, 0)
        self.syn()

    def tap_combo(self, combo, hold_ms=100, gap_ms=60):
        """combo: list of names, last is the main key, leading are held modifiers."""
        codes = [code_for(c) for c in combo]
        mods, main = codes[:-1], codes[-1]
        for m in mods:
            self.key_down(m)
        if mods:
            time.sleep(0.02)
        t0 = time.monotonic()
        self.key_down(main)
        time.sleep(hold_ms / 1000.0)
        self.key_up(main)
        t1 = time.monotonic()
        for m in reversed(mods):
            self.key_up(m)
        time.sleep(gap_ms / 1000.0)
        return t0, t1

    def close(self):
        try:
            self.ui.close()
        except Exception:
            pass


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--text", help="type characters (ASCII, with shift as needed)")
    g.add_argument("--keys", help="comma-separated key names / combos, e.g. f1,f4,shift+6,wasd? no: w,a,s,d")
    g.add_argument("--combo", help="single combo, e.g. shift+6")
    g.add_argument("--hold", help="single key held down for --hold-ms (repeat test)")
    g.add_argument("--sequence", help="semicolon-separated combos/tokens, e.g. 'w:500; a:100; shift+6:200' "
                                       "(token[:hold_ms]; overrides --hold-ms per item)")
    ap.add_argument("--hold-ms", type=int, default=100, help="key-down duration per key (default 100)")
    ap.add_argument("--gap-ms", type=int, default=60, help="gap between keys (default 60)")
    ap.add_argument("--pre-ms", type=int, default=0, help="sleep before first key")
    ap.add_argument("--name", default="cua-test-uinput", help="virtual device name")
    args = ap.parse_args()

    plan = []  # list of (combo list, hold_ms)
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
    elif args.sequence is not None:
        for raw in args.sequence.split(";"):
            raw = raw.strip()
            if not raw:
                continue
            if ":" in raw:
                tok, hs = raw.rsplit(":", 1)
                hold = int(hs)
            else:
                tok, hold = raw, args.hold_ms
            plan.append((tok.split("+"), hold))

    try:
        inj = Injector(args.name)
    except Exception as e:
        print(f"ERROR: cannot create uinput device: {e}", file=sys.stderr)
        return 3
    try:
        if args.pre_ms:
            time.sleep(args.pre_ms / 1000.0)
        for combo, hold in plan:
            t0, t1 = inj.tap_combo(combo, hold_ms=hold, gap_ms=args.gap_ms)
            print(f"{t0:.6f}..{t1:.6f} ({t1-t0:.3f}s) {'+'.join(combo)}", flush=True)
    finally:
        inj.close()
        time.sleep(0.05)
    return 0


if __name__ == "__main__":
    sys.exit(main())
