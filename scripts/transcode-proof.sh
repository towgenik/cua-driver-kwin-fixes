#!/usr/bin/env bash
# transcode-proof.sh - fast, parallel, size-targeted proof-video transcoder.
#
# Splits a long screen recording at video keyframes, encodes the chunks in
# parallel with keyframe-only decoding, overlays an optional source-elapsed
# timer and stacked labels, concatenates without re-encoding, retries from the
# raw source at higher CRF if a size limit is exceeded, verifies the result,
# and atomically publishes the final MP4.  The working directory is created
# beside the output (never in /tmp) and is removed by an EXIT/INT/TERM trap
# unless --keep-temp is used.

set -Eeuo pipefail
export LC_ALL=C

PROG="$(basename -- "${BASH_SOURCE[0]}")"

usage() {
  cat <<'EOF'
Usage:
  transcode-proof.sh [OPTIONS] INPUT OUTPUT

Transcode a long recording into a compact proof MP4.  INPUT is the raw video
(never modified); OUTPUT is the final MP4, published atomically only after
verification.  Working files live in a temporary directory beside OUTPUT.

Core options:
  --speed FACTOR          Playback speed multiplier (default: 50)
  --fps N                 Output frame rate (default: 30)
  --chunks N              Number of keyframe-aligned source chunks (default: 8)
  --jobs N                Parallel chunk encodes (default: same as effective chunks)
  --preset PRESET         x264 preset (default: veryfast)
  --crf N                 Initial x264 CRF, 0..51 (default: 24)
  --crf-step N            CRF increase per size-limit retry (default: 4)
  --max-retries N         Maximum size-limit retries after the first pass (default: 4)
  --max-bytes N           Maximum final MP4 size in bytes (retry from raw on overflow)
  --max-mb N              Maximum final MP4 size in MiB (1024*1024 bytes; excludes --max-bytes)
  --size WxH              Output dimensions (default: crop size, else source size)
  --crop W:H:X:Y          Crop raw frame before scaling, e.g. 800:628:560:212
  --hold-seconds SEC      Freeze the last frame after the HUD on the final chunk
                          (default: 0; e.g. 5 to hold a short victory screen)

Overlay options:
  --timer                 Burn top-left "SRC ELAPSED HH:MM:SS   SPEED Nx"
  --label TEXT            Add a static label row below the timer; repeat for
                          multiple stacked rows (kept clear of the timer box)
  --font-file PATH        TrueType font for drawtext (auto-detected if omitted)

Workflow options:
  --dry-run               Probe and print the chunk plan, timer expressions,
                          layout, and ffmpeg commands; write nothing
  --keep-temp             Keep the beside-output work directory (chunks, logs,
                          manifest, verification.txt) after success or failure
  --force                 Atomically replace an existing OUTPUT
  -h, --help              Show this help

Verification (always performed on the final candidate before publishing):
  ffprobe stream/size/frame-count/audio checks, full decode with -xerror,
  SHA-256, and size-limit check.  The final SHA-256 and summary are printed.

Examples:
  transcode-proof.sh --dry-run --speed 50 --chunks 8 \
    --timer --label "FRESH RUN: 50x" --hold-seconds 5 \
    raw.mp4 /home/user/Videos/proof/out.mp4

  transcode-proof.sh --speed 50 --chunks 8 --jobs 8 \
    --crop 800:628:560:212 --size 1280x1004 \
    --timer --label "FRESH RUN: QUIZ PARAMPAA 50x" \
    --hold-seconds 5 --max-mb 20 --crf 24 \
    "/home/user/Videos/2026-12-17 15-01-14.mp4" \
    "/home/user/Videos/parampaa-win-proof/quiz-parampaa-fresh-win-50x-2026-12-17.mp4"
EOF
}

die() {
  printf '%s: error: %s\n' "$PROG" "$*" >&2
  exit 1
}

die_usage() {
  printf '%s: error: %s\n' "$PROG" "$*" >&2
  printf '%s: run "%s --help" for usage\n' "$PROG" "$PROG" >&2
  exit 2
}

warn() {
  printf '%s: warning: %s\n' "$PROG" "$*" >&2
}

info() {
  printf '%s: %s\n' "$PROG" "$*"
}

is_number() {
  [[ ${1-} =~ ^[0-9]+([.][0-9]+)?$ ]]
}

is_int() {
  [[ ${1-} =~ ^[0-9]+$ ]]
}

is_pos_number() {
  is_number "${1-}" && awk -v x="$1" 'BEGIN { exit !(x + 0 > 0) }'
}

is_pos_int() {
  is_int "${1-}" && awk -v x="$1" 'BEGIN { exit !(x + 0 > 0) }'
}

is_nonneg_number() {
  is_number "${1-}"
}

