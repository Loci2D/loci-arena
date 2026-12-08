#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GAME_LOVE="${1:-${GAME_LOVE:-$ROOT_DIR/dist/game.love}}"
OUT_DIR="${2:-${OUT_DIR:-$ROOT_DIR/dist/release}}"
APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/client/version.txt")}"
PB_SRC_DIR="${PB_SRC_DIR:-$ROOT_DIR/client/loci2d/lib/src}"
CACHE_DIR="${CACHE_DIR:-$ROOT_DIR/dist/.cache}"
LOVE_VERSION="${LOVE_VERSION:-11.5}"

LOVE_APPIMAGE_URL="https://github.com/love2d/love/releases/download/${LOVE_VERSION}/love-${LOVE_VERSION}-x86_64.AppImage"
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
ICON_PNG="$ROOT_DIR/client/assets/ui/hud/connect_logo_emblem.png"

if [ ! -f "$GAME_LOVE" ]; then
    echo "-> $GAME_LOVE nao encontrado. Gerando via scripts/package_love.sh..."
    APP_VERSION="$APP_VERSION" "$ROOT_DIR/scripts/package_love.sh" "$GAME_LOVE"
fi

if [ ! -f "$PB_SRC_DIR/pb.c" ]; then
    echo "::error::pb.c nao encontrado em $PB_SRC_DIR" >&2
    exit 1
fi

if [ ! -f "$ICON_PNG" ]; then
    echo "::error::Icone nao encontrado em $ICON_PNG" >&2
    exit 1
fi

if ! command -v gcc >/dev/null 2>&1; then
    echo "::error::gcc necessario para compilar pb.so" >&2
    exit 1
fi

mkdir -p "$OUT_DIR" "$CACHE_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
GAME_LOVE="$(cd "$(dirname "$GAME_LOVE")" && pwd)/$(basename "$GAME_LOVE")"
OUT_FILE="$OUT_DIR/loci-arena-${APP_VERSION}-linux-x86_64.AppImage"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# 1. Compilar pb.so com -std=c99 para evitar simbolos GLIBC_2.38+ (__isoc23_strtol)
INC_DIR="$PB_SRC_DIR/include"
if [ ! -d "$INC_DIR" ]; then
    INC_DIR="/usr/include/lua5.1"
fi

echo "-> Compilando pb.so (C99) a partir de $PB_SRC_DIR..."
gcc -O2 -std=c99 -shared -fPIC -I"$INC_DIR" "$PB_SRC_DIR/pb.c" -o "$WORK_DIR/pb.so"

if nm -D --with-symbol-versions "$WORK_DIR/pb.so" | grep -E 'GLIBC_2\.(2[0-9]|3[0-9])'; then
    echo "::error::pb.so contem simbolos GLIBC >= 2.20, comprometendo compatibilidade do AppImage." >&2
    exit 1
fi

# 2. Baixar Love2D AppImage e appimagetool (com cache)
LOVE_APPIMAGE="$CACHE_DIR/love-${LOVE_VERSION}-x86_64.AppImage"
if [ ! -f "$LOVE_APPIMAGE" ]; then
    echo "-> Baixando Love2D ${LOVE_VERSION} AppImage..."
    curl -fSL "$LOVE_APPIMAGE_URL" -o "$LOVE_APPIMAGE.tmp"
    mv "$LOVE_APPIMAGE.tmp" "$LOVE_APPIMAGE"
fi
chmod +x "$LOVE_APPIMAGE"

APPIMAGETOOL="$CACHE_DIR/appimagetool-x86_64.AppImage"
if [ ! -f "$APPIMAGETOOL" ]; then
    echo "-> Baixando appimagetool..."
    curl -fSL "$APPIMAGETOOL_URL" -o "$APPIMAGETOOL.tmp"
    mv "$APPIMAGETOOL.tmp" "$APPIMAGETOOL"
fi
chmod +x "$APPIMAGETOOL"

# 3. Extrair Love2D AppImage e injetar game.love, pb.so, AppRun e metadata
echo "-> Extraindo Love2D AppImage..."
(
    cd "$WORK_DIR"
    APPIMAGE_EXTRACT_AND_RUN=1 "$LOVE_APPIMAGE" --appimage-extract >/dev/null
)

APPDIR="$WORK_DIR/squashfs-root"
cp "$GAME_LOVE" "$APPDIR/game.love"
mkdir -p "$APPDIR/lib/lua/5.1"
cp "$WORK_DIR/pb.so" "$APPDIR/lib/lua/5.1/pb.so"

cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh

if [ -z "$APPDIR" ]; then
    APPDIR="$(dirname "$(readlink -f "$0")")"
fi

export LD_LIBRARY_PATH="$APPDIR/lib/:$LD_LIBRARY_PATH"

if [ -z "$XDG_DATA_DIRS" ]; then
    XDG_DATA_DIRS="/usr/local/share/:/usr/share/"
fi
export XDG_DATA_DIRS="$APPDIR/share/:$XDG_DATA_DIRS"

if [ -z "$LUA_PATH" ]; then
    LUA_PATH=";"
fi
export LUA_PATH="$APPDIR/share/luajit-2.1.0-beta3/?.lua;$APPDIR/share/lua/5.1/?.lua;$LUA_PATH"

if [ -z "$LUA_CPATH" ]; then
    LUA_CPATH=";"
fi
export LUA_CPATH="$APPDIR/lib/lua/5.1/?.so;$LUA_CPATH"

exec "$APPDIR/bin/love" --fused "$APPDIR/game.love" "$@"
EOF
chmod +x "$APPDIR/AppRun"

rm -f "$APPDIR/love.desktop" "$APPDIR/share/applications/love.desktop" "$APPDIR/love.svg" "$APPDIR/.DirIcon"

cp "$ICON_PNG" "$APPDIR/loci-arena.png"
cp "$ICON_PNG" "$APPDIR/.DirIcon"
mkdir -p "$APPDIR/share/icons/hicolor/192x192/apps"
cp "$ICON_PNG" "$APPDIR/share/icons/hicolor/192x192/apps/loci-arena.png"

mkdir -p "$APPDIR/share/applications"
cat > "$APPDIR/loci-arena.desktop" <<'EOF'
[Desktop Entry]
Name=Loci Arena
Comment=2D Multiplayer Arena Game
Exec=loci-arena
Icon=loci-arena
Type=Application
Categories=Game;ActionGame;
Terminal=false
EOF
cp "$APPDIR/loci-arena.desktop" "$APPDIR/share/applications/loci-arena.desktop"

# 4. Reempacotar AppImage
echo "-> Empacotando $OUT_FILE..."
rm -f "$OUT_FILE"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL" --no-appstream "$APPDIR" "$OUT_FILE"
chmod +x "$OUT_FILE"

echo "[OK] AppImage gerado em: $OUT_FILE ($(du -h "$OUT_FILE" | cut -f1))"
