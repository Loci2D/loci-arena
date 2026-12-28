-- Automated Test Suite: Arena Wall Collision & Netcode Prediction/Reconciliation
-- Card CXjaqwVl / PR #51
-- Note: Intentionally placed in scripts/ (outside server/scripts/default_arena/)
-- so loci2d does not bundle test code into map VFS or replays.

local function assert_near(actual, expected, eps, msg)
    eps = eps or 1e-4
    if math.abs((actual or 0) - expected) > eps then
        error(string.format("%s: expected %.6f, got %.6f (eps=%.6f)", msg or "assert_near", expected, actual or 0, eps), 2)
    end
end

local function assert_bounds(x, y, ctx)
    if x < -498.0 - 1e-6 or x > 498.0 + 1e-6 or y < -498.0 - 1e-6 or y > 498.0 + 1e-6 then
        error(string.format("%s: position out of [-498, +498]: (%.6f, %.6f)", ctx or "assert_bounds", x, y), 2)
    end
end

print("=== [1/4] Syntax Checks (loadfile) ===")
local files_to_syntax_check = {
    "server/scripts/default_arena/core/arena_bounds.lua",
    "server/scripts/default_arena/data/arena_obstacles.lua",
    "server/scripts/default_arena/main.lua",
    "server/scripts/default_arena/data/skills/whirlwind_dash.lua",
    "client/main.lua"
}
for _, path in ipairs(files_to_syntax_check) do
    local chunk, err = loadfile(path)
    if not chunk then
        error("Syntax error in " .. path .. ": " .. tostring(err))
    end
    print("  OK syntax: " .. path)
end

-- Helper to isolate package.loaded between server and client test runs
local base_loaded = {}
for k, v in pairs(package.loaded) do
    base_loaded[k] = v
end
local original_path = package.path
dofile("tests/open_arena_map.lua") -- arena aberta [-500, +500] para estes cenários
local original_cpath = package.cpath

local function reset_lua_env(map_name)
    for k in pairs(package.loaded) do
        if base_loaded[k] == nil then
            package.loaded[k] = nil
        end
    end
    package.path = original_path
    package.cpath = original_cpath
    if map_name then
        package.path = "./server/scripts/default_arena/?.lua;" .. original_path
        local map = require("core.arena_map")
        assert(map.use(map_name))
    else
        dofile("tests/open_arena_map.lua")
    end
end

-- ============================================================================
-- SERVER SIMULATION HARNESS (mirrors loci2d simulation.rs & intent_handler.rs)
-- ============================================================================
local function create_server_harness(map_name)
    reset_lua_env(map_name)
    package.path = "./server/scripts/default_arena/?.lua;" .. original_path

    local state = {
        tick = 0,
        entities = {},
        cmd_queue = nil, -- nil => immediate flush (intent handlers); table => deferred end-of-tick
        aoe_queries = {},
        max_pre_clamp_overshoot = 0.0
    }

    local function make_pos_ud(ent)
        return {
            x = ent.x,
            y = ent.y,
            x_float = function() return ent.x end,
            y_float = function() return ent.y end
        }
    end

    local function clamp_circle(x, y, radius)
        local r = radius or 2.0
        local smin, smax = -500.0 + r, 500.0 - r
        return math.max(smin, math.min(smax, x)), math.max(smin, math.min(smax, y))
    end

    local function apply_cmd(cmd)
        local e = state.entities[cmd.id]
        if cmd.kind == "destroy" then
            state.entities[cmd.id] = nil
            return
        end
        if not e then return end
        if cmd.kind == "pos" then
            e.x = cmd.x
            e.y = cmd.y
        elseif cmd.kind == "vel" then
            e.vx = cmd.x
            e.vy = cmd.y
        elseif cmd.kind == "prop" then
            e.props[cmd.key] = cmd.value
        end
    end

    local function push_or_apply(cmd)
        if state.cmd_queue then
            table.insert(state.cmd_queue, cmd)
        else
            apply_cmd(cmd)
        end
    end

    _G.dpairs = pairs
    _G.Loci = {
        Log = {
            info = function() end,
            warn = function() end,
            error = function(msg) print("[MockServer ERR] " .. tostring(msg)) end
        },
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
        get_entities_in_radius = function(pos, radius)
            table.insert(state.aoe_queries, { x = pos.x, y = pos.y, r = radius })
            local res = {}
            local r2 = radius * radius
            for id, e in pairs(state.entities) do
                local dx = e.x - pos.x
                local dy = e.y - pos.y
                if (dx * dx + dy * dy) <= r2 then
                    table.insert(res, id)
                end
            end
            return res
        end,
        Commands = {
            set_position = function(id, vec)
                push_or_apply({ kind = "pos", id = id, x = vec.x, y = vec.y })
            end,
            set_velocity = function(id, vec)
                push_or_apply({ kind = "vel", id = id, x = vec.x, y = vec.y })
            end,
            set_property = function(id, key, value)
                push_or_apply({ kind = "prop", id = id, key = key, value = tostring(value) })
            end,
            destroy_entity = function(id)
                push_or_apply({ kind = "destroy", id = id })
            end
        }
    }

    dofile("server/scripts/default_arena/main.lua")

    local harness = { state = state }

    function harness.spawn_player(id, x, y, move_speed)
        state.entities[id] = {
            id = id,
            x = x or 0,
            y = y or 0,
            vx = 0,
            vy = 0,
            radius = 2.0,
            props = {}
        }
        state.cmd_queue = nil
        on_player_join(id)
        if move_speed then
            state.entities[id].props["move_speed"] = tostring(move_speed)
        end
        state.entities[id].x = x or 0
        state.entities[id].y = y or 0
        return state.entities[id]
    end

    function harness.move_intent(id, dx, dy)
        state.cmd_queue = nil -- IntentHandler flushes immediately
        return on_move_intent(id, dx, dy)
    end

    function harness.action_intent(id, ability_id, aim_x, aim_y)
        state.cmd_queue = nil -- IntentHandler flushes immediately
        return on_action(id, ability_id, aim_x, aim_y)
    end

    function harness.step_tick()
        state.tick = state.tick + 1
        state.cmd_queue = {}

        -- Engine Step 0: Script on_tick (runs BEFORE velocity integration)
        on_tick(state.tick)

        -- Engine Step 1: Integrate velocity and record any pre-clamp overshoot
        for _, e in pairs(state.entities) do
            e.x = e.x + e.vx
            e.y = e.y + e.vy
            local ox = math.max(0, math.abs(e.x) - 498.0)
            local oy = math.max(0, math.abs(e.y) - 498.0)
            state.max_pre_clamp_overshoot = math.max(state.max_pre_clamp_overshoot, ox, oy)
            e.x, e.y = clamp_circle(e.x, e.y, e.radius)
        end

        -- Engine Step 3: Dynamic Entity-vs-Entity Collision
        local ids = {}
        for id in pairs(state.entities) do
            table.insert(ids, id)
        end
        table.sort(ids)
        for i = 1, #ids do
            for j = i + 1, #ids do
                local a = state.entities[ids[i]]
                local b = state.entities[ids[j]]
                local dx = b.x - a.x
                local dy = b.y - a.y
                local dist = math.sqrt(dx * dx + dy * dy)
                local min_sum = a.radius + b.radius
                if dist < min_sum then
                    local nx, ny = 1, 0
                    if dist > 1e-6 then
                        nx, ny = dx / dist, dy / dist
                    end
                    local overlap = (min_sum - dist) * 0.5
                    a.x = a.x - nx * overlap
                    a.y = a.y - ny * overlap
                    b.x = b.x + nx * overlap
                    b.y = b.y + ny * overlap
                    on_collision(a.id, b.id)
                    a.x, a.y = clamp_circle(a.x, a.y, a.radius)
                    b.x, b.y = clamp_circle(b.x, b.y, b.radius)
                end
            end
        end

        -- Engine End of Tick: CommandBuffer::flush_and_apply
        local queue = state.cmd_queue
        state.cmd_queue = nil
        for _, cmd in ipairs(queue) do
            apply_cmd(cmd)
        end
    end

    return harness
end

print("=== [2/4] Server Wall Collision & Dash Projection Tests ===")

-- Centro livre junto às duas faces da ponte; o guarda-corpo fica 2u além.
local bridges = {
    { map = "mata_mata", x = 20, south_x = -22, north = -16, south = 14, dash_x = -22 },
    { map = "mata_mata_grande", x = 29, north = -26, south = 23, dash_x = -29 },
}

