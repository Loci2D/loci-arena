-- Whirlwind Dash Skill Data (Habilidade 3 da Arya)
-- Investida rápida na direção da mira, girando a espada em 360º e causando dano físico em área.
local CombatSystem = require("core.combat_system")
local ArenaBounds = require("core.arena_bounds")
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
    id = "whirlwind_dash",
    name = "Investida Giratória",
    description = "Avança na direção da mira, desferindo um giro de 360º com dano físico em área.",
    mana_cost = 25,
    cooldown = 180, -- 6 segundos a 30Hz
    range = 40.0,                   -- unidades do mundo (~0,5 s de caminhada)
    dash_duration_ticks = 6,        -- 0.2s a 30Hz (velocidade ~2x a de andar, em vez de 3x com 4 ticks)
    dash_speed = 40.0 / 6,          -- ~6.67 unidades/tick (desloca 40.0 unidades em 6 ticks)
    damage = 700,
    damage_type = CombatSystem.DamageType.PHYSICAL,
    aoe_radius = 10.0,              -- unidades do mundo

    on_execute = function(entity_id, aim_x, aim_y, skill_data)
        -- Normaliza direção da mira
        local len = math.sqrt(aim_x * aim_x + aim_y * aim_y)
        if len > 0 then
            aim_x = aim_x / len
            aim_y = aim_y / len
        else
            aim_x, aim_y = 1, 0
        end

        local pos = Loci.get_entity_position(entity_id)
        local caster_x, caster_y = get_coords(pos)
        caster_x, caster_y = ArenaBounds.clamp_xy(caster_x, caster_y)

        -- Impulso de deslocamento (Dash físico sincronizado com o alcance da habilidade)
        local CharacterFactory = require("systems.character_factory")
        local current_tick = CharacterFactory.get_current_tick()
        local dash_duration_ticks = skill_data.dash_duration_ticks or 6
        Loci.Commands.set_property(entity_id, "dashing_until", tostring(current_tick + dash_duration_ticks))
        -- A investida é mobilidade: cancela o cast lock de uma conjuração anterior
        -- para não congelar o jogador pelos ticks restantes de casting_until após o dash.
        Loci.Commands.set_property(entity_id, "casting_until", "0")

        local dash_speed = skill_data.dash_speed or (skill_data.range / dash_duration_ticks) -- Desloca exatamente o alcance da habilidade durante a investida
        local proj_vx, proj_vy = ArenaBounds.project_velocity(caster_x, caster_y, aim_x * dash_speed, aim_y * dash_speed)
        Loci.Commands.set_velocity(entity_id, {
            x = proj_vx,
            y = proj_vy
        })

        local hit_ids = {}
        local hit_set = {}
        local function add_enemies_at(x, y)
            local enemies = TeamUtils.get_enemies(entity_id, x, y, skill_data.aoe_radius)
            for _, target_id in ipairs(enemies) do
                if not hit_set[target_id] then
                    hit_set[target_id] = true
                    table.insert(hit_ids, target_id)
                end
            end
        end

        -- Amostra ao longo de todo o percurso da investida dentro da arena, iniciando em d = 0 (corpo a corpo em 360º)
        -- até o alcance final da investida, garantindo coerência com o deslocamento real nas bordas.
        local step = math.max(1.0, skill_data.aoe_radius * 0.6)
        local d = 0
        while d < skill_data.range do
            local sample_x, sample_y = ArenaBounds.clamp_xy(caster_x + aim_x * d, caster_y + aim_y * d)
            add_enemies_at(sample_x, sample_y)
            d = d + step
        end

        -- Ponto final do percurso da investida (clampado aos limites da arena)
        local final_x, final_y = ArenaBounds.clamp_xy(caster_x + aim_x * skill_data.range, caster_y + aim_y * skill_data.range)
        add_enemies_at(final_x, final_y)

        local hit_count = 0
        for _, target_id in ipairs(hit_ids) do
            CombatSystem.process_hit(entity_id, target_id, skill_data.damage, skill_data.damage_type)
            hit_count = hit_count + 1
        end

        Loci.Log.info(string.format("[Whirlwind Dash] Executado por %s (acertou %d alvos)", tostring(entity_id), hit_count))
        return true
    end
}
