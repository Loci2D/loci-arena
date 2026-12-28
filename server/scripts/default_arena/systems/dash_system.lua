-- Dash System (Authoritative Server)
-- Ciclo de vida centralizado dos impulsos de dash (whirlwind_dash, tactical_roll,
-- shield_bash, earthquake_slam e o puxão do gravity_surge).
--
-- Durante o dash o jogador troca o collision_filter da engine para não colidir
-- com outros jogadores (mask sem o bit PLAYER), eliminando o bodyblock físico
-- do Rust que projetava/zerava entity.velocity e encurtava o impulso. Ao fim
-- natural, interrupção por CC/muro ou morte, o filtro e o dashing_until voltam
-- ao estado normal — nenhum caminho pode vazar o filtro de dash.

local DashSystem = {}

-- Fallbacks equivalentes a Loci.Physics.Layer usados pela engine Rust:
-- SOLID_WALL=1, PLAYER=2, TRIGGER_ZONE=4, PROJECTILE=8.
local FALLBACK = {
    player_layer = 2,
    solid_wall = 1,
    trigger_zone = 4,
    projectile = 8,
}

local function layer_bits()
    local L = (Loci and Loci.Physics and Loci.Physics.Layer) or {}
    return {
        player = L.PLAYER or FALLBACK.player_layer,
        solid_wall = L.SOLID_WALL or FALLBACK.solid_wall,
        trigger_zone = L.TRIGGER_ZONE or FALLBACK.trigger_zone,
        projectile = L.PROJECTILE or FALLBACK.projectile,
    }
end

local default_mask, dash_mask
local function masks()
    if not default_mask then
        local b = layer_bits()
        default_mask = b.solid_wall + b.player + b.trigger_zone + b.projectile
        dash_mask = b.solid_wall + b.trigger_zone + b.projectile
    end
    return default_mask, dash_mask
end

local function set_filter(entity_id, mask)
    if Loci and Loci.Commands and Loci.Commands.set_collision_filter then
        Loci.Commands.set_collision_filter(entity_id, layer_bits().player, mask)
    end
end

local function is_entity_dead(entity_id)
    local rs = package.loaded["respawn_system"]
    if rs and rs.is_dead and rs.is_dead(entity_id) then
        return true
    end
    if Loci and Loci.get_entity_property then
        local dead_prop = Loci.get_entity_property(entity_id, "is_dead")
        if dead_prop == "true" or dead_prop == true then
            return true
        end
    end
    return false
end

function DashSystem.set_dead_collision(entity_id)
    if Loci and Loci.Commands and Loci.Commands.set_sensor then
        Loci.Commands.set_sensor(entity_id, true)
    end
    set_filter(entity_id, 0)
end

function DashSystem.restore_alive_collision(entity_id)
    if Loci and Loci.Commands and Loci.Commands.set_sensor then
        Loci.Commands.set_sensor(entity_id, false)
    end
    local normal = masks()
    set_filter(entity_id, normal)
end

-- Só o salto sísmico agenda um impacto. O callback retém este mesmo registro
-- até a aterrissagem, mesmo se outro dash começar antes disso.
local landings = {}

function DashSystem.interrupt_landing(entity_id)
    local landing = landings[entity_id]
    if landing then
        landing.cancelled = true
        landings[entity_id] = nil
    end
end

function DashSystem.clear_landing(entity_id, landing)
    if landings[entity_id] == landing then
        landings[entity_id] = nil
    end
end

function DashSystem.stop_on_wall(entity_id)
    Loci.Commands.set_property(entity_id, "dashing_until", "0")
    if is_entity_dead(entity_id) then
        DashSystem.set_dead_collision(entity_id)
    else
        local normal = masks()
        set_filter(entity_id, normal)
    end
    if Loci.Commands.set_velocity then
        Loci.Commands.set_velocity(entity_id, { x = 0, y = 0 })
    end
end

function DashSystem.end_dash(entity_id)
    landings[entity_id] = nil
    Loci.Commands.set_property(entity_id, "dashing_until", "0")
    if is_entity_dead(entity_id) then
        DashSystem.set_dead_collision(entity_id)
    else
        local normal = masks()
        set_filter(entity_id, normal)
    end
end

function DashSystem.cancel_dash(entity_id)
    DashSystem.interrupt_landing(entity_id)
    DashSystem.end_dash(entity_id)
    if Loci.Commands.set_velocity then
        Loci.Commands.set_velocity(entity_id, { x = 0, y = 0 })
    end
end

-- vx/vy são o passo já projetado contra o terreno. Um passo totalmente
-- bloqueado não inicia a janela de travessia de jogadores, mas preserva
-- eventual landing agendado (ex.: earthquake_slam) para impactar onde parou.
function DashSystem.begin_dash(entity_id, current_tick, duration_ticks, vx, vy, landing)
    if is_entity_dead(entity_id) then
        DashSystem.interrupt_landing(entity_id)
        DashSystem.set_dead_collision(entity_id)
        return false
    end
    DashSystem.interrupt_landing(entity_id)
    landings[entity_id] = landing
    Loci.Commands.set_property(entity_id, "casting_until", "0")
    if vx == 0 and vy == 0 then
        DashSystem.stop_on_wall(entity_id)
        return false
    end
    Loci.Commands.set_property(entity_id, "dashing_until", tostring(current_tick + duration_ticks))
    local _, dash = masks()
    set_filter(entity_id, dash)
    Loci.Commands.set_velocity(entity_id, { x = vx, y = vy })
    return true
end

return DashSystem