for _, bridge in ipairs(bridges) do
    for _, outward in ipairs({ -1, 1 }) do
        local y = outward < 0 and bridge.north or bridge.south
        local x = outward > 0 and bridge.south_x or bridge.x
        local h = create_server_harness(bridge.map)
        local map = require("core.arena_map")
        local a = h.spawn_player(1, x, y, 2.2)
        local b = h.spawn_player(2, x, y - 2 * outward, 2.2)
        assert(h.move_intent(1, 0, outward))
        for tick = 1, 6 do
            h.step_tick()
            for _, p in ipairs({ a, b }) do
                assert(map.circle_free(p.x, p.y) and (p.y - y) * outward <= 1e-6,
                    bridge.map .. ": bodyblock crossed the rail at tick " .. tick)
            end
        end
        assert(math.abs(a.y - b.y) >= 6.5 - 1e-4, "blocked separation must move the free player")
        assert(h.move_intent(2, 0, -outward))
        local before = b.y
        h.step_tick()
        assert((b.y - before) * outward < 0, "players must be able to disengage")

        -- A aproximação diagonal desliza pela lateral. Inverter a direção deve
        -- liberar também o jogador que estava pressionando o guarda-corpo.
        assert(h.move_intent(1, 1, outward))
        h.step_tick()
        assert(a.x > x and math.abs(a.y - y) < 1e-6, "diagonal input must slide along the rail")
        assert(h.move_intent(1, 0, -outward))
        h.step_tick()
        assert((a.y - y) * outward < 0 and map.circle_free(a.x, a.y), "player must leave the rail")
    end

    for _, dash in ipairs({ false, true }) do
        local h = create_server_harness(bridge.map)
        local p = h.spawn_player(1, bridge.dash_x, bridge.north - 1, 2.2)
        if dash then
            assert(h.action_intent(1, 3, 1, 0))
        else
            assert(h.move_intent(1, 1, 0))
        end
        assert_near(p.vy, 0, 1e-6, "recovery must not enter requested velocity")
        for tick = 1, 6 do
            h.step_tick()
            assert_near(p.y, bridge.north, 1e-6, "one-time correction at tick " .. tick)
            assert_near(p.vy, 0, 1e-6, "horizontal movement must stay horizontal")
        end
        local expected_dx = dash and 40 or 6 * 2.2
        assert_near(p.x, bridge.dash_x + expected_dx, 1e-5, "full tangential travel")
    end
end

-- Test A: Walk at speed = 3.0 & speed = 3.2 (Arya) across all 4 walls with zero CommandBuffer lag
do
    for _, spd in ipairs({ 3.0, 3.2 }) do
        local h = create_server_harness()
        local p = h.spawn_player(1, 490.0, 0.0, spd)
        h.move_intent(1, 1, 0)

        for t = 1, 10 do
            h.step_tick()
            assert_bounds(p.x, p.y, "Walk +X speed=" .. spd)
        end

        assert_near(p.x, 498.0, 1e-4, "Stops right at +498 wall")
        assert_near(p.vx, 0.0, 1e-6, "Zero residual vx on +498 wall")
        assert_near(h.state.max_pre_clamp_overshoot, 0.0, 1e-6, "Projected velocity never overshot +498 pre-clamp (spd=" .. spd .. ")")

        -- Verify exact arrival tick also had vx == 0 (no 1-tick CommandBuffer lag)
        local h2 = create_server_harness()
        local p2 = h2.spawn_player(1, 493.0, 0.0, 3.0)
        h2.move_intent(1, 1, 0)
        h2.step_tick() -- moves 493 -> 496, queues vx = 2.0
        assert_near(p2.x, 496.0, 1e-5, "Tick 1 reaches 496")
        assert_near(p2.vx, 2.0, 1e-5, "Tick 1 broadcasts exact remaining distance 2.0")
        h2.step_tick() -- integrates 496 -> 498, flushes vx = 0
        assert_near(p2.x, 498.0, 1e-5, "Tick 2 arrives at 498")
        assert_near(p2.vx, 0.0, 1e-6, "Tick 2 arrival snapshot has vx == 0 immediately (no 1-tick lag)")

        -- Test -X, -Y, +Y walls as well
        local walls = {
            { x = -490, y = 0, dx = -1, dy = 0, ex = -498, ey = 0 },
            { x = 0, y = 490, dx = 0, dy = 1, ex = 0, ey = 498 },
            { x = 0, y = -490, dx = 0, dy = -1, ex = 0, ey = -498 }
        }
        for idx, w in ipairs(walls) do
            local hw = create_server_harness()
            local pw = hw.spawn_player(1, w.x, w.y, spd)
            hw.move_intent(1, w.dx, w.dy)
            for _ = 1, 10 do
                hw.step_tick()
                assert_bounds(pw.x, pw.y, "Wall case " .. idx)
            end
            assert_near(pw.x, w.ex, 1e-4, "Wall X case " .. idx)
            assert_near(pw.y, w.ey, 1e-4, "Wall Y case " .. idx)
            assert_near(pw.vx, 0.0, 1e-6, "Wall vx=0 case " .. idx)
            assert_near(pw.vy, 0.0, 1e-6, "Wall vy=0 case " .. idx)
            assert_near(hw.state.max_pre_clamp_overshoot, 0.0, 1e-6, "Zero overshoot case " .. idx)

            -- Immediate departure when reversing off the wall
            hw.move_intent(1, -w.dx, -w.dy)
            hw.step_tick()
            assert(math.abs(pw.x - w.ex) > 0.1 or math.abs(pw.y - w.ey) > 0.1, "Must reverse off wall immediately")
        end
    end
    print("  OK Walk limits, 0-lag arrival velocity & 4-wall recovery (speed 3.0 & 3.2)")
end

-- Test B: Diagonal wall slide & corner stop
do
    local h = create_server_harness()
    local p = h.spawn_player(1, 496.0, 10.0, 3.2)
    h.move_intent(1, 1, -1) -- Northeast
    for _ = 1, 5 do
        h.step_tick()
        assert_bounds(p.x, p.y, "Diagonal slide")
    end
    assert_near(p.x, 498.0, 1e-4, "Clamped X at 498 during Northeast wall slide")
    assert_near(p.vx, 0.0, 1e-6, "Normal vx zeroed on wall slide")
    assert(p.vy < -2.0 and p.y < 2.0, "Tangential vy preserved during wall slide")

    -- Corner lock (498, 498) moving Southeast
    local hc = create_server_harness()
    local pc = hc.spawn_player(1, 495.0, 495.0, 3.2)
    hc.move_intent(1, 1, 1)
    for _ = 1, 6 do
        hc.step_tick()
        assert_bounds(pc.x, pc.y, "Corner lock")
    end
    assert_near(pc.x, 498.0, 1e-4, "Corner X stops at 498")
    assert_near(pc.y, 498.0, 1e-4, "Corner Y stops at 498")
    assert_near(pc.vx, 0.0, 1e-6, "Corner vx == 0")
    assert_near(pc.vy, 0.0, 1e-6, "Corner vy == 0")
    assert_near(hc.state.max_pre_clamp_overshoot, 0.0, 1e-6, "Zero overshoot on corner")
    print("  OK Diagonal wall sliding and corner clamping")
end

-- Raio da AoE do dash (fonte: servidor), reaproveitado depois no teste de VFX do cliente
local WW_AOE_RADIUS = require("data.skills.whirlwind_dash").aoe_radius
local FURY_DATA = require("data.skills.fury_reward")
local BLADE_DATA = require("data.skills.blade_throw")

