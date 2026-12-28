-- ============================================================================
-- Loci Arena - Asset Catalog (client/src/asset_catalog.lua)
-- Carregamento lazy com filtro pixel-art ("nearest"), cache em memória,
-- desenho centralizado e suporte a 9-slice zero-GC para molduras HUD/UI.
-- ============================================================================

local AssetCatalog = {}

local image_cache = {}
local quad_cache = setmetatable({}, { __mode = "k" })

AssetCatalog.NINE_SLICE_BORDERS = {
    hud_hp_bar_frame   = 8,
    hud_mana_bar_frame = 7,
    hud_panel_frame    = 10,
    btn_primary_frame  = 8,
}

AssetCatalog.CURATED_V2_VARIANTS = {
    -- VFX Projectiles (7)
    blade_throw_proj        = "v3",
    quick_shot_arrow        = "v2",
    piercing_arrow_proj     = "v3",
    magic_missile_proj      = "v1",
    fireball_proj           = "v1",
    smite_bolt              = "v0",
    kinetic_pulse_orb       = "v3",
    -- VFX Impacts (8)
    slash_arc               = "v2",
    fury_reward_burst       = "v3",
    blade_throw_stun_ring   = "v2.1-v2",
    heavy_strike_cleave     = "v1",
    shield_bash_wave        = "v3",
    earthquake_slam_crack   = "v2.1-v1",
    fireball_explosion      = "v2.1-v1",
    meteor_strike_impact    = "v2.1-v2",
    -- VFX Zones (7)
    whirlwind_dash_ring     = "v2.1-v2",
    arrow_rain_zone         = "v2.1-v1",
    arrow_rain_streak       = "v2",
    frost_nova_ring         = "v2.1-v0",
    meteor_strike_telegraph = "v2.1-v2",
    sacred_ground_rune      = "v2.1-v0",
    gravity_surge_vortex    = "v2.1-v0",
    -- VFX Auras (6)
    shield_aura             = "v2.1-v1",
    tactical_roll_dust      = "v0",
    healing_light_burst     = "v2.1-v3",
    divine_resurgence_halo  = "v2.1-v0",
    aegis_barrier_dome      = "v2.1-v0",
    bastion_overload_dome   = "v2.1-v0",
    -- UI Skill Icons (24)
    icon_slash              = "v0",
    icon_fury_reward        = "v1",
    icon_whirlwind_dash     = "v1",
    icon_blade_throw        = "v1",
    icon_heavy_strike       = "v3",
    icon_shield_bash        = "v3",
    icon_shield             = "v1",
    icon_earthquake_slam    = "v2",
    icon_quick_shot         = "v0",
    icon_piercing_arrow     = "v1",
    icon_tactical_roll      = "v3",
    icon_arrow_rain         = "v1",
    icon_magic_missile      = "v0",
    icon_fireball           = "v1",
    icon_frost_nova         = "v0",
    icon_meteor_strike      = "v1",
    icon_smite              = "v0",
    icon_healing_light      = "v2",
    icon_sacred_ground      = "v2",
    icon_divine_resurgence  = "v1",
    icon_kinetic_pulse      = "v2",
    icon_aegis_barrier      = "v1",
    icon_gravity_surge      = "v0",
    icon_bastion_overload   = "v0",
    -- UI Status Badges (9)
    badge_stun              = "v1",
    badge_paralyzed         = "v0",
    badge_slow              = "v3",
    badge_fragile           = "v3",
    badge_disarm            = "v2",
    badge_shield_buff       = "v3",
    badge_speed_boost       = "v2",
    badge_fury_passive      = "v2",
    badge_dead_skull        = "v0",
    -- UI HUD & 9-Slice Frames (12)
    skill_btn_normal        = "v2",
    skill_btn_ultimate      = "v0",
    skill_btn_locked        = "v3",
    joystick_base_ring      = "v0",
    joystick_knob           = "v2",
    connect_logo_emblem     = "v2",
    banner_victory          = "v2",
    banner_defeat           = "v2",
    hud_hp_bar_frame        = "v0",
    hud_mana_bar_frame      = "v0",
    hud_panel_frame         = "v0",
    btn_primary_frame       = "v0",
}

