#!/usr/bin/env python3
"""
Converte o pacote do mapa "mata_mata_ayra" (com o gerador gerar_mata_mata.py dentro) para o Loci Arena.

Uso:  python3 scripts/build_arena_map.py <pasta_do_mapa_extraido>

Roda scripts/split_map.py sobre o gerador para separar os elementos que o jogo anima ou quebra
(caixas, ilhas flutuantes, moitas, lampiões, abismo) e gera:
  client/assets/maps/mata_mata/   ground.png, bushes.png, overhead.png, void.png, props/*.png,
                                   crates/*.png, islands/*.png, props.lua (dados de desenho e efeitos)
  client/src/arena_map_data.lua    grade de colisão, spawns, poços, caixas e moitas
  server/scripts/default_arena/core/arena_map_data.lua   (cópia idêntica)
  server/scripts/default_arena/data/arena_obstacles_map.lua  obstáculos AABB (caixas com nome próprio)

A lógica que usa esses dados (colisão, moitas, spawns) fica em arena_map.lua, escrito à mão.

Escala: 1 px do mapa = 1 px do sprite (44x40). O cliente desenha sprites com SPRITE_SCALE = 2
e o mundo com VISUAL_SCALE = 8 px/u, logo 1u = 4 px do mapa. O mapa 1200x800 vira 300x200u,
centrado na origem: x em [-150, 150], y em [-100, 100].
"""
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image
from scipy import ndimage as ndi

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PX_PER_U = 4
W, H = 1200, 800
T = 40                    # tile do gerador (px)
COLS, ROWS = W // PX_PER_U, H // PX_PER_U
MIN_X, MIN_Y = -(W // 2) / PX_PER_U, -(H // 2) / PX_PER_U
RADIUS = 2.0              # colisor do jogador (u)

FREE, SOLID, VOID = 0, 1, 2
CELL_CHARS = {FREE: ".", SOLID: "#", VOID: "~"}
MASK_SOLID, MASK_VOID = 255, 128  # valores em mm_collision_pixels.png (0 = livre)

# Vista low top-down. CAIXA: o tampo (13 px) fica em pé sobre a face (22 px); quem chega por cima
# precisa poder passar por trás do tampo, então a colisão perde CRATE_TOP_TRIM px no topo do tile.
# MURO: o gerador desenha o topo do muro WALL_FACE_H px ACIMA do tile; a colisão sobe WALL_TOP_EXTRA
# px para o boneco não afundar atrás do topo ao encostar por cima.
CRATE_TOP_TRIM = 18
WALL_TOP_EXTRA = 8
WALL_FACE_H = 20
STRIP_H = 2               # altura (px do mapa) das faixas de ordenação do muro

TEAM_KEYS = {"azul": "1", "vermelho": "2"}
DATA_DESTINATIONS = ["client/src/arena_map_data.lua", "server/scripts/default_arena/core/arena_map_data.lua"]
OBSTACLES_PATH = "server/scripts/default_arena/data/arena_obstacles_map.lua"
ART_DIR = "client/assets/maps/mata_mata"

# cores para rachar as caixas
CRACK_DARK = (0x3a, 0x24, 0x27, 255)
CRACK_MID = (0x5a, 0x3b, 0x2e, 255)
CRACK_HOLE = (3, 2, 4, 255)


# ================================================================== utilidades
def lua_num(v):
    v = round(float(v), 3)
    return str(int(v)) if v == int(v) else repr(v)


def lua_pts(pts):
    return "{ " + ", ".join("{ %s, %s }" % (lua_num(a), lua_num(b)) for a, b in pts) + " }"


def px_to_world(px, py):
    return (px - W / 2) / PX_PER_U, (py - H / 2) / PX_PER_U


def write_text(rel_path, text):
    with open(os.path.join(ROOT, rel_path), "w") as f:
        f.write(text)


# ================================================================== camadas
def split_layers(src_dir):
    """Roda split_map.py sobre o gerador do pacote; devolve (pasta temporária, extra.json)."""
    split = tempfile.mkdtemp(prefix="mm_split_")
    r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "scripts", "split_map.py"),
                        os.path.join(src_dir, "gerar_mata_mata.py"), split], capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stdout + r.stderr)
        sys.exit("split_map.py falhou")
    with open(os.path.join(split, "extra.json")) as f:
        return split, json.load(f)


