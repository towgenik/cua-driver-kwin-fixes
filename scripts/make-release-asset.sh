#!/usr/bin/env bash
# Build the Linux release tarball asset consumed by `cua-driver update` and
# scripts/install.sh:
#   cua-driver-rs-<version>-linux-x86_64-binary.tar.gz
# containing cua-driver, cua-cursor-theme, and wayland-helper/ at the archive root,
# plus a SHA256SUMS file.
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
PKG_CURRENT="$(readlink -f "${CUA_DRIVER_PACKAGES_CURRENT:-$HOME/.cua-driver/packages/current}")"

[ -x "$BIN" ] || { echo "missing executable: $BIN" >&2; exit 1; }
mkdir -p "$OUT_DIR"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

install -m 755 "$BIN" "$STAGE/cua-driver"
if [ -f "$PKG_CURRENT/cua-cursor-theme" ]; then
  install -m 755 "$PKG_CURRENT/cua-cursor-theme" "$STAGE/cua-cursor-theme"
elif [ -f "$REPO_ROOT/src/libs/cua-driver/cursor-theme/cua-cursor-theme" ]; then
  install -m 755 "$REPO_ROOT/src/libs/cua-driver/cursor-theme/cua-cursor-theme" "$STAGE/cua-cursor-theme"
fi
if [ -d "$PKG_CURRENT/wayland-helper" ]; then
  cp -R "$PKG_CURRENT/wayland-helper" "$STAGE/wayland-helper"
elif [ -d "$REPO_ROOT/src/libs/cua-driver/wayland-helper" ]; then
  cp -R "$REPO_ROOT/src/libs/cua-driver/wayland-helper" "$STAGE/wayland-helper"
fi
[ -f "$STAGE/cua-cursor-theme" ] || echo "warning: cua-cursor-theme not found; tarball will omit it" >&2

ASSET="cua-driver-rs-${VERSION}-linux-x86_64-binary.tar.gz"
tar -czf "$OUT_DIR/$ASSET" -C "$STAGE" cua-driver cua-cursor-theme wayland-helper 2>/dev/null \
  || tar -czf "$OUT_DIR/$ASSET" -C "$STAGE" $(cd "$STAGE" && ls)
(cd "$OUT_DIR" && sha256sum "$ASSET" > SHA256SUMS)
echo "wrote $OUT_DIR/$ASSET"
cat "$OUT_DIR/SHA256SUMS"
