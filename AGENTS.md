# Active work ledger — cua-driver-kwin-fixes

## Current objective (2026-12-19)

Fix all remaining cua-driver failures from the Parampaa fresh clean run report and add a runtime
System One / Decision model layer backed by OpenCode Go Plus, plus low-latency in-daemon capture,
capture gating, detect-once local tracking, action streaming, and complete verification/docs.

## Baseline state

- Repo root: `/home/user/src/cua-driver-kwin-fixes`
- Upstream checkout: `/home/user/src/cua-driver-kwin-fixes/src` (tag
  `nightly-cua-driver-rs-v0.76.5-nightly.20261216.49717383645`, patch applied uncommitted)
- Patched binary built at `target/release/cua-driver` (release `0.76.5-nightly.20261217.4`),
  installed under `~/.cua-driver/packages/current`, systemd unit `app-ai.cua.driver.service`
- Upstream tag: `git -C src rev-parse HEAD` = `65c84a97cd518173aab66e9f4b4189cd1a353f92`
- Existing patch: `cua-driver-fixes.patch`; reports: `docs/fix-report.md`,
  `docs/fix-report-fresh-run-2026-12-17.md`
- Provider key (never print/log/commit): `kwallet-query kdewallet -r opencode-key-computer-use`
- OpenCode Go allowlisted endpoints: `/inference/go/systemone/v1/systemone`,
  `/inference/go/openai/v1/decisions`, `/inference/go/v1/models`
- Allowlisted decision models: `jev-1.14`, `gemini-decision-1`, `gemini-decision-2`,
  `gpt-6-luna-decision`
- OpenCode Go API base: `https://opencode.ai`

## Required bug fixes / features

1. MCP proxy schema compatibility for `key_down` (no stale-proxy rejection)
2. Persistent-session/in-daemon low-latency capture + dispatch (no per-action subprocess)
3. `run_script` script-size and JS memory caps (large precompute arrays)
4. Ended-session capture handling (clear failure or auto-isolation, no silent `session_ended`)
5. Window chrome 52 px offset, desktop/window-local coordinate frames, crossed cursor/aim markers,
   Ruffle scope only moving on real drags, thin-stroke/small-target hit precision
6. Capture gate + frame ring + detect-once local CPU tracker (TrackerNano-style), velocity lead,
   score threshold, lost-target recovery, no TrackerVit bug path
7. Safe action batching/streaming; non-vision paths routed first
8. OpenCode Go System One/Decisions integration (both endpoints supported, allowlist enforced,
   key runtime-only, image prep, box paired with noul, 4-model benchmark, per-action/config model)
9. Evaluate cua-s1-forms / cua-s1-nano-0.1 empirically (integrate only if real value)
10. Full build/tests/live verification + production usage documentation

## Progress update (2026-12-19 ~01:45)

- Adversarial QA subagents reviewed decision client, runtime tools/gate/tracker/stream, docs/contracts. Fixed high-severity findings:
  - `auto_click` target string no longer rejected as typed action target (`action_target.rs`); regression test added.
  - `auto_click` AT-SPI uses `tree_format:"elements"`, filters degraded/incomplete trees, validates route/browser handles/window filters, uses public session label for nested registry calls; visual fallback maps padded `source_box` via capture metadata.
  - `decide`: validates action/model/endpoint/questions/capability/images before KWallet/network; typed answer extraction fails closed on missing/wrong/refused/out-of-criteria answers; choice checked against criteria; `source_box` returned; image prep records source/content rect; PNG eXIf orientation handled; KWallet loaders no longer public; `from_process_config` reads `decision_model/endpoint/timeout_ms/connect_timeout_ms` config.json with env override.
  - `stream_actions`: strict gate/step/observe validation, unknown/reserved fields rejected, session pinned/mismatch rejected before execution, public session labels forwarded to nested tools, `isError:true` on failure/timeout/gate failure.
  - `track`: session-scoped ids, origin/dimension validation on update, out-of-frame click refusal, predict returns desktop coords/frame metadata, default 80ms lead for predict, held/frozen frames settle Coasting and refuse click, Python frozen frames bounded to lost/requery, query settlement/concurrency/cancellation-safe worker IO, auto-discovers persistent venv/models.
  - `capture_gate`: schema defaults/limits aligned; compact freshness output; image metadata only attached on fired; strict FrameRing memory bound/global ring cap; per-session ring cleared on session end; RawFrame Debug compact + crop validation.
  - Authorization: new tools active under `private_observation`, `track`/`stream_actions`/`auto_click` R2, `track`/`auto_click` capabilities expanded, origin-bypass list includes composable tools, canonical vocabulary includes input.batch/input.script.
  - Guide `decision` topic now includes Tool index + Runtime limits; docs rewritten (`Skills/cua-driver/DECISION.md`, mirrored `docs/runtime-decision-layer.md`), README/RUNTIME/LINUX/SKILL/README skill/WORKFLOW updated, old fix-report banner added.
- Installed persistent TrackerNano runtime at `~/.local/share/cua-driver/tracker/{venv,models}` (copied cv2 5.1.0 venv + two NanoTrack ONNX files); auto-discovered by daemon.
- Core lib tests passed after fixes (1739 passed; 2 ignored); guide/contract integration tests passing. Platform-linux had one timing flake (`overlay::tests::unreported_arrival_releases_the_waiter_after_the_cap`, unrelated) to rerun.
- Release build #3 in progress; release `.4` currently staged/active from earlier source snapshot (needs restage after build).
- Remaining: finish build, stage/restart daemon, live verify MCP new/old proxy, decide all models/endpoints + box+noul, capture_gate compact/stable/image, track NumPy/TrackerNano + moving target click, stream_actions success/fail, auto_click accessibility+visual, coordinates, run_script helpers/caps, session-ended errors; run remaining tests; regenerate `cua-driver-fixes.patch` including untracked files; sync installed skills; update AGENTS/commit if desired; final response with docs/table/examples.

## Subagents

