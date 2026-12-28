#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OS_NAME="$(uname -s)"
FORMAT=""
POSITIONAL=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --format)
            FORMAT="${2:-}"
            shift 2
            ;;
        --format=*)
            FORMAT="${1#*=}"
            shift
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

if [ -z "$FORMAT" ]; then
    if [ "$OS_NAME" = "Darwin" ]; then
        FORMAT="dmg"
    else
        FORMAT="zip"
    fi
fi

if [ "$FORMAT" != "zip" ] && [ "$FORMAT" != "dmg" ]; then
    echo "::error::Formato invalido '$FORMAT'. Use 'zip' ou 'dmg'." >&2
    exit 1
fi

if [ "$FORMAT" = "dmg" ] && [ "$OS_NAME" != "Darwin" ]; then
    echo "::error::O formato 'dmg' requer macOS (Darwin). Use '--format zip' no Linux." >&2
    exit 1
fi

GAME_LOVE="${POSITIONAL[0]:-${GAME_LOVE:-$ROOT_DIR/dist/game.love}}"
OUT_DIR="${POSITIONAL[1]:-${OUT_DIR:-$ROOT_DIR/dist/release}}"
APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/client/version.txt")}"
BUILD_NUMBER="${BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}"
PB_DYLIB="${PB_DYLIB:-$ROOT_DIR/client/loci2d/lib/pb.dylib}"
CACHE_DIR="${CACHE_DIR:-$ROOT_DIR/dist/.cache}"
LOVE_VERSION="${LOVE_VERSION:-11.5}"

LOVE_MACOS_URL="https://github.com/love2d/love/releases/download/${LOVE_VERSION}/love-${LOVE_VERSION}-macos.zip"
ICON_PNG="$ROOT_DIR/client/assets/ui/hud/connect_logo_emblem.png"
MACOS_README="$ROOT_DIR/packaging/macos/README-macOS.txt"

for tool in curl python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "::error::Ferramenta obrigatoria ausente: $tool" >&2
        exit 1
    fi
done

if [ "$OS_NAME" = "Darwin" ]; then
    for tool in ditto sips iconutil plutil codesign; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            echo "::error::Ferramenta macOS obrigatoria ausente: $tool" >&2
            exit 1
        fi
    done
    if [ "$FORMAT" = "dmg" ] && ! command -v hdiutil >/dev/null 2>&1; then
        echo "::error::Ferramenta macOS obrigatoria ausente: hdiutil" >&2
        exit 1
    fi
    if [ "$FORMAT" = "zip" ] && ! command -v zip >/dev/null 2>&1; then
        echo "::error::Ferramenta obrigatoria ausente: zip" >&2
        exit 1
    fi
else
    for tool in unzip zip; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            echo "::error::Ferramenta obrigatoria ausente: $tool" >&2
            exit 1
        fi
    done
    if ! python3 -c "import PIL" >/dev/null 2>&1; then
        echo "::error::Pillow (python3-pil) necessario para gerar LociArena.icns no Linux." >&2
        exit 1
    fi
fi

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

if [ ! -f "$MACOS_README" ]; then
    echo "::error::README macOS nao encontrado em $MACOS_README" >&2
    exit 1
fi

mkdir -p "$OUT_DIR" "$CACHE_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
GAME_LOVE="$(cd "$(dirname "$GAME_LOVE")" && pwd)/$(basename "$GAME_LOVE")"
OUT_FILE="$OUT_DIR/loci-arena-${APP_VERSION}-macos-universal.${FORMAT}"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# 1. Baixar love-macos.zip (com cache) e extrair preservando symlinks dos frameworks
LOVE_ZIP="$CACHE_DIR/love-${LOVE_VERSION}-macos.zip"
if [ ! -f "$LOVE_ZIP" ]; then
    echo "-> Baixando Love2D ${LOVE_VERSION} macOS..."
    curl -fSL "$LOVE_MACOS_URL" -o "$LOVE_ZIP.tmp"
    mv "$LOVE_ZIP.tmp" "$LOVE_ZIP"
fi

mkdir -p "$WORK_DIR/extract" "$WORK_DIR/stage"
if [ "$OS_NAME" = "Darwin" ]; then
    ditto -x -k "$LOVE_ZIP" "$WORK_DIR/extract"
else
    unzip -q "$LOVE_ZIP" -d "$WORK_DIR/extract"
fi

APP_BUNDLE="$WORK_DIR/stage/Loci Arena.app"
mv "$WORK_DIR/extract/love.app" "$APP_BUNDLE"

