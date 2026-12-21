#!/usr/bin/env bash
# Cua Driver installer / updater for KDE Plasma 6 (KWin Wayland).
#
# Installs the patched cua-driver release into ~/.cua-driver, installs the
# user service/desktop identity used by KDE's portal, builds the matching KWin
# target helper plugin, installs the patched skill pack, and optionally
# provisions the local OpenCV TrackerNano runtime.
#
# Quick start (run as your normal desktop user inside Plasma Wayland):
#   curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh | bash
#
# Options:
#   --install-deps       Install distro packages needed for the KWin helper (uses sudo)
#   --with-tracker       Install the optional local OpenCV TrackerNano runtime
#   --no-tracker         Do not install the optional tracker
#   --no-helper          Skip the KWin helper plugin
#   --user-helper        Install the KWin helper under ~/.local instead of the system Qt plugin dir
#   --system-helper      Install the KWin helper in the system Qt plugin dir (default)
#   --no-skills          Skip bundled skill pack / agent links (--with-skills refreshes)
#   --no-service         Skip systemd user service installation (--with-service installs/restarts)
#   --non-interactive    Never prompt or read /dev/tty (for agents/updaters)
#   --yes, -y            Assume yes for confirmation prompts
#   --version <ver>      Pin a release version (same as CUA_DRIVER_RS_VERSION)
#   --local-asset <tgz>  Install from a local release tarball (development/testing)
#   --uninstall          Remove the installed driver, helper, service, desktop integration
#   --purge              With --uninstall, also remove user data/config/token/tracker
#   -h, --help           Show this help
#
# Environment: CUA_DRIVER_REPO, CUA_DRIVER_RS_DOWNLOAD_BASE_URL,
#   CUA_DRIVER_RS_VERSION, CUA_DRIVER_RS_HOME, CUA_DRIVER_RS_INSTALL_DIR,
#   CUA_DRIVER_RS_KEEP_VERSIONS, CUA_DRIVER_INSTALL_DEPS,
#   CUA_DRIVER_INSTALL_TRACKER, CUA_DRIVER_INSTALL_HELPER,
#   CUA_DRIVER_INSTALL_SKILLS, CUA_DRIVER_INSTALL_SERVICE,
#   CUA_DRIVER_NONINTERACTIVE, CUA_DRIVER_ASSUME_YES, CUA_DRIVER_LOCAL_ASSET.
set -euo pipefail

REPO="${CUA_DRIVER_REPO:-towgenik/cua-driver-kwin-fixes}"
INSTALLER_URL="https://raw.githubusercontent.com/$REPO/main/scripts/install.sh"
DOWNLOAD_BASE="${CUA_DRIVER_RS_DOWNLOAD_BASE_URL:-https://github.com/$REPO/releases/download}"
DOWNLOAD_BASE="${DOWNLOAD_BASE%/}"
HOME_DIR="${CUA_DRIVER_RS_HOME:-$HOME/.cua-driver}"
HOME_DIR="${HOME_DIR%/}"
BIN_DIR="${CUA_DRIVER_RS_INSTALL_DIR:-$HOME/.local/bin}"
BIN_DIR="${BIN_DIR%/}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
DATA_HOME="${DATA_HOME%/}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CONFIG_HOME="${CONFIG_HOME%/}"
CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
CACHE_HOME="${CACHE_HOME%/}"
KEEP_VERSIONS="${CUA_DRIVER_RS_KEEP_VERSIONS:-5}"
TAG_PREFIX="cua-driver-rs-v"
NIGHTLY_TAG_PREFIX="nightly-cua-driver-rs-v"

INSTALL_DEPS="${CUA_DRIVER_INSTALL_DEPS:-0}"
TRACKER_OPT="${CUA_DRIVER_INSTALL_TRACKER:-auto}"
HELPER_OPT="${CUA_DRIVER_INSTALL_HELPER:-auto}"
SKILLS_OPT="${CUA_DRIVER_INSTALL_SKILLS:-auto}"
SERVICE_OPT="${CUA_DRIVER_INSTALL_SERVICE:-auto}"
TRACKER_EXPLICIT=0; [[ -n "${CUA_DRIVER_INSTALL_TRACKER:-}" ]] && TRACKER_EXPLICIT=1
HELPER_EXPLICIT=0; [[ -n "${CUA_DRIVER_INSTALL_HELPER:-}" ]] && HELPER_EXPLICIT=1
SKILLS_EXPLICIT=0; [[ -n "${CUA_DRIVER_INSTALL_SKILLS:-}" ]] && SKILLS_EXPLICIT=1
SERVICE_EXPLICIT=0; [[ -n "${CUA_DRIVER_INSTALL_SERVICE:-}" ]] && SERVICE_EXPLICIT=1
INSTALL_DIR_ENV_SET=0; [[ -n "${CUA_DRIVER_RS_INSTALL_DIR:-}" ]] && INSTALL_DIR_ENV_SET=1
NONINTERACTIVE="${CUA_DRIVER_NONINTERACTIVE:-0}"
ASSUME_YES="${CUA_DRIVER_ASSUME_YES:-0}"
VERSION_PIN="${CUA_DRIVER_RS_VERSION:-}"
LOCAL_ASSET="${CUA_DRIVER_LOCAL_ASSET:-}"
ALLOW_UNVERIFIED="${CUA_DRIVER_RS_ALLOW_UNVERIFIED:-0}"
SKIP_KWIN_SWITCH="${CUA_DRIVER_SKIP_KWIN_SWITCH:-0}"
UPDATE_MODE=0
if [[ "${CUA_DRIVER_INSTALL_CHANNEL:-}" == "update_apply" ]]; then
  UPDATE_MODE=1
  NONINTERACTIVE=1
fi
UNINSTALL=0
PURGE=0

TMP_DIR=""
BUILD_LOG=""
STAGE_DIR=""
OLD_TARGET_DIR=""
OLD_TARGET_PATH=""
PLUGIN_TMP=""
cleanup() {
  if [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]]; then
    rm -rf -- "$TMP_DIR"
  fi
  if [[ -n "${STAGE_DIR:-}" && -d "$STAGE_DIR" ]]; then
    rm -rf -- "$STAGE_DIR"
  fi
  if [[ -n "${OLD_TARGET_DIR:-}" && -d "$OLD_TARGET_DIR" && -n "${OLD_TARGET_PATH:-}" && ! -e "$OLD_TARGET_PATH" ]]; then
    mv -- "$OLD_TARGET_DIR" "$OLD_TARGET_PATH" 2>/dev/null || true
  fi
  if [[ -n "${PLUGIN_TMP:-}" && -e "$PLUGIN_TMP" ]]; then
    rm -f -- "$PLUGIN_TMP" 2>/dev/null || true
  fi
}
trap cleanup EXIT

log()  { printf '==> %s\n' "$*"; }
step() { printf '==> [%s] %s\n' "$1" "$2"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
err()  { printf 'error: %s\n' "$*" >&2; }
die()  { err "$*"; exit 1; }

usage() {
  cat <<'EOF'
Cua Driver installer / updater for KDE Plasma 6 (KWin Wayland).

Usage:
  curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh | bash
  curl ... | bash -s -- [options]

Options:
  --install-deps       Install distro packages needed for the KWin helper (uses sudo)
  --with-tracker       Install the optional local OpenCV TrackerNano runtime
  --no-tracker         Do not install the optional tracker
  --no-helper          Skip the KWin helper plugin
  --user-helper        Install the KWin helper under ~/.local instead of the system Qt plugin dir
  --system-helper      Install the KWin helper in the system Qt plugin dir (default)
  --no-skills          Do not install the bundled skill pack / agent links
  --with-skills        Install/refresh the bundled skill pack (override remembered --no-skills)
  --no-service         Do not install or restart the systemd user service
  --with-service       Install/restart the systemd user service (override remembered --no-service)
  --non-interactive    Never prompt or read /dev/tty (for agents/updaters)
  --yes, -y            Assume yes for confirmation prompts
  --version <ver>      Pin a release version (same as CUA_DRIVER_RS_VERSION)
  --local-asset <tgz>  Install from a local release tarball (development/testing)
  --uninstall          Remove the installed driver, helper, service, desktop integration
  --purge              With --uninstall, also remove user data/config/token/tracker
  -h, --help           Show this help

Run as your normal desktop user from a terminal inside your logged-in KDE
Plasma 6 Wayland session. Do not run with sudo; the installer calls sudo only
for distro packages or the system KWin helper file.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-deps) INSTALL_DEPS=1 ;;
    --with-tracker) TRACKER_OPT=yes; TRACKER_EXPLICIT=1 ;;
    --no-tracker) TRACKER_OPT=no; TRACKER_EXPLICIT=1 ;;
    --no-helper) HELPER_OPT=no; HELPER_EXPLICIT=1 ;;
    --user-helper) HELPER_OPT=user; HELPER_EXPLICIT=1 ;;
    --system-helper) HELPER_OPT=system; HELPER_EXPLICIT=1 ;;
    --with-skills) SKILLS_OPT=auto; SKILLS_EXPLICIT=1 ;;
    --no-skills) SKILLS_OPT=no; SKILLS_EXPLICIT=1 ;;
    --with-service) SERVICE_OPT=auto; SERVICE_EXPLICIT=1 ;;
    --no-service) SERVICE_OPT=no; SERVICE_EXPLICIT=1 ;;
    --non-interactive) NONINTERACTIVE=1 ;;
    --yes|-y) ASSUME_YES=1 ;;
    --version)
      [[ $# -ge 2 ]] || die "--version needs a value"
      VERSION_PIN="$2"; shift ;;
    --version=*) VERSION_PIN="${1#*=}" ;;
    --local-asset)
      [[ $# -ge 2 ]] || die "--local-asset needs a path"
      LOCAL_ASSET="$2"; shift ;;
    --local-asset=*) LOCAL_ASSET="${1#*=}" ;;
    --uninstall) UNINSTALL=1 ;;
    --purge) PURGE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (try --help)" ;;
  esac
  shift
done

if [[ -z "$HOME_DIR" || "$HOME_DIR" == "/" || "$HOME_DIR" == "$HOME" ]]; then
  die "refusing to use unsafe install home '$HOME_DIR' (CUA_DRIVER_RS_HOME must be a dedicated directory such as ~/.cua-driver). Nothing was changed."
fi
if [[ -z "$BIN_DIR" || "$BIN_DIR" == "/" ]]; then
  die "refusing to use unsafe install dir '$BIN_DIR' (CUA_DRIVER_RS_INSTALL_DIR must not be /). Nothing was changed."
fi
if [[ "$PURGE" == 1 && "$UNINSTALL" != 1 ]]; then
  die "--purge only applies together with --uninstall. Nothing was changed."
fi