-- Test C: Whirlwind Dash (dash_speed/dash_duration_ticks vem de data/skills/whirlwind_dash.lua) — stationary, near wall, at wall, diagonal
do
    -- Stationary caster near right wall (player_intents[1] == nil)
    local h = create_server_harness()
    local p = h.spawn_player(1, 490.0, 0.0, 3.2)
    local ok, err = h.action_intent(1, 3, 1, 0) -- Slot 3 = whirlwind_dash
    assert(ok, "whirlwind_dash failed: " .. tostring(err))
    assert(#h.state.aoe_queries > 0, "whirlwind_dash must sample AoE")
    for _, q in ipairs(h.state.aoe_queries) do
        assert_bounds(q.x, q.y, "whirlwind_dash AoE query")
    end
    for _ = 1, 6 do
        h.step_tick()
        assert_bounds(p.x, p.y, "Stationary whirlwind_dash +X")
    end
    assert_near(p.x, 498.0, 1e-4, "Stationary dash stops at +498")
    assert_near(p.vx, 0.0, 1e-6, "Stationary dash velocity projected to 0")
    assert_near(h.state.max_pre_clamp_overshoot, 0.0, 1e-6, "Stationary dash zero pre-clamp overshoot")

    -- Caster starting already at x=496 aiming East (initial dash impulse > remaining 2 units)
    local h2 = create_server_harness()
    local p2 = h2.spawn_player(1, 496.0, 0.0, 3.2)
    assert(h2.action_intent(1, 3, 1, 0))
    assert(p2.vx <= 2.0 + 1e-6, "on_action immediately projects initial dash velocity <= 2.0")
    h2.step_tick()
    assert_near(p2.x, 498.0, 1e-5, "Lands cleanly at 498.0 on tick 1")
    assert_near(p2.vx, 0.0, 1e-6, "Dash velocity zeroed on arrival tick")

    -- Diagonal dash sliding along right wall
    local h3 = create_server_harness()
    local p3 = h3.spawn_player(1, 496.0, 0.0, 3.2)
    assert(h3.action_intent(1, 3, 1, -1)) -- Northeast
    for _ = 1, 4 do
        h3.step_tick()
        assert_bounds(p3.x, p3.y, "Diagonal whirlwind_dash")
    end
    assert_near(p3.x, 498.0, 1e-4, "Diagonal dash holds X=498")
    assert_near(p3.vx, 0.0, 1e-6, "Diagonal dash zeros outward X velocity")
    assert(p3.y < -10.0, "Diagonal dash slides smoothly along wall (-Y)")
    assert_near(h3.state.max_pre_clamp_overshoot, 0.0, 1e-6, "Diagonal dash zero pre-clamp overshoot")
    print("  OK whirlwind_dash (stationary, near-wall initial projection, diagonal slide, AoE clamp)")
end

-- Test D: High-speed dash_speed = 22.0 (Trello card CXjaqwVl criterion)
do
    local h = create_server_harness()
    local p = h.spawn_player(1, 460.0, 0.0, 3.2)
    local ArenaBounds = require("core.arena_bounds")
    local whirlwind = require("data.skills.whirlwind_dash")
    local CharFactory = require("systems.character_factory")

    -- First advance a tick so CharacterFactory tick syncs
    h.step_tick()
    h.state.cmd_queue = nil
    local ok = whirlwind.on_execute(1, 1, 0, {
        id = "whirlwind_dash_test22",
        range = 88.0, -- 4 ticks * 22.0
        aoe_radius = whirlwind.aoe_radius,
        damage = whirlwind.damage,
        damage_type = whirlwind.damage_type,
        dash_speed = 22.0
    })
    assert(ok, "dash_speed=22.0 execute failed")
    for _ = 1, 6 do
        h.step_tick()
        assert_bounds(p.x, p.y, "High speed dash 22.0")
    end
    assert_near(p.x, 498.0, 1e-4, "dash_speed=22.0 stops exactly at +498")
    assert_near(p.vx, 0.0, 1e-6, "dash_speed=22.0 stops pushing wall")
    assert_near(h.state.max_pre_clamp_overshoot, 0.0, 1e-6, "dash_speed=22.0 zero pre-clamp tunneling")

    -- Diagonal 22.0 into corner (498, 498) from (470, 470)
    local h2 = create_server_harness()
    local p2 = h2.spawn_player(1, 470.0, 470.0, 3.2)
    h2.step_tick()
    h2.state.cmd_queue = nil
    local whirlwind2 = require("data.skills.whirlwind_dash")
    assert(whirlwind2.on_execute(1, 1, 1, {
        id = "whirlwind_dash_test22_diag",
        range = 88.0,
        aoe_radius = whirlwind2.aoe_radius,
        damage = whirlwind2.damage,
        damage_type = whirlwind2.damage_type,
        dash_speed = 22.0
    }))
    for _ = 1, 6 do
        h2.step_tick()
        assert_bounds(p2.x, p2.y, "High speed diagonal dash 22.0 into corner")
    end
    assert_near(p2.x, 498.0, 1e-4, "Diagonal dash 22.0 stops X at 498")
    assert_near(p2.y, 498.0, 1e-4, "Diagonal dash 22.0 stops Y at 498")
    assert_near(h2.state.max_pre_clamp_overshoot, 0.0, 1e-6, "Diagonal dash 22.0 zero tunneling")
    print("  OK High-speed dash_speed=22.0 (straight & corner, zero tunneling)")
end

-- Test E: Player-vs-Player collision near arena boundary (calibrated bodyblock 6.5u & clamped)
do
    local h = create_server_harness()
    local p1 = h.spawn_player(1, 488.0, 0.0, 2.2)
    local p2 = h.spawn_player(2, 497.5, 0.0, 2.2)
    h.step_tick() -- populate last_tick_positions
    h.move_intent(1, 1, 0) -- P1 walks into P2 sitting against the right wall
    for _ = 1, 10 do
        h.step_tick()
        assert_bounds(p1.x, p1.y, "P1 near-wall collision")
        assert_bounds(p2.x, p2.y, "P2 near-wall collision")
        local dist = math.sqrt((p1.x - p2.x)^2 + (p1.y - p2.y)^2)
        assert(dist >= 6.49, string.format("Players overlapped near wall: dist=%.3f", dist))
    end
    assert(p2.x <= 498.0 + 1e-6 and p1.x <= 491.5 + 1e-3,
        string.format("P2 held in bounds (%.3f) and P1 blocked at >=6.5u behind P2 (%.3f)", p2.x, p1.x))
    print("  OK Player-vs-player collision near boundary preserves 6.5u separation & bounds")
end

-- Test E1: Calibrated Bodyblock (6.5u = 52px), Frontal Stop, Tangential Sliding, Mutual Collision & Dash Passthrough
do
    -- 1) Horizontal & Vertical frontal collision stop at exact 6.5u without penetration or jitter
    for _, case in ipairs({
        { name = "Horizontal", x1 = 0.0, y1 = 0.0, x2 = 12.0, y2 = 0.0, dx = 1, dy = 0 },
        { name = "Vertical",   x1 = 0.0, y1 = 0.0, x2 = 0.0,  y2 = 12.0, dx = 0, dy = 1 },
    }) do
        local h = create_server_harness()
        local p1 = h.spawn_player(1, case.x1, case.y1, 2.2)
        local p2 = h.spawn_player(2, case.x2, case.y2, 2.2)
        h.step_tick()
        h.move_intent(1, case.dx, case.dy)
        for _ = 1, 10 do
            h.step_tick()
            local dist = math.sqrt((p1.x - p2.x)^2 + (p1.y - p2.y)^2)
            assert(dist >= 6.49, string.format("%s frontal penetrated: dist=%.4f", case.name, dist))
        end
        local final_dist = math.sqrt((p1.x - p2.x)^2 + (p1.y - p2.y)^2)
        assert_near(final_dist, 6.5, 0.02, case.name .. " frontal contact distance")
        assert_near(p1.vx, 0.0, 1e-5, case.name .. " frontal vx zeroed")
        assert_near(p1.vy, 0.0, 1e-5, case.name .. " frontal vy zeroed")
        assert_near(p2.x, case.x2, 1e-4, case.name .. " stationary P2 unmoved X")
        assert_near(p2.y, case.y2, 1e-4, case.name .. " stationary P2 unmoved Y")
    end

    -- 2) Off-center / angled collision slides smoothly around stationary player without sticking or penetrating
    do
        local h = create_server_harness()
        local p1 = h.spawn_player(1, 0.0, 2.5, 2.2)
        local p2 = h.spawn_player(2, 10.0, 0.0, 2.2)
        h.step_tick()
        h.move_intent(1, 1, 0) -- Walking East while offset +2.5u in Y -> should slide up and around P2
        for _ = 1, 16 do
            h.step_tick()
            local dist = math.sqrt((p1.x - p2.x)^2 + (p1.y - p2.y)^2)
            assert(dist >= 6.49, string.format("Tangential slide penetrated: dist=%.4f", dist))
        end
        assert(p1.x > p2.x + 2.0, string.format("P1 must smoothly slide past P2 on +X (p1.x=%.2f, p2.x=%.2f)", p1.x, p2.x))
        assert(p1.y > 5.0, string.format("P1 must deflect along +Y perimeter while sliding (p1.y=%.2f)", p1.y))
        assert_near(p2.x, 10.0, 1e-4, "Stationary P2 stays fixed during P1 slide X")
        assert_near(p2.y, 0.0, 1e-4, "Stationary P2 stays fixed during P1 slide Y")
    end

    -- 3) Mutual head-on collision stops symmetrically at 6.5u with zero penetration
    do
        local h = create_server_harness()
        local p1 = h.spawn_player(1, -10.0, 0.0, 2.0)
        local p2 = h.spawn_player(2, 10.0, 0.0, 2.0)
        h.step_tick()
        h.move_intent(1, 1, 0)
        h.move_intent(2, -1, 0)
        for _ = 1, 10 do
            h.step_tick()
            local dist = math.sqrt((p1.x - p2.x)^2 + (p1.y - p2.y)^2)
            assert(dist >= 6.49, string.format("Mutual head-on penetrated: dist=%.4f", dist))
        end
        local final_dist = math.sqrt((p1.x - p2.x)^2 + (p1.y - p2.y)^2)
        assert_near(final_dist, 6.5, 0.02, "Mutual head-on stops at 6.5u")
        assert_near(p1.vx, 0.0, 1e-5, "Mutual P1 vx zeroed")
        assert_near(p2.vx, 0.0, 1e-5, "Mutual P2 vx zeroed")
    end

    -- 4) Whirlwind Dash passes cleanly through living player without interruption
    do
        local h = create_server_harness()
        local p1 = h.spawn_player(1, 0.0, 0.0, 2.2)
        local p2 = h.spawn_player(2, 12.0, 0.0, 2.2)
        h.step_tick()
        assert(h.action_intent(1, 3, 1, 0), "Whirlwind dash executes toward P2")
        local ww = require("data.skills.whirlwind_dash")
        for _ = 1, ww.dash_duration_ticks + 2 do
            h.step_tick()
        end
        assert(p1.x > p2.x + 10.0, string.format("Dash must pass straight through P2 (p1.x=%.2f, p2.x=%.2f)", p1.x, p2.x))
    end

    print("  OK Calibrated 6.5u bodyblock, tangential sliding, mutual collision & dash passthrough")
