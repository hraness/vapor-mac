# Source from Apple build entry points. Xcode can register Metal as a separate
# toolchain while its default metal shim still reports the component missing.
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  DEVELOPER_DIR="$(xcode-select -p)"
  if [[ "$DEVELOPER_DIR" == */CommandLineTools && -d /Applications/Xcode.app ]]; then
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  fi
  export DEVELOPER_DIR
fi

vapor_select_metal() {
  local component
  component="$(xcrun xcodebuild -showComponent MetalToolchain -json 2>/dev/null |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["toolchainIdentifier"])' 2>/dev/null)" || component=""
  if [[ -n "$component" ]] && TOOLCHAINS="$component" xcrun -sdk macosx metal --version >/dev/null 2>&1; then
    export TOOLCHAINS="$component"
  fi
  xcrun -sdk macosx metal --version >/dev/null 2>&1
}

if ! vapor_select_metal; then
  if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    xcrun xcodebuild -downloadComponent MetalToolchain
  fi
  if ! vapor_select_metal; then
    echo "Install Metal Toolchain in the selected Xcode's Settings > Components." >&2
    return 1
  fi
fi

vapor_swift_build() {
  if [[ -n "${TOOLCHAINS:-}" ]]; then
    xcrun swift build --build-system swiftbuild -Xxcbuild "TOOLCHAINS=$TOOLCHAINS com.apple.dt.toolchain.XcodeDefault" "$@"
  else
    xcrun swift build --build-system swiftbuild "$@"
  fi
}
