-- Overlay de diagnóstico de colisores (F7 durante a partida).
--
-- Desenhado dentro da transformação de câmera do mundo, por cima da arte do
-- cenário (copas, moitas, lampiões), para comparar o que o servidor replicou
-- com o que a arte sugere. Somente visual: não altera nenhuma regra de colisão.
--
-- Mostra:
--   * retângulos e círculos dos obstáculos vindos de loci.get_obstacles(), com o
--     nome do blueprint para localizar o item em data/maps/<mapa>_obstacles.lua
--     (map_solid_NN = muros/pilares/troncos, crate_NN = caixas destrutíveis);
--   * o colisor físico circular (raio 2,0u) nos pés de cada jogador vivo e, em
--     outra cor, o anel da distância de bloqueio corpo a corpo (6,5u entre
--     centros, PLAYER_BODYBLOCK_DIST do main.lua / BODYBLOCK_DIST do servidor);
--   * no jogador local, a posição desenhada (predita) e a do último snapshot do
--     servidor, quando o SDK expõe essas coordenadas;
--   * o raio físico de projéteis apenas quando o cliente recebe esse dado (o
--     protocolo atual do SDK não o expõe para entidades dinâmicas).

local ok_es, EntityScale = pcall(require, "src.entity_scale")
if not ok_es then
    ok_es, EntityScale = pcall(require, "entity_scale")
end
if not ok_es then
    EntityScale = nil
end

local ColliderDebug = {}

ColliderDebug.PLAYER_RADIUS = 2.0    -- u: raio do colisor circular padrão do jogador
ColliderDebug.BODYBLOCK_DIST = 6.5   -- u: distância padrão de bloqueio entre centros

-- Candidatos de campo para a posição do último snapshot do servidor. O SDK
-- atual expõe server_x/server_y; os demais nomes cobrem variações de versão.
local SNAPSHOT_X_KEYS = { "server_x", "snapshot_x", "authoritative_x", "last_server_x" }
local SNAPSHOT_Y_KEYS = { "server_y", "snapshot_y", "authoritative_y", "last_server_y" }

-- Candidatos de campo para o raio físico de projéteis (quando replicado).
local PROJECTILE_RADIUS_KEYS = { "radius", "hitbox_radius", "projectile_radius", "collision_radius", "body_radius" }

local function get_prop(ent, key)
    if not ent then return nil end
    if ent.get then
        local v = ent:get(key)
        if v ~= nil then return v end
    end
    if ent[key] ~= nil then return ent[key] end
    return ent.properties and ent.properties[key] or nil
end

local function first_number(ent, keys)
    for _, key in ipairs(keys) do
        local v = tonumber(get_prop(ent, key))
        if v ~= nil then return v end
    end
    return nil
end

--- Posição (x, y) do último snapshot do servidor para a entidade, ou nil se o
--- SDK não expuser coordenadas autoritativas separadas da posição interpolada.
function ColliderDebug.snapshot_pos(ent)
    local sx = first_number(ent, SNAPSHOT_X_KEYS)
    local sy = first_number(ent, SNAPSHOT_Y_KEYS)
    if sx ~= nil and sy ~= nil then return sx, sy end
    return nil
end

--- Rótulo de identificação do obstáculo (nome do blueprint nos dados do mapa).
function ColliderDebug.obstacle_tag(obs)
    if not obs then return "?" end
    local tag = obs.blueprint or obs.name or obs.id
    if tag == nil then tag = obs.collision_type or "?" end
    return tostring(tag)
end

--- Raio físico do projétil em unidades, ou nil quando o protocolo não expõe.
function ColliderDebug.projectile_radius(ent)
    local r = tonumber(get_prop(ent, "radius"))
    if r == nil then
        r = first_number(ent, PROJECTILE_RADIUS_KEYS)
    end
    if r and r > 0 then return r end
    return nil
end

local function set_color(r, g, b, a)
    love.graphics.setColor(r, g, b, a or 1)
end

local function draw_label(text, x, y, font)
    if font then love.graphics.setFont(font) end
    set_color(0, 0, 0, 0.75)
    love.graphics.print(text, x + 1, y + 1)
    set_color(1, 1, 1, 0.95)
    love.graphics.print(text, x, y)
