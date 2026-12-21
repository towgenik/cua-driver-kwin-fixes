#!/usr/bin/env bash
# Install the Linux build prerequisites for cua-driver-kwin-fixes.
#   scripts/dev-setup.sh [--with-helper] [--dry-run] [--check]
# Idempotent: package managers skip installed packages; rustup reuses 1.97.1.
set -euo pipefail

WITH_HELPER="${CUA_DEV_WITH_HELPER:-0}"
DRY_RUN=0
CHECK=0
for arg in "$@"; do
  case "$arg" in
    --with-helper) WITH_HELPER=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --check) CHECK=1 ;;
    -h|--help)
      sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "error: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

DISTRO_ID=""
DISTRO_LIKE=""
if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  DISTRO_ID="${ID:-}"
  DISTRO_LIKE="${ID_LIKE:-}"
fi

detect_pm() {
  if [[ "$DISTRO_ID $DISTRO_LIKE" == *debian* || "$DISTRO_ID $DISTRO_LIKE" == *ubuntu* ]] || command -v apt-get >/dev/null 2>&1; then
    echo apt
  elif [[ "$DISTRO_ID $DISTRO_LIKE" == *arch* ]] || command -v pacman >/dev/null 2>&1; then
    echo pacman
  elif [[ "$DISTRO_ID $DISTRO_LIKE" == *fedora* || "$DISTRO_ID $DISTRO_LIKE" == *rhel* ]] || command -v dnf >/dev/null 2>&1; then
    echo dnf
  else
    echo unknown
  fi
}

PM="$(detect_pm)"
base_apt=(git curl ca-certificates build-essential cmake pkg-config clang libclang-dev python3
  libx11-dev libx11-xcb-dev libxcb1-dev libxext-dev libxi-dev libxtst-dev libxrandr-dev
  libxkbcommon-dev libxkbcommon-x11-dev libwayland-dev libdbus-1-dev libudev-dev
  libpipewire-0.3-dev libspa-0.2-dev libei-dev)
helper_apt=(kwin-dev kwin-wayland extra-cmake-modules qt6-base-dev qt6-declarative-dev
  libkf6config-dev libkf6windowsystem-dev libkf6globalaccel-dev libkf6coreaddons-dev
  libdrm-dev libepoxy-dev libegl-dev libgbm-dev libvulkan-dev)

base_arch=(base-devel git curl clang cmake pkgconf python
  libx11 libxcb libxext libxi libxtst libxrandr libxkbcommon libxkbcommon-x11
  wayland dbus libei pipewire libpipewire)
helper_arch=(extra-cmake-modules kwin qt6-base qt6-declarative kconfig kwindowsystem
  kcoreaddons kglobalaccel libdrm libepoxy libglvnd vulkan-headers)

base_dnf=(git curl ca-certificates gcc gcc-c++ make cmake clang clang-devel
  pkgconf-pkg-config pkgconf python3 libX11-devel libXext-devel libXi-devel
  libXtst-devel libXrandr-devel libxkbcommon-devel libxkbcommon-x11-devel
  wayland-devel dbus-devel systemd-devel pipewire-devel libei-devel)
helper_dnf=(kwin-devel kwin-wayland extra-cmake-modules qt6-qtbase-devel
  qt6-qtdeclarative-devel kf6-kconfig-devel kf6-kwindowsystem-devel
  kf6-kglobalaccel-devel kf6-kcoreaddons-devel libdrm-devel libepoxy-devel
  mesa-libEGL-devel mesa-libgbm-devel vulkan-headers)

if (( CHECK )); then
  missing=()
  for cmd in git curl pkg-config cmake gcc g++ clang python3 rustup cargo rustc; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("cmd:$cmd")
  done
  for pc in libpipewire-0.3 libspa-0.2 x11 xkbcommon wayland-client dbus-1 libei-1.0; do
    pkg-config --exists "$pc" 2>/dev/null || missing+=("pkg-config:$pc")
  done
  if (( WITH_HELPER )); then
    for pc in Qt6Core Qt6DBus Qt6Gui Qt6Widgets Qt6Quick wayland-server epoxy; do
      pkg-config --exists "$pc" 2>/dev/null || missing+=("pkg-config:$pc")
    done
    [[ -d /usr/include/kwin ]] || missing+=("headers:/usr/include/kwin")
  fi
  if ((${#missing[@]})); then
    printf 'missing prerequisites:\n  %s\n' "${missing[@]}" >&2
    exit 1
  fi
  echo "dev prerequisites present"
  exit 0
fi

run() {
  if (( DRY_RUN )); then printf '+'; printf ' %q' "$@"; printf '\n'; else "$@"; fi
}

install_packages() {
  case "$PM" in
    apt)
      local pkgs=("${base_apt[@]}"); (( WITH_HELPER )) && pkgs+=("${helper_apt[@]}")
      run sudo apt-get update
      run sudo apt-get install -y --no-install-recommends "${pkgs[@]}"
      ;;
    pacman)
      local pkgs=("${base_arch[@]}"); (( WITH_HELPER )) && pkgs+=("${helper_arch[@]}")
      if ! command -v rustup >/dev/null 2>&1 && ! (( DRY_RUN )); then
        # rustup is in Arch extra; it is a bootstrap for the pinned toolchain.
        pkgs+=(rustup)
      fi
      run sudo pacman -S --needed --noconfirm "${pkgs[@]}"
      ;;
    dnf)
      local pkgs=("${base_dnf[@]}"); (( WITH_HELPER )) && pkgs+=("${helper_dnf[@]}")
      run sudo dnf install -y --setopt=install_weak_deps=False "${pkgs[@]}"
      ;;
    *)
      cat >&2 <<'EOF'
error: unsupported distro/package manager. Install manually:
  build-essential/base-devel, git, curl, ca-certificates, cmake, pkg-config/pkgconf,
  clang + libclang, python3, X11/Wayland/xkbcommon/DBus/libei dev files,
  libpipewire-0.3 + libspa-0.2 dev files, and Rust 1.97.1 via rustup.
  Add KWin/Qt6/KF6 dev files (see libs/cua-driver/kwin-target-helper/tests/Containerfile*)
  to build the optional KWin helper.
EOF
      exit 1
      ;;
  esac
}

install_packages

# The workspace pins Rust 1.97.1 in rust-toolchain.toml.
if ! command -v rustup >/dev/null 2>&1; then
  if (( DRY_RUN )); then
    echo '+ curl --proto =https --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain 1.97.1 --component rustfmt --component clippy'
  else
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
      | sh -s -- -y --profile minimal --default-toolchain 1.97.1 --component rustfmt --component clippy
  fi
else
  run rustup toolchain install 1.97.1 --profile minimal --component rustfmt --component clippy
  if [[ -z "$(rustup default 2>/dev/null || true)" ]]; then
    run rustup default 1.97.1
  fi
fi

if [[ ":$PATH:" != *":$HOME/.cargo/bin:"* ]]; then
  echo "note: add \$HOME/.cargo/bin to PATH (rustup places cargo/rustc/rustfmt there)."
fi
echo "dev prerequisites installed; run ./scripts/build-from-source.sh (or make build)."
