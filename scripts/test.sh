#!/usr/bin/env bash
# Practical test matrix for cua-driver-kwin-fixes.
#   scripts/test.sh [--syntax] [--fast] [--full]
# Default is --fast (deterministic Rust suites + syntax checks). --full adds
# clippy/format checks. GUI/container E2E stays opt-in via the upstream runners.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="${CUA_DRIVER_SRC_DIR:-$REPO_ROOT/src}"
RUST_DIR="$SRC_DIR/libs/cua-driver/rust"
HELPER_DIR="$SRC_DIR/libs/cua-driver/kwin-target-helper"
TIMEOUT="${TEST_TIMEOUT:-900}"
MODE="fast"
for arg in "$@"; do
  case "$arg" in
    --syntax) MODE="syntax" ;;
    --fast) MODE="fast" ;;
    --full) MODE="full" ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) echo "error: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

die() { echo "error: $*" >&2; exit 1; }
run() {
  echo "+ $*"
  timeout --foreground "$TIMEOUT" "$@"
}

syntax_checks() {
  local sh_files=("$REPO_ROOT"/scripts/*.sh)
  local repo_sh
  for repo_sh in "$REPO_ROOT"/systemd/cua-driver-serve "$REPO_ROOT"/systemd/cua-driver-env.sh "$REPO_ROOT"/systemd/cua-driver-mcp; do
    [[ -f "$repo_sh" ]] && sh_files+=("$repo_sh")
  done
  [[ -d "$HELPER_DIR" ]] && sh_files+=("$HELPER_DIR/build-local.sh" "$HELPER_DIR/install.sh" "$HELPER_DIR"/tests/*.sh)
  for f in "${sh_files[@]}"; do
    [[ -f "$f" ]] || continue
    bash -n "$f"
  done
  echo "bash -n: ${#sh_files[@]} scripts ok"
  python3 - "$REPO_ROOT/scripts" "$HELPER_DIR/tests" <<'PY'
import pathlib, sys
files = []
for arg in sys.argv[1:]:
    root = pathlib.Path(arg)
    if root.is_dir():
        files.extend(sorted(root.glob("*.py")))
if not files:
    raise SystemExit("no python scripts found")
for path in files:
    compile(path.read_bytes(), str(path), "exec")
print(f"python syntax: {len(files)} scripts ok")
PY
}

syntax_checks
[[ "$MODE" == "syntax" ]] && exit 0

[[ -d "$RUST_DIR" ]] || die "missing $RUST_DIR (run ./scripts/build-from-source.sh first)"
cd "$RUST_DIR"

# Deterministic unit/protocol/contract/guide suites (no display needed).
run cargo test --offline --locked -p cua-driver-contract --lib
run cargo test --offline --locked -p cua-driver-core --lib
run cargo test --offline --locked -p cua-driver-core --test contract_parity
run cargo test --offline --locked -p cua-driver-core --test get_guide_tool
run cargo test --offline --locked -p cua-driver --bin cua-driver
run cargo test --offline --locked -p cua-driver --test get_guide_mcp_test
run cargo test --offline --locked -p cua-driver --test schema_consistency_test \
  portable_desktop_contracts_are_accepted_by_active_backend
run cargo test --offline --locked -p platform-linux \
  --features portal-input,portal-capture --lib
run cargo test --offline --locked -p platform-linux \
  --features portal-input,portal-capture --test kwin_helper_contract
run cargo run --offline --locked -p cua-driver-contract --bin cua-contract-gen -- all --check

if [[ "$MODE" == "full" ]]; then
  run cargo fmt --all -- --check
  run cargo clippy --locked --workspace --all-targets -- -D warnings
fi

echo "tests passed (mode=$MODE)"
echo "note: platform-linux::overlay::tests::unreported_arrival_releases_the_waiter_after_the_cap"
echo "      is timing-flaky under Wayland env; rerun with WAYLAND_DISPLAY unset and an X11 DISPLAY."
