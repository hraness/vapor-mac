#!/bin/sh
set -eu

REPO="vaportown/vapor-mac"
APP_NAME="Vapor.app"
APP_DIR="/Applications"
VERSION=""
WITH_VAPOR=0

usage() {
  cat <<'EOF'
Install Vapor for macOS from GitHub Releases.

Usage:
  curl -fsSL https://raw.githubusercontent.com/vaportown/vapor-mac/main/scripts/install.sh | sh
  sh install.sh [options]

Options:
  --app-dir <dir>   Install destination (default: /Applications, e.g. ~/Applications)
  --version <ver>   Install a specific version without leading 'v' (default: latest)
  --with-vapor      Also install the vapor + vapord CLI/daemon via vaportown/vapor
  -h, --help        Show this help
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --app-dir)
      APP_DIR="$2"
      shift 2
      ;;
    --version)
      VERSION="$2"
      shift 2
      ;;
    --with-vapor)
      WITH_VAPOR=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'error: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ]; then
  printf 'error: Vapor for macOS requires macOS.\n' >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT INT TERM

if [ -z "$VERSION" ]; then
  TAG="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" | sed -nE 's/.*"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' | head -n 1)"
  if [ -z "$TAG" ]; then
    printf 'error: could not determine latest release tag for %s\n' "$REPO" >&2
    exit 1
  fi
  VERSION="${TAG#v}"
else
  TAG="v${VERSION#v}"
  VERSION="${VERSION#v}"
fi

ARCHIVE="Vapor-${VERSION}-macos.zip"
BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"

printf 'Downloading %s...\n' "$ARCHIVE"
curl -fsSL "${BASE_URL}/${ARCHIVE}" -o "${TMP_DIR}/${ARCHIVE}"
curl -fsSL "${BASE_URL}/SHA256SUMS" -o "${TMP_DIR}/SHA256SUMS"

EXPECTED_SHA="$(awk -v f="$ARCHIVE" '$2 == f || $2 == ("*" f) { print $1; exit }' "${TMP_DIR}/SHA256SUMS")"
if [ -z "$EXPECTED_SHA" ]; then
  printf 'error: %s not listed in SHA256SUMS\n' "$ARCHIVE" >&2
  exit 1
fi

ACTUAL_SHA="$(shasum -a 256 "${TMP_DIR}/${ARCHIVE}" | awk '{ print $1 }')"
if [ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]; then
  printf 'error: SHA-256 mismatch for %s\n  expected: %s\n  actual:   %s\n' "$ARCHIVE" "$EXPECTED_SHA" "$ACTUAL_SHA" >&2
  exit 1
fi

printf 'Verified SHA-256 (%s)\n' "$ACTUAL_SHA"
ditto -x -k "${TMP_DIR}/${ARCHIVE}" "${TMP_DIR}/extracted"

if [ ! -d "${TMP_DIR}/extracted/${APP_NAME}" ]; then
  printf 'error: %s not found in archive\n' "$APP_NAME" >&2
  exit 1
fi

mkdir -p "$APP_DIR"
DEST="${APP_DIR%/}/${APP_NAME}"
if [ -d "$DEST" ]; then
  rm -rf "$DEST"
fi
ditto "${TMP_DIR}/extracted/${APP_NAME}" "$DEST"
printf 'Installed %s to %s\n' "$APP_NAME" "$DEST"

if [ "$WITH_VAPOR" -eq 1 ]; then
  printf 'Installing vapor + vapord...\n'
  curl -fsSL https://raw.githubusercontent.com/vaportown/vapor/main/scripts/install.sh | sh
fi
