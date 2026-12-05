"""Roda gerar_mata_mata.py com ganchos para separar elementos animáveis/quebráveis.
Uso: python3 split_map.py <gerar_mata_mata.py> <saida>"""
import sys, os
src_path, out = sys.argv[1], sys.argv[2]
s = open(src_path, encoding="utf-8").read()

def rep(a, b, n=1):
    global s
    assert s.count(a) == n, (a[:70], s.count(a))
    s = s.replace(a, b)

# camadas/registros extras logo depois das camadas
rep("OCC = np.zeros((H, W), bool)        # áreas reservadas (não espalhar props)\n",
    "OCC = np.zeros((H, W), bool)        # áreas reservadas (não espalhar props)\n"
    "BUSHL = np.full((H, W), -1, np.int16)\nLAMPS = []\nCRATES = []\nISLANDS = []\n")
# lampião: topo sai do OVER (vira prop ordenado por y); registra a chama
rep("    paste(OVER, o[:12], x - 4 - 1, y - 32 - 1)\n", "    LAMPS.append((int(x), int(y)))\n")
# pilar: topo sai do OVER
rep("    paste(OVER, o[:max(1, h - 20)], x - 11, y - h - 11)\n", "")
# caixas: não desenha, registra sprite e posição
rep("    paste(OBJ, o, px_, py_)\n    shadow_of(o, px_, py_, 7, 5)\n    rect_mask(X, Y, X + T, Y + T, COLL)\n",
    "    CRATES.append((x, y, o.copy(), px_, py_))\n    rect_mask(X, Y, X + T, Y + T, COLL)\n")
# moitas em camada própria
rep("    o = outline(L)\n    paste(OVER, o, -1, -1)\n    shadow_of(o, -1, -1, 6, 6)\n",
    "    o = outline(L)\n    paste(BUSHL, o, -1, -1)\n    shadow_of(o, -1, -1, 6, 6)\n")
# ilhas: não pinta no chão, registra
rep("    paste(GROUND, o, int(cxp - w / 2), int(cyp - r * 0.45))\n",
    "    ISLANDS.append((o.copy(), int(cxp - w / 2), int(cyp - r * 0.45)))\n")
# guarda o abismo "puro" antes do penhasco/ponte pintarem por cima
rep("# penhasco: face visível abaixo das bordas sul do platô e da ponte\n",
    "ABY0 = GROUND.copy()\nABN = abn.copy()\n# penhasco: face visível abaixo das bordas sul do platô e da ponte\n")
# sem prévia/relatório (não precisamos)
s = s.replace("if AYRA and os.path.exists(AYRA):", "if False:")

s += r'''

# ===================== exportação extra (split_map.py)
import json as _json
def _rgba(a):
    out_ = np.zeros(a.shape + (4,), np.uint8)
    m_ = a >= 0
    out_[m_, :3] = RGB[a[m_]]; out_[m_, 3] = 255
    return out_
X_ = os.path.join(OUT_DIR, "extra"); os.makedirs(X_, exist_ok=True)
to_rgba(BUSHL).save(os.path.join(OUT_DIR, "mm_bushes.png"))
meta = {"lamps": LAMPS, "crates": [], "islands": [], "stone": sorted([list(c) for c in STONE]),
        "bush": sorted([list(c) for c in BUSH]), "wall_face_h": 20}
for k, (cx, cy, o, px_, py_) in enumerate(sorted(CRATES, key=lambda c: (c[1], c[0])), 1):
    Image.fromarray(_rgba(o), "RGBA").save(os.path.join(X_, "crate%02d.png" % k))
    sm = np.zeros((H, W), bool)
    stamp(sm, o >= 0, px_ + 7, py_ + 5)
    sm &= walk & ~SHADOW
    ys, xs = np.nonzero(sm)
    sh = None
    if len(ys):
        y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
        patch = np.full((y1 - y0, x1 - x0), -1, np.int16)
        sub = sm[y0:y1, x0:x1]
        patch[sub] = SHADE[GROUND[y0:y1, x0:x1][sub]]
        Image.fromarray(_rgba(patch), "RGBA").save(os.path.join(X_, "crate%02d_shadow.png" % k))
        sh = [int(x0), int(y0)]
    meta["crates"].append({"id": k, "cell": [int(cx), int(cy)], "x": int(px_), "y": int(py_),
                           "w": int(o.shape[1]), "h": int(o.shape[0]), "shadow": sh})
for k, (o, ix, iy) in enumerate(ISLANDS, 1):
    Image.fromarray(_rgba(o), "RGBA").save(os.path.join(X_, "island%02d.png" % k))
    meta["islands"].append({"id": k, "x": ix, "y": iy, "w": int(o.shape[1]), "h": int(o.shape[0])})
vm = (~walk) & (GROUND == ABY0)
vimg = np.zeros((H, W, 4), np.uint8)
vimg[..., 0] = (np.clip(ABN / 200.0, 0, 1) * 255).astype(np.uint8)
vimg[..., 1] = (np.clip(dist_walk / 120.0, 0, 1) * 255).astype(np.uint8)
vimg[..., 3] = np.where(vm, 255, 0)
Image.fromarray(vimg, "RGBA").save(os.path.join(OUT_DIR, "mm_void.png"))
with open(os.path.join(OUT_DIR, "extra.json"), "w") as f_:
    _json.dump(meta, f_, indent=1)
'''
os.makedirs(out, exist_ok=True)
sys.argv = [src_path, out]
exec(compile(s, src_path, "exec"), {"__name__": "__main__"})
