# Quiz Parampaa / CUA machine fix report — 2026-12-17

> Historical initial-round report. Current contracts supersede the original
> `hold_ms` cap of 5000 ms: `press_key`/`hotkey` now advertise and enforce
> `hold_ms` 0–30000 ms consistently; `run_script` limits are now 16 MiB source,
> 256 MiB default heap (64 MiB–1 GiB operator-tunable), 16 MiB default result
> cap, and 2 concurrent scripts. See `fix-report-fresh-run-2026-12-17.md` and
> `runtime-decision-layer.md` for current behavior.

Fixes applied to this machine's computer-use stack (cua-driver 0.76.5-nightly on KDE Plasma 6 / KWin 6.8.4
native Wayland) in response to
`~/Documents/reports/parampaa-cua-limitations-2026-12-17.md`.

**Status:** patched cua-driver built, installed, running under a stable systemd user unit, and verified live.
The live Ruffle instance was kept alive across the daemon cutover and restarts. Live keyboard delivery now works
on a polled SWF level (Level 53 → 54 with patched libei), and held `/dev/uinput` keys had already proven
Level 66 → 67.

---

## 1. Root cause of the hard blocker (keyboard input to SWF)

- `QP1.swf` is Flash 8 / AVM1 at **24 FPS (41.67 ms/frame)**. Static analysis found **20 keyboard handlers /
  34 `Key.isDown(...)` call sites**, all inside `onClipEvent(enterFrame)`; there are zero `onKeyDown`,
  `onKeyUp`, `Key.addListener`, `keyPress`, `getCode`/`getAscii` handlers. Level 50 polls keycode 49 (`1`),
  Level 53 polls 83 (`S`), Level 66 polls 79→78→69 (`O`,`N`,`E`), Level 68 F1/F4, Level 71 `6`, Level 91 WASD.
- cua-driver's Linux native-Wayland libei backend (`platform-linux/src/wayland/libei.rs`) sent each key's
  `Press` and `Released` frame back-to-back in one flush with **zero hold time** (`Cmd::PressKey`,
  `Cmd::KeySequence`, `send_keys`). KWin delivered both before the SWF's next `enterFrame`, so `Key.isDown`
  was false on every frame. Event-driven paths (F11 host shortcut, EditText password fields) still worked.
- Separately, desktop-scope `type_text` on KWin used libei `ei_text` **input-method commits** rather than key
  events (`text_route`: `keys_only = !ei_text || x11_app_may_have_focus || window_bound`), so it could never
  satisfy `Key.isDown` even if timing were fixed.
- **Proof:** direct `/dev/uinput` held `o`,`n`,`e` for 120 ms each advanced live Ruffle Level 66 → 67 with
  3 hearts (S7). After the cua-driver patch, `press_key(scope:"desktop", key:"s")` with default 100 ms hold
  advanced live Ruffle Level 53 → 54 with 3 hearts (orchestrator). Ruffle 0.8.0 is the latest stable and its
  open issue #3725 documents the intentional per-frame `Key.isDown` behaviour; upgrading Ruffle would not help.

---

## 2. What was changed

Local fork: `~/src/cua-driver-kwin-fixes/src` (trycua/cua tag
`nightly-cua-driver-rs-v0.76.5-nightly.20261216.49717383645`, commit `65c84a97…`), sparse checkout `libs/cua-driver`
+ `libs/cua`. Full diff: `~/src/cua-driver-kwin-fixes/cua-driver-fixes.patch` (17 files, ~813 insertions).

### 2.1 Keyboard delivery (main fix)

- `platform-linux/src/wayland/libei.rs`
  - `Cmd::PressKey` now sends press frame, **flushes**, holds `hold_ms` (default **100 ms**, cap 5000 ms; spans
    >2 frames at 24 fps), then sends release frame.
  - `Cmd::KeySequence` (hotkeys/modified keys) flushes each transition and holds the chord's final key for
    `hold_ms`; modifier presses get an 8 ms settle before the next press.
  - `send_keys` (key-event `type_text`) holds each character **70 ms** by default (configurable 0–500 ms via
    `type_text.hold_ms`), flushes between press and release, caps a step at 4 keys, and budget accounting was
    added so long text does not time out mid-type.
  - `type_text_with_options(text, hold_ms, key_events_only)` forces the key-event route (`keys_only=true`)
    even where `ei_text` is available.
  - `Cmd::Click` now flushes after button press and holds **70 ms** before release (spans a 24 fps Flash frame
    so SWF buttons observe press+release; previously 0 hold — a plain click on a Game Over button only hovered,
    while a 70 ms held click registered as a button press and consumed a heart on Level 54).
