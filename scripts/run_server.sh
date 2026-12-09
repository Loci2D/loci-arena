#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN_PATH="$ROOT_DIR/bin/loci2d"
DEFAULT_SCRIPTS_DIR="$ROOT_DIR/server/scripts"
BASE_ARENA_DIR="$DEFAULT_SCRIPTS_DIR/default_arena"
MAPS_DIR="$BASE_ARENA_DIR/core/maps"
OBSTACLES_DIR="$BASE_ARENA_DIR/data/maps"

discover_arenas() {
    local f
    for f in "$MAPS_DIR"/*.lua; do
        [ -f "$f" ] || continue
        basename "$f" .lua
    done | LC_ALL=C sort
}

print_usage() {
    local arenas
    arenas="$(discover_arenas | tr '\n' ' ' | sed 's/ *$//')"
    cat <<EOF
Loci Arena Server Wrapper

USO:
  ./scripts/run_server.sh [OPÇÕES DO WRAPPER] [OPÇÕES DO loci2d...]

OPÇÕES DO WRAPPER:
  --arena <id>       Seleciona a arena a partir das regras compartilhadas em default_arena
  --list-arenas      Lista as arenas disponíveis (${arenas:-nenhuma}) e sai
  --help, -h         Exibe esta ajuda e as opções da engine loci2d

VARIÁVEIS DE AMBIENTE:
  ARENA_MAP          Arena padrão caso --arena não seja informado (ex.: ARENA_MAP=mata_mata)
  BIND_ADDR          Endereço/porta do servidor (ex.: BIND_ADDR=0.0.0.0:8081)

EXEMPLOS:
  ./scripts/run_server.sh --list-arenas
  ./scripts/run_server.sh --arena mata_mata
  BIND_ADDR=0.0.0.0:8081 ./scripts/run_server.sh --arena mata_mata_grande

EOF
}

ensure_engine_binary() {
    local expected_ver installed_ver
    expected_ver="$(cat "$ROOT_DIR/.loci2d-version" 2>/dev/null | tr -d '[:space:]' || true)"
    installed_ver="$(cat "$ROOT_DIR/bin/loci2d.version" 2>/dev/null | tr -d '[:space:]' || true)"

    if [ ! -f "$BIN_PATH" ] || [ "$installed_ver" != "$expected_ver" ]; then
        echo "loci2d binary missing or outdated (${installed_ver:-none} != ${expected_ver}). Running setup..."
        "$ROOT_DIR/scripts/setup_engine.sh"
    fi
}

ARENA_ID=""
LIST_ONLY=false
SHOW_HELP=false
CUSTOM_SCRIPTS=false
MAP_FLAG_VAL=""
PASS_ARGS=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --arena)
            if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
                echo "[ERROR] --arena requer um identificador de mapa." >&2
                exit 1
            fi
            ARENA_ID="$2"
            shift 2
            ;;
        --arena=*)
            ARENA_ID="${1#--arena=}"
            if [ -z "$ARENA_ID" ]; then
                echo "[ERROR] --arena requer um identificador de mapa." >&2
                exit 1
            fi
            shift
            ;;
        --list-arenas)
            LIST_ONLY=true
            shift
            ;;
        --help|-h)
            SHOW_HELP=true
            shift
            ;;
        --scripts-dir)
            CUSTOM_SCRIPTS=true
            PASS_ARGS+=("$1")
            if [ "$#" -ge 2 ]; then
                PASS_ARGS+=("$2")
                shift 2
            else
                shift
            fi
            ;;
        --scripts-dir=*|--script-path=*)
            CUSTOM_SCRIPTS=true
            PASS_ARGS+=("$1")
            shift
            ;;
        --script-path)
            CUSTOM_SCRIPTS=true
            PASS_ARGS+=("$1")
            if [ "$#" -ge 2 ]; then
                PASS_ARGS+=("$2")
                shift 2
            else
                shift
            fi
            ;;
        --map)
            if [ "$#" -ge 2 ]; then
                MAP_FLAG_VAL="$2"
                PASS_ARGS+=("$1" "$2")
                shift 2
            else
                PASS_ARGS+=("$1")
                shift
            fi
            ;;
        --map=*)
            MAP_FLAG_VAL="${1#--map=}"
            PASS_ARGS+=("$1")
            shift
            ;;
        *)
            PASS_ARGS+=("$1")
            shift
            ;;
    esac
done

if [ "$LIST_ONLY" = true ]; then
    discover_arenas
    exit 0
fi

if [ "$SHOW_HELP" = true ]; then
    print_usage
    if [ -x "$BIN_PATH" ]; then
        "$BIN_PATH" --help
    fi
    exit 0
fi

# Se --scripts-dir / --script-path foram passados explicitamente, encaminha direto ao loci2d.
if [ "$CUSTOM_SCRIPTS" = false ]; then
    # Suporta --map <arena> como atalho quando não existe pasta server/scripts/<arena>/main.lua,
    # mas existe o mapa compartilhado em default_arena/core/maps/<arena>.lua.
    if [ -z "$ARENA_ID" ] && [ -n "$MAP_FLAG_VAL" ] \
        && [ ! -f "$DEFAULT_SCRIPTS_DIR/$MAP_FLAG_VAL/main.lua" ] \
        && [ -f "$MAPS_DIR/$MAP_FLAG_VAL.lua" ]; then
        ARENA_ID="$MAP_FLAG_VAL"
        FILTERED_ARGS=()
        i=0
        while [ "$i" -lt "${#PASS_ARGS[@]}" ]; do
            arg="${PASS_ARGS[$i]}"
            if [ "$arg" = "--map" ]; then
                i=$((i + 2))
                continue
            elif [[ "$arg" == --map=* ]]; then
                i=$((i + 1))
                continue
            fi
            FILTERED_ARGS+=("$arg")
            i=$((i + 1))
        done
        PASS_ARGS=("${FILTERED_ARGS[@]+"${FILTERED_ARGS[@]}"}")
    fi

    if [ -z "$ARENA_ID" ] && [ -n "${ARENA_MAP:-}" ]; then
        ARENA_ID="$ARENA_MAP"
    fi
fi

ensure_engine_binary

if [ -n "$ARENA_ID" ] && [ "$CUSTOM_SCRIPTS" = false ]; then
    if [[ ! "$ARENA_ID" =~ ^[a-z0-9_]+$ ]]; then
        echo "[ERROR] Identificador de arena inválido: '$ARENA_ID'. Use apenas [a-z0-9_]." >&2
        exit 1
    fi

    if [ ! -f "$MAPS_DIR/${ARENA_ID}.lua" ] || [ ! -f "$OBSTACLES_DIR/${ARENA_ID}_obstacles.lua" ]; then
        echo "[ERROR] Arena '$ARENA_ID' não encontrada." >&2
        echo "Arenas disponíveis:" >&2
        discover_arenas | sed 's/^/  - /' >&2
        exit 1
    fi

    STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/loci-arena-${ARENA_ID}.XXXXXX")"
    trap 'rm -rf "$STAGE_DIR"' EXIT

    cp -R "$BASE_ARENA_DIR" "$STAGE_DIR/$ARENA_ID"
    cat > "$STAGE_DIR/$ARENA_ID/core/map_config.lua" <<EOF
-- Gerado em runtime por scripts/run_server.sh (--arena $ARENA_ID)
return {
    map = "$ARENA_ID",
}
EOF

    echo "Starting loci2d server for Loci Arena (arena: $ARENA_ID)..."
    cd "$ROOT_DIR/server"
    "$BIN_PATH" --scripts-dir "$STAGE_DIR" --map "$ARENA_ID" "${PASS_ARGS[@]+"${PASS_ARGS[@]}"}"
else
    echo "Starting loci2d server for Loci Arena..."
    cd "$ROOT_DIR/server"
    exec "$BIN_PATH" --scripts-dir "$DEFAULT_SCRIPTS_DIR" "${PASS_ARGS[@]+"${PASS_ARGS[@]}"}"
fi
