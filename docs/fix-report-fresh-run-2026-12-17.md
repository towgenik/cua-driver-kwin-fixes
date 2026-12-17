# cua-driver KWin fixes — fresh-run usability follow-up (2026-12-17)

Response to
`~/Documents/reports/parampaa-cua-fresh-run-usability-report-2026-12-17.md`
(the report after the first fix round). Source fork:
`/home/user/src/cua-driver-kwin-fixes/src`, base tag
`nightly-cua-driver-rs-v0.76.5-nightly.20261216.49717383645`, built and installed as
`0.76.5-nightly.20261217.4`, running under `app-ai.cua.driver.service` on
KDE Plasma 6 / KWin 6.8.4 Wayland.

## What was fixed

### P0 — `captureDesktop()` poisoned the session's desktop coordinate cap

`cua.captureDesktop()` internally called `get_desktop_state` with a capped
image. The normal post-dispatch hook recorded that cap in
`desktop_capture_scale::SCALES` for the calling session, so every later
desktop-scope action inside the old capped rectangle was rescaled (native
`(100,100)` → `(281,281)`).

- Added a tokio task-local suppression scope in
  `cua-driver-core/src/desktop_capture_scale.rs` (`without_cap_recording` /
  `cap_recording_suppressed`). `script_tool.rs` wraps the internal
  `get_desktop_state` call in `Api::capture_desktop` and the new
  `capture_region` call with it; `record_desktop_state` and the dispatch hook
  skip recording while suppressed.
- Direct `get_desktop_state` calls — including direct `cua.call("get_desktop_state")`
  inside a script — keep the documented capped-image coordinate mapping.
- Regression tests cover the suppression scope, `captureDesktop` followed by a
  desktop click, and a direct nested `get_desktop_state` still recording its cap.

**Live verification:** after `cua.captureDesktop({max_image_dimension:768})`
inside one `run_script`, `move_cursor(scope:"desktop", x:100, y:100)` moved the
real pointer to `{"x":100,"y":100}` (`cua-kwin cursor`), not `(281,281)`.

### P0 — all key calls serialized; no simultaneous key holds

- Added desktop-scope `key_down` and `key_up` tools in `platform-linux`:
  - `key_down(key, max_hold_ms?)` presses immediately via libei and returns
    after EIS acknowledgement without releasing. `max_hold_ms` is 50–30000 ms
    (default 30000) with a tokio auto-release timer; duplicate holds are
    refused (`key_already_down`), and window/pid/element targets are rejected.
  - `key_up(key | all:true)` releases a held key (or every key held by that
    session/cursor), refuses keys owned by another session
    (`key_not_owned`), and reports remaining held keys.
  - Session-end cleanup releases all keys owned by the ending session; script
    cleanup releases keys pressed by the script after success, exception,
    timeout, or max-call/syntax error paths.
  - `key_down`/`key_up` bypass the process-wide desktop input lane so an edge
    or release cannot be trapped behind a long `press_key` hold.
- Added libei `key_down`/`key_up` wrappers (single press/release transitions
  using the existing per-transition EIS framing).
- Added `run_script` prelude helpers: `cua.keyDown`, `cua.keyUp`,
  `cua.releaseKeys`, and hold-aware `cua.pressKey(key, {hold_ms})` (which uses
  `key_down → sleep → key_up` in `finally`, so another key can remain held).
- Added `"key_down"` / `"key_up"` to the action-result, capability, risk,
  capture-scope, script/batch allowlists and recovery/session metadata.

**Live verification:** with a PyQt6 key probe focused, one `run_script` did
`keyDown("a")`, `keyDown("w")`, sleep 350 ms, `keyUp("w")`, sleep 150 ms,
`keyUp("a")`. Probe log showed `A press` at t=...05.392, `W press` at ...05.429,
`W release` at ...05.811, `A release` at ...05.992 — both keys physically down
together, with independent releases. A script that pressed `S` and then threw
released `S` immediately; `key_down("d")` followed by `end_session` released `D`
immediately.

### P0 — CLI roundtrip/process overhead for timed scripts

- `cua-driver call run_script --script-file <path|-> [--timeout-ms N]
  [--max-calls N] [--session LABEL]` runs one JavaScript automation/watcher in
  a single daemon request from a file or stdin, avoiding a `cua-driver call`
  process per action. Manifest/help/docs/options/examples updated and tested.
- Combined with `cua.captureRegion()` and the in-script pixel helpers, timed
  watchers can read/detect/click entirely inside one `run_script` (batched
  clicks ~150 ms) instead of subprocess-per-click (~1.6 s).

**Live verification:** `--script-file` successfully ran capture/key scripts
against the live daemon in one request each.

### P0/P2 — capture resolution, native-region capture, payload overhead, pixel detection