# ================================================================== grade de colisão
class Grid:
    """Grade de colisão (1 célula = 1u = 4x4 px do mapa) com as mesmas regras do arena_map.lua."""

    def __init__(self, cells):
        self.cells = cells

    def cell(self, cx, cy):
        if cx < 0 or cy < 0 or cx >= COLS or cy >= ROWS:
            return VOID
        return int(self.cells[cy, cx])

    def circle_free(self, x, y, r=RADIUS):
        gx, gy = x - MIN_X, y - MIN_Y
        for cy in range(math.floor(gy - r), math.floor(gy + r) + 1):
            for cx in range(math.floor(gx - r), math.floor(gx + r) + 1):
                if self.cell(cx, cy) != FREE:
                    nx = max(cx, min(cx + 1, gx))
                    ny = max(cy, min(cy + 1, gy))
                    if (gx - nx) ** 2 + (gy - ny) ** 2 < r * r - 1e-9:
                        return False
        return True

    def nearest_free(self, x, y):
        if self.circle_free(x, y):
            return x, y
        for ring in range(1, 81):
            d = ring * 0.5
            for k in range(16):
                a = k * math.pi / 8
                nx, ny = x + math.cos(a) * d, y + math.sin(a) * d
                if self.circle_free(nx, ny):
                    return round(nx, 2), round(ny, 2)
        return x, y

    def rows(self):
        return ["".join(CELL_CHARS[v] for v in row) for row in self.cells]


