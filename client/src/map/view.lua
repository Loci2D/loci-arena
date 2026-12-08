-- Contexto de desenho compartilhado pelos efeitos do mapa (map_fx, map_quake).
--
-- Tudo nos efeitos é medido em pixels do mapa (1200x800). View converte para a tela do mundo
-- e guarda o que o main.lua informa uma vez em init():
--   origin_x, origin_y  canto do mapa na tela do mundo
--   scale               px de tela por px do mapa
--   map                 src/arena_map.lua
--   is_player(ent)      jogador vivo (não projétil)
--   tick_rate()         ticks por segundo do servidor

local View = {}

local cfg = nil

function View.init(c)
    cfg = c
end

function View.ready()
    return cfg ~= nil and cfg.map ~= nil
end

function View.map()
    return cfg.map
end

function View.scale()
    return cfg.scale
end

function View.is_player(ent)
    return cfg.is_player(ent)
end

function View.tick_rate()
    return (cfg.tick_rate and cfg.tick_rate()) or 30
end

--- px do mapa -> tela do mundo
function View.sx(px) return cfg.origin_x + px * cfg.scale end
function View.sy(py) return cfg.origin_y + py * cfg.scale end

--- unidades do mundo -> px do mapa
function View.to_px(x, y)
    local M = cfg.map
    return ((x or 0) - M.MIN_X) * M.PX_PER_UNIT, ((y or 0) - M.MIN_Y) * M.PX_PER_UNIT
end

--- Retângulo cheio em px do mapa (w e h padrão 1), alinhado à grade de pixels do mapa.
function View.px_rect(x, y, w, h)
    w = w or 1
    local sc = cfg.scale
    love.graphics.rectangle("fill", View.sx(math.floor(x)), View.sy(math.floor(y)), w * sc, (h or w) * sc)
end

--- Propriedade de uma entidade da rede (tabela, objeto com get ou properties).
function View.prop(ent, key)
    if not ent then return nil end
    return (ent.get and ent:get(key)) or ent[key] or (ent.properties and ent.properties[key])
end

function View.random(a, b)
    return a + love.math.random() * (b - a)
end

function View.pick(list)
    return list[love.math.random(1, #list)]
end

--- Imagem do disco com filtro "nearest", ou nil (com aviso) se não existir.
function View.load_image(path)
    if not (love and love.graphics and love.graphics.newImage) then
        return nil
    end
    local ok, img = pcall(love.graphics.newImage, path)
    if not ok then
        print("[Mapa] imagem não encontrada: " .. tostring(path))
        return nil
    end
    img:setFilter("nearest", "nearest")
    return img
end

--- Imagem gerada em código: paint(image_data) pinta os pixels.
function View.new_image(w, h, paint)
    if not (love and love.image and love.image.newImageData and love and love.graphics and love.graphics.newImage) then
        return nil
    end
    local d = love.image.newImageData(w, h)
    paint(d)
    local im = love.graphics.newImage(d)
    im:setFilter("nearest", "nearest")
    return im
end

--- Pinta um pixel se estiver dentro da imagem.
function View.put(d, x, y, c, a)
    if x >= 0 and y >= 0 and x < d:getWidth() and y < d:getHeight() then
        d:setPixel(x, y, c[1], c[2], c[3], a or 1)
    end
end

function View.set_color(c, a)
    love.graphics.setColor(c[1], c[2], c[3], a or 1)
end

--- Remove de trás para frente os itens em que step(item, dt) devolve false.
function View.update_list(list, dt, step)
    for i = #list, 1, -1 do
        if not step(list[i], dt) then table.remove(list, i) end
    end
end

return View
