# Especificação de Demandas — Correções Pós-Rodada 2 de QA (`2026-12-18`)

> **Status:** Em revisão  
> **Origem:** Rodada 2 Massiva da Suíte QA ([docs/qa/baseline-2026-12-18/README.md](qa/baseline-2026-12-18/README.md) · [Card #168](https://trello.com/c/38B7Gm7z))  
> **Versões Base Analisadas:** `loci-arena` (`origin/develop` `a0e2981`), `loci2d` `v0.6.5-rev.8`, `sdk-love2d` `v0.6.9`  
> **Referência da Suíte:** [docs/qa-regression-suite-spec.md](qa-regression-suite-spec.md)

---

## 1. Contexto e Resumo Executivo

A **Rodada 2 Massiva** (`5.000` partidas 3v3 em `mata_mata` e `mata_mata_grande`, `400` testes headless do SDK LÖVE2D, `12 × 600s` segmentos soak e `43.949` amostras de dash) comprovou que **100% dos bloqueadores levantados na Rodada 1 foram zerados**:

| Bloqueador da Rodada 1 | Rodada 1 | Rodada 2 | Situação |
| :--- | :---: | :---: | :--- |
| `replay_diverged` + `soak_replay_diverged` | `4.224` + soaks | **`0`** (`5.412 / 5.412` replays OK) | Resolvido ([Card #153](https://trello.com/c/ZuBmjI27)) |
| `obstacle_penetration` | `535` | **`0`** | Resolvido ([Card #152](https://trello.com/c/tyCnkNv6)) |
| `lua_or_rust_runtime_error` | `624` | **`0`** *(incl. P0 100k instruções)* | Resolvido (PR `#153` / [Card #169](https://trello.com/c/lxYEZsl3)) |
| `dead_with_positive_hp` | `2` | **`0`** | Resolvido (PR `#125` / [Card #133](https://trello.com/c/kTRH5Qa5)) |
| `whirlwind_dash` `< 10u` (campo aberto) | `31,0%` (`4.905/15.804`) | **`0,0%`** (`0/190`) | Resolvido ([Card #149](https://trello.com/c/rVX0jIXS)) |

Dos 3 alertas restantes apontados no [comparativo automático](qa/baseline-2026-12-18/comparison_vs_2026-12-07.md), a triagem identificou exatamente **2 demandas reais de correção de produto** e **1 ajuste de instrumentação na suíte**:

1. **Demanda 1 (`loci-arena`):** Desativar a colisão física de jogadores mortos para eliminar `out_of_bounds` e trancos em cadáveres (`25 / 5.000`).
2. **Demanda 2 (Cross-repo: `sdk-love2d` + `loci2d` Rust):** Garantir confiabilidade da parada `move(0, 0)` sob rede severa (`rough`) para eliminar `sdk_server_kept_moving` (`7 / 400`).
3. **Demanda 3 (`scripts/qa/cpu_suite/` — já aplicada nesta PR):** Isolar `soak_runner.py` em subprocesso separado e carimbar timestamps por pacote em `loci_proto_client.py` para corrigir o artefato de `soak_max_p99_ms = 822,35 ms` (`p50 = 0,0 ms`).

---

## 2. Demanda 1 (`loci-arena`): Desativar Colisão Física de Jogadores Mortos

### 2.1. Problema Percebido em Jogo (Nível Humano)
Quando um jogador é eliminado, seu corpo permanece no chão por até `10s` (`RESPAWN_INTERVAL_TICKS = 300` ticks) aguardando o respawn, mas **continua com colisão física sólida ativa** (`r = 2.0u`, separação `d = 4.00u`) na engine Rust. Quando um jogador vivo caminha ou encerra um dash sobre o cadáver, a física empurra o cadáver pelo mapa — jogando-o para dentro do abismo (`~`) ou para fora dos limites da arena (ex.: `x = 150.62` em `mata_mata`, onde `MAX_X = 150.0`) — além de causar tranco/bodyblock indevido em quem está vivo.

### 2.2. Evidência Quantitativa (Rodada 2)
- **Frequência:** `25 / 5.000` partidas (`0,5%`), sendo `15` em `mata_mata` e `10` em `mata_mata_grande`; `17` em `brawl_3v3`, `4` em `edge_fuzz` e `4` em `reconnect_chaos`, incluindo **`4` ocorrências em rede `clean`**.
- **Padrão 100% consistente:**
  - **25 / 25** ocorrências eram **jogadores mortos** (`[Combat] X foi eliminado`, `vel = (0.0, 0.0)`) sendo empurrados por um jogador vivo colado a exatamente `d = 4.00u` (`2 × PLAYER_COLLIDER_RADIUS`).
  - **0 jogadores vivos** saíram da área caminhável em todas as `5.000` partidas.
  - Exemplos de seeds reprodutíveis localmente (via `replays/round2_heavy/repros/out_of_bounds/`, fora do Git): `seed_1034965452_mata_mata_grande_brawl_3v3_rough`, `seed_109038303_mata_mata_brawl_3v3_wifi`, `seed_2023533022_mata_mata_grande_brawl_3v3_clean`.

### 2.3. Causa Raiz no Código
1. Em [server/scripts/default_arena/respawn_system.lua](../server/scripts/default_arena/respawn_system.lua): `mark_dead(entity_id)` marca `is_dead = "true"` e chama `DashSystem.cancel_dash(entity_id)`. O `cancel_dash` restaura `default_mask` (`SOLID_WALL + PLAYER + TRIGGER_ZONE + PROJECTILE = 15`), mantendo o colisor sólido ativo na engine Rust (`resolve_dynamic_collision`).
2. Em [server/scripts/default_arena/main.lua](../server/scripts/default_arena/main.lua): tanto `on_collision` quanto `on_tick` (`ArenaBounds.resolve_walkable`) ignoram entidades mortas (`if is_player_alive`), portanto nenhum clamp ou projeção de parede atua sobre o cadáver enquanto a física nativa o empurra.

### 2.4. Especificação Técnica da Solução
1. **[server/scripts/default_arena/respawn_system.lua](../server/scripts/default_arena/respawn_system.lua):**
   - Definir/compartilhar as constantes de layer compatíveis com `DashSystem` (`PLAYER = 2`, `default_mask = SOLID_WALL + PLAYER + TRIGGER_ZONE + PROJECTILE = 15`, `dead_mask = 0`).
   - Em `mark_dead(entity_id)`, **após** `DashSystem.cancel_dash(entity_id)`:
     - Chamar `Loci.Commands.set_sensor(entity_id, true)` (se disponível).
     - Chamar `Loci.Commands.set_collision_filter(entity_id, layer_player, 0)` (se disponível).
     - Garantir `Loci.Commands.set_velocity(entity_id, { x = 0, y = 0 })` (se disponível).
   - Em `mark_alive(entity_id)`, **após** `DashSystem.cancel_dash(entity_id)`:
     - Restaurar `Loci.Commands.set_sensor(entity_id, false)` (se disponível).
     - Restaurar `Loci.Commands.set_collision_filter(entity_id, layer_player, default_mask)` (se disponível).
2. **[server/scripts/default_arena/systems/dash_system.lua](../server/scripts/default_arena/systems/dash_system.lua):**
   - **Pitfall crítico:** `DashSystem.end_dash(entity_id)` ou `DashSystem.stop_on_wall(entity_id)` não podem reativar `default_mask` se forem invocados no mesmo tick sobre uma entidade já marcada como morta (ex.: callback/wall-stop residual). Proteger a restauração do filtro verificando `is_dead ~= "true"` (ou `RespawnSystem.is_dead`) antes de aplicar `set_filter(entity_id, normal)`.
3. **[server/scripts/default_arena/main.lua](../server/scripts/default_arena/main.lua):**
   - Garantir em `on_player_join` que o jogador inicialize vivo com `set_sensor(entity_id, false)` e `default_mask`, e verificar que não haja clamp de morte aplicando posição fora da área caminhável.

### 2.5. Critérios de Aceite e Testes Exigidos
- Novos casos unitários em [tests/test_character_and_respawn.lua](../tests/test_character_and_respawn.lua):
  1. `mark_dead` aplica `set_sensor(id, true)` e `set_collision_filter(id, PLAYER, 0)` **depois** de `DashSystem.cancel_dash` (inclusive quando a morte ocorre durante um dash ativo).
  2. Chamada tardia de `DashSystem.end_dash` ou `DashSystem.stop_on_wall` em entidade já morta não restaura o bit `PLAYER` na máscara.
  3. `mark_alive` / `revive_player` restaura `set_sensor(id, false)` e `default_mask`, além do reposicionamento no spawn.
- `./scripts/run_tests.sh` 100% verde.
- Suíte `cpu_suite` (`--profile gate` e Rodada 3 `heavy`) com **`out_of_bounds = 0`** e `replay_diverged = 0`.

---

## 3. Demanda 2 (Cross-repo: `sdk-love2d` + `loci2d`): Confiabilidade de Parada (`move(0, 0)`) sob Rede Severa (`rough`)

### 3.1. Problema Percebido em Jogo (Nível Humano)
Em conexões móveis/Wi-Fi muito instáveis com perda de pacotes e reordenação (`rough`), após reconectar segurando uma direção e soltar a tecla/joystick, o personagem **não para no servidor** — ele continua andando sozinho por `1,3s` a `2,1s` (~86 a 130 unidades) e só para ao bater de frente em uma parede ou obstáculo.

### 3.2. Evidência Quantitativa (Rodada 2)
- **Frequência:** `7 / 400` execuções do teste `sdk_headless_torture` (`1,75%`), falhando exclusivamente com `sdk_server_kept_moving`.
- **Perfil 100% específico:** **7 / 7** ocorreram apenas em `profile=rough` (`delay=90ms`, `jitter=45ms`, `loss=12%`, `reorder=5%`, `burst_prob=1%`), `outage=6200ms`, `phase=held` (`0` falhas em `clean` e `wifi`; `0` troca de `entity_id`; `0` `replay_diverged`).
- **Padrão nos traces:** em `6/6` de `mata_mata_grande`, o ator andou `59` ticks até travar no muro (`x = 77.0702`); em `1/1` de `mata_mata`, andou `39` ticks até travar no muro (`x = 52.2601`). Em `5` dos `7` casos, o servidor iniciou o movimento **depois** do tick em que o ator soltou o input (`rel_t`), confirmando reordenação UDP (um `move(-1, 0)` atrasado chegando depois do `move(0, 0)`) ou rajada de perda cobrindo toda a janela de stop.

### 3.3. Causa Raiz no Código
1. **No SDK Lua ([client/loci2d/loci/init.lua](../client/loci2d/loci/init.lua#L260-L269) e [client/loci2d/loci/network/transport.lua](../client/loci2d/loci/network/transport.lua#L192-L205)):** ao chamar `send_move(0, 0)`, o SDK envia `stop_redundancy_count = 3` pacotes espaçados de `30 ms` (janela total de apenas **`60 ms`**). Expirada essa janela (`_stop_redundancy_remaining == 0`), **o SDK nunca mais reenvia `move(0, 0)`**, mesmo recebendo dezenas de snapshots `world_state` autoritativos mostrando a entidade local ainda com velocidade não-nula (`vel = (-2.2, 0)`).
2. **Na engine Rust (`loci2d`):** embora `GamePacket.sequence_id` seja enviado pelo SDK ([protocol.lua](../client/loci2d/loci/network/protocol.lua)), o servidor aceita `MoveIntent` com `sequence_id` antigo (fora de ordem), permitindo que um `move(-1, 0)` atrasado sobrescreva um `move(0, 0)` mais recente.

### 3.4. Especificação Técnica da Solução (2 Camadas Complementares)
1. **Camada 1 — `sdk-love2d` (principal, `loci/network/transport.lua` + `loci/init.lua`):**
   - Implementar **reconciliação de stop orientada a snapshot** (extensão do ADR 0003): quando `ctx._active_move_dx == 0 and ctx._active_move_dy == 0`, a entidade local existe, não está incapacitada nem em dash (`dashing_until <= cur_tick`), e o snapshot autoritativo mais recente ainda reportar `hypot(auth_vx, auth_vy) > 0.05` após um atraso mínimo desde o último stop (ex.: `>= max(0.150, rtt_est)` com throttling de `0.100–0.150s` e teto de segurança até a velocidade zerar), reenviar `ctx._send_move_packet(0, 0)`.
   - Escalonar a janela inicial de redundância de stop (ex.: `30ms`, `80ms`, `150ms`) para cobrir rajadas maiores que `60ms` sem aumentar tráfego em rede limpa.
   - **Pitfall a evitar:** **nunca** reenviar `move(0, 0)` durante dash/knockback autoritativo (`dashing_until > last_state_tick`) ou incapacitação (`is_dead`, `stunned_until`, `paralyzed_until`) para não cancelar impulsos de habilidade nem gerar spam de rejeições.
2. **Camada 2 — `loci2d` Rust (defesa em profundidade):**
   - Rastrear `last_move_sequence_id: u64` por sessão (mantendo monotonia ao longo da sessão e tratando reset explícito de conexão/join novo) e descartar `MoveIntent` com `sequence_id <= last_move_sequence_id`.
3. **Sincronização no `loci-arena`:**
   - Após as releases do `loci2d` e do `sdk-love2d`, atualizar `.loci2d-version` / `.loci2d-sdk-version` e sincronizar `bin/loci2d` e `client/loci2d/`.

### 3.5. Critérios de Aceite e Testes Exigidos
- Teste unitário no `sdk-love2d` simulando `send_move(0, 0)` seguido de snapshots com `vel = (-2.2, 0)`, validando o reenvio throttled até `vel == (0, 0)` e a supressão durante `dashing_until` / CC.
- Teste unitário no `loci2d` Rust validando o descarte de `MoveIntent` fora de ordem (`sequence_id <= last_move_sequence_id`).
- Validação no `loci-arena`: **`400 / 400` (`0` falhas)** em `sdk_headless_torture.py` sob `rough` (`outage=6200ms`, `phase=held`).

---

## 4. Demanda 3 (Instrumentação da Suíte — Já Aplicada nesta PR)

Na Rodada 2, todos os `12` segmentos de soak registraram `tick_dt_p50_ms = 0,0 ms` e `tick_dt_p99_ms = 678–822 ms`, embora com `RSS` estável (`18,4–19,43 MB`) e `12/12` replays verificados. Isso ocorreu porque `soak_thread` compartilhava o mesmo processo Python (mesmo GIL) com `12` workers chaos + `2` workers SDK e `LociProtoClient.poll(now)` reutilizava o mesmo `now` para todos os pacotes drenados em lote.

Nesta PR, a suíte já recebe a correção de instrumentação:
- [scripts/qa/cpu_suite/loci_proto_client.py](../scripts/qa/cpu_suite/loci_proto_client.py): captura `time.monotonic()` por pacote dentro de `poll()`.
- [scripts/qa/cpu_suite/soak_runner.py](../scripts/qa/cpu_suite/soak_runner.py): adiciona CLI standalone (`--out-json`).
- [scripts/qa/cpu_suite/orchestrator.py](../scripts/qa/cpu_suite/orchestrator.py): executa cada segmento soak em **subprocesso Python isolado** (`subprocess.run`), eliminando a contenção de GIL sobre a medição de jitter.

---

## 5. Ordem de Execução Sugerida e Critérios de Aceite (Rodada 3)

### Ordem de Execução
1. **Revisar e aprovar esta spec** (PR atual em `docs/qa-round2-fixes-spec`).
2. **Atacar Demanda 1 (`loci-arena`):** correção em `respawn_system.lua` + `dash_system.lua` + testes unitários e validação rápida com `./scripts/run_tests.sh` e `orchestrator.py --profile gate`.
3. **Atacar Demanda 2 (`sdk-love2d` + `loci2d`):** implementar reconciliação de stop orientada a snapshot no SDK e filtro de `sequence_id` no servidor Rust, publicar novas releases e sincronizar em `loci-arena`.
4. **Executar Rodada 3 Massiva (`cpu_suite --profile heavy`)** e comparar contra a [Baseline Rodada 2](qa/baseline-2026-12-18/README.md).

### Gate de Aceite da Rodada 3

| Métrica / Assinatura | Rodada 2 | Meta Rodada 3 |
| :--- | :---: | :---: |
| `chaos_infra` / `lua_or_rust_runtime_error` / `replay_diverged` / `soak_replay_diverged` | `0` | **`0`** |
| `obstacle_penetration` / `dead_with_positive_hp` / `zero_hp_not_dead` / `nan_or_inf_state` | `0` | **`0`** |
| `out_of_bounds` (Demanda 1) | `25` | **`0`** |
| `sdk_fail` (Demanda 2) | `7 / 400` | **`0`** |
| `soak_max_p99_ms` (Demanda 3) | `822,35 ms` *(GIL)* | **`< 45,0 ms`** |
| `whirlwind_dash < 10u` (`near_obstacle = false`) | `0,0%` (`0/190`) | **`< 10,0%`** |

### Ações de Gestão Recomendadas (Trello / GitHub)
- Mover Cards **`#152`** (`obstacle_penetration`) e **`#153`** (`replay_diverged`) de `Revisao/teste` para **`concluido`** com evidência da Rodada 2 (`0/5.000` e `0/5.412`).
- Encerrar Card **`#168`** (Rodada 2 concluída) e criar cards/issues específicos para **Demanda 1 (`loci-arena`)** e **Demanda 2 (`sdk-love2d` / `loci2d`)**.