end

-- Test E2: on_move_intent updates player_intents during active dash (pre-existing bug fix)
do
    -- Case 1: Holding East -> dash -> release keys mid-dash -> must stop cleanly once dash ends
    local h1 = create_server_harness()
    local p1 = h1.spawn_player(1, 0.0, 0.0, 3.2)
    h1.move_intent(1, 1, 0) -- start walking +X
    h1.step_tick()
    assert(h1.action_intent(1, 3, 1, 0)) -- start whirlwind_dash (dash_duration_ticks ticks)
    h1.step_tick() -- tick 2 (mid-dash)
    assert(h1.move_intent(1, 0, 0)) -- player releases WASD during dash!
    local ww_data = require("data.skills.whirlwind_dash")
    assert_near(p1.vx, ww_data.dash_speed, 1e-5, "Dash velocity stays active mid-dash after key release")

    -- Advance past dash end (dash_duration_ticks + 2 more ticks of margin)
    for _ = 1, ww_data.dash_duration_ticks + 4 do
        h1.step_tick()
    end
    local x_after_dash = p1.x
    assert_near(p1.vx, 0.0, 1e-6, "Player stops cleanly after dash when keys released mid-dash")
    h1.step_tick()
    h1.step_tick()
    assert_near(p1.x, x_after_dash, 1e-6, "Player must not keep drifting after dash ends")

    -- Case 2: Holding East -> dash -> switch to West (-1, 0) mid-dash -> walks West after dash ends
    local h2 = create_server_harness()
    local p2 = h2.spawn_player(1, 0.0, 0.0, 3.2)
    h2.move_intent(1, 1, 0)
    h2.step_tick()
    assert(h2.action_intent(1, 3, 1, 0))
    h2.step_tick() -- tick 2 (mid-dash)
    assert(h2.move_intent(1, -1, 0)) -- switch intent to -X mid-dash
    local ww_data2 = require("data.skills.whirlwind_dash")
    assert_near(p2.vx, ww_data2.dash_speed, 1e-5, "Dash continues forward until duration expires")
    for _ = 1, ww_data2.dash_duration_ticks + 1 do
        h2.step_tick()
    end
    assert(p2.vx < -3.0, "Post-dash velocity switches to updated West intent instead of stale East intent")
    print("  OK on_move_intent updates intent mid-dash (stop & redirect after dash ends)")
end

-- Test E3: Slow CC & SlowZone [20,30]x[20,30] under deferred CommandBuffer
do
    local h = create_server_harness()
    require("systems.slow_zone").ENABLED = true -- desligada no mapa principal; ligada só neste cenário
    local p = h.spawn_player(1, 17.0, 25.0, 2.0)
    h.move_intent(1, 1, 0) -- Continuous straight East input (2.0 u/tick)

    -- Tick 1: integrates 17.0 -> 19.0; post_x during on_tick(1) was 19.0 (still outside [20,30])
    h.step_tick()
    assert_near(p.x, 19.0, 1e-5)
    assert_near(p.vx, 2.0, 1e-5)
    assert(p.props["slowed_until"] == "0")

    -- Tick 2: integrates 19.0 -> 21.0 (enters [20,30]!); post_x during on_tick(2) is 21.0 -> CommandBuffer flushes vx=1.0 on arrival tick!
    h.step_tick()
    assert_near(p.x, 21.0, 1e-5, "Enters slow zone at x=21.0")
    assert_near(p.vx, 1.0, 1e-5, "Zero-lag CommandBuffer slow reduces vx to 1.0 on exact arrival tick")
    assert(tonumber(p.props["slowed_until"]) > h.state.tick, "slowed_until set on arrival tick")

    -- Tick 3: integrates at slowed speed (21.0 + 1.0 = 22.0)
    h.step_tick()
    assert_near(p.x, 22.0, 1e-5, "Displaces by slowed 1.0 u/tick inside [20,30]x[20,30]")
    assert_near(p.vx, 1.0, 1e-5, "Does not compound slow across ticks")

    -- Force slow to expire on next tick while still inside [20,30]x[20,30] (tests same-tick expiry + re-apply under deferred CommandBuffer)
    p.props["slowed_until"] = tostring(h.state.tick + 1)
    h.step_tick()
    assert_near(p.vx, 1.0, 1e-5, "Same-tick expiry + SlowZone reapply preserves exact 1.0 slowed velocity under deferred CommandBuffer")
    print("  OK SlowZone [20,30]x[20,30] applies 0-lag deceleration under deferred CommandBuffer")
end

-- ============================================================================
-- CLIENT NETCODE & MAIN.LUA INTEGRATION HARNESS
-- ============================================================================
print("=== [3/4] Client Prediction, Reconciliation, Remote Clamping & VFX Tests ===")

local function create_client_harness(map_name)
    reset_lua_env(map_name)

    local sent_packets = {}
    local recv_queue = {}
    local drawn_ops = {}
    local keys_down = {}
    local mock_time = 100.0
    local dummy_sock = {
        settimeout = function() return 1 end,
        setsockname = function() return 1 end,
        setpeername = function() return 1 end,
        send = function(_, data) table.insert(sent_packets, data); return #data end,
        receive = function()
            if #recv_queue > 0 then
                return table.remove(recv_queue, 1)
            end
            return nil
        end,
        close = function() end
    }

    package.preload["socket"] = function()
        return {
            udp = function() return dummy_sock end,
            gettime = function() return mock_time end
        }
    end

    local dummy_font = {
        getWidth = function(_, s) return #tostring(s or "") * 8 end,
        getHeight = function() return 16 end
    }
    local dummy_canvas = { setFilter = function() end }
    _G.love = {
        getVersion = function() return 11 end,
        window = {
            getDPIScale = function() return 1 end,
            getMode = function() return 1280, 720, {} end,
            setMode = function() end,
            updateMode = function() end
        },
        graphics = {
            setDefaultFilter = function() end,
            setBackgroundColor = function() end,
            getShader = function() return nil end,
            setShader = function() end,
            getCanvas = function() return nil end,
            origin = function() end,
            setScissor = function() end,
            newFont = function() return dummy_font end,
            getFont = function() return dummy_font end,
            setFont = function() end,
            newCanvas = function() return dummy_canvas end,
            setCanvas = function() end,
            clear = function() end,
            getDimensions = function() return 1280, 720 end,
            setColor = function() end,
            setLineWidth = function() end,
            rectangle = function(mode, x, y, w, h)
                table.insert(drawn_ops, { kind = "rectangle", mode = mode, x = x, y = y, w = w, h = h })
            end,
            ellipse = function() end,
            polygon = function() end,
            arc = function(mode, arctype, x, y, r, a1, a2)
                table.insert(drawn_ops, { kind = "arc", mode = mode, arctype = arctype, x = x, y = y, r = r, a1 = a1, a2 = a2 })
            end,
            print = function() end,
            printf = function() end,
            push = function() end,
            pop = function() end,
            translate = function() end,
            scale = function() end,
            draw = function() end,
            circle = function(mode, x, y, r)
                table.insert(drawn_ops, { kind = "circle", mode = mode, x = x, y = y, r = r })
            end,
            line = function(x1, y1, x2, y2)
                table.insert(drawn_ops, { kind = "line", x1 = x1, y1 = y1, x2 = x2, y2 = y2 })
            end
        },
        keyboard = {
            isDown = function(k) return keys_down[k] == true end
        },
        mouse = {
            getPosition = function() return 640, 360 end
        },
        timer = {
            getTime = function() return mock_time end,
            getFPS = function() return 60 end
        },
        math = {
            random = math.random
        },
        filesystem = {
            getInfo = function() return nil end
        }
    }

    -- Clear global callbacks from server harness
    _G.on_tick = nil
    _G.on_player_join = nil
    _G.on_move_intent = nil
    _G.on_action = nil
    _G.on_collision = nil
    _G.on_player_leave = nil
    _G.Loci = nil

    local sdk_dir = os.getenv("LOCI_SDK_DIR") or "./client/loci2d"
    package.path = "./client/?.lua;" .. sdk_dir .. "/?.lua;" .. sdk_dir .. "/lib/?.lua;./client/loci2d/?.lua;./client/loci2d/lib/?.lua;" .. original_path
    package.cpath = sdk_dir .. "/lib/?.so;./client/loci2d/lib/?.so;" .. original_cpath

    dofile("client/main.lua")
    love.load()

    local loci = require("loci_client")
    local ok_schema, schema_mod = pcall(require, "loci.network.schema")
    loci._player_name = "LocalHero"
    loci._mock_time = mock_time

    -- SDK v0.7.0 exige confirmação joined antes de aceitar WorldState.
    local function confirm_join(entity_id)
        local cand = loci._candidate
        if not cand or not cand.codec then return end
        local resp = cand.codec.encode("loci2d.ServerPacket", {
            sequence_id = cand.pending,
            room_id = 1,
            session_epoch = 1,
            response = {
                sequence_id = cand.pending,
                status = "joined",
                session_token = "test-token",
                room_id = 1,
                session_epoch = 1,
                entity_id = entity_id or 1,
            }
        })
        loci._dispatch_raw_packet(resp, cand.udp)
    end
    confirm_join(1)

    local function get_pb()
        if ok_schema and schema_mod and schema_mod.get_pb then
            return schema_mod.get_pb()
        end
        local ok_pb, pb_mod = pcall(require, "pb")
        return ok_pb and pb_mod or nil
    end

    local function to_bits(v)
        return math.floor(v * 65536 + 0.5)
    end

    local function build_world_state(tick, ts_ms, ents)
        local packed = {}
        for _, e in ipairs(ents) do
            local props = {}
            if e.props then
                for k, v in pairs(e.props) do
                    table.insert(props, { key = k, value = tostring(v) })
                end
            end
            table.insert(packed, {
                id = e.id,
                name = e.name,
                position = { x_bits = to_bits(e.x), y_bits = to_bits(e.y) },
                velocity = { x_bits = to_bits(e.vx or 0), y_bits = to_bits(e.vy or 0) },
                properties = props
            })
        end
        return {
            tick = tick,
            timestamp = ts_ms,
            match_state = 0,
            entities = packed
        }
    end

    local function push_snapshot(tick, ts_ms, ents)
        local st = build_world_state(tick, ts_ms, ents)
        st._receive_time = mock_time
        loci._handle_world_state(st)
    end

    local function enqueue_udp_snapshot(tick, ts_ms, ents)
        local pb = get_pb()
        assert(pb, "pb must be loaded")
        local bytes = pb.encode("loci2d.ServerPacket", {
            sequence_id = tick,
            room_id = 1,
            session_epoch = 1,
            world_state = build_world_state(tick, ts_ms, ents)
        })
        assert(bytes, "failed to encode loci2d.ServerPacket")
        table.insert(recv_queue, bytes)
    end

    local function advance_time(dt)
        mock_time = mock_time + dt
        loci._mock_time = mock_time
    end

    return {
        loci = loci,
        keys_down = keys_down,
        drawn_ops = drawn_ops,
        push_snapshot = push_snapshot,
        enqueue_udp_snapshot = enqueue_udp_snapshot,
        advance_time = advance_time
    }