- Added `cua.captureRegion({region?, max_image_dimension?, pixel_format?})`:
  crops from a full-resolution desktop capture in uncapped desktop action-frame
  coordinates, optionally resizes only the requested ROI, and returns raw
  pixels through a new binary host bridge (`__host_binary` /
  `HostBinary::IntoJsFunc`, QuickJS-accounted `ArrayBuffer::new_copy`) — no
  base64 amplification. Supported formats: `rgb` (default, 3 B/px), `rgba`
  (4 B/px), `gray` (1 B/px). A 20 MiB raw reply budget rejects oversized
  requests with `capture_too_large`.
  Metadata: `width`, `height`, `origin_x/y`, `frame_width/height`,
  `source_width/height`, `scale_x/y`, `pixel_format`, `channels`, `stride`,
  `bytes`, `screenshot_*`, `screen_*`, `scale_factor`, `frame_scale*`,
  `monitors`.
- Legacy `cua.captureDesktop()` remains compatible (RGBA `pixels_b64`, captured
  pixel `region`, 64–768 clamp) and now also returns `frame_scale_x/y`,
  original dimensions, and `monitors`.
- Added `cua.decodeCapture()` to turn legacy `pixels_b64` into `pixels` +
  stride metadata.
- Added pure-JS `cua.pixels` helpers: `toDesktop(capture,x,y)`,
  `colorMask(capture, thresholds)`, `connectedComponents(capture, mask, opts)`,
  `findBlobs(capture, opts)` (4/8-connectivity, area/bounds/centroid).
- Verified live on the 1920×2160 two-monitor workspace:
  - `captureRegion({region:{x:560,y:1292,width:800,height:628}})` returned
    native `800×628` RGB (1,507,200 bytes, stride 2400) in ~226 ms.
  - Full native `1920×2160` RGB capture returned 12,441,600 bytes in ~241 ms.

### P1 — coordinate frame disagreement (1920×2160 vs 1920×1080 / OBS offset)

Live inspection showed **no double-scale bug**: the host has two stacked
1920×1080 outputs — `HDMI-A-2` at `(0,0)` and `eDP-1` at `(0,1080)` — so the
KWin logical workspace is 1920×2160. Ruffle at workspace `(560,1292)` is at
`eDP-1`-local `(560,212)`; OBS recorded only `eDP-1`, so the matching OBS crop
is `800:628:560:212`.

- `get_desktop_state` now includes `monitors` (name, width, height, scale,
  powered, frame_x, frame_y), per-axis `frame_scale_x` and `frame_scale_y`
  (keeping `frame_scale` as the width alias), and updated capped-frame notes
  naming both factors.
- `captureDesktop`/`captureRegion` forward the monitor list and per-axis scales.
- Documented OBS-vs-CUA geometry and crop workflow in
  `docs/proof-video-workflow.md`.

**Live verification:** `get_desktop_state({max_image_dimension:768})` reported
`frame_scale_x=2.811127`, `frame_scale_y=2.8125`, and both monitors at
`frame_y=0` and `frame_y=1080`.

### P1 — `hold_ms` contract/runtime mismatch

- Contract schema and platform schemas now advertise `press_key`/`hotkey`
  `hold_ms: 0..30000`; libei runtime cap raised from 5000 to 30000; worker
  budgets add the requested hold (`key_hold_budget`) to the 12 s base budget so
  long holds are not cut off by `spawn_blocking_bounded`.
- Out-of-range `hold_ms` values are explicitly rejected (`invalid_arguments`
  with field/min/max) for `press_key`/`hotkey` (30000 max) and `type_text`
  (500 max) instead of silently clamping in the worker.
- `type_text` keeps its separate 0..500 per-character hold.

**Live verification:** `cua-driver describe press_key` reports maximum 30000;
`press_key` with `hold_ms:30001` was rejected before any input with
`code:"invalid_arguments", maximum:30000`. With a PyQt6 key probe focused,
`hotkey(scope:"desktop", keys:["shift","6"], hold_ms:6500)` took 6.619 s wall
and the probe saw `Shift` held across the full 6.5 s hold (autorepeat `^`
events) before release. `move_cursor(scope:"desktop", x:120, y:120,
dwell_ms:250)` returned after ~515 ms and the real pointer was at `(120,120)`.

### P1 — `get_window_state` degraded AT-SPI reads for Ruffle/custom-drawn apps

- Ruffle 0.8.0 has no AT-SPI application accessible (egui-winit built without
  accesskit; Flash accessibility APIs are stubbed), so this is inherent.
- `walk_tree_bounded_within` now stops on `Ok(None)` instead of retrying the
  same missing application 4× (~450 ms wasted).
- `walk_via_x11_properties` no longer fabricates an actionable `[0] window ""`
  row/token when both X11 title and WM_CLASS are empty (the KWin Wayland
  synthetic-xid case).
- Untrusted fallback trees are discovery-only and no longer publish/bind a
  snapshot or emit element tokens (`publish_scoped = target_scoped &&
  source_trusted`); the text header now includes a prominent `⚠️ degraded: no
  accessibility tree — ...` line, and the fallback `degraded_reason` explains
  the AT-SPI app-not-registered case and suggests
  `include_accessibility_tree:false` for screenshot-only reads.
- `screenshot_out_file` inside scripts remains blocked (sandbox has no
  filesystem) with an improved error message pointing to the attached-image /
  `captureDesktop` / `captureRegion` / direct-call alternatives.

