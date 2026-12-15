# Suíte Exaustiva de QA em CPU (`cpu_suite`)

Conjunto de ferramentas em Python para fuzzing 3v3, simulação de caos de rede UDP, validação headless do SDK LÖVE2D, soak test de longa duração e verificação determinística de replays (`loci2d --replay --verify`).

- **Especificação completa (em revisão):** [docs/qa-regression-suite-spec.md](../../../docs/qa-regression-suite-spec.md)
- **Linha de base (Rodada 1 — 2026-12-07):** [docs/qa/baseline-2026-12-07/README.md](../../../docs/qa/baseline-2026-12-07/README.md)

---

## Módulos

| Arquivo | Responsabilidade |
| :--- | :--- |
| `orchestrator.py` | Orquestrador principal: agenda partidas 3v3 em paralelo, rodadas headless do SDK, segmentos de soak test, confirmação de determinismo e geração periódica de relatórios. |
| `chaos_3v3.py` | Runner de partidas 3v3 em 5 modos (`brawl_3v3`, `wall_obstacle_grinder`, `race_death_hammer`, `reconnect_chaos`, `edge_fuzz`), verificador de invariantes e coletor de telemetria de dash. |
| `udp_chaos_proxy.py` | Proxy UDP local por cliente simulando perfis `clean`, `wifi`, `rough`, `burst_loss` e blackouts de reconexão (latência, jitter, perda em rajada, reordenação e duplicação). |
| `loci_proto_client.py` | Cliente headless leve que fala o protocolo Protobuf binário (`game_packets.proto`) diretamente contra `bin/loci2d`. |
| `sdk_headless_torture.py` | Executa o cliente LÖVE2D real (`loci.lua` + `movement_sync.lua`) em modo headless sob perda/outage simulado no proxy UDP. |
| `soak_runner.py` | Executa segmentos contínuos de 3v3 medindo `VmRSS`, latência de tick (`p50`/`p95`/`p99`) e verificação de replay ao final. |
| `report_generator.py` | Consolida `summary.json` e métricas auxiliares em relatório Markdown (`REPORT_WEEKEND.md`). |
| `game_packets_pb2.py` | Bindings Protobuf Python gerados a partir de `docs/lib/game_packets.proto`. |

---

## Pré-requisitos

1. **Python 3.10+** e pacote `protobuf`:
   ```bash
   pip install -r scripts/qa/cpu_suite/requirements.txt
   ```
   *(Se o ambiente usar outra versão de `protobuf` ou se `docs/lib/game_packets.proto` for atualizado, regenere os bindings com:)*
   ```bash
   protoc --python_out=scripts/qa/cpu_suite -I docs/lib docs/lib/game_packets.proto
   ```
2. **Binário do servidor (`bin/loci2d`) e SDK (`client/loci2d`):**
   ```bash
   ./scripts/setup_engine.sh
   ./scripts/setup_sdk.sh
   ```
3. **LÖVE2D (opcional):** necessário apenas para executar `sdk_headless_torture.py` (no snapshot atual o orquestrador procura `<root>/tools/squashfs-root/AppRun`; caso ausente, pula o SDK torture e roda normalmente `chaos_3v3` + `soak_runner`).

---

## Execução (Snapshot Atual — Rodada 1)

> [!NOTE]
> Os scripts nesta pasta preservam exatamente o snapshot que gerou a linha de base de `2026-12-07`. Por isso, `orchestrator.py` ainda assume o layout de diretórios `<root>/repo` (cópia do repositório com `bin/loci2d` e `server/scripts`) e grava os artefatos em `<root>/outputs/cpu`, enquanto `chaos_3v3.py` valida os 7 obstáculos estáticos originais da `default_arena`.
>
> As evoluções planejadas para tornar a CLI portável (`--repo`, `--out-dir`, `--workers`, `--duration-hours`) e cobrir múltiplas arenas (`mata_mata` e `mata_mata_grande`) antes da **Rodada 2** estão especificadas em [docs/qa-regression-suite-spec.md](../../../docs/qa-regression-suite-spec.md).

Exemplo de smoke test com o snapshot atual:
```bash
python3 scripts/qa/cpu_suite/orchestrator.py --root /caminho/para/workspace_qa --smoke-test
```
