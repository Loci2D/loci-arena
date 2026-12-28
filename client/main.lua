-- Loci Arena - Love2D Client
-- Entrypoint for the game client connecting to the authoritative loci2d server.

package.path = package.path .. ";./loci2d/?.lua;./loci2d/lib/?.lua;./client/loci2d/?.lua;./client/loci2d/lib/?.lua;./src/?.lua;./client/src/?.lua;./?.lua;./lib/?.lua"
package.cpath = package.cpath .. ";./loci2d/lib/?.so;./loci2d/?.so;./client/loci2d/lib/?.so;./client/loci2d/?.so;./?.so;./lib/?.so;./loci2d/lib/?.dylib;./client/loci2d/lib/?.dylib;./?.dylib;./lib/?.dylib;./loci2d/lib/?.dll;./client/loci2d/lib/?.dll;./?.dll;./lib/?.dll"

local ok_rp, RuntimePaths = pcall(require, "src.runtime_paths")
if not ok_rp then
    ok_rp, RuntimePaths = pcall(require, "runtime_paths")
end
if ok_rp and RuntimePaths and RuntimePaths.apply_native_cpaths then
    RuntimePaths.apply_native_cpaths()
end

local ok, loci = pcall(require, "loci_client")
if not ok then
    ok, loci = pcall(require, "loci2d.loci_client")
    if not ok then
        error("Could not load loci_client SDK module. Details: " .. tostring(loci))
    end
end

local push = require("src.push")
local kda_ui = require("kda_ui")
local virtual_joystick = require("virtual_joystick")
local procedural_anim = require("src.procedural_anim")
local sprite_anim = require("src.sprite_anim")
local MovementSync = require("src.movement_sync")
local LocalPrediction = require("src.local_prediction")
local AudioSystem = require("src.audio_system")
local SkillRanges = require("src.skill_ranges")
local AutoAim = require("src.auto_aim")
local SessionStore = require("src.session_store")
local ConnectScreen = require("src.ui.connect_screen")
local VfxSystem = require("src.vfx_system")
local AssetCatalog = require("src.asset_catalog")
local PlayerName = require("src.player_name")
local ArenaMap = require("src.arena_map")
local BushStealth = require("src.bush_stealth")
local MapView = require("src.map.view")
local MapFx = require("src.map_fx")
local MapQuake = require("src.map_quake")
local ColliderDebug = require("src.collider_debug")
local EntityScale = require("src.entity_scale")
local BASE_GAME_WIDTH, BASE_GAME_HEIGHT = 1280, 720
local GAME_WIDTH, GAME_HEIGHT = BASE_GAME_WIDTH, BASE_GAME_HEIGHT
local safe_insets = { left = 0, top = 0, right = 0, bottom = 0 }

-- Configurar push no sistema de joystick para conversão de coordenadas
virtual_joystick.set_push(push)

-- Connection config
local SERVER_IP = os.getenv("LOCI_SERVER_IP") or "127.0.0.1"
local SERVER_PORT = tonumber(os.getenv("LOCI_SERVER_PORT")) or 8080
local ACCESS_TOKEN = os.getenv("LOCI_ACCESS_TOKEN")
local CONNECT_TIMEOUT_SEC = 10.0

-- UI & State variables
local client_state = "in_game" -- "connect_screen" | "connecting" | "in_game"
local is_mobile_os = false
local current_server_ip = SERVER_IP
local current_server_port = SERVER_PORT
local current_player_name = nil
local connect_started_at = 0
local last_saved_session_token = nil
local connection_status = "Connecting..."
local connected_status_label = ""
local is_connection_lost = false
local movement_sync = MovementSync.new()
local rejection_msg = ""
local rejection_timer = 0
local show_debug_overlay = false
-- LOCI_DEBUG_COLLIDERS=1 liga o overlay de colisores (F7) já na partida
local show_collider_overlay = os.getenv("LOCI_DEBUG_COLLIDERS") == "1"
local show_character_sheet = false
local show_touch_controls = true

-- HUD Fonts (criadas uma vez)
local font_hud_small = nil
local font_hud_normal = nil

-- Sprites e texturas de personagens (padrão 32x32px)
local SPRITE_BASE_SIZE = 32
-- 🔍 ZOOM DO PERSONAGEM: ajuste SPRITE_SCALE para controlar o tamanho visual na tela.
--   1 = 32px  (tamanho nativo do sprite, compacto)
--   2 = 64px  (atual — bom equilíbrio visual para arena)
--   4 = 128px (equivalente ao sprite 16x16 antigo multiplicado por 8)
local SPRITE_SCALE = 2
local placeholder_canvases = {}

local function create_character_placeholder(r, g, b, accent_r, accent_g, accent_b)
    local canvas = love.graphics.newCanvas(SPRITE_BASE_SIZE, SPRITE_BASE_SIZE)
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 0)

    -- Corpo estilizado de 32x32 com proporção e silhueta para arena:
    -- Borda externa escura para contraste contra o chão da arena
    love.graphics.setColor(0.08, 0.08, 0.1, 0.95)
    love.graphics.rectangle("fill", 5, 4, 22, 27, 4, 4)

    -- Preenchimento principal do corpo
    love.graphics.setColor(r, g, b, 1)
    love.graphics.rectangle("fill", 6, 5, 20, 25, 3, 3)

    -- Detalhe de iluminação no topo da cabeça
    love.graphics.setColor(math.min(1, r * 1.3), math.min(1, g * 1.3), math.min(1, b * 1.3), 0.7)
    love.graphics.rectangle("fill", 8, 6, 16, 4, 2, 2)

    -- Indicador de frente / Facing (olhos / visor voltado para a direita)
    -- Quando facing = 1, olha para a direita. Quando facing = -1, é espelhado no eixo X via escala negativa e pivô ox=16.
    love.graphics.setColor(0.05, 0.05, 0.05, 0.95)
    love.graphics.rectangle("fill", 15, 10, 9, 6, 1, 1)

    -- Visor / Brilho do olho
    love.graphics.setColor(accent_r, accent_g, accent_b, 1)
    love.graphics.rectangle("fill", 17, 11, 6, 4)
    love.graphics.setColor(1, 1, 1, 0.9)
    love.graphics.rectangle("fill", 20, 11, 2, 2)

    -- Detalhe da cintura / cinto
    love.graphics.setColor(0.12, 0.12, 0.16, 0.85)
    love.graphics.rectangle("fill", 7, 21, 18, 2)

    -- Pés / Botas na base (y=27 a 31)
    love.graphics.setColor(0.15, 0.15, 0.2, 1)
    love.graphics.rectangle("fill", 7, 27, 7, 4, 1, 1)
    love.graphics.rectangle("fill", 17, 27, 8, 4, 1, 1)

    love.graphics.setCanvas()
    canvas:setFilter("nearest", "nearest")
    return canvas
end

-- Paleta de cores distintivas para os robôs placeholders dos 6 arquétipos da arena 3v3
local ARCHETYPE_PALETTES = {
    tank = { 0.35, 0.45, 0.58 },     -- Aço Ardósia / Azul Blindado (Warrior)
    fighter = { 0.85, 0.30, 0.22 },  -- Carmesim de Combate (Arya / Default)
    marksman = { 0.18, 0.68, 0.32 }, -- Verde Esmeralda / Caçador (Archer)
    mage = { 0.58, 0.22, 0.88 },     -- Violeta Arcano (Mage)
    healer = { 0.94, 0.76, 0.18 },   -- Dourado Solar / Sagrado (Cleric)
    support = { 0.10, 0.72, 0.75 },  -- Turquesa Tático / Ciano (Enchanter)
}

local TEAM_VISOR_COLORS = {
    me = { 0.20, 0.95, 1.00 },       -- Ciano elétrico (Jogador local)
    team1 = { 0.30, 0.80, 1.00 },    -- Azul celeste (Aliado / Time 1)
    team2 = { 1.00, 0.30, 0.25 },    -- Vermelho vibrante (Inimigo / Time 2)
}

local function normalize_archetype_key(role, char_name)
    local r = string.lower(tostring(role or ""))
    local c = string.lower(tostring(char_name or ""))
    if r == "tank" or c == "warrior" then
        return "tank"
    elseif r == "marksman" or r == "archer" or c == "archer" then
        return "marksman"
    elseif r == "mage" or c == "mage" then
        return "mage"
    elseif r == "healer" or r == "cleric" or c == "cleric" then
        return "healer"
    elseif r == "support" or r == "enchanter" or c == "enchanter" then
        return "support"
    else
        return "fighter" -- Arya, default, fighter fallback
    end
end

local function init_placeholders()
    placeholder_canvases["me"] = create_character_placeholder(0.2, 0.6, 0.95, 0.3, 0.9, 1.0)
    placeholder_canvases["enemy"] = create_character_placeholder(0.9, 0.3, 0.25, 1.0, 0.85, 0.2)
    placeholder_canvases["dead"] = create_character_placeholder(0.35, 0.35, 0.38, 0.5, 0.5, 0.5)

    -- Robôs customizados por arquétipo com visores de identificação de time
    for arch_key, body_rgb in pairs(ARCHETYPE_PALETTES) do
        for team_key, visor_rgb in pairs(TEAM_VISOR_COLORS) do
            local key = arch_key .. "_" .. team_key
            placeholder_canvases[key] = create_character_placeholder(
                body_rgb[1], body_rgb[2], body_rgb[3],
                visor_rgb[1], visor_rgb[2], visor_rgb[3]
            )
        end
    end
end

local function get_placeholder_for_entity(ent, is_me, is_dead)
    if is_dead then
        return placeholder_canvases["dead"]
    end
    local role = (type(ent.get) == "function" and ent:get("role", "")) or ent.role or (ent.properties and ent.properties["role"]) or ""
    local char_name = (type(ent.get) == "function" and ent:get("character_name", "")) or ent.character_name or (ent.properties and ent.properties["character_name"]) or ""
    local arch_key = normalize_archetype_key(role, char_name)

    local team_key = "team2"
    if is_me then
        team_key = "me"
    else
        local team = tostring((type(ent.get) == "function" and ent:get("team", "2")) or ent.team or (ent.properties and ent.properties["team"]) or "2")
        team_key = (team == "1") and "team1" or "team2"
    end

    local key = arch_key .. "_" .. team_key
    return placeholder_canvases[key] or (is_me and placeholder_canvases["me"] or placeholder_canvases["enemy"])
end

local function get_entity_skill_by_slot(entity, slot_index)
    if not entity or not slot_index then return nil end
    local list_str = (type(entity.get) == "function" and entity:get("skills_list", ""))
        or entity.skills_list
        or (entity.properties and entity.properties["skills_list"])
        or ""
    if not list_str or list_str == "" then return nil end

    local idx = 1
    for skill in string.gmatch(list_str, "[^,]+") do
        if idx == slot_index then
            return string.lower(skill)
        end
        idx = idx + 1
    end
    return nil
end

-- Camera state (tracked directly in world coordinates)
local cam_x, cam_y = 0, 0
local MOBILE_CAMERA_ZOOM = 1.25

local function get_camera_zoom()
    return is_mobile_os and MOBILE_CAMERA_ZOOM or 1.0
end

local VISUAL_SCALE = 8 -- Pixels per Meter (escala para desenho)

-- Mapa da arena (src/arena_map.lua, cópia de server/.../core/arena_map.lua), centrado na origem.
-- O servidor diz qual mapa usa (propriedade map_name): 1200x800 px = 300x200u ou 1800x1200 px =
-- 450x300u. 1 px do mapa = 2 px na tela, a mesma densidade dos sprites (SPRITE_SCALE = 2).
-- As medidas abaixo são recalculadas por apply_map_layout() quando o mapa muda.
local MAP_SCREEN_SCALE, MAP_ORIGIN_X, MAP_ORIGIN_Y, MAP_SCREEN_W, MAP_SCREEN_H
local MAP_VOID_COLOR = { 28 / 255, 32 / 255, 48 / 255, 1 }
local MAP_VOID_MARGIN = 4000 -- px de vazio pintados em volta do mapa (só aparece em telas enormes)

-- O servidor clampa o centro do colisor circular (raio 2.0) dentro dos limites do mapa.
-- A predição local do cliente precisa respeitar o mesmo limite seguro para não
-- desenhar o próprio jogador além da barreira enquanto a tecla fica pressionada.
-- Espelha intencionalmente `server/scripts/default_arena/core/arena_bounds.lua`
-- porque o cliente Love2D e o VFS sandbox do servidor não compartilham módulos Lua;
-- manter sincronizado se o mapa ou o raio do colisor mudarem.
local PLAYER_COLLIDER_RADIUS = 2.0
local PREDICTED_SAFE_MIN_X, PREDICTED_SAFE_MAX_X, PREDICTED_SAFE_MIN_Y, PREDICTED_SAFE_MAX_Y

-- Configuração dos efeitos do mapa (src/map/view.lua); origem e escala acompanham o mapa em uso
local map_view_config = { map = ArenaMap }

local function apply_map_layout()
    MAP_SCREEN_SCALE = VISUAL_SCALE / ArenaMap.PX_PER_UNIT
    MAP_ORIGIN_X = ArenaMap.MIN_X * VISUAL_SCALE
    MAP_ORIGIN_Y = ArenaMap.MIN_Y * VISUAL_SCALE
    MAP_SCREEN_W = ArenaMap.WIDTH_PX * MAP_SCREEN_SCALE
    MAP_SCREEN_H = ArenaMap.HEIGHT_PX * MAP_SCREEN_SCALE
    PREDICTED_SAFE_MIN_X = ArenaMap.MIN_X + PLAYER_COLLIDER_RADIUS
    PREDICTED_SAFE_MAX_X = ArenaMap.MAX_X - PLAYER_COLLIDER_RADIUS
    PREDICTED_SAFE_MIN_Y = ArenaMap.MIN_Y + PLAYER_COLLIDER_RADIUS
    PREDICTED_SAFE_MAX_Y = ArenaMap.MAX_Y - PLAYER_COLLIDER_RADIUS
    map_view_config.origin_x = MAP_ORIGIN_X
    map_view_config.origin_y = MAP_ORIGIN_Y
    map_view_config.scale = MAP_SCREEN_SCALE
end
apply_map_layout()

local unknown_map_logged = nil

local function reset_client_map_state()
    ArenaMap.reset_crates()
    MapFx.reset()
    MapQuake.reset()
    BushStealth.reset()
    unknown_map_logged = nil
end

-- Carrega o mapa que o servidor está usando, se for outro.
local function follow_server_map(my_entity)
    local name = MapView.prop(my_entity, "map_name")
    if not name or name == "" or name == ArenaMap.NAME then return end
    if not ArenaMap.use(name) then
        if unknown_map_logged ~= name then
            unknown_map_logged = name
            print("[Mapa] mapa do servidor desconhecido: " .. tostring(name))
        end
        return
    end
    unknown_map_logged = nil
    apply_map_layout()
    MapFx.reset()
    MapQuake.reset()
    BushStealth.reset()
    print("[Mapa] usando " .. name)
end

-- Espelha `BODYBLOCK_DIST` e `FRONTAL_LOCK_DOT` de `server/scripts/default_arena/main.lua`
-- (6.5u = 52px centro-a-centro = largura da sombra na base do sprite 64x64px).
local PLAYER_BODYBLOCK_DIST = 6.5
local BODYBLOCK_FRONTAL_LOCK_DOT = 0.98

local function clamp_arena_coords(x, y)
    local cx = math.max(PREDICTED_SAFE_MIN_X, math.min(PREDICTED_SAFE_MAX_X, x or 0))
    local cy = math.max(PREDICTED_SAFE_MIN_Y, math.min(PREDICTED_SAFE_MAX_Y, y or 0))
    return cx, cy
end

VfxSystem.configure({
    visual_scale = VISUAL_SCALE,
    sprite_base_size = SPRITE_BASE_SIZE,
    sprite_scale = SPRITE_SCALE,
    clamp_fn = clamp_arena_coords,
})
VfxSystem.reset()

local function should_clamp_entity(ent)
    if not ent then return false end
    if VfxSystem.is_projectile_entity(ent) then
        return false
    end
    local ent_type = (ent.get and ent:get("entity_type"))
        or (ent.properties and ent.properties["entity_type"])
    if ent_type ~= nil then
        local t = string.lower(tostring(ent_type))
        return t == "player" or t == "hero" or t == "character"
    end
    local bp = type(ent.blueprint) == "string" and string.lower(ent.blueprint) or ""
    if bp:find("projectile", 1, true) or bp:find("bullet", 1, true) or bp:find("fx", 1, true) then
        return false
    end
    return true
end

local function clamp_entity_to_arena(ent, clamp_recon_error, compensate_overshoot)
    if not ent then return false, false end

    local r = EntityScale.get_collider_radius(ent)
    local min_x = ArenaMap.MIN_X + r
    local max_x = ArenaMap.MAX_X - r
    local min_y = ArenaMap.MIN_Y + r
    local max_y = ArenaMap.MAX_Y - r

    local old_x = ent.x
    local old_y = ent.y
    local clamped_x = false
    local clamped_y = false

    if ent.x then
        if ent.x > max_x then
            ent.x = max_x
            clamped_x = true
        elseif ent.x < min_x then
            ent.x = min_x
            clamped_x = true
        end
    end

    if ent.y then
        if ent.y > max_y then
            ent.y = max_y
            clamped_y = true
        elseif ent.y < min_y then
            ent.y = min_y
            clamped_y = true
        end
    end

    -- Zera apenas a componente de velocidade que tenta atravessar o limite em contato
    if ent.x and ent.vx then
        if (ent.x >= max_x and ent.vx > 0) or (ent.x <= min_x and ent.vx < 0) then
            ent.vx = 0
        end
    end
    if ent.y and ent.vy then
        if (ent.y >= max_y and ent.vy > 0) or (ent.y <= min_y and ent.vy < 0) then
            ent.vy = 0
        end
    end

    -- Ajusta o erro de reconciliação sem descartar correções que apontam para dentro da arena
    -- (ex.: knockback/body-block enquanto o jogador segura tecla contra a parede):
    -- 1) Pós-loci.update (dash / fallback): desconta o overshoot já absorvido pelo clamp
    --    para eliminar o "efeito mola" sem apagar divergências reais para dentro.
    -- 2) Sempre: limita _error ao intervalo válido [min - x, max - x] para
    --    bloquear erro residual para fora e preservar correções para dentro.
    if clamp_recon_error then
        if ent.x and ent._error_x and ent._error_x ~= 0 then
            local err_x = ent._error_x
            if compensate_overshoot and clamped_x then
                err_x = err_x - (ent.x - old_x)
            end
            err_x = math.max(min_x - ent.x,
                math.min(max_x - ent.x, err_x))
            ent._error_x = (math.abs(err_x) < 1e-6) and 0 or err_x
        end
        if ent.y and ent._error_y and ent._error_y ~= 0 then
            local err_y = ent._error_y
            if compensate_overshoot and clamped_y then
                err_y = err_y - (ent.y - old_y)
            end
            err_y = math.max(min_y - ent.y,
                math.min(max_y - ent.y, err_y))
            ent._error_y = (math.abs(err_y) < 1e-6) and 0 or err_y
        end
    end

    return clamped_x, clamped_y
