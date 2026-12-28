-- Testes das caixas quebráveis (systems/crates.lua) com um Loci falso.
package.path = "server/scripts/default_arena/?.lua;" .. package.path

local function check(cond, msg)
    if not cond then error(msg, 2) end
    print("  [PASS] " .. msg)
end

print("=== Caixas quebráveis ===")

local props, pos, next_id, alive_obs = {}, {}, 100, {}
_G.Loci = {
    get_entity_property = function(id, k) return props[id] and props[id][k] end,
    get_entity_position = function(id) return pos[id] end,
    Commands = {
        set_property = function(id, k, v) props[id] = props[id] or {}; props[id][k] = v end,
        spawn_static_obstacle = function(d) next_id = next_id + 1; alive_obs[next_id] = d.blueprint; return next_id end,
        destroy_static_obstacle = function(id) alive_obs[id] = nil end,
    },
    Log = { info = function() end },
}

local ArenaMap = require("core.arena_map")
ArenaMap.use("mata_mata") -- estes cenários descrevem o mapa original 1200x800 (o padrão do servidor é o grande)
local ArenaObstacles = require("data.arena_obstacles")
ArenaObstacles.initialize()
local Crates = require("systems.crates")
Crates.reset()
local alive = function() return true end
local get_xy = function(id) local p = pos[id]; if p then return p.x, p.y end end

local n = #ArenaMap.crates
check(n == 10 and Crates.state_string() == string.rep("a", 10), "10 caixas começam inteiras")
local c1 = ArenaMap.crates[1]
local name1 = Crates.name(1)
check(ArenaObstacles.created_ids[name1] ~= nil, "caixa 1 tem obstáculo na engine")

-- célula da caixa bloqueia antes de quebrar
local mx, my = (c1.x0 + c1.x1) / 2, (c1.y0 + c1.y1) / 2
check(not ArenaMap.circle_free(mx, my), "centro da caixa 1 bloqueado")

-- projétil bate no obstáculo da caixa: 1 golpe
Crates.on_static_collision(ArenaObstacles.created_ids[name1], 10)
check(Crates.state_string():sub(1, 1) == "b", "projétil deixa a caixa com 2 golpes")

-- golpe corpo a corpo (slash) na frente do personagem
local slash = { range = 16, aoe_radius = 7, damage = 570 }
Crates.on_skill_cast("slash", slash, mx - 8, my, 1, 0, 11)
check(Crates.state_string():sub(1, 1) == "c", "golpe de espada conta")

-- cura não quebra
Crates.on_skill_cast("healing_light", { range = 36, aoe_radius = 1.5, heal_amount = 500 }, mx - 6, my, 1, 0, 12)
check(Crates.state_string():sub(1, 1) == "c", "habilidade sem dano não conta")

-- projéteis não contam no lançamento (só ao bater)
Crates.on_skill_cast("quick_shot", { range = 52, aoe_radius = 4, damage = 440, projectile_speed = 5 }, mx - 6, my, 1, 0, 13)
check(Crates.state_string():sub(1, 1) == "c", "lançar flecha não conta, só quando ela bate")

-- terceiro golpe quebra
Crates.on_skill_cast("slash", slash, mx - 8, my, 1, 0, 14)
check(Crates.state_string():sub(1, 1) == "x", "terceiro golpe quebra a caixa")
check(ArenaObstacles.created_ids[name1] == nil, "obstáculo da caixa some da engine")
check(ArenaMap.circle_free(mx, my), "lugar da caixa fica livre para andar")

-- estado vai para os jogadores
props[1] = { hp = "100" }; pos[1] = { x = mx, y = my }
Crates.update_tick(15, { 1 }, alive, get_xy)
check(props[1].map_crates:sub(1, 1) == "x", "jogador recebe map_crates")