# Remembered choices from a previous install (e.g. --user-helper, --no-service)
# are reused unless the caller explicitly set the option again or asked for
# --uninstall. This keeps `cua-driver update --apply` (which passes no flags)
# consistent with how the user originally installed.
if [[ "$UNINSTALL" != 1 && -f "$HOME_DIR/install-options" ]]; then
  state_helper="" state_service="" state_skills="" state_tracker="" state_install_dir=""
  while IFS='=' read -r state_key state_val; do
    case "$state_key" in
      helper) [[ "$state_val" =~ ^(system|user|no)$ ]] && state_helper="$state_val" ;;
      service) [[ "$state_val" =~ ^(auto|no)$ ]] && state_service="$state_val" ;;
      skills) [[ "$state_val" =~ ^(auto|no)$ ]] && state_skills="$state_val" ;;
      tracker) [[ "$state_val" =~ ^(auto|yes|no)$ ]] && state_tracker="$state_val" ;;
      install_dir) [[ "$state_val" == /* ]] && state_install_dir="$state_val" ;;
    esac
  done < "$HOME_DIR/install-options"
  [[ "$HELPER_EXPLICIT" == 0 && -n "$state_helper" ]] && HELPER_OPT="$state_helper"
  [[ "$SERVICE_EXPLICIT" == 0 && -n "$state_service" ]] && SERVICE_OPT="$state_service"
  [[ "$SKILLS_EXPLICIT" == 0 && -n "$state_skills" ]] && SKILLS_OPT="$state_skills"
  [[ "$TRACKER_EXPLICIT" == 0 && -n "$state_tracker" ]] && TRACKER_OPT="$state_tracker"
  if [[ "$INSTALL_DIR_ENV_SET" == 0 && -n "$state_install_dir" ]]; then
    BIN_DIR="${state_install_dir%/}"
  fi
fi

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

have() { command -v "$1" >/dev/null 2>&1; }

have_tty() {
  [[ -r /dev/tty && -w /dev/tty ]] && (exec 3<>/dev/tty) 2>/dev/null
}

# Ask a yes/no question. Reads /dev/tty because stdin is the curl pipe under
# `curl | bash`. Without a terminal (or in --non-interactive mode without
# --yes) prompts fail safe/decline; they never silently assume yes.
confirm() {
  local question="$1" default="${2:-n}" reply suffix
  if [[ "$NONINTERACTIVE" == 1 ]]; then
    [[ "$ASSUME_YES" == 1 ]]
    return
  fi
  if [[ "$ASSUME_YES" == 1 ]]; then
    return 0
  fi
  if have_tty; then
    exec 3<>/dev/tty
    if [[ "$default" == y ]]; then suffix="Y/n"; else suffix="y/N"; fi
    printf '%s [%s] ' "$question" "$suffix" >&3
    if IFS= read -r reply <&3; then
      exec 3>&-
      reply="${reply:-$default}"
      [[ "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]
      return
    fi
    exec 3>&-
    return 1
  fi
  return 1
}

sudo_ready_noninteractive() {
  [[ "$(id -u)" == 0 ]] && return 0
  have sudo && sudo -n true 2>/dev/null
}

run_sudo() {
  if [[ "$(id -u)" == 0 ]]; then
    "$@"
    return
  fi
  if ! have sudo; then
    err "administrator rights are required for: $* (sudo not found)"
    return 1
  fi
  if [[ "$NONINTERACTIVE" == 1 ]]; then
    if sudo -n true 2>/dev/null; then
      sudo -n "$@"
      return
    fi
    err "administrator permission is required for: $* (non-interactive sudo unavailable)"
    return 1
  fi
  if ! have_tty; then
    err "administrator permission is required for: $* but no terminal is available to enter your sudo password"
    return 1
  fi
  sudo "$@"
}

write_managed_file() {
  local path="$1" mode="$2" tmp
  mkdir -p "$(dirname -- "$path")"
  tmp="$(mktemp "${path}.tmp.XXXXXX")"
  cat > "$tmp"
  chmod "$mode" "$tmp"
  if [[ -f "$path" ]] && cmp -s -- "$tmp" "$path"; then
    rm -f -- "$tmp"
  else
    mv -f -- "$tmp" "$path"
  fi
}

installed_flags() {
  local -a f=()
  [[ "$INSTALL_DEPS" == 1 ]] && f+=(--install-deps)
  [[ "$TRACKER_OPT" == yes ]] && f+=(--with-tracker)
  [[ "$TRACKER_OPT" == no ]] && f+=(--no-tracker)
  [[ "$HELPER_OPT" == no ]] && f+=(--no-helper)
  [[ "$HELPER_OPT" == user ]] && f+=(--user-helper)
  [[ "$SKILLS_OPT" == no ]] && f+=(--no-skills)
  [[ "$SERVICE_OPT" == no ]] && f+=(--no-service)
  [[ -n "$VERSION_PIN" ]] && f+=(--version "$VERSION_PIN")
  printf '%s' "${f[*]}"
}

save_install_options() {
  local helper_state service_state skills_state
  case "$HELPER_OPT" in
    no) helper_state="no" ;;
    user) helper_state="user" ;;
    *) if [[ "${PLUGIN_MODE:-skip}" == "user" ]]; then helper_state="user"; else helper_state="system"; fi ;;
  esac
  if [[ "$SERVICE_OPT" == "no" ]]; then service_state="no"; else service_state="auto"; fi
  if [[ "$SKILLS_OPT" == "no" ]]; then skills_state="no"; else skills_state="auto"; fi
  printf 'helper=%s\nservice=%s\nskills=%s\ntracker=%s\ninstall_dir=%s\n' \
    "$helper_state" "$service_state" "$skills_state" "$TRACKER_OPT" "$BIN_DIR" \
    | write_managed_file "$HOME_DIR/install-options" 0644
}

needs_user_message() {
  local flags
  flags="$(installed_flags)"
  printf '\nNEEDS_USER: administrator permission is required to finish the Cua Driver install.\n' >&2
  printf 'Run this command in your own desktop terminal (sudo will prompt there for your password):\n\n' >&2
  if [[ -n "$flags" ]]; then
    printf '  curl -fsSL %s | bash -s -- %s\n\n' "$INSTALLER_URL" "$flags" >&2
  else
    printf '  curl -fsSL %s | bash\n\n' "$INSTALLER_URL" >&2
  fi
  printf 'Nothing was changed by this run.\n' >&2
}

# ---------------------------------------------------------------------------
# preflight
# ---------------------------------------------------------------------------

ARCH="$(uname -m)"
OS="$(uname -s)"
case "$OS-$ARCH" in
  Linux-x86_64|Linux-amd64)
    LABEL="linux-x86_64"
    TARGET="x86_64-unknown-linux-gnu"
    ;;
  *)
    die "unsupported platform $OS/$ARCH: this installer supports Linux x86_64 only. Nothing was changed."
    ;;
esac

for cmd in curl tar sha256sum python3 mktemp install grep sed awk; do
  have "$cmd" || die "required command not found: $cmd. Install it and rerun. Nothing was changed."
done

if [[ "$(id -u)" == 0 ]]; then
  die "run this installer as your normal desktop user, not root and not with sudo (it calls sudo only for distro packages). Nothing was changed."
fi

is_kde_session() {
  local desktop="${XDG_CURRENT_DESKTOP:-}"
  [[ "${desktop,,}" == *kde* ]] && return 0
  [[ "${KDE_SESSION_VERSION:-}" == 6 ]] && return 0
  return 1
}

find_wayland_socket() {
  local runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" sock
  if [[ -n "${WAYLAND_DISPLAY:-}" && -S "$runtime/$WAYLAND_DISPLAY" ]]; then
    printf '%s\n' "$runtime/$WAYLAND_DISPLAY"
    return 0
  fi
  for sock in "$runtime"/wayland-*; do
    if [[ -S "$sock" ]]; then
      printf '%s\n' "$sock"
      return 0
    fi
  done
  return 1
}

check_session_preflight() {
  local problems=0 kwin_ver
  if ! is_kde_session; then
    err "not a KDE Plasma 6 session (XDG_CURRENT_DESKTOP='${XDG_CURRENT_DESKTOP:-}', KDE_SESSION_VERSION='${KDE_SESSION_VERSION:-}')."
    problems=1
  fi
  if [[ "${XDG_SESSION_TYPE:-wayland}" != "wayland" ]]; then
    err "session type is '${XDG_SESSION_TYPE:-unknown}', not Wayland."
    problems=1
  fi
  if ! find_wayland_socket >/dev/null; then
    err "no live Wayland socket in ${XDG_RUNTIME_DIR:-/run/user/$(id -u)} (run from a terminal inside your logged-in Plasma Wayland desktop)."
    problems=1
  fi
  if ! pgrep -u "$(id -u)" -x kwin_wayland >/dev/null 2>&1; then
    err "kwin_wayland is not running for this user."
    problems=1
  fi
  if ! have kwin_wayland; then
    err "kwin_wayland was not found; install KDE Plasma 6 (KWin 6.6+) first."
    problems=1
  else
    kwin_ver="$(kwin_wayland --version 2>/dev/null | awk '{print $2}' | head -n1)"
    if [[ ! "$kwin_ver" =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
      err "could not determine the installed KWin version."
      problems=1
    elif ! awk -v v="$kwin_ver" 'BEGIN { split(v, a, "."); exit !(a[1] > 6 || (a[1] == 6 && a[2] >= 6)) }'; then
      err "KWin $kwin_ver is too old: the protocol-6 helper requires KWin 6.6 or newer (6.8+ verified; stock Debian 13 KWin 6.3 lacks the required APIs). Update KDE Plasma/KWin and rerun. Nothing was changed."
      problems=1
    fi
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    err "the systemd user manager is not reachable for this session. Log into your Plasma session normally (not a TTY/SSH shell) and rerun."
    problems=1
  fi
  if [[ "$problems" != 0 ]]; then
    die "preflight failed; this is not a supported live KDE Plasma 6 Wayland desktop session. Nothing was changed."
  fi
}

# ---------------------------------------------------------------------------
# distribution package helpers (KWin helper build dependencies)
# ---------------------------------------------------------------------------

PKG_MGR=""
detect_pkg_mgr() {
  if have pacman; then PKG_MGR="pacman"
  elif have apt-get; then PKG_MGR="apt"
  elif have dnf; then PKG_MGR="dnf"
  elif have zypper; then PKG_MGR="zypper"
  else PKG_MGR=""
  fi
}

helper_pkgs_arch=(base-devel cmake pkgconf extra-cmake-modules glib2 qt6-base qt6-declarative kwin kcoreaddons kconfig kwindowsystem kglobalaccel wayland libepoxy vulkan-headers libdrm libxkbcommon libglvnd mesa)
helper_pkgs_debian=(cmake g++ make pkg-config extra-cmake-modules libglib2.0-bin libkf6config-bin qt6-base-dev qt6-declarative-dev kwin-dev kwin-wayland libkf6coreaddons-dev libkf6config-dev libkf6windowsystem-dev libkf6globalaccel-dev libwayland-dev libepoxy-dev libdrm-dev libxkbcommon-dev libegl-dev libgbm-dev libvulkan-dev)
helper_pkgs_fedora=(cmake gcc-c++ make pkgconf extra-cmake-modules glib2 kf6-kconfig qt6-qtbase-devel qt6-qtdeclarative-devel kwin kwin-devel kf6-kcoreaddons-devel kf6-kconfig-devel kf6-kwindowsystem-devel kf6-kglobalaccel-devel wayland-devel libepoxy-devel libdrm-devel libxkbcommon-devel mesa-libEGL-devel mesa-libgbm-devel vulkan-headers)
helper_pkgs_suse=(kwin6 kwin6-devel cmake make gcc-c++ pkgconf kf6-extra-cmake-modules glib2-tools kf6-kconfig qt6-base-devel qt6-declarative-devel kf6-kcoreaddons-devel kf6-kconfig-devel kf6-kwindowsystem-devel kf6-kglobalaccel-devel libdrm-devel libepoxy-devel wayland-devel libxkbcommon-devel Mesa-libEGL-devel libgbm-devel vulkan-devel)
tracker_pkgs_arch=(python-pip)
tracker_pkgs_debian=(python3-venv python3-pip)
tracker_pkgs_fedora=(python3-pip)
tracker_pkgs_suse=(python3-pip)

tracker_pkgs_for_mgr() {
  case "$PKG_MGR" in
    pacman) printf '%s\n' "${tracker_pkgs_arch[@]}" ;;
    apt) printf '%s\n' "${tracker_pkgs_debian[@]}" ;;
    dnf) printf '%s\n' "${tracker_pkgs_fedora[@]}" ;;
    zypper) printf '%s\n' "${tracker_pkgs_suse[@]}" ;;
  esac
}

helper_pkgs_for_mgr() {
  case "$PKG_MGR" in
    pacman) printf '%s\n' "${helper_pkgs_arch[@]}" ;;
    apt) printf '%s\n' "${helper_pkgs_debian[@]}" ;;
    dnf) printf '%s\n' "${helper_pkgs_fedora[@]}" ;;
    zypper) printf '%s\n' "${helper_pkgs_suse[@]}" ;;
  esac
}

install_packages() {
  local -a packages=("$@")
  [[ ${#packages[@]} -gt 0 ]] || return 0
  detect_pkg_mgr
  case "$PKG_MGR" in
    pacman)
      log "installing distro packages with pacman: ${packages[*]}"
      run_sudo pacman -S --needed --noconfirm "${packages[@]}"
      ;;
    apt)
      log "installing distro packages with apt: ${packages[*]}"
      run_sudo env DEBIAN_FRONTEND=noninteractive apt-get update -qq
      run_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"
      ;;
    dnf)
      log "installing distro packages with dnf: ${packages[*]}"
      run_sudo dnf install -y "${packages[@]}"
      ;;
    zypper)
      log "installing distro packages with zypper: ${packages[*]}"
      run_sudo zypper --non-interactive --quiet install "${packages[@]}"
      ;;
    *)
      err "unsupported package manager (supported: pacman, apt, dnf, zypper). Install these packages manually: ${packages[*]}"
      return 1
      ;;
  esac
}

find_moc() {
  local candidate
  for candidate in \
    "${QT6_MOC:-}" \
    "$(qmake6 -query QT_HOST_LIBEXECS 2>/dev/null || true)/moc" \
    "$(qtpaths6 --query QT_HOST_LIBEXECS 2>/dev/null || true)/moc" \
    "$(pkg-config --variable=libexecdir Qt6Core 2>/dev/null || true)/moc" \
    /usr/lib/qt6/moc /usr/lib/qt6/libexec/moc /usr/lib64/qt6/moc \
    /usr/lib64/qt6/libexec/moc /usr/bin/moc6; do
    if [[ -n "$candidate" && -x "$candidate" ]] && "$candidate" -v 2>&1 | grep -q 'moc 6'; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

kwin_headers_dir() {
  local base
  for base in /usr/include /usr/local/include; do
    if [[ -f "$base/kwin/scene/outlinedborderitem.h" ]]; then
      printf '%s\n' "$base"
      return 0
    fi
  done
  return 1
}

kf6_include_dirs() {
  local base dir found=0
  for base in /usr/include /usr/local/include; do
    [[ -d "$base" ]] || continue
    for dir in KConfigCore KConfig KCoreAddons KWindowSystem; do
      if [[ -d "$base/KF6/$dir" ]]; then
        printf '%s\n' "$base/KF6/$dir"
        found=1
      elif [[ -d "$base/$dir" ]]; then
        printf '%s\n' "$base/$dir"
        found=1
      fi
    done
  done
  [[ "$found" == 1 ]]
}

helper_deps_reason() {
  command -v g++ >/dev/null 2>&1 || { echo "g++ not found"; return 0; }
  command -v pkg-config >/dev/null 2>&1 || { echo "pkg-config not found"; return 0; }
  local mod
  for mod in Qt6Core Qt6DBus Qt6Gui Qt6Widgets Qt6Quick wayland-server epoxy libdrm xkbcommon egl gbm; do
    if ! pkg-config --exists "$mod" 2>/dev/null; then
      echo "pkg-config module $mod not found"
      return 0
    fi
  done
  find_moc >/dev/null 2>&1 || { echo "Qt6 moc not found"; return 0; }
  kwin_headers_dir >/dev/null 2>&1 || { echo "KWin development headers (kwin/scene/outlinedborderitem.h) not found"; return 0; }
  kf6_include_dirs >/dev/null 2>&1 || { echo "KF6 development headers (KConfigCore/KCoreAddons/KWindowSystem) not found"; return 0; }
  local base
  local vulkan_found=0
  for base in /usr/include /usr/local/include; do
    if [[ -f "$base/vulkan/vulkan.hpp" || -f "$base/vulkan/vulkan.h" ]]; then vulkan_found=1; break; fi
  done
  [[ "$vulkan_found" == 1 ]] || { echo "Vulkan headers (vulkan/vulkan.hpp) not found"; return 0; }
}

runtime_dep_reason() {
  command -v gdbus >/dev/null 2>&1 || { echo "gdbus not found"; return 0; }
  command -v kwriteconfig6 >/dev/null 2>&1 || { echo "kwriteconfig6 not found"; return 0; }
}

build_helper_plugin_cmake() {
  local out="$1" build so
  BUILD_LOG="$TMP_DIR/helper-build.log"
  build="$TMP_DIR/helper-build-cmake"
  rm -rf "$build"
  mkdir -p "$build"
  {
    cmake -S "$HELPER_SRC" -B "$build" -DCMAKE_BUILD_TYPE=Release
    cmake --build "$build" --parallel "${CUA_DRIVER_BUILD_JOBS:-$(nproc 2>/dev/null || echo 4)}"
  } > "$BUILD_LOG" 2>&1 || return 1
  so="$(find "$build" -type f -name '*.so' | head -n1)"
  if [[ -z "$so" || ! -s "$so" ]]; then
    echo "CMake build produced no shared library" >> "$BUILD_LOG"
    return 1
  fi
  cp -- "$so" "$out"
}

build_helper_plugin_gxx() {
  local out="$1" build moc token
  BUILD_LOG="$TMP_DIR/helper-build.log"
  build="$TMP_DIR/helper-build"
  rm -rf "$build"
  mkdir -p "$build"
  cp "$HELPER_SRC/kwin_target_helper.cpp" "$HELPER_SRC/kwin_target_helper.json" "$build/"
  moc="$(find_moc)" || { echo "Qt6 moc not found" > "$BUILD_LOG"; return 1; }

  local -a incs=(-I/usr/include)
  while IFS= read -r token; do
    [[ -n "$token" ]] && incs+=("$token")
  done < <(pkg-config --cflags-only-I Qt6Core Qt6DBus Qt6Gui Qt6Widgets Qt6Quick wayland-server epoxy | tr ' ' '\n')
  local extra_mod
  for extra_mod in libdrm xkbcommon egl gbm; do
    if pkg-config --exists "$extra_mod" 2>/dev/null; then
      while IFS= read -r token; do
        [[ -n "$token" ]] && incs+=("$token")
      done < <(pkg-config --cflags-only-I "$extra_mod" | tr ' ' '\n')
    fi
  done
  local kwin_inc
  kwin_inc="$(kwin_headers_dir)" || { echo "KWin headers not found" > "$BUILD_LOG"; return 1; }
  incs+=("-I$kwin_inc" "-I$kwin_inc/kwin")
  while IFS= read -r token; do
    [[ -n "$token" ]] && incs+=("-I$token")
  done < <(kf6_include_dirs)

  {
    "$moc" "${incs[@]}" "$build/kwin_target_helper.cpp" -o "$build/kwin_target_helper.moc"
    g++ -std=c++23 -fPIC -O2 -shared -fvisibility=hidden \
      -DVULKAN_HPP_NO_EXCEPTIONS=1 \
      -DVULKAN_HPP_ASSERT_ON_RESULT=void \
      -DVULKAN_HPP_NO_SPACESHIP_OPERATOR=1 \
      -DVULKAN_HPP_TYPESAFE_CONVERSION=1 \
      -DVULKAN_HPP_HANDLES_MOVE_EXCHANGE=1 \
      "${incs[@]}" -I"$build" "$build/kwin_target_helper.cpp" \
      -o "$out" \
      -lkwin -lQt6DBus -lQt6Quick -lQt6Widgets -lQt6Gui -lQt6Core \
      -lKF6CoreAddons -lKF6ConfigCore -lKF6WindowSystem -lwayland-server -lepoxy
  } > "$BUILD_LOG" 2>&1 || return 1
  [[ -s "$out" ]]
}

build_helper_plugin() {
  local out="$1" cmake_log=""
  if have cmake; then
    if build_helper_plugin_cmake "$out"; then
      return 0
    fi
    cmake_log="$TMP_DIR/helper-cmake.log"
    cp -f -- "$BUILD_LOG" "$cmake_log" 2>/dev/null || true
  fi
  if [[ -z "$(helper_deps_reason || true)" ]]; then
    if build_helper_plugin_gxx "$out"; then
      return 0
    fi
    return 1
  fi
  if [[ -n "$cmake_log" ]]; then
    cp -f -- "$cmake_log" "$BUILD_LOG" 2>/dev/null || true
  fi
  return 1
}

qt_plugins_dir() {
  local dir=""
  if have qmake6; then
    dir="$(qmake6 -query QT_INSTALL_PLUGINS 2>/dev/null || true)"
  fi
  if [[ -z "$dir" ]] && have qtpaths6; then
    dir="$(qtpaths6 --query QT_INSTALL_PLUGINS 2>/dev/null || true)"
  fi
  if [[ -z "$dir" ]]; then
    for dir in /usr/lib/qt6/plugins /usr/lib64/qt6/plugins /usr/lib/x86_64-linux-gnu/qt6/plugins /usr/lib/aarch64-linux-gnu/qt6/plugins; do
      [[ -d "$dir" ]] && break
      dir=""
    done
  fi
  [[ -n "$dir" ]] && printf '%s\n' "$dir"
}

user_plugins_dir() {
  local sys
  sys="$(qt_plugins_dir || true)"
  if [[ -n "$sys" && "$sys" == /usr* ]]; then
    printf '%s\n' "$HOME/.local${sys#/usr}"
  else
    printf '%s\n' "$HOME/.local/lib/qt6/plugins"
  fi
}

helper_source_hash() {
  sha256sum "$HELPER_SRC/kwin_target_helper.cpp" "$HELPER_SRC/kwin_target_helper.json" \
    | awk '{print $1}' | sha256sum | awk '{print $1}'
}

helper_stamp_field() {
  local key="$1"
  [[ -f "$HOME_DIR/kwin-helper-build.stamp" ]] || return 1
  sed -n "s/^${key}=//p" "$HOME_DIR/kwin-helper-build.stamp" | head -n1
}

helper_up_to_date() {
  local spath ssha skwin ssrc
  [[ -f "$HOME_DIR/kwin-helper-build.stamp" ]] || return 1
  skwin="$(helper_stamp_field kwin || true)"
  ssrc="$(helper_stamp_field source || true)"
  spath="$(helper_stamp_field plugin_path || true)"
  ssha="$(helper_stamp_field plugin_sha256 || true)"
  [[ -n "$KWIN_VERSION" && "$skwin" == "$KWIN_VERSION" && "$ssrc" == "$(helper_source_hash)" ]] || return 1
  [[ -n "$spath" && -f "$spath" && -s "$spath" && -n "$ssha" ]] || return 1
  [[ "$(sha256sum "$spath" | awk '{print $1}')" == "$ssha" ]]
}

# ---------------------------------------------------------------------------
# uninstall
# ---------------------------------------------------------------------------

uninstall_all() {
  log "uninstalling Cua Driver"
  local driver="$BIN_DIR/cua-driver" incomplete=0
  if [[ -x "$driver" ]] && find_wayland_socket >/dev/null 2>&1 && pgrep -u "$(id -u)" -x kwin_wayland >/dev/null 2>&1; then
    "$driver" kwin-capture off >/dev/null 2>&1 || warn "could not turn kwin-capture off (continuing)"
  fi
  if [[ -x "$driver" ]]; then
    "$driver" skills uninstall --all >/dev/null 2>&1 || true
  fi

  if systemctl --user show-environment >/dev/null 2>&1; then
    systemctl --user disable --now app-ai.cua.driver.service >/dev/null 2>&1 || true
    systemctl --user daemon-reload >/dev/null 2>&1 || true
  fi
  rm -f -- "$CONFIG_HOME/systemd/user/app-ai.cua.driver.service" \
           "$CONFIG_HOME/systemd/user/cua-driver.service"
  rm -f -- "$DATA_HOME/applications/ai.cua.driver.desktop"
  rm -f -- "$CONFIG_HOME/environment.d/91-cua-driver.conf"
  rm -f -- "$BIN_DIR/cua-driver" "$BIN_DIR/cua-driver-serve" "$BIN_DIR/cua-driver-env.sh" "$BIN_DIR/cua-driver-mcp"
  rm -f -- "$HOME_DIR/kwin-helper-build.stamp" "$HOME_DIR/install-options"
  rm -rf -- "$HOME_DIR/packages"
  rm -rf -- "$HOME_DIR/skills/cua-driver"

  local user_plugins sys_plugins dir name path
  user_plugins="$(user_plugins_dir)"
  for dir in "$user_plugins/kwin/effects/plugins" "$HOME/.local/lib/qt6/plugins/kwin/effects/plugins"; do
    for name in cua_kwin_target_helper_p6.so cua_kwin_target_helper_p5.so cua_kwin_target_helper_p4.so cua_kwin_target_helper_p3.so cua_kwin_target_helper.so; do
      rm -f -- "$dir/$name" 2>/dev/null || true
    done
  done
  sys_plugins="$(qt_plugins_dir || true)"
  if [[ -n "$sys_plugins" ]]; then
    for name in cua_kwin_target_helper_p6.so cua_kwin_target_helper_p5.so cua_kwin_target_helper_p4.so cua_kwin_target_helper_p3.so cua_kwin_target_helper.so; do
      path="$sys_plugins/kwin/effects/plugins/$name"
      if [[ -e "$path" ]]; then
        if [[ "$NONINTERACTIVE" == 1 ]]; then
          if ! sudo -n rm -f -- "$path" 2>/dev/null; then
            warn "left system helper file $path (remove with: sudo rm -f '$path')"
            incomplete=1
          fi
        elif run_sudo rm -f -- "$path"; then
          :
        else
          warn "left system helper file $path (remove with: sudo rm -f '$path')"
          incomplete=1
        fi
      fi
    done
  fi

  # Only remove the user-Qt plugin environment file if it holds only our path.
  if [[ -f "$CONFIG_HOME/environment.d/90-kde-user-qt-plugins.conf" ]]; then
    if [[ "$(tr -d '[:space:]' < "$CONFIG_HOME/environment.d/90-kde-user-qt-plugins.conf")" == "QT_PLUGIN_PATH=$user_plugins" ]]; then
      rm -f -- "$CONFIG_HOME/environment.d/90-kde-user-qt-plugins.conf"
    fi
  fi

  if [[ "$PURGE" == 1 ]]; then
    log "purging user data, token, tracker, and config"
    rm -rf -- "$HOME_DIR" "$CONFIG_HOME/cua-driver" "$DATA_HOME/cua-driver" \
      "$HOME/.local/share/cua-driver" "$CACHE_HOME/cua-driver"
  else
    log "kept user config/token/tracker data; use --purge to remove them"
  fi
  if [[ "$incomplete" == 1 ]]; then
    err "uninstall incomplete: administrator permission was unavailable to remove the system KWin helper file(s) listed above"
    return 1
  fi
  log "Cua Driver uninstalled. Distro packages were not removed. KDE portal permission entries may remain until you remove ~/.config/cua-driver (or use --purge)."
  return 0
}

if [[ "$UNINSTALL" == 1 ]]; then
  uninstall_all
  exit $?
fi

# ---------------------------------------------------------------------------
# release resolution / download
# ---------------------------------------------------------------------------

resolve_version() {
  if [[ -n "$VERSION_PIN" ]]; then
    printf '%s' "$VERSION_PIN"
    return 0
  fi
  local channel="" explicit=0
  if [[ -f "$HOME_DIR/release-channel" ]]; then
    channel="$(tr -d '[:space:]' < "$HOME_DIR/release-channel" || true)"
    explicit=1
  fi
  case "$channel" in
    nightly|stable) ;;
    "") channel="nightly" ;;
    *) err "invalid release channel '$channel' in $HOME_DIR/release-channel"; return 1 ;;
  esac
  curl --connect-timeout 15 --max-time 60 --retry 3 --retry-delay 2 -fsSL \
    "https://api.github.com/repos/$REPO/releases?per_page=100" | python3 -c '
import json, re, sys
data = json.load(sys.stdin)
channel = sys.argv[1]
stable = re.compile(r"^cua-driver-rs-v(\d+\.\d+\.\d+)$")
nightly = re.compile(r"^nightly-cua-driver-rs-v(\d+\.\d+\.\d+-nightly\.\d{8}\.[1-9]\d*)$")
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
    m = (nightly if channel == "nightly" else stable).match(tag)
    if m:
        versions.append(m.group(1))
if not versions:
    sys.exit(3)
print(max(versions, key=key))
' "$channel" || { err "could not resolve a $channel release from $REPO (no matching published tag or GitHub API/network error). Check ~/.cua-driver/release-channel or pass --version."; return 1; }
}

# ---------------------------------------------------------------------------
# main install flow
# ---------------------------------------------------------------------------

check_session_preflight

STEP_TOTAL=6

# 1) Resolve and download the release tarball into a private temp directory.
VERSION=""
TAG=""
TARBALL_PATH=""
if [[ -n "$LOCAL_ASSET" ]]; then
  [[ -f "$LOCAL_ASSET" ]] || die "local asset not found: $LOCAL_ASSET. Nothing was changed."
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cua-driver-install.XXXXXX")"
  TARBALL_PATH="$TMP_DIR/asset.tar.gz"
  cp -- "$LOCAL_ASSET" "$TARBALL_PATH"
  case "$VERSION_PIN" in
    "") ;;
    "$NIGHTLY_TAG_PREFIX"*) VERSION="${VERSION_PIN#$NIGHTLY_TAG_PREFIX}"; TAG="$VERSION_PIN" ;;
    "$TAG_PREFIX"*) VERSION="${VERSION_PIN#$TAG_PREFIX}"; TAG="$VERSION_PIN" ;;
    *) VERSION="$VERSION_PIN" ;;
  esac
else
  VERSION_OR_TAG="$(resolve_version)" || die "could not resolve a release from $REPO (check network or pin with CUA_DRIVER_RS_VERSION / --version). Nothing was changed."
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
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cua-driver-install.XXXXXX")"
fi
chmod 700 "$TMP_DIR"

if [[ -z "$LOCAL_ASSET" ]]; then
  TARBALL="cua-driver-rs-${VERSION}-${LABEL}-binary.tar.gz"
  URL="$DOWNLOAD_BASE/$TAG/$TARBALL"
  log "downloading $URL"
  curl --connect-timeout 15 --max-time 600 --retry 3 --retry-delay 2 -fsSL "$URL" \
    -o "$TMP_DIR/$TARBALL" || die "download failed: $URL. Nothing was changed."
  if curl --connect-timeout 15 --max-time 60 --retry 2 -fsSL "$DOWNLOAD_BASE/$TAG/SHA256SUMS" \
      -o "$TMP_DIR/SHA256SUMS" 2>/dev/null; then
    expected="$(awk -v f="$TARBALL" '$2 == f || $2 == "*" f { print $1; exit }' "$TMP_DIR/SHA256SUMS")"
    if [[ -z "$expected" ]]; then
      [[ "$ALLOW_UNVERIFIED" == 1 ]] || die "$TARBALL is not listed in $TAG/SHA256SUMS; refusing to install. Nothing was changed."
    else
      actual="$(sha256sum "$TMP_DIR/$TARBALL" | awk '{print $1}')"
      if [[ "$actual" != "$expected" ]]; then
        die "checksum mismatch for $TARBALL (expected $expected, got $actual); refusing to install. Nothing was changed."
      fi
      log "verified SHA256SUM for $TARBALL"
    fi
  else
    [[ "$ALLOW_UNVERIFIED" == 1 ]] || die "release $TAG has no SHA256SUMS; refusing to install unverified. Nothing was changed."
  fi
  TARBALL_PATH="$TMP_DIR/$TARBALL"
fi

mkdir -p "$TMP_DIR/extract"
tar --no-same-owner -xzf "$TARBALL_PATH" -C "$TMP_DIR/extract" \
  || die "could not extract release tarball. Nothing was changed."
SRC="$TMP_DIR/extract/cua-driver"
[[ -f "$SRC" ]] || die "release tarball does not contain cua-driver. Nothing was changed."

BIN_VERSION="$(env HOME="$TMP_DIR/binary-check-home" XDG_CONFIG_HOME="$TMP_DIR/binary-check-home/.config" XDG_DATA_HOME="$TMP_DIR/binary-check-home/.local/share" XDG_CACHE_HOME="$TMP_DIR/binary-check-home/.cache" DO_NOT_TRACK=1 CUA_DRIVER_RS_TELEMETRY_ENABLED=false "$SRC" --version 2>/dev/null | awk '{print $2}' || true)"
[[ -n "$BIN_VERSION" ]] || die "release binary does not report a version. Nothing was changed."
if [[ -z "$VERSION" ]]; then
  VERSION="$BIN_VERSION"
fi
[[ "$BIN_VERSION" == "$VERSION" ]] || die "release binary version $BIN_VERSION does not match requested version $VERSION. Nothing was changed."
if [[ -z "$TAG" ]]; then
  case "$VERSION" in
    *-nightly.*) TAG="${NIGHTLY_TAG_PREFIX}${VERSION}" ;;
    *) TAG="${TAG_PREFIX}${VERSION}" ;;
  esac
fi
log "release $VERSION ($TAG)"

if ! { env HOME="$TMP_DIR/binary-check-home" XDG_CONFIG_HOME="$TMP_DIR/binary-check-home/.config" XDG_DATA_HOME="$TMP_DIR/binary-check-home/.local/share" XDG_CACHE_HOME="$TMP_DIR/binary-check-home/.cache" DO_NOT_TRACK=1 CUA_DRIVER_RS_TELEMETRY_ENABLED=false "$SRC" manifest 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
f = d.get("features", {})
assert f.get("portal_input") is True, f
assert f.get("portal_capture") is True, f
assert f.get("wayland_native") is True, f
'; } >/dev/null 2>&1; then
  die "release binary is missing required features (portal_input, portal_capture, wayland_native). Nothing was changed."
fi

# Tracker paths and pinned official NanoTrackV2 weights (Apache-2.0).
TRACKER_DIR="$HOME/.local/share/cua-driver/tracker"
TRACKER_VENV="$TRACKER_DIR/venv"
TRACKER_MODELS="$TRACKER_DIR/models"
MODEL_SHA_BACKBONE="530bdd0cd00f19afab79a863e71ba71e3312395a5dc9151af675082bdaaa2fc4"
MODEL_SHA_HEAD="0d8c0637be849f092cc7236cae02e55c8b9455ebe37ba50601d6115db4247cd9"

probe_tracker_venv() {
  local d="$TMP_DIR/venv-probe"
  rm -rf -- "$d"
  if python3 -m venv "$d" >/dev/null 2>&1 && [[ -x "$d/bin/python" ]]; then
    rm -rf -- "$d"
    return 0
  fi
  rm -rf -- "$d"
  return 1
}

models_ok() {
  [[ -f "$TRACKER_MODELS/nanotrack_backbone_sim.onnx" && -f "$TRACKER_MODELS/nanotrack_head_sim.onnx" ]] || return 1
  (cd "$TRACKER_MODELS" && printf '%s  %s\n%s  %s\n' \
    "$MODEL_SHA_BACKBONE" nanotrack_backbone_sim.onnx \
    "$MODEL_SHA_HEAD" nanotrack_head_sim.onnx | sha256sum -c - >/dev/null 2>&1)
}

tracker_venv_ok_at() {
  local venv_py="$1" out
  [[ -x "$venv_py" ]] || return 1
  out="$("$venv_py" - "$TRACKER_MODELS/nanotrack_backbone_sim.onnx" "$TRACKER_MODELS/nanotrack_head_sim.onnx" 2>/dev/null <<'PY'
import sys, cv2, numpy
p = cv2.TrackerNano_Params()
p.backbone, p.neckhead = sys.argv[1], sys.argv[2]
assert cv2.TrackerNano_create(p) is not None
print("ok")
PY
)" || return 1
  [[ "$out" == "ok" ]]
}

tracker_ok() {
  models_ok && tracker_venv_ok_at "$TRACKER_VENV/bin/python"
}

if [[ "$TRACKER_OPT" == "yes" ]] && ! probe_tracker_venv; then
  detect_pkg_mgr
  if [[ -z "$PKG_MGR" ]]; then
    die "python3 venv support is unavailable and no supported package manager was found. Install python3-venv/python3-pip or rerun without --with-tracker. Nothing was changed."
  fi
  mapfile -t tracker_pkgs < <(tracker_pkgs_for_mgr)
  if [[ "$UPDATE_MODE" == 1 ]]; then
    warn "python3 venv support is unavailable; skipping tracker setup during update"
  elif [[ "$INSTALL_DEPS" == 1 ]]; then
    if [[ "$NONINTERACTIVE" == 1 ]] && ! sudo_ready_noninteractive; then
      needs_user_message
      exit 1
    fi
    install_packages "${tracker_pkgs[@]}" || die "could not install Python venv packages. Nothing was changed."
    probe_tracker_venv || die "python3 venv still unavailable after installing ${tracker_pkgs[*]}. Nothing was changed."
  elif [[ "$NONINTERACTIVE" == 1 ]]; then
    die "python3 venv support is missing (${tracker_pkgs[*]}). Rerun with --install-deps, or rerun without --with-tracker. Nothing was changed."
  elif confirm "Python venv support is missing. Install ${tracker_pkgs[*]} with $PKG_MGR (uses sudo)?" y; then
    install_packages "${tracker_pkgs[@]}" || die "could not install Python venv packages. Nothing was changed."
    probe_tracker_venv || die "python3 venv still unavailable after installing ${tracker_pkgs[*]}. Nothing was changed."
  else
    die "python3 venv is unavailable; rerun with --install-deps or without --with-tracker. Nothing was changed."
  fi
fi

# 2) Prepare the KWin helper (build in temp before changing anything).
HELPER_SRC="$TMP_DIR/extract/kwin-target-helper"
HELPER_REQUESTED=0
HELPER_BUILT=""
KWIN_VERSION="$(kwin_wayland --version 2>/dev/null | awk '{print $2}' | head -n1)"
if [[ "$HELPER_OPT" != "no" ]]; then
  if [[ -f "$HELPER_SRC/kwin_target_helper.cpp" ]]; then
    HELPER_REQUESTED=1
  else
    warn "this release asset has no kwin-target-helper source; KWin helper installation skipped"
  fi
fi

helper_try_build() {
  local out="$TMP_DIR/cua_kwin_target_helper_p6.so"
  rm -f -- "$out"
  HELPER_BUILT=""
  if build_helper_plugin "$out" && [[ -s "$out" ]]; then
    HELPER_BUILT="$out"
    return 0
  fi
  rm -f -- "$out"
  return 1
}

HELPER_DEPS_REASON=""
if [[ "$HELPER_REQUESTED" == 1 ]]; then
  runtime_reason="$(runtime_dep_reason || true)"
  if [[ -z "$runtime_reason" ]] && helper_up_to_date; then
    HELPER_BUILT="$(helper_stamp_field plugin_path)"
    log "KWin helper up to date: $HELPER_BUILT"
  elif [[ -z "$runtime_reason" ]] && helper_try_build; then
    :
  else
    if [[ -n "$runtime_reason" ]]; then
      HELPER_DEPS_REASON="$runtime_reason"
    else
      HELPER_DEPS_REASON="$(helper_deps_reason || true)"
    fi
    if [[ -z "$HELPER_DEPS_REASON" ]]; then
      err "could not build the KWin helper against the installed KWin/Qt headers (see compiler output below)"
      tail -n 30 "$BUILD_LOG" >&2 || true
      die "KWin helper build failed. Check that the installed KWin/Qt development headers match the running KWin, or see CONTRIBUTING.md. Nothing was changed."
    fi
    if [[ "$UPDATE_MODE" == 1 ]]; then
      warn "missing KWin helper build dependencies ($HELPER_DEPS_REASON); skipping helper rebuild during update. Rerun the installer to finish helper setup."
    else
      detect_pkg_mgr
      if [[ -z "$PKG_MGR" ]]; then
        die "missing KWin helper build dependencies ($HELPER_DEPS_REASON) and no supported package manager was found. Install Qt6/KF6/KWin development packages manually and rerun. Nothing was changed."
      fi
      mapfile -t helper_pkgs < <(helper_pkgs_for_mgr)
      if [[ "$INSTALL_DEPS" == 1 ]]; then
        if [[ "$NONINTERACTIVE" == 1 ]] && ! sudo_ready_noninteractive; then
          needs_user_message
          exit 1
        fi
        install_packages "${helper_pkgs[@]}" || die "could not install helper build packages. Nothing was changed."
      elif [[ "$NONINTERACTIVE" == 1 ]]; then
        die "missing KWin helper build dependencies: $HELPER_DEPS_REASON. Rerun with --install-deps (uses sudo), or install the packages manually. Nothing was changed."
      elif confirm "Missing KWin helper build dependencies ($HELPER_DEPS_REASON). Install them now with $PKG_MGR (uses sudo)?" y; then
        install_packages "${helper_pkgs[@]}" || die "could not install helper build packages. Nothing was changed."
      else
        die "missing KWin helper build dependencies: $HELPER_DEPS_REASON. Rerun with --install-deps or --no-helper. Nothing was changed."
      fi
      runtime_reason="$(runtime_dep_reason || true)"
      if [[ -n "$runtime_reason" ]]; then
        die "KWin helper runtime dependencies are still missing after package install ($runtime_reason). Nothing was changed."
      fi
      if helper_up_to_date; then
        HELPER_BUILT="$(helper_stamp_field plugin_path)"
      elif ! helper_try_build; then
        HELPER_DEPS_REASON="$(helper_deps_reason || true)"
        err "could not build the KWin helper after installing packages (see compiler output below)"
        tail -n 30 "$BUILD_LOG" >&2 || true
        if [[ -n "$HELPER_DEPS_REASON" ]]; then
          die "KWin helper build dependencies are still missing ($HELPER_DEPS_REASON). Nothing was changed."
        fi
        die "KWin helper build failed. Nothing was changed."
      fi
    fi
  fi
fi

# Determine where the helper plugin goes and whether that write needs sudo.
PLUGIN_DIR=""
PLUGIN_FILE=""
PLUGIN_MODE="skip"
if [[ "$HELPER_REQUESTED" == 1 && -n "$HELPER_BUILT" ]]; then
  if [[ -n "${CUA_DRIVER_KWIN_HELPER_DIR:-}" ]]; then
    PLUGIN_MODE="user"
    PLUGIN_DIR="$CUA_DRIVER_KWIN_HELPER_DIR"
  elif [[ "$HELPER_OPT" == "user" ]]; then
    PLUGIN_MODE="user"
    PLUGIN_DIR="$(user_plugins_dir)/kwin/effects/plugins"
  else
    PLUGIN_MODE="system"
    SYS_QT_PLUGINS="$(qt_plugins_dir || true)"
    if [[ -z "$SYS_QT_PLUGINS" ]]; then
      die "could not locate the Qt6 plugin directory (qmake6/qtpaths6); install Qt6 development tools and rerun. Nothing was changed."
    fi
    PLUGIN_DIR="$SYS_QT_PLUGINS/kwin/effects/plugins"
  fi
  PLUGIN_FILE="$PLUGIN_DIR/cua_kwin_target_helper_p6.so"
fi

# Check non-interactive sudo needs before modifying anything.
if [[ "$NONINTERACTIVE" == 1 && "$UPDATE_MODE" != 1 ]]; then
  system_plugin_needs_write=0
  if [[ "$PLUGIN_MODE" == "system" && -n "$PLUGIN_FILE" ]]; then
    if [[ ! -f "$PLUGIN_FILE" ]] || ! cmp -s -- "$HELPER_BUILT" "$PLUGIN_FILE" 2>/dev/null; then
      system_plugin_needs_write=1
    fi
  fi
  if [[ "$system_plugin_needs_write" == 1 ]] && ! sudo_ready_noninteractive; then
    needs_user_message
    exit 1
  fi
fi

# 3) Stage the release into ~/.cua-driver/packages.
step "1/$STEP_TOTAL" "staging release $VERSION into $HOME_DIR/packages"
PACKAGES_DIR="$HOME_DIR/packages"
RELEASES_DIR="$PACKAGES_DIR/releases"
CURRENT_LINK="$PACKAGES_DIR/current"
VERSIONED_DIR="$RELEASES_DIR/${VERSION}-${TARGET}"
STAGE_DIR="$RELEASES_DIR/.staging-${VERSION}-$$"
rm -rf -- "$STAGE_DIR"
mkdir -p "$STAGE_DIR" "$RELEASES_DIR"
install -m 0755 "$SRC" "$STAGE_DIR/cua-driver"
[[ -f "$TMP_DIR/extract/cua-cursor-theme" ]] && install -m 0755 "$TMP_DIR/extract/cua-cursor-theme" "$STAGE_DIR/cua-cursor-theme"
[[ -f "$TMP_DIR/extract/release.json" ]] && install -m 0644 "$TMP_DIR/extract/release.json" "$STAGE_DIR/release.json"
for dir in wayland-helper kwin-target-helper skills tracker systemd; do
  if [[ -d "$TMP_DIR/extract/$dir" ]]; then
    cp -a "$TMP_DIR/extract/$dir" "$STAGE_DIR/"
  fi
done
if [[ -e "$VERSIONED_DIR" ]]; then
  # Same-version reinstall: replace files in place atomically so `current`
  # never points at a missing directory while the daemon is running.
  mkdir -p "$VERSIONED_DIR"
  for f in cua-driver cua-cursor-theme release.json; do
    if [[ -f "$STAGE_DIR/$f" ]]; then
      mv -f -- "$STAGE_DIR/$f" "$VERSIONED_DIR/$f"
    fi
  done
  for d in wayland-helper kwin-target-helper skills tracker systemd; do
    if [[ -d "$STAGE_DIR/$d" ]]; then
      OLD_TARGET_PATH="$VERSIONED_DIR/$d"
      OLD_TARGET_DIR="$VERSIONED_DIR/.old-$d-$$"
      rm -rf -- "$OLD_TARGET_DIR"
      [[ -e "$OLD_TARGET_PATH" ]] && mv -- "$OLD_TARGET_PATH" "$OLD_TARGET_DIR"
      mv -- "$STAGE_DIR/$d" "$OLD_TARGET_PATH"
      rm -rf -- "$OLD_TARGET_DIR"
      OLD_TARGET_DIR=""
      OLD_TARGET_PATH=""
    fi
  done
  rm -rf -- "$STAGE_DIR"
  STAGE_DIR=""
else
  mv -- "$STAGE_DIR" "$VERSIONED_DIR"
  STAGE_DIR=""
fi

TMP_LINK="$PACKAGES_DIR/.current.$$"
rm -rf -- "$TMP_LINK"
ln -s "releases/${VERSION}-${TARGET}" "$TMP_LINK"
if [[ -e "$CURRENT_LINK" && ! -L "$CURRENT_LINK" ]]; then
  mv -- "$CURRENT_LINK" "$PACKAGES_DIR/.current-old.$$" 2>/dev/null || true
fi
if ! mv -Tf -- "$TMP_LINK" "$CURRENT_LINK" 2>/dev/null; then
  rm -f -- "$CURRENT_LINK"
  mv -- "$TMP_LINK" "$CURRENT_LINK"
fi
log "current -> releases/${VERSION}-${TARGET}"

mkdir -p "$BIN_DIR"
ln -sfn "$CURRENT_LINK/cua-driver" "$BIN_DIR/cua-driver"
log "linked $BIN_DIR/cua-driver -> $CURRENT_LINK/cua-driver"

if [[ ! -f "$HOME_DIR/release-channel" ]]; then
  case "$VERSION" in
    *-nightly.*) printf 'nightly\n' > "$HOME_DIR/release-channel" ;;
    *) printf 'stable\n' > "$HOME_DIR/release-channel" ;;
  esac
fi

# GC older release dirs, keeping current + KEEP_VERSIONS newest.
if [[ "$KEEP_VERSIONS" =~ ^[0-9]+$ ]] && (( KEEP_VERSIONS > 0 )); then
  current_real="$(readlink -f "$CURRENT_LINK" 2>/dev/null || true)"
  find "$RELEASES_DIR" -mindepth 1 -maxdepth 1 -type d -name "*-$TARGET" ! -name '.*' -printf '%T@ %p\n' 2>/dev/null \
    | sort -rn | awk 'NR>'"$KEEP_VERSIONS"'{ $1=""; sub(/^ /,""); print }' \
    | while IFS= read -r old; do
        [[ -n "$old" && "$(readlink -f "$old")" != "$current_real" ]] && rm -rf -- "$old"
      done || true
fi

# 4) Wrappers, desktop entry, user service, environment.
step "2/$STEP_TOTAL" "installing wrappers, KDE desktop entry, and user service"
write_managed_file "$BIN_DIR/cua-driver-env.sh" 0644 <<'ENVEOF'
# shellcheck shell=bash
# Shared Plasma/KWin Wayland environment recovery for Cua Driver wrappers.
# Sets CUA_DRIVER_RS_ENABLE_WAYLAND, WAYLAND_DISPLAY, DISPLAY, and XAUTHORITY
# from the running compositor. Returns non-zero after ~30 s if no live Wayland
# socket exists so callers can fail/retry instead of falling back to X11.
cua_driver_prepare_env() {
    local runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    export XDG_RUNTIME_DIR="$runtime"
    export CUA_DRIVER_RS_ENABLE_WAYLAND=1
    export XDG_CURRENT_DESKTOP="${XDG_CURRENT_DESKTOP:-KDE}"
    export XDG_SESSION_TYPE="${XDG_SESSION_TYPE:-wayland}"

    local kwin_pid="" kwin_args="" found="" candidate sock display xauth
    local _attempt

    for _attempt in $(seq 1 60); do
        found=""
        kwin_pid="$(pgrep -u "$UID" -x kwin_wayland | head -n1 || true)"
        kwin_args=""
        if [ -n "$kwin_pid" ]; then
            kwin_args="$(ps -ww -o args= -p "$kwin_pid" || true)"
            candidate="$(printf '%s\n' "$kwin_args" | sed -n 's/.*--socket[= ]\([^ ]*\).*/\1/p' | head -n1)"
            if [ -n "$candidate" ] && [ -S "$runtime/$candidate" ]; then
                found="$candidate"
            fi
        fi
        if [ -z "$found" ]; then
            candidate="${WAYLAND_DISPLAY:-}"
            if [ -n "$candidate" ] && [ -S "$runtime/$candidate" ]; then
                found="$candidate"
            fi
        fi
        if [ -z "$found" ]; then
            for sock in "$runtime"/wayland-*; do
                if [ -S "$sock" ]; then
                    found="$(basename "$sock")"
                    break
                fi
            done
        fi
        if [ -n "$found" ]; then
            export WAYLAND_DISPLAY="$found"
            break
        fi
        sleep 0.5
    done

    if [ -z "$found" ] || [ ! -S "$runtime/$found" ]; then
        echo "cua-driver: no live Plasma Wayland socket in $runtime" >&2
        return 1
    fi

    if [ -n "$kwin_args" ]; then
        display="$(printf '%s\n' "$kwin_args" | sed -n 's/.*-xwayland-display[= ]\([^ ]*\).*/\1/p' | head -n1)"
        if [ -n "$display" ]; then
            export DISPLAY="$display"
        fi
        xauth="$(printf '%s\n' "$kwin_args" | sed -n 's/.*-xwayland-xauthority[= ]\([^ ]*\).*/\1/p' | head -n1)"
        if [ -n "$xauth" ] && [ -r "$xauth" ]; then
            export XAUTHORITY="$xauth"
        else
            unset XAUTHORITY
        fi
    fi
    : "${DISPLAY:=:0}"
    export DISPLAY
    return 0
}
ENVEOF

serve_tmp="$(mktemp "$BIN_DIR/.cua-driver-serve.XXXXXX")"
{
  printf '%s\n' '#!/usr/bin/env bash'
  printf '%s\n' '# Start the Cua Driver daemon inside the active Plasma/KWin Wayland session.'
  printf '%s\n' 'set -euo pipefail'
  printf '%s\n' 'here="$(cd "$(dirname "$0")" && pwd)"'
  printf '%s\n' '# shellcheck source=/dev/null'
  printf '%s\n' 'source "$here/cua-driver-env.sh"'
  printf '%s\n' 'cua_driver_prepare_env'
  printf 'exec %q serve "$@"\n' "$BIN_DIR/cua-driver"
} > "$serve_tmp"
chmod 0755 "$serve_tmp"
mv -f -- "$serve_tmp" "$BIN_DIR/cua-driver-serve"

mcp_tmp="$(mktemp "$BIN_DIR/.cua-driver-mcp.XXXXXX")"
mcp_content="$(cat <<'EOF'
#!/usr/bin/env bash
# MCP launcher for Cua Driver on Plasma/KWin Wayland.
# Prefers the running per-user daemon (app-ai.cua.driver.service) via --socket so
# MCP tools use the approved portal token and native Wayland environment; falls
# back to recovering the session env and owning a direct runtime.
set -euo pipefail
if [ "${1:-}" = "mcp" ]; then shift; fi
driver=__DRIVER__
for arg in "$@"; do
  if [ "$arg" = "--socket" ]; then exec "$driver" mcp "$@"; fi
done
sock="${XDG_CACHE_HOME:-$HOME/.cache}/cua-driver/cua-driver.sock"
if [ -S "$sock" ] && "$driver" status >/dev/null 2>&1; then
  exec "$driver" mcp --socket "$sock" "$@"
fi
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
source "$here/cua-driver-env.sh"
cua_driver_prepare_env
exec "$driver" mcp "$@"
EOF
)"
mcp_content="${mcp_content//__DRIVER__/$(printf '%q' "$BIN_DIR/cua-driver")}"
printf '%s\n' "$mcp_content" > "$mcp_tmp"
chmod 0755 "$mcp_tmp"
mv -f -- "$mcp_tmp" "$BIN_DIR/cua-driver-mcp"

