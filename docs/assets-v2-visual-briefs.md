# Especificação Visual V2 — VFX Externos e UI Pixel Art (`Loci Arena`)

> **Motivação:** Na rodada 1 (`SDXL + pixel-art-xl` sem guia geométrico), vários efeitos saíram fora do esperado por literalização de substantivos (*sword* → espada parada, *pillar* → coluna de pedra, *arrow_rain* → árvore), viés de *tileset/spritesheet* do LoRA e fundo branco residual.
> **Objetivo:** Consolidar os *Visual Briefs* cirúrgicos, silhuetas-guia exatas, paletas por herói e regras de pipeline para a **rodada V2**.

---

## 1. Regras de Direção de Arte e Pipeline V2

1. **Silhueta-Guia Obrigatória (`ControlNet Canny`):**
   - Todo projétil e arco frontal nasce apontando **exatamente para a direita (`→ 0°`)** para rotação direta em `client/src/vfx_system.lua`.
   - Toda zona, telegraph, nova e aura nasce em vista plana **`90° top-down`** com **centro oco/translúcido** para não ocultar o personagem.
2. **Paleta Única por Herói (leitura em 0,2s no 3v3):**
   - **Arya (Fighter):** **Rosa-vibrante `#FF5CA8` / `#FF94CC` + núcleo branco** (alinhado à lâmina rosa do sprite dela) · *Fúria* em rosa-choque/carmesim.
   - **Warrior (Tank):** Aço/azul-ferro (defesa) · âmbar/laranja sísmico (impactos pesados).
   - **Archer (Marksman):** Verde-esmeralda + limão + branco vento.
   - **Mage (DPS Mágico):** Violeta (arcano) · laranja-fogo (fogo) · ciano-gelo (gelo).
   - **Cleric (Healer):** Dourado solar + branco puro · verde-menta suave em cura.
   - **Enchanter (Support):** Turquesa/ciano elétrico (escudos/pulso) · roxo-cósmico (gravidade).
3. **Proibição de Substantivos Literais Perigosos:** Nunca usar palavras como `sword` (em *slashes*), `knight`, `pillar`, `tree`, `floor`, `tileset`, `spritesheet` nos prompts positivos; colocá-las no *negative prompt*.
4. **Recorte Alfa & Anti-Tileset:**
   - Se o fundo sair claro/cinza ou for `opaque_pixel`, aplicar **recorte neural (`rembg` em CPU)**; se sair preto limpo em `glow_vfx`, aplicar *glow matting* preservando bordas luminosas.
   - Rejeitar e regerar automaticamente imagens com >45% de bordas opacas (vazamento de chão/tileset) ou área preenchida <8%.
5. **HUD Estrutural em 9-Slice:**
   - Barras horizontais (`hud_hp_bar_frame`, `hud_mana_bar_frame`), `hud_panel_frame` e `btn_primary_frame` usam **base geométrica simétrica 9-slice em código** (pixel art `nearest`, interior 100% vazado), evitando distorções de difusão em retângulos.

---

## 2. Tabela 1 — VFX Externos das Skills (28 itens)

### 2.1. Arya (Fighter) — *Espada Rosa `#FF5CA8`*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `slash_arc` | `slash` (ataque) | Arco fino `→ ±45°` | Rastro crescente de corte energético rosa-vibrante/magenta com núcleo branco brilhante | sword, handle, character, floor, tileset |
| `fury_reward_burst` | `fury_reward` (especial) | Arco largo `→ ±65°` | Onda de corte explosiva espessa em rosa-choque incandescente e carmesim com faíscas | sword, solid object, grid, tileset |
| `whirlwind_dash_ring` | `whirlwind_dash` (giro) | Anel 360° oco (`90°`) | Ciclone giratório de rastros de corte rosa-vibrante e magenta com centro vazio | character, coin, gear, gold |
| `blade_throw_proj` | `blade_throw` (voo) | Disco/lâmina `→ 0°` | Rastro giratório da lâmina rosa-luminosa em blur circular com cauda curta magenta | static sword, cyan, tileset |
| `blade_throw_stun_ring` | `blade_throw` (impacto) | Anel choque (`90°`) | Onda de choque circular rosa-magenta com arcos elétricos branco-dourados de stun | button, shield, cyan, stone floor |

