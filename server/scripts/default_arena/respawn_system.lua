-- Sistema de Respawn para Loci Arena
-- Revive jogadores mortos a cada 10 segundos

local ArenaMap = require("core.arena_map")
local LociUtil = require("core.loci_util")
local DashSystem = require("systems.dash_system")

local respawn_system = {}

-- Configurações
local RESPAWN_INTERVAL_TICKS = 300  -- 10 segundos a 30 Hz

-- Estado interno
local current_tick_internal = 0
local dead_players = {}  -- Lista array de jogadores mortos: { {id=1, death_tick=0}, ... }

-- Encontra o índice de um jogador morto
local function find_dead_player_index(entity_id)
    for i, p in ipairs(dead_players) do
        if p.id == entity_id then return i end
    end
    return nil
end

-- Adicionar jogador à lista de mortos
function respawn_system.mark_dead(entity_id)
    if not find_dead_player_index(entity_id) then
        table.insert(dead_players, {id = entity_id, death_tick = current_tick_internal})
    end
    Loci.Commands.set_property(entity_id, "is_dead", "true")
    Loci.Commands.set_property(entity_id, "stunned_until", "0")
    Loci.Commands.set_property(entity_id, "disarmed_until", "0")
    Loci.Commands.set_property(entity_id, "paralyzed_until", "0")
    DashSystem.cancel_dash(entity_id)
    DashSystem.set_dead_collision(entity_id)
    Loci.Commands.set_property(entity_id, "casting_until", "0")
    Loci.Commands.set_property(entity_id, "slowed_until", "0")
    Loci.Commands.set_property(entity_id, "slow_multiplier", "1")
    Loci.Commands.set_property(entity_id, "speed_boost_until", "0")
    Loci.Commands.set_property(entity_id, "speed_boost_mult", "1")
    Loci.Commands.set_property(entity_id, "mag_def_bonus", "0")
    Loci.Commands.set_property(entity_id, "mag_def_bonus_until", "0")
    Loci.Commands.set_property(entity_id, "fragile", "0")
    Loci.Commands.set_property(entity_id, "fragile_until", "0")
    local cs = package.loaded["core.combat_system"]
    if cs and cs.clear_shield then
        cs.clear_shield(entity_id, current_tick_internal)
    else
        Loci.Commands.set_property(entity_id, "shield", "0")
        Loci.Commands.set_property(entity_id, "shield_active", "0")
        Loci.Commands.set_property(entity_id, "shield_end_tick", "0")
    end
    if cs and cs.set_fury_state then
        cs.set_fury_state(entity_id, false, 0, current_tick_internal)
    else
        Loci.Commands.set_property(entity_id, "fury_active", "false")
        Loci.Commands.set_property(entity_id, "fury_until", "0")
    end
    if cs and cs.set_invulnerable then
        cs.set_invulnerable(entity_id, 0, current_tick_internal)
    else
        Loci.Commands.set_property(entity_id, "invulnerable_until", "0")
    end
    if cs and cs.clear_slow then
        cs.clear_slow(entity_id, current_tick_internal)
    end
end

