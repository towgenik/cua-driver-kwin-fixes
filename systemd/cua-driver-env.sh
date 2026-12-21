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

    # Prefer the live compositor's XWayland display and auth cookie over any
    # inherited environment, which may belong to a previous login.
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