write_managed_file "$CONFIG_HOME/environment.d/91-cua-driver.conf" 0644 <<'EOF'
CUA_DRIVER_RS_ENABLE_WAYLAND=1
EOF

desktop_exe="$HOME_DIR/packages/current/cua-driver"
write_managed_file "$DATA_HOME/applications/ai.cua.driver.desktop" 0644 <<EOF
[Desktop Entry]
Type=Application
Name=Cua Driver
Exec="$desktop_exe" serve
NoDisplay=true
X-KDE-Wayland-Interfaces=org_kde_plasma_window_management,org_kde_kwin_keystate
X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2
EOF

if [[ "$SERVICE_OPT" != "no" ]]; then
  unit_serve="$BIN_DIR/cua-driver-serve"
  write_managed_file "$CONFIG_HOME/systemd/user/app-ai.cua.driver.service" 0644 <<EOF
[Unit]
Description=Cua Driver
After=plasma-kwin_wayland.service
PartOf=graphical-session.target

[Service]
ExecStart="$unit_serve"
Restart=on-failure
RestartSec=2
# Only signal the daemon on stop/restart; apps it launched stay alive.
KillMode=process
TimeoutStopSec=5

[Install]
WantedBy=plasma-core.target
Alias=cua-driver.service
EOF
  systemctl --user daemon-reload
  systemctl --user enable app-ai.cua.driver.service >/dev/null 2>&1 || warn "could not enable app-ai.cua.driver.service"
  if systemctl --user is-active --quiet app-ai.cua.driver.service; then
    log "restarting systemd user unit app-ai.cua.driver.service"
    systemctl --user restart app-ai.cua.driver.service || warn "could not restart app-ai.cua.driver.service"
  else
    log "starting systemd user unit app-ai.cua.driver.service"
    systemctl --user start app-ai.cua.driver.service || warn "could not start app-ai.cua.driver.service"
  fi
  ready=0
  for _ in $(seq 1 50); do
    if "$BIN_DIR/cua-driver" status >/dev/null 2>&1; then ready=1; break; fi
    sleep 0.2
  done
  if [[ "$ready" != 1 ]] || ! systemctl --user is-active --quiet app-ai.cua.driver.service; then
    err "the Cua Driver daemon did not become active"
    systemctl --user status app-ai.cua.driver.service --no-pager >&2 || true
    die "daemon start failed. Check: journalctl --user -u app-ai.cua.driver.service -n 50 --no-pager"
  fi
