#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GAME_LOVE="${1:-${GAME_LOVE:-$ROOT_DIR/dist/game.love}}"
OUT_DIR="${2:-${OUT_DIR:-$ROOT_DIR/dist/release}}"
APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/client/version.txt")}"
BUILD_NUMBER="${BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}"
PB_DYLIB="${PB_DYLIB:-$ROOT_DIR/client/loci2d/lib/pb.dylib}"
CACHE_DIR="${CACHE_DIR:-$ROOT_DIR/dist/.cache}"
LOVE_VERSION="${LOVE_VERSION:-11.5}"

LOVE_MACOS_URL="https://github.com/love2d/love/releases/download/${LOVE_VERSION}/love-${LOVE_VERSION}-macos.zip"
ICON_PNG="$ROOT_DIR/client/assets/ui/hud/connect_logo_emblem.png"

if [ "$(uname -s)" != "Darwin" ]; then
    echo "::error::package_macos.sh deve ser executado no macOS (Darwin)." >&2
    exit 1
fi

for tool in ditto sips iconutil plutil codesign hdiutil curl python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "::error::Ferramenta macOS obrigatoria ausente: $tool" >&2
        exit 1
    fi
done

if [ ! -f "$GAME_LOVE" ]; then
    echo "-> $GAME_LOVE nao encontrado. Gerando via scripts/package_love.sh..."
    APP_VERSION="$APP_VERSION" "$ROOT_DIR/scripts/package_love.sh" "$GAME_LOVE"
fi

if [ ! -s "$PB_DYLIB" ]; then
    echo "::error::pb.dylib nao encontrado ou vazio em $PB_DYLIB" >&2
    exit 1
fi

if [ ! -f "$ICON_PNG" ]; then
    echo "::error::Icone nao encontrado em $ICON_PNG" >&2
    exit 1
fi

mkdir -p "$OUT_DIR" "$CACHE_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
GAME_LOVE="$(cd "$(dirname "$GAME_LOVE")" && pwd)/$(basename "$GAME_LOVE")"
OUT_FILE="$OUT_DIR/loci-arena-${APP_VERSION}-macos-universal.dmg"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# 1. Baixar love-macos.zip (com cache) e extrair com ditto para preservar symlinks dos frameworks
LOVE_ZIP="$CACHE_DIR/love-${LOVE_VERSION}-macos.zip"
if [ ! -f "$LOVE_ZIP" ]; then
    echo "-> Baixando Love2D ${LOVE_VERSION} macOS..."
    curl -fSL "$LOVE_MACOS_URL" -o "$LOVE_ZIP.tmp"
    mv "$LOVE_ZIP.tmp" "$LOVE_ZIP"
fi

ditto -x -k "$LOVE_ZIP" "$WORK_DIR/extract"
APP_BUNDLE="$WORK_DIR/dmg-root/Loci Arena.app"
mkdir -p "$WORK_DIR/dmg-root"
mv "$WORK_DIR/extract/love.app" "$APP_BUNDLE"

# 2. Injetar game.love e pb.dylib
cp "$GAME_LOVE" "$APP_BUNDLE/Contents/Resources/game.love"
cp "$PB_DYLIB" "$APP_BUNDLE/Contents/Frameworks/pb.dylib"

# 3. Gerar LociArena.icns e remover Assets.car/icones padrao do Love2D
ICONSET_DIR="$WORK_DIR/LociArena.iconset"
mkdir -p "$ICONSET_DIR"
sips -z 16 16     "$ICON_PNG" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
sips -z 32 32     "$ICON_PNG" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
sips -z 32 32     "$ICON_PNG" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
sips -z 64 64     "$ICON_PNG" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
sips -z 128 128   "$ICON_PNG" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
sips -z 256 256   "$ICON_PNG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "$ICON_PNG" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
sips -z 512 512   "$ICON_PNG" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "$ICON_PNG" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
sips -z 1024 1024 "$ICON_PNG" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/LociArena.icns"

rm -f \
    "$APP_BUNDLE/Contents/Resources/Assets.car" \
    "$APP_BUNDLE/Contents/Resources/OS X AppIcon.icns" \
    "$APP_BUNDLE/Contents/Resources/GameIcon.icns"

# 4. Atualizar Info.plist
python3 - "$APP_BUNDLE/Contents/Info.plist" "$APP_VERSION" "$BUILD_NUMBER" <<'PY'
import plistlib
import sys

plist_path, app_version, build_number = sys.argv[1], sys.argv[2], sys.argv[3]
with open(plist_path, "rb") as f:
    data = plistlib.load(f)

data["CFBundleIdentifier"] = "org.loci2d.arena"
data["CFBundleName"] = "Loci Arena"
data["CFBundleDisplayName"] = "Loci Arena"
data["CFBundleShortVersionString"] = app_version
data["CFBundleVersion"] = str(build_number)
data["CFBundleIconFile"] = "LociArena"
data["NSHumanReadableCopyright"] = "Loci Arena (Loci2D)"

for key in ("CFBundleIconName", "CFBundleDocumentTypes", "UTExportedTypeDeclarations"):
    data.pop(key, None)

with open(plist_path, "wb") as f:
    plistlib.dump(data, f)
PY
plutil -lint "$APP_BUNDLE/Contents/Info.plist"

# 5. Assinatura ad-hoc e verificacao
codesign --force --sign - "$APP_BUNDLE/Contents/Frameworks/pb.dylib"
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

# 6. Criar DMG comprimido (UDZO)
ln -s /Applications "$WORK_DIR/dmg-root/Applications"
rm -f "$OUT_FILE"
hdiutil create \
    -volname "Loci Arena ${APP_VERSION}" \
    -srcfolder "$WORK_DIR/dmg-root" \
    -ov \
    -format UDZO \
    "$OUT_FILE"
hdiutil verify "$OUT_FILE"

echo "[OK] DMG macOS Universal gerado em: $OUT_FILE ($(du -h "$OUT_FILE" | cut -f1))"
