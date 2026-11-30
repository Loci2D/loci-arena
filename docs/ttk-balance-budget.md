# Matriz de TTK & Orçamento de Balanceamento — Loci Arena (3v3 MVP)

> **Referência:** Card #122 (`IpMrpfXe`) — Base matemática prévia ao rebalanceamento do Card #121.  
> **Gerado a partir de:** `server/scripts/default_arena/core/combat_system.lua`, `data/characters/*.lua` e `data/skills/*.lua`.

---

## 1. Como Reutilizar a Ferramenta (`scripts/ttk_matrix.lua`)

Sempre que o time de Game Design ajustar qualquer atributo em `data/characters/*.lua`, dano/cooldown/mana em `data/skills/*.lua` ou constante em `core/combat_system.lua`, basta rodar:

```bash
# Relatório completo em Markdown (baseline determinístico, sem crítico RNG)
lua5.1 scripts/ttk_matrix.lua --format=markdown --crit=none

# Comparação com o valor esperado do crítico RNG atual (10% x 2.25x = +12.5% DPS médio)
lua5.1 scripts/ttk_matrix.lua --format=markdown --crit=expected

# Incluir escudos próprios (Warrior +1000, Cleric +400, Enchanter +1000) e Fúria da Arya (2.25x)
lua5.1 scripts/ttk_matrix.lua --shields --fury

# Exportar CSV para abrir no Google Sheets / Excel
lua5.1 scripts/ttk_matrix.lua --format=csv > ttk_matrix.csv
```

> **Dica:** Os intervalos de meta do `TTK_BUDGET` ficam no topo de `scripts/ttk_matrix.lua` e sinalizam automaticamente quem está `[RÁPIDO DEMAIS]` ou `[LENTO DEMAIS]`.

---

## 2. Retrato Atual do Roster (`develop` — Sem Crítico RNG)

### 2.1. Tabela de Atributos & EHP (Effective HP)

| Personagem | Role | HP | Escudo Próprio | Def. Fís. (Mitig.) | EHP Físico | Def. Mág. (Mitig.) | EHP Mágico | Vel. | Mana / Regen |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Warrior** | `tank` | 6000 | 1000 | 120 (54.5%) | **13200** | 40 (28.6%) | **8400** | 1.90 | 100 / +5/s |
| **Arya** | `fighter` | 5000 | — | 85 (45.9%) | **9250** | 55 (35.5%) | **7750** | 2.20 | 100 / +10/s |
| **Archer** | `marksman` | 3800 | — | 40 (28.6%) | **5320** | 40 (28.6%) | **5320** | 2.10 | 120 / +10/s |
| **Mage** | `mage` | 4000 | — | 40 (28.6%) | **5600** | 90 (47.4%) | **7600** | 2.00 | 250 / +15/s |
| **Cleric** | `healer` | 4400 | 400 | 55 (35.5%) | **6820** | 65 (39.4%) | **7260** | 2.00 | 200 / +15/s |
| **Enchanter** | `support` | 4600 | 1000 | 60 (37.5%) | **7360** | 60 (37.5%) | **7360** | 2.05 | 180 / +12/s |

### 2.2. Matriz `Atacante × Alvo` — Ataque Básico Puro (Slot 1)
_Formato: `TTK (hits × dano líquido)`_

| Atacante \ Alvo | Warrior | Arya | Archer | Mage | Cleric | Enchanter |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Warrior** | 18.5s (38×159) | 13.0s (27×189) | 7.5s (16×250) | 7.5s (16×250) | 9.5s (20×226) | 10.5s (22×219) |
| **Arya** | 18.5s (38×159) | 13.0s (27×189) | 7.5s (16×250) | 7.5s (16×250) | 9.5s (20×226) | 10.5s (22×219) |
| **Archer** | 28.2s (48×127) | 19.8s (34×151) | 10.8s (19×200) | 11.4s (20×200) | 14.4s (25×181) | 15.6s (27×175) |
| **Mage** | 19.2s (33×186) | 17.4s (30×168) | 12.0s (21×186) | 17.4s (30×137) | 16.2s (28×158) | 16.8s (29×162) |
| **Cleric** | 25.3s (39×157) | 23.3s (36×142) | 16.0s (25×157) | 22.7s (35×116) | 21.3s (33×133) | 22.0s (34×138) |
| **Enchanter** | 39.0s (66×91) | 27.6s (47×108) | 15.6s (27×143) | 16.2s (28×143) | 20.4s (35×129) | 21.6s (37×125) |

### 2.3. Matriz `Atacante × Alvo` — Rotação Completa de Skills (30 Hz)
_Formato: `TTK (burst 3s = %HP)` — inclui cooldowns, `cast_lock_ticks`, mana/regen, `disarm` da Arya e `fragile` do Archer_

