# cua-driver-kwin-fixes

Local Linux/KWin fixes for [cua-driver](https://github.com/trycua/cua) (`0.76.5-nightly.20261216`, source tag `nightly-cua-driver-rs-v0.76.5-nightly.20261216.49717383645`, commit `65c84a97cd518173aab66e9f4b4189cd1a353f92`).

This repository contains a single patch, helper scripts, and build/install tooling for running cua-driver on KDE Plasma 6 / KWin 6.6+ native Wayland (6.8+ verified). It was developed and verified while fixing a broken Quiz Parampaa (`QP1.swf`, Ruffle 0.8.0) CUA run, and also adds KWin background input/capture, action verification, runtime decisions, and local tracking.

## Install on KDE Plasma 6

Run this in a terminal inside your logged-in KDE Plasma 6 Wayland desktop (x86_64, KWin 6.6+; 6.8+ verified):

```bash
curl -fsSL https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh | bash
```

The installer checks the live session, downloads and verifies the release tarball, installs the driver into `~/.cua-driver` with the systemd user service and KDE portal desktop identity, builds/installs the matching KWin target helper against your installed KDE headers, installs the bundled skill pack, and optionally installs the local OpenCV TrackerNano runtime.

- **Full human guide** (requirements, flags, the one-time KDE "Remote Control Requested" approval, verification, upgrade, uninstall, troubleshooting): [INSTALL.md](INSTALL.md)
- **Install with an AI agent**: paste the short prompt from [INSTALL.md → Install with an AI agent](INSTALL.md#install-with-an-ai-agent); the agent follows [AGENT_INSTALL.md](AGENT_INSTALL.md).
- **Upgrade**: `cua-driver update --apply` (or rerun the installer — it also refreshes the helper/wrappers after KWin changes).
- **Contribute / build from source**: [CONTRIBUTING.md](CONTRIBUTING.md) (`make setup`, `make build`, `make test`, `make patch`, `make verify-patch`).

## Why

- **Polled keyboard input was invisible to Flash/SWF apps.** `QP1.swf` runs at 24 FPS and checks `Key.isDown(...)` once per `onClipEvent(enterFrame)`. cua-driver's libei backend emitted key press and release frames back-to-back with zero hold, so the polled state was already false on the next frame. F11 (host shortcut) and password text fields (event-driven) worked. The fix holds keys down across frames (default 100 ms for `press_key`/`hotkey`, 70 ms per character for key-event `type_text`) and adds configurable `hold_ms` / `key_events`.
- **Desktop-scope `type_text` used `ei_text` input-method commits**, not key events, so it could never satisfy `Key.isDown`. `type_text(..., key_events: true)` (or `hold_ms`) now forces real key events.
- **Mouse clicks were instantaneous too**, and a click could fail to register on SWF buttons that observe button state per frame. A 70 ms click hold plus batch pacing fixes click reliability and speed.
- Also fixed: batch click latency, capped-capture coordinate mapping, desktop JPEG captures, `run_script` desktop capture + an in-script pixel bridge (`cua.captureDesktop`), CLI `move_cursor` real-pointer default, portal token app-id stability, child survival across daemon restarts, and a recording fallback that could write unbounded PNG trajectories.

### Fresh-run usability fixes (2026-12-17 follow-up report)

- **`captureDesktop()` no longer poisons desktop coordinates.** The in-script capture bridge suspends the session's capped-screenshot coordinate mapping instead of recording its own downscaled frame; a native desktop click at `(100,100)` after `cua.captureDesktop()` stays at `(100,100)`. Direct `get_desktop_state` calls keep their documented capped-image mapping.
- **True simultaneous key holds.** New `key_down` / `key_up` desktop-scope tools (with `cua.keyDown`, `cua.keyUp`, `cua.releaseKeys`, and hold-aware `cua.pressKey`) let scripts hold `A` + `W` together or press `W` while `A` stays down. Holds bypass the serialized desktop lane, auto-release after `max_hold_ms` (default 30 s), release on session end, and scripts release keys they pressed on success, error, or timeout.
- **`hold_ms` contract matches runtime.** `press_key`/`hotkey` accept and advertise `0..30000` ms consistently (previously schema 5000, runtime silently clamped 5000 while accepting 6500); budgets include the hold and out-of-range values are rejected explicitly. `press_key`/`hotkey`/`type_text` now reject out-of-range holds instead of silently clamping where avoidable.
- **Native-region, low-overhead capture inside scripts.** `cua.captureRegion({region?, max_image_dimension?, pixel_format?})` crops uncapped desktop-action-frame pixels at native resolution (a requested ROI can optionally be resized; the whole desktop is never downscaled), returns raw pixels as a QuickJS `ArrayBuffer` (`rgb` default, `rgba`, or `gray`) with `origin_x/y`, `frame_width/height`, `source_width/height`, `scale_x/y`, `channels`, `stride`, and `monitors`. `cua.decodeCapture`, `cua.pixels.toDesktop`, `cua.pixels.colorMask`, `cua.pixels.connectedComponents`, and `cua.pixels.findBlobs` remove the base64/heuristic boilerplate.
- **Coordinate geometry is explicit.** `get_desktop_state` and `captureDesktop` now report `monitors` (name, logical size, scale, `frame_x/frame_y`), per-axis `frame_scale_x/y`, and the original uncapped dimensions; the 1920×2160 workspace on this host is two stacked 1920×1080 monitors (`HDMI-A-2` at `(0,0)`, `eDP-1` at `(0,1080)`), not a scale bug.
- **Fast CLI script workflow.** `cua-driver call run_script --script-file <path|-> [--timeout-ms N] [--max-calls N] [--session LABEL]` runs a whole JavaScript automation/watcher in one daemon roundtrip instead of spawning a CLI process per click. `--session` now applies to all `call`/shorthand forms (persistent snapshots across CLI calls), and CLI coordinate calls auto-capture once if `screenshot_context_missing` is returned (`--no-auto-snapshot` opts out); telemetry-disabled runs skip the wrapper child process.
- **Rollover/hover and click reliability.** `Cmd::Click` sends pointer arrival and button press in separate EIS frames with a 20 ms pre-press dwell (matching drag), `move_cursor` honors `dwell_ms` on Wayland desktop scope, and `cua.hover()` / `cua.clickAt()` provide outside→inside transitions, dwell, cycles, and micro-drag fallback helpers.
- **Honest degraded accessibility reads.** When no AT-SPI app registration exists (Ruffle/SWF and other custom-drawn apps), `get_window_state` no longer retries the same missing lookup four times or fabricates/publishes a fake `[0]` window token; the text header and structured `degraded_reason` explain that only screenshot/window metadata is available and point to `include_accessibility_tree:false`.
- **Proof-video helper.** `scripts/transcode-proof.sh` replaces the ad-hoc FFmpeg pipeline: keyframe-exact parallel chunks, chunk-offset HUD timer, stacked labels, crop/scale, final-frame hold, CRF retries from raw for a byte cap, atomic output, cleanup, and verification. See `docs/proof-video-workflow.md`.

## Fixes in the patch (`cua-driver-fixes.patch`)

| Area | Changes |
| --- | --- |
| Keyboard (`platform-linux/src/wayland/libei.rs`, `wayland/mod.rs`, `tools/press_key.rs`, `tools/hotkey.rs`, `tools/type_text.rs`) | Held key frames with flush + pause; `hold_ms` on `press_key`/`hotkey` (0–30000 ms, default 100); `type_text.key_events` and `hold_ms` (0–500 ms, default 70, forces key-event route); per-character hold in `send_keys`; 8 ms modifier settle; approach-pixel motion frame for hover updates; budget accounting; `Cmd::Click` holds 70 ms. |
| Clicks / latency (`tools/click.rs`) | Direct and batched desktop clicks skip the ~620 ms cosmetic cursor-glide arrival wait by default (`wait_for_cursor:true` opts in); batch pacing and last-step Single respect `CUA_DRIVER_BATCH_PACING=full`; coordinate quantization uses `floor` (pixel-column convention) for thin strokes; desktop-frame window mapping works on KWin synthetic IDs. |
| Runtime decision/tracking layer (`core/decision/`, `core/agent_runtime/`, `core/agent_tools.rs`, `core/raw_capture.rs`, `platform-linux/src/raw_capture_provider.rs`) | OpenCode Go System One / OpenAI Decisions client with runtime KWallet key, fixed origin, exact endpoint/model allowlist (`jev-1.16` default + LTS; box-capable on System One; EOL `jev-1.14` refused), key scrubbing, EXIF-upright baseline JPEG/PNG image prep (280–1568 px) with source-box transform metadata, strict typed-answer validation, auto box+noul pairing; one-call auto-capturing `decide` with `target`/`present`/`ask`+`choices` shorthands, `capture_gate`, `track` (persistent local Python sidecar: OpenCV TrackerNano when configured/discovered, NumPy NCC fallback, score/NCC/size/innovation gates, frozen/blank coasting to requery, velocity lead, session-scoped ids, out-of-frame click refusal), `stream_actions`, `auto_click` non-vision-first router with degraded-tree cache and box-capable model choice; `cua.captureGate`/`waitForChange`/`decide`/`track`/`streamActions`/`autoClick`/`uniqueSession` helpers. See `docs/runtime-decision-layer.md` and skill `DECISION.md`. |
| KWin background target input + action verification (`kwin-target-helper` protocol 6, `platform-linux/src/wayland/kwin_input.rs`) | In-process KWin effect posts `wl_pointer`/`wl_keyboard` directly to a target client's existing Wayland resources (no activation, no real pointer/seat changes; native Wayland + Xwayland), supports concurrent independent streams across clients, adds background hover/held hover stream and relative-pointer motion, and a whole-frame exposure query (`GetWindowExposureRect`) enabling live compositor `get_window_state` capture for fully exposed windows with isolated fallback. Protocol 6 adds a highlighted target-window border: KWin's native `OutlinedBorderItem` is parented to the controlled window's scene item, so it follows moves/resizes/stacking with zero polling, is covered by higher windows, hides with minimize/off-desktop/activity/lock, clears on desktop actions/session end, and never changes focus or input. Reports per-window surface-commit/geometry activity as generic `observed_change`/`observation` (not proof of causation; none -> `suspected_noop`) and hides the pinned agent-cursor overlay when the target window is covered/not exposed (`GetWindowExposure`). Helper discovery is briefly cached to remove repeated gdbus probes. Pairs with a core retry guard (`repeat.retry_blocked`, third identical no-activity action refused as `repeated_unconfirmed_action`; confirmed results or observed activity reset it so repeated repainting inputs stay usable). CLI `--session` now applies to all call forms, anonymous coordinate calls auto-snapshot on missing context, and `track init` accepts an exact capture-gate ring `capture_id` with capture-completion timestamps. `jev-1.16` default; empty/degraded AT-SPI tree outputs name `auto_click`/`decide` fallbacks. |
| Script/capture limits | `run_script` source 16 MiB, QuickJS heap 256 MiB default (64 MiB–1 GiB operator config/env), serialized result cap 16 MiB, concurrency gate default 2; MCP HTTP body 64 MiB; CLI bounded script reads; nested driver refusal codes (`refusal.code`) preserved into script errors. |
| MCP proxy compatibility / sessions | Proxy accepts newer/unknown daemon output schemas dynamically; daemon withholds `output_schema` from legacy proxies unless `list` opts in with `include_output_schema:true`; `session_ended` refusals carry reason/can_restart/session and correct hints, SdkAdapter mirror poisoning fixed, daemon early guard annotated, CLI prints stderr failure + screenshot-not-written warnings. |
| Execution script (`cua-driver-core/src/script_tool.rs`, `prelude.js`) | `get_desktop_state` allowed in `run_script`; `screenshot_out_file` blocked for `get_desktop_state`/`get_window_state` inside scripts; new `capture_desktop` host op + `cua.captureDesktop({max_image_dimension?, region?})` / `cua.decodeBase64()` returning compact RGBA pixel grids with mapping metadata. |
| Captures / coordinates (`tools/get_desktop_state.rs`, `tools/move_cursor.rs`, `core/desktop_capture_scale.rs`, `cua-driver/src/cli.rs`) | `get_desktop_state` supports `screenshot_format: "png"\|"jpeg"` and `screenshot_quality: 1..95`; hybrid capped/native desktop coordinate mapping; `move_cursor` honors `coordinate_frame:"desktop"`; bare one-shot CLI `move_cursor` defaults to desktop scope (real pointer). |
| Recording (`core/recording.rs`) | If `record_video: true` fails to start, abort instead of silently running unbounded per-turn PNG trajectory capture; start new video before finalizing an existing recording. |
| Daemon / portal (`tools/launch_app.rs`, contract inputs/outputs) | Spawned apps get their own session via `setsid()`; optional fields/schema parity; `DesktopStateOutput` validates both PNG and JPEG responses. Use systemd unit `app-<id>.service` + matching desktop file for a stable KDE portal `app_id` and restore-token persistence; `KillMode=process` keeps launched children alive across restarts. |
| Fresh-run usability fixes (`script_tool.rs`, `prelude.js`, `engine.rs`, `tools/key_down.rs`, `tools/key_up.rs`, `libei.rs`, `get_desktop_state.rs`, `logical_layout.rs`, `get_window_state.rs`, `atspi/mod.rs`, `cli.rs`, etc.) | Cap-record suppression for in-script captures; `captureRegion` binary bridge + pixel helpers; monitor/per-axis geometry metadata; `key_down`/`key_up` + prelude helpers and cleanup; consistent `hold_ms` 0–30000 validation/budgets; click frame separation + hover/clickAt helpers; honest AT-SPI degraded reads, no fake token, no 4× retry; CLI `--script-file` for `run_script`; regression tests. |
| Helper scripts (`scripts/`) | Direct `/dev/uinput` and `ydotool` held-key injectors (`uinput_key.py`, `ydotool_key.py`), Qt key probe (`qt_keyprobe.py`), build and staging scripts, and `transcode-proof.sh` (parallel keyframe-sampled proof transcoder with timer/labels/size retries/verification). |

## Repository layout

```
INSTALL.md                    # human install / approval / verify / upgrade / uninstall / troubleshooting guide
AGENT_INSTALL.md              # runbook for a coding agent installing for a user
CONTRIBUTING.md               # dev setup, build, test, patch workflow, release checklist
Makefile                      # convenience targets: setup, build, test, patch, verify-patch, release-asset, helper
cua-driver-fixes.patch        # patch against the pinned upstream tag (tracked source of truth for upstream changes)
scripts/install.sh            # full KDE install/update/uninstall script (release tarball + helper + service + tracker + skills)
scripts/make-release-asset.sh # build the self-contained deterministic release tarball + SHA256SUMS
scripts/build-from-source.sh  # clone upstream sparse + apply patch + release build (cua-driver + cua-cursor-theme)
scripts/dev-setup.sh          # install Linux build prerequisites + Rust 1.97.1
scripts/test.sh               # deterministic Rust test matrix + shell/python syntax checks
scripts/update-patch.sh       # regenerate cua-driver-fixes.patch from src/ (temp index/objects)
scripts/verify-patch.sh       # reverse/forward apply + byte/mode compare against pristine upstream
scripts/stage_release.sh      # stage a locally built binary into ~/.cua-driver/packages + swap current
scripts/uinput_key.py         # direct /dev/uinput virtual keyboard with explicit hold_ms
scripts/ydotool_key.py        # ydotool wrapper with explicit hold_ms
scripts/qt_keyprobe.py        # minimal PyQt6 key-event logger for verification
scripts/transcode-proof.sh    # parallel keyframe-sampled proof transcoder with HUD timer/labels
systemd/                      # user unit + daemon/MCP wrappers + environment.d config templates
assets/tracker-models/        # official NanoTrackV2 ONNX weights + Apache-2.0 LICENSE/NOTICE
docs/fix-report.md            # detailed verification report (initial fix round)
docs/fix-report-fresh-run-2026-12-17.md  # verification report for fresh-run usability fixes
docs/runtime-decision-layer.md # System One/Decisions, capture gate, tracker, streaming, auto_click, benchmarks & usage
docs/proof-video-workflow.md  # OBS stop hygiene, proof crop/timer/size workflow
```

The local working checkout, build `target/`, private backups, raw research notes and upstream source clone are intentionally ignored via `.gitignore`.

## Build (contributors)

The quickest route is `./scripts/dev-setup.sh` (or `make setup`; add `--with-helper` / `make setup HELPER=1` for the KWin/Qt/KF6 helper dev packages) followed by `./scripts/build-from-source.sh` (or `make build`). Full contributor workflow, test matrix, patch regeneration, and release checklist live in [CONTRIBUTING.md](CONTRIBUTING.md).

Requirements: Rust toolchain pinned by the upstream checkout (`1.97.1`), `pkg-config`, PipeWire headers (`libpipewire-0.3`, `libspa-0.2`), `clang`/`libclang`, `cmake`, `gcc`, and `cargo`. On KDE, `ffmpeg` is needed at runtime for portal video recording.

```bash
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

Verify the built binaries (`cua-cursor-theme` is built alongside `cua-driver`):

```bash
./target/release/cua-driver --version
./target/release/cua-driver manifest | python3 -m json.tool | grep -A4 features
# expect portal_capture: true, portal_input: true, wayland_native: true
test -x ./target/release/cua-cursor-theme && echo "cursor theme built"
```

## Manual / developer install

End users should use the one-command installer and [INSTALL.md](INSTALL.md). For a locally built binary from `src/` (or when developing the helper/docs):

```bash
./scripts/stage_release.sh ./target/release/cua-driver
```

The stage script copies the binary into `~/.cua-driver/packages/releases/<version>-<target>/` (copying `cua-cursor-theme`/`wayland-helper` from the current release) and atomically repoints `~/.cua-driver/packages/current`. It requires an existing installation (`scripts/install.sh` for first-time setup) and refuses accidental downgrades. It does not install wrappers, the systemd unit, desktop entry, KWin helper, tracker, or skills; use `scripts/install.sh` (or `--local-asset` with a release tarball) for a complete setup.

Developer notes for the KDE integration:

- The systemd user unit is `systemd/app-ai.cua.driver.service` (`ExecStart=%h/.local/bin/cua-driver-serve`), paired with the desktop entry `~/.local/share/applications/ai.cua.driver.desktop` (`Name=Cua Driver`). Together they give the daemon KDE portal app id `ai.cua.driver`, so the one-time **"Remote Control Requested — Allow Cua Driver to gain remote control privileges?"** approval survives restarts (`~/.config/cua-driver/libei-persistent.token`, mode 0600). Never launch `cua-driver serve` manually from a terminal for normal use — it gets the terminal's portal app id (for example `org.kde.konsole`) and will prompt again.
- `systemd/cua-driver-serve` and `systemd/cua-driver-env.sh` are the session-aware wrappers that recover `WAYLAND_DISPLAY`/`DISPLAY`/`XAUTHORITY` from the running KWin.
- Build/install the helper locally without root: `CUA_KWIN_HELPER_NO_SWITCH=1 src/libs/cua-driver/kwin-target-helper/build-local.sh` then `cua-driver kwin-capture on`; system-wide default is handled by `scripts/install.sh`. Rebuild after KWin/Qt upgrades and log out/in if KWin keeps the old plugin mapped.
- The installer's `scripts/install.sh --uninstall [--purge]` removes integration and optionally user data; `make helper`/`make helper-test` cover helper development.

> The patched build reports its own release version (`0.76.5-nightly.20261220.5` in the latest release) and its `check-update` / `update --apply` paths point at `towgenik/cua-driver-kwin-fixes` rather than `trycua/cua`. See **Updating** below and [INSTALL.md](INSTALL.md#upgrade).

## Updating

Users can upgrade with `cua-driver update --apply` (or by rerunning the installer for a full refresh); see [INSTALL.md → Upgrade](INSTALL.md#upgrade). `cua-driver check-update` and `cua-driver update --apply` are patched to update from this repository:

- **Release discovery:** `https://api.github.com/repos/towgenik/cua-driver-kwin-fixes/releases` (and the repo's releases.atom feed). Use the saved channel (`nightly` or `stable`); nightly tags follow `nightly-cua-driver-rs-v<X.Y.Z>-nightly.YYYYMMDD.N`, stable tags follow `cua-driver-rs-v<X.Y.Z>`. Fresh installs default to `nightly` (file `~/.cua-driver/release-channel`) because this fork currently publishes nightly releases.
- **Installer:** `https://raw.githubusercontent.com/towgenik/cua-driver-kwin-fixes/main/scripts/install.sh` (fetched and piped to bash by `update --apply` with `CUA_DRIVER_RS_VERSION=<version>` and `CUA_DRIVER_INSTALL_CHANNEL=update_apply`).
- **Release assets:** `cua-driver-rs-<version>-linux-x86_64-binary.tar.gz` containing `cua-driver`, `cua-cursor-theme`, `wayland-helper/`, `kwin-target-helper/` (sources), `skills/cua-driver/`, `tracker/models/` (official NanoTrackV2 + LICENSE/NOTICE), `systemd/`, `release.json`, plus `SHA256SUMS`.
- The installer verifies `SHA256SUMS`, stages atomically into `~/.cua-driver/packages/releases/<version>-<target>/`, swaps `~/.cua-driver/packages/current`, links `~/.local/bin/cua-driver`, refreshes wrappers/unit/desktop/skills/tracker models, restarts an active `app-ai.cua.driver.service`, and reuses a matching KWin helper (source/KWin stamp) or builds/installs it against the installed headers. Remembered install choices (`--user-helper`, `--no-service`, `--no-skills`, `--no-tracker`) are persisted in `~/.cua-driver/install-options` and reused by `update --apply`. Under `update --apply` it never prompts; if helper build dependencies are missing or a system plugin write lacks administrator permission, it updates the driver/core and prints a note to rerun the installer. `KillMode=process` keeps launched apps such as Ruffle alive across restarts.

```bash
cua-driver check-update --no-cache     # checks towgenik/cua-driver-kwin-fixes releases
cua-driver update --apply              # downloads, verifies, installs, and restarts the unit
```

To publish a new release of the custom driver (full checklist in [CONTRIBUTING.md](CONTRIBUTING.md#versioning-and-releases-maintainers)):

```bash
make build
make release-asset
VERSION="$(cat src/libs/cua-driver/rust/VERSION)"
TAG="nightly-cua-driver-rs-v${VERSION}"
gh release create "$TAG" target/release-asset/* \
  --repo towgenik/cua-driver-kwin-fixes \
  --title "cua-driver ${VERSION} (KWin fixes)" --prerelease
# For a plain X.Y.Z stable build, use tag cua-driver-rs-v${VERSION} and omit --prerelease.
```

Push `main` before publishing; `update --apply` fetches the installer from `main`. The tag's version must be greater than the installed binary's `--version` for `check-update` to report an update. `make release-asset` cleans `target/release-asset` and builds a reproducible tarball (`SHA256SUMS` included).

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

# In-script desktop capture + RGBA decode (no large PNG attached to the result; does not change desktop coordinate mapping)
cua-driver call run_script '{"script":"const c=await cua.captureDesktop({max_image_dimension:480,region:{x:50,y:80,width:100,height:60}}); const px=cua.decodeBase64(c.pixels_b64); return {w:c.width,h:c.height,bytes:px.length};"}'

# Native-resolution in-script region capture (desktop action-frame coordinates, raw ArrayBuffer RGB)
cua-driver call run_script '{"script":"const s=await cua.captureRegion({region:{x:560,y:1292,width:800,height:628}}); const blobs=cua.pixels.findBlobs(s,{rMin:200,rMax:255,gMin:35,gMax:150,bMin:35,bMax:160,rMinusGMin:70,minArea:4}); return {w:s.width,h:s.height,blobs:blobs.map(b=>cua.pixels.toDesktop(s,b.cx,b.cy))};"}'

# Simultaneous A+W hold inside one script (desktop-scope focused surface)
cua-driver call run_script '{"script":"await cua.keyDown(\"a\"); await cua.keyDown(\"w\"); await cua.sleep(400); await cua.keyUp(\"w\"); await cua.keyUp(\"a\"); return \"ok\";"}'

# Long / crisp hold accepted and held for the full duration
cua-driver call hotkey '{"scope":"desktop","keys":["shift","6"],"hold_ms":6500}'

# Runtime helpers inside run_script (waitForChange/decide/captureGate/track/streamActions/autoClick)
cua-driver call run_script '{"script":"const shot=await cua.captureGate({region:{x:560,y:212,width:800,height:628},mode:\"frame\"}); return {id:shot.capture_id,w:shot.current.width};"}'

# Run a JavaScript watcher/automation from a file in one daemon roundtrip
cua-driver call run_script --script-file solve.js --timeout-ms 60000

# Screenshot-only window read for custom-drawn apps (skips the AT-SPI walk)
cua-driver call get_window_state '{"pid":2068307,"window_id":3758096388,"include_accessibility_tree":false,"screenshot_out_file":"/tmp/ruffle.png"}'
```

- Use `run_steps`/`run_script` with desktop-scope actions for timed sequences; batched desktop clicks cost ~150 ms each on this laptop (vs ~0.8–2 s for a direct click with cursor glide), and tiny drags cost ~90 ms.
- `scope:"desktop"` desktop input requires the target window to be focused (`~/.local/bin/cua-kwin focus --pid <pid>` or a prior click).
- On KWin with the protocol-6 helper, window-scoped `move_cursor` (`pid`+`window_id`) now delivers real background hover (`hover_delivered:true`, `path:"kwin_target"`) and holds the synthetic hover stream until the next KWin action/move; pass `dwell_ms` when the app repaints hover state asynchronously and read `get_window_state` after. On older helpers or other compositors it remains overlay-only—use desktop-scope `move_cursor` with ~250 ms settle before hover-only captures. Helper discovery is cached briefly, so normal KWin clicks no longer pay repeated `gdbus` probes. The same protocol-6 helper draws a 3 px session-colored highlight border inside the frame of the window the session is controlling: a native KWin `OutlinedBorderItem` scene child that follows moves/resizes/stacking, is covered by higher windows, hides with minimize/off-desktop/activity/lock, clears on desktop actions or session end, and never changes focus, activation or input. It appears in composited captures (including live `get_window_state` and inside-frame `CaptureWindow`); `--no-overlay` disables it. Run `cua-driver kwin-capture on` after updating the helper to migrate p5→p6.
- Helper fallbacks when portal/libei is unavailable:
  ```bash
  ./scripts/uinput_key.py --text one --hold-ms 120 --gap-ms 80
  ./scripts/uinput_key.py --combo shift+6 --hold-ms 150
  ./scripts/uinput_key.py --hold a --hold-ms 1500
  ./scripts/ydotool_key.py --text one --hold-ms 100
  ```

## Runtime decision and local tracking

The daemon-side runtime (no chat LLM) exposes:

| Tool | Purpose |
| --- | --- |
| `decide` | One-call visual question / target decision: auto-captures the desktop when no image is given and returns compact typed JSON (no screenshot in agent context). Shorthands `target`, `present`, `ask`+`choices`, or full `questions` map (`choice`, `score`, `noul`/`predicate`, `box` + paired presence). Default and LTS `jev-1.16` native System One (only box-capable model; `jev-1.14` is EOL and refused; plus `gemini-decision-1`, `gemini-decision-2`, `gpt-6-luna-decision`). API key is read only from KDE KWallet at runtime. |
| `capture_gate` | Raw in-daemon frame ring + `change`/`stable`/`frame` gate with session `capture_id` freshness; optional trigger PNG. Tight ROI is milliseconds. |
| `track` | Detect-once local CPU tracking (`init`/`update`/`predict`/`run`/`status`/`stop`/`ping`/`list`) with persistent sidecar (OpenCV `TrackerNano` when cv2+weights are configured/discovered, else NumPy NCC), score/NCC/size/innovation gates, frozen/blank coasting to `requery_needed`, velocity lead, optional click. Never `TrackerVit`. |
| `stream_actions` | Paced, optionally gated safe action sequence (up to 500 steps, 60 s/step delay, 10 min budget) in one call with per-step results/observe and error status. |
| `auto_click` | Non-vision-first click router: explicit element token → browser DOM ref → AT-SPI role/name/text lookup → one visual `decide` box+presence fallback; `dry_run` supported. |

All five are available inside `run_script` as `cua.captureGate()`, `cua.waitForChange()`, `cua.decide()`, `cua.track()`, `cua.streamActions()`, and `cua.autoClick()` (plus `cua.uniqueSession(prefix)`).

- **Benchmark:** 2026-12-19 run 366/366 calls, all four models then allowed
  100% on choice/score/noul; `jev-1.14` box 14/14 paired presence+valid boxes
  (IoU 0.787). 2026-12-20 `jev-1.16` probe: same schema on both endpoints,
  box+noul on System One, inline+assets images on both, HTTP 400 for box on
  Decisions, ~369 ms System One / ~385 ms Decisions median for image+box+choice,
  ~half the list cost of 1.14. `jev-1.16` is the default, LTS model and the
  only box-capable model; `jev-1.14` is end-of-life and refused.
- **Config (non-secret):** env `CUA_DRIVER_DECISION_MODEL`,
  `CUA_DRIVER_DECISION_ENDPOINT` (`systemone`|`openai_decisions`),
  `CUA_DRIVER_DECISION_TIMEOUT_MS`, `CUA_DRIVER_DECISION_CONNECT_TIMEOUT_MS`, or
  matching `~/.cua-driver/config.json` keys `decision_model`, `decision_endpoint`,
  `decision_timeout_ms`, `decision_connect_timeout_ms`; per-call `model`/`endpoint`
  override. Tracker: `CUA_TRACKER_PYTHON`, `CUA_TRACKER_MODELS_DIR`,
  `CUA_TRACKER_BACKBONE`, `CUA_TRACKER_NECKHEAD`; auto-discovers
  `~/.local/share/cua-driver/tracker/venv/bin/python` and models in
  `~/.local/share/cua-driver/tracker/models`.
- **Prerequisites:** raw capture and KWallet are Linux/KWin + KDE-specific;
  other hosts return `capture_unavailable`/`decision_key_unavailable`. Tracker
  needs `python3`+`numpy`. See [docs/runtime-decision-layer.md](docs/runtime-decision-layer.md)
  (also shipped as `skill://cua-driver/DECISION.md` and `get_guide({topic:"decision"})`)
  for exact parameters/defaults, benchmark table, direct-call vs local-tracking
  guidance, and copy-paste examples.

## Proof-video helper

`scripts/transcode-proof.sh` turns long OBS recordings into compact proof MP4s:
keyframe-probed, frame-exact parallel chunks; chunk-offset elapsed timer
(`--timer`); stacked labels (`--label`); crop/scale; final-frame hold
(`--hold-seconds`); CRF retries from `--max-bytes`/`--max-mb` against the raw
source; atomic output; cleanup trap; `--dry-run`/`--keep-temp`; beside-output
work directory; and ffprobe/full-decode/SHA-256 verification.

```bash
./scripts/transcode-proof.sh \
  --speed 50 --chunks 8 --jobs 8 \
  --crop 800:628:560:212 --size 1280x720 \
  --timer --label "FRESH RUN: 50x" --hold-seconds 5 \
  --crf 28 --max-bytes 20000000 \
  "/home/user/Videos/2026-12-17 15-01-14.mp4" \
  "/home/user/Videos/parampaa-win-proof/quiz-parampaa-fresh-win-50x-2026-12-17.mp4"
```

See [`docs/proof-video-workflow.md`](docs/proof-video-workflow.md) for OBS
single-PID stop, CUA 1920×2160 workspace vs OBS 1920×1080 crop coordinates
(`800:628:560:212`), timer math, layout, size targeting, and troubleshooting.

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
