-- Poços de vida do mapa principal (estilo relíquias de cura do ARAM).
--
-- Cada poço (ArenaMap.wells) começa ativo. Quando um jogador vivo e ferido pisa no círculo do poço,
-- ele cura HEAL_PCT da vida máxima (mais HEAL_FLAT), o coração some e o poço volta depois de
-- RESPAWN_TICKS. Se dois jogadores chegarem no mesmo tick, cura quem estiver mais perto do centro.
--
-- O estado vai para os clientes na propriedade "map_wells": uma letra por poço, "a" = ativo,
-- "x" = esperando voltar (ex.: "axaa"). Letras e não dígitos: a rede converte "0111" em número
-- e perde o zero da frente.

local ArenaMap = require("core.arena_map")
local CombatSystem = require("core.combat_system")
local LociUtil = require("core.loci_util")
local ReplicatedState = require("core.replicated_state")
local RespawnSystem = require("respawn_system")

local HealthWells = {}

HealthWells.PICKUP_RADIUS = 6.0      -- u (o anel vermelho do poço tem ~5.5u de raio)
HealthWells.HEAL_PCT = 0.20          -- da vida máxima
HealthWells.HEAL_FLAT = 0            -- cura fixa somada ao percentual
HealthWells.RESPAWN_TICKS = LociUtil.seconds(40)
HealthWells.ONLY_WHEN_HURT = true    -- jogador com vida cheia passa por cima sem gastar o poço

local wells = {} -- { x, y, active, ready_tick }
local sync = ReplicatedState.new("map_wells")

function HealthWells.reset()
    wells = {}
    for i, p in ipairs(ArenaMap.wells) do
        wells[i] = { x = p[1], y = p[2], active = true, ready_tick = 0 }
    end
    sync:reset()
end
HealthWells.reset()

function HealthWells.get_wells()
    return wells
end

function HealthWells.state_string()
    local t = {}
    for i, w in ipairs(wells) do
        t[i] = w.active and "a" or "x"
    end
    return table.concat(t)
end

local function is_dead_entity(entity_id)
    if RespawnSystem and RespawnSystem.is_dead and RespawnSystem.is_dead(entity_id) then
        return true
    end
    local dead_prop = LociUtil.get_prop(entity_id, "is_dead")
    return dead_prop == "true" or dead_prop == true or dead_prop == "1" or dead_prop == 1
end

local function read_hp(entity_id)
    local hp_raw = LociUtil.get_prop(entity_id, "hp")
    local hp = (hp_raw ~= nil) and CombatSystem.get_effective_hp(entity_id) or 0
    return hp, LociUtil.get_number(entity_id, "max_hp", hp)
end

local function can_use(entity_id)
    if is_dead_entity(entity_id) then return false end
    local hp, max_hp = read_hp(entity_id)
    if hp <= 0 then return false end
    if not HealthWells.ONLY_WHEN_HURT then return true end
    return hp < max_hp
end

-- Jogador vivo que pode usar o poço e está mais perto do centro, ou nil.
local function closest_user(well, player_ids, is_alive, get_xy)
    local r2 = HealthWells.PICKUP_RADIUS * HealthWells.PICKUP_RADIUS
    local best_id, best_d2 = nil, nil
    for _, entity_id in ipairs(player_ids) do
        if is_alive(entity_id) then
            local px, py = get_xy(entity_id)
            if px and py then
                local d2 = (px - well.x) ^ 2 + (py - well.y) ^ 2
                local closer = d2 <= r2 and (best_d2 == nil or d2 < best_d2)
                if closer and can_use(entity_id) then
                    best_id, best_d2 = entity_id, d2
                end
            end
        end
    end
    return best_id
end

local function heal(entity_id)
    local hp, max_hp = read_hp(entity_id)
    local amount = math.floor(max_hp * HealthWells.HEAL_PCT + HealthWells.HEAL_FLAT + 0.5)
    local new_hp = math.min(max_hp, hp + amount)
    CombatSystem.write_hp(entity_id, new_hp)
    return hp, new_hp
end

local function try_consume(well, player_ids, is_alive, get_xy, current_tick)
    local user = closest_user(well, player_ids, is_alive, get_xy)
    if not user then return false end
    local old_hp, new_hp = heal(user)
    well.active = false
    well.ready_tick = current_tick + HealthWells.RESPAWN_TICKS
    LociUtil.log("[Poço] Jogador %s curou %d HP (%d -> %d). Volta no tick %d",
        tostring(user),
        math.floor((new_hp - old_hp) + 0.5),
        math.floor(old_hp + 0.5),
        math.floor(new_hp + 0.5),
        math.floor(well.ready_tick))
    return true
end

--- Chamado a cada tick.
--- player_ids: lista ordenada dos jogadores conectados (ordem determinística)
--- is_alive: função(entity_id) -> bool
--- get_xy: função(entity_id) -> x, y (ou nil)
function HealthWells.update_tick(current_tick, player_ids, is_alive, get_xy)
    for _, w in ipairs(wells) do
        if not w.active then
            if current_tick >= w.ready_tick then
                w.active = true
                sync:mark_dirty()
            end
        elseif try_consume(w, player_ids, is_alive, get_xy, current_tick) then
            sync:mark_dirty()
        end
    end
    sync:flush(player_ids, HealthWells.state_string)
end

function HealthWells.on_player_leave(entity_id)
    sync:forget(entity_id)
end

return HealthWells
