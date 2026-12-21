#!/usr/bin/env bash
# Regenerate cua-driver-fixes.patch from the working tree in src/.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="${CUA_DRIVER_SRC_DIR:-$REPO_ROOT/src}"
PATCH_OUT="${1:-${CUA_DRIVER_PATCH_FILE:-$REPO_ROOT/cua-driver-fixes.patch}}"
case "$PATCH_OUT" in /*) ;; *) PATCH_OUT="$PWD/$PATCH_OUT" ;; esac
UPSTREAM_COMMIT="${CUA_DRIVER_UPSTREAM_COMMIT:-65c84a97cd518173aab66e9f4b4189cd1a353f92}"
PATCH_PATHS="${CUA_DRIVER_PATCH_PATHS:-libs/cua-driver libs/cua}"

die() { echo "error: $*" >&2; exit 1; }

git -C "$SRC_DIR" rev-parse --git-dir >/dev/null 2>&1 \
  || die "missing upstream checkout at $SRC_DIR (run scripts/build-from-source.sh first)"
actual_head="$(git -C "$SRC_DIR" rev-parse HEAD)"
[[ "$actual_head" == "$UPSTREAM_COMMIT" ]] \
  || die "src HEAD is $actual_head, expected patch base $UPSTREAM_COMMIT (set CUA_DRIVER_UPSTREAM_COMMIT to override)"
read -r -a path_args <<< "$PATCH_PATHS"

gitpath="$(git -C "$SRC_DIR" rev-parse --git-path index)"
[[ "$gitpath" = /* ]] || gitpath="$SRC_DIR/$gitpath"
tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/cua-driver-patch.XXXXXX")"
tmp_out=""
cleanup() { rm -rf -- "$tmpdir"; [[ -z "$tmp_out" ]] || rm -f -- "$tmp_out"; }
trap cleanup EXIT

idx="$tmpdir/index"
objects_dir="$(git -C "$SRC_DIR" rev-parse --git-path objects)"
[[ "$objects_dir" = /* ]] || objects_dir="$SRC_DIR/$objects_dir"
mkdir -p "$tmpdir/objects"
export GIT_INDEX_FILE="$idx"
export GIT_OBJECT_DIRECTORY="$tmpdir/objects"
export GIT_ALTERNATE_OBJECT_DIRECTORIES="${GIT_ALTERNATE_OBJECT_DIRECTORIES:+$GIT_ALTERNATE_OBJECT_DIRECTORIES:}$objects_dir"
if [[ -f "$gitpath" ]]; then
  cp -- "$gitpath" "$idx"
else
  git -C "$SRC_DIR" read-tree HEAD
fi

# Update a private index (preserving sparse-checkout flags) from the worktree.
# New blobs go to the temporary object directory; src/.git stays untouched.
git -C "$SRC_DIR" -c core.filemode=true add -A -- "${path_args[@]}"

out_dir="$(dirname -- "$PATCH_OUT")"
mkdir -p -- "$out_dir"
tmp_out="$(mktemp "$out_dir/.cua-driver-fixes.patch.XXXXXX")"

git -C "$SRC_DIR" \
  -c core.quotepath=false \
  -c diff.noprefix=false \
  -c diff.mnemonicPrefix=false \
  -c diff.renames=false \
  -c color.ui=false \
  diff --cached HEAD --no-ext-diff --no-textconv --no-color \
  --binary --full-index --no-renames --diff-algorithm=myers \
  --src-prefix=a/ --dst-prefix=b/ -- "${path_args[@]}" > "$tmp_out"

[[ -s "$tmp_out" ]] || die "no changes found under: $PATCH_PATHS"

# Never include paths outside the upstream trees this fork patches.
unexpected="$(git -C "$SRC_DIR" apply --numstat "$tmp_out" \
  | awk '{print substr($0, index($0,$3))}' \
  | grep -Ev '^(libs/cua-driver|libs/cua)/' || true)"
[[ -z "$unexpected" ]] || die "generated patch contains unexpected paths: $unexpected"

# The patch must reverse-apply to the worktree it came from.
git -C "$SRC_DIR" apply --reverse --check "$tmp_out" \
  || die "generated patch does not reverse-apply cleanly to $SRC_DIR"

chmod 0644 "$tmp_out"
if [[ -f "$PATCH_OUT" ]] && cmp -s -- "$PATCH_OUT" "$tmp_out"; then
  echo "unchanged: $PATCH_OUT"
else
  mv -f -- "$tmp_out" "$PATCH_OUT"
  tmp_out=""
  echo "wrote: $PATCH_OUT"
fi
echo "files: $(git -C "$SRC_DIR" apply --numstat "$PATCH_OUT" | wc -l)  lines: $(wc -l < "$PATCH_OUT")  bytes: $(wc -c < "$PATCH_OUT")"
