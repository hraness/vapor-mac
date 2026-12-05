#!/usr/bin/env bash
# Code-enforced repo hygiene, supply-chain pinning, and VaporMacCore purity gate.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

python3 - <<'PY'
import pathlib, re, sys

root = pathlib.Path(".")
errors = []

# 1. All GitHub Actions workflows must declare permissions and SHA-pin all external uses:
for wf in sorted(root.glob(".github/workflows/*.y*ml")):
    text = wf.read_text(encoding="utf-8")
    if not re.search(r"(?m)^permissions:\s*$", text):
        errors.append(f"{wf}: missing top-level `permissions:` block")
    for idx, line in enumerate(text.splitlines(), 1):
        m = re.match(r"^\s*-?\s*uses:\s*([^\s#]+)", line)
        if m:
            ref = m.group(1)
            if ref.startswith("./") or ref.startswith("hraness/.github/"):
                continue
            if not re.search(r"@[0-9a-f]{40}$", ref):
                errors.append(f"{wf}:{idx}: action `{ref}` is not pinned to a 40-char commit SHA")

# 2. VaporMacCore must stay pure (no SwiftUI, AppKit, or Sparkle imports — must build on Linux)
forbidden_imports = re.compile(r"(?m)^\s*import\s+(SwiftUI|AppKit|Sparkle|Cocoa)\b")
for swift_file in sorted((root / "Sources" / "VaporMacCore").rglob("*.swift")):
    text = swift_file.read_text(encoding="utf-8")
    m = forbidden_imports.search(text)
    if m:
        errors.append(f"{swift_file}: forbidden UI/macOS import `{m.group(1)}` in pure VaporMacCore")

# 3. No hardcoded personal macOS home paths in Sources/
for swift_file in sorted((root / "Sources").rglob("*.swift")):
    text = swift_file.read_text(encoding="utf-8")
    if "/Users/" in text:
        errors.append(f"{swift_file}: contains hardcoded `/Users/` path")

if errors:
    print("verify-repo FAILED:", file=sys.stderr)
    for err in errors:
        print(f"  - {err}", file=sys.stderr)
    sys.exit(1)

print("verify-repo OK (workflows SHA-pinned with permissions; VaporMacCore pure; no personal paths).")
PY

python3 scripts/test-browser-helper.py
python3 scripts/test-stage-browser-release.py
python3 scripts/stage-browser-release.py --pin Resources/Builtins/browser-release.json --check-pin
