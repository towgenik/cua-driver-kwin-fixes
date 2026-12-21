# Install Cua Driver on KDE Plasma 6 (KWin Wayland)

This installs the patched `cua-driver` for KDE Plasma 6 Wayland:

- the prebuilt `cua-driver` binary (with portal input, portal capture and native
  Wayland support),
- the user systemd service and KDE desktop identity used for a stable portal
  permission token,
- the KWin target-helper plugin (protocol 6), built locally against your
  installed KDE/Qt development headers,
- the bundled skill pack and (optionally) the local OpenCV TrackerNano runtime.

Everything runs as your normal desktop user under `~/.cua-driver` and
`~/.local`; `sudo` is used only for distribution packages and (by default) to
place the KWin helper file in the system Qt plugin directory.

## Quick start

Run this in a terminal **inside your logged-in KDE Plasma 6 Wayland desktop**,
as your normal user (not with `sudo`, not over SSH, not in a container):

```bash
curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh | bash
```

The installer will:

- check that you are on Linux x86_64 in a live KDE Plasma 6 Wayland session
  with KWin 6.6+ (6.8+ verified) and systemd user bus;
- prompt before installing missing KWin/Qt/KF6 development packages with your
  package manager (`pacman`, `apt`, `dnf`, or `zypper`) using `sudo`;
- download the latest release tarball, verify its `SHA256SUMS`, and
  stage it under `~/.cua-driver/packages/`;
- install the service, desktop entry and wrapper scripts;
- build and install the KWin helper against your installed KDE headers;
- prompt once about the optional local tracker runtime (~80 MB download,
  ~255 MB on disk);
- install the bundled skill pack and refresh systemd.

Non-interactive/scripted flags are available:

```bash
curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh \
  | bash -s -- --install-deps --with-tracker
```

| Flag | Meaning |
| --- | --- |
| `--install-deps` | Install missing KWin helper build packages with `sudo` without asking |
| `--with-tracker` / `--no-tracker` | Install / skip the optional OpenCV TrackerNano runtime |
| `--no-helper` | Skip the KWin helper plugin |
| `--system-helper` (default) / `--user-helper` | Install the helper in the system Qt plugin dir (immediate) or under `~/.local` (no root). A first `--user-helper` install returns nonzero with a pending status when `QT_PLUGIN_PATH` does not yet include that dir: log out and back in, then rerun `cua-driver kwin-capture on` and verification |
| `--with-skills` / `--no-skills` | Install / skip the bundled skill pack and agent links |
| `--with-service` / `--no-service` | Install/restart or skip the systemd user service |
| `--non-interactive` | Never prompt or read `/dev/tty` (agents/updaters) |
| `--yes`, `-y` | Accept yes/no prompts |
| `--version <ver>` | Pin a release version (`CUA_DRIVER_RS_VERSION`) |
| `--local-asset <tgz>` | Install from a local release tarball (testing; no checksum lookup) |
| `--uninstall` | Remove driver, helper, service, desktop entry, wrappers, skills links |
| `--uninstall --purge` | Same, plus `~/.cua-driver`, token/config, tracker data, caches (`--purge` requires `--uninstall`) |

Installation choices such as `--user-helper`, `--no-service`, `--no-skills`, and
`--no-tracker` are remembered in `~/.cua-driver/install-options` and reused by
`cua-driver update --apply` (which passes no flags) unless you pass the flag
again to change it.

Prefer to inspect the script first?

```bash
curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh \
  -o /tmp/cua-install.sh
less /tmp/cua-install.sh
bash /tmp/cua-install.sh
rm /tmp/cua-install.sh
```

## Supported systems