end

-- Mesmo ponto de partida bloqueado no SDK: caminhada usa o handler e o dash
-- é integrado pelo próprio SDK. Nenhum recebe velocidade lateral da reposição.
for _, bridge in ipairs(bridges) do
    for _, dash in ipairs({ false, true }) do
        local c = create_client_harness(bridge.map)
        local speed = dash and 40 / 6 or 2.2
        c.push_snapshot(20, 2000, {
            { id = 1, name = "LocalHero", x = bridge.dash_x, y = bridge.north - 1,
              vx = speed, vy = 0, props = { move_speed = "2.2", map_name = bridge.map,
                  dashing_until = dash and "26" or "0" } }
        })
        local me = c.loci.get_my_entity()
        c.keys_down.d = true
        c.loci.send_move(1, 0)
        for frame = 1, 6 do
            c.advance_time(1 / 30)
            love.update(1 / 30)
            assert_near(me.y, bridge.north, 1e-4, "client stays on the bridge after recovery")
            assert_near(me.vy, 0, 1e-4, "client recovery must not affect velocity")
            assert_near(me.x, bridge.dash_x + speed * frame, 1e-3, "prediction follows server trajectory")
        end
    end
end

-- Client Test F1: Local walk prediction at wall + no reconciliation bounce-back
do
    local c = create_client_harness()
    assert(c.loci._prediction_handler ~= nil, "client/main.lua must register loci._prediction_handler")

    c.push_snapshot(10, 1000, {
        { id = 1, name = "LocalHero", x = 496.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "3.2" } }
    })
    local me = c.loci.get_my_entity()
    assert(me ~= nil, "my_entity should spawn")

    -- Simulate key D held
    c.keys_down["d"] = true
    c.advance_time(0.016)
    love.update(0.016) -- update_movement sends move(1, 0) -> _active_move_dx = 1

    for f = 1, 15 do
        c.advance_time(1/30)
        -- Server authoritative snapshot hits 498.0 and stops
        love.update(1/30)
        assert_bounds(me.x, me.y, "Client predicted walk at frame " .. f)
        c.push_snapshot(10 + f, 1000 + f * 33, {
            { id = 1, name = "LocalHero", x = 498.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "3.2" } }
        })
    end
    assert_near(me.x, 498.0, 1e-4, "Local walk clamped smoothly at 498.0")
    assert_near(me._error_x or 0, 0.0, 1e-4, "No reconciliation error accumulated on wall")
    assert_near(me.vx or 0, 0.0, 1e-4, "Outward vx zeroed at +498")

    -- Now hold W+D for diagonal slide along right wall
    c.keys_down["w"] = true
    c.advance_time(0.016)
    love.update(0.016)
    c.advance_time(0.050)
    love.update(0.050)
    assert_near(me.x, 498.0, 1e-4, "Diagonal slide keeps x at 498")
    assert_near(me.vx or 0, 0.0, 1e-4, "Diagonal slide keeps vx == 0")
    assert(me.vy < -1.0 and me.y < -1.0, "Diagonal slide preserves tangential -Y motion")
    print("  OK Client walk prediction, zero-bounce reconciliation & diagonal wall slide")
end

-- Client Test F2: Local dash (5.0 and 22.0) via full UDP poll -> reconcile -> clamp cycle ("efeito mola")
do
    for _, spd in ipairs({ 5.0, 22.0 }) do
        local c = create_client_harness()
        c.push_snapshot(20, 2000, {
            {
                id = 1, name = "LocalHero", x = 494.0, y = 0.0, vx = spd, vy = 0,
                props = { move_speed = "3.2", dashing_until = "25" }
            }
        })
        local me = c.loci.get_my_entity()
        me.vx = spd
        me.vy = 0

        -- Enqueue real ServerPacket at nx = 498.0 to arrive during poll_network inside loci.update(dt):
        -- predict_local_player runs first (overshooting past 498 during dash because SDK bypasses _prediction_handler),
        -- reconcile_position sees err_x = 498 - overshoot (< -2px), then love.update clamps to 498 & clears _error_x!
        c.enqueue_udp_snapshot(21, 2050, {
            {
                id = 1, name = "LocalHero", x = 498.0, y = 0.0, vx = 0, vy = 0,
                props = { move_speed = "3.2", dashing_until = "25" }
            }
        })
        c.advance_time(0.050)
        love.update(0.050)

        assert_near(me.x, 498.0, 1e-4, "Post-update clamp forces me.x == 498 (dash_speed=" .. spd .. ")")
        assert_near(me._error_x or 0, 0.0, 1e-4, "Post-update clamp clears _error_x so no bounce-back (dash_speed=" .. spd .. ")")
        assert_near(me.vx or 0, 0.0, 1e-4, "Dash outward vx zeroed on clamp (dash_speed=" .. spd .. ")")

        -- Run 20 subsequent frames and confirm ZERO spring-back away from 498.0
        for f = 1, 20 do
            c.advance_time(0.016)
            love.update(0.016)
            assert_near(me.x, 498.0, 1e-4, "No spring-back on frame " .. f .. " (dash_speed=" .. spd .. ")")
        end
    end
    print("  OK Client dash UDP reconciliation eliminates spring-back (5.0 & 22.0)")
end

