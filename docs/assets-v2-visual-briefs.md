# Especificação Visual V2 / V2.1 — VFX Externos e UI Pixel Art (`Loci Arena`)

> **Motivação:** Na rodada 1 (`SDXL + pixel-art-xl` sem guia geométrico), vários efeitos saíram fora do esperado por literalização de substantivos (*sword* → espada parada, *pillar* → coluna de pedra, *arrow_rain* → árvore), viés de *tileset/spritesheet* do LoRA e fundo branco residual. Na **rodada V2.1**, calibramos os **15 VFX circulares de chão** como **elipses horizontais 3/4 oblíquas (`ry/rx = 0.60`)** para acompanhar a projeção do mapa `Mata-mata da Ayra` (`develop`).
> **Objetivo:** Consolidar os *Visual Briefs* cirúrgicos, silhuetas-guia exatas, paletas por herói e regras de pipeline para geração local na RTX 4090.

---

## 1. Regras de Direção de Arte e Pipeline V2 / V2.1

1. **Silhueta-Guia Obrigatória (`ControlNet Canny`):**
   - **Projéteis e arcos direcionais (13 VFX):** silhueta `→ 0°`, proporção `1:1` (`128×128`), livres para rotação 360° em `client/src/vfx_system.lua`.
   - **Círculos, áreas, impactos radiais e auras de chão (15 VFX):** silhueta em **elipse horizontal 3/4 oblíqua (`ry / rx = 0.60`, saída `128×80` e `64×40`)**, calibrada no mapa `Mata-mata da Ayra` (`develop`: `client/src/map_quake.lua` `0.52–0.60`, `client/assets/maps/mata_mata/ground.png` em vista 3/4), com **centro oco/translúcido** para não ocultar o personagem.
   - **Assets de UI (44 itens — ícones, badges, HUD e botões):** permanecem estritamente **`1:1` planos** (`90°`, sem achatamento elíptico).
   - **1.1. Renderização no Cliente para Elipses Pré-projetadas:** sprites elípticos `128×80` **nunca** devem receber rotação 2D na tela (`angle = 0`, evitando que a elipse tombe na vertical); animar apenas por escala, pulso e alfa, ancorando no plano do chão (próximo aos pés).
2. **Paleta Única por Herói (leitura em 0,2s no 3v3):**
   - **Arya (Fighter):** **Rosa-vibrante `#FF5CA8` / `#FF94CC` + núcleo branco** (alinhado à lâmina rosa do sprite dela) · *Fúria* em rosa-choque/carmesim.
   - **Warrior (Tank):** Aço/azul-ferro (defesa) · âmbar/laranja sísmico (impactos pesados).
   - **Archer (Marksman):** Verde-esmeralda + limão + branco vento.
   - **Mage (DPS Mágico):** Violeta (arcano) · laranja-fogo (fogo) · ciano-gelo (gelo).
   - **Cleric (Healer):** Dourado solar + branco puro · verde-menta suave em cura.
   - **Enchanter (Support):** Turquesa/ciano elétrico (escudos/pulso) · roxo-cósmico (gravidade).
3. **Proibição de Substantivos Literais Perigosos:** Nunca usar palavras como `sword` (em *slashes*), `knight`, `pillar`, `tree`, `floor`, `tileset`, `spritesheet` nos prompts positivos; colocá-las no *negative prompt*.
4. **Recorte Alfa, Anti-Tileset e Guarda de Aspecto Elíptico:**
   - Se o fundo sair claro/cinza ou for `opaque_pixel`, aplicar **recorte neural (`rembg` em CPU)**; se sair preto limpo em `glow_vfx`, aplicar *glow matting* preservando bordas luminosas.
   - Para anéis ocos elípticos, usar máscara elíptica em `clear_hollow_center(..., y_ratio=0.60)` preservando a borda superior/inferior.
   - Rejeitar e regerar automaticamente imagens com >45% de bordas opacas (vazamento de chão/tileset), área preenchida <3%, ou regressão para círculo perfeito (`bbox_h / bbox_w > 0.82` nos 15 VFX de chão).
5. **HUD Estrutural em 9-Slice:**
   - Barras horizontais (`hud_hp_bar_frame`, `hud_mana_bar_frame`), `hud_panel_frame` e `btn_primary_frame` usam **base geométrica simétrica 9-slice em código** (pixel art `nearest`, interior 100% vazado), evitando distorções de difusão em retângulos.

---

## 2. Tabela 1 — VFX Externos das Skills (28 itens)

> Os **15 itens marcados com `Elipse 3/4 (0.60)`** são gerados em `128×80` / `64×40` para alinhar ao plano do chão do mapa; os outros **13 itens** permanecem `1:1` (`128×128`).

