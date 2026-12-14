# Fancypants Build System
# =======================
# Containerized builds for both firmware (nRF Connect SDK) and middleware (Rust).
# No local toolchains required — just docker/podman and make.
#
# Usage:
#   make firmware        Build nRF52 firmware (outputs build/firmware/zephyr.uf2)
#   make middleware       Build Rust middleware (outputs build/middleware/fancypants)
#   make app             Build Tauri v2 GUI desktop application (outputs build/app/fancypants-app)
#   make apk             Build signed Android arm64 APK (outputs build/app/fancypants-android-arm64.apk)
#   make run-app         Build (if needed) and launch the GUI application
#   make run-cli         Build (if needed) and launch the CLI middleware
#   make all             Build both firmware and middleware
#   make lint            Lint both components (inside containers)
#   make coverage        Run coverage report (HTML output in build/coverage/)
#   make test            Run middleware tests (inside container)
#   make format-middleware Auto-format middleware Rust sources (run once to establish baseline)
#   make format-firmware Auto-format firmware C/H sources (run once to establish baseline)
#   make clean           Remove build artifacts
#   make shell-fw        Drop into firmware build container shell
#   make shell-mw        Drop into middleware build container shell
#   make flash            Print flashing instructions
#
# Configuration:
#   BOARD       nRF board target (default: adafruit_feather_nrf52840)
#   NCS_TAG     nRF Connect SDK version tag (default: v2.9-branch)
#   CONTAINER   Container runtime: docker or podman (default: auto-detect)
#   VERSION     Application version string (default: from git describe)
#   RUST_VERSION / TAURI_CLI_VERSION / ANDROID_NDK_VERSION
#               Pinned Android build toolchain versions

# ── Configuration ──────────────────────────────────────────────────────
BOARD               ?= adafruit_feather_nrf52840
NCS_TAG             ?= v2.9-branch
RUST_VERSION        ?= 1.100.1
TAURI_CLI_VERSION   ?= 2.12.4
ANDROID_NDK_VERSION ?= 28.2.13676358
NCS_IMAGE           := nordicplayground/nrfconnect-sdk:$(NCS_TAG)
RUST_IMAGE          := rust:$(RUST_VERSION)-bookworm
CLANG_IMAGE         := ubuntu:24.04

PROJECT_DIR    := $(shell pwd)
BUILD_DIR      := $(PROJECT_DIR)/build
FW_BUILD_DIR   := $(BUILD_DIR)/firmware
MW_BUILD_DIR   := $(BUILD_DIR)/middleware
APP_BUILD_DIR  := $(BUILD_DIR)/app

# Auto-detect container runtime
CONTAINER ?= $(shell command -v podman >/dev/null 2>&1 && echo podman || echo docker)

# Application version: strip leading v from tag, or use branch+sha, or "dev"
VERSION ?= $(shell git describe --tags --always --dirty 2>/dev/null | sed 's/^v//' || echo dev)

# UID/GID forwarding so build artifacts aren't owned by root
USER_ARGS := -u $(shell id -u):$(shell id -g)

# ── Targets ────────────────────────────────────────────────────────────
.PHONY: all firmware middleware app apk apk-container run-app run-cli lint lint-middleware lint-app lint-firmware test test-middleware coverage format-middleware format-firmware clean shell-fw shell-mw flash help

all: firmware middleware

# ── Firmware ───────────────────────────────────────────────────────────
firmware: $(FW_BUILD_DIR)/zephyr.uf2

