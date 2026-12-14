#!/usr/bin/env python3
"""3v3 multi-scenario chaos match runner, invariant checker, and Card #133/#140 telemetry."""

import csv
import json
import math
import os
import random
import re
import shutil
import subprocess
import time
from collections import Counter
from contextlib import ExitStack
from pathlib import Path
from typing import Dict, List, Optional, Tuple

from loci_proto_client import LociProtoClient
from udp_chaos_proxy import UdpChaosProxy

HERO_CYCLE = ["arya", "warrior", "archer", "mage", "cleric", "enchanter"]
TICK_RATE = 30

# Exact static obstacles from server/scripts/default_arena/data/arena_obstacles.lua
OBSTACLES = [
    {"name": "wall_center_1", "shape": "aabb", "x": 0.0, "y": -200.0, "w": 60.0, "h": 10.0},
    {"name": "wall_center_2", "shape": "aabb", "x": 0.0, "y": 200.0, "w": 60.0, "h": 10.0},
    {"name": "crate_center", "shape": "aabb", "x": 0.0, "y": -100.0, "w": 30.0, "h": 30.0},
    {"name": "pillar_nw", "shape": "circle", "x": -400.0, "y": -400.0, "r": 30.0},
    {"name": "pillar_ne", "shape": "circle", "x": 400.0, "y": -400.0, "r": 30.0},
    {"name": "pillar_sw", "shape": "circle", "x": -400.0, "y": 400.0, "r": 30.0},
    {"name": "pillar_se", "shape": "circle", "x": 400.0, "y": 400.0, "r": 30.0},
]

MODES = ("brawl_3v3", "wall_obstacle_grinder", "race_death_hammer", "reconnect_chaos", "edge_fuzz")
NET_PROFILES = ("clean", "wifi", "rough", "burst_loss")


def stop_server_graceful(proc: subprocess.Popen) -> None:
    try:
        if proc.poll() is None:
            proc.communicate(input=b"stop\n", timeout=8)
    except (subprocess.TimeoutExpired, BrokenPipeError, OSError):
        proc.kill()
        proc.wait()


def wait_server_port(log_path: Path, proc: subprocess.Popen, timeout: float = 10.0) -> int:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if log_path.is_file():
            txt = log_path.read_text(errors="replace")
            m = re.search(r"Bound to 127\.0\.0\.1:(\d+)", txt)
            if m and "Server running" in txt:
                return int(m[1])
        if proc.poll() is not None:
            raise RuntimeError(f"loci2d exited early ({proc.returncode})")
        time.sleep(0.02)
    raise RuntimeError("loci2d did not bind within timeout")


def point_inside_obstacle(px: float, py: float, margin: float = 1.5) -> Optional[str]:
    for obs in OBSTACLES:
        if obs["shape"] == "aabb":
            hw = obs["w"] * 0.5 - margin
            hh = obs["h"] * 0.5 - margin
            if hw > 0 and hh > 0 and abs(px - obs["x"]) < hw and abs(py - obs["y"]) < hh:
                return obs["name"]
        else:
            r = obs["r"] - margin
            if r > 0 and math.hypot(px - obs["x"], py - obs["y"]) < r:
                return obs["name"]
    return None


def near_obstacle_or_wall(px: float, py: float, dist_thresh: float = 42.0) -> bool:
    if abs(px) >= 498.0 - dist_thresh or abs(py) >= 498.0 - dist_thresh:
        return True
    for obs in OBSTACLES:
        if obs["shape"] == "aabb":
            dx = max(0.0, abs(px - obs["x"]) - obs["w"] * 0.5)
            dy = max(0.0, abs(py - obs["y"]) - obs["h"] * 0.5)
            if math.hypot(dx, dy) <= dist_thresh:
                return True
        else:
            if math.hypot(px - obs["x"], py - obs["y"]) - obs["r"] <= dist_thresh:
                return True
    return False


def choose_comp(rng: random.Random) -> List[str]:
    if rng.random() < 0.65:
        return [rng.choice(HERO_CYCLE) for _ in range(6)]
    # Structured 3v3 comps (Tank/Fighter + DPS + Support)
    melees = ["warrior", "arya"]
    dps = ["archer", "mage"]
    sups = ["cleric", "enchanter"]
    t1 = [rng.choice(melees), rng.choice(dps), rng.choice(sups)]
    t2 = [rng.choice(melees), rng.choice(dps), rng.choice(sups)]
    rng.shuffle(t1)
    rng.shuffle(t2)
    return t1 + t2


