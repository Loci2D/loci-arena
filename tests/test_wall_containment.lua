-- Regressão: jogador nunca pode ficar dentro de muro/abismo nem atravessar
-- paredes finas (guarda-corpo da ponte) — bug "atravessa a ponte e sai do mapa".
--
-- Cadeia do bug original:
--   1. bodyblock/engine colocava o jogador dentro de célula '#'/'~' (só clamp de
--      limites, sem checagem de walkability);
--   2. project_step devolvia o passo cru quando o início era não-livre;
--   3. resolve_walkable/nearest_free teleportava para a célula livre mais próxima,
--      que podia ficar do outro lado de um muro fino.
package.path = "./server/scripts/default_arena/?.lua;./?.lua;" .. package.path

local failures = 0
local function check(cond, msg)
    if cond then
        print("  [PASS] " .. msg)
    else
        failures = failures + 1
        print("  [FAIL] " .. msg)
    end
end

local state = { tick = 0, entities = {} }
local function make_pos_ud(e)
    return { x = e.x, y = e.y,
        x_float = function() return e.x end,
        y_float = function() return e.y end }
end
_G.dpairs = pairs
_G.Loci = {
    Log = { info = function() end, warn = function() end, error = function(m) print("ERR", m) end },
    get_entity_position = function(id)
        local e = state.entities[id]
        return e and make_pos_ud(e) or nil
    end,
    get_velocity = function(id)
        local e = state.entities[id]
        return e and { x = e.vx, y = e.vy } or nil
    end,
    get_entity_property = function(id, key)
        local e = state.entities[id]
        return e and e.props[key] or nil
    end,
    get_entities_in_radius = function() return {} end,
    Commands = {
        set_position = function(id, v) local e = state.entities[id] if e then e.x, e.y = v.x, v.y end end,
        set_velocity = function(id, v) local e = state.entities[id] if e then e.vx, e.vy = v.x, v.y end end,
        set_property = function(id, k, v) local e = state.entities[id] if e then e.props[k] = tostring(v) end end,
        destroy_entity = function(id) state.entities[id] = nil end,
        spawn_static_obstacle = function() return 1 end,
        destroy_static_obstacle = function() end,
    }
}

dofile("server/scripts/default_arena/main.lua")
local ArenaMap = require("core.arena_map")
local ArenaBounds = require("core.arena_bounds")
local R = ArenaBounds.PLAYER_COLLIDER_RADIUS

local function spawn(id, x, y)
    state.entities[id] = { id = id, x = x, y = y, vx = 0, vy = 0, radius = 2.0, props = {} }
    on_player_join(id)
    state.entities[id].x, state.entities[id].y = x, y
    return state.entities[id]
end

local blocked_after_tick = {}
local function step()
    state.tick = state.tick + 1
    on_tick(state.tick)
    -- Invariante: depois do on_tick nenhuma entidade pode restar em muro/abismo.
    -- (A engine pode empurrar corpos durante a integração física; o on_tick
    -- seguinte é responsável por restaurar a posição livre.)
    blocked_after_tick = {}
    for id, e in pairs(state.entities) do
        if not ArenaMap.circle_free(e.x, e.y, R) then
            blocked_after_tick[id] = { x = e.x, y = e.y, terr = ArenaMap.terrain_at(e.x, e.y) }
        end
    end
    for _, e in pairs(state.entities) do
        e.x = e.x + (e.vx or 0)
        e.y = e.y + (e.vy or 0)
        e.x = math.max(-498, math.min(498, e.x))
        e.y = math.max(-498, math.min(498, e.y))
    end
    -- colisão entidade-entidade da engine (empurra sem conhecer a grade Lua)
    local ids = {}
    for id in pairs(state.entities) do table.insert(ids, id) end
    table.sort(ids)
    for i = 1, #ids do
        for j = i + 1, #ids do
            local a, b = state.entities[ids[i]], state.entities[ids[j]]
            local dx, dy = b.x - a.x, b.y - a.y
            local dist = math.sqrt(dx * dx + dy * dy)
            local min_sum = a.radius + b.radius
            if dist < min_sum and dist > 1e-6 then
                local nx, ny = dx / dist, dy / dist
                local overlap = (min_sum - dist) * 0.5
                a.x, a.y = a.x - nx * overlap, a.y - ny * overlap
                b.x, b.y = b.x + nx * overlap, b.y + ny * overlap
                on_collision(a.id, b.id)
                a.x = math.max(-498, math.min(498, a.x)); a.y = math.max(-498, math.min(498, a.y))
                b.x = math.max(-498, math.min(498, b.x)); b.y = math.max(-498, math.min(498, b.y))
            end
        end
    end