-- Client Test F3: Remote entity 80ms jitter extrapolation clamped inside [-498, +498]
do
    local c = create_client_harness()
    c.push_snapshot(100, 3000, {
        { id = 1, name = "LocalHero", x = 0.0, y = 0.0, vx = 0, vy = 0 },
        { id = 2, name = "Enemy", x = 495.0, y = 0.0, vx = 3.0, vy = 0 }
    })
    c.advance_time(0.033)
    c.push_snapshot(101, 3033, {
        { id = 1, name = "LocalHero", x = 0.0, y = 0.0, vx = 0, vy = 0 },
        -- Even if an old packet arrived with positive velocity at x=498:
        { id = 2, name = "Enemy", x = 498.0, y = 0.0, vx = 5.0, vy = 0 }
    })

    -- Advance by interpolation_delay (50ms) + 80ms jitter (= 130ms) without new snapshots
    -- So render_time = (t101 + 0.130) - 0.050 = t101 + 0.080 (inside 100ms extrapolation cap!)
    c.advance_time(0.130)
    love.update(0.016)

    local enemy = c.loci.entities[2]
    assert(enemy ~= nil, "Enemy entity must exist")
    assert_bounds(enemy.x, enemy.y, "Remote entity under jitter extrapolation")
    assert_near(enemy.x, 498.0, 1e-4, "Remote extrapolation clamped strictly to 498.0")
    assert_near(enemy.vx, 0.0, 1e-4, "Remote outward velocity zeroed on clamp")
    print("  OK Remote entity jitter extrapolation stays within [-498, +498]")
end

-- Client Test F4: whirlwind_dash VFX coordinates clamped inside arena bounds (NE & SW corners)
do
    -- VFX do dash em inv_prog = 0.8: raio = aoe_radius * VISUAL_SCALE * (0.7 + 0.3 * inv_prog)
    local dash_vfx_r = WW_AOE_RADIUS * 8.0 * (0.7 + 0.3 * 0.8)
    -- Northeast corner (+498, -498)
    local c1 = create_client_harness()
    c1.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 490.0, y = -498.0, vx = 0, vy = 0 }
    })
    local me1 = c1.loci.get_my_entity()
    c1.loci.on_action_cast(me1, 3, math.sqrt(0.5), -math.sqrt(0.5))
    c1.advance_time(0.36)
    love.update(0.36) -- inv_prog = 0.8 -> dist = range*0.8*0.707 -> raw fora da arena -> clampado; r = dash_vfx_r
    for i = #c1.drawn_ops, 1, -1 do c1.drawn_ops[i] = nil end
    love.draw()

    local found_ne = false
    for _, op in ipairs(c1.drawn_ops) do
        if op.kind == "circle" and op.mode == "line" and math.abs(op.r - dash_vfx_r) < 0.05 then
            found_ne = true
            assert_near(op.x, 498.0 * 8.0, 1e-2, "NE Dash VFX X clamped to +498*8")
            assert_near(op.y, (-498.0 * 8.0) - 32.0, 1e-2, "NE Dash VFX Y clamped to -498*8 - body_offset")
        end
    end
    assert(found_ne, "Expected NE whirlwind_dash circle VFX draw call")

    -- Southwest corner (-498, +498)
    local c2 = create_client_harness()
    c2.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = -490.0, y = 498.0, vx = 0, vy = 0 }
    })
    local me2 = c2.loci.get_my_entity()
    c2.loci.on_action_cast(me2, 3, -math.sqrt(0.5), math.sqrt(0.5))
    c2.advance_time(0.36)
    love.update(0.36)
    for i = #c2.drawn_ops, 1, -1 do c2.drawn_ops[i] = nil end
    love.draw()

    local found_sw = false
    for _, op in ipairs(c2.drawn_ops) do
        if op.kind == "circle" and op.mode == "line" and math.abs(op.r - dash_vfx_r) < 0.05 then
            found_sw = true
            assert_near(op.x, -498.0 * 8.0, 1e-2, "SW Dash VFX X clamped to -498*8")
            assert_near(op.y, (498.0 * 8.0) - 32.0, 1e-2, "SW Dash VFX Y clamped to +498*8 - body_offset")
        end
    end
    assert(found_sw, "Expected SW whirlwind_dash circle VFX draw call")
    print("  OK whirlwind_dash VFX coordinates clamped inside safe bounds")
end

-- Client Test F4b: VFX de fury_reward e blade_throw acompanham o alcance e a AoE do servidor
do
    local c = create_client_harness()
    c.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 0.0, y = 0.0, vx = 0, vy = 0 }
    })
    local me = c.loci.get_my_entity()

    -- Fury Reward (habilidade 2, lifetime 0.35s): hitbox em leque — o VFX é um setor
    -- cônico que já alcançou o raio total em inv_prog = 0.8.
    c.loci.on_action_cast(me, 2, 1, 0)
    c.advance_time(0.28)
    love.update(0.28)
    for i = #c.drawn_ops, 1, -1 do c.drawn_ops[i] = nil end
    love.draw()
    local fury_r = FURY_DATA.range * 8.0
    local fury_half = math.rad(FURY_DATA.cone_half_angle_deg or 60)
    local fury_found = false
    for _, op in ipairs(c.drawn_ops) do
        if op.kind == "arc" and op.arctype == "pie" and math.abs(op.r - fury_r) < 0.05 then
            fury_found = true
            assert_near(op.x, 0.0, 1e-2, "Fury VFX cone starts at the caster")
            assert_near(op.y, 0.0, 1e-2, "Fury VFX cone starts at the caster ground plane")
            assert_near(op.a1, -fury_half, 1e-2, "Fury VFX cone lower bound matches server half-angle")
            assert_near(op.a2, fury_half, 1e-2, "Fury VFX cone upper bound matches server half-angle")
        end
    end
    assert(fury_found, "Expected fury_reward cone sector VFX sized by the server range and half-angle")

    local asset_catalog = require("src.asset_catalog")
    local original_vfx = asset_catalog.vfx
    local texture, mesh, vertices = {}, {}, nil
    asset_catalog.vfx = function(category, id)
        assert(category == "impacts" and id == "fury_reward_burst")
        return texture
    end
    love.graphics.newMesh = function(points, mode)
        assert(mode == "fan")
        vertices = points
        return mesh
    end
    mesh.setTexture = function(_, image) assert(image == texture) end
    local drew_wave = false
    love.graphics.draw = function(obj, x, y, angle, sx, sy)
        assert(obj == mesh and x == 16 and y == 32)
        assert_near(angle, math.pi / 2, 1e-6, "texture rotates with aim")
        assert_near(sx, fury_r, 1e-6, "textured wave reaches full range before fading")
        assert(sx == sy and vertices[1][1] == 0 and vertices[1][2] == 0)
        local tip = vertices[2 + (#vertices - 2) / 2]
        assert_near(tip[1], 1, 1e-6, "mesh front reaches the sector tip")
        assert_near(tip[3], 107 / 128, 1e-6, "tip samples the visible front of the texture")
        drew_wave = true
    end
    require("src.vfx_system").draw_procedural_skill_fx({
        x = 2, y = 4, dir_x = 0, dir_y = 1, skill_name = "fury_reward",
        lifetime = 0.07, max_lifetime = 0.35,
    })
    assert(drew_wave, "expected textured fury wave")
    asset_catalog.vfx = original_vfx

    -- Blade Throw (habilidade 4, lifetime 0.60s): em inv_prog = 0.8 a lamina chegou ao alcance maximo
    -- e o choque do Stun tem raio aoe * (0.8 - 0.45) / 0.55
    local c2 = create_client_harness()
    c2.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 0.0, y = 0.0, vx = 0, vy = 0 }
    })
    local me2 = c2.loci.get_my_entity()
    c2.loci.on_action_cast(me2, 4, 1, 0)
    c2.advance_time(0.48)
    love.update(0.48)
    for i = #c2.drawn_ops, 1, -1 do c2.drawn_ops[i] = nil end
    love.draw()
    local shock_r = BLADE_DATA.aoe_radius * 8.0 * ((0.8 - 0.45) / 0.55)
    local blade_found = false
    for _, op in ipairs(c2.drawn_ops) do
        if op.kind == "circle" and op.mode == "line" and math.abs(op.r - shock_r) < 0.05 then
            blade_found = true
            assert_near(op.x, BLADE_DATA.range * 8.0, 1e-2, "Blade VFX reaches the server range")
        end
    end
    assert(blade_found, "Expected blade_throw stun shockwave sized by the server aoe_radius")
    print("  OK fury_reward cone VFX and blade_throw VFX follow the server range/aoe/half-angle")
end

