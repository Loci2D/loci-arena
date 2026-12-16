#!/usr/bin/env python3
"""Calibra `asset_scale` nos `anim_map.lua` dos heróis em relação a um herói de referência (padrão: arya).

Dependência: Pillow (`pip install pillow` ou `sudo apt install python3-pil`).

Uso:
  python3 scripts/calibrate_asset_scale.py
  python3 scripts/calibrate_asset_scale.py --apply
  python3 scripts/calibrate_asset_scale.py --check
  python3 scripts/calibrate_asset_scale.py --reference arya --heroes archer,warrior
"""

from __future__ import annotations

import argparse
import glob
import os
import re
import sys
from pathlib import Path

try:
    from PIL import Image
except ImportError as exc:
    print(
        "Erro: Pillow (PIL) não encontrado. Instale com 'pip install pillow' ou 'sudo apt install python3-pil'.",
        file=sys.stderr,
    )
    raise SystemExit(1) from exc

ALPHA_THRESHOLD = 10  # ~0.04 * 255, alinhado a compute_alpha_bounds em client/src/sprite_anim.lua
SPRITE_SCALE = 2.0


def visible_height(image_path: str) -> tuple[tuple[int, int], int | None]:
    with Image.open(image_path).convert("RGBA") as im:
        w, h = im.size
        alpha = im.getchannel("A")
        mask = alpha.point(lambda a: 255 if a > ALPHA_THRESHOLD else 0)
        bbox = mask.getbbox()
        if not bbox:
            return (w, h), None
        return (w, h), bbox[3] - bbox[1]


def find_idle_pngs(hero_dir: Path) -> list[str]:
    patterns = [
        str(hero_dir / "Rotacao" / "rotations" / "*.png"),
        str(hero_dir / "Rotacao" / "**" / "*.png"),
    ]
    for pat in patterns:
        files = sorted(glob.glob(pat, recursive=True))
        if files:
            return files
    return []


def measure_hero(hero_dir: Path) -> tuple[str, float]:
    pngs = find_idle_pngs(hero_dir)
    if not pngs:
        raise FileNotFoundError(f"Nenhum PNG de idle encontrado em {hero_dir / 'Rotacao'}")

    sizes: set[tuple[int, int]] = set()
    heights: list[int] = []
    for p in pngs:
        size, vis_h = visible_height(p)
        sizes.add(size)
        if vis_h is not None:
            heights.append(vis_h)

    if not heights:
        raise ValueError(f"Nenhum pixel visível encontrado em {hero_dir}")

    canvas_str = ", ".join(f"{w}x{h}" for w, h in sorted(sizes))
    avg_h = sum(heights) / len(heights)
    return canvas_str, avg_h


def read_current_asset_scale(anim_map_path: Path) -> float | None:
    if not anim_map_path.exists():
        return None
    text = anim_map_path.read_text(encoding="utf-8")
    m = re.search(r"^\s*asset_scale\s*=\s*([0-9]+(?:\.[0-9]+)?)\s*,?", text, re.MULTILINE)
    if m:
        return float(m.group(1))
    return None


def format_scale(val: float) -> str:
    if abs(val - 1.0) < 1e-6:
        return "1.0"
    return f"{val:.2f}"


def write_asset_scale(anim_map_path: Path, scale_val: float) -> bool:
    if not anim_map_path.exists():
        return False
    text = anim_map_path.read_text(encoding="utf-8")
    formatted = format_scale(scale_val)

    pattern = re.compile(r"^([ \t]*asset_scale\s*=\s*)([0-9]+(?:\.[0-9]+)?)(.*)$", re.MULTILINE)
    if pattern.search(text):
        new_text = pattern.sub(rf"\g<1>{formatted}\g<3>", text, count=1)
    else:
        fps_pat = re.compile(r"^([ \t]*)(fps\s*=)", re.MULTILINE)
        if fps_pat.search(text):
            new_text = fps_pat.sub(rf"\1asset_scale = {formatted},\n\1\2", text, count=1)
        else:
            last_brace = text.rfind("}")
            if last_brace == -1:
                raise ValueError(f"Não foi possível localizar tabela Lua em {anim_map_path}")
            prefix = text[:last_brace].rstrip()
            if not prefix.endswith(","):
                prefix += ","
            new_text = f"{prefix}\n    asset_scale = {formatted},\n{text[last_brace:]}"

    if new_text != text:
        anim_map_path.write_text(new_text, encoding="utf-8")
        return True
    return False


