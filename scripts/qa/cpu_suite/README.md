# Suíte Exaustiva de QA em CPU (`cpu_suite`)

Conjunto de ferramentas em Python para fuzzing 3v3 multi-arena, simulação de caos de rede UDP, validação headless do SDK LÖVE2D, soak test de longa duração e verificação determinística de replays (`loci2d --replay --verify`).

- **Especificação completa:** [docs/qa-regression-suite-spec.md](../../../docs/qa-regression-suite-spec.md)
- **Linha de base (Rodada 1 — 2026-12-07):** [docs/qa/baseline-2026-12-07/README.md](../../../docs/qa/baseline-2026-12-07/README.md)

---

## Módulos

| Arquivo | Responsabilidade |
| :--- | :--- |
| `orchestrator.py` | Orquestrador portável com presets (`smoke`, `gate`, `heavy`), workers paralelos para chaos 3v3 + SDK + soak simultâneos e agregação de estatísticas. |
| `arena_geometry.py` | Carregador de geometria real de `mata_mata` e `mata_mata_grande` (limites, abismo `~`, paredes sólidas, caixas quebráveis) + staging efêmero do ADR-0001. |
| `chaos_3v3.py` | Runner de partidas 3v3 em 5 modos (`brawl_3v3`, `wall_obstacle_grinder`, `race_death_hammer`, `reconnect_chaos`, `edge_fuzz`), verificador de invariantes e telemetria dos 4 dashes do Card #149. |
| `udp_chaos_proxy.py` | Proxy UDP local por cliente simulando perfis `clean`, `wifi`, `rough`, `burst_loss` e blackouts de reconexão. |
| `loci_proto_client.py` | Cliente headless Protobuf (`game_packets.proto`) com histórico por tick de herói, morte e CCs (`stunned`/`paralyzed`). |
| `sdk_headless_torture.py` | Executa `client/loci2d` (`loci.lua` + `movement_sync.lua`) no LÖVE2D headless sob perda/outage simulado no proxy UDP. |
| `soak_runner.py` | Executa segmentos contínuos de 3v3 em subprocesso isolado (sem contenção de GIL; também invocável standalone via CLI) medindo `VmRSS`, latência de tick (`p50`/`p95`/`p99`), logs e verificação de replay. |
| `compare_baseline.py` | Compara `summary.json` de uma execução contra `docs/qa/baseline-2026-12-07/cpu_summary.json` validando os critérios do Gate. |
| `report_generator.py` | Gera `REPORT.md` no diretório de saída com métricas por arena, tabela de dashes e comparação com a baseline. |
| `game_packets_pb2.py` | Bindings Protobuf Python gerados a partir de `docs/lib/game_packets.proto`. |

---

## Pré-requisitos

1. **Python 3.10+** e pacote `protobuf`:
   ```bash
   python3 -m venv .venv_qa
   .venv_qa/bin/pip install -r scripts/qa/cpu_suite/requirements.txt
   ```
2. **Binário do servidor (`bin/loci2d`) e SDK (`client/loci2d`):**
   ```bash
   ./scripts/setup_engine.sh
   ./scripts/setup_sdk.sh
   ```
3. **LÖVE2D (`love` no `PATH` ou via `--love-bin`):** necessário para executar `sdk_headless_torture.py`.

---

## Execução

### Smoke Test rápido (~1–2 min)
```bash
python3 scripts/qa/cpu_suite/orchestrator.py --profile smoke --workers 2
```

### Gate Completo (~1.000 chaos + 120 SDK + 6 soaks)
```bash
python3 scripts/qa/cpu_suite/orchestrator.py --profile gate --workers 8
```

### Bateria Massiva (~5.000 chaos + 400 SDK + 12 soaks)
```bash
python3 scripts/qa/cpu_suite/orchestrator.py --profile heavy --workers 12 --out-dir replays/round2_heavy
```

### Comparar resultado contra a Baseline (Rodada 1)
```bash
python3 scripts/qa/cpu_suite/compare_baseline.py \
  --baseline docs/qa/baseline-2026-12-07/cpu_summary.json \
  --current replays/round2_heavy/summary.json
```
