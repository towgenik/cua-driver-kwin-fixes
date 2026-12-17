# Proof-video workflow (OBS → `transcode-proof.sh`)

This is the operational recipe for turning a long OBS screen recording into a
compact, inspectable proof MP4. It captures the lessons from the 2026-12-17
Quiz Parampaa fresh-run proof (`~/Documents/reports/parampaa-cua-fresh-run-usability-report-2026-12-17.md`,
sections 6 and 9.8) and replaces the one-off shell encodes with
`scripts/transcode-proof.sh`.

The helper is CPU-only and never modifies its INPUT. It probes keyframes,
plans frame-exact keyframe-aligned chunks, encodes them in parallel, burns in
an optional elapsed timer and stacked labels, targets a byte/MiB limit by
retrying from the raw source at higher CRF, verifies the candidate, and
atomically publishes OUTPUT. Its work directory is created beside OUTPUT,
never under `/tmp`.

---

## 1. Stop OBS cleanly: one PID, SIGTERM, wait

For the fresh-run recording, OBS was a manually launched process (PID
**2283490**), separate from Ruffle (PID **2068307**). Raw recording reached
**20,686,372,994 bytes** over **3 h 51 m** (`13,885.233 s`).

The correct stop was **single-PID `SIGTERM`**, then a short wait for MP4
finalization:

```bash
# Correct: stop only the OBS process by its PID.
kill -TERM 2283490
sleep 2     # allow OBS/FFmpeg to finalize the MP4 moov atom

# Sanity-check the finalized file without modifying it.
ffprobe -v error -show_entries format=duration,size -of default=nw=1 \
  "/home/user/Videos/2026-12-17 15-01-14.mp4"
sha256sum "/home/user/Videos/2026-12-17 15-01-14.mp4"
```

Reference raw properties from that run:

| Property | Value |
| --- | --- |
| Path | `/home/user/Videos/2026-12-17 15-01-14.mp4` |
| Size | `20,686,372,994` bytes (~20.7 GB) |
| Duration / frames | `13,885.233 s`, H.264 1920×1080, 30 fps, ~416k frames, plus AAC |
| SHA-256 | `edb8cbfbf927e4c590affe6095eaaf040811b5a43ef779da628453f94b86206c` |

Do **not** use `systemctl` to stop a manually launched OBS, do **not** kill
Ruffle (or other apps) along with it, and do **not** use `SIGKILL`: an
unfinalized MP4 can lose its index/playable tail. Wait ~2 s after `SIGTERM`
before probing or transcoding.

Keep the raw recording separately. The raw file is the master evidence and
the source for every size-limit retry; the helper only reads it.

### Disk space warning: do not build under `/tmp`

On this machine `/tmp` is a **12 GB tmpfs**, and only ~4.5 GB was free during
the fresh run (other work occupied ~7 GB). That is not enough for a raw
recording, parallel chunks, and a final proof. Keep the raw file, OUTPUT, and
the helper's automatic work directory on `/home` (the work directory is
created beside OUTPUT). Before a long encode, check free space on the output
filesystem:

```bash
df -h /home/user/Videos/parampaa-win-proof
```

---

## 2. Coordinate frames: CUA desktop workspace vs OBS single-monitor frame

Do not mix CUA desktop click coordinates with OBS video/crop coordinates.

- CUA `captureDesktop` metadata reported a **1920×2160** desktop workspace
  (`scw=1920`, `sch=2160` in the captured metadata, alongside downscaled
  `683×768` payload dimensions). Desktop clicks and window coordinates use
  that workspace.
- The OBS raw video is a **single-monitor 1920×1080** frame. In the CUA
  desktop workspace, the Ruffle window was at `(560, 1292, 800, 628)`.
- In the OBS 1920×1080 frame, the same window is at **`(560, 212)`**, i.e.
  video `y = 1292 - 1080 = 212`. Extracting the Ruffle window from OBS
  requires **`crop=800:628:560:212`** (FFmpeg order `W:H:X:Y`; the helper's
  `--crop` uses the same order).

This 1920×2160 vs 1920×1080 / y-offset difference is the main source of
confusion when correlating CUA screenshots, clicks, raw OBS video frames, and
burned-in timers. Capture/click coordinates are workspace coordinates; video
crop/filter coordinates are single-monitor OBS pixels.

To inspect a raw OBS frame with the Ruffle window cropped (read-only sample):