### 2.1. Arya (Fighter) — *Espada Rosa `#FF5CA8`*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `slash_arc` | `slash` (ataque) | Arco fino `→ ±45°` | Rastro crescente de corte energético rosa-vibrante/magenta com núcleo branco brilhante | sword, handle, character, floor, tileset |
| `fury_reward_burst` | `fury_reward` (especial) | Arco largo `→ ±65°` | Onda de corte explosiva espessa em rosa-choque incandescente e carmesim com faíscas | sword, solid object, grid, tileset |
| `whirlwind_dash_ring` | `whirlwind_dash` (giro) | `Elipse 3/4 (0.60)` | Ciclone giratório em oval horizontal largo deitado no chão (vista 3/4 oblíqua) com rastros rosa-vibrante/magenta e centro vazio | character, coin, gear, gold, perfect circle, vertical oval |
| `blade_throw_proj` | `blade_throw` (voo) | Disco/lâmina `→ 0°` | Rastro giratório da lâmina rosa-luminosa em blur circular com cauda curta magenta | static sword, cyan, tileset |
| `blade_throw_stun_ring` | `blade_throw` (impacto) | `Elipse 3/4 (0.60)` | Onda de choque em elipse horizontal larga no chão (vista 3/4 oblíqua) rosa-magenta com arcos elétricos branco-dourados de stun | button, shield, cyan, stone floor, perfect circle, vertical oval |

### 2.2. Warrior (Tank) — *Aço/Azul-Ferro + Âmbar*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `heavy_strike_cleave` | `heavy_strike` | Arco grosso `→ ±55°` | Rastro pesado de impacto metálico cinza-prata com borda laranja-faísca | sword, axe, brick floor, tileset |
| `shield_bash_wave` | `shield_bash` | Cone curto `→ ±40°` | Onda de impacto cinético frontal azul-aço e branco empurrando para frente | knight, shield object, tower |
| `shield_aura` | `shield` | `Elipse 3/4 (0.60)` | Barreira em anel oval horizontal no plano do chão (vista 3/4 oblíqua) azul-aço translúcido brilhante com interior vazio | opaque sphere, orb, floor, perfect circle, vertical oval |
| `earthquake_slam_crack` | `earthquake_slam` | `Elipse 3/4 (0.60)` | Fissuras sísmicas em perspectiva elíptica horizontal no chão (vista 3/4 oblíqua) radiando do centro com brilho âmbar/laranja + anel oval de impacto | gem ring, 3d volcano, stone tiles, perfect circle, vertical oval |

### 2.3. Archer (Marksman) — *Verde-Esmeralda + Branco Vento*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `quick_shot_arrow` | `quick_shot` | Seta fina `→ 0°` | Flecha esguia com ponta luminosa verde-claro e rastro curto de vento branco | tree, forest, spritesheet |
| `piercing_arrow_proj` | `piercing_arrow` | Lança longa `→ 0°` | Flecha alongada verde-esmeralda com núcleo branco e 2 anéis de ruptura de ar | staff, tree, square icon |
| `tactical_roll_dust` | `tactical_roll` | Faixa/rastro `→ 0°` | Rajada direcional de linhas de vento verde-claro e nuvens estilizadas de poeira | character, bush, mushroom |
| `arrow_rain_zone` | `arrow_rain` (zona) | `Elipse 3/4 (0.60)` | Marca tática fina verde-esmeralda em elipse horizontal no chão (vista 3/4 oblíqua) com 4 marcadores cardinais e interior limpo | solid disc, shield, clock, perfect circle, vertical oval |
| `arrow_rain_streak` | `arrow_rain` (saraivada) | 4 traços `↓` | Feixe esparso de flechas luminosas verdes caindo em diagonal fechada | pixel rain, map, tree |

### 2.4. Mage (DPS Mágico) — *Violeta / Fogo / Gelo*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `magic_missile_proj` | `magic_missile` | Cometa `→ 0°` | Projétil arcano em gota com núcleo branco-lilás, halo violeta e cauda de faíscas | staff, crystal, grid |
| `fireball_proj` | `fireball` (voo) | Cometa grande `→ 0°` | Bola de fogo dinâmica com núcleo branco-amarelo, chamas laranja e cauda de brasas | pumpkin, rock, snake, white background |
| `fireball_explosion` | `fireball` (impacto) | `Elipse 3/4 (0.60)` | Explosão em elipse horizontal larga sobre o chão (vista 3/4 oblíqua) de fogo laranja-amarelo com faíscas externas | stone ring, flower, floor, perfect circle, vertical oval |
| `frost_nova_ring` | `frost_nova` | `Elipse 3/4 (0.60)` | Onda congelante em anel oval horizontal no chão (vista 3/4 oblíqua) ciano-branco com pontas de cristal de gelo e centro vazio | stone floor, snowflake grid, perfect circle, vertical oval |
| `meteor_strike_telegraph` | `meteor_strike` (aviso) | `Elipse 3/4 (0.60)` | Marca de perigo em elipse horizontal larga no chão (vista 3/4 oblíqua) vermelho-laranja brilhante com centro translúcido | maze, stone slab, text, perfect circle, vertical oval |
| `meteor_strike_impact` | `meteor_strike` (impacto) | `Elipse 3/4 (0.60)` | Impacto ígneo massivo em elipse horizontal no plano do chão (vista 3/4 oblíqua) com núcleo branco-amarelo e onda laranja-carmesim | 3d volcano, rocks, perfect circle, vertical oval |