AssetCatalog.ALL_ASSET_PATHS = {
    -- VFX Projectiles (7)
    "assets/vfx/projectiles/blade_throw_proj.png",
    "assets/vfx/projectiles/quick_shot_arrow.png",
    "assets/vfx/projectiles/piercing_arrow_proj.png",
    "assets/vfx/projectiles/magic_missile_proj.png",
    "assets/vfx/projectiles/fireball_proj.png",
    "assets/vfx/projectiles/smite_bolt.png",
    "assets/vfx/projectiles/kinetic_pulse_orb.png",
    -- VFX Impacts (8)
    "assets/vfx/impacts/slash_arc.png",
    "assets/vfx/impacts/fury_reward_burst.png",
    "assets/vfx/impacts/blade_throw_stun_ring.png",
    "assets/vfx/impacts/heavy_strike_cleave.png",
    "assets/vfx/impacts/shield_bash_wave.png",
    "assets/vfx/impacts/earthquake_slam_crack.png",
    "assets/vfx/impacts/fireball_explosion.png",
    "assets/vfx/impacts/meteor_strike_impact.png",
    -- VFX Zones (7)
    "assets/vfx/zones/whirlwind_dash_ring.png",
    "assets/vfx/zones/arrow_rain_zone.png",
    "assets/vfx/zones/arrow_rain_streak.png",
    "assets/vfx/zones/frost_nova_ring.png",
    "assets/vfx/zones/meteor_strike_telegraph.png",
    "assets/vfx/zones/sacred_ground_rune.png",
    "assets/vfx/zones/gravity_surge_vortex.png",
    -- VFX Auras (6)
    "assets/vfx/auras/shield_aura.png",
    "assets/vfx/auras/tactical_roll_dust.png",
    "assets/vfx/auras/healing_light_burst.png",
    "assets/vfx/auras/divine_resurgence_halo.png",
    "assets/vfx/auras/aegis_barrier_dome.png",
    "assets/vfx/auras/bastion_overload_dome.png",
    -- UI Skill Icons (24)
    "assets/ui/skill_icons/slash.png",
    "assets/ui/skill_icons/fury_reward.png",
    "assets/ui/skill_icons/whirlwind_dash.png",
    "assets/ui/skill_icons/blade_throw.png",
    "assets/ui/skill_icons/heavy_strike.png",
    "assets/ui/skill_icons/shield_bash.png",
    "assets/ui/skill_icons/shield.png",
    "assets/ui/skill_icons/earthquake_slam.png",
    "assets/ui/skill_icons/quick_shot.png",
    "assets/ui/skill_icons/piercing_arrow.png",
    "assets/ui/skill_icons/tactical_roll.png",
    "assets/ui/skill_icons/arrow_rain.png",
    "assets/ui/skill_icons/magic_missile.png",
    "assets/ui/skill_icons/fireball.png",
    "assets/ui/skill_icons/frost_nova.png",
    "assets/ui/skill_icons/meteor_strike.png",
    "assets/ui/skill_icons/smite.png",
    "assets/ui/skill_icons/healing_light.png",
    "assets/ui/skill_icons/sacred_ground.png",
    "assets/ui/skill_icons/divine_resurgence.png",
    "assets/ui/skill_icons/kinetic_pulse.png",
    "assets/ui/skill_icons/aegis_barrier.png",
    "assets/ui/skill_icons/gravity_surge.png",
    "assets/ui/skill_icons/bastion_overload.png",
    -- UI Status Badges (9)
    "assets/ui/status_badges/stun.png",
    "assets/ui/status_badges/paralyzed.png",
    "assets/ui/status_badges/slow.png",
    "assets/ui/status_badges/fragile.png",
    "assets/ui/status_badges/disarm.png",
    "assets/ui/status_badges/shield_buff.png",
    "assets/ui/status_badges/speed_boost.png",
    "assets/ui/status_badges/fury_passive.png",
    "assets/ui/status_badges/dead_skull.png",
    -- UI HUD & 9-Slice Frames (12)
    "assets/ui/hud/skill_btn_normal.png",
    "assets/ui/hud/skill_btn_ultimate.png",
    "assets/ui/hud/skill_btn_locked.png",
    "assets/ui/hud/joystick_base_ring.png",
    "assets/ui/hud/joystick_knob.png",
    "assets/ui/hud/connect_logo_emblem.png",
    "assets/ui/hud/banner_victory.png",
    "assets/ui/hud/banner_defeat.png",
    "assets/ui/hud/hud_hp_bar_frame.png",
    "assets/ui/hud/hud_mana_bar_frame.png",
    "assets/ui/hud/hud_panel_frame.png",
    "assets/ui/hud/btn_primary_frame.png",
}

