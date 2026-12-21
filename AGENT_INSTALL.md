# Agent installation runbook — Cua Driver on KDE Plasma 6 / KWin Wayland

You are an AI coding agent installing **Cua Driver** on the user's logged-in KDE
Plasma 6 Wayland desktop. Follow this runbook in order. Keep the user informed
with short, plain-language updates between steps.

## Rules — read before running anything

- **Do not modify this repository.** You are installing a release, not editing
  source. Run everything as the normal desktop user.
- **Never run the installer with `sudo`.** The installer runs as the desktop
  user and calls `sudo` itself only for distro packages or the system KWin
  helper file. Never install or run the daemon as root and never start GUI apps
  as root.
- **The user types their own sudo password.** If `sudo -n true` fails, do not
  ask for a password in chat and do not try to capture it. Hand the user the
  exact command to run in their own desktop terminal (see Step 3).
- **Never read, print, log, or paste secrets**: no portal restore tokens
  (`~/.config/cua-driver/*.token`), API keys, KWallet entries, or passwords. For
  the portal token, inspect only whether it exists, its size and mode.
- **Never bypass, pre-seed, edit, or automate the KDE "Remote Control Requested"
  dialog** — no permission-store edits, no GUI clicking, no token copying. Only
  the user clicks **Allow** and approves any KDE prompt.
- **Stop and report** rather than adapt to an unsupported environment. If the
  pasted prompt already explicitly approved the installation, do not re-ask the
  same question; otherwise ask before using sudo or making changes.
- **Do not run `cua-driver test` or any pointer/keyboard/GUI smoke test** other
  than the shift probe in Step 4: they move the real pointer or type text.
- **Do not declare success until Step 5 passes.** The installer exiting 0 means
  installation commands completed; Step 4 proves KDE approval and Step 5 proves
  the live state.

## Step 1 — Preflight (read-only)

Run these checks first and stop if any fail:

```bash
uname -s
uname -m
printf 'session=%s desktop=%s wayland=%s\n' \
  "${XDG_SESSION_TYPE:-}" "${XDG_CURRENT_DESKTOP:-}" "${WAYLAND_DISPLAY:-}"
runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "$runtime/$WAYLAND_DISPLAY" ]; then
  echo "wayland socket: ok"
else
  echo "wayland socket: missing"
fi
pgrep -x kwin_wayland >/dev/null && echo "kwin running: ok" || echo "kwin running: no"
command -v kwin_wayland >/dev/null && kwin_wayland --version
kver="$(kwin_wayland --version 2>/dev/null | awk '{print $2}' | head -n1)"
awk -v v="$kver" 'BEGIN { split(v, a, "."); exit !(a[1] > 6 || (a[1] == 6 && a[2] >= 6)) }' \
  && echo "kwin version: supported" || echo "kwin version: too old"
systemctl --user show-environment >/dev/null 2>&1 && echo "systemd user bus: ok"
id -u
```

**Pass criteria:** Linux; `x86_64`; `XDG_SESSION_TYPE=wayland`;
`XDG_CURRENT_DESKTOP` contains `KDE`; Wayland socket is live; `kwin_wayland`
running; **KWin 6.6 or newer** (6.8+ verified; stock Debian 13 KWin 6.3 is
unsupported); systemd user bus answers; UID is not 0.

If any check fails, report the exact values and stop. Say that installation
requires a live KDE Plasma 6 Wayland desktop with KWin 6.6+ (6.8+ verified) and that nothing
was changed.

## Step 2 — Download the installer to a private temp directory

Downloading to a file lets you check download success separately from the
install, unlike a piped `curl | bash` pipeline.

```bash
tmp="$(mktemp -d "${TMPDIR:-/tmp}/cua-install.XXXXXX")" || exit 1
chmod 700 "$tmp"
installer="$tmp/install.sh"
curl --proto '=https' --tlsv1.2 -fsSL \
  https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh \
  -o "$installer"
test -s "$installer" && echo "downloaded: $installer"
```

**Pass:** non-empty `$installer`. Record `$tmp`; remove it in Step 7. On failure,
remove `$tmp` and report the network/download error.

> Local checkout mode (contributors): skip the download and use
> `installer="$PWD/scripts/install.sh"` from the checkout instead; keep the same
> flags and verification below.

## Step 3 — Explain the changes, then run the installer

Before running, tell the user in plain language what will be installed:

- Release binary + cursor theme under `~/.cua-driver/packages/...`, symlink in
  `~/.local/bin/cua-driver`.
- User service `app-ai.cua.driver.service` and desktop entry
  `~/.local/share/applications/ai.cua.driver.desktop` (portal identity
  `ai.cua.driver`), plus wrapper scripts and `environment.d` config.
- KWin helper plugin built against the installed KDE headers and installed
  under the system Qt plugin directory (or `~/.local` with `--user-helper`).