### 2.5. Cleric (Healer) — *Dourado Solar + Verde-Menta*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `smite_bolt` | `smite` | Dardo `→ 0°` | Dardo de luz sagrada branco com aura dourada e rastro curto de partículas | torch, scepter, wings, multiple items |
| `healing_light_burst` | `healing_light` | `Elipse 3/4 (0.60)` | Aura em anel oval horizontal no chão (vista 3/4 oblíqua) dourado e verde-menta com pequenas partículas `+` subindo e centro aberto | pillar, column, stone, candle, torch, perfect circle, vertical oval |
| `sacred_ground_rune` | `sacred_ground` | `Elipse 3/4 (0.60)` | Runa sagrada em elipse horizontal no chão (vista 3/4 oblíqua) dourada luminosa com ornamentos nas 4 pontas e centro aberto | solid plate, coin, floor, perfect circle, vertical oval |
| `divine_resurgence_halo` | `divine_resurgence` | `Elipse 3/4 (0.60)` | Grande onda de luz branco-dourada em elipse horizontal no plano do chão (vista 3/4 oblíqua) com raios solares e centro vazio | necklace, gem, opaque shield, perfect circle, vertical oval |

### 2.6. Enchanter (Support) — *Turquesa Elétrico + Roxo Cósmico*
| Asset ID | Skill / Fase | Silhueta-Guia | Brief Visual | Negative |
| :--- | :--- | :--- | :--- | :--- |
| `kinetic_pulse_orb` | `kinetic_pulse` | Onda/orbe `→ 0°` | Pulso cinético em arco duplo ciano-turquesa à frente de núcleo brilhante | gray floor, button, coin |
| `aegis_barrier_dome` | `aegis_barrier` | `Elipse 3/4 (0.60)` | Barreira energética em hexágono achatado em perspectiva 3/4 horizontal no chão ciano-dourada e centro vazio | stone lid, opaque disc, perfect circle, vertical oval |
| `gravity_surge_vortex` | `gravity_surge` | `Elipse 3/4 (0.60)` | Vórtice gravitacional espiralado em elipse horizontal larga no chão (vista 3/4 oblíqua) roxo-escuro, violeta e magenta | brick portal, loose tentacles, perfect circle, vertical oval |
| `bastion_overload_dome` | `bastion_overload` | `Elipse 3/4 (0.60)` | Cúpula/anel amplo em elipse horizontal no chão (vista 3/4 oblíqua) turquesa elétrico segmentado com faíscas e interior translúcido | solid igloo, building, opaque dome, perfect circle, vertical oval |

---

## 3. Tabela 2 — Assets de UI (44 itens — sempre `1:1` planos, sem projeção elíptica)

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

---

## 5. Rodada V2.1 — Re-geração Elíptica dos 15 VFX de Chão
- **Subconjunto (15 itens × 4 variantes = 60 renders):**
  - `vfx_impacts` (4): `blade_throw_stun_ring`, `earthquake_slam_crack`, `fireball_explosion`, `meteor_strike_impact`
  - `vfx_zones` (6): `whirlwind_dash_ring`, `arrow_rain_zone`, `frost_nova_ring`, `meteor_strike_telegraph`, `sacred_ground_rune`, `gravity_surge_vortex`
  - `vfx_auras` (5): `shield_aura`, `healing_light_burst`, `divine_resurgence_halo`, `aegis_barrier_dome`, `bastion_overload_dome`
- **Parâmetros na RTX 4090 (`~/loci-rtx-weekend/gpu_pipeline/assets_v2_ellipse/`):**
  - `ELLIPSE_Y_RATIO = 0.60`, saída `128×80` e `64×40`, `cscale = 0.80`, guarda `too_round` (`bbox_h / bbox_w > 0.82`).
  - Saída isolada em `~/loci-rtx-weekend/outputs/assets_v2_ellipse/` sem sobrescrever `outputs/assets_v2/`.
- **Integração futura (nova branch a partir da `develop`):** combinar estes **15 VFX elípticos** (`angle = 0`, ancorados no plano do chão) com os **13 VFX direcionais** e **44 assets de UI `1:1`** já aprovados da rodada V2.