def verify_invariants(match_dir: Path, clients: List[LociProtoClient],
                      replay_ok: bool, mode: str) -> Tuple[List[str], dict, List[dict]]:
    failures: List[str] = []
    evidence: dict = {}
    dash_telemetry: List[dict] = []

    if not replay_ok:
        failures.append("replay_diverged")

    server_log = (match_dir / "server.log").read_text(errors="replace")
    if re.search(r"stack traceback:|LUA ERROR|panicked at|fatal error", server_log, re.IGNORECASE):
        failures.append("lua_or_rust_runtime_error")

    csv_path = match_dir / "server.csv"
    if not csv_path.is_file():
        failures.append("missing_server_csv")
        return failures, evidence, dash_telemetry

    rows_by_ent: Dict[int, List[dict]] = {}
    dead_pos_hp_ticks: List[int] = []
    zero_hp_alive_streaks: Dict[int, int] = Counter()
    oob_hits = 0
    nan_hits = 0
    obs_pen_hits = 0
    neg_stat_hits = 0

    with csv_path.open(newline="", errors="replace") as f:
        reader = csv.DictReader(f)
        for row in reader:
            try:
                if any(row.get(k) in (None, "") for k in ("entity_id", "tick", "pos_x", "pos_y")):
                    continue
                eid = int(row["entity_id"])
                tick = int(row["tick"])
                x = float(row["pos_x"])
                y = float(row["pos_y"])
                vx = float(row.get("vel_x") or row.get("vx") or 0.0)
                vy = float(row.get("vel_y") or row.get("vy") or 0.0)
            except (KeyError, ValueError, TypeError):
                continue

            if not all(math.isfinite(v) for v in (x, y, vx, vy)):
                nan_hits += 1
                continue

            if abs(x) > 502.0 or abs(y) > 502.0:
                oob_hits += 1

            # Check static obstacle penetration only for player entities
            etype = row.get("entity_type", "")
            if etype in ("Player", "PLAYER", "0", ""):
                if point_inside_obstacle(x, y, margin=2.0) is not None and eid in {
                    c.my_entity_id for c in clients if c.my_entity_id is not None
                }:
                    obs_pen_hits += 1

            rows_by_ent.setdefault(eid, []).append({
                "tick": tick, "x": x, "y": y, "vx": vx, "vy": vy
            })

    if nan_hits > 0:
        failures.append("nan_or_inf_state")
    if oob_hits > 0:
        failures.append("out_of_bounds")
    if obs_pen_hits > 3:
        failures.append("obstacle_penetration")

    # Client-observed property invariants (Card #133, entity ID preservation, negative stats)
    for c in clients:
        if c.initial_entity_id is None:
            failures.append("client_never_joined")
            break
        if len(set(c.entity_id_history)) > 1:
            failures.append("reconnect_entity_mismatch")
        ent = c.my_entity()
        if ent is not None:
            hp = ent.prop_float("hp", 1.0)
            mana = ent.prop_float("mana", 0.0)
            shield = ent.prop_float("shield", 0.0)
            if mana < -0.5 or shield < -0.5:
                neg_stat_hits += 1
            if ent.prop_bool("is_dead", False) and hp > 0.01:
                dead_pos_hp_ticks.append(c.last_tick)
            if hp <= 0.0 and not ent.prop_bool("is_dead", False):
                zero_hp_alive_streaks[c.my_entity_id or 0] += 1

    # Also parse whirlwind_dash telemetry across ALL 6 players
    for c in clients:
        for tick, act_eid, ab_id, ax, ay in c.actions_seen:
            if ab_id == 3:
                ent = c.entities.get(act_eid)
                cname = ent.props.get("character_name", "").lower() if ent else ""
                if cname == "arya" and act_eid in rows_by_ent:
                    traj = rows_by_ent[act_eid]
                    t0 = next((r for r in traj if r["tick"] >= tick), None)
                    t8 = next((r for r in traj if r["tick"] >= tick + 8), None)
                    t12 = next((r for r in traj if r["tick"] >= tick + 12), None)
                    if t0 and t8:
                        d8 = math.hypot(t8["x"] - t0["x"], t8["y"] - t0["y"])
                        d12 = math.hypot(t12["x"] - t0["x"], t12["y"] - t0["y"]) if t12 else d8
                        dash_telemetry.append({
                            "tick": tick,
                            "entity_id": act_eid,
                            "mode": mode,
                            "start_x": round(t0["x"], 2),
                            "start_y": round(t0["y"], 2),
                            "disp_8t": round(d8, 2),
                            "disp_12t": round(d12, 2),
                            "near_obstacle": near_obstacle_or_wall(t0["x"], t0["y"]),
                        })
        break  # actions_seen is broadcast to all clients; one client is enough

    if dead_pos_hp_ticks:
        failures.append("dead_with_positive_hp")
        evidence["dead_pos_hp_ticks"] = dead_pos_hp_ticks[:10]
    if any(v > 2 for v in zero_hp_alive_streaks.values()):
        failures.append("zero_hp_not_dead")
    if neg_stat_hits > 0:
        failures.append("invalid_stat_value")

    evidence.update({
        "nan_hits": nan_hits,
        "oob_hits": oob_hits,
        "obs_pen_hits": obs_pen_hits,
        "dash_samples": len(dash_telemetry),
        "unique_failures": sorted(set(failures)),
    })
    return sorted(set(failures)), evidence, dash_telemetry