end

local function is_entity_solid_for_bodyblock(other, cur_tick)
    if not other or not should_clamp_entity(other) then return false end
    local dead_prop = (other.get and other:get("is_dead"))
        or other.is_dead
        or (other.properties and other.properties["is_dead"])
    if dead_prop == true or dead_prop == "true" or dead_prop == 1 or dead_prop == "1" then
        return false
    end
    local dashing_until = tonumber(
        (other.get and other:get("dashing_until"))
        or other.dashing_until
        or (other.properties and other.properties["dashing_until"])
    ) or 0
    if dashing_until > 0 and cur_tick < dashing_until then
        return false
    end
    return true
end

local function project_predicted_step_bodyblock(ent, step_x, step_y)
    if not (loci and loci.get_entities) then
        return step_x, step_y
    end
    local entities = loci.get_entities()
    if not entities then
        return step_x, step_y
    end

    local orig_sx, orig_sy = step_x, step_y
    local cur_tick = tonumber(loci._last_state_tick) or 0
    local my_x = ent.x or 0
    local my_y = ent.y or 0

    for _ = 1, 2 do
        local changed = false
        for _, other in ipairs(entities) do
            if other and other.id ~= ent.id and other.x and other.y and is_entity_solid_for_bodyblock(other, cur_tick) then
                local step_len_sq = step_x * step_x + step_y * step_y
                if step_len_sq <= 1e-12 then
                    return 0, 0
                end
                local min_dist = EntityScale.get_bodyblock_dist(ent, other)
                local min_dist_sq = min_dist * min_dist
                local dx = other.x - my_x
                local dy = other.y - my_y
                local cur_dist_sq = dx * dx + dy * dy
                local step_len = math.sqrt(step_len_sq)
                local max_reach = min_dist + step_len + 0.25

                if cur_dist_sq <= max_reach * max_reach and cur_dist_sq > 1e-8 then
                    local cur_dist = math.sqrt(cur_dist_sq)
                    local nx = dx / cur_dist
                    local ny = dy / cur_dist
                    local s_into = step_x * nx + step_y * ny

                    if s_into > 0 then
                        local dir_dot = s_into / step_len
                        if dir_dot >= BODYBLOCK_FRONTAL_LOCK_DOT then
                            local max_forward = math.max(0.0, cur_dist - min_dist)
                            if s_into > max_forward then
                                if max_forward <= 1e-6 then
                                    step_x, step_y = 0, 0
                                else
                                    step_x, step_y = nx * max_forward, ny * max_forward
                                end
                                changed = true
                            end
                        else
                            local tx = step_x - s_into * nx
                            local ty = step_y - s_into * ny
                            local t_sq = tx * tx + ty * ty
                            local needed_normal_dist = (t_sq >= min_dist_sq) and 0.0 or math.sqrt(min_dist_sq - t_sq)
                            local max_normal = math.max(0.0, cur_dist - needed_normal_dist)
                            if s_into > max_normal then
                                step_x = tx + nx * max_normal
                                step_y = ty + ny * max_normal
                                changed = true
                            end
                        end
                    end
                end
            end
        end
        if not changed then break end
    end

    if (orig_sx * step_x + orig_sy * step_y) <= 1e-8 then
        return 0, 0
    end
    return step_x, step_y
end

-- Replica propositalmente a cinemática padrão de caminhada do `sdk-love2d`
-- (`move_speed * tick_rate * dt`) via `_prediction_handler` em vez de depender só
-- do clamp pós-`loci.update`. Isso aplica bodyblock tangencial e `clamp_entity_to_arena`
-- *antes* de `decay_error` e `reconcile_position`, evitando overshoot nas paredes e tremor
-- visual ao contornar outros jogadores.
-- A lógica base vive em src/local_prediction.lua (inclui o cast lock `casting_until`).
local function predict_local_movement(ent, dx, dy, dt)
    LocalPrediction.predict_local_movement(ent, dx, dy, dt, {
        cur_tick = tonumber(loci._last_state_tick) or 0,
        tick_rate = (loci.get_server_tick_rate and loci.get_server_tick_rate()) or 30.0,
        default_speed = loci.netcode and loci.netcode.default_move_speed,
        project_step = function(e, sx, sy)
            -- Bodyblock primeiro, depois muros e abismo do mapa (mesma grade do servidor)
            local bx, by = project_predicted_step_bodyblock(e, sx, sy)
            return ArenaMap.project_step(e.x or 0, e.y or 0, bx, by, EntityScale.get_collider_radius(e))
        end,
        clamp = function(e) clamp_entity_to_arena(e, true, false) end,
    })
end