| Task | Session | Model | Status |
| --- | --- | --- | --- |
| OpenCode Go decision API benchmark | ses_d75dc7679ffeWH5HCvMSVhRhAm | deepseek-v4.1-flash | done (work landed; stale session row) |
| Freefall/CUA/OpenCV/cua-s1 reference study | ses_d75dc7670ffec1bBP2YZhP6v75 | deepseek-v4.1-flash | done: gate constants, TrackerNano score caveat, freshness rules |
| MCP key_down schema root cause | ses_d75dc7667ffeiNJBrRPVXSDbTS | deepseek-v4.1-flash | done: old pooled proxy + strict equality; added daemon legacy schema negotiation + dynamic validation |
| session_ended capture root cause | ses_d75dc7663ffetRip3dVaw2bEq1 | deepseek-v4.1-flash | done: explicit ended label refusal; SdkAdapter mirror poisoning; nested code loss; CLI stderr/hint |
| run_script caps root cause | ses_d75dc765fffeNo6RtMv7q5xhT | deepseek-v4.1-flash | done: measured exact caps; raised 16MiB/256MiB + result cap + concurrency gate + operator config; HTTP 64MiB |
| coordinate/chrome/drag/hit bugs | ses_d75dc765bffeLxjEka3k8Nd5mm | deepseek-v4.1-flash | done (work landed; stale session row) |
| latency/non-vision/capture-gate design | ses_d75dc763fffe4vj0CDCKEMQc1P | deepseek-v4.1-flash | done: CLI spawn 23ms; MCP RPC ~2ms; single desktop click ~750ms due cursor glide wait; KWin CaptureArea 10.7ms vs workspace 21ms; run_script captureRegion 72-94ms; non-vision routes inventory |
| local tracker evaluation | ses_d75dc763affeuBVwFkSXkKKe56 | deepseek-v4.1-flash | done: TrackerNano 5.1 via configured venv + NCC gate; raw score not loss detector; pure-Rust/numpy fallback needed; lead <80ms; wrapper 7-8ms |
| cua-s1 forms/nano evaluation | ses_d75dc75f3ffe1Es6inCAOByzFG | deepseek-v4.1-flash | done: both work live on CPU but add no value for UI/games (no bbox/goal conditioning; held-out 0); cleanly exclude |
| Pace report + repo audit | ses_d75dc75efffedVPhMzUVWzjgVf | subq-savant-1.4-free | done: all 16 Pace report items fixed (156 tests OK); repo gaps: DesktopStateOutput JPEG schema, chrome inset metadata, docs hold_ms/version stale |
| OpenCode MCP integration audit | ses_d75dc75ebffen3o0angcNPY9mn | deepseek-v4.1-flash | done: pooled proxy staleness root cause; binary .4 matches; restart OpenCode after upgrades; add DECISION.md skill + registration |
| Implement capture gate/tracker/stream core | ses_d75d2143affeLWQ12EmUFmGSaw | deepseek-v4.1-flash | done (work landed; stale session row) |
| Implement System One client module | ses_d75d21423ffebIYdgHPkEMvKzP | deepseek-v4.1-flash | done (work landed; stale session row) |

## Implementation progress

- MCP proxy schema compatibility: `mcp_result.rs` now accepts newer daemon schemas (validates against daemon schema instead of compiled snapshot), proxy tests updated.
- Raw in-daemon capture seam: `cua-driver-core/src/raw_capture.rs` + `platform-linux/src/raw_capture_provider.rs`; KWin ScreenShot2 raw RGBA path (no PNG encode/decode), fallback PNG; `run_script` capture_region uses fast raw path.
- Verified compilation of cua-driver-core, platform-linux, cua-driver (features portal-input,portal-capture).
- MCP daemon legacy negotiation (`include_output_schema` list arg, strips schemas for old proxies) implemented in daemon.rs/proxy.rs/sdk/serve.rs.
- `run_script` limits raised: 16 MiB source, 256 MiB default heap (64MiB..1GiB config env), 16 MiB result cap, max_concurrent 2 gate, MCP HTTP body 64 MiB, CLI bounded read; explicit nested refusal code/hint propagation.
- Session explicit errors: `session_ended` structured reason/can_restart/session, correct hints for ending/cleanup, SdkAdapter mirror poisoning fixed, daemon early guard annotated, CLI stderr diagnostic + screenshot warning.
- Raw capture: KWin CaptureArea region-only path + raw provider; captureRegion passes explicit region down; desktop click arrival wait now opt-in (`wait_for_cursor`), direct clicks no longer pay ~620ms glide block.
- Contract `DesktopStateOutput.screenshot_mime_type` schema now enum PNG/JPEG.

## Final verification (2026-12-19 ~02:05)

- Release build #3 finished (8m17s), staged and daemon restarted; daemon exe sha256 `e8d441f1...` matches `target/release/cua-driver`. Installed skills pack synced.
- Tests: core lib 1739 passed / 0 failed (2 pre-existing ignored); contract_parity + get_guide_tool pass; cua-driver get_guide_mcp_test 3 pass; platform-linux 1245 pass / 19 pre-existing ignored under X11 env (the one Wayland-env-dependent overlay cap test passes under X11 env; Wayland branch uses a shorter pre-existing arrival budget).
- Real sidecar tests pass with both persistent OpenCV/NumPy venv (`TrackerNano`) and `/usr/bin/python3` fallback.
- Live: capture_gate frame/stable/timeout compact JSON (929 bytes frame), include_image metadata only when fired; decide all 4 models both endpoints text pass, box+noul live with `source_box`, config.json model/endpoint override works, decisions box and bad model/action rejected; auto_click accessibility closed zenity, visual fallback located and closed second zenity, invalid route rejected; tracker ping backend=nano model_ready=true, moving target TrackerNano tracked with lead click inside 64px target, blank frames coast/low_score refused, wrong origin rejected, session isolation verified, frozen held click checks unit-tested; stream_actions success/step-failure isError true/session mismatch refused; run_script 900KB source accepted, 3M array precompute accepted (old 32MiB cap exceeded), captureGate/decide capture_id/track ping/streamActions/uniqueSession helpers pass; old session label yields structured session_ended reason/can_restart/session + CLI stderr; raw MCP new+old `.3` proxy tools/list/key_down key_up pass, resources/templates/list returns JSON error without exiting.
- Patch regenerated (`cua-driver-fixes.patch`, 1,002,419 bytes, reverse-check OK), includes all 84 changed/new upstream source files. Root commit pending.

## Next steps

- None required; final response.

## Parampaa fast clean PB verification (2026-12-19 03:08 local / 2026-12-18T20:08Z)

- New valid clean PB: `6:49.31` (409.310 s), run `9eb51926e3c4`, 100/100 splits, 0 missed, `valid_pb=True`; old PB `22:57.292` (`57515c13c0f0`) beaten by `16:07.982` (-70.3%).
- Archive: `/home/user/Applications/parampaa/runs/attempts/20261218T200801Z-fast-clean-20261219/` incl. 614 MB raw recording, runs.json, exports (`personal-best.lss` hash verified by `clean_run.py verify` -> PASS).
- Key splits: L38 7.639 s, L47 7.872 s, L72 6.377 s, L76 1.909 s, L85 15.782 s (old 379.978 s; all 3 stages verified first attempt by `l85_auto.js`), L93 5.157 s, L96 4.432 s, L99 1.626 s, L100 3.057 s.
- Report: `docs/parampaa-fast-clean-run-2026-12-19.md`.
- L85 web answer lookup done via Brave Origin + cua-driver (user requested); link not opened after run per user instruction. Earlier void run `e49c96993137` archived at `20261218T195506Z-fast-l85-reset`; failed L72 attempt `362875b606f3` archived at `20261218T193624Z-fast-l72-fail`.

## OBS screenshare auto-accept fix (2026-12-19 03:35 local)