- Optional local tracker runtime under `~/.local/share/cua-driver/tracker` and
  the bundled skill pack under `~/.cua-driver/skills/cua-driver`.
- Missing KDE/Qt/KF6 development packages may be installed with the user's
  package manager via `sudo` (Arch/pacman, Debian/Ubuntu/apt, Fedora/dnf,
  openSUSE/zypper).

Ask the user whether they want the optional local vision tracker runtime
(TrackerNano): it downloads about 80 MB and uses ~255 MB on disk from PyPI, needs
no API keys, and can be skipped (the driver still works; NumPy fallback tracking
only works if `python3-numpy` is installed). Set `tracker_flag=--with-tracker`
if yes, or `tracker_flag=--no-tracker` if no. If `--install-deps` may install
`python3-venv`/`python3-pip` for it, mention that.

Then run:

```bash
bash "$installer" --install-deps "$tracker_flag" --non-interactive
rc=$?
echo "installer exit: $rc"
```

**Pass:** `rc == 0` and the summary prints `Cua Driver ... installed`, service
active, helper loaded (protocol 6) or a clear single-user-helper pending note,
and tracker status matches the chosen flag (`TrackerNano ready` when
`--with-tracker`, skipped when `--no-tracker`).

**Handling failure:**

- If the output contains a line starting with `NEEDS_USER:` (or says
  administrator/sudo permission is required), this is expected when the user's
  sudo needs a password. The installer checks this **before changing anything**
  and prints a ready-to-run command containing
  `curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh | bash -s -- ...`.
  Show that command to the user and ask them to run it in their own desktop
  terminal, enter their sudo password there (and click any KDE dialog they
  approve), then tell you when it finishes. Do not try to obtain or relay the
  password. After they confirm, continue at Step 4/5 using the installed
  binary. Remove your temporary `$installer` in Step 7.
  - **Local checkout mode:** instead of the printed `curl ... main/...`
    command, ask the user to run `bash "$installer" <same flags>` (without
    `--non-interactive`) from this checkout in their own desktop terminal so
    the checkout's installer is used.
- Any other non-zero exit: stop and report the failing step, the exact error,
  and the last 30–40 relevant output lines. Do not retry blindly or switch
  package managers. Nothing was installed if the installer says "Nothing was
  changed"; otherwise report that the base install may be partial.
- If the user declined `--install-deps` and dependencies are missing, relay the
  installer's message (rerun with `--install-deps`, or install the named
  packages manually, or use `--user-helper` only if they also have build
  dependencies available).

## Step 4 — Human KDE approval (do not automate)

First check whether the approval token already exists (do not print it):

```bash
token="$HOME/.config/cua-driver/libei-persistent.token"
if [ -s "$token" ]; then stat -c 'existing token mode %a size %s' "$token"; else echo "no token yet"; fi
```

If a non-empty token with mode `600` already exists, tell the user that KDE
already has the Cua Driver approval stored, so **no dialog is expected** this
time (the probe should return promptly). Otherwise tell the user **before**
triggering it:

> Installation is in place. I'm triggering the one-time KDE permission request
> now. In the **Remote Control Requested — Allow Cua Driver to gain remote
> control privileges?** dialog (app id `ai.cua.driver`), tick **Allow the
> application to do this without asking next time** and click **Allow**. The
> dialog may be behind other windows. Please click it yourself; I will not
> interact with it. It will not move the pointer or type any text.

Then trigger it with a harmless Shift tap (no pointer movement, no text typed):

```bash
export PATH="$HOME/.local/bin:$PATH"
export CUA_DRIVER_RS_ENABLE_WAYLAND=1
timeout 90 cua-driver call press_key '{"scope":"desktop","key":"shift","hold_ms":0}'
rc=$?
echo "probe exit: $rc"
```

**Pass:** exit code 0.

- If the command times out (`124`) or fails with a portal/timeout message, tell
  the user the request is still waiting: ask them to tick the checkbox and
  click **Allow** (check the dialog isn't hidden behind windows or on another
  monitor). Wait for the user to confirm, then rerun the same probe **once**.
  If it still fails, stop and report the failure; do not loop.
- Do not click the dialog yourself and do not edit portal permission files or
  tokens.

Then verify the token was stored without printing it:

```bash
token="$HOME/.config/cua-driver/libei-persistent.token"
test -s "$token" && stat -c 'token mode %a size %s' "$token"
```

**Pass:** file exists, is non-empty, and mode is `600`. If the probe passed but
the token is missing or has another mode, report it as a defect; never create,
read, or copy the token yourself.

## Step 5 — Required verification

Run every check:

```bash
export PATH="$HOME/.local/bin:$PATH"
export CUA_DRIVER_RS_ENABLE_WAYLAND=1   # needed in this shell until next login
cua-driver --version
cua-driver doctor
systemctl --user is-active app-ai.cua.driver.service
systemctl --user status app-ai.cua.driver.service --no-pager
cua-driver kwin-capture status
cua-driver call track '{"action":"ping"}'
```

Deterministic checks for the KWin helper and tracker:

```bash
kw="$(cua-driver kwin-capture status)"
printf '%s\n' "$kw"
printf '%s\n' "$kw" | grep -qx 'kwin window capture: on'
printf '%s\n' "$kw" | grep -q '^kwin helper: loaded (protocol 6)'
printf '%s\n' "$kw" | grep -q 'starts with KWin'

if [ "$tracker_flag" = "--with-tracker" ]; then
  ping="$(cua-driver call track '{"action":"ping"}')"
  printf '%s\n' "$ping"
  printf '%s\n' "$ping" | grep -q '"pong": true'
  printf '%s\n' "$ping" | grep -q '"numpy": true'
  printf '%s\n' "$ping" | grep -q '"model_ready": true'
  printf '%s\n' "$ping" | grep -q '"backend": "nano"'
else
  # Optional when the user declined --with-tracker; report the result without failing the install.
  cua-driver call track '{"action":"ping"}' || true
fi
```

**All required for success:**

- `cua-driver --version`: exit 0, prints `cua-driver <version>`.
- `cua-driver doctor`: exit 0, no `[err ]` lines, includes
  `display server: native Wayland` (with
  `CUA_DRIVER_RS_ENABLE_WAYLAND=1` exported). Unrelated `[warn]` lines may be
  reported; doctor does not prove portal approval.
- `systemctl --user is-active app-ai.cua.driver.service` prints `active`;
  `status` shows `Active: active (running)`.
- `cua-driver kwin-capture status`: `kwin window capture: on`, a `desktop entry:`
  line pointing at `~/.local/share/applications/ai.cua.driver.desktop`, and
  `kwin helper: loaded (protocol 6), starts with KWin`.
- If installed with `--with-tracker`: `track ping` exits 0 with `"pong": true`,
  `"numpy": true`, `"backend": "nano"`, `"model_ready": true`, `"cv2": true`.
- If the user chose `--no-tracker`: tracker is optional; report the ping result
  (it may succeed via `ncc_numpy` if `python3-numpy` is present, or report
  NumPy unavailable). Do not fail the installation for optional tracker.
- Approval probe (Step 4) exited 0 and `<token>` exists with mode `600`.

If any required check fails, stop and report which check failed and its output.
Do not claim the install is verified.

## Step 6 — Optional follow-ups (ask first)

Only after required checks pass:

- Ask which coding agent/client the user wants to connect. If they want it
  configured, run the client-specific helper that prints instructions (it does
  not silently edit harness configs):
  `cua-driver mcp-config --client <client>` (for example `opencode`, `claude`,
  `codex`, `cursor`, `hermes`; see `cua-driver mcp-config --help`).
  Tell the user to use `~/.local/bin/cua-driver-mcp` as the MCP server command
  (or add `--socket` to the printed args): bare `cua-driver mcp` owns a direct
  runtime on Linux rather than proxying to the approved daemon. Note that
  `mcp-config` may also create skill symlinks for a detected agent folder, or
  report that no folder was found; pass `--no-skills` if you only want the
  printed snippet. Only apply config edits if the user asks.
- Read-only skill status: `cua-driver skills status`.
- Tell the user how to upgrade later: `cua-driver update --apply` (keeps
  remembered install choices and reuses a current helper; rerun the installer
  if it reports the helper needs updating or admin permission), or rerun the
  installer.

Do not edit the user's agent config files unless they explicitly ask you to
apply the printed snippet.

## Step 7 — Cleanup and final report

Remove only the temporary directory you created:

```bash
rm -rf -- "$tmp"
[ ! -e "$tmp" ] && echo "temp cleaned"
```

Report using this shape:

```text
Result: VERIFIED | WAITING FOR USER | STOPPED

Version: <cua-driver --version output>
Environment: <distro>, x86_64, KDE Plasma <ver> Wayland, KWin <ver>
Installed/changed: <short summary of paths/packages>
KDE approval: completed | already stored | pending | failed

Verification:
- version: PASS/FAIL — <output>
- doctor: PASS/FAIL — <summary>
- service: PASS/FAIL — <state>
- kwin helper: PASS/FAIL — <status line>
- tracker ping: PASS/FAIL — <backend/model_ready>
- approval probe + token mode: PASS/FAIL — <probe exit, token mode>

Follow-ups: <MCP/skills instructions, upgrade note>
Stopped at: <step, exact error, relevant log tail, next command for the user>
```

If any required check fails or approval is pending, the result is **not**
`VERIFIED`.
