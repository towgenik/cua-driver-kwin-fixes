# Runtime decision, capture gate, and local tracking

Cua Driver includes an in-daemon visual decision layer. OpenCode Go System One /
OpenAI Decisions models answer typed `choice`, `score`, `noul`/`predicate`, and
`box` questions over a fresh screen capture and return compact JSON — no
screenshot enters the main agent's context. Prefer `decide` over loading a
screenshot whenever you only need an answer, a yes/no check, or a target
coordinate; use `auto_click` to locate and click a target in a known window.
A local CPU patch tracker handles per-frame motion after one detect call. No
generative text model runs inside `cua-driver`.

## Quick start: ask the screen

`decide` auto-captures the desktop when no image is given (or when a visual
shorthand is used), so one call replaces capture + screenshot + reasoning:

```bash
# Locate a target (box + paired presence; returns boxes.target.source_box)
cua-driver call decide '{"session":"run-1","target":"green Export button"}'

# Ask a question with options (choice)
cua-driver call decide '{"session":"run-1","ask":"Which option opens Settings?","choices":{"A":"Preferences","B":"Advanced","C":"Help"}}'

# Yes/no probability or urgency score
cua-driver call decide '{"session":"run-1","present":"Is a confirmation dialog open?"}'
```

- `target` → `box` question `target` (+ automatic `target_present` noul);
  read `boxes.target.present` then use `boxes.target.source_box` (original
  capture fractions) for clicks/tracking.
- `ask` + `choices` (object `{value: description}` or array of strings) →
  `choice` question `answer`; `ask` alone → `noul` question `answer`.
- `present` → `noul` question `present`.
- Optional `region:{x,y,width,height}` restricts the automatic capture;
  `text_only:true`, or supplying `state` alone without a visual shorthand,
  keeps a text-only call. A visual shorthand with explicit `state` still
  auto-captures. Full `questions` maps still work and may be combined with
  shorthands (ids must not collide).
- Why not a screenshot: `decide` returns ~hundreds of bytes of typed JSON and
  keeps the image inside the daemon (≈0.35–0.45 s, ≈7–10e-6 list cost for
  `jev-1.16`), while a screenshot sends a full PNG to the main model and costs
  far more tokens/latency for the same answer.

## Prerequisites and platform support

- **Raw in-daemon capture** is installed by `platform-linux` (KWin
  `ScreenShot2.CaptureArea` for regions, `CaptureWorkspace` for full desktop;
  PNG decode is only a fallback). It powers `capture_gate`, `track`, `decide`
  `capture`/`capture_id` images, and `auto_click`'s visual fallback. Other
  hosts/backends have no registered raw provider and return `capture_unavailable`
  for those paths. `stream_actions`, non-vision `auto_click` routes, file/data
  decision images, and text-only decisions are portable.
- **Decision API key** is read at runtime only from KDE KWallet with fixed
  program/args `kwallet-query kdewallet -r opencode-key-computer-use` (install
  your distro's KWallet CLI package providing `kwallet-query`, unlock the
  wallet, and store the entry; for example
  `read -rsp 'key: ' k; echo; printf '%s' "$k" | kwallet-query -w opencode-key-computer-use kdewallet; unset k`).
  It is
  never accepted from tool arguments, `~/.cua-driver/config.json`, environment
  variables, or logs; there is no key config option. On hosts without KDE
  KWallet, `decide` fails closed with `decision_key_unavailable`.
- **Local tracker** runs one persistent Python sidecar per daemon
  (`python3` with `numpy` is required; no network or ML service). OpenCV
  `TrackerNano` is used automatically when the selected Python has
  `cv2.TrackerNano_create` and the two NanoTrack ONNX weights are found; if not,
  the sidecar uses its NumPy NCC fallback. `TrackerVit` is never used.

## Tool index

- `decide` — allowlisted OpenCode Go System One/Decisions typed questions
  (`noul`/`predicate`, `choice`, `score`, `box` + presence companion).
- `capture_gate` — raw in-daemon `change`/`stable`/`frame` gate and per-session
  `capture_id` frame ring; optional trigger PNG.
- `track` — detect-once local CPU tracker (`init`/`update`/`predict`/`run`/
  `stop`/`status`/`ping`/`list`) with score/NCC gates, bounded coasting,
  `requery_needed`, velocity lead, and optional click.
