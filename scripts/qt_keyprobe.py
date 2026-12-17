#!/usr/bin/env python3
"""Minimal PyQt6 key probe (runs natively on Wayland via QT_QPA_PLATFORM=wayland).

Shows a window and appends every QKeyEvent to a JSONL file:
{"t":..., "kind":"press"|"release", "key":..., "name":..., "text":..., "mods":..., "autorepeat":...}

Usage: qt_keyprobe.py /tmp/alt-input/keyprobe.jsonl
Terminate with SIGTERM/SIGINT or close the window.
"""
import json
import signal
import sys
import time

from PyQt6.QtCore import Qt
from PyQt6.QtGui import QKeySequence
from PyQt6.QtWidgets import QApplication, QLabel, QVBoxLayout, QWidget


class Probe(QWidget):
    def __init__(self, out_path):
        super().__init__()
        self.out_path = out_path
        self.setWindowTitle("altinput-keyprobe")
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setMinimumSize(520, 180)
        self.label = QLabel("press keys here")
        self.label.setStyleSheet("font-size: 22px; padding: 12px;")
        lay = QVBoxLayout(self)
        lay.addWidget(self.label)
        self.log("start")

    def log(self, kind, **kw):
        rec = {"t": round(time.time(), 6), "kind": kind, **kw}
        with open(self.out_path, "a", encoding="utf-8") as f:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            f.flush()

    def keyPressEvent(self, ev):
        self.log("press", key=int(ev.key()), name=QKeySequence(ev.key()).toString(),
                 text=ev.text(), mods=int(ev.modifiers().value), autorepeat=bool(ev.isAutoRepeat()))
        self.label.setText(f"press: name={QKeySequence(ev.key()).toString()!r} text={ev.text()!r} "
                           f"mods={int(ev.modifiers().value)} repeat={ev.isAutoRepeat()}")
        ev.accept()

    def keyReleaseEvent(self, ev):
        self.log("release", key=int(ev.key()), name=QKeySequence(ev.key()).toString(),
                 text=ev.text(), mods=int(ev.modifiers().value), autorepeat=bool(ev.isAutoRepeat()))
        ev.accept()


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "/tmp/alt-input/keyprobe.jsonl"
    app = QApplication(sys.argv[:1])
    app.setApplicationName("altinput-keyprobe")
    w = Probe(out)
    w.show()
    w.raise_()
    w.activateWindow()
    signal.signal(signal.SIGTERM, lambda *_: app.quit())
    signal.signal(signal.SIGINT, lambda *_: app.quit())
    app.exec()
    return 0


if __name__ == "__main__":
    sys.exit(main())