fi

# 5) Install the KWin helper plugin (built before any system changes above) and enable it.
step "3/$STEP_TOTAL" "installing KWin helper (protocol 6)"
HELPER_STATUS="skipped (--no-helper)"
if [[ "$HELPER_OPT" == "no" ]]; then
  HELPER_STATUS="skipped (--no-helper)"
elif [[ "$HELPER_REQUESTED" != 1 ]]; then
  HELPER_STATUS="skipped (helper source not in this release asset)"
elif [[ -z "$HELPER_BUILT" ]]; then
  HELPER_STATUS="skipped (helper build dependencies missing during update)"
fi
HELPER_OK=1
if [[ "$HELPER_REQUESTED" == 1 && -n "$HELPER_BUILT" ]]; then
  if [[ "$PLUGIN_MODE" == "system" && "$UPDATE_MODE" == 1 ]] && ! cmp -s -- "$HELPER_BUILT" "$PLUGIN_FILE" 2>/dev/null; then
    if ! sudo_ready_noninteractive; then
      warn "KWin helper is installed but needs updating in $PLUGIN_DIR (administrator permission required)."
      warn "Run this in your terminal to finish: curl -fsSL $INSTALLER_URL | bash"
      HELPER_STATUS="update pending (administrator permission required)"
      HELPER_OK=0
    fi
  fi
  if [[ "$HELPER_OK" == 1 ]]; then
    if [[ "$PLUGIN_MODE" == "user" ]]; then
      if [[ "$HELPER_BUILT" != "$PLUGIN_FILE" ]] || ! cmp -s -- "$HELPER_BUILT" "$PLUGIN_FILE" 2>/dev/null; then
        mkdir -p "$PLUGIN_DIR"
        PLUGIN_TMP="$(mktemp "$PLUGIN_DIR/.cua_kwin_target_helper_p6.XXXXXX.so")"
        if ! cp -- "$HELPER_BUILT" "$PLUGIN_TMP"; then
          rm -f -- "$PLUGIN_TMP"; PLUGIN_TMP=""
          die "could not copy KWin helper to $PLUGIN_DIR"
        fi
        chmod 0755 "$PLUGIN_TMP"
        mv -f -- "$PLUGIN_TMP" "$PLUGIN_FILE" || { rm -f -- "$PLUGIN_TMP"; PLUGIN_TMP=""; die "could not install KWin helper to $PLUGIN_FILE"; }
        PLUGIN_TMP=""
      fi
    else
      if [[ ! -f "$PLUGIN_FILE" ]] || ! cmp -s -- "$HELPER_BUILT" "$PLUGIN_FILE" 2>/dev/null; then
        run_sudo install -D -m 0755 "$HELPER_BUILT" "$PLUGIN_FILE" \
          || die "could not install KWin helper to $PLUGIN_FILE"
      fi
      # A stale user-local copy could shadow the system plugin on next login.
      user_plugins_for_cleanup="$(user_plugins_dir)"
      for stale in cua_kwin_target_helper_p6.so cua_kwin_target_helper_p5.so cua_kwin_target_helper_p4.so cua_kwin_target_helper_p3.so cua_kwin_target_helper.so; do
        stale_path="$user_plugins_for_cleanup/kwin/effects/plugins/$stale"
        if [[ -e "$stale_path" ]]; then
          rm -f -- "$stale_path" 2>/dev/null || true
          log "removed stale user-local helper plugin: $stale_path"
        fi
      done
    fi
    if [[ "$PLUGIN_MODE" == "user" && -z "${CUA_DRIVER_KWIN_HELPER_DIR:-}" ]]; then
      env_file="$CONFIG_HOME/environment.d/90-kde-user-qt-plugins.conf"
      plugin_root="$(dirname -- "$(dirname -- "$(dirname -- "$PLUGIN_DIR")")")"
      if [[ ":${QT_PLUGIN_PATH:-}:" != *":$plugin_root:"* ]]; then
        if [[ -f "$env_file" ]] && ! grep -Fqx "QT_PLUGIN_PATH=$plugin_root" "$env_file" 2>/dev/null; then
          warn "existing $env_file does not list $plugin_root; add QT_PLUGIN_PATH=$plugin_root there and log out/in (or use --system-helper)"
        else
          write_managed_file "$env_file" 0644 <<EOF
