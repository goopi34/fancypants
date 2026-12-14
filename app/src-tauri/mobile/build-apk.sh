#!/usr/bin/env bash
# Build a deterministic, reproducible unsigned Android arm64 APK.
#
# Stages the workspace source, CARGO_HOME, and CARGO_TARGET_DIR under a fixed
# canonical path (/tmp/fancypants-build) so Cargo's workspace path hashes,
# RUSTFLAGS (-C metadata), and --remap-path-prefix mappings are identical
# across GitHub Actions, F-Droid buildservers, Nix, and container builds.
set -euo pipefail

ORIG_TAURI_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ORIG_REPO_DIR="$(cd "$ORIG_TAURI_DIR/../.." && pwd)"

if [ -z "${FANCYPANTS_VERSION:-}" ]; then
    FANCYPANTS_VERSION="$(git -C "$ORIG_REPO_DIR" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)"
fi
if ! printf '%s' "$FANCYPANTS_VERSION" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+'; then
    FANCYPANTS_VERSION="0.0.0"
fi
export FANCYPANTS_VERSION

if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
    SOURCE_DATE_EPOCH="$(git -C "$ORIG_REPO_DIR" log -1 --format=%ct 2>/dev/null || echo 1700000000)"
fi
export SOURCE_DATE_EPOCH

if [ -z "${JAVA_HOME:-}" ] && [ -d /usr/lib/jvm/java-21-openjdk-amd64 ]; then
    export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
fi

if command -v rustup >/dev/null 2>&1; then
    export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-1.100.1}"
    RUSTUP_BIN_DIR="$(dirname "$(rustup which --toolchain "$RUSTUP_TOOLCHAIN" cargo)")"
    export PATH="$RUSTUP_BIN_DIR:$PATH"
fi

PREV_CARGO_HOME="${CARGO_HOME:-${HOME:-/root}/.cargo}"
if [ -d "$PREV_CARGO_HOME/bin" ]; then
    export PATH="$PREV_CARGO_HOME/bin:$PATH"
fi

STAGE_ROOT="/tmp/fancypants-build"
rm -rf "$STAGE_ROOT"
mkdir -p "$STAGE_ROOT/src" "$STAGE_ROOT/cargo-home" "$STAGE_ROOT/cargo-target"
cleanup() {
    rm -rf "$STAGE_ROOT"
}
trap cleanup EXIT

# Seed cached crate archives/index into the canonical CARGO_HOME without
# symlinking so canonicalized dependency paths always start with $STAGE_ROOT/cargo-home.
if [ -d "$PREV_CARGO_HOME/registry" ]; then
    cp -a "$PREV_CARGO_HOME/registry" "$STAGE_ROOT/cargo-home/registry"
    chmod -R u+w "$STAGE_ROOT/cargo-home/registry" 2>/dev/null || true
fi

cp -a "$ORIG_REPO_DIR/middleware" "$STAGE_ROOT/src/middleware"
cp -a "$ORIG_REPO_DIR/app" "$STAGE_ROOT/src/app"
chmod -R u+w "$STAGE_ROOT/src"
rm -rf \
    "$STAGE_ROOT/src/app/src-tauri/gen/android" \
    "$STAGE_ROOT/src/app/src-tauri/target" \
    "$STAGE_ROOT/src/middleware/target"

export CARGO_HOME="$STAGE_ROOT/cargo-home"
export CARGO_TARGET_DIR="$STAGE_ROOT/cargo-target"
export CARGO_INCREMENTAL=0
export RUSTFLAGS="--remap-path-prefix=$STAGE_ROOT/src=/src/fancypants --remap-path-prefix=$STAGE_ROOT/cargo-home=/cargo --remap-path-prefix=$STAGE_ROOT/cargo-target=/target"

cd "$STAGE_ROOT/src/app/src-tauri"
./mobile/setup-android.sh --pre-init
cargo tauri android init --ci --skip-targets-install
./mobile/setup-android.sh
cargo tauri android build --apk --target aarch64 --ci -- --locked

UNSIGNED_APK="gen/android/app/build/outputs/apk/universal/release/app-universal-release-unsigned.apk"
test -f "$UNSIGNED_APK"

if [ -d "$PREV_CARGO_HOME" ] && [ -w "$PREV_CARGO_HOME" ] && [ ! -d "$PREV_CARGO_HOME/registry/src" ] && [ -d "$STAGE_ROOT/cargo-home/registry" ]; then
    cp -a "$STAGE_ROOT/cargo-home/registry" "$PREV_CARGO_HOME/" 2>/dev/null || true
fi

OUT_DIR="$ORIG_TAURI_DIR/gen/android/app/build/outputs/apk/universal/release"
mkdir -p "$OUT_DIR"
cp -f "$UNSIGNED_APK" "$OUT_DIR/app-universal-release-unsigned.apk"