- Root cause: OBS KDE ScreenCast portal restore token had old app_id (`org.kde.konsole`) and old output uniqueId (`0x1080`); OpenCode clean_run scope resolves as `ai.opencode.desktop` and current single output is `0x0`, so KDE portal showed the Screen Sharing dialog and OBS captured black video (real audio only).
- Fix: new token `ParampaaFastObsAuto001` in `~/.config/obs-studio/basic/scenes/Untitled.json`; PermissionStore `screencast` entry pre-seeded for `ai.opencode.desktop`, `org.kde.konsole`, `com.obsproject.Studio`, `""` with KDE RestoreData selecting current primary output `0x0`.
- Helper `~/Applications/parampaa/agent/scripts/obs_portal_autogrant.py` recomputes primary output via `kscreen-doctor -j` and re-seeds entry; `agent/clean_run.py start` invokes it before OBS launch.
- Verified standalone OBS (same OpenCode scope): portal log shows asking→selected in 16 ms without dialog, PipeWire stream `streaming`, recorded frame non-black (real desktop, 1920×1080, mean ≈196/202/201). Test recording removed. `clean_run.py preflight` and py_compile pass.

## Second fast clean PB (2026-12-19 08:55 local)

- New valid clean PB `6:47.92` (407.921 s), run `e8f7e63b3f3c`, 100/100 splits, 0 missed, completed; beats 6:49.31 by 1.389 s. Verify PASS.
- Archive `/home/user/Applications/parampaa/runs/attempts/20261219T015458Z-fast-clean-20261219b/` (857 MB raw real video+audio; non-black t=5/120/300/405 s verified). Key splits L38 7.626, L47 8.082, L72 6.418, L85 15.702, L93 5.134, L96 4.389.
- Fast scripts now persisted in Parampaa tree (`agent/scripts/{l38_raw,l47_fast,l72_fast,l85_auto}.js`, `agent/run_levels/{run_after_l47_fast,run_full_fast}.sh`) after `/tmp/opencode` cleanup removed old copies.
- OBS autogrant bugfix: GVariant payload must use `[byte 0x..]` (array of y), not `[0x..]` (array of i); previous entry was consumed then rejected, reopening dialog. Verified auto-accept (8 ms) and real OBS video in this run.

## Compact proof video for 6:47.92 PB (2026-12-19 08:58 local)

- Compressed `raw-fast-clean-20261219b-20261219T015458Z.mp4` (857 MB, 576 s, real 1920×1080 video) to `runs/attempts/20261219T015458Z-fast-clean-20261219b/proof-fast-clean-20261219b-4x.mp4`: 7,915,961 bytes (7.55 MiB, under 20 MB), 1280×720 H.264 30 fps, 4× speed (144.0 s), AAC stereo 48 kHz, faststart; full decode PASS.
- Caveat: raw OBS audio track itself is digital silence (OBS captured `bluez_output.08_FF_44_4C_48_5E`/easyeffects monitor, mean -91 dB); encoder preserves silent AAC track.

## KWin background input, Jev 1.16, visual fallback, and false-positive fixes (2026-12-20)

### Objective

Fix the six reported KWin computer-use problems: foreground-only input, no
widget-tree fallback, agents avoiding Jev/image decisions, old `jev-1.14`,
no multi-input (always taking the real mouse), and false-positive click/drag
success. Working release: `0.76.5-nightly.20261220.1`.

### Changes

- **KWin helper protocol 3** (`kwin-target-helper/kwin_target_helper.cpp`,
  plugin id `cua_kwin_target_helper_p3`): background per-window input streams
  post `wl_pointer`/`wl_keyboard` events directly to the target client's
  existing resources on KWin's main thread (no activation, no real pointer or
  seat changes; native Wayland + Xwayland; transient/popup surfaces resolved by
  hit-test), one independent stream per client (second stream to same client
  refused `client_stream_conflict`), plus `GetWindowActivity` (surface commits,
  geometry/caption changes), `GetKeymap`, and stream cleanup on
  CloseStream/disconnect/effect unload. `build-local.sh` no-root build script;
  `cua-driver kwin-capture on` now targets p3 and clears the legacy key.
- **Driver background paths** (`wayland/kwin_input.rs`, `tools/{click,drag,
  scroll,type_text,press_key,hotkey,parallel_mouse_drag}.rs`,
  `double_click`/`right_click` delegate to ClickTool): background click
  (button/count/modifiers), drag (path/single), scroll, type_text (KWin XKB
  keymap planning), press_key/hotkey, and `parallel_mouse_drag` concurrent
  streams across different clients; all return `path:"kwin_target"`,
  `delivery_mode:"background"`, `observed_change` + `observation`.
- **Action verification + retry guard** (`cua-driver-core/src/action_repeat.rs`,
  contract `ActionObservation`/`ActionRepeat` on `ActionResult`,
  `from_legacy` projection): no repaint/window change after an action becomes
  `suspected_noop` + `observed_change:false`; second identical unconfirmed
  action sets `repeat.retry_blocked:true`; third is refused before input with
  `repeated_unconfirmed_action` (fresh read resets; batch/script steps exempt).
  `auto_click` propagates nested click no-effect as `action_no_observed_effect`
  instead of outer `ok:true`.
- **Jev 1.16 + one-call decide** (`decision/`, `agent_tools.rs`): allowlist
  adds `jev-1.16` as default and box-capable alongside `jev-1.14`; live probe:
  both endpoints same schema, box+noul on System One, HTTP 400 box on
  Decisions, ~369 ms SystemOne / ~385 ms Decisions image+box median, ~half
  list cost. `decide` auto-captures desktop when no image and visual shorthand
  or no state, supports `target`, `present`, `ask`+`choices`, `region`,
  `text_only`, returns `auto_captured`.
- **Widget-tree fallback / agent steering**: `get_window_state` prints degraded
  header for every unusable tree and emits `widget_tree`, `fallback_tools:
  ["auto_click","decide"]`, `escalation` naming auto_click/decide;
  `get_desktop_state` footer and `get_accessibility_tree` footer mention
  decide/auto_click; `auto_click` caches degraded windows 60 s
  (`cached_degraded_tree`), queries with `target`, forces box-capable model
  (`jev-1.16` when configured default is box-less), and clicks visual targets
  via window-targeted desktop frame (KWin background). MCP initialize
  instructions, guide decision topic (Quick start included, 17.6 KB), skills
  `SKILL/WORKFLOW/LINUX/RUNTIME/DECISION/README`, and `docs/runtime-decision-layer.md`
  updated and synced to `~/.cua-driver/skills/cua-driver`.
- Also fixed stale libei test expectations for `approach_pixel` two-frame motion
  and added `vulkan-headers` (needed to compile helper against KWin surface
  headers).

### Subagents (2026-12-20)

