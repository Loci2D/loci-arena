#!/usr/bin/env python3
"""Markdown report generator for cpu_suite executions."""

import json
from datetime import datetime
from pathlib import Path
from typing import Optional

from compare_baseline import render_comparison_markdown


def load_json_safe(path: Optional[Path], default=None):
    if path and path.is_file():
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            pass
    return default


def generate_report(out_dir: Path, baseline_path: Optional[Path] = None) -> Path:
    cpu_sum = load_json_safe(out_dir / "summary.json", {})
    baseline = load_json_safe(baseline_path, None)

    lines = [
        "# Relatório — Suíte de QA e Regressão (`cpu_suite`)",
        "",
        f"Atualizado em: `{datetime.now().isoformat(timespec='seconds')}`",
        "",
    ]
    if cpu_sum:
        lines += [
            f"- **Perfil:** `{cpu_sum.get('profile', '-')}` | **Arenas:** `{', '.join(cpu_sum.get('arenas', []))}`",
            f"- **Versões:** `git={cpu_sum.get('git_rev', '-')}` | `loci2d={cpu_sum.get('loci2d_version', '-')}` | `sdk={cpu_sum.get('sdk_version', '-')}`",
            f"- **Partidas 3v3 executadas:** {cpu_sum.get('chaos_runs', 0)} (OK: {cpu_sum.get('chaos_ok', 0)}, Falhas: {cpu_sum.get('chaos_fail', 0)}, Infra: {cpu_sum.get('chaos_infra', 0)})",
            f"- **Testes SDK Headless LÖVE2D:** {cpu_sum.get('sdk_runs', 0)} (OK: {cpu_sum.get('sdk_ok', 0)}, Falhas: {cpu_sum.get('sdk_fail', 0)})",
            f"- **Segmentos Soak Test:** {cpu_sum.get('soak_runs', 0)} (RSS máx: {cpu_sum.get('soak_max_rss_mb', 0)} MB, Tick p99 máx: {cpu_sum.get('soak_max_p99_ms', 0)} ms)",
            f"- **Amostras de Dash (Card #149):** {cpu_sum.get('dash_samples', 0)}",
            "",
        ]

        arena_stats = cpu_sum.get("arena_stats", {})
        if arena_stats:
            lines += [
                "## Resultados por Arena",
                "",
                "| Arena | Chaos Runs | OK | Falhas | Infra | SDK OK/Total |",
                "| :--- | :---: | :---: | :---: | :---: | :---: |",
            ]
            for a_name, st in sorted(arena_stats.items()):
                lines.append(
                    f"| `{a_name}` | {st.get('chaos_runs', 0)} | {st.get('chaos_ok', 0)} | "
                    f"{st.get('chaos_fail', 0)} | {st.get('chaos_infra', 0)} | "
                    f"{st.get('sdk_ok', 0)}/{st.get('sdk_runs', 0)} |"
                )
            lines.append("")

        lines += ["## Assinaturas de Falha", ""]
        sigs = cpu_sum.get("failure_signatures", {})
        if sigs:
            for sig, info in sorted(sigs.items(), key=lambda kv: -kv[1].get("count", 0)):
                lines.append(
                    f"- `{sig}`: **{info.get('count', 0)}x** | determinística={info.get('deterministic_count', 0)} "
                    f"| exemplo: `{info.get('example_dir', '-')}`"
                )
        else:
            lines.append("- Nenhuma falha registrada.")
        lines.append("")

        dash_stats = cpu_sum.get("dash_stats", {})
        if dash_stats:
            lines += [
                "## Telemetria de Dashes (Card #149)",
                "",
                "| Skill | Total | Aberto (`n`) | `<10u` Total | `<10u` sem CC/morte | `disp_8t` (`p5 / med / p95 / máx`) |",
                "| :--- | :---: | :---: | :---: | :---: | :---: |",
            ]
            for sk, st in sorted(dash_stats.items()):
                lines.append(
                    f"| `{sk}` | {st.get('total', 0)} | {st.get('open_n', 0)} | "
                    f"{st.get('open_short_lt10', 0)} ({st.get('open_short_pct', 0.0):.1f}%) | "
                    f"{st.get('open_short_no_cc_death', 0)} ({st.get('open_short_no_cc_death_pct', 0.0):.1f}%) | "
                    f"{st.get('p5', 0.0):.2f} / {st.get('med', 0.0):.2f} / {st.get('p95', 0.0):.2f} / {st.get('max', 0.0):.2f} |"
                )
            lines.append("")

        if baseline:
            dash_jsonl = out_dir / "dash_telemetry.jsonl"
            _, comp_md = render_comparison_markdown(
                baseline, cpu_sum, dash_jsonl if dash_jsonl.is_file() else None
            )
            lines.append(comp_md)
    else:
        lines.append("- Aguardando primeiros resultados da suíte CPU.")

    out = out_dir / "REPORT.md"
    tmp = out.with_suffix(".tmp")
    tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
    tmp.replace(out)
    return out
