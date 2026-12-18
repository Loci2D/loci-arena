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
for _, id in ipairs({ "mata_mata", "mata_mata_grande" }) do
    check(read("client/src/maps/" .. id .. ".lua") == read("server/scripts/default_arena/core/maps/" .. id .. ".lua"),
        "dados do mapa " .. id .. " idênticos no cliente e no servidor")
end

-- Face sul visível entre o guarda-corpo e o pé do arco. Aproximação pela margem
-- esquerda/direita, no trecho que antes permitia caminhar sobre a alvenaria.
do
    local map = dofile("server/scripts/default_arena/core/arena_map.lua")
    for _, case in ipairs({
        { id = "mata_mata_grande", edge = 31, y = 32 },
        { id = "mata_mata", edge = 23, y = 23 },
    }) do
        assert(map.use(case.id))
        for _, side in ipairs({ -1, 1 }) do
            local x = side * (case.edge + 4)
            assert(map.circle_free(x, case.y), "a margem deve continuar acessível")
            for _, dy in ipairs({ -1, 0, 1 }) do
                local dx, slide = map.project_step(x, case.y, -side * 16, dy)
                assert(side * (x + dx) >= case.edge + map.PLAYER_RADIUS,
                    case.id .. ": entrou pela lateral da face sul")
                assert(math.abs(slide - dy) < 1e-6, "deve deslizar pela lateral")
            end
        end
        local x = case.edge + 4
        local dx = map.project_step(-x, 2, 2 * x, 0)
        check(dx == 2 * x, case.id .. ": as duas cabeceiras permitem cruzar o tabuleiro")
    end
end

local M = dofile("server/scripts/default_arena/core/arena_map.lua")
assert(M.use("mata_mata")) -- o padrão do servidor é o mapa grande; aqui testamos o original primeiro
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

-- Partida bloqueada na ponte (célula livre, mas o colisor de raio 2 encosta no
-- guarda-corpo/abismo): o passo deve reposicionar na célula livre mais próxima
-- em vez de sair sem projeção e atravessar muros, abismo e o limite do mapa.
do
    local bx, by = -22, -17
    assert(M.cell_at(math.floor(bx - M.MIN_X), math.floor(by - M.MIN_Y)) == M.FREE,
        "cenário precisa de célula livre sob o centro")
    assert(not M.circle_free(bx, by), "cenário precisa de colisor bloqueado na ponte")
    local origin_x, origin_y = M.recover_position(bx, by)
    for k = 0, 7 do
        local a = k * math.pi / 4
        local sx, sy = M.project_step(bx, by, math.cos(a) * 2, math.sin(a) * 2)
        local lx, ly = origin_x + sx, origin_y + sy
        check(M.circle_free(lx, ly), string.format("passo bloqueado (dir %d) termina livre", k))
        check(math.abs(lx) <= M.MAX_X and math.abs(ly) <= M.MAX_Y,
            string.format("passo bloqueado (dir %d) não sai do mapa", k))
    end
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
package.loaded["core.arena_map"] = M -- ArenaBounds deve enxergar o mesmo mapa (original) deste teste
local AB = require("core.arena_bounds")
local cx, cy = AB.clamp_xy(400, -400)
check(cx == 148 and cy == -98, "clamp_xy respeita os limites do mapa por eixo")
local rx, ry, moved = AB.resolve_walkable(0, -80)
check(moved and M.circle_free(rx, ry), "resolve_walkable tira o jogador do abismo")

-- Obstáculos gerados (engine: jogadores e projéteis) batem com a grade sólida de movimento
local obs = dofile("server/scripts/default_arena/data/maps/mata_mata_obstacles.lua")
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
    check(ok_sandbox and sandbox_map and #sandbox_map.rows == sandbox_map.ROWS,
        "arena_map.lua carrega na sandbox sem pairs() nem next()")
end