def run_match(repo_dir: Path, work_dir: Path, seed: int, mode: str,
              profile: str, duration_sec: float = 20.0) -> dict:
    work_dir.mkdir(parents=True, exist_ok=True)
    binary = repo_dir / "bin/loci2d"
    scripts_dir = repo_dir / "server/scripts"
    server_log = work_dir / "server.log"
    server_csv = work_dir / "server.csv"
    replay_file = work_dir / "match.loci"

    rng = random.Random(seed)
    target_comp = choose_comp(rng)
    env = dict(
        os.environ,
        BIND_ADDR="127.0.0.1:0",
        TICK_RATE=str(TICK_RATE),
        CLIENT_TIMEOUT_SECS="100",
        SESSION_GRACE_PERIOD_SECS="30",
    )
    cmd = [
        str(binary),
        "--scripts-dir", str(scripts_dir),
        "--map", "default_arena",
        "--seed", str(seed),
        "--record", str(replay_file),
        "--record-csv", str(server_csv),
        "--log-level", "info",
    ]

    clients: List[LociProtoClient] = []
    proxies: List[UdpChaosProxy] = []
    replay_ok = False
    replay_desync_tick: Optional[int] = None
    infra_error: Optional[str] = None

    try:
        with ExitStack() as stack:
            log_fh = stack.enter_context(server_log.open("wb"))
            server = subprocess.Popen(
                cmd, cwd=work_dir, env=env,
                stdin=subprocess.PIPE, stdout=log_fh, stderr=subprocess.STDOUT,
            )
            stack.callback(stop_server_graceful, server)
            port = wait_server_port(server_log, server, timeout=10.0)

            for idx in range(6):
                p = UdpChaosProxy("127.0.0.1", port, profile=profile, seed=seed + idx + 1)
                listen_port = p.start()
                proxies.append(p)
                stack.callback(p.stop)
                c = LociProtoClient("127.0.0.1", listen_port, f"Bot_{idx + 1}")
                c.send_join(use_token=False)
                clients.append(c)
                stack.callback(c.close)

            # Wait up to 5s for all 6 clients to spawn
            join_deadline = time.monotonic() + 5.0
            while time.monotonic() < join_deadline:
                now = time.monotonic()
                for c in clients:
                    c.poll(now)
                if all(c.my_entity_id is not None for c in clients):
                    break
                time.sleep(0.02)

            # Cycle heroes via ability_id=999 until each bot matches target_comp
            for step in range(len(HERO_CYCLE)):
                now = time.monotonic()
                all_matched = True
                for idx, c in enumerate(clients):
                    c.poll(now)
                    ent = c.my_entity()
                    cur_hero = ent.props.get("character_name", "arya").lower() if ent else "arya"
                    if cur_hero != target_comp[idx]:
                        all_matched = False
                        c.send_action(999, 0.0, 0.0)
                if all_matched:
                    break
                time.sleep(0.08)

            # Run combat/chaos loop
            start_t = time.monotonic()
            end_t = start_t + duration_sec
            blackout_done = False
            next_action_t = [start_t + rng.uniform(0.05, 0.25) for _ in range(6)]

            while time.monotonic() < end_t:
                now = time.monotonic()
                elapsed = now - start_t

                if mode == "reconnect_chaos" and not blackout_done and elapsed > duration_sec * 0.35:
                    blackout_done = True
                    victim = rng.randrange(6)
                    proxies[victim].trigger_blackout(rng.uniform(4.5, 5.8))

                for idx, c in enumerate(clients):
                    c.poll(now)
                    ent = c.my_entity()
                    if ent is None:
                        continue

                    if mode == "wall_obstacle_grinder":
                        target_obs = OBSTACLES[(idx + int(elapsed / 3)) % len(OBSTACLES)]
                        dx = target_obs["x"] - ent.x
                        dy = target_obs["y"] - ent.y
                    elif mode == "race_death_hammer":
                        dx = -ent.x + rng.uniform(-8, 8)
                        dy = -ent.y + rng.uniform(-8, 8)
                    else:
                        # Aim/move toward nearest enemy or center
                        my_team = ent.props.get("team", "1")
                        enemies = [
                            e for e in c.entities.values()
                            if e.id != ent.id and e.props.get("team") and e.props.get("team") != my_team
                            and not e.prop_bool("is_dead", False)
                        ]
                        if enemies:
                            nearest = min(enemies, key=lambda e: (e.x - ent.x) ** 2 + (e.y - ent.y) ** 2)
                            dx = nearest.x - ent.x
                            dy = nearest.y - ent.y
                        else:
                            dx = -ent.x
                            dy = -ent.y

                    dist = math.hypot(dx, dy)
                    if dist > 1e-4:
                        ux, uy = dx / dist, dy / dist
                    else:
                        ux, uy = 1.0, 0.0

                    if mode == "brawl_3v3" and dist < 12.0 and ent.props.get("character_name", "").lower() in ("archer", "mage", "cleric"):
                        c.send_move(-ux, -uy)
                    else:
                        c.send_move(ux, uy)

                    if now >= next_action_t[idx]:
                        next_action_t[idx] = now + rng.uniform(0.18, 0.45)
                        if mode == "edge_fuzz" and rng.random() < 0.25:
                            ab = rng.choice([0, 5, 998, 999, 65535])
                            ax, ay = rng.choice([(0.0, 0.0), (9999.0, -9999.0), (ux, uy)])
                        else:
                            ab = rng.choice([1, 1, 2, 3, 4])
                            scale = rng.uniform(0.3, 1.0)
                            ax, ay = ux * scale, uy * scale
                        c.send_action(ab, ax, ay)

                time.sleep(1.0 / 30.0)

        # Server stopped gracefully on ExitStack exit; verify replay
        if replay_file.is_file():
            rep = subprocess.run(
                [str(binary), "--replay", str(replay_file), "--verify", "--log-level", "warn"],
                cwd=work_dir, env=env, capture_output=True, text=True, timeout=30, check=False,
            )
            replay_ok = rep.returncode == 0
            if not replay_ok:
                m_desync = re.search(r"Desync Tick:\s*(\d+)", (rep.stdout or "") + "\n" + (rep.stderr or ""))
                if m_desync:
                    replay_desync_tick = int(m_desync[1])
    except Exception as exc:
        infra_error = str(exc)

    failures, evidence, dash_telemetry = verify_invariants(work_dir, clients, replay_ok, mode)
    if replay_desync_tick is not None:
        evidence["desync_tick"] = replay_desync_tick
    proxy_totals = {f"bot_{i+1}": dict(p.stats) for i, p in enumerate(proxies)}

    return {
        "seed": seed,
        "mode": mode,
        "profile": profile,
        "comp": target_comp,
        "duration_sec": duration_sec,
        "infra_error": infra_error,
        "replay_verified": replay_ok,
        "failures": failures,
        "evidence": evidence,
        "dash_telemetry": dash_telemetry,
        "proxy_totals": proxy_totals,
    }


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", type=Path, required=True)
    ap.add_argument("--work", type=Path, required=True)
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--mode", default="brawl_3v3")
    ap.add_argument("--profile", default="clean")
    ap.add_argument("--duration", type=float, default=15.0)
    args = ap.parse_args()
    res = run_match(args.repo, args.work, args.seed, args.mode, args.profile, args.duration)
    print(json.dumps({k: v for k, v in res.items() if k != "proxy_totals"}, indent=2))