- `platform-linux/src/wayland/mod.rs`: thread-local `with_key_hold_ms` / `with_key_events`; `libei_press_key`,
  `libei_hotkey`, `libei_type_text` pass the per-call hold/key-events options.
- `platform-linux/src/tools/press_key.rs`, `tools/hotkey.rs`: new optional `hold_ms` (0–5000 ms, default 100 ms
  on Wayland/libei) in schemas and implementations, for both desktop and window/foreground paths.
- `platform-linux/src/tools/type_text.rs`: new optional `key_events` (bool) and `hold_ms` (0–500, default 70)
  fields; forces real key events on Wayland when set, with budget accounting.
- `cua-driver-contract/src/inputs.rs`: added optional fields (`hold_ms`, `key_events`, `screenshot_format`,
  `screenshot_quality`, `coordinate_frame`) with matching JSON schemas and `#[uniffi(default = None)]`.
- Fallback helper scripts (already proven live): `~/src/cua-driver-kwin-fixes/scripts/uinput_key.py`
  (direct `/dev/uinput`, exact holds, combos, long holds with compositor autorepeat), `ydotool_key.py`,
  `qt_keyprobe.py`. `/dev/uinput` ACL grants user access; `ydotool.service` also runs.

### 2.2 Latency / click mechanics

- `platform-linux/src/tools/click.rs`: inside `run_steps`/`run_script` batches, desktop clicks skip the
  cosmetic agent-cursor arrival wait (`step_pacing::current() == StepPacing::Batched`; respects
  `CUA_DRIVER_BATCH_PACING=full` and last-step Single semantics).
- Measured on this machine (CLI, top monitor empty spot):
  - direct `click`: 774–2193 ms (overlay glide wait still applies to single direct calls);
  - direct tiny `drag` (10 ms): 111 ms;
  - **10 scripted desktop clicks: 148–151 ms each** (total 1.54 s wall for 10);
  - 10 scripted tiny drags: 79–93 ms each.
- Config `~/.cua-driver/config.json` remains `classic/native`, float/halo off; per-call fast path is
  `drag` or batched clicks; `click` now holds 70 ms vs previous instantaneous.
- `run_steps` remains 64 steps/60 s; `run_script` 500 calls/120 s; drags remain the fastest per-step action.

### 2.3 `run_script` desktop capture + in-script pixel watchers

- `cua-driver-core/src/script_tool.rs`: added `get_desktop_state` to `READ_TOOLS`; blocks
  `screenshot_out_file` on `get_desktop_state` and `get_window_state` inside scripts (no filesystem from the
  sandbox).
- Added script-only host op `capture_desktop` and prelude helpers `cua.captureDesktop({max_image_dimension?,
  region?})` / `cua.decodeBase64(text)`: captures a downscaled PNG through the normal get_desktop_state path,
  decodes it, optionally crops a validated region, and returns compact RGBA `pixels_b64` + dimensions/mapping
  metadata without attaching a large PNG to `run_script`. Default cap 512, max 768; strict region validation;
  call-log summarization avoids serializing the pixel payload.
- `get_desktop_state`: new optional `screenshot_format: "png"|"jpeg"` and `screenshot_quality: 1..95` (JPEG
  via existing `image_utils::png_bytes_to_jpeg`); lossless PNG is still used for the capture registry binding.
  Typical 853×960 JPEG q60 file is ~126 KB vs ~8.3 MB native PNG.

### 2.4 Coordinate mapping / cursor

- `cua-driver-core/src/desktop_capture_scale.rs`: hybrid mapper — points inside a capped screenshot are
  mapped as screenshot pixels; points outside the capped rectangle but inside the native desktop are left as
  native coordinates (fixes `max_image_dimension:960` then native `(1020,1482)` becoming `(2296,3333)` and
  failing). Clearer note/error text advises `max_image_dimension:0` to switch the session back to native.