end

local function reset()
    state.entities = {}
    state.tick = 0
end

print("mapa:", ArenaMap.NAME)

print("== project_step com início bloqueado não devolve passo cru ==")
do
    -- ponto dentro do muro da ponte (mata_mata_grande: parede norte y=-30..-28, x=0)
    local sx, sy = ArenaMap.project_step(0, -29, 0, -2)
    check(sx == 0 and sy == 0, "project_step em muro devolve (0,0), não o passo cru")
    sx, sy = ArenaMap.project_step(0, -40, 0, -2) -- dentro do abismo
    check(sx == 0 and sy == 0, "project_step no abismo devolve (0,0)")
end

print("== resolve_placement nunca coloca do outro lado de muro fino ==")
do
    -- Origem livre no deck (0,-26); alvo do outro lado do muro norte (0,-33, abismo).
    -- O resultado deve ficar do lado da origem (y >= lado do deck), nunca no abismo.
    local nx, ny, moved = ArenaBounds.resolve_placement(0, -26, 0, -33)
    check(moved, "resolve_placement sinaliza ajuste")
    check(ArenaMap.circle_free(nx, ny, R), "resolve_placement devolve ponto livre")
    check(ny > -30, string.format("resolve_placement não atravessa o muro norte (y=%.1f)", ny))

    -- Alvo livre: retorna sem ajuste
    local fx, fy, m2 = ArenaBounds.resolve_placement(0, -26, 0, -20)
    check(not m2 and fx == 0 and fy == -20, "resolve_placement com alvo livre é identidade")
end

print("== jogador dentro de muro/abismo é restaurado ao último ponto livre ==")
for _, c in ipairs({
    { x = 0, y = -29.5, dx = 0, dy = -1, label = "muro norte da ponte -> abismo" },
    { x = 0, y = -29.5, dx = 0, dy = 1,  label = "muro norte da ponte -> deck" },
    { x = 0, y = -40,   dx = 0, dy = -1, label = "abismo norte -> fora" },
    { x = 0, y = 30,    dx = 0, dy = 1,  label = "abismo sul -> fora" },
    { x = 0, y = 30,    dx = 0, dy = -1, label = "abismo sul -> deck" },
}) do
    reset()
    -- 60 ticks livres no deck para registrar last_safe, depois teleporta para dentro
    -- de muro/abismo (simula empurrão da engine/bodyblock).
    local p = spawn(1, 0, -20)
    on_move_intent(1, 0, -1)
    for _ = 1, 10 do step() end
    p.x, p.y = c.x, c.y
    local entered_void = false
    for t = 1, 60 do
        step()
        local terr = ArenaMap.terrain_at(p.x, p.y)
        if terr == ArenaMap.VOID then entered_void = true end
        if not ArenaMap.circle_free(p.x, p.y, R) then
            print(string.format("  [FAIL] %s: posição não-livre (%.1f,%.1f) terrain=%d tick %d",
                c.label, p.x, p.y, terr, t))
            failures = failures + 1
            break
        end
    end
    check(not entered_void, c.label .. ": nunca permanece no abismo")
    check(ArenaMap.circle_free(p.x, p.y, R),
        string.format("%s: posição final livre em (%.1f,%.1f)", c.label, p.x, p.y))
end

