#!/usr/bin/env python3
"""3v3 multi-scenario chaos match runner, multi-arena invariant checker, and dash telemetry."""

import csv
import json
import math
import os
import random
import re
import subprocess
import time
from collections import Counter
from contextlib import ExitStack
from pathlib import Path
from typing import Dict, List, Optional, Tuple

from arena_geometry import ArenaGeometry, prepare_arena_stage
from loci_proto_client import LociProtoClient
from udp_chaos_proxy import UdpChaosProxy

HERO_CYCLE = ["arya", "warrior", "archer", "mage", "cleric", "enchanter"]
TICK_RATE = 30

MODES = ("brawl_3v3", "wall_obstacle_grinder", "race_death_hammer", "reconnect_chaos", "edge_fuzz")
NET_PROFILES = ("clean", "wifi", "rough", "burst_loss")

DASH_SKILLS = {
    ("arya", 3): "whirlwind_dash",
    ("archer", 3): "tactical_roll",
    ("warrior", 2): "shield_bash",
    ("warrior", 4): "earthquake_slam",
}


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


def choose_comp(rng: random.Random) -> List[str]:
    if rng.random() < 0.65:
        return [rng.choice(HERO_CYCLE) for _ in range(6)]
    melees = ["warrior", "arya"]
    dps = ["archer", "mage"]
    sups = ["cleric", "enchanter"]
    t1 = [rng.choice(melees), rng.choice(dps), rng.choice(sups)]
    t2 = [rng.choice(melees), rng.choice(dps), rng.choice(sups)]
    rng.shuffle(t1)
    rng.shuffle(t2)
    return t1 + t2


def _hero_and_window_flags(
    clients: List[LociProtoClient], eid: int, tick: int
) -> Tuple[str, bool, bool]:
    """Return (hero_name_at_tick, had_cc_in_8t, died_in_8t) from client entity_history."""
    hist: List[Tuple[int, str, bool, float, float]] = []
    for c in clients:
        h = c.entity_history.get(eid)
        if h and len(h) > len(hist):
            hist = h

    hero = ""
    if hist:
        prior = [row for row in hist if row[0] <= tick]
        if prior:
            hero = prior[-1][1]
        else:
            hero = hist[0][1]
    if not hero:
        for c in clients:
            ent = c.entities.get(eid)
            if ent is not None:
                hero = ent.props.get("character_name", "").lower()
                if hero:
                    break

    had_cc = False
    died = False
    for t, _cname, is_dead, stunned_until, paralyzed_until in hist:
        if tick <= t <= tick + 8:
            if is_dead:
                died = True
            if t < stunned_until or t < paralyzed_until:
                had_cc = True
    return hero, had_cc, died


def verify_invariants(
    match_dir: Path,
    clients: List[LociProtoClient],
    replay_ok: bool,
    mode: str,
    geometry: ArenaGeometry,
    arena: str,
) -> Tuple[List[str], dict, List[dict]]:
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
    obs_pen_names: List[str] = []
    neg_stat_hits = 0

    player_eids = {c.my_entity_id for c in clients if c.my_entity_id is not None}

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

            etype = row.get("entity_type", "")
            is_player = etype in ("Player", "PLAYER", "0", "") or eid in player_eids

            if is_player and eid in player_eids:
                if geometry.is_out_of_bounds(x, y):
                    oob_hits += 1
                obs_name = geometry.point_inside_permanent_obstacle(x, y)
                if obs_name is not None:
                    obs_pen_hits += 1
                    if len(obs_pen_names) < 8 and obs_name not in obs_pen_names:
                        obs_pen_names.append(obs_name)

            rows_by_ent.setdefault(eid, []).append({
                "tick": tick, "x": x, "y": y, "vx": vx, "vy": vy
            })

    if nan_hits > 0:
        failures.append("nan_or_inf_state")
    if oob_hits > 0:
        failures.append("out_of_bounds")
    if obs_pen_hits > 3:
        failures.append("obstacle_penetration")
        evidence["obs_pen_names"] = obs_pen_names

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

    # Expanded dash telemetry across all Card #149 dash skills
    seen_actions = set()
    for c in clients:
        for tick, act_eid, ab_id, _ax, _ay in c.actions_seen:
            key = (tick, act_eid, ab_id)
            if key in seen_actions:
                continue
            seen_actions.add(key)
            if act_eid not in rows_by_ent:
                continue
            cname, had_cc, died_in_window = _hero_and_window_flags(clients, act_eid, tick)
            skill_name = DASH_SKILLS.get((cname, ab_id))
            if not skill_name:
                continue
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
                    "arena": arena,
                    "mode": mode,
                    "hero": cname,
                    "skill": skill_name,
                    "start_x": round(t0["x"], 2),
                    "start_y": round(t0["y"], 2),
                    "disp_8t": round(d8, 2),
                    "disp_12t": round(d12, 2),
                    "near_obstacle": geometry.near_obstacle_or_wall(t0["x"], t0["y"]),
                    "had_cc": had_cc,
                    "died_in_window": died_in_window,
                })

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


