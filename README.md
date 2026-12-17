# cua-driver-kwin-fixes

Local Linux/KWin fixes for [cua-driver](https://github.com/trycua/cua) (`0.76.5-nightly.20261216`, source tag `nightly-cua-driver-rs-v0.76.5-nightly.20261216.49717383645`, commit `65c84a97cd518173aab66e9f4b4189cd1a353f92`).

This repository contains a single patch, helper scripts, and build/install tooling for running cua-driver on KDE Plasma 6 / KWin 6.8.4 native Wayland. It was developed and verified while fixing a broken Quiz Parampaa (`QP1.swf`, Ruffle 0.8.0) CUA run, but the fixes apply to cua-driver generally.

## Why

- **Polled keyboard input was invisible to Flash/SWF apps.** `QP1.swf` runs at 24 FPS and checks `Key.isDown(...)` once per `onClipEvent(enterFrame)`. cua-driver's libei backend emitted key press and release frames back-to-back with zero hold, so the polled state was already false on the next frame. F11 (host shortcut) and password text fields (event-driven) worked. The fix holds keys down across frames (default 100 ms for `press_key`/`hotkey`, 70 ms per character for key-event `type_text`) and adds configurable `hold_ms` / `key_events`.
- **Desktop-scope `type_text` used `ei_text` input-method commits**, not key events, so it could never satisfy `Key.isDown`. `type_text(..., key_events: true)` (or `hold_ms`) now forces real key events.
- **Mouse clicks were instantaneous too**, and a click could fail to register on SWF buttons that observe button state per frame. A 70 ms click hold plus batch pacing fixes click reliability and speed.
- Also fixed: batch click latency, capped-capture coordinate mapping, desktop JPEG captures, `run_script` desktop capture + an in-script pixel bridge (`cua.captureDesktop`), CLI `move_cursor` real-pointer default, portal token app-id stability, child survival across daemon restarts, and a recording fallback that could write unbounded PNG trajectories.

## Fixes in the patch (`cua-driver-fixes.patch`, 17 files)

| Area | Changes |
| --- | --- |
| Keyboard (`platform-linux/src/wayland/libei.rs`, `wayland/mod.rs`, `tools/press_key.rs`, `tools/hotkey.rs`, `tools/type_text.rs`) | Held key frames with flush + pause; `hold_ms` on `press_key`/`hotkey` (0–5000 ms, default 100); `type_text.key_events` and `hold_ms` (0–500 ms, default 70, forces key-event route); per-character hold in `send_keys`; 8 ms modifier settle; budget accounting; `Cmd::Click` holds 70 ms. |
| Clicks / latency (`tools/click.rs`) | Batched desktop clicks skip the cosmetic agent-cursor arrival wait (`StepPacing::current() == Batched`; respects `CUA_DRIVER_BATCH_PACING=full` and last-step Single). |
| Execution script (`cua-driver-core/src/script_tool.rs`, `prelude.js`) | `get_desktop_state` allowed in `run_script`; `screenshot_out_file` blocked for `get_desktop_state`/`get_window_state` inside scripts; new `capture_desktop` host op + `cua.captureDesktop({max_image_dimension?, region?})` / `cua.decodeBase64()` returning compact RGBA pixel grids with mapping metadata. |
| Captures / coordinates (`tools/get_desktop_state.rs`, `tools/move_cursor.rs`, `core/desktop_capture_scale.rs`, `cua-driver/src/cli.rs`) | `get_desktop_state` supports `screenshot_format: "png"\|"jpeg"` and `screenshot_quality: 1..95`; hybrid capped/native desktop coordinate mapping; `move_cursor` honors `coordinate_frame:"desktop"`; bare one-shot CLI `move_cursor` defaults to desktop scope (real pointer). |
| Recording (`core/recording.rs`) | If `record_video: true` fails to start, abort instead of silently running unbounded per-turn PNG trajectory capture; start new video before finalizing an existing recording. |
| Daemon / portal (`tools/launch_app.rs`, contract inputs/outputs) | Spawned apps get their own session via `setsid()`; optional fields/schema parity; `DesktopStateOutput` validates both PNG and JPEG responses. Use systemd unit `app-<id>.service` + matching desktop file for a stable KDE portal `app_id` and restore-token persistence; `KillMode=process` keeps launched children alive across restarts. |
| Helper scripts (`scripts/`) | Direct `/dev/uinput` and `ydotool` held-key injectors (`uinput_key.py`, `ydotool_key.py`), Qt key probe (`qt_keyprobe.py`), build and staging scripts. |

## Repository layout

```
cua-driver-fixes.patch        # patch against the upstream tag (tracked files only)
scripts/build-from-source.sh  # clone upstream sparse + apply patch + release build
scripts/install.sh            # update/install from this repo's GitHub Releases
scripts/make-release-asset.sh # build cua-driver-rs-<version>-linux-x86_64-binary.tar.gz + SHA256SUMS
scripts/stage_release.sh      # copy built binary into ~/.cua-driver/packages and swap current
scripts/uinput_key.py         # direct /dev/uinput virtual keyboard with explicit hold_ms
scripts/ydotool_key.py        # ydotool wrapper with explicit hold_ms
scripts/qt_keyprobe.py        # minimal PyQt6 key-event logger for verification
systemd/app-ai.cua.driver.service
docs/fix-report.md            # detailed verification report
```

The local working checkout, build `target/`, private backups, raw research notes and upstream source clone are intentionally ignored via `.gitignore`.

## Build

Requirements: Rust toolchain pinned by the upstream checkout (`1.97.1`), `pkg-config`, PipeWire headers (`libpipewire-0.3`, `libspa-0.2`), `clang`/`libclang`, `cmake`, `gcc`, and `cargo`. On KDE, `ffmpeg` is needed at runtime for portal video recording.

```bash
cd ~/src/cua-driver-kwin-fixes
./scripts/build-from-source.sh
```

This does a sparse clone of `trycua/cua` at the exact tag if `./src` is absent, adds the two non-sparse JSON files needed by `cua-telemetry`'s build script, applies `cua-driver-fixes.patch` (or detects it is already applied), and builds:

```bash
cargo build --release --locked -p cua-driver --features portal-input,portal-capture
```

Build features are important:
- use **`--features portal-input,portal-capture`** (both libei input and portal ScreenCast video enabled);
- `--features portal-libei` alone enables platform-linux features but leaves `cua-driver`'s own manifest cfgs false;
- do not use `--all-features` (the `review-trust-root` build guard panics in release).

Verify the built binary:

```bash
./target/release/cua-driver --version
./target/release/cua-driver manifest | python3 -m json.tool | grep -A4 features
# expect portal_capture: true, portal_input: true, wayland_native: true
```

## Install on KDE Plasma 6 / KWin Wayland

```bash
./scripts/stage_release.sh ./target/release/cua-driver
```

The stage script copies the binary plus `cua-cursor-theme`/`wayland-helper` from the current release into `~/.cua-driver/packages/releases/0.76.5-nightly.20261217.3-x86_64-unknown-linux-gnu/` and atomically repoints `~/.cua-driver/packages/current`.

For daemon persistence and KDE portal token stability, use a systemd user unit named `app-ai.cua.driver.service` matching `~/.local/share/applications/ai.cua.driver.desktop` (`Name=Cua Driver`):

```bash
mkdir -p ~/.config/systemd/user
cp systemd/app-ai.cua.driver.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now app-ai.cua.driver.service
```

The unit includes `KillMode=process` and `TimeoutStopSec=5` so restarting the daemon does not signal apps it launched. The desktop file should contain at least:

```ini
[Desktop Entry]
Type=Application
Name=Cua Driver
Exec=/home/USER/.cua-driver/packages/current/cua-driver serve
NoDisplay=true
X-KDE-Wayland-Interfaces=org_kde_plasma_window_management,org_kde_kwin_keystate
X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2
```

On the first input under a new portal `app_id`, KDE shows **"Remote Control Requested — Allow Cua Driver to gain remote control privileges?"**; tick "Allow the application to do this without asking next time" and choose Allow once. The restore token in `~/.config/cua-driver/libei-persistent.token` is then scoped to `ai.cua.driver` and survives future restarts of the same unit without a prompt. Starting the daemon from a terminal instead gives it `app_id=org.kde.konsole` and will not match that token.

> The patched build reports its own release version (`0.76.5-nightly.20261217.3` in the latest release) and its `check-update` / `update --apply` paths point at `towgenik/cua-driver-kwin-fixes` rather than `trycua/cua`. See **Updating** below.

## Updating

`cua-driver check-update` and `cua-driver update --apply` are patched to update from this repository:

- **Release discovery:** `https://api.github.com/repos/towgenik/cua-driver-kwin-fixes/releases` (and the repo's releases.atom feed). Use the saved channel (`nightly` or `stable`); nightly tags follow `nightly-cua-driver-rs-v<X.Y.Z>-nightly.YYYYMMDD.N`, stable tags follow `cua-driver-rs-v<X.Y.Z>`.
- **Installer:** `https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh` (fetched and piped to bash by `update --apply` with `CUA_DRIVER_RS_VERSION=<version>`).
- **Release assets:** `cua-driver-rs-<version>-linux-x86_64-binary.tar.gz` containing `cua-driver`, `cua-cursor-theme`, and `wayland-helper/`, plus `SHA256SUMS`.
- The custom installer verifies `SHA256SUMS`, stages into `~/.cua-driver/packages/releases/<version>-<target>/`, atomically swaps `~/.cua-driver/packages/current`, links `~/.local/bin/cua-driver`, and restarts an active `app-ai.cua.driver.service` (or `cua-driver.service`) user unit. `KillMode=process` keeps launched apps such as Ruffle alive across the restart.

```bash
cua-driver check-update --no-cache     # checks towgenik/cua-driver-kwin-fixes releases
cua-driver update --apply              # downloads, verifies, installs, and restarts the unit
```

To publish a new release of the custom driver:

```bash
./scripts/build-from-source.sh
./scripts/make-release-asset.sh ./target/release/cua-driver <version> /tmp/cua-release
TAG="nightly-cua-driver-rs-v<version>"   # or cua-driver-rs-v<version> for stable
gh release create "$TAG" /tmp/cua-release --repo towgenik/cua-driver-kwin-fixes \
  --title "cua-driver <version> (KWin fixes)" --prerelease
```

The tag's version must be greater than the installed binary's `--version` for `check-update` to report an update.

## Usage examples

```bash
# Hold a key across frames (e.g. Flash polled Key.isDown)
cua-driver call press_key '{"scope":"desktop","key":"s"}'
cua-driver call press_key '{"scope":"desktop","key":"s","hold_ms":250}'

# Hold a chord, e.g. Shift+6 for a few seconds
cua-driver call hotkey '{"scope":"desktop","keys":["shift","6"],"hold_ms":3000}'

# Type real key events (not ei_text commits), 70 ms per character by default
cua-driver call type_text '{"scope":"desktop","text":"one","key_events":true}'
cua-driver call type_text '{"scope":"desktop","text":"one","hold_ms":120}'

# Desktop screenshot as JPEG, downscaled
cua-driver call get_desktop_state '{"max_image_dimension":960,"screenshot_format":"jpeg","screenshot_quality":60,"screenshot_out_file":"/tmp/screen.jpg"}'

# Bare one-shot CLI move_cursor moves the real pointer (pass scope:"window" for overlay only)
cua-driver call move_cursor '{"x":1500,"y":1000}'

# In-script desktop capture + RGBA decode (no large PNG attached to the result)
cua-driver call run_script '{"script":"const c=await cua.captureDesktop({max_image_dimension:480,region:{x:50,y:80,width:100,height:60}}); const px=cua.decodeBase64(c.pixels_b64); return {w:c.width,h:c.height,bytes:px.length};"}'
```

- Use `run_steps`/`run_script` with desktop-scope actions for timed sequences; batched desktop clicks cost ~150 ms each on this laptop (vs ~0.8–2 s for a direct click with cursor glide), and tiny drags cost ~90 ms.
- `scope:"desktop"` desktop input requires the target window to be focused (`~/.local/bin/cua-kwin focus --pid <pid>` or a prior click).
- On KWin, window-scoped `move_cursor` is overlay-only; use desktop-scope `move_cursor` for real hover and wait ~250 ms before capturing hover-only UI.
- Helper fallbacks when portal/libei is unavailable:
  ```bash
  ./scripts/uinput_key.py --text one --hold-ms 120 --gap-ms 80
  ./scripts/uinput_key.py --combo shift+6 --hold-ms 150
  ./scripts/uinput_key.py --hold a --hold-ms 1500
  ./scripts/ydotool_key.py --text one --hold-ms 100
  ```

## Verification highlights

- Live Ruffle `QP1.swf` on KWin Wayland: direct `/dev/uinput` held `one` (120 ms each) advanced Level 66 → 67 with 3 hearts.
- Patched cua-driver: recovered via password `fifty2` → Level 52, solved it → Level 53; `press_key(scope:"desktop", key:"s")` with default 100 ms hold advanced Level 53 → 54 with 3 hearts.
- 70 ms held `click` registered on a Flash button; a 12 ms instant click previously only hovered. Scripted desktop clicks dropped from ~1.4 s to ~150 ms; 10 scripted drags averaged ~90 ms.
- `run_script` `get_desktop_state` returned 853×960 `image/jpeg`, `captureDesktop` returned exact 100×60 RGBA data, invalid regions were refused, and `screenshot_out_file` was blocked inside scripts.
- After `max_image_dimension:960`: native `(1020,1482)` stayed native; inside-cap `(100,100)` mapped to `(225,225)`.
- Portal token persisted silently across systemd unit restarts after the one-time "Cua Driver" approval; Ruffle survived the daemon cutover (old manual daemon stopped + unit restarts).

See `docs/fix-report.md` for the full verification matrix and remaining caveats.

## Credits / license

Patches apply to [trycua/cua](https://github.com/trycua/cua) (cua-driver is MIT licensed). Quiz Parampaa (`QP1.swf`) and Ruffle are not part of this repository. Helper scripts are provided as-is for Linux input testing.