- `stream_actions` — paced, optionally gated safe action sequence (up to 500
  steps, 10 min budget) with per-step results and final observe.
- `auto_click` — non-vision-first router: element token → browser DOM ref →
  AT-SPI lookup → one visual `decide` box+presence fallback; `dry_run` supported.

## OpenCode Go decision models

`decide` is the single decision tool. The client hardcodes
`https://opencode.ai`, disables redirects, accepts no base-URL override in
production, and rejects every endpoint or model outside the exact allowlist.
The key is held in zeroizing memory and scrubbed from response values/errors.

Allowlisted models (exact, case-sensitive ids):

| Model | Allowlisted endpoints | Box | Live benchmark accuracy | P50 text / PNG / JPEG | Overall P50 / P95 | Avg cost/call |
| --- | --- | --- | --- | --- | --- | --- |
| `jev-1.16` (**default, LTS**) | System One + Decisions | **native System One only** (HTTP 400 on Decisions) | 100% (live 2026-12-20: box+noul, choice, score, noul; inline+assets images on both endpoints) | ~365 text / ~357–369 image+box / ~385 Decisions ms median | ~0.4–0.9 s | ~$8e-6 text, ~$17e-6 image+box |
| `gemini-decision-1` | System One + Decisions | no (HTTP 400; rejected locally) | 100% (44/44 System One, 44/44 Decisions) | 495–532 / 776–984 / 912–1292 ms | 778–978 / 1094–1616 ms | ~$96–97e-6 |
| `gemini-decision-2` | System One + Decisions | no (HTTP 400; rejected locally) | 100% (44/44 System One, 44/44 Decisions) | 423–432 / 928–1091 / 1025–1200 ms | 840–1032 / 1462–1657 ms | ~$95e-6 |
| `gpt-6-luna-decision` | System One + Decisions | no (HTTP 400; rejected locally) | 100% (44/44 System One, 44/44 Decisions) | 556–564 / 716–752 / 762–779 ms | 712–722 / 1261–1281 ms | ~$65e-6 |

Benchmark evidence: the 2026-12-20 `jev-1.16` live probe confirmed identical
schema on both endpoints, box+noul on System One (`present 0.98`, valid box),
inline image and `assets` image input, HTTP 400 for box on Decisions, ~369 ms
SystemOne / ~385 ms Decisions median for image+box+choice, and roughly half
the list cost of the EOL `jev-1.14`. `jev-1.16` is the default, LTS model and
the only box-capable model on native System One. `jev-1.14` is end-of-life and
rejected (`decision_model_not_allowed`). Other allowlisted models reject box
(`HTTP 400` / `decision_unsupported_capability`).

Switch per call with `"model"` and `"endpoint":"systemone"|"openai_decisions"`.
`endpoint:"auto"` (default) selects native System One for box requests and the
configured default endpoint (`systemone` unless overridden) otherwise.

### Exact request parameters

```json
{
  "session": "run-1",
  "model": "jev-1.16",
  "endpoint": "auto",
  "state": "Optional text, JSON object/array, or description of the state.",
  "questions": {
    "target_present": {"type": "noul", "instructions": "Is the green Export button visible?"},
    "target": {"type": "box", "instructions": "Locate the green Export button."},
    "intent": {
      "type": "choice",
      "instructions": "Which action is intended?",
      "criteria": {"export": "Export report", "cancel": "Close"}
    },
    "urgency": {
      "type": "score",
      "instructions": "How urgent is the alert?",
      "criteria": ["low", "medium", "high"]
    }
  },
  "image": {"source": "capture", "region": {"x": 560, "y": 212, "width": 800, "height": 628}},
  "images": [
    {"source": "capture_id", "capture_id": 42, "max_capture_age_ms": 5000},
    {"source": "file", "path": "/abs/frame.png"},
    {"source": "data_url", "data_url": "data:image/png;base64,..."},
    {"source": "base64", "data": "..."}
  ],
  "presence_threshold": 0.5,
  "max_capture_age_ms": 5000
}
```

- **Questions** are a non-empty map of id → object:
  - `noul` (or `predicate`) — probability in `[0,1]`; `instructions` string.
  - `choice` — `criteria` is a map `optionValue -> description`; the response
    choice is validated against those exact keys.
  - `score` — `criteria` is an ordered array of level strings; response score
    is a finite non-negative number.
  - `box` — requires non-empty `instructions`; supported **only** for
    `model:"jev-1.16"` (default, LTS) with `endpoint:"systemone"` (or `auto`).
    `decide` returns `decision_unsupported_capability` before the network for
    any other model/endpoint.
