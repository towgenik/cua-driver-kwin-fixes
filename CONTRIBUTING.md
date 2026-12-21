# Contributing

Thanks for helping improve Cua Driver on KDE Plasma / KWin Wayland. This
repository is a patch-based fork of [trycua/cua](https://github.com/trycua/cua):
it carries the upstream Rust driver, Linux/KWin fixes, a KWin helper effect, and
docs in a single patch over a pinned upstream tag.

## How this repository is organized

```text
cua-driver-fixes.patch   # THE source of truth for upstream changes (tracked)
scripts/                 # build, test, patch, release, and install tooling
systemd/                 # user unit + daemon wrappers installed on KDE
docs/                    # fork documentation and verification reports
INSTALL.md               # human installation / upgrade / troubleshooting guide
AGENT_INSTALL.md         # runbook a coding agent follows to install for a user
src/                     # local sparse checkout of upstream + applied patch (gitignored)
target/                  # local Rust build output (gitignored)
```

Upstream base:

- tag: `nightly-cua-driver-rs-v0.76.5-nightly.20261216.49717383645`
- commit: `65c84a97cd518173aab66e9f4b4189cd1a353f92`

`src/` is **not** a submodule and is intentionally ignored by the root repo
(`.gitignore`). It is a sparse clone of `trycua/cua` at the tag above with
`cua-driver-fixes.patch` applied and left uncommitted, so you can edit upstream
files, build, and test all in one tree. Never commit `src/` or `target/` to the
root repository; root commits carry the regenerated
`cua-driver-fixes.patch` instead.

> Warning: `git clean -fdx` at the repository root deletes all ignored local
> work: `src/` plus `/backup/`, `/notes/`, and `/target/`. Only tracked files
> (including `cua-driver-fixes.patch`) survive. `./scripts/build-from-source.sh`
> re-clones/applies `src/`, but `backup/` and `notes/` are not recoverable.

## Quick start

Prerequisites (Arch/CachyOS, Debian/Ubuntu, Fedora are automated by
`scripts/dev-setup.sh`): git, curl, a C/C++ toolchain, CMake, pkg-config,
Rust 1.97.1 via rustup (pinned by `src/libs/cua-driver/rust/rust-toolchain.toml`),
PipeWire/SPA, Wayland/X11/XKB/DBus/libei development headers, python3, and
clang/libclang. The optional KWin helper additionally needs Qt 6, KF 6
(CoreAddons/Config/WindowSystem/GlobalAccel), KWin development headers, libdrm,
libepoxy, EGL/GBM and Vulkan headers (installed by `make setup HELPER=1`).

```bash
git clone https://github.com/towgenik/cua-driver-kwin-fixes.git
cd cua-driver-kwin-fixes
make setup                    # or: make setup HELPER=1  (also KWin helper dev packages)
make build                    # sparse-clone upstream tag, apply patch, cargo build cua-driver + cua-cursor-theme
# edit files under src/libs/cua-driver/...
make test                     # deterministic Rust test matrix + script syntax checks
make patch                    # regenerate cua-driver-fixes.patch from src/
make verify-patch             # reverse-apply to src/ + forward-apply to pristine tag
```

Useful targets:

| Target | What it does |
| --- | --- |
| `make setup` | Install system build prerequisites + Rust 1.97.1 (`HELPER=1` adds KWin/Qt/KF6 dev packages) |
| `make build` | `scripts/build-from-source.sh` (clone/patch/build `cua-driver` with `--features portal-input,portal-capture` + `cua-cursor-theme` from `cursor-theme-cli`) |
| `make test` | `scripts/test.sh --fast` (Rust unit/contract/guide tests + shell/Python syntax incl. systemd wrappers) |
| `make test-full` | `--fast` + `cargo fmt --check` + `cargo clippy -D warnings` |
| `make patch` | Regenerate `cua-driver-fixes.patch` from the `src/` working tree |
| `make verify-patch` | Verify the patch forward/reverse applies and matches `src/` byte-for-byte |
| `make release-asset` | Clean and build the release tarball + `SHA256SUMS` under `target/release-asset` |
| `make helper` | Build/install the protocol-6 KWin helper into your user Qt plugin dir (no root; run relogin/env setup as its README notes) |
| `make helper-test` | Run the helper headless gate + driver suite in Podman/Docker (optional) |

`make setup` is idempotent. If a distro is not detected automatically, install
the equivalents listed in `scripts/dev-setup.sh` and rerun `make build`.

### Building manually

```bash
./scripts/build-from-source.sh
./target/release/cua-driver --version
./target/release/cua-driver manifest | python3 -m json.tool | grep -A4 features
```

The build **must** use `--features portal-input,portal-capture` (already passed
by `scripts/build-from-source.sh`). Do not use `--all-features`
(`review-trust-root` panics in release). Expect:

```json
"features": {
  "portal_capture": true,
  "portal_input": true,
  "wayland_native": true
}
```

Other environment knobs: `CUA_DRIVER_SRC_DIR`, `CUA_DRIVER_UPSTREAM_TAG`,
`CUA_DRIVER_PATCH_FILE`, `CARGO_TARGET_DIR`, `CARGO_BUILD_JOBS`.

## Editing upstream source (`src/`)

`src/` has its own git metadata at the pinned upstream commit. Edit files
directly under `src/libs/cua-driver/` (and `src/libs/cua/` if needed) and do not
commit inside `src/`; keep its `HEAD` at `65c84a97…` (the patch base). The root
repository sees none of these edits until you regenerate the patch.

```bash
# edit src/libs/cua-driver/...
make test
make patch          # writes root cua-driver-fixes.patch
make verify-patch   # checks reverse apply to src/ and forward apply to pristine tag
git status --short  # only root tracked files (patch, scripts, docs, ...) should show
```

The patch generator (`scripts/update-patch.sh`) uses a temporary git index and
temporary object directory, so it never mutates `src/`'s index or object store.
It preserves sparse-checkout state, includes new/deleted/mode/binary changes
with full index hashes, ignores `target/` and `__pycache__/`, and refuses paths
outside `libs/cua-driver` and `libs/cua`. Never hand-edit
`cua-driver-fixes.patch`.

`scripts/verify-patch.sh` clones the pinned upstream tag sparsely (or copies
`CUA_DRIVER_PRISTINE_DIR` for offline checks), forward-applies the patch, and
compares every patched file (bytes, executable mode, symlink target) against
`src/`. Both scripts accept `CUA_DRIVER_SRC_DIR`; `update-patch.sh` accepts
`CUA_DRIVER_PATCH_FILE`, `CUA_DRIVER_UPSTREAM_COMMIT`, and
`CUA_DRIVER_PATCH_PATHS`, while `verify-patch.sh` accepts
`CUA_DRIVER_PATCH_FILE`, `CUA_DRIVER_UPSTREAM_TAG`, `CUA_DRIVER_UPSTREAM_COMMIT`,
and `CUA_DRIVER_UPSTREAM_URL`. Relative patch paths are resolved from your
current directory (or pass absolute paths). `Makefile` passes its `SRC_DIR`,
`PATCH`, and `VERSION` variables through to these scripts.

## Testing

```bash
make test                 # deterministic Rust suites + syntax checks
make test-full            # adds cargo fmt --check and clippy
./scripts/test.sh --syntax   # fast shell/python syntax only
```

The fast matrix runs offline/locked: contract crate, core crate, contract
parity, `get_guide_tool`, driver binary tests, guide MCP test, schema
consistency, `platform-linux` with portal features, KWin helper contract, and
`cua-contract-gen -- all --check`.

Caveats:

- `cargo test` uses the pinned Rust 1.97.1 toolchain inside `src/`.
- `platform-linux` tests run under the current session environment. One
  pre-existing timing test,
  `overlay::tests::unreported_arrival_releases_the_waiter_after_the_cap`, can
  flake under a Wayland environment; rerun it with `WAYLAND_DISPLAY` unset and
  an X11 `DISPLAY` available (`env -u WAYLAND_DISPLAY DISPLAY=:0 …`).
- Helper build/install checks:
  - `CUA_KWIN_HELPER_NO_SWITCH=1 make helper` builds and installs the plugin
    into the Qt6-derived user plugin dir (`${HOME}/.local${sys_qt_plugins#/usr}/kwin/effects/plugins` or `CUA_KWIN_HELPER_DIR`). It does not
    write `environment.d`/`QT_PLUGIN_PATH`; KWin must already scan that user
    plugin dir (for example via `QT_PLUGIN_PATH`) or you must add it and
    re-login. For a managed user-local install (writes the env file and prints
    the re-login pending status), use `scripts/install.sh --user-helper`.
  - `make helper-test` runs `kwin-target-helper/tests/run.sh` in a headless KWin
    container with both the gate and driver suites (needs podman or docker and,
    for pixel capture tests, `/dev/dri`).
  - The plugin is ABI-specific to the installed KWin/Qt/KF6. Rebuild it after
    KWin/Qt upgrades; KWin's `QPluginLoader` keeps an already-loaded plugin
    mapped until the session restarts (log out/in).
- GUI/end-to-end tests live in `cua-driver-e2e` and are intentionally not part
  of the default fast suite.

## Where to make changes

| Area | Location |
| --- | --- |
| Driver runtime, tools, contracts, guide | `src/libs/cua-driver/rust/...` (upstream files, edit in `src/` then regenerate patch) |
| Platform Linux/Wayland/KWin integration | `src/libs/cua-driver/rust/crates/platform-linux/` |
| KWin target helper (protocol 6 C++ effect) | `src/libs/cua-driver/kwin-target-helper/` |
| Skill pack bundled with the driver | `src/libs/cua-driver/rust/Skills/cua-driver/` |
| Installation/upgrade/contribution scripts + docs | root `scripts/`, `systemd/`, `*.md`, `docs/` |
| Runtime decision layer docs | `docs/runtime-decision-layer.md` (mirrors `Skills/cua-driver/DECISION.md`) |

After editing a skill doc under `src/`, sync it to the installed skill pack if
you are testing locally (note: the live installed copy may contain extra legacy
docs; avoid blind `--delete`):

```bash
rsync -a src/libs/cua-driver/rust/Skills/cua-driver/ "$HOME/.cua-driver/skills/cua-driver/"
```

Adding or changing a public tool/contract/guide requires updating the contract
definitions/tests and the skill docs (`get_guide` topics). Keep behavior and
documentation in the same change.

## Submitting a pull request

1. Branch from `main`.
2. Make changes in `src/` (if upstream code) and/or root files (scripts/docs).
3. Run `make test` (and `make test-full` when practical), `make patch`, and
   `make verify-patch`.
4. Live-test user-visible KDE/KWin behavior on a Plasma 6 Wayland session when
   relevant (note your KWin/Plasma/Qt versions and helper protocol).
5. Commit only root-tracked files (including `cua-driver-fixes.patch`), not
   `src/` or `target/`.
6. Open the PR against **`towgenik/cua-driver-kwin-fixes:main`** (not
   `trycua/cua`). To contribute an upstream fix to Trycua, rebase the relevant
   change onto upstream `main` and follow upstream's `CONTRIBUTING.md`
   (Conventional Commits, CLA, etc.).

Use concise imperative commit/PR titles (for example `Add background hover
capture for KWin windows`). In the PR description include: the problem, the
behavior change, affected files, tests/commands run with results, live
environment details, and any limitations or follow-ups.

Don't include secrets in commits, issues, or logs: no KWallet entries, API
keys, portal restore tokens (`~/.config/cua-driver/*.token`), or OpenCode Go
keys.

## Reporting issues

Include:

- `cua-driver --version` and upstream base tag/commit.
- Distro/version, Plasma version, KWin version (`kwin_wayland --version`), Qt
  version, and whether the session is Wayland or X11.
- `cua-driver doctor`, `cua-driver kwin-capture status`, and
  `systemctl --user status app-ai.cua.driver.service --no-pager`.
- Exact command/tool JSON and the structured error/output.
- For KWin helper issues: whether you ran `make helper` / `cua-driver
  kwin-capture on`, the helper status line, and whether KWin was upgraded since
  the helper was built.
- For runtime decision/tracker issues: `cua-driver call track '{"action":"ping"}'`
  output and whether `decide` is in use (never include API keys).

Issues caused by the fork's KWin/Wayland patches belong here; bugs in upstream
Cua Driver behavior may also apply to `trycua/cua`.

## Versioning and releases (maintainers)

Version lives in:

1. `src/libs/cua-driver/rust/VERSION`
2. `src/libs/cua-driver/rust/Cargo.toml` (`[workspace.package] version`)
3. `src/libs/cua-driver/rust/Cargo.lock` (workspace packages; refresh with
   `cargo update --workspace --offline`)
4. `scripts/stage_release.sh` derives the version/release directory from the
   built binary and refuses downgrades; no hard-coded version edit is needed
   there.
5. README/AGENTS historical version notes when applicable.

Release checklist:

```bash
# 1. Bump version + rebuild + test
make patch
make verify-patch
make test
make build
./target/release/cua-driver --version
./target/release/cua-driver manifest | python3 -m json.tool

# 2. Commit and push main FIRST (cua-driver update --apply fetches
#    scripts/install.sh from main, not from the release tag)
git push origin main
git ls-remote origin refs/heads/main

# 3. Build the release asset (binary + cursor theme + GNOME helper +
#    kwin-target-helper sources + patched skills + tracker models + SHA256SUMS)
make release-asset
tar -tzf target/release-asset/cua-driver-rs-<version>-linux-x86_64-binary.tar.gz
(cd target/release-asset && sha256sum -c SHA256SUMS)

# 4. Publish the release (nightly example; for stable omit --prerelease)
VERSION="$(cat src/libs/cua-driver/rust/VERSION)"
TAG="nightly-cua-driver-rs-v${VERSION}"     # stable would be cua-driver-rs-v<X.Y.Z>
GH_RELEASE_ARGS=(--repo towgenik/cua-driver-kwin-fixes --title "cua-driver ${VERSION} (KWin fixes)")
case "$VERSION" in
  *-nightly.*) GH_RELEASE_ARGS+=(--prerelease) ;;
esac
gh release create "$TAG" target/release-asset/* "${GH_RELEASE_ARGS[@]}"
```

Rules:

- Nightly tags/assets use `nightly-cua-driver-rs-v<version>` and the version
  must include `-nightly.YYYYMMDD.N` (published as prereleases); a stable
  release requires a plain `X.Y.Z` build/version and tag
  `cua-driver-rs-v<X.Y.Z>` without `--prerelease`.
- The release version must be greater than currently published versions for
  `cua-driver check-update` / `update --apply` to offer it.
- Never overwrite/reuse a published tag or asset with different bytes; bump the
  version instead.
- `make release-asset` cleans `target/release-asset`, runs
  `scripts/make-release-asset.sh`, validates the binary version/features, and
  packages the helper source, patched skills, official NanoTrackV2 models +
  LICENSE/NOTICE, systemd files, `release.json`, and `SHA256SUMS` (tar/gzip
  output is mtime-normalized/reproducible). After publishing, verify with
  `gh release view "$TAG" --repo towgenik/cua-driver-kwin-fixes --json assets`
  and by installing from the release one-liner on a test KDE session.
- `scripts/stage_release.sh` is for local dev staging only: it requires an
  existing `~/.cua-driver/packages/current` install for `cua-cursor-theme`,
  refuses accidental downgrades (override `CUA_DRIVER_ALLOW_DOWNGRADE=1`), and
  stages atomically. Use `scripts/install.sh` for a first-time install.

## License

MIT. By contributing you agree your changes are licensed under the repository's
`LICENSE.md` and the upstream MIT license.