| Atacante \ Alvo | Warrior | Arya | Archer | Mage | Cleric | Enchanter |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Warrior** | **16.47s** (22%) | **11.90s** (32%) | **6.40s** (55%) | **6.90s** (52%) | **8.40s** (43%) | **8.90s** (40%) |
| **Arya** | **19.90s** (13%) | **13.80s** (18%) | **8.30s** (32%) | **8.80s** (30%) | **10.00s** (25%) | **11.00s** (23%) |
| **Archer** | **20.80s** (20%) | **14.60s** (28%) | **7.60s** (49%) | **8.20s** (46%) | **10.60s** (38%) | **11.80s** (35%) |
| **Mage** | **15.80s** (27%) | **14.30s** (29%) | **9.60s** (42%) | **14.30s** (29%) | **13.10s** (31%) | **13.70s** (30%) |
| **Cleric** | **25.33s** (13%) | **23.33s** (14%) | **16.00s** (21%) | **22.67s** (14%) | **21.33s** (15%) | **22.00s** (15%) |
| **Enchanter** | **>30s** (9%) | **26.40s** (13%) | **15.80s** (22%) | **16.60s** (20%) | **19.60s** (17%) | **21.40s** (16%) |

---

## 3. Principais Diagnósticos Já Visíveis nos Números

1. **O Tank (`Warrior`) mata mais rápido que todos os DPS/Fighters:**
   - Hoje o `Warrior` derruba um `Archer` em **6.40s** (contra **7.60s** do próprio `Archer`, **8.30s** da `Arya` e **9.60s** do `Mage`), porque compartilha o mesmo `slash` de `350` a cada `0.5s` (`700 DPS` bruto) e ainda soma `shield_bash` (`280`) + `earthquake_slam` (`550`) sem penalidade.
2. **TTK base muito alto para um 3v3 de arena pura (sem minions, torres ou itens):**
   - No 3v3 real ainda entram as curas do `Cleric` (`healing_light` 500 + `sacred_ground` 80/s + `divine_resurgence` 700+400) e escudos do `Enchanter` (`aegis_barrier` 850 + `bastion_overload` 1000).
   - Com TTK 1v1 atual de `8–14s` contra DPS e `16–25s` contra Tank, uma teamfight com suporte tende a virar guerra de atrito interminável.
3. **Rotação da Arya em 1v1 perde para básico puro:**
   - O `blade_throw` desarma a Arya por `2.0s`, fazendo a rotação completa levar **8.30s** no `Archer` (pior que `7.50s` usando só `slash`).

---

## 4. Proposta Inicial de TTK Budget (3v3 MVP — Sem Minions/Torres/Itens)

Como o MVP é focado em **teamfights curtas e intensas em arena fechada** (respawn de `10s`), um ponto de partida saudável para o Game Design validar é:

| Arquétipo do Alvo | Meta de TTK 1v1 (por um DPS/Fighter) | Burst Máx. em 3s (1v1) | Papel Esperado na Teamfight 3v3 |
| :--- | :---: | :---: | :--- |
| **Squishy DPS** (`Archer`, `Mage`) | **4.0 – 6.5s** | 50% – 75% HP | Punido se posicionado errado, mas não dá *one-shot* sem foco de 2 aliados. |
| **Suporte** (`Cleric`, `Enchanter`) | **4.5 – 7.5s** | 40% – 65% HP | Sobrevive ao primeiro engage usando cura/escudo, mas cai sob foco contínuo. |
| **Fighter** (`Arya`) | **6.5 – 10.5s** | 30% – 50% HP | Aguenta troca corpo a corpo e sai com `whirlwind_dash` se gerir cooldown. |
| **Tank** (`Warrior`) | **10.0 – 16.0s** | 18% – 30% HP | Linha de frente durável; dano próprio menor que os DPS (`TTK` do Tank ≥ `1.5×` o de um DPS). |

> **Meta para Suportes como Atacantes (`Cleric` / `Enchanter`):** dano de apoio (`15–26s` em 1v1), suficiente para finalizar alvos com pouca vida sem competir com `Archer`/`Mage`/`Arya`.

---

## 5. Decisão Necessária: Crítico Aleatório (`CRIT_CHANCE_BASE = 0.10`, `CRIT_MULTIPLIER = 2.25`)

Hoje qualquer ataque ou habilidade tem **10% de chance de causar `2.25×` de dano** via `math.random()`. Em duelos e campeonatos 3v3, um crítico `2.25×` em uma ultimate (`meteor_strike`: `750 → 1687` bruto) ou sequência de básicos distorce completamente o TTK previsto.

| Opção | Regra | Prós | Contras | Recomendação |
| :--- | :--- | :--- | :--- | :---: |
| **A — Zerar RNG base (`CRIT_CHANCE_BASE = 0`)** | Crítico só acontece quando uma mecânica garante (`force_crit = true`, como a passiva `fury_reward` da Arya). | 100% determinístico e competitivo; Matriz de TTK vira previsão exata. | Menos "emoção" aleatória nos básicos. | **Recomendada** |
| **B — Crítico Determinístico (a cada N acertos)** | Ex.: a cada 4º básico causa `1.5×` (sem `math.random()`). | Previsível em campeonato e recompensa cadência de ataque. | Exige contador por entidade no `CombatSystem`. | Alternativa forte |
| **C — Reduzir multiplicador RNG (`1.5×`)** | Mantém `10%` de chance, mas reduz `CRIT_MULTIPLIER` de `2.25×` para `1.5×`. | Diminui picos extremos mantendo surpresa. | Ainda gera variância injusta em partidas curtas. | Menos indicada |