- **Box + presence pairing:** every `box` question automatically adds a
  companion `<id>_present` question in the same parallel request (`noul` on
  System One; library-level Decisions requests use `predicate`). Read
  `boxes.<id>.present` (companion probability `>= presence_threshold`, default
  0.5) and `boxes.<id>.probability`; act only when `present` is true. When
  absent, `boxes.<id>.box` is `null` (provider edges may still exist when
  absent; box confidence is not a presence signal).
- **Box coordinates:** `boxes.<id>.box` contains normalized
  `top/bottom/left/right` fractions relative to the prepared image (with
  `confidence`). `boxes.<id>.source_box` contains the same edges mapped back
  through resize/padding to the original capture/image (`left/top/right/bottom`
  fractions, no `confidence`). Use `source_box` for clicks/tracking; for a
  `capture` image, `desktop_x = origin_x + source_box.left/right * capture_width`,
  `desktop_y = origin_y + source_box.top/bottom * capture_height`.
- **System One wire shape (automatic):** `{"model","state", "questions": <map>}`;
  `state` is text, JSON object/array, or an array of text + `image_url` parts
  `{"type":"image_url","image_url":{"url":"data:..."}}`. `TypeSafe-Danger-Zone-Images: true`
  is sent for media/box requests. Text-only `state` defaults to empty text.
- **OpenAI Decisions wire shape (automatic):** `{"model","input","questions":[ ... ]}`
  with `input` as a string for text-only calls or a message array
  `[{"role":"user","content":[{"type":"input_text",...},{"type":"input_image","image_url":"data:..."}]}]`
  for media; questions are array items with `name`, `type`
  (`predicate|choice|score`), instructions and `choices`/`levels`. `box` is
  rejected before network here.
- **Images:** `image` and `images[]` sources are `capture` (live raw capture,
  optional `region`), `capture_id` (must be in this session's capture-gate
  frame ring, age checked against `max_capture_age_ms`, default 5000), `file`
  (`path`), `data_url`, or `base64` (`data`; alias `bytes`). Input cap is 16
  MiB per image. Preparation is in-daemon: JPEG EXIF or PNG `eXIf` orientation
  is applied/reactified upright, metadata is stripped, images are resized to
  fit 280–1568 px per side and 78,400–2,458,624 pixels (tiny images are
  upscaled; extreme aspect ratios are padded on a white canvas and reported
  with content-rect metadata), and output is baseline JPEG q90 or PNG when
  transparency is present/forced. `prepared_images[]` carries
  `width/height/source_width/source_height/content_offset_x/y/content_width/height/format/mime/bytes`,
  plus capture origin/age when applicable.
- **Response:** `ok`, `endpoint`, `requested_model`, `model`, `provider`, `id`,
  `status`, `latency_ms`, `answers` (raw provider shape), `canonical_answers`,
  `extracted` (typed values for noul/choice/score), `boxes` (presence-gated
  interpretation + `source_box`), `usage`, `prepared_images`, `auto_captured`,
  `box_noul_pairs`, `presence_threshold`.
- **`action:"models"`:** returns allowlisted models present in the live Go
  catalog (`GET /inference/go/v1/models`) and `configured_default`. Results are
  filtered to the allowlist and order; the raw catalog is never exposed.
- **Validation/authorization:** `decide` validates action, model, endpoint, questions, capability, and image preparation before retrieving the KWallet key or opening a network connection; typed answer extraction fails closed on missing, wrong-type, out-of-criteria, or refused answers. Raw-capture/decision/auto-click tools participate in the `private_observation` authorization adapter; `decide` accepts local `file` images only through caller-provided paths.
- **Errors (fail closed):** `decision_model_not_allowed`,
  `decision_endpoint_not_allowed`, `decision_unsupported_capability`,
  `decision_invalid_config`, `decision_key_unavailable`,
  `decision_transport_error`, `decision_http_error`, `decision_redirect_rejected`,
  `decision_refused`, `decision_missing_answer`,
  `decision_unexpected_answer_type`, `decision_invalid_answer`,
  `decision_invalid_image`, `decision_missing_state`,
  `decision_invalid_questions`, `decision_unsupported_placement`,
  `decision_invalid_response`, `stale_capture`; plus `invalid_arguments` for
  local schema errors. The key is scrubbed from all errors. Missing, malformed,
  wrong-type, out-of-criteria, or refused answers fail the call rather than
  being silently omitted.

