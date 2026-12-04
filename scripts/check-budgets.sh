#!/usr/bin/env bash
# Code-enforced test-time budget gate for hraness/vapor-mac.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
START_MS="$(python3 -c 'import time; print(int(time.time()*1000))')"
swift test --package-path "$ROOT_DIR" --filter VaporMacCoreTests
END_MS="$(python3 -c 'import time; print(int(time.time()*1000))')"
ELAPSED_MS=$((END_MS - START_MS))

python3 - "$ROOT_DIR/budgets.json" "$ELAPSED_MS" <<'PY'
import json, os, sys
cfg = json.load(open(sys.argv[1]))
elapsed = int(sys.argv[2])
spec = cfg["budgets"]["core_test_ms"]
mx, goal = spec["max"], spec["goal"]
ok = elapsed <= mx
headroom = (mx - elapsed) / mx
status = "FAIL" if not ok else ("RATCHET" if headroom >= cfg.get("ratchetHeadroomRatio", 0.2) else "OK")
md = "\n".join([
    "### Performance & Test Budgets (`vapor-mac`)",
    "",
    "| Metric | Actual | Max Budget | Burn-Down Goal | Status |",
    "| :--- | ---: | ---: | ---: | :---: |",
    f"| `core_test_ms` | **{elapsed} ms** | {mx} ms | {goal} ms | {status} |",
    "",
])
print(md)
if os.environ.get("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
        f.write(md + "\n")
if not ok:
    sys.exit(1)
PY
