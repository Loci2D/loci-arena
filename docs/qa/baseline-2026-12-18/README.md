# Linha de Base QA — Rodada 2 (`2026-12-18`, `i7-12700`)

> **Card de Origem:** [#168 — Rodada 2 — Suíte QA Massiva Multi-Arena](https://trello.com/c/38B7Gm7z)  
> **Spec de Demandas Derivadas:** [docs/qa-round2-fixes-spec.md](../../qa-round2-fixes-spec.md)  
> **Hardware / Perfil:** Intel Core i7-12700 · Perfil `heavy` (`12` workers chaos + `2` SDK + `1` soak em paralelo) · Duração total: `11.191,9s` (`3h06m`)  
> **Versões Testadas:** `loci-arena` (`origin/develop` `a0e2981` + suíte `0dc3726`) · `loci2d v0.6.5-rev.8` · `sdk-love2d v0.6.9`

Este diretório preserva os resumos leves da **Rodada 2** para comparação direta contra a [Rodada 1 (`2026-12-07`)](../baseline-2026-12-07/README.md) e referência para a **Rodada 3**.

---

## 1. KPIs da Suíte CPU

Fontes: [cpu_summary.json](cpu_summary.json) · [comparison_vs_2026-12-07.md](comparison_vs_2026-12-07.md)

| Métrica | Resultado | Detalhamento |
| :--- | :---: | :--- |
| **Partidas 3v3 (`chaos_runs`)** | **5.000** (`4.975 OK` / `25 fail` / `0 infra`) | `mata_mata`: `2.485/2.500` OK · `mata_mata_grande`: `2.490/2.500` OK |
| **Testes SDK Headless (`sdk_runs`)** | **400** (`393 OK` / `7 fail` / `98,25%`) | `mata_mata`: `199/200` OK · `mata_mata_grande`: `194/200` OK |
| **Segmentos Soak (`soak_runs`, `12 × 600s` = 2h)** | **12 / 12 `replay_verified`** | `RSS` estável entre `18,4 MB` e `19,43 MB` (`0` falhas funcionais, `0` leaks) |
| **Telemetria de Dashes (`dash_samples`)** | **43.949 amostras** | `4` skills (`whirlwind_dash`, `tactical_roll`, `shield_bash`, `earthquake_slam`) |

---

## 2. Bloqueadores da Rodada 1 Zerados

Todos os bloqueadores estruturais levantados na [Rodada 1](../baseline-2026-12-07/README.md) caíram a **zero**:

| Assinatura / Métrica | Rodada 1 | Rodada 2 | Referência |
| :--- | :---: | :---: | :--- |
| `replay_diverged` + `soak_replay_diverged` | `4.224` + soaks | **`0`** (`5.412 / 5.412` replays OK) | [Card #153](https://trello.com/c/ZuBmjI27) |
| `obstacle_penetration` | `535` | **`0`** | [Card #152](https://trello.com/c/tyCnkNv6) |
| `lua_or_rust_runtime_error` | `624` | **`0`** *(incl. limite de 100k instruções em 3v3)* | PR `#153` / [Card #169](https://trello.com/c/lxYEZsl3) |
| `dead_with_positive_hp` | `2` | **`0`** | PR `#125` / [Card #133](https://trello.com/c/kTRH5Qa5) |
| `whirlwind_dash` `< 10u` (campo aberto) | `31,0%` (`4.905/15.804`) | **`0,0%`** (`0/190`, `p5=37.43u`, `p50=39.93u`) | [Card #149](https://trello.com/c/rVX0jIXS) |

---

## 3. Triagem das 3 Pendências Remanescentes

Os detalhes técnicos completos e especificações de correção estão documentados em [docs/qa-round2-fixes-spec.md](../../qa-round2-fixes-spec.md):

1. **`out_of_bounds` (`25 / 5.000` = `0,5%`, `0` determinísticas em rerun — Bug Real #1 no `loci-arena`):**
   - `15` em `mata_mata`, `10` em `mata_mata_grande`; `17` em `brawl_3v3`, `4` em `edge_fuzz`, `4` em `reconnect_chaos` (`4` em rede `clean`).
   - **25 / 25** ocorrências eram **jogadores mortos** (`vel = (0,0)`) que mantiveram colisão física sólida na engine Rust e foram empurrados por jogadores vivos (`d = 4.00u`) para o abismo (`~`) ou para fora dos limites da arena. **0 jogadores vivos** escaparam da arena.
2. **`sdk_server_kept_moving` (`7 / 400` = `1,75%` — Bug Real #2 em `sdk-love2d` + `loci2d`):**
   - **7 / 7** ocorreram exclusivamente em `profile=rough`, `outage=6200ms`, `phase=held` (`0` em `clean` e `wifi`; `0` troca de `entity_id`; `0` `replay_diverged`).
   - Em `6/6` de `mata_mata_grande` o boneco andou `59` ticks até travar no muro (`x = 77.0702`); em `1/1` de `mata_mata` andou `39` ticks até travar em `x = 52.2601`. A janela de stop de `60 ms` (`3` pacotes) do SDK + aceitação de `MoveIntent` com `sequence_id` antigo no servidor permitem que perda em rajada ou reordenação deixe o personagem andando após soltar a tecla.
3. **`soak_max_p99_ms = 822,35 ms` (Artefato de Medição da Suíte):**
   - Todos os 12 segmentos registraram `tick_dt_p50_ms = 0,0 ms` — prova de que múltiplos pacotes UDP recebidos durante pausas do GIL Python (12 chaos + 2 SDK + 1 soak no mesmo processo) foram carimbados com o mesmo `now` em `LociProtoClient.poll(now)`. Já corrigido com isolamento de `soak_runner.py` em subprocesso separado e timestamp por pacote.

---

## 4. Telemetria de Dashes (Card #149)

| Skill | Total (`n`) | Aberto `>42u` (`n`) | Aberto `<10u` Total | Aberto `<10u` sem CC/morte | Aberto `disp_8t` (`p5 / med / p95 / máx`) |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `whirlwind_dash` | `20.742` | `190` | `0 (0,0%)` | `0 (0,0%)` | `37.43 / 39.93 / 39.93 / 41.58` |
| `tactical_roll` | `9.196` | `101` | `0 (0,0%)` | `0 (0,0%)` | `25.79 / 30.00 / 30.00 / 32.62` |
| `shield_bash` | `8.583` | `80` | `0 (0,0%)` | `0 (0,0%)` | `19.99 / 20.00 / 22.34 / 22.37` |
| `earthquake_slam` | `5.428` | `67` | `1 (1,5%)` | `1 (1,5%)` | `10.72 / 19.60 / 25.67 / 27.30` |

> *Nota:* a única amostra `<10u` em campo aberto (`earthquake_slam`, `disp_8t = 2.68u`) corresponde a comportamento esperado, pois a habilidade usa `TeamUtils.resolve_aim_and_range` (alcance proporcional à distância da mira).

---

## 5. Arquivos Preservados Neste Diretório

- [cpu_summary.json](cpu_summary.json) — Agregado numérico da Rodada 2 (`5.000` chaos, `400` SDK, `12` soak, `43.949` dashes).
- [comparison_vs_2026-12-07.md](comparison_vs_2026-12-07.md) — Comparativo automático gerado por `compare_baseline.py`.
- [README.md](README.md) — Resumo e triagem da Rodada 2.
