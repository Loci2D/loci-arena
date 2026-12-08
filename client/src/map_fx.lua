-- Arte e efeitos do mapa principal ("Mata-mata da Ayra").
--
-- Tudo em pixel art, medido em pixels do mapa (ver src/map/view.lua); shaders em src/map/shaders.lua.
--
--   * Abismo: névoa roxa que deriva devagar, escuridão que pulsa no fundo e faíscas afundando.
--   * Ilhas flutuantes: sobem e descem bem devagar (vertex shader, passo de 1 px).
--   * Lampiões: poça de luz quente com faixas e pontilhado, chama tremulando (blend aditivo).
--   * Moitas: balançam em volta de quem passa (shader de deslocamento) e soltam folhas; a moita
--     fica translúcida em volta do próprio jogador para ele se ver.
--   * Caixas: rachaduras por golpe, tremida + clarão ao apanhar, estilhaços ao quebrar.
--   * Árvores: de tempos em tempos passa uma rajada de vento pelo mapa (da esquerda para a direita);
--     a copa enverga 1 a 2 px no topo, algumas folhas brilham e cai uma ou outra folha.
--   * Poços de vida: coração flutuando enquanto o poço está ativo.
--
-- Quem fica escondido na moita é decidido em src/bush_stealth.lua.

local BushStealth = require("src.bush_stealth")
local PAL = require("src.map.palette")
local Shaders = require("src.map.shaders")
local View = require("src.map.view")

local MapFx = {}

local ASSETS_ROOT = "assets/maps/"  -- arte de cada mapa em assets/maps/<id do mapa>/
local MAX_DT = 0.1
local GRAVITY = 220            -- px/s² dos estilhaços
local MAX_PUSHERS = 8          -- igual ao tamanho de pushers[] no shader das moitas
local LAMP_LIGHT_RADIUS = 46   -- px
local LAMP_LIGHT_OFFSET_Y = 6  -- a poça de luz fica um pouco abaixo da chama
local CRATE_SHAKE_TIME, CRATE_FLASH_TIME, CRATE_APPEAR_TIME = 0.25, 0.12, 0.35
local TREE_PAD_X, TREE_PAD_TOP = 3, 2  -- folga do recorte da copa para o balanço não cortar pixels

-- vento nas árvores: s entre rajadas, s de rajada, px/s da frente de vento
local WIND_PERIOD, WIND_GUST, WIND_SPEED = 9.0, 3.0, 170

local sx, sy, px_rect, rnd, pick = View.sx, View.sy, View.px_rect, View.random, View.pick

local art = nil   -- nil = ainda não carregou; false = arte ausente
local shaders = {}
local white = nil -- textura 1x1 para desenhar quads com shader
local T = 0

local debris, leaves, dust = {}, {}, {}
local stir = {}     -- [entity_id] = { x, y, s, inside, last_x, last_y, acc, me }
local pushers = {}
local active_wells_state = nil

local function draw_image(img, x, y, quad)
    local sc = View.scale()
    if quad then
        love.graphics.draw(img, quad, sx(x), sy(y), 0, sc, sc)
    else
        love.graphics.draw(img, sx(x), sy(y), 0, sc, sc)
    end
end

local function well_is_active(index)
    if type(active_wells_state) ~= "string" or active_wells_state == "" then return true end
    return active_wells_state:sub(index, index) ~= "x"
end

local function prop_drawer(p)
    if p.well then
        return function()
            if well_is_active(p.well) then
                local bob = math.floor(math.sin(T * 3 + p.well) * 1.5 + 0.5)
                love.graphics.setColor(1, 1, 1, 1)
                draw_image(p.img, p.x, p.y + bob)
            end
        end
    elseif p.quad then
        return function()
            love.graphics.setColor(1, 1, 1, 1)
            draw_image(p.img, p.x + p.qx, p.y + p.qy, p.quad)
        end
    end
    return function()
        love.graphics.setColor(1, 1, 1, 1)
        draw_image(p.img, p.x, p.y)
    end
end