| Task | Session | Status |
| --- | --- | --- |
| KWin input injection capability audit | ses_d6d91d1c9ffeYIiydy4lT5J9YJ | done: direct wl_pointer/wl_keyboard resources + per-client streams recommended; popup/Xwayland caveats |
| Input action verification audit | ses_d6d91d1b3ffeAJmUVh8goyRMDv | done: false-positive root causes, observation/retry design |
| Decision/Jev usage audit | ses_d6d91d1b3ffd1n4g67hb5Fq1PN | done: jev-1.16 live probe (both endpoints, box+noul, half cost), auto-capture shorthand design, empty-tree gaps |
| KWin script/helper loading audit | ses_d6d91d1adffeHKoSkueRorkbHv | done: QML scripts load live via D-Bus unload/reconfigure; QPluginLoader pins loaded .so, fresh plugin id avoids KWin restart |
| Live KWin behavior probe | ses_d6d91d189ffe02CQnURQN6OBiX | done: reproduced foreground-only, refusals, false-positive drag/click, empty tree, jev-1.14 rejection |

### Verification

- Core lib tests: 1744 passed / 0 failed / 2 ignored; contract 86 passed;
  platform-linux 1312 passed / 1 pre-existing timing flake
  (`overlay::tests::unreported_arrival_releases_the_waiter_after_the_cap`,
  passes under X11 env), 19 ignored.
- Live helper/driver: background click on inactive/covered PROBE-V3 changed
  button count 3→4 with active window staying PROBE-MORE, `observed_change:true`
  (11 ms); background click/type/drag/scroll/hotkey/backspace all landed in
  target apps (commits observed, scroll 50.5→101.0); popup menu transient
  clicked Item One; Xwayland xmessage OK clicked (closed); parallel_mouse_drag
  two clients concurrent drag motions at same timestamps; same-client parallel
  drag refused with `client_stream_conflict` and 1/2 delivered; no-op click
  gave `suspected_noop`/`observed_change:false`, second retry_blocked:true,
  third refused `repeated_unconfirmed_action`; degraded xmessage
  `get_window_state` text/fields list auto_click/decide; `auto_click` dry-run
  attempted degraded_tree + vision_decision, second call
  cached_degraded_tree + vision_decision, live call closed xmessage.
- `decide` live: `models` includes jev-1.16(default), jev-1.14 and others;
  `ask`+`choices` auto-captured selected gray; `target` auto-captured returned
  present 0.97 + source_box; `present` 0.95; text_only state returned 0.97 at
  346 ms; gemini-decision-1 text pass; gemini-decision-1 target rejected
  decision_unsupported_capability; jev-1.14 region target auto-captured pass.
- Final rebuild verification: `auto_click` on xmessage after cached degraded
  tree used vision decision, background KWin click closed the window, and
  `click_result` reported `observed_change:true` with detail "the target window
  closed after the input" (auto_click ok:true only after real effect); KWin
  helper `kwin-capture off` then `on` unloaded/reloaded p3 protocol 3 cleanly;
  core lib tests 1744 passed / 0 failed; kwin_input unit tests passed; guide
  decision topic 16.6 KB with Quick start; installed skills synced;
  `cua-driver-fixes.patch` regenerated (1,217,595 bytes, 97 files, reverse
  check OK).
- MCP old `.3` proxy against new daemon: initialize/tools/list/get_window_state/
  click accepted, structured ActionResult carried observed_change true.
- Note: Gemini MCP bridge accepted asks but returned `state:"generating"` and
  then `timed_out` with no answer for three jobs (`gj_b01176834b6fbaca21b0`,
  `gj_5b0501120912d6da2c52`, `gj_f0b6ab90784b23c81d8b`) and `stream_stall` for
  a fourth (`gj_c4295bfe61da57103596`); bridge health reported connected, queue
  0. No Gemini advice could be collected; all design choices were verified
  locally against KWin headers/source and live behavior.

## jev-1.14 EOL removal — jev-1.16 only (2026-12-20)

- Per user: jev-1.14 is EOL; jev-1.16 has LTS support. Removed `jev-1.14` from
  `ALLOWED_MODELS` (now 4: `jev-1.16`, `gemini-decision-1`,
  `gemini-decision-2`, `gpt-6-luna-decision`); `BOX_CAPABLE_MODELS` is
  `["jev-1.16"]`; default stays `jev-1.16`. Explicit `model:"jev-1.14"` now
  fails before network with `decision_model_not_allowed`; `decide action:"models"`
  filters it out even if the Go catalog lists it.
- Updated all decision unit tests, tool descriptions/errors, DECISION/RUNTIME
  skills, docs mirror, README. Decision tests 59/59 pass. Release bumped to
  `0.76.5-nightly.20261220.2`, built/staged/restarted, live verified: version
  .2; `decide action:"models"` returns `["jev-1.16","gemini-decision-1",
  "gemini-decision-2","gpt-6-luna-decision"]` with `configured_default:
  "jev-1.16"`; explicit `jev-1.14` refused `decision_model_not_allowed`;
  default `present`/`target` calls auto-captured with model `jev-1.16` and
  worked; `gemini-decision-1` text still works; helper protocol 3 still loaded.
  Patch regenerated and committed.

## Agent window isolation design research (2026-12-20 ~21:05 local)

- Trigger: Discord background-input test sent "hello world" successfully via
  `path:kwin_target`, but Discord/Electron later requested activation and KWin's
  active window switched to `#general | 444E7835 - Discord` while OpenCode was
  restored with `bring_to_front` afterward. User asks about per-agent KDE
  virtual desktops/Activities vs Anthropic/ChatGPT-style agent window group/bubble,
  with background operation when overlaid and no human disturbance.
- Current state: OpenCode window restored active; no repo/code changes yet for
  isolation. Earlier Discord probe stray composer `a` was cleared with
  ctrl+a/backspace; only `hello world` message sent.
- Gemini ask `gj_8c84657f7b0defb35d32` (conversation `93cad255516798d8`) returned
  generating after 90 s, then `timed_out` with 0 answer chars after 120 s; no
  further polling.
- Read-only investigation subagents:
  | Task | Session | Status |
  | --- | --- | --- |
  | KWin activation/focus theft + non-activation mechanisms | ses_d6c3f51b6ffeL2joPqdDb8fKFW | done: helper never calls KWin activate; Chromium views FocusManager->Activate on background click; xdg_activation token granted because synthetic nextSerial() in trusted range; cleanest fix is plugin disconnect/filter XdgActivationV1Interface::activateRequested for protected windows (no flicker); map-time gap at global FSP=Low needs acceptfocus rule for dedicated agent identity or guard/watchdog; serial namespace + delayed windowActivated restore as defense-in-depth |
  | KDE virtual desktops/Activities/rendering/virtual output | ses_d6c3f51b5ffeTJCFV877OtYGiF | done: hidden native-Wayland windows are suspended (xdg_toplevel.suspended) + no frame callbacks; CaptureWindow returns stale last frame; BUT per-window refOffscreenRendering() via zkde_screencast.stream_window keeps hidden window rendering offscreen; krdpserver --virtual-monitor creates live rendered DRM virtual output (KScreen visible, same session); per-output desktops already enabled (true) but one eDP-1; Activities global; max 25; KWin --virtual is best isolated compositor |
  | Nested/headless display + container/VM options | ses_d6c3f51a7ffeWXvU5kiRX3jhua | done: kwin_wayland --virtual probed live headless (Virtual-0 1280x720@60, ScreenShot2 via spectacle works, ~355MiB, fake_input v6/or direct helper input); Gamescope 3.17 headless --expose-wayland ~137MiB (libei + control + pipewire) single-app option; Xvfb works software X11 no WM; KVM/podman rootless/bwrap available; existing Wayland windows cannot move—fresh instance/profile needed; private runtime + bwrap to hide host sockets for isolation |
  | Anthropic/OpenAI isolation patterns | ses_d6c3f51a6fferRIt4M1rX493o4 | done: no vendor ships host-window group; Claude computer use=container/Xvfb, Claude in Chrome=shared-profile tab group (not security boundary), Cowork=own side-panel browser/cloud sandbox, OpenAI=cloud browser/VM, Windows Agent Workspace=separate Windows session/account (preview) is closest OS primitive |
  | KWin agent-group overlay + non-activation design | ses_d6c3f519effemdsXROVogkWbu9 | done: effect scene overlay via WorkspaceScene::overlayItem with OutlinedBorderItem/ImageItem; protocol 4 SetGroup/ClearGroup/GetGroups uuid-hosted; filter/deny xdg_activation + synthetic serials; effect-only cannot cover X11/plasma-window-management/map paths—true guarantee needs small KWin core policy hook; HUD overlays appear in workspace/area captures (need capture exclusion or layer-shell companion); preview via CaptureWindow; portal dialogs never auto-group |