-- Client Test F5: Inward reconciliation error preserved while pushing against wall (review item 1)
do
    -- +X wall (498) with server at 460 while client holds key D into the wall
    local c1 = create_client_harness()
    c1.push_snapshot(10, 1000, {
        { id = 1, name = "LocalHero", x = 498.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "3.0" } }
    })
    local me1 = c1.loci.get_my_entity()
    c1.keys_down["d"] = true

    local dt = 1 / 60
    for frame = 1, 120 do
        if frame % 2 == 0 then
            c1.enqueue_udp_snapshot(10 + math.floor(frame / 2), 1000 + math.floor(frame * 1000 / 60), {
                { id = 1, name = "LocalHero", x = 460.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "3.0" } }
            })
        end
        c1.advance_time(dt)
        love.update(dt)
        assert_bounds(me1.x, me1.y, "Inward reconciliation at +498 wall")
    end
    assert(me1.x < 475.0, string.format("Client must pull inward from 498 even while holding D, got %.2f", me1.x))

    -- Releasing key D converges all the way to authoritative 460
    c1.keys_down["d"] = nil
    for frame = 121, 160 do
        if frame % 2 == 0 then
            c1.enqueue_udp_snapshot(10 + math.floor(frame / 2), 1000 + math.floor(frame * 1000 / 60), {
                { id = 1, name = "LocalHero", x = 460.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "3.0" } }
            })
        end
        c1.advance_time(dt)
        love.update(dt)
    end
    assert_near(me1.x, 460.0, 2.01, "Converges within reconciliation_threshold (2.0) of authoritative 460 after releasing key")

    -- Symmetric check on -X wall (-498) with server at -460 while holding A
    local c2 = create_client_harness()
    c2.push_snapshot(10, 1000, {
        { id = 1, name = "LocalHero", x = -498.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "3.0" } }
    })
    local me2 = c2.loci.get_my_entity()
    c2.keys_down["a"] = true
    for frame = 1, 120 do
        if frame % 2 == 0 then
            c2.enqueue_udp_snapshot(10 + math.floor(frame / 2), 1000 + math.floor(frame * 1000 / 60), {
                { id = 1, name = "LocalHero", x = -460.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "3.0" } }
            })
        end
        c2.advance_time(dt)
        love.update(dt)
        assert_bounds(me2.x, me2.y, "Inward reconciliation at -498 wall")
    end
    assert(me2.x > -475.0, string.format("Client must pull inward from -498 while holding A, got %.2f", me2.x))

    -- Residual outward error at wall is blocked so decay_error never pushes outside bounds
    local c3 = create_client_harness()
    c3.push_snapshot(10, 1000, {
        { id = 1, name = "LocalHero", x = 496.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "3.0" } }
    })
    local me3 = c3.loci.get_my_entity()
    c3.keys_down["d"] = true
    c3.advance_time(0.016)
    love.update(0.016) -- update_movement sends move(1, 0) -> _active_move_dx = 1
    me3._error_x = 12.0 -- residual outward error while pushing into +498 wall
    c3.advance_time(0.050)
    love.update(0.050)
    assert_near(me3.x, 498.0, 1e-4, "Outward residual error blocked at +498 wall")
    assert_near(me3._error_x or 0, 0.0, 1e-4, "Outward error clamped to 0 at +498")
    print("  OK Inward reconciliation error preserved while blocking outward overshoot at walls")
end

-- Client Test F6: Dash overshoot compensated when server keeps player inward (e.g. knockback/body-block)
do
    local c = create_client_harness()
    c.push_snapshot(20, 2000, {
        {
            id = 1, name = "LocalHero", x = 494.0, y = 0.0, vx = 22.0, vy = 0,
            props = { move_speed = "3.2", dashing_until = "25" }
        }
    })
    local me = c.loci.get_my_entity()
    me.vx = 22.0
    me.vy = 0

    -- Client dash predicts 494 -> 527; server keeps player at 480 (err = -47)
    -- Clamp moves 527 -> 498 (shift = -29), compensating _error_x to -18
    c.enqueue_udp_snapshot(21, 2050, {
        {
            id = 1, name = "LocalHero", x = 480.0, y = 0.0, vx = 0, vy = 0,
            props = { move_speed = "3.2", dashing_until = "25" }
        }
    })
    c.advance_time(0.050)
    love.update(0.050)

    assert_near(me.x, 498.0, 1e-4, "Dash clamped to 498 on overshoot frame")
    assert_near(me._error_x, -18.0, 1e-3, "Post-update clamp preserves remaining -18 error toward server=480")

    local dt = 1 / 60
    for frame = 1, 30 do
        if frame % 2 == 0 then
            c.enqueue_udp_snapshot(21 + math.floor(frame / 2), 2050 + math.floor(frame * 1000 / 60), {
                {
                    id = 1, name = "LocalHero", x = 480.0, y = 0.0, vx = 0, vy = 0,
                    props = { move_speed = "3.2", dashing_until = "25" }
                }
            })
        end
        c.advance_time(dt)
        love.update(dt)
        assert(me.x >= 479.8 and me.x <= 498.0 + 1e-4,
            string.format("Dash+knockback should converge toward 480 without overshooting inward, got %.3f", me.x))
    end
    assert_near(me.x, 480.0, 2.01, "Dash overshoot + inward server position settles within reconciliation_threshold of 480")
    print("  OK Dash overshoot compensation settles smoothly to inward server position")
end

-- Client Test F7: Entity clamp filter clamps player entities only, sparing non-player entities
do
    local c = create_client_harness()
    c.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 0.0, y = 0.0, vx = 0, vy = 0 },
        { id = 2, name = "EnemyPlayer", x = 505.0, y = 0.0, vx = 0, vy = 0 },
        { id = 3, name = "ThrownBlade", x = 505.0, y = 0.0, vx = 0, vy = 0, props = { entity_type = "projectile" } },
        { id = 4, name = "blade_projectile", x = -505.0, y = 0.0, vx = 0, vy = 0 }
    })
    c.advance_time(0.016)
    love.update(0.016)

    assert_near(c.loci.entities[2].x, 498.0, 1e-4, "Player entity clamped to +498")
    assert_near(c.loci.entities[3].x, 505.0, 1e-4, "Projectile entity_type skipped by player clamp")
    assert_near(c.loci.entities[4].x, -505.0, 1e-4, "Projectile blueprint skipped by player clamp")
    print("  OK Client clamp filter applies to players while sparing projectiles")
end

-- Client Test F8: Local prediction mirrors 6.5u bodyblock, tangential sliding & dead-player passthrough
do
    -- 1) Frontal stop in local prediction
    local c1 = create_client_harness()
    c1.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 0.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "2.2" } },
        { id = 2, name = "EnemyHero", x = 10.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "2.2" } }
    })
    c1.keys_down["d"] = true
    local me1 = c1.loci.get_my_entity()
    for _ = 1, 20 do
        c1.advance_time(1 / 60)
        love.update(1 / 60)
        local dist = math.sqrt((me1.x - 10.0)^2 + (me1.y - 0.0)^2)
        assert(dist >= 6.49, string.format("Client frontal prediction penetrated: dist=%.4f", dist))
    end
    assert_near(me1.x, 3.5, 0.02, "Client frontal prediction stops at 6.5u from other player")

    -- 2) Off-center tangential slide in local prediction
    local c2 = create_client_harness()
    c2.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 0.0, y = 2.5, vx = 0, vy = 0, props = { move_speed = "2.2" } },
        { id = 2, name = "EnemyHero", x = 10.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "2.2" } }
    })
    c2.keys_down["d"] = true
    local me2 = c2.loci.get_my_entity()
    for step_idx = 1, 35 do
        c2.advance_time(1 / 60)
        -- SDK v0.7.0 suspende em STATE_STALLED após 500 ms sem snapshot; simula tick intermediário.
        if step_idx == 20 then
            c2.push_snapshot(2, 433, {
                { id = 1, name = "LocalHero", x = me2.x, y = me2.y, vx = me2.vx or 0, vy = me2.vy or 0, props = { move_speed = "2.2" } },
                { id = 2, name = "EnemyHero", x = 10.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "2.2" } }
            })
        end
        love.update(1 / 60)
        local dist = math.sqrt((me2.x - 10.0)^2 + (me2.y - 0.0)^2)
        assert(dist >= 6.49, string.format("Client slide prediction penetrated: dist=%.4f", dist))
    end
    assert(me2.x > 11.0, string.format("Client prediction must smoothly slide past other player (me2.x=%.2f)", me2.x))

    -- 3) Dead player does not block local prediction
    local c3 = create_client_harness()
    c3.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 0.0, y = 0.0, vx = 0, vy = 0, props = { move_speed = "2.2" } },
        { id = 2, name = "DeadHero", x = 8.0, y = 0.0, vx = 0, vy = 0, props = { is_dead = "true" } }
    })
    c3.keys_down["d"] = true
    local me3 = c3.loci.get_my_entity()
    for _ = 1, 15 do
        c3.advance_time(1 / 60)
        love.update(1 / 60)
    end
    assert(me3.x > 10.0, string.format("Dead player must not block local prediction (me3.x=%.2f)", me3.x))
    print("  OK Client local prediction mirrors 6.5u bodyblock, tangential sliding & dead passthrough")
end

