## Comparação com Baseline 2026-12-07 — Veredito: **GATE FAIL**

| Critério / Métrica | Baseline (Rodada 1) | Atual | Meta | Status |
| :--- | :---: | :---: | :---: | :---: |
| `chaos_infra` | 0 | 0 | 0 | PASS |
| `lua_or_rust_runtime_error` | 624 | 0 | 0 | PASS |
| `replay_diverged` | 4224 | 0 | 0 | PASS |
| `soak_replay_diverged` | presente | 0 | 0 | PASS |
| `obstacle_penetration` | 535 | 0 | 0 | PASS |
| `dead_with_positive_hp` | 2 | 0 | 0 | PASS |
| `zero_hp_not_dead` | 0 | 0 | 0 | PASS |
| `nan_or_inf_state` | 0 | 0 | 0 | PASS |
| `out_of_bounds` | 0 | 25 | 0 | **FAIL** |
| `invalid_stat_value` | 0 | 0 | 0 | PASS |
| `reconnect_entity_mismatch` | 0 | 0 | 0 | PASS |
| `client_never_joined` | 0 | 0 | 0 | PASS |
| `sdk_fail` | 0 | 7 | 0 | **FAIL** |
| `soak_max_p99_ms` | 36.31 ms | 822.35 ms | < 45.0 ms | **FAIL** |
| `whirlwind_dash <10u (aberto)` | 31.0% (4.905/15.804) | 0.0% total / 0.0% sem CC/morte (n=190) | < 10.0% (sem CC/morte) | PASS |

