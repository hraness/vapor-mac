#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${1:-Debug}"
BUILD_DIR="$ROOT_DIR/dist/ios-$CONFIGURATION"
cd "$ROOT_DIR/ios"
xcodegen generate --spec project.yml
python3 - <<'PY'
import plistlib
with open('VaporIOS.entitlements', 'rb') as f:
    assert plistlib.load(f)['aps-environment'] == '$(APNS_ENVIRONMENT)', 'XcodeGen dropped APNs entitlement'
with open('Info.plist', 'rb') as f:
    info = plistlib.load(f)
assert info['CFBundleVersion'] == '$(CURRENT_PROJECT_VERSION)'
assert info['CFBundleShortVersionString'] == '$(MARKETING_VERSION)'
PY
xcodebuild -quiet -project VaporIOS.xcodeproj -scheme VaporIOS \
  -configuration "$CONFIGURATION" -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$BUILD_DIR" CODE_SIGNING_ALLOWED=NO build
python3 - "$BUILD_DIR/Build/Products/$CONFIGURATION-iphonesimulator/Vapor.app/Info.plist" "$CONFIGURATION" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'rb') as f:
    info = plistlib.load(f)
assert info['CFBundleIdentifier'] == 'town.vapor.ios'
assert '$(' not in info['CFBundleVersion']
expected = 'development' if sys.argv[2] == 'Debug' else 'production'
assert info['VaporAPNSEnvironment'] == expected
print(f"iOS {sys.argv[2]} build and APNs configuration verified.")
PY
