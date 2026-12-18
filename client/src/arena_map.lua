-- Mapa da arena (família "Mata-mata da Ayra"): colisão com muros e abismo, caixas, moitas e
-- spawns, sobre os dados gerados em maps/<id>.lua.
--
-- O MESMO arquivo existe em client/src/arena_map.lua e em server/scripts/default_arena/core/
-- (cliente e VFS do servidor não compartilham módulos; tests/test_arena_map.lua confere que as
-- cópias são idênticas). Cliente e servidor rodam este código com os mesmos dados, então a
-- previsão de movimento do cliente bate com o servidor.
--
-- Mapas: o servidor escolhe em core/map_config.lua e avisa os clientes (propriedade map_name);
-- o cliente troca com M.use(id). Os campos de dados (NAME, MIN_X, COLS, crates, bushes, spawns,
-- wells, rows...) ficam no próprio módulo e são trocados no lugar, então quem guardou uma
-- referência a ArenaMap continua válido. As funções chamam umas às outras por M.* para que os
-- testes possam trocar cell_at.

local M = {}

M.MAPS = { "mata_mata", "mata_mata_grande" }
M.DEFAULT_MAP = "mata_mata"

-- Regras compartilhadas entre cliente e servidor
M.BUSH_MARGIN = 1             -- u: folga em volta da célula da moita para contar como "dentro"
M.BUSH_REVEAL_SECONDS = 1.5   -- quem ataca ou apanha dentro da moita fica visível por este tempo

-- Tipos de célula
M.FREE, M.SOLID, M.VOID = 0, 1, 2

local floor, max, min, sqrt, cos, sin, pi = math.floor, math.max, math.min, math.sqrt, math.cos, math.sin, math.pi
local str_byte, str_find = string.byte, string.find
local BYTE_FREE, BYTE_SOLID = string.byte("."), string.byte("#")
local STEP_LEN = 0.5          -- u por sub-passo em project_step
local SEARCH_STEP = 0.5       -- u entre os anéis de nearest_free
local SEARCH_RINGS = 80       -- até 40u
local SEARCH_DIRECTIONS = 16

-- Campos copiados dos dados gerados (lista fixa: o sandbox do servidor não tem pairs/next)
local DATA_KEYS = {
    "NAME", "PX_PER_UNIT", "WIDTH_PX", "HEIGHT_PX", "COLS", "ROWS",
    "MIN_X", "MAX_X", "MIN_Y", "MAX_Y", "PLAYER_RADIUS",
    "spawns", "wells", "crates", "bushes", "rows",
}

local function cell_index(cx, cy)
    return cy * M.COLS + cx
end

-- Os dados ficam em core/maps/ no servidor e em src/maps/ no cliente.
local function require_map_data(id)
    local ok, data = pcall(require, "core.maps." .. id)
    if ok then return data end
    ok, data = pcall(require, "src.maps." .. id)
    if ok then return data end
    return nil
end

