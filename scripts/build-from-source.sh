#!/usr/bin/env bash
# Clone the exact upstream cua-driver tag (sparse), apply our patch, and build
# a release binary with portal input + portal capture enabled.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="${CUA_DRIVER_SRC_DIR:-$REPO_ROOT/src}"
TAG="${CUA_DRIVER_UPSTREAM_TAG:-nightly-cua-driver-rs-v0.76.5-nightly.20261216.49717383645}"
PATCH="${CUA_DRIVER_PATCH_FILE:-$REPO_ROOT/cua-driver-fixes.patch}"
case "$PATCH" in /*) ;; *) PATCH="$PWD/$PATCH" ;; esac
TARGET_DIR="${CARGO_TARGET_DIR:-$REPO_ROOT/target}"
JOBS="${CARGO_BUILD_JOBS:-4}"

if [ ! -d "$SRC_DIR/.git" ]; then
  echo "==> Cloning trycua/cua @ $TAG (sparse: libs/cua-driver, libs/cua)"
  git clone --depth 1 --branch "$TAG" --filter=blob:none --sparse \
    https://github.com/trycua/cua.git "$SRC_DIR"
  git -C "$SRC_DIR" sparse-checkout set libs/cua-driver
  git -C "$SRC_DIR" sparse-checkout add libs/cua
fi

# cua-telemetry's build script embeds two repository JSON files; one lives
# outside the sparse libs/cua-driver cone. Materialize them if missing.
if [ ! -f "$SRC_DIR/libs/images/sandbox-images.json" ]; then
  mkdir -p "$SRC_DIR/libs/images"
  git -C "$SRC_DIR" show HEAD:libs/images/sandbox-images.json \
    > "$SRC_DIR/libs/images/sandbox-images.json"
fi
if [ ! -f "$SRC_DIR/libs/cua/crates/cua-teleport/src/ux/targets.json" ]; then
  mkdir -p "$SRC_DIR/libs/cua/crates/cua-teleport/src/ux"
  git -C "$SRC_DIR" show HEAD:libs/cua/crates/cua-teleport/src/ux/targets.json \
    > "$SRC_DIR/libs/cua/crates/cua-teleport/src/ux/targets.json"
fi

if git -C "$SRC_DIR" apply --reverse --check "$PATCH" >/dev/null 2>&1; then
  echo "==> Patch already applied in $SRC_DIR"
else
  echo "==> Applying $PATCH"
  git -C "$SRC_DIR" apply "$PATCH"
fi

cd "$SRC_DIR/libs/cua-driver/rust"
export CARGO_TARGET_DIR="$TARGET_DIR"
export CARGO_PROFILE_RELEASE_LTO="${CARGO_PROFILE_RELEASE_LTO:-thin}"
export CARGO_PROFILE_RELEASE_CODEGEN_UNITS="${CARGO_PROFILE_RELEASE_CODEGEN_UNITS:-16}"

echo "==> Building cua-driver (release, portal-input + portal-capture)"
cargo build --release --locked -p cua-driver \
  --features portal-input,portal-capture -j "$JOBS"

echo "==> Building cua-cursor-theme"
cargo build --release --locked -p cursor-theme-cli -j "$JOBS"

BIN="$TARGET_DIR/release/cua-driver"
test -x "$BIN"
test -x "$TARGET_DIR/release/cua-cursor-theme"
"$BIN" --version
"$BIN" manifest | python3 -c '
import json, sys
d = json.load(sys.stdin)
f = d["features"]
assert f["portal_input"] and f["portal_capture"] and f["wayland_native"], f
print("features:", f)
'
echo "==> Built $BIN"