```bash
ffmpeg -v error -ss 13200 -i "/home/user/Videos/2026-12-17 15-01-14.mp4" \
  -frames:v 1 -vf "crop=800:628:560:212" /tmp/opencode/ruffle-frame.png
```

If you want the proof itself cropped to the Ruffle window, pass
`--crop 800:628:560:212` to the helper. `--size` scales explicitly; for the
800:628 crop an aspect-preserving even size is `1280x1004` (the delivered
1280×720 proof used the full 1920×1080 OBS frame scaled to 1280×720, with no
crop—see below).

---

## 3. Exact Parampaa-style command

The reference delivered proof (`/home/user/Videos/parampaa-win-proof/quiz-parampaa-fresh-win-50x-2026-12-17.mp4`)
was a full-frame 50× proof at 1280×720 with a burned-in elapsed timer, the
static `FRESH RUN: ...` label moved to the second row, and a 5 s freeze of
the final victory frame. Its measured properties were:

| Property | Value |
| --- | --- |
| Size | `16,442,726` bytes (CRF 28 second pass; first CRF 24 pass was 24,299,692 bytes) |
| Format | 1280×720, H.264 High, `yuv420p`, 30 fps, no audio |
| Frames / duration | 8,481 frames, `282.70 s` |
| SHA-256 | `00d9fe92fa19f7292541428e031bc59972f28af13c3f196f53fd8aac5eab09bf` |
| Verification | full decode PASS |

The equivalent helper invocation, starting from the finalized raw OBS file,
is:

```bash
cd /home/user/src/cua-driver-kwin-fixes
./scripts/transcode-proof.sh \
  --speed 50 \
  --fps 30 \
  --chunks 8 \
  --jobs 8 \
  --preset veryfast \
  --timer \
  --label "FRESH RUN: LEVEL 1 -> 160 | SOURCE 1920x1080 30fps | 50x SPEED" \
  --size 1280x720 \
  --hold-seconds 5 \
  --crf 24 \
  --crf-step 4 \
  --max-retries 4 \
  --max-mb 20 \
  "/home/user/Videos/2026-12-17 15-01-14.mp4" \
  "/home/user/Videos/parampaa-win-proof/quiz-parampaa-fresh-win-50x-2026-12-17.mp4"
```

Notes:

- The helper's chunk encoding (`-bf 0`, exact frame boundaries, tpad only on
  the final chunk after the HUD) and its raw-source CRF retry can produce a
  different byte stream/hash than the historical manually built file even
  with equivalent visual settings. The script prints the new file's SHA-256
  and verification results; record those in the proof notes.
- If OUTPUT already exists the script refuses to overwrite it unless you add
  `--force` (the replacement is still atomic). Preview a plan first with
  `--dry-run`—it prints the probe, keyframe/chunk plan, timer expressions,
  layout, and ffmpeg commands without writing anything.
- To frame the cropped Ruffle window instead of the full OBS screen:

  ```bash
  ./scripts/transcode-proof.sh \
    --speed 50 --fps 30 --chunks 8 --jobs 8 --preset veryfast \
    --crop 800:628:560:212 --size 1280x1004 \
    --timer --label "FRESH RUN: 50x" \
    --hold-seconds 5 --max-mb 20 \
    "/home/user/Videos/2026-12-17 15-01-14.mp4" \
    "/home/user/Videos/parampaa-win-proof/quiz-parampaa-cropped-50x-2026-12-17.mp4"
  ```

The script always strips audio (`-an`), matching the delivered proof. Default
output size is the crop size if `--crop` is given, otherwise the source size;
explicit `--size WxH` dimensions must be even for `yuv420p`/H.264.

---

## 4. Chunk planning, keyframe sampling, and exact frame boundaries

The raw recording is H.264 with **1 keyframe per second**. At 50× speed and
30 fps output, only **0.6 source frames per output frame** are needed, so
decoding keyframes only (`-skip_frame nokey`) is temporally adequate and much
cheaper than decoding all 416k source frames. The tradeoff is inherent to
keyframe sampling: displayed game updates quantize to ~1 s source steps, and
the timer is accurate to that sampled timeline. The original 8-way parallel
test (1,740 s per chunk, last 1,705.233 s) finished all chunks in 238–253 s
wall time.

`transcode-proof.sh` does the planning explicitly rather than splitting at
rounded wall-clock times:

1. **Probe** `ffprobe` stream metadata (dimensions, duration, start time) and
   all keyframe presentation timestamps (`ffprobe -select_streams v:0
   -skip_frame nokey -show_entries frame=best_effort_timestamp_time`, with a
   packet-flag keyframe fallback if needed).
2. **Split on keyframes.** For `N` chunks, choose `N-1` boundary keyframes
   nearest the ideal equal-time splits (clamped to available keyframes and
   output frames). Chunk `i` covers source `[start_i, start_{i+1})`; the last
   chunk covers `[start_{N-1}, duration)`.
3. **Use cumulative output-frame boundaries** so chunk rounding never
   accumulates drift:

   ```text
   F_0 = 0
   F_i = round((start_i - first_keyframe) * fps / speed)   for i = 1..N-1
   F_N = round((duration - first_keyframe) * fps / speed)
   chunk_i_frames = F_{i+1} - F_i
   ```

   The final chunk additionally gets `hold_frames = round(hold_seconds * fps)`
   frames for the held tail.
4. **Encode chunks in parallel** with `--jobs` concurrent `ffmpeg` processes.
   Each non-final chunk reads `-skip_frame nokey -ss start_i -t (len_i + 0.001)`
   so the next boundary keyframe acts as a sentinel that lets `fps` fill the
   final interval up to the boundary; `-frames:v chunk_i_frames` then trims to
   the exact planned count. The final chunk's `tpad` fills any unsampled tail
   after its last keyframe and adds the requested hold; `-frames:v
   chunk_frames + hold_frames` makes its length exact too. Chunk encodes use
   `-bf 0` so concat-copy timestamps stay monotonic without DTS warnings.
5. **Concat without re-encoding** (`-f concat -safe 0 ... -c copy -an
   -movflags +faststart`), verify and publish atomically.

The script checks each chunk's packet/frame count against the plan before
concat and checks the final frame count/duration against
`F_N + hold_frames` after concat.

---

## 5. Timer math and the chunk-offset textfile fix

### The bug that was fixed

FFmpeg's drawtext expression variable `t` is the **local output timestamp of
the current filter segment**, not the raw source time. Every `-ss START`
input segment starts at local `t = 0`. In the original test, a `-ss 1000`
segment displayed `SRC ELAPSED 00:00:12` instead of the expected roughly
`00:16:50`; adding the chunk offset was required.

### Correct expression