end

local function is_crate_obstacle(obs)
    local bp = tostring(obs.blueprint or obs.name or "")
    return bp:find("crate", 1, true) ~= nil or obs.collision_type == "destructible"
end

--- Desenha o contorno de um obstáculo replicado (coords em pixels de tela do mundo).
function ColliderDebug.draw_obstacle(obs, scale, font)
    if not obs then return end
    local s = scale or 8
    local ox = (tonumber(obs.x) or 0) * s
    local oy = (tonumber(obs.y) or 0) * s

    if obs.shape == "circle" then
        local r = (tonumber(obs.radius) or 0) * s
        if r <= 0 then return end
        set_color(0.25, 0.85, 0.75, 0.12)
        love.graphics.circle("fill", ox, oy, r)
        set_color(0.25, 0.85, 0.75, 0.95)
        love.graphics.setLineWidth(2)
        love.graphics.circle("line", ox, oy, r)
        draw_label(ColliderDebug.obstacle_tag(obs), ox + r + 4, oy - r, font)
    elseif obs.shape == "aabb" then
        local w = (tonumber(obs.width) or 0) * s
        local h = (tonumber(obs.height) or 0) * s
        if w <= 0 or h <= 0 then return end
        local x0, y0 = ox - w / 2, oy - h / 2
        if is_crate_obstacle(obs) then
            set_color(1.0, 0.55, 0.15, 0.12)
            love.graphics.rectangle("fill", x0, y0, w, h)
            set_color(1.0, 0.55, 0.15, 0.95)
        else
            set_color(0.25, 0.55, 1.0, 0.10)
            love.graphics.rectangle("fill", x0, y0, w, h)
            set_color(0.25, 0.55, 1.0, 0.95)
        end
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", x0, y0, w, h)
        draw_label(ColliderDebug.obstacle_tag(obs), x0, y0 - 14, font)
    end
end

--- Colisor físico (raio por entidade, padrão 2,0u) + anel de bloqueio nos pés do jogador.
-- `blocked` acende o anel em vermelho quando outro jogador está dentro do alcance.
function ColliderDebug.draw_player(ent, scale, is_local, blocked)
    if not ent or not ent.x or not ent.y then return end
    local s = scale or 8
    local px, py = ent.x * s, ent.y * s
    local player_r = (EntityScale and EntityScale.get_collider_radius(ent)) or ColliderDebug.PLAYER_RADIUS
    local body_r = (EntityScale and EntityScale.get_body_radius(ent)) or (ColliderDebug.BODYBLOCK_DIST * 0.5)

    -- Anel de bloqueio (2 * body_radius para manter compatibilidade visual com 6,5u no padrão 3,25u)
    local block_r = (body_r * 2) * s
    if blocked then
        set_color(1.0, 0.15, 0.15, 0.55)
        love.graphics.setLineWidth(2.5)
    else
        set_color(1.0, 0.35, 0.9, 0.28)
        love.graphics.setLineWidth(1.5)
    end
    love.graphics.circle("line", px, py, block_r)

    -- Colisor físico (ex.: 2,0u padrão, 2,4u Tank)
    set_color(0.2, 0.95, 0.45, 0.18)
    love.graphics.circle("fill", px, py, player_r * s)
    set_color(0.2, 0.95, 0.45, 0.95)
    love.graphics.setLineWidth(2)
    love.graphics.circle("line", px, py, player_r * s)

    if is_local then
        -- Marcador da posição desenhada (predita/interpolada)
        set_color(0.2, 0.85, 1.0, 0.95)
        love.graphics.setLineWidth(2)
        local d = 10
        love.graphics.polygon("line", px, py - d, px + d, py, px, py + d, px - d, py)
    end
end

