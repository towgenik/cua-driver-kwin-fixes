#!/usr/bin/env bash
# Build the self-contained Linux release asset consumed by scripts/install.sh
# and `cua-driver update --apply`:
#   cua-driver-rs-<version>-linux-x86_64-binary.tar.gz
# containing cua-driver, cua-cursor-theme, wayland-helper/, kwin-target-helper/,
# skills/cua-driver/, tracker/models/, and systemd/ at the archive root, plus a
# SHA256SUMS file.
#
# Usage:
#   ./scripts/make-release-asset.sh <path-to-cua-driver> <version> <output-dir>
set -euo pipefail

if [ "$#" -lt 3 ]; then
  echo "usage: $0 <cua-driver-binary> <version> <output-dir>" >&2
  exit 2
fi

BIN="$1"
VERSION="$2"
OUT_DIR="$3"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SRC_ROOT="${CUA_DRIVER_SRC_ROOT:-$REPO_ROOT/src}"
PKG_CURRENT="$(readlink -f "${CUA_DRIVER_PACKAGES_CURRENT:-$HOME/.cua-driver/packages/current}" 2>/dev/null || true)"

DIE() { echo "error: $*" >&2; exit 1; }

[ -x "$BIN" ] || DIE "missing executable: $BIN"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-nightly\.[0-9]{8}\.[1-9][0-9]*)?$ ]] \
  || DIE "version must look like X.Y.Z or X.Y.Z-nightly.YYYYMMDD.N: $VERSION"
BIN_VERSION="$(DO_NOT_TRACK=1 CUA_DRIVER_RS_TELEMETRY_ENABLED=false "$BIN" --version 2>/dev/null | awk '{print $2}' || true)"
[ "$BIN_VERSION" = "$VERSION" ] \
  || DIE "binary version '$BIN_VERSION' does not match requested release version '$VERSION'"
DO_NOT_TRACK=1 CUA_DRIVER_RS_TELEMETRY_ENABLED=false "$BIN" manifest 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
f = d.get("features", {})
assert f.get("portal_input") is True, f"portal_input missing: {f}"
assert f.get("portal_capture") is True, f"portal_capture missing: {f}"
assert f.get("wayland_native") is True, f"wayland_native missing: {f}"
' || DIE "binary manifest is missing portal_input/portal_capture/wayland_native"

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

install -m 755 "$BIN" "$STAGE/cua-driver"

# Cursor overlay theme (built next to cua-driver by scripts/build-from-source.sh
# via `cargo build -p cursor-theme-cli`, or taken from the installed package).
BIN_DIR="$(dirname -- "$BIN")"
if [ -f "$BIN_DIR/cua-cursor-theme" ]; then
  install -m 755 "$BIN_DIR/cua-cursor-theme" "$STAGE/cua-cursor-theme"
elif [ -n "$PKG_CURRENT" ] && [ -f "$PKG_CURRENT/cua-cursor-theme" ]; then
  install -m 755 "$PKG_CURRENT/cua-cursor-theme" "$STAGE/cua-cursor-theme"
else
  DIE "cua-cursor-theme not found next to binary ($BIN_DIR) or in $PKG_CURRENT; build it with: cargo build --release --locked -p cursor-theme-cli"
fi

# GNOME Shell winrects extension (kept for compatibility; unused on KDE).
if [ -d "$SRC_ROOT/libs/cua-driver/wayland-helper" ]; then
  cp -a "$SRC_ROOT/libs/cua-driver/wayland-helper" "$STAGE/wayland-helper"
elif [ -n "$PKG_CURRENT" ] && [ -d "$PKG_CURRENT/wayland-helper" ]; then
  cp -a "$PKG_CURRENT/wayland-helper" "$STAGE/wayland-helper"
else
  echo "warning: wayland-helper (GNOME extension) not found; continuing without it" >&2
fi

# KWin target helper source (built locally against the target's KWin/Qt ABI).
HELPER_SRC="$SRC_ROOT/libs/cua-driver/kwin-target-helper"
for f in kwin_target_helper.cpp kwin_target_helper.json build-local.sh install.sh CMakeLists.txt README.md; do
  [ -f "$HELPER_SRC/$f" ] || DIE "missing KWin helper file: $HELPER_SRC/$f"
done
cp -a "$HELPER_SRC" "$STAGE/kwin-target-helper"
find "$STAGE/kwin-target-helper" -type d -name __pycache__ -prune -exec rm -rf {} + 2>/dev/null || true