filter_escape_path() {
  # Escape a path for use as an unquoted filtergraph option value.
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\'/\\\'}
  s=${s//:/\\:}
  s=${s//,/\\,}
  s=${s//\[/\\[}
  s=${s//\]/\\]}
  s=${s//;/\\;}
  printf '%s' "$s"
}

timer_text_for() {
  local start=$1
  # expansion=normal drawtext expression.  Written to a textfile so the
  # filtergraph parser never sees the commas/colons inside mod()/eif.
  printf 'SRC ELAPSED %%{eif:floor((%s+t*%s)/3600):d:2}:%%{eif:mod(floor((%s+t*%s)/60),60):d:2}:%%{eif:mod(floor(%s+t*%s),60):d:2}   SPEED %sx' \
    "$start" "$SPEED" "$start" "$SPEED" "$start" "$SPEED" "$SPEED"
}

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
SPEED=50
FPS=30
CHUNKS=8
JOBS=""
PRESET=veryfast
CRF=24
CRF_STEP=4
MAX_RETRIES=4
MAX_BYTES=""
MAX_MB=""
SIZE=""
CROP=""
HOLD_SECONDS=0
TIMER=0
LABELS=()
FONT_FILE=""
DRY_RUN=0
KEEP_TEMP=0
FORCE=0

# Parse --opt=value as two words, keeping everything after the first '='.
NORM_ARGS=()
for _arg in "$@"; do
  case "$_arg" in
    --*=*) NORM_ARGS+=("${_arg%%=*}" "${_arg#*=}") ;;
    *) NORM_ARGS+=("$_arg") ;;
  esac
done
set -- "${NORM_ARGS[@]}"

POSITIONAL=()
while (($# > 0)); do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --speed)
      (($# >= 2)) || die_usage "--speed requires a value"
      SPEED=$2
      shift 2
      ;;
    --fps)
      (($# >= 2)) || die_usage "--fps requires a value"
      FPS=$2
      shift 2
      ;;
    --chunks)
      (($# >= 2)) || die_usage "--chunks requires a value"
      CHUNKS=$2
      shift 2
      ;;
    --jobs)
      (($# >= 2)) || die_usage "--jobs requires a value"
      JOBS=$2
      shift 2
      ;;
    --preset)
      (($# >= 2)) || die_usage "--preset requires a value"
      PRESET=$2
      shift 2
      ;;
    --crf)
      (($# >= 2)) || die_usage "--crf requires a value"
      CRF=$2
      shift 2
      ;;
    --crf-step)
      (($# >= 2)) || die_usage "--crf-step requires a value"
      CRF_STEP=$2
      shift 2
      ;;
    --max-retries)
      (($# >= 2)) || die_usage "--max-retries requires a value"
      MAX_RETRIES=$2
      shift 2
      ;;
    --max-bytes)
      (($# >= 2)) || die_usage "--max-bytes requires a value"
      MAX_BYTES=$2
      shift 2
      ;;
    --max-mb)
      (($# >= 2)) || die_usage "--max-mb requires a value"
      MAX_MB=$2
      shift 2
      ;;
    --size)
      (($# >= 2)) || die_usage "--size requires a value"
      SIZE=$2
      shift 2
      ;;
    --crop)
      (($# >= 2)) || die_usage "--crop requires a value"
      CROP=$2
      shift 2
      ;;
    --hold-seconds)
      (($# >= 2)) || die_usage "--hold-seconds requires a value"
      HOLD_SECONDS=$2
      shift 2
      ;;
    --timer)
      TIMER=1
      shift
      ;;
    --label)
      (($# >= 2)) || die_usage "--label requires a value"
      [[ -n $2 ]] || die_usage "--label must not be empty"
      LABELS+=("$2")
      shift 2
      ;;
    --font-file)
      (($# >= 2)) || die_usage "--font-file requires a value"
      FONT_FILE=$2
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --keep-temp)
      KEEP_TEMP=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --)
      shift
      while (($# > 0)); do
        POSITIONAL+=("$1")
        shift
      done
      ;;
    -*)
      die_usage "unknown option: $1"
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

if ((${#POSITIONAL[@]} != 2)); then
  die_usage "expected exactly INPUT and OUTPUT (got ${#POSITIONAL[@]} positional argument(s))"
fi
INPUT=${POSITIONAL[0]}
OUTPUT_ARG=${POSITIONAL[1]}

# ---------------------------------------------------------------------------
# Validate options
# ---------------------------------------------------------------------------
is_pos_number "$SPEED" || die "--speed must be a positive number (got '$SPEED')"
is_pos_int "$FPS" || die "--fps must be a positive integer (got '$FPS')"
if ((10#$FPS > 240)); then
  die "--fps must be <= 240 (got '$FPS')"
fi
is_pos_int "$CHUNKS" || die "--chunks must be a positive integer (got '$CHUNKS')"
if [[ -n $JOBS ]]; then
  is_pos_int "$JOBS" || die "--jobs must be a positive integer (got '$JOBS')"
fi
case "$PRESET" in
  ultrafast|superfast|veryfast|faster|fast|medium|slow|slower|veryslow|placebo) ;;
  *) die "--preset must be a valid x264 preset (got '$PRESET')" ;;
esac
is_int "$CRF" && ((10#$CRF >= 0 && 10#$CRF <= 51)) || die "--crf must be an integer in 0..51 (got '$CRF')"
is_pos_int "$CRF_STEP" || die "--crf-step must be a positive integer (got '$CRF_STEP')"
is_int "$MAX_RETRIES" || die "--max-retries must be a non-negative integer (got '$MAX_RETRIES')"
is_nonneg_number "$HOLD_SECONDS" || die "--hold-seconds must be a non-negative number (got '$HOLD_SECONDS')"

if [[ -n $MAX_BYTES && -n $MAX_MB ]]; then
  die "use only one of --max-bytes and --max-mb"
fi
if [[ -n $MAX_BYTES ]]; then
  is_pos_int "$MAX_BYTES" || die "--max-bytes must be a positive integer (got '$MAX_BYTES')"
fi
if [[ -n $MAX_MB ]]; then
  is_pos_number "$MAX_MB" || die "--max-mb must be a positive number (got '$MAX_MB')"
  MAX_BYTES=$(awk -v mb="$MAX_MB" 'BEGIN { printf "%.0f", mb * 1024 * 1024 }')
  is_pos_int "$MAX_BYTES" || die "converted --max-mb value is invalid"
fi

OUT_W=""
OUT_H=""
if [[ -n $SIZE ]]; then
  if [[ $SIZE =~ ^([0-9]+)x([0-9]+)$ ]]; then
    OUT_W=${BASH_REMATCH[1]}
    OUT_H=${BASH_REMATCH[2]}
  else
    die "--size must be WIDTHxHEIGHT with positive even integers (got '$SIZE')"
  fi
  is_pos_int "$OUT_W" && is_pos_int "$OUT_H" || die "--size dimensions must be positive"
  if ((OUT_W % 2 != 0 || OUT_H % 2 != 0)); then
    die "--size dimensions must be even for yuv420p/H.264 (got '$SIZE')"
  fi
fi

CROP_W=""
CROP_H=""
CROP_X=""
CROP_Y=""
if [[ -n $CROP ]]; then
  if [[ $CROP =~ ^([0-9]+):([0-9]+):([0-9]+):([0-9]+)$ ]]; then
    CROP_W=${BASH_REMATCH[1]}
    CROP_H=${BASH_REMATCH[2]}
    CROP_X=${BASH_REMATCH[3]}
    CROP_Y=${BASH_REMATCH[4]}
  else
    die "--crop must be W:H:X:Y with non-negative integers (got '$CROP')"
  fi
  is_pos_int "$CROP_W" && is_pos_int "$CROP_H" || die "--crop width/height must be positive"
fi

# Normalize validated integers so leading zeros are never parsed as octal.
FPS=$((10#$FPS))
CHUNKS=$((10#$CHUNKS))
if [[ -n $JOBS ]]; then JOBS=$((10#$JOBS)); fi
CRF=$((10#$CRF))
CRF_STEP=$((10#$CRF_STEP))
MAX_RETRIES=$((10#$MAX_RETRIES))
if [[ -n $MAX_BYTES ]]; then MAX_BYTES=$((10#$MAX_BYTES)); fi
if [[ -n $OUT_W ]]; then OUT_W=$((10#$OUT_W)); OUT_H=$((10#$OUT_H)); fi
if [[ -n $CROP_W ]]; then
  CROP_W=$((10#$CROP_W))
  CROP_H=$((10#$CROP_H))
  CROP_X=$((10#$CROP_X))
  CROP_Y=$((10#$CROP_Y))
fi

# ---------------------------------------------------------------------------
# Check tools and paths
# ---------------------------------------------------------------------------
for _tool in ffmpeg ffprobe sha256sum awk sort stat mktemp realpath; do
  command -v "$_tool" >/dev/null 2>&1 || die "required command not found: $_tool"
done

[[ -e $INPUT ]] || die "input file not found: $INPUT"
[[ -f $INPUT ]] || die "input is not a regular file: $INPUT"
[[ -r $INPUT ]] || die "input is not readable: $INPUT"

IN_ABS=$(realpath -m -- "$INPUT") || die "could not resolve input path: $INPUT"
OUT_ABS=$(realpath -m -- "$OUTPUT_ARG") || die "could not resolve output path: $OUTPUT_ARG"
[[ $IN_ABS != "$OUT_ABS" ]] || die "INPUT and OUTPUT must be different files"
if [[ -d $OUT_ABS ]]; then
  die "output path is a directory: $OUTPUT_ARG"
fi
if [[ -e $OUT_ABS && $IN_ABS -ef $OUT_ABS ]]; then
  die "INPUT and OUTPUT refer to the same file"
fi
if [[ -e $OUT_ABS && $FORCE -ne 1 ]]; then
  die "output already exists: $OUTPUT_ARG (pass --force to replace it atomically)"
fi
OUT_DIR=$(dirname -- "$OUT_ABS")
OUT_BASE=$(basename -- "$OUT_ABS")
if [[ -e $OUT_DIR && ! -d $OUT_DIR ]]; then
  die "output parent is not a directory: $OUT_DIR"
fi
OUTPUT="$OUT_ABS"

# ---------------------------------------------------------------------------
# Probe input
# ---------------------------------------------------------------------------
STREAM_INFO=$(ffprobe -v error -select_streams v:0 \
  -show_entries stream=index,codec_name,width,height,pix_fmt,start_time,duration,avg_frame_rate,r_frame_rate,nb_frames \
  -of default=nw=1:nk=0 -- "$INPUT") || die "ffprobe failed to read a video stream from: $INPUT"
[[ -n $STREAM_INFO ]] || die "no video stream found in: $INPUT"

SRC_W=""
SRC_H=""
SRC_CODEC=""
STREAM_START=""
STREAM_DUR=""
while IFS='=' read -r _k _v; do
  case "$_k" in
    width) SRC_W=$_v ;;
    height) SRC_H=$_v ;;
    codec_name) SRC_CODEC=$_v ;;
    start_time) STREAM_START=$_v ;;
    duration) STREAM_DUR=$_v ;;
  esac
done <<< "$STREAM_INFO"

is_pos_int "$SRC_W" && is_pos_int "$SRC_H" || die "could not determine input video dimensions"
SRC_W=$((10#$SRC_W))
SRC_H=$((10#$SRC_H))
if ! is_number "$STREAM_START"; then
  STREAM_START=0
fi

FORMAT_DUR=$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 -- "$INPUT" 2>/dev/null || true)
if is_pos_number "$STREAM_DUR"; then
  TOTAL_DUR=$STREAM_DUR
elif is_pos_number "$FORMAT_DUR"; then
  TOTAL_DUR=$FORMAT_DUR
else
  die "could not determine input duration with ffprobe"
fi

if [[ -n $CROP_W ]]; then
  if ((CROP_X + CROP_W > SRC_W || CROP_Y + CROP_H > SRC_H)); then
    die "--crop ${CROP_W}:${CROP_H}:${CROP_X}:${CROP_Y} exceeds input ${SRC_W}x${SRC_H}"
  fi
fi

if [[ -z $OUT_W ]]; then
  if [[ -n $CROP_W ]]; then
    OUT_W=$CROP_W
    OUT_H=$CROP_H
  else
    OUT_W=$SRC_W
    OUT_H=$SRC_H
  fi
  if ((OUT_W % 2 != 0 || OUT_H % 2 != 0)); then
    die "output dimensions ${OUT_W}x${OUT_H} must be even; pass --size with even WIDTHxHEIGHT"
  fi
fi

# ---------------------------------------------------------------------------
# Probe keyframes and build a frame-exact chunk plan
# ---------------------------------------------------------------------------
KF_RAW=$(ffprobe -v error -select_streams v:0 -skip_frame nokey \
  -show_entries frame=best_effort_timestamp_time -of csv=p=0 -- "$INPUT" 2>&1) \
  || die "ffprobe keyframe scan failed: $KF_RAW"

KF_CLEAN=$(printf '%s\n' "$KF_RAW" | tr -d '\r' | awk -v st="$STREAM_START" -v total="$TOTAL_DUR" '
  {
    t = $1
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", t)
    if (t !~ /^-?[0-9]+([.][0-9]+)?$/) next
    rt = t - st
    if (rt < 0 && rt > -0.01) rt = 0
    if (rt < 0) next
    if (rt > total + 0.0005) next
    if (rt < 0) rt = 0
    if (rt > total) rt = total
    printf "%.6f\n", rt
  }' | sort -g -u)

KF_FALLBACK_USED=0
if [[ -z $KF_CLEAN ]]; then
  KF_FALLBACK_USED=1
  KF_CLEAN=$(ffprobe -v error -select_streams v:0 \
    -show_entries packet=pts_time,flags -of csv=p=0 -- "$INPUT" 2>/dev/null \
    | tr -d '\r' | awk -F, -v st="$STREAM_START" -v total="$TOTAL_DUR" '
      $1 ~ /^-?[0-9]+([.][0-9]+)?$/ && $2 ~ /K/ {
        rt = $1 - st
        if (rt < 0 && rt > -0.01) rt = 0
        if (rt < 0 || rt > total + 0.0005) next
        if (rt > total) rt = total
        printf "%.6f\n", rt
      }' | sort -g -u || true)
fi
[[ -n $KF_CLEAN ]] || die "could not detect any video keyframes in: $INPUT"

mapfile -t KF_TIMES <<< "$KF_CLEAN"
KF_COUNT=${#KF_TIMES[@]}
SPAN_START=${KF_TIMES[0]}
SPAN_END=$TOTAL_DUR
SPAN_DUR=$(awk -v a="$SPAN_END" -v b="$SPAN_START" 'BEGIN { d = a - b; if (d < 0) d = 0; printf "%.6f", d }')
if awk -v d="$SPAN_DUR" 'BEGIN { exit !(d <= 0) }'; then
  die "input has no usable duration after first keyframe ($SPAN_START s)"
fi
if awk -v s="$SPAN_START" 'BEGIN { exit !(s > 0.01) }'; then
  warn "first keyframe is at ${SPAN_START}s; keyframe-sampled output starts there"
fi

LAST_KF=${KF_TIMES[$((KF_COUNT - 1))]}
TOTAL_FRAMES=$(awk -v span="$SPAN_DUR" -v fps="$FPS" -v sp="$SPEED" \
  'BEGIN { printf "%d", int(span * fps / sp + 0.5) }')
is_pos_int "$TOTAL_FRAMES" || die "input span is too short for --speed $SPEED --fps $FPS"
HOLD_FRAMES=$(awk -v h="$HOLD_SECONDS" -v fps="$FPS" 'BEGIN { printf "%d", int(h * fps + 0.5) }')
is_int "$HOLD_FRAMES" || die "could not compute hold frame count"

N_CHUNKS=$CHUNKS
if ((N_CHUNKS > KF_COUNT)); then
  warn "--chunks $N_CHUNKS exceeds detected keyframe count $KF_COUNT; using $N_CHUNKS -> $KF_COUNT chunks"
  N_CHUNKS=$KF_COUNT
fi
if ((N_CHUNKS > TOTAL_FRAMES)); then
  warn "--chunks $N_CHUNKS exceeds output frame count $TOTAL_FRAMES; using $TOTAL_FRAMES chunks"
  N_CHUNKS=$TOTAL_FRAMES
fi
if ((N_CHUNKS < 1)); then
  N_CHUNKS=1
fi

if [[ -z $JOBS ]]; then
  JOBS=$N_CHUNKS
elif ((JOBS > N_CHUNKS)); then
  JOBS=$N_CHUNKS
fi

PLAN_OUT=$(printf '%s\n' "${KF_TIMES[@]}" | awk \
  -v nreq="$N_CHUNKS" -v total="$TOTAL_DUR" -v span_start="$SPAN_START" \
  -v speed="$SPEED" -v fps="$FPS" -v total_frames="$TOTAL_FRAMES" '
  function abs(x) { return x < 0 ? -x : x }
  function rnd(x) { return int(x + 0.5) }
  {
    kf[NR] = $1
  }
  END {
    n = NR
    nch = nreq
    if (nch > n) nch = n
    if (nch < 1) nch = 1
    b[1] = 1
    prev = 1
    for (i = 2; i <= nch; i++) {
      ideal = span_start + (total - span_start) * (i - 1) / nch
      maxidx = n - (nch - i)
      best = prev + 1
      bestdiff = abs(kf[best] - ideal)
      for (j = prev + 1; j <= maxidx; j++) {
        d = abs(kf[j] - ideal)
        if (d < bestdiff - 1e-9) {
          best = j
          bestdiff = d
        }
      }
      b[i] = best
      prev = best
    }
    printf "NCHUNKS\t%d\n", nch
    prev_f = 0
    for (i = 1; i <= nch; i++) {
      start = kf[b[i]]
      if (i < nch) {
        end = kf[b[i + 1]]
        ef = rnd((end - span_start) * fps / speed)
        if (ef < prev_f) ef = prev_f
      } else {
        end = total
        ef = total_frames
      }
      sf = prev_f
      frames = ef - sf
      printf "CHUNK\t%d\t%d\t%.6f\t%.6f\t%.6f\t%d\t%d\t%d\n", \
        i - 1, b[i], start, end, end - start, sf, ef, frames
      prev_f = ef
    }
  }')

CH_START=()
CH_END=()
CH_LEN=()
CH_SF=()
CH_EF=()
CH_FRAMES=()
while IFS=$'\t' read -r _tag _a _b _c _d _e _f _g _h; do
  case "$_tag" in
    NCHUNKS)
      # awk's clamped value matches the Bash pre-clamp in normal cases.
      if ((_a != N_CHUNKS)); then
        N_CHUNKS=$_a
      fi
      ;;
    CHUNK)
      CH_START[$_a]=$_c
      CH_END[$_a]=$_d
      CH_LEN[$_a]=$_e
      CH_SF[$_a]=$_f
      CH_EF[$_a]=$_g
      CH_FRAMES[$_a]=$_h
      ;;
  esac
done <<< "$PLAN_OUT"

if ((N_CHUNKS < 1 || ${#CH_FRAMES[@]} != N_CHUNKS)); then
  die "internal error: chunk plan parsing failed"
fi
_plan_sum=0
for ((_i = 0; _i < N_CHUNKS; _i++)); do
  [[ -n ${CH_FRAMES[$_i]:-} ]] || die "internal error: missing frame count for chunk $((_i + 1))"
  if ((CH_FRAMES[_i] <= 0)); then
    die "chunk planning produced zero output frames for chunk $((_i + 1)); reduce --chunks or raise --fps"
  fi
  _plan_sum=$((_plan_sum + CH_FRAMES[_i]))
done
if ((_plan_sum != TOTAL_FRAMES)); then
  die "internal error: planned chunk frames ($_plan_sum) != total frames ($TOTAL_FRAMES)"
fi
if [[ -n $JOBS ]] && ((JOBS > N_CHUNKS)); then
  JOBS=$N_CHUNKS
fi
if [[ -z $JOBS ]]; then
  JOBS=$N_CHUNKS
fi

EXPECTED_TOTAL_FRAMES=$((TOTAL_FRAMES + HOLD_FRAMES))
TAIL_GAP=$(awk -v total="$TOTAL_DUR" -v last="$LAST_KF" \
  'BEGIN { d = total - last; if (d < 0) d = 0; printf "%.6f", d }')
# tpad is only attached to the final chunk, after all drawtext filters.  Its
# duration is deliberately generous: it fills any unsampled tail after the last
# keyframe, provides the requested hold, and -frames:v trims to the exact total.
TPAD_DURATION=$(awk -v hold="$HOLD_SECONDS" -v gap="$TAIL_GAP" -v speed="$SPEED" -v fps="$FPS" \
  'BEGIN { printf "%.6f", hold + gap / speed + 2.0 / fps + 0.05 }')
GOP=$((FPS * 2))

# ---------------------------------------------------------------------------
# Overlay layout / font
# ---------------------------------------------------------------------------
TIMER_FS=""
LABEL_FS=""
TIMER_BORDER=""
LABEL_BORDER=""
X0=""
Y_TIMER=""
LABEL_YS=()
FONT_FILTER=""
if ((TIMER == 1 || ${#LABELS[@]} > 0)); then
  if [[ -n $FONT_FILE ]]; then
    [[ -r $FONT_FILE ]] || die "--font-file is not readable: $FONT_FILE"
    FONT_FILE=$(realpath -m -- "$FONT_FILE")
  else
    for _cand in \
      /usr/share/fonts/TTF/DejaVuSansMono-Bold.ttf \
      /usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf \
      /usr/share/fonts/dejavu/DejaVuSansMono-Bold.ttf \
      /usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf; do
      if [[ -r $_cand ]]; then
        FONT_FILE=$_cand
        break
      fi
    done
    if [[ -z $FONT_FILE ]] && command -v fc-match >/dev/null 2>&1; then
      _fc=$(fc-match -f '%{file}' 'DejaVu Sans Mono:style=Bold' 2>/dev/null || true)
      if [[ -n $_fc && -r $_fc ]]; then
        FONT_FILE=$_fc
      fi
    fi
    [[ -n $FONT_FILE ]] || die "could not locate a TrueType font; pass --font-file PATH"
  fi
  FONT_FILTER=$(filter_escape_path "$FONT_FILE")

  _layout=$(awk -v h="$OUT_H" 'BEGIN {
    s = h / 720.0
    tf = int(32 * s + 0.5); if (tf < 8) tf = 8
    lf = int(22 * s + 0.5); if (lf < 6) lf = 6
    tb = int(12 * s + 0.5); if (tb < 2) tb = 2
    lb = int(8 * s + 0.5); if (lb < 2) lb = 2
    gap = int(10 * s + 0.5); if (gap < 2) gap = 2
    x = int(24 * s + 0.5); if (x < 2) x = 2
    yt = int(20 * s + 0.5); if (yt < 2) yt = 2
    printf "%d %d %d %d %d %d %d\n", tf, lf, tb, lb, gap, x, yt
  }')
  read -r TIMER_FS LABEL_FS TIMER_BORDER LABEL_BORDER _GAP X0 Y_TIMER <<< "$_layout"

  if ((TIMER == 1)); then
    _y=$((Y_TIMER + TIMER_FS + TIMER_BORDER + _GAP + LABEL_BORDER))
  else
    _y=$Y_TIMER
  fi
  for ((_j = 0; _j < ${#LABELS[@]}; _j++)); do
    LABEL_YS[$_j]=$_y
    _y=$((_y + LABEL_FS + 2 * LABEL_BORDER + _GAP))
  done
fi

# ---------------------------------------------------------------------------
# Filter graph helpers
# ---------------------------------------------------------------------------
build_filter() {
  local _idx=$1
  local _fg="[0:v]setpts=(PTS-STARTPTS)/${SPEED},fps=${FPS}"
  if [[ -n $CROP_W ]]; then
    _fg+=",crop=${CROP_W}:${CROP_H}:${CROP_X}:${CROP_Y}"
  fi
  _fg+=",scale=${OUT_W}:${OUT_H}:flags=bicubic"
  if ((TIMER == 1)); then
    _fg+=",drawtext=fontfile=${FONT_FILTER}:textfile=timer_${_idx}.txt:expansion=normal:fontsize=${TIMER_FS}:fontcolor=yellow:box=1:boxcolor=black@0.8:boxborderw=${TIMER_BORDER}:x=${X0}:y=${Y_TIMER}"
  fi
  for ((_j = 0; _j < ${#LABELS[@]}; _j++)); do
    _fg+=",drawtext=fontfile=${FONT_FILTER}:textfile=label_${_j}.txt:expansion=none:fontsize=${LABEL_FS}:fontcolor=white:box=1:boxcolor=black@0.7:boxborderw=${LABEL_BORDER}:x=${X0}:y=${LABEL_YS[$_j]}"
  done
  if ((_idx == N_CHUNKS - 1)); then
    _fg+=",tpad=stop_mode=clone:stop_duration=${TPAD_DURATION}"
  fi
  _fg+="[vout]"
  printf '%s' "$_fg"
}

make_chunk_cmd() {
  local _idx=$1
  local _crf=$2
  local _frames=${CH_FRAMES[$_idx]}
  if ((_idx == N_CHUNKS - 1)); then
    _frames=$((_frames + HOLD_FRAMES))
  fi
  local _seek_t
  _seek_t=$(awk -v l="${CH_LEN[$_idx]}" 'BEGIN { printf "%.6f", l + 0.001 }')
  local _fg
  _fg=$(build_filter "$_idx")
  local _seg
  _seg=$(printf 'seg_%04d.mp4' "$_idx")
  CHUNK_CMD=(ffmpeg -nostdin -hide_banner -y -v warning
    -skip_frame nokey -ss "${CH_START[$_idx]}" -t "$_seek_t" -i "$IN_ABS"
    -filter_complex "$_fg" -map "[vout]" -an
    -c:v libx264 -preset "$PRESET" -crf "$_crf" -pix_fmt yuv420p -g "$GOP" -bf 0
    -frames:v "$_frames" "$_seg")
}

print_cmd() {
  local _first=1 _w
  for _w in "$@"; do
    if ((_first == 1)); then
      printf '%q' "$_w"
      _first=0
    else
      printf ' %q' "$_w"
    fi
  done
}

# ---------------------------------------------------------------------------
# Dry run
# ---------------------------------------------------------------------------
if ((DRY_RUN == 1)); then
  _work_plan="${OUT_DIR}/.${OUT_BASE}.work.XXXXXX"
  printf 'Input: %s\n' "$IN_ABS"
  printf '  video: %s %sx%s, duration %ss, start_time %ss\n' "${SRC_CODEC:-?}" "$SRC_W" "$SRC_H" "$TOTAL_DUR" "$STREAM_START"
  if ((KF_FALLBACK_USED == 1)); then
    printf '  keyframes: %s detected via packet flags (fallback)\n' "$KF_COUNT"
  else
    printf '  keyframes: %s detected via ffprobe -skip_frame nokey\n' "$KF_COUNT"
  fi
  printf 'Output: %s\n' "$OUTPUT"
  printf '  speed: %sx, fps: %s, codec: libx264 (%s), crf: %s (step %s, max retries %s)\n' \
    "$SPEED" "$FPS" "$PRESET" "$CRF" "$CRF_STEP" "$MAX_RETRIES"
  if [[ -n $MAX_BYTES ]]; then
    printf '  size limit: %s bytes\n' "$MAX_BYTES"
  else
    printf '  size limit: none\n'
  fi
  if [[ -n $CROP_W ]]; then
    printf '  crop: %s:%s:%s:%s, output size: %sx%s (bicubic scale)\n' \
      "$CROP_W" "$CROP_H" "$CROP_X" "$CROP_Y" "$OUT_W" "$OUT_H"
  else
    printf '  crop: none, output size: %sx%s (bicubic scale)\n' "$OUT_W" "$OUT_H"
  fi
  printf '  source span: %ss..%ss; output frames: %s total + %s hold = %s (expected %ss)\n' \
    "$SPAN_START" "$SPAN_END" "$TOTAL_FRAMES" "$HOLD_FRAMES" "$EXPECTED_TOTAL_FRAMES" \
    "$(awk -v f="$EXPECTED_TOTAL_FRAMES" -v fps="$FPS" 'BEGIN { printf "%.3f", f / fps }')"
  printf '  chunks: %s, jobs: %s, final tpad: %ss after HUD (tail gap %ss)\n' \
    "$N_CHUNKS" "$JOBS" "$TPAD_DURATION" "$TAIL_GAP"
  if ((TIMER == 1 || ${#LABELS[@]} > 0)); then
    printf '  layout: x=%s; timer=%s' "$X0" "$( ((TIMER == 1)) && printf 'y=%s fontsize=%s border=%s;' "$Y_TIMER" "$TIMER_FS" "$TIMER_BORDER" || printf 'off;')"
    if ((${#LABELS[@]} == 0)); then
      printf ' labels=off'
    else
      printf ' labels=%s rows fontsize=%s border=%s first_y=%s' \
        "${#LABELS[@]}" "$LABEL_FS" "$LABEL_BORDER" "${LABEL_YS[0]}"
    fi
    printf '; font=%s\n' "$FONT_FILE"
  else
    printf '  overlays: none\n'
  fi
  printf 'Work directory (created on run): %s\n' "$_work_plan"
  printf 'Chunks:\n'
  for ((_i = 0; _i < N_CHUNKS; _i++)); do
    _enc_frames=${CH_FRAMES[$_i]}
    if ((_i == N_CHUNKS - 1)); then
      _enc_frames=$((_enc_frames + HOLD_FRAMES))
    fi
    printf '  [%d/%d] src %ss..%ss (len %ss), output frames %s..%s (%s planned' \
      "$((_i + 1))" "$N_CHUNKS" "${CH_START[$_i]}" "${CH_END[$_i]}" "${CH_LEN[$_i]}" \
      "${CH_SF[$_i]}" "${CH_EF[$_i]}" "${CH_FRAMES[$_i]}"
    if ((_i == N_CHUNKS - 1 && HOLD_FRAMES > 0)); then
      printf ' + %s hold = %s encoded' "$HOLD_FRAMES" "$_enc_frames"
    else
      printf ', %s encoded' "$_enc_frames"
    fi
    printf ')\n'
    if ((TIMER == 1)); then
      printf '    timer_%d.txt: %s\n' "$_i" "$(timer_text_for "${CH_START[$_i]}")"
    fi
    make_chunk_cmd "$_i" "$CRF"
    printf '    (cd %q && ' "$_work_plan"
    print_cmd "${CHUNK_CMD[@]}"
    printf ')\n'
  done
  if ((${#LABELS[@]} > 0)); then
    printf 'Labels:\n'
    for ((_j = 0; _j < ${#LABELS[@]}; _j++)); do
      printf '  label_%d.txt (y=%s): %s\n' "$_j" "${LABEL_YS[$_j]}" "${LABELS[$_j]}"
    done
  fi
  printf 'Concat (per pass): ffmpeg -nostdin -hide_banner -y -v warning -f concat -safe 0 -i concat_passN.txt -map 0:v:0 -c copy -an -movflags +faststart candidate.mp4\n'
  printf 'Verification (final candidate): ffprobe stream/frame-count/audio checks; full decode ffmpeg -nostdin -hide_banner -loglevel error -xerror -err_detect explode -i candidate.mp4 -map 0:v:0 -an -f null -; sha256sum\n'
  printf 'Dry run: no files were written and no transcoding was performed.\n'
  exit 0
fi

# ---------------------------------------------------------------------------
# Actual run: create beside-output workspace, write files, encode
# ---------------------------------------------------------------------------
mkdir -p -- "$OUT_DIR" || die "could not create output directory: $OUT_DIR"
OUT_DIR=$(cd -- "$OUT_DIR" && pwd -P) || die "could not resolve output directory"
OUTPUT="$OUT_DIR/$OUT_BASE"
if [[ -e $OUTPUT && $FORCE -ne 1 ]]; then
  die "output already exists: $OUTPUT (pass --force to replace it atomically)"
fi
if [[ -e $OUTPUT && $IN_ABS -ef $OUTPUT ]]; then
  die "INPUT and OUTPUT refer to the same file"
fi

WORK_DIR=$(mktemp -d -- "${OUT_DIR}/.${OUT_BASE}.work.XXXXXX") \
  || die "could not create work directory beside output: $OUT_DIR"
WORK_DIR_CREATED=1
ACTIVE_PIDS=()
ACTIVE_IDX=()
CURRENT_PASS=0

kill_active_chunks() {
  local _pid
  if ((${#ACTIVE_PIDS[@]} == 0)); then
    return 0
  fi
  for _pid in "${ACTIVE_PIDS[@]}"; do
    kill -TERM "$_pid" 2>/dev/null || true
  done
  for _pid in "${ACTIVE_PIDS[@]}"; do
    wait "$_pid" 2>/dev/null || true
  done
  ACTIVE_PIDS=()
  ACTIVE_IDX=()
}

cleanup() {
  local _rc=$?
  trap - EXIT INT TERM
  kill_active_chunks || true
  if ((WORK_DIR_CREATED == 1)) && [[ -n ${WORK_DIR:-} && -d ${WORK_DIR:-} ]]; then
    if ((KEEP_TEMP == 1)); then
      printf '%s: kept work directory: %s\n' "$PROG" "$WORK_DIR" >&2
    else
      rm -rf -- "$WORK_DIR" || true
    fi
  fi
  exit "$_rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cd -- "$WORK_DIR" || die "could not enter work directory: $WORK_DIR"

# Write timer/label text files.
if ((TIMER == 1)); then
  for ((_i = 0; _i < N_CHUNKS; _i++)); do
    timer_text_for "${CH_START[$_i]}" > "$(printf 'timer_%d.txt' "$_i")"
  done
fi
for ((_j = 0; _j < ${#LABELS[@]}; _j++)); do
  printf '%s' "${LABELS[$_j]}" > "$(printf 'label_%d.txt' "$_j")"
done

# Persist a human-readable manifest (useful with --keep-temp).
{
  printf 'input=%s\n' "$IN_ABS"
  printf 'output=%s\n' "$OUTPUT"
  printf 'source=%sx%s duration=%s start_time=%s\n' "$SRC_W" "$SRC_H" "$TOTAL_DUR" "$STREAM_START"
  printf 'speed=%s fps=%s preset=%s initial_crf=%s crf_step=%s max_retries=%s max_bytes=%s\n' \
    "$SPEED" "$FPS" "$PRESET" "$CRF" "$CRF_STEP" "$MAX_RETRIES" "${MAX_BYTES:-none}"
  printf 'crop=%s size=%sx%s hold_seconds=%s hold_frames=%s\n' \
    "${CROP:-none}" "$OUT_W" "$OUT_H" "$HOLD_SECONDS" "$HOLD_FRAMES"
  printf 'keyframes=%s chunks=%s jobs=%s total_frames=%s expected_frames=%s\n' \
    "$KF_COUNT" "$N_CHUNKS" "$JOBS" "$TOTAL_FRAMES" "$EXPECTED_TOTAL_FRAMES"
  printf 'timer=%s labels=%s font=%s\n' "$TIMER" "${#LABELS[@]}" "${FONT_FILE:-none}"
  for ((_i = 0; _i < N_CHUNKS; _i++)); do
    printf 'chunk=%d start=%s end=%s len=%s frames=%s\n' \
      "$((_i + 1))" "${CH_START[$_i]}" "${CH_END[$_i]}" "${CH_LEN[$_i]}" "${CH_FRAMES[$_i]}"
  done
} > manifest.txt

printf '%s: input %s (%sx%s, %ss, %s keyframes); output %sx%s @ %s fps, speed %sx\n' \
  "$PROG" "$IN_ABS" "$SRC_W" "$SRC_H" "$TOTAL_DUR" "$KF_COUNT" "$OUT_W" "$OUT_H" "$FPS" "$SPEED"
printf '%s: plan %s chunk(s), jobs %s, output frames %s + %s hold = %s; work dir %s\n' \
  "$PROG" "$N_CHUNKS" "$JOBS" "$TOTAL_FRAMES" "$HOLD_FRAMES" "$EXPECTED_TOTAL_FRAMES" "$WORK_DIR"

probe_packet_count() {
  local _file=$1 _n=""
  _n=$(ffprobe -v error -select_streams v:0 -count_packets \
    -show_entries stream=nb_read_packets -of default=nw=1:nk=1 -- "$_file" 2>/dev/null \
    | tr -d '\r' | awk 'NF { print $1; exit }' || true)
  if ! is_int "$_n"; then
    _n=$(ffprobe -v error -select_streams v:0 \
      -show_entries stream=nb_frames -of default=nw=1:nk=1 -- "$_file" 2>/dev/null \
      | tr -d '\r' | awk 'NF { print $1; exit }' || true)
  fi
  printf '%s' "$_n"
}

drain_one_chunk() {
  local _pid=${ACTIVE_PIDS[0]}
  local _idx=${ACTIVE_IDX[0]}
  local _rc=0
  if wait "$_pid"; then
    _rc=0
  else
    _rc=$?
  fi
  ACTIVE_PIDS=("${ACTIVE_PIDS[@]:1}")
  ACTIVE_IDX=("${ACTIVE_IDX[@]:1}")
  local _log
  _log=$(printf 'chunk_%04d.pass%d.log' "$_idx" "$CURRENT_PASS")
  if ((_rc != 0)); then
    {
      printf '%s: error: chunk %d/%d failed in pass %d (rc=%d)\n' \
        "$PROG" "$((_idx + 1))" "$N_CHUNKS" "$CURRENT_PASS" "$_rc"
      if [[ -s $_log ]]; then
        printf '%s: last 30 lines of %s:\n' "$PROG" "$_log"
        tail -n 30 -- "$_log" || true
      fi
    } >&2
    kill_active_chunks || true
    return 1
  fi
  local _seg
  _seg=$(printf 'seg_%04d.mp4' "$_idx")
  if [[ ! -s $_seg ]]; then
    kill_active_chunks || true
    die "chunk $((_idx + 1)) in pass $CURRENT_PASS produced no output (see $_log)"
  fi
  local _okdesc="${CH_FRAMES[$_idx]} frames"
  if ((_idx == N_CHUNKS - 1 && HOLD_FRAMES > 0)); then
    _okdesc="${CH_FRAMES[$_idx]} frames + ${HOLD_FRAMES} hold = $((CH_FRAMES[_idx] + HOLD_FRAMES)) encoded"
  fi
  printf '%s: pass %d: chunk %d/%d ok (%s, %s bytes)\n' \
    "$PROG" "$CURRENT_PASS" "$((_idx + 1))" "$N_CHUNKS" "$_okdesc" "$(stat -c%s -- "$_seg")"
  return 0
}

CANDIDATE=candidate.mp4
FINAL_PASS=0
FINAL_CRF=0
CANDIDATE_SIZE=0
SUCCESS=0
attempt=0
while ((attempt <= MAX_RETRIES)); do
  pass=$((attempt + 1))
  CURRENT_PASS=$pass
  pass_crf=$((CRF + attempt * CRF_STEP))
  if ((pass_crf > 51)); then
    pass_crf=51
  fi

  info "pass $pass: encoding $N_CHUNKS chunk(s) at CRF $pass_crf (jobs=$JOBS, preset=$PRESET, speed=${SPEED}x)"
  rm -f -- "$CANDIDATE" || true

  for ((_i = 0; _i < N_CHUNKS; _i++)); do
    while ((${#ACTIVE_PIDS[@]} >= JOBS)); do
      drain_one_chunk
    done
    make_chunk_cmd "$_i" "$pass_crf"
    _log=$(printf 'chunk_%04d.pass%d.log' "$_i" "$pass")
    "${CHUNK_CMD[@]}" >"$_log" 2>&1 &
    _pid=$!
    ACTIVE_PIDS+=("$_pid")
    ACTIVE_IDX+=("$_i")
  done
  while ((${#ACTIVE_PIDS[@]} > 0)); do
    drain_one_chunk
  done

  # Verify chunk frame counts (fast packet count; no full decode yet).
  for ((_i = 0; _i < N_CHUNKS; _i++)); do
    _seg=$(printf 'seg_%04d.mp4' "$_i")
    _expected=${CH_FRAMES[$_i]}
    if ((_i == N_CHUNKS - 1)); then
      _expected=$((_expected + HOLD_FRAMES))
    fi
    _actual=$(probe_packet_count "$_seg")
    if [[ $_actual != "$_expected" ]]; then
      _badlog=$(printf 'chunk_%04d.pass%d.log' "$_i" "$pass")
      die "chunk $((_i + 1)) pass $pass frame count mismatch: expected $_expected, ffprobe got '${_actual:-empty}' (log: $_badlog)"
    fi
  done

  # Concat chunks without re-encoding.
  _concat_list=$(printf 'concat_pass%d.txt' "$pass")
  : > "$_concat_list"
  for ((_i = 0; _i < N_CHUNKS; _i++)); do
    printf "file 'seg_%04d.mp4'\n" "$_i" >> "$_concat_list"
  done
  _concat_log=$(printf 'concat_pass%d.log' "$pass")
  if ! ffmpeg -nostdin -hide_banner -y -v warning -f concat -safe 0 -i "$_concat_list" \
      -map 0:v:0 -c copy -an -movflags +faststart "$CANDIDATE" >"$_concat_log" 2>&1; then
    {
      printf '%s: error: concat failed in pass %d\n' "$PROG" "$pass"
      if [[ -s $_concat_log ]]; then
        printf '%s: last 30 lines of %s:\n' "$PROG" "$_concat_log"
        tail -n 30 -- "$_concat_log" || true
      fi
    } >&2
    die "concat failed; inspect logs with --keep-temp"
  fi
  [[ -s $CANDIDATE ]] || die "concat produced an empty candidate in pass $pass"

  CANDIDATE_SIZE=$(stat -c%s -- "$CANDIDATE")
  if [[ -n $MAX_BYTES ]] && ((CANDIDATE_SIZE > MAX_BYTES)); then
    if ((attempt >= MAX_RETRIES)); then
      die "final candidate is $CANDIDATE_SIZE bytes > --max-bytes $MAX_BYTES after $pass pass(es) (last CRF $pass_crf); raise --max-retries/--crf or relax the limit"
    fi
    if ((pass_crf >= 51)); then
      die "final candidate is $CANDIDATE_SIZE bytes > --max-bytes $MAX_BYTES even at CRF 51; relax the limit or reduce output size"
    fi
    _next_crf=$((pass_crf + CRF_STEP))
    if ((_next_crf > 51)); then
      _next_crf=51
    fi
    warn "pass $pass (CRF $pass_crf): candidate is $CANDIDATE_SIZE bytes > limit $MAX_BYTES; retrying from raw source at CRF $_next_crf"
    # Discard chunks/candidate; logs from the failed pass stay in the work dir.
    for ((_i = 0; _i < N_CHUNKS; _i++)); do
      rm -f -- "$(printf 'seg_%04d.mp4' "$_i")" || true
    done
    rm -f -- "$CANDIDATE" || true
    attempt=$((attempt + 1))
    continue
  fi

  FINAL_PASS=$pass
  FINAL_CRF=$pass_crf
  SUCCESS=1
  break
done
if ((SUCCESS != 1)); then
  die "encoding did not produce a size-compliant candidate"
fi

# ---------------------------------------------------------------------------
# Verify final candidate: ffprobe + full decode + SHA-256, then atomic publish
# ---------------------------------------------------------------------------
verify_raw=$(ffprobe -v error -select_streams v:0 -count_packets \
  -show_entries stream=codec_name,profile,width,height,pix_fmt,avg_frame_rate,r_frame_rate,nb_frames,nb_read_packets,duration \
  -of default=nw=1:nk=0 -- "$CANDIDATE") || die "ffprobe verification failed on candidate"
[[ -n $verify_raw ]] || die "ffprobe verification returned no video stream"

V_CODEC=""
V_PROFILE=""
V_WIDTH=""
V_HEIGHT=""
V_PIX_FMT=""
V_AVG_FPS=""
V_R_FPS=""
V_NB_FRAMES=""
V_NB_READ_PACKETS=""
V_DURATION=""
while IFS='=' read -r _k _v; do
  case "$_k" in
    codec_name) V_CODEC=$_v ;;
    profile) V_PROFILE=$_v ;;
    width) V_WIDTH=$_v ;;
    height) V_HEIGHT=$_v ;;
    pix_fmt) V_PIX_FMT=$_v ;;
    avg_frame_rate) V_AVG_FPS=$_v ;;
    r_frame_rate) V_R_FPS=$_v ;;
    nb_frames) V_NB_FRAMES=$_v ;;
    nb_read_packets) V_NB_READ_PACKETS=$_v ;;
    duration) V_DURATION=$_v ;;
  esac
done <<< "$verify_raw"

[[ $V_CODEC == h264 ]] || die "verification: codec is '$V_CODEC', expected h264"
[[ $V_PIX_FMT == yuv420p ]] || die "verification: pix_fmt is '$V_PIX_FMT', expected yuv420p"
[[ $V_WIDTH == "$OUT_W" ]] || die "verification: width is '$V_WIDTH', expected $OUT_W"
[[ $V_HEIGHT == "$OUT_H" ]] || die "verification: height is '$V_HEIGHT', expected $OUT_H"
if [[ $V_AVG_FPS != "${FPS}/1" && $V_R_FPS != "${FPS}/1" ]]; then
  die "verification: fps mismatch (avg='$V_AVG_FPS', r='$V_R_FPS', expected ${FPS}/1)"
fi
_actual_frames=$V_NB_READ_PACKETS
if ! is_int "$_actual_frames"; then
  _actual_frames=$V_NB_FRAMES
fi
if [[ $_actual_frames != "$EXPECTED_TOTAL_FRAMES" ]]; then
  die "verification: frame count is '$_actual_frames', expected $EXPECTED_TOTAL_FRAMES"
fi
_expected_dur=$(awk -v f="$EXPECTED_TOTAL_FRAMES" -v fps="$FPS" 'BEGIN { printf "%.6f", f / fps }')
if awk -v d="${V_DURATION:-0}" -v e="$_expected_dur" 'BEGIN { x = d - e; if (x < 0) x = -x; exit !(x <= 0.1) }'; then
  :
else
  die "verification: duration '${V_DURATION:-?}' differs from expected $_expected_dur"
fi
_audio=$(ffprobe -v error -select_streams a -show_entries stream=index -of default=nw=1:nk=1 -- "$CANDIDATE" 2>/dev/null | tr -d '\r' | awk 'NF { print; exit }' || true)
if [[ -n $_audio ]]; then
  die "verification: unexpected audio stream found in candidate"
fi

_decode_log=$(printf 'decode_pass%d.log' "$FINAL_PASS")
if ! ffmpeg -nostdin -hide_banner -loglevel error -xerror -err_detect explode \
    -i "$CANDIDATE" -map 0:v:0 -an -f null - >"$_decode_log" 2>&1; then
  {
    printf '%s: error: full decode verification FAILED\n' "$PROG"
    if [[ -s $_decode_log ]]; then
      printf '%s: last 30 lines of %s:\n' "$PROG" "$_decode_log"
      tail -n 30 -- "$_decode_log" || true
    fi
  } >&2
  die "full decode verification failed; candidate was not published"
fi
if [[ -s $_decode_log ]]; then
  {
    printf '%s: error: full decode emitted errors\n' "$PROG"
    tail -n 30 -- "$_decode_log" || true
  } >&2
  die "full decode verification emitted errors; candidate was not published"
fi

FINAL_SHA=$(sha256sum -- "$CANDIDATE" | awk '{ print $1 }')
if [[ ! $FINAL_SHA =~ ^[0-9a-f]{64}$ ]]; then
  die "verification: failed to compute SHA-256"
fi

{
  printf 'file=%s\n' "$OUT_BASE"
  printf 'pass=%d crf=%d\n' "$FINAL_PASS" "$FINAL_CRF"
  printf 'size_bytes=%d\n' "$CANDIDATE_SIZE"
  printf 'codec=%s profile=%s pix_fmt=%s width=%s height=%s fps=%s\n' \
    "$V_CODEC" "${V_PROFILE:-?}" "$V_PIX_FMT" "$V_WIDTH" "$V_HEIGHT" "${V_AVG_FPS:-$V_R_FPS}"
  printf 'frames=%s duration=%s\n' "$_actual_frames" "${V_DURATION:-?}"
  printf 'ffprobe=PASS\nfull_decode=PASS\nsha256=%s\n' "$FINAL_SHA"
} > verification.txt

# Same-directory rename is atomic; the candidate was fully verified first.
mv -f -- "$CANDIDATE" "$OUTPUT" || die "failed to atomically publish output: $OUTPUT"

printf '%s: SUCCESS: %s\n' "$PROG" "$OUTPUT"
printf '%s:   size=%s bytes' "$PROG" "$CANDIDATE_SIZE"
if [[ -n $MAX_BYTES ]]; then
  printf ' (limit %s bytes)' "$MAX_BYTES"
fi
printf '; video=%s %sx%s %s fps, %s frames, %ss, no audio\n' \
  "$V_CODEC" "$V_WIDTH" "$V_HEIGHT" "$FPS" "$_actual_frames" "${V_DURATION:-?}"
printf '%s:   crf pass=%s crf=%s; verification=ffprobe PASS, full decode PASS, sha256 PASS\n' \
  "$PROG" "$FINAL_PASS" "$FINAL_CRF"
printf '%s:   SHA-256: %s\n' "$PROG" "$FINAL_SHA"
if ((KEEP_TEMP == 1)); then
  printf '%s:   work dir kept: %s\n' "$PROG" "$WORK_DIR"
fi
exit 0