print("== bodyblock junto à ponte não coloca jogador em terreno bloqueado ==")
for _, cfg in ipairs({
    { bx = 0, by = -24, dx = 0, dy = -1, label = "B encostado no muro norte" },
    { bx = 0, by = 20,  dx = 0, dy = 1,  label = "B encostado no muro sul" },
    { bx = -20, by = -20, dx = -1, dy = -1, label = "B no canto NO da ponte" },
    { bx = 20, by = 20, dx = 1, dy = 1, label = "B no canto SE da ponte" },
}) do
    reset()
    local a = spawn(1, cfg.bx, cfg.by + (cfg.dy > 0 and -14 or 14))
    local b = spawn(2, cfg.bx, cfg.by)
    on_move_intent(1, cfg.dx, cfg.dy)
    on_move_intent(2, 0, 0)
    local bad = false
    for _ = 1, 120 do
        step()
        for id, b in pairs(blocked_after_tick) do
            print(string.format("  [FAIL] %s: id %d ficou em terreno bloqueado após on_tick (%.2f,%.2f) terr=%d",
                cfg.label, id, b.x, b.y, b.terr))
            failures = failures + 1
            bad = true
        end
        if bad then break end
    end
    for _, e in pairs(state.entities) do
        if not ArenaMap.circle_free(e.x, e.y, R) and ArenaMap.terrain_at(e.x, e.y) == ArenaMap.VOID then
            print(string.format("  [FAIL] %s: id %d permaneceu no abismo (%.2f,%.2f)", cfg.label, e.id, e.x, e.y))
            failures = failures + 1
            bad = true
        end
    end
    check(not bad, cfg.label .. ": 120 ticks sem terreno bloqueado persistente")
end

print("== varredura angular: andar em todas as direções a partir de pontos da ponte ==")
do
    -- Amostra pontos livres na região central (ponte + ilhotas + corredores) e anda
    -- em 16 direções por 40 ticks. O jogador nunca pode ficar em terreno bloqueado
    -- após o on_tick, nem no abismo, nem fora dos limites do mapa.
    local min_x, max_x = ArenaMap.MIN_X + R, ArenaMap.MAX_X - R
    local min_y, max_y = ArenaMap.MIN_Y + R, ArenaMap.MAX_Y - R
    local starts = 0
    local violations = 0
    for sx = -60, 60, 5 do
        for sy = -60, 60, 5 do
            if ArenaMap.circle_free(sx, sy, R) then
                starts = starts + 1
                for k = 0, 15 do
                    reset()
                    local p = spawn(1, sx, sy)
                    local ang = k * math.pi / 8
                    on_move_intent(1, math.cos(ang), math.sin(ang))
                    local ok = true
                    for _ = 1, 40 do
                        step()
                        local b = blocked_after_tick[1]
                        if b then
                            violations = violations + 1
                            print(string.format("  [FAIL] start (%.0f,%.0f) ang %d: bloqueado após tick em (%.2f,%.2f) terr=%d",
                                sx, sy, k, b.x, b.y, b.terr))
                            ok = false
                            break
                        end
                        if p.x < min_x - 1e-6 or p.x > max_x + 1e-6
                            or p.y < min_y - 1e-6 or p.y > max_y + 1e-6 then
                            violations = violations + 1
                            print(string.format("  [FAIL] start (%.0f,%.0f) ang %d: fora dos limites em (%.2f,%.2f)",
                                sx, sy, k, p.x, p.y))
                            ok = false
                            break
                        end
                    end
                    if not ok then break end
                end
                if violations > 10 then break end
            end
        end
        if violations > 10 then break end
    end
    check(violations == 0,
        string.format("varredura angular: %d pontos x 16 direções sem atravessar bordas", starts))
end

print("== limites externos do mapa bloqueiam a saída ==")
do
    reset()
    -- canto do mapa: andar direto para fora pelos dois eixos
    local p = spawn(1, ArenaMap.MAX_X - R - 0.5, 0)
    on_move_intent(1, 1, 0)
    for _ = 1, 60 do step() end
    check(p.x <= ArenaMap.MAX_X - R + 1e-6 and ArenaMap.circle_free(p.x, p.y, R),
        string.format("borda leste segura o jogador (x=%.2f, limite=%.2f)", p.x, ArenaMap.MAX_X - R))
    check(ArenaMap.terrain_at(p.x, p.y) == ArenaMap.FREE, "jogador na borda está em terreno livre")
end

print("== caminhada normal continua funcionando ==")
reset()
do
    local p = spawn(1, 0, 0)
    on_move_intent(1, 0, -1)
    for _ = 1, 30 do step() end
    check(p.y < -20 and ArenaMap.circle_free(p.x, p.y, R),
        string.format("jogador anda normalmente (y=%.1f)", p.y))
end

if failures == 0 then
    print(">>> Contenção de muros/abismo: todos os testes passaram <<<")
else
    print(">>> FALHAS: " .. failures)
    os.exit(1)
end