-- Remover jogador da lista de mortos (quando reviver)
function respawn_system.mark_alive(entity_id)
    local idx = find_dead_player_index(entity_id)
    if idx then
        table.remove(dead_players, idx)
    end
    Loci.Commands.set_property(entity_id, "is_dead", "false")
    Loci.Commands.set_property(entity_id, "stunned_until", "0")
    Loci.Commands.set_property(entity_id, "disarmed_until", "0")
    Loci.Commands.set_property(entity_id, "paralyzed_until", "0")
    DashSystem.cancel_dash(entity_id)
    DashSystem.restore_alive_collision(entity_id)
    Loci.Commands.set_property(entity_id, "casting_until", "0")
    Loci.Commands.set_property(entity_id, "slowed_until", "0")
    Loci.Commands.set_property(entity_id, "slow_multiplier", "1")
    Loci.Commands.set_property(entity_id, "speed_boost_until", "0")
    Loci.Commands.set_property(entity_id, "speed_boost_mult", "1")
    Loci.Commands.set_property(entity_id, "mag_def_bonus", "0")
    Loci.Commands.set_property(entity_id, "mag_def_bonus_until", "0")
    Loci.Commands.set_property(entity_id, "fragile", "0")
    Loci.Commands.set_property(entity_id, "fragile_until", "0")
    local cs = package.loaded["core.combat_system"]
    if cs and cs.clear_shield then
        cs.clear_shield(entity_id, current_tick_internal)
    else
        Loci.Commands.set_property(entity_id, "shield", "0")
        Loci.Commands.set_property(entity_id, "shield_active", "0")
        Loci.Commands.set_property(entity_id, "shield_end_tick", "0")
    end
    if cs and cs.set_fury_state then
        cs.set_fury_state(entity_id, false, 0, current_tick_internal)
    else
        Loci.Commands.set_property(entity_id, "fury_active", "false")
        Loci.Commands.set_property(entity_id, "fury_until", "0")
    end
    if cs and cs.set_invulnerable then
        cs.set_invulnerable(entity_id, 0, current_tick_internal)
    else
        Loci.Commands.set_property(entity_id, "invulnerable_until", "0")
    end
    if cs and cs.clear_slow then
        cs.clear_slow(entity_id, current_tick_internal)
    end
end

-- Verificar se um jogador está morto
function respawn_system.is_dead(entity_id)
    return find_dead_player_index(entity_id) ~= nil
end

-- Reposiciona o jogador num dos spawns do time, ciclando entre eles para não empilhar.
-- team: time do jogador (padrão: propriedade "team" da entidade).
local spawn_counters = {}
function respawn_system.move_to_team_spawn(entity_id, team)
    team = tostring(team or LociUtil.get_prop(entity_id, "team") or "1")
    spawn_counters[team] = (spawn_counters[team] or 0) + 1
    local x, y = ArenaMap.spawn_point(team, spawn_counters[team])
    if not (x and y) then
        return false
    end
    LociUtil.place(entity_id, x, y)
    return true
end

-- Reviver um jogador específico
function respawn_system.revive_player(entity_id)
    local idx = find_dead_player_index(entity_id)
    if idx then
        local max_hp = tonumber(Loci.get_entity_property(entity_id, "max_hp") or 100) or 100
        
        -- Limpar CCs/buffs/dash residuais, remover da lista e marcar vivo
        respawn_system.mark_alive(entity_id)

        -- Restaurar HP (write_hp mantém o HP pendente do tick consistente)
        local cs = package.loaded["core.combat_system"]
        if cs and cs.write_hp then
            cs.write_hp(entity_id, max_hp)
        else
            Loci.Commands.set_property(entity_id, "hp", tostring(max_hp))
        end

        -- Renasce na base do próprio time (mapa principal)
        respawn_system.move_to_team_spawn(entity_id)

        Loci.Log.info("[Respawn] Entity " .. entity_id .. " has been revived!")
        return true
    end
    return false
end

-- Verificar e processar respawn (chamado a cada tick)
function respawn_system.process_tick(current_tick)
    current_tick_internal = current_tick
    local revived_count = 0
    
    -- Iterar de trás pra frente pois podemos remover elementos
    for i = #dead_players, 1, -1 do
        local p = dead_players[i]
        -- A cada 10 segundos (300 ticks), reviver o jogador
        if current_tick - p.death_tick >= RESPAWN_INTERVAL_TICKS then
            -- Como usamos revive_player que faz table.remove internamente,
            -- é seguro pois estamos indo de trás para frente.
            respawn_system.revive_player(p.id)
            revived_count = revived_count + 1
        end
    end

    if revived_count > 0 then
        Loci.Log.info("[Respawn] Revived " .. revived_count .. " players")
    end
end

-- Limpar estado quando jogador sai
function respawn_system.cleanup(entity_id)
    local idx = find_dead_player_index(entity_id)
    if idx then
        table.remove(dead_players, idx)
    end
end

return respawn_system
