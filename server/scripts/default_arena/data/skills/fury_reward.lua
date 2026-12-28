-- Fury Reward Skill Data
local CombatSystem = require("core.combat_system")
local TeamUtils = require("core.team_utils")
local Sector = require("core.sector")
local ArenaBounds = require("core.arena_bounds")

return {
    id = "fury_reward",
    name = "Recompensa da Fúria",
    description = "Golpe físico devastador de médio alcance, ativado após um aliado morrer.",
    mana_cost = 0,
    cooldown = 150, -- 5.0s a 30Hz (em 1v1/sem aliados; em times é ativado pela passiva de morte de aliado)
    cast_lock_ticks = 24, -- 0.8s a 30Hz: enraíza durante o golpe (duração da animação Habilidade_2)
    range = 24.0,      -- unidades do mundo (~3 alturas de personagem)
    cone_half_angle_deg = 60, -- semi-ângulo do arco frontal (cone de 120° centrado na mira)
    damage = 750,
    damage_type = CombatSystem.DamageType.PHYSICAL,
    aoe_radius = 9.0, -- campo legado de skill_ranges

    on_execute = function(entity_id, aim_x, aim_y, skill_data)
        local caster_team = Loci.get_entity_property(entity_id, "team")

        -- Check if Fury is active
        local is_fury = CombatSystem.is_fury_active(entity_id)
        if not is_fury then
            -- Verifica se existem aliados no time do jogador.
            -- Se não houver aliados na partida (ex: duelo 1v1 ou modo treino), desbloqueia a habilidade.
            local has_allies = false
            local all_entities = Loci.get_entities_in_radius({ x = 0, y = 0 }, 10000)
            if caster_team ~= nil and all_entities then
                for _, other_id in ipairs(all_entities) do
                    if other_id ~= entity_id and not TeamUtils.is_projectile(other_id) then
                        local other_team = Loci.get_entity_property(other_id, "team")
                        if other_team ~= nil and tostring(other_team) == tostring(caster_team) then
                            has_allies = true
                            break
                        end
                    end
                end
            end
            if has_allies then
                return false, "Habilidade bloqueada. Um aliado precisa morrer para ativar."
            end
        end

        local x, y = TeamUtils.get_entity_xy(entity_id)
        if not x then return false, "Posição do conjurador indisponível." end
        local ux, uy = TeamUtils.normalize_aim(aim_x, aim_y)
        local sector = Sector.new(x, y, ux, uy, skill_data.range, skill_data.cone_half_angle_deg)
        local default_radius = ArenaBounds.PLAYER_COLLIDER_RADIUS
        local query_pad = (ArenaBounds.get_max_collider_radius and ArenaBounds.get_max_collider_radius()) or default_radius
        local enemies = TeamUtils.get_enemies(entity_id, x, y, skill_data.range + query_pad, caster_team)
        local hit_count = 0
        for _, id in ipairs(enemies) do
            local tx, ty = TeamUtils.get_entity_xy(id)
            local target_radius = (ArenaBounds.get_entity_collider_radius and ArenaBounds.get_entity_collider_radius(id)) or default_radius
            if tx and sector:touches_circle(tx, ty, target_radius) then
                CombatSystem.process_hit(entity_id, id, skill_data.damage, skill_data.damage_type, true)
                hit_count = hit_count + 1
            end
        end

        -- Consome a Fúria imediatamente (mesmo sem acertar nenhum alvo),
        -- encerrando os buffs de velocidade e dano.
        CombatSystem.set_fury_state(entity_id, false, 0)

        Loci.Log.info(string.format("[Fury Reward] Executado por %s (acertou %d alvos)", tostring(entity_id), hit_count))
        return true
    end
}
