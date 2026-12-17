#!/usr/bin/env bash
# Install / update cua-driver-kwin-fixes from the towgenik/cua-driver-kwin-fixes
# GitHub Releases page.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh | bash
#
# Env:
#   CUA_DRIVER_RS_VERSION=<bare version or full tag>  pin a release
#   CUA_DRIVER_RS_HOME=<dir>                         default ~/.cua-driver
#   CUA_DRIVER_RS_INSTALL_DIR=<dir>                  default ~/.local/bin
#   CUA_DRIVER_RS_KEEP_VERSIONS=<n>                  default 5
#   CUA_DRIVER_REPO=<owner/repo>                     default towgenik/cua-driver-kwin-fixes
#
# Installs a Linux binary tarball from our repo's release assets. Verifies
# SHA256SUMS when present, stages into ~/.cua-driver/packages/releases/<version>-<target>/,
# atomically swaps packages/current, links ~/.local/bin/cua-driver, and restarts
# the active cua-driver systemd user unit when one is running.
set -euo pipefail

REPO="${CUA_DRIVER_REPO:-towgenik/cua-driver-kwin-fixes}"
DOWNLOAD_BASE="${CUA_DRIVER_RS_DOWNLOAD_BASE_URL:-https://github.com/$REPO/releases/download}"
DOWNLOAD_BASE="${DOWNLOAD_BASE%/}"
HOME_DIR="${CUA_DRIVER_RS_HOME:-$HOME/.cua-driver}"
BIN_DIR="${CUA_DRIVER_RS_INSTALL_DIR:-$HOME/.local/bin}"
KEEP_VERSIONS="${CUA_DRIVER_RS_KEEP_VERSIONS:-5}"
TAG_PREFIX="cua-driver-rs-v"
NIGHTLY_TAG_PREFIX="nightly-cua-driver-rs-v"

OS="$(uname -s)"
ARCH="$(uname -m)"
case "$OS-$ARCH" in
  Linux-x86_64|Linux-amd64)
    LABEL="linux-x86_64"
    TARGET="x86_64-unknown-linux-gnu"
    ;;
  Linux-aarch64|Linux-arm64)
    LABEL="linux-arm64"
    TARGET="aarch64-unknown-linux-gnu"
    ;;
  *)
    echo "error: unsupported platform $OS/$ARCH (Linux x86_64/aarch64 supported)" >&2
    exit 1
    ;;
esac

for cmd in curl tar; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "error: $cmd not found on PATH" >&2; exit 1; }
done

log() { printf '==> %s\n' "$*"; }
err() { printf 'error: %s\n' "$*" >&2; }

resolve_version() {
  if [[ -n "${CUA_DRIVER_RS_VERSION:-}" ]]; then
    printf '%s' "$CUA_DRIVER_RS_VERSION"
    return 0
  fi
  local channel="stable"
  if [[ -f "$HOME_DIR/release-channel" ]]; then
    channel="$(tr -d '[:space:]' < "$HOME_DIR/release-channel" || true)"
  fi
  case "$channel" in
    nightly) channel="nightly" ;;
    stable|"") channel="stable" ;;
    *) err "invalid release channel '$channel' in $HOME_DIR/release-channel"; return 1 ;;
  esac
  curl -fsSL "https://api.github.com/repos/$REPO/releases?per_page=100" | python3 -c '
import json, re, sys
data = json.load(sys.stdin)
channel = sys.argv[1]
if channel == "nightly":
    pat = re.compile(r"^nightly-cua-driver-rs-v(\d+\.\d+\.\d+-nightly\.\d{8}\.[1-9]\d*)$")
else:
    pat = re.compile(r"^cua-driver-rs-v(\d+\.\d+\.\d+)$")
def key(v):
    main, _, pre = v.partition("-")
    parts = tuple(int(x) for x in main.split("."))
    if not pre:
        return (parts, 1, (0,))
    tail = pre.split(".")
    return (parts, 0, (int(tail[1]), int(tail[2])))
versions = []
for r in data:
    if r.get("draft"):
        continue
    tag = r.get("tag_name", "")
    m = pat.match(tag)
    if m:
        versions.append(m.group(1))
if not versions:
    sys.exit(1)
print(max(versions, key=key))
' "$channel"
}

VERSION_OR_TAG="$(resolve_version)" || { err "could not resolve a release from $REPO"; exit 1; }
case "$VERSION_OR_TAG" in
  "$NIGHTLY_TAG_PREFIX"*)
    TAG="$VERSION_OR_TAG"
    VERSION="${TAG#$NIGHTLY_TAG_PREFIX}"
    ;;
  "$TAG_PREFIX"*)
    TAG="$VERSION_OR_TAG"
    VERSION="${TAG#$TAG_PREFIX}"
    ;;
  *-nightly.*)
    VERSION="$VERSION_OR_TAG"
    TAG="${NIGHTLY_TAG_PREFIX}${VERSION}"
    ;;
  *)
    VERSION="$VERSION_OR_TAG"
    TAG="${TAG_PREFIX}${VERSION}"
    ;;
