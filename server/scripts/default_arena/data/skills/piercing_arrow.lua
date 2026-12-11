-- Piercing Arrow Skill Data (Habilidade 2 / Slot 2 do Archer - DPS Físico)
-- Flecha de alta perfuração que atravessa múltiplos inimigos em linha e aplica
-- `fragile = 1` (+30% de dano sofrido) por 60 ticks (2.0s).
local CombatSystem = require("core.combat_system")
local CharacterFactory = require("systems.character_factory")
local ProjectileSystem = require("systems.projectile_system")
local TeamUtils = require("core.team_utils")

return {
    id = "piercing_arrow",
    name = "Flecha Perfurante",
    description = "Flecha perfurante que atravessa múltiplos inimigos em linha e aplica Fragilidade (+30% dano sofrido por 2.0s).",
    mana_cost = 25,
    cooldown = 180,             -- 6.0s a 30Hz
    cast_lock_ticks = 12,       -- 0.4s a 30Hz
    range = 64.0,               -- unidades do mundo
    projectile_speed = 6.5,     -- unidades/tick
    projectile_radius = 1.6,    -- raio de colisão da flecha
    damage = 720,
    damage_type = CombatSystem.DamageType.PHYSICAL,
    aoe_radius = 0,             -- linha perfurante direta, sem explosão em área
    fragile_duration_ticks = 60, -- 2.0s a 30Hz

    on_execute = function(entity_id, aim_x, aim_y, skill_data)
        aim_x, aim_y = TeamUtils.normalize_aim(aim_x, aim_y)

        local caster_x, caster_y = TeamUtils.get_entity_xy(entity_id)
        if not caster_x then return false, "Caster position unavailable" end

        local caster_team = Loci.get_entity_property(entity_id, "team") or "1"
        local fragile_ticks = skill_data.fragile_duration_ticks or 60

        ProjectileSystem.spawn({
            caster_id = entity_id,
            skill_id = skill_data.id,
            blueprint = "piercing_arrow",
            x = caster_x,
            y = caster_y,
            dir_x = aim_x,
            dir_y = aim_y,
            speed = skill_data.projectile_speed or 6.5,
            range = skill_data.range,
            radius = skill_data.projectile_radius or 1.6,
            aoe_radius = 0,
            damage = skill_data.damage,
            damage_type = skill_data.damage_type,
            team = caster_team,
            detonate_on_max_range = false,
            piercing = true,
            on_impact = function(proj, impact_x, impact_y, target_id)
                if not target_id then return end
                local hit_result = CombatSystem.process_hit(proj.caster_id, target_id, proj.damage, proj.damage_type)
                if hit_result and hit_result.success and not hit_result.lethal and not TeamUtils.is_entity_dead(target_id)
                    and not CombatSystem.is_invulnerable(target_id, CharacterFactory.get_current_tick()) then
                    local cur_tick = CharacterFactory.get_current_tick()
                    Loci.Commands.set_property(target_id, "fragile", "1")
                    Loci.Commands.set_property(target_id, "fragile_until", tostring(cur_tick + fragile_ticks))
                end
            end,
        })

        if Loci and Loci.Log then
            Loci.Log.info(string.format("[Piercing Arrow] Disparada por %s", tostring(entity_id)))
        end
        return true
    end
}
