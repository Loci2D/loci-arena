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

--- Verdadeiro enquanto dashing_until estiver no futuro.
function DashSystem.is_dashing(entity_id, current_tick)
    if not (Loci and Loci.get_entity_property and entity_id) then return false end
    local until_tick = tonumber(Loci.get_entity_property(entity_id, "dashing_until")) or 0
    return current_tick < until_tick
end

--- Inicia um dash: define dashing_until, limpa cast lock residual e remove a
--- colisão com outros jogadores pelo restante do impulso.
function DashSystem.begin_dash(entity_id, current_tick, duration_ticks)
    Loci.Commands.set_property(entity_id, "dashing_until", tostring(current_tick + (duration_ticks or 0)))
    Loci.Commands.set_property(entity_id, "casting_until", "0")
    set_filter(entity_id, select(2, masks()))
end

--- Encerra o dash sem tocar na velocidade (expiração natural, troca de
--- personagem, respawn): zera dashing_until e restaura a colisão normal.
function DashSystem.end_dash(entity_id)
    Loci.Commands.set_property(entity_id, "dashing_until", "0")
    set_filter(entity_id, select(1, masks()))
end

--- Cancela o dash: encerra e zera a velocidade residual do impulso.
function DashSystem.cancel_dash(entity_id)
    DashSystem.end_dash(entity_id)
    if Loci and Loci.Commands and Loci.Commands.set_velocity then
        Loci.Commands.set_velocity(entity_id, { x = 0, y = 0 })
    end
end

--- Hard CC (stun/paralisia) interrompe um dash próprio ativo. Retorna true se
--- havia dash em andamento. O puxão do gravity_surge escapa disso porque é
--- aplicado depois do CC dentro da própria habilidade.
function DashSystem.interrupt_for_cc(entity_id, current_tick)
    if DashSystem.is_dashing(entity_id, current_tick) then
        DashSystem.cancel_dash(entity_id)
        return true
    end
    return false
end

--- Restaura apenas o collision_filter padrão do jogador (para caminhos que já
--- zeraram dashing_until por conta própria, ex.: respawn/create_character).
function DashSystem.restore_collision_filter(entity_id)
    set_filter(entity_id, select(1, masks()))
end

return DashSystem
