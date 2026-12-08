-- Terremoto do botão central: visual no cliente. O servidor decide tudo e manda os tempos
-- (server/.../systems/map_quake.lua, propriedades map_quake e map_fissures); aqui não há
-- nenhuma duração copiada do servidor.
--
--   * Botão: pedra com runa no disco do meio da ponte. Runa ciano pulsando = pronto; ao ser
--     golpeado afunda e a runa fica laranja; na recarga fica apagado e um anel de pontinhos em
--     volta do disco vai acendendo até ficar pronto de novo.
--   * Aviso: ronco crescente (tela treme de leve), poeira caindo, faixa no topo com contagem.
--   * Tremor: tela sempre tremendo um pouco; a cada tremor forte a tela dá um solavanco e levanta
--     poeira no pé de cada jogador (é quando todos tropeçam).
--   * Fendas: anel tracejado laranja no chão + rachadura que cresce durante o aviso; depois
--     explodem com clarão, pedras voando e poeira, e a rachadura fica brilhando e esfria.
--
-- Tudo em pixels do mapa com a paleta do Mata-mata, desenhado em blocos de 1 px do mapa.

local BushStealth = require("src.bush_stealth")
local PAL = require("src.map.palette")
local View = require("src.map.view")

local MapQuake = {}

local PHASE = { READY = "r", WARNING = "w", QUAKE = "q", COOLDOWN = "c" }

local BUTTON_W, BUTTON_H = 24, 18      -- px da pedra do botão
local RING_MARKS, RING_RADIUS = 30, 37 -- anel de recarga em volta do disco (px)
local GLOW_R, SMALL_GLOW_R = 26, 12    -- px dos clarões
local HUD_FONT_SIZE, HUD_TOP = 26, 64
local CRACK_LIFE = 4.0                 -- s que a rachadura fica no chão depois de explodir
local CRACK_HOT = 2.5                  -- s brilhando antes de esfriar
local NEAR_EXPLOSION_PX = 70           -- explosão perto de mim sacode mais
local PRESS_FLASH, READY_FLASH = 0.4, 0.6
local SHAKE_WAVE, SHAKE_NEAR, SHAKE_FAR = 5, 3, 1.5
local GRAVITY = 220
local NEIGHBORS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

local sx, sy, px_rect, rnd, pick = View.sx, View.sy, View.px_rect, View.random, View.pick

local T = 0
local st = {
    raw = nil, fraw = nil,
    phase = PHASE.READY, seq = 0, phase_end = 0, phase_total = 0, waves = 0,
    press_flash = 0, ready_flash = 0, me_px = nil, me_py = nil,
}
local fissures = {}
local rocks, dust, sparks, flashes = {}, {}, {}, {}
local shake_amp, shake_kick = 0, 0
local img = {}

-- ------------------------------------------------------------------ arte gerada em código

-- Contorno preto de 1 px em volta dos pixels pintados.
local function outline(d, w, h)
    local src = love.image.newImageData(w, h)
    src:paste(d, 0, 0, 0, 0, w, h)
    local function filled(x, y)
        if x < 0 or y < 0 or x >= w or y >= h then return false end
        local _, _, _, a = src:getPixel(x, y)
        return a > 0
    end
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            if not filled(x, y) then
                for _, o in ipairs(NEIGHBORS) do
                    if filled(x + o[1], y + o[2]) then
                        View.put(d, x, y, PAL.OUT)
                        break
                    end
                end
            end
        end
    end
end

-- Pedra do botão: tampo oval claro, lateral escura, contorno preto. sunk = afundado.
-- Devolve a imagem e a linha do centro do tampo (para posicionar a runa).
local function button_image(sunk)
    local side = sunk and 2 or 5
    local cx, cy, rx, ry = 11.5, 6.5 + (sunk and 3 or 0), 10.5, 5.5
    return View.new_image(BUTTON_W, BUTTON_H, function(d)
        for y = 0, BUTTON_H - 1 do
            for x = 0, BUTTON_W - 1 do
                local dx, dy = (x - cx) / rx, (y - cy) / ry
                local dyb = (y - cy - side) / ry
                if dx * dx + dy * dy <= 1 then -- tampo
                    local c = PAL.SL1
                    if dx < -0.3 and dy < -0.2 then c = PAL.SW end
                    if dx > 0.45 or dy > 0.55 then c = PAL.SM end
                    View.put(d, x, y, c)
                elseif math.abs(x - cx) <= rx and y >= cy and dx * dx + dyb * dyb <= 1 then -- lateral
                    local c = dx > 0.3 and PAL.SD or PAL.SM
                    -- tijolinhos na lateral
                    if not sunk and (y - math.floor(cy)) == 3 and x % 4 == 0 then c = PAL.SD end
                    View.put(d, x, y, c)
                end
            end
        end
        outline(d, BUTTON_W, BUTTON_H)
    end), cy
