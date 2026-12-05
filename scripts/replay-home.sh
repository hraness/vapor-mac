#!/usr/bin/env bash
# Real native views: invoke through host-run's mac-ui lane, even offscreen.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${RA_WALK_DIR:-$ROOT_DIR/dist/home-journey}"
mkdir -p "$OUT_DIR"
swift build --package-path "$ROOT_DIR" --disable-sandbox -Xswiftc -warnings-as-errors
VAPOR_DAEMON_URL="http://127.0.0.1:7845" \
VAPOR_BROWSER_URL="http://127.0.0.1:7846" \
VAPOR_MAC_LOG_PATH="$OUT_DIR/vapor-mac.jsonl" \
VAPOR_MAC_STATE_PATH="$OUT_DIR/vapor-mac-state.json" \
  "$ROOT_DIR/.build/debug/Vapor" --render-snapshots "$OUT_DIR"
