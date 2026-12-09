-- Fury Reward Skill Data
local CombatSystem = require("core.combat_system")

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
    cone_half_angle_deg = 60, -- semi-ângulo do arco frontal (cone de 120° centrado na mira)
    damage = 750,
    damage_type = CombatSystem.DamageType.PHYSICAL,
    aoe_radius = 9.0,  -- unidades do mundo (raio do estouro visual/fallback; a hitbox real é o setor cônico)

    on_execute = function(entity_id, aim_x, aim_y, skill_data)
        local caster_team = Loci.get_entity_property(entity_id, "team") or "1"

        -- Check if Fury is active
        local is_fury = Loci.get_entity_property(entity_id, "fury_active") == "true"
        if not is_fury then
            -- Verifica se existem aliados no time do jogador.
            -- Se não houver aliados na partida (ex: duelo 1v1 ou modo treino), desbloqueia a habilidade.
            local has_allies = false
            local all_entities = Loci.get_entities_in_radius({ x = 0, y = 0 }, 10000)
            if all_entities then
                for _, other_id in ipairs(all_entities) do
                    if other_id ~= entity_id then
                        local other_team = Loci.get_entity_property(other_id, "team")
                        if other_team == caster_team then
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

        -- Hitbox: setor cônico frontal (arco de corte) centrado na mira.
        -- Candidatos são todos os corpos dentro do alcance; o filtro angular usa o
        -- semi-ângulo do cone acrescido da folga do raio do corpo do alvo
        -- (aresta do sprite conta como acerto — ver docs/scale-and-hitbox-convention.md).
        local body_radius = 2.0 -- PLAYER_COLLIDER_RADIUS
        local half_angle = math.rad(tonumber(skill_data.cone_half_angle_deg) or 60)
        local reach = skill_data.range + body_radius

        local nearby = Loci.get_entities_in_radius({ x = caster_x, y = caster_y }, reach)
        local hit_ids = {}
        local hit_set = {}

        if nearby then
            for _, target_id in ipairs(nearby) do
                if target_id ~= entity_id and not hit_set[target_id] then
                    local tpos = Loci.get_entity_position(target_id)
                    if tpos then
                        local tx, ty = get_coords(tpos)
                        local dx, dy = tx - caster_x, ty - caster_y
                        local dist = math.sqrt(dx * dx + dy * dy)

                        local inside = false
                        if dist <= body_radius then
                            inside = true -- corpo encostado: contato corpo a corpo sempre acerta
                        elseif dist <= reach then
                            local cos_a = (dx * aim_x + dy * aim_y) / dist
                            local body_slack = math.asin(math.min(1.0, body_radius / dist))
                            inside = cos_a >= math.cos(math.min(math.pi, half_angle + body_slack))
                        end

                        if inside then
                            hit_set[target_id] = true
                            table.insert(hit_ids, target_id)
                        end
                    end
                end
            end
        end

        local hit_count = 0
        for _, target_id in ipairs(hit_ids) do
            local target_team = Loci.get_entity_property(target_id, "team") or "2"
            if target_team ~= caster_team then
                -- Força o critico pelo golpe devastador impulsionado por fúria
                CombatSystem.process_hit(entity_id, target_id, skill_data.damage, skill_data.damage_type, true)
                hit_count = hit_count + 1
            end
        end

        -- Desativa a fúria após o uso
        Loci.Commands.set_property(entity_id, "fury_active", "false")

        Loci.Log.info(string.format("[Fury Reward] Executado por %s (acertou %d alvos)", tostring(entity_id), hit_count))
        return true
    end
}
