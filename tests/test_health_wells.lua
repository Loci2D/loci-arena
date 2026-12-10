-- Testes dos poços de vida (systems/health_wells.lua) com um Loci falso.
package.path = "server/scripts/default_arena/?.lua;./?.lua;" .. package.path
require("tests.lua54_format_guard").install()

local function check(cond, msg)
    if not cond then error(msg, 2) end
    print("  [PASS] " .. msg)
end

print("=== Poços de vida (estilo ARAM) ===")

local props, pos, logs = {}, {}, {}
_G.Loci = {
    get_entity_property = function(id, k) return props[id] and props[id][k] end,
    get_entity_position = function(id) return pos[id] end,
    Commands = { set_property = function(id, k, v) props[id] = props[id] or {}; props[id][k] = v end },
    Log = { info = function(msg) logs[#logs + 1] = msg end },
}

local ArenaMap = require("core.arena_map")
ArenaMap.use("mata_mata") -- estes cenários descrevem o mapa original 1200x800 (o padrão do servidor é o grande)
local HW = require("systems.health_wells")
HW.reset()
local alive = function() return true end
local get_xy = function(id) local p = pos[id]; if p then return p.x, p.y end end
local W = ArenaMap.wells[1]

check(#HW.get_wells() == 4 and HW.state_string() == "aaaa", "4 poços começam ativos")

-- Jogador longe: nada muda, mas recebe o estado
props[1] = { hp = "1000", max_hp = "5000" }
pos[1] = { x = W[1] + 20, y = W[2] }
HW.update_tick(1, { 1 }, alive, get_xy)
check(props[1].hp == "1000" and props[1].map_wells == "aaaa", "longe do poço não cura e recebe map_wells")

-- Pisa no poço 1: cura 20% (1000) e o poço some
pos[1] = { x = W[1] + 3, y = W[2] + 2 }
HW.update_tick(2, { 1 }, alive, get_xy)
check(props[1].hp == "2000", "cura 20% da vida máxima")
check(props[1].map_wells == "xaaa", "poço 1 some depois de usado")

-- Continua em cima: não cura de novo
HW.update_tick(3, { 1 }, alive, get_xy)
check(props[1].hp == "2000", "poço recarregando não cura")

-- Vida cheia não gasta poço
props[2] = { hp = "5000", max_hp = "5000" }
local W2 = ArenaMap.wells[2]
pos[2] = { x = W2[1], y = W2[2] }
HW.update_tick(4, { 1, 2 }, alive, get_xy)
check(props[2].map_wells == "xaaa" and props[2].hp == "5000", "vida cheia passa sem gastar o poço 2")

-- Não passa de max_hp
props[2].hp = "4900"
HW.update_tick(5, { 1, 2 }, alive, get_xy)
check(props[2].hp == "5000" and props[2].map_wells == "xxaa", "cura não passa da vida máxima e poço 2 some")

-- Volta depois de RESPAWN_TICKS
HW.update_tick(2 + HW.RESPAWN_TICKS - 1, { 1, 2 }, function() return false end, get_xy)
check(props[1].map_wells == "xxaa", "poço ainda não voltou 1 tick antes")
HW.update_tick(5 + HW.RESPAWN_TICKS, { 1, 2 }, function() return false end, get_xy)
check(props[1].map_wells == "aaaa" and props[2].map_wells == "aaaa", "poços voltam depois de 40 s")

-- Morto não pega (nem se alive() retornar true por CommandBuffer diferido)
props[1].hp = "100"
HW.update_tick(6 + HW.RESPAWN_TICKS, { 1 }, function() return false end, get_xy)
check(props[1].hp == "100", "jogador morto não usa o poço")

props[1].hp = "0"
pos[1] = { x = W[1], y = W[2] }
HW.update_tick(7 + HW.RESPAWN_TICKS, { 1 }, alive, get_xy)
check(props[1].hp == "0" and HW.get_wells()[1].active == true, "jogador com hp=0 não consome o poço")

-- Centros dos poços são alcançáveis (o pedestal é sólido, mas o anel em volta é livre)
for i, w in ipairs(ArenaMap.wells) do
    local ok = false
    for a = 0, 15 do
        local ang = a * math.pi / 8
        local x, y = w[1] + math.cos(ang) * 4.5, w[2] + math.sin(ang) * 4.5
        if ArenaMap.circle_free(x, y) then ok = true break end
    end
    check(ok, "poço " .. i .. " tem lugar livre dentro do raio de cura")
end

-- Regressão Lua 5.4: HP fracionário (ex.: após dano mitigado) não pode quebrar string.format("%d", ...)
HW.reset()
logs = {}
props[1] = { hp = "4883.54", max_hp = "5500" }
pos[1] = { x = W[1], y = W[2] }
HW.update_tick(100, { 1 }, alive, get_xy)
check(props[1].hp == "5500", "HP fracionário até max_hp cura corretamente sem erro Lua 5.4")
check(#logs == 1 and string.find(logs[1], "[Poço]", 1, true) ~= nil
    and string.find(logs[1], "[log format error:", 1, true) == nil,
    "log do poço com HP fracionário até max_hp formata sem erro")

-- HP fracionário que não encosta em max_hp
logs = {}
props[2] = { hp = "2123.45", max_hp = "5500" }
pos[2] = { x = W2[1], y = W2[2] }
HW.update_tick(101, { 1, 2 }, alive, get_xy)
check(tonumber(props[2].hp) > 3223 and tonumber(props[2].hp) < 3224,
    "HP fracionário abaixo de max_hp soma cura corretamente")
check(#logs == 1 and string.find(logs[1], "[Poço]", 1, true) ~= nil
    and string.find(logs[1], "[log format error:", 1, true) == nil,
    "log do poço com HP fracionário parcial formata sem erro")

-- Blindagem de LociUtil.log contra erro de formatação
local LociUtil = require("core.loci_util")
logs = {}
LociUtil.log("teste %d", 12.34)
check(#logs == 1 and string.find(logs[1], "[log format error:", 1, true) ~= nil,
    "LociUtil.log captura erro de formatação Lua 5.4 sem abortar")

-- Regressão CommandBuffer diferido: HealthWells compõe HP efetivo com dano/morte no mesmo tick
do
    local q = {}
    _G.Loci.Commands.set_property = function(id, k, v)
        q[#q + 1] = { id = id, k = k, v = tostring(v) }
    end
    local function flush_q()
        for _, c in ipairs(q) do
            props[c.id] = props[c.id] or {}
            props[c.id][c.k] = c.v
        end
        q = {}
    end

    package.loaded["core.combat_system"] = nil
    package.loaded["respawn_system"] = nil
    package.loaded["systems.character_factory"] = nil
    package.loaded["systems.health_wells"] = nil

    local CS = require("core.combat_system")
    local CF = require("systems.character_factory")
    local HW2 = require("systems.health_wells")
    HW2.reset()

    -- 1. Dano não-letal + poço no mesmo tick: cura aplica sobre HP pós-dano (5000 - 1500 + 1000 = 4500)
    CF.update_tick(500)
    props[1] = { team = "1", hp = "5000", max_hp = "5000", shield = "0", is_dead = "false" }
    pos[1] = { x = W[1], y = W[2] }
    CS.process_hit(2, 1, 1500, CS.DamageType.TRUE, false)
    HW2.update_tick(500, { 1 }, alive, get_xy)
    flush_q()
    check(props[1].hp == "4500", "CommandBuffer diferido: dano + poço no mesmo tick compõem HP (4500)")

    -- 2. Poço + fenda/dano no mesmo tick: dano lê HP curado (200 + 1000 - 600 = 600, não morre)
    HW2.reset()
    CF.update_tick(501)
    props[1] = { team = "1", hp = "200", max_hp = "5000", shield = "0", is_dead = "false" }
    pos[1] = { x = W[1], y = W[2] }
    HW2.update_tick(501, { 1 }, alive, get_xy)
    local r_quake = CS.process_hit(2, 1, 600, CS.DamageType.TRUE, false)
    flush_q()
    check(r_quake.lethal == false and props[1].hp == "600" and props[1].is_dead == "false",
        "CommandBuffer diferido: poço antes de dano no mesmo tick salva o jogador (600 HP)")

    -- 3. Dano letal + poço no mesmo tick (mesmo com alive() ingênuo): poço não cura cadáver nem gasta
    HW2.reset()
    CF.update_tick(502)
    props[1] = { team = "1", hp = "200", max_hp = "5000", shield = "0", is_dead = "false" }
    pos[1] = { x = W[1], y = W[2] }
    local r_lethal = CS.process_hit(2, 1, 300, CS.DamageType.TRUE, false)
    HW2.update_tick(502, { 1 }, alive, get_xy)
    flush_q()
    check(r_lethal.lethal == true and props[1].hp == "0" and props[1].is_dead == "true"
        and HW2.get_wells()[1].active == true,
        "CommandBuffer diferido: morte no mesmo tick impede consumo/cura do poço")
end

print("\n>>> Poços de vida: todos os testes passaram <<<")
