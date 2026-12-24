#!/usr/bin/env python3
"""Compare a Round 2+ cpu_suite summary.json against the 2026-12-07 baseline."""

import argparse
import json
from pathlib import Path
from typing import Dict, List, Optional, Tuple


def _sig_count(summary: dict, name: str) -> int:
    sigs = summary.get("failure_signatures", {})
    rec = sigs.get(name)
    if isinstance(rec, dict):
        return int(rec.get("count", 0))
    return 0


def _whirlwind_open_metrics(summary: dict, dash_jsonl: Optional[Path] = None) -> Tuple[Optional[float], Optional[float], int]:
    """Return (open_short_pct, open_short_no_cc_death_pct, open_n) for whirlwind_dash."""
    dash_stats = summary.get("dash_stats", {})
    ww = dash_stats.get("whirlwind_dash")
    if isinstance(ww, dict) and ww.get("open_n", 0) > 0:
        return (
            float(ww.get("open_short_pct", 0.0)),
            ww.get("open_short_no_cc_death_pct"),
            int(ww.get("open_n", 0)),
        )
    if dash_jsonl and dash_jsonl.is_file():
        rows = []
        with dash_jsonl.open(encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                d = json.loads(line)
                if d.get("skill", "whirlwind_dash") == "whirlwind_dash" and not d.get("near_obstacle"):
                    rows.append(d)
        if rows:
            n = len(rows)
            short_all = sum(1 for r in rows if float(r.get("disp_8t", 999)) < 10.0)
            short_clean = sum(
                1
                for r in rows
                if float(r.get("disp_8t", 999)) < 10.0
                and not r.get("had_cc", False)
                and not r.get("died_in_window", False)
            )
            return round(short_all * 100.0 / n, 2), round(short_clean * 100.0 / n, 2), n
    return None, None, 0


def evaluate_gate(
    baseline: dict,
    current: dict,
    dash_jsonl: Optional[Path] = None,
) -> Tuple[bool, List[dict]]:
    """Evaluate regression gate criteria from docs/qa-regression-suite-spec.md."""
    checks: List[dict] = []

    def add_zero_check(label: str, base_val: object, cur_val: int) -> None:
        checks.append({
            "metric": label,
            "baseline": str(base_val),
            "current": str(cur_val),
            "target": "0",
            "passed": cur_val == 0,
        })

    add_zero_check("chaos_infra", baseline.get("chaos_infra", 0), int(current.get("chaos_infra", 0)))
    add_zero_check(
        "lua_or_rust_runtime_error",
        _sig_count(baseline, "lua_or_rust_runtime_error"),
        _sig_count(current, "lua_or_rust_runtime_error"),
    )
    add_zero_check(
        "replay_diverged",
        _sig_count(baseline, "replay_diverged"),
        _sig_count(current, "replay_diverged"),
    )
    soak_rep_fail = sum(
        1 for s in current.get("soak_history", []) if not s.get("replay_verified", True)
    )
    add_zero_check("soak_replay_diverged", "presente", soak_rep_fail)
    add_zero_check(
        "obstacle_penetration",
        _sig_count(baseline, "obstacle_penetration"),
        _sig_count(current, "obstacle_penetration"),
    )
    add_zero_check(
        "dead_with_positive_hp",
        _sig_count(baseline, "dead_with_positive_hp"),
        _sig_count(current, "dead_with_positive_hp"),
    )
    for sig in (
        "zero_hp_not_dead",
        "nan_or_inf_state",
        "out_of_bounds",
        "invalid_stat_value",
        "reconnect_entity_mismatch",
        "client_never_joined",
    ):
        add_zero_check(sig, _sig_count(baseline, sig), _sig_count(current, sig))

    add_zero_check("sdk_fail", baseline.get("sdk_fail", 0), int(current.get("sdk_fail", 0)))

    soak_runs = int(current.get("soak_runs", 0))
    p99 = float(current.get("soak_max_p99_ms", 0.0))
    checks.append({
        "metric": "soak_max_p99_ms",
        "baseline": f"{baseline.get('soak_max_p99_ms', 0.0)} ms",
        "current": f"{p99:.2f} ms" if soak_runs > 0 else "N/A (0 soaks)",
        "target": "< 45.0 ms",
        "passed": True if soak_runs == 0 else (p99 < 45.0),
    })

    open_pct, clean_pct, open_n = _whirlwind_open_metrics(current, dash_jsonl)
    if open_n > 0 and open_pct is not None:
        effective = clean_pct if clean_pct is not None else open_pct
        cur_str = f"{open_pct:.1f}% total / {effective:.1f}% sem CC/morte (n={open_n})"
        passed = effective < 10.0
    else:
        cur_str = "N/A (0 amostras)"
        passed = True
    checks.append({
        "metric": "whirlwind_dash <10u (aberto)",
        "baseline": "31.0% (4.905/15.804)",
        "current": cur_str,
        "target": "< 10.0% (sem CC/morte)",
        "passed": passed,
    })

    all_ok = all(c["passed"] for c in checks)
    return all_ok, checks


def render_comparison_markdown(
    baseline: dict,
    current: dict,
    dash_jsonl: Optional[Path] = None,
) -> Tuple[bool, str]:
    all_ok, checks = evaluate_gate(baseline, current, dash_jsonl)
    lines = [
        f"## Comparação com Baseline 2026-12-07 — Veredito: **{'GATE PASS' if all_ok else 'GATE FAIL'}**",
        "",
        "| Critério / Métrica | Baseline (Rodada 1) | Atual | Meta | Status |",
        "| :--- | :---: | :---: | :---: | :---: |",
    ]
    for c in checks:
        st = "PASS" if c["passed"] else "**FAIL**"
        lines.append(
            f"| `{c['metric']}` | {c['baseline']} | {c['current']} | {c['target']} | {st} |"
        )
    lines.append("")
    return all_ok, "\n".join(lines)


def main() -> int:
    ap = argparse.ArgumentParser(description="Compare cpu_suite summary.json against baseline.")
    ap.add_argument(
        "--baseline",
        type=Path,
        default=Path(__file__).resolve().parents[3] / "docs/qa/baseline-2026-12-07/cpu_summary.json",
    )
    ap.add_argument("--current", type=Path, required=True)
    ap.add_argument("--dash-jsonl", type=Path, default=None)
    ap.add_argument("--out", type=Path, default=None)
    args = ap.parse_args()

    baseline = json.loads(args.baseline.read_text(encoding="utf-8"))
    current = json.loads(args.current.read_text(encoding="utf-8"))
    dash_jsonl = args.dash_jsonl
    if dash_jsonl is None:
        cand = args.current.parent / "dash_telemetry.jsonl"
        if cand.is_file():
            dash_jsonl = cand

    all_ok, md = render_comparison_markdown(baseline, current, dash_jsonl)
    print(md)
    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(md + "\n", encoding="utf-8")
    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