| Requirement | Supported |
| --- | --- |
| OS / architecture | Linux x86_64 |
| Desktop | KDE Plasma 6 on Wayland (systemd user session) |
| Compositor | KWin **6.6 or newer** with matching development headers (6.8.4 verified; stock Debian 13's KWin 6.3 lacks the required APIs and is not supported) |
| Build packages | Qt6 (Core/DBus/Gui/Widgets/Quick), KF6 (CoreAddons/Config/WindowSystem), KWin dev headers, wayland-server, libepoxy, g++, pkg-config, Qt6 moc — installed by `--install-deps` on Arch/CachyOS, Debian/Ubuntu/Kubuntu/KDE neon, Fedora, openSUSE |
| Runtime tools | `curl`, `tar`, `sha256sum`, `python3`, systemd, KDE (`kwriteconfig6`, `gdbus`; installed with the helper packages if missing via `--install-deps`) |
| Optional tracker | Python 3 with `venv`/`pip`, network access to PyPI (~80 MB download, ~255 MB installed), `opencv-python-headless==5.1.0.95` + `numpy<3` |

Not supported by this installer: X11 sessions, Plasma 5, KWin older than 6.6 (stock Debian 13 ships unsupported KWin 6.3),
other CPU architectures (use the source build/contribution workflow), immutable
systems where `--install-deps` cannot run the package manager, and SSH/container
shells without a live Plasma Wayland session. The installer checks the live
environment and stops before changing anything if it is unsupported.

## What gets installed

| Path | Purpose |
| --- | --- |
| `~/.cua-driver/packages/releases/<version>-x86_64-unknown-linux-gnu/` | Versioned binary, cursor theme, bundled helper source, skills, tracker models, `systemd/`, `release.json` |
| `~/.cua-driver/packages/current` | Symlink to the active release |
| `~/.local/bin/cua-driver` | Symlink to `packages/current/cua-driver` |
| `~/.local/bin/cua-driver-serve`, `~/.local/bin/cua-driver-env.sh`, `~/.local/bin/cua-driver-mcp` | Session-aware Wayland environment wrappers for the service and MCP clients |
| `~/.cua-driver/install-options` | Remembered installer choices used by `update --apply` and reruns |
| `~/.config/systemd/user/app-ai.cua.driver.service` (+ `cua-driver.service` alias) | User service (`KillMode=process`, restarts on failure) |
| `~/.local/share/applications/ai.cua.driver.desktop` | KDE portal app identity `ai.cua.driver` (Name "Cua Driver") |
| `~/.config/environment.d/91-cua-driver.conf` | `CUA_DRIVER_RS_ENABLE_WAYLAND=1` for future logins |
| `<Qt6 plugin dir>/kwin/effects/plugins/cua_kwin_target_helper_p6.so` | KWin target helper (system plugin dir by default; `~/.local/...` with `--user-helper`) |
| `~/.config/kwinrc` `[Plugins] cua_kwin_target_helper_p6Enabled=true` | Lets KWin start the helper every session (written by `cua-driver kwin-capture on`) |
| `~/.cua-driver/skills/cua-driver/` + agent symlinks | Bundled skill pack (`--no-skills` skips) |
| `~/.local/share/cua-driver/tracker/{venv,models}` | Optional local tracker runtime + NanoTrack ONNX models |
| `~/.config/cua-driver/libei-persistent.token` | Portal restore token, created **by the driver** after you approve KDE's dialog (mode `0600`) |

The installer preserves your `~/.cua-driver/config.json`, `release-channel`,
`~/.cua-driver/kwin-window-capture` state, secrets, and existing agent
configs. If `~/.cua-driver/release-channel` is absent it defaults to `nightly`
(this fork currently publishes nightly releases). System distro packages are
never removed by the uninstaller.

## One-time KDE "Remote Control Requested" approval

The first time Cua Driver sends desktop input, KDE shows:

> **Remote Control Requested — Allow Cua Driver to gain remote control privileges?**

1. Tick **Allow the application to do this without asking next time**.
2. Click **Allow**.

The daemon runs as the user unit `app-ai.cua.driver.service`, which together
with `~/.local/share/applications/ai.cua.driver.desktop` gives it portal app id
`ai.cua.driver`. After approval, KDE's portal stores a restore token at
`~/.config/cua-driver/libei-persistent.token` (mode `0600`). Future restarts and
reboots under the same service use it without asking again. Do not share or
copy this token.

Trigger the dialog deliberately with a harmless Shift tap (moves nothing, types
nothing):

```bash
export PATH="$HOME/.local/bin:$PATH"
export CUA_DRIVER_RS_ENABLE_WAYLAND=1   # until you log out/in; environment.d sets it for new sessions
cua-driver call press_key '{"scope":"desktop","key":"shift","hold_ms":0}'
```

If the installer reported **"KDE Remote Control approval: already stored"**
(the token file already exists), no dialog will appear; the probe should return
successfully straight away.

> Always run the daemon through the systemd user unit
> (`systemctl --user restart app-ai.cua.driver.service`), not by launching
> `cua-driver serve` manually from a terminal. A manually started daemon gets a
> different portal app id (for example `org.kde.konsole`), so the saved
> `ai.cua.driver` token will not apply and KDE will prompt again.

## Verify the install

```bash
export PATH="$HOME/.local/bin:$PATH"
export CUA_DRIVER_RS_ENABLE_WAYLAND=1   # required in this shell until you log out/in

cua-driver --version
cua-driver doctor
systemctl --user status app-ai.cua.driver.service --no-pager
cua-driver kwin-capture status
cua-driver call track '{"action":"ping"}'
```

Expected:

- `cua-driver --version` prints `cua-driver <version>`.
- `cua-driver doctor` exits 0 with no `[err ]` lines and reports
  `display server: native Wayland`. Without
  `CUA_DRIVER_RS_ENABLE_WAYLAND=1` in this shell before your next login, doctor
  may report `Wayland+XWayland` instead. (Doctor does not prove portal approval.)
- `systemctl --user status ...` shows `Active: active (running)`.
- `cua-driver kwin-capture status` prints:

  ```text
  kwin window capture: on
  desktop entry: /home/<you>/.local/share/applications/ai.cua.driver.desktop
  kwin helper: loaded (protocol 6), starts with KWin
  ```

- `track ping` returns JSON with `"pong": true`, `"numpy": true` when the
  tracker was installed (`--with-tracker`), plus `"backend": "nano"`,
  `"model_ready": true`, `"cv2": true`. Without the optional tracker:
  - if `python3-numpy` is installed (e.g. your distro's `python3-numpy`
    package), ping returns `"backend": "ncc_numpy"` or `"ncc_cv2"` with
    `"model_ready": false` — that is expected;
  - if NumPy is also absent, the track tool reports that NumPy is unavailable
    (the rest of the driver is unaffected). Rerun the installer with
    `--with-tracker`, or install `python3-numpy` for the fallback.
- After Step 4 approval: `stat -c '%a' ~/.config/cua-driver/libei-persistent.token`
  prints `600`.

## Optional: local tracker and decision models

- **Tracker (`--with-tracker`)** is a local CPU patch tracker for moving
  targets after one `decide` call. It installs an isolated Python venv at
  `~/.local/share/cua-driver/tracker/venv` with
  `opencv-python-headless==5.1.0.95` + `numpy<3`, plus the official NanoTrackV2
  ONNX weights (Apache-2.0, with `LICENSE`/`NOTICE`) at
  `~/.local/share/cua-driver/tracker/models/`. It needs no API keys. Without it,
  `track` still works through the NumPy NCC fallback if `python3` with `numpy`
  is installed (for example the distro `python3-numpy` package). See
  [docs/runtime-decision-layer.md](docs/runtime-decision-layer.md).
- **Decision models (`decide`)** call OpenCode Go System One / Decisions models
  using an API key stored in KDE KWallet under `opencode-key-computer-use`
  (wallet `kdewallet`, read via the `kwallet-query` CLI). The installer does not
  create, read, or store that key. `decide` returns a key-unavailable error
  until the `kwallet-query` tool is installed, the wallet is unlocked, and the
  entry exists. For example (Arch package `kwallet`; other distros provide
  `kwallet-query` via their KF6 KWallet package), or add the entry in
  KWalletManager:

  ```bash
  read -rsp 'OpenCode Go API key: ' key; echo
  printf '%s' "$key" | kwallet-query -w opencode-key-computer-use kdewallet
  unset key
  ```

  See [docs/runtime-decision-layer.md](docs/runtime-decision-layer.md#opencode-go-decision-models)
  for model/endpoint details.

## Connect a coding agent (MCP)

The installer places a session-aware MCP launcher at
`~/.local/bin/cua-driver-mcp`. Prefer it as the MCP server command in your
agent/client configuration:

```json
{
  "mcpServers": {
    "cua-driver": { "command": "/home/<you>/.local/bin/cua-driver-mcp" }
  }
}
```

`cua-driver-mcp` proxies to the running `app-ai.cua.driver.service` daemon
through its socket (`--socket ~/.cache/cua-driver/cua-driver.sock`) so MCP tools
use the daemon's approved KDE portal token and native Wayland environment. If
the daemon isn't running, it recovers the session environment and starts a
direct runtime.

To print a client-specific snippet (for OpenCode, Claude Code, Codex, Cursor,
Hermes, etc.):

```bash
cua-driver mcp-config --client opencode
# other clients: claude, codex, cursor, hermes, ... (see --help)
```

Notes:

- `mcp-config` only **prints** setup; it does not edit your harness config. Its
  template uses the raw `cua-driver` path with `args: ["mcp"]`. Replace that
  command with `~/.local/bin/cua-driver-mcp` (or append
  `--socket /home/<you>/.cache/cua-driver/cua-driver.sock` to the args). On
  Linux/Windows bare `cua-driver mcp` owns a **direct** in-process runtime
  rather than proxying to the service: it does not share the service's portal
  approval and needs `CUA_DRIVER_RS_ENABLE_WAYLAND=1` in the client's
  environment.
- `mcp-config --client <name>` may also link the Cua Driver skill pack for a
  detected agent directory (the installer already copied the pack to
  `~/.cua-driver/skills/cua-driver`); if the client folder is absent it prints
  `no <Agent> folder found yet` and skips linking. Pass `--no-skills` to skip
  that step. Check links with `cua-driver skills status`.
- Restart the agent after applying the config.

## Upgrade

Two easy options:

1. **Full upgrade (recommended): rerun the same installer.** It downloads the
   latest release, atomically swaps the binary, refreshes wrappers/unit/desktop
   entry/skills/tracker models, reuses a matching KWin helper (stamp checked
   against helper source and KWin version) or rebuilds/installs it if sources,
   KWin, or headers changed. Remembered choices (`--user-helper`,
   `--no-service`, `--no-skills`, `--no-tracker`) are kept:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh | bash
   ```

2. **In-app updater:**

   ```bash
   cua-driver check-update
   cua-driver update --apply
   ```

   `cua-driver update --apply` runs this repo's installer pinned to the newer
   release, restarts the active systemd unit, and preserves user config/token
   and remembered install choices. It is non-interactive and never prompts.
   When the helper is already current it is reused (no sudo). If helper build
   dependencies are missing or a system plugin write needs administrator
   permission, the driver/core integration still updates and the installer
   prints a note to rerun option 1 to finish the helper. A genuine helper
   compile error against the installed headers aborts **before** staging the
   new driver. If you want helper packages auto-installed with sudo, rerun the
   installer interactively or with `--install-deps`.

Channels: `cua-driver channel status`, `cua-driver channel set nightly|stable`.
This fork publishes nightly tags (`nightly-cua-driver-rs-v...`); the installer
writes `nightly` to `~/.cua-driver/release-channel` when absent. A stable
channel only has releases if a stable tag was published.

After a KDE Plasma/KWin/Qt system upgrade: rerun the installer. KWin pins an
already-loaded plugin library for the life of its process; if
`kwin-capture status` says "installed but not loaded", log out and back in,
then check `cua-driver kwin-capture status` again (or run `cua-driver
kwin-capture on`).

## Uninstall

```bash
# Remove driver, service, helper, desktop entry, wrappers, skills links
curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh \
  | bash -s -- --uninstall

# Also remove ~/.cua-driver, ~/.config/cua-driver (token), tracker data, caches
curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh \
  | bash -s -- --uninstall --purge
```

`--purge` only works together with `--uninstall`. Uninstall stops/disables the
user unit, unloads the KWin helper when the driver binary and a live KWin
session are available, and removes the Cua-owned plugin file(s), service,
desktop entry, wrappers, memory of install options, and skill links. If an
administrator-owned system plugin file cannot be removed because sudo is
unavailable, uninstall warns and exits nonzero so the leftover is clear;
remove it with the printed `sudo rm -f` command. `--uninstall` without
`--purge` keeps your `~/.cua-driver` config, portal token, and tracker data.
Distro packages installed by `--install-deps` are left installed; remove them
with your package manager if desired. To revoke the portal grant, remove
`~/.config/cua-driver` (or use `--purge`) and approve again if you reinstall.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `cua-driver: command not found` | `~/.local/bin` is not on your `PATH`; use `~/.local/bin/cua-driver` or add `export PATH="$HOME/.local/bin:$PATH"` to your shell profile. |
| Installer says unsupported / preflight failed | Run it from a terminal inside your logged-in Plasma 6 Wayland desktop with `XDG_SESSION_TYPE=wayland`, live `kwin_wayland` 6.6+ (6.8+ verified), and systemd user bus. Not from SSH, a TTY, or a container. |
| Installer says `NEEDS_USER` or sudo permission required | Run the printed `curl ... \| bash -s -- ...` command in your own desktop terminal (or re-run the installer interactively) so `sudo` can prompt for your password. Fixed flags: `--install-deps --with-tracker`. |
| Missing KWin/Qt/KF6 development packages | Rerun with `--install-deps` (uses pacman/apt/dnf/zypper), or install the packages printed by the installer manually. Verify the KWin dev headers match your running `kwin_wayland --version`. |
| `cua-driver doctor` reports `Wayland+XWayland` instead of native Wayland | Before your next login, export `CUA_DRIVER_RS_ENABLE_WAYLAND=1` in that shell (environment.d applies it automatically to new desktop sessions). |
| KDE permission dialog never appears / probe hangs | Make sure `systemctl --user is-active app-ai.cua.driver.service` is active and you are not running a manual `cua-driver serve`; the daemon must run via the unit. Check the dialog isn't behind windows/on another monitor. Inspect `journalctl --user -u app-ai.cua.driver.service -n 100 --no-pager`. |
| KDE asks again after approval | You didn't tick "Allow the application to do this without asking next time", or the daemon is not running under `app-ai.cua.driver.service` (so its portal app id is different). Restart the unit and retry the probe. Removing `~/.config/cua-driver/libei-persistent.token` resets approval for the next prompt. |
| MCP-launched tools trigger their own KDE prompt | Bare `cua-driver mcp` owns a direct runtime with the harness's portal identity. Use `~/.local/bin/cua-driver-mcp` as the MCP command, or add `--socket /home/<you>/.cache/cua-driver/cua-driver.sock` to the MCP args. |
| `kwin helper: installed but not loaded` | Usually KWin was upgraded underneath the running session or the helper was built against mismatched headers. Rerun the installer; if KWin packages changed, log out and back in, then run `cua-driver kwin-capture on && cua-driver kwin-capture status`. |
| `kwin helper: not installed` | Rerun the installer (or check its helper build output); with `--user-helper`, a first install that needs a new `QT_PLUGIN_PATH` exits nonzero with a pending status: log out and back in, then run `cua-driver kwin-capture on && cua-driver kwin-capture status` (or switch to `--system-helper`). |
| Helper build fails | Install the dev packages via `--install-deps`; check the compiler output. Do not copy a helper `.so` built on another machine or KWin version. |
| Daemon not active / restart loop | `journalctl --user -u app-ai.cua.driver.service -n 100 --no-pager`. Ensure a live Plasma Wayland session exists; the service wrapper fails until a Wayland socket is available. |
| Tracker ping not `nano` or reports NumPy unavailable | With `--with-tracker`, check `~/.local/share/cua-driver/tracker/{venv,models}` and network/PyPI access. Without it, the NumPy fallback needs `python3-numpy`; install it for fallback tracking or rerun the installer with `--with-tracker` (and `--install-deps` if `python3-venv`/`python3-pip` are missing). |
| Decide says API key unavailable | Install `kwallet-query` (Arch `kwallet`; equivalent KF6 KWallet package elsewhere), unlock the wallet, and store the OpenCode Go key in entry `opencode-key-computer-use` of wallet `kdewallet` (see Optional section). The installer never handles API keys. |

For logs: `journalctl --user -u app-ai.cua.driver.service -n 100 --no-pager`.
For a health summary: `cua-driver doctor`, `cua-driver kwin-capture status`.

## Install with an AI agent

If you use a coding agent with shell access on this machine, paste this prompt
into it (the agent follows [`AGENT_INSTALL.md`](AGENT_INSTALL.md)):

```text
Install Cua Driver on this machine by following the runbook at
https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/AGENT_INSTALL.md

First check that this is a live KDE Plasma 6 Wayland desktop on x86_64 with KWin 6.6 or newer (6.8+ verified); stop and tell me if it isn't.
Follow the runbook exactly. Explain what you will change and ask before installing packages or using sudo. I will type my own sudo password and click any KDE permission dialog myself — never try to bypass or automate that approval. Do not report success until every required verification check passes; otherwise tell me exactly where you stopped and why.
```

For a local checkout of this repository (contributors testing their own
checkout), paste instead:

```text
Set up Cua Driver from this checkout by following ./AGENT_INSTALL.md, but use this checkout's scripts/install.sh as the installer instead of downloading the script from main. Check requirements first, explain what you will change, and ask before package installs or sudo. I will handle my sudo password and any KDE permission dialog myself. Run every verification step before reporting success, or tell me exactly where you stopped and why.
```

Contributors: see [`CONTRIBUTING.md`](CONTRIBUTING.md) for the build, test,
patch-regeneration, and release workflow.
