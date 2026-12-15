#!/usr/bin/env python3
"""Consolidated weekend Markdown report generator (CPU + Assets + RL)."""

import json
from datetime import datetime
from pathlib import Path


def load_json_safe(path: Path, default=None):
    if path.is_file():
        try:
            return json.loads(path.read_text())
        except Exception:
            pass
    return default


def generate_report(root: Path) -> Path:
    cpu_sum = load_json_safe(root / "outputs/cpu/summary.json", {})
    assets_man = load_json_safe(root / "outputs/assets/manifest.json", {})
    rl_status = load_json_safe(root / "outputs/rl/status.json", {})
    rl_bal = load_json_safe(root / "outputs/rl/balance_summary.json", {})
    rl_live = load_json_safe(root / "outputs/rl/live_validation.json", {})

    lines = [
        "# Relatório Consolidado — Loci Arena Weekend (`lades` RTX 4090)",
        "",
        f"Atualizado em: `{datetime.now().isoformat(timespec='seconds')}`",
        "",
        "## 1. Suíte Exaustiva de CPU (Fuzzing 3v3, Chaos UDP, SDK & Determinismo)",
        "",
    ]
    if cpu_sum:
        lines += [
            f"- **Partidas 3v3 executadas:** {cpu_sum.get('chaos_runs', 0)} (OK: {cpu_sum.get('chaos_ok', 0)}, Falhas: {cpu_sum.get('chaos_fail', 0)}, Infra: {cpu_sum.get('chaos_infra', 0)})",
            f"- **Testes SDK Headless LÖVE2D:** {cpu_sum.get('sdk_runs', 0)} (OK: {cpu_sum.get('sdk_ok', 0)}, Falhas: {cpu_sum.get('sdk_fail', 0)})",
            f"- **Segmentos Soak Test:** {cpu_sum.get('soak_runs', 0)} (RSS máx: {cpu_sum.get('soak_max_rss_mb', 0)} MB, Tick p99 máx: {cpu_sum.get('soak_max_p99_ms', 0)} ms)",
            f"- **Telemetria `whirlwind_dash` (Card #140):** {cpu_sum.get('dash_samples', 0)} amostras coletadas",
            "",
            "### Assinaturas de Falha Encontradas",
            "",
        ]
        sigs = cpu_sum.get("failure_signatures", {})
        if sigs:
            for sig, info in sorted(sigs.items(), key=lambda kv: -kv[1].get("count", 0)):
                lines.append(
                    f"- `{sig}`: **{info.get('count', 0)}x** | determinística={info.get('deterministic_count', 0)} "
                    f"| exemplo: `{info.get('example_dir', '-')}`"
                )
        else:
            lines.append("- Nenhuma falha registrada até o momento.")
    else:
        lines.append("- Aguardando primeiros resultados da suíte CPU.")

    lines += ["", "## 2. GPU Estágio 1 — Assets Pixel Art (VFX Externos + UI)", ""]
    if assets_man:
        lines += [
            f"- **Status:** {assets_man.get('status', 'em andamento')}",
            f"- **Total de assets gerados:** {assets_man.get('total_images', 0)} imagens ({assets_man.get('total_entries', 0)} itens × {assets_man.get('variants_per_entry', 4)} variantes)",
            f"- **Galeria curável:** `outputs/assets/gallery.html`",
        ]
    else:
        lines.append("- Estágio 1 ainda não iniciou ou está baixando checkpoints.")

    lines += ["", "## 3. GPU Estágio 2 — Bots RL 3v3 (PPO Self-Play) & Balanceamento", ""]
    if rl_status:
        upd = rl_status.get("updates", rl_status.get("update", 0))
        lines += [
            f"- **Passos simulados:** {rl_status.get('total_steps', 0):,}",
            f"- **Atualizações PPO:** {upd:,} | Throughput: {rl_status.get('sps', 0):,.0f} steps/s",
            f"- **Membros na Liga PFSP:** {rl_status.get('league_size', 0)} | Recompensa média: {rl_status.get('mean_reward', 0.0):.4f} | Winrate vs opp: {rl_status.get('winrate_vs_opp', 0.5)*100:.1f}%",
            f"- **Política Lua exportada:** `outputs/rl/lua_export/bot_policy.lua`",
        ]
    else:
        lines.append("- Estágio 2 aguardando conclusão do Estágio 1.")

    if rl_bal:
        lines += [
            "",
            f"### Torneio de Balanceamento 3v3 ({rl_bal.get('matches', 0):,} partidas)",
            "",
            "| Herói | Winrate | Dano Médio | Cura Média | Escudo Médio |",
            "|---|---:|---:|---:|---:|",
        ]
        for h, st in rl_bal.get("heroes", {}).items():
            lines.append(
                f"| **{h}** | {st.get('winrate', 0)*100:.1f}% | {st.get('avg_dmg', 0):.0f} | "
                f"{st.get('avg_heal', 0):.0f} | {st.get('avg_shield', 0):.0f} |"
            )

    if rl_live:
        lines += [
            "",
            f"### Validação Cruzada no Servidor Real `bin/loci2d`",
            f"- Partidas 3v3 reais: {rl_live.get('matches', 0)} | `--replay --verify` OK: {rl_live.get('replays_ok', 0)}/{rl_live.get('matches', 0)}",
        ]

    out = root / "REPORT_WEEKEND.md"
    tmp = out.with_suffix(".tmp")
    tmp.write_text("\n".join(lines) + "\n")
    tmp.replace(out)
    return out