### 2.2. Warrior (Tank) — *Aço/Azul-Ferro + Âmbar*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `heavy_strike_cleave` | `heavy_strike` | Arco grosso `→ ±55°` | Rastro pesado de impacto metálico cinza-prata com borda laranja-faísca | sword, axe, brick floor, tileset |
| `shield_bash_wave` | `shield_bash` | Cone curto `→ ±40°` | Onda de impacto cinético frontal azul-aço e branco empurrando para frente | knight, shield object, tower |
| `shield_aura` | `shield` | Bolha/anel oco (`90°`) | Barreira circular translúcida azul-aço brilhante com interior quase invisível | opaque sphere, orb, floor |
| `earthquake_slam_crack` | `earthquake_slam` | Explosão radial (`90°`) | Fissuras radiando do centro com brilho âmbar/laranja + anel de impacto | gem ring, 3d volcano, stone tiles |

### 2.3. Archer (Marksman) — *Verde-Esmeralda + Branco Vento*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `quick_shot_arrow` | `quick_shot` | Seta fina `→ 0°` | Flecha esguia com ponta luminosa verde-claro e rastro curto de vento branco | tree, forest, spritesheet |
| `piercing_arrow_proj` | `piercing_arrow` | Lança longa `→ 0°` | Flecha alongada verde-esmeralda com núcleo branco e 2 anéis de ruptura de ar | staff, tree, square icon |
| `tactical_roll_dust` | `tactical_roll` | Faixa/rastro `→ 0°` | Rajada direcional de linhas de vento verde-claro e nuvens estilizadas de poeira | character, bush, mushroom |
| `arrow_rain_zone` | `arrow_rain` (zona) | Anel fino (`90°`) | Círculo tático fino verde-esmeralda no chão com marcações de mira e interior limpo | solid disc, shield, clock |
| `arrow_rain_streak` | `arrow_rain` (saraivada) | 4 traços `↓` | Feixe esparso de flechas luminosas verdes caindo em diagonal fechada | pixel rain, map, tree |

### 2.4. Mage (DPS Mágico) — *Violeta / Fogo / Gelo*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `magic_missile_proj` | `magic_missile` | Cometa `→ 0°` | Projétil arcano em gota com núcleo branco-lilás, halo violeta e cauda de faíscas | staff, crystal, grid |
| `fireball_proj` | `fireball` (voo) | Cometa grande `→ 0°` | Bola de fogo dinâmica com núcleo branco-amarelo, chamas laranja e cauda de brasas | pumpkin, rock, snake, white background |
| `fireball_explosion` | `fireball` (impacto) | Estouro radial (`90°`) | Explosão circular de fogo laranja-amarelo com faíscas externas | stone ring, flower, floor |
| `frost_nova_ring` | `frost_nova` | Anel pontiagudo (`90°`) | Onda congelante 360° ciano-branco com pontas de cristal de gelo e centro vazio | stone floor, snowflake grid |
| `meteor_strike_telegraph` | `meteor_strike` (aviso) | Círculo alvo (`90°`) | Marca circular de perigo vermelho-laranja brilhante com centro translúcido | maze, stone slab, text |
| `meteor_strike_impact` | `meteor_strike` (impacto) | Cratera/estouro (`90°`) | Impacto ígneo massivo com núcleo branco-amarelo e onda laranja-carmesim | 3d volcano, rocks |

