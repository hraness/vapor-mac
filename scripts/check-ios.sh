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
    signing = plistlib.load(f)
assert signing['aps-environment'] == '$(APNS_ENVIRONMENT)', 'XcodeGen dropped APNs entitlement'
assert signing['com.apple.security.application-groups'] == ['group.com.hraness.models']
with open('Info.plist', 'rb') as f:
    info = plistlib.load(f)
assert info['CFBundleVersion'] == '$(CURRENT_PROJECT_VERSION)'
assert info['CFBundleShortVersionString'] == '$(MARKETING_VERSION)'
PY
# The generated app project consumes the same transitive pins as the Mac product.
mkdir -p VaporIOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp "$ROOT_DIR/Package.resolved" VaporIOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
xcodebuild -onlyUsePackageVersionsFromResolvedFile -quiet -project VaporIOS.xcodeproj -scheme VaporIOS \
  -configuration "$CONFIGURATION" -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$BUILD_DIR" CODE_SIGNING_ALLOWED=NO build
cmp "$ROOT_DIR/Resources/Builtins/VaporSwift-NOTICES.txt" "$BUILD_DIR/Build/Products/$CONFIGURATION-iphonesimulator/Vapor.app/VaporSwift-NOTICES.txt"
python3 - "$BUILD_DIR/Build/Products/$CONFIGURATION-iphonesimulator/Vapor.app/Info.plist" "$CONFIGURATION" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'rb') as f:
    info = plistlib.load(f)
assert info['CFBundleIdentifier'] == 'town.vapor.ios'
assert any('vapor' in item['CFBundleURLSchemes'] for item in info['CFBundleURLTypes'])
assert '$(' not in info['CFBundleVersion']
expected = 'development' if sys.argv[2] == 'Debug' else 'production'
assert info['VaporAPNSEnvironment'] == expected
print(f"iOS {sys.argv[2]} build and APNs configuration verified.")
PY