-- Server Test E3: on_init() spawns all 7 obstacles deterministically without global pairs()
do
    reset_lua_env()
    package.path = "./server/scripts/default_arena/?.lua;" .. original_path

    local spawned_obstacles = {}
    local destroyed_obstacles = {}
    local next_obs_id = 0
    local saved_pairs = _G.pairs
    _G.pairs = nil -- Simula VM determinística do loci2d onde pairs global é nil
    _G.dpairs = saved_pairs
    _G.Loci = {
        Log = { info = function() end, warn = function() end, error = function() end },
        Commands = {
            spawn_static_obstacle = function(data)
                next_obs_id = next_obs_id + 1
                data.id = next_obs_id
                table.insert(spawned_obstacles, data)
                return next_obs_id -- Retorno único numérico, igual à engine Rust
            end,
            destroy_static_obstacle = function(id)
                table.insert(destroyed_obstacles, id)
            end
        }
    }

    local ok, err = pcall(function()
        dofile("server/scripts/default_arena/main.lua")
        on_init()
    end)
    _G.pairs = saved_pairs
    assert(ok, "on_init() must succeed without global pairs(): " .. tostring(err))
    local ArenaObstacles = require("data.arena_obstacles")
    local expected_obstacles = #ArenaObstacles.obstacle_list
    assert(expected_obstacles > 0 and #spawned_obstacles == expected_obstacles,
        "Expected " .. tostring(expected_obstacles) .. " obstacles from on_init(), got " .. tostring(#spawned_obstacles))

    for _, obs in ipairs(spawned_obstacles) do
        assert(obs.position and type(obs.position.x) == "number" and type(obs.position.y) == "number",
            "Obstacle missing numeric position: " .. tostring(obs.blueprint))
        assert(obs.collision_type == "solid" or obs.collision_type == "destructible" or obs.collision_type == "trigger",
            "Invalid collision_type: " .. tostring(obs.collision_type))
        if obs.shape == "aabb" then
            assert(type(obs.width) == "number" and obs.width > 0, "AABB obstacle must have numeric width at root")
            assert(type(obs.height) == "number" and obs.height > 0, "AABB obstacle must have numeric height at root")
            assert(obs.dimensions == nil, "AABB obstacle must not nest dimensions")
            -- Garante que o ponto de spawn padrão (0, 0) não nasce dentro de um obstáculo sólido
            local hw, hh = obs.width * 0.5, obs.height * 0.5
            local overlaps_origin = math.abs(obs.position.x) <= hw + 2.0 and math.abs(obs.position.y) <= hh + 2.0
            assert(not overlaps_origin, "Obstacle " .. tostring(obs.blueprint) .. " overlaps player spawn (0, 0)")
        elseif obs.shape == "circle" then
            assert(type(obs.radius) == "number" and obs.radius > 0, "Circle obstacle must have numeric radius at root")
        else
            error("Unexpected obstacle shape: " .. tostring(obs.shape))
        end
    end

    local removed = ArenaObstacles.cleanup()
    assert(removed == expected_obstacles and #destroyed_obstacles == expected_obstacles,
        "cleanup() must destroy all created obstacles")
    print(string.format("  OK Server on_init() spawns %d deterministic obstacles without pairs() and keeps (0, 0) clear", expected_obstacles))
end

-- Client Test F8: Dynamic obstacle rendering (draw_arena_obstacles) & predictive obstacle collision
do
    local c = create_client_harness()
    local obs_mod = require("loci.obstacle")

    local function register_obstacle(id, blueprint, shape, x, y, w_or_r, h)
        local obs = obs_mod.new_obstacle(id, blueprint)
        obs.shape = shape
        obs.x = x
        obs.y = y
        obs.is_solid = true
        obs.collision_type = "solid"
        if shape == "aabb" then
            obs.width = w_or_r
            obs.height = h
        else
            obs.radius = w_or_r
        end
        c.loci.obstacles[id] = obs
    end

    register_obstacle(1, "wall_center_1", "aabb", 0, -200, 60, 10)
    register_obstacle(2, "pillar_nw", "circle", -400, -400, 30)
    c.loci._obstacles_list_cache = nil

    for i = #c.drawn_ops, 1, -1 do c.drawn_ops[i] = nil end
    draw_arena_obstacles()

    local saw_aabb, saw_circle = false, false
    for _, op in ipairs(c.drawn_ops) do
        if op.kind == "rectangle" and op.mode == "fill" and math.abs(op.x - (-30 * 8)) < 1e-4 and math.abs(op.w - 60 * 8) < 1e-4 then
            saw_aabb = true
        elseif op.kind == "circle" and op.mode == "fill" and math.abs(op.x - (-400 * 8)) < 1e-4 and math.abs(op.r - 30 * 8) < 1e-4 then
            saw_circle = true
        end
    end
    assert(saw_aabb, "draw_arena_obstacles must render AABB obstacle at (x - w/2, y - h/2) * VISUAL_SCALE")
    assert(saw_circle, "draw_arena_obstacles must render circle obstacle at (x, y, r) * VISUAL_SCALE")

    -- Test client predictive collision & wall-slide against wall_center_1 (y in [-205, -195], player radius=2.0 => y >= -193)
    c.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 0.0, y = -190.0, vx = 0, vy = 0, props = { move_speed = "3.2" } }
    })
    register_obstacle(1, "wall_center_1", "aabb", 0, -200, 60, 10)
    register_obstacle(2, "pillar_nw", "circle", -400, -400, 30)
    c.loci._obstacles_list_cache = nil
    local me = c.loci.get_my_entity()
    c.keys_down["w"] = true
    c.keys_down["d"] = true
    c.advance_time(0.016)
    love.update(0.016)
    for _ = 1, 10 do
        c.advance_time(1 / 30)
        love.update(1 / 30)
        assert(me.y >= -193.0 - 1e-4, "Local walk prediction must stop outside AABB obstacle y=-193, got " .. tostring(me.y))
    end
    assert(me.x > 5.0, "Local walk prediction must slide tangentially (+X) along AABB obstacle")

    -- Test client predictive collision during whirlwind_dash toward pillar_nw (-400, -400, r=30)
    c.keys_down["w"] = false
    c.keys_down["d"] = false
    c.push_snapshot(20, 2000, {
        { id = 1, name = "LocalHero", x = -365.0, y = -400.0, vx = -6.67, vy = 0, props = { move_speed = "3.2", dashing_until = "30" } }
    })
    register_obstacle(1, "wall_center_1", "aabb", 0, -200, 60, 10)
    register_obstacle(2, "pillar_nw", "circle", -400, -400, 30)
    c.loci._obstacles_list_cache = nil
    me = c.loci.get_my_entity()
    me.vx = -6.67
    me.vy = 0
    for _ = 1, 5 do
        c.advance_time(1 / 30)
        love.update(1 / 30)
        local dist = math.sqrt((me.x - (-400))^2 + (me.y - (-400))^2)
        assert(dist >= 32.0 - 1e-4, "Dash prediction must not penetrate circular pillar (r=30 + player=2), dist=" .. tostring(dist))
    end
    print("  OK Client draw_arena_obstacles() and predictive obstacle collision (walk & dash)")
end

-- Test G: Heterogeneous body_radius (Warrior 3.9u vs Arya 3.25u => 7.15u) on server & client prediction
do
    -- 1) Server heterogeneous bodyblock
    local env = create_server_harness()
    local p_warrior = env.spawn_player(1, 0.0, 0.0)
    local p_arya = env.spawn_player(2, 10.0, 0.0)
    p_warrior.props.body_radius = "3.9"
    p_warrior.props.collider_radius = "2.4"
    p_warrior.radius = 2.4
    p_arya.props.body_radius = "3.25"
    p_arya.props.collider_radius = "2.0"
    p_arya.radius = 2.0

    env.move_intent(1, 1.0, 0.0)
    for _ = 1, 10 do
        env.step_tick()
    end
    local dist_mixed = math.sqrt((p_warrior.x - p_arya.x)^2 + (p_warrior.y - p_arya.y)^2)
    assert_near(dist_mixed, 7.15, 0.05, "Server Warrior(3.9) vs Arya(3.25) bodyblock stops at 7.15u")

    -- 2) Client local prediction heterogeneous bodyblock
    local c = create_client_harness()
    c.push_snapshot(1, 100, {
        { id = 1, name = "LocalHero", x = 0.0, y = 0.0, vx = 0, vy = 0, props = { character_name = "warrior", move_speed = "1.9", body_radius = "3.9", collider_radius = "2.4" } },
        { id = 2, name = "Arya", x = 10.0, y = 0.0, vx = 0, vy = 0, props = { character_name = "arya", move_speed = "2.2", body_radius = "3.25", collider_radius = "2.0" } },
    })
    c.keys_down["d"] = true
    local me = c.loci.get_my_entity()
    for _ = 1, 25 do
        c.advance_time(1 / 60)
        love.update(1 / 60)
        local d = math.sqrt((me.x - 10.0)^2 + (me.y - 0.0)^2)
        assert(d >= 7.14, string.format("Client heterogeneous bodyblock penetrated: dist=%.4f", d))
    end
    assert_near(me.x, 2.85, 0.03, "Client Warrior(3.9) vs Arya(3.25) stops at 7.15u (x=2.85)")
    print("  OK Heterogeneous body_radius (7.15u) verified on server & client prediction")
end

print("=== [4/4] All automated wall collision tests PASSED ===")
