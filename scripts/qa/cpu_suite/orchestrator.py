#!/usr/bin/env python3
"""Master CPU orchestrator pinned to cores 3-5 until Monday 06:45."""

import argparse
import concurrent.futures
import json
import random
import shutil
import time
from collections import defaultdict
from datetime import datetime
from pathlib import Path

from chaos_3v3 import MODES, NET_PROFILES, run_match
from report_generator import generate_report
from sdk_headless_torture import run_sdk_torture
from soak_runner import run_soak_segment


def dir_size_bytes(path: Path) -> int:
    total = 0
    for p in path.rglob("*"):
        if p.is_file():
            try:
                total += p.stat().st_size
            except OSError:
                pass
    return total


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", type=Path, default=Path.home() / "loci-rtx-weekend")
    ap.add_argument("--deadline", default="2026-12-07T06:45:00-04:00")
    ap.add_argument("--max-repro-gb", type=float, default=10.0)
    ap.add_argument("--smoke-test", action="store_true")
    args = ap.parse_args()

    root: Path = args.root.resolve()
    repo = root / "repo"
    out_cpu = root / "outputs/cpu"
    repro_root = out_cpu / "repros"
    scratch_root = out_cpu / "scratch"
    love_bin = root / "tools/squashfs-root/AppRun"
    has_love = love_bin.is_file()
    for d in (out_cpu, repro_root, scratch_root):
        d.mkdir(parents=True, exist_ok=True)

    deadline_ts = datetime.fromisoformat(args.deadline).timestamp()
    if args.smoke_test:
        deadline_ts = time.time() + 120.0

    summary = {
        "chaos_runs": 0, "chaos_ok": 0, "chaos_fail": 0, "chaos_infra": 0,
        "sdk_runs": 0, "sdk_ok": 0, "sdk_fail": 0,
        "soak_runs": 0, "soak_max_rss_mb": 0.0, "soak_max_p99_ms": 0.0,
        "dash_samples": 0,
        "failure_signatures": defaultdict(lambda: {"count": 0, "deterministic_count": 0, "example_dir": ""}),
    }
    dash_log = out_cpu / "whirlwind_dash_telemetry.jsonl"
    rng = random.Random(20261204)
    last_report = time.time()
    max_repro_bytes = int(args.max_repro_gb * 1024 * 1024 * 1024)

    def save_summary() -> None:
        ser = dict(summary)
        ser["failure_signatures"] = dict(summary["failure_signatures"])
        tmp = (out_cpu / "summary.json").with_suffix(".tmp")
        tmp.write_text(json.dumps(ser, indent=2) + "\n")
        tmp.replace(out_cpu / "summary.json")
        generate_report(root)

    def handle_chaos_result(res: dict, work_dir: Path) -> None:
        summary["chaos_runs"] += 1
        if res.get("dash_telemetry"):
            with dash_log.open("a") as f:
                for item in res["dash_telemetry"]:
                    f.write(json.dumps(item) + "\n")
                    summary["dash_samples"] += 1

        if res.get("infra_error") and not res.get("failures"):
            summary["chaos_infra"] += 1
            shutil.rmtree(work_dir, ignore_errors=True)
            return

        if not res["failures"]:
            summary["chaos_ok"] += 1
            shutil.rmtree(work_dir, ignore_errors=True)
            return

        summary["chaos_fail"] += 1
        # Confirm determinism on same seed once
        confirm_dir = scratch_root / f"confirm_{res['seed']}"
        confirm = run_match(repo, confirm_dir, res["seed"], res["mode"], res["profile"], min(15.0, res["duration_sec"]))
        is_det = bool(set(res["failures"]) & set(confirm["failures"]))
        shutil.rmtree(confirm_dir, ignore_errors=True)

        kept = False
        for sig in res["failures"]:
            rec = summary["failure_signatures"][sig]
            rec["count"] += 1
            if is_det:
                rec["deterministic_count"] += 1
            sig_dir = repro_root / sig
            sig_dir.mkdir(parents=True, exist_ok=True)
            existing = list(sig_dir.iterdir())
            if len(existing) < 30 and dir_size_bytes(repro_root) < max_repro_bytes and not kept:
                dest = sig_dir / f"seed_{res['seed']}_{res['mode']}_{res['profile']}"
                if not dest.exists():
                    shutil.move(str(work_dir), str(dest))
                    (dest / "result.json").write_text(json.dumps({**res, "deterministic": is_det}, indent=2))
                    if not rec["example_dir"]:
                        rec["example_dir"] = str(dest.relative_to(root))
                    kept = True
        if not kept:
            shutil.rmtree(work_dir, ignore_errors=True)

    print(f"[CPU-SUITE] Starting (has_love={has_love}, smoke={args.smoke_test})", flush=True)

    if args.smoke_test:
        for i, mode in enumerate(("brawl_3v3", "wall_obstacle_grinder", "race_death_hammer")):
            wd = scratch_root / f"smoke_{i}"
            res = run_match(repo, wd, 1000 + i, mode, "wifi", duration_sec=12.0)
            print(f"[SMOKE-3V3] mode={mode} replay={res['replay_verified']} failures={res['failures']} dash={len(res['dash_telemetry'])}", flush=True)
            handle_chaos_result(res, wd)
        if has_love:
            swd = scratch_root / "smoke_sdk"
            sres = run_sdk_torture(repo, love_bin, swd, 777, profile="wifi", outage_ms=4800, phase="held")
            summary["sdk_runs"] += 1
            if not sres["failures"] and not sres["infra_error"]:
                summary["sdk_ok"] += 1
            else:
                summary["sdk_fail"] += 1
            print(f"[SMOKE-SDK] {sres}", flush=True)
            shutil.rmtree(swd, ignore_errors=True)
        save_summary()
        return

    iteration = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        while time.time() < deadline_ts - 60:
            iteration += 1
            futures = {}
            for slot in range(2):
                seed = rng.randrange(1, 2**31)
                mode = MODES[(iteration + slot) % len(MODES)]
                prof = NET_PROFILES[(iteration + slot) % len(NET_PROFILES)]
                dur = rng.choice([18.0, 22.0, 28.0])
                wd = scratch_root / f"run_{iteration}_{slot}_{seed}"
                futures[pool.submit(run_match, repo, wd, seed, mode, prof, dur)] = wd

            # Alternate third slot between SDK torture and periodic Soak segments
            if has_love and iteration % 4 == 0:
                swd = scratch_root / f"sdk_{iteration}"
                sres = run_sdk_torture(
                    repo, love_bin, swd, rng.randrange(1, 2**31),
                    profile=rng.choice(["clean", "wifi", "rough"]),
                    outage_ms=rng.choice([4600, 5200, 6200]),
                    phase=rng.choice(["outage", "reconnected", "held"]),
                )
                summary["sdk_runs"] += 1
                if not sres["failures"] and not sres["infra_error"]:
                    summary["sdk_ok"] += 1
                    shutil.rmtree(swd, ignore_errors=True)
                else:
                    summary["sdk_fail"] += 1
                    dest = repro_root / "sdk_failures" / f"sdk_{iteration}"
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    if dir_size_bytes(repro_root) < max_repro_bytes:
                        shutil.move(str(swd), str(dest))
                        (dest / "result.json").write_text(json.dumps(sres, indent=2))
                    else:
                        shutil.rmtree(swd, ignore_errors=True)
            elif iteration % 25 == 0 and (deadline_ts - time.time()) > 1200:
                soak_wd = scratch_root / f"soak_{iteration}"
                soak_res = run_soak_segment(repo, soak_wd, rng.randrange(1, 2**31), duration_sec=600.0)
                summary["soak_runs"] += 1
                summary["soak_max_rss_mb"] = max(summary["soak_max_rss_mb"], soak_res["rss_max_mb"])
                summary["soak_max_p99_ms"] = max(summary["soak_max_p99_ms"], soak_res["tick_dt_p99_ms"])
                if soak_res["failures"]:
                    dest = repro_root / "soak_failures" / f"soak_{iteration}"
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    shutil.move(str(soak_wd), str(dest))
                    (dest / "result.json").write_text(json.dumps(soak_res, indent=2))
                else:
                    shutil.rmtree(soak_wd, ignore_errors=True)

            for fut, wd in futures.items():
                res = fut.result()
                handle_chaos_result(res, wd)

            if iteration % 5 == 0 or (time.time() - last_report) >= 600:
                save_summary()
                last_report = time.time()
                print(
                    f"[CPU-SUITE] iter={iteration} chaos={summary['chaos_runs']} "
                    f"(ok={summary['chaos_ok']}, fail={summary['chaos_fail']}) "
                    f"sdk={summary['sdk_runs']} dash={summary['dash_samples']}",
                    flush=True,
                )

    save_summary()
    print("[CPU-SUITE] Deadline reached, clean exit.", flush=True)


if __name__ == "__main__":
    main()
