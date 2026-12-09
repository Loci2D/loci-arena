-- Fury Reward Skill Data
local CombatSystem = require("core.combat_system")
local TeamUtils = require("core.team_utils")

local function get_coords(pos)
    if not pos then return 0, 0 end
    if type(pos.x_float) == "function" then
        return pos:x_float(), pos:y_float()
    elseif pos.x and pos.y then
        return pos.x, pos.y
    end
    return 0, 0
end

return {
    id = "fury_reward",
    name = "Recompensa da Fúria",
    description = "Golpe físico devastador de médio alcance, ativado após um aliado morrer.",
    mana_cost = 0,
    cooldown = 150, -- 5.0s a 30Hz (em 1v1/sem aliados; em times é ativado pela passiva de morte de aliado)
    cast_lock_ticks = 24, -- 0.8s a 30Hz: enraíza durante o golpe (duração da animação Habilidade_2)
    range = 24.0,      -- unidades do mundo (~3 alturas de personagem)
    damage = 750,
    damage_type = CombatSystem.DamageType.PHYSICAL,
    aoe_radius = 9.0,  -- unidades do mundo
    -- Frações do `range` em que o hit test é feito (o golpe real NÃO alcança
    -- `range + aoe_radius`: os pontos de amostragem ficam em 0.2 e 0.5 do alcance).
    -- Espelhado no cliente em SkillRanges.STRIKE_OFFSETS para o indicador de mira.
    strike_offsets = { 0.2, 0.5 },

    on_execute = function(entity_id, aim_x, aim_y, skill_data)
        local caster_team = Loci.get_entity_property(entity_id, "team")

        -- Check if Fury is active
        local is_fury = Loci.get_entity_property(entity_id, "fury_active") == "true"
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

        -- Normaliza vetor de mira
        local len = math.sqrt(aim_x * aim_x + aim_y * aim_y)
        if len > 0 then
            aim_x = aim_x / len
            aim_y = aim_y / len
        else
            aim_x, aim_y = 1, 0
        end

        local pos = Loci.get_entity_position(entity_id)
        local caster_x, caster_y = get_coords(pos)

        local hit_ids = {}
        local hit_set = {}

        -- Testar na área corpo-a-corpo e no ponto focal de impacto da onda de choque
        local strike_offsets = skill_data.strike_offsets or { 0.2, 0.5 }
        local test_points = {}
        for _, frac in ipairs(strike_offsets) do
            table.insert(test_points, {
                x = caster_x + aim_x * (skill_data.range * frac),
                y = caster_y + aim_y * (skill_data.range * frac)
            })
        end

        for _, pt in ipairs(test_points) do
            local enemies = TeamUtils.get_enemies(entity_id, pt.x, pt.y, skill_data.aoe_radius)
            for _, target_id in ipairs(enemies) do
                if not hit_set[target_id] then
                    hit_set[target_id] = true
                    table.insert(hit_ids, target_id)
                end
            end
        end

        local hit_count = 0
        for _, target_id in ipairs(hit_ids) do
            -- Força o critico pelo golpe devastador impulsionado por fúria
            CombatSystem.process_hit(entity_id, target_id, skill_data.damage, skill_data.damage_type, true)
            hit_count = hit_count + 1
        end

        -- Consome a Fúria imediatamente (mesmo sem acertar nenhum alvo),
        -- encerrando os buffs de velocidade e dano.
        Loci.Commands.set_property(entity_id, "fury_active", "false")
        Loci.Commands.set_property(entity_id, "fury_until", "0")

        Loci.Log.info(string.format("[Fury Reward] Executado por %s (acertou %d alvos)", tostring(entity_id), hit_count))
        return true
    end
}
