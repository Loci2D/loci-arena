#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLIENT_DIR="$ROOT_DIR/client"
RAW_OUT="${1:-$ROOT_DIR/dist/game.love}"
DEFAULT_VER="$(cat "$ROOT_DIR/VERSION" 2>/dev/null | tr -d '[:space:]' || echo "0.3.2")"
BUILD_VERSION="${2:-${APP_VERSION:-$DEFAULT_VER}}"
BUILD_VERSION="${BUILD_VERSION#v}"

mkdir -p "$(dirname "$RAW_OUT")"
OUT_DIR="$(cd "$(dirname "$RAW_OUT")" && pwd)"
OUT_NAME="$(basename "$RAW_OUT")"
OUT_FILE="$OUT_DIR/$OUT_NAME"

if [ ! -d "$CLIENT_DIR/loci2d" ]; then
    echo "-> client/loci2d nao encontrado. Executando setup_sdk.sh --download..."
    "$ROOT_DIR/scripts/setup_sdk.sh" --download
fi

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

# Copy client dereferencing symlinks (e.g. client/loci2d -> ../sdk-love2d)
cp -RL "$CLIENT_DIR" "$STAGE_DIR/client"

# Stamp canonical build version into packaged client/src/version.lua
if [ -f "$STAGE_DIR/client/src/version.lua" ]; then
    sed -i.bak "s|^Version\.EMBEDDED_VERSION = \".*\"|Version.EMBEDDED_VERSION = \"${BUILD_VERSION}\"|" "$STAGE_DIR/client/src/version.lua"
    rm -f "$STAGE_DIR/client/src/version.lua.bak"
fi

# Remove desktop-only binaries, backups, logs, docs and git metadata
rm -rf \
    "$STAGE_DIR/client/loci2d.bak" \
    "$STAGE_DIR/client/loci2d/.git" \
    "$STAGE_DIR/client/loci2d/.github" \
    "$STAGE_DIR/client/loci2d/docs" \
    "$STAGE_DIR/client/loci2d/examples" \
    "$STAGE_DIR/client/loci2d/logs" \
    "$STAGE_DIR/client/loci2d/test_sdk.lua" \
    "$STAGE_DIR/client/loci2d/lib/src"
find "$STAGE_DIR/client" -type f \( -name "*.so" -o -name "*.dll" -o -name "*.dylib" -o -name "*.log" -o -name ".DS_Store" \) -delete

mkdir -p "$OUT_DIR"
rm -f "$OUT_FILE"

(
    cd "$STAGE_DIR/client"
    zip -9 -q -r "$OUT_FILE" .
)

if command -v sha256sum >/dev/null 2>&1; then
    LOVE_SHA256="$(sha256sum "$OUT_FILE" | awk '{print $1}')"
else
    LOVE_SHA256="$(shasum -a 256 "$OUT_FILE" | awk '{print $1}')"
fi
LOVE_SIZE="$(wc -c < "$OUT_FILE" | tr -d '[:space:]')"

BASE_URL="${PACKAGE_BASE_URL:-}"
if [ -n "$BASE_URL" ]; then
    LOVE_URL="${BASE_URL%/}/$OUT_NAME"
else
    LOVE_URL="$OUT_NAME"
fi

APK_URL_FIELD=""
if [ -n "${PACKAGE_APK_URL:-}" ]; then
    APK_URL_FIELD="$(printf ',\n  "apk_url": "%s"' "$PACKAGE_APK_URL")"
fi

RELEASE_NOTES_ESCAPED="$(printf '%s' "${RELEASE_NOTES:-Pacote Love2D Loci Arena v${BUILD_VERSION}}" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' ')"
MANIFEST_OUT="${MANIFEST_PATH:-$OUT_DIR/version.json}"

cat > "$MANIFEST_OUT" <<EOF
{
  "version": "${BUILD_VERSION}",
  "url": "${LOVE_URL}",
  "sha256": "${LOVE_SHA256}",
  "size": ${LOVE_SIZE},
  "min_native_abi": 1,
  "notes": "${RELEASE_NOTES_ESCAPED}"${APK_URL_FIELD}
}
EOF

echo "[OK] Pacote Love2D v${BUILD_VERSION} gerado em: $OUT_FILE ($(du -h "$OUT_FILE" | cut -f1))"
echo "[OK] Manifesto version.json gerado em: $MANIFEST_OUT (SHA-256: ${LOVE_SHA256:0:16}...)"
