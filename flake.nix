{
  description = "Fancypants — BLE rangefinder to Buttplug.io middleware and GUI application";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      mkAndroidEnv = system:
        let
          androidPkgs = import nixpkgs {
            inherit system;
            config = {
              allowUnfree = true;
              android_sdk.accept_license = true;
            };
          };
          androidSdk = (androidPkgs.androidenv.composeAndroidPackages {
            buildToolsVersions = [ "35.0.0" "36.0.0" ];
            platformVersions = [ "35" "36" "37.0" ];
            cmakeVersions = [ "3.22.1" ];
            includeNDK = true;
            ndkVersions = [ "28.2.13676358" ];
          }).androidsdk;
          androidHome = "${androidSdk}/libexec/android-sdk";
          ndkHome = "${androidHome}/ndk/28.2.13676358";
        in
        {
          inherit androidSdk androidHome ndkHome;
        };
    in
    {
      packages = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          inherit (mkAndroidEnv system) androidHome ndkHome;

          buildApkApp = pkgs.writeShellApplication {
            name = "fancypants-build-apk";
            runtimeInputs = with pkgs; [
              cargo-tauri
              rustup
              jdk21_headless
              python3
              which
              git
              findutils
              coreutils
              gnugrep
              gnused
            ];
            text = ''
              export JAVA_HOME="${pkgs.jdk21_headless}"
              export ANDROID_HOME="${androidHome}"
              export ANDROID_SDK_ROOT="${androidHome}"
              export NDK_HOME="${ndkHome}"
              export PATH="${androidHome}/platform-tools:${androidHome}/build-tools/36.0.0:$PATH"

              PROJECT_DIR="''${PROJECT_DIR:-$(pwd)}"
              if [ ! -f "$PROJECT_DIR/app/src-tauri/tauri.conf.json" ]; then
                echo "ERROR: Run from the fancypants repository root (or set PROJECT_DIR)." >&2
                exit 1
              fi

              VERSION="''${VERSION:-$(git -C "$PROJECT_DIR" describe --tags --always --dirty 2>/dev/null | sed 's/^v//' || echo dev)}"
              export SOURCE_DATE_EPOCH="''${SOURCE_DATE_EPOCH:-$(git -C "$PROJECT_DIR" log -1 --format=%ct)}"
              BUILD_DIR="$PROJECT_DIR/build"
              APP_BUILD_DIR="$BUILD_DIR/app"

              mkdir -p "$APP_BUILD_DIR" "$BUILD_DIR/cargo-target" "$BUILD_DIR/rustup" "$BUILD_DIR/cargo-home" "$BUILD_DIR/gradle-cache"
              export CARGO_TARGET_DIR="$BUILD_DIR/cargo-target"
              export RUSTUP_HOME="$BUILD_DIR/rustup"
              export CARGO_HOME="$BUILD_DIR/cargo-home"
              export GRADLE_USER_HOME="$BUILD_DIR/gradle-cache"

              if ! rustup toolchain list | grep -q '^1.100.1-'; then
                rustup toolchain install 1.100.1 --profile minimal
              fi
              rustup default 1.100.1
              rustup target add --toolchain 1.100.1 aarch64-linux-android

              WORKDIR=$(mktemp -d)
              trap 'rm -rf "$WORKDIR"' EXIT
              cp -r "$PROJECT_DIR/middleware" "$WORKDIR/middleware"
              cp -r "$PROJECT_DIR/app" "$WORKDIR/app"
              chmod -R u+w "$WORKDIR"

              (
                cd "$WORKDIR/app/src-tauri"
                FANCYPANTS_VERSION="$VERSION" RUSTUP_TOOLCHAIN="1.100.1" ./mobile/build-apk.sh
              )

              APK="$WORKDIR/app/src-tauri/gen/android/app/build/outputs/apk/universal/release/app-universal-release-unsigned.apk"
              test -f "$APK"
              zipalign -c -P 16 4 "$APK"

              if [ -n "''${ANDROID_KEYSTORE_FILE:-}" ]; then
                KEYSTORE_PATH="$ANDROID_KEYSTORE_FILE"
                export KS_PASS="''${ANDROID_KEYSTORE_PASSWORD:?Set ANDROID_KEYSTORE_PASSWORD}"
                export KEY_PASS="''${ANDROID_KEY_PASSWORD:-$KS_PASS}"
                KEY_ALIAS="''${ANDROID_KEY_ALIAS:?Set ANDROID_KEY_ALIAS}"
              else
                KEYSTORE_PATH="$WORKDIR/sideload.keystore"
                export KS_PASS="android"
                export KEY_PASS="android"
                KEY_ALIAS="androiddebugkey"
                keytool -genkeypair -v -keystore "$KEYSTORE_PATH" -storepass "$KS_PASS" -alias "$KEY_ALIAS" -keypass "$KEY_PASS" -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Fancypants,O=Android,C=US"
              fi
              apksigner sign --alignment-preserved --v1-signing-enabled false --ks "$KEYSTORE_PATH" --ks-key-alias "$KEY_ALIAS" --ks-pass env:KS_PASS --key-pass env:KEY_PASS --out "$APP_BUILD_DIR/fancypants-android-arm64.apk" "$APK"
              cp "$APP_BUILD_DIR/fancypants-android-arm64.apk" "$APP_BUILD_DIR/fancypants-$VERSION-android-arm64.apk"

              echo ""
              echo "✓ Android APK built: $APP_BUILD_DIR/fancypants-android-arm64.apk"
              echo "✓ Versioned copy:    $APP_BUILD_DIR/fancypants-$VERSION-android-arm64.apk"
            '';
          };

          buildFdroidApp = pkgs.writeShellApplication {
            name = "fancypants-build-fdroid";
            runtimeInputs = with pkgs; [
              fdroidserver
              cargo-tauri
              rustup
              jdk21_headless
              python3
              which
              git
              findutils
              coreutils
              gnugrep
              gnused
            ];
            text = ''
              export JAVA_HOME="${pkgs.jdk21_headless}"
              export ANDROID_HOME="${androidHome}"
              export ANDROID_SDK_ROOT="${androidHome}"
              export NDK_HOME="${ndkHome}"
              export PATH="${androidHome}/platform-tools:${androidHome}/build-tools/36.0.0:$PATH"

              PROJECT_DIR="''${PROJECT_DIR:-$(pwd)}"
              if [ ! -f "$PROJECT_DIR/app/src-tauri/tauri.conf.json" ]; then
                echo "ERROR: Run from the fancypants repository root (or set PROJECT_DIR)." >&2
                exit 1
              fi

              BUILD_DIR="$PROJECT_DIR/build"
              APP_BUILD_DIR="$BUILD_DIR/app"
              mkdir -p "$APP_BUILD_DIR" "$BUILD_DIR/cargo-target" "$BUILD_DIR/rustup" "$BUILD_DIR/cargo-home" "$BUILD_DIR/gradle-cache"
              export CARGO_TARGET_DIR="$BUILD_DIR/cargo-target"
              export RUSTUP_HOME="$BUILD_DIR/rustup"
              export CARGO_HOME="$BUILD_DIR/cargo-home"
              export GRADLE_USER_HOME="$BUILD_DIR/gradle-cache"

              if ! rustup toolchain list | grep -q '^1.100.1-'; then
                rustup toolchain install 1.100.1 --profile minimal
              fi
              rustup default 1.100.1
              rustup target add --toolchain 1.100.1 aarch64-linux-android

              FDROID_WORKDIR=$(mktemp -d)
              trap 'rm -rf "$FDROID_WORKDIR"' EXIT

              mkdir -p "$FDROID_WORKDIR/metadata" "$FDROID_WORKDIR/config" "$FDROID_WORKDIR/build"
              cat > "$FDROID_WORKDIR/config/categories.yml" <<'EOF'
Connectivity:
  name: Connectivity
EOF
              # Seed the F-Droid build directory from the local working tree so offline /
              # uncommitted / unpushed changes can be built without fetching from GitHub.
              git clone --quiet --no-local "$PROJECT_DIR" "$FDROID_WORKDIR/build/io.github.goopi34.fancypants"
              git -C "$FDROID_WORKDIR/build/io.github.goopi34.fancypants" fetch --quiet --tags "$PROJECT_DIR"
              HAS_DIRTY=0
              if ! git -C "$PROJECT_DIR" diff --quiet || ! git -C "$PROJECT_DIR" diff --cached --quiet; then
                git -C "$PROJECT_DIR" diff HEAD | git -C "$FDROID_WORKDIR/build/io.github.goopi34.fancypants" apply --quiet
                git -C "$FDROID_WORKDIR/build/io.github.goopi34.fancypants" -c commit.gpgsign=false -c user.name="fdroid" -c user.email="fdroid@local" commit --quiet -a -m "working tree"
                HAS_DIRTY=1
              fi
              printf 'git https://github.com/goopi34/fancypants.git' > "$FDROID_WORKDIR/build/.fdroidvcs-io.github.goopi34.fancypants"

              if [ -n "''${FDROID_METADATA:-}" ]; then
                cp "$FDROID_METADATA" "$FDROID_WORKDIR/metadata/io.github.goopi34.fancypants.yml"
              else
                HEAD_SHA=$(git -C "$FDROID_WORKDIR/build/io.github.goopi34.fancypants" rev-parse HEAD)
                RAW_TAG=$(git -C "$FDROID_WORKDIR/build/io.github.goopi34.fancypants" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || echo "1.0.0")
                read -r VER_NAME VER_CODE < <(python3 - "$RAW_TAG" <<'PYEOF'
import re, sys
m = re.match(r"^(\d+)\.(\d+)\.(\d+)", sys.argv[1])
if m:
    maj, mino, pat = int(m.group(1)), int(m.group(2)), int(m.group(3))
else:
    maj, mino, pat = 1, 0, 0
print(f"{maj}.{mino}.{pat} {maj * 1000000 + mino * 1000 + pat}")
PYEOF
                )
                cat > "$FDROID_WORKDIR/metadata/io.github.goopi34.fancypants.yml" <<EOF
Categories:
  - Connectivity
License: MIT
AuthorName: goopi
AuthorWebSite: https://github.com/goopi34
SourceCode: https://github.com/goopi34/fancypants
IssueTracker: https://github.com/goopi34/fancypants/issues

AutoName: Fancypants

RepoType: git
Repo: https://github.com/goopi34/fancypants.git
Binaries: https://github.com/goopi34/fancypants/releases/download/v%v/fancypants-%v-android-arm64.apk

Builds:
  - versionName: $VER_NAME
    versionCode: $VER_CODE
    commit: $HEAD_SHA
    subdir: app/src-tauri
    sudo:
      - apt-get update
      - apt-get install -y build-essential openjdk-21-jdk-headless pkg-config python3 rustup
    output: gen/android/app/build/outputs/apk/universal/release/app-universal-release-unsigned.apk
    build:
      - export NDK_HOME=\$\$NDK\$\$
      - test -d /usr/lib/jvm/java-21-openjdk-amd64 && export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64 || true
      - rustup toolchain install 1.100.1 --profile minimal --target aarch64-linux-android
      - export PATH="\$(dirname "\$(rustup which --toolchain 1.100.1 cargo)"):\$PATH"
      - test "\$(cargo tauri --version 2>/dev/null || true)" = "tauri-cli 2.12.4" || cargo +1.100.1 install tauri-cli --version "=2.12.4" --locked --force
      - FANCYPANTS_VERSION=\$\$VERSION\$\$ FANCYPANTS_VERCODE=\$\$VERCODE\$\$ ./mobile/build-apk.sh
    ndk: r28c

AllowedAPKSigningKeys: 90e17e358e6a84b2487016d8e9b91723bdfc42ae0d8327d82460f6e2c07d7abd

AutoUpdateMode: Version v%v
UpdateCheckMode: HTTP
UpdateCheckData: https://github.com/goopi34/fancypants/releases/latest/download/version.txt|versionCode=(\d+)|.|versionName=([0-9.]+)
CurrentVersion: $VER_NAME
CurrentVersionCode: $VER_CODE
EOF
                (cd "$FDROID_WORKDIR" && fdroid rewritemeta io.github.goopi34.fancypants)
              fi

              cd "$FDROID_WORKDIR"
              fdroid readmeta
              fdroid lint --format --force-yamllint io.github.goopi34.fancypants

              if [ "''${FDROID_LINT_ONLY:-0}" = "1" ]; then
                echo "✓ F-Droid metadata readmeta & lint succeeded"
                exit 0
              fi

              python3 - "$FDROID_WORKDIR/build/io.github.goopi34.fancypants" "$FDROID_WORKDIR/metadata/io.github.goopi34.fancypants.yml" "$HAS_DIRTY" << 'PYEOF'
import os, pathlib, re, subprocess, sys
repo_dir = sys.argv[1]
meta_path = pathlib.Path(sys.argv[2])
has_dirty = sys.argv[3] == "1"
txt = meta_path.read_text()

head_sha = subprocess.check_output(
    ["git", "-C", repo_dir, "rev-parse", "HEAD"],
    text=True,
).strip()

commit_m = re.search(r"commit:\s*([^\n]+)", txt)
commit_ref = commit_m.group(1).strip() if commit_m else "HEAD"
try:
    resolved_sha = subprocess.check_output(
        ["git", "-C", repo_dir, "rev-parse", "--verify", "--quiet", f"{commit_ref}^{{commit}}"],
        stderr=subprocess.DEVNULL,
        text=True,
    ).strip()
except Exception:
    resolved_sha = ""

ref_matches_head = (not has_dirty) and bool(resolved_sha) and (
    resolved_sha == head_sha or os.environ.get("FDROID_PINNED_COMMIT") == "1"
)

if not ref_matches_head:
    txt = re.sub(r"commit:\s*[^\n]+", f"commit: {head_sha}", txt, count=1)

# Only download remote GitHub Release Binaries when explicitly requested
# (FDROID_VERIFY_BINARIES=1); local `nix run .#fdroid` runs offline/pre-release.
if os.environ.get("FDROID_VERIFY_BINARIES") != "1":
    txt = re.sub(r"^Binaries:\s*(?:\n  [^\n]+|[^\n]+)\n", "", txt, flags=re.MULTILINE)
    txt = re.sub(r"^AllowedAPKSigningKeys:\s*[^\n]+\n+", "", txt, flags=re.MULTILINE)

meta_path.write_text(txt)
PYEOF
              cp "$FDROID_WORKDIR/metadata/io.github.goopi34.fancypants.yml" "$FDROID_WORKDIR/.fdroid.yml"
              rm -rf "$FDROID_WORKDIR/metadata" "$FDROID_WORKDIR/config"
              mkdir -p "$FDROID_WORKDIR/app/src-tauri"
              cp "$PROJECT_DIR/app/src-tauri/AndroidManifest.xml" "$FDROID_WORKDIR/app/src-tauri/AndroidManifest.xml"
              printf 'git %s' "$FDROID_WORKDIR" > "$FDROID_WORKDIR/build/.fdroidvcs-io.github.goopi34.fancypants"
              # If building an older tag that predates `--pre-init` in setup-android.sh,
              # overlay the current setup-android.sh after checkout via an init hook.
              fdroid build --verbose --stop --test --no-tarball --no-refresh --scan-binary

              UNSIGNED_APK=$(find "$FDROID_WORKDIR/tmp" -maxdepth 1 -name "io.github.goopi34.fancypants_*.apk" | head -1)
              test -n "$UNSIGNED_APK"
              cp "$UNSIGNED_APK" "$APP_BUILD_DIR/$(basename "$UNSIGNED_APK")"

              echo ""
              echo "✓ F-Droid build & binary scan succeeded: $APP_BUILD_DIR/$(basename "$UNSIGNED_APK")"
            '';
          };

          commonBuildInputs = with pkgs; [
            dbus
            udev
            openssl
          ];

          guiBuildInputs = commonBuildInputs ++ (with pkgs; [
            glib
            gtk3
            webkitgtk_4_1
            libsoup_3
            cairo
            pango
            gdk-pixbuf
            atk
            librsvg
            libayatana-appindicator
          ]);

          pkgVersion = self.shortRev or self.dirtyShortRev or "dev";

          fancypants-cli = pkgs.rustPlatform.buildRustPackage {
            pname = "fancypants";
            version = pkgVersion;
            src = ./.;
            cargoRoot = "middleware";
            buildAndTestSubdir = "middleware";
            cargoLock = {
              lockFile = ./middleware/Cargo.lock;
            };
            nativeBuildInputs = with pkgs; [ pkg-config ];
            buildInputs = commonBuildInputs;
            env.FANCYPANTS_VERSION = pkgVersion;
            doCheck = false;
          };

          fancypants-app = pkgs.rustPlatform.buildRustPackage {
            pname = "fancypants-app";
            version = pkgVersion;
            src = ./.;
            cargoRoot = "app/src-tauri";
            buildAndTestSubdir = "app/src-tauri";
            cargoLock = {
              lockFile = ./app/src-tauri/Cargo.lock;
            };
            nativeBuildInputs = with pkgs; [
              pkg-config
              wrapGAppsHook3
            ];
            buildInputs = guiBuildInputs;
            env.FANCYPANTS_VERSION = pkgVersion;
            preFixup = ''
              gappsWrapperArgs+=(
                --set WEBKIT_DISABLE_DMABUF_RENDERER 1
                --prefix LD_LIBRARY_PATH : "${pkgs.lib.makeLibraryPath [ pkgs.libayatana-appindicator ]}"
              )
            '';
            doCheck = false;
          };
        in
        {
          default = fancypants-app;
          app = fancypants-app;
          cli = fancypants-cli;
          build-apk = buildApkApp;
          build-fdroid = buildFdroidApp;
          fdroid = pkgs.fdroidserver;
        }
      );

      apps = forAllSystems (system: {
        default = {
          type = "app";
          program = "${self.packages.${system}.app}/bin/fancypants-app";
        };
        app = {
          type = "app";
          program = "${self.packages.${system}.app}/bin/fancypants-app";
        };
        cli = {
          type = "app";
          program = "${self.packages.${system}.cli}/bin/fancypants";
        };
        apk = {
          type = "app";
          program = "${self.packages.${system}.build-apk}/bin/fancypants-build-apk";
        };
        fdroid = {
          type = "app";
          program = "${self.packages.${system}.build-fdroid}/bin/fancypants-build-fdroid";
        };
      });

      devShells = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          inherit (mkAndroidEnv system) androidHome ndkHome;
        in
        {
          default = pkgs.mkShell {
            nativeBuildInputs = with pkgs; [
              pkg-config
              rustc
              cargo
              clippy
              rustfmt
              cargo-tauri
              wrapGAppsHook3
              clang-tools
              openscad
              zizmor
              jdk21_headless
              rustup
              fdroidserver
            ];

            buildInputs = with pkgs; [
              dbus
              udev
              openssl
              glib
              gtk3
              webkitgtk_4_1
              libsoup_3
              cairo
              pango
              gdk-pixbuf
              atk
              librsvg
              libayatana-appindicator
              glib-networking
            ];

            shellHook = ''
              export WEBKIT_DISABLE_DMABUF_RENDERER=1
              export GIO_MODULE_DIR="${pkgs.glib-networking}/lib/gio/modules/"
              export JAVA_HOME="${pkgs.jdk21_headless}"
              export ANDROID_HOME="${androidHome}"
              export ANDROID_SDK_ROOT="${androidHome}"
              export NDK_HOME="${ndkHome}"
              export PATH="${androidHome}/platform-tools:${androidHome}/build-tools/36.0.0:$PATH"
              if [ -d "$PWD/build/rustup" ]; then
                export RUSTUP_HOME="$PWD/build/rustup"
                export CARGO_HOME="$PWD/build/cargo-home"
                export CARGO_TARGET_DIR="$PWD/build/cargo-target"
                export GRADLE_USER_HOME="$PWD/build/gradle-cache"
                export PATH="$CARGO_HOME/bin:$PATH"
              fi
            '';
          };
        }
      );
    };
}
