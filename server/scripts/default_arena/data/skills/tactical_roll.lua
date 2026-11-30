-- Tactical Roll Skill Data (Habilidade 3 / Slot 3 do Archer - DPS Físico)
-- Rolamento ágil na direção da mira/movimento (26.0u em 4 ticks) para kiting e reposicionamento.
local ArenaBounds = require("core.arena_bounds")
local CharacterFactory = require("systems.character_factory")
local TeamUtils = require("core.team_utils")

return {
    id = "tactical_roll",
    name = "Rolamento Tático",
    description = "Rolamento ágil para reposicionamento instantâneo e kiting.",
    mana_cost = 20,
    cooldown = 180,             -- 6.0s a 30Hz
    range = 26.0,               -- unidades do mundo
    aoe_radius = 0,             -- habilidade puramente de deslocamento
    dash_duration_ticks = 4,    -- 0.13s a 30Hz
    dash_speed = 26.0 / 4,      -- 6.5 unidades/tick

    on_execute = function(entity_id, aim_x, aim_y, skill_data)
        aim_x, aim_y = TeamUtils.normalize_aim(aim_x, aim_y)

        local caster_x, caster_y = TeamUtils.get_entity_xy(entity_id)
        if not caster_x then return false, "Caster position unavailable" end
        caster_x, caster_y = ArenaBounds.clamp_xy(caster_x, caster_y)

        local current_tick = CharacterFactory.get_current_tick()
        local dash_duration = skill_data.dash_duration_ticks or 4
        local dash_speed = skill_data.dash_speed or (skill_data.range / dash_duration)

        -- Cancela eventual cast lock anterior e ativa o rolamento físico autoritativo
        Loci.Commands.set_property(entity_id, "casting_until", "0")
        Loci.Commands.set_property(entity_id, "dashing_until", tostring(current_tick + dash_duration))

        local proj_vx, proj_vy = ArenaBounds.project_velocity(caster_x, caster_y, aim_x * dash_speed, aim_y * dash_speed)
        Loci.Commands.set_velocity(entity_id, {
            x = proj_vx,
            y = proj_vy
        })

        if Loci and Loci.Log then
            Loci.Log.info(string.format("[Tactical Roll] Executado por %s", tostring(entity_id)))
        end
        return true
    end
}
