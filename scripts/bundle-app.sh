#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODELS_FILE="$ROOT_DIR/Sources/VaporMacCore/Models.swift"

usage() {
  cat <<'EOF'
Usage: scripts/bundle-app.sh [options]

Options:
  --out <app-path>         Output .app bundle path (default: dist/Vapor.app)
  --version <semver>       CFBundleShortVersionString (default: read from Models.swift)
  --build-number <number>  CFBundleVersion (default: read from Models.swift)
  --binary <path>          Pre-built Vapor executable path (default: swift build -c release)
  -h, --help               Show this help
EOF
}

extract_swift_const() {
  local name="$1"
  sed -nE "s/^[[:space:]]*public static let ${name} = \"([^\"]+)\"/\1/p" "$MODELS_FILE" | head -n 1
}

OUT_PATH="$ROOT_DIR/dist/Vapor.app"
VERSION=""
BUILD_NUMBER=""
BINARY_PATH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out)
      OUT_PATH="$2"
      shift 2
      ;;
    --version)
      VERSION="$2"
      shift 2
      ;;
    --build-number)
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --binary)
      BINARY_PATH="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "$VERSION" ]]; then
  VERSION="$(extract_swift_const current)"
fi
if [[ -z "$BUILD_NUMBER" ]]; then
  BUILD_NUMBER="$(extract_swift_const buildNumber)"
fi
SPARKLE_PUBLIC_KEY="$(extract_swift_const sparklePublicKey)"

if [[ -z "$VERSION" || -z "$BUILD_NUMBER" || -z "$SPARKLE_PUBLIC_KEY" ]]; then
  echo "error: failed to read version/build/Sparkle key from $MODELS_FILE" >&2
  exit 1
fi

if [[ "$OUT_PATH" != *.app ]]; then
  OUT_PATH="${OUT_PATH%/}/Vapor.app"
fi

if [[ -z "$BINARY_PATH" ]]; then
  echo "Building Vapor (release)..."
  swift build --package-path "$ROOT_DIR" -c release --product Vapor
  BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c release --show-bin-path)"
  BINARY_PATH="$BIN_DIR/Vapor"
fi

if [[ ! -x "$BINARY_PATH" ]]; then
  echo "error: Vapor binary not found or not executable at $BINARY_PATH" >&2
  exit 1
fi

SPARKLE_SRC="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "$SPARKLE_SRC" ]]; then
  echo "error: Sparkle.framework not found at $SPARKLE_SRC" >&2
  exit 1
fi

echo "Bundling $OUT_PATH (v$VERSION, build $BUILD_NUMBER)..."
rm -rf "$OUT_PATH"
mkdir -p "$OUT_PATH/Contents/MacOS" "$OUT_PATH/Contents/Frameworks" "$OUT_PATH/Contents/Resources"

cp "$BINARY_PATH" "$OUT_PATH/Contents/MacOS/Vapor"
chmod 755 "$OUT_PATH/Contents/MacOS/Vapor"

# Copy macOS AppIcon.icns, menu bar template icons, and SwiftPM resource bundle if present
RES_SRC="$ROOT_DIR/Sources/VaporApp/Resources"
if [[ -f "$RES_SRC/AppIcon.icns" ]]; then
  cp "$RES_SRC/AppIcon.icns" "$OUT_PATH/Contents/Resources/AppIcon.icns"
fi
for icon_png in MenuBarIcon.png MenuBarIcon@2x.png; do
  if [[ -f "$RES_SRC/$icon_png" ]]; then
    cp "$RES_SRC/$icon_png" "$OUT_PATH/Contents/Resources/$icon_png"
  fi
done
if [[ -d "$RES_SRC/Fonts" ]]; then
  mkdir -p "$OUT_PATH/Contents/Resources/Fonts"
  for font_ttf in "$RES_SRC/Fonts"/*.ttf; do
    if [[ -f "$font_ttf" ]]; then
      cp "$font_ttf" "$OUT_PATH/Contents/Resources/Fonts/"
    fi
  done
fi
SWIFTPM_BUNDLE="$(dirname "$BINARY_PATH")/VaporMac_VaporApp.bundle"
if [[ -d "$SWIFTPM_BUNDLE" ]]; then
  ditto "$SWIFTPM_BUNDLE" "$OUT_PATH/Contents/Resources/VaporMac_VaporApp.bundle"
fi

ditto "$SPARKLE_SRC" "$OUT_PATH/Contents/Frameworks/Sparkle.framework"

cat > "$OUT_PATH/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>ATSApplicationFontsPath</key>
  <string>Fonts</string>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Vapor</string>
  <key>CFBundleExecutable</key>
  <string>Vapor</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>town.vapor.mac</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Vapor</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>SUEnableAutomaticChecks</key>
  <true/>
  <key>SUFeedURL</key>
  <string>https://github.com/hraness/vapor-mac/releases/latest/download/appcast.xml</string>
  <key>SUPublicEDKey</key>
  <string>${SPARKLE_PUBLIC_KEY}</string>
</dict>
</plist>
EOF

# Normalize @rpath: remove any SwiftPM .build/ rpaths and add @executable_path/../Frameworks.
EXEC_BIN="$OUT_PATH/Contents/MacOS/Vapor"
HAS_FRAMEWORKS_RPATH=0
while IFS= read -r rpath; do
  [[ -z "$rpath" ]] && continue
  if [[ "$rpath" == "@executable_path/../Frameworks" ]]; then
    HAS_FRAMEWORKS_RPATH=1
  elif [[ "$rpath" == *".build/"* ]]; then
    install_name_tool -delete_rpath "$rpath" "$EXEC_BIN"
  fi
done < <(
  otool -l "$EXEC_BIN" | awk '
    $1 == "cmd" && $2 == "LC_RPATH" { in_rpath = 1; next }
    in_rpath && $1 == "path" { print $2; in_rpath = 0 }
  '
)

if [[ "$HAS_FRAMEWORKS_RPATH" -eq 0 ]]; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$EXEC_BIN"
fi

# Strictly inside-out signing (never --deep).
sign_item() {
  local target="$1"
  shift
  local args=(--force)
  if [[ -n "${APPLE_DEVELOPER_ID:-}" ]]; then
    args+=(--sign "$APPLE_DEVELOPER_ID" --options runtime --timestamp)
    if [[ -n "${SIGNING_KEYCHAIN_PATH:-}" ]]; then
      args+=(--keychain "$SIGNING_KEYCHAIN_PATH")
    fi
  else
    args+=(--sign -)
  fi
  codesign "${args[@]}" "$@" "$target"
}

SPARKLE_FW="$OUT_PATH/Contents/Frameworks/Sparkle.framework"
SPARKLE_VER="$SPARKLE_FW/Versions/B"

echo "Signing Sparkle.framework and Vapor.app inside-out..."
sign_item "$SPARKLE_VER/XPCServices/Installer.xpc"
sign_item "$SPARKLE_VER/XPCServices/Downloader.xpc" --preserve-metadata=entitlements
sign_item "$SPARKLE_VER/Autoupdate"
sign_item "$SPARKLE_VER/Updater.app/Contents/MacOS/Updater"
sign_item "$SPARKLE_VER/Updater.app"
sign_item "$SPARKLE_FW"
sign_item "$EXEC_BIN"
sign_item "$OUT_PATH"

echo "Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$OUT_PATH"
echo "Successfully bundled $OUT_PATH"