- `platform-linux/src/tools/move_cursor.rs`: honors `coordinate_frame:"desktop"` (previously rewritten
  `scope:"desktop"+pid/window_id` was silently treated as window-local overlay).
- `cua-driver/src/cli.rs`: bare one-shot CLI `move_cursor` with x/y and no scope/target defaults to desktop scope
  so watcher scripts move the real pointer; pass `scope:"window"` to keep overlay semantics. MCP semantics are
  unchanged (still require `scope:"desktop"` for real hover).
- Hover-only SWF states still need `move_cursor(scope:"desktop")` + ~250 ms settle before capture; window-scoped
  hover on KWin reports `hover_delivered:false` by design.

### 2.5 Recording / portal capture

- Built with **`--features portal-input,portal-capture`** (both cua-driver cfgs and platform-linux features
  enabled; `--features portal-libei` alone left the crate's own manifest flags false). `cua-driver manifest`
  now reports `portal_input: true, portal_capture: true, wayland_native: true`.
- `cua-driver-core/src/recording.rs`: if `record_video:true` and video start fails, the start now aborts
  (no silent fall-through to unbounded per-turn full-desktop PNG trajectory, which previously produced 160 GB);
  the old recording is finalized only after new video start succeeds, so a failed restart leaves it running.
  Note: this changes upstream's "success with warning" fallback; start returns an error instead.
- Recording output on KWin remains 10 fps H.264, single granted monitor (eDP-1 1920×1080), no audio; first use
  pops KDE "Screen Sharing Requested". In a quick CLI test the dialog appeared (`pid 1733`, window
  3758096390) but its AT-SPI tree had no controls; it was not interactively approved, so end-to-end video
  capture was not validated (OBS workaround still valid). Full-screen recording still writes per-turn PNGs
  while active, so pass `include_accessibility_tree:false` and stop promptly.

### 2.6 Daemon, systemd, portal grants, children, sessions

- Unit renamed to canonical **`~/.config/systemd/user/app-ai.cua.driver.service`** (enabled; symlink alias
  `cua-driver.service`; old unit backed up in `~/src/cua-driver-kwin-fixes/backup/`). It matches
  `~/.local/share/applications/ai.cua.driver.desktop` (`Name=Cua Driver`), so KDE derives portal
  `app_id=ai.cua.driver` and the dialog says "Allow Cua Driver to gain remote control privileges?".
- Added `KillMode=process`, `TimeoutStopSec=5`: unit stop/restart only signals the daemon; launched children
  survive. Unit currently active with `MainPID=2196269`, `NRestarts=0`, cgroup
  `.../app.slice/app-ai.cua.driver.service`.
- `platform-linux/src/tools/launch_app.rs`: spawned apps now call `setsid()` (own session; still direct child
  for pid/descendant matching). Combined with `KillMode=process`, future daemon restarts will not kill Ruffle.
- Cutover was done with single-PID `kill -TERM 2067988` on the old manual daemon (not systemctl, not process
  group). **Ruffle survived** reparented to systemd (`pid 2068307`, ppid 828) and stayed alive across subsequent
  unit stops/restarts.
- Portal persistence: first input under the new unit popped "Remote Control Requested — Allow Cua Driver…";
  approved once via AT-SPI button `Allow` (element `s00000002:1`; checkbox "Allow … without asking next time"
  already checked). The restore token (`~/.config/cua-driver/libei-persistent.token`, mode 0600, 22 bytes) was
  rotated at 10:11:16 and is scoped to `app_id=ai.cua.driver`. Subsequent unit restarts (10:22, 10:32)
  reused it **silently with no dialog** before the first input — verified.
- Sessions: explicit named CLI calls share owner `cli-explicit` and persist until `end_session` or 300 s idle
  TTL (30 s sweep); anonymous CLI calls are disposable; MCP-owned labels cannot be reused from CLI. Use
  unique labels and `end_session`. No source change made to CLI session persistence (documented).
- Stale socket/pidfile from the old SIGTERM-killed daemon were cleaned automatically on unit start.

### 2.7 Tests / contract

- `cargo check -p cua-driver --features portal-input,portal-capture` passed;
  `cargo check --tests -p platform-linux --features portal-input` and
  `cargo check --tests -p cua-driver-sdk` passed (fixed test struct literals missing new fields).
- Portable contract JSON schemas aligned with live Linux tool schemas (hold_ms max 5000; type_text hold max
  500; screenshot_format enum; screenshot_quality 1–95; coordinate_frame enum) to satisfy schema-parity checks.
- `DesktopStateOutput::validate` accepts both `image/png` and `image/jpeg`; its JSON schema attribute was
  deliberately left as `const image/png` so the pre-existing OpenCode MCP proxy (old binary) reconnects to the
  new daemon without "incompatible daemon output schema" (confirmed working).
- Not regenerated: `contract/manifest.json` and checked-in Python/TS UniFFI binding files (source/binary local
  build only; UniFFI ABI/bindings should be regenerated if the SDK is used from Python/TS).
- A full workspace test run was not completed (test profile compile is heavy); live + compile checks above
  passed.

---

## 3. Live verification matrix

| Check | Result |
|---|---|
| Unit active / binary hash | `app-ai.cua.driver.service` active, MainPID 2196269, KillMode=process, NRestarts=0; binary sha256 `3eb5228695faa05adc3f1b9cb3735ff72b16329889cf9fc7a1a1620f0c4ced73` (release `0.76.4-cua-fix.20261217-x86_64-unknown-linux-gnu`) |
| Manifest features | `portal_input: true, portal_capture: true, wayland_native: true`; `doctor` ok |
| Ruffle survival across old daemon stop + unit restarts | pid 2068307 alive throughout (ppid 828, window 3758096388) |
| Portal token persistence | first input after cutover prompted "Allow Cua Driver…", approved once; first input after each subsequent unit restart succeeded silently (no dialog) |
| SWF polled keyboard via uinput (before driver patch) | Level 66 → 67, 3 hearts (`scripts/uinput_key.py --text one --hold-ms 120 --gap-ms 80`) |
| SWF polled keyboard via patched cua-driver libei | recovered via PASSWORD `fifty2` → Level 52 solved (drag minus, click 5-2) → Level 53; `press_key scope:"desktop" key:"s"` → **Level 54, 3 hearts** |
| SWF button clicks | plain `click` with 70 ms hold registered on Level 54 answer button (heart lost, proving press+release observed); earlier 12 ms click did not advance Game Over button while 100–120 ms tiny drag did |
| Text fields | desktop `type_text` (ei_text) typed `fifty2` into Ruffle password field correctly (no regression) |
| `run_script` get_desktop_state | works inside script: 853×960 `image/jpeg`, `ok:true`; `screenshot_out_file` refused inside script (no file written) |
| `run_script` captureDesktop | valid 100×60 region returned 24,000 RGBA bytes + origin/scale; invalid region refused with clear error |
| Capped coordinate mapping | after `max_image_dimension:960`: native `(1020,1482)` moved to `(1020,1482)`; inside-cap `(100,100)` mapped to `(225,225)`; no out-of-bounds error |
| CLI bare move_cursor | response "Moved the real desktop pointer to (1500, 1000)." |
| Batch click latency | scripted desktop clicks ~150 ms each (vs direct click 0.8–2.2 s; direct tiny drag 111 ms; scripted drags ~90 ms) |
| Existing OpenCode MCP proxy | reconnected to new daemon after output-schema revert; `list_windows` via MCP tool returned Ruffle window; fresh stdio MCP proxy reports 66 tools with new fields |
| CUA sessions | clean (`{"count":0,"sessions":[]}`) |

Evidence screenshots: `/tmp/opencode/qa-cutover/step5.png` (Level 52), `step6.png` (5-2 after drag),
`step7.png` (Level 53, 3 hearts), `step8.png` (Level 54, 3 hearts after patched press_key), `step9.png`
(Level 54, 2 hearts after 70 ms click registered), `portal-prompt.png` (KDE Remote Control dialog naming
"Cua Driver"), plus pre/post live captures. Subagent analyses: `~/src/cua-driver-kwin-fixes/notes/S1..S10`,
`QA1..QA3`.

---

## 4. Current live state & artifacts

- Live Ruffle pid **2068307** (independent of cua-driver cgroup; ppid 828), window **3758096388**, currently on
  **Level 54**, 2 red + 1 grey heart (state after live proofs; progress is RAM-only, `saves/` empty).
- cua-driver daemon pid **2196269**, unit `app-ai.cua.driver.service` (alias `cua-driver.service`), binary
  `~/.cua-driver/packages/current` → `releases/0.76.4-cua-fix.20261217-x86_64-unknown-linux-gnu/cua-driver`.
- Backups: `~/src/cua-driver-kwin-fixes/backup/` — old binary copy, pre-cutover token, original and
  KillMode unit files, wrappers, config, previous binary sha256 (`a9b992d1…`).
- Source/diff/notes: `~/src/cua-driver-kwin-fixes/{src,cua-driver-fixes.patch,notes,scripts}`.
- Proof videos untouched: `~/Videos/parampaa-win-proof/{full-session.mp4,last-15-minutes.mp4}`.
- Rollback: point `~/.cua-driver/packages/current` back to
  `releases/0.76.5-nightly.20261216.49717383645-x86_64-unknown-linux-gnu`, restart
  `app-ai.cua.driver.service` (Ruffle outside unit cgroup survives), and restore token/unit from `backup/` if
  needed. Recovery inside game: Game Over → `menu awal` → PASSWORD (`fifty2` verified→52, `faceoff`→61;
  `sunset`→67 unverified); menu coordinates in `notes/S9-live-baseline.md`.

## 5. Remaining caveats / notes

- The installed binary reports version **0.76.4** (source checkout version) not `0.76.5-nightly…`; the CLI
  banners an update notice. Do **not** run `cua-driver update --apply` — it would replace this patched build
  with the stock nightly lacking the fixes.
- OpenCode cached the old MCP tool schemas; new optional parameters (`hold_ms`, `key_events`,
  `screenshot_format`, `screenshot_quality`) are available via `cua-driver call` / fresh MCP processes and appear
  after the MCP connection is reloaded/restarted.
- Long `type_text` key holds are capped at 500 ms/char to avoid blocking the libei worker/EIS pings;
  `press_key`/`hotkey` hold up to 5000 ms in one atomic call (use for Level 71 Shift+6 hold).
- Real-time levels still need precomputed batched actions in one `run_script`/`run_steps` call; batch clicks are
  now ~150 ms each, tiny drag-clicks ~90 ms.
- KWin window-scoped hover remains unavailable by design; use desktop-scope `move_cursor` (or the new CLI
  default) and a short settle before capture. Window capture vs workspace timing was not changed.
- Portal ScreenCast full recording path was not end-to-end approved/validated in this session; manifest
  feature is enabled and first prompt appeared. OBS remains the verified fallback for whole-screen proof.
- `run_script` `capture_desktop` internally invokes capped get_desktop_state; coordinate mapping note applies,
  and `capture_id` corresponds to the lossless PNG underlying the same dimensions when JPEG output is used.

## 6. Update channel (follow-up)

The patched `cua-driver check-update` / `cua-driver update --apply` paths now target this repository
(`towgenik/cua-driver-kwin-fixes`) instead of upstream `trycua/cua`:

- release discovery reads `api.github.com/repos/towgenik/cua-driver-kwin-fixes/releases` (nightly/stable
  tag prefixes unchanged) and the repo's releases.atom feed;
- `update --apply` fetches `scripts/install.sh` from this repo's `main` branch and passes the selected
  release version; the installer verifies `SHA256SUMS`, stages the binary into
  `~/.cua-driver/packages/releases/<version>-<target>/`, atomically swaps `current`, updates
  `~/.local/bin/cua-driver`, and restarts the active `app-ai.cua.driver.service` unit;
- release assets are built with `scripts/make-release-asset.sh`
  (`cua-driver-rs-<version>-linux-x86_64-binary.tar.gz` + `SHA256SUMS`).

---

## Follow-up (2026-12-17 fresh-run report)

The next usability report (`parampaa-cua-fresh-run-usability-report-2026-12-17.md`)
was addressed separately; see [`fix-report-fresh-run-2026-12-17.md`](fix-report-fresh-run-2026-12-17.md)
for the capture-cap suppression, simultaneous key holds, native region capture,
geometry metadata, hover/rollback helpers, honest AT-SPI degradation, CLI
`--script-file`, and the proof-video helper.
