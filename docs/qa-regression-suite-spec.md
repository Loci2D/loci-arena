# Especificação — Suíte Exaustiva de QA e Gate de Regressão (`cpu_suite`)

> **Status:** Ativa (Rodada 2 concluída; Rodada 3 planejada)  
> **Referência do Projeto:** Loci Arena (`loci2d` Rust + `sdk-love2d` + regras Lua em `server/scripts/default_arena/`)  
> **Card Principal:** [#143 — Suíte exaustiva de Fuzzing 3v3, Chaos de Rede, Soak e Determinismo](https://trello.com/c/yxVHku61) · **Rodada 2:** [#168](https://trello.com/c/38B7Gm7z)  
> **Implementação Versionada:** [scripts/qa/cpu_suite/](../scripts/qa/cpu_suite/)  
> **Linha de Base (Rodada 1):** [docs/qa/baseline-2026-12-07/README.md](qa/baseline-2026-12-07/README.md)  
> **Linha de Base (Rodada 2):** [docs/qa/baseline-2026-12-18/README.md](qa/baseline-2026-12-18/README.md)  
> **Spec de Demandas Pós-Rodada 2:** [docs/qa-round2-fixes-spec.md](qa-round2-fixes-spec.md)

---

## 1. Contexto e Objetivo

Os testes unitários em Lua ([scripts/run_tests.sh](../scripts/run_tests.sh)) validam módulos isolados e casos determinísticos de regras, mas não exercitam o trio completo em execução contínua:

$$\text{Engine } \texttt{loci2d} \;\longleftrightarrow\; \text{SDK LÖVE2D } (\texttt{loci.lua} + \texttt{movement\_sync.lua}) \;\longleftrightarrow\; \text{Regras Lua 3v3}$$

Bugs críticos de sistema — como dessincronização de replay (`.loci`), condições de corrida no mesmo tick antes do flush do `CommandBuffer`, penetração em obstáculos sob colisão múltipla entre jogadores, vazamentos de memória e falhas de reconexão UDP — só se manifestam sob alto volume de partidas 3v3 com estresse real de rede.

Esta especificação define a **`cpu_suite`** como um **gate de regressão automatizado** para validar correções estruturais, comparar rodadas contra uma linha de base objetiva e gerar provas reproduzíveis antes de releases ou após mudanças críticas de física, mapas e netcode.

---

## 2. Arquitetura e Componentes

Os scripts residem em [scripts/qa/cpu_suite/](../scripts/qa/cpu_suite/) e operam em quatro frentes coordenadas por `orchestrator.py`:

1. **Fuzzing & Chaos 3v3 (`chaos_3v3.py`, `udp_chaos_proxy.py`, `loci_proto_client.py`, `game_packets_pb2.py`):**
   - Sobe uma instância real de `bin/loci2d` por partida com `--record` (`.loci`) e `--record-csv` (`server.csv`), conectando 6 bots via protocolo Protobuf (`docs/lib/game_packets.proto`).
   - Rotaciona todos os 6 heróis (`ability_id = 999`) e as 4 skills em **5 cenários**: `brawl_3v3`, `wall_obstacle_grinder`, `race_death_hammer`, `reconnect_chaos` e `edge_fuzz`.
   - Injeta condições adversas por cliente através do `UdpChaosProxy` em **4 perfis**: `clean`, `wifi`, `rough` e `burst_loss` (latência, jitter, perda em rajada, reordenação, duplicação e blackouts).
   - Ao término da partida, executa `bin/loci2d --replay match.loci --verify` e verifica invariantes sobre `server.log`, `server.csv` e estado recebido pelos clientes. Quando encontra falha, reexecuta o mesmo `seed` uma vez para marcar `deterministic: true/false` e preserva até 30 repros por assinatura.
2. **SDK Headless Torture (`sdk_headless_torture.py`):**
   - Executa o cliente LÖVE2D real (`client/loci2d` — `loci.lua` e `movement_sync.lua`) em modo headless sob perda/outage no `UdpChaosProxy`, validando `on_connection_lost`, `on_reconnected` e consistência pós-reconexão.
3. **Soak Test Contínuo (`soak_runner.py`):**
   - Executa partidas 3v3 de longa duração (`600s` por segmento na Rodada 1), amostrando `VmRSS` (`/proc/<pid>/status`), latência de tick e verificando `--replay --verify` ao encerrar.
4. **Agregação e Relatório (`report_generator.py`):**
   - Consolida `summary.json`, contagens determinísticas e métricas auxiliares em Markdown.

---

## 3. Catálogo de Invariantes e Telemetria

| Assinatura | O que verifica | Impacto no jogo se ocorrer |
| :--- | :--- | :--- |
| `replay_diverged` | `bin/loci2d --replay --verify` diverge do estado gravado ao vivo | Replays `.loci` não reproduzem fielmente a partida, inviabilizando depuração e auditoria |
| `lua_or_rust_runtime_error` | `stack traceback:`, `LUA ERROR`, `panicked at` ou `fatal error` em `server.log` | Crash da partida ou falha silenciosa de habilidade/regra em runtime |
| `obstacle_penetration` | Posição de jogador dentro de obstáculo sólido (`margin = 2.0u`, `> 3` hits) | Jogadores atravessam paredes/caixas ou sofrem teleporte brusco ao se separar |
| `dead_with_positive_hp` | Entidade com `is_dead = true` e `hp > 0.01` | Jogador abatido exibe barra de vida preenchida |
| `zero_hp_not_dead` | Entidade com `hp <= 0` e `is_dead = false` por `> 2` amostras | Jogador com 0 de vida continua vivo/agindo na arena |
| `nan_or_inf_state` | Posição ou velocidade `NaN`/`Inf` em `server.csv` | Corrupção numérica da simulação física |
| `out_of_bounds` | Jogador fora dos limites caminháveis da arena | Jogador escapa do mapa |
| `client_never_joined` | Algum dos 6 bots não conclui o join | Falha de handshake/sessão no servidor |
| `reconnect_entity_mismatch` | `entity_id` muda após reconexão | Jogador perde controle/estado original ao reconectar |
| `invalid_stat_value` | `mana < -0.5` ou `shield < -0.5` | Subtração sem clamp corrompendo recursos/escudo |
| `soak_server_exited_*` / `soak_replay_diverged` | Queda prematura ou desync de replay em segmento de soak | Instabilidade ou erro acumulado em partidas longas |

Além das assinaturas binárias de falha, `chaos_3v3.py` coleta **telemetria quantitativa de `whirlwind_dash`** (`disp_8t`, `disp_12t`, `near_obstacle`), gravada em `whirlwind_dash_telemetry.jsonl`.

---

## 4. Linha de Base (Rodada 1 — `2026-12-07`) e Estado Atual

Os números completos da Rodada 1 (`5.350` partidas 3v3, `668` testes SDK, `80` segmentos de soak, `17.463` amostras de dash e torneio RL 3v3 de `4.096` partidas) estão registrados em [docs/qa/baseline-2026-12-07/README.md](qa/baseline-2026-12-07/README.md).

Resumo da situação frente à `develop` atual:
- **Fechados após a Rodada 1:**
  - `lua_or_rust_runtime_error` (`624` hits — `core/combat_system.lua:218`) → corrigido em `fb2fc46`.
  - `dead_with_positive_hp` (`2` hits determinísticos) → corrigido via PR `#125` ([Card #133](https://trello.com/c/kTRH5Qa5)).
- **Abertos (motivam a Rodada 2):**
  - `replay_diverged` (`4.224` hits / `3.954` det.) → [Card #153](https://trello.com/c/ZuBmjI27).
  - `obstacle_penetration` (`535` hits / `312` det.) → [Card #152](https://trello.com/c/tyCnkNv6).
  - `whirlwind_dash` curtos `< 10u` fora de obstáculos (`31,0%`) → [Card #149](https://trello.com/c/rVX0jIXS).
  - Colisão na ponte / limites do mapa novo → [Card #150](https://trello.com/c/P17sGv6B) *(coberto na atualização multi-arena da suíte)*.

### Rodada 2 (`2026-12-18`, `i7-12700` — `5.000` chaos, `400` SDK, `12 × 600s` soak)
Resultados completos em [docs/qa/baseline-2026-12-18/README.md](qa/baseline-2026-12-18/README.md):
- **Bloqueadores da Rodada 1 zerados:** `replay_diverged` (`0/5.412`), `obstacle_penetration` (`0`), `lua_or_rust_runtime_error` (`0`, incluindo o limite de 100k instruções corrigido no PR `#153` / [Card #169](https://trello.com/c/lxYEZsl3)), `dead_with_positive_hp` (`0`) e `whirlwind_dash < 10u` em campo aberto (`0,0%`, `0/190`).
- **Novas demandas identificadas ([docs/qa-round2-fixes-spec.md](qa-round2-fixes-spec.md)):**
  - `out_of_bounds` (`25/5.000`): 25/25 eram cadáveres sólidos empurrados por jogadores vivos para o abismo/fora da arena (`loci-arena`).
  - `sdk_server_kept_moving` (`7/400`): 7/7 sob `profile=rough`, `outage=6200ms`, `phase=held` por janela curta de redundância de stop (`60 ms`) + aceitação de `MoveIntent` fora de ordem (`sdk-love2d` + `loci2d`).
  - `soak_max_p99_ms` (`822,35 ms` com `p50 = 0,0 ms`): artefato de contenção de GIL em Python, corrigido isolando `soak_runner.py` em subprocesso separado.

---

## 5. Critérios de Aceite (Gate de Regressão — Rodada 2+)

| Métrica / Assinatura | Baseline (Rodada 1) | Meta de Aceite (Rodada 2+) |
| :--- | :---: | :---: |
| `chaos_infra` | `0` | **`0`** |
| `lua_or_rust_runtime_error` | `624` | **`0`** |
| `replay_diverged` | `4.224` | **`0`** |
| `soak_replay_diverged` | presente nos soaks | **`0`** |
| `obstacle_penetration` | `535` | **`0`** |
| `dead_with_positive_hp` | `2` | **`0`** |
| `zero_hp_not_dead` / `nan_or_inf_state` / `out_of_bounds` / `invalid_stat_value` / `reconnect_entity_mismatch` | `0` | **`0`** |
| `sdk_fail` | `0` / `668` | **`0`** |
| `soak_max_rss_mb` | `22.31 MB` | Estável (sem tendência de crescimento) |
| `soak_max_p99_ms` | `36.31 ms` | **`< 45 ms`** (orçamento de 30 Hz = `33.3 ms`) |
| `whirlwind_dash` curtos `< 10u` (`near_obstacle = false`) | `31,0%` (`4.905 / 15.804`) | Queda expressiva (**`< 10%`**, com `0%` sem causa legítima de CC/morte/bodyblock) |

---

## 6. Evoluções Implementadas na Suíte (Rodada 2+)

Os seguintes ajustes foram implementados e versionados em [scripts/qa/cpu_suite/](../scripts/qa/cpu_suite/):

- [x] **CLI portável para qualquer CPU Linux (`orchestrator.py`):** defaults portáveis com `--repo`, `--out-dir`, `--profile` (`smoke`/`gate`/`heavy`), `--duration-hours` / `--max-runs`, `--workers N` e detecção automática de `love` no `PATH` (`--love-bin`).
- [x] **Suporte Multi-Arena (`mata_mata` e `mata_mata_grande`):** alinhado com o [ADR 0001](adr/0001-multi-arena-shared-rules-wrapper.md) via `arena_geometry.py`, carregando os obstáculos e limites caminháveis reais de cada mapa.
- [x] **Telemetria de Dashes expandida:** cobre todos os 4 dashes do Card `#149` (`whirlwind_dash`, `tactical_roll`, `shield_bash`, `earthquake_slam`) com detecção de CC (`stunned`/`paralyzed`) e morte na janela de 8 ticks.
- [x] **Comparador automático de baseline (`compare_baseline.py`):** lê `summary.json` de uma nova execução e gera tabela comparativa contra `docs/qa/baseline-2026-12-07/cpu_summary.json` em Markdown.
- [x] **Perfil rápido pré-PR (`--profile smoke` / `--profile gate`):** execução curta para validar mudanças críticas de física, colisão ou combate antes de abrir PR.
- [x] **Isolamento de subprocesso para `soak_runner.py`:** execução de cada segmento soak em processo Python separado + timestamp por pacote em `loci_proto_client.py`, eliminando interferência de GIL na medição de `tick_dt_p99_ms`.

---

## 7. Política de Armazenamento de Artefatos

- **Versionar no Git:**
  - Esta spec e ADRs relacionados (`docs/`).
  - Os scripts da suíte (`scripts/qa/cpu_suite/`).
  - Relatórios consolidados e resumos leves (JSON/CSV/MD pequenos em `docs/qa/baseline-YYYY-MM-DD/`).
- **Manter fora do Git (`.gitignore` já ignora `replays/`, `*.loci`, `*.log`, `__pycache__/`):**
  - Dumps completos de execução, arquivos `.loci`, `server.csv`, logs brutos, `whirlwind_dash_telemetry.jsonl` e checkpoints `.pt` de treinamento RL.
  - Para compartilhar evidências com o time, compactar apenas 1–2 repros mínimos por bug e anexar diretamente no card correspondente do Trello.

---

## 8. Cadência e Gatilhos de Execução

1. **Rodada 3 (próxima execução completa):** imediatamente após o merge das **Demandas 1 e 2** especificadas em [docs/qa-round2-fixes-spec.md](qa-round2-fixes-spec.md) (`out_of_bounds` em cadáveres sólidos e confiabilidade de `move(0, 0)` sob rede `rough`).
2. **Rodadas seguintes (recorrentes sob demanda):**
   - Atualizações de versão da engine ou do SDK (`.loci2d-version` / `.loci2d-sdk-version`).
   - Marcos pré-release para validação de estabilidade (`soak`) e não-regressão.
   - Alterações estruturais em física, colisão, mapas ou netcode.