QT_PLUGIN_PATH=$plugin_root
EOF
        fi
        warn "installed the KWin helper under your home; log out and back in (or use --system-helper) so KWin can load it"
      fi
    fi
    sha="$(sha256sum "$PLUGIN_FILE" | awk '{print $1}')"
    write_managed_file "$HOME_DIR/kwin-helper-build.stamp" 0644 <<EOF
kwin=$KWIN_VERSION
source=$(helper_source_hash)
plugin_path=$PLUGIN_FILE
plugin_sha256=$sha
EOF
    log "helper installed: $PLUGIN_FILE"

    if [[ "$SKIP_KWIN_SWITCH" == 1 ]]; then
      HELPER_STATUS="installed at $PLUGIN_FILE (kwin-capture switch skipped)"
    else
      capture_out="$("$BIN_DIR/cua-driver" kwin-capture on 2>&1 || true)"
      status_out="$("$BIN_DIR/cua-driver" kwin-capture status 2>&1 || true)"
      printf '%s\n' "$status_out"
      if printf '%s\n' "$status_out" | grep -q 'kwin helper: loaded (protocol 6)'; then
        HELPER_STATUS="loaded (protocol 6), starts with KWin"
      elif [[ "$PLUGIN_MODE" == "user" && "${QT_PLUGIN_PATH:-}" != *"$(user_plugins_dir)"* ]]; then
        HELPER_STATUS="installed at $PLUGIN_FILE; log out and back in so KWin loads it"
        HELPER_OK=0
      else
        printf '%s\n' "$capture_out"
        HELPER_STATUS="installed at $PLUGIN_FILE but not loaded yet (if KWin was just upgraded, log out and back in, then run: cua-driver kwin-capture on)"
        HELPER_OK=0
      fi
    fi
  fi
