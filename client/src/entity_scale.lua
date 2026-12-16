-- Escala visual e raios físicos por entidade no cliente.
-- Separa normalização de arte (`asset_scale` em anim_map.lua) da escala de
-- gameplay autoritativa (`size_scale`, `collider_radius`, `body_radius`).

local EntityScale = {}

EntityScale.DEFAULT_SIZE_SCALE = 1.0
EntityScale.DEFAULT_ASSET_SCALE = 1.0
EntityScale.DEFAULT_COLLIDER_RADIUS = 2.0
EntityScale.DEFAULT_BODY_RADIUS = 3.25
EntityScale.SHADOW_ASPECT_Y = 4.5 / 13

local function read_prop(ent, key)
    if not ent then return nil end
    if type(ent.get) == "function" then
        local v = ent:get(key)
        if v ~= nil then return v end
    end
    if ent[key] ~= nil then
        return ent[key]
    end
    return ent.properties and ent.properties[key] or nil
end

local function read_positive_number(val, fallback)
    local n = tonumber(val)
    if n and n > 0 then
        return n
    end
    return fallback
end

--- Escala visual de gameplay da entidade (default 1.0).
function EntityScale.get_size_scale(ent)
    return read_positive_number(read_prop(ent, "size_scale"), EntityScale.DEFAULT_SIZE_SCALE)
end

--- Raio físico do colisor circular da entidade em unidades do mundo (default 2.0).
-- Prioridade: `ent:get_radius()` (SDK) -> `ent.radius` -> propriedade `collider_radius` -> 2.0.
function EntityScale.get_collider_radius(ent)
    if ent then
        if type(ent.get_radius) == "function" then
            local ok, r = pcall(ent.get_radius, ent)
            local nr = ok and tonumber(r) or nil
            if nr and nr > 0 then
                return nr
            end
        end
        local direct = tonumber(ent.radius)
        if direct and direct > 0 then
            return direct
        end
    end
    return read_positive_number(read_prop(ent, "collider_radius"), EntityScale.DEFAULT_COLLIDER_RADIUS)
end

--- Raio de bodyblock jogador × jogador da entidade em unidades do mundo (default 3.25).
function EntityScale.get_body_radius(ent)
    return read_positive_number(read_prop(ent, "body_radius"), EntityScale.DEFAULT_BODY_RADIUS)
end

--- Distância mínima centro-a-centro de bodyblock entre duas entidades (`radius_a + radius_b`).
function EntityScale.get_bodyblock_dist(ent_a, ent_b)
    return EntityScale.get_body_radius(ent_a) + EntityScale.get_body_radius(ent_b)
end

--- Calcula métricas de renderização (escala do sprite, sombra, barra de HP e pivô do tronco).
function EntityScale.compute_render_metrics(opts)
    opts = opts or {}
    local sprite_scale = read_positive_number(opts.sprite_scale, 2.0)
    local visual_scale = read_positive_number(opts.visual_scale, 8.0)
    local sprite_h = read_positive_number(opts.sprite_h, 32.0)
    local has_sprite = opts.has_sprite ~= false

    local asset_scale = has_sprite
        and read_positive_number(opts.asset_scale, EntityScale.DEFAULT_ASSET_SCALE)
        or EntityScale.DEFAULT_ASSET_SCALE
    local size_scale = read_positive_number(opts.size_scale, EntityScale.DEFAULT_SIZE_SCALE)
    local body_radius = read_positive_number(opts.body_radius, EntityScale.DEFAULT_BODY_RADIUS)

    local sprite_draw_scale = sprite_scale * asset_scale * size_scale
    local gameplay_scale = sprite_scale * size_scale
    local shadow_radius_x = body_radius * visual_scale
    local shadow_radius_y = shadow_radius_x * EntityScale.SHADOW_ASPECT_Y
    local hp_bar_top_offset = sprite_h * sprite_draw_scale
    local trunk_offset_y = (sprite_h * 0.5) * sprite_draw_scale

    return {
        asset_scale = asset_scale,
        size_scale = size_scale,
        body_radius = body_radius,
        sprite_draw_scale = sprite_draw_scale,
        gameplay_scale = gameplay_scale,
        shadow_radius_x = shadow_radius_x,
        shadow_radius_y = shadow_radius_y,
        hp_bar_top_offset = hp_bar_top_offset,
        trunk_offset_y = trunk_offset_y,
    }
end

return EntityScale
