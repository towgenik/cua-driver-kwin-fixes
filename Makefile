# Convenience entry points for cua-driver-kwin-fixes.
REPO_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
SRC_DIR ?= $(REPO_ROOT)/src
PATCH ?= $(REPO_ROOT)/cua-driver-fixes.patch
VERSION ?= $(shell cat $(SRC_DIR)/libs/cua-driver/rust/VERSION 2>/dev/null)
RELEASE_DIR ?= $(REPO_ROOT)/target/release-asset
CANDIDATE_BINS := $(REPO_ROOT)/target/release/cua-driver $(SRC_DIR)/libs/cua-driver/rust/target/release/cua-driver
BIN ?= $(shell for b in $(CANDIDATE_BINS); do \
	if [ -x "$$b" ] && [ "$$(DO_NOT_TRACK=1 CUA_DRIVER_RS_TELEMETRY_ENABLED=false "$$b" --version 2>/dev/null | awk '{print $$2}')" = "$(VERSION)" ]; then \
		echo "$$b"; break; \
	fi; \
done)
ifeq ($(strip $(BIN)),)
BIN := $(REPO_ROOT)/target/release/cua-driver
endif

.PHONY: help setup build test test-full patch verify-patch release-asset helper helper-test

help:
	@printf '%s\n' \
	  'make setup         Install system/Rust build prerequisites (HELPER=1 adds KWin/Qt/KF6 dev packages)' \
	  'make build         Clone/patch src/ if needed and build cua-driver + cua-cursor-theme' \
	  'make test          Run deterministic Rust test matrix + syntax checks' \
	  'make test-full     Also run cargo fmt --check and clippy' \
	  'make patch         Regenerate cua-driver-fixes.patch from src/' \
	  'make verify-patch  Check reverse apply to src + forward apply to pristine tag' \
	  'make release-asset Build release tarball + SHA256SUMS under target/release-asset' \
	  'make helper        Build/install optional KWin helper (no-root, p6)' \
	  'make helper-test   Run helper headless suite in podman/docker (optional)'

setup:
	./scripts/dev-setup.sh $(if $(HELPER),--with-helper,)

build:
	CUA_DRIVER_SRC_DIR="$(SRC_DIR)" CUA_DRIVER_PATCH_FILE="$(PATCH)" ./scripts/build-from-source.sh

test:
	CUA_DRIVER_SRC_DIR="$(SRC_DIR)" ./scripts/test.sh --fast

test-full:
	CUA_DRIVER_SRC_DIR="$(SRC_DIR)" ./scripts/test.sh --full

patch:
	CUA_DRIVER_SRC_DIR="$(SRC_DIR)" CUA_DRIVER_PATCH_FILE="$(PATCH)" ./scripts/update-patch.sh

verify-patch:
	CUA_DRIVER_SRC_DIR="$(SRC_DIR)" CUA_DRIVER_PATCH_FILE="$(PATCH)" ./scripts/verify-patch.sh

release-asset:
	@test -n "$(VERSION)" || { echo 'error: src/ missing; run make setup && make build first' >&2; exit 1; }
	@test -x "$(BIN)" || { echo 'error: missing matching binary $(BIN); run make build first' >&2; exit 1; }
	rm -rf -- "$(RELEASE_DIR)"
	CUA_DRIVER_SRC_ROOT="$(SRC_DIR)" ./scripts/make-release-asset.sh "$(BIN)" "$(VERSION)" "$(RELEASE_DIR)"

helper:
	@test -x "$(SRC_DIR)/libs/cua-driver/kwin-target-helper/build-local.sh" || { echo 'error: src/ missing; run make build first' >&2; exit 1; }
	"$(SRC_DIR)/libs/cua-driver/kwin-target-helper/build-local.sh"

helper-test:
	@test -x "$(SRC_DIR)/libs/cua-driver/kwin-target-helper/tests/run.sh" || { echo 'error: src/ missing; run make build first' >&2; exit 1; }
	"$(SRC_DIR)/libs/cua-driver/kwin-target-helper/tests/run.sh" "$(BIN)"
