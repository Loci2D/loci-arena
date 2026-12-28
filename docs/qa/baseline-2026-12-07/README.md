# Linha de Base QA — Rodada 1 (`2026-12-07`, `lades`)

> **Card de Origem:** [#143 — Suíte exaustiva de Fuzzing 3v3, Chaos de Rede, Soak e Determinismo](https://trello.com/c/yxVHku61)  
> **Janela de Execução:** `2026-12-04` → `2026-12-07T07:01:58` (`2.675` iterações até o deadline, `0` falhas de infraestrutura)  
> **Escopo do Snapshot:** `default_arena` com 7 obstáculos estáticos (execução anterior ao merge da arena `mata_mata_grande` e dos PRs `#125`–`#134` na `develop`).

Este diretório preserva os dados resumidos da **Rodada 1** para servir de referência objetiva (**antes vs. depois**) quando a suíte for reexecutada após as correções estruturais em andamento.

---

## 1. KPIs da Suíte CPU

Fonte: [cpu_summary.json](cpu_summary.json)

| Métrica | Resultado | Observação |
| :--- | :---: | :--- |
| **Partidas 3v3 (`chaos_runs`)** | **5.350** (`473 OK` / `4.877 fail`) | `0` falhas de infraestrutura (`chaos_infra = 0`) |
| **Testes SDK Headless (`sdk_runs`)** | **668 / 668 (100% OK)** | `loci.lua` + `movement_sync.lua` sob `UdpChaosProxy` |
| **Segmentos Soak (`soak_runs`, `600s` cada)** | **80** (`max RSS = 22.31 MB`, `max p99 = 36.31 ms`) | Memória estável; falhas ligadas a `combat_system.lua:218` e `replay_diverged` |
| **Telemetria `whirlwind_dash`** | **17.463 linhas** (`17.254` no `cpu_summary.json`) | Ver seção 3 |

---

## 2. Triagem de Assinaturas de Falha

| Assinatura | Total (Determinísticas) | Causa Observada / Hipótese | Status na `develop` / Trello |
| :--- | :---: | :--- | :--- |
| `lua_or_rust_runtime_error` | **624** (`529`) | **100% (30/30 repros + 78/80 soaks)** eram `core/combat_system.lua:218: bad argument #2 to 'format' (number has no integer representation)` em Lua 5.4 | **Corrigido** na `develop` (`fb2fc46`) |
| `dead_with_positive_hp` | **2** (`2`) | Race condition no mesmo tick: dano letal + segundo golpe/cura antes do flush do `CommandBuffer` (`dead_pos_hp_ticks` `881` e `879`) | **Corrigido** na `develop` (PR `#125` / [Card #133](https://trello.com/c/kTRH5Qa5)) |
| `replay_diverged` | **4.224** (`3.954`) | `30/30` repros determinísticos com `0/30` erros de script Lua/Rust; `desync_tick` concentrado no tick `60` (`15/30`), `120` (`4/30`), `240` (`2/30`), `180` (`2/30`), inclusive no perfil `clean` (`7/30`) | **Aberto** — [Card #153](https://trello.com/c/ZuBmjI27) |
| `obstacle_penetration` | **535** (`312`) | `30/30` repros no modo `wall_obstacle_grinder` (mediana `12,5` hits/run, mín. `4`, máx. `38`): dois jogadores colados (`dist = 6.5u`) atravessam `crate_center` / `wall_center_1`, inclusive em rede `clean` com `replay_verified = true` | **Aberto** — [Card #152](https://trello.com/c/tyCnkNv6) |

---

## 3. Linha de Base de `whirlwind_dash` (Card #149)

Referência no Trello: [Card #149](https://trello.com/c/rVX0jIXS) (derivado do #140).

| Grupo | Amostras (`n`) | Curtos (`disp_8t < 10u`) | `disp_8t` (`p5 / med / p95 / máx`) | `disp_12t` (`med / máx`) |
| :--- | :---: | :---: | :---: | :---: |
| `near_obstacle = false` | `15.804` | `4.905` (**31,0%**) | `0.00 / 26.73 / 39.93 / 46.19` | `18.26 / 54.99` |
| `near_obstacle = true` | `1.659` | `302` (**18,2%**) | `0.72 / 37.73 / 39.93 / 42.32` | `39.93 / 52.58` |

---

## 4. Resumo Exploratório — Treino RL 3v3 & Balanceamento (Card #146)

Fontes: [rl_status.json](rl_status.json), [balance_summary.json](balance_summary.json), [balance_matrix.csv](balance_matrix.csv), [balance_report_3v3.md](balance_report_3v3.md) e [rl_live_validation.json](rl_live_validation.json).

- **Treino PPO Self-Play (`rl_status.json`):** `1.878.097.920` passos simulados, `38.210` updates (`10.531,7 steps/s`), liga PFSP com `40` membros, `winrate_vs_opp = 57,14%`, `mean_reward = 0,0073`.
- **Torneio de Balanceamento (`4.096` partidas simuladas):**

| Herói | Partidas | Winrate | Dano Médio | Cura Média | Escudo Médio | Mortes Médias |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **mage** | 4.037 | **42,3%** | 8.542 | 0 | 0 | 1,12 |
| **cleric** | 4.113 | **38,2%** | 5.636 | 4.974 | 1.914 | 0,76 |
| **warrior** | 4.139 | **37,8%** | 5.490 | 0 | 4.000 | 0,19 |
| **enchanter** | 4.095 | **35,5%** | 6.437 | 0 | 6.012 | 0,79 |
| **arya** | 4.121 | **34,8%** | 7.400 | 0 | 0 | 0,86 |
| **archer** | 4.071 | **30,3%** | 7.112 | 0 | 0 | 1,29 |

- **Validação Cruzada no Servidor Real (`rl_live_validation.json`):** `20` partidas 3v3 executadas contra `bin/loci2d`, com **`0/20`** aprovadas no `--replay --verify` (reflexo direto do bug estrutural de replay do [Card #153](https://trello.com/c/ZuBmjI27)).

---

## 5. Arquivos Preservados Neste Diretório

- [cpu_summary.json](cpu_summary.json) — Agregado numérico da suíte CPU (`5.350` chaos, `668` SDK, `80` soak, assinaturas).
- [balance_report_3v3.md](balance_report_3v3.md) — Relatório completo do torneio 3v3 de 4.096 partidas (inclui Top 10 composições).
- [balance_matrix.csv](balance_matrix.csv) — Matriz CSV de métricas por herói.
- [balance_summary.json](balance_summary.json) — Resumo JSON do torneio de balanceamento.
- [rl_status.json](rl_status.json) — Estado final do treino PPO Self-Play.
- [rl_live_validation.json](rl_live_validation.json) — Resultado da validação cruzada contra `bin/loci2d --replay --verify`.