def build_grid(split, meta, stone):
    mask = np.array(Image.open(os.path.join(split, "mm_collision_pixels.png")))
    for c in meta["crates"]:
        cx, cy = c["cell"]
        mask[cy * T:cy * T + CRATE_TOP_TRIM, cx * T:(cx + 1) * T] = 0
    for (cx, cy) in stone:
        if (cx, cy - 1) not in stone:
            mask[max(0, cy * T - WALL_TOP_EXTRA):cy * T, cx * T:(cx + 1) * T] = MASK_SOLID

    blocks = mask.reshape(ROWS, PX_PER_U, COLS, PX_PER_U).transpose(0, 2, 1, 3).reshape(ROWS, COLS, -1)
    half = PX_PER_U * PX_PER_U // 2
    cells = np.zeros((ROWS, COLS), np.int8)
    cells[(blocks == MASK_VOID).sum(-1) >= half] = VOID
    cells[(blocks == MASK_SOLID).sum(-1) >= half] = SOLID  # sólido vence
    # As extremidades de alvenaria da face sul avançam sobre a margem.
    # Limites em células do mundo (exclusivos no fim), medidos em ground.png.
    # O vão central sob o arco continua sendo abismo.
    inner_x, outer_x, top, bottom = {
        (1200, 800): (16, 23, 19, 29),
        (1800, 1200): (24, 31, 28, 38),
    }[(W, H)]
    for x0, x1 in ((-outer_x, -inner_x), (inner_x, outer_x)):
        cells[ROWS // 2 + top:ROWS // 2 + bottom, COLS // 2 + x0:COLS // 2 + x1] = SOLID
    return Grid(cells)


# ================================================================== pontos de interesse
def read_points(split, grid):
    with open(os.path.join(split, "mm_spawns.json")) as f:
        sp = json.load(f)
    spawns = {}
    for name, data in sp["times"].items():
        spawns[TEAM_KEYS[name]] = [grid.nearest_free(*px_to_world(*s_["px"])) for s_ in data["spawns"]]
    well_px = [tuple(p["px"]) for p in sp.get("pocos_de_vida", [])]
    return spawns, well_px


def build_crates(meta, grid):
    """Retângulo (mundo) de cada caixa e máscara das células sólidas que são de caixa."""
    crate_mask = np.zeros((ROWS, COLS), bool)
    crates = []
    for c in meta["crates"]:
        tx, ty = c["cell"]
        gx0, gy0 = tx * T // PX_PER_U, ty * T // PX_PER_U
        gx1, gy1 = (tx + 1) * T // PX_PER_U, (ty + 1) * T // PX_PER_U
        ys, xs = np.nonzero(grid.cells[gy0:gy1, gx0:gx1] == SOLID)
        crate_mask[gy0 + ys, gx0 + xs] = True
        crates.append({
            "id": c["id"],
            "x0": MIN_X + gx0 + xs.min(), "x1": MIN_X + gx0 + xs.max() + 1,
            "y0": MIN_Y + gy0 + ys.min(), "y1": MIN_Y + gy0 + ys.max() + 1,
        })
    return crates, crate_mask


def bush_groups(bush_cells):
    """Grupo de cada célula de moita: células que se tocam (inclusive pela quina) são uma moita só."""
    cells = sorted(tuple(c) for c in bush_cells)
    parent = {c: c for c in cells}

    def find(c):
        while parent[c] != c:
            c = parent[c]
        return c

    for a in cells:
        for b in cells:
            if a < b and abs(a[0] - b[0]) <= 1 and abs(a[1] - b[1]) <= 1:
                parent[find(b)] = find(a)
    ids = {}
    for c in cells:
        ids.setdefault(find(c), len(ids) + 1)
    return [(c, ids[find(c)]) for c in cells]


def solid_rects(grid, crate_mask):
    """Cobre as células sólidas (sem as caixas) com retângulos gulosos, linha a linha."""
    solid = (grid.cells == SOLID) & ~crate_mask
    used = np.zeros_like(solid)
    rects = []
    for y in range(ROWS):
        x = 0
        while x < COLS:
            if solid[y, x] and not used[y, x]:
                w = 1
                while x + w < COLS and solid[y, x + w] and not used[y, x + w]:
                    w += 1
                h = 1
                while y + h < ROWS and solid[y + h, x:x + w].all() and not used[y + h, x:x + w].any():
                    h += 1
                used[y:y + h, x:x + w] = True
                rects.append((x, y, w, h))
                x += w
            else:
                x += 1
    return rects


# ================================================================== saída Lua (servidor e cliente)
def map_data_lua(grid, spawns, wells, crates, bushes):
    out = [
        '-- Dados do mapa principal do Loci Arena: "Mata-mata da Ayra" (rota única sobre abismo).',
        "-- ARQUIVO GERADO por scripts/build_arena_map.py a partir do pacote mata_mata_ayra. Não editar à mão.",
        "-- Cópia idêntica em client/src/ e em server/scripts/default_arena/core/; quem usa é arena_map.lua.",
        "--",
        "-- Escala: 1u = %d px do mapa (1 px do mapa = 1 px do sprite 44x40 = 2 px na tela)." % PX_PER_U,
        "-- Grade de colisão: 1 célula = 1u. '.' livre, '#' sólido (muro, caixa, pilar, tronco), '~' abismo.",
        "",
        "return {",
        '    NAME = "mata_mata_ayra",',
        "    PX_PER_UNIT = %d," % PX_PER_U,
        "    WIDTH_PX = %d, HEIGHT_PX = %d," % (W, H),
        "    COLS = %d, ROWS = %d," % (COLS, ROWS),
        "    MIN_X = %s, MAX_X = %s," % (lua_num(MIN_X), lua_num(-MIN_X)),
        "    MIN_Y = %s, MAX_Y = %s," % (lua_num(MIN_Y), lua_num(-MIN_Y)),
        "    PLAYER_RADIUS = %s," % lua_num(RADIUS),
        "",
        '    -- spawns por time ("1" = azul/esquerda, "2" = vermelho/direita), em unidades do mundo',
        "    spawns = {",
        '        ["1"] = %s,' % lua_pts(spawns["1"]),
        '        ["2"] = %s,' % lua_pts(spawns["2"]),
        "    },",
        "    wells = %s," % lua_pts(wells),
        "",
        "    -- caixas quebráveis: retângulo de colisão (mundo)",
        "    crates = {",
    ]
    for c in crates:
        out.append("        { id = %d, x0 = %s, y0 = %s, x1 = %s, y1 = %s }," % (
            c["id"], lua_num(c["x0"]), lua_num(c["y0"]), lua_num(c["x1"]), lua_num(c["y1"])))
    out += ["    },", "", "    -- moitas: célula de cada moita (mundo) e grupo (moitas que se tocam formam uma só)",
            "    bushes = {"]
    tile_u = T / PX_PER_U
    for (cx, cy), group in bushes:
        x0, y0 = MIN_X + cx * tile_u, MIN_Y + cy * tile_u
        out.append("        { x0 = %s, y0 = %s, x1 = %s, y1 = %s, group = %d }," % (
            lua_num(x0), lua_num(y0), lua_num(x0 + tile_u), lua_num(y0 + tile_u), group))
    out += ["    },", "", "    rows = {"]
    out += ['        "%s",' % row for row in grid.rows()]
    out += ["    },", "}", ""]
    return "\n".join(out)


def obstacles_lua(rects, crates):
    def line(name, x0, y0, w, h):
        return ('    { name = "%s", shape = "aabb", position = { x = %s, y = %s }, '
                'dimensions = { width = %s, height = %s }, is_solid = true, collision_type = "solid" },'
                % (name, lua_num(x0 + w / 2), lua_num(y0 + h / 2), lua_num(w), lua_num(h)))

    out = [
        "-- ARQUIVO GERADO por scripts/build_arena_map.py: muros, pilares, troncos e caixas do mapa",
        "-- mata_mata_ayra como obstáculos AABB sólidos (unidades do mundo, posição = centro).",
        "-- As caixas têm nome crate_NN (NN = id em core/arena_map.lua) e podem ser quebradas.",
        "return {",
    ]
    for i, (x, y, w, h) in enumerate(rects, 1):
        out.append(line("map_solid_%02d" % i, MIN_X + x, MIN_Y + y, w, h))
    for c in crates:
        out.append(line("crate_%02d" % c["id"], c["x0"], c["y0"], c["x1"] - c["x0"], c["y1"] - c["y0"]))
    out.append("}")
    return "\n".join(out) + "\n"


# ================================================================== arte do cliente
def wall_runs(stone):
    """Colunas de muro: corridas verticais de células de pedra por coluna de tile."""
    runs = {}
    for (cx, cy) in sorted(stone):
        lst = runs.setdefault(cx, [])
        if lst and lst[-1][1] == cy - 1:
            lst[-1][1] = cy
        else:
            lst.append([cy, cy])
    return runs


def wall_base(runs, px, py):
    """(coluna de tile, linha do chão em px) de um pixel do muro, ou None se não for de muro."""
    for tx in (px // T, (px - 3) // T, (px + 3) // T):
        for (a, b) in runs.get(tx, []):
            top, bottom = a * T - WALL_FACE_H, (b + 1) * T
            if top - 3 <= py < bottom + 3:
                return tx, min(max(py + WALL_FACE_H, a * T + 1), bottom)
    return None


def heart_of(img, x, y, well_px):
    """Índice do poço (1..n) se a imagem for o coração flutuando sobre ele, senão None."""
    w, h = img.size
    if w > 12 or h > 10:
        return None
    cx, cy = x + w / 2, y + h / 2
    for k, (wx, wy) in enumerate(well_px, 1):
        if abs(cx - wx) <= 6 and -32 <= cy - wy <= -18:
            return k
    return None


def wall_strips(runs, x, y, crop, own):
    """Divide um muro em faixas horizontais por coluna de tile, cada uma com sua linha do chão."""
    pys, pxs = np.nonzero(own)
    info = [wall_base(runs, x + px_, y + py_) for py_, px_ in zip(pys, pxs)]
    if sum(1 for v in info if v) <= 0.8 * len(info):
        return None
    chunks = {}
    for (py_, px_), v in zip(zip(pys, pxs), info):
        if v is None:
            v = (int((x + px_) // T), y + py_ + WALL_FACE_H)
        tx, base = v
        ch = chunks.setdefault((tx, py_ // STRIP_H), [px_, px_, py_, py_, base])
        ch[0] = min(ch[0], px_); ch[1] = max(ch[1], px_)
        ch[2] = min(ch[2], py_); ch[3] = max(ch[3], py_); ch[4] = max(ch[4], base)
    # quads de cada faixa: x do tile inteiro (sem sobrepor colunas vizinhas)
    txs = sorted({k[0] for k in chunks})
    strips = []
    for (tx, _), (_, _, qy0, qy1, base) in sorted(chunks.items()):
        left = max(0, tx * T - x) if tx != txs[0] else 0
        right = min(crop.shape[1], (tx + 1) * T - x) if tx != txs[-1] else crop.shape[1]
        strips.append((int(base), ", quad = { %d, %d, %d, %d }" % (left, qy0, right - left, qy1 - qy0 + 1)))
    return strips


def export_props(split, adir, stone, well_px):
    """Recorta cada objeto da camada de objetos; muros viram faixas para ordenar por y."""
    objs = np.array(Image.open(os.path.join(split, "mm_objects.png")).convert("RGBA"))
    lab, _ = ndi.label(objs[:, :, 3] > 0, structure=np.ones((3, 3)))
    runs = wall_runs(stone)
    props = []  # (arquivo, x, y, base, extra_lua)
    n_strips = 0
    for i, sl in enumerate(ndi.find_objects(lab), 1):
        ys, xs = sl
        crop = objs[ys, xs].copy()
        own = lab[ys, xs] == i
        crop[~own] = 0
        fname = "p%02d.png" % i
        img = Image.fromarray(crop, "RGBA")
        img.save(os.path.join(adir, "props", fname))
        x, y = xs.start, ys.start
        strips = wall_strips(runs, x, y, crop, own)
        if strips:
            props += [(fname, x, y, base, extra) for base, extra in strips]
            n_strips += len(strips)
            continue
        base, extra = ys.stop, ""
        k = heart_of(img, x, y, well_px)
        if k:
            base = int(well_px[k - 1][1])  # ordena junto com o pedestal
            extra = ", well = %d" % k
        props.append((fname, x, y, int(base), extra))
    return props, n_strips


def crack(a, seed, n_lines, holes):
    """Versão rachada do sprite da caixa (linhas verticais tortas e buracos)."""
    rs = np.random.default_rng(seed)
    out = a.copy()
    h, w = a.shape[:2]
    inner = ndi.binary_erosion(a[..., 3] > 0, iterations=2)
    for _ in range(n_lines):
        x = int(rs.integers(6, w - 6)); y = 2
        while y < h - 3:
            for dx in (0, 1):
                if 0 <= x + dx < w and inner[y, x + dx]:
                    out[y, x + dx] = CRACK_DARK if dx == 0 else CRACK_MID
            y += 1
            if rs.random() < 0.45:
                x += int(rs.choice([-1, 1]))
            x = min(max(x, 3), w - 4)
    for _ in range(holes):
        hx = int(rs.integers(5, w - 8)); hy = int(rs.integers(16, h - 7))
        for yy in range(hy, hy + 3):
            for xx in range(hx, hx + 4 - (yy - hy)):
                if inner[yy, xx]:
                    out[yy, xx] = CRACK_HOLE
    return out


def export_crates(split, adir, meta):
    """Sprite inteiro + versões rachadas (2 e 1 golpes restantes) + sombra no chão."""
    lines = []
    for c in meta["crates"]:
        k = c["id"]
        a = np.array(Image.open(os.path.join(split, "extra", "crate%02d.png" % k)))
        Image.fromarray(a).save(os.path.join(adir, "crates", "crate%02d.png" % k))
        Image.fromarray(crack(a, 100 + k, 1, 0)).save(os.path.join(adir, "crates", "crate%02d_b.png" % k))
        Image.fromarray(crack(a, 200 + k, 3, 2)).save(os.path.join(adir, "crates", "crate%02d_c.png" % k))
        sh = ""
        if c["shadow"]:
            shutil.copy(os.path.join(split, "extra", "crate%02d_shadow.png" % k),
                        os.path.join(adir, "crates", "crate%02d_shadow.png" % k))
            sh = ', shadow = { file = "crates/crate%02d_shadow.png", x = %d, y = %d }' % (k, c["shadow"][0], c["shadow"][1])
        lines.append('        { id = %d, file = "crates/crate%02d.png", x = %d, y = %d, w = %d, h = %d, base = %d%s },'
                     % (k, k, c["x"], c["y"], c["w"], c["h"], c["y"] + c["h"] - 1, sh))
    return lines


def export_islands(split, adir, meta):
    lines = []
    for it in meta["islands"]:
        shutil.copy(os.path.join(split, "extra", "island%02d.png" % it["id"]), os.path.join(adir, "islands"))
        lines.append('        { file = "islands/island%02d.png", x = %d, y = %d, w = %d, h = %d, phase = %s },'
                     % (it["id"], it["x"], it["y"], it["w"], it["h"], lua_num((it["id"] * 2.39996) % 6.2832)))
    return lines


def tree_boxes(adir):
    """Caixa (x, y, w, h) de cada copa de árvore na camada de cima."""
    ov = np.array(Image.open(os.path.join(adir, "overhead.png")).convert("RGBA"))
    lab, _ = ndi.label(ov[:, :, 3] > 0, structure=np.ones((3, 3)))
    boxes = sorted(ndi.find_objects(lab), key=lambda s_: (s_[0].start, s_[1].start))
    return [(sl[1].start, sl[0].start, sl[1].stop - sl[1].start, sl[0].stop - sl[0].start) for sl in boxes]


def props_lua(props, crate_lines, island_lines, meta, trees):
    out = ["-- ARQUIVO GERADO por scripts/build_arena_map.py: arte e efeitos do mapa, em px do mapa (1200x800).",
           "-- props: x, y = canto superior esquerdo; base = linha do chão usada na ordenação por y;",
           "--        quad = { x, y, w, h } dentro da imagem (faixas do muro); well = poço de vida (coração).",
           "return {",
           "    props = {"]
    for fname, x, y, base, extra in props:
        out.append('        { file = "props/%s", x = %d, y = %d, base = %d%s },' % (fname, x, y, base, extra))
    out += ["    },", "    crates = {"] + crate_lines
    out += ["    },", "    islands = {"] + island_lines
    out += ["    },", "    lamps = {"] + ["        { %d, %d }," % (x, y - 27) for (x, y) in meta["lamps"]]  # chama
    out += ["    },", "    -- área desenhada de cada moita (x0, y0, x1, y1): folhas e balanço", "    bushes = {"]
    out += ["        { %d, %d, %d, %d }," % (x * T - 10, y * T - 15, (x + 1) * T + 10, (y + 1) * T + 14)
            for (x, y) in meta["bush"]]
    out += ["    },", "    -- copa de cada árvore na camada de cima (x, y, w, h): balança com o vento", "    trees = {"]
    out += ["        { %d, %d, %d, %d }," % box for box in trees]
    out += ["    },", "}"]
    return "\n".join(out) + "\n"


def export_art(split, meta, stone, well_px):
    adir = os.path.join(ROOT, ART_DIR)
    if os.path.isdir(adir):
        shutil.rmtree(adir)
    for d in ("props", "crates", "islands"):
        os.makedirs(os.path.join(adir, d))
    for a_, b_ in (("mm_ground.png", "ground.png"), ("mm_overhead.png", "overhead.png"),
                   ("mm_bushes.png", "bushes.png"), ("mm_void.png", "void.png")):
        shutil.copy(os.path.join(split, a_), os.path.join(adir, b_))

    props, n_strips = export_props(split, adir, stone, well_px)
    crate_lines = export_crates(split, adir, meta)
    island_lines = export_islands(split, adir, meta)
    write_text(os.path.join(ART_DIR, "props.lua"),
               props_lua(props, crate_lines, island_lines, meta, tree_boxes(adir)))
    return len(props), n_strips


# ================================================================== principal
def main(src_dir):
    split, meta = split_layers(src_dir)
    try:
        stone = {tuple(c) for c in meta["stone"]}
        grid = build_grid(split, meta, stone)
        spawns, well_px = read_points(split, grid)
        wells = [px_to_world(*p) for p in well_px]
        crates, crate_mask = build_crates(meta, grid)
        rects = solid_rects(grid, crate_mask)

        data = map_data_lua(grid, spawns, wells, crates, bush_groups(meta["bush"]))
        for dst in DATA_DESTINATIONS:
            write_text(dst, data)
        write_text(OBSTACLES_PATH, obstacles_lua(rects, crates))
        n_props, n_strips = export_art(split, meta, stone, well_px)
    finally:
        shutil.rmtree(split, ignore_errors=True)

    print(json.dumps({
        "grid": [COLS, ROWS],
        "cells": {"livre": int((grid.cells == FREE).sum()), "solido": int((grid.cells == SOLID).sum()),
                  "abismo": int((grid.cells == VOID).sum())},
        "obstaculos": len(rects) + len(crates), "caixas": len(crates), "props": n_props,
        "faixas_de_muro": n_strips, "ilhas": len(meta["islands"]), "lampioes": len(meta["lamps"]),
        "spawns": spawns, "wells": wells,
    }, indent=1))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