## Capture gate and local tracking

### `capture_gate`

`capture_gate({session?, mode?, region?, threshold?, pixel_delta?, stable_ms?,
timeout_ms?, poll_ms?, ring_capacity?, max_ring_bytes?, require_change?,
include_frame?, include_image?})` polls raw frames in-daemon with a bounded
per-session ring (cleared when the session ends).

| Parameter | Default | Range / notes |
| --- | --- | --- |
| `mode` | `"change"` | `change`, `stable`, or `frame` |
| `region` | full desktop | `{x,y,width,height}` desktop action-frame pixels; tight ROI is milliseconds |
| `threshold` | `0.02` | 0..1 changed-pixel fraction required to count as changed |
| `pixel_delta` | `12` | 0..255 per-channel tolerance |
| `stable_ms` | `0` | 0..120000; unchanged duration for `stable`, or post-change settle duration in `change` |
| `timeout_ms` | `3000` | 1..120000 |
| `poll_ms` | `35` | 1..60000 target capture cadence |
| `ring_capacity` | `8` | 1..16 frames retained in this session ring |
| `max_ring_bytes` | 64 MiB | 1..256 MiB; frames larger than the whole budget are not stored |
| `require_change` | `false` | `stable` mode only: require a change before stability can fire |
| `include_frame` | `false` | internal raw-frame retention (never serialized) |
| `include_image` | `false` | attach trigger PNG; only when the gate fired |

Modes: `change` fires when changed fraction from baseline reaches `threshold`
(after optional `stable_ms` settle); `stable` fires after screen content is
unchanged for `stable_ms` (with `require_change:true` requires a change first);
`frame` returns one capture immediately (`reason:"single"`). Result fields:
`fired`, `timed_out`, `reason` (`changed`/`changed_stable`/`stable`/`single`/`timeout`),
`capture_id`, `baseline`/`current` descriptors (width/height/origin/timestamps
including `captured_mono_ms` and `capture_us` completion stamps/latency/diff),
`changed_pixels`, `changed_fraction`, `mean_abs_diff`, `waited_ms`,
`polls`, `captures`, `capture_latency_ms_avg`, `ring_*`, and `image`
`{requested,included,mime,width,height,capture_id,error}` when `include_image`
is requested. On timeout with `include_image:true`, no PNG is attached and
`image.error` explains why. Pass a tight `region` whenever possible.

### `track`

Detect-once, track-fast local CPU tracking. Call `init` with a fresh ROI and
target box, then `update`/`run` with the **same region origin and dimensions**;
`stop` when done. Tracker ids are scoped to the call's session.

| Parameter | Default | Notes |
| --- | --- | --- |
| `action` | required | `init`, `reinit`, `update`, `predict`, `run`, `stop`, `status`, `ping`, `list` |
| `tracker_id` | `"default"` | Session-scoped id; omitted `stop` stops this session's trackers |
| `region` | full desktop | Must stay the same origin/dimensions between `init` and `update`/`run` |
| `box` | — | Init box in region pixels `{x,y,width,height}` |
| `box_normalized` | — | Init box fractions `{left,top,right,bottom}` in 0..1; use `decide` `source_box` (not padded `box`) |
| `capture_id` | — | Optional session capture-gate ring id; `init`/`reinit` initializes from that exact frame and capture timestamp rather than a new capture. Rejects missing/cross-session/stale ids and region mismatches |
| `max_capture_age_ms` | 5000 | Maximum age accepted for a supplied ring `capture_id` |
| `latency_ms` | 80 when `click:true` or `action:"predict"`, else 0 | 0..2000 ms capture-to-dispatch lead |
| `score_threshold` | `0.40` | 0..1 minimum settled confidence for click dispatch |
| `click` | `false` | Dispatch a real desktop click at the lead-compensated center |
| `click_once` | `true` | Stop `run` after first successful click |
| `duration_ms` | `2000` | 1..120000 `run` deadline |
| `interval_ms` | `25` | 0..5000 `run` pause between frames |
| `max_frames` | `20000` | 1..20000 `run` frame cap |

