# Building

Everything builds in containers — no local toolchains needed. Just `docker`
(or `podman`) and `make`.

```bash
# Build firmware + CLI middleware (default target)
make

# Build just firmware
make firmware

# Build just middleware CLI
make middleware

# Build the Tauri v2 GUI desktop application
make app

# Build the signed Android arm64 APK (uses `nix run .#apk` on NixOS, or containerized build elsewhere)
make apk

# Build (if needed) and launch the GUI application or CLI
# (automatically uses `nix run` on NixOS, or containerized build elsewhere)
make run-app
make run-cli

# Print UF2 flashing instructions
make flash

# Clean all build artifacts
make clean

# See all options
make help
```

Build outputs land in `build/`:

```
build/
├── firmware/
│   └── zephyr.uf2          ← flash this to the Feather
├── middleware/
│   └── fancypants           ← headless CLI binary
├── app/
│   ├── fancypants-app                ← Tauri v2 GUI desktop app
│   └── fancypants-android-arm64.apk  ← Signed Android arm64 APK (from `make apk` / `nix run .#apk`)
├── coverage/
│   └── html/index.html      ← HTML coverage report (from `make coverage`)
├── cargo-cache/             ← persistent Rust dependency cache
└── cargo-target/            ← persistent Rust build cache
```

## Build options

You can override the NCS version (default `v2.9-branch`), board target
(default `adafruit_feather_nrf52840`), embedded version string (default from
`git describe`), or container runtime (auto-detects `podman` or `docker`):

```bash
make firmware NCS_TAG=v2.9-branch
make firmware BOARD=adafruit_feather_nrf52840/nrf52840/uf2
make all VERSION=1.2.3
make CONTAINER=podman
```

For interactive debugging, drop into a build container shell:

```bash
make shell-fw    # firmware (NCS/Zephyr environment)
make shell-mw    # middleware (Rust environment)
```

## Tests, lint, and formatting

```bash
make test               # middleware unit test suite
make lint               # lint-middleware + lint-app (rustfmt + clippy) + lint-firmware (clang-format)
make coverage           # middleware llvm-cov HTML report (enforces >= 80% line coverage)
make format-middleware  # auto-format middleware and app/src-tauri Rust sources with cargo fmt
make format-firmware    # auto-format firmware C/H sources with clang-format
```

Pull requests run `.github/workflows/ci.yml`, which audits GitHub Actions
workflows with `zizmor`, runs `make lint` and `make coverage`, and verifies
builds across all target platforms (firmware `.uf2`, Linux `.deb`/`.rpm`/`.AppImage`,
Windows `.exe` CLI + GUI, and Android `arm64` `.apk`).

## Cutting a release

Pushing a `v*` tag triggers the release workflow
([.github/workflows/release.yml](../.github/workflows/release.yml)), which
runs the tests, builds both components, and publishes a GitHub Release with:

- `fancypants-nrf52-<version>.uf2` — firmware, ready to drag onto the
  `FTHR840BOOT` drive
- `fancypants-<version>-linux-x86_64.tar.gz` — Linux CLI + Tauri v2 GUI
  application, sample `config.toml`, and docs
- `fancypants-<version>-linux-amd64.deb` — Debian/Ubuntu package for the
  Tauri v2 GUI application
- `fancypants-<version>-linux-x86_64.rpm` — Fedora/RHEL/openSUSE RPM package
  for the Tauri v2 GUI application
- `fancypants-<version>-linux-x86_64.AppImage` — Portable Linux AppImage for
  the Tauri v2 GUI application
- `fancypants-<version>-windows-x86_64.zip` — Windows CLI + Tauri v2 GUI
  application, sample `config.toml`, and docs
- `fancypants-<version>-android-arm64.apk` — sideloadable Android APK

```bash
git tag -s v1.0.0 -m "Fancypants v1.0.0"
git push origin v1.0.0
```

The tag (minus the `v`) becomes the version embedded in both binaries, the
Tauri desktop bundles, and the Android APK (`versionName` and `versionCode`),
and `.github/workflows/release.yml` also publishes `version.txt`
(`versionName` + `versionCode`) as a GitHub Release asset. F-Droid's update bot
(`AutoUpdateMode: Version v%v`, `UpdateCheckMode: HTTP`) polls that release
asset and passes `$$VERSION$$` and `$$VERCODE$$` into the build commands, so no
manual version bumps in `tauri.conf.json`, `AndroidManifest.xml`, or F-Droid
build metadata are needed when tagging a release.

The F-Droid/Google Play-compatible store listing lives under
`fastlane/metadata/android/en-US/`. Before tagging a release:

1. Add release notes at `changelogs/<versionCode>.txt`, where `versionCode` is
   `major * 1000000 + minor * 1000 + patch`.
2. Update the title, short description, full description, icon, or screenshots
   there when the store listing changes.
3. Keep at least one current phone screenshot in
   `images/phoneScreenshots/`.

F-Droid imports this upstream listing, so summary, description, changelog, icon,
and screenshots should not be duplicated in the `fdroiddata` metadata file.

### Reproducible Android builds and release signing

The Android release, CI, container, Nix, and F-Droid recipes all invoke
`app/src-tauri/mobile/build-apk.sh` with the same pinned OpenJDK (`21`), Rust
(`1.100.1`), Tauri CLI (`2.12.4`), Android NDK (`r28c` / `28.2.13676358`),
platform, and build-tools versions. `build-apk.sh` sets `SOURCE_DATE_EPOCH` to
the source commit timestamp, stages the workspace, `CARGO_HOME`, and
`CARGO_TARGET_DIR` under `/tmp/fancypants-build` so Cargo's path/RUSTFLAGS
metadata hashes are identical across machines, and remaps `/tmp/fancypants-build`
prefixes to `/src/fancypants`, `/cargo`, and `/target`.

`.github/workflows/release.yml` signs the resulting 16 KB page-aligned unsigned
APK directly with `apksigner sign --alignment-preserved --v1-signing-enabled false`
(using APK Signature Scheme v2/v3 without rewriting AGP's ZIP header padding)
using a persistent Android release keystore stored in GitHub Actions repository
secrets:

- `ANDROID_KEYSTORE_BASE64` — base64-encoded PKCS#12/JKS release keystore
- `ANDROID_KEYSTORE_PASSWORD` — keystore password
- `ANDROID_KEY_ALIAS` — signing key alias
- `ANDROID_KEY_PASSWORD` — key password (optional if identical to
  `ANDROID_KEYSTORE_PASSWORD`)

Keep the toolchain pins, `build-apk.sh` canonical staging paths, and signing key
consistent across releases so F-Droid can verify upstream APKs reproducibly via
`Binaries:` and `AllowedAPKSigningKeys:`.

## Manual builds (without containers)

### Nix / NixOS (`flake.nix`, `x86_64-linux` & `aarch64-linux`)

```bash
# Launch the Tauri v2 GUI application directly (default flake app)
nix run
# or: nix run .#app