**Live verification (after final rebuild):** `get_window_state` on Ruffle
reported `degraded:true`, `degraded_reason` starting with
`x11_property_fallback_partial: no AT-SPI application matching this process
was registered...`, `element_count:0`, no `snapshot_id`/element tokens, and
`--text` showed the `⚠️ degraded: no accessibility tree` header with
`walk_ms=1` (previously ~457 ms over 4 retries).

### P1 — hover/rollover and click reliability

- `Cmd::Click` in libei now sends pointer arrival and button press in separate
  EIS frames with a 20 ms pre-press dwell (matching the drag path that already
  separated them), then holds 70 ms before release. `libei_click_point` no
  longer sends a redundant separate move before the click's own motion frame.
- `move_cursor` honors `dwell_ms` on Wayland desktop scope too (50–5000 ms
  sleep after moving; schema description updated), instead of silently
  ignoring it.
- Added prelude helpers:
  - `cua.hover(x, y, {from, settle_ms=30, dwell_ms=140, cycles=1})` for
    outside→inside transitions with dwell;
  - `cua.clickAt(x, y, {from, dwell_ms, microDragPx, dragMs, dragSteps,
    button, count})` for hover+dwell+click or hover+micro-drag fallback.
- Updated `run_script` tool description with key-hold and captureRegion/pixel
  helper docs.

### Proof-video workflow helper

- Added `scripts/transcode-proof.sh`: keyframe probe/chunk planning with exact
  per-chunk frame totals, parallel keyframe-sampled FFmpeg chunks, per-chunk
  textfile-based elapsed timer (`TBASE = source offset`, correct hours),
  stacked non-overlapping labels, crop/scale, final-chunk `tpad` hold after HUD,
  CRF retries from raw source for `--max-bytes`/`--max-mb`, atomic output,
  cleanup trap, beside-output work directory, `--dry-run`/`--keep-temp`, and
  ffprobe/full-decode/SHA-256 verification.
- Added `docs/proof-video-workflow.md` with OBS single-PID stop hygiene,
  geometry/crop notes, exact Parampaa-style command, timer math, layout/size
  guidance, and troubleshooting.

### Other fixes

- `scripts/stage_release.sh` no longer fails when staging over the same release
  name/directory (`cp` source==dest); skips copying assets when `CUR == NEW`.
- README updated with the new capabilities, usage examples, layout, and proof
  helper section.

## Test results

- `cargo test --offline --locked -p cua-driver-contract --lib`: 86 passed.
- `cargo test --offline --locked -p cua-driver-core --lib`: 1649 passed
  (including new captureDesktop cap regression, captureRegion native/binary,
  pixel helper, key_down/key_up script cleanup tests).
- `cargo test --offline --locked -p platform-linux --features
  portal-input,portal-capture --lib`: 1308 passed, 3 failed at first run; two
  click-adapter tests were updated for the intentional motion/press frame split
  (now pass); one pre-existing paused-clock overlay timing test
  (`overlay::tests::unreported_arrival_releases_the_waiter_after_the_cap`)
  fails alone in this environment and is unrelated to these changes.
- `cua-driver` CLI docs examples/subcommand sync tests: passed.
- Focused `atspi::`, `get_window_state::`, `wayland::libei::`, and
  `click_adapter_does_not_clamp` tests: passed.
- Release build (`cargo build --release --offline --locked -p cua-driver
  --features portal-input,portal-capture`) succeeded; manifest reports
  `portal_capture:true, portal_input:true, wayland_native:true`.
- Live daemon restarted (`app-ai.cua.driver.service` MainPID changed); Ruffle
  PID 2068307 / start 06:34:15 survived unchanged and was restored to active
  focus after the key probe test.

## Raw test artifacts (local, temporary)

Live probe scripts/logs were confined to `/tmp/opencode/` and removed after
verification; synthetic transcode tests were run by the helper subagent under
`/tmp/opencode` and cleaned up. The legacy raw OBS recording and final proof
video were not modified.

## Remaining caveats / not driver-fixable

- `get_window_state` on Ruffle will always report degraded: Ruffle 0.8.0 does
  not register an AT-SPI application and Flash stage controls are not exposed
  via AT-SPI. Use screenshots/window geometry/`captureRegion`.
- `key_down`/`key_up` target the focused desktop surface (desktop-scope only);
  window-targeted explicit holds are refused. Keys are auto-released after
  `max_hold_ms`, on script end/error, and on session end; focus changes between
  key_down and key_up still send the release to the focused surface globally.
- Explicit `key_down` does not auto-repeat in the EIS worker; hold the key for
  polled `Key.isDown` checks as before.
- Irregular/invisible Flash hit polygons still require game-specific pixel or
  polygon analysis; `captureRegion` + `cua.pixels` make native-resolution
  detection practical, but cannot infer invisible hit areas.
- `screenshot_out_file` inside `run_script` remains refused by design (script
  sandbox); use direct calls or the captured image attachments.
- `cua.hover`/`cua.clickAt` loop driver calls from JS; for 64+ rollover cycles
  in a 10 s timer raise `max_calls` or use a single script-level loop with
  minimal sleeps.