- Local facts so far: KWin 6.8.4 headers installed under `/usr/include/kwin` (incl.
  `xdgactivationv1.h`, `workspace.h`, `virtualdesktops.h`, `effect/effecthandler.h`);
  `kwin_wayland --virtual` and `--output-count` options exist;
  `VirtualDesktopManager` supports `setPerOutputVirtualDesktops` and
  `createVirtualDesktop`; effect API has `windowActivated`, `activeWindow`,
  `activateWindow`, `windowToDesktops`, `EffectWindow::window()` -> `KWin::Window*`;
  `Workspace::rulebook()` public; `Window::setActive`, `setKeepBelow`,
  `setSkipTaskbar/Switcher/Pager` public; no dynamic rules D-Bus interface visible.
  Xvfb/qemu/docker/podman installed; no sway/weston/cage/krfb CLI found.
- Confirmed activation root cause from KWin Plasma/6.8 `src/xdgactivationv1.cpp`:
  `requestToken()` grants a token when `input()->lastInteractionSerial() <= serial
  && display()->serial() >= serial`. Our helper sends `display()->nextSerial()`
  for synthetic pointer/keyboard enter/leave/button/key events, so those serials
  are inside KWin's trusted range; Chromium/Electron requests xdg_activation with
  the synthetic serial, gets a real token, `mayActivate` accepts it, and
  `ws->activateWindow(window)` raises+activates Discord. `Workspace::activateWindow`
  returns early only if `!window->wantsInput()`; WaylandWindow::wantsInput honors
  acceptfocus rules; effect can also monitor `Workspace::windowActivated` to
  restore human active window/stack if needed. `Workspace::activateWindow` raises
  before focus, so an effect guard must re-raise/restack human window, not just
  requestFocus.
- Confirmed hidden-desktop rendering from KWin Plasma/6.8
  `src/scene/windowitem.cpp`: `WindowItem::updateVisibility()` sets item invisible
  when `!window->isOnCurrentDesktop()` or `!window->isOnCurrentActivity()`;
  `src/scene/surfaceitem_wayland.cpp` only calls `m_surface->frameRendered(...)`
  inside paint. Thus hidden desktops/Activities stop Wayland frame callbacks
  (Chromium/Electron throttle/freeze; no normal capture/paint).
- VirtualDesktopManager::maximum() is **25** in KWin 6.8 headers (not unlimited).
  Smoke test: `kwin_wayland --virtual --socket=wayland-agent --width=1280
  --height=720` in a private XDG_RUNTIME_DIR/dbus-run-session creates the socket
  headlessly; host KWin/active window remained untouched. Full private-KWin client
  + portal/capture harness not yet built/tested (first attempt hit portal/fuse
  noise and timeout; host unaffected). Gemini ask timed out again, no advice.
  Helper `sendButton` also uses nextSerial; popup grab likely not relying on seat
  implicit grab since helper bypasses seat (verify before changing serial space).

## PhotoGIMP background drawing test (2026-12-20 ~21:36 local)

- Added temporary KWin window rule (`wmclass=gimp`, substring, `acceptfocus=false`
  force) and reconfigured KWin so PhotoGIMP's new window mapped without focus;
  backup restored and KWin reconfigured after drawing (`kwinrulesrc` byte-identical).
- Launched `/usr/bin/photogimp --no-splash` as pid 1272019; welcome dialog and
  New Image dialog closed/driven via background `click` on GIMP windows; switched
  to Paintbrush via `press_key b` (PhotoGIMP maps P to Paths), set brush Size
  16.00 via right-dock spinbutton (`click` 1833,227 + ctrl+a + `16` + Enter).
- Drew house on 1920x1080 canvas with 19 background `drag` strokes + knob click
  (`route:synthetic_events`, `delivery.mode:background`, path kwin_target): walls,
  roof triangle + overhang, chimney, door, window panes, ground line. All actions
  observed_change true; user's active window stayed in Brave Origin and GIMP
  `active:false` throughout. Temporary rule removed; GIMP remains open/inactive
  with unsaved `*[Untitled]-1.0`. Verification screenshot:
  `/tmp/opencode/gimp-house-small.png` (full `/tmp/opencode/gimp-house.png`).

## Agent cursor overlay target-visibility fix (2026-12-20 evening)

- User report: agent cursor overlay floats above all windows even when its target
  is covered/in the background; should follow window visibility/layers.
- Root cause: native Wayland layer-shell overlay (`platform-linux/src/wayland/overlay.rs`)
  uses `Layer::Overlay` and ignores `OverlayCommand::PinAbove` / `pinned_wid`.
- Implementation (protocol 4):
  - KWin helper C++: bump `kProtocolVersion=4`, add `GetWindowExposure(uuid, x, y)`
    using current desktop/activity/shown/ready/lock checks + `InputRedirection::findToplevel`
    probes around hotspot (24 px); identifies `cua-agent-cursor` layer-shell scope.
  - Rust `kwin_helper.rs`: `PROTOCOL_VERSION=4`, `EXPOSURE_PROTOCOL_VERSION=4`,
    plugin `cua_kwin_target_helper_p4` with legacy p3 cleanup/unload, persistent
    exposure worker (`cua-kwin-exposure` thread, persistent zbus connection),
    `WindowExposure` parser.
  - Rust `wayland/overlay.rs`: per-cursor `TargetExposureCache`, polls helper on
    `PinAbove`/commands and every 120 ms while a pinned cursor is revealed; sets
    `RenderStateCore.pinned_target_off_workspace` so hidden cursors paint
    transparent/clear; trajectory probe uses destination hotspot.
  - Build metadata updated (`build-local.sh`/`CMakeLists.txt`/`install.sh`, p4);
    helper README/LINUX/DECISION docs updated; version bumped `.3`.
  - Unit tests added for exposure gating/polling/unpin/fallback and parser; helper
    build installed p4; overlay tests 44 pass; kwin_helper tests 7 pass.