# Patched skill pack bundled into the binary/install.
SKILLS_SRC="$SRC_ROOT/libs/cua-driver/rust/Skills/cua-driver"
[ -f "$SKILLS_SRC/SKILL.md" ] || DIE "missing skill pack: $SKILLS_SRC/SKILL.md"
mkdir -p "$STAGE/skills/cua-driver"
cp -a "$SKILLS_SRC"/*.md "$STAGE/skills/cua-driver/"

# Systemd unit + daemon wrapper scripts (reference copies; installer also embeds/generates them).
for f in app-ai.cua.driver.service cua-driver-serve cua-driver-env.sh cua-driver-mcp 91-cua-driver.conf; do
  [ -f "$REPO_ROOT/systemd/$f" ] || DIE "missing systemd file: $REPO_ROOT/systemd/$f"
done
mkdir -p "$STAGE/systemd"
cp -a "$REPO_ROOT/systemd"/app-ai.cua.driver.service \
      "$REPO_ROOT/systemd"/cua-driver-serve \
      "$REPO_ROOT/systemd"/cua-driver-env.sh \
      "$REPO_ROOT/systemd"/cua-driver-mcp \
      "$REPO_ROOT/systemd"/91-cua-driver.conf \
      "$STAGE/systemd/"

# Official NanoTrackV2 ONNX weights for the optional local tracker (Apache-2.0).
MODELS_DIR="${CUA_DRIVER_TRACKER_MODELS_DIR:-$REPO_ROOT/assets/tracker-models}"
MODEL_SHA_BACKBONE="530bdd0cd00f19afab79a863e71ba71e3312395a5dc9151af675082bdaaa2fc4"
MODEL_SHA_HEAD="0d8c0637be849f092cc7236cae02e55c8b9455ebe37ba50601d6115db4247cd9"
if [ -f "$MODELS_DIR/nanotrack_backbone_sim.onnx" ] && [ -f "$MODELS_DIR/nanotrack_head_sim.onnx" ]; then
  actual_backbone="$(sha256sum "$MODELS_DIR/nanotrack_backbone_sim.onnx" | awk '{print $1}')"
  actual_head="$(sha256sum "$MODELS_DIR/nanotrack_head_sim.onnx" | awk '{print $1}')"
  [ "$actual_backbone" = "$MODEL_SHA_BACKBONE" ] || DIE "unexpected NanoTrack backbone sha256: $actual_backbone"
  [ "$actual_head" = "$MODEL_SHA_HEAD" ] || DIE "unexpected NanoTrack head sha256: $actual_head"
  license_file=""
  for candidate in "$MODELS_DIR/NanoTrack-LICENSE" "$MODELS_DIR/LICENSE"; do
    if [ -f "$candidate" ]; then license_file="$candidate"; break; fi
  done
  [ -n "$license_file" ] || DIE "missing NanoTrack LICENSE in $MODELS_DIR"
  notice_file=""
  for candidate in "$MODELS_DIR/NOTICE"; do
    if [ -f "$candidate" ]; then notice_file="$candidate"; break; fi
  done
  [ -n "$notice_file" ] || DIE "missing NanoTrack NOTICE in $MODELS_DIR"
  mkdir -p "$STAGE/tracker/models"
  install -m 644 "$MODELS_DIR/nanotrack_backbone_sim.onnx" "$STAGE/tracker/models/"
  install -m 644 "$MODELS_DIR/nanotrack_head_sim.onnx" "$STAGE/tracker/models/"
  install -m 644 "$license_file" "$STAGE/tracker/models/LICENSE"
  install -m 644 "$notice_file" "$STAGE/tracker/models/NOTICE"
else
  [ "${CUA_DRIVER_SKIP_TRACKER_MODELS:-0}" = "1" ] \
    || DIE "NanoTrack model files not found in $MODELS_DIR (or set CUA_DRIVER_SKIP_TRACKER_MODELS=1)"
  echo "warning: skipping tracker models (CUA_DRIVER_SKIP_TRACKER_MODELS=1)"
fi

# Release metadata.
python3 - "$STAGE/release.json" "$VERSION" <<'PY'
import json, sys
path, version = sys.argv[1:3]
json.dump({
    "version": version,
    "target": "x86_64-unknown-linux-gnu",
    "helper_protocol": 6,
    "helper_effect": "cua_kwin_target_helper_p6",
}, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY

ASSET="cua-driver-rs-${VERSION}-linux-x86_64-binary.tar.gz"
tar_members=(cua-driver cua-cursor-theme kwin-target-helper skills systemd release.json)
[ -d "$STAGE/wayland-helper" ] && tar_members+=(wayland-helper)
[ -d "$STAGE/tracker" ] && tar_members+=(tracker)
tmp_asset="$OUT_DIR/.${ASSET}.tmp.$$"
tmp_sums="$OUT_DIR/.SHA256SUMS.tmp.$$"
rm -f -- "$tmp_asset" "$tmp_sums"
trap 'rm -rf "$STAGE" "$tmp_asset" "$tmp_sums"' EXIT
umask 022
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime='@0' \
  -C "$STAGE" -cf - "${tar_members[@]}" | gzip -n > "$tmp_asset" \
  || DIE "failed to create $ASSET"
mv -f -- "$tmp_asset" "$OUT_DIR/$ASSET"
(cd "$OUT_DIR" && sha256sum "$ASSET" > "$tmp_sums" && mv -f -- "$tmp_sums" SHA256SUMS) \
  || DIE "failed to write SHA256SUMS"
echo "wrote $OUT_DIR/$ASSET"
cat "$OUT_DIR/SHA256SUMS"

# Self-check: list expected top-level entries and verify checksum.
tar -tzf "$OUT_DIR/$ASSET" | awk -F/ '{print $1}' | sort -u | tr '\n' ' '; echo
(cd "$OUT_DIR" && sha256sum -c SHA256SUMS >/dev/null)