-- Metadados de habilidades para HUD/Hotbar (alinhados a server/scripts/default_arena/data/skills/*.lua a 30 Hz)
local RESPAWN_DURATION_SECONDS = 10.0 -- 300 ticks a 30 Hz (respawn_system.lua)

local SKILL_HUD_META = SkillRanges.SKILL_META

local HOTBAR_SLOTS = {
    { slot = 1, key = "Space" },
    { slot = 2, key = "J" },
    { slot = 3, key = "K" },
    { slot = 4, key = "L" },
}

local KEYBOARD_SKILL_KEYS = {
    j = 2,
    k = 3,
    l = 4,
}

-- Slots de habilidade atualmente segurados no teclado (J/K/L) exibindo preview de trajetória
local keyboard_aim_slots = {}

local function clear_keyboard_aim()
    keyboard_aim_slots = {}
end

local cooldown_slots = {
    [1] = { active = false, start_time = 0, duration = 0 },
    [2] = { active = false, start_time = 0, duration = 0 },
    [3] = { active = false, start_time = 0, duration = 0 },
    [4] = { active = false, start_time = 0, duration = 0 },
}

-- Gate de cast por slot (tempo do cliente): evita spam de ações rejeitadas pelo
-- servidor quando uma habilidade é segurada (hold-to-cast) com cooldown > 0.5s.
local skill_cast_gate = {}

local respawn_state = { active = false, start_time = 0, duration = RESPAWN_DURATION_SECONDS }

-- Última direção de movimento conhecida (fallback de mira quando não há input atual)
local last_move_dir_x, last_move_dir_y = 0, -1

local function normalize_dir(dx, dy, min_len)
    local ax, ay = dx or 0, dy or 0
    local len = math.sqrt(ax * ax + ay * ay)
    if len > (min_len or 1e-6) then
        return ax / len, ay / len
    end
    return nil
end

local function update_last_move_dir(dx, dy)
    local ndx, ndy = normalize_dir(dx, dy, 0.01)
    if ndx then
        last_move_dir_x, last_move_dir_y = ndx, ndy
    end
end

local function get_client_time()
    return (love.timer and love.timer.getTime and love.timer.getTime()) or os.clock()
end

local function reset_cooldown_slots()
    for slot = 1, 4 do
        cooldown_slots[slot].active = false
        cooldown_slots[slot].start_time = 0
        cooldown_slots[slot].duration = 0
        skill_cast_gate[slot] = nil
    end
    if virtual_joystick and virtual_joystick.reset_cooldowns then
        virtual_joystick.reset_cooldowns()
    end
end

local function start_slot_cooldown(slot, duration, now)
    if not slot or slot < 1 or slot > 4 then return end
    local cd = tonumber(duration) or 0
    if cd <= 0 then return end
    local t = now or get_client_time()
    cooldown_slots[slot].active = true
    cooldown_slots[slot].start_time = t
    cooldown_slots[slot].duration = cd
    if virtual_joystick and virtual_joystick.trigger_skill then
        virtual_joystick.trigger_skill(slot, t, cd)
    end
end

local function get_slot_cooldown_remaining(slot, current_time)
    local entry = cooldown_slots[slot]
    if not entry or not entry.active then
        return 0
    end
    local now = current_time or get_client_time()
    local rem = (entry.duration or 0) - (now - (entry.start_time or 0))
    if rem <= 0 then
        entry.active = false
        return 0
    end
    return rem
end

local function has_team_allies(my_entity)
    if not my_entity then return false end
    local my_team = tostring((my_entity.get and my_entity:get("team")) or my_entity.team or "1")
    local all_entities = (loci.get_entities and loci.get_entities()) or {}
    for _, other in ipairs(all_entities) do
        if other.id ~= my_entity.id then
            local ent_type = (other.get and other:get("entity_type")) or (other.properties and other.properties["entity_type"])
            local is_player = (ent_type == nil) or (string.lower(tostring(ent_type)) == "player")
            if is_player then
                local other_team = (other.get and other:get("team")) or (other.properties and other.properties["team"])
                if other_team ~= nil and tostring(other_team) == my_team then
                    return true
                end
            end
        end
    end
    return false
end

local function sync_virtual_joystick_slots(my_entity, current_time)
    if not my_entity or not virtual_joystick or not virtual_joystick.sync_skill_slot then
        return
    end
    local now = current_time or get_client_time()
    local mana = tonumber((my_entity.get and my_entity:get("mana", 0)) or my_entity.mana or 0) or 0
    local fury_val = (my_entity.get and my_entity:get("fury_active")) or my_entity.fury_active
    local has_allies = nil
    local cur_tick = tonumber(loci._last_state_tick) or 0
    local tick_rate = (loci.get_server_tick_rate and loci.get_server_tick_rate()) or 30.0
    if tick_rate <= 0 then tick_rate = 30.0 end
    local fury_until = tonumber((my_entity.get and my_entity:get("fury_until"))
        or my_entity.fury_until
        or (my_entity.properties and my_entity.properties["fury_until"])) or 0
    local fury_active = (fury_val == true or fury_val == "true") and (fury_until == 0 or fury_until > cur_tick)
    local fury_remaining = (fury_active and fury_until > cur_tick)
        and ((fury_until - cur_tick) / tick_rate) or 0

    for slot = 1, 4 do
        local skill_name = SkillRanges.resolve_entity_skill(my_entity, slot)
        local meta = skill_name and (SKILL_HUD_META[skill_name] or SkillRanges.meta(skill_name)) or nil
        local cd_remaining = get_slot_cooldown_remaining(slot, now)
        local cd_total = (meta and meta.cooldown) or 0.5

        local locked_reason = nil
        if skill_name then
            if skill_name == "fury_reward" and not fury_active then
                if has_allies == nil then
                    has_allies = has_team_allies(my_entity)
                end
                if has_allies then
                    locked_reason = "BLOQ."
                end
            end
            if not locked_reason and meta and (meta.mana_cost or 0) > mana then
                locked_reason = "MANA"
            end
        end

        virtual_joystick.sync_skill_slot(slot, {
            enabled = (skill_name ~= nil),
            skill_name = skill_name,
            label = (meta and meta.label) or skill_name,
            aim_mode = skill_name and SkillRanges.aim_mode(skill_name) or nil,
            support_aiming = (slot >= 2) and (skill_name ~= nil) and SkillRanges.supports_drag_aim(skill_name) or false,
            cooldown = cd_total,
            cooldown_remaining = cd_remaining,
            cooldown_duration = (cooldown_slots[slot].duration > 0 and cooldown_slots[slot].duration) or cd_total,
            locked_reason = locked_reason,
            buff_remaining = (skill_name == "fury_reward") and fury_remaining or 0,
        })
    end
end

local function get_entity_prop_number(ent, key)
    if not ent then return 0 end
    local raw = (ent.get and ent:get(key)) or ent[key] or (ent.properties and ent.properties[key])
    return tonumber(raw) or 0
end

local function get_active_cc(ent)
    if not ent then return nil, 0 end
    local cur_tick = tonumber(loci._last_state_tick) or 0
    local tick_rate = (loci.get_server_tick_rate and loci.get_server_tick_rate()) or 30.0
    if tick_rate <= 0 then tick_rate = 30.0 end

    local cc_checks = {
        { key = "stunned_until",   label = "STUN" },
        { key = "paralyzed_until", label = "PARALISIA" },
        { key = "disarmed_until",  label = "DESARME" },
    }

    local active_label = nil
    local max_remaining = 0
    for _, cc in ipairs(cc_checks) do
        local until_tick = get_entity_prop_number(ent, cc.key)
        if until_tick > cur_tick then
            local rem = (until_tick - cur_tick) / tick_rate
            if not active_label then
                active_label = cc.label
            end
            if rem > max_remaining then
                max_remaining = rem
            end
        end
    end

    return active_label, max_remaining
end

local function compute_virtual_dimensions(win_w, win_h, mobile)
    if not mobile then
        return BASE_GAME_WIDTH, BASE_GAME_HEIGHT
    end
    if win_w and win_h and win_w > 0 and win_h > 0 then
        local vw = math.max(720, math.floor((win_w / win_h) * BASE_GAME_HEIGHT + 0.5))
        return vw, BASE_GAME_HEIGHT
    end
    return BASE_GAME_WIDTH, BASE_GAME_HEIGHT
end

local function compute_safe_insets(win_w, win_h, game_w, game_h)
    local insets = { left = 0, top = 0, right = 0, bottom = 0 }
    if not (love.window and love.window.getSafeArea and win_w and win_h and win_w > 0 and win_h > 0) then
        return insets
    end
    local sx, sy, sw_safe, sh_safe = love.window.getSafeArea()
    if not (sx and sy and sw_safe and sh_safe and sw_safe > 0 and sh_safe > 0) then
        return insets
    end
    local scale = math.min(win_w / game_w, win_h / game_h)
    if scale <= 0 then
        return insets
    end
    local offset_x = (win_w - game_w * scale) / 2
    local offset_y = (win_h - game_h * scale) / 2
    insets.left = math.max(0, (sx - offset_x) / scale)
    insets.top = math.max(0, (sy - offset_y) / scale)
    insets.right = math.max(0, ((offset_x + game_w * scale) - (sx + sw_safe)) / scale)
    insets.bottom = math.max(0, ((offset_y + game_h * scale) - (sy + sh_safe)) / scale)
    return insets
end

local function get_safe_top_virtual()
    return math.max(14, math.floor(safe_insets.top or 0) + 8)
end

local function update_viewport_layout(win_w, win_h)
    safe_insets = compute_safe_insets(win_w, win_h, GAME_WIDTH, GAME_HEIGHT)
    virtual_joystick.update_with_game_dimensions(GAME_WIDTH, GAME_HEIGHT, safe_insets)
    virtual_joystick.set_hud_state({ safe_top = get_safe_top_virtual() })
    ConnectScreen.set_viewport(GAME_WIDTH, GAME_HEIGHT, safe_insets)
end

local function call_sdk_connect(ip, port, player_name, resume_token)
    local lib_paths = { "loci2d/lib/", "client/loci2d/lib/" }
    local use_invite = ACCESS_TOKEN and ACCESS_TOKEN ~= ""
    for _, lib_path in ipairs(lib_paths) do
        local ok
        if resume_token and resume_token ~= "" and loci.resume then
            if use_invite and loci.connect_with then
                ok = loci.connect_with({
                    host = ip, port = port, player_name = player_name,
                    session_token = resume_token, access_token = ACCESS_TOKEN,
                    lib_path = lib_path,
                })
            else
                ok = loci.resume(ip, port, player_name, resume_token, lib_path)
            end
        elseif use_invite and loci.connect_with then
            ok = loci.connect_with({
                host = ip, port = port, player_name = player_name,
                access_token = ACCESS_TOKEN, lib_path = lib_path,
            })
        else
            ok = loci.connect(ip, port, player_name, lib_path)
        end
        if ok then return true end
    end
    return false
end

local function start_network_connection(ip, port, player_name, resume_token, use_ui_flow)
    current_server_ip = ip
    current_server_port = tonumber(port) or 8080
    current_player_name = player_name
    last_saved_session_token = nil

    SessionStore.save_connection(current_server_ip, current_server_port, current_player_name)

    print(string.format("[Client] Connecting to %s:%d as '%s'...", current_server_ip, current_server_port, current_player_name))

    local ok_connect = call_sdk_connect(current_server_ip, current_server_port, current_player_name, resume_token)

    if not ok_connect then
        connection_status = "Connection error"
        print("[Client] Failed to initialize connection to " .. current_server_ip .. ":" .. current_server_port)
        if use_ui_flow then
            client_state = "connect_screen"
            ConnectScreen.set_status("Erro ao iniciar socket/schema para " .. current_server_ip .. ":" .. current_server_port, true, false)
        end
        return false
    end

    is_connection_lost = false
    connected_status_label = "Connected to " .. current_server_ip .. ":" .. current_server_port .. " (" .. current_player_name .. ")"
    connection_status = connected_status_label
    if use_ui_flow then
        client_state = "connecting"
        connect_started_at = get_client_time()
        ConnectScreen.set_status("Conectando a " .. current_server_ip .. ":" .. current_server_port .. "...", false, true)
    else
        client_state = "in_game"
    end
    return true
end

local function return_to_connect_screen(status_msg, is_error)
    if loci.netcode and loci.netcode.auto_export_csv_on_quit
        and loci.network_stats and (loci.network_stats.csv_count or 0) > 0
        and loci.export_network_stats_csv then
        loci.export_network_stats_csv()
    end
    if loci.disconnect then
        loci.disconnect("Returned to connect screen")
    end
    SessionStore.clear_session_token()
    last_saved_session_token = nil
    AudioSystem.stop_bgm()
    virtual_joystick.reset()
    clear_keyboard_aim()
    reset_client_map_state()
    kda_ui.hide()
    is_connection_lost = false
    connection_status = "Disconnected"
    client_state = "connect_screen"
    ConnectScreen.set_can_resume(false)
    ConnectScreen.set_status(status_msg or "", is_error == true, false)
end

local function is_entity_dead(ent)
    if not ent then return false end
    local raw = (ent.get and ent:get("is_dead"))
        or ent.is_dead
        or (ent.properties and ent.properties["is_dead"])
    return raw == true or raw == "true" or raw == 1 or raw == "1"
end

local function request_swap_hero()
    local me = loci.get_my_entity()
    local is_dead = is_entity_dead(me)
    if is_dead then
        print("[Client] Não é possível trocar de personagem enquanto estiver morto")
        return
    end

    if connection_status:find("Connected") then
        print("[Client] Solicitando troca de personagem...")
        -- Servidor cicla automaticamente sem precisar do índice
        loci.send_action(999, 0, 0)
        movement_sync:mark_needs_resync()
    else
        print("[Client] Não conectado - não é possível trocar personagem")
    end
end

function love.load(arg)
    -- Linear filter ensures smooth sub-pixel interpolation without snapping jitter
    love.graphics.setDefaultFilter("linear", "linear")

    local os_name = (love.system and love.system.getOS and love.system.getOS()) or ""
    is_mobile_os = (os_name == "Android" or os_name == "iOS")
    local win_w, win_h = BASE_GAME_WIDTH, BASE_GAME_HEIGHT
    if love.graphics and love.graphics.getDimensions then
        local gw, gh = love.graphics.getDimensions()
        if gw and gh and gw > 0 and gh > 0 then
            win_w, win_h = gw, gh
        end
    end

    GAME_WIDTH, GAME_HEIGHT = compute_virtual_dimensions(win_w, win_h, is_mobile_os)

    push:setupScreen(GAME_WIDTH, GAME_HEIGHT, win_w, win_h, {
        fullscreen = is_mobile_os,
        resizable = true,
        pixelperfect = false,
        skipWindowUpdate = is_mobile_os
    })

    -- Inicializar fontes do HUD
    font_hud_small = love.graphics.newFont(14)
    font_hud_normal = love.graphics.newFont(18)

    -- Inicializar posições dos controles virtuais, safe areas e ConnectScreen
    update_viewport_layout(win_w, win_h)

    -- Carregar efeitos sonoros (SFX) com fallback procedural para placeholders
    AudioSystem.init()

    local random_suffix = tostring(love.math and love.math.random(1000, 9999) or math.random(1000, 9999))
    local default_name = "Player_" .. random_suffix

    local is_fused = (love.filesystem and love.filesystem.isFused and love.filesystem.isFused() == true) or false
    local show_connect_screen = false
    if RuntimePaths and RuntimePaths.should_show_connect_screen then
        show_connect_screen = RuntimePaths.should_show_connect_screen({
            is_mobile = is_mobile_os,
            is_fused = is_fused,
            env_connect_ui = os.getenv("LOCI_CONNECT_UI"),
            env_server_ip = os.getenv("LOCI_SERVER_IP"),
            arg = arg,
        })
    else
        local force_connect_ui = (os.getenv("LOCI_CONNECT_UI") == "1")
        if type(arg) == "table" then
            for _, v in ipairs(arg) do
                if v == "--connect-ui" then
                    force_connect_ui = true
                    break
                end
            end
        end
        show_connect_screen = is_mobile_os or is_fused or force_connect_ui
    end

    local apk_updater, version
    if os_name == "Android" then
        apk_updater, version = require("src.apk_updater").load()
    end
    if not version and love.filesystem and love.filesystem.read then
        local version_file = love.filesystem.read("version.txt")
        version = version_file and version_file:match("^%s*(%S+)%s*$")
    end

    local saved_cfg = SessionStore.load()
    local can_resume_saved = SessionStore.has_valid_token(saved_cfg, 30)
    ConnectScreen.init({
        initial_ip = (os.getenv("LOCI_SERVER_IP") or saved_cfg.last_ip or SERVER_IP),
        initial_port = tonumber(os.getenv("LOCI_SERVER_PORT")) or saved_cfg.last_port or SERVER_PORT,
        initial_name = saved_cfg.player_name or default_name,
        can_resume = can_resume_saved,
        version = version,
        apk_updater = apk_updater,
        on_connect = function(ip, port, name)
            SessionStore.clear_session_token()
            ConnectScreen.set_can_resume(false)
            start_network_connection(ip, port, name, nil, true)
        end,
        on_resume = function(ip, port, name)
            local cfg = SessionStore.load()
            local token = (cfg.session_host == ip and cfg.session_port == tonumber(port)) and cfg.session_token or nil
            start_network_connection(ip, port, name, token, true)
        end,
    })

    if show_connect_screen then
        client_state = "connect_screen"
    else
        -- Fast-path desktop: conecta imediatamente sem abrir tela de IP
        if not start_network_connection(SERVER_IP, SERVER_PORT, default_name, nil, false) then
            return
        end
    end

    if loci.netcode then
        loci.netcode.default_move_speed = 2.0
        loci.netcode.adaptive_interpolation = (os.getenv("LOCI_ADAPTIVE_INTERP") ~= "0")
        loci.netcode.auto_export_csv_on_quit = (os.getenv("LOCI_AUTO_EXPORT_CSV") ~= "0")
    end

    -- Inicializar placeholders padronizados de 32x32px
    init_placeholders()

    -- Pré-carregar metadados de sprites disponíveis em assets/sprites/
    for _, hero in ipairs({ "arya", "warrior", "archer", "mage", "cleric", "enchanter" }) do
        sprite_anim.load_character(hero)
    end

    -- Registrar predição local com clamp nos limites da arena antes da reconciliação.
    -- Nota: durante dash ativo (`dashing_until`), o SDK desvia para o ramo próprio e não chama
    -- `_prediction_handler`; por isso o clamp pós-`loci.update` em `love.update` cobre o dash.
    if loci.set_prediction_handler then
        loci.set_prediction_handler(predict_local_movement)
    end

    -- Event hooks
    loci.on_entity_spawned = function(entity)
        print(string.format("[Event] Entity spawned: ID %s at (%.1f, %.1f)", tostring(entity.id), entity.x, entity.y))
        VfxSystem.on_entity_spawned(entity)

        -- Iniciar BGM e alinhar mapa quando o jogador local spawnar
        local my_entity = loci.get_my_entity()
        if my_entity and entity.id == my_entity.id then
            follow_server_map(entity)
            AudioSystem.play_bgm("arena")
        end
    end

    loci.on_entity_despawned = function(entity_id, last_entity)
        print("[Event] Entity despawned: ID " .. tostring(entity_id))
        VfxSystem.on_entity_despawned(entity_id, last_entity)
        procedural_anim.clear_state(entity_id)
        sprite_anim.clear_entity_state(entity_id)
    end

    loci.on_property_changed = function(entity, key, old_val, new_val)
        -- Hook for HUD/UI state updates (HP, score, buffs)
        if key == "hp" then
            local old_hp = tonumber(old_val) or 0
            local new_hp = tonumber(new_val) or 0
            local damage = old_hp - new_hp
            if damage > 0 and entity then BushStealth.reveal(entity.id) end

            local regen = tonumber(MapView.prop(entity, "hp_regen")) or 0
            local min_heal_display = math.max(regen + 1, 25)
            if damage < 0 and old_hp > 0 and (-damage) >= min_heal_display
                and not BushStealth.is_hidden(entity, loci.get_my_entity()) then
                -- Cura (poço de vida, Luz Curativa...): número verde (ignora hp_regen passivo)
                VfxSystem.add_floating_damage(entity, -damage, { is_heal = true })
            end
            if damage > 0 then
                local is_critical = damage >= 350
                AudioSystem.play(is_critical and "critical" or "hit")

                -- 1. Screen shake apenas para dano significativo no jogador local
                local my_entity = loci.get_my_entity()
                if my_entity and entity and entity.id == my_entity.id and damage > 50 then
                    VfxSystem.trigger_shake(damage, 0.2)
                end

                -- 2. Dano flutuante para qualquer entidade (local ou inimiga)
                VfxSystem.add_floating_damage(entity, damage, {
                    is_critical = is_critical,
                    is_shield = false,
                })
            end
        elseif key == "shield" then
            local old_shield = tonumber(old_val) or 0
            local new_shield = tonumber(new_val) or 0
            local damage = old_shield - new_shield

            if damage > 0 then
                if entity then BushStealth.reveal(entity.id) end
                AudioSystem.play("shield_hit")

                local my_entity = loci.get_my_entity()
                if my_entity and entity and entity.id == my_entity.id and damage > 50 then
                    VfxSystem.trigger_shake(damage, 0.2)
                end

                VfxSystem.add_floating_damage(entity, damage, {
                    is_critical = false,
                    is_shield = true,
                })
            end
        elseif key == "mana" then
            if entity and old_val ~= nil then
                local raw_dead = (entity.get and entity:get("is_dead"))
                    or entity.is_dead
                    or (entity.properties and entity.properties["is_dead"])
                local is_dead = raw_dead == true or raw_dead == "true" or raw_dead == 1 or raw_dead == "1"
                local old_mana = tonumber(old_val) or 0
                local new_mana = tonumber(new_val) or 0
                local restored = new_mana - old_mana
                local mana_regen = tonumber(MapView.prop(entity, "mana_regen")) or 15
                -- Ignora regen natural (<= mana_regen), cadáveres e inimigos escondidos em moita
                if not is_dead and restored > mana_regen
                    and not BushStealth.is_hidden(entity, loci.get_my_entity()) then
                    VfxSystem.add_floating_damage(entity, restored, { is_mana = true })
                end
            end
        elseif key == "is_dead" then
            local dead = (new_val == true or new_val == "true")
            if entity then
                sprite_anim.set_dead(entity.id, dead)
                if dead then
                    entity.vx = 0
                    entity.vy = 0
                end
            end
            local my_entity = loci.get_my_entity()
            if entity and my_entity and entity.id == my_entity.id then
                local was_dead = (old_val == true or old_val == "true")
                if dead and not was_dead then
                    if entity.server_x ~= nil then entity.x = entity.server_x end
                    if entity.server_y ~= nil then entity.y = entity.server_y end
                    entity._error_x = 0
                    entity._error_y = 0
                    AudioSystem.play("death")
                end
                if dead and not respawn_state.active then
                    respawn_state.active = true
                    respawn_state.start_time = get_client_time()
                    respawn_state.duration = RESPAWN_DURATION_SECONDS
                    reset_cooldown_slots()
                elseif not dead then
                    respawn_state.active = false
                end
            end
        elseif key == "paralyzed_until" then
            if entity then
                local cur_tick = tonumber(loci._last_state_tick) or 0
                local paralyzed_until = tonumber(new_val) or 0
                local dashing_until = get_entity_prop_number(entity, "dashing_until")
                if paralyzed_until > cur_tick and cur_tick >= dashing_until then
                    entity.vx = 0
                    entity.vy = 0
                end
                -- Nova baixa aliada renova o luto da Arya: reinicia a animação de
                -- luto mesmo quando fury_active já era "true", deduplicando no mesmo tick.
                local old_paralyzed = tonumber(old_val) or 0
                if paralyzed_until > old_paralyzed and paralyzed_until > cur_tick then
                    local anim_key = paralyzed_until
                    local already_triggered = (entity._last_grief_anim_key == anim_key)
                        or (cur_tick > 0 and entity._last_grief_anim_tick == cur_tick)
                    if not already_triggered then
                        entity._last_grief_anim_key = anim_key
                        entity._last_grief_anim_tick = cur_tick
                        local cname = (entity.get and entity:get("character_name"))
                            or entity.character_name
                            or (entity.properties and entity.properties["character_name"])
                        sprite_anim.trigger_ally_death(entity.id, cname)
                    end
                end
            end
        elseif key == "fury_active" then
            if (new_val == true or new_val == "true") and entity then
                local cur_tick = tonumber(loci._last_state_tick) or 0
                local dashing_until = get_entity_prop_number(entity, "dashing_until")
                if cur_tick >= dashing_until then
                    entity.vx = 0
                    entity.vy = 0
                end
                local paralyzed_until = get_entity_prop_number(entity, "paralyzed_until")
                local anim_key = (paralyzed_until > 0) and paralyzed_until or cur_tick
                local already_triggered = (entity._last_grief_anim_key == anim_key)
                    or (cur_tick > 0 and entity._last_grief_anim_tick == cur_tick)
                if not already_triggered then
                    entity._last_grief_anim_key = anim_key
                    entity._last_grief_anim_tick = cur_tick
                    local cname = (entity.get and entity:get("character_name"))
                        or entity.character_name
                        or (entity.properties and entity.properties["character_name"])
                    sprite_anim.trigger_ally_death(entity.id, cname)
                end
            end
        elseif key == "character_name" then
            if entity then
                sprite_anim.on_character_changed(entity.id, new_val)
            end
            local my_entity = loci.get_my_entity()
            if entity and my_entity and entity.id == my_entity.id then
                reset_cooldown_slots()
            end
        elseif key == "map_name" then
            local my_entity = loci.get_my_entity()
            if entity and (not my_entity or entity.id == my_entity.id) then
                follow_server_map(entity)
            end
        end
    end

    loci.on_action_cast = function(entity, ability_id, dir_x, dir_y)
        -- Ignora meta-ações (ex: troca de personagem)
        if ability_id == 999 then
            return
        end
        -- atacar ou usar habilidade revela quem está escondido na moita
        if entity then BushStealth.reveal(entity.id) end

        -- Alinha direção padrão (1, 0) com o servidor quando a mira for nula e preserva dist_ratio
        local dx = tonumber(dir_x) or 0
        local dy = tonumber(dir_y) or 0
        local len = math.sqrt(dx * dx + dy * dy)
        local dist_ratio = 1.0
        if len > 1e-6 then
            dist_ratio = math.min(1.0, len)
            dx = dx / len
            dy = dy / len
        else
            dx, dy = 1, 0
        end

        local character_name = string.lower(tostring(entity and entity:get("character_name", "default") or "default"))
        local skill_name = get_entity_skill_by_slot(entity, ability_id)
        local effective_skill = skill_name or SkillRanges.resolve_entity_skill(entity, ability_id)
        local audio_skill = skill_name
        if not audio_skill and ability_id == 1 and character_name == "mage" then
            audio_skill = "fireball"
        end
        AudioSystem.play_skill(audio_skill, ability_id)

        local has_sprite_anim = false
        if entity then
            has_sprite_anim = sprite_anim.trigger_action(entity.id, skill_name, ability_id, dx, dy, character_name) == true
        end

        -- Rastrear cooldown local pelo nome real da skill (ou fallback se skills_list ainda não chegou)
        local my_entity = loci.get_my_entity()
        if entity and my_entity and entity.id == my_entity.id then
            procedural_anim.set_facing_vector(entity.id, dx, dy)
            local slot = ability_id
            if slot >= 1 and slot <= 4 then
                local meta = effective_skill and (SKILL_HUD_META[effective_skill] or SkillRanges.meta(effective_skill))
                if meta and meta.cooldown and meta.cooldown > 0 then
                    start_slot_cooldown(slot, meta.cooldown, get_client_time())
                end
                sync_virtual_joystick_slots(entity, get_client_time())
            end
        end

        -- Fallback procedural para personagens sem sprite OU skills com efeito de mundo/área/telegraph/sprite externo
        if not has_sprite_anim or VfxSystem.requires_world_fx(effective_skill) or VfxSystem.has_sprite_cast_fx(effective_skill) then
            VfxSystem.spawn_skill_fx({
                x = entity and entity.x or 0,
                y = entity and entity.y or 0,
                dir_x = dx,
                dir_y = dy,
                dist_ratio = dist_ratio,
                ability_id = ability_id,
                skill_name = effective_skill,
                character_name = character_name,
                caster_id = entity and entity.id or nil,
            })
        end
    end

    loci.on_intent_rejected = function(reason)
        rejection_msg = reason
        rejection_timer = 2.5
    end

    loci.on_connection_failed = function(code, reason, ctx)
        local detail = tostring(reason or code or "connection failed")
        print(string.format("[Client] Falha na conexão (%s): %s", tostring(code or "unknown"), detail))
        movement_sync:on_connection_lost()
        if code == "join_rejected" or code == "incompatible_server" or code == "server_disconnect" then
            SessionStore.clear_session_token()
            last_saved_session_token = nil
        end
        if ctx and ctx.session_retained then
            return
        end
        return_to_connect_screen("Falha: " .. detail, true)
    end

    loci.on_connection_lost = function(reason, ctx)
        local retrying = (ctx == nil) or (ctx.retrying ~= false)
        print("[Client] Conexão instável ou perdida: " .. tostring(reason) .. " (retrying=" .. tostring(retrying) .. ")")
        is_connection_lost = true
        if retrying then
            connection_status = "Reconnecting (" .. tostring(reason or "timeout") .. ")..."
        else
            connection_status = "Disconnected (" .. tostring(reason or "timeout") .. ")"
        end
        movement_sync:on_connection_lost()
    end

    loci.on_reconnected = function(entity_id)
        print("[Client] Reconexão estabelecida com sucesso! Entity ID: " .. tostring(entity_id))
        is_connection_lost = false
        if connected_status_label ~= "" then
            connection_status = connected_status_label
        end
        movement_sync:on_reconnected()
    end
end

local function read_move_input()
    local dx, dy = 0, 0

    -- Prioridade: joystick virtual (se ativo e visível) > teclado
    if show_touch_controls and virtual_joystick.is_move_active() then
        dx, dy = virtual_joystick.get_move_vector()
    else
        if love.keyboard.isDown("w") or love.keyboard.isDown("up") then dy = dy - 1 end
        if love.keyboard.isDown("s") or love.keyboard.isDown("down") then dy = dy + 1 end
        if love.keyboard.isDown("a") or love.keyboard.isDown("left") then dx = dx - 1 end
        if love.keyboard.isDown("d") or love.keyboard.isDown("right") then dx = dx + 1 end
    end

    return dx, dy
end

local function update_movement(my_entity)
    local dx, dy = read_move_input()
    local cur_tick = tonumber(loci._last_state_tick) or 0
    local now = (love.timer and love.timer.getTime and love.timer.getTime()) or os.clock()
    -- Morto (tela de morte até o respawn): ignora o input de movimento — não vira
    -- o sprite, não atualiza a direção de mira e não envia intenção ao servidor.
    if is_entity_dead(my_entity) then
        dx, dy = 0, 0
    else
        update_last_move_dir(dx, dy)
        if my_entity and (math.abs(dx) >= 0.1 or math.abs(dy) >= 0.1) then
            procedural_anim.set_facing_vector(my_entity.id, dx, dy)
        end
    end

    local vx, vy = my_entity and my_entity.vx, my_entity and my_entity.vy
    if movement_sync:step(my_entity, dx, dy, cur_tick, now, loci) and my_entity then
        -- Mantém paridade imediata de velocidade local com cast lock e slow no frame de envio
        if LocalPrediction.is_casting(my_entity, cur_tick) then
            my_entity.vx = 0
            my_entity.vy = 0
        elseif MovementSync.is_entity_dashing(my_entity, cur_tick) then
            -- send_move atualiza a velocidade local de imediato, mesmo durante o impulso.
            my_entity.vx, my_entity.vy = vx, vy
        else
            local speed_mult = LocalPrediction.get_slow_multiplier(my_entity, cur_tick)
                * LocalPrediction.get_speed_boost_multiplier(my_entity, cur_tick)
                * LocalPrediction.get_fury_multiplier(my_entity, cur_tick)
            if math.abs(speed_mult - 1.0) > 1e-6 then
                my_entity.vx = (my_entity.vx or 0) * speed_mult
                my_entity.vy = (my_entity.vy or 0) * speed_mult
            end
        end
    end
end

-- Alcance de detecção de auto-aim para o slot:
-- Para o ataque básico (slot 1), utiliza alcance de detecção amplo (estilo MOBA,
-- DEFAULT_MAX_RANGE = 64.0) para que o herói corpo a corpo (ex: Arya) sempre
-- vire e ataque na direção do alvo enquanto se aproxima, evitando golpear no vazio.
-- Para as demais habilidades (slots 2-4), utiliza o alcance autoritativo da skill
-- com fallback para o alcance padrão.
local function auto_aim_range_for_slot(my_entity, slot)
    local skill_name = SkillRanges.resolve_entity_skill(my_entity, slot) or get_entity_skill_by_slot(my_entity, slot)
    local range = skill_name and SkillRanges.range(skill_name) or nil
    if slot == 1 then
        return math.max(range or 0, AutoAim.DEFAULT_MAX_RANGE)
    end
    if range and range > 0 then
        -- ground_aoe: o dist_ratio enviado ao servidor é derivado deste alcance
        -- para centralizar a zona no alvo — precisa continuar sendo `range`.
        if SkillRanges.supports_distance_aim(skill_name) then
            return range
        end
        -- Demais skills: detecta alvos até o alcance real de acerto (strike/corridor/AoE)
        return SkillRanges.aim_reach(skill_name) or range
    end
    return AutoAim.DEFAULT_MAX_RANGE
end

-- Envia ação de habilidade para o servidor preservando `dist_ratio` (0..1) quando < 1.0
-- para skills de área no chão via API pública `loci.send_action_scaled` do SDK v0.6.8.
local function send_skill_action(slot, dx, dy, dist_ratio)
    local ratio = tonumber(dist_ratio) or 1.0
    if ratio >= 0.9999 then
        loci.send_action(slot, dx, dy)
        return
    end

    local clamped = math.max(0.01, math.min(1.0, ratio))
    local ax = tonumber(dx) or 0
    local ay = tonumber(dy) or 0
    local len = math.sqrt(ax * ax + ay * ay)
    local ux, uy = 1, 0
    if len > 1e-6 then
        ux, uy = ax / len, ay / len
    end
    loci.send_action_scaled(slot, ux * clamped, uy * clamped)
end

-- Resolve a direção e fração de distância de mira para casts sem arrasto manual
-- (quick-tap no mobile e teclado no PC):
-- 1) alvo válido mais próximo (inimigo ou aliado conforme a política da skill) dentro do alcance;
-- 2) direção de movimento atual (joystick/teclado);
-- 3) última direção/facing do personagem (fallback dinâmico, evitando norte fixo).
-- Quando `preview_only` é true, não muta o facing durante o render do preview.
-- Entidades que o jogador local enxerga (sem inimigos escondidos em moitas)
local function visible_entities(my_entity)
    local out = {}
    for _, e in ipairs(loci.get_entities() or {}) do
        if not BushStealth.is_hidden(e, my_entity) then out[#out + 1] = e end
    end
    return out
end

-- Câmera presa à arte do mapa num eixo (centraliza se a tela for maior que o mapa).
local function clamp_camera_axis(cam, map_origin, map_size, screen_size)
    if map_size <= screen_size then
        return map_origin + map_size / 2
    end
    local half = screen_size / 2
    return math.max(map_origin + half, math.min(map_origin + map_size - half, cam))
end

local function resolve_quick_cast_aim(my_entity, slot, preview_only)
    local skill_name = SkillRanges.resolve_entity_skill(my_entity, slot) or get_entity_skill_by_slot(my_entity, slot)
    local policy = skill_name and SkillRanges.target_policy(skill_name) or "enemy_nearest"
    local range = auto_aim_range_for_slot(my_entity, slot)
    local aaim_dx, aaim_dy, target, _, target_dist_ratio =
        AutoAim.aim_for_policy(my_entity, visible_entities(my_entity), range, policy)
    local move_dx, move_dy = read_move_input()

    local dx, dy
    if preview_only then
        if aaim_dx and aaim_dy then
            dx, dy = aaim_dx, aaim_dy
        else
            local mdx, mdy = tonumber(move_dx) or 0, tonumber(move_dy) or 0
            local mlen = math.sqrt(mdx * mdx + mdy * mdy)
            if mlen >= 0.1 then
                dx, dy = mdx / mlen, mdy / mlen
            else
                dx, dy = procedural_anim.get_facing_vector(my_entity and my_entity.id)
            end
        end
    else
        dx, dy = procedural_anim.resolve_cast_direction(my_entity and my_entity.id, move_dx, move_dy, aaim_dx, aaim_dy)
    end

    local dist_ratio = 1.0
    if target ~= nil and skill_name and SkillRanges.supports_distance_aim(skill_name) then
        dist_ratio = target_dist_ratio or 1.0
    end
    return dx, dy, dist_ratio, target
end

-- Ataque básico (slot 1) compartilhado entre touch (botão 1 segurado) e
-- teclado (Espaço segurado): dispara no ritmo do cooldown da skill, com
-- auto-aim no inimigo mais próximo e fallback de direção de movimento/facing.
-- `use_button_gate` aplica também o cooldown interno do botão virtual.
local function cast_basic_attack(my_entity, now, use_button_gate)
    if now < (skill_cast_gate[1] or 0) then return end
    if use_button_gate then
        if not virtual_joystick.can_trigger_skill(1, now) then return end
        virtual_joystick.trigger_skill(1, now)
    end

    local skill_name = SkillRanges.resolve_entity_skill(my_entity, 1) or get_entity_skill_by_slot(my_entity, 1)
    local meta = skill_name and (SKILL_HUD_META[skill_name] or SkillRanges.meta(skill_name))
    local cast_interval = (meta and meta.cooldown and meta.cooldown > 0) and meta.cooldown or 0.5
    skill_cast_gate[1] = now + cast_interval
    start_slot_cooldown(1, cast_interval, now)
    sync_virtual_joystick_slots(my_entity, now)

    local action_dx, action_dy = resolve_quick_cast_aim(my_entity, 1)
    loci.send_action(1, action_dx, action_dy)
end

-- O SDK integra o dash diretamente, sem chamar o handler de caminhada.
-- Corrigimos a origem como posição e projetamos apenas o impulso deste frame.
local function prepare_local_prediction(me, dt)
    if not me or not me.x or not me.y then return end
    follow_server_map(me)
    me.x, me.y = ArenaMap.recover_position(me.x, me.y, me.server_x, me.server_y)
    if MovementSync.is_entity_dashing(me, loci._last_state_tick) and dt > 0 then
        local ticks = dt * loci.get_server_tick_rate()
        local vx, vy = me.server_vx or me.vx or 0, me.server_vy or me.vy or 0
        if ticks > 0 then
            local sx, sy = ArenaMap.project_step(me.x, me.y, vx * ticks, vy * ticks)
            me.vx, me.vy = sx / ticks, sy / ticks
        end
    end
end

function love.update(dt)
    if client_state == "connect_screen" then
        ConnectScreen.update(dt)
        return
    end

    local before = loci.get_my_entity()
    prepare_local_prediction(before, dt)
    local start_x, start_y = before and before.x, before and before.y
    local previous_map = ArenaMap.NAME
    loci.update(dt)

    if loci.get_session_token then
        local token = loci.get_session_token()
        if token and token ~= "" and token ~= last_saved_session_token then
            last_saved_session_token = token
            SessionStore.save_session_token(current_server_ip, current_server_port, current_player_name, token)
            ConnectScreen.set_can_resume(true)
        end
    end

    local my_entity = loci.get_my_entity()
    if client_state == "connecting" then
        if my_entity then
            client_state = "in_game"
            ConnectScreen.set_status("", false, false)
        elseif (get_client_time() - connect_started_at) > CONNECT_TIMEOUT_SEC then
            if loci.disconnect then
                loci.disconnect("Connection timeout")
            end
            client_state = "connect_screen"
            ConnectScreen.set_status(
                string.format("Timeout ao conectar em %s:%d. Verifique IP/Wi-Fi.", current_server_ip, current_server_port),
                true, false
            )
            return
        else
            return
        end
    end

    -- Sincroniza o mapa do servidor antes de input, clamp de entidades e câmera
    follow_server_map(my_entity)
    if my_entity and my_entity.x and my_entity.y then
        -- A reconciliação também pode deixar o colisor sobre o guarda-corpo.
        if my_entity ~= before or ArenaMap.NAME ~= previous_map then
            start_x, start_y = my_entity.server_x, my_entity.server_y
        end
        my_entity.x, my_entity.y = ArenaMap.recover_position(my_entity.x, my_entity.y, start_x, start_y)
    end

    if show_touch_controls then
        virtual_joystick.set_hud_state({
            audio_enabled = AudioSystem.is_enabled(),
            kda_visible = kda_ui.is_visible(),
        })
        for _, hud_ev in ipairs(virtual_joystick.pop_hud_events()) do
            if hud_ev == "kda" then
                kda_ui.toggle()
            elseif hud_ev == "swap_hero" then
                request_swap_hero()
            elseif hud_ev == "toggle_mute" then
                AudioSystem.toggle_mute()
            elseif hud_ev == "disconnect" then
                return_to_connect_screen("Desconectado.", false)
                return
            end
        end
    end

    if my_entity then
        if is_connection_lost then
            is_connection_lost = false
        end
        if connected_status_label ~= "" and connection_status:find("^Reconnecting") then
            connection_status = connected_status_label
        end
        update_movement(my_entity)

        local now = get_client_time()
        sync_virtual_joystick_slots(my_entity, now)

        -- Processar habilidades dos botões virtuais (slots 1 a 4)
        local is_dead = is_entity_dead(my_entity)
        if is_dead then
            clear_keyboard_aim()
        end
        if not is_dead and show_touch_controls then
            local move_dx, move_dy = read_move_input()

            -- Botão 1: ataque básico com mira automática no inimigo mais próximo.
            -- Segurar o botão mantém o personagem atacando (hold-to-cast) no ritmo
            -- do cooldown da skill; cada disparo reavalia o alvo mais próximo.
            -- Fallback de mira: direção de movimento/última direção (facing).
            if virtual_joystick.is_skill_active(1) then
                cast_basic_attack(my_entity, now, true)
            end

            -- Slots 2..4 sem drag-to-aim (ex.: skills instantâneas/self como shield, frost_nova):
            -- disparam imediatamente ao tocar no botão.
            for slot = 2, 4 do
                local s_name = SkillRanges.resolve_entity_skill(my_entity, slot)
                if s_name and not SkillRanges.supports_drag_aim(s_name)
                    and virtual_joystick.is_skill_active(slot)
                    and virtual_joystick.can_trigger_skill(slot, now) then
                    local meta = SKILL_HUD_META[s_name] or SkillRanges.meta(s_name)
                    local cd_dur = (meta and meta.cooldown) or 0.5
                    start_slot_cooldown(slot, cd_dur, now)
                    sync_virtual_joystick_slots(my_entity, now)
                    virtual_joystick.trigger_skill(slot, now)
                    local action_dx, action_dy = resolve_quick_cast_aim(my_entity, slot)
                    send_skill_action(slot, action_dx, action_dy, 1.0)
                end
            end

            -- Slots 2..4 com drag-to-aim: disparam no release (drag-to-aim ou quick-tap com auto-aim)
            local release_events = virtual_joystick.pop_release_events()
            for _, event in ipairs(release_events) do
                local slot = event.skill_id
                local skill_name = SkillRanges.resolve_entity_skill(my_entity, slot)
                if skill_name and slot >= 2 and slot <= 4 and virtual_joystick.can_trigger_skill(slot, now) then
                    -- Não disparar se foi cancelado (arrastou de volta para a zona de cancelamento)
                    if not event.is_cancelled then
                        local meta = SKILL_HUD_META[skill_name] or SkillRanges.meta(skill_name)
                        local cd_dur = (meta and meta.cooldown) or 0.5
                        start_slot_cooldown(slot, cd_dur, now)
                        sync_virtual_joystick_slots(my_entity, now)

                        -- Determinar direção e distância de mira
                        local action_dx, action_dy
                        local dist_ratio = 1.0
                        if event.was_aiming then
                            -- Release-to-cast: usar direção/distância do arrasto e atualizar facing
                            action_dx, action_dy = event.aim_dx, event.aim_dy
                            if SkillRanges.supports_distance_aim(skill_name) then
                                dist_ratio = event.aim_distance or 1.0
                            end
                            procedural_anim.set_facing_vector(my_entity.id, action_dx, action_dy)
                        else
                            -- Quick tap: mira automática no alvo válido mais próximo (inimigo ou aliado, com distância para ground_aoe)
                            action_dx, action_dy, dist_ratio = resolve_quick_cast_aim(my_entity, slot)
                        end

                        send_skill_action(slot, action_dx, action_dy, dist_ratio)
                    end
                end
            end
        else
            -- Se estiver morto, descarta eventos de release para evitar disparo fantasma pós-respawn
            if is_dead and show_touch_controls then
                virtual_joystick.pop_release_events()
            end
        end

        -- Segurar Espaço = ataque básico contínuo com auto-aim (paridade com o botão 1 touch)
        if not is_dead and love.keyboard.isDown("space") then
            cast_basic_attack(my_entity, love.timer.getTime(), false)
        end
    else
        movement_sync:on_entity_missing()
    end

    -- Passagem única de clamp por frame (cobre dash local — cujo ramo no SDK ignora
    -- _prediction_handler — além de extrapolação de remotas em jitter) + animação e câmera.
    local clamped_my_entity = false
    local entities = loci.get_entities()
    for _, ent in ipairs(entities) do
        local is_local = my_entity and (ent.id == my_entity.id)
        if is_local then
            clamped_my_entity = true
        end
        if should_clamp_entity(ent) then
            clamp_entity_to_arena(ent, is_local, is_local)
        end
        local is_moving = false
        local vx = ent.vx or 0
        local vy = ent.vy or 0
        local speed = math.sqrt(vx * vx + vy * vy)
        if speed > 0.05 then
            is_moving = true
        end
        local char_name = ent.character_name or (ent.properties and ent.properties["character_name"]) or ""
        local is_dead = is_entity_dead(ent)
        local p_state = procedural_anim.update_walk(dt, ent.id, is_moving and not is_dead, vx, vy)
        sprite_anim.update(dt, ent.id, {
            character_name = char_name,
            direction = p_state and p_state.direction or "south",
            facing = p_state and p_state.facing or 1,
            is_moving = is_moving,
            speed = speed,
            is_dead = is_dead
        })
    end

    if my_entity then
        -- Alcances autoritativos publicados pelo servidor (indicador de mira e VFX)
        SkillRanges.update(my_entity.get and my_entity:get("skill_ranges", "") or nil)

        if not clamped_my_entity and should_clamp_entity(my_entity) then
            clamp_entity_to_arena(my_entity, true, true)
        end
        -- Direct camera binding eliminates lag jitter between camera and player
        cam_x = my_entity.x * VISUAL_SCALE
        cam_y = my_entity.y * VISUAL_SCALE
        -- Não mostra o vazio além da arte do mapa
        local camera_zoom = get_camera_zoom()
        cam_x = clamp_camera_axis(cam_x, MAP_ORIGIN_X, MAP_SCREEN_W, GAME_WIDTH / camera_zoom)
        cam_y = clamp_camera_axis(cam_y, MAP_ORIGIN_Y, MAP_SCREEN_H, GAME_HEIGHT / camera_zoom)
    end

    -- Efeitos do mapa (caixas, moitas, árvores, terremoto) e relógio do esconderijo
    local entities = loci.get_entities()
    BushStealth.update(dt)
    MapFx.update(dt, entities, my_entity)
    MapQuake.update(dt, entities, my_entity)

    -- Update rejection message timer
    if rejection_timer > 0 then
        rejection_timer = rejection_timer - dt
    end

    -- Update VFX, floating damage numbers, impact particles and screen shake
    VfxSystem.update(dt)
end

function love.resize(w, h)
    GAME_WIDTH, GAME_HEIGHT = compute_virtual_dimensions(w, h, is_mobile_os)
    push:resize(w, h, GAME_WIDTH, GAME_HEIGHT)
    update_viewport_layout(w, h)
end

-- Resolve a direção atual para a qual o personagem está virado (movimento WASD atual ou último facing).
local function resolve_facing_aim_direction(my_entity)
    local move_dx, move_dy = read_move_input()
    local dx, dy = procedural_anim.resolve_cast_direction(my_entity and my_entity.id, move_dx, move_dy, nil, nil)
    local ndx, ndy = normalize_dir(dx, dy, 0.01)
    if ndx then
        return ndx, ndy
    end
    return last_move_dir_x, last_move_dir_y
end

local function cast_ability_in_facing_direction(slot)
    local me = loci.get_my_entity()
    local is_dead = is_entity_dead(me)
    if is_dead then
        print("[Client] Cannot cast - you are dead!")
        return
    end
    if not me then return end

    local skill_name = SkillRanges.resolve_entity_skill(me, slot) or get_entity_skill_by_slot(me, slot)
    if not skill_name then return end

    local aim_dx, aim_dy, dist_ratio = resolve_quick_cast_aim(me, slot)
    local now = get_client_time()
    local meta = SKILL_HUD_META[skill_name] or SkillRanges.meta(skill_name)
    local cd_dur = (meta and meta.cooldown) or 0.5
    local cd = cooldown_slots[slot]
    local is_on_cd = cd and cd.active and (now - cd.start_time) < cd.duration
    if not is_on_cd then
        start_slot_cooldown(slot, cd_dur, now)
        sync_virtual_joystick_slots(me, now)
    end

    send_skill_action(slot, aim_dx, aim_dy, dist_ratio)
end

local LATENCY_PRESETS = { 0, 0.050, 0.100 }
local PACKET_LOSS_PRESETS = { 0, 0.10, 0.25 }

local function cycle_netcode_preset(field, presets)
    if not loci.netcode then return 0 end
    local cur = tonumber(loci.netcode[field]) or 0
    for i, val in ipairs(presets) do
        if math.abs(cur - val) < 1e-4 then
            local next_val = presets[(i % #presets) + 1]
            loci.netcode[field] = next_val
            return next_val
        end
    end
    local next_val = presets[2] or 0
    loci.netcode[field] = next_val
    return next_val
end

function love.keypressed(key)
    if client_state ~= "in_game" then
        ConnectScreen.keypressed(key)
        return
    end

    if key == "f3" then
        show_debug_overlay = not show_debug_overlay
    elseif key == "f4" then
        if loci.export_network_stats_csv then
            local path = loci.export_network_stats_csv()
            if path then
                print("[Client] Telemetria exportada via F4: " .. tostring(path))
            else
                print("[Client] Falha ao exportar telemetria via F4")
            end
        end
    elseif key == "f5" then
        -- Alternar latência simulada por sentido (0ms -> 50ms -> 100ms -> 0ms)
        local next_lat = cycle_netcode_preset("simulate_latency", LATENCY_PRESETS)
        local lat_ms = math.floor(next_lat * 1000 + 0.5)
        print(string.format("[Client] Latência simulada ajustada para: %d ms/sentido (~+%d ms RTT)", lat_ms, lat_ms * 2))
    elseif key == "f6" then
        -- Alternar perda de pacotes simulada (0% -> 10% -> 25% -> 0%)
        local next_loss = cycle_netcode_preset("simulate_packet_loss", PACKET_LOSS_PRESETS)
        print(string.format("[Client] Perda simulada ajustada para: %d%%", math.floor(next_loss * 100 + 0.5)))
    elseif key == "f7" then
        -- Alternar overlay de diagnóstico de colisores (muros/caixas, raios e
        -- divergência predito vs. snapshot), desenhado por cima da arte do mapa
        show_collider_overlay = not show_collider_overlay
        print("[Client] Overlay de colisores: " .. (show_collider_overlay and "ON" or "OFF"))
    elseif key == "c" then
        show_character_sheet = not show_character_sheet
    elseif key == "t" or key == "f1" then
        show_touch_controls = not show_touch_controls
        if not show_touch_controls then
            virtual_joystick.reset()
    clear_keyboard_aim()
        end
    elseif key == "tab" then
        kda_ui.show()
    elseif KEYBOARD_SKILL_KEYS[key] then
        local slot = KEYBOARD_SKILL_KEYS[key]
        local me = loci.get_my_entity()
        local is_dead = is_entity_dead(me)
        if me and not is_dead and (SkillRanges.resolve_entity_skill(me, slot) or get_entity_skill_by_slot(me, slot)) then
            keyboard_aim_slots[slot] = true
        end
    elseif key == "p" then
        -- Troca de personagem provisória (cicla: arya -> warrior -> archer -> mage -> cleric -> enchanter -> arya)
        request_swap_hero()
    elseif key == "m" then
        local enabled = AudioSystem.toggle_mute()
        print("[Audio] Áudio " .. (enabled and "ativado" or "desativado (mudo)"))
    end
end

function love.textinput(text)
    if client_state ~= "in_game" then
        ConnectScreen.textinput(text)
    end
end

function love.keyreleased(key)
    if client_state ~= "in_game" then return end
    if key == "tab" then
        kda_ui.hide()
    elseif KEYBOARD_SKILL_KEYS[key] then
        local slot = KEYBOARD_SKILL_KEYS[key]
        if keyboard_aim_slots[slot] then
            keyboard_aim_slots[slot] = nil
            cast_ability_in_facing_direction(slot)
        end
    end
end

-- Touch handlers para joysticks virtuais e tela de conexão
-- No Love2D 11.x, love.touchpressed/touchmoved já recebem x, y em coordenadas da janela (0..W, 0..H).
function love.touchpressed(id, x, y, dx, dy, pressure)
    if client_state ~= "in_game" then
        local gx, gy = push:toGame(x, y)
        return ConnectScreen.handle_press(gx, gy)
    end
    if not show_touch_controls then return end
    return virtual_joystick.handle_touchpress(id, x, y)
end

function love.touchmoved(id, x, y, dx, dy, pressure)
    if client_state ~= "in_game" or not show_touch_controls then return end
    return virtual_joystick.handle_touchmove(id, x, y)
end

function love.touchreleased(id, x, y, dx, dy, pressure)
    if client_state ~= "in_game" or not show_touch_controls then return end
    return virtual_joystick.handle_touchrelease(id)
end

-- Mouse habilitado na tela de conexão, na barra HUD superior e nos botões virtuais de skill (sem joystick de movimento/mira na arena)
function love.mousepressed(x, y, button, istouch, presses)
    if istouch then return end
    if client_state ~= "in_game" then
        if button == 1 then
            local gx, gy = push:toGame(x, y)
            return ConnectScreen.handle_press(gx, gy)
        end
        return false
    end
    if show_touch_controls then
        return virtual_joystick.handle_ui_mousepressed(x, y, button)
    end
    return false
end

function love.mousemoved(x, y, dx, dy, istouch)
    if istouch or client_state ~= "in_game" or not show_touch_controls then return false end
    return virtual_joystick.handle_ui_mousemoved(x, y)
end

function love.mousereleased(x, y, button, istouch, presses)
    if istouch or client_state ~= "in_game" or not show_touch_controls then return false end
    return virtual_joystick.handle_ui_mousereleased(x, y, button)
end

function love.focus(focused)
    if not focused then
        virtual_joystick.reset()
    clear_keyboard_aim()
        if client_state == "in_game" and loci.send_move then
            loci.send_move(0, 0)
        end
    elseif client_state == "in_game" and is_connection_lost and loci.resume then
        call_sdk_connect(current_server_ip, current_server_port, current_player_name, last_saved_session_token)
    end
end

-- ============================================================================
-- HUD Functions
-- ============================================================================

-- Quebra texto em linhas que caibam em max_w, evitando "|" no início da linha
local function wrap_hud_text(font, text, max_w)
    local lines = {}
    local cur = ""
    for word in tostring(text):gmatch("%S+") do
        local candidate = (cur == "") and word or (cur .. " " .. word)
        if cur ~= "" and font:getWidth(candidate) > max_w then
            lines[#lines + 1] = cur
            cur = word
        else
            cur = candidate
        end
    end
    if cur ~= "" then
        lines[#lines + 1] = cur
    end
    for i = 2, #lines do
        if lines[i]:sub(1, 1) == "|" then
            local prev = lines[i - 1]
            if font:getWidth(prev .. " |") <= max_w then
                lines[i - 1] = prev .. " |"
                lines[i] = lines[i]:gsub("^%s*|%s*", "")
            end
        end
    end
    return lines
end

-- Desenha barra de HP/Mana/Escudo fixa e status de conexão
local function draw_combat_hud(my_entity)
    local prev_font = love.graphics.getFont()
    love.graphics.setFont(font_hud_small)

    local sw, sh = GAME_WIDTH, GAME_HEIGHT

    if my_entity then
        local hp = tonumber(my_entity:get("hp", 100)) or 100
        local max_hp = tonumber(my_entity:get("max_hp", 100)) or 100
        local raw_dead = (my_entity.get and my_entity:get("is_dead"))
            or my_entity.is_dead
            or (my_entity.properties and my_entity.properties["is_dead"])
        local is_dead = raw_dead == true or raw_dead == "true" or raw_dead == 1 or raw_dead == "1"
        local mana = tonumber(my_entity:get("mana", 100)) or 100
        local max_mana = tonumber(my_entity:get("max_mana", 100)) or 100
        local shield = tonumber(my_entity:get("shield", 0)) or 0
        if is_dead then
            hp = 0
            shield = 0
        end

        local bar_width = 216
        local bar_height = 18
        local x = 20 + safe_insets.left
        local y = 20 + safe_insets.top
        local hp_frame = AssetCatalog.hud("hud_hp_bar_frame")
        local mana_frame = AssetCatalog.hud("hud_mana_bar_frame")

        -- Barra de HP
        local hp_pct = math.max(0, math.min(1, max_hp > 0 and (hp / max_hp) or 0))
        love.graphics.setColor(0.16, 0.08, 0.10, 0.85)
        love.graphics.rectangle("fill", x + 3, y + 3, bar_width - 6, bar_height - 6)
        love.graphics.setColor(0.88, 0.22, 0.24, 1)
        love.graphics.rectangle("fill", x + 3, y + 3, (bar_width - 6) * hp_pct, bar_height - 6)
        if hp_frame then
            AssetCatalog.draw_9slice(hp_frame, x, y, bar_width, bar_height, 8, 5, 1, 1, 1, 1)
        end
        love.graphics.setColor(1, 1, 1, 0.90)
        love.graphics.print(string.format("HP: %d/%d", hp, max_hp), x + bar_width + 10, y + 1)

        -- Barra de Escudo (se houver)
        if shield > 0 then
            y = y + 24
            local shield_pct = math.max(0.05, math.min(1, max_hp > 0 and (shield / max_hp) or 1))
            love.graphics.setColor(0.08, 0.12, 0.20, 0.85)
            love.graphics.rectangle("fill", x + 3, y + 3, bar_width - 6, bar_height - 6)
            love.graphics.setColor(0.35, 0.72, 0.98, 1)
            love.graphics.rectangle("fill", x + 3, y + 3, (bar_width - 6) * shield_pct, bar_height - 6)
            if mana_frame then
                AssetCatalog.draw_9slice(mana_frame, x, y, bar_width, bar_height, 7, 5, 0.85, 0.98, 1.0, 1)
            end
            love.graphics.setColor(1, 1, 1, 0.90)
            love.graphics.print(string.format("Escudo: %d", shield), x + bar_width + 10, y + 1)
        end

        -- Barra de Mana
        y = y + 24
        local mana_pct = math.max(0, math.min(1, max_mana > 0 and (mana / max_mana) or 0))
        love.graphics.setColor(0.08, 0.10, 0.20, 0.85)
        love.graphics.rectangle("fill", x + 3, y + 3, bar_width - 6, bar_height - 6)
        love.graphics.setColor(0.20, 0.48, 0.95, 1)
        love.graphics.rectangle("fill", x + 3, y + 3, (bar_width - 6) * mana_pct, bar_height - 6)
        if mana_frame then
            AssetCatalog.draw_9slice(mana_frame, x, y, bar_width, bar_height, 7, 5, 1, 1, 1, 1)
        end
        love.graphics.setColor(1, 1, 1, 0.90)
        love.graphics.print(string.format("Mana: %d/%d", mana, max_mana), x + bar_width + 10, y + 1)
    end

    -- Status de conexão e controles (somente desktop para não sobrepor o joystick no mobile)
    if not is_mobile_os then
        local margin_x = 16
        local margin_y = 12
        local line_height = 18
        local panel_width = math.max(200, math.min(680, sw - 20 - safe_insets.left - safe_insets.right))
        local max_text_w = panel_width - margin_x * 2

        local audio_label = AudioSystem.is_enabled() and "M: Som ON" or "M: Mudo"
        local content_lines = {}
        local entries = {
            { text = "Loci Arena", color = {1, 1, 1, 1} },
            { text = connection_status, color = {0.7, 0.7, 0.85, 1} },
            { text = "WASD: Mover | Espaço/J/K/L: Skills | TAB: Placar | P: Trocar | T: Touch UI | C: Ficha | " .. audio_label, color = {1, 1, 1, 0.75} },
        }
        for _, entry in ipairs(entries) do
            for _, line in ipairs(wrap_hud_text(font_hud_small, entry.text, max_text_w)) do
                content_lines[#content_lines + 1] = { text = line, color = entry.color }
            end
        end

        local panel_height = margin_y * 2 + #content_lines * line_height
        local info_x = 10 + safe_insets.left
        local info_y = sh - panel_height - 8 - safe_insets.bottom

        local panel_frame = AssetCatalog.hud("hud_panel_frame")
        if panel_frame then
            AssetCatalog.draw_9slice(panel_frame, info_x, info_y, panel_width, panel_height, 10, 7, 1, 1, 1, 0.86)
        else
            love.graphics.setColor(0, 0, 0, 0.55)
            love.graphics.rectangle("fill", info_x, info_y, panel_width, panel_height - 4, 6, 6)
        end

        for i, line in ipairs(content_lines) do
            love.graphics.setColor(line.color[1], line.color[2], line.color[3], line.color[4])
            love.graphics.print(line.text, info_x + margin_x, info_y + margin_y + (i - 1) * line_height)
        end
        love.graphics.setColor(1, 1, 1, 1)
    end

    if rejection_timer > 0 then
        love.graphics.setColor(0.95, 0.25, 0.25, 0.95)
        love.graphics.printf(rejection_msg, 0, 65 + safe_insets.top, sw, "center")
    end

    if prev_font then
        love.graphics.setFont(prev_font)
    end
    love.graphics.setColor(1, 1, 1, 1)
end

-- Desenha hotbar de habilidades com cooldown, custo de mana, fúria e CC reais
local function draw_hotbar(my_entity)
    if not my_entity then
        return
    end

    local prev_font = love.graphics.getFont()
    local prev_line_width = love.graphics.getLineWidth and love.graphics.getLineWidth() or 1

    local slot_width = 60
    local slot_height = 60
    local padding = 10
    local start_x = 20 + safe_insets.left
    local start_y = 104 + safe_insets.top

    local current_time = get_client_time()
    local cc_label, cc_remaining = get_active_cc(my_entity)

    if cc_label then
        love.graphics.setFont(font_hud_small)
        local cc_badge_name = (cc_label == "STUN" and "stun")
            or (cc_label == "PARALISIA" and "paralyzed")
            or (cc_label == "DESARME" and "disarm")
            or "slow"
        local cc_badge = AssetCatalog.status_badge(cc_badge_name)
        local text_x = start_x
        if cc_badge then
            AssetCatalog.draw_centered(cc_badge, start_x + 11, start_y - 11, 22, 22, 0, 1, 1, 1, 1)
            text_x = start_x + 26
        end
        if cc_label == "PARALISIA" then
            love.graphics.setColor(0.88, 0.68, 1.0, 1.0)
        else
            love.graphics.setColor(0.95, 0.3, 0.3, 0.95)
        end
        love.graphics.print(string.format("CC ATIVO: %s (%.1fs)", cc_label, cc_remaining), text_x, start_y - 18)
    end

    local fury_value = my_entity:get("fury_active")

    -- Tempo restante da janela de Fúria (fury_until em ticks do servidor -> segundos)
    local fury_cur_tick = tonumber(loci._last_state_tick) or 0
    local fury_tick_rate = (loci.get_server_tick_rate and loci.get_server_tick_rate()) or 30.0
    if fury_tick_rate <= 0 then fury_tick_rate = 30.0 end
    local fury_until_val = tonumber(my_entity:get("fury_until")) or 0
    local fury_active = (fury_value == true or fury_value == "true") and (fury_until_val == 0 or fury_until_val > fury_cur_tick)
    local fury_remaining = (fury_active and fury_until_val > fury_cur_tick)
        and ((fury_until_val - fury_cur_tick) / fury_tick_rate) or 0

    -- Verificar se há aliados no time (espelha server/scripts/default_arena/data/skills/fury_reward.lua)
    local has_allies = false
    local my_team = tostring((my_entity.get and my_entity:get("team")) or my_entity.team or "1")
    local all_entities = (loci.get_entities and loci.get_entities()) or {}
    for _, other in ipairs(all_entities) do
        if other.id ~= my_entity.id then
            local ent_type = (other.get and other:get("entity_type")) or (other.properties and other.properties["entity_type"])
            local is_player = (ent_type == nil) or (string.lower(tostring(ent_type)) == "player")
            if is_player then
                local other_team = (other.get and other:get("team")) or (other.properties and other.properties["team"])
                if other_team ~= nil and tostring(other_team) == my_team then
                    has_allies = true
                    break
                end
            end
        end
    end

    local mana = tonumber(my_entity:get("mana", 0)) or 0
    local raw_skills_list = my_entity.get and my_entity:get("skills_list", "") or ""
    local char_name = string.lower(tostring((my_entity.get and my_entity:get("character_name", "default")) or "default"))

    for _, entry in ipairs(HOTBAR_SLOTS) do
        local slot = entry.slot
        local x = start_x + (slot - 1) * (slot_width + padding)
        local y = start_y

        local skill_name = get_entity_skill_by_slot(my_entity, slot)
        if not skill_name and raw_skills_list == "" and slot == 1 then
            skill_name = (char_name == "mage") and "fireball" or "slash"
        end

        if not skill_name then
            -- Slot não disponível para o herói atual
            love.graphics.setColor(0.10, 0.10, 0.14, 0.55)
            love.graphics.rectangle("fill", x, y, slot_width, slot_height, 4)
            love.graphics.setColor(0.28, 0.28, 0.35, 0.45)
            love.graphics.setLineWidth(1)
            love.graphics.rectangle("line", x, y, slot_width, slot_height, 4)
            love.graphics.setFont(font_hud_small)
            love.graphics.setColor(0.55, 0.55, 0.65, 0.6)
            love.graphics.print("-", x + slot_width / 2 - 3, y + 14)
            love.graphics.print(entry.key, x + 5, y + slot_height - 17)
        else
            local meta = SkillRanges.meta(skill_name) or SKILL_HUD_META[skill_name] or { label = skill_name, cooldown = 0, mana_cost = 0 }
            local cd_remaining = 0
            if cooldown_slots[slot].active then
                local rem = cooldown_slots[slot].duration - (current_time - cooldown_slots[slot].start_time)
                if rem <= 0 then
                    cooldown_slots[slot].active = false
                else
                    cd_remaining = rem
                end
            end

            local is_on_cooldown = cd_remaining > 0
            local no_mana = mana < (meta.mana_cost or 0)
            local is_fury_locked = (skill_name == "fury_reward" and not fury_active and has_allies)

            local panel_frame = AssetCatalog.hud("hud_panel_frame")
            local icon_img = AssetCatalog.skill_icon(skill_name)
            local lock_img = AssetCatalog.hud("skill_btn_locked")

            if panel_frame then
                local fr, fg, fb, fa = 0.85, 0.90, 1.0, 0.92
                if fury_active then
                    fr, fg, fb, fa = 1.0, 0.82, 0.38, 1.0
                elseif cc_label then
                    fr, fg, fb, fa = 1.0, 0.45, 0.45, 0.95
                elseif is_fury_locked then
                    fr, fg, fb, fa = 0.50, 0.50, 0.58, 0.72
                elseif slot == 4 then
                    fr, fg, fb, fa = 1.0, 0.90, 0.55, 0.96
                end
                AssetCatalog.draw_9slice(panel_frame, x, y, slot_width, slot_height, 10, 6, fr, fg, fb, fa)
            else
                -- Fundo do slot
                if cc_label then
                    love.graphics.setColor(0.55, 0.18, 0.18, 0.85)
                elseif is_fury_locked then
                    love.graphics.setColor(0.12, 0.12, 0.16, 0.65)
                elseif is_on_cooldown then
                    love.graphics.setColor(0.25, 0.25, 0.35, 0.85)
                elseif no_mana then
                    love.graphics.setColor(0.25, 0.20, 0.28, 0.85)
                elseif fury_active then
                    love.graphics.setColor(0.80, 0.40, 0.10, 0.85)
                else
                    love.graphics.setColor(0.15, 0.15, 0.22, 0.85)
                end
                love.graphics.rectangle("fill", x, y, slot_width, slot_height, 4)

                -- Borda (destaque dourado enquanto Fúria está ativa)
                if fury_active then
                    love.graphics.setColor(1.0, 0.65, 0.15, 0.95)
                elseif cc_label then
                    love.graphics.setColor(0.95, 0.30, 0.30, 0.90)
                elseif is_fury_locked then
                    love.graphics.setColor(0.32, 0.32, 0.38, 0.55)
                else
                    love.graphics.setColor(0.45, 0.45, 0.55, 0.70)
                end
                love.graphics.setLineWidth(2)
                love.graphics.rectangle("line", x, y, slot_width, slot_height, 4)
            end

            love.graphics.setFont(font_hud_small)
            if icon_img then
                local ir, ig, ib, ia = 1, 1, 1, 1
                if is_on_cooldown or no_mana or is_fury_locked then
                    ir, ig, ib, ia = 0.45, 0.45, 0.52, 0.75
                end
                AssetCatalog.draw_centered(icon_img, x + slot_width / 2, y + 24, 40, 40, 0, ir, ig, ib, ia)

                if is_fury_locked and lock_img then
                    AssetCatalog.draw_centered(lock_img, x + slot_width / 2, y + 24, 24, 24, 0, 1, 1, 1, 0.95)
                end

                local status_txt, sr, sg, sb = nil, 1, 1, 1
                if is_fury_locked then
                    status_txt, sr, sg, sb = "BLOQ.", 0.92, 0.55, 0.55
                elseif is_on_cooldown then
                    status_txt, sr, sg, sb = string.format("%.1fs", cd_remaining), 0.98, 0.88, 0.40
                elseif no_mana then
                    status_txt, sr, sg, sb = "MANA", 0.65, 0.78, 1.0
                elseif fury_active and skill_name == "fury_reward" then
                    status_txt, sr, sg, sb = "PRONTA!", 1.0, 0.95, 0.50
                end
                if status_txt then
                    love.graphics.setColor(0, 0, 0, 0.85)
                    love.graphics.printf(status_txt, x + 1, y + 18, slot_width, "center")
                    love.graphics.setColor(sr, sg, sb, 1)
                    love.graphics.printf(status_txt, x, y + 17, slot_width, "center")
                end
            else
                -- Nome da habilidade e estado (fallback sem ícone)
                local label_alpha = (is_on_cooldown and 0.65) or (is_fury_locked and 0.45) or 0.95
                love.graphics.setColor(1, 1, 1, label_alpha)
                love.graphics.print(meta.label, x + 5, y + 5)

                if is_fury_locked then
                    love.graphics.setColor(0.75, 0.45, 0.45, 0.9)
                    love.graphics.print("BLOQ.", x + 5, y + 20)
                elseif is_on_cooldown then
                    love.graphics.setColor(0.95, 0.85, 0.4, 1)
                    love.graphics.print(string.format("%.1fs", cd_remaining), x + 5, y + 20)
                elseif no_mana then
                    love.graphics.setColor(0.65, 0.75, 1.0, 0.95)
                    love.graphics.print("MANA", x + 5, y + 20)
                elseif fury_active and skill_name == "fury_reward" then
                    love.graphics.setColor(1.0, 0.95, 0.5, 1)
                    love.graphics.print("PRONTA!", x + 5, y + 20)
                end
            end

            -- Pílula regressiva da janela de Fúria no topo do slot (sempre visível, mesmo em cooldown)
            if fury_active and skill_name == "fury_reward" and fury_remaining > 0 then
                local ftxt = string.format("%.1fs", fury_remaining)
                local fw = font_hud_small:getWidth(ftxt) + 12
                local fh = font_hud_small:getHeight() + 4
                local fx = x + (slot_width - fw) / 2
                local fy = y - fh + 4
                love.graphics.setColor(0.14, 0.08, 0.02, 0.92)
                love.graphics.rectangle("fill", fx, fy, fw, fh, 5, 5)
                love.graphics.setColor(1.0, 0.78, 0.25, 0.98)
                love.graphics.setLineWidth(1.5)
                love.graphics.rectangle("line", fx, fy, fw, fh, 5, 5)
                love.graphics.setLineWidth(1)
                love.graphics.setColor(1.0, 0.90, 0.45, 1.0)
                love.graphics.printf(ftxt, fx, fy + 2, fw, "center")
            end

            -- Tecla
            love.graphics.setColor(0, 0, 0, 0.80)
            love.graphics.print(entry.key, x + 6, y + slot_height - 16)
            love.graphics.setColor(0.88, 0.90, 0.98, is_fury_locked and 0.55 or 0.95)
            love.graphics.print(entry.key, x + 5, y + slot_height - 17)
        end
    end

    if prev_font then
        love.graphics.setFont(prev_font)
    end
    love.graphics.setLineWidth(prev_line_width)
    love.graphics.setColor(1, 1, 1, 1)
end

-- Desenha contador regressivo de respawn
local function draw_respawn_timer()
    local prev_font = love.graphics.getFont()
    local sw, sh = GAME_WIDTH, GAME_HEIGHT
    local box_w, box_h = 340, 126
    local bx = (sw - box_w) / 2
    local by = (sh - box_h) / 2

    local remaining = math.max(0, respawn_state.duration - (get_client_time() - respawn_state.start_time))

    local panel_frame = AssetCatalog.hud("hud_panel_frame")
    if panel_frame then
        AssetCatalog.draw_9slice(panel_frame, bx, by, box_w, box_h, 10, 10, 1, 0.80, 0.80, 0.94)
    else
        love.graphics.setColor(0.05, 0.05, 0.08, 0.85)
        love.graphics.rectangle("fill", bx, by, box_w, box_h, 8, 8)
    end

    local defeat_banner = AssetCatalog.hud("banner_defeat")
    if defeat_banner then
        AssetCatalog.draw_centered(defeat_banner, sw / 2, by + 38, 260, 68, 0, 1, 1, 1, 0.95)
    end

    local skull = AssetCatalog.status_badge("dead_skull")
    if skull then
        AssetCatalog.draw_centered(skull, sw / 2 - 66, by + 40, 22, 22, 0, 1, 1, 1, 1)
    end

    love.graphics.setColor(1.0, 0.35, 0.35, 1)
    love.graphics.setFont(font_hud_normal)
    love.graphics.printf("YOU DIED", 0, by + 29, sw, "center")
    love.graphics.setColor(1, 1, 1, 0.95)
    love.graphics.setFont(font_hud_small)
    love.graphics.printf(string.format("Respawn em %.1fs", remaining), 0, by + 84, sw, "center")

    if prev_font then
        love.graphics.setFont(prev_font)
    end
    love.graphics.setColor(1, 1, 1, 1)
end

function love.draw()
    push:start()

    local sw, sh = GAME_WIDTH, GAME_HEIGHT
    if client_state ~= "in_game" then
        ConnectScreen.draw(sw, sh)
        push:finish()
        return
    end

    local center_x = sw / 2
    local center_y = sh / 2
    local camera_zoom = get_camera_zoom()

    -- 1. Arena World Rendering
    love.graphics.push()
    love.graphics.translate(center_x, center_y)

    -- Apply screen shake offset when active (smooth linear damping over duration)
    local shake_offset_x, shake_offset_y = VfxSystem.get_shake_offset()
    local quake_x, quake_y = MapQuake.get_shake()
    love.graphics.translate(shake_offset_x + quake_x, shake_offset_y + quake_y)
    love.graphics.scale(camera_zoom, camera_zoom)
    love.graphics.translate(-cam_x, -cam_y)

    -- Draw background grid & physical collision boundaries
    draw_arena_grid()

    -- Draw transient procedural fallback effects & despawn impact VFX
    VfxSystem.draw_world_effects()

    -- Draw all network entities junto com os objetos do mapa, ordenados pela linha do chão (y)
    local my_entity = loci.get_my_entity()
    local entities = loci.get_entities()
    draw_world_sorted(entities, my_entity)

    -- Copas de árvores, moitas e topos de pilares/lampiões ficam por cima dos personagens
    draw_map_overhead()

    -- Draw aim indicator (touch drag-to-aim OU teclado J/K/L segurado na direção de facing)
    if my_entity then
        local my_is_dead = is_entity_dead(my_entity)
        for slot = 1, 4 do
            local aim_skill = SkillRanges.resolve_entity_skill(my_entity, slot)
            local skill_range_world = aim_skill and SkillRanges.range(aim_skill) or nil
            local touch_aiming = (not my_is_dead) and show_touch_controls and (virtual_joystick.is_aiming(slot) or virtual_joystick.is_skill_cancelled(slot))
            local kb_aiming = (not my_is_dead) and (keyboard_aim_slots[slot] == true)

            if aim_skill and skill_range_world and (touch_aiming or kb_aiming) then
                local aim_dx, aim_dy
                local kb_dist_ratio = 1.0
                local is_cancelled = false
                if touch_aiming then
                    aim_dx, aim_dy = virtual_joystick.get_aim_vector(slot)
                    is_cancelled = virtual_joystick.is_skill_cancelled(slot)
                else
                    aim_dx, aim_dy, kb_dist_ratio = resolve_quick_cast_aim(my_entity, slot, true)
                end

                if math.abs(aim_dx) > 0.01 or math.abs(aim_dy) > 0.01 then
                    -- Origem nos pés da entidade: mesma posição que o servidor usa nas hitboxes
                    local player_x = my_entity.x * VISUAL_SCALE
                    local player_y = my_entity.y * VISUAL_SCALE
                    local max_aim_length = skill_range_world * VISUAL_SCALE
                    local dist_ratio = 1.0
                    if SkillRanges.supports_distance_aim(aim_skill) then
                        dist_ratio = touch_aiming and virtual_joystick.get_aim_distance(slot) or (kb_dist_ratio or 1.0)
                        -- Anel sutil de alcance máximo ao redor do personagem para skills de área no chão
                        if max_aim_length > 0 then
                            love.graphics.setColor(1.0, 1.0, 0.4, is_cancelled and 0.12 or 0.20)
                            love.graphics.setLineWidth(1.5)
                            love.graphics.circle("line", player_x, player_y, max_aim_length)
                        end
                    end
                    local aim_length = max_aim_length * dist_ratio

                    local cr, cg, cb = 1.0, 1.0, 0.3
                    if is_cancelled then
                        cr, cg, cb = 1.0, 0.2, 0.2
                    end

                    -- Segmento (px a partir do jogador) efetivamente coberto pela hitbox real.
                    -- "strike" só acerta nas frações de STRIKE_OFFSETS; "corridor" cobre o
                    -- percurso inteiro com raio de AoE; "cone" cobre um setor angular a partir
                    -- do jogador até `range`; "point" usa o alcance cheio.
                    local aim_shape = SkillRanges.aim_shape(aim_skill)
                    local aoe_px = SkillRanges.aoe(aim_skill, 1) * VISUAL_SCALE -- raio real da AoE
                    local seg_near, seg_far = 0, aim_length
                    if aim_shape == "strike" then
                        local offsets = SkillRanges.strike_offsets(aim_skill)
                        if offsets then
                            seg_near = aim_length * (offsets[1] or 0)
                            seg_far = aim_length * (offsets[#offsets] or 1)
                        end
                    end
                    local is_capsule = (aim_shape == "corridor" or aim_shape == "strike") and aoe_px > 0.5
                    local tip_x = player_x + aim_dx * seg_far
                    local tip_y = player_y + aim_dy * seg_far

                    if aim_shape == "cone" and aim_length > 0 then
                        local half_angle = SkillRanges.half_angle(aim_skill) or math.acos(SkillRanges.cone_dot(aim_skill))
                        local angle = math.atan2(aim_dy, aim_dx)
                        love.graphics.setColor(cr, cg, cb, is_cancelled and 0.16 or 0.24)
                        love.graphics.arc("fill", "pie", player_x, player_y, aim_length, angle - half_angle, angle + half_angle)
                        love.graphics.setLineWidth(2)
                        love.graphics.setColor(cr, cg, cb, is_cancelled and 0.55 or 0.8)
                        love.graphics.arc("line", "pie", player_x, player_y, aim_length, angle - half_angle, angle + half_angle)
                        love.graphics.setColor(cr, cg, cb, is_cancelled and 0.45 or 0.6)
                        love.graphics.line(player_x, player_y, tip_x, tip_y)
                        love.graphics.setLineWidth(1)
                    elseif is_capsule then
                        -- Cápsula limpa (retângulo + semicírculos externos sem sobreposição de alfa)
                        local sx = player_x + aim_dx * seg_near
                        local sy = player_y + aim_dy * seg_near
                        local vec_len = math.sqrt(aim_dx * aim_dx + aim_dy * aim_dy)
                        local ux = vec_len > 0 and (aim_dx / vec_len) or 1
                        local uy = vec_len > 0 and (aim_dy / vec_len) or 0
                        local nx, ny = -uy, ux
                        local angle = math.atan2(uy, ux)

                        love.graphics.setColor(cr, cg, cb, is_cancelled and 0.16 or 0.22)
                        love.graphics.polygon("fill",
                            sx + nx * aoe_px, sy + ny * aoe_px,
                            tip_x + nx * aoe_px, tip_y + ny * aoe_px,
                            tip_x - nx * aoe_px, tip_y - ny * aoe_px,
                            sx - nx * aoe_px, sy - ny * aoe_px
                        )
                        love.graphics.arc("fill", "pie", sx, sy, aoe_px, angle + math.pi * 0.5, angle + math.pi * 1.5)
                        love.graphics.arc("fill", "pie", tip_x, tip_y, aoe_px, angle - math.pi * 0.5, angle + math.pi * 0.5)

                        love.graphics.setLineWidth(2)
                        love.graphics.setColor(cr, cg, cb, is_cancelled and 0.55 or 0.8)
                        love.graphics.line(sx + nx * aoe_px, sy + ny * aoe_px, tip_x + nx * aoe_px, tip_y + ny * aoe_px)
                        love.graphics.line(sx - nx * aoe_px, sy - ny * aoe_px, tip_x - nx * aoe_px, tip_y - ny * aoe_px)
                        love.graphics.arc("line", "open", sx, sy, aoe_px, angle + math.pi * 0.5, angle + math.pi * 1.5)
                        love.graphics.arc("line", "open", tip_x, tip_y, aoe_px, angle - math.pi * 0.5, angle + math.pi * 0.5)

                        love.graphics.setColor(cr, cg, cb, is_cancelled and 0.45 or 0.55)
                        love.graphics.line(sx, sy, tip_x, tip_y)
                        love.graphics.setLineWidth(1)
                    else
                        if seg_far > 0 then
                            -- Linha de mira no chão (vermelho se cancelado, amarelo se aiming)
                            love.graphics.setColor(cr, cg, cb, 0.6)
                            love.graphics.setLineWidth(3)
                            love.graphics.line(player_x, player_y, tip_x, tip_y)
                            love.graphics.setLineWidth(1)
                        end

                        -- Círculo no ponto de impacto (raio real da AoE quando > 0)
                        if aoe_px > 0.5 then
                            love.graphics.setColor(cr, cg, cb, 0.3)
                            love.graphics.circle("fill", tip_x, tip_y, aoe_px)
                            love.graphics.setColor(cr, cg, cb, 0.8)
                            love.graphics.circle("line", tip_x, tip_y, aoe_px)
                        end
                    end

                    -- Pequeno triângulo na direção (apenas para habilidades direcionadas com range > 0)
                    if seg_far > 0 then
                        local arrow_size = 15
                        local angle = math.atan2(aim_dy, aim_dx)
                        love.graphics.setColor(cr, cg, cb, 0.9)
                        love.graphics.polygon("fill",
                            tip_x,
                            tip_y,
                            tip_x - math.cos(angle - 0.4) * arrow_size,
                            tip_y - math.sin(angle - 0.4) * arrow_size,
                            tip_x - math.cos(angle + 0.4) * arrow_size,
                            tip_y - math.sin(angle + 0.4) * arrow_size
                        )
                    end
                    love.graphics.setLineWidth(1)
                end
            end
        end
    end

    -- Draw floating damage numbers (renderizado sobre os personagens)
    VfxSystem.draw_floating_damage()

    -- Overlay de diagnóstico de colisores (F7): por cima da arte do cenário,
    -- dentro da mesma transformação de câmera do mundo
    if show_collider_overlay then
        draw_collider_debug(entities, my_entity)
    end

    love.graphics.pop()

    -- 2. HUD & UI Layer
    draw_combat_hud(my_entity)
    draw_hotbar(my_entity)

    -- 3. Respawn Timer (se morto)
    local raw_is_dead = my_entity and ((my_entity.get and my_entity:get("is_dead")) or my_entity.is_dead or (my_entity.properties and my_entity.properties["is_dead"]))
    local is_dead = raw_is_dead == true or raw_is_dead == "true"
    if is_dead then
        if not respawn_state.active then
            respawn_state.active = true
            respawn_state.start_time = get_client_time()
            respawn_state.duration = RESPAWN_DURATION_SECONDS
            reset_cooldown_slots()
        end
        draw_respawn_timer()
    else
        respawn_state.active = false
    end

    -- 4. KDA UI
    kda_ui.draw(entities, my_entity, sw, sh)

    -- 4. Debug Overlay
    if show_debug_overlay then
        draw_debug(sw, sh)
    end

    -- 4. Character Sheet Overlay (C)
    if show_character_sheet then
        draw_character_sheet(sw, sh, my_entity)
    end

    -- 5. Virtual Joysticks (quando ativos e visíveis)
    if show_touch_controls then
        virtual_joystick.draw()
    end

    -- Aviso do terremoto do botão central
    MapQuake.draw_hud(sw, safe_insets and safe_insets.top or 0)

    -- 6. Banner de Perda de Conexão / Reconexão (ADR 0002)
    if is_connection_lost then
        local banner_w = 340
        local banner_h = 36
        local bx = (sw - banner_w) / 2
        local by = 56 + safe_insets.top
        love.graphics.setColor(0.85, 0.15, 0.15, 0.92)
        love.graphics.rectangle("fill", bx, by, banner_w, banner_h, 6, 6)
        love.graphics.setColor(0.95, 0.35, 0.35, 0.95)
        love.graphics.setLineWidth(1.5)
        love.graphics.rectangle("line", bx, by, banner_w, banner_h, 6, 6)
        love.graphics.setLineWidth(1)
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.printf("Conexão instável / Reconectando...", 0, by + 9, sw, "center")
    end

    push:finish()
end

-- Jogador vivo (não projétil)
local function is_alive_player(ent)
    if not ent or VfxSystem.is_projectile_entity(ent) then return false end
    local et = MapView.prop(ent, "entity_type")
    if et ~= nil and string.lower(tostring(et)) ~= "player" then return false end
    local dead = ent.is_dead or MapView.prop(ent, "is_dead")
    return not (dead == true or dead == "true")
end

-- Arte e efeitos do mapa (src/map_fx.lua, src/map_quake.lua, src/bush_stealth.lua)
map_view_config.is_player = is_alive_player
map_view_config.tick_rate = function()
    return (loci.get_server_tick_rate and loci.get_server_tick_rate()) or 30
end
MapView.init(map_view_config)

function draw_arena_grid()
    -- Vazio além do mapa (normalmente fora da câmera)
    love.graphics.setColor(MAP_VOID_COLOR)
    love.graphics.rectangle("fill", MAP_ORIGIN_X - MAP_VOID_MARGIN, MAP_ORIGIN_Y - MAP_VOID_MARGIN,
        MAP_SCREEN_W + 2 * MAP_VOID_MARGIN, MAP_SCREEN_H + 2 * MAP_VOID_MARGIN)

    love.graphics.setColor(1, 1, 1, 1)
    if not MapFx.draw_ground() then
        love.graphics.setColor(0.10, 0.12, 0.17, 1.0)
        love.graphics.rectangle("fill", MAP_ORIGIN_X, MAP_ORIGIN_Y, MAP_SCREEN_W, MAP_SCREEN_H)
    end
    -- Terremoto do botão central: anel de recarga, avisos e rachaduras no chão
    MapQuake.draw_ground()

    -- Obstáculos físicos só no overlay de debug (a arte já mostra muros e caixas)
    if show_debug_overlay then
        draw_arena_obstacles()
    end
end

-- Desenha objetos do mapa e entidades juntos, pela linha do chão (y). Na mesma linha, o objeto
-- do mapa (k = 0) vem antes da entidade (k = 1); depois vale a ordem original (o).
function draw_world_sorted(entities, my_entity)
    local list = MapQuake.collect(MapFx.collect({}, my_entity))
    local n = #list
    for i, ent in ipairs(entities or {}) do
        n = n + 1
        list[n] = { y = (ent.y or 0) * VISUAL_SCALE, k = 1, o = i, ent = ent }
    end
    table.sort(list, function(a, b)
        if a.y ~= b.y then return a.y < b.y end
        if a.k ~= b.k then return a.k < b.k end
        return a.o < b.o
    end)
    for _, item in ipairs(list) do
        if item.draw then
            item.draw()
        else
            draw_entity(item.ent, my_entity and (item.ent.id == my_entity.id))
        end
    end
    love.graphics.setColor(1, 1, 1, 1)
end

function draw_map_overhead()
    -- Estilhaços, moitas (com balanço), folhas, copas e luz dos lampiões
    MapFx.draw_overhead()
    MapQuake.draw_overhead()
end

function draw_arena_obstacles()
    -- Renderizar obstáculos dinamicamente via SDK (loci.get_obstacles)
    local obstacles = loci.get_obstacles()
    if not obstacles then return end

    for _, obs in ipairs(obstacles) do
        local ox = obs.x * VISUAL_SCALE
        local oy = obs.y * VISUAL_SCALE

        if obs.shape == "circle" then
            local radius = obs.radius * VISUAL_SCALE
            love.graphics.setColor(0.30, 0.40, 0.50, 0.85)
            love.graphics.circle("fill", ox, oy, radius)
            love.graphics.setColor(0.5, 0.6, 0.7, 0.95)
            love.graphics.setLineWidth(2)
            love.graphics.circle("line", ox, oy, radius)
        elseif obs.shape == "aabb" then
            local width = obs.width * VISUAL_SCALE
            local height = obs.height * VISUAL_SCALE
            local half_w = width / 2
            local half_h = height / 2
            local bp = tostring(obs.blueprint or "")
            local is_crate = (bp:find("crate", 1, true) ~= nil) or (obs.collision_type == "destructible")
            if is_crate then
                love.graphics.setColor(0.45, 0.35, 0.25, 0.85)
            else
                love.graphics.setColor(0.25, 0.35, 0.45, 0.85)
            end
            love.graphics.rectangle("fill", ox - half_w, oy - half_h, width, height)
            if is_crate then
                love.graphics.setColor(0.60, 0.50, 0.40, 0.95)
            else
                love.graphics.setColor(0.40, 0.50, 0.60, 0.95)
            end
            love.graphics.setLineWidth(2)
            love.graphics.rectangle("line", ox - half_w, oy - half_h, width, height)
        end
    end
    love.graphics.setLineWidth(1)
end

-- Overlay de colisores do F7 (src/collider_debug.lua): obstáculos replicados,
-- colisor físico e distância de bloqueio dos jogadores e divergência local.
function draw_collider_debug(entities, my_entity)
    ColliderDebug.draw({
        obstacles = (loci.get_obstacles and loci.get_obstacles()) or nil,
        entities = entities,
        my_entity = my_entity,
        scale = VISUAL_SCALE,
        font = font_hud_small,
        is_player = is_alive_player,
        is_projectile = VfxSystem.is_projectile_entity,
    })
end

local TEAM_SHADOW_COLORS = {
    ["1"] = {
        alive = { fill = { 0.15, 0.55, 1.0, 0.40 }, ring = { 0.35, 0.75, 1.0, 0.85 } },
        dead = { fill = { 0.2, 0.5, 0.85, 0.18 }, ring = { 0.35, 0.65, 0.95, 0.35 } },
    },
    ["2"] = {
        alive = { fill = { 1.0, 0.22, 0.22, 0.40 }, ring = { 1.0, 0.45, 0.45, 0.85 } },
        dead = { fill = { 0.85, 0.25, 0.25, 0.18 }, ring = { 0.95, 0.35, 0.35, 0.35 } },
    },
    neutral = {
        alive = { fill = { 0.5, 0.5, 0.5, 0.30 }, ring = { 0.7, 0.7, 0.7, 0.60 } },
        dead = { fill = { 0.5, 0.5, 0.5, 0.15 }, ring = { 0.7, 0.7, 0.7, 0.25 } },
    },
}

local function draw_team_shadow(px, py, rx, ry, team, is_dead)
    -- 1. Sombra base escura para ancoragem e profundidade física no chão da arena
    love.graphics.setColor(0, 0, 0, is_dead and 0.20 or 0.35)
    love.graphics.ellipse("fill", px, py, rx, ry)

    -- 2. Preenchimento translúcido e anel de destaque por time ("1" = Azul, "2" = Vermelho, nil = Neutro)
    local palette = (team and TEAM_SHADOW_COLORS[team]) or TEAM_SHADOW_COLORS.neutral
    local style = is_dead and palette.dead or palette.alive

    love.graphics.setColor(style.fill[1], style.fill[2], style.fill[3], style.fill[4])
    love.graphics.ellipse("fill", px, py, rx, ry)

    love.graphics.setColor(style.ring[1], style.ring[2], style.ring[3], style.ring[4])
    love.graphics.setLineWidth(1.5)
    love.graphics.ellipse("line", px, py, rx, ry)
    love.graphics.setLineWidth(1)
end

function draw_entity(ent, is_me)
    if VfxSystem.is_projectile_entity(ent) then
        VfxSystem.draw_projectile(ent)
        return
    end

    -- Inimigo escondido numa moita: não aparece (nem sombra, barra de vida ou nome)
    if not is_me and BushStealth.is_hidden(ent, loci.get_my_entity()) then
        return
    end
    -- Você e seus aliados dentro da moita ficam meio apagados (sinal de "escondido")
    local body_alpha = BushStealth.in_bush(ent) and 0.6 or 1

    local radius = 2 * VISUAL_SCALE
    local px = ent.x * VISUAL_SCALE
    local py = ent.y * VISUAL_SCALE

    -- Verificar se está morto
    local is_dead = is_entity_dead(ent)

    -- Verificar escudo (precisa ser antes da barra de HP)
    local shield_active = (ent.shield_active == "1" or ent.shield_active == 1) or 
                          (ent.properties and (ent.properties["shield_active"] == "1" or ent.properties["shield_active"] == 1))
    local shield_value = tonumber(ent.shield or (ent.properties and ent.properties["shield"])) or 0

    local char_name = ent.character_name or (ent.properties and ent.properties["character_name"]) or ""

    -- Estado visual e de orientação da entidade (8 direções)
    local anim_state = procedural_anim.get_state(ent.id)
    local ent_dir = anim_state.direction or "south"

    -- Obter frame animado, pivô real nos pés (ox, oy) e altura visual estável (visual_h)
    local img_to_draw, ox, oy, has_8way, visual_h = sprite_anim.get_frame({
        entity_id = ent.id,
        character_name = char_name,
        direction = ent_dir,
        is_dead = is_dead,
        is_moving = anim_state.is_moving
    })

    -- Dimensões visuais do sprite / modelo (ox = w/2, sprite_h = altura útil para HUD/barra de HP)
    local sprite_w = ox and (ox * 2) or SPRITE_BASE_SIZE
    local sprite_h = visual_h or oy or SPRITE_BASE_SIZE

    -- Normalização de arte (`asset_scale`) + escala autoritativa de gameplay (`size_scale`, `body_radius`)
    local asset_scale = sprite_anim.get_asset_scale(char_name)
    local size_scale = EntityScale.get_size_scale(ent)
    local body_radius = EntityScale.get_body_radius(ent)
    local scale_metrics = EntityScale.compute_render_metrics({
        sprite_scale = SPRITE_SCALE,
        visual_scale = VISUAL_SCALE,
        sprite_h = sprite_h,
        has_sprite = img_to_draw ~= nil,
        asset_scale = asset_scale,
        size_scale = size_scale,
        body_radius = body_radius,
    })
    local draw_scale = scale_metrics.sprite_draw_scale
    local scale = scale_metrics.gameplay_scale

    -- Sombra dos pés proporcional ao raio de bodyblock ancorada na base (px, py)
    local shadow_radius_x = scale_metrics.shadow_radius_x
    local shadow_radius_y = scale_metrics.shadow_radius_y
    local raw_team = ent.team or (ent.properties and ent.properties["team"])
    local team = raw_team ~= nil and tostring(raw_team) or nil
    draw_team_shadow(px, py, shadow_radius_x, shadow_radius_y, team, is_dead)

    local cur_tick = tonumber(loci._last_state_tick) or 0
    local function is_tick_active(val)
        return val > 0 and (cur_tick == 0 or val > cur_tick)
    end
    local paralyzed_until = get_entity_prop_number(ent, "paralyzed_until")
    local invulnerable_until = get_entity_prop_number(ent, "invulnerable_until")
    local fury_until = get_entity_prop_number(ent, "fury_until")
    local fury_val = ent.fury_active or (ent.properties and ent.properties["fury_active"])
    local is_paralyzed = (not is_dead) and is_tick_active(paralyzed_until)
    local is_invulnerable = (not is_dead) and is_tick_active(invulnerable_until)
    local is_fury_active = (not is_dead)
        and (fury_val == true or fury_val == "true")
        and (fury_until == 0 or is_tick_active(fury_until))

    -- Auras no chão (antes do sprite): invulnerabilidade dourada, paralisia roxa e Fúria
    if is_invulnerable or is_paralyzed or is_fury_active then
        local pulse = 0.5 + 0.5 * math.sin(get_client_time() * 8)
        if is_invulnerable then
            local inv_rx = (21 + pulse * 3) * scale
            local inv_ry = (8.0 + pulse * 1.3) * scale
            love.graphics.setColor(1.0, 0.82, 0.25, 0.16 + pulse * 0.10)
            love.graphics.ellipse("fill", px, py, inv_rx, inv_ry)
            love.graphics.setLineWidth(2.5)
            love.graphics.setColor(1.0, 0.88, 0.35, 0.78 + pulse * 0.20)
            love.graphics.ellipse("line", px, py, inv_rx, inv_ry)
            love.graphics.setLineWidth(1)
        end
        if is_paralyzed then
            local halo_rx = (17 + pulse * 3) * scale
            local halo_ry = (6.5 + pulse * 1.2) * scale
            love.graphics.setColor(0.55, 0.25, 0.90, 0.22 + pulse * 0.12)
            love.graphics.ellipse("fill", px, py, halo_rx, halo_ry)
            love.graphics.setLineWidth(2.5)
            love.graphics.setColor(0.82, 0.55, 1.0, 0.70 + pulse * 0.25)
            love.graphics.ellipse("line", px, py, halo_rx, halo_ry)
            love.graphics.setLineWidth(1)
        elseif is_fury_active then
            local fury_rx = (16 + pulse * 2.5) * scale
            local fury_ry = (6.0 + pulse * 1.0) * scale
            love.graphics.setColor(1.0, 0.45, 0.10, 0.18 + pulse * 0.12)
            love.graphics.ellipse("fill", px, py, fury_rx, fury_ry)
            love.graphics.setLineWidth(2)
            love.graphics.setColor(1.0, 0.68, 0.18, 0.72 + pulse * 0.22)
            love.graphics.ellipse("line", px, py, fury_rx, fury_ry)
            love.graphics.setLineWidth(1)
        end
    end

    -- Aura persistente de escudo ao redor do personagem protegido (plano do chão 3/4)
    if not is_dead and shield_active and shield_value > 0 then
        VfxSystem.draw_entity_shield_aura(px, py - 10 * size_scale, math.max(76 * size_scale, sprite_h * draw_scale * 1.25), char_name)
    end

    -- Pivô nos pés (base central inferior: ox = w/2, oy = h)
    ox = ox or (sprite_w / 2)
    oy = oy or sprite_h

    local draw_x = px
    local draw_y = py -- Posição sólida e alinhada à grade de pixels (sem bobbing procedural)

    if img_to_draw then
        if is_dead then
            love.graphics.setColor(0.5, 0.5, 0.5, 0.75)
        else
            love.graphics.setColor(1, 1, 1, body_alpha)
        end

        -- Para imagem única sem rotações, espelha via facing; para 8 direções do Pixelab, desenha direto sem distorção
        local scale_x = draw_scale
        if not has_8way then
            scale_x = draw_scale * (anim_state.facing or 1)
        end

        love.graphics.draw(
            img_to_draw,
            draw_x,
            draw_y,
            0, -- Sem rotação/tilt (preserva nitidez e grade de pixels)
            scale_x,
            draw_scale,
            ox, oy
        )
    else
        -- Renderizar placeholder padronizado de 32x32 com cor por arquétipo e indicador de facing
        local ph = get_placeholder_for_entity(ent, is_me, is_dead)
        love.graphics.setColor(1, 1, 1, body_alpha)
        love.graphics.draw(
            ph,
            draw_x,
            draw_y,
            0, -- Sem rotação/tilt
            draw_scale * (anim_state.facing or 1),
            draw_scale,
            ox, oy
        )
    end

    -- Se morto e sem animação própria de morte, desenhar X procedural centrado no corpo
    if is_dead and not sprite_anim.has_state(char_name, "death") then
        local cy = py - scale_metrics.trunk_offset_y
        local cross_size = 12 * scale
        love.graphics.setColor(1, 0, 0, 0.85)
        love.graphics.setLineWidth(3)
        love.graphics.line(px - cross_size, cy - cross_size, px + cross_size, cy + cross_size)
        love.graphics.line(px + cross_size, cy - cross_size, px - cross_size, cy + cross_size)
    end

    -- Barra de HP posicionada acima da cabeça (top_y = py - sprite_h * SPRITE_SCALE * asset_scale * size_scale)
    local hp = tonumber(ent.hp or (ent.properties and ent.properties["hp"]) or 100) or 100
    local max_hp = tonumber(ent.max_hp or (ent.properties and ent.properties["max_hp"]) or 100) or 100
    if is_dead then hp = 0 end
    local bar_w = 44
    local bar_h = 5
    local bar_x = px - bar_w / 2
    local top_y = py - scale_metrics.hp_bar_top_offset
    local bar_y = top_y - 14

    love.graphics.setColor(0, 0, 0, 0.7)
    love.graphics.rectangle("fill", bar_x, bar_y, bar_w, bar_h)
    
    -- Barra de HP (verde normal)
    love.graphics.setColor(0.2, 0.9, 0.3, 1)
    love.graphics.rectangle("fill", bar_x, bar_y, bar_w * (math.max(0, math.min(1, hp / max_hp))), bar_h)

    -- Barra de Escudo sobreposta (azul ciano com borda de destaque)
    if not is_dead and shield_active and shield_value > 0 then
        local shield_ratio = math.max(0, math.min(1, shield_value / max_hp))
        love.graphics.setColor(0.2, 0.7, 1.0, 0.85)
        love.graphics.rectangle("fill", bar_x, bar_y, bar_w * shield_ratio, bar_h)
        love.graphics.setColor(0.4, 0.85, 1.0, 0.9)
        love.graphics.setLineWidth(1)
        love.graphics.rectangle("line", bar_x - 1, bar_y - 1, bar_w + 2, bar_h + 2)
    end

    -- Player label
    love.graphics.setColor(1, 1, 1, 0.95)
    local label = PlayerName.resolve(ent)
    if is_dead then
        label = label .. " (DEAD)"
    end
    local font = love.graphics.getFont()
    local tw = font:getWidth(label)
    local label_y = bar_y - 14
    love.graphics.print(label, px - tw / 2, label_y)

    -- Status effects (Badges V2: Stun / Paralisia / Desarme / Slow / Frágil / Escudo / Velocidade / Fúria / Morto)
    local stunned_until = tonumber(ent.stunned_until or (ent.properties and ent.properties["stunned_until"])) or 0
    local disarmed_until = tonumber(ent.disarmed_until or (ent.properties and ent.properties["disarmed_until"])) or 0
    local slowed_until = tonumber(ent.slowed_until or (ent.properties and ent.properties["slowed_until"])) or 0
    local speed_boost_until = tonumber(ent.speed_boost_until or (ent.properties and ent.properties["speed_boost_until"])) or 0
    local fragile_val = tostring(ent.fragile or (ent.properties and ent.properties["fragile"]) or "0")

    if is_dead then
        local skull = AssetCatalog.status_badge("dead_skull")
        if skull then
            AssetCatalog.draw_centered(skull, px, label_y - 14, 20, 20, 0, 1, 1, 1, 0.95)
        end
    else
        local active_badges = {}
        if is_tick_active(stunned_until) then active_badges[#active_badges + 1] = "stun" end
        if is_tick_active(disarmed_until) then active_badges[#active_badges + 1] = "disarm" end
        if is_tick_active(slowed_until) then active_badges[#active_badges + 1] = "slow" end
        if fragile_val == "1" then active_badges[#active_badges + 1] = "fragile" end
        if shield_active and shield_value > 0 then active_badges[#active_badges + 1] = "shield_buff" end
        if is_tick_active(speed_boost_until) then active_badges[#active_badges + 1] = "speed_boost" end
        if is_fury_active then active_badges[#active_badges + 1] = "fury_passive" end

        local status_y = label_y - 16
        local drew_any_badge = false
        if #active_badges > 0 and AssetCatalog.is_available() then
            local badge_imgs = {}
            for _, bname in ipairs(active_badges) do
                local bimg = AssetCatalog.status_badge(bname)
                if bimg then
                    badge_imgs[#badge_imgs + 1] = bimg
                end
            end
            if #badge_imgs > 0 then
                local badge_size = 24
                local gap = 5
                local total_w = (#badge_imgs * badge_size) + ((#badge_imgs - 1) * gap)
                local start_bx = px - (total_w / 2) + (badge_size / 2)
                for idx, bimg in ipairs(badge_imgs) do
                    if AssetCatalog.draw_centered(bimg, start_bx + (idx - 1) * (badge_size + gap), status_y, badge_size, badge_size, 0, 1, 1, 1, 0.96) then
                        drew_any_badge = true
                    end
                end
            end
        end
        local text_y = label_y - 14
        local drew_primary_cc = false
        if not drew_any_badge then
            if is_tick_active(stunned_until) then
                love.graphics.setColor(1.0, 0.9, 0.2, 0.95)
                local txt = "* STUNNED *"
                local tw_s = font:getWidth(txt)
                love.graphics.print(txt, px - tw_s / 2, text_y)
                drew_primary_cc = true
            elseif is_tick_active(disarmed_until) then
                love.graphics.setColor(1.0, 0.4, 0.4, 0.95)
                local txt = "[DESARMADA]"
                local tw_d = font:getWidth(txt)
                love.graphics.print(txt, px - tw_d / 2, text_y)
                drew_primary_cc = true
            elseif is_tick_active(slowed_until) then
                love.graphics.setColor(0.35, 0.85, 1.0, 0.95)
                local txt = "* SLOW *"
                local tw_sl = font:getWidth(txt)
                love.graphics.print(txt, px - tw_sl / 2, text_y)
                drew_primary_cc = true
            end
        end
        if is_paralyzed then
            local pill_font = font_hud_small or font
            love.graphics.setFont(pill_font)
            local para_badge = AssetCatalog.is_available() and AssetCatalog.status_badge("paralyzed") or nil
            local label_core = is_invulnerable and "PARALISIA • IMUNE" or "PARALISIA"
            local txt = para_badge and label_core or ("* " .. label_core .. " *")
            local icon_size = para_badge and 22 or 0
            local icon_gap = para_badge and 6 or 0
            local tw_p = pill_font:getWidth(txt)
            local th_p = pill_font:getHeight()
            local pad_x = 9
            local pill_h = math.max(26, th_p + 10)
            local pill_w = icon_size + icon_gap + tw_p + pad_x * 2
            local pill_cy
            if drew_any_badge then
                pill_cy = status_y - 12 - (pill_h / 2) - 4
            elseif drew_primary_cc then
                pill_cy = text_y - (pill_h / 2) - 6
            else
                pill_cy = label_y - (pill_h / 2) - 6
            end
            local pill_x = px - pill_w / 2
            local pill_y = pill_cy - pill_h / 2
            love.graphics.setColor(0.12, 0.05, 0.22, 0.90)
            love.graphics.rectangle("fill", pill_x, pill_y, pill_w, pill_h, 6, 6)
            love.graphics.setLineWidth(2)
            if is_invulnerable then
                love.graphics.setColor(1.0, 0.86, 0.35, 0.98)
            else
                love.graphics.setColor(0.84, 0.60, 1.0, 0.95)
            end
            love.graphics.rectangle("line", pill_x, pill_y, pill_w, pill_h, 6, 6)
            love.graphics.setLineWidth(1)
            if para_badge then
                AssetCatalog.draw_centered(para_badge, pill_x + pad_x + icon_size / 2, pill_cy, icon_size, icon_size, 0, 1, 1, 1, 1.0)
            end
            love.graphics.setColor(0.95, 0.85, 1.0, 1.0)
            love.graphics.print(txt, pill_x + pad_x + icon_size + icon_gap, pill_cy - th_p / 2)
            love.graphics.setFont(font)
        end
    end
    love.graphics.setColor(1, 1, 1, 1)
end

function draw_debug(sw, sh)
    local box_w = 275
    local box_h = 276
    local box_x = sw - (box_w + 10) - safe_insets.right
    local box_y = 10 + safe_insets.top
    love.graphics.setColor(0, 0, 0, 0.80)
    love.graphics.rectangle("fill", box_x, box_y, box_w, box_h, 6, 6)
    love.graphics.setColor(0.2, 0.8, 0.4, 0.85)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", box_x, box_y, box_w, box_h, 6, 6)

    local ent_count = #loci.get_entities()
    local me = loci.get_my_entity()

    -- Métricas de Telemetria do SDK (Zero-GC, Card #70)
    local net_stats = (loci.get_network_stats and loci.get_network_stats()) or nil
    local rtt_available = (not net_stats) or (net_stats.rtt_available ~= false)
    local ping = (loci.get_ping and loci.get_ping()) or 0
    local jitter = (loci.get_jitter and loci.get_jitter()) or 0
    local loss = (loci.get_packet_loss and loci.get_packet_loss()) or 0
    local measured_hz = (loci.get_tick_hz and loci.get_tick_hz()) or 0
    local tick_hz = (measured_hz > 0 and measured_hz) or (loci.get_server_tick_rate and loci.get_server_tick_rate()) or 30
    local interp_delay = net_stats and tonumber(net_stats.interpolation_delay) or nil

    local lx = box_x + 10
    local cur_y = box_y + 10

    love.graphics.setColor(0.4, 1.0, 0.5, 1)
    love.graphics.print(string.format("FPS: %d", love.timer.getFPS()), lx, cur_y); cur_y = cur_y + 18
    love.graphics.print(string.format("Sequence: %s", tostring(loci._sequence_id or 0)), lx, cur_y); cur_y = cur_y + 18
    love.graphics.print(string.format("Entities: %d", ent_count), lx, cur_y); cur_y = cur_y + 18
    if me then
        love.graphics.print(string.format("Pos: (%.1f, %.1f)", me.x, me.y), lx, cur_y); cur_y = cur_y + 18
    end
    love.graphics.print(string.format("Touch UI: %s [T]", show_touch_controls and "ON" or "OFF"), lx, cur_y); cur_y = cur_y + 18

    -- Seção de Telemetria de Rede (RFC 3550 & ADR 0002)
    cur_y = cur_y + 4
    love.graphics.setColor(0.3, 0.85, 1.0, 1)
    if rtt_available then
        love.graphics.print(string.format("Ping: %d ms", math.floor(ping + 0.5)), lx, cur_y); cur_y = cur_y + 18
        love.graphics.print(string.format("Jitter: %.1f ms", jitter), lx, cur_y); cur_y = cur_y + 18
    else
        love.graphics.print("Ping: --", lx, cur_y); cur_y = cur_y + 18
        love.graphics.print("Jitter: --", lx, cur_y); cur_y = cur_y + 18
    end
    love.graphics.print(string.format("Loss: %.1f%%", loss), lx, cur_y); cur_y = cur_y + 18
    love.graphics.print(string.format("Tick Rate: %.1f Hz", tick_hz), lx, cur_y); cur_y = cur_y + 18
    if interp_delay then
        love.graphics.print(string.format("Interp: %d ms", math.floor(interp_delay * 1000 + 0.5)), lx, cur_y); cur_y = cur_y + 18
    end

    -- Atalhos de Diagnóstico
    cur_y = cur_y + 4
    love.graphics.setColor(0.85, 0.85, 0.4, 1)
    local sim_lat = (loci.netcode and loci.netcode.simulate_latency) or 0
    local sim_loss = (loci.netcode and loci.netcode.simulate_packet_loss) or 0
    if sim_lat > 0 or sim_loss > 0 then
        local lat_ms = math.floor(sim_lat * 1000 + 0.5)
        love.graphics.print(string.format("Sim: %dms/way (+%dms RTT) | %d%%", lat_ms, lat_ms * 2, math.floor(sim_loss * 100 + 0.5)), lx, cur_y); cur_y = cur_y + 18
    else
        love.graphics.print("Sim: OFF [F5:Lat F6:Loss]", lx, cur_y); cur_y = cur_y + 18
    end
    love.graphics.setColor(0.7, 0.7, 0.7, 1)
    love.graphics.print("Export CSV: [F4]", lx, cur_y)
end

function draw_character_sheet(sw, sh, my_entity)
    if not my_entity then return end

    local x = 10 + safe_insets.left
    local y = 75 + safe_insets.top
    local w = 330
    local h = 355

    -- Background panel (9-slice pixel art ou fallback)
    local panel_frame = AssetCatalog.hud("hud_panel_frame")
    if panel_frame then
        AssetCatalog.draw_9slice(panel_frame, x, y, w, h, 10, 10, 1, 1, 1, 0.95)
    else
        love.graphics.setColor(0.07, 0.09, 0.14, 0.92)
        love.graphics.rectangle("fill", x, y, w, h, 8, 8)

        -- Border
        love.graphics.setColor(0.28, 0.45, 0.72, 0.8)
        love.graphics.setLineWidth(1.5)
        love.graphics.rectangle("line", x, y, w, h, 8, 8)
    end

    -- Header bar
    love.graphics.setColor(0.14, 0.19, 0.28, 0.95)
    love.graphics.rectangle("fill", x + 1, y + 1, w - 2, 32, 7, 7)

    love.graphics.setColor(1.0, 0.85, 0.35, 1.0)
    local name = tostring(my_entity:get("character_name", my_entity.name or "Herói"))
    local role = string.upper(tostring(my_entity:get("role", "FIGHTER")))
    love.graphics.print(string.format("%s [%s]", name, role), x + 14, y + 9)

    love.graphics.setColor(0.65, 0.75, 0.9, 0.8)
    love.graphics.print("[C] Fechar", x + w - 75, y + 9)

    -- Atributos da entidade
    local hp = tonumber(my_entity:get("hp", 100)) or 100
    local max_hp = tonumber(my_entity:get("max_hp", 100)) or 100
    local raw_dead = (my_entity.get and my_entity:get("is_dead"))
        or my_entity.is_dead
        or (my_entity.properties and my_entity.properties["is_dead"])
    if raw_dead == true or raw_dead == "true" or raw_dead == 1 or raw_dead == "1" then
        hp = 0
    end
    local mana = tonumber(my_entity:get("mana", 100)) or 100
    local max_mana = tonumber(my_entity:get("max_mana", 100)) or 100
    local phys_def = tonumber(my_entity:get("phys_def", 0)) or 0
    local mag_def = tonumber(my_entity:get("mag_def", 0)) or 0
    local move_speed = tonumber(my_entity:get("move_speed", 2.0)) or 2.0
    local hp_regen = tonumber(my_entity:get("hp_regen", 0)) or 0
    local mana_regen = tonumber(my_entity:get("mana_regen", 0)) or 0
    local fragile = tostring(my_entity:get("fragile", "0")) == "1"
    local skills_list = tostring(my_entity:get("skills_list", "-"))

    local cur_y = y + 44

    -- Barra de Vida (HP)
    local hp_frame = AssetCatalog.hud("hud_hp_bar_frame")
    local mana_frame = AssetCatalog.hud("hud_mana_bar_frame")
    love.graphics.setColor(0.85, 0.9, 0.95, 1)
    love.graphics.print(string.format("Vida: %d / %d", hp, max_hp), x + 14, cur_y)
    cur_y = cur_y + 16
    local hp_pct = math.max(0, math.min(1, max_hp > 0 and (hp / max_hp) or 0))
    love.graphics.setColor(0.12, 0.14, 0.18, 1)
    love.graphics.rectangle("fill", x + 16, cur_y + 2, w - 32, 12, 3, 3)
    love.graphics.setColor(0.2, 0.85, 0.35, 1)
    love.graphics.rectangle("fill", x + 16, cur_y + 2, (w - 32) * hp_pct, 12, 3, 3)
    if hp_frame then
        AssetCatalog.draw_9slice(hp_frame, x + 14, cur_y, w - 28, 16, 8, 5, 1, 1, 1, 1)
    end
    cur_y = cur_y + 22

    -- Barra de Mana
    love.graphics.setColor(0.85, 0.9, 0.95, 1)
    love.graphics.print(string.format("Mana: %d / %d", mana, max_mana), x + 14, cur_y)
    cur_y = cur_y + 16
    local mana_pct = math.max(0, math.min(1, max_mana > 0 and (mana / max_mana) or 0))
    love.graphics.setColor(0.12, 0.14, 0.18, 1)
    love.graphics.rectangle("fill", x + 16, cur_y + 2, w - 32, 12, 3, 3)
    love.graphics.setColor(0.25, 0.60, 0.95, 1)
    love.graphics.rectangle("fill", x + 16, cur_y + 2, (w - 32) * mana_pct, 12, 3, 3)
    if mana_frame then
        AssetCatalog.draw_9slice(mana_frame, x + 14, cur_y, w - 28, 16, 7, 5, 1, 1, 1, 1)
    end
    cur_y = cur_y + 24

    -- Linha separadora
    love.graphics.setColor(0.25, 0.32, 0.45, 0.6)
    love.graphics.line(x + 14, cur_y, x + w - 14, cur_y)
    cur_y = cur_y + 10

    -- Mitigações e Defesas
    local phys_mit = (phys_def / (phys_def + 100)) * 100
    local mag_mit = (mag_def / (mag_def + 100)) * 100

    love.graphics.setColor(0.9, 0.7, 0.4, 1)
    love.graphics.print("Defesa Física:", x + 14, cur_y)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("%d (%.1f%% mitig.)", phys_def, phys_mit), x + 135, cur_y)
    cur_y = cur_y + 20

    love.graphics.setColor(0.6, 0.8, 1.0, 1)
    love.graphics.print("Defesa Mágica:", x + 14, cur_y)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("%d (%.1f%% mitig.)", mag_def, mag_mit), x + 135, cur_y)
    cur_y = cur_y + 20

    love.graphics.setColor(0.7, 0.9, 0.7, 1)
    love.graphics.print("Velocidade:", x + 14, cur_y)
    local cur_tick = tonumber(loci._last_state_tick) or 0
    local slowed_until = tonumber(my_entity:get("slowed_until", 0)) or 0
    local slow_mult = tonumber(my_entity:get("slow_multiplier", 1.0)) or 1.0
    if slowed_until > cur_tick and slow_mult < 1.0 then
        love.graphics.setColor(0.35, 0.85, 1.0, 1)
        love.graphics.print(string.format("%.1f px/tick (SLOW %d%%)", move_speed * slow_mult, math.floor((1.0 - slow_mult) * 100 + 0.5)), x + 135, cur_y)
    else
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.print(string.format("%.1f px/tick", move_speed), x + 135, cur_y)
    end
    cur_y = cur_y + 20

    love.graphics.setColor(0.8, 0.85, 0.95, 1)
    love.graphics.print("Regeneração:", x + 14, cur_y)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.print(string.format("+%d HP/s | +%d MP/s", hp_regen, mana_regen), x + 135, cur_y)
    cur_y = cur_y + 20

    -- Habilidades equipadas (+ ícones V2)
    love.graphics.setColor(1.0, 0.85, 0.35, 1)
    love.graphics.print("Habilidades:", x + 14, cur_y)
    local icon_x = x + 110
    local drew_any_icon = false
    for slot = 1, 4 do
        local sk = SkillRanges.resolve_entity_skill(my_entity, slot)
        local sk_icon = sk and AssetCatalog.skill_icon(sk) or nil
        if sk_icon then
            AssetCatalog.draw_centered(sk_icon, icon_x + (slot - 1) * 28, cur_y + 7, 24, 24, 0, 1, 1, 1, 1)
            drew_any_icon = true
        end
    end
    if not drew_any_icon then
        love.graphics.setColor(0.9, 0.9, 0.9, 1)
        love.graphics.print(skills_list, x + 110, cur_y)
    end
    cur_y = cur_y + 26

    -- Status de combate
    if fragile then
        love.graphics.setColor(0.95, 0.25, 0.25, 0.95)
        love.graphics.print("STATUS: FRÁGIL (+30% dano)", x + 14, cur_y)
    else
        love.graphics.setColor(0.4, 0.85, 0.5, 0.9)
        love.graphics.print("STATUS: NORMAL", x + 14, cur_y)
    end
end

function love.quit()
    print("[Client] Closing connection...")
    AudioSystem.stop_bgm()
    if loci.quit then
        loci.quit()
    end
    loci.disconnect("Client exiting")
    return false
end
