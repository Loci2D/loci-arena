-- Testes dos poços de vida (systems/health_wells.lua) com um Loci falso.
package.path = "server/scripts/default_arena/?.lua;" .. package.path

local function check(cond, msg)
    if not cond then error(msg, 2) end
    print("  [PASS] " .. msg)
end

print("=== Poços de vida (estilo ARAM) ===")

local props, pos = {}, {}
_G.Loci = {
    get_entity_property = function(id, k) return props[id] and props[id][k] end,
    get_entity_position = function(id) return pos[id] end,
    Commands = { set_property = function(id, k, v) props[id] = props[id] or {}; props[id][k] = v end },
    Log = { info = function() end },
}

local ArenaMap = require("core.arena_map")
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

print("\n>>> Poços de vida: todos os testes passaram <<<")
