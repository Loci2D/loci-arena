#!/usr/bin/env python3
"""Portable multi-arena orchestrator for Loci Arena CPU regression & chaos testing."""

import argparse
import concurrent.futures
import json
import random
import shutil
import subprocess
import sys
import threading
import time
from collections import defaultdict
from datetime import datetime
from pathlib import Path
from typing import Dict, List, Optional

from arena_geometry import ArenaGeometry, prepare_arena_stage
from chaos_3v3 import MODES, NET_PROFILES, run_match
from report_generator import generate_report
from sdk_headless_torture import run_sdk_torture

PRESETS = {
    "smoke": {
        "workers": 2,
        "max_runs": 6,
        "sdk_runs": 2,
        "soak_segments": 0,
        "soak_duration": 60.0,
        "duration_choices": (10.0,),
    },
    "gate": {
        "workers": 8,
        "max_runs": 1000,
        "sdk_runs": 120,
        "soak_segments": 6,
        "soak_duration": 600.0,
        "duration_choices": (18.0, 22.0, 28.0),
    },
    "heavy": {
        "workers": 12,
        "max_runs": 5000,
        "sdk_runs": 400,
        "soak_segments": 12,
        "soak_duration": 600.0,
        "duration_choices": (18.0, 22.0, 28.0),
    },
    "custom": {
        "workers": 4,
        "max_runs": 100,
        "sdk_runs": 20,
        "soak_segments": 0,
        "soak_duration": 600.0,
        "duration_choices": (18.0, 22.0, 28.0),
    },
}


def dir_size_bytes(path: Path) -> int:
    total = 0
    for p in path.rglob("*"):
        if p.is_file():
            try:
                total += p.stat().st_size
            except OSError:
                pass
    return total


def _read_text_strip(path: Path, default: str = "-") -> str:
    try:
        return path.read_text(encoding="utf-8").strip()
    except OSError:
        return default


def _git_rev(repo: Path) -> str:
    try:
        r = subprocess.run(
            ["git", "-C", str(repo), "rev-parse", "--short", "HEAD"],
            capture_output=True, text=True, timeout=5, check=False,
        )
        return r.stdout.strip() if r.returncode == 0 else "-"
    except Exception:
        return "-"


def _compute_dash_stats(records_by_skill: Dict[str, List[dict]]) -> dict:
    out = {}
    for sk, rows in sorted(records_by_skill.items()):
        open_rows = [r for r in rows if not r.get("near_obstacle")]
        open_n = len(open_rows)
        disps = sorted(float(r.get("disp_8t", 0.0)) for r in open_rows)
        short_all = sum(1 for r in open_rows if float(r.get("disp_8t", 0.0)) < 10.0)
        short_clean = sum(
            1
            for r in open_rows
            if float(r.get("disp_8t", 0.0)) < 10.0
            and not r.get("had_cc", False)
            and not r.get("died_in_window", False)
        )

        def pct(arr: List[float], q: float) -> float:
            if not arr:
                return 0.0
            return round(arr[min(len(arr) - 1, int(len(arr) * q))], 2)

        out[sk] = {
            "total": len(rows),
            "open_n": open_n,
            "open_short_lt10": short_all,
            "open_short_pct": round(short_all * 100.0 / open_n, 2) if open_n else 0.0,
            "open_short_no_cc_death": short_clean,
            "open_short_no_cc_death_pct": round(short_clean * 100.0 / open_n, 2) if open_n else 0.0,
            "p5": pct(disps, 0.05),
            "med": pct(disps, 0.50),
            "p95": pct(disps, 0.95),
            "max": round(disps[-1], 2) if disps else 0.0,
        }
    return out