def main() -> int:
    parser = argparse.ArgumentParser(description="Calibra asset_scale dos personagens em relação a um herói de referência.")
    parser.add_argument("--reference", default="arya", help="Herói de referência (padrão: arya)")
    parser.add_argument("--heroes", default="", help="Lista separada por vírgula para filtrar heróis")
    parser.add_argument("--sprites-dir", default="client/assets/sprites", help="Diretório base dos sprites")
    parser.add_argument("--apply", action="store_true", help="Grava asset_scale recomendado nos anim_map.lua")
    parser.add_argument("--check", action="store_true", help="Verifica se os asset_scale atuais estão dentro da tolerância")
    parser.add_argument("--tolerance", type=float, default=0.02, help="Tolerância máxima para --check (padrão: 0.02)")
    args = parser.parse_args()

    sprites_dir = Path(args.sprites_dir)
    if not sprites_dir.is_dir():
        print(f"Erro: diretório não encontrado: {sprites_dir}", file=sys.stderr)
        return 1

    all_heroes = sorted(d.name for d in sprites_dir.iterdir() if d.is_dir() and not d.name.startswith("."))
    if args.reference not in all_heroes:
        print(f"Erro: herói de referência '{args.reference}' não encontrado em {sprites_dir}", file=sys.stderr)
        return 1

    if args.heroes:
        requested = [h.strip().lower() for h in args.heroes.split(",") if h.strip()]
        hero_by_lower = {h.lower(): h for h in all_heroes}
        unknown = [h for h in requested if h not in hero_by_lower]
        if unknown:
            print(
                f"Erro: herói(s) desconhecido(s) em --heroes: {', '.join(unknown)}. Disponíveis: {', '.join(all_heroes)}",
                file=sys.stderr,
            )
            return 1
        target_heroes = [hero_by_lower[h] for h in requested]
        if args.reference not in target_heroes:
            measure_list = [args.reference] + target_heroes
        else:
            measure_list = target_heroes
    else:
        target_heroes = all_heroes
        measure_list = all_heroes

    measurements: dict[str, tuple[str, float]] = {}
    for hero in measure_list:
        measurements[hero] = measure_hero(sprites_dir / hero)

    _, ref_avg_h = measurements[args.reference]

    print(f"Referência: {args.reference} (altura visível média = {ref_avg_h:.2f}px, asset_scale = 1.0)\n")
    header = f"{'Herói':<12} | {'Canvas':<8} | {'Alt. Visível':>12} | {'Atual':>7} | {'Recomendado':>11} | {'Render (2x)':>11}"
    print(header)
    print("-" * len(header))

    mismatches: list[str] = []
    updated: list[str] = []

    for hero in target_heroes:
        canvas_str, avg_h = measurements[hero]
        rec = 1.0 if hero == args.reference else round(ref_avg_h / avg_h, 2)
        anim_map_path = sprites_dir / hero / "anim_map.lua"
        cur = read_current_asset_scale(anim_map_path)
        cur_effective = cur if cur is not None else 1.0
        cur_str = format_scale(cur) if cur is not None else "(1.0)"
        rec_str = format_scale(rec)
        rendered_h = avg_h * rec * SPRITE_SCALE

        print(f"{hero:<12} | {canvas_str:<8} | {avg_h:>10.2f}px | {cur_str:>7} | {rec_str:>11} | {rendered_h:>9.1f}px")

        if args.apply:
            if write_asset_scale(anim_map_path, rec):
                updated.append(hero)

        if args.check:
            if cur is None or abs(cur_effective - rec) > args.tolerance:
                mismatches.append(f"{hero} (atual={cur_str}, esperado={rec_str})")

    if args.apply:
        print(f"\n[apply] Atualizados: {', '.join(updated) if updated else 'nenhum (já calibrados)'}")

    if args.check:
        if mismatches:
            print(f"\n[check] Divergências acima de {args.tolerance:.2f}: {', '.join(mismatches)}", file=sys.stderr)
            return 1
        print("\n[check] Todos os heróis estão calibrados dentro da tolerância.")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