--- Retorna true quando o runtime gráfico LÖVE2D está disponível para carregar e desenhar imagens.
function AssetCatalog.is_available()
    return love ~= nil
        and love.graphics ~= nil
        and type(love.graphics.newImage) == "function"
        and type(love.graphics.draw) == "function"
end

--- Limpa os caches internos (útil em testes unitários).
function AssetCatalog.reset()
    image_cache = {}
    quad_cache = setmetatable({}, { __mode = "k" })
end

--- Carrega uma imagem sob demanda com filtro pixel-art ("nearest", "nearest").
function AssetCatalog.get(path)
    if not AssetCatalog.is_available() or type(path) ~= "string" or path == "" then
        return nil
    end

    local cached = image_cache[path]
    if cached ~= nil then
        return cached or nil
    end

    if love.filesystem and type(love.filesystem.getInfo) == "function" then
        local ok_info, info = pcall(love.filesystem.getInfo, path)
        if ok_info and not info then
            image_cache[path] = false
            return nil
        end
    end

    local ok, img = pcall(love.graphics.newImage, path)
    if not ok or not img then
        image_cache[path] = false
        return nil
    end

    if type(img.setFilter) == "function" then
        img:setFilter("nearest", "nearest")
    end

    image_cache[path] = img
    return img
end

--- Carrega um sprite de VFX por subcategoria ("projectiles", "impacts", "zones", "auras").
function AssetCatalog.vfx(subcat, id)
    if type(subcat) ~= "string" or type(id) ~= "string" or id == "" then
        return nil
    end
    return AssetCatalog.get("assets/vfx/" .. subcat .. "/" .. id .. ".png")
end

--- Carrega o ícone de habilidade (64x64) pelo nome da skill.
function AssetCatalog.skill_icon(skill_name)
    if type(skill_name) ~= "string" or skill_name == "" then
        return nil
    end
    return AssetCatalog.get("assets/ui/skill_icons/" .. string.lower(skill_name) .. ".png")
end

--- Carrega o badge de status (32x32) pelo identificador ("stun", "slow", etc.).
function AssetCatalog.status_badge(name)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    return AssetCatalog.get("assets/ui/status_badges/" .. string.lower(name) .. ".png")
end

--- Carrega um elemento de HUD/UI de assets/ui/hud/<name>.png.
function AssetCatalog.hud(name)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    return AssetCatalog.get("assets/ui/hud/" .. name .. ".png")
end

local function get_image_dimensions(img)
    if type(img.getDimensions) == "function" then
        return img:getDimensions()
    end
    if type(img.getWidth) == "function" and type(img.getHeight) == "function" then
        return img:getWidth(), img:getHeight()
    end
    return 0, 0
end

--- Desenha uma imagem centralizada em (x, y) escalada para target_w x target_h.
function AssetCatalog.draw_centered(img, x, y, target_w, target_h, angle, r, g, b, a)
    if not img or not (love and love.graphics and love.graphics.draw) then
        return false
    end
    local iw, ih = get_image_dimensions(img)
    if not iw or not ih or iw <= 0 or ih <= 0 then
        return false
    end
    target_h = target_h or (target_w * (ih / iw))
    local sx = target_w / iw
    local sy = target_h / ih
    if love.graphics.setColor then
        love.graphics.setColor(r or 1, g or 1, b or 1, a or 1)
    end
    love.graphics.draw(img, x, y, angle or 0, sx, sy, iw / 2, ih / 2)
    return true