def main() -> None:
    default_repo = Path(__file__).resolve().parents[3]
    ap = argparse.ArgumentParser(description="Portable multi-arena CPU regression suite orchestrator.")
    ap.add_argument("--repo", type=Path, default=None, help="Path to loci-arena repository root.")
    ap.add_argument("--out-dir", type=Path, default=None, help="Output directory for summary, logs and repros.")
    ap.add_argument("--root", type=Path, default=None, help="Legacy root (<root>/repo and <root>/outputs/cpu).")
    ap.add_argument("--profile", choices=tuple(PRESETS.keys()), default="gate")
    ap.add_argument("--smoke-test", action="store_true", help="Alias for --profile smoke.")
    ap.add_argument("--workers", type=int, default=None)
    ap.add_argument("--max-runs", type=int, default=None)
    ap.add_argument("--sdk-runs", type=int, default=None)
    ap.add_argument("--soak-segments", type=int, default=None)
    ap.add_argument("--soak-duration", type=float, default=None)
    ap.add_argument("--duration-hours", type=float, default=None)
    ap.add_argument("--deadline", default=None, help="ISO timestamp deadline (optional).")
    ap.add_argument("--arenas", default="mata_mata,mata_mata_grande")
    ap.add_argument("--love-bin", type=Path, default=None)
    ap.add_argument("--max-repro-gb", type=float, default=5.0)
    ap.add_argument("--baseline", type=Path, default=None)
    ap.add_argument("--seed", type=int, default=20261218)
    args = ap.parse_args()

    profile = "smoke" if args.smoke_test else args.profile
    preset = PRESETS[profile]

    if args.root is not None:
        root = args.root.resolve()
        repo = (args.repo or (root / "repo")).resolve()
        out_dir = (args.out_dir or (root / "outputs/cpu")).resolve()
    else:
        repo = (args.repo or default_repo).resolve()
        stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        out_dir = (args.out_dir or (repo / "replays" / f"qa_run_{stamp}")).resolve()

    workers = args.workers if args.workers is not None else int(preset["workers"])
    max_runs = args.max_runs if args.max_runs is not None else int(preset["max_runs"])
    sdk_target = args.sdk_runs if args.sdk_runs is not None else int(preset["sdk_runs"])
    soak_segments = args.soak_segments if args.soak_segments is not None else int(preset["soak_segments"])
    soak_duration = args.soak_duration if args.soak_duration is not None else float(preset["soak_duration"])
    duration_choices = tuple(preset["duration_choices"])
    arenas = [a.strip() for a in args.arenas.split(",") if a.strip()]

    baseline_path = args.baseline or (repo / "docs/qa/baseline-2026-12-07/cpu_summary.json")
    repro_root = out_dir / "repros"
    scratch_root = out_dir / "scratch"
    stage_root = out_dir / "_arena_stages"
    for d in (out_dir, repro_root, scratch_root, stage_root):
        d.mkdir(parents=True, exist_ok=True)

    love_bin: Optional[Path] = args.love_bin
    if love_bin is None:
        which_love = shutil.which("love")
        if which_love:
            love_bin = Path(which_love)
    has_love = bool(love_bin and love_bin.is_file() and (repo / "client/loci2d").exists())

    deadline_ts: Optional[float] = None
    if args.deadline:
        deadline_ts = datetime.fromisoformat(args.deadline).timestamp()
    elif args.duration_hours is not None:
        deadline_ts = time.time() + args.duration_hours * 3600.0

    geometries: Dict[str, ArenaGeometry] = {}
    for arena in arenas:
        prepare_arena_stage(repo, stage_root, arena)
        geometries[arena] = ArenaGeometry.load(repo, arena)

    start_wall = time.time()
    summary = {
        "profile": profile,
        "arenas": arenas,
        "git_rev": _git_rev(repo),
        "loci2d_version": _read_text_strip(repo / ".loci2d-version"),
        "sdk_version": _read_text_strip(repo / ".loci2d-sdk-version"),
        "started_at": datetime.now().isoformat(timespec="seconds"),
        "updated_at": datetime.now().isoformat(timespec="seconds"),
        "elapsed_sec": 0.0,
        "chaos_runs": 0,
        "chaos_ok": 0,
        "chaos_fail": 0,
        "chaos_infra": 0,
        "sdk_runs": 0,
        "sdk_ok": 0,
        "sdk_fail": 0,
        "soak_runs": 0,
        "soak_max_rss_mb": 0.0,
        "soak_max_p99_ms": 0.0,
        "soak_history": [],
        "dash_samples": 0,
        "dash_stats": {},
        "arena_stats": {
            a: {"chaos_runs": 0, "chaos_ok": 0, "chaos_fail": 0, "chaos_infra": 0, "sdk_runs": 0, "sdk_ok": 0}
            for a in arenas
        },
        "failure_signatures": defaultdict(lambda: {"count": 0, "deterministic_count": 0, "example_dir": ""}),
    }

    dash_log = out_dir / "dash_telemetry.jsonl"
    ww_dash_log = out_dir / "whirlwind_dash_telemetry.jsonl"
    dash_by_skill: Dict[str, List[dict]] = defaultdict(list)
    lock = threading.Lock()
    max_repro_bytes = int(args.max_repro_gb * 1024 * 1024 * 1024)

    def deadline_reached() -> bool:
        return deadline_ts is not None and time.time() >= deadline_ts

    def save_summary() -> None:
        with lock:
            summary["updated_at"] = datetime.now().isoformat(timespec="seconds")
            summary["elapsed_sec"] = round(time.time() - start_wall, 1)
            summary["dash_stats"] = _compute_dash_stats(dash_by_skill)
            ser = dict(summary)
            ser["failure_signatures"] = dict(summary["failure_signatures"])
            tmp = (out_dir / "summary.json").with_suffix(".tmp")
            tmp.write_text(json.dumps(ser, indent=2) + "\n", encoding="utf-8")
            tmp.replace(out_dir / "summary.json")
            generate_report(out_dir, baseline_path if baseline_path.is_file() else None)

    def handle_chaos_result(res: dict, work_dir: Path) -> None:
        arena = res.get("arena", arenas[0])
        is_det = False
        if res["failures"]:
            confirm_dir = scratch_root / f"confirm_{res['seed']}_{threading.get_ident()}"
            confirm = run_match(
                repo,
                confirm_dir,
                res["seed"],
                res["mode"],
                res["profile"],
                min(15.0, res["duration_sec"]),
                arena=arena,
                stage_root=stage_root,
                geometry=geometries[arena],
            )
            is_det = bool(set(res["failures"]) & set(confirm["failures"]))
            shutil.rmtree(confirm_dir, ignore_errors=True)

        with lock:
            summary["chaos_runs"] += 1
            ast = summary["arena_stats"][arena]
            ast["chaos_runs"] += 1

            if res.get("dash_telemetry"):
                with dash_log.open("a", encoding="utf-8") as f_all, ww_dash_log.open("a", encoding="utf-8") as f_ww:
                    for item in res["dash_telemetry"]:
                        line = json.dumps(item) + "\n"
                        f_all.write(line)
                        if item.get("skill") == "whirlwind_dash":
                            f_ww.write(line)
                        dash_by_skill[item.get("skill", "unknown")].append(item)
                        summary["dash_samples"] += 1

            if res.get("infra_error") and not res.get("failures"):
                summary["chaos_infra"] += 1
                ast["chaos_infra"] += 1
                shutil.rmtree(work_dir, ignore_errors=True)
                return

            if not res["failures"]:
                summary["chaos_ok"] += 1
                ast["chaos_ok"] += 1
                shutil.rmtree(work_dir, ignore_errors=True)
                return

            summary["chaos_fail"] += 1
            ast["chaos_fail"] += 1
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
                    dest = sig_dir / f"seed_{res['seed']}_{arena}_{res['mode']}_{res['profile']}"
                    if not dest.exists():
                        shutil.move(str(work_dir), str(dest))
                        (dest / "result.json").write_text(
                            json.dumps({**res, "deterministic": is_det}, indent=2), encoding="utf-8"
                        )
                        if not rec["example_dir"]:
                            rec["example_dir"] = str(dest.relative_to(out_dir))
                        kept = True
            if not kept:
                shutil.rmtree(work_dir, ignore_errors=True)

    def run_sdk_worker() -> None:
        if not has_love or sdk_target <= 0 or love_bin is None:
            return
        rng_sdk = random.Random(args.seed + 101)
        sdk_workers = min(2, max(1, workers // 4))
        combos = [
            (arenas[i % len(arenas)], ("clean", "wifi", "rough")[i % 3], (4600, 5200, 6200)[i % 3], ("outage", "reconnected", "held")[i % 3])
            for i in range(sdk_target)
        ]

        def _one(idx: int) -> None:
            if deadline_reached():
                return
            arena, prof, outage_ms, phase = combos[idx]
            swd = scratch_root / f"sdk_{idx}"
            sres = run_sdk_torture(
                repo, love_bin, swd, rng_sdk.randrange(1, 2**31),
                profile=prof, outage_ms=outage_ms, phase=phase,
                arena=arena, stage_root=stage_root,
            )
            with lock:
                summary["sdk_runs"] += 1
                ast = summary["arena_stats"][arena]
                ast["sdk_runs"] += 1
                if not sres["failures"] and not sres["infra_error"]:
                    summary["sdk_ok"] += 1
                    ast["sdk_ok"] += 1
                    shutil.rmtree(swd, ignore_errors=True)
                else:
                    summary["sdk_fail"] += 1
                    dest = repro_root / "sdk_failures" / f"sdk_{idx}_{arena}"
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    if dir_size_bytes(repro_root) < max_repro_bytes and not dest.exists():
                        shutil.move(str(swd), str(dest))
                        (dest / "result.json").write_text(json.dumps(sres, indent=2), encoding="utf-8")
                    else:
                        shutil.rmtree(swd, ignore_errors=True)

        with concurrent.futures.ThreadPoolExecutor(max_workers=sdk_workers) as sdk_pool:
            list(sdk_pool.map(_one, range(sdk_target)))

    def run_soak_worker() -> None:
        if soak_segments <= 0:
            return
        rng_soak = random.Random(args.seed + 202)
        for seg in range(soak_segments):
            if deadline_reached():
                break
            arena = arenas[seg % len(arenas)]
            soak_wd = scratch_root / f"soak_{seg}_{arena}"
            soak_seed = rng_soak.randrange(1, 2**31)
            res_json = soak_wd / "soak_result.json"
            soak_script = Path(__file__).resolve().parent / "soak_runner.py"
            proc = subprocess.run(
                [
                    sys.executable,
                    str(soak_script),
                    "--repo", str(repo),
                    "--work", str(soak_wd),
                    "--seed", str(soak_seed),
                    "--duration", str(soak_duration),
                    "--arena", arena,
                    "--stage-root", str(stage_root),
                    "--out-json", str(res_json),
                ],
                capture_output=True,
                text=True,
                timeout=soak_duration + 180,
                check=False,
            )
            if res_json.is_file():
                try:
                    soak_res = json.loads(res_json.read_text(encoding="utf-8"))
                except Exception as exc:
                    soak_res = {
                        "seed": soak_seed,
                        "arena": arena,
                        "duration_sec": soak_duration,
                        "infra_error": f"soak_result_parse_error: {exc}",
                        "replay_verified": False,
                        "failures": [],
                        "rss_start_mb": 0.0,
                        "rss_max_mb": 0.0,
                        "rss_end_mb": 0.0,
                        "tick_dt_p50_ms": 0.0,
                        "tick_dt_p95_ms": 0.0,
                        "tick_dt_p99_ms": 0.0,
                        "tick_dt_max_ms": 0.0,
                    }
            else:
                soak_res = {
                    "seed": soak_seed,
                    "arena": arena,
                    "duration_sec": soak_duration,
                    "infra_error": f"soak_runner_rc_{proc.returncode}: {(proc.stderr or '').strip()[:300]}",
                    "replay_verified": False,
                    "failures": [],
                    "rss_start_mb": 0.0,
                    "rss_max_mb": 0.0,
                    "rss_end_mb": 0.0,
                    "tick_dt_p50_ms": 0.0,
                    "tick_dt_p95_ms": 0.0,
                    "tick_dt_p99_ms": 0.0,
                    "tick_dt_max_ms": 0.0,
                }
            with lock:
                summary["soak_runs"] += 1
                summary["soak_max_rss_mb"] = max(summary["soak_max_rss_mb"], soak_res["rss_max_mb"])
                summary["soak_max_p99_ms"] = max(summary["soak_max_p99_ms"], soak_res["tick_dt_p99_ms"])
                summary["soak_history"].append(soak_res)
                if soak_res["failures"] or soak_res["infra_error"]:
                    for sig in soak_res["failures"]:
                        rec = summary["failure_signatures"][sig]
                        rec["count"] += 1
                    dest = repro_root / "soak_failures" / f"soak_{seg}_{arena}"
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    if not dest.exists():
                        shutil.move(str(soak_wd), str(dest))
                        (dest / "result.json").write_text(json.dumps(soak_res, indent=2), encoding="utf-8")
                    else:
                        shutil.rmtree(soak_wd, ignore_errors=True)
                else:
                    shutil.rmtree(soak_wd, ignore_errors=True)
            save_summary()

    print(
        f"[CPU-SUITE] profile={profile} workers={workers} max_runs={max_runs} "
        f"sdk={sdk_target if has_love else 0} soak={soak_segments}x{int(soak_duration)}s "
        f"arenas={arenas} out={out_dir}",
        flush=True,
    )

    sdk_thread = threading.Thread(target=run_sdk_worker, daemon=True)
    soak_thread = threading.Thread(target=run_soak_worker, daemon=True)
    sdk_thread.start()
    soak_thread.start()

    rng = random.Random(args.seed)
    combos = [(a, m, p) for m in MODES for p in NET_PROFILES for a in arenas]
    last_report = time.time()
    submitted = 0

    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        in_flight: Dict[concurrent.futures.Future, Path] = {}

        def submit_next() -> bool:
            nonlocal submitted
            if submitted >= max_runs or deadline_reached():
                return False
            arena, mode, prof = combos[submitted % len(combos)]
            seed = rng.randrange(1, 2**31)
            dur = rng.choice(duration_choices)
            wd = scratch_root / f"run_{submitted}_{seed}"
            fut = pool.submit(
                run_match, repo, wd, seed, mode, prof, dur,
                arena=arena, stage_root=stage_root, geometry=geometries[arena],
            )
            in_flight[fut] = wd
            submitted += 1
            return True

        for _ in range(workers):
            if not submit_next():
                break

        while in_flight:
            done, _ = concurrent.futures.wait(in_flight.keys(), return_when=concurrent.futures.FIRST_COMPLETED)
            for fut in done:
                wd = in_flight.pop(fut)
                res = fut.result()
                handle_chaos_result(res, wd)
                submit_next()

            if summary["chaos_runs"] % 20 == 0 or (time.time() - last_report) >= 60.0:
                save_summary()
                last_report = time.time()
                print(
                    f"[CPU-SUITE] chaos={summary['chaos_runs']}/{max_runs} "
                    f"(ok={summary['chaos_ok']}, fail={summary['chaos_fail']}, infra={summary['chaos_infra']}) "
                    f"sdk={summary['sdk_ok']}/{summary['sdk_runs']} "
                    f"soak={summary['soak_runs']}/{soak_segments} "
                    f"dash={summary['dash_samples']} elapsed={round(time.time() - start_wall, 1)}s",
                    flush=True,
                )

    sdk_thread.join()
    soak_thread.join()
    save_summary()
    shutil.rmtree(scratch_root, ignore_errors=True)
    print(
        f"[CPU-SUITE] Finished in {round(time.time() - start_wall, 1)}s: "
        f"chaos={summary['chaos_ok']}/{summary['chaos_runs']} ok, "
        f"sdk={summary['sdk_ok']}/{summary['sdk_runs']} ok, "
        f"soak={summary['soak_runs']} runs, dash={summary['dash_samples']}",
        flush=True,
    )


if __name__ == "__main__":
    main()