fi

# 6) Local tracker runtime (optional).
step "4/$STEP_TOTAL" "local tracker runtime"
TRACKER_STATUS="skipped"
TRACKER_OK=1
TRACKER_CHANGED=0

install_tracker_models() {
  local src_models="$VERSIONED_DIR/tracker/models" tmp a b
  [[ -f "$src_models/nanotrack_backbone_sim.onnx" && -f "$src_models/nanotrack_head_sim.onnx" ]] || return 1
  a="$(sha256sum "$src_models/nanotrack_backbone_sim.onnx" | awk '{print $1}')"
  b="$(sha256sum "$src_models/nanotrack_head_sim.onnx" | awk '{print $1}')"
  [[ "$a" == "$MODEL_SHA_BACKBONE" && "$b" == "$MODEL_SHA_HEAD" ]] || return 1
  if ! models_ok; then
    mkdir -p "$TRACKER_MODELS"
    tmp="$TRACKER_MODELS/.cua-models-tmp.$$"
    rm -rf -- "$tmp"
    mkdir -p "$tmp"
    cp -f -- "$src_models/nanotrack_backbone_sim.onnx" "$src_models/nanotrack_head_sim.onnx" "$tmp/"
    [[ -f "$src_models/LICENSE" ]] && cp -f -- "$src_models/LICENSE" "$tmp/LICENSE"
    [[ -f "$src_models/NOTICE" ]] && cp -f -- "$src_models/NOTICE" "$tmp/NOTICE"
    if ! (cd "$tmp" && printf '%s  %s\n%s  %s\n' \
        "$MODEL_SHA_BACKBONE" nanotrack_backbone_sim.onnx \
        "$MODEL_SHA_HEAD" nanotrack_head_sim.onnx | sha256sum -c - >/dev/null 2>&1); then
      rm -rf -- "$tmp"
      return 1
    fi
    install -m 644 "$tmp/nanotrack_backbone_sim.onnx" "$TRACKER_MODELS/nanotrack_backbone_sim.onnx"
    install -m 644 "$tmp/nanotrack_head_sim.onnx" "$TRACKER_MODELS/nanotrack_head_sim.onnx"
    [[ -f "$tmp/LICENSE" ]] && install -m 644 "$tmp/LICENSE" "$TRACKER_MODELS/LICENSE"
    [[ -f "$tmp/NOTICE" ]] && install -m 644 "$tmp/NOTICE" "$TRACKER_MODELS/NOTICE"
    rm -rf -- "$tmp"
    TRACKER_CHANGED=1
  else
    local f
    for f in LICENSE NOTICE; do
      if [[ -f "$src_models/$f" && ! -f "$TRACKER_MODELS/$f" ]]; then
        install -m 644 "$src_models/$f" "$TRACKER_MODELS/$f"
      fi
    done
  fi
  return 0
}

