-- Arrow Rain Skill Data (Habilidade 4 / Slot 4 Ultimate do Archer - DPS Físico)
-- Marca um círculo à distância; após 10 ticks de aviso, dispara uma saraivada
-- contínua durante 60 ticks (5 pulsos de 130 = 650 de dano físico total) com lentidão.
local CombatSystem = require("core.combat_system")
local ArenaBounds = require("core.arena_bounds")
local CharacterFactory = require("systems.character_factory")
local DelayedCasts = require("systems.delayed_casts")
local ZoneSystem = require("systems.zone_system")
local TeamUtils = require("core.team_utils")

return {
    id = "arrow_rain",
    name = "Chuva de Flechas",
    description = "Após breve aviso, invoca saraivada de flechas em área causando dano físico contínuo e lentidão.",
    mana_cost = 45,
    cooldown = 420,             -- 14.0s a 30Hz
    cast_lock_ticks = 18,       -- 0.6s a 30Hz
    range = 48.0,               -- distância até o centro da área
    aoe_radius = 16.0,          -- raio da saraivada
    damage = 1100,              -- dano total (5 pulsos de 220)
    pulse_damage = 220,         -- dano físico por pulso
    damage_type = CombatSystem.DamageType.PHYSICAL,
    warning_delay_ticks = 10,   -- 0.33s de aviso antes do 1º pulso
    duration_ticks = 60,        -- 2.0s de duração ativa da área
    tick_interval = 12,         -- 5 pulsos ao longo de 60 ticks (ticks +10, +22, +34, +46, +58)
    slow_multiplier = 0.65,     -- 35% de lentidão
    slow_duration_ticks = 30,   -- 1.0s de lentidão (renovada a cada pulso)

    on_execute = function(entity_id, aim_x, aim_y, skill_data)
        local effective_range
        aim_x, aim_y, effective_range = TeamUtils.resolve_aim_and_range(aim_x, aim_y, skill_data.range)

        local caster_x, caster_y = TeamUtils.get_entity_xy(entity_id)
        if not caster_x then return false, "Caster position unavailable" end

        local zx, zy = ArenaBounds.clamp_xy(
            caster_x + aim_x * effective_range,
            caster_y + aim_y * effective_range)

        local caster_team = Loci.get_entity_property(entity_id, "team") or "1"
        local current_tick = CharacterFactory.get_current_tick()
        local start_tick = current_tick + (skill_data.warning_delay_ticks or 10)

        local function apply_rain_pulse(ids, tick)
            for _, target_id in ipairs(ids) do
                local hit_result = CombatSystem.process_hit(
                    entity_id, target_id, skill_data.pulse_damage, skill_data.damage_type)
                if hit_result and not hit_result.lethal and not TeamUtils.is_entity_dead(target_id) then
                    CombatSystem.apply_slow(
                        target_id, skill_data.slow_multiplier, skill_data.slow_duration_ticks, tick)
                end
            end
        end

        DelayedCasts.schedule(start_tick, function()
            -- Dispara o 1º pulso imediatamente ao encerrar o aviso de 10 ticks
            -- e agenda os 4 pulsos restantes via ZoneSystem (total = 5 pulsos x 130 = 650).
            local initial_enemies = TeamUtils.get_enemies(entity_id, zx, zy, skill_data.aoe_radius)
            apply_rain_pulse(initial_enemies, start_tick)

            ZoneSystem.spawn_zone({
                x = zx,
                y = zy,
                radius = skill_data.aoe_radius,
                team = caster_team,
                affects = "enemies",
                duration_ticks = skill_data.duration_ticks,
                tick_interval = skill_data.tick_interval,
                on_tick = function(zone, ids, tick)
                    apply_rain_pulse(ids, tick)
                end,
            })

            if Loci and Loci.Log then
                Loci.Log.info(string.format(
                    "[Arrow Rain] Saraivada iniciada por %s em (%.1f, %.1f) r=%.1f",
                    tostring(entity_id), zx, zy, skill_data.aoe_radius))
            end
        end)

        return true
    end
}