# Launch the headless CLI
nix run .#cli

# Build the signed Android arm64 APK into build/app/fancypants-android-arm64.apk
nix run .#apk

# Run an F-Droid metadata lint, source scan, build, and binary scan (outputs build/app/io.github.goopi34.fancypants_*.apk;
# optionally set FDROID_METADATA=/path/to/fdroiddata/metadata/io.github.goopi34.fancypants.yml)
nix run .#fdroid

# Build packages into ./result
nix build .#app
nix build .#cli

# Enter a development shell with Rust, cargo-tauri, fdroidserver, Android SDK/NDK, WebKitGTK, clang-tools, openscad, and zizmor
nix develop
```

### Firmware (nRF Connect SDK / `west`)

```bash
cd firmware
west build --no-sysbuild -b adafruit_feather_nrf52840
```

### Middleware CLI & Desktop GUI App (Linux / Windows)

On Debian/Ubuntu, install the required system libraries first:

```bash
# CLI dependencies
sudo apt-get install libdbus-1-dev pkg-config libudev-dev

# Additional GUI dependencies (Tauri v2 / WebKitGTK)
sudo apt-get install libwebkit2gtk-4.1-dev libgtk-3-dev libayatana-appindicator3-dev librsvg2-dev patchelf desktop-file-utils
```

Then build with Cargo (works on both Linux and Windows):

```bash
# Headless CLI
cargo build --release --manifest-path middleware/Cargo.toml

# Tauri v2 GUI application binary
cargo build --release --manifest-path app/src-tauri/Cargo.toml

# Or package Linux .deb, .rpm, and .AppImage bundles via tauri-cli
cargo install tauri-cli --version "=2.12.4" --locked
cd app/src-tauri
NO_STRIP=true cargo tauri build --bundles deb,rpm,appimage
```

### Android APK (`aarch64-linux-android`)

Requires Android SDK (Platform 36 / 37.0, Build-Tools 36.0.0), NDK r28c
(`28.2.13676358`, with `NDK_HOME` set), and the pinned Rust/Tauri toolchain:

```bash
rustup toolchain install 1.100.1 --profile minimal --target aarch64-linux-android
cargo +1.100.1 install tauri-cli --version "=2.12.4" --locked

cd app/src-tauri
RUSTUP_TOOLCHAIN=1.100.1 ./mobile/build-apk.sh
```

`./mobile/setup-android.sh` patches the generated Android project (`gen/android`)
with BLE and foreground-service permissions, installs the Fancypants launcher
icons (`icons/android/`), copies `MainActivity.kt`,
`FancypantsBleService.kt`, and vendored `droidplug` / `jni-utils` Java sources
so both the sensor client and embedded Buttplug BLE server can access Android's
`BluetoothAdapter` from Rust threads, and adds ProGuard keep rules.