-- Células sólidas dentro do retângulo de cada caixa
local function index_crate_cells()
    for _, c in ipairs(M.crates) do
        c.cells = {}
        c.broken = false
        for cy = c.y0 - M.MIN_Y, c.y1 - M.MIN_Y - 1 do
            for cx = c.x0 - M.MIN_X, c.x1 - M.MIN_X - 1 do
                if string.byte(M.rows[cy + 1], cx + 1) == BYTE_SOLID then
                    c.cells[#c.cells + 1] = cell_index(cx, cy)
                end
            end
        end
    end
end

--- Troca o mapa em uso. Retorna true se os dados do mapa existem.
function M.use(id)
    local data = id and require_map_data(id)
    if not data then return false end
    for _, k in ipairs(DATA_KEYS) do M[k] = data[k] end
    M.open_cells = {} -- células de caixa quebrada (abertas): [cy * COLS + cx] = true
    index_crate_cells()
    return true
end

--- Restaura todas as caixas para o estado inteiro (limpa células abertas).
function M.reset_crates()
    M.open_cells = {}
    if M.crates then
        for _, c in ipairs(M.crates) do
            c.broken = false
        end
    end
end

-- Mapa inicial: o do core/map_config.lua (só existe no servidor) ou o padrão.
do
    local ok, config = pcall(require, "core.map_config")
    local wanted = ok and type(config) == "table" and config.map or nil
    if not M.use(wanted) and not M.use(M.DEFAULT_MAP) then
        error("arena_map: dados do mapa não encontrados")
    end
end

--- Tipo da célula (FREE, SOLID ou VOID). Fora do mapa conta como abismo.
function M.cell_at(cx, cy)
    if cx < 0 or cy < 0 or cx >= M.COLS or cy >= M.ROWS then return M.VOID end
    local b = string.byte(M.rows[cy + 1], cx + 1)
    if b == BYTE_FREE then return M.FREE end
    if b == BYTE_SOLID then
        return M.open_cells[cell_index(cx, cy)] and M.FREE or M.SOLID
    end
    return M.VOID
end

local default_cell_at = M.cell_at

local function rect_all_free(rows, cols, rows_cnt, min_cx, max_cx, min_cy, max_cy)
    if min_cx < 0 or min_cy < 0 or max_cx >= cols or max_cy >= rows_cnt then
        return false
    end
    local x1, x2 = min_cx + 1, max_cx + 1
    for cy = min_cy, max_cy do
        local pos = str_find(rows[cy + 1], "[^.]", x1)
        if pos and pos <= x2 then
            return false
        end
    end
    return true
end

--- Caixa quebrada (true) ou inteira (false): libera ou bloqueia as células dela na grade.
function M.set_crate_broken(id, broken)
    local c = M.crates[id]
    if not c then return false end
    for _, index in ipairs(c.cells) do
        M.open_cells[index] = broken and true or nil
    end
    c.broken = broken and true or false
    return true
end

--- Ids das caixas cujo retângulo toca o círculo (x, y, r), em ordem de id.
function M.crates_in_circle(x, y, r)
    local out = {}
    for id, c in ipairs(M.crates) do
        local dx = x - max(c.x0, min(c.x1, x))
        local dy = y - max(c.y0, min(c.y1, y))
        if dx * dx + dy * dy <= r * r then out[#out + 1] = id end
    end
    return out
end

--- Grupo da moita sob o ponto (x, y) do mundo, ou nil. margin alarga a célula (padrão BUSH_MARGIN).
function M.bush_at(x, y, margin)
    margin = margin or M.BUSH_MARGIN
    for _, b in ipairs(M.bushes) do
        if x >= b.x0 - margin and x <= b.x1 + margin and y >= b.y0 - margin and y <= b.y1 + margin then
            return b.group
        end
    end
    return nil
end

--- Tipo do terreno sob um ponto do mundo.
function M.terrain_at(x, y)
    return M.cell_at(floor(x - M.MIN_X), floor(y - M.MIN_Y))
end

--- true se um círculo de raio r centrado em (x, y) não toca muro nem abismo.
function M.circle_free(x, y, r)
    r = r or M.PLAYER_RADIUS
    local gx, gy = x - M.MIN_X, y - M.MIN_Y
    local r2 = r * r - 1e-9
    if M.cell_at == default_cell_at and str_find then
        local cols, rows_cnt = M.COLS, M.ROWS
        if gx <= 0 or gy <= 0 or gx >= cols or gy >= rows_cnt then
            return false
        end
        if gx * gx < r2 or gy * gy < r2
            or (cols - gx) * (cols - gx) < r2
            or (rows_cnt - gy) * (rows_cnt - gy) < r2 then
            return false
        end
        local min_cx = max(0, floor(gx - r))
        local max_cx = min(cols - 1, floor(gx + r))
        local min_cy = max(0, floor(gy - r))
        local max_cy = min(rows_cnt - 1, floor(gy + r))
        local x1, x2 = min_cx + 1, max_cx + 1
        local rows = M.rows
        local open_cells = M.open_cells
        for cy = min_cy, max_cy do
            local row = rows[cy + 1]
            local pos = str_find(row, "[^.]", x1)
            if pos and pos <= x2 then
                local dy = gy - max(cy, min(cy + 1, gy))
                local dy2 = dy * dy
                local row_off = cy * cols
                while pos and pos <= x2 do
                    local cx = pos - 1
                    if str_byte(row, pos) ~= BYTE_SOLID or not open_cells[row_off + cx] then
                        local dx = gx - max(cx, min(cx + 1, gx))
                        if dx * dx + dy2 < r2 then return false end
                    end
                    if pos >= x2 then break end
                    pos = str_find(row, "[^.]", pos + 1)
                end
            end
        end
        return true
    end
    for cy = floor(gy - r), floor(gy + r) do
        for cx = floor(gx - r), floor(gx + r) do
            if M.cell_at(cx, cy) ~= M.FREE then
                local dx = gx - max(cx, min(cx + 1, gx))
                local dy = gy - max(cy, min(cy + 1, gy))
                if dx * dx + dy * dy < r2 then return false end
            end
        end
    end
    return true
end

--- Preserva o lado da barreira quando há uma posição válida conhecida.
--- A busca por proximidade serve para posições antigas sem histórico utilizável.
function M.recover_position(x, y, previous_x, previous_y, r)
    if M.circle_free(x, y, r) then return x, y end
    if previous_x and previous_y and M.circle_free(previous_x, previous_y, r) then
        return previous_x, previous_y
    end
    return M.nearest_free(x, y, r)
end

--- Retorna só o deslocamento permitido a partir da origem livre.
--- Uma reposição inicial nunca deve compor a velocidade de caminhada ou dash.
function M.project_step(x, y, sx, sy, r)
    r = r or M.PLAYER_RADIUS
    sx, sy = sx or 0, sy or 0
    local len = sqrt(sx * sx + sy * sy)
    if len < 1e-9 then return 0, 0 end
    if M.cell_at == default_cell_at and str_find then
        local gx, gy = x - M.MIN_X, y - M.MIN_Y
        local gx2, gy2 = gx + sx, gy + sy
        if rect_all_free(
            M.rows, M.COLS, M.ROWS,
            floor(min(gx, gx2) - r), floor(max(gx, gx2) + r),
            floor(min(gy, gy2) - r), floor(max(gy, gy2) + r)
        ) then
            if math.abs(sx) < 1e-9 then sx = 0 end
            if math.abs(sy) < 1e-9 then sy = 0 end
            return sx, sy
        end
    end
    if not M.circle_free(x, y, r) then
        local nx, ny = M.nearest_free(x, y, r)
        if nx == x and ny == y then return 0, 0 end
        x, y = nx, ny
    end
    local n = max(1, math.ceil(len / STEP_LEN))
    local dx, dy = sx / n, sy / n
    local ax, ay = 0, 0
    for _ = 1, n do
        local cx, cy = x + ax, y + ay
        if M.circle_free(cx + dx, cy + dy, r) then
            ax, ay = ax + dx, ay + dy
        elseif dx ~= 0 and M.circle_free(cx + dx, cy, r) then
            ax = ax + dx
        elseif dy ~= 0 and M.circle_free(cx, cy + dy, r) then
            ay = ay + dy
        else
            break
        end
    end
    if math.abs(ax) < 1e-9 then ax = 0 end
    if math.abs(ay) < 1e-9 then ay = 0 end
    return ax, ay
end

--- Posição livre mais próxima de (x, y), procurando em anéis em volta do ponto.
function M.nearest_free(x, y, r)
    r = r or M.PLAYER_RADIUS
    if M.circle_free(x, y, r) then return x, y end
    for ring = 1, SEARCH_RINGS do
        local d = ring * SEARCH_STEP
        for k = 0, SEARCH_DIRECTIONS - 1 do
            local a = k * 2 * pi / SEARCH_DIRECTIONS
            local nx, ny = x + cos(a) * d, y + sin(a) * d
            if M.circle_free(nx, ny, r) then return nx, ny end
        end
    end
    return x, y
end

--- Ponto de spawn do time ("1" azul, "2" vermelho); index cicla pelos pontos do time.
function M.spawn_point(team, index)
    local list = M.spawns[tostring(team)] or M.spawns["1"]
    local i = ((tonumber(index) or 1) - 1) % #list + 1
    local p = list[i]
    return p[1], p[2]
end

return M