### 2.5. Cleric (Healer) — *Dourado Solar + Verde-Menta*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `smite_bolt` | `smite` | Dardo `→ 0°` | Dardo de luz sagrada branco com aura dourada e rastro curto de partículas | torch, scepter, wings, multiple items |
| `healing_light_burst` | `healing_light` | Aura circular (`90°`) | Brilho quente dourado e verde-menta com pequenas partículas `+` em anel translúcido | pillar, column, stone, candle, torch |
| `sacred_ground_rune` | `sacred_ground` | Anel rúnico (`90°`) | Círculo sagrado translúcido dourado luminoso com ornamentos nas 4 pontas e centro aberto | solid plate, coin, floor |
| `divine_resurgence_halo` | `divine_resurgence` | Halo expansivo (`90°`) | Grande onda de luz radiante branco-dourada em anel fino com raios solares e centro vazio | necklace, gem, opaque shield |

### 2.6. Enchanter (Support) — *Turquesa Elétrico + Roxo Cósmico*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `kinetic_pulse_orb` | `kinetic_pulse` | Onda/orbe `→ 0°` | Pulso cinético em arco duplo ciano-turquesa à frente de núcleo brilhante | gray floor, button, coin |
| `aegis_barrier_dome` | `aegis_barrier` | Hexágono/anel (`90°`) | Barreira energética translúcida ciano-dourada com padrão hexagonal só na borda | stone lid, opaque disc |
| `gravity_surge_vortex` | `gravity_surge` | Espiral fechando (`90°`) | Vórtice gravitacional espiralado roxo-escuro, violeta e magenta puxando para o centro | brick portal, loose tentacles |
| `bastion_overload_dome` | `bastion_overload` | Grande anel oco (`90°`) | Cúpula/anel amplo turquesa elétrico segmentado com faíscas e interior translúcido | solid igloo, building, opaque dome |

---

## 3. Tabela 2 — Assets de UI (44 itens)

### 3.1. Bloco A — 24 Ícones de Habilidades (`64×64` e `32×32`, sem moldura)
- **Arya (`#FF5CA8`):** `icon_slash`, `icon_fury_reward`, `icon_whirlwind_dash`, `icon_blade_throw`
- **Warrior:** `icon_heavy_strike`, `icon_shield_bash` *(só escudo, sem cavaleiro)*, `icon_shield`, `icon_earthquake_slam`
- **Archer:** `icon_quick_shot` *(1 flecha)*, `icon_piercing_arrow`, `icon_tactical_roll` *(espiral verde de vento, sem personagem)*, `icon_arrow_rain` *(3 flechas em diagonal, sem árvore)*
- **Mage:** `icon_magic_missile`, `icon_fireball`, `icon_frost_nova`, `icon_meteor_strike`
- **Cleric:** `icon_smite`, `icon_healing_light`, `icon_sacred_ground`, `icon_divine_resurgence`
- **Enchanter:** `icon_kinetic_pulse`, `icon_aegis_barrier`, `icon_gravity_surge`, `icon_bastion_overload`

### 3.2. Bloco B — 8 Badges de Status (`32×32` e `64×64`)
`badge_stun`, `badge_slow`, `badge_fragile`, `badge_disarm`, `badge_shield_buff`, `badge_speed_boost`, `badge_fury_passive` *(chama rosa-carmesim)*, `badge_dead_skull`

### 3.3. Bloco C — 12 Elementos de HUD & Telas
- **C1 (IA guiada por silhueta `90°`):** `skill_btn_normal`, `skill_btn_ultimate`, `skill_btn_locked`, `joystick_base_ring`, `joystick_knob` *(disco plano visto de cima, sem pedestal 3D)*, `connect_logo_emblem`
- **C2 (9-slice / wireframe estrutural):** `hud_hp_bar_frame` (`256×48`), `hud_mana_bar_frame` (`256×40`), `hud_panel_frame` (`96×96`), `btn_primary_frame` (`256×72`), `banner_victory` (`360×96`), `banner_defeat` (`360×96`)

---

## 4. Mini-Piloto de Validação (12 itens antes do lote cheio)
- **6 VFX:** `slash_arc`, `fireball_proj`, `frost_nova_ring`, `sacred_ground_rune`, `earthquake_slam_crack`, `healing_light_burst`
- **6 UI:** `icon_slash`, `icon_tactical_roll`, `icon_arrow_rain`, `badge_stun`, `joystick_knob`, `hud_hp_bar_frame` *(9-slice)*