# 2. Injetar game.love e pb.dylib e garantir bit executavel
cp "$GAME_LOVE" "$APP_BUNDLE/Contents/Resources/game.love"
cp "$PB_DYLIB" "$APP_BUNDLE/Contents/Frameworks/pb.dylib"
chmod +x "$APP_BUNDLE/Contents/MacOS/love"

# 3. Gerar LociArena.icns e remover Assets.car/icones padrao do Love2D
if [ "$OS_NAME" = "Darwin" ] && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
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
else
    python3 - "$ICON_PNG" "$APP_BUNDLE/Contents/Resources/LociArena.icns" <<'PY'
import sys
from PIL import Image

src, dst = sys.argv[1], sys.argv[2]
img = Image.open(src).convert("RGBA")
resample = getattr(Image, "Resampling", Image).LANCZOS
img_512 = img.resize((512, 512), resample)
img_512.save(dst, format="ICNS", sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512)])
PY
fi

rm -f \
    "$APP_BUNDLE/Contents/Resources/Assets.car" \
    "$APP_BUNDLE/Contents/Resources/OS X AppIcon.icns" \
    "$APP_BUNDLE/Contents/Resources/GameIcon.icns"

# 4. Atualizar e validar Info.plist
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

if [ "$OS_NAME" = "Darwin" ]; then
    plutil -lint "$APP_BUNDLE/Contents/Info.plist"
else
    python3 - "$APP_BUNDLE/Contents/Info.plist" "$APP_VERSION" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as f:
    data = plistlib.load(f)

assert data["CFBundleIdentifier"] == "org.loci2d.arena"
assert data["CFBundleShortVersionString"] == sys.argv[2]
assert data["CFBundleIconFile"] == "LociArena"
assert "CFBundleIconName" not in data
PY
fi

# 5. Validar Mach-O Universal (x86_64 + arm64) e assinatura arm64
python3 - "$APP_BUNDLE/Contents/MacOS/love" "$APP_BUNDLE/Contents/Frameworks/pb.dylib" <<'PY'
import struct
import sys

def check_universal_macho(path):
    with open(path, "rb") as f:
        data = f.read()
    magic = struct.unpack(">I", data[:4])[0]
    assert magic == 0xcafebabe, f"{path}: esperado FAT Mach-O (0xcafebabe), obtido {hex(magic)}"
    nfat = struct.unpack(">I", data[4:8])[0]
    archs = {}
    for i in range(nfat):
        cputype, _, offset, _, _ = struct.unpack(">IIIII", data[8 + i * 20 : 28 + i * 20])
        ncmds = struct.unpack("<I", data[offset + 16 : offset + 20])[0]
        pos = offset + 32
        has_sig = False
        for _ in range(ncmds):
            cmd, cmdsize = struct.unpack("<II", data[pos : pos + 8])
            if cmd == 0x1d:  # LC_CODE_SIGNATURE
                has_sig = True
            pos += cmdsize
        archs[cputype] = has_sig
    assert 0x01000007 in archs, f"{path}: slice x86_64 ausente"
    assert 0x0100000c in archs, f"{path}: slice arm64 ausente"
    assert archs[0x0100000c], f"{path}: slice arm64 sem LC_CODE_SIGNATURE"

for p in sys.argv[1:]:
    check_universal_macho(p)
PY

if [ "$OS_NAME" = "Darwin" ]; then
    codesign --force --sign - "$APP_BUNDLE/Contents/Frameworks/pb.dylib"
    codesign --force --deep --sign - "$APP_BUNDLE"
    codesign --verify --deep --strict "$APP_BUNDLE"
fi

# 6. Incluir README e empacotar DMG (Darwin) ou ZIP preservando symlinks (-y)
cp "$MACOS_README" "$WORK_DIR/stage/README-macOS.txt"

rm -f "$OUT_FILE"
if [ "$FORMAT" = "dmg" ]; then
    ln -s /Applications "$WORK_DIR/stage/Applications"
    hdiutil create \
        -volname "Loci Arena ${APP_VERSION}" \
        -srcfolder "$WORK_DIR/stage" \
        -ov \
        -format UDZO \
        "$OUT_FILE"
    hdiutil verify "$OUT_FILE"
    echo "[OK] DMG macOS Universal gerado em: $OUT_FILE ($(du -h "$OUT_FILE" | cut -f1))"
else
    (
        cd "$WORK_DIR/stage"
        zip -9 -y -q -r "$OUT_FILE" "Loci Arena.app" "README-macOS.txt"
    )
    echo "[OK] ZIP macOS Universal gerado em: $OUT_FILE ($(du -h "$OUT_FILE" | cut -f1))"
fi
