#!/usr/bin/env bash
# Verify cua-driver-fixes.patch reverse-applies to src/ and forward-applies to
# a pristine upstream checkout at the pinned tag. Works offline with an existing
# pristine copy via CUA_DRIVER_PRISTINE_DIR; otherwise clones the tag sparsely.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="${CUA_DRIVER_SRC_DIR:-$REPO_ROOT/src}"
PATCH="${1:-${CUA_DRIVER_PATCH_FILE:-$REPO_ROOT/cua-driver-fixes.patch}}"
case "$PATCH" in /*) ;; *) PATCH="$PWD/$PATCH" ;; esac
TAG="${CUA_DRIVER_UPSTREAM_TAG:-nightly-cua-driver-rs-v0.76.5-nightly.20261216.49717383645}"
UPSTREAM_COMMIT="${CUA_DRIVER_UPSTREAM_COMMIT:-65c84a97cd518173aab66e9f4b4189cd1a353f92}"
PRISTINE_DIR="${CUA_DRIVER_PRISTINE_DIR:-}"
UPSTREAM_URL="${CUA_DRIVER_UPSTREAM_URL:-https://github.com/trycua/cua.git}"

die() { echo "error: $*" >&2; exit 1; }

[[ -f "$PATCH" ]] || die "patch not found: $PATCH"
git -C "$SRC_DIR" rev-parse --git-dir >/dev/null 2>&1 \
  || die "missing upstream checkout at $SRC_DIR (run scripts/build-from-source.sh first)"
[[ "$(git -C "$SRC_DIR" rev-parse HEAD)" == "$UPSTREAM_COMMIT" ]] \
  || die "src HEAD is not pinned upstream $UPSTREAM_COMMIT (set CUA_DRIVER_UPSTREAM_COMMIT to override)"

# 1) The patch must describe the tree currently checked out in src/.
git -C "$SRC_DIR" apply --reverse --check "$PATCH" \
  || die "patch does not reverse-apply cleanly to $SRC_DIR"
echo "ok: reverse-applies to $SRC_DIR"

# Check the patch contains no ignored/build paths.
mapfile -t paths < <(git -C "$SRC_DIR" apply --numstat -z "$PATCH" | tr '\0' '\n' | awk -F '\t' 'NF {print $NF}')
[[ ${#paths[@]} -gt 0 ]] || die "patch touches no files"
for p in "${paths[@]}"; do
  case "$p" in
    target/*|*/target/*|*__pycache__*|.git/*|*/.git/*)
      die "patch contains ignored/build path: $p" ;;
  esac
done

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/cua-driver-verify.XXXXXX")"
trap 'rm -rf -- "$tmpdir"' EXIT

# 2) Prepare a pristine upstream checkout at the exact tag.
if [[ -n "$PRISTINE_DIR" ]]; then
  [[ -d "$PRISTINE_DIR/.git" ]] || die "CUA_DRIVER_PRISTINE_DIR is not a git checkout: $PRISTINE_DIR"
  cp -a -- "$PRISTINE_DIR" "$tmpdir/src"
  git -C "$tmpdir/src" reset --hard HEAD >/dev/null
  git -C "$tmpdir/src" clean -fd >/dev/null
else
  echo "==> Cloning $TAG sparsely for forward-apply check"
  git clone --quiet --depth 1 --branch "$TAG" --filter=blob:none --sparse \
    "$UPSTREAM_URL" "$tmpdir/src"
  git -C "$tmpdir/src" sparse-checkout set libs/cua-driver
  git -C "$tmpdir/src" sparse-checkout add libs/cua
fi
[[ "$(git -C "$tmpdir/src" rev-parse HEAD)" == "$UPSTREAM_COMMIT" ]] \
  || die "pristine checkout is not at $UPSTREAM_COMMIT"

# 3) Forward apply on pristine; reverse check there proves a clean round-trip.
git -C "$tmpdir/src" apply --check "$PATCH" \
  || die "patch does not forward-apply cleanly to pristine upstream $TAG"
git -C "$tmpdir/src" apply "$PATCH"
git -C "$tmpdir/src" apply --reverse --check "$PATCH" \
  || die "patch does not reverse-apply cleanly after forward apply"
echo "ok: forward-applies to pristine $TAG (${#paths[@]} files)"

# 4) The patched pristine tree must match src's working tree byte-for-byte
#    (including mode/symlink and deletion state) for every path in the patch.
python3 - "$SRC_DIR" "$tmpdir/src" "$PATCH" <<'PY'
import os, stat, subprocess, sys
src, pristine, patch = sys.argv[1:4]
raw = subprocess.check_output(
    ["git", "-C", src, "apply", "--numstat", "-z", patch]
)
paths = []
for rec in raw.split(b"\0"):
    if rec:
        paths.append(rec.rsplit(b"\t", 1)[-1].decode())

def state(root, rel):
    path = os.path.join(root, rel)
    if not os.path.lexists(path):
        return None
    st = os.lstat(path)
    if stat.S_ISLNK(st.st_mode):
        return ("link", os.readlink(path))
    if stat.S_ISREG(st.st_mode):
        with open(path, "rb") as f:
            return ("file", st.st_mode & 0o777, f.read())
    return ("other", stat.S_IFMT(st.st_mode))

bad = []
for p in paths:
    a, b = state(src, p), state(pristine, p)
    if a != b:
        bad.append(p)
if bad:
    print("mismatched after apply:", *bad[:10], sep="\n  ", file=sys.stderr)
    sys.exit(1)
print(f"ok: {len(paths)} patched files match src working tree (bytes + modes)")
PY