install_tracker_venv() {
  local old="$TRACKER_DIR/venv.old.$$" had_old=0
  mkdir -p "$TRACKER_DIR"
  rm -rf -- "$old"
  if [[ -e "$TRACKER_VENV" ]]; then
    if ! mv -- "$TRACKER_VENV" "$old"; then
      warn "could not move existing tracker venv aside at $TRACKER_VENV"
      return 1
    fi
    had_old=1
  fi
  # Create the venv at its final path so bin/pip shebangs and activate paths stay valid.
  if ! python3 -m venv "$TRACKER_VENV"; then
    rm -rf -- "$TRACKER_VENV"
    [[ "$had_old" == 1 ]] && mv -- "$old" "$TRACKER_VENV" 2>/dev/null || true
    warn "could not create tracker venv at $TRACKER_VENV"
    return 1
  fi
  log "installing OpenCV and NumPy into $TRACKER_VENV (this may take a minute)"
  if ! "$TRACKER_VENV/bin/python" -m pip install --disable-pip-version-check --no-input \
      --progress-bar off --retries 2 --timeout 30 \
      "opencv-python-headless==5.1.0.95" "numpy<3" >/dev/null 2>&1; then
    rm -rf -- "$TRACKER_VENV"
    [[ "$had_old" == 1 ]] && mv -- "$old" "$TRACKER_VENV" 2>/dev/null || true
    warn "pip install for tracker runtime failed"
    return 1
  fi
  if ! tracker_venv_ok_at "$TRACKER_VENV/bin/python"; then
    rm -rf -- "$TRACKER_VENV"
    [[ "$had_old" == 1 ]] && mv -- "$old" "$TRACKER_VENV" 2>/dev/null || true
    warn "tracker runtime verification failed after pip install"
    return 1
  fi
  rm -rf -- "$old"
  TRACKER_CHANGED=1
  return 0
}