$(FW_BUILD_DIR)/zephyr.uf2: firmware/src/*.c firmware/src/*.h firmware/prj.conf firmware/Kconfig firmware/CMakeLists.txt firmware/boards/*.overlay
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Building fancypants-nrf52 firmware"
	@echo "  Board:   $(BOARD)"
	@echo "  NCS:     $(NCS_TAG)"
	@echo "  Image:   $(NCS_IMAGE)"
	@echo "  Version: $(VERSION)"
	@echo "══════════════════════════════════════════════════════════════"
	@mkdir -p $(FW_BUILD_DIR)
	$(CONTAINER) run --rm \
		-v $(PROJECT_DIR)/firmware:/workdir/project/firmware:ro \
		-v $(FW_BUILD_DIR):/workdir/project/build \
		-w /workdir/project/firmware \
		$(NCS_IMAGE) \
		west build -p always --no-sysbuild -b $(BOARD) --build-dir /workdir/project/build -- -DCONFIG_APP_VERSION_STRING=\"$(VERSION)\" -DDTC_OVERLAY_FILE=boards/adafruit_feather_nrf52840.overlay
	@$(CONTAINER) run --rm \
		-e HOST_UID=$(shell id -u) \
		-e HOST_GID=$(shell id -g) \
		-v $(FW_BUILD_DIR):/build \
		$(CLANG_IMAGE) \
		sh -c '\
			UF2=$$(find /build -name "zephyr.uf2" | head -1) && \
			[ -n "$$UF2" ] || { echo "ERROR: zephyr.uf2 not found after build"; exit 1; } && \
			cp "$$UF2" /build/zephyr.uf2 && \
			if [ "$$(stat -c %u /build)" != "0" ]; then \
				chown -R $$HOST_UID:$$HOST_GID /build; \
			fi \
		'
	@echo "✓ Firmware built: $(FW_BUILD_DIR)/zephyr.uf2"

# ── Middleware ─────────────────────────────────────────────────────────
middleware: $(MW_BUILD_DIR)/fancypants

$(MW_BUILD_DIR)/fancypants: middleware/src/*.rs middleware/Cargo.toml middleware/build.rs
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Building fancypants middleware"
	@echo "  Image:   $(RUST_IMAGE)"
	@echo "  Version: $(VERSION)"
	@echo "══════════════════════════════════════════════════════════════"
	@mkdir -p $(MW_BUILD_DIR) $(BUILD_DIR)/cargo-cache $(BUILD_DIR)/cargo-target
	$(CONTAINER) run --rm \
		-e HOST_UID=$(shell id -u) \
		-e HOST_GID=$(shell id -g) \
		-e FANCYPANTS_VERSION=$(VERSION) \
		-e CARGO_TARGET_DIR=/workdir/cargo-target \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware:ro \
		-v $(MW_BUILD_DIR):/workdir/output \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-v $(BUILD_DIR)/cargo-target:/workdir/cargo-target \
		-w /workdir \
		$(RUST_IMAGE) \
		sh -c '\
			cp -r middleware /tmp/build && \
			cd /tmp/build && \
			apt-get update -qq && \
			apt-get install -y -qq libdbus-1-dev pkg-config libudev-dev >/dev/null 2>&1 && \
			FANCYPANTS_VERSION=$$FANCYPANTS_VERSION cargo build --release 2>&1 && \
			cp $$CARGO_TARGET_DIR/release/fancypants /workdir/output/fancypants && \
			if [ "$$(stat -c %u /workdir/output)" != "0" ]; then \
				chown $$HOST_UID:$$HOST_GID /workdir/output/fancypants; \
			fi \
		'
	@echo ""
	@echo "✓ Middleware built: $(MW_BUILD_DIR)/fancypants"

# ── Desktop / Mobile GUI App (Tauri v2) ────────────────────────────────
app: $(APP_BUILD_DIR)/fancypants-app

$(APP_BUILD_DIR)/fancypants-app: app/src-tauri/src/*.rs app/src-tauri/Cargo.toml app/src-tauri/tauri.conf.json app/ui/* middleware/src/*.rs middleware/Cargo.toml
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Building fancypants-app (Tauri v2 GUI)"
	@echo "  Image:   $(RUST_IMAGE)"
	@echo "  Version: $(VERSION)"
	@echo "══════════════════════════════════════════════════════════════"
	@mkdir -p $(APP_BUILD_DIR) $(BUILD_DIR)/cargo-cache $(BUILD_DIR)/cargo-target
	$(CONTAINER) run --rm \
		-e HOST_UID=$(shell id -u) \
		-e HOST_GID=$(shell id -g) \
		-e FANCYPANTS_VERSION=$(VERSION) \
		-e CARGO_TARGET_DIR=/workdir/cargo-target \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware:ro \
		-v $(PROJECT_DIR)/app:/workdir/app:ro \
		-v $(APP_BUILD_DIR):/workdir/output \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-v $(BUILD_DIR)/cargo-target:/workdir/cargo-target \
		-w /workdir \
		$(RUST_IMAGE) \
		sh -c '\
			cp -r middleware /tmp/middleware && \
			cp -r app /tmp/app && \
			cd /tmp/app/src-tauri && \
			apt-get update -qq && \
			apt-get install -y -qq libdbus-1-dev pkg-config libudev-dev libwebkit2gtk-4.1-dev libgtk-3-dev libayatana-appindicator3-dev librsvg2-dev >/dev/null 2>&1 && \
			FANCYPANTS_VERSION=$$FANCYPANTS_VERSION cargo build --release 2>&1 && \
			cp $$CARGO_TARGET_DIR/release/fancypants-app /workdir/output/fancypants-app && \
			if [ "$$(stat -c %u /workdir/output)" != "0" ]; then \
				chown $$HOST_UID:$$HOST_GID /workdir/output/fancypants-app; \
			fi \
		'
	@echo ""
	@echo "✓ GUI App built: $(APP_BUILD_DIR)/fancypants-app"

# ── Android APK (Tauri v2 arm64) ───────────────────────────────────────
apk:
	@if [ -d /nix/store ] && command -v nix >/dev/null 2>&1; then \
		PROJECT_DIR=$(PROJECT_DIR) VERSION=$(VERSION) nix run $(PROJECT_DIR)#apk; \
	else \
		$(MAKE) apk-container; \
	fi

apk-container: $(APP_BUILD_DIR)/fancypants-android-arm64.apk

$(APP_BUILD_DIR)/fancypants-android-arm64.apk: app/src-tauri/src/*.rs app/src-tauri/Cargo.toml app/src-tauri/tauri.conf.json app/src-tauri/mobile/setup-android.sh app/src-tauri/mobile/android/* app/src-tauri/icons/android/*/* app/ui/* middleware/src/*.rs middleware/Cargo.toml
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Building fancypants Android APK (arm64)"
	@echo "  Image:   $(RUST_IMAGE)"
	@echo "  Version: $(VERSION)"
	@echo "══════════════════════════════════════════════════════════════"
	@mkdir -p $(APP_BUILD_DIR) $(BUILD_DIR)/cargo-cache $(BUILD_DIR)/cargo-target $(BUILD_DIR)/android-sdk $(BUILD_DIR)/gradle-cache
	$(CONTAINER) run --rm \
		-e HOST_UID=$(shell id -u) \
		-e HOST_GID=$(shell id -g) \
		-e FANCYPANTS_VERSION=$(VERSION) \
		-e SOURCE_DATE_EPOCH=$(shell git log -1 --format=%ct) \
		-e CARGO_TARGET_DIR=/workdir/cargo-target \
		-e ANDROID_HOME=/workdir/android-sdk \
		-e GRADLE_USER_HOME=/workdir/gradle-cache \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware:ro \
		-v $(PROJECT_DIR)/app:/workdir/app:ro \
		-v $(APP_BUILD_DIR):/workdir/output \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-v $(BUILD_DIR)/cargo-target:/workdir/cargo-target \
		-v $(BUILD_DIR)/android-sdk:/workdir/android-sdk \
		-v $(BUILD_DIR)/gradle-cache:/workdir/gradle-cache \
		-w /workdir \
		$(RUST_IMAGE) \
		sh -c '\
			set -eu && \
			export DEBIAN_FRONTEND=noninteractive && \
			apt-get update -qq && \
			apt-get install -y -qq default-jdk-headless unzip curl python3 >/dev/null 2>&1 && \
			export JAVA_HOME=$$(dirname $$(dirname $$(readlink -f $$(command -v javac)))) && \
			if [ ! -x "$$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ]; then \
				mkdir -p "$$ANDROID_HOME/cmdline-tools" && \
				curl -fsSL https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip -o /tmp/cmdline-tools.zip && \
				unzip -q /tmp/cmdline-tools.zip -d /tmp/cmdline-tools && \
				rm -rf "$$ANDROID_HOME/cmdline-tools/latest" && \
				mv /tmp/cmdline-tools/cmdline-tools "$$ANDROID_HOME/cmdline-tools/latest" && \
				rm -rf /tmp/cmdline-tools /tmp/cmdline-tools.zip; \
			fi && \
			if [ ! -d "$$ANDROID_HOME/ndk/$(ANDROID_NDK_VERSION)" ] || [ ! -d "$$ANDROID_HOME/build-tools/36.0.0" ] || [ ! -d "$$ANDROID_HOME/platforms/android-36" ]; then \
				yes | "$$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" --licenses >/dev/null 2>&1 || true && \
				"$$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" --install "platform-tools" "platforms;android-36" "platforms;android-37.0" "build-tools;36.0.0" "ndk;$(ANDROID_NDK_VERSION)"; \
			fi && \
			export NDK_HOME="$$ANDROID_HOME/ndk/$(ANDROID_NDK_VERSION)" && \
			export PATH="$$ANDROID_HOME/platform-tools:$$PATH" && \
			rustup target add aarch64-linux-android && \
			if [ -x /workdir/cargo-target/release/cargo-tauri ]; then \
				cp /workdir/cargo-target/release/cargo-tauri /usr/local/cargo/bin/cargo-tauri; \
			fi && \
			if ! command -v cargo-tauri >/dev/null 2>&1 || ! cargo tauri --version | grep -q " $(TAURI_CLI_VERSION)$$"; then \
				cargo install tauri-cli --version "=$(TAURI_CLI_VERSION)" --locked --force; \
			fi && \
			cp -r middleware /tmp/repo-copy-mw && \
			cp -r app /tmp/repo-copy-app && \
			mkdir -p /tmp/repo-copy && \
			mv /tmp/repo-copy-mw /tmp/repo-copy/middleware && \
			mv /tmp/repo-copy-app /tmp/repo-copy/app && \
			cd /tmp/repo-copy/app/src-tauri && \
			FANCYPANTS_VERSION=$$FANCYPANTS_VERSION RUSTUP_TOOLCHAIN=$(RUST_VERSION) ./mobile/build-apk.sh && \
			APK="gen/android/app/build/outputs/apk/universal/release/app-universal-release-unsigned.apk" && \
			test -f "$$APK" && \
			"$$ANDROID_HOME/build-tools/36.0.0/zipalign" -c -P 16 4 "$$APK" && \
			keytool -genkeypair -v -keystore /tmp/sideload.keystore -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Fancypants,O=Android,C=US" && \
			"$$ANDROID_HOME/build-tools/36.0.0/apksigner" sign --alignment-preserved --v1-signing-enabled false --ks /tmp/sideload.keystore --ks-pass pass:android --key-pass pass:android --out /workdir/output/fancypants-android-arm64.apk "$$APK" && \
			cp /workdir/output/fancypants-android-arm64.apk "/workdir/output/fancypants-$$FANCYPANTS_VERSION-android-arm64.apk" && \
			if [ "$$(stat -c %u /workdir/output)" != "0" ]; then \
				chown -R $$HOST_UID:$$HOST_GID /workdir/output /workdir/android-sdk /workdir/gradle-cache; \
			fi \
		'
	@echo ""
	@echo "✓ Android APK built: $(APP_BUILD_DIR)/fancypants-android-arm64.apk"

# ── Lint ───────────────────────────────────────────────────────────────
lint: lint-middleware lint-app lint-firmware

lint-middleware:
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Linting middleware (fmt + clippy)"
	@echo "══════════════════════════════════════════════════════════════"
	@mkdir -p $(BUILD_DIR)/cargo-cache $(BUILD_DIR)/cargo-target
	$(CONTAINER) run --rm \
		-e CARGO_TARGET_DIR=/workdir/cargo-target \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware:ro \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-v $(BUILD_DIR)/cargo-target:/workdir/cargo-target \
		-w /workdir \
		$(RUST_IMAGE) \
		sh -c '\
			cp -r middleware /tmp/build && \
			cd /tmp/build && \
			apt-get update -qq && \
			apt-get install -y -qq libdbus-1-dev pkg-config libudev-dev >/dev/null 2>&1 && \
			rustup component add rustfmt clippy 2>/dev/null && \
			cargo fmt --check && \
			cargo clippy -- -D warnings \
		'

lint-app:
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Linting app (fmt + clippy)"
	@echo "══════════════════════════════════════════════════════════════"
	@mkdir -p $(BUILD_DIR)/cargo-cache $(BUILD_DIR)/cargo-target
	$(CONTAINER) run --rm \
		-e CARGO_TARGET_DIR=/workdir/cargo-target \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware:ro \
		-v $(PROJECT_DIR)/app:/workdir/app:ro \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-v $(BUILD_DIR)/cargo-target:/workdir/cargo-target \
		-w /workdir \
		$(RUST_IMAGE) \
		sh -c '\
			cp -r middleware /tmp/middleware && \
			cp -r app /tmp/app && \
			cd /tmp/app/src-tauri && \
			apt-get update -qq && \
			apt-get install -y -qq libdbus-1-dev pkg-config libudev-dev libwebkit2gtk-4.1-dev libgtk-3-dev libayatana-appindicator3-dev librsvg2-dev >/dev/null 2>&1 && \
			rustup component add rustfmt clippy 2>/dev/null && \
			cargo fmt --check && \
			cargo clippy -- -D warnings \
		'

lint-firmware:
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Linting firmware (clang-format)"
	@echo "══════════════════════════════════════════════════════════════"
	$(CONTAINER) run --rm \
		-v $(PROJECT_DIR):/workdir:ro \
		-w /workdir \
		$(CLANG_IMAGE) \
		sh -c '\
			apt-get update -qq && \
			apt-get install -y -qq clang-format >/dev/null 2>&1 && \
			find firmware/src -name "*.c" -o -name "*.h" | xargs clang-format --dry-run --Werror \
		'

# ── Test ───────────────────────────────────────────────────────────────
test: test-middleware

test-middleware:
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Testing middleware"
	@echo "══════════════════════════════════════════════════════════════"
	@mkdir -p $(BUILD_DIR)/cargo-cache $(BUILD_DIR)/cargo-target
	$(CONTAINER) run --rm \
		-e CARGO_TARGET_DIR=/workdir/cargo-target \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware:ro \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-v $(BUILD_DIR)/cargo-target:/workdir/cargo-target \
		-w /workdir \
		$(RUST_IMAGE) \
		sh -c '\
			cp -r middleware /tmp/build && \
			cd /tmp/build && \
			apt-get update -qq && \
			apt-get install -y -qq libdbus-1-dev pkg-config libudev-dev >/dev/null 2>&1 && \
			cargo test \
		'

# ── Coverage ───────────────────────────────────────────────────────────
coverage:
	@echo "══════════════════════════════════════════════════════════════"
	@echo "  Middleware coverage (llvm-cov)"
	@echo "══════════════════════════════════════════════════════════════"
	@mkdir -p $(BUILD_DIR)/coverage $(BUILD_DIR)/cargo-cache $(BUILD_DIR)/cargo-target
	$(CONTAINER) run --rm \
		-e HOST_UID=$(shell id -u) \
		-e HOST_GID=$(shell id -g) \
		-e CARGO_TARGET_DIR=/workdir/cargo-target \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware:ro \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-v $(BUILD_DIR)/cargo-target:/workdir/cargo-target \
		-v $(BUILD_DIR)/coverage:/workdir/coverage-out \
		-w /workdir \
		$(RUST_IMAGE) \
		sh -c '\
			cp -r middleware /tmp/build && \
			cd /tmp/build && \
			apt-get update -qq && \
			apt-get install -y -qq libdbus-1-dev pkg-config libudev-dev >/dev/null 2>&1 && \
			rustup component add llvm-tools 2>/dev/null && \
			cargo install cargo-llvm-cov --quiet 2>&1 | tail -1 && \
			cargo llvm-cov \
				--html --output-dir /workdir/coverage-out \
				--fail-under-lines 80 \
				2>&1 && \
			if [ "$$(stat -c %u /workdir/coverage-out)" != "0" ]; then \
				chown -R $$HOST_UID:$$HOST_GID /workdir/coverage-out; \
			fi \
		'
	@echo ""
	@echo "✓ Coverage report: $(BUILD_DIR)/coverage/html/index.html"

# ── Format (establish baseline) ────────────────────────────────────────
format-middleware:
	@echo "Auto-formatting middleware and app Rust sources with cargo fmt..."
	$(CONTAINER) run --rm \
		$(USER_ARGS) \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware \
		-v $(PROJECT_DIR)/app:/workdir/app \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-w /workdir \
		$(RUST_IMAGE) \
		sh -c 'rustup component add rustfmt 2>/dev/null && (cd middleware && cargo fmt) && (cd app/src-tauri && cargo fmt)'
	@echo "✓ Middleware and app sources formatted"

format-firmware:
	@echo "Auto-formatting firmware C/H sources with clang-format..."
	$(CONTAINER) run --rm \
		-v $(PROJECT_DIR):/workdir \
		-w /workdir \
		$(CLANG_IMAGE) \
		sh -c '\
			apt-get update -qq && \
			apt-get install -y -qq clang-format >/dev/null 2>&1 && \
			find firmware/src -name "*.c" -o -name "*.h" | xargs clang-format -i \
		'
	@echo "✓ Firmware sources formatted"

# ── Interactive Shells ─────────────────────────────────────────────────
shell-fw:
	@echo "Entering firmware build container (NCS $(NCS_TAG))..."
	$(CONTAINER) run --rm -it \
		-v $(PROJECT_DIR)/firmware:/workdir/project/firmware \
		-v $(FW_BUILD_DIR):/workdir/project/build \
		-w /workdir/project/firmware \
		$(NCS_IMAGE) \
		/bin/bash

shell-mw:
	@echo "Entering middleware build container..."
	$(CONTAINER) run --rm -it \
		$(USER_ARGS) \
		-v $(PROJECT_DIR)/middleware:/workdir/middleware \
		-v $(MW_BUILD_DIR):/workdir/output \
		-v $(BUILD_DIR)/cargo-cache:/usr/local/cargo/registry \
		-w /workdir/middleware \
		$(RUST_IMAGE) \
		/bin/bash

# ── Run (GUI App / CLI) ────────────────────────────────────────────────
run-app:
	@if [ -d /nix/store ] && command -v nix >/dev/null 2>&1; then \
		nix run $(PROJECT_DIR)#app; \
	else \
		$(MAKE) $(APP_BUILD_DIR)/fancypants-app && \
		WEBKIT_DISABLE_DMABUF_RENDERER=1 $(APP_BUILD_DIR)/fancypants-app; \
	fi

run-cli:
	@if [ -d /nix/store ] && command -v nix >/dev/null 2>&1; then \
		nix run $(PROJECT_DIR)#cli; \
	else \
		$(MAKE) $(MW_BUILD_DIR)/fancypants && \
		$(MW_BUILD_DIR)/fancypants; \
	fi

# ── Flash Instructions ─────────────────────────────────────────────────
flash:
	@echo ""
	@echo "Flashing fancypants-nrf52 firmware via UF2:"
	@echo "  1. Connect Feather nRF52840 to USB"
	@echo "  2. Double-tap the reset button"
	@echo "  3. Wait for FTHR840BOOT drive to appear"
	@echo "  4. Run:"
	@echo ""
	@echo '     cp $(FW_BUILD_DIR)/zephyr.uf2 /run/media/$$USER/FTHR840BOOT/'
	@echo ""
	@echo "  The board will auto-reboot. Verify with:"
	@echo "     picocom /dev/ttyACM0"
	@echo ""

# ── Clean ──────────────────────────────────────────────────────────────
clean:
	rm -rf $(BUILD_DIR)

# ── Help ───────────────────────────────────────────────────────────────
help:
	@echo "Fancypants Build System"
	@echo ""
	@echo "Targets:"
	@echo "  make firmware        Build nRF52 firmware (UF2)"
	@echo "  make middleware       Build Rust CLI middleware binary"
	@echo "  make app             Build Tauri v2 GUI desktop application"
	@echo "  make apk             Build signed Android arm64 APK (uses nix run .#apk on NixOS, container elsewhere)"
	@echo "  make apk-container   Build signed Android arm64 APK inside container"
	@echo "  make run-app         Build and launch the GUI desktop application"
	@echo "  make run-cli         Build and launch the CLI middleware"
	@echo "  make all             Build firmware + middleware (default)"
	@echo "  make lint            Lint both components inside containers"
	@echo "  make lint-middleware  Run cargo fmt --check and clippy"
	@echo "  make lint-firmware    Run clang-format --dry-run on firmware sources"
	@echo "  make test            Run all tests inside containers"
	@echo "  make coverage        Run middleware coverage (HTML report in build/coverage/)"
	@echo "  make test-middleware  Run cargo test for middleware"
	@echo "  make format-middleware Auto-format middleware Rust sources (run once for baseline)"
	@echo "  make format-firmware  Auto-format firmware C/H sources (run once for baseline)"
	@echo "  make clean           Remove all build artifacts"
	@echo "  make shell-fw        Interactive firmware build shell"
	@echo "  make shell-mw        Interactive middleware build shell"
	@echo "  make flash            Show flashing instructions"
	@echo ""
	@echo "Options:"
	@echo "  BOARD=<target>       Board target (default: $(BOARD))"
	@echo "  NCS_TAG=<tag>        NCS version (default: $(NCS_TAG))"
	@echo "  CONTAINER=<runtime>  docker or podman (default: auto-detect)"
	@echo "  VERSION=<string>     Version to embed (default: from git describe)"
	@echo ""
	@echo "Examples:"
	@echo "  make firmware BOARD=adafruit_feather_nrf52840/nrf52840/uf2"
	@echo "  make firmware NCS_TAG=v2.7-branch"
	@echo "  make all VERSION=1.2.3"
	@echo "  make CONTAINER=podman"
