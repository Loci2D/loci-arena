-- Testes do mapa principal "Mata-mata da Ayra" (core/arena_map.lua + ArenaBounds + obstáculos).
package.path = "./server/scripts/default_arena/?.lua;./client/src/?.lua;./?.lua;" .. package.path

local function check(cond, msg)
    if not cond then error(msg or "assertion failed", 2) end
    print("  [PASS] " .. msg)
end

local function read(path)
    local f = assert(io.open(path, "rb"))
    local c = f:read("*a")
    f:close()
    return c
end

print("=== Mapa principal: Mata-mata da Ayra ===")

check(read("client/src/arena_map.lua") == read("server/scripts/default_arena/core/arena_map.lua"),
    "cópias do cliente e do servidor são idênticas")
check(read("client/src/arena_map_data.lua") == read("server/scripts/default_arena/core/arena_map_data.lua"),
    "dados gerados do cliente e do servidor são idênticos")

local M = dofile("server/scripts/default_arena/core/arena_map.lua")
check(M.MIN_X == -150 and M.MAX_X == 150 and M.MIN_Y == -100 and M.MAX_Y == 100, "limites 300x200u centrados na origem")
check(#M.rows == M.ROWS and #M.rows[1] == M.COLS, "grade 300x200 células")

-- Spawns livres e do lado certo
for team, side in pairs({ ["1"] = -1, ["2"] = 1 }) do
    for i = 1, #M.spawns[team] do
        local x, y = M.spawn_point(team, i)
        assert(M.circle_free(x, y), "spawn " .. team .. "/" .. i .. " bloqueado")
        assert(x * side > 100, "spawn " .. team .. "/" .. i .. " fora da base")
    end
end
check(true, "10 spawns livres, azul à esquerda e vermelho à direita")
check(M.circle_free(0, 0), "centro da ponte (0, 0) é livre")
local bx, by = M.nearest_free(-15, -5)
check(M.circle_free(bx, by) and (bx ~= -15 or by ~= -5), "nearest_free tira um ponto de dentro da caixa da ponte")

-- Abismo: andar para o norte a partir do caminho para na borda
do
    local x, y = -100, -10
    assert(M.circle_free(x, y))
    for _ = 1, 200 do
        local sx, sy = M.project_step(x, y, 0, -2)
        x, y = x + sx, y + sy
    end
    check(M.circle_free(x, y) and y > -70, string.format("abismo ao norte segura o jogador (parou em y=%.1f)", y))
end

-- Muro: caminhar contra a caixa a oeste do centro bloqueia e desliza
do
    local x, y = -2, -6
    assert(M.circle_free(x, y))
    for _ = 1, 30 do
        local sx, sy = M.project_step(x, y, -2, 0)
        x, y = x + sx, y + sy
    end
    check(M.circle_free(x, y) and x > -25, string.format("caixa na ponte bloqueia o avanço (x=%.1f)", x))
    local sx, sy = M.project_step(x, y, -2, -2)
    check(math.abs(sx) + math.abs(sy) > 0, "movimento diagonal desliza ao longo do obstáculo")
end

-- Dash longo não atravessa o vão do abismo entre a ilha e a ponte
do
    local sx, sy = M.project_step(-20, -45, 40, 0)
    check(M.circle_free(-20 + sx, -45 + sy), "dash de 40u não termina dentro do abismo")
end

-- Ponte liga as duas bases (busca em largura na grade com raio do jogador)
do
    local seen, q, head = {}, {}, 1
    local function key(x, y) return x * 1000 + y end
    local sx, sy = M.spawn_point("1", 1)
    sx, sy = math.floor(sx), math.floor(sy)
    q[1] = { sx, sy }
    seen[key(sx, sy)] = true
    local tx, ty = M.spawn_point("2", 1)
    local reached = false
    while head <= #q do
        local c = q[head]; head = head + 1
        if math.abs(c[1] - tx) <= 1 and math.abs(c[2] - ty) <= 1 then reached = true break end
        for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local nx, ny = c[1] + d[1], c[2] + d[2]
            if not seen[key(nx, ny)] and M.circle_free(nx + 0.5, ny + 0.5) then
                seen[key(nx, ny)] = true
                q[#q + 1] = { nx, ny }
            end
        end
    end
    check(reached, "existe caminho da base azul até a base vermelha")
end

-- ArenaBounds usa o mapa
_G.Loci = nil
package.loaded["core.arena_map"] = nil
local AB = require("core.arena_bounds")
local cx, cy = AB.clamp_xy(400, -400)
check(cx == 148 and cy == -98, "clamp_xy respeita os limites do mapa por eixo")
local rx, ry, moved = AB.resolve_walkable(0, -80)
check(moved and M.circle_free(rx, ry), "resolve_walkable tira o jogador do abismo")

-- Obstáculos gerados (engine: jogadores e projéteis) batem com a grade sólida de movimento
local obs = dofile("server/scripts/default_arena/data/arena_obstacles_map.lua")
local area = 0
for _, o in ipairs(obs) do area = area + o.dimensions.width * o.dimensions.height end
local solid = 0
for _, r in ipairs(M.rows) do local _, n = r:gsub("#", "") solid = solid + n end
check(#obs > 0 and area == solid, string.format("%d obstáculos cobrem exatamente as %d células sólidas", #obs, solid))

-- Tampo das caixas: vindo de cima, o pé chega até a faixa de cima da caixa (vista low top-down)
-- Caixa da rota em px x 440..480, y 320..360 -> mundo x -40..-30, y -20..-10. Tampo cortado = 18 px = 4.5u.
check(M.circle_free(-35, -18) and not M.circle_free(-35, -17.5), "vindo de cima, o pé entra 2u no tampo da caixa (antes parava 2u acima dela)")
check(not M.circle_free(-35, -13), "a base da caixa continua sólida")

-- Carregamento seguro na sandbox (sem pairs() e sem next() globais)
do
    local saved_pairs, saved_next = _G.pairs, _G.next
    _G.pairs, _G.next = nil, nil
    local ok_sandbox, sandbox_map = pcall(dofile, "server/scripts/default_arena/core/arena_map.lua")
    _G.pairs, _G.next = saved_pairs, saved_next
    check(ok_sandbox and sandbox_map and #sandbox_map.rows == M.ROWS,
        "arena_map.lua carrega na sandbox sem pairs() nem next()")
end

print("\n>>> Mapa principal: todos os testes passaram <<<")
