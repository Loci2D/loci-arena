#!/usr/bin/env python3
"""Multi-arena geometry loader and ADR-0001 ephemeral server staging helper."""

import math
import re
import shutil
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Optional, Tuple


def prepare_arena_stage(repo_dir: Path, stage_root: Path, arena: str) -> Tuple[Path, str]:
    """Create an ephemeral --scripts-dir/<arena> stage per ADR-0001."""
    base_arena = repo_dir / "server/scripts/default_arena"
    if not base_arena.is_dir():
        raise FileNotFoundError(f"Base arena directory not found: {base_arena}")
    stage_root.mkdir(parents=True, exist_ok=True)
    dest = stage_root / arena
    if dest.exists():
        shutil.rmtree(dest)
    shutil.copytree(base_arena, dest)
    (dest / "core/map_config.lua").write_text(
        f"-- Gerado em runtime por cpu_suite ({arena})\nreturn {{\n    map = \"{arena}\",\n}}\n"
    )
    return stage_root, arena


def _extract_num(text: str, key: str) -> float:
    m = re.search(rf"\b{re.escape(key)}\s*=\s*([-+]?\d+(?:\.\d+)?)", text)
    if not m:
        raise ValueError(f"Missing numeric field '{key}' in arena map")
    return float(m[1])


def _parse_obstacles_lua(obs_path: Path) -> List[dict]:
    txt = obs_path.read_text(encoding="utf-8")
    obstacles: List[dict] = []
    for line in txt.splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        m_name = re.search(r'name\s*=\s*"([^"]+)"', line)
        m_shape = re.search(r'shape\s*=\s*"([^"]+)"', line)
        m_pos = re.search(
            r"position\s*=\s*\{\s*x\s*=\s*([-+]?\d+(?:\.\d+)?)\s*,\s*y\s*=\s*([-+]?\d+(?:\.\d+)?)\s*\}",
            line,
        )
        if not (m_name and m_shape and m_pos):
            continue
        if "is_solid = false" in line:
            continue
        obs: Dict[str, object] = {
            "name": m_name[1],
            "shape": m_shape[1],
            "x": float(m_pos[1]),
            "y": float(m_pos[2]),
        }
        if obs["shape"] == "aabb":
            m_dim = re.search(
                r"dimensions\s*=\s*\{\s*width\s*=\s*([-+]?\d+(?:\.\d+)?)\s*,\s*height\s*=\s*([-+]?\d+(?:\.\d+)?)\s*\}",
                line,
            )
            if not m_dim:
                continue
            obs["w"] = float(m_dim[1])
            obs["h"] = float(m_dim[2])
        else:
            m_rad = re.search(r"radius\s*=\s*([-+]?\d+(?:\.\d+)?)", line)
            if not m_rad:
                continue
            obs["r"] = float(m_rad[1])
        obstacles.append(obs)
    return obstacles


