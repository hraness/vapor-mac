#!/usr/bin/env bash
# Product screenshots from the real SwiftUI views, offscreen. Run through host-run's mac-native lane:
#   host-run --lane=mac-native --mode=heavy --label=vapor-mac-screens -- bash scripts/render-marketing.sh
# Writes docs/images/*.png (override with OUT_DIR). No window opens and no daemon is contacted.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/docs/images}"
LOG_DIR="$(mktemp -d)"
trap 'rm -rf "$LOG_DIR"' EXIT
mkdir -p "$OUT_DIR"
swift build --package-path "$ROOT_DIR" --disable-sandbox -Xswiftc -warnings-as-errors
VAPOR_MAC_LOG_PATH="$LOG_DIR/vapor-mac.jsonl" \
VAPOR_MAC_STATE_PATH="$LOG_DIR/vapor-mac-state.json" \
  "$ROOT_DIR/.build/debug/Vapor" --render-marketing "$OUT_DIR"