-- não volta antes do tempo nem com alguém em cima
Crates.update_tick(14 + Crates.RESPAWN_TICKS - 1, { 1 }, alive, get_xy)
check(Crates.state_string():sub(1, 1) == "x", "não volta antes de 45 s")
Crates.update_tick(14 + Crates.RESPAWN_TICKS, { 1 }, alive, get_xy)
check(Crates.state_string():sub(1, 1) == "x", "não volta com jogador em cima")
pos[1] = { x = mx - 30, y = my }
Crates.update_tick(14 + Crates.RESPAWN_TICKS + 1, { 1 }, alive, get_xy)
check(Crates.state_string():sub(1, 1) == "a" and props[1].map_crates:sub(1, 1) == "a", "volta inteira quando o lugar fica livre")
check(ArenaObstacles.created_ids[name1] ~= nil and not ArenaMap.circle_free(mx, my), "obstáculo e colisão voltam")

-- área: Nova de Gelo em volta do conjurador
local c2 = ArenaMap.crates[2]
local cx2, cy2 = (c2.x0 + c2.x1) / 2, c2.y0 - 3
local hits = Crates.on_skill_cast("frost_nova", { range = 0, aoe_radius = 14, damage = 380 }, cx2, cy2, 0, 0, 2000)
check(hits >= 1 and Crates.state_string():sub(2, 2) == "b", "Nova de Gelo acerta caixa perto")

-- meteoro no ponto mirado
local c3 = ArenaMap.crates[3]
local tx, ty = (c3.x0 + c3.x1) / 2, (c3.y0 + c3.y1) / 2
local before = Crates.get_state(3).hp
Crates.on_skill_cast("meteor_strike", { range = 56, aoe_radius = 18, damage = 1300 }, tx - 56, ty, 1, 0, 2001)
check(Crates.get_state(3).hp == before - 1, "meteoro acerta a caixa no ponto mirado")
-- meteoro curto (mira a meio caminho) não alcança
local c10 = ArenaMap.crates[10]
local t10x, t10y = (c10.x0 + c10.x1) / 2, (c10.y0 + c10.y1) / 2
local b10 = Crates.get_state(10).hp
Crates.on_skill_cast("meteor_strike", { range = 56, aoe_radius = 18, damage = 1300 }, t10x - 56, t10y, 0.3, 0, 2002)
check(Crates.get_state(10).hp == b10, "meteoro mirado longe da caixa não a acerta")

local fury = require("data.skills.fury_reward")
local hp_before = Crates.get_state(1).hp
Crates.on_skill_cast("fury_reward", fury, c1.x0 - 60, my, 1, 0, 2003)
Crates.on_skill_cast("fury_reward", fury, c1.x0 - 8, my, -1, 0, 2004)
check(Crates.get_state(1).hp == hp_before, "caixa longe ou atrás do cone fica intacta")
Crates.on_skill_cast("fury_reward", fury, c1.x0 - 24, my, 1, 0, 2005)
check(Crates.get_state(1).hp == hp_before - 1, "arco tangente à face da caixa aplica um golpe")

Crates.on_skill_cast("fury_reward", fury, c1.x1 - 4, c1.y0 - 12, 1, 0, 2006)
check(Crates.get_state(1).hp == hp_before - 1, "caixa totalmente além da lateral fica a salvo")
Crates.on_skill_cast("fury_reward", fury, c1.x0 - 4, c1.y0 - 8, 1, 0, 2007)
check(Crates.get_state(1).hp == hp_before - 2, "lateral atravessa a caixa com canto mais próximo fora do setor")

-- formato da área de cada habilidade (systems/skill_areas.lua), deduzido dos dados reais
local SkillAreas = require("systems.skill_areas")
local CharacterFactory = require("systems.character_factory")
local expected = {
    fireball = "projectile", quick_shot = "projectile", frost_nova = "self", slash = "melee",
    meteor_strike = "ground", whirlwind_dash = "dash", shield_bash = "dash",
}
for name, shape in pairs(expected) do
    local skill = CharacterFactory.load_skill(name)
    check(SkillAreas.shape_of(name, skill) == shape, name .. " acerta o chão como " .. shape)
end

print("\n>>> Caixas quebráveis: todos os testes passaram <<<")
