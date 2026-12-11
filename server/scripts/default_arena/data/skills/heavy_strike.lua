-- Heavy Strike Skill Data (Habilidade Básica / Slot 1 do Warrior - Tank)
-- Golpe pesado de corpo-a-corpo com cadência mais lenta e dano de Tank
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
    id = "heavy_strike",
    name = "Golpe Pesado",
    description = "Golpe pesado corpo a corpo em área frontal",
    mana_cost = 0,
    cooldown = 18,       -- 0.6s a 30Hz
    cast_lock_ticks = 9, -- 0.3s a 30Hz
    range = 16.0,        -- unidades do mundo
    damage = 320,
    damage_type = CombatSystem.DamageType.PHYSICAL,
    aoe_radius = 7.0,    -- unidades do mundo
    strike_offsets = { 0.25, 0.5 },

    on_execute = function(entity_id, aim_x, aim_y, skill_data, opts)
        local len = math.sqrt(aim_x * aim_x + aim_y * aim_y)
        if len > 0 then
            aim_x = aim_x / len
            aim_y = aim_y / len
        else
            aim_x, aim_y = 1, 0
        end

        local pos = Loci.get_entity_position(entity_id)
        local caster_x, caster_y = get_coords(pos)

        local caster_team = Loci.get_entity_property(entity_id, "team") or "1"
        local hit_ids = {}
        local hit_set = {}
        local sample_points = {}
        local offsets = skill_data.strike_offsets or { 0.25, 0.5 }
        for _, offset in ipairs(offsets) do
            table.insert(sample_points, {
                x = caster_x + aim_x * (skill_data.range * offset),
                y = caster_y + aim_y * (skill_data.range * offset)
            })
        end

        if opts and opts.target_x and opts.target_y then
            table.insert(sample_points, { x = opts.target_x, y = opts.target_y })
        end

        for _, pt in ipairs(sample_points) do
            local nearby = Loci.get_entities_in_radius(pt, skill_data.aoe_radius)
            if nearby then
                for _, target_id in ipairs(nearby) do
                    if target_id ~= entity_id and not hit_set[target_id] then
                        hit_set[target_id] = true
                        table.insert(hit_ids, target_id)
                    end
                end
            end
        end

        local hit_count = 0
        for _, target_id in ipairs(hit_ids) do
            local target_team = Loci.get_entity_property(target_id, "team") or "2"
            if target_team ~= caster_team then
                CombatSystem.process_hit(entity_id, target_id, skill_data.damage, skill_data.damage_type)
                hit_count = hit_count + 1
            end
        end

        Loci.Log.info(string.format("[Heavy Strike] Executado por %s (acertou %d alvos)", tostring(entity_id), hit_count))
        return true
    end
}