Actions/results:
- `init` (or `reinit`) prepares the box (minimum 24 px patch, clipped to
  frame), initializes the persistent sidecar, returns `state`, `score` (0 until
  first update), `backend` (`nano`|`ncc_cv2`|`ncc_numpy`),
  `center`/`box` in region coordinates, `center_desktop`/`box_desktop`,
  `frame` metadata, `region`, `lead`, `usable`, plus `capture_id`, capture
  completion timestamps, and `last_sample_age_ms` (capture fields are null for
  fresh captures; `last_sample_age_ms` is included on init/update/predict and
  status responses). With `capture_id` the sidecar/motion history is stamped
  at the frame's completion time, not at send time.
- `update` captures one fresh frame and returns settled state plus
  `lead.center_desktop`/`lead.box_desktop` and `usable`. With `click:true` it
  dispatches only when `state=="tracking"`, not `lost`, not `held`, `score >=
  score_threshold`, no `requery_needed`, and the lead point is finite and inside
  the captured frame; otherwise `click_dispatched:false` with
  `dispatch_refused` (`requery_needed`, `lost`, `held_frame`, `low_score`,
  `not_tracking`, `out_of_frame`, `no_point`, or `click_failed: ...`). A
  dispatched click with `effect:"suspected_noop"` or `observed_change:false`
  is reported as `click_no_effect` / `action_no_observed_effect`, not success.
- `run` loops capture + update until `duration_ms`/`max_frames`, clicks when
  eligible, stops with status `clicked`, `click_no_effect`,
  `duration_elapsed`, `lost_requery_needed`, or `click_failed`, and returns
  `frames`, `clicks`, `elapsed_ms`, `requery_needed`, and `last` state.
- `predict` returns velocity/acceleration lead (default 80 ms), with
  region-origin desktop coordinates, frame metadata, `usable` and current
  `state`; `usable:false` for lost/held/requery/not-tracking states. It does
  not capture. Without an initialized tracker it fails closed.
- `ping` reports backend (`nano` when TrackerNano is ready, else
  `ncc_cv2`/`ncc_numpy`), Python version, cv2/numpy availability, and
  `model_ready`; `list` lists this session's tracker ids; `status` returns
  cached settled state; `stop` releases one tracker or all in this session.

Tracker behavior:
- **Backend selection:** prefer OpenCV `TrackerNano` when the selected Python
  has `cv2` and weights are configured/discovered. Discovery paths:
  `CUA_TRACKER_MODELS_DIR`, `~/.local/share/cua-driver/tracker/models`,
  `~/.cua-driver/tracker-models`, `~/.local/share/cua-driver/tracker-models`
  (or explicit `CUA_TRACKER_BACKBONE`/`CUA_TRACKER_NECKHEAD`). Python selection:
  `CUA_TRACKER_PYTHON`, then `~/.local/share/cua-driver/tracker/venv/bin/python`
  if present, else `python3` on PATH. Without cv2/weights the NumPy NCC patch
  tracker works on a bare `python3`+`numpy` install. `TrackerVit` is never
  referenced or used (known lost-target stale-score/crash bugs).
- **Gating/recovery:** acceptance uses sidecar score thresholds, local
  template NCC, innovation vs kinematic prediction, and box-size gates. Blank
  and frozen frames are detected before tracking: frozen frames coast with
  `held:true` (score 0), blank frames coast for a shorter window, then the
  sidecar reports `state:"lost"`, `requery_needed:true`; local NCC re-acquisition
  can recover within the window. On `requery_needed`, call `decide` for a fresh
  `box`/`source_box` and `track({action:"init",...})` (or reinit) rather than
  clicking a stale position.
- **Velocity lead:** history uses EMA velocity plus gated quadratic fit with
  linear fallback; `latency_ms` advances the target point for capture→dispatch
  latency. Lead is clamped (`max_lead_px` 200) and click points outside the
  frame are refused. Actual supported lead is the residual ~50–100 ms; it cannot
  extrapolate 1.5 s unobserved stops/reversals.

## Non-vision routing and action streaming

### `stream_actions`