if [[ "$TRACKER_OPT" == "no" ]]; then
  TRACKER_STATUS="skipped (--no-tracker)"
else
  if [[ "$TRACKER_OPT" != "no" && -d "$VERSIONED_DIR/tracker/models" ]]; then
    if ! install_tracker_models; then
      warn "bundled tracker models failed verification; keeping existing models if any"
    fi
  fi
  if [[ "$TRACKER_OPT" == "yes" ]]; then
    if tracker_ok; then
      TRACKER_STATUS="TrackerNano ready (existing runtime)"
    elif ! probe_tracker_venv; then
      warn "python3 venv is unavailable; install python3-venv/python3-pip and rerun with --with-tracker"
      TRACKER_STATUS="failed (python3 venv unavailable)"
      TRACKER_OK=0
    elif install_tracker_venv; then
      TRACKER_STATUS="TrackerNano ready"
    else
      TRACKER_STATUS="failed (pip/tracker setup failed)"
      TRACKER_OK=0
    fi
  elif tracker_ok; then
    TRACKER_STATUS="TrackerNano ready (kept existing runtime)"
  elif [[ "$TRACKER_OPT" == "auto" && "$NONINTERACTIVE" != 1 ]] \
      && confirm "Install optional local vision tracker runtime (OpenCV TrackerNano, ~80 MB download, ~255 MB disk, ~20-60 s)?" y; then
    if ! probe_tracker_venv; then
      warn "python3 venv is unavailable; install python3-venv/python3-pip and rerun with --with-tracker"
      TRACKER_STATUS="skipped (python3 venv unavailable)"
    elif install_tracker_venv; then
      TRACKER_STATUS="TrackerNano ready"
    else
      warn "tracker runtime setup failed; continuing without TrackerNano"
      TRACKER_STATUS="skipped (setup failed)"
    fi
  else
    TRACKER_STATUS="skipped (optional; pass --with-tracker to install)"
  fi
fi

# Restart the daemon if the tracker runtime changed and the service is active,
# so a previously spawned sidecar picks up the new venv/models on next request.
if [[ "$TRACKER_CHANGED" == 1 && "$SERVICE_OPT" != "no" ]] && systemctl --user is-active --quiet app-ai.cua.driver.service 2>/dev/null; then
  systemctl --user restart app-ai.cua.driver.service >/dev/null 2>&1 || true
  for _ in $(seq 1 25); do
    "$BIN_DIR/cua-driver" status >/dev/null 2>&1 && break
    sleep 0.2
  done
fi

# 7) Skill pack from the release asset.
step "5/$STEP_TOTAL" "skill pack"
SKILL_STATUS="skipped (--no-skills)"
if [[ "$SKILLS_OPT" != "no" ]]; then
  if [[ -d "$VERSIONED_DIR/skills/cua-driver" ]]; then
    mkdir -p "$HOME_DIR/skills"
    skills_stage="$HOME_DIR/skills/.cua-driver.new.$$"
    rm -rf -- "$skills_stage"
    cp -a "$VERSIONED_DIR/skills/cua-driver" "$skills_stage"
    rm -rf -- "$HOME_DIR/skills/cua-driver"
    mv -- "$skills_stage" "$HOME_DIR/skills/cua-driver"
    if "$BIN_DIR/cua-driver" skills install >/dev/null 2>&1; then
      SKILL_STATUS="$HOME_DIR/skills/cua-driver"
    else
      warn "skill pack copied but agent link step failed (run: cua-driver skills install)"
      SKILL_STATUS="$HOME_DIR/skills/cua-driver (agent links incomplete)"
    fi
    log "skills installed: $HOME_DIR/skills/cua-driver"
  else
    warn "this release asset has no skills pack; skipping skills installation"
    SKILL_STATUS="skipped (release asset has no skills pack)"
  fi
fi

# 8) Final summary and human-action guidance.
save_install_options

step "6/$STEP_TOTAL" "verifying installation"
VERSION_OUT="$(DO_NOT_TRACK=1 CUA_DRIVER_RS_TELEMETRY_ENABLED=false "$BIN_DIR/cua-driver" --version 2>/dev/null || true)"
SERVICE_STATE="not managed"
if [[ "$SERVICE_OPT" != "no" ]]; then
  if systemctl --user is-active --quiet app-ai.cua.driver.service 2>/dev/null; then
    SERVICE_STATE="active (app-ai.cua.driver.service)"
  else
    SERVICE_STATE="inactive"
    HELPER_OK=0
  fi
fi

printf '\n'
printf 'Cua Driver %s installed\n' "$VERSION_OUT"
printf '  binary:   %s\n' "$BIN_DIR/cua-driver -> $CURRENT_LINK/cua-driver"
printf '  service:  %s\n' "$SERVICE_STATE"
printf '  helper:   %s\n' "$HELPER_STATUS"
printf '  tracker:  %s\n' "$TRACKER_STATUS"
printf '  skills:   %s\n' "$SKILL_STATUS"

if [[ -s "$CONFIG_HOME/cua-driver/libei-persistent.token" ]]; then
  printf '\nKDE Remote Control approval: already stored.\n'
else
  printf '\nOne-time KDE approval still needed:\n'
  printf '  The first time Cua Driver sends desktop input, KDE shows "Remote Control Requested"\n'
  printf '  (Allow Cua Driver to gain remote control privileges?). Tick "Allow the application to\n'
  printf '  do this without asking next time" and click Allow.\n'
  printf '  Trigger it with (taps Shift only, types nothing, moves nothing):\n'
  printf '    %s call press_key '"'"'{"scope":"desktop","key":"shift","hold_ms":0}'"'"'\n' "$BIN_DIR/cua-driver"
fi

printf '\nNext steps:\n'
if [[ "${CUA_DRIVER_RS_ENABLE_WAYLAND:-}" != "1" ]]; then
  printf '  - current shell: export CUA_DRIVER_RS_ENABLE_WAYLAND=1 (future logins get it from environment.d)\n'
fi
if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
  printf '  - PATH: add %s to PATH or call it by full path: export PATH="%s:$PATH"\n' "$BIN_DIR" "$BIN_DIR"
fi
printf '  - verify:  %s doctor && %s kwin-capture status\n' "$BIN_DIR/cua-driver" "$BIN_DIR/cua-driver"
printf '  - connect an agent: use %s/cua-driver-mcp as the MCP command (proxies to the running daemon); %s mcp-config --client <agent> prints a template\n' "$BIN_DIR" "$BIN_DIR/cua-driver"
printf '  - upgrade later: %s update --apply  (or rerun this installer)\n' "$BIN_DIR/cua-driver"

if [[ "$HELPER_OK" != 1 && "$HELPER_REQUESTED" == 1 && "$UPDATE_MODE" != 1 ]]; then
  err "KWin helper is not active yet; see the helper status above"
  exit 1
fi
if [[ "$TRACKER_OK" != 1 ]]; then
  err "tracker runtime requested (--with-tracker) but not ready"
  exit 1
fi