- Pending: release build finish, stage `.3`, restart daemon, load p4 (unloads p3),
  live verify exposure and cursor hidden when GIMP covered / visible when exposed.
- Follow-up fixes applied before final release build: `turn_on` unloads legacy p3
  before writing p4 autostart (avoids `clear_autostart` deleting p4 key); query
  failure preserves previous hidden state; desktop-scope click/drag/scroll and
  keyboard actions send `Unpin` so stale window pins never hide desktop cursor.
- Final verification (2026-12-20 ~22:30 local):
  - Built release `0.76.5-nightly.20261220.3` (forgot correct binary path first,
    re-staged `src/libs/cua-driver/rust/target/release/cua-driver` correctly),
    restarted daemon; `cua-driver --version` = `.3`.
  - First p4 build failed to load inside KWin (`LayerShellV1Window` meta-object
    not exported). Removed that dependency; `findToplevel` already skips the
    cursor overlay's empty input region; rebuilt p4 and migrated: p3 unloaded,
    p4 loaded, `GetVersion`=4, status `loaded (protocol 4), starts with KWin`,
    `kwinrc` only `cua_kwin_target_helper_p4Enabled=true`.
  - `GetWindowExposure`: covered GIMP @ (600,650) -> `exposed:false`; active
    OpenCode @ (600,650) -> `exposed:true`; point outside GIMP -> `exposed:false`.
  - Live overlay buffer reads via KWin ScreenShot2 `CaptureWindow`: unpinned at
    (1800,60) alpha bbox (1787,52,1823,92); pinned to active OpenCode @ (900,300)
    alpha bbox (887,291,923,331); pinned to covered GIMP @ (600,650) alpha bbox
    **None** (fully transparent); unpinned again visible; moved back to covered
    GIMP at end -> alpha bbox None. Active window stayed OpenCode throughout.
  - Tests: overlay 44 pass; kwin_helper 7 pass; desktop_click_arrival 6 pass;
    kwin_helper_contract 7 pass. Skills synced.

## PhotoGIMP red rocket background test (2026-12-20 ~23:20 local)

- Cleared the house using background `hotkey ctrl+a`, `press_key delete`,
  `hotkey ctrl+shift+a` on GIMP main pid 1272019 (window id 3758096386),
  then confirmed white canvas.
- Used GIMP's Python Console (opened via background `/` action search and typed
  through KWin target input) only to set context color / brush size / deselect
  (`Gimp.context_set_foreground`, `context_set_brush_size`, `Selection.none`).
  Closing the console was required before canvas drags worked (plugin window is
  modal for GIMP main interaction).
- Drew rocket via background KWin drags on GIMP main: red `#e02020` size 80/40/20
  brush body, nose cone, fins; white `#ffffff` + light blue `#6ec6ff` porthole
  brush dabs; orange `#ff8c00` + yellow `#ffe066` flame strokes. Final screenshot
  `/tmp/opencode/rocket-final.png` (GIMP remains open unsaved, inactive).
- Focus leak observed: opening GIMP Python Console mapped a new GIMP plugin
  window, which activated GIMP at some point during the task (no temporary
  no-focus rule this time). Restored the user's active Brave Origin YouTube
  window with `bring_to_front`; verified active is Brave, GIMP inactive, and
  pinned cursor overlay hidden again (`overlay alpha bbox None`). Future
  background GIMP work should pre-create the temporary `acceptfocus=false` rule
  or avoid spawning plugin dialogs.

## PhotoGIMP clean background redraw — no Python Console (2026-12-20 late)

- Repeated the clear + red rocket task using only GIMP main-window controls,
  background drags, and the foreground color dialog under the temporary KWin
  `acceptfocus=false` rule (wmclass=gimp); no Python Console/plugin windows.
- Cleared the previous rocket with `Ctrl+A`/`Delete`; deselected via action
  search `select none` (GIMP uses `Ctrl+D` in this PhotoGIMP config) at end.
- Colors set in the background `Change Foreground Color` dialog (hex entry):
  red `#e02020`, white `#ffffff`, light blue `#6ec6ff`, orange `#ff8c00`,
  yellow `#ffe066`; brush sizes set via right-dock Tool Options size spinbutton.
- Active window remained the user's Brave Origin YouTube window throughout
  (including after rule restore); GIMP stayed inactive; no plugin windows;
  pinned cursor overlay buffer alpha bbox `None` (covered GIMP target). Restored
  `kwinrulesrc` byte-identical; final screenshot:
  `/tmp/opencode/rocket2-deselected.png`.

## Benchmark-driven CUA-driver improvements (2026-12-21)

### Objective

Fix top blockers exposed by interactive Quiz Parampaa benchmark: KWin background
hover/relative pointer (protocol 5), hover-accurate capture/exposure, helper
discovery latency, action verification/repeat guard, moving-target tracker
plumbing, and CLI session ergonomics.

### Active implementation scope

- KWin helper p5: `hover`/`relative` SendBatch ops, `has_relative_pointer` on
  OpenStream, `GetWindowExposureRect(uuid)` for live visible capture; p4→p5
  migration; plugin/build/install p5.
- Rust KWin adapter: cached trusted helper discovery (remove ~20 gdbus per
  click), held hover stream + release hooks, `move_cursor` KWin background
  hover (`path:kwin_target`, `hover_delivered:true`), relative pointer API.
- CLI: `--session` propagation, auto-snapshot retry for
  `screenshot_context_missing`, skip telemetry wrapper when disabled.
- Tracker/decide: `track init` with exact ring `capture_id` and capture
  timestamps; predictive/usable metadata; click-no-effect propagation; ring
  completion timestamps.
- Action verification: observed_change:true no longer clears repeat guard;
  KWin wording states generic activity does not prove causation.

### Subagents (implementation in progress)

| Task | Session | Status |
| --- | --- | --- |
| KWin helper protocol 5 C++ | ses_d6a228c2bffelrNfrV8wYgQdsj | done: p5 built/installed |
| KWin Rust protocol5/hover adapter | ses_d6a228c1cffdaaTwflQKWx4qg7 | done: p5 adapter, held hover, trust cache, capture live path |
| CLI session ergonomics | ses_d6a228c19ffeb3QyMIH0zA78t3 | done: --session, auto-snapshot native, telemetry skip |
| Tracker capture plumbing | ses_d6a228c17ffeuT50fJml81NaPd | done: track capture_id/timestamps/click-no-effect |
| Action repeat/verification wording | ses_d6a228c15ffeguzAEqAZDqLGLr | done: wording/shared mapper |

Adversarial QA sessions completed:
- KWin protocol5/capture QA ses_d6a03489fffev7X81ryAjuxnyR
- Tracker/CLI/repeat QA ses_d6a034898ffegg8WSoNg2fmrYj
- Docs/contracts QA ses_d6a034897ffeKjrKP7nTHjFxuc