@dataclass
class ArenaGeometry:
    name: str
    min_x: float
    max_x: float
    min_y: float
    max_y: float
    cols: int
    rows_count: int
    player_radius: float
    rows: List[str]
    crates: List[dict]
    obstacles: List[dict]
    permanent_obstacles: List[dict]
    grinder_targets: List[dict]

    @classmethod
    def load(cls, repo_dir: Path, arena: str) -> "ArenaGeometry":
        map_path = repo_dir / f"server/scripts/default_arena/core/maps/{arena}.lua"
        obs_path = repo_dir / f"server/scripts/default_arena/data/maps/{arena}_obstacles.lua"
        if not map_path.is_file():
            raise FileNotFoundError(f"Arena map file not found: {map_path}")
        if not obs_path.is_file():
            raise FileNotFoundError(f"Arena obstacles file not found: {obs_path}")

        map_txt = map_path.read_text(encoding="utf-8")
        min_x = _extract_num(map_txt, "MIN_X")
        max_x = _extract_num(map_txt, "MAX_X")
        min_y = _extract_num(map_txt, "MIN_Y")
        max_y = _extract_num(map_txt, "MAX_Y")
        cols = int(_extract_num(map_txt, "COLS"))
        rows_count = int(_extract_num(map_txt, "ROWS"))
        player_radius = _extract_num(map_txt, "PLAYER_RADIUS")

        crates = [
            {
                "id": int(m[0]),
                "x0": float(m[1]),
                "y0": float(m[2]),
                "x1": float(m[3]),
                "y1": float(m[4]),
            }
            for m in re.findall(
                r"\{\s*id\s*=\s*(\d+)\s*,\s*x0\s*=\s*([-+]?\d+(?:\.\d+)?)\s*,\s*y0\s*=\s*([-+]?\d+(?:\.\d+)?)\s*,\s*x1\s*=\s*([-+]?\d+(?:\.\d+)?)\s*,\s*y1\s*=\s*([-+]?\d+(?:\.\d+)?)\s*\}",
                map_txt,
            )
        ]

        m_rows = re.search(r"rows\s*=\s*\{(.*?)\n\s*\}", map_txt, re.DOTALL)
        if not m_rows:
            raise ValueError(f"Missing 'rows' grid in {map_path}")
        rows = re.findall(r'"([^"]+)"', m_rows[1])
        if len(rows) != rows_count or any(len(r) != cols for r in rows):
            raise ValueError(
                f"Grid dimension mismatch in {map_path}: got {len(rows)} rows (expected {rows_count}), cols={cols}"
            )

        obstacles = _parse_obstacles_lua(obs_path)
        permanent_obstacles = [o for o in obstacles if not str(o["name"]).startswith("crate_")]
        grinder_targets = [
            o
            for o in permanent_obstacles
            if "bridge" in str(o["name"])
            or float(o.get("w", 0.0)) >= 6.0
            or float(o.get("h", 0.0)) >= 6.0
            or float(o.get("r", 0.0)) >= 3.0
        ]
        if not grinder_targets:
            grinder_targets = list(permanent_obstacles)

        return cls(
            name=arena,
            min_x=min_x,
            max_x=max_x,
            min_y=min_y,
            max_y=max_y,
            cols=cols,
            rows_count=rows_count,
            player_radius=player_radius,
            rows=rows,
            crates=crates,
            obstacles=obstacles,
            permanent_obstacles=permanent_obstacles,
            grinder_targets=grinder_targets,
        )

    def is_in_breakable_crate(self, x: float, y: float) -> bool:
        for c in self.crates:
            if c["x0"] <= x <= c["x1"] and c["y0"] <= y <= c["y1"]:
                return True
        return False

    def cell_char(self, x: float, y: float) -> str:
        cx = math.floor(x - self.min_x)
        cy = math.floor(y - self.min_y)
        if cx < 0 or cy < 0 or cx >= self.cols or cy >= self.rows_count:
            return "~"
        return self.rows[cy][cx]

    def is_out_of_bounds(self, x: float, y: float) -> bool:
        if x < self.min_x or x >= self.max_x or y < self.min_y or y >= self.max_y:
            return True
        return self.cell_char(x, y) == "~"

    def point_inside_permanent_obstacle(self, x: float, y: float, margin: float = 0.25) -> Optional[str]:
        for obs in self.permanent_obstacles:
            if obs["shape"] == "aabb":
                w = float(obs["w"])
                h = float(obs["h"])
                hw = w * 0.5 - min(margin, w * 0.25)
                hh = h * 0.5 - min(margin, h * 0.25)
                if hw > 0 and hh > 0 and abs(x - float(obs["x"])) < hw and abs(y - float(obs["y"])) < hh:
                    return str(obs["name"])
            else:
                rad = float(obs["r"])
                r = rad - min(margin, rad * 0.25)
                if r > 0 and math.hypot(x - float(obs["x"]), y - float(obs["y"])) < r:
                    return str(obs["name"])
        if self.cell_char(x, y) == "#" and not self.is_in_breakable_crate(x, y):
            return "grid_solid"
        return None

    def near_obstacle_or_wall(self, x: float, y: float, dist_thresh: float = 42.0) -> bool:
        if (
            (x - self.min_x) <= dist_thresh
            or (self.max_x - x) <= dist_thresh
            or (y - self.min_y) <= dist_thresh
            or (self.max_y - y) <= dist_thresh
        ):
            return True
        for obs in self.permanent_obstacles:
            if obs["shape"] == "aabb":
                dx = max(0.0, abs(x - float(obs["x"])) - float(obs["w"]) * 0.5)
                dy = max(0.0, abs(y - float(obs["y"])) - float(obs["h"]) * 0.5)
                if math.hypot(dx, dy) <= dist_thresh:
                    return True
            else:
                if math.hypot(x - float(obs["x"]), y - float(obs["y"])) - float(obs["r"]) <= dist_thresh:
                    return True
        for k in range(8):
            ang = k * (math.pi * 0.25)
            ux, uy = math.cos(ang), math.sin(ang)
            step = 4.0
            while step <= dist_thresh:
                ch = self.cell_char(x + ux * step, y + uy * step)
                if ch in ("~", "#"):
                    return True
                step += 4.0
        return False