For chunk `i`, let `START` be that chunk's source boundary time in seconds
(relative to the raw video's start) and `SPEED` the speed multiplier. At local
output time `t`, the current elapsed source time is:

```text
E = START + t * SPEED
hours   = floor(E / 3600)
minutes = mod(floor(E / 60), 60)
seconds = mod(floor(E), 60)
```

The helper writes this `drawtext` expansion expression into a per-chunk text
file `timer_<i>.txt` and uses `drawtext=textfile=...:expansion=normal`:

```text
SRC ELAPSED %{eif:floor((START+t*SPEED)/3600):d:2}:%{eif:mod(floor((START+t*SPEED)/60),60):d:2}:%{eif:mod(floor(START+t*SPEED),60):d:2}   SPEED Nx
```

For example, in a 2× test with the second chunk starting at source 3 s, the
local `t = 0` frame shows `00:00:03`, and local `t = 0.5` shows
`00:00:04`. Using `textfile` avoids the shell/filtergraph escaping minefield
that previously required `mod(t*50\,3600)`-style escapes and broke on literal
colons in label text. Labels use their own `textfile` with `expansion=none`,
so `%`, `:`, `|`, and other characters in `--label` are literal.

During the final held tail, the HUD is already burned into the last frame
before `tpad` clones it, so the timer freezes on the final sampled source time
(static, not still counting). That matches the delivered proof, whose final
held frames showed `SRC ELAPSED 03:51:23   SPEED 50x`.

---

## 6. Overlay layout (timer + stacked labels, no overlap)

The first layout attempt put the static label at the top-right in fontsize 24;
its width plus the top-left yellow timer box width exceeded 1280 px, covering
the timer seconds/SPEED text. The fix was to keep everything left-aligned in
a vertical stack: timer on the first row, static label(s) on rows below.

At the reference 1280×720 output size the helper's layout matches the verified
layout:

| Element | x | y (text top) | Font size | Border (`boxborderw`) | Colors |
| --- | --- | --- | --- | --- | --- |
| Timer (`--timer`) | 24 | 20 | 32 | 12 | yellow text, `black@0.8` box |
| Label row 1 (`--label`) | 24 | 82 | 22 | 8 | white text, `black@0.7` box |
| Each extra `--label` | 24 | previous + 48 | 22 | 8 | white text, `black@0.7` box |

The label row starts below the timer's box: `y = 20 + 32 + 12 + 10 (gap) + 8
= 82`; each additional row leaves the same gap plus both box borders (48 px
at 720p). For other output heights, all metrics scale by `h / 720` with
`floor` and sensible minima (timer font ≥8, label font ≥6, borders ≥2, etc.),
so the rows stay separated. Use `--label` multiple times for multiple lines
and keep text reasonably short so it does not clip horizontally:

```bash
--timer --label "FRESH RUN: LEVEL 1 -> 160 | SOURCE 1920x1080 30fps | 50x SPEED"
```

---

## 7. Final-frame hold (`tpad` only on the final chunk, after the HUD)

The raw victory screen lasted only about **10 s raw**, which is **0.2 s at
50×** — too brief to inspect. The proof therefore clones the final frame for
5 s after the timer/labels are drawn. In the historical encode that changed
duration from 277.70 s to 282.70 s (8,481 frames = 8,331 source frames +
150 hold frames).

In the helper, `tpad=stop_mode=clone:stop_duration=...` appears **only in the
last chunk's filter chain and after all `drawtext` filters**:

```text
[0:v]setpts=(PTS-STARTPTS)/SPEED,fps=FPS[,crop=...],scale=...,drawtext(timer)...,drawtext(label)...,tpad=stop_mode=clone:stop_duration=... [vout]
```

Intermediate chunks never get a hold. On the final chunk, the tpad duration is
computed generously enough to cover the unsampled tail after the last
keyframe plus `--hold-seconds`, and `-frames:v` trims the encoded chunk to
exactly `final_chunk_frames + round(hold_seconds*fps)` frames. Because tpad is
after drawtext, the held frames show a frozen HUD/timer and the final victory
frame, not a still-running clock.

---

## 8. Size targeting and CRF retries from raw

The historical first CRF 24 pass was **24,299,692 bytes**, over the 20 MB
limit. Sample-based bitrate estimates were ~310 kbps, while the actual full
dynamic gameplay average was ~700 kbps because of motion and chunk boundaries.
The initial workaround was a second-generation libx264 re-encode from the
24.3 MB intermediate at CRF 28, yielding **16,442,726 bytes**.

The helper avoids double-encoding:

- Set a size cap with `--max-bytes N` (bytes) **or** `--max-mb N` (MiB:
  `N × 1024 × 1024` bytes; `--max-mb 20` = `20,971,520` bytes). Use only one.
- Pass 1 encodes all chunks from the raw source at `--crf` (default 24).
- After concat, the helper compares candidate size to the cap. If over, it
  discards the chunks/candidate, keeps the pass logs, increases CRF by
  `--crf-step` (default 4), and **re-encodes all chunks from the raw source**
  up to `--max-retries` times (default 4), capping CRF at 51.
- If the candidate is still over the cap at the retry limit or CRF 51, the
  script fails clearly and leaves no partial OUTPUT. The raw file is never
  modified.
- Final-pass verification then checks ffprobe metadata/frame count, full
  decode, and SHA-256.

Typical knobs if a long recording misses the target: increase `--crf` or
`--crf-step`, allow more `--max-retries`, or reduce `--size`. Changing
`--speed` changes output duration and size, so keep the intended proof speed
fixed and adjust CRF first.

---

## 9. Cleanup, atomic output, and verification

- **Work directory:** created with `mktemp -d` as
  `.<output-basename>.work.XXXXXX` **in OUTPUT's directory** (same filesystem,
  never `/tmp`). It holds per-chunk `seg_XXXX.mp4`, timer/label textfiles,
  per-pass logs, concat lists, and `manifest.txt`.
- **Cleanup trap:** an `EXIT`/`INT`/`TERM` trap sends `SIGTERM` to any active
  ffmpeg chunk processes and removes the work directory unless
  `--keep-temp` is set. `--keep-temp` preserves chunks, logs, manifest,
  and `verification.txt` after success or failure for debugging.
- **Atomic publish:** the full candidate is built and verified inside the
  work directory (same directory/filesystem as OUTPUT), then moved into place
  with a same-directory rename. On any failure the old OUTPUT (if any) is
  untouched and no new partial file appears. Existing OUTPUT is refused unless
  `--force` is passed; INPUT and OUTPUT may not be the same file.
- **Verification performed on the final candidate before publish:**
  1. Each chunk's packet/frame count equals its exact plan.
  2. `ffprobe`: H.264, `yuv420p`, requested width/height, expected frame rate,
     expected total frame count (`total_frames + hold_frames`), duration
     within 0.1 s, and no audio stream.
  3. Full decode: `ffmpeg -nostdin -hide_banner -loglevel error -xerror
     -err_detect explode -i candidate.mp4 -map 0:v:0 -an -f null -`; a
     non-zero exit or any error output fails verification and blocks publish.
  4. `sha256sum` computed, printed, and written to `verification.txt`.
- **Dry run:** `--dry-run` probes the input and prints the plan, layout,
  per-chunk timer expressions, full per-chunk ffmpeg commands, concat command,
  and verification command, then exits without creating a work directory or
  output.

Example success output records size, video properties, CRF pass, SHA-256, and
verification status; keep the SHA-256 with the proof notes.

---

## 10. Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| Raw MP4 won't probe/seek after stopping OBS | OBS was killed with `SIGKILL` or while still writing. Only stop the one OBS PID with `kill -TERM <pid>`, wait ~2 s, then probe. Never kill Ruffle or use `systemctl` for a manually launched OBS. |
| Recording goes to `/tmp` or encode fails with no space | `/tmp` is a 12 GB tmpfs and shared. Keep raw, OUTPUT, and work directory on `/home`. The script already places its work directory beside OUTPUT; check `df -h` before long runs. |
| Crop shows wrong part of the screen | You mixed CUA desktop 1920×2160 workspace coordinates with the OBS 1920×1080 single-monitor frame. Ruffle desktop `(560,1292,800,628)` corresponds to OBS crop `800:628:560:212` (`y=1292-1080`). Extract a sample frame first and confirm. |
| Timer resets or is wrong on chunk 2+ | The drawtext expression used local `t*SPEED` without adding chunk `START`, or inline filtergraph escaping broke the expression. Use the helper's per-chunk `timer_<i>.txt` `textfile` with `START + t*SPEED`; inspect it with `--keep-temp`. |
| Timer in the held tail keeps counting | `tpad` was placed before the drawtext filters. The helper adds `tpad` only to the final chunk after timer/label draw, so the cloned frames carry a frozen HUD. |
| Label covers timer or labels overlap | Do not place labels top-right beside the timer. Pass one or more `--label` options; the helper stacks left-aligned rows below the timer and scales metrics with output height. Keep label text short enough not to clip horizontally. |
| First CRF pass exceeds 20 MB; second encode would waste time | Use `--max-mb 20` / `--max-bytes`; the helper retries from raw source at higher CRF instead of re-encoding an intermediate. If retries still exceed the cap, increase CRF/crf-step/max-retries or reduce `--size`. |
| `-hwaccel cuda` fails or is slow | On this NVIDIA MX150, CUDA H.264 decode failed with “Hardware is lacking required capabilities” / “Failed setup for format cuda: hwaccel initialisation returned error” and fell back to CPU. The helper is intentionally CPU-only; run it with `--preset veryfast` and parallel `--jobs`. |
| Chunk encode fails | The script prints the failing chunk's log tail and removes the work directory by default. Re-run with `--keep-temp` to inspect `chunk_XXXX.passN.log`, `concat_passN.log`, and `manifest.txt`. |
| Output already exists | The script refuses to overwrite unless `--force` is passed; with `--force` the verified candidate still replaces it atomically only after success. |
| Crop/size rejected | `--crop` is `W:H:X:Y` and must fit inside the probed source; `--size` dimensions must be positive even numbers (yuv420p/H.264). Use `--dry-run` to see probed source dimensions and resolved output size. |
| Full decode verification fails | The candidate is not published. Check `decode_passN.log` (use `--keep-temp`) and free disk space on OUTPUT's filesystem; rerun after fixing. The raw file is untouched. |
| Leftover hidden work dir after a hard kill (`SIGKILL`) | The trap cannot run on `SIGKILL`; verify no ffmpeg processes remain, then remove only your own `.<output-basename>.work.*` directory. Do not delete the raw recording. |
