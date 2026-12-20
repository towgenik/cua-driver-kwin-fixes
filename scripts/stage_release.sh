#!/usr/bin/env bash
# Stage a locally built cua-driver release into the package layout and swap
# the `current` symlink atomically. Does NOT restart the daemon. Run only
# after verifying the release binary exists and reports both portal features.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILT="${1:-$REPO_ROOT/target/release/cua-driver}"
PKG="$HOME/.cua-driver/packages"
CUR="$(readlink -f "$PKG/current")"
NEW_NAME="${CUA_DRIVER_RELEASE_NAME:-0.76.5-nightly.20261220.1-x86_64-unknown-linux-gnu}"
NEW="$PKG/releases/$NEW_NAME"

[ -x "$BUILT" ] || { echo "missing built binary: $BUILT" >&2; exit 1; }
[ -d "$CUR" ] || { echo "missing current package dir: $CUR" >&2; exit 1; }

# Verify features before installing.
manifest="$("$BUILT" manifest)"
python3 - "$manifest" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
f = d.get("features", {})
assert f.get("portal_input") is True, f"portal_input missing: {f}"
assert f.get("portal_capture") is True, f"portal_capture missing: {f}"
print("manifest ok:", d.get("binary_version"), f)
PY

mkdir -p "$NEW"
install -m 755 "$BUILT" "$NEW/cua-driver.new"
mv -f "$NEW/cua-driver.new" "$NEW/cua-driver"
if [ "$CUR" != "$NEW" ]; then
  cp -a "$CUR/cua-cursor-theme" "$NEW/"
  cp -a "$CUR/wayland-helper" "$NEW/"
fi
ln -sfn "releases/$NEW_NAME" "$PKG/current.new"
mv -Tf "$PKG/current.new" "$PKG/current"
echo "staged $NEW and repointed $PKG/current"
readlink "$PKG/current"
