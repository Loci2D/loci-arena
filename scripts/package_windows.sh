#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REQUIRE_INSTALLER=false
POSITIONAL=()

for arg in "$@"; do
    case "$arg" in
        --require-installer)
            REQUIRE_INSTALLER=true
            ;;
        *)
            POSITIONAL+=("$arg")
            ;;
    esac
done

GAME_LOVE="${POSITIONAL[0]:-${GAME_LOVE:-$ROOT_DIR/dist/game.love}}"
OUT_DIR="${POSITIONAL[1]:-${OUT_DIR:-$ROOT_DIR/dist/release}}"
APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/client/version.txt")}"
PB_DLL="${PB_DLL:-$ROOT_DIR/client/loci2d/lib/pb.dll}"
CACHE_DIR="${CACHE_DIR:-$ROOT_DIR/dist/.cache}"
LOVE_VERSION="${LOVE_VERSION:-11.5}"

LOVE_WIN64_URL="https://github.com/love2d/love/releases/download/${LOVE_VERSION}/love-${LOVE_VERSION}-win64.zip"
ICON_PNG="$ROOT_DIR/client/assets/ui/hud/connect_logo_emblem.png"

if [ ! -f "$GAME_LOVE" ]; then
    echo "-> $GAME_LOVE nao encontrado. Gerando via scripts/package_love.sh..."
    APP_VERSION="$APP_VERSION" "$ROOT_DIR/scripts/package_love.sh" "$GAME_LOVE"
fi

if [ ! -f "$PB_DLL" ]; then
    echo "::error::pb.dll nao encontrado em $PB_DLL" >&2
    exit 1
fi

if [ ! -f "$ICON_PNG" ]; then
    echo "::error::Icone nao encontrado em $ICON_PNG" >&2
    exit 1
fi

mkdir -p "$OUT_DIR" "$CACHE_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
GAME_LOVE="$(cd "$(dirname "$GAME_LOVE")" && pwd)/$(basename "$GAME_LOVE")"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# 1. Baixar Love2D win64 (com cache)
LOVE_ZIP="$CACHE_DIR/love-${LOVE_VERSION}-win64.zip"
if [ ! -f "$LOVE_ZIP" ]; then
    echo "-> Baixando Love2D ${LOVE_VERSION} win64..."
    curl -fSL "$LOVE_WIN64_URL" -o "$LOVE_ZIP.tmp"
    mv "$LOVE_ZIP.tmp" "$LOVE_ZIP"
fi

unzip -q "$LOVE_ZIP" -d "$WORK_DIR/love-extract"
LOVE_DIR="$WORK_DIR/love-extract/love-${LOVE_VERSION}-win64"
if [ ! -d "$LOVE_DIR" ]; then
    LOVE_DIR="$(find "$WORK_DIR/love-extract" -mindepth 1 -maxdepth 1 -type d | head -n1)"
fi

# 2. Montar staging desktop Windows
STAGE_DIR="$WORK_DIR/stage"
mkdir -p "$STAGE_DIR"

echo "-> Fundindo LociArena.exe (love.exe + game.love)..."
cat "$LOVE_DIR/love.exe" "$GAME_LOVE" > "$STAGE_DIR/LociArena.exe"

for dll in love.dll lua51.dll SDL2.dll OpenAL32.dll mpg123.dll msvcp120.dll msvcr120.dll license.txt; do
    cp "$LOVE_DIR/$dll" "$STAGE_DIR/$dll"
done
cp "$PB_DLL" "$STAGE_DIR/pb.dll"

# 3. Gerar loci-arena.ico compativel com NSIS (BMP/DIB)
echo "-> Gerando loci-arena.ico..."
if python3 -c "import PIL" >/dev/null 2>&1; then
    python3 - "$ICON_PNG" "$STAGE_DIR/loci-arena.ico" <<'PY'
import sys
from PIL import Image

src, dst = sys.argv[1], sys.argv[2]
img = Image.open(src).convert("RGBA")
sizes = [(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
try:
    img.save(dst, format="ICO", bitmap_format="bmp", sizes=sizes)
except TypeError:
    # Pillow older than 9.1 does not support bitmap_format; avoid >128 PNG frames for NSIS
    img.save(dst, format="ICO", sizes=[(16, 16), (32, 32), (48, 48), (64, 64), (128, 128)])
PY
elif command -v convert >/dev/null 2>&1; then
    convert "$ICON_PNG" -define icon:auto-resize=256,128,64,48,32,16 "$STAGE_DIR/loci-arena.ico"
else
    echo "::error::Pillow (python3-pil) ou ImageMagick (convert) necessario para gerar loci-arena.ico" >&2
    exit 1
fi

# 4. Empacotar ZIP portatil
PORTABLE_ZIP="$OUT_DIR/loci-arena-${APP_VERSION}-win64-portable.zip"
rm -f "$PORTABLE_ZIP"
mkdir -p "$WORK_DIR/zip-root"
ln -s "$STAGE_DIR" "$WORK_DIR/zip-root/loci-arena-${APP_VERSION}-win64"
(
    cd "$WORK_DIR/zip-root"
    zip -9 -q -r "$PORTABLE_ZIP" "loci-arena-${APP_VERSION}-win64"
)
echo "[OK] ZIP portatil Windows gerado em: $PORTABLE_ZIP ($(du -h "$PORTABLE_ZIP" | cut -f1))"

# 5. Gerar instalador NSIS (.exe)
BASE_XYZ="$(echo "$APP_VERSION" | sed -E 's/^([0-9]+\.[0-9]+\.[0-9]+).*/\1/')"
VI_VERSION="${BASE_XYZ}.0"
INSTALLER_EXE="$OUT_DIR/loci-arena-${APP_VERSION}-win64-setup.exe"

if command -v makensis >/dev/null 2>&1; then
    rm -f "$INSTALLER_EXE"
    echo "-> Compilando instalador NSIS $INSTALLER_EXE..."
    makensis -V2 \
        -DAPP_VERSION="$APP_VERSION" \
        -DVI_VERSION="$VI_VERSION" \
        -DSTAGE_DIR="$STAGE_DIR" \
        -DICON_FILE="$STAGE_DIR/loci-arena.ico" \
        -DOUT_FILE="$INSTALLER_EXE" \
        "$ROOT_DIR/packaging/windows/installer.nsi"
    echo "[OK] Instalador Windows NSIS gerado em: $INSTALLER_EXE ($(du -h "$INSTALLER_EXE" | cut -f1))"
else
    if [ "$REQUIRE_INSTALLER" = true ]; then
        echo "::error::makensis nao encontrado e --require-installer foi especificado." >&2
        exit 1
    fi
    echo "-> Aviso: makensis nao instalado; pulando geracao de $INSTALLER_EXE (ZIP portatil gerado com sucesso)."
fi