end

-- Runa (branca, tingida na hora de desenhar): losango com olho no meio
local RUNE_PIXELS = {
    { 5, 0 }, { 4, 1 }, { 6, 1 }, { 3, 2 }, { 7, 2 }, { 2, 3 }, { 8, 3 }, { 0, 3 }, { 10, 3 },
    { 3, 4 }, { 7, 4 }, { 4, 5 }, { 6, 5 }, { 5, 6 }, { 5, 3 },
}
local function rune_image()
    return View.new_image(11, 7, function(d)
        for _, p in ipairs(RUNE_PIXELS) do View.put(d, p[1], p[2], PAL.SW) end
    end)
end

-- Aviso da fenda: anel (alfa 1) e miolo pontilhado (alfa baixo), em branco para tingir
local function telegraph_image(r)
    local n = r * 2 + 3
    return View.new_image(n, n, function(d)
        local c = r + 1
        for y = 0, n - 1 do
            for x = 0, n - 1 do
                local dist = math.sqrt((x - c) ^ 2 + (y - c) ^ 2)
                if math.abs(dist - r) < 0.55 then
                    View.put(d, x, y, PAL.SW, 1)
                elseif dist < r and (x + y) % 2 == 0 then
                    View.put(d, x, y, PAL.SW, 0.28)
                end
            end
        end
    end), n
end

-- Clarão pontilhado (Bayer 2x2) para explosões e brilho do botão
local BAYER = { { 0, 2 }, { 3, 1 } }
local function glow_image(r)
    local n = r * 2 + 1
    return View.new_image(n, n, function(d)
        for y = 0, n - 1 do
            for x = 0, n - 1 do
                local k = 1 - math.sqrt((x - r) ^ 2 + (y - r) ^ 2) / r
                if k > 0 and k * 4 > BAYER[y % 2 + 1][x % 2 + 1] + 0.5 then
                    View.put(d, x, y, PAL.SW, math.min(1, 0.35 + k))
                end
            end
        end
    end), n
end

-- Aviso no chão para fendas de raio r (px); guardado por raio
local telegraphs = {}
local function telegraph_for(r)
    if not telegraphs[r] then
        local im, n = telegraph_image(r)
        telegraphs[r] = { img = im, half = (n - 1) / 2 }
    end
    return telegraphs[r]
end

local function load_art()
    if img.ready then return true end
    if not View.ready() then return false end
    if not (love and love.image and love.image.newImageData) then return false end
    if not img.art_ready then
        img.btn, img.btn_top = button_image(false)
        img.btn_sunk, img.btn_sunk_top = button_image(true)
        img.rune = rune_image()
        img.glow, img.glow_n = glow_image(GLOW_R)
        img.small_glow, img.small_glow_n = glow_image(SMALL_GLOW_R)
        img.font = love.graphics.newFont(HUD_FONT_SIZE)
        img.art_ready = true
    end
    if not img.map_ready then
        img.bx, img.by = View.to_px(0, 0)
        img.ring = {}
        for i = 0, RING_MARKS - 1 do
            local a = -math.pi / 2 + i / RING_MARKS * math.pi * 2
            img.ring[#img.ring + 1] = {
                math.floor(img.bx + math.cos(a) * RING_RADIUS + 0.5),
                math.floor(img.by + math.sin(a) * RING_RADIUS + 0.5),
            }
        end
        img.map_ready = true
    end
    img.ready = true
    return true
end

--- Esquece o estado do mapa anterior: botão, anel e fendas são refeitos para o mapa em uso.
function MapQuake.reset()
    img.ready = false
    img.map_ready = false
    fissures, rocks, dust, sparks, flashes = {}, {}, {}, {}, {}
    st.raw, st.fraw = nil, nil
    st.phase, st.seq, st.phase_end, st.phase_total, st.waves = PHASE.READY, 0, 0, 0, 0
    st.press_flash, st.ready_flash = 0, 0
    st.me_px, st.me_py = nil, nil
    shake_amp, shake_kick = 0, 0
end

-- ------------------------------------------------------------------ rachaduras