--- Marcadores de divergência do jogador local: posição desenhada vs. snapshot.
function ColliderDebug.draw_local_markers(ent, scale, font)
    if not ent or not ent.x or not ent.y then return end
    local s = scale or 8
    local px, py = ent.x * s, ent.y * s

    local sx, sy = ColliderDebug.snapshot_pos(ent)
    if sx == nil then
        -- SDK sem posição autoritativa exposta: ao menos marca a posição desenhada
        draw_label("PRED (sem snapshot)", px + 14, py - 20, font)
        return
    end

    local wx, wy = sx * s, sy * s
    -- Linha de divergência predito -> snapshot
    set_color(1.0, 0.85, 0.2, 0.6)
    love.graphics.setLineWidth(1.5)
    love.graphics.line(px, py, wx, wy)

    -- Quadrado do snapshot do servidor
    set_color(1.0, 0.85, 0.2, 0.95)
    love.graphics.rectangle("line", wx - 8, wy - 8, 16, 16)
    draw_label("SRV", wx + 10, wy - 8, font)

    local dist = math.sqrt((sx - ent.x) ^ 2 + (sy - ent.y) ^ 2)
    draw_label(string.format("div %.2fu", dist), px + 14, py - 34, font)
end

--- Raio físico do projétil quando o SDK/servidor o replica para o cliente.
function ColliderDebug.draw_projectile(ent, scale, font)
    if not ent or not ent.x or not ent.y then return end
    local r_world = ColliderDebug.projectile_radius(ent)
    if not r_world then return end
    local s = scale or 8
    local px, py = ent.x * s, ent.y * s
    local r = r_world * s
    set_color(1.0, 0.3, 0.3, 0.14)
    love.graphics.circle("fill", px, py, r)
    set_color(1.0, 0.3, 0.3, 0.95)
    love.graphics.setLineWidth(2)
    love.graphics.circle("line", px, py, r)
    draw_label(string.format("r=%.2f", r_world), px + r + 4, py - r, font)
end

--- Ponto de entrada do overlay. opts:
--   obstacles   tabela ou função que retorna a lista de loci.get_obstacles()
--   entities    lista de entidades da rede (loci.get_entities())
--   my_entity   entidade local (loci.get_my_entity())
--   scale       pixels de tela por unidade do mundo (VISUAL_SCALE)
--   font        fonte opcional para os rótulos
--   is_player   predicado de jogador vivo (ex.: is_alive_player do main.lua)
--   is_projectile predicado de projétil (ex.: VfxSystem.is_projectile_entity)
function ColliderDebug.draw(opts)
    opts = opts or {}
    local s = tonumber(opts.scale) or 8

    local obstacles = opts.obstacles
    if type(obstacles) == "function" then obstacles = obstacles() end
    for _, obs in ipairs(obstacles or {}) do
        ColliderDebug.draw_obstacle(obs, s, opts.font)
    end

    local entities = opts.entities or {}
    local players = {}
    for _, ent in ipairs(entities) do
        if opts.is_player and opts.is_player(ent) then
            players[#players + 1] = ent
        end
    end

    -- Posições em unidades do mundo para o teste de bloqueio par a par
    local feet = {}
    for i, ent in ipairs(players) do
        feet[i] = { x = ent.x or 0, y = ent.y or 0 }
    end
    local block_r = ColliderDebug.BODYBLOCK_DIST
    for i, ent in ipairs(players) do
        local blocked = false
        for j = 1, #feet do
            if i ~= j then
                local pair_block_r = (EntityScale and EntityScale.get_bodyblock_dist(ent, players[j])) or block_r
                local dx = feet[i].x - feet[j].x
                local dy = feet[i].y - feet[j].y
                if dx * dx + dy * dy <= pair_block_r * pair_block_r then
                    blocked = true
                    break
                end
            end
        end
        ColliderDebug.draw_player(ent, s, opts.my_entity ~= nil and ent.id == opts.my_entity.id, blocked)
    end

    for _, ent in ipairs(entities) do
        if opts.is_projectile and opts.is_projectile(ent) then
            ColliderDebug.draw_projectile(ent, s, opts.font)
        end
    end

    if opts.my_entity then
        ColliderDebug.draw_local_markers(opts.my_entity, s, opts.font)
    end

    love.graphics.setLineWidth(1)
    set_color(1, 1, 1, 1)
end

return ColliderDebug