Audit sessions completed:
- KWin hover design ses_d6a31a798ffeoERRwp1jNF1ANS
- Hover capture mismatch ses_d6a31a78affdfm754dXR6wjzng
- Action verification/latency ses_d6a31a789ffeSNFvQPEtVlI7MS
- Jev/tracker pipeline ses_d6a31a786ffePHNPDT2pPTZrOY
- Contracts/tests/versioning ses_d6a31a784ffebRa6K8JfZ24YPL
- CLI ergonomics ses_d6a31a776ffemDxJFRbNx1jK16

### Key audit findings

- KWin coordinate click spawned 20 gdbus processes (5 probes × 4 resolutions);
  drag 15. Cache/direct persistent D-Bus needed.
- Window-scoped move_cursor only moved overlay; helper protocol 3 had motion
  op but no hover/held-stream semantics. KWin helper p5 reuses OpenStream +
  SendBatch, adds hover/relative, has_relative_pointer, full-window exposure.
- get_window_state uses isolated CaptureWindow (no prePaint/popups/effects);
  hover-only Ruffle content requires live CaptureArea when target fully
  exposed; fallback CaptureWindow for covered/unsafe cases.
- Remote jev ~0.4–1s/call; high-FPS layer is local tracker. track init needs
  capture_id/timestamp from exact frame; sidecar history seeding remains.
- session CLI `--session` was ignored on normal calls; anonymous sessions
  ended before next process so snapshots vanished.

### QA fixes applied (2026-12-21)

- Session/runtime cleanup now calls `kwin_input::release_hover()`.
- `track`/`auto_click` nested desktop clicks run in
  `desktop_capture_scale::without_native_mapping` so a prior capped
  `get_desktop_state` cannot rescale native frame coordinates.
- CLI auto-snapshot requests `max_image_dimension:0` so retried caller pixels
  stay in native window coordinates; tests updated.
- Action repeat reverted to treating `observed_change:true` / `confirmed` as
  delivered for guard clearing (otherwise repeated repainting keys/clicks were
  refused); fingerprint now includes `target`, `coordinate_frame`, `path`,
  `hold_ms`, `key_events`, `wait_for_cursor`.
- `capture_visible` gated by `kwin_access::allowed()` + `knows_window`, checks
  returned CaptureArea dimensions, and helper `call_once` now timeout-bounded.
- Trust cache generation counter prevents stale concurrent writes; zoom keeps
  strict PID validation and passes PID to fallback capture.
- `move_cursor` window-target + `coordinate_frame:"desktop"` now translates to
  window-local and stays on background window hover instead of moving the real
  pointer.
- Docs updated for KWin protocol5/hover/capture/caching/CLI/track/repeat
  semantics; helper driver test now expects background delivery; helper
  install --uninstall removes user-local p5 and legacy plugin files.

### Live verification so far (pre-QA-fix build .4)

- Staged .4, restarted daemon, `kwin-capture on` migrated p4→p5: status
  `loaded (protocol 5), starts with KWin`; kwinrc only p5Enabled.
- Background KWin `move_cursor` on native Wayland PyQt probe: probe received
  enter/hover (hovered true, local x300 y172 for requested 300,200 including
  28px decoration), active window stayed OpenCode; `get_window_state` before red
  (179,38,30) after green (24,165,88), 640x448.
- No-target move released hover (probe hovered false); click after held hover
  succeeded path kwin_target, wall ~107 ms, observed generic commit +2.
- Exposed probe: helper GetWindowExposureRect fully_exposed true frame
  640,448 at 640,302; live capture green 640x448.
- CLI `--session` persistent snapshot + click with --no-auto-snapshot succeeded;
  anonymous auto-snapshot click succeeded; output screenshot_context works.
- Tracker live: capture_gate frame capture_id 1, track init with capture_id
  returned captured_at/captured_mono_ms/capture_us, state tracking, backend
  nano, usable true, last_sample_age 479 ms; update/predict state tracking and
  usable true.
- Build .4b in progress after QA fixes; need restage, live recheck, full tests,
  patch regen, skills sync, final response.

### Final verification (2026-12-21 post-QA build .4b)

- Staged rebuild `.4` (`cua-driver 0.76.5-nightly.20261220.4`), daemon restarted;
  KWin helper `loaded (protocol 5), starts with KWin`.
- Live KWin background hover on native Wayland PyQt probe:
  `move_cursor` window target with desktop-frame coords delivered hover
  (`hovered:true`, local 300,172 requested 300,200 including 28px decoration),
  active window remained OpenCode; before capture red (179,38,30), after
  capture green (24,165,88), both 640x448. No-target move and end_session both
  released hover (`hovered:false`). Exposed probe GetWindowExposureRect
  fully_exposed true, frame 640x448 at 640,302.
- Warm background KWin click wall latency: 54 ms (first after process setup
  107–109 ms), down from ~250–300 ms before trust-cache fix; action result
  `observed_change:true` generic wording; repeated observed-active clicks no
  longer blocked by repeat guard.
- CLI `--session` persistent snapshot + click with `--no-auto-snapshot`
  succeeded; anonymous auto-snapshot now requests `max_image_dimension:0`
  and succeeded; output screenshot_context works.
- Tracker live: capture_gate frame capture_id, track init with capture_id
  returns captured_at/mono/us, backend nano, usable true; update/predict usable.
- Final tests: cua-driver-core lib 1756 passed/2 ignored; cua-driver binary
  462 passed; platform-linux 1272 passed/1 pre-existing overlay timing flake
  (overlay::tests::unreported_arrival_releases_the_waiter_after_the_cap,
  unrelated); contract parity, guide, contract-generator --check passed;
  helper C++ built locally p5; Python/shell helper test scripts py_compile/
  bash -n passed. Live helper hover/capture/CLI/tracker tests substituted for
  the podman helper suite.
- Residual QA notes not changed: KWin helper D-Bus methods trust same-user
  session peers (pre-existing architecture), raw synthetic streams share real
  seat wl_pointer/keyboard resources (pre-existing), helper-side closeStream
  key-release/implicit-grab edge cases and relative motion scaling need a
  future helper ABI bump/reload; public ActionResult projection does not expose
  raw hover_delivered/path fields (text summary and delivery route carry it);
  overlay timing test remains timing-flaky in this environment.

## KWin target-window highlight border (2026-12-21)

### Objective

Add a visible highlighted border around the KWin window controlled by
cua-driver, after consulting Gemini and verifying KWin API advice locally.

### Advice and design decision

- Gemini (`gj_23ea020ffacaf0dbf3d7`, chat, 8.8 KB) recommended an in-process
  KWin effect rather than a separate layer-shell surface, because it gets
  exact stacking/occlusion and zero-lag compositor tracking and creates no
  input/focus surface. Its `paintWindow()` suggestion was corrected by local
  KWin 6.8.4 source/header inspection: `paintWindow()` has no public
  immediate-mode rectangle primitive; KWin exposes `KWin::OutlinedBorderItem`
  (`scene/outlinedborderitem.h`), which is already used by KWin's own scene
  graph. KWin effect `QuickSceneEffect`, `EffectFrame`, and global
  `Workspace::outline()` were rejected (input grab/not public/shared QML).