-- Pixels da rachadura (x, y, quando aparece 0..1) e do brilho em volta, para fenda de raio R px.
local function make_crack(seed, R)
    local rng = love.math.newRandomGenerator(seed)
    local core, glow, seen = {}, {}, {}
    local branches = rng:random(4, 6)
    for b = 1, branches do
        local a = (b / branches) * math.pi * 2 + rng:random() * 0.8
        local x, y = 0, 0
        local len = R * (0.65 + rng:random() * 0.4)
        for s = 1, math.floor(len) do
            a = a + (rng:random() - 0.5) * 0.9
            x, y = x + math.cos(a), y + math.sin(a) * 0.8
            local ix, iy = math.floor(x + 0.5), math.floor(y + 0.5)
            local key = ix .. "," .. iy
            if not seen[key] then
                seen[key] = true
                core[#core + 1] = { ix, iy, s / len }
            end
        end
    end
    for _, p in ipairs(core) do
        for _, o in ipairs(NEIGHBORS) do
            local key = (p[1] + o[1]) .. "," .. (p[2] + o[2])
            if not seen[key] then
                seen[key] = true
                glow[#glow + 1] = { p[1] + o[1], p[2] + o[2], p[3] }
            end
        end
    end
    return core, glow
end

-- ------------------------------------------------------------------ partículas (px do mapa)

local function spawn_dust(x, y, n, spread, col)
    for _ = 1, n do
        dust[#dust + 1] = {
            x = x + rnd(-spread, spread), y = y + rnd(-spread * 0.5, spread * 0.5), z = rnd(0, 3),
            vx = rnd(-14, 14), vz = rnd(4, 14), life = rnd(0.5, 1.0), max = 1.0,
            col = col or pick({ PAL.SAND, PAL.D1, PAL.SL1 }),
        }
    end
end

local function erupt(f)
    f.erupted, f.et = true, T
    local cols = { PAL.D1, PAL.D2, PAL.D3, PAL.D4, PAL.SL1, PAL.SM }
    for _ = 1, 16 do
        local a = rnd(0, math.pi * 2)
        local sp = rnd(10, 38)
        rocks[#rocks + 1] = {
            x = f.x, y = f.y, z = 2, vx = math.cos(a) * sp, vy = math.sin(a) * sp * 0.6, vz = rnd(40, 90),
            col = pick(cols), s = love.math.random(1, 2), life = 1.6,
        }
    end
    for _ = 1, 8 do
        sparks[#sparks + 1] = {
            x = f.x + rnd(-4, 4), y = f.y + rnd(-3, 3), z = rnd(0, 4), vz = rnd(20, 45), vx = rnd(-8, 8),
            life = rnd(0.35, 0.7), max = 0.7,
        }
    end
    spawn_dust(f.x, f.y, 14, f.r * 0.7)
    flashes[#flashes + 1] = { x = f.x, y = f.y, t = 0, max = 0.35 }
    local near = st.me_px and ((st.me_px - f.x) ^ 2 + (st.me_py - f.y) ^ 2 < NEAR_EXPLOSION_PX ^ 2)
    shake_kick = math.max(shake_kick, near and SHAKE_NEAR or SHAKE_FAR)
end

-- Tremor forte: solavanco e poeira no pé de cada jogador visível.
local function strong_wave(entities, my_entity)
    shake_kick = math.max(shake_kick, SHAKE_WAVE)
    for _, e in ipairs(entities or {}) do
        if View.is_player(e) and not BushStealth.is_hidden(e, my_entity) then
            local px, py = View.to_px(e.x, e.y)
            spawn_dust(px, py, 8, 6)
        end
    end
end

-- ------------------------------------------------------------------ estado vindo do servidor

-- map_quake "<fase>:<seq>:<restante>:<total>:<tremores>" (ticks)
local function read_quake(raw, entities, my_entity)
    local phase, seq, left, total, waves = tostring(raw):match("^(%a):(%d+):(%d+):(%d+):(%d+)$")
    if not phase then return end
    local first = st.raw == nil
    local rate = View.tick_rate()
    local prev_phase, prev_seq, prev_waves = st.phase, st.seq, st.waves
    seq, waves = tonumber(seq), tonumber(waves)
    st.raw = raw
    st.phase, st.seq, st.waves = phase, seq, waves
    st.phase_end = T + tonumber(left) / rate
    st.phase_total = tonumber(total) / rate

    if first then return end
    if phase == PHASE.WARNING and prev_phase ~= PHASE.WARNING then
        st.press_flash = PRESS_FLASH
    elseif phase == PHASE.READY and prev_phase == PHASE.COOLDOWN then
        st.ready_flash = READY_FLASH
    end
    if phase == PHASE.QUAKE and seq == prev_seq and waves > prev_waves then
        strong_wave(entities, my_entity)
    end
end

-- map_fissures "f<seq>:<aviso em ticks>:<raio u>:x,y;x,y;..."
local function read_fissures(raw)
    -- ao entrar no jogo fora de um tremor, as fendas guardadas são velhas
    local stale = st.fraw == nil and st.raw ~= nil and st.phase ~= PHASE.QUAKE
    st.fraw = raw
    if stale then return end
    local warn, radius, body = tostring(raw):match("^f%d+:(%d+):([%d%.]+):(.*)$")
    if not warn then return end
    local M = View.map()
    local r_px = math.floor(tonumber(radius) * M.PX_PER_UNIT + 0.5)
    local warn_s = tonumber(warn) / View.tick_rate()
    for xs, ys in body:gmatch("([%-%d%.]+),([%-%d%.]+)") do
        local px, py = View.to_px(tonumber(xs), tonumber(ys))
        local core, glow = make_crack(math.floor(px * 131 + py * 17) % 100000, r_px)
        fissures[#fissures + 1] = {
            x = math.floor(px + 0.5), y = math.floor(py + 0.5), r = r_px, warn = warn_s,
            t0 = T, core = core, glow = glow,
        }
    end
end

local function read_state(entities, my_entity)
    local raw = View.prop(my_entity, "map_quake")
    if raw and raw ~= st.raw then read_quake(raw, entities, my_entity) end
    local fraw = View.prop(my_entity, "map_fissures")
    if fraw and fraw ~= st.fraw then read_fissures(fraw) end
end

-- ------------------------------------------------------------------ atualização

local function update_shake(dt)
    if st.phase == PHASE.WARNING then
        -- ronco: cresce no aviso
        local k = st.phase_total > 0 and (1 - math.max(0, st.phase_end - T) / st.phase_total) or 1
        shake_amp = 0.3 + 0.7 * k
        if st.me_px and love.math.random() < dt * 10 then
            -- poeira caindo das beiradas perto de mim
            spawn_dust(st.me_px + rnd(-140, 140), st.me_py + rnd(-80, 80), 1, 2)
        end
    elseif st.phase == PHASE.QUAKE then
        shake_amp = T >= st.phase_end + 0.3 and 0 or 1
        if st.me_px and love.math.random() < dt * 14 then
            spawn_dust(st.me_px + rnd(-150, 150), st.me_py + rnd(-90, 90), 1, 2)
        end
    else
        shake_amp = math.max(0, shake_amp - dt * 3)
    end
    shake_kick = math.max(0, shake_kick - dt * 12)
end

local function step_fissure(f)
    if not f.erupted and T - f.t0 >= f.warn then erupt(f) end
    return not (f.erupted and T - f.et > CRACK_LIFE)
end

local function step_rock(r, dt)
    r.life = r.life - dt
    r.vz = r.vz - GRAVITY * dt
    r.x, r.y, r.z = r.x + r.vx * dt, r.y + r.vy * dt, r.z + r.vz * dt
    if r.z <= 0 then
        r.z, r.vz = 0, -r.vz * 0.35
        r.vx, r.vy = r.vx * 0.5, r.vy * 0.5
    end
    return r.life > 0
end

local function step_dust(d, dt)
    d.life = d.life - dt
    d.x, d.z = d.x + d.vx * dt, d.z + d.vz * dt
    d.vx = d.vx * (1 - 2 * dt)
    return d.life > 0
end

local function step_spark(s, dt)
    s.life = s.life - dt
    s.x, s.z = s.x + s.vx * dt, s.z + s.vz * dt
    s.vz = s.vz - 40 * dt
    return s.life > 0
end

local function step_flash(f, dt)
    f.t = f.t + dt
    return f.t < f.max
end

function MapQuake.update(dt, entities, my_entity)
    if not load_art() then return end
    T = T + dt
    if my_entity then st.me_px, st.me_py = View.to_px(my_entity.x, my_entity.y) end
    read_state(entities, my_entity)
    st.press_flash = math.max(0, st.press_flash - dt)
    st.ready_flash = math.max(0, st.ready_flash - dt)
    update_shake(dt)
    View.update_list(fissures, dt, step_fissure)
    View.update_list(rocks, dt, step_rock)
    View.update_list(dust, dt, step_dust)
    View.update_list(sparks, dt, step_spark)
    View.update_list(flashes, dt, step_flash)
end

--- Deslocamento da câmera em px de tela (múltiplo do tamanho do pixel do mapa).
function MapQuake.get_shake()
    if not View.ready() then return 0, 0 end
    local amp = shake_amp + shake_kick
    if amp < 0.2 then return 0, 0 end
    -- muda 20 vezes por segundo, em px inteiros do mapa (hash numérico sem alocação)
    local step = math.floor(T * 20) + 1
    local hx = (math.sin(step * 12.9898) * 43758.5453) % 1
    local hy = (math.sin(step * 78.233 + 1.7) * 43758.5453) % 1
    local ox = math.floor((hx * 2 - 1) * amp + 0.5)
    local oy = math.floor((hy * 2 - 1) * amp * 0.6 + 0.5)
    local sc = View.scale()
    return ox * sc, oy * sc
end

-- ------------------------------------------------------------------ desenho

local function is_active()
    return st.phase == PHASE.WARNING or st.phase == PHASE.QUAKE
end

local function rune_color()
    if st.phase == PHASE.READY then
        return PAL.CY, 0.75 + 0.25 * math.sin(T * 4)
    elseif is_active() then
        return PAL.O1, (math.floor(T * 8) % 2 == 0) and 1 or 0.7
    end
    return PAL.SD, 1
end

local function draw_image(im, x, y)
    local sc = View.scale()
    love.graphics.draw(im, sx(x), sy(y), 0, sc, sc)
end

-- Anel de marquinhas em volta do disco: acende durante a recarga.
local function draw_cooldown_ring()
    if st.phase == PHASE.READY then return end
    local k = 0
    if st.phase == PHASE.COOLDOWN and st.phase_total > 0 then
        k = 1 - math.max(0, st.phase_end - T) / st.phase_total
    end
    local lit = math.floor(k * #img.ring)
    for i, p in ipairs(img.ring) do
        View.set_color(PAL.OUT, 0.8)
        px_rect(p[1] - 1, p[2] - 1, 3)
        View.set_color(i <= lit and PAL.CY or PAL.SD, 1)
        px_rect(p[1], p[2], 1)
    end
end

local function draw_crack_pixels(f, pixels, max_k, color, alpha)
    View.set_color(color, alpha)
    for _, p in ipairs(pixels) do
        if p[3] <= max_k then px_rect(f.x + p[1], f.y + p[2]) end
    end
end

local function draw_fissure(f)
    if not f.erupted then
        local k = math.min(1, (T - f.t0) / f.warn)
        -- anel de aviso pulsando cada vez mais rápido, vermelho perto de explodir
        local pulse = 0.55 + 0.45 * math.abs(math.sin((T - f.t0) * (6 + k * 14)))
        local c = (k > 0.7 and math.floor(T * 16) % 2 == 0) and PAL.RED or PAL.O1
        local tele = telegraph_for(f.r)
        View.set_color(c, pulse)
        draw_image(tele.img, f.x - tele.half, f.y - tele.half)
        -- rachadura crescendo do centro
        draw_crack_pixels(f, f.glow, k, PAL.O2, 0.8)
        draw_crack_pixels(f, f.core, k, PAL.OUT, 1)
    else
        -- rachadura aberta: brilho laranja que esfria, miolo escuro que some devagar
        local e = T - f.et
        local hot = math.max(0, 1 - e / CRACK_HOT)
        local fade = math.max(0, 1 - math.max(0, e - CRACK_HOT) / (CRACK_LIFE - CRACK_HOT))
        draw_crack_pixels(f, f.glow, 1, hot > 0.5 and PAL.O1 or PAL.D3, (0.35 + 0.6 * hot) * fade)
        draw_crack_pixels(f, f.core, 1, PAL.P1, fade)
    end
end

--- Chão: anel de recarga do botão, avisos e rachaduras das fendas (por baixo dos personagens).
function MapQuake.draw_ground()
    if not img.ready then return end
    draw_cooldown_ring()
    for _, f in ipairs(fissures) do draw_fissure(f) end
    love.graphics.setColor(1, 1, 1, 1)
end

local function draw_button()
    local sunk = is_active()
    local im = sunk and img.btn_sunk or img.btn
    local top = sunk and img.btn_sunk_top or img.btn_top
    local x0, y0 = img.bx - 11, img.by - 8
    if st.press_flash > 0 then x0 = x0 + ((math.floor(T * 40) % 2 == 0) and 1 or -1) end
    love.graphics.setColor(1, 1, 1, 1)
    draw_image(im, x0, y0)
    local c, a = rune_color()
    View.set_color(c, a)
    draw_image(img.rune, x0 + 6, y0 + math.floor(top) - 3)
    if st.press_flash > 0 or st.ready_flash > 0 then
        love.graphics.setBlendMode("add")
        local k = math.max(st.press_flash / PRESS_FLASH, st.ready_flash / READY_FLASH)
        love.graphics.setColor(1, 0.95, 0.8, k * 0.6)
        draw_image(im, x0, y0)
        love.graphics.setBlendMode("alpha")
    end
end

--- Botão como objeto do mundo (ordenado pela linha do chão com os personagens).
function MapQuake.collect(list)
    if not img.ready then return list end
    list[#list + 1] = { y = sy(img.by + 5), k = 0, o = 20000, draw = draw_button }
    return list
end

local function draw_glow(im, n, x, y, color, alpha)
    local h = (n - 1) / 2
    View.set_color(color, alpha)
    draw_image(im, x - h, y - h)
end

--- Por cima de tudo: brilho da runa, clarões, pedras, faíscas e poeira.
function MapQuake.draw_overhead()
    if not img.ready then return end
    love.graphics.setBlendMode("add")
    if st.phase ~= PHASE.COOLDOWN then
        local c, a = rune_color()
        draw_glow(img.small_glow, img.small_glow_n, img.bx, img.by - 4, c, 0.22 * a)
    end
    for _, f in ipairs(flashes) do
        draw_glow(img.glow, img.glow_n, f.x, f.y, PAL.O1, 0.7 * (1 - f.t / f.max))
    end
    for _, s in ipairs(sparks) do
        local k = s.life / s.max
        View.set_color(k > 0.5 and PAL.K1 or PAL.O1, k)
        px_rect(math.floor(s.x), math.floor(s.y - s.z))
    end
    for _, f in ipairs(fissures) do
        if f.erupted and T - f.et < CRACK_HOT then
            draw_glow(img.small_glow, img.small_glow_n, f.x, f.y, PAL.O2, 0.25 * (1 - (T - f.et) / CRACK_HOT))
        end
    end
    love.graphics.setBlendMode("alpha")

    for _, d in ipairs(dust) do
        local k = math.max(0, d.life / d.max)
        View.set_color(d.col, 0.75 * k)
        px_rect(math.floor(d.x), math.floor(d.y - d.z), k > 0.5 and 2 or 1)
    end
    local sc = View.scale()
    for _, r in ipairs(rocks) do
        local fx, fy = math.floor(r.x), math.floor(r.y - r.z)
        View.set_color(PAL.OUT, 0.9)
        love.graphics.rectangle("fill", sx(fx - 1), sy(fy - 1), (r.s + 2) * sc, (r.s + 2) * sc)
        View.set_color(r.col, 1)
        px_rect(fx, fy, r.s)
    end
    love.graphics.setColor(1, 1, 1, 1)
end

local HUD_OUTLINE = { { -2, 0 }, { 2, 0 }, { 0, -2 }, { 0, 2 }, { 2, 2 } }

local function hud_text()
    if st.phase == PHASE.WARNING then
        return string.format("O CHÃO VAI TREMER! %d", math.ceil(math.max(0, st.phase_end - T)))
    elseif st.phase == PHASE.QUAKE and T < st.phase_end then
        return "TERREMOTO!"
    end
    return nil
end

--- Faixa no topo da tela durante o aviso e o tremor.
function MapQuake.draw_hud(screen_w, top)
    if not img.ready then return end
    local txt = hud_text()
    if not txt then return end
    local old_font = love.graphics.getFont()
    love.graphics.setFont(img.font)
    local x = math.floor(screen_w / 2 - img.font:getWidth(txt) / 2)
    local y = (top or 0) + HUD_TOP
    if st.phase == PHASE.QUAKE then
        local ox, oy = MapQuake.get_shake()
        x, y = x + ox, y + oy
    end
    View.set_color(PAL.OUT, 0.9)
    for _, o in ipairs(HUD_OUTLINE) do love.graphics.print(txt, x + o[1], y + o[2]) end
    local blink = (st.phase == PHASE.WARNING and math.floor(T * 4) % 2 == 1) and 0.75 or 1
    View.set_color(st.phase == PHASE.WARNING and PAL.O1 or PAL.HOT, blink)
    love.graphics.print(txt, x, y)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setFont(old_font)
end

return MapQuake