end

local function get_or_build_9slice_quads(img, iw, ih, sb)
    local by_img = quad_cache[img]
    if not by_img then
        by_img = {}
        quad_cache[img] = by_img
    end
    if by_img[sb] then
        return by_img[sb]
    end

    local mid_w = math.max(1, iw - 2 * sb)
    local mid_h = math.max(1, ih - 2 * sb)
    local newQuad = love.graphics.newQuad
    local quads = {
        tl = newQuad(0,       0,       sb,    sb,    iw, ih),
        t  = newQuad(sb,      0,       mid_w, sb,    iw, ih),
        tr = newQuad(iw - sb, 0,       sb,    sb,    iw, ih),
        l  = newQuad(0,       sb,      sb,    mid_h, iw, ih),
        c  = newQuad(sb,      sb,      mid_w, mid_h, iw, ih),
        r  = newQuad(iw - sb, sb,      sb,    mid_h, iw, ih),
        bl = newQuad(0,       ih - sb, sb,    sb,    iw, ih),
        b  = newQuad(sb,      ih - sb, mid_w, sb,    iw, ih),
        br = newQuad(iw - sb, ih - sb, sb,    sb,    iw, ih),
    }
    by_img[sb] = quads
    return quads
end

--- Desenha uma moldura 9-slice em (x, y, w, h) preservando as bordas sem distorção.
function AssetCatalog.draw_9slice(img, x, y, w, h, src_border, dst_border, r, g, b, a)
    if not img or not (love and love.graphics and love.graphics.draw and love.graphics.newQuad) then
        return false
    end
    if not w or not h or w <= 0 or h <= 0 then
        return false
    end
    local iw, ih = get_image_dimensions(img)
    if not iw or not ih or iw <= 0 or ih <= 0 then
        return false
    end

    local sb = math.max(1, math.min(src_border or 8, math.floor(iw / 2), math.floor(ih / 2)))
    local db = math.max(1, math.min(dst_border or sb, w / 2, h / 2))

    local quads = get_or_build_9slice_quads(img, iw, ih, sb)
    local mid_src_w = iw - 2 * sb
    local mid_src_h = ih - 2 * sb
    local mid_dst_w = math.max(0, w - 2 * db)
    local mid_dst_h = math.max(0, h - 2 * db)
    local corner_sx = db / sb
    local corner_sy = db / sb

    if love.graphics.setColor then
        love.graphics.setColor(r or 1, g or 1, b or 1, a or 1)
    end

    local draw = love.graphics.draw
    -- Cantos
    draw(img, quads.tl, x,          y,          0, corner_sx, corner_sy)
    draw(img, quads.tr, x + w - db, y,          0, corner_sx, corner_sy)
    draw(img, quads.bl, x,          y + h - db, 0, corner_sx, corner_sy)
    draw(img, quads.br, x + w - db, y + h - db, 0, corner_sx, corner_sy)

    -- Bordas horizontais
    if mid_dst_w > 0 and mid_src_w > 0 then
        local edge_sx = mid_dst_w / mid_src_w
        draw(img, quads.t, x + db, y,          0, edge_sx, corner_sy)
        draw(img, quads.b, x + db, y + h - db, 0, edge_sx, corner_sy)
    end

    -- Bordas verticais
    if mid_dst_h > 0 and mid_src_h > 0 then
        local edge_sy = mid_dst_h / mid_src_h
        draw(img, quads.l, x,          y + db, 0, corner_sx, edge_sy)
        draw(img, quads.r, x + w - db, y + db, 0, corner_sx, edge_sy)
    end

    -- Centro
    if mid_dst_w > 0 and mid_dst_h > 0 and mid_src_w > 0 and mid_src_h > 0 then
        draw(img, quads.c, x + db, y + db, 0, mid_dst_w / mid_src_w, mid_dst_h / mid_src_h)
    end

    return true
end

return AssetCatalog