- Border = `OutlinedBorderItem` child of the target window's
  `WindowItem::windowContainer()` (`z=1`), stroke inside frame (3 logical px,
  session-colored, outer window radius minus thickness). Parent-child scene
  structure gives automatic move/resize/transform/stacking tracking, natural
  clipping under higher windows, and automatic hide on minimize/off-desktop/
  activity/show-desktop/screen lock with no polling and no focus/input change.
  Layer-shell border fallback was rejected (always-on-top floating over
  occluders, polling delay, full-output SHM redraw, capture inclusion).

### Changes (2026-12-21)

- KWin helper protocol 6 / plugin `cua_kwin_target_helper_p6`:
  `SetWindowBorder(cursor,uuid,optionsJson)`, `ClearWindowBorder(cursor)`,
  `GetWindowBorders()`. Strict color/thickness validation; atomic replacement;
  per-cursor independent borders; owner D-Bus watcher clears borders when the
  driver connection dies; clear on window `closed`/destroyed/effect unload;
  screen-lock refusal for Set; `SetWindowBorder` never activates/raises/
  focuses/restacks/touches input. Updated CMakeLists/build-local/install.sh/
  json/tests/README. `build-local.sh` built and installed p6; isolated headless
  KWin smoke test passed (protocol 6 Set/Get/Clear, invalid options preserve
  existing border, owner disconnect clears, target close clears). Main KWin
  host was not reloaded by the helper agent.
- Rust `platform-linux/src/wayland/kwin_helper.rs`: `PROTOCOL_VERSION=6`,
  `BORDER_PROTOCOL_VERSION=6`, p6 effect/legacy p5 migration,
  nonblocking process-persistent `cua-kwin-border` worker with persistent zbus
  connection, desired/applied reconciliation, reconnect/reapply, 1 s
  GetWindowBorders liveness verification; API `set_window_border`,
  `clear_window_border`, `clear_all_window_borders`. 13 kwin_helper tests pass.
- Rust `platform-linux/src/wayland/window_border.rs` + hooks: bridge maps
  cursor/session key + synthetic window ID to helper border using
  `session_fill_hex(key)`, gated on KWin/Wayland, `draws_cursor` (human-origin
  suppression) and global overlay enabled (`--no-overlay` disables border).
  `overlay::try_send_command_for` mirrors `PinAbove`/`Unpin` to border
  show/clear; `overlay::remove_cursor` clears on session/runtime end; keyboard
  positioning marks/clears for all sessions; explicit target marks in
  `scroll`, `double_click`/`right_click` element paths, `invoke_menu`,
  `bring_to_front`, `set_window_frame`, and KWin background `type_text`;
  desktop pointer/keyboard branches clear previous target (`move_cursor`
  desktop now also unpins; `scroll` desktop now Unpins unconditionally).
- Version bumped to `0.76.5-nightly.20261220.5` (VERSION, Cargo.toml,
  Cargo.lock workspace packages, stage_release.sh, README). Docs/skills updated
  (README, kwin-window-capture, cursor-themes, action-support, RUNTIME, LINUX,
  DECISION + runtime mirror, helper README).
- New live verification harness `/tmp/opencode/border_probe.py` (solid-color
  PyQt6 window with command-file resize/minimize/restore) and
  `/tmp/opencode/live_border_test.py`.

### Subagents (2026-12-21)

| Task | Session | Status |
| --- | --- | --- |
| KWin 6.8 effect/scene border feasibility audit | ses_d692fa9ceffezbFvrqhg2B5UFl | done: OutlinedBorderItem child of windowContainer recommended |
| Layer-shell border architecture audit | ses_d692fa9ceffd6Ts7xcJyM0ydyp | done: recommended helper scene item instead |
| Border trigger/semantics audit | ses_d692fa9c7ffeHEhcpeywfWMDxg | done: Linux target tracker/PinAbove-Unpin lifecycle inventory |
| Contract/docs/test touchpoints audit | ses_d692fa9c5ffe0gIe6WDFzaJ00o | done: protocol 6/p6 migration, capture/docs notes |
| KWin helper p6 C++ implementation | ses_d691fd702ffeswqBAhhaBcq9Rc | done: p6 built/installed, isolated headless smoke passed |
| Rust kwin_helper p6/worker | ses_d691fd701ffeVjH9Kpz65wCnn9 | done: worker + tests, 13/13 pass |

### Verification (2026-12-21)

- Release `0.76.5-nightly.20261220.5` built and staged
  (`~/.cua-driver/packages/releases/0.76.5-nightly.20261220.5-x86_64-unknown-linux-gnu`),
  daemon restarted; `cua-driver kwin-capture on` migrated p5→p6:
  `kwin helper: loaded (protocol 6), starts with KWin`, qdbus `GetVersion` = 6,
  `kwinrc` has only `cua_kwin_target_helper_p6Enabled=true`.
- Live harness `/tmp/opencode/live_border_test.py` passed **12/12** checks on
  native Wayland PyQt6 probes:
  - Background click on probe A produced one border, exact session color
    `#e85262` at all four frame edges (top/bottom/left/right pixel values
    `232,82,98`), frame 640x448 at 640,302; active window remained probe A.
  - Resize to 520x360 client (frame 520x388 at 700,332): border moved/resized
    automatically with exact color; minimize hid border (background pixels
    restored), restore brought exact border back.
  - Second session target B produced independent border `#f784aa` at B's frame
    640x448 at 640,302; ending B's session cleared only B, A's border remained;
    no-target overlay `move_cursor` cleared A; final desktop capture had no
    border. Occluded A border did not paint over covering B (B body pixels
    remained `122,79,154`).
- Supplementary live checks: background `type_text` marked C's border
  (`#60daae`, active unchanged), window-target `move_cursor` marked border
  (`#4ccce0`, exact edge pixels), `end_session` cleared; an existing D border
  disappeared after daemon restart, confirming helper owner-disconnect cleanup.
- Unit tests: `kwin_helper` 13 passed, `window_border` 2 passed; helper p6 built
  locally and passed isolated headless KWin smoke test (protocol 6, Set/Get/
  Clear, invalid options atomic preservation, owner disconnect, target close);
  Python/shell helper tests py_compile/bash -n passed.

- Full platform-linux suite: **1343 passed, 1 failed, 19 ignored**; the sole
  failure is the pre-existing timing test
  `overlay::tests::unreported_arrival_releases_the_waiter_after_the_cap`, which
  passed when rerun with `WAYLAND_DISPLAY` unset and `DISPLAY=:0` (1 passed).
- Installed skills synced from `rust/Skills/cua-driver` to
  `~/.cua-driver/skills/cua-driver`; `cua-driver-fixes.patch` regenerated
  (113 files, 1,591,269 bytes, reverse-apply check OK) and root changes
  committed.