`stream_actions({session?, steps:[{tool, args?, delay_ms?, gate?}],
max_total_ms?, observe?, observe_timeout_ms?})` runs up to **500** safe
batchable action tools in one daemon call: `click`, `double_click`,
`right_click`, `set_value`, `type_text`, `press_key`, `hotkey`, `key_down`,
`key_up`, `scroll`, `drag`, `move_cursor`. Each step's `delay_ms` (0..60000)
runs before its gate/tool; `delay_ms` defaults 0. `max_total_ms` default
120000, range 1..600000. `observe` (optional object passed to one final
`get_window_state`, with `observe_timeout_ms` default 5000, range 1..60000)
runs after completion/failure too. Steps, observe args, and gate sessions must
match the call's session (mismatch is rejected before any step runs); reserved
`_...` keys and unknown step/gate fields are rejected during validation.

Optional per-step gate: `{mode?, threshold?, pixel_delta?, stable_ms?,
timeout_ms?, poll_ms?, region?, required?, include_frame?, require_change?}`;
same defaults as `capture_gate` except gate `timeout_ms` default 2000;
`required` defaults true. A required gate timeout/error stops the stream before
that step; a non-required gate is recorded and the step still runs. Execution
stops at the first tool failure or budget timeout and returns per-step timing,
gate outcome, and tool result; failed/timed-out/gate-failed streams return
`isError:true` plus structured `{ok:false,status,...}`. Statuses are `completed`,
`failed`, `timeout`, `gate_failed`, `gate_timeout`, `validation_error`.

### `auto_click`

`auto_click({session?, target, role?, name?, text?, app?, window?, pid?,
window_id?, nth?, element_token?, browser_ref?, target_id?, tab_id?, region?,
model?, route?, dry_run?, timeout_ms?})` routes cheapest reliable path first:

1. explicit `element_token` (must be non-empty) → `click` by token;
2. explicit browser DOM `browser_ref` + `target_id` + `tab_id` (all required
   together) → `browser_click`;
3. AT-SPI tree lookup on the resolved window (`get_window_state` with
   `tree_format:"elements"`, query from name/text/target, `nth` default 0);
   degraded/incomplete trees are refused for action rather than trusted and
   remembered for 60 s per session+window, so the next `auto_click(route:"auto")`
   skips the walk (`cached_degraded_tree`) and goes straight to vision;
4. only if no handle matched: one raw-capture `decide` box+noul call on the
   optional `region`; acts only when companion presence is true, using
   `source_box` and capture-origin metadata to compute the click point. The
   model defaults to a box-capable one (`jev-1.16`) even if the configured
   default is box-less. When the window is known, the click is sent as a
   window-targeted desktop-frame click, so on KWin it uses the protocol-5+
   helper's background pointer path instead of the user's real pointer.

`route` is validated: `auto` (default), `accessibility`, `browser`, or `visual`.
`route:"accessibility"`/`"browser"` disable visual fallback and fail with
`target_not_found` if no matching handle; `route:"visual"` skips non-vision
routes. Window resolution for accessibility: exact `pid+window_id` when both
are supplied; otherwise `list_windows` filtered by the supplied `pid`,
`window_id`, `app` substring, and/or `window` title substring, choosing the
highest `z_index` on-screen match. With no window filter, accessibility lookup
records `window_filter_required` and falls through to visual in `auto` mode.
`dry_run:true` resolves a route/point without clicking. `target` is required
even when an explicit handle supplies the actual route. Results include `route`,
`attempted[]`, matched element/token or click point/box, and `click_result`
when dispatched.

## Runtime helpers inside `run_script`

`run_script` exposes `cua.captureGate(opts)`, `cua.waitForChange(opts)` (change
mode default), `cua.decide(opts)`, `cua.track(opts)`, `cua.streamActions(opts)`,
`cua.autoClick(opts)`, and `cua.uniqueSession(prefix)` (run-unique label to avoid
reusing ended sessions), plus `cua.call(tool,args)` for allowed tools and the
existing app/key/capture/pixel helpers. All nested calls pass the public session
label and the same authorization/session checks as direct calls.

## Runtime limits and configuration