-- ============================================================ Mapa grande (padrão do servidor)
print("\n=== Mapa grande: Mata-mata da Ayra 1800x1200 ===")
do
    local G = dofile("server/scripts/default_arena/core/arena_map.lua")
    check(G.NAME == "mata_mata_grande", "o servidor usa o mapa grande por padrão (core/map_config.lua)")
    check(G.MIN_X == -225 and G.MAX_X == 225 and G.MIN_Y == -150 and G.MAX_Y == 150, "limites 450x300u centrados na origem")
    check(#G.rows == G.ROWS and #G.rows[1] == G.COLS and G.COLS == 450 and G.ROWS == 300, "grade 450x300 células")
    check(#G.wells == 6 and #G.crates == 14 and #G.bushes == 44, "6 poços, 14 caixas e 44 moitas")

    for team, side in pairs({ ["1"] = -1, ["2"] = 1 }) do
        for i = 1, #G.spawns[team] do
            local x, y = G.spawn_point(team, i)
            assert(G.circle_free(x, y), "spawn " .. team .. "/" .. i .. " bloqueado")
            assert(x * side > 150, "spawn " .. team .. "/" .. i .. " fora da base")
        end
    end
    check(true, "spawns livres, azul à esquerda e vermelho à direita")

    -- Cada poço fica sobre chão (nem abismo nem muro)
    for i, w in ipairs(G.wells) do
        local cell = G.cell_at(math.floor(w[1] - G.MIN_X), math.floor(w[2] - G.MIN_Y))
        assert(cell == G.FREE, "poço " .. i .. " fora do chão livre")
    end
    check(true, "os 6 poços ficam sobre chão livre")

    -- Existe caminho entre as duas bases (busca em largura na grade, com o raio do jogador)
    local seen, q, head = {}, {}, 1
    local function key(x, y) return x * 10000 + y end
    local sx, sy = G.spawn_point("1", 1)
    sx, sy = math.floor(sx), math.floor(sy)
    q[1] = { sx, sy }
    seen[key(sx, sy)] = true
    local tx, ty = G.spawn_point("2", 1)
    local reached = false
    while head <= #q do
        local c = q[head]; head = head + 1
        if math.abs(c[1] - tx) <= 1 and math.abs(c[2] - ty) <= 1 then reached = true break end
        for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local nx, ny = c[1] + d[1], c[2] + d[2]
            if not seen[key(nx, ny)] and G.circle_free(nx + 0.5, ny + 0.5) then
                seen[key(nx, ny)] = true
                q[#q + 1] = { nx, ny }
            end
        end
    end
    check(reached, "existe caminho da base azul até a base vermelha")

    -- O abismo e a borda seguram o jogador
    local x, y = 0, 0
    for _ = 1, 400 do
        local dx, dy = G.project_step(x, y, 0, -2)
        x, y = x + dx, y + dy
    end
    check(G.circle_free(x, y) and y > G.MIN_Y, string.format("andar para o norte para antes da borda (y=%.1f)", y))

    -- Obstáculos do mapa grande (engine: jogadores e projéteis) batem com a grade sólida
    local obs_g = dofile("server/scripts/default_arena/data/maps/mata_mata_grande_obstacles.lua")
    local area_g = 0
    for _, o in ipairs(obs_g) do area_g = area_g + o.dimensions.width * o.dimensions.height end
    local solid_g = 0
    for cy = 0, G.ROWS - 1 do
        for cx = 0, G.COLS - 1 do
            if G.cell_at(cx, cy) == G.SOLID then solid_g = solid_g + 1 end
        end
    end
    check(area_g == solid_g and #obs_g == 83,
        string.format("%d obstáculos do mapa grande cobrem exatamente as %d células sólidas", #obs_g, solid_g))
end

-- ArenaBounds acompanha ArenaMap.use(...) dinamicamente + ArenaMap.reset_crates()
do
    local AM = require("core.arena_map")
    local AB2 = require("core.arena_bounds")

    assert(AM.use("mata_mata_grande"))
    local gx, gy = AB2.clamp_xy(-300, 200)
    check(gx == -223 and gy == 148, "ArenaBounds.clamp_xy acompanha mata_mata_grande dinamicamente")
    local pvx, pvy = AB2.project_velocity(-220, 0, -10, 0)
    check(math.abs(pvx - (-3)) < 1e-6 and pvy == 0, "ArenaBounds.project_velocity acompanha mata_mata_grande dinamicamente")

    assert(AM.use("mata_mata"))
    local sx, sy = AB2.clamp_xy(-300, 200)
    check(sx == -148 and sy == 98, "ArenaBounds.clamp_xy acompanha volta para mata_mata dinamicamente")

    assert(AM.set_crate_broken(1, true) and AM.crates[1].broken == true)
    AM.reset_crates()
    check(AM.crates[1].broken == false and next(AM.open_cells) == nil,
        "ArenaMap.reset_crates() restaura caixas e limpa open_cells")
end

-- MapEvents.on_player_join envia map_name imediatamente no join e no re-join
do
    local AM = require("core.arena_map")
    assert(AM.use("mata_mata_grande"))
    local sent_props = {}
    local saved_loci = _G.Loci
    _G.Loci = {
        get_entity_property = function(id, k) return sent_props[id] and sent_props[id][k] end,
        get_entity_position = function() return { x = 0, y = 0 } end,
        Commands = {
            set_property = function(id, k, v)
                sent_props[id] = sent_props[id] or {}
                sent_props[id][k] = v
            end,
            set_velocity = function() end,
            spawn_static_obstacle = function() return 1 end,
            destroy_static_obstacle = function() end,
        },
        Log = { info = function() end },
    }
    package.loaded["systems.map_events"] = nil
    local MapEvents = require("systems.map_events")
    MapEvents.on_player_join(42)
    check(sent_props[42] and sent_props[42].map_name == "mata_mata_grande",
        "MapEvents.on_player_join envia map_name imediatamente no join")
    sent_props[42].map_name = nil
    MapEvents.on_player_join(42)
    check(sent_props[42].map_name == "mata_mata_grande",
        "MapEvents.on_player_join reenvia map_name no re-join")
    _G.Loci = saved_loci
end

-- ArenaBounds suporta raio configurável por entidade (ex.: 2.4u do Warrior vs 2.0u padrão)
do
    local AM = require("core.arena_map")
    local AB2 = require("core.arena_bounds")
    assert(AM.use("mata_mata")) -- [-150, 150] x [-100, 100]

    local wx, wy = AB2.clamp_xy(-200, 150, 2.4)
    check(math.abs(wx - (-147.6)) < 1e-6 and math.abs(wy - 97.6) < 1e-6,
        "ArenaBounds.clamp_xy respeita raio 2.4 (-147.6, 97.6)")

    local pvx, pvy = AB2.project_velocity(-145, 0, -5, 0, 2.4)
    check(math.abs(pvx - (-2.6)) < 1e-6 and pvy == 0,
        "ArenaBounds.project_velocity limita deslocamento no raio 2.4")

    local rx, ry, rec = AB2.resolve_walkable(-149, 0, nil, 2.4)
    check(rec and math.abs(rx - (-147.6)) < 1e-6 and ry == 0,
        "ArenaBounds.resolve_walkable recupera posição para raio 2.4")

    local saved_loci = _G.Loci
    _G.Loci = {
        get_entity_radius = function(id) return id == 77 and 2.4 or 2.0 end,
        get_velocity = function() return { x = -5, y = 0 } end,
    }
    local px, py = AB2.predict_post_step_xy(77, -145, 0)
    check(math.abs(px - (-147.6)) < 1e-6 and py == 0,
        "ArenaBounds.predict_post_step_xy consulta Loci.get_entity_radius(77) == 2.4")
    _G.Loci = saved_loci
end

-- Paridade exata entre fast path (str_find) e fallback (M.cell_at) + respeito ao override de M.cell_at
do
    local AM_fast = dofile("server/scripts/default_arena/core/arena_map.lua")
    local AM_ref = dofile("server/scripts/default_arena/core/arena_map.lua")
    local orig_cell_at = AM_ref.cell_at
    AM_ref.cell_at = function(cx, cy) return orig_cell_at(cx, cy) end -- força caminho de referência

    local probes = {
        { 0, 0, 2, 0 },
        { 0, 0, 0, 2 },
        { -22, -17, 2, -1 },
        { 22, 17, -2, 1 },
        { -147.6, 0, -2, 0 },
        { 147.6, 0, 2, 0 },
        { -100, -10, 0, -2 },
        { -35, -18, 0, 2 },
        { -15, -5, 2, 2 },
        { 0, -80, 0, 2 },
        { -207.75, 0, 2, 0 },
        { -223, 148, -2, 2 },
    }
    for _, id in ipairs({ "mata_mata", "mata_mata_grande" }) do
        assert(AM_fast.use(id) and AM_ref.use(id))
        for _, broken in ipairs({ false, true }) do
            AM_fast.set_crate_broken(1, broken)
            AM_ref.set_crate_broken(1, broken)
            for _, rad in ipairs({ 2.0, 2.4 }) do
                for _, p in ipairs(probes) do
                    local x, y, sx, sy = p[1], p[2], p[3], p[4]
                    assert(AM_fast.circle_free(x, y, rad) == AM_ref.circle_free(x, y, rad),
                        string.format("paridade circle_free falhou (%s, r=%.1f, %.2f,%.2f)", id, rad, x, y))
                    local fx, fy = AM_fast.project_step(x, y, sx, sy, rad)
                    local rx, ry = AM_ref.project_step(x, y, sx, sy, rad)
                    assert(math.abs(fx - rx) < 1e-9 and math.abs(fy - ry) < 1e-9,
                        string.format("paridade project_step falhou (%s, r=%.1f, %.2f,%.2f)", id, rad, x, y))
                end
            end
        end
    end
    check(true, "paridade 100% entre fast path e referência em mata_mata e mata_mata_grande")

    -- Override explícito de M.cell_at continua funcionando
    local custom_calls = 0
    AM_fast.cell_at = function()
        custom_calls = custom_calls + 1
        return AM_fast.SOLID
    end
    assert(not AM_fast.circle_free(0, 0, 2.0) and custom_calls > 0)
    local sx, sy = AM_fast.project_step(0, 0, 2, 0, 2.0)
    assert(sx == 0 and sy == 0)
    check(true, "override de M.cell_at desativa fast path e é respeitado")
end

print("\n>>> Mapa principal: todos os testes passaram <<<")
