#!/usr/bin/env python3
"""Long-running 3v3 soak runner measuring VmRSS, tick p50/p95/p99, and replay verification."""

import argparse
import json
import math
import os
import random
import re
import subprocess
import sys
import time
from contextlib import ExitStack
from pathlib import Path
from typing import List, Optional

from arena_geometry import prepare_arena_stage
from loci_proto_client import LociProtoClient

HERO_CYCLE = ["arya", "warrior", "archer", "mage", "cleric", "enchanter"]


def read_rss_mb(pid: int) -> float:
    try:
        status = Path(f"/proc/{pid}/status").read_text()
        m = re.search(r"VmRSS:\s+(\d+)\s+kB", status)
        return int(m[1]) / 1024.0 if m else 0.0
    except OSError:
        return 0.0


def run_soak_segment(repo_dir: Path, work_dir: Path, seed: int, duration_sec: float = 1800.0,
                     arena: str = "mata_mata_grande",
                     stage_root: Optional[Path] = None) -> dict:
    work_dir.mkdir(parents=True, exist_ok=True)
    binary = repo_dir / "bin/loci2d"
    if stage_root is None:
        stage_root = work_dir / "_stage"
        prepare_arena_stage(repo_dir, stage_root, arena)
    server_log = work_dir / "server.log"
    replay_file = work_dir / "soak.loci"

    env = dict(
        os.environ,
        BIND_ADDR="127.0.0.1:0",
        TICK_RATE="30",
        CLIENT_TIMEOUT_SECS="100",
        SESSION_GRACE_PERIOD_SECS="30",
    )
    rng = random.Random(seed)
    rss_samples: List[float] = []
    clients: List[LociProtoClient] = []
    replay_ok = False
    infra_error = None
    failures: List[str] = []

    try:
        with ExitStack() as stack:
            log_fh = stack.enter_context(server_log.open("wb"))
            server = subprocess.Popen(
                [str(binary), "--scripts-dir", str(stage_root), "--map", arena,
                 "--seed", str(seed), "--record", str(replay_file), "--log-level", "info"],
                cwd=work_dir, env=env, stdin=subprocess.PIPE, stdout=log_fh, stderr=subprocess.STDOUT,
            )

            def _stop() -> None:
                try:
                    if server.poll() is None:
                        server.communicate(input=b"stop\n", timeout=10)
                except Exception:
                    server.kill()
                    server.wait()

            stack.callback(_stop)

            deadline = time.monotonic() + 10.0
            port = None
            while time.monotonic() < deadline:
                txt = server_log.read_text(errors="replace") if server_log.is_file() else ""
                m = re.search(r"Bound to 127\.0\.0\.1:(\d+)", txt)
                if m and "Server running" in txt:
                    port = int(m[1])
                    break
                time.sleep(0.02)
            if port is None:
                raise RuntimeError("soak server failed to start")

            for i in range(6):
                c = LociProtoClient("127.0.0.1", port, f"Soak_{i+1}")
                c.send_join(use_token=False)
                clients.append(c)
                stack.callback(c.close)

            start_t = time.monotonic()
            end_t = start_t + duration_sec
            next_rss = start_t
            next_act = [start_t + 0.3 for _ in range(6)]

            while time.monotonic() < end_t:
                if server.poll() is not None:
                    failures.append(f"soak_server_exited_{server.returncode}")
                    break
                now = time.monotonic()
                if now >= next_rss:
                    rss_samples.append(read_rss_mb(server.pid))
                    next_rss = now + 5.0
                for idx, c in enumerate(clients):
                    c.poll(now)
                    ent = c.my_entity()
                    if ent is None:
                        continue
                    dx = -ent.x + rng.uniform(-30, 30)
                    dy = -ent.y + rng.uniform(-30, 30)
                    d = math.hypot(dx, dy) or 1.0
                    c.send_move(dx / d, dy / d)
                    if now >= next_act[idx]:
                        next_act[idx] = now + rng.uniform(0.2, 0.5)
                        ab = 999 if rng.random() < 0.02 else rng.choice([1, 1, 2, 3, 4])
                        c.send_action(ab, dx / d, dy / d)
                time.sleep(1.0 / 30.0)

        if replay_file.is_file():
            replay_ok = subprocess.run(
                [str(binary), "--replay", str(replay_file), "--verify", "--log-level", "warn"],
                cwd=work_dir, env=env, capture_output=True, timeout=60, check=False,
            ).returncode == 0
        if not replay_ok:
            failures.append("soak_replay_diverged")
        if server_log.is_file():
            log_txt = server_log.read_text(errors="replace")
            if re.search(r"stack traceback:|LUA ERROR|panicked at|fatal error", log_txt, re.IGNORECASE):
                failures.append("lua_or_rust_runtime_error")
    except Exception as exc:
        infra_error = str(exc)

    intervals_ms: List[float] = []
    if clients and len(clients[0].tick_timestamps) > 5:
        ts = clients[0].tick_timestamps
        intervals_ms = sorted((ts[i] - ts[i - 1]) * 1000.0 for i in range(1, len(ts)))

    def pct(arr: List[float], p: float) -> float:
        if not arr:
            return 0.0
        return round(arr[min(len(arr) - 1, int(len(arr) * p))], 2)

    return {
        "seed": seed,
        "arena": arena,
        "duration_sec": duration_sec,
        "infra_error": infra_error,
        "replay_verified": replay_ok,
        "failures": failures,
        "rss_start_mb": round(rss_samples[0], 2) if rss_samples else 0.0,
        "rss_max_mb": round(max(rss_samples), 2) if rss_samples else 0.0,
        "rss_end_mb": round(rss_samples[-1], 2) if rss_samples else 0.0,
        "tick_dt_p50_ms": pct(intervals_ms, 0.50),
        "tick_dt_p95_ms": pct(intervals_ms, 0.95),
        "tick_dt_p99_ms": pct(intervals_ms, 0.99),
        "tick_dt_max_ms": round(intervals_ms[-1], 2) if intervals_ms else 0.0,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Run an isolated 3v3 soak segment.")
    ap.add_argument("--repo", type=Path, required=True)
    ap.add_argument("--work", type=Path, required=True)
    ap.add_argument("--seed", type=int, required=True)
    ap.add_argument("--duration", type=float, default=600.0)
    ap.add_argument("--arena", type=str, default="mata_mata_grande")
    ap.add_argument("--stage-root", type=Path, default=None)
    ap.add_argument("--out-json", type=Path, required=True)
    args = ap.parse_args()

    try:
        res = run_soak_segment(
            args.repo.resolve(),
            args.work.resolve(),
            args.seed,
            duration_sec=args.duration,
            arena=args.arena,
            stage_root=args.stage_root.resolve() if args.stage_root else None,
        )
    except Exception as exc:
        print(f"soak_runner fatal error: {exc}", file=sys.stderr)
        return 1

    out_json = args.out_json.resolve()
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(res, indent=2), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