- **Decision defaults (non-secret):** environment variables
  `CUA_DRIVER_DECISION_MODEL` (allowlisted id),
  `CUA_DRIVER_DECISION_ENDPOINT` (`systemone` or `openai_decisions`; invalid
  fails closed as `decision_invalid_config`),
  `CUA_DRIVER_DECISION_TIMEOUT_MS` (100–120000, default 15000), and
  `CUA_DRIVER_DECISION_CONNECT_TIMEOUT_MS` (100–120000, default 5000, must be
  `<= timeout`). Matching `~/.cua-driver/config.json` keys:
  `decision_model`, `decision_endpoint`, `decision_timeout_ms`,
  `decision_connect_timeout_ms`. Precedence: per-call `model`/`endpoint` >
  environment > `config.json` > built-in defaults. Invalid values fail closed.
  The key itself is never read from any of these sources.
- **Tracker settings:** `CUA_TRACKER_PYTHON`, `CUA_TRACKER_MODELS_DIR`,
  `CUA_TRACKER_BACKBONE`, `CUA_TRACKER_NECKHEAD` (see backend selection above).
  Sidecar acceptance defaults: `score_thr=0.94`, `score_high=0.965`,
  `ncc_thr=0.65`, `ncc_floor=0.30`, fallback NCC acceptance `0.55`, reacquire
  NCC `0.60`, `max_coast_ms=1000`, `max_blank_coast_ms=2000`,
  `frozen_diff_thr=0.05`, `blank_std_thr=2.0`, EMA tau `0.06 s`; Rust settlement
  defaults `min_score=0.40`, `lost_frames_threshold=4`, `max_lead_px=200`,
  `min_patch_size=24`, worker request timeout 5000 ms. Lead/track thresholds
  are per-call tool args (`score_threshold`, `latency_ms`).
- **`run_script` limits:** 16 MiB script source, 256 MiB default QuickJS heap
  (operator-tunable 64 MiB–1 GiB via `CUA_DRIVER_RUN_SCRIPT_MEMORY_BYTES` or
  `run_script_memory_bytes`), 16 MiB default serialized result cap (operator-
  tunable 1–64 MiB via `CUA_DRIVER_RUN_SCRIPT_MAX_RESULT_BYTES` or
  `run_script_max_result_bytes`), concurrency gate default 2 (operator-tunable
  1–8 via `CUA_DRIVER_RUN_SCRIPT_MAX_CONCURRENT` or
  `run_script_max_concurrent`). `set_config` cannot change these operator-only
  keys. MCP HTTP request bodies up to 64 MiB are accepted.

## When to use direct decisions vs local tracking

| Situation | Route |
| --- | --- |
| One-shot recognition/branching over a fresh frame | `decide` with `box`+companion presence, `choice`, `score`, or `noul`; batch independent questions in one call |
| Moving target in a game/variable-speed scene | `decide` box+noul once → `track action:"init"` → `track action:"run"` (or `update` loop) with lead; re-query only on `requery_needed` |
| Waiting for UI change/settle | `capture_gate` (`change`/`stable`/`frame`) or a stream step gate, never blind sleep/screenshot polling |
| Predictable timed sequence | `stream_actions` (or `run_steps`/`run_script`) to remove per-action RPC/network round trips |
| Target has accessibility/DOM handle | `auto_click`, `element_token`, menus, browser refs first; vision is fallback |
| Per-frame dynamic control at 10–60 Hz | Never call the hosted decision model every frame; use local `track` and click/track at the lead point |

Latency budget: capture is ~10–25 ms for a KWin ROI (`CaptureArea`), local
track update is ~7–8 ms Python-side (~10–19 ms sidecar RTT), and dispatch is
fast once the cursor glide wait is skipped; keep capture→dispatch under
~80 ms. Hosted decision latency is ~0.5–1.0 s P50 (+ prep/upload), so it is
suitable for detect/requery, not frame-rate loops. End-to-end decision latency =
capture (~10–25 ms) + image prep + network (~0.37–1.3 s) + parse. Cost figures
above are average per-call list cost on Go Plus from the live benchmark.

## Evaluated and intentionally excluded local models

`cua-s1-forms` (706K-parameter text-only form-label classifier) and
`cua-s1-nano-0.1` (855K closed-option scorer) were evaluated live on CPU and
are **not integrated**: neither grounds or emits boxes/coordinates, neither is
goal-conditioned, forms confidently returns `skip` outside its 55-label
catalogue (0/6 out-of-catalogue fields; model card 29.3% held-out), and nano
gave 0.000 task accuracy on cross-dataset/held-out benchmarks and scored every
one of 8 competing Parampaa answer crops as click=1.0 in multimodal mode. They
do not replace the OpenCode Go decision layer or local tracker.