local function crate_drawer(cr)
    return function()
        local img = cr.img[cr.state] or cr.img.a
        local ox = 0
        if cr.shake > 0 then ox = (math.floor(T * 40) % 2 == 0) and 1 or -1 end
        love.graphics.setColor(1, 1, 1, cr.appear)
        draw_image(img, cr.x + ox, cr.y)
        if cr.flash > 0 then
            if love.graphics.setBlendMode then love.graphics.setBlendMode("add") end
            love.graphics.setColor(1, 0.95, 0.8, cr.flash / CRATE_FLASH_TIME * 0.55)
            draw_image(img, cr.x + ox, cr.y)
            if love.graphics.setBlendMode then love.graphics.setBlendMode("alpha") end
        end
        love.graphics.setColor(1, 1, 1, 1)
    end
end

-- ------------------------------------------------------------------ carga

local function load_props(A, data, dir)
    local cache = {}
    for i, p in ipairs(data.props or {}) do
        local img = cache[p.file] or View.load_image(dir .. p.file)
        cache[p.file] = img
        if img then
            local item = { img = img, x = p.x, y = p.y, base = p.base, well = p.well, order = i }
            if p.quad then
                item.quad = love.graphics.newQuad(p.quad[1], p.quad[2], p.quad[3], p.quad[4], img:getWidth(), img:getHeight())
                item.qx, item.qy = p.quad[1], p.quad[2]
            end
            item.draw = prop_drawer(item)
            item.sort_entry = { y = sy(item.base), k = 0, o = i, draw = item.draw }
            A.props[#A.props + 1] = item
        end
    end
end

local function load_crates(A, data, dir)
    for _, c in ipairs(data.crates or {}) do
        local img = View.load_image(dir .. c.file)
        if img then
            local stem = c.file:gsub("%.png$", "")
            local cr = {
                id = c.id, x = c.x, y = c.y, w = c.w, h = c.h, base = c.base,
                img = {
                    a = img,
                    b = View.load_image(dir .. stem .. "_b.png") or img,
                    c = View.load_image(dir .. stem .. "_c.png") or img,
                },
                state = "a", shake = 0, flash = 0, appear = 1,
            }
            if c.shadow then
                cr.shadow = { img = View.load_image(dir .. c.shadow.file), x = c.shadow.x, y = c.shadow.y }
            end
            cr.draw = crate_drawer(cr)
            cr.sort_entry = { y = sy(cr.base), k = 0, o = 10000 + cr.id, draw = cr.draw }
            A.crates[c.id] = cr
        end
    end
end

local function load_trees(A, data)
    if not A.overhead then return end
    local ow, oh = A.overhead:getWidth(), A.overhead:getHeight()
    for i, t in ipairs(data.trees or {}) do
        local x0, y0 = t[1] - TREE_PAD_X, t[2] - TREE_PAD_TOP
        A.trees[#A.trees + 1] = {
            x = t[1], y = t[2], w = t[3], h = t[4], dx = x0, dy = y0,
            quad = love.graphics.newQuad(x0, y0, t[3] + 2 * TREE_PAD_X, t[4] + TREE_PAD_TOP, ow, oh),
            cx = t[1] + t[3] / 2, jit = ((i * 0.618) % 1) * 0.9, phase = i * 1.7, gust = 0,
        }
    end
end

local function setup_shaders(A)
    shaders = Shaders.load()
    Shaders.send(shaders.tree, "mapSize", { A.w, A.h })
    Shaders.send(shaders.tree, "cHi", PAL.G1)
    Shaders.send(shaders.void, "mapSize", { A.w, A.h })
    Shaders.send(shaders.void, "cFog", PAL.P1)
    Shaders.send(shaders.void, "cDeep", PAL.OUT)
    Shaders.send(shaders.void, "cSpark", PAL.SPARK)
    Shaders.send(shaders.void, "cSpark2", PAL.SW)
    Shaders.send(shaders.bush, "mapSize", { A.w, A.h })
    Shaders.send(shaders.light, "cLight", PAL.O1)
    white = View.new_image(1, 1, function(d) d:setPixel(0, 0, 1, 1, 1, 1) end)
end

--- Carrega a arte do mapa em uso uma vez. Devolve a tabela de arte ou false se o mapa não estiver
--- no pacote.
function MapFx.load()
    if art ~= nil then return art end
    art = false
    if not (love and love.image and love.image.newImageData and love.filesystem and love.filesystem.load) then
        return art
    end
    local dir = ASSETS_ROOT .. View.map().NAME .. "/"
    local ground = View.load_image(dir .. "ground.png")
    if not ground then return art end
    local ok, data = pcall(function() return love.filesystem.load(dir .. "props.lua")() end)
    if not ok or type(data) ~= "table" then data = {} end

    local A = {
        ground = ground,
        overhead = View.load_image(dir .. "overhead.png"),
        bushes = View.load_image(dir .. "bushes.png"),
        void = View.load_image(dir .. "void.png"),
        props = {}, crates = {}, islands = {}, trees = {},
        crates_synced = false,
        lamps = data.lamps or {}, bush_rects = data.bushes or {},
        w = ground:getWidth(), h = ground:getHeight(),
    }
    load_props(A, data, dir)
    load_crates(A, data, dir)
    for _, it in ipairs(data.islands or {}) do
        local img = View.load_image(dir .. it.file)
        if img then A.islands[#A.islands + 1] = { img = img, x = it.x, y = it.y, phase = it.phase or 0 } end
    end
    load_trees(A, data)
    setup_shaders(A)
    art = A
    return art
end

--- Esquece a arte e os efeitos do mapa anterior (o próximo desenho carrega o mapa em uso).
function MapFx.reset()
    art = nil
    active_wells_state = nil
    debris, leaves, dust, stir, pushers = {}, {}, {}, {}, {}
end

-- ------------------------------------------------------------------ partículas (px do mapa)

local function add_dust(x, y, r, vy, life, max_life)
    dust[#dust + 1] = { x = x, y = y, r = r, vy = vy, life = life, max = max_life or life }
end

local function spawn_debris(cr, n, big)
    local cx, cy = cr.x + cr.w / 2, cr.y + cr.h * 0.6
    local cols = { PAL.D1, PAL.D2, PAL.D3, PAL.D4, PAL.SAND }
    for _ = 1, n do
        local a = rnd(0, math.pi * 2)
        local sp = big and rnd(25, 70) or rnd(15, 35)
        debris[#debris + 1] = {
            x = cx + rnd(-8, 8), y = cy + rnd(-6, 6), z = rnd(4, 14),
            vx = math.cos(a) * sp, vy = math.sin(a) * sp * 0.6, vz = big and rnd(40, 90) or rnd(25, 50),
            w = love.math.random(1, big and 3 or 2), h = love.math.random(1, 2),
            col = pick(cols), life = big and rnd(1.0, 1.6) or rnd(0.4, 0.7), bounced = false,
        }
    end
    if big then
        for _ = 1, 7 do add_dust(cx + rnd(-12, 12), cy + rnd(-6, 8), rnd(2, 4), rnd(-8, -3), rnd(0.5, 0.9), 0.9) end
    end
end

local function add_leaf(leaf)
    leaf.sway = rnd(0, 6.28)
    leaves[#leaves + 1] = leaf
end

local function spawn_leaves(px, py, n)
    local cols = { PAL.G1, PAL.G1, PAL.S1, PAL.SAND, PAL.G4 }
    for _ = 1, n do
        add_leaf({
            x = px + rnd(-12, 12), y = py + rnd(-3, 5), z = rnd(14, 26),
            vx = rnd(-22, 22), vz = rnd(15, 35), col = pick(cols), life = rnd(0.9, 1.5),
        })
    end
end

local function step_debris(d, dt)
    d.life = d.life - dt
    d.x, d.y = d.x + d.vx * dt, d.y + d.vy * dt
    d.vz = d.vz - GRAVITY * dt
    d.z = d.z + d.vz * dt
    if d.z <= 0 then
        d.z = 0
        if not d.bounced and d.vz < -20 then
            d.vz, d.vx, d.vy, d.bounced = -d.vz * 0.35, d.vx * 0.5, d.vy * 0.5, true
        else
            d.vz, d.vx, d.vy = 0, d.vx * 0.8, d.vy * 0.8
        end
    end
    return d.life > 0
end

local function step_leaf(l, dt)
    l.life = l.life - dt
    l.x = l.x + (l.vx + math.sin(T * 6 + l.sway) * 10) * dt
    l.vz = math.max(-14, l.vz - 60 * dt)
    l.z = math.max(0, l.z + l.vz * dt)
    l.vx = l.vx * (1 - 1.5 * dt)
    return l.life > 0
end

local function step_dust(p, dt)
    p.life = p.life - dt
    p.y = p.y + p.vy * dt
    p.r = p.r + 3 * dt
    return p.life > 0
end

local function update_particles(dt)
    View.update_list(debris, dt, step_debris)
    View.update_list(leaves, dt, step_leaf)
    View.update_list(dust, dt, step_dust)
end

-- ------------------------------------------------------------------ caixas

-- Letras de map_crates: "a" inteira ... "c" 1 golpe, "x" quebrada (ver server/.../systems/crates.lua)
local function update_crates(my_entity, dt)
    local s = View.prop(my_entity, "map_crates")
    if type(s) == "string" and s ~= "" then
        local first_sync = not art.crates_synced
        for id, cr in pairs(art.crates) do
            local new = s:sub(id, id)
            if new ~= "" and new ~= cr.state then
                if first_sync then
                    View.map().set_crate_broken(id, new == "x")
                else
                    local old = cr.state
                    if new == "x" then
                        spawn_debris(cr, 18, true)
                        View.map().set_crate_broken(id, true)
                    elseif old == "x" then
                        View.map().set_crate_broken(id, false)
                        cr.appear = 0
                        for _ = 1, 4 do
                            add_dust(cr.x + cr.w / 2 + rnd(-12, 12), cr.y + cr.h - 4 + rnd(-3, 3), rnd(2, 3), -4, 0.5)
                        end
                    elseif new > old then
                        cr.shake, cr.flash = CRATE_SHAKE_TIME, CRATE_FLASH_TIME
                        spawn_debris(cr, 5, false)
                    end
                end
                cr.state = new
            end
        end
        art.crates_synced = true
    end
    for _, cr in pairs(art.crates) do
        cr.shake = math.max(0, cr.shake - dt)
        cr.flash = math.max(0, cr.flash - dt)
        cr.appear = math.min(1, cr.appear + dt / CRATE_APPEAR_TIME)
    end
end

-- ------------------------------------------------------------------ moitas

local function in_bush_art(px, py)
    for _, r in ipairs(art.bush_rects) do
        if px >= r[1] and px <= r[3] and py >= r[2] and py <= r[4] then return true end
    end
    return false
end

local function stir_bush(st, ent, px, py, dt, my_entity)
    local inside = in_bush_art(px, py)
    local moved = math.abs(px - st.last_x) + math.abs(py - st.last_y) > 0.3
    -- inimigo escondido: só a entrada na moita aparece, depois ela não mexe mais
    if inside and st.inside and BushStealth.is_hidden(ent, my_entity) then moved = false end
    if inside and moved then
        st.s = 1
        st.acc = st.acc + dt
        if not st.inside then spawn_leaves(px, py - 4, 9) end
        if st.acc > 0.1 then
            st.acc = 0
            spawn_leaves(px, py - 4, love.math.random(2, 3))
        end
    else
        st.s = math.max(0, st.s - dt * 1.4)
    end
    st.inside = inside
    st.x, st.y, st.last_x, st.last_y = px, py, px, py
    st.me = my_entity ~= nil and ent.id == my_entity.id
end

-- Os MAX_PUSHERS balanços mais fortes vão para o shader.
local function strongest_pushers()
    local list = {}
    for id, st in pairs(stir) do
        if st.s > 0 then list[#list + 1] = { st.x, st.y, st.s, (tonumber(id) or 0) * 1.37 } end
    end
    table.sort(list, function(a, b) return a[3] > b[3] end)
    local out = {}
    for i = 1, MAX_PUSHERS do out[i] = list[i] or { 0, 0, 0, 0 } end
    return out
end

local function update_bushes(dt, entities, my_entity)
    local seen = {}
    for _, ent in ipairs(entities or {}) do
        if View.is_player(ent) then
            local px, py = View.to_px(ent.x, ent.y)
            local st = stir[ent.id]
            if not st then
                st = { s = 0, inside = false, last_x = px, last_y = py, acc = 0 }
                stir[ent.id] = st
            end
            seen[ent.id] = true
            stir_bush(st, ent, px, py, dt, my_entity)
        end
    end
    for id in pairs(stir) do
        if not seen[id] then stir[id] = nil end
    end
    pushers = strongest_pushers()
end

-- ------------------------------------------------------------------ vento nas árvores

local function tree_gust(tr)
    local t = T - tr.cx / WIND_SPEED + tr.jit
    local c = t % WIND_PERIOD
    if c > WIND_GUST then return 0 end
    local k = math.sin(math.pi * c / WIND_GUST)
    local n = math.floor(t / WIND_PERIOD)
    return k * k * (0.65 + 0.35 * (0.5 + 0.5 * math.sin(n * 2.399 + 1.3)))
end

local function update_trees(dt)
    local cols = { PAL.G2, PAL.G3, PAL.G1 }
    for _, tr in ipairs(art.trees) do
        tr.gust = tree_gust(tr)
        -- de vez em quando cai uma folha durante a rajada
        if tr.gust > 0.6 and love.math.random() < dt * 0.9 then
            add_leaf({
                x = tr.x + tr.w * rnd(0.25, 0.75), y = tr.y + tr.h + rnd(6, 14), z = rnd(22, 38),
                vx = rnd(12, 26), vz = rnd(-4, 4), col = pick(cols), life = rnd(2.2, 3.0),
            })
        end
    end
end

-- ------------------------------------------------------------------ atualização

function MapFx.update(dt, entities, my_entity)
    if not (View.ready() and MapFx.load()) then return end
    dt = math.min(dt or 0, MAX_DT)
    T = T + dt
    update_crates(my_entity, dt)
    update_bushes(dt, entities, my_entity)
    update_trees(dt)
    update_particles(dt)
end

-- ------------------------------------------------------------------ desenho

--- Chão, abismo, ilhas e sombras das caixas. Devolve false se a arte do mapa não existe.
function MapFx.draw_ground()
    local A = View.ready() and MapFx.load()
    if not A then return false end
    love.graphics.setColor(1, 1, 1, 1)
    draw_image(A.ground, 0, 0)

    if A.void and shaders.void then
        Shaders.send(shaders.void, "time", T)
        love.graphics.setShader(shaders.void)
        draw_image(A.void, 0, 0)
        love.graphics.setShader()
    end

    if shaders.island then
        Shaders.send(shaders.island, "time", T)
        love.graphics.setShader(shaders.island)
    end
    for _, it in ipairs(A.islands) do
        Shaders.send(shaders.island, "phase", it.phase)
        draw_image(it.img, it.x, it.y)
    end
    love.graphics.setShader()

    for _, cr in pairs(A.crates) do
        if cr.state ~= "x" and cr.shadow and cr.shadow.img then
            love.graphics.setColor(1, 1, 1, cr.appear)
            draw_image(cr.shadow.img, cr.shadow.x, cr.shadow.y)
        end
    end
    love.graphics.setColor(1, 1, 1, 1)
    return true
end

--- Acrescenta à lista os itens do mapa a ordenar com as entidades: { y = linha do chão na tela,
--- k = 0, o = ordem, draw = função }.
function MapFx.collect(list, my_entity)
    local A = View.ready() and MapFx.load()
    if not A then return list end
    active_wells_state = View.prop(my_entity, "map_wells")
    for _, p in ipairs(A.props) do
        list[#list + 1] = p.sort_entry
    end
    for _, cr in pairs(A.crates) do
        if cr.state ~= "x" then
            list[#list + 1] = cr.sort_entry
        end
    end
    return list
end

local function draw_debris_and_dust()
    for _, d in ipairs(debris) do
        local a = math.min(1, d.life / 0.3)
        love.graphics.setColor(0, 0, 0, 0.25 * a)
        px_rect(d.x, d.y, d.w, 1)
        View.set_color(d.col, a)
        px_rect(d.x, d.y - d.z, d.w, d.h)
    end
    for _, p in ipairs(dust) do
        local r = math.floor(p.r)
        View.set_color(PAL.SL1, 0.55 * p.life / p.max)
        for yy = -r, r do
            local half = math.floor(math.sqrt(math.max(0, r * r - yy * yy)))
            px_rect(p.x - half, p.y + yy, half * 2 + 1, 1)
        end
    end
end

local function draw_bushes(A)
    if not A.bushes then return end
    local me = { 0, 0, 0 }
    for _, st in pairs(stir) do
        if st.me and st.inside then me = { st.x, st.y, 1 } end
    end
    if shaders.bush then
        Shaders.send(shaders.bush, "time", T)
        Shaders.send(shaders.bush, "pushers", unpack(pushers))
        Shaders.send(shaders.bush, "me", me)
        love.graphics.setShader(shaders.bush)
    end
    love.graphics.setColor(1, 1, 1, 1)
    draw_image(A.bushes, 0, 0)
    love.graphics.setShader()
end

-- Folha de 3 px com sombra de 1 px, girando (deitada, em pé, de frente) enquanto cai.
local LEAF_FRAMES = {
    { outline = { 5, 3 }, body = { 3, 1 }, shade = { 2, 1 } },
    { outline = { 3, 5 }, body = { 1, 3 }, shade = { 1, 2 } },
    { outline = { 4, 4 }, body = { 2, 2 }, shade = { 1, 1 } },
}

local function draw_leaves()
    for _, l in ipairs(leaves) do
        local a = l.life < 0.25 and (l.life / 0.25) or 1
        local frame = LEAF_FRAMES[math.floor(T * 8 + l.sway) % 3 + 1]
        local lx, ly = math.floor(l.x), math.floor(l.y - l.z)
        View.set_color(PAL.OUT, a * 0.85) -- contorno escuro de 1 px, como o resto da arte
        px_rect(lx - 1, ly - 1, frame.outline[1], frame.outline[2])
        View.set_color(l.col, a)
        px_rect(lx, ly, frame.body[1], frame.body[2])
        View.set_color(PAL.G4, a)
        px_rect(lx + 1, ly + 1, frame.shade[1], frame.shade[2])
    end
end

local function draw_tree_tops(A)
    love.graphics.setColor(1, 1, 1, 1)
    if not A.overhead then return end
    if not (shaders.tree and #A.trees > 0) then
        draw_image(A.overhead, 0, 0)
        return
    end
    love.graphics.setShader(shaders.tree)
    Shaders.send(shaders.tree, "time", T)
    for _, tr in ipairs(A.trees) do
        Shaders.send(shaders.tree, "box", { tr.x, tr.y, tr.w, tr.h })
        Shaders.send(shaders.tree, "gust", tr.gust)
        Shaders.send(shaders.tree, "phase", tr.phase)
        draw_image(A.overhead, tr.dx, tr.dy, tr.quad)
    end
    love.graphics.setShader()
end

local function draw_lamps(A)
    if not (shaders.light and white) then return end
    local R, sc = LAMP_LIGHT_RADIUS, View.scale()
    if love.graphics.setBlendMode then love.graphics.setBlendMode("add") end
    love.graphics.setShader(shaders.light)
    Shaders.send(shaders.light, "time", T)
    Shaders.send(shaders.light, "radius", R)
    for i, lp in ipairs(A.lamps) do
        Shaders.send(shaders.light, "phase", i * 1.913)
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.draw(white, sx(lp[1] - R), sy(lp[2] + LAMP_LIGHT_OFFSET_Y - R), 0, 2 * R * sc, 2 * R * sc)
    end
    love.graphics.setShader()
    -- chama: núcleo que tremula entre 3 formas de 1 px
    for i, lp in ipairs(A.lamps) do
        local f = math.floor(T * 10 + i * 3) % 3
        View.set_color(PAL.S1, 0.9)
        px_rect(lp[1] - 1 + (f == 2 and 1 or 0), lp[2] - (f == 1 and 1 or 0), 1, 2)
        View.set_color(PAL.O1, 0.5)
        px_rect(lp[1] - 2, lp[2] - 2 - f % 2, 4, 1)
    end
    if love.graphics.setBlendMode then love.graphics.setBlendMode("alpha") end
end

--- Por cima dos personagens: estilhaços, moitas, folhas, copas e luz dos lampiões.
function MapFx.draw_overhead()
    local A = View.ready() and MapFx.load()
    if not A then return end
    draw_debris_and_dust()
    draw_bushes(A)
    draw_leaves()
    draw_tree_tops(A)
    draw_lamps(A)
    love.graphics.setColor(1, 1, 1, 1)
end

return MapFx
