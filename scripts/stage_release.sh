#!/usr/bin/env bash
# Stage a locally built cua-driver binary into the package layout and swap the
# `current` symlink atomically. Does NOT restart the daemon. Requires an
# existing ~/.cua-driver/packages/current install (for the cursor theme; use
# scripts/install.sh for a first-time install). Run only after verifying the
# built binary exists, reports portal features, and is not a downgrade.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILT="${1:-$REPO_ROOT/target/release/cua-driver}"
PKG="${CUA_DRIVER_RS_HOME:-$HOME/.cua-driver}/packages"
PKG="${PKG%/}"
CURRENT_LINK="$PKG/current"

DIE() { echo "error: $*" >&2; exit 1; }
WARN() { echo "warning: $*" >&2; }

[ -x "$BUILT" ] || DIE "missing built binary: $BUILT"
[[ -e "$CURRENT_LINK" || -L "$CURRENT_LINK" ]] \
  || DIE "missing existing install at $CURRENT_LINK; run scripts/install.sh for a first-time install"
CUR="$(readlink -f "$CURRENT_LINK" 2>/dev/null || true)"
[ -d "$CUR" ] || DIE "current package link $CURRENT_LINK does not resolve to a directory"

VERSION="$("$BUILT" --version 2>/dev/null | awk '{print $2}')"
[ -n "$VERSION" ] || DIE "could not read version from $BUILT"
case "$(uname -m)" in
  x86_64|amd64) TARGET="x86_64-unknown-linux-gnu" ;;
  aarch64|arm64) TARGET="aarch64-unknown-linux-gnu" ;;
  *) DIE "unsupported architecture: $(uname -m)" ;;
esac
NEW_NAME="${CUA_DRIVER_RELEASE_NAME:-${VERSION}-${TARGET}}"
NEW="$PKG/releases/$NEW_NAME"

# Refuse an accidental downgrade when using the derived release name.
if [ -z "${CUA_DRIVER_RELEASE_NAME:-}" ] && [ "${CUA_DRIVER_ALLOW_DOWNGRADE:-0}" != "1" ]; then
  CUR_BASE="$(basename -- "$CUR")"
  CUR_VERSION="${CUR_BASE%-$TARGET}"
  if [ "$CUR_VERSION" != "$VERSION" ] && [ "$CUR_VERSION" != "$CUR_BASE" ]; then
    if ! printf '%s\n%s\n' "$CUR_VERSION" "$VERSION" | sort -V -C; then
      DIE "refusing to downgrade staged release from $CUR_VERSION to $VERSION (set CUA_DRIVER_ALLOW_DOWNGRADE=1 to override)"
    fi
  fi
fi

# Verify features before installing.
manifest="$(DO_NOT_TRACK=1 CUA_DRIVER_RS_TELEMETRY_ENABLED=false "$BUILT" manifest 2>/dev/null)"
python3 - "$manifest" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
f = d.get("features", {})
assert f.get("portal_input") is True, f"portal_input missing: {f}"
assert f.get("portal_capture") is True, f"portal_capture missing: {f}"
assert f.get("wayland_native") is True, f"wayland_native missing: {f}"
print("manifest ok:", d.get("binary_version"), f)
PY

RELEASES="$PKG/releases"
mkdir -p "$RELEASES"
STAGE="$(mktemp -d "$RELEASES/.stage-${NEW_NAME}.XXXXXX")"
OLD=""
TMP_LINK=""
cleanup() {
  [ -z "$STAGE" ] || [ ! -d "$STAGE" ] || rm -rf -- "$STAGE"
  [ -z "$TMP_LINK" ] || rm -f -- "$TMP_LINK"
  if [ -n "$OLD" ] && [ -d "$OLD" ] && [ ! -e "$NEW" ]; then
    mv -- "$OLD" "$NEW" 2>/dev/null || true
  fi
}
trap cleanup EXIT

install -m 755 "$BUILT" "$STAGE/cua-driver"
if [ -f "$CUR/cua-cursor-theme" ]; then
  install -m 755 "$CUR/cua-cursor-theme" "$STAGE/cua-cursor-theme"
else
  DIE "current release $CUR has no cua-cursor-theme; rerun scripts/install.sh"
fi
if [ -d "$CUR/wayland-helper" ]; then
  cp -a "$CUR/wayland-helper" "$STAGE/wayland-helper"
else
  WARN "current release $CUR has no wayland-helper (GNOME extension); staging without it"
fi
[ -f "$CUR/release.json" ] && cp -a "$CUR/release.json" "$STAGE/release.json" || true

if [ -e "$NEW" ]; then
  OLD="$RELEASES/.old-${NEW_NAME}-$$"
  rm -rf -- "$OLD"
  mv -- "$NEW" "$OLD"
fi
mv -- "$STAGE" "$NEW"
STAGE=""

TMP_LINK="$PKG/.current.new.$$"
rm -f -- "$TMP_LINK"
ln -s "releases/$NEW_NAME" "$TMP_LINK"
if ! mv -Tf -- "$TMP_LINK" "$CURRENT_LINK" 2>/dev/null; then
  if [ -e "$CURRENT_LINK" ] && [ ! -L "$CURRENT_LINK" ]; then
    mv -- "$CURRENT_LINK" "$PKG/.current-old.$$" 2>/dev/null || true
  fi
  rm -f -- "$CURRENT_LINK"
  mv -- "$TMP_LINK" "$CURRENT_LINK"
fi
TMP_LINK=""
[ -z "$OLD" ] || rm -rf -- "$OLD"
OLD=""
echo "staged $NEW and repointed $PKG/current"
readlink "$PKG/current"