## Examples

```bash
# Text decision with model catalog/error behavior
cua-driver call decide '{"action":"models"}'
cua-driver call decide '{"session":"run-1","state":"The sky is blue.","questions":{"blue":{"type":"noul","instructions":"Is the sky blue?"}}}'

# Live visual question with a fresh raw desktop ROI (no chat LLM)
cua-driver call decide '{"session":"run-1","state":"Quiz Parampaa game frame","ask":"Which answer button should be clicked?","choices":{"A":"left button","B":"middle button","C":"right button"},"region":{"x":560,"y":212,"width":800,"height":628}}'

# Locate a target with paired presence check
cua-driver call decide '{"session":"run-1","target":"red scope","region":{"x":560,"y":212,"width":800,"height":628}}'

# Wait for a screen change, then a settled state; attach PNG only when fired
cua-driver call capture_gate '{"session":"run-1","mode":"change","region":{"x":560,"y":212,"width":800,"height":628},"threshold":0.02,"timeout_ms":5000}'
cua-driver call capture_gate '{"session":"run-1","mode":"stable","region":{"x":560,"y":212,"width":800,"height":628},"stable_ms":250,"timeout_ms":5000,"include_image":true}'

# Track CLI: init once, update/predict/run, then stop
cua-driver call track '{"session":"run-1","action":"init","tracker_id":"scope","region":{"x":560,"y":212,"width":800,"height":628},"box":{"x":94,"y":150,"width":40,"height":40}}'
cua-driver call track '{"session":"run-1","action":"update","tracker_id":"scope","region":{"x":560,"y":212,"width":800,"height":628},"click":true,"latency_ms":80}'
cua-driver call track '{"session":"run-1","action":"predict","tracker_id":"scope","latency_ms":80}'
cua-driver call track '{"session":"run-1","action":"run","tracker_id":"scope","region":{"x":560,"y":212,"width":800,"height":628},"click":true,"click_once":true,"duration_ms":2500,"interval_ms":25,"latency_ms":80}'
cua-driver call track '{"session":"run-1","action":"stop","tracker_id":"scope"}'

# Auto-click: dry-run accessibility route, visual fallback, or auto
cua-driver call auto_click '{"target":"Confirm Probe","app":"zenity","dry_run":true}'
cua-driver call auto_click '{"target":"Confirm Probe","app":"zenity","route":"visual","dry_run":true}'
```

```json
// stream_actions (MCP tools/call arguments; valid JSON, no comments in payload)
{
  "session": "run-1",
  "steps": [
    {"tool": "click", "args": {"scope": "desktop", "x": 864, "y": 520}, "delay_ms": 120},
    {"tool": "press_key", "args": {"scope": "desktop", "key": "s"}, "delay_ms": 200,
     "gate": {"mode": "change", "region": {"x": 560, "y": 212, "width": 800, "height": 628}, "timeout_ms": 2000}}
  ],
  "observe": {"pid": 1234, "window_id": 5678, "include_screenshot": false, "tree_format": "elements"}
}
```

```js
// run_script: detect once with decide, track locally, click at the lead point
const roi = {x: 560, y: 212, width: 800, height: 628};
const shot = await cua.captureGate({region: roi, mode: "frame"});
const found = await cua.decide({
  image: {source: "capture_id", capture_id: shot.capture_id},
  questions: {target: {type: "box", instructions: "Locate the moving scope."}},
});
const hit = found.boxes?.target;
if (!hit?.present || !hit.source_box) return {found: false};
await cua.track({
  action: "init",
  tracker_id: "scope",
  region: roi,
  capture_id: shot.capture_id,
  box_normalized: hit.source_box,
});
return await cua.track({
  action: "run",
  tracker_id: "scope",
  region: roi,
  click: true,
  click_once: true,
  duration_ms: 2500,
  interval_ms: 25,
  latency_ms: 80,
});
```

```js
// wait for a change, then use auto_click (non-vision handles first)
const session = cua.uniqueSession("probe");
await cua.waitForChange({region: {x: 560, y: 212, width: 800, height: 628}, timeout_ms: 3000});
const r = await cua.autoClick({target: "Confirm Probe", app: "zenity", dry_run: true});
return {session, route: r.route, attempted: r.attempted};
```
