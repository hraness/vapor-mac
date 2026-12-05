#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCENARIO="active-workspace"
PORT=17845
BROWSER_PORT=17846
OUT_DIR="$ROOT_DIR/dist/dogfood"
APP_BIN=""
SESSION="vapor-dogfood"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app)
      APP_BIN="$2"
      shift 2
      ;;
    --out)
      OUT_DIR="$2"
      shift 2
      ;;
    --scenario)
      SCENARIO="$2"
      shift 2
      ;;
    --port)
      PORT="$2"
      shift 2
      ;;
    --browser-port)
      BROWSER_PORT="$2"
      shift 2
      ;;
    --session)
      SESSION="$2"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

mkdir -p "$OUT_DIR"
LOG_PATH="$OUT_DIR/vapor-mac.jsonl"
STATE_PATH="$OUT_DIR/vapor-mac-state.json"
rm -f "$LOG_PATH" "$STATE_PATH"

SERVER_PID=""
APP_PID=""

cleanup() {
  if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
    kill -TERM "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
  fi
  if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill -TERM "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT

if ! command -v agent-desktop >/dev/null 2>&1; then
  echo "error: agent-desktop is not installed or not in PATH" >&2
  exit 1
fi

if [[ -z "$APP_BIN" ]]; then
  echo "==> Building Vapor executable..."
  (cd "$ROOT_DIR" && swift build --disable-sandbox --product Vapor)
  APP_BIN="$ROOT_DIR/.build/debug/Vapor"
fi

if [[ -d "$APP_BIN" && -x "$APP_BIN/Contents/MacOS/Vapor" ]]; then
  APP_BIN="$APP_BIN/Contents/MacOS/Vapor"
fi

if [[ ! -x "$APP_BIN" ]]; then
  echo "error: Vapor executable not found at $APP_BIN" >&2
  exit 1
fi

echo "==> Starting scenario server ($SCENARIO) on :$PORT / :$BROWSER_PORT..."
python3 "$ROOT_DIR/scripts/scenario-server.py" \
  --scenario "$SCENARIO" \
  --port "$PORT" \
  --browser-port "$BROWSER_PORT" \
  >"$OUT_DIR/scenario-server.log" 2>&1 &
SERVER_PID=$!

if [[ "$SCENARIO" != "offline" ]]; then
  for _ in $(seq 1 40); do
    if curl -fsS "http://127.0.0.1:$PORT/v1/health" >/dev/null 2>&1; then
      break
    fi
    sleep 0.15
  done
  curl -fsS "http://127.0.0.1:$PORT/v1/health" >/dev/null
fi

echo "==> Launching Vapor in window mode..."
VAPOR_MAC_WINDOW_MODE=1 \
VAPOR_DAEMON_URL="http://127.0.0.1:$PORT" \
VAPOR_BROWSER_URL="http://127.0.0.1:$BROWSER_PORT" \
VAPOR_MAC_LOG_PATH="$LOG_PATH" \
VAPOR_MAC_STATE_PATH="$STATE_PATH" \
  "$APP_BIN" >"$OUT_DIR/vapor-app.log" 2>&1 &
APP_PID=$!

find_ref() {
  local snap="$1"
  local pattern="$2"
  echo "$snap" | grep -E "$pattern" | head -n 1 | grep -oE '@[[:alnum:]_-]+:e[0-9]+|@e[0-9]+' | head -n 1 || true
}

ad() {
  agent-desktop --session "$SESSION" "$@"
}

echo "==> Waiting for Vapor Dogfood window..."
SNAP=""
for _ in $(seq 1 40); do
  SNAP="$(ad snapshot --app Vapor -i --compact 2>/dev/null || true)"
  if echo "$SNAP" | grep -qE 'vapor\.dispatch\.input|Dispatch a task'; then
    break
  fi
  sleep 0.25
done

if [[ -z "$SNAP" ]]; then
  echo "error: failed to capture initial Vapor accessibility snapshot" >&2
  exit 1
fi

echo "$SNAP" >"$OUT_DIR/01-tasks.snapshot.txt"
ad screenshot --app Vapor "$OUT_DIR/01-tasks.png"

echo "==> Dispatching test prompt..."
INPUT_REF="$(find_ref "$SNAP" 'vapor\.dispatch\.input|Dispatch a task')"
if [[ -z "$INPUT_REF" ]]; then
  echo "error: could not locate dispatch input" >&2
  exit 1
fi
ad set-value "$INPUT_REF" "Verify Home dogfood dispatch"
sleep 0.3
SNAP_READY="$(ad snapshot --app Vapor -i --compact)"
SEND_REF="$(find_ref "$SNAP_READY" 'vapor\.dispatch\.send')"
if [[ -z "$SEND_REF" ]]; then
  echo "error: dispatch action did not appear after entering the prompt" >&2
  exit 1
fi
ad click "$SEND_REF"
sleep 0.6

SNAP_DISPATCHED="$(ad snapshot --app Vapor -i --compact)"
echo "$SNAP_DISPATCHED" >"$OUT_DIR/02-dispatched.snapshot.txt"
VIEW_WORK_REF="$(find_ref "$SNAP_DISPATCHED" 'vapor\.home\.viewWork|View work')"
if [[ -z "$VIEW_WORK_REF" ]]; then
  echo "error: active work summary did not appear after dispatch" >&2
  exit 1
fi
ad screenshot --app Vapor "$OUT_DIR/02-dispatched.png"

echo "==> Jumping from account usage to active work..."
ad click "$VIEW_WORK_REF"
sleep 0.4
SNAP_WORK="$(ad snapshot --app Vapor -i --compact)"
echo "$SNAP_WORK" >"$OUT_DIR/02-work.snapshot.txt"
TASK_REF="$(find_ref "$SNAP_WORK" 'vapor\.task\.')"
if [[ -z "$TASK_REF" ]] || ! echo "$SNAP_WORK" | grep -qi "dogfood"; then
  echo "error: dispatched task missing after View work" >&2
  exit 1
fi
ad is "$TASK_REF" --property visible | python3 -c '
import json, sys
def visibility(value):
    if isinstance(value, bool):
        return value
    if isinstance(value, dict):
        for key in ("visible", "value", "result", "data"):
            if key in value:
                result = visibility(value[key])
                if result is not None:
                    return result
    return None
if visibility(json.load(sys.stdin)) is not True:
    sys.exit("error: View work did not reveal a task row")
'
ad screenshot --app Vapor "$OUT_DIR/02-work.png"
HOME_REF="$(find_ref "$SNAP_WORK" 'vapor\.tab\.home|Home')"
if [[ -z "$HOME_REF" ]]; then
  echo "error: Home tab missing after View work" >&2
  exit 1
fi
ad click "$HOME_REF"
sleep 0.4
ad screenshot --app Vapor "$OUT_DIR/02-return-home.png"

echo "==> Closing 1 browser tab on Home..."
SNAP_POOL="$(ad snapshot --app Vapor -i --compact)"
echo "$SNAP_POOL" >"$OUT_DIR/03-home-browser.snapshot.txt"
CLOSE_TAB_REF="$(find_ref "$SNAP_POOL" 'vapor\.browser\.closeTab\.|Close tab')"
if [[ -n "$CLOSE_TAB_REF" ]]; then
  ad scroll-to "$CLOSE_TAB_REF"
  SNAP_POOL="$(ad snapshot --app Vapor -i --compact)"
  CLOSE_TAB_REF="$(find_ref "$SNAP_POOL" 'vapor\.browser\.closeTab\.|Close tab')"
  ad click "$CLOSE_TAB_REF"
  sleep 0.5
fi
ad screenshot --app Vapor "$OUT_DIR/03-home-browser.png"

echo "==> Switching to Activity tab..."
SNAP_POOL_AFTER="$(ad snapshot --app Vapor -i --compact)"
ACTIVITY_TAB_REF="$(find_ref "$SNAP_POOL_AFTER" 'vapor\.tab\.activity|Activity')"
if [[ -z "$ACTIVITY_TAB_REF" ]]; then
  echo "error: could not locate Activity tab" >&2
  exit 1
fi
ad click "$ACTIVITY_TAB_REF"
sleep 0.4
ad screenshot --app Vapor "$OUT_DIR/04-activity.png"

echo "==> Opening Add Account view..."
SNAP_ACTIVITY="$(ad snapshot --app Vapor -i --compact)"
ADD_REF="$(find_ref "$SNAP_ACTIVITY" 'vapor\.header\.addAccount|Add account')"
if [[ -n "$ADD_REF" ]]; then
  ad click "$ADD_REF"
  sleep 0.4
  ad screenshot --app Vapor "$OUT_DIR/05-add-account.png"
  SNAP_ADD="$(ad snapshot --app Vapor -i --compact)"
  BACK_REF="$(find_ref "$SNAP_ADD" 'vapor\.addAccount\.back|Back')"
  if [[ -n "$BACK_REF" ]]; then
    ad click "$BACK_REF"
    sleep 0.3
  fi
fi

echo "==> Opening Settings view..."
SNAP_BACK="$(ad snapshot --app Vapor -i --compact)"
SETTINGS_REF="$(find_ref "$SNAP_BACK" 'vapor\.header\.settings|Settings')"
if [[ -n "$SETTINGS_REF" ]]; then
  ad click "$SETTINGS_REF"
  sleep 0.4
  ad screenshot --app Vapor "$OUT_DIR/06-settings.png"
fi

echo "==> Triggering SIGUSR1 diagnostics snapshot..."
kill -USR1 "$APP_PID"
for _ in $(seq 1 20); do
  if [[ -s "$STATE_PATH" ]]; then
    break
  fi
  sleep 0.15
done

if [[ ! -s "$STATE_PATH" ]]; then
  echo "error: $STATE_PATH was not written after SIGUSR1" >&2
  exit 1
fi

python3 -m json.tool "$STATE_PATH" >/dev/null
echo "==> Dogfood UI run complete! Artifacts written to $OUT_DIR"