def run_match(
    repo_dir: Path,
    work_dir: Path,
    seed: int,
    mode: str,
    profile: str,
    duration_sec: float = 20.0,
    arena: str = "mata_mata_grande",
    stage_root: Optional[Path] = None,
    geometry: Optional[ArenaGeometry] = None,
) -> dict:
    work_dir.mkdir(parents=True, exist_ok=True)
    binary = repo_dir / "bin/loci2d"
    if geometry is None:
        geometry = ArenaGeometry.load(repo_dir, arena)
    if stage_root is None:
        stage_root = work_dir / "_stage"
        prepare_arena_stage(repo_dir, stage_root, arena)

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
        "--scripts-dir", str(stage_root),
        "--map", arena,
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

            join_deadline = time.monotonic() + 5.0
            while time.monotonic() < join_deadline:
                now = time.monotonic()
                for c in clients:
                    c.poll(now)
                if all(c.my_entity_id is not None for c in clients):
                    break
                time.sleep(0.02)

            for _step in range(len(HERO_CYCLE)):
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

            start_t = time.monotonic()
            end_t = start_t + duration_sec
            blackout_done = False
            next_action_t = [start_t + rng.uniform(0.05, 0.25) for _ in range(6)]
            grinder_list = geometry.grinder_targets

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

                    if mode == "wall_obstacle_grinder" and grinder_list:
                        # Pair bots (0+1, 2+3, 4+5) to press together against the same obstacle/bridge edge
                        pair_idx = idx // 2
                        target_obs = grinder_list[(pair_idx + int(elapsed / 4.0)) % len(grinder_list)]
                        dx = float(target_obs["x"]) - ent.x
                        dy = float(target_obs["y"]) - ent.y
                    elif mode == "race_death_hammer":
                        dx = -ent.x + rng.uniform(-8, 8)
                        dy = -ent.y + rng.uniform(-8, 8)
                    else:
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

    failures, evidence, dash_telemetry = verify_invariants(
        work_dir, clients, replay_ok, mode, geometry, arena
    )
    if replay_desync_tick is not None:
        evidence["desync_tick"] = replay_desync_tick
    proxy_totals = {f"bot_{i+1}": dict(p.stats) for i, p in enumerate(proxies)}

    return {
        "seed": seed,
        "arena": arena,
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
    ap.add_argument("--arena", default="mata_mata_grande")
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--mode", default="brawl_3v3")
    ap.add_argument("--profile", default="clean")
    ap.add_argument("--duration", type=float, default=15.0)
    args = ap.parse_args()
    res = run_match(args.repo.resolve(), args.work.resolve(), args.seed, args.mode, args.profile, args.duration, arena=args.arena)
    print(json.dumps({k: v for k, v in res.items() if k != "proxy_totals"}, indent=2))