esac

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TARBALL="cua-driver-rs-${VERSION}-${LABEL}-binary.tar.gz"
URL="$DOWNLOAD_BASE/$TAG/$TARBALL"
log "downloading $URL"
curl -fsSL "$URL" -o "$TMP_DIR/$TARBALL"

# Verify SHA256SUMS when the release publishes it.
if curl -fsSL "$DOWNLOAD_BASE/$TAG/SHA256SUMS" -o "$TMP_DIR/SHA256SUMS" 2>/dev/null; then
  expected="$(awk -v f="$TARBALL" '$2 == f || $2 == "*" f { print $1; exit }' "$TMP_DIR/SHA256SUMS")"
  if [[ -z "$expected" ]]; then
    err "$TARBALL is not listed in $TAG/SHA256SUMS"
    exit 1
  fi
  actual="$(sha256sum "$TMP_DIR/$TARBALL" | awk '{print $1}')"
  if [[ "$actual" != "$expected" ]]; then
    err "checksum mismatch for $TARBALL (expected $expected, got $actual)"
    exit 1
  fi
  log "verified SHA256SUM for $TARBALL"
else
  err "warning: $TAG has no SHA256SUMS; installing without checksum verification" >&2
fi

log "extracting"
tar -xzf "$TMP_DIR/$TARBALL" -C "$TMP_DIR"
SRC="$TMP_DIR/cua-driver"
[[ -f "$SRC" ]] || { err "tarball does not contain cua-driver"; exit 1; }

PACKAGES_DIR="$HOME_DIR/packages"
RELEASES_DIR="$PACKAGES_DIR/releases"
CURRENT_LINK="$PACKAGES_DIR/current"
if [[ -z "$VERSION" ]]; then
  err "empty version"; exit 1
fi
VERSIONED_DIR="$RELEASES_DIR/${VERSION}-$TARGET"
mkdir -p "$VERSIONED_DIR"
install -m 0755 "$SRC" "$VERSIONED_DIR/cua-driver"
[[ -f "$TMP_DIR/cua-cursor-theme" ]] && install -m 0755 "$TMP_DIR/cua-cursor-theme" "$VERSIONED_DIR/cua-cursor-theme"
if [[ -d "$TMP_DIR/wayland-helper" ]]; then
  rm -rf "$VERSIONED_DIR/wayland-helper"
  mkdir -p "$VERSIONED_DIR/wayland-helper"
  cp -R "$TMP_DIR/wayland-helper/." "$VERSIONED_DIR/wayland-helper/"
fi

TMP_LINK="$PACKAGES_DIR/.current.$$"
rm -rf "$TMP_LINK"
ln -s "releases/${VERSION}-${TARGET}" "$TMP_LINK"
mv -Tf "$TMP_LINK" "$CURRENT_LINK" 2>/dev/null || { rm -rf "$CURRENT_LINK"; mv "$TMP_LINK" "$CURRENT_LINK"; }
log "current -> releases/${VERSION}-${TARGET}"

mkdir -p "$BIN_DIR"
ln -sfn "$CURRENT_LINK/cua-driver" "$BIN_DIR/cua-driver"
log "linked $BIN_DIR/cua-driver -> $CURRENT_LINK/cua-driver"

# GC old per-target release dirs, keeping current + N most recent.
if [[ "$KEEP_VERSIONS" =~ ^[0-9]+$ ]] && (( KEEP_VERSIONS > 0 )); then
  current_real="$(readlink -f "$CURRENT_LINK" 2>/dev/null || true)"
  find "$RELEASES_DIR" -mindepth 1 -maxdepth 1 -type d -name "*-$TARGET" -printf '%T@ %p\n' 2>/dev/null \
    | sort -rn | awk 'NR>'"$KEEP_VERSIONS"'{ $1=""; sub(/^ /,""); print }' \
    | while IFS= read -r old; do
        [[ -n "$old" && "$(readlink -f "$old")" != "$current_real" ]] && rm -rf -- "$old"
      done || true
fi

# Restart a managed daemon so it picks up the new binary. KillMode=process
# leaves apps launched by the driver alive.
restarted=0
if command -v systemctl >/dev/null 2>&1; then
  for unit in app-ai.cua.driver.service cua-driver.service; do
    if systemctl --user is-active --quiet "$unit" 2>/dev/null; then
      log "restarting systemd user unit $unit"
      systemctl --user restart "$unit" || log "warning: could not restart $unit"
      restarted=1
      break
    fi
  done
fi
if (( restarted == 0 )); then
  log "installed $CURRENT_LINK/cua-driver ($VERSION). Restart any running cua-driver daemon to pick it up."
fi

"$CURRENT_LINK/cua-driver" --version
