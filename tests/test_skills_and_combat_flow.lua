-- Integration & Skill tests for server combat flow (Phase 3 of Issue #59 + Card #104 ProjectileSystem)
-- Covers slash, fireball, blade_throw, fury_reward, shield, whirlwind_dash,
-- shield_bash, earthquake_slam, magic_missile, frost_nova, meteor_strike AoE/CC damage,
-- ProjectileSystem (spawn_entity, sensor CCD, static/boundary collision),
-- on_action CC/death/slot guards, character swap (999), and end-to-end duel + KDA + passive + respawn.

package.path = "./server/scripts/default_arena/?.lua;./client/src/?.lua;./?.lua;" .. package.path
require("tests.lua54_format_guard").install()

local function assert_near(actual, expected, eps, msg)
    eps = eps or 1e-4
    if math.abs((actual or 0) - expected) > eps then
        error(string.format("%s: expected %.6f, got %.6f (eps=%.6f)", msg or "assert_near", expected, actual or 0, eps), 2)
    end
end

local function with_fixed_random(value, fn)
    local orig_random = math.random
    math.random = function() return value end
    local ok, err = pcall(fn)
    math.random = orig_random
    if not ok then
        error(err, 2)
    end
end

-- Resposta normal de um contato sólido entre dois jogadores, como na física
-- autoritativa. Um callback Lua sozinho não freia o impulso do dash.
local function resolve_player_contact(a, b, dx, dy, radius_sum)
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance >= radius_sum then return end
    local nx, ny = 1, 0
    if distance > 0 then nx, ny = dx / distance, dy / distance end
    local push = (radius_sum - distance) * 0.5
    a.x, a.y = a.x - nx * push, a.y - ny * push
    b.x, b.y = b.x + nx * push, b.y + ny * push
    local va = math.max(0, a.vx * nx + a.vy * ny)
    local vb = math.min(0, b.vx * nx + b.vy * ny)
    a.vx, a.vy = a.vx - va * nx, a.vy - va * ny
    b.vx, b.vy = b.vx - vb * nx, b.vy - vb * ny
end

local function make_server_env(load_main, simulate_player_contact)
    local entities = {}
    local logs = {}
    local next_auto_id = 1000

    local function make_pos_ud(ent)
        return {
            x = ent.x,
            y = ent.y,
            x_float = function() return ent.x end,
            y_float = function() return ent.y end,
        }
    end

    _G.dpairs = pairs
    _G.Loci = {
        Log = {
            info = function(msg) table.insert(logs, { level = "info", msg = msg }) end,
            warn = function(msg) table.insert(logs, { level = "warn", msg = msg }) end,
            error = function(msg) table.insert(logs, { level = "error", msg = msg }) end,
        },
        Physics = {
            Layer = {
                NONE = 0,
                SOLID_WALL = 1,
                PLAYER = 2,
                TRIGGER_ZONE = 4,
                PROJECTILE = 8,
            },
        },
        get_entity_position = function(id)
            local e = entities[id]
            return e and make_pos_ud(e) or nil
        end,
        get_velocity = function(id)
            local e = entities[id]
            return e and { x = e.vx, y = e.vy } or nil
        end,
        get_entity_property = function(id, key)
            local e = entities[id]
            return e and e.props[key] or nil
        end,
        get_entity_type = function(id)
            local e = entities[id]
            return e and e.entity_type or nil
        end,
        get_entities_in_radius = function(pos, radius)
            local res = {}
            local r2 = radius * radius
            for id, e in pairs(entities) do
                local dx = e.x - pos.x
                local dy = e.y - pos.y
                if (dx * dx + dy * dy) <= r2 then
                    table.insert(res, id)
                end
            end
            table.sort(res)
            return res
        end,
        Commands = {
            spawn_entity = function(params)
                next_auto_id = next_auto_id + 1
                local id = next_auto_id
                local props = {}
                if type(params.properties) == "table" then
                    for k, v in pairs(params.properties) do
                        props[tostring(k)] = tostring(v)
                    end
                end
                local pos = params.position or { x = 0, y = 0 }
                local vel = params.velocity or { x = 0, y = 0 }
                entities[id] = {
                    id = id,
                    blueprint = params.blueprint or "prop",
                    entity_type = params.entity_type or "Prop",
                    x = pos.x or 0,
                    y = pos.y or 0,
                    vx = vel.x or 0,
                    vy = vel.y or 0,
                    move_speed = params.move_speed or 1.0,
                    radius = params.radius or 2.0,
                    is_sensor = params.is_sensor == true,
                    lifetime_ticks = params.lifetime_ticks,
                    collision_layer = params.collision_layer or 2,
                    collision_mask = params.collision_mask or 3,
                    props = props,
                }
                return id
            end,
            set_position = function(id, vec)
                local e = entities[id]
                if e then
                    e.x = vec.x
                    e.y = vec.y
                end
            end,
            set_velocity = function(id, vec)
                local e = entities[id]
                if e then
                    e.vx = vec.x
                    e.vy = vec.y
                end
            end,
            set_property = function(id, key, value)
                local e = entities[id]
                if e then
                    e.props[key] = tostring(value)
                end
            end,
            set_sensor = function(id, is_sensor)
                local e = entities[id]
                if e then
                    e.is_sensor = is_sensor == true
                end
            end,
            set_lifetime = function(id, ticks)
                local e = entities[id]
                if e then
                    e.lifetime_ticks = ticks
                end
            end,
            set_collision_filter = function(id, layer, mask)
                local e = entities[id]
                if e then
                    e.collision_layer = layer
                    e.collision_mask = mask
                end
            end,
            destroy_entity = function(id)
                entities[id] = nil
            end,
        },
    }

    -- Reset all server modules for clean isolation
    for k in pairs(package.loaded) do
        if k == "respawn_system"
            or k:match("^core%.")
            or k:match("^systems%.")
            or k:match("^data%.") then
            package.loaded[k] = nil
        end
    end

    -- Estes testes de combate assumem campo aberto: ignora muros e abismo do mapa
    require("core.arena_map").cell_at = function() return 0 end

    local CombatSystem = require("core.combat_system")
    local CharacterFactory = require("systems.character_factory")
    local ProjectileSystem = require("systems.projectile_system")
    local DelayedCasts = require("systems.delayed_casts")
    local ZoneSystem = require("systems.zone_system")
    local RespawnSystem = require("respawn_system")

    if load_main then
        dofile("server/scripts/default_arena/main.lua")
        -- os testes lutam em volta de (0, 0): sem o terremoto do botão central do mapa
        require("systems.map_quake").ENABLED = false
        -- a zona de lentidão de teste [20,30]x[20,30] fica desligada no jogo; aqui ela é testada
        require("systems.slow_zone").ENABLED = true
    end

    local function spawn_entity(id, char_name, team, x, y)
        entities[id] = {
            id = id,
            blueprint = char_name or "default",
            entity_type = "Player",
            x = x or 0,
            y = y or 0,
            vx = 0,
            vy = 0,
            radius = 2.0,
            is_sensor = false,
            props = { team = tostring(team or "1"), kills = "0", deaths = "0", is_dead = "false" },
        }
        CharacterFactory.create_character(id, char_name or "default")
        return entities[id]
    end

    local function join_player(id, x, y)
        entities[id] = {
            id = id,
            blueprint = "player",
            entity_type = "Player",
            x = x or 0,
            y = y or 0,
            vx = 0,
            vy = 0,
            radius = 2.0,
            is_sensor = false,
            props = {},
        }
        on_player_join(id)
        -- o servidor põe o jogador no ponto de nascimento do time (beira do mapa);
        -- os testes querem a posição pedida
        entities[id].x, entities[id].y = x or 0, y or 0
        return entities[id]
    end

    local function step_ticks(start_tick, end_tick)
        for t = start_tick, end_tick do
            if load_main and type(on_tick) == "function" then
                on_tick(t)
            else
                CharacterFactory.update_tick(t)
                ProjectileSystem.update_tick(t)
                DelayedCasts.update_tick(t)
                ZoneSystem.update_tick(t)
                RespawnSystem.process_tick(t)
            end

            -- 1. Velocity Integration & Map Bounds Check
            local sorted_ids = {}
            for id in pairs(entities) do
                table.insert(sorted_ids, id)
            end
            table.sort(sorted_ids)

            local boundary_hits = {}
            for _, id in ipairs(sorted_ids) do
                local e = entities[id]
                if e then
                    local r = e.radius or 2.0
                    local min_b = -500.0 + r
                    local max_b = 500.0 - r
                    local ux = e.x + (e.vx or 0)
                    local uy = e.y + (e.vy or 0)
                    local cx = math.max(min_b, math.min(max_b, ux))
                    local cy = math.max(min_b, math.min(max_b, uy))
                    e.x, e.y = cx, cy
                    if cx ~= ux or cy ~= uy then
                        local nx = (cx > ux and 1) or (cx < ux and -1) or 0
                        local ny = (cy > uy and 1) or (cy < uy and -1) or 0
                        table.insert(boundary_hits, { id = id, nx = nx, ny = ny })
                    end
                end
            end

            for _, hit in ipairs(boundary_hits) do
                if entities[hit.id] then
                    if load_main and type(on_boundary_collision) == "function" then
                        on_boundary_collision(hit.id, hit.nx, hit.ny)
                    else
                        ProjectileSystem.on_boundary_collision(hit.id, hit.nx, hit.ny)
                    end
                end
            end

            -- 2. Dynamic Circle-vs-Circle Collision Detection (Zero pushback when is_sensor)
            for i = 1, #sorted_ids do
                for j = i + 1, #sorted_ids do
                    local id_a = sorted_ids[i]
                    local id_b = sorted_ids[j]
                    local a = entities[id_a]
                    local b = entities[id_b]
                    if a and b then
                        local ra = a.radius or 2.0
                        local rb = b.radius or 2.0
                        local dx = b.x - a.x
                        local dy = b.y - a.y
                        local min_dist = ra + rb
                        local players = simulate_player_contact and a.entity_type == "Player" and b.entity_type == "Player"
                        local player_contact = math.floor((a.collision_mask or 15) / 2) % 2 == 1
                            and math.floor((b.collision_mask or 15) / 2) % 2 == 1
                        if (not players or player_contact) and dx * dx + dy * dy <= min_dist * min_dist then
                            if players and not a.is_sensor and not b.is_sensor then
                                resolve_player_contact(a, b, dx, dy, min_dist)
                            end
                            if load_main and type(on_collision) == "function" then
                                on_collision(id_a, id_b)
                            elseif ProjectileSystem.is_projectile(id_a) or ProjectileSystem.is_projectile(id_b) then
                                ProjectileSystem.on_collision(id_a, id_b)
                            end
                        end
                    end
                end
            end

            -- 3. Engine Lifetime Countdown
            for _, id in ipairs(sorted_ids) do
                local e = entities[id]
                if e and e.lifetime_ticks then
                    e.lifetime_ticks = e.lifetime_ticks - 1
                    if e.lifetime_ticks <= 0 then
                        entities[id] = nil
                    end
                end
            end
        end
    end

    return {
        entities = entities,
        logs = logs,
        CombatSystem = CombatSystem,
        CharacterFactory = CharacterFactory,
        ProjectileSystem = ProjectileSystem,
        DelayedCasts = DelayedCasts,
        RespawnSystem = RespawnSystem,
        spawn_entity = spawn_entity,
        join_player = join_player,
        step_ticks = step_ticks,
    }
end

local passed = 0
local function run_test(name, fn)
    fn()
    passed = passed + 1
    print("  [PASS] " .. name)
end

print("=== Phase 3: Skills & Combat Flow Integration Tests ===")

run_test("slash deals physical damage once to enemies in front, sparing allies and behind targets", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    -- Caster (arya, team 1) at (0, 0), aim (0, 0) defaults to (+1, 0)
    -- Slash range=16.0, aoe_radius=7.0, sample points at x=4.0 and x=8.0 (reach: x in [-3, 15])
    env.spawn_entity(1, "arya", "1", 0, 0)
    local enemy_front = env.spawn_entity(2, "default", "2", 3.5, 0) -- inside BOTH sample circles
    local ally_front = env.spawn_entity(3, "default", "1", 3.5, 0)  -- same team -> spared
    local enemy_behind = env.spawn_entity(4, "default", "2", -6.0, 0) -- behind caster -> spared
    local enemy_far = env.spawn_entity(5, "default", "2", 20.0, 0)  -- beyond the melee reach (15) -> spared

    local initial_hp = tonumber(enemy_front.props.hp)
    with_fixed_random(0.99, function()
        local ok = CF.execute_skill(1, "slash", 0, 0)
        assert(ok == true)
    end)

    -- Default has phys_def=80 -> mitigation = 80/180; slash dmg=570 -> 570 * (100/180)
    local expected_dmg = 570 * (100 / 180)
    assert_near(tonumber(enemy_front.props.hp), initial_hp - expected_dmg, 1e-4, "enemy hit once by slash")
    assert(ally_front.props.hp == "5000", "ally must not take friendly fire from slash")
    assert(enemy_behind.props.hp == "5000", "enemy behind caster must not be hit")
    assert(enemy_far.props.hp == "5000", "slash is melee: enemy beyond ~2 character heights must not be hit")
end)

run_test("TeamUtils.get_enemies normaliza times mistos e ignora sem time, projéteis e mortos", function()
    local env = make_server_env(false)
    local TeamUtils = require("core.team_utils")

    env.spawn_entity(1, "arya", "1", 0, 0)
    env.spawn_entity(2, "default", "1", 1, 0)   -- aliado com team numérico 1
    env.spawn_entity(3, "default", "2", 2, 0)   -- inimigo com team numérico 2
    env.spawn_entity(4, "default", "1", 3, 0)   -- sem team
    env.spawn_entity(5, "default", "2", 4, 0)   -- projétil inimigo
    env.spawn_entity(6, "default", "2", 5, 0)   -- inimigo morto

    env.entities[1].props.team = "1"            -- caster com team string
    env.entities[2].props.team = 1              -- mesmo time, tipo misto
    env.entities[3].props.team = 2              -- time diferente, tipo misto
    env.entities[4].props.team = nil
    env.entities[5].entity_type = "Projectile"
    env.entities[5].props.entity_type = "projectile"
    env.entities[5].props.team = "2"
    env.entities[6].props.is_dead = "true"

    local enemies = TeamUtils.get_enemies(1, 0, 0, 20)
    local enemy_set = {}
    for _, id in ipairs(enemies) do
        enemy_set[id] = true
    end
    assert(enemy_set[3] == true, "enemy with numeric team 2 must be returned")
    assert(enemy_set[2] ~= true, "ally with numeric team 1 must be spared")
    assert(enemy_set[4] ~= true, "entity without team must be ignored")
    assert(enemy_set[5] ~= true, "projectile must be ignored")
    assert(enemy_set[6] ~= true, "dead enemy must be ignored")
    assert(#enemies == 1, "only the living enemy should be returned")

    -- Caster sem team não deve acertar ninguém (evita friendly fire)
    env.entities[1].props.team = nil
    local no_team_enemies = TeamUtils.get_enemies(1, 0, 0, 20)
    assert(#no_team_enemies == 0, "caster with nil team must return 0 enemies")

    -- Com caster_team_override explícito, usa o time capturado no momento do cast
    local override_enemies = TeamUtils.get_enemies(1, 0, 0, 20, "1")
    assert(#override_enemies == 1 and override_enemies[1] == 3, "explicit caster_team_override must return only enemy 3")
end)

run_test("skills migradas (frost_nova, slash, meteor_strike, fury_reward) filtram times e projéteis em runtime", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory
    local DelayedCasts = env.DelayedCasts

    CF.update_tick(100)
    local mage = env.spawn_entity(1, "mage", "1", 0, 0)
    local ally_num = env.spawn_entity(2, "default", "1", 5, 0)
    local enemy_num = env.spawn_entity(3, "default", "2", 6, 0)
    local teamless = env.spawn_entity(4, "default", "1", 4, 0)
    local enemy_proj = env.spawn_entity(5, "default", "2", 3, 0)

    ally_num.props.team = 1 -- tipo numérico misto
    enemy_num.props.team = 2 -- tipo numérico misto
    teamless.props.team = nil
    enemy_proj.entity_type = "Projectile"
    enemy_proj.props.entity_type = "projectile"

    -- 1. frost_nova: atinge apenas enemy_num (id 3), poupando ally_num, teamless e enemy_proj
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "frost_nova", 1, 0) == true)
    end)
    assert(tonumber(enemy_num.props.hp) < 5000, "frost_nova must damage enemy with numeric team")
    assert(ally_num.props.hp == "5000", "frost_nova must spare ally with numeric team")
    assert(teamless.props.hp == "5000", "frost_nova must ignore entity without team")
    assert(enemy_proj.props.hp == "5000", "frost_nova must ignore projectile")

    -- 2. slash: também filtra times mistos, sem team e projéteis
    local arya = env.spawn_entity(10, "arya", "1", 100, 0)
    local slash_ally = env.spawn_entity(11, "default", "1", 105, 0)
    local slash_enemy = env.spawn_entity(12, "default", "2", 106, 0)
    local slash_teamless = env.spawn_entity(13, "default", "1", 104, 0)
    slash_ally.props.team = 1
    slash_enemy.props.team = 2
    slash_teamless.props.team = nil
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(10, "slash", 1, 0) == true)
    end)
    assert(tonumber(slash_enemy.props.hp) < 5000, "slash must damage numeric enemy")
    assert(slash_ally.props.hp == "5000", "slash must spare numeric ally")
    assert(slash_teamless.props.hp == "5000", "slash must ignore teamless entity")

    -- 3. meteor_strike: captura team no cast (se caster perder team antes do impacto, não dá friendly fire)
    local prev_enemy_hp = tonumber(enemy_num.props.hp)
    mage.props.mana = "1000"
    CF.update_tick(200)
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "meteor_strike", 0.1, 0) == true)
    end)
    mage.props.team = nil -- simula desconexão/limpeza antes da queda do meteoro
    for t = 201, 230 do
        CF.update_tick(t)
        DelayedCasts.update_tick(t)
    end
    assert(tonumber(enemy_num.props.hp) < prev_enemy_hp, "meteor_strike must still hit enemy using captured caster_team")
    assert(ally_num.props.hp == "5000", "meteor_strike must still spare ally even if caster team became nil")

    -- 4. meteor_strike com caster já sem team no momento do cast não atinge ninguém
    local ally_hp_before = tonumber(ally_num.props.hp)
    local enemy_hp_before = tonumber(enemy_num.props.hp)
    mage.props.mana = "1000"
    CF.update_tick(800)
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "meteor_strike", 0.1, 0) == true)
    end)
    for t = 801, 830 do
        CF.update_tick(t)
        DelayedCasts.update_tick(t)
    end
    assert(tonumber(ally_num.props.hp) >= ally_hp_before and tonumber(enemy_num.props.hp) >= enemy_hp_before,
        "meteor_strike cast with nil team must deal no damage")

    -- 5. fury_reward em 1v1 com projétil aliado no ar não deve ser bloqueado
    local env_1v1 = make_server_env(false)
    env_1v1.CharacterFactory.update_tick(100)
    local duelist = env_1v1.spawn_entity(20, "arya", "1", 0, 0)
    local duel_enemy = env_1v1.spawn_entity(21, "default", "2", 10, 0)
    local allied_proj = env_1v1.spawn_entity(22, "default", "1", 4, 0)
    allied_proj.entity_type = "Projectile"
    allied_proj.props.entity_type = "projectile"
    duelist.props.fury_active = "false"
    with_fixed_random(0.99, function()
        local ok = env_1v1.CharacterFactory.execute_skill(20, "fury_reward", 1, 0)
        assert(ok == true, "fury_reward in 1v1 must not be blocked by an allied projectile")
    end)
    assert(tonumber(duel_enemy.props.hp) < 5000, "fury_reward must damage enemy in 1v1 even with allied projectile active")
end)

run_test("skills AoE/melee usam TeamUtils.get_enemies sem fallback assimétrico de team", function()
    local skills = {
        "frost_nova", "shield_bash", "earthquake_slam", "whirlwind_dash",
        "slash", "heavy_strike", "fury_reward", "meteor_strike",
    }
    for _, skill_name in ipairs(skills) do
        local path = "server/scripts/default_arena/data/skills/" .. skill_name .. ".lua"
        local f = assert(io.open(path, "rb"), "missing skill file: " .. path)
        local src = f:read("*a")
        f:close()
        assert(src:find('require%("core%.team_utils"%)') ~= nil, skill_name .. " must require core.team_utils")
        assert(src:find("TeamUtils.get_enemies") ~= nil, skill_name .. " must use TeamUtils.get_enemies")
        assert(src:find("target_team") == nil, skill_name .. " must not compare target_team manually")
        assert(src:find('or%s+"1"') == nil, skill_name .. " must not use asymmetric team fallback or \"1\"")
        assert(src:find('or%s+"2"') == nil, skill_name .. " must not use asymmetric team fallback or \"2\"")
    end
end)

run_test("fireball spawns authoritative Projectile entity, travels across ticks, deals magical AoE damage and spares allies", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    env.spawn_entity(1, "mage", "1", 0, 0)
    local enemy_in = env.spawn_entity(2, "warrior", "2", 46, 2)   -- hit when projectile reaches x=44 (dist ~ 2.83 <= 3.5)
    local ally_in = env.spawn_entity(3, "default", "1", 44, 0)    -- same team in path & blast -> spared
    local enemy_out = env.spawn_entity(4, "warrior", "2", 60, 0)  -- outside blast radius (aoe=9.0) -> spared

    with_fixed_random(0.99, function()
        local ok = CF.execute_skill(1, "fireball", 10, 0)
        assert(ok == true)
    end)

    -- Immediately after cast (tick 0), projectile is spawned and no damage is dealt yet
    assert(env.ProjectileSystem.get_active_count() == 1, "fireball must spawn an active Projectile entity")
    assert(enemy_in.props.hp == "6000", "projectile must travel over ticks before dealing damage")

    -- Advance 5 ticks (x = 17.5 a 3.5 u/tick): still in flight
    with_fixed_random(0.99, function()
        env.step_ticks(1, 5)
    end)
    assert(env.ProjectileSystem.get_active_count() == 1, "fireball still in flight at tick 5")
    assert(enemy_in.props.hp == "6000", "enemy at x=46 not reached yet at tick 5")

    -- Advance through tick 13: projectile passes ally at x=44 and collides with enemy_in at (46, 2)
    with_fixed_random(0.99, function()
        env.step_ticks(6, 13)
    end)

    -- Warrior mag_def=60 -> mitigation = 60/160; fireball dmg=850 -> 850 * (100/160)
    local expected_dmg = 850 * (100 / 160)
    assert_near(tonumber(enemy_in.props.hp), 6000 - expected_dmg, 1e-4, "enemy in blast takes magical damage")
    assert_near(enemy_in.x, 46.0, 1e-4, "sensor projectile must not physically push target")
    assert(ally_in.props.hp == "5000", "ally in flight path and blast spared")
    assert(enemy_out.props.hp == "6000", "enemy outside blast spared")
    assert(env.ProjectileSystem.get_active_count() == 0, "projectile destroyed after impact")
end)

run_test("blade_throw stops at first enemy, stuns AoE targets without pushing them, and disarms caster", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    CF.update_tick(100)
    env.spawn_entity(1, "arya", "1", 0, 0)
    local ally_path = env.spawn_entity(2, "default", "1", 6, 0)    -- ally in flight path must NOT stop blade
    local enemy_hit = env.spawn_entity(3, "default", "2", 12, 0)   -- first enemy at d=12 -> impact at x=12
    local enemy_splash = env.spawn_entity(4, "default", "2", 16, 0) -- within aoe_radius=8.0 of x=12
    local enemy_far = env.spawn_entity(5, "default", "2", 25, 0)   -- beyond impact AoE -> unharmed

    with_fixed_random(0.99, function()
        local ok = CF.execute_skill(1, "blade_throw", 1, 0)
        assert(ok == true)
    end)

    -- Caster disarmed immediately on cast for 60 ticks (100 + 60 = 160)
    assert(env.entities[1].props.disarmed_until == "160", "caster must be disarmed for 60 ticks")
    assert(env.ProjectileSystem.get_active_count() == 1, "blade_throw must spawn a Projectile entity")
    assert(enemy_hit.props.hp == "5000", "enemy at d=12 not hit on tick 100 before projectile flight")

    -- Advance 2 ticks (101..102): projectile travels 4 -> 8, passing ally at x=6 without hitting enemy_hit at x=12
    with_fixed_random(0.99, function()
        env.step_ticks(101, 102)
    end)
    assert(ally_path.props.hp == "5000", "ally in path must not take damage")
    assert_near(ally_path.x, 6.0, 1e-4, "ally in path must not be pushed by sensor projectile")
    assert(enemy_hit.props.hp == "5000", "enemy at d=12 not hit yet at tick 102 (x=8)")

    -- On tick 103, enemy_hit is moving (vx=2.0, vy=1.0 from (10,-1) -> (12,0)) and collides with blade at (12,0)
    enemy_hit.x, enemy_hit.y = 10.0, -1.0
    enemy_hit.vx, enemy_hit.vy = 2.0, 1.0
    with_fixed_random(0.99, function()
        env.step_ticks(103, 103)
    end)

    -- Both enemy_hit and enemy_splash take 700 phys damage, 36-tick stun (103 + 36 = 139), and velocity reset
    local expected_dmg = 700 * (100 / 180)
    assert_near(tonumber(enemy_hit.props.hp), 5000 - expected_dmg, 1e-4)
    assert_near(tonumber(enemy_splash.props.hp), 5000 - expected_dmg, 1e-4)
    assert(enemy_hit.props.stunned_until == "139" and enemy_splash.props.stunned_until == "139")
    assert(enemy_hit.vx == 0 and enemy_hit.vy == 0)
    assert(enemy_far.props.hp == "5000" and enemy_far.props.stunned_until == "0")
    assert(env.ProjectileSystem.get_active_count() == 0, "blade_throw projectile destroyed on impact")
end)

run_test("ProjectileSystem destroys projectiles on static obstacle and boundary collisions", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0) -- Team 1 (Arya)
    local p2 = env.join_player(2, 30, 0) -- Team 2 behind wall at x=8

    env.step_ticks(1, 10)

    -- 1. Cast blade_throw and trigger on_static_collision with an obstacle at x=8
    assert(on_action(1, 4, 1, 0) == true)
    assert(env.ProjectileSystem.get_active_count() == 1)

    local proj_id = nil
    for id, e in pairs(env.entities) do
        if e.entity_type == "Projectile" then
            proj_id = id
            break
        end
    end
    assert(proj_id ~= nil, "spawned projectile entity must exist in world")
    assert(env.entities[proj_id].is_sensor == true, "projectile must be configured as sensor")

    on_static_collision(proj_id, 501, -1.0, 0.0)
    assert(env.entities[proj_id] == nil, "on_static_collision must destroy projectile entity")
    assert(env.ProjectileSystem.get_active_count() == 0, "projectile removed from ProjectileSystem tracking")
    assert(p2.props.hp == p2.props.max_hp, "enemy behind static wall must not take damage")

    -- 2. Cast fireball near map boundary (+X = 500) and verify on_boundary_collision destroys it
    assert(on_action(2, 999, 0, 0) == true) -- warrior
    assert(on_action(2, 999, 0, 0) == true) -- archer
    assert(on_action(2, 999, 0, 0) == true) -- mage
    p2.x, p2.y = 492.0, 0.0
    assert(on_action(2, 2, 1, 0) == true) -- fireball (slot 2 do kit do Mage) towards +X wall
    assert(env.ProjectileSystem.get_active_count() == 1)

    env.step_ticks(11, 14)
    assert(env.ProjectileSystem.get_active_count() == 0, "on_boundary_collision must destroy projectile at arena border")
end)

run_test("fury_reward enforces ally lock in team games, unlocks in 1v1, and forces crit when fury_active", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    -- Team game: Arya has living ally (id=2) and fury_active="false" -> blocked without cooldown/mana
    env.spawn_entity(1, "arya", "1", 0, 0)
    env.spawn_entity(2, "default", "1", -20, 0)
    local enemy = env.spawn_entity(3, "default", "2", 5, 0)

    local ok, err = CF.execute_skill(1, "fury_reward", 1, 0)
    assert(ok == false and err:find("bloqueada"))
    assert(enemy.props.hp == "5000")

    -- Activate fury -> succeeds, forces crit (750 * 2.25 * 100/180), and clears fury_active/fury_until
    env.entities[1].props.fury_active = "true"
    env.entities[1].props.fury_until = "999"
    with_fixed_random(0.99, function()
        ok = CF.execute_skill(1, "fury_reward", 1, 0)
        assert(ok == true)
    end)
    -- Dano: base * ratio de ataque * crit * buff de Fúria (+20% no atacante em Fúria)
    local expected_crit_dmg = 750 * (100 / 180) * 2.25 * 1.2
    assert_near(tonumber(enemy.props.hp), 5000 - expected_crit_dmg, 1e-4)
    assert(env.entities[1].props.fury_active == "false", "fury_active must reset after use")
    assert(env.entities[1].props.fury_until == "0", "fury_until must reset after use (buffs end immediately)")

    -- 1v1 mode (remove ally): unlocks even with fury_active="false"
    env.entities[2] = nil
    CF.update_tick(500) -- past cooldown
    with_fixed_random(0.99, function()
        ok = CF.execute_skill(1, "fury_reward", 1, 0)
        assert(ok == true, "fury_reward should unlock in 1v1 without allies")
    end)
end)

run_test("fury_reward cone hitbox: frontal sector hits, behind/beyond/edge misses", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    -- Sem aliados no time -> habilidade desbloqueada mesmo sem fury_active
    env.spawn_entity(1, "arya", "1", 0, 0)

    local expected_crit_dmg = 750 * (100 / 180) * 2.25

    -- Um único cast com mira +X (1,0) cobre todos os casos angulares/espaciais
    local no_regen = function(e) e.props.hp_regen = "0" end
    local e_front   = env.spawn_entity(10, "default", "2", 20, 0)    -- dentro do cone
    local e_edge_in = env.spawn_entity(11, "default", "2", 15, 20)   -- ~53°: dentro (folga do corpo)
    local e_edge_out= env.spawn_entity(12, "default", "2", 8, 20)    -- ~68°: fora do semi-ângulo+folga
    local e_behind  = env.spawn_entity(13, "default", "2", -20, 0)   -- atrás: fora
    local e_beyond  = env.spawn_entity(14, "default", "2", 30, 0)    -- além do alcance: fora
    local e_side    = env.spawn_entity(15, "default", "2", 0, 3)     -- colado na lateral: dentro
    local e_back    = env.spawn_entity(16, "default", "2", -3, 0)    -- colado atrás: fora
    for _, e in ipairs({ e_front, e_edge_in, e_edge_out, e_behind, e_beyond, e_side, e_back }) do
        no_regen(e)
    end

    local a = math.rad(64)
    no_regen(env.spawn_entity(18, "default", "2", 25.9 * math.cos(a), 25.9 * math.sin(a)))
    no_regen(env.spawn_entity(19, "default", "2", 26, 0))

    CF.update_tick(1000)
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "fury_reward", 1, 0) == true)
    end)

    local function hp(id) return tonumber(env.entities[id].props.hp) end
    assert_near(hp(10), 5000 - expected_crit_dmg, 1e-4, "inimigo frontal dentro do alcance deve apanhar")
    assert_near(hp(11), 5000 - expected_crit_dmg, 1e-4, "inimigo na borda interna do cone deve apanhar")
    assert_near(hp(15), 5000 - expected_crit_dmg, 1e-4, "inimigo colado na lateral deve apanhar (contato)")
    assert_near(hp(12), 5000, 1e-4, "inimigo fora do semi-ângulo não deve apanhar")
    assert_near(hp(13), 5000, 1e-4, "inimigo atrás não deve apanhar")
    assert_near(hp(14), 5000, 1e-4, "inimigo além do alcance não deve apanhar")
    assert_near(hp(18), 5000, 1e-4, "corpo fora da ponta deve escapar")
    assert_near(hp(19), 5000 - expected_crit_dmg, 1e-4, "contato tangente ao arco deve acertar")
    assert_near(hp(16), 5000, 1e-4, "inimigo colado atrás não deve apanhar")

    -- Cast seguinte mirado em +Y (0,1): o inimigo ao norte apanha e o a leste (90°) erra
    local e_north = env.spawn_entity(17, "default", "2", 0, 20)
    no_regen(e_north)
    local east_hp_before = hp(10)
    CF.update_tick(1200) -- passa o cooldown de 150 ticks
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "fury_reward", 0, 1) == true)
    end)
    assert_near(hp(17), 5000 - expected_crit_dmg, 1e-4, "inimigo na nova direção da mira deve apanhar")
    assert_near(hp(10), east_hp_before, 1e-4, "inimigo a 90° da mira não deve apanhar")
end)

run_test("shield and whirlwind_dash apply defensive shield and AoE physical damage", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    CF.update_tick(50)
    local caster = env.spawn_entity(1, "arya", "1", 0, 0)
    caster.props.skills_list = caster.props.skills_list .. ",shield"
    local enemy = env.spawn_entity(2, "default", "2", 10, 0)

    assert(CF.execute_skill(1, "shield", 0, 0) == true)
    assert(caster.props.shield == "1000")
    assert(caster.props.shield_active == "1")
    assert(caster.props.shield_end_tick == "200") -- 50 + 150

    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "whirlwind_dash", 1, 0) == true)
    end)
    assert(caster.props.dashing_until == "56", "dash lasts 6 ticks (50 + 6)")
    local expected_dmg = 700 * (100 / 180)
    assert_near(tonumber(enemy.props.hp), 5000 - expected_dmg, 1e-4)
end)

run_test("main.lua on_action enforces CC/death guards and character swap 999", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)
    local p2 = env.join_player(2, 4, 0)
    assert(p1.props.team == "1" and p2.props.team == "2")

    env.step_ticks(1, 10)

    -- Invalid slot
    local ok, err = on_action(1, 99, 1, 0)
    assert(ok == false and err:find("invalid slot"))

    -- Stunned blocks on_action until tick >= stunned_until
    p1.props.stunned_until = "15"
    ok, err = on_action(1, 1, 1, 0)
    assert(ok == false and err:find("Stun"))

    -- Paralyzed blocks on_action
    p1.props.stunned_until = "0"
    p1.props.paralyzed_until = "15"
    ok, err = on_action(1, 1, 1, 0)
    assert(ok == false and err:find("paralisado"))

    -- Disarmed blocks on_action
    p1.props.paralyzed_until = "0"
    p1.props.disarmed_until = "15"
    ok, err = on_action(1, 1, 1, 0)
    assert(ok == false and err:find("desarmado"))

    -- Advance past tick 15: CC expires and slot 1 (slash) executes
    env.step_ticks(11, 15)
    with_fixed_random(0.99, function()
        ok = on_action(1, 1, 1, 0)
        assert(ok == true)
    end)
    assert(tonumber(p2.props.hp) < 5500)

    -- O slash aplica cast_lock_ticks (casting_until = 24): expira o lock aqui para
    -- não interferir nas asserções de move_speed dos próximos ticks
    p1.props.casting_until = "0"

    -- Swap character via ability_id == 999 cycles arya -> warrior -> archer -> mage -> cleric -> enchanter -> arya
    assert(on_move_intent(1, -1, 0) == true)
    assert_near(p1.vx, -2.2, 1e-5, "arya base move_speed")

    assert(on_action(1, 999, 0, 0) == true)
    assert(p1.props.character_name == "warrior")
    env.step_ticks(16, 16)
    assert_near(p1.vx, -1.9, 1e-5, "intent speed updates to warrior move_speed=1.9")

    assert(on_action(1, 999, 0, 0) == true)
    assert(p1.props.character_name == "archer")
    env.step_ticks(17, 17)
    assert_near(p1.vx, -2.1, 1e-5, "intent speed updates to archer move_speed=2.1")

    assert(on_action(1, 999, 0, 0) == true)
    assert(p1.props.character_name == "mage")
    env.step_ticks(18, 18)
    assert_near(p1.vx, -2.0, 1e-5, "intent speed updates to mage move_speed=2.0")

    assert(on_action(1, 999, 0, 0) == true)
    assert(p1.props.character_name == "cleric")
    env.step_ticks(19, 19)
    assert_near(p1.vx, -2.0, 1e-5, "intent speed updates to cleric move_speed=2.0")

    assert(on_action(1, 999, 0, 0) == true)
    assert(p1.props.character_name == "enchanter")
    env.step_ticks(20, 20)
    assert_near(p1.vx, -2.05, 1e-5, "intent speed updates to enchanter move_speed=2.05")

    assert(on_action(1, 999, 0, 0) == true)
    assert(p1.props.character_name == "arya")

    -- Dead player cannot swap or cast
    env.RespawnSystem.mark_dead(1)
    ok, err = on_action(1, 999, 0, 0)
    assert(ok == false and err:find("morto"))
    ok, err = on_action(1, 1, 1, 0)
    assert(ok == false and err:find("morto"))
end)

run_test("End-to-end duel: blade_throw stun/disarm -> ally kill triggers Arya passive -> fury_reward kill -> respawn -> leave", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)     -- Team 1 (Arya)
    local p2 = env.join_player(2, 10, 0)    -- Team 2 (Arya)
    local p3 = env.join_player(3, 55, 0)    -- Team 1 (Arya)

    assert(p1.props.team == "1" and p2.props.team == "2" and p3.props.team == "1")

    -- Swap p2 to Mage so it has ranged fireball
    assert(on_action(2, 999, 0, 0) == true) -- warrior
    assert(on_action(2, 999, 0, 0) == true) -- archer
    assert(on_action(2, 999, 0, 0) == true) -- mage
    assert(p2.props.character_name == "mage")

    env.step_ticks(1, 10)

    -- 1. p1 casts blade_throw (slot 4) at tick 10: disarms p1 immediately (70), projectile hits p2 at tick 12 (stunned_until = 48)
    with_fixed_random(0.99, function()
        assert(on_action(1, 4, 1, 0) == true)
        env.step_ticks(11, 12)
    end)
    assert(p2.props.stunned_until == "48")
    assert(p1.props.disarmed_until == "70")
    assert(on_action(2, 1, 1, 0) == false, "stunned p2 cannot cast")
    assert(on_action(1, 1, 1, 0) == false, "disarmed p1 cannot cast")

    -- 2. Advance to tick 70 (both stun and disarm expired)
    env.step_ticks(13, 70)

    -- 3. Low-HP p3 gets eliminated by p2's fireball projectile -> KDA updates + p1 (allied Arya) gets passive paralysis + fury
    --    (fireball speed=3.5 u/tick: de x=10, atinge p3 em x=55 no tick 82)
    p3.props.hp = "100"
    with_fixed_random(0.99, function()
        assert(on_action(2, 2, 1, 0) == true) -- fireball (slot 2) launched from x=10 towards p3 at x=55
        env.step_ticks(71, 82)                -- 12 ticks at speed 3.5 reaches x=52 and hits p3 at x=55
    end)
    assert(p3.props.hp == "0" and p3.props.is_dead == "true")
    assert(p3.props.deaths == "1" and p2.props.kills == "1")
    assert(p1.props.fury_active == "true")
    assert(p1.props.paralyzed_until == "172") -- 82 + 90
    assert(on_action(1, 2, 1, 0) == false, "paralyzed p1 cannot cast fury_reward yet")

    -- 4. Advance to tick 172: paralysis expires, p1 moves next to p2 and finishes p2 with fury_reward (slot 2)
    env.step_ticks(83, 172)
    p2.x, p2.y = 5, 0
    p2.props.hp = "200"
    with_fixed_random(0.99, function()
        assert(on_action(1, 2, 1, 0) == true)
    end)
    assert(p2.props.hp == "0" and p2.props.is_dead == "true")
    assert(p2.props.deaths == "1" and p1.props.kills == "1")
    assert(p1.props.fury_active == "false")

    -- 5. Advance to tick 472 (300 ticks after tick 172): both p3 (died at 82) and p2 (died at 172) have respawned
    env.step_ticks(173, 472)
    assert(p3.props.is_dead == "false" and p3.props.hp == p3.props.max_hp)
    assert(p2.props.is_dead == "false" and p2.props.hp == p2.props.max_hp)

    -- 6. p3 leaves team 1 (now team1=1, team2=1); next join p4 gets balanced onto team 1
    on_player_leave(3)
    assert(env.entities[3] == nil)
    local p4 = env.join_player(4, -10, 0)
    assert(p4.props.team == "1", "team balancing should allocate p4 to team 1 after p3 left")
end)

run_test("server publishes skill_ranges from data/skills and the client defaults never drift from it", function()
    local env = make_server_env(false)
    local SkillRanges = require("skill_ranges")
    SkillRanges.reset()

    -- Cada personagem publica alcance:raio das próprias skills (somente as que têm alcance;
    -- "shield" não tem range e "frost_nova" publica range=0 por ser centrada no conjurador)
    local expected_by_char = {
        arya = { "slash", "fury_reward", "whirlwind_dash", "blade_throw" },
        mage = { "magic_missile", "fireball", "frost_nova", "meteor_strike" },
        warrior = { "heavy_strike", "shield_bash", "shield", "earthquake_slam" },
        archer = { "quick_shot" },
        cleric = { "smite" },
        enchanter = { "kinetic_pulse" },
    }
    local id = 0
    for char_name, skills in pairs(expected_by_char) do
        id = id + 1
        local ent = env.spawn_entity(id, char_name, "1", 0, 0)
        local published = SkillRanges.parse(ent.props.skill_ranges)
        for _, skill_name in ipairs(skills) do
            local data = require("data.skills." .. skill_name)
            if data.range == nil then
                assert(published[skill_name] == nil, char_name .. " must NOT publish " .. skill_name .. " (sem alcance)")
            else
                assert(published[skill_name], char_name .. " must publish skill_ranges for " .. skill_name)
                assert_near(published[skill_name].range, data.range, 1e-3, skill_name .. " published range")
                assert_near(published[skill_name].aoe, data.aoe_radius, 1e-3, skill_name .. " published aoe")
                if data.cone_half_angle_deg then
                    assert_near(published[skill_name].half_angle_deg, data.cone_half_angle_deg, 1e-3,
                        skill_name .. " published cone half-angle")
                end
            end
        end
    end

    -- Skill sem alcance (shield) não entra na propriedade
    local built = SkillRanges.parse(env.CharacterFactory.build_skill_ranges({ "slash", "shield", "nao_existe" }))
    assert(built.slash and built.shield == nil and built.nao_existe == nil,
        "skills without range (shield) or unknown skills must not be published")
    assert(env.CharacterFactory.build_skill_ranges({}) == "", "no skills -> empty string")

    -- Anti-deriva: os padrões embutidos no cliente têm que ser iguais aos data/skills/*.lua
    for name, def in pairs(SkillRanges.DEFAULTS) do
        local data = require("data.skills." .. name)
        assert_near(def.range, data.range, 1e-3, "client default range drifted from server for " .. name)
        assert_near(def.aoe, data.aoe_radius, 1e-3, "client default aoe drifted from server for " .. name)
    end

    -- Anti-deriva de cooldowns e mana_cost em SkillRanges.SKILL_META (ticks a 30 Hz -> segundos)
    for name, meta in pairs(SkillRanges.SKILL_META) do
        local data = require("data.skills." .. name)
        assert_near(meta.cooldown * 30, data.cooldown, 1e-3, "client SKILL_META cooldown drifted from server for " .. name)
        assert_near(meta.mana_cost, data.mana_cost or 0, 1e-3, "client SKILL_META mana_cost drifted from server for " .. name)
    end

    -- Anti-deriva da geometria de mira (indicador drag-to-aim): os shapes declarados
    -- no cliente precisam refletir a hitbox real implementada em data/skills/*.lua.
    assert(SkillRanges.aim_shape("slash") == "strike", "slash must be a strike (hit test só em frações do range)")
    assert(SkillRanges.aim_shape("heavy_strike") == "strike", "heavy_strike must be a strike (hit test só em frações do range)")
    assert(SkillRanges.aim_shape("fury_reward") == "cone", "fury_reward must use its full sector")
    assert(SkillRanges.aim_shape("whirlwind_dash") == "corridor", "whirlwind_dash must be a corridor (dano ao longo do percurso)")
    assert(SkillRanges.aim_shape("shield_bash") == "corridor", "shield_bash must be a corridor (dano ao longo do percurso)")
    assert(SkillRanges.aim_shape("healing_light") == "cone", "healing_light must be a cone (hit test em setor angular)")
    assert(SkillRanges.aim_shape("aegis_barrier") == "cone", "aegis_barrier must be a cone (hit test em setor angular)")
    assert(SkillRanges.aim_shape("fireball") == "point", "projectile/zone skills keep the point shape")
    assert(SkillRanges.aim_shape("skill_desconhecida") == "point", "unknown skills fall back to point")

    -- aim_reach: alcance real de acerto usado pelo auto-aim
    assert_near(SkillRanges.aim_reach("slash"), 16.0 * 0.5 + 7.0, 1e-6, "slash real reach = 0.5*range + aoe")
    assert_near(SkillRanges.aim_reach("heavy_strike"), 16.0 * 0.5 + 7.0, 1e-6, "heavy_strike real reach = 0.5*range + aoe")
    assert_near(SkillRanges.aim_reach("fury_reward"), 24.0, 1e-6, "fury_reward cone reaches the full range")
    assert_near(SkillRanges.aim_reach("whirlwind_dash"), 40.0 + 10.0, 1e-6, "corridor reach = range + aoe")
    assert_near(SkillRanges.aim_reach("healing_light"), 36.0, 1e-6, "cone reach = range (sem somar aoe visual)")
    assert_near(SkillRanges.aim_reach("aegis_barrier"), 36.0, 1e-6, "cone reach = range (sem somar aoe visual)")
    assert_near(SkillRanges.aim_reach("meteor_strike"), 56.0 + 18.0, 1e-6, "ground_aoe reach = range + aoe")

    -- strike_offsets do cliente == strike_offsets publicado no data file do servidor
    for skill_name, client_offsets in pairs(SkillRanges.STRIKE_OFFSETS) do
        local data = require("data.skills." .. skill_name)
        assert(data.strike_offsets, "strike_offsets must exist on server for " .. skill_name)
        assert(#client_offsets == #data.strike_offsets, "strike offsets count drifted for " .. skill_name)
        for i, frac in ipairs(client_offsets) do
            assert_near(frac, data.strike_offsets[i], 1e-9, "strike offset " .. i .. " drifted for " .. skill_name)
        end
    end

    -- cone_dot do cliente == cone_dot publicado no data file do servidor
    for skill_name, client_dot in pairs(SkillRanges.CONE_DOTS) do
        local data = require("data.skills." .. skill_name)
        assert(data.cone_dot, "cone_dot must exist on server for " .. skill_name)
        assert_near(client_dot, data.cone_dot, 1e-9, "cone_dot drifted for " .. skill_name)
    end
end)

run_test("cast_lock_ticks: attacks root via casting_until while whirlwind_dash and shield do not", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    CF.update_tick(200)
    local e = env.spawn_entity(1, "arya", "1", 0, 0)
    e.props.skills_list = e.props.skills_list .. ",shield"
    assert(e.props.casting_until == "0", "casting_until must be initialized to 0")

    -- Slash: cast_lock_ticks = 9 -> casting_until = 209, velocity zerada
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "slash", 1, 0) == true)
    end)
    assert(e.props.casting_until == "209", "slash must set casting_until = tick + 9")
    assert(e.vx == 0 and e.vy == 0, "cast lock must zero velocity")

    -- Fury reward (1v1: sem aliados na entidade -> desbloqueada): cast_lock_ticks = 24
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "fury_reward", 1, 0) == true)
    end)
    assert(e.props.casting_until == "224", "fury_reward must set casting_until = tick + 24")

    -- Blade throw: cast_lock_ticks = 24
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "blade_throw", 1, 0) == true)
    end)
    assert(e.props.casting_until == "224", "blade_throw must set casting_until = tick + 24")

    -- Expira o cast lock e avança tick
    CF.update_tick(300)
    assert(e.props.casting_until == "0", "casting_until must reset to 0 after expiry")

    -- Whirlwind dash: mobilidade via dashing_until, SEM casting_until
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "whirlwind_dash", 1, 0) == true)
    end)
    assert(e.props.casting_until == "0", "whirlwind_dash must not set casting_until")
    assert(e.props.dashing_until == "306", "whirlwind_dash must keep dashing_until mobility")

    -- Shield: buff instantâneo, sem cast lock
    CF.update_tick(400)
    assert(CF.execute_skill(1, "shield", 0, 0) == true)
    assert(e.props.casting_until == "0", "shield must not set casting_until")
end)

run_test("on_move_intent/on_tick root the caster during casting_until and resume the held intent after", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)  -- Time 1 (Arya)
    local p2 = env.join_player(2, 40, 0) -- Time 2, longe para não colidir

    env.step_ticks(1, 5)

    -- Slash no tick 5 -> casting_until = 14 (5 + 9)
    with_fixed_random(0.99, function()
        assert(on_action(1, 1, 1, 0) == true)
    end)
    assert(p1.props.casting_until == "14")

    -- Intenção de movimento durante o cast lock: aceita, mas zera velocidade
    assert(on_move_intent(1, 1, 0) == true)
    assert(p1.vx == 0 and p1.vy == 0, "cast lock must zero velocity on move intent")

    -- Ticks 6..13: enraizado, não avança
    env.step_ticks(6, 13)
    assert_near(p1.x, 0, 1e-4, "caster must not move while casting_until is active")
    assert(p1.vx == 0 and p1.vy == 0)

    -- Tick 14: lock expira -> intenção registrada retoma o movimento sem novo input
    env.step_ticks(14, 16)
    assert(p1.x > 0.5, "movement must resume right after cast lock expires")

    -- Whirlwind dash (slot 3): mobilidade preservada via dashing_until, sem cast lock
    with_fixed_random(0.99, function()
        assert(on_action(1, 3, 1, 0) == true)
    end)
    assert(p1.props.casting_until == "0", "whirlwind_dash must not set casting_until")
    assert(tostring(p1.props.dashing_until) == "22", "dash must last 6 ticks (16 + 6)")

    -- Durante o dash, o impulso físico prevalece sobre a intenção de movimento
    on_move_intent(1, -1, 0)
    env.step_ticks(17, 18)
    assert(p1.vx > 5, "dash velocity must prevail during whirlwind_dash, got vx=" .. tostring(p1.vx))
end)

run_test("whirlwind_dash cancels an active casting_until and does not freeze after the dash", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)    -- Time 1 (Arya)
    local p2 = env.join_player(2, 0, -40)  -- Time 2, em outra faixa para não colidir

    env.step_ticks(1, 5)

    -- Fury reward (slot 2) no tick 5 -> casting_until = 29 (5 + 24)
    with_fixed_random(0.99, function()
        assert(on_action(1, 2, 1, 0) == true)
    end)
    assert(p1.props.casting_until == "29")

    -- Whirlwind dash (slot 3) ainda no tick 5: mobilidade cancela o cast lock
    with_fixed_random(0.99, function()
        assert(on_action(1, 3, 1, 0) == true)
    end)
    assert(p1.props.casting_until == "0", "whirlwind_dash must clear casting_until")
    assert(tostring(p1.props.dashing_until) == "11", "dash must last 6 ticks (5 + 6)")

    -- Fim do dash no tick 11: o lock restante de fury_reward não pode congelar o jogador
    env.step_ticks(6, 11)
    assert(on_move_intent(1, 1, 0) == true)
    assert(p1.vx > 0, "movement must resume right after dash ends, got vx=" .. tostring(p1.vx))
end)

run_test("casting a locked skill during whirlwind_dash ends dashing_until entirely", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)    -- Time 1 (Arya)
    local p2 = env.join_player(2, 0, -40)  -- Time 2, em outra faixa

    env.step_ticks(1, 5)

    -- Whirlwind dash (slot 3) no tick 5 -> dashing_until = 11
    with_fixed_random(0.99, function()
        assert(on_action(1, 3, 1, 0) == true)
    end)
    assert(tostring(p1.props.dashing_until) == "11")

    -- Slash (slot 1) ainda no tick 5: cast lock encerra o dash por completo
    with_fixed_random(0.99, function()
        assert(on_action(1, 1, 1, 0) == true)
    end)
    assert(p1.props.casting_until == "14", "slash cast lock = 5 + 9")
    assert(p1.props.dashing_until == "0", "cast-lock skill must clear dashing_until, not just zero velocity")
    assert(p1.vx == 0 and p1.vy == 0)

    -- Após o cast lock expirar (tick 14), movimento normal de caminhada — sem dash residual
    env.step_ticks(6, 14)
    assert(on_move_intent(1, 1, 0) == true)
    assert_near(p1.vx, 2.2, 1e-4, "walk speed resumes after cast lock, no dash remnant")
end)

run_test("Slow CC & test zone [20,30]x[20,30]: rectilinear continuous input decelerates same tick, restores after expiry, and cancels on death", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 12.0, 25.0) -- Arya (move_speed = 2.2), aligned with y=25 towards [20, 30] x [20, 30]
    local p2 = env.join_player(2, -50.0, -50.0) -- Enemy far away

    -- Player sends a SINGLE move intent East (1, 0) and holds straight line without any further on_move_intent
    assert(on_move_intent(1, 1, 0) == true)
    assert_near(p1.vx, 2.2, 1e-5, "initial full walk speed 2.2")

    -- Tick 1..3: 12.0 -> 14.2 -> 16.4 -> 18.6 (still outside x >= 20, post_x at tick 3 was 18.6 < 20)
    env.step_ticks(1, 3)
    assert_near(p1.x, 18.6, 1e-4)
    assert(p1.props.slowed_until == "0")
    assert_near(p1.vx, 2.2, 1e-5)

    -- Tick 4: from 18.6, post_x = 20.8 enters [20, 30] x [20, 30]!
    -- Slow is applied immediately without any new on_move_intent!
    env.step_ticks(4, 4)
    assert(tonumber(p1.props.slowed_until) == 64, "slowed_until = 4 + 60 = 64")
    assert(p1.props.slow_multiplier == "0.5", "slow_multiplier = 0.5")
    assert_near(p1.vx, 1.1, 1e-5, "rectilinear velocity immediately halved to 1.1")

    -- Advance across the entire [20, 30] zone until p1 exits past x > 30 (still zero new on_move_intent!)
    local last_refresh_tick = 4
    local tick = 4
    while p1.x <= 30.0 do
        tick = tick + 1
        env.step_ticks(tick, tick)
        assert_near(p1.vx, 1.1, 1e-5, "maintains 50% speed throughout slow zone without compounding")
        if tonumber(p1.props.slowed_until) == tick + 60 then
            last_refresh_tick = tick
        end
    end

    local expected_expiry_tick = tonumber(p1.props.slowed_until)
    assert(expected_expiry_tick == last_refresh_tick + 60, "slow lingers for 60 ticks after leaving zone")

    -- 1 tick before expiration: still slowed at 1.1
    env.step_ticks(tick + 1, expected_expiry_tick - 1)
    assert(tonumber(p1.props.slowed_until) == expected_expiry_tick)
    assert_near(p1.vx, 1.1, 1e-5, "still slowed 1 tick before expiry")

    -- Exact expiration tick: slowed_until resets to 0 and velocity restores to 2.2 automatically!
    env.step_ticks(expected_expiry_tick, expected_expiry_tick)
    assert(p1.props.slowed_until == "0" and p1.props.slow_multiplier == "1")
    assert_near(p1.vx, 2.2, 1e-5, "normal velocity 2.2 automatically restored after slow expires")

    -- Also verify on_move_intent while slowed multiplies speed by slow_multiplier, and death cancels slow
    local t_now = expected_expiry_tick + 1
    env.CombatSystem.apply_slow(1, 0.5, 90, t_now)
    assert(on_move_intent(1, 0, 1) == true) -- change direction while slowed
    assert_near(p1.vx, 0.0, 1e-5)
    assert_near(p1.vy, 1.1, 1e-5, "on_move_intent respects active slow_multiplier")

    -- Direct set_property (slowed_until / slow_multiplier) right after create_character / tick 0 is also respected in on_move_intent
    local p3 = env.join_player(3, -20.0, -20.0)
    Loci.Commands.set_property(3, "slowed_until", tostring(t_now + 50))
    Loci.Commands.set_property(3, "slow_multiplier", "0.25")
    assert(on_move_intent(3, 1, 0) == true)
    assert_near(p3.vx, 2.2 * 0.25, 1e-5, "direct set_property slowed_until/slow_multiplier respected by on_move_intent")

    with_fixed_random(0.99, function()
        local res = env.CombatSystem.process_hit(2, 1, 99999, env.CombatSystem.DamageType.TRUE, false)
        assert(res.lethal == true)
    end)
    assert(p1.props.is_dead == "true")
    assert(p1.props.slowed_until == "0" and p1.props.slow_multiplier == "1", "slow cancelled on death")
end)

run_test("ArenaObstacles.initialize() and cleanup() work without global pairs()", function()
    local saved_pairs = _G.pairs
    local spawned = {}
    local destroyed = {}
    local next_id = 0

    _G.Loci = {
        Log = { info = function() end, warn = function() end, error = function() end },
        Commands = {
            spawn_static_obstacle = function(data)
                next_id = next_id + 1
                spawned[next_id] = data
                return next_id
            end,
            destroy_static_obstacle = function(id)
                destroyed[id] = true
            end
        }
    }

    package.loaded["data.arena_obstacles"] = nil
    _G.pairs = nil
    local ok_req, ArenaObstacles = pcall(require, "data.arena_obstacles")
    assert(ok_req, "require('data.arena_obstacles') failed without pairs(): " .. tostring(ArenaObstacles))

    local ok_init, init_res = pcall(ArenaObstacles.initialize)
    assert(ok_init and init_res == true, "ArenaObstacles.initialize() failed without pairs(): " .. tostring(init_res))
    -- obstáculos do mapa Mata-mata (muros + caixas), gerados por scripts/build_arena_map.py
    local expected = #ArenaObstacles.obstacle_list
    assert(expected > 0 and #ArenaObstacles.created_list == expected,
        "Expected " .. expected .. " obstacles, got " .. tostring(#ArenaObstacles.created_list))

    local ok_clean, removed = pcall(ArenaObstacles.cleanup)
    _G.pairs = saved_pairs

    assert(ok_clean and removed == expected, "ArenaObstacles.cleanup() must remove all obstacles")
    for i = 1, expected do
        assert(destroyed[i] == true, "Obstacle ID " .. i .. " should be destroyed")
    end
end)

run_test("warrior kit: shield_bash dashes and stuns, earthquake_slam leaps then slams AoE on landing", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    CF.update_tick(100)
    env.spawn_entity(1, "warrior", "1", 0, 0)
    local enemy_path = env.spawn_entity(2, "default", "2", 10, 0)  -- dentro do cone do shield_bash
    local enemy_slam = env.spawn_entity(3, "default", "2", 30, 0)  -- perto do ponto de aterrissagem (28,0)
    local ally = env.spawn_entity(4, "default", "1", 20, 0)        -- mesmo time -> poupado

    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "shield_bash", 1, 0) == true)
    end)
    assert(env.entities[1].props.dashing_until == "104", "shield_bash dash = 4 ticks (100 + 4)")

    -- 280 físico vs phys_def=80 -> 280 * (100/180); stun = 100 + 24
    local expected_bash = 280 * (100 / 180)
    assert_near(tonumber(enemy_path.props.hp), 5000 - expected_bash, 1e-4)
    assert(enemy_path.props.stunned_until == "124", "shield_bash stun = cast + 24 ticks")
    assert(enemy_path.props.casting_until == "0", "shield_bash cancels target cast lock")
    assert(ally.props.hp == "5000", "ally in bash path must be spared")
    assert(enemy_slam.props.hp == "5000", "enemy beyond bash reach must be spared")

    -- Cooldown de shield_bash = 210 ticks -> pronto no tick 310
    CF.update_tick(310)
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "earthquake_slam", 1, 0) == true)
    end)
    assert(env.entities[1].props.dashing_until == "318", "slam leap = 8 ticks (310 + 8)")
    assert(enemy_slam.props.hp == "5000", "slam impact must be delayed until landing tick")

    -- Avança até o tick de aterrissagem: impacto em área resolve via DelayedCasts
    env.step_ticks(311, 318)
    local expected_slam = 550 * (100 / 180)
    assert_near(tonumber(enemy_slam.props.hp), 5000 - expected_slam, 1e-4)
    assert(enemy_slam.props.stunned_until == "354", "slam stun = 310 + 8 + 36")
    assert(enemy_slam.props.casting_until == "0")
    assert(ally.props.hp == "5000", "ally inside slam radius must be spared")
    -- enemy_path em x=10 está a 18u do ponto de impacto (28,0): fora do aoe 14 -> só sofreu o bash
    assert_near(tonumber(enemy_path.props.hp), 5000 - expected_bash, 1e-4)
end)

run_test("mage kit: magic_missile direct hit, frost_nova 360 stun, meteor_strike delayed AoE", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory

    CF.update_tick(50)
    env.spawn_entity(1, "mage", "1", 0, 0)
    local enemy_front = env.spawn_entity(2, "default", "2", 20, 0)
    local enemy_back = env.spawn_entity(3, "default", "2", -8, 0)

    -- Slot 1: magic_missile — projétil direto de médio alcance, sem AoE
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "magic_missile", 1, 0) == true)
    end)
    assert(env.ProjectileSystem.get_active_count() == 1, "magic_missile must spawn a Projectile")
    assert(enemy_front.props.hp == "5000", "missile must travel before hitting")

    env.step_ticks(51, 56)
    -- 440 mágico vs mag_def=60 -> 440 * (100/160) = 275; sem stun
    assert_near(tonumber(enemy_front.props.hp), 5000 - 440 * (100 / 160), 1e-4)
    assert(enemy_front.props.stunned_until == "0", "magic_missile applies no stun")
    assert(enemy_back.props.hp == "5000", "enemy behind caster must be ignored")
    assert(env.ProjectileSystem.get_active_count() == 0, "missile destroyed on impact")

    -- Slot 3: frost_nova — onda 360º instantânea centrada no conjurador
    CF.update_tick(290)
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "frost_nova", 1, 0) == true)
    end)
    -- enemy_back em (-8,0) está dentro do raio 14; enemy_front em (20,0) está fora
    assert_near(tonumber(enemy_back.props.hp), 5000 - 380 * (100 / 160), 1e-4)
    assert(enemy_back.props.stunned_until == "308", "frost_nova stun = 290 + 18")
    assert_near(tonumber(enemy_front.props.hp), 5000 - 440 * (100 / 160), 1e-4,
        "enemy_front fora do raio da nova não sofre dano adicional")

    -- Slot 4: meteor_strike — dano agendado para daqui a 24 ticks no ponto mirado (56,0)
    CF.update_tick(770)
    enemy_back.props.hp_regen = "0" -- isola a asserção do regen passivo durante a janela do meteoro
    local enemy_impact = env.spawn_entity(4, "default", "2", 56, 0)
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "meteor_strike", 1, 0) == true)
    end)
    assert(enemy_impact.props.hp == "5000", "meteor must not deal damage during the warning window")

    env.step_ticks(771, 794)
    assert_near(tonumber(enemy_impact.props.hp), 5000 - 1300 * (100 / 160), 1e-4)
    -- Inimigos fora do raio 18 do impacto não são atingidos
    assert_near(tonumber(enemy_back.props.hp), 5000 - 380 * (100 / 160), 1e-4)
end)

run_test("slot 1 target-lock: ranged basic attack homes onto the locked enemy and melee slash hits it consistently", function()
    local function find_projectile(env)
        for _, e in pairs(env.entities) do
            if e.entity_type == "Projectile" or e.is_sensor then return e end
        end
        return nil
    end

    -- Ranged: archer quick_shot persegue o alvo travado mesmo se ele mudar de posição
    do
        local env = make_server_env(true)
        local p1 = env.join_player(1, 0, 0)    -- Time 1 (Arya)
        local p2 = env.join_player(2, 30, 15)  -- Time 2, dentro do range 52 do quick_shot

        -- Troca p1 para Archer (arya -> warrior -> archer)
        assert(on_action(1, 999, 0, 0) == true)
        assert(on_action(1, 999, 0, 0) == true)
        assert(p1.props.character_name == "archer")

        -- Mira deliberadamente para +X (1,0): o servidor deve sobrescrever para o alvo real
        with_fixed_random(0.99, function()
            assert(on_action(1, 1, 1, 0) == true)
        end)

        local proj = find_projectile(env)
        assert(proj ~= nil, "quick_shot must spawn a projectile")
        assert(proj.props.target_id == "2", "projectile must carry the locked target_id")

        -- Velocidade inicial aponta para o alvo em (30,15), não para +X
        local dl = math.sqrt(30 * 30 + 15 * 15)
        assert_near(proj.vx, 5.0 * (30 / dl), 1e-3, "homing initial vx toward target")
        assert_near(proj.vy, 5.0 * (15 / dl), 1e-3, "homing initial vy toward target")

        -- Alvo faz um movimento lateral (juke) após o disparo
        p2.x, p2.y = 30, 25
        env.step_ticks(1, 1)

        proj = find_projectile(env)
        assert(proj ~= nil, "projectile still in flight after 1 tick")
        local pdx = 30 - proj.x
        local pdy = 25 - proj.y
        local pl = math.sqrt(pdx * pdx + pdy * pdy)
        assert_near(proj.vx, 5.0 * (pdx / pl), 1e-3, "homing must re-aim vx after target moves")
        assert_near(proj.vy, 5.0 * (pdy / pl), 1e-3, "homing must re-aim vy after target moves")

        -- Prossegue até o impacto: o projétil teleguiado acerta o alvo que desviou
        local hp_before = tonumber(p2.props.hp)
        env.step_ticks(2, 20)
        assert(tonumber(p2.props.hp) < hp_before, "homing projectile must damage the locked target")
    end

    -- Melee: slash trava no inimigo mais próximo dentro do alcance e acerta
    -- mesmo quando a mira manual (+X) não cobriria o ângulo do alvo
    do
        local env = make_server_env(true)
        env.join_player(1, 0, 0)    -- Time 1 (Arya)
        local p2 = env.join_player(2, 10, 8) -- Team 2 a ~12.8u (dentro do range 16, fora do arco de +X)

        local hp_before = tonumber(p2.props.hp)
        with_fixed_random(0.99, function()
            assert(on_action(1, 1, 1, 0) == true)
        end)
        assert(tonumber(p2.props.hp) < hp_before, "target-locked slash must hit the nearest enemy in range")
    end
end)

run_test("lethal hit stops a moving player immediately and prevents post-death drift", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)     -- Time 1
    local p2 = env.join_player(2, 50, 0)    -- Time 2

    env.step_ticks(1, 5)
    assert(on_move_intent(2, 1, 0) == true)
    assert(p2.vx > 0, "moving player must have positive vx before death")

    -- Avança 1 tick para consolidar deslocamento e aplica dano letal enquanto anda
    env.step_ticks(1, 6)
    local x_before_kill = p2.x
    p2.props.hp = "100"
    with_fixed_random(0.99, function()
        local res = env.CombatSystem.process_hit(1, 2, 1000, env.CombatSystem.DamageType.TRUE)
        assert(res.success and res.lethal == true, "hit must be lethal")
    end)

    assert(p2.props.is_dead == "true", "player 2 must be marked dead")
    assert(p2.vx == 0 and p2.vy == 0, "velocity must be zeroed immediately on lethal hit")

    -- Ticks seguintes: corpo permanece imóvel no local da morte
    env.step_ticks(5, 11)
    assert(p2.vx == 0 and p2.vy == 0, "dead player velocity must remain zero")
    assert_near(p2.x, x_before_kill, 1e-6, "dead player must not drift after death")
end)

run_test("Arya passive paralysis zeroes residual velocity and prevents sliding during grief animation", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)     -- Time 1 (aliado que vai morrer)
    local p2 = env.join_player(2, 50, 0)    -- Time 2 (inimigo)
    local arya = env.join_player(3, 10, 0)  -- Time 1 (Arya)

    env.step_ticks(1, 5)
    -- Arya andando para a direita
    assert(on_move_intent(3, 1, 0) == true)
    assert(arya.vx > 0, "arya must be moving before ally death")

    env.step_ticks(6, 8)
    local x_before_death = arya.x
    assert(arya.x > 10.0, "arya must have moved while walking")

    -- Knockback/dano residual instantes antes da morte do aliado
    arya.vx = 4.0
    arya.vy = -2.0

    -- Aliado morre por hit letal -> dispara a passiva da Arya (paralisia + fúria)
    p1.props.hp = "10"
    with_fixed_random(0.99, function()
        local res = env.CombatSystem.process_hit(2, 1, 1000, env.CombatSystem.DamageType.TRUE)
        assert(res.success and res.lethal == true, "hit must be lethal")
    end)

    assert(tonumber(arya.props.paralyzed_until) > 8, "ally death must paralyze Arya")
    assert(arya.props.fury_active == "true", "fury must activate on ally death")
    assert(arya.vx == 0 and arya.vy == 0, "residual velocity must be zeroed immediately")

    -- Durante a paralisia a Arya não desliza pelo mapa
    env.step_ticks(9, 40)
    assert_near(arya.x, x_before_death, 1e-6, "paralyzed Arya must not drift from knockback/walk residue")
    assert(arya.vx == 0 and arya.vy == 0, "velocity must stay zero during paralysis")

    -- Velocidade residual surgindo durante a paralisia também é zerada pelo on_tick
    arya.vx = 3.5
    arya.vy = 1.5
    env.step_ticks(41, 45)
    assert(arya.vx == 0 and arya.vy == 0, "on_tick must zero residual velocity injected during paralysis")
    assert_near(arya.x, x_before_death, 1e-6, "paralyzed Arya must not drift on injected velocity")
    assert_near(arya.y, 0.0, 1e-6, "paralyzed Arya y must stay at 0")

    -- Após o fim da paralisia (tick 8 + 90 = 98), o intent antigo não deve retomar caminhada
    env.step_ticks(46, 105)
    assert(arya.props.paralyzed_until == "0", "paralysis must expire after 90 ticks")
    assert(arya.vx == 0 and arya.vy == 0, "discarded intent must not resume walking after paralysis ends")
    assert_near(arya.x, x_before_death, 1e-6, "Arya must remain stopped after paralysis expires without new input")
end)

run_test("Arya passive paralysis interrupts active dash/pull and restores collision filter", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)     -- Time 1 (aliado que vai morrer)
    local p2 = env.join_player(2, 50, 0)    -- Time 2 (inimigo)
    local arya = env.join_player(3, 10, 0)  -- Time 1 (Arya)

    env.step_ticks(1, 5)

    -- Dash ativo (ex.: whirlwind_dash ou puxão do gravity_surge) com filtro de dash
    arya.props.dashing_until = "11"
    arya.collision_layer = 2
    arya.collision_mask = 13
    arya.vx = 3.0
    arya.vy = 0.0

    -- Aliado morre no tick 5 -> paralisia (5 + 90 = 95) é hard CC e cancela o dash
    p1.props.hp = "10"
    with_fixed_random(0.99, function()
        local res = env.CombatSystem.process_hit(2, 1, 1000, env.CombatSystem.DamageType.TRUE)
        assert(res.success and res.lethal == true, "hit must be lethal")
    end)

    assert(tonumber(arya.props.paralyzed_until) == 95, "ally death must set paralyzed_until to tick 95")
    assert(arya.props.fury_active == "true", "fury must activate on ally death")
    assert(arya.props.dashing_until == "0", "paralysis must cancel active dash")
    assert(arya.collision_mask == 15, "paralysis must restore default player collision mask")
    assert(arya.vx == 0 and arya.vy == 0, "paralysis must zero dash velocity")

    local x_after_paralysis = arya.x
    env.step_ticks(6, 30)
    assert_near(arya.x, x_after_paralysis, 1e-6, "Arya must stay stopped during paralysis after dash cancel")
    assert(arya.vx == 0 and arya.vy == 0, "velocity must remain zero after dash cancel")
end)

run_test("slot 1 basic attacks cost zero mana and cast at 0 mana for all characters", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)
    env.step_ticks(1, 5)

    local characters = { "arya", "warrior", "archer", "mage", "cleric", "enchanter", "default" }
    for _, char_name in ipairs(characters) do
        env.CharacterFactory.create_character(1, char_name)
        local slot1_skill = env.CharacterFactory.get_skill_by_slot(1, 1)
        assert(slot1_skill ~= nil, "missing slot 1 skill for " .. char_name)
        local skill_data = env.CharacterFactory.load_skill(slot1_skill)
        assert(skill_data and (skill_data.mana_cost or 0) == 0,
            string.format("slot 1 skill '%s' (%s) must have mana_cost == 0", tostring(slot1_skill), char_name))

        local tick = 100 + (_ * 100)
        env.step_ticks(1, tick)
        p1.props.mana = "0"
        local ok, err = on_action(1, 1, 1, 0)
        assert(ok == true, string.format("slot 1 '%s' (%s) failed at 0 mana: %s", tostring(slot1_skill), char_name, tostring(err)))
        assert(p1.props.mana == "0", "slot 1 cast must not consume mana")
    end
end)

run_test("cleric kit: healing_light, sacred_ground zone regen + mag_def bonus, divine_resurgence", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory
    local CS = env.CombatSystem

    CF.update_tick(100)
    local cleric = env.spawn_entity(1, "cleric", "1", 0, 0)
    local ally = env.spawn_entity(2, "default", "1", 20, 0)
    local enemy = env.spawn_entity(3, "mage", "2", 24, 0)
    cleric.props.hp_regen = "0"
    ally.props.hp_regen = "0"
    ally.props.mana = "50"
    ally.props.mana_regen = "0"

    -- Slot 2: healing_light cura o aliado mais ferido no cone de mira (+500 HP)
    ally.props.hp = "3000"
    assert(CF.execute_skill(1, "healing_light", 1, 0) == true)
    assert(ally.props.hp == "3500", "healing_light must heal injured ally in aim cone by 500")

    -- Sem aliado no cone (mirando para trás): fallback cura o próprio Cleric
    cleric.props.hp = "3000"
    CF.update_tick(300)
    assert(CF.execute_skill(1, "healing_light", -1, 0) == true)
    assert(cleric.props.hp == "3500", "healing_light must self-heal when no ally is in cone")

    -- Slot 3: sacred_ground cria zona em (24, 0) r=12 -> ally em (20,0) dentro, enemy ignorado
    cleric.props.mana_regen = "0"
    cleric.x, cleric.y = 20, 0 -- Cleric dentro da própria zona não deve ganhar +20 MP
    CF.update_tick(400)
    local cleric_mana_before = tonumber(cleric.props.mana)
    assert(CF.execute_skill(1, "sacred_ground", 0.2, 0) == true)
    assert(tonumber(cleric.props.mana) == cleric_mana_before - 40, "sacred_ground must cost 40 mana")
    env.step_ticks(401, 430) -- 1º pulso no tick 430: +80 HP e +20 mag_def_bonus
    assert(ally.props.hp == "3580", "sacred_ground must pulse +80 HP on allies inside zone")
    assert(ally.props.mana == "70", "sacred_ground must pulse +20 mana on allies inside zone")
    assert(tonumber(cleric.props.mana) == cleric_mana_before - 40, "sacred_ground must NOT restore mana to caster itself")
    assert(ally.props.mag_def_bonus == "20", "sacred_ground must grant +20 mag_def_bonus")

    -- Restauração de mana respeita max_mana (default: 150)
    ally.props.mana = "145"
    env.step_ticks(431, 460) -- 2º pulso: restaura apenas 5 de mana
    assert(ally.props.mana == "150", "sacred_ground mana restore must clamp to max_mana")

    -- Dano mágico contra ally deve usar mag_def=60 + 20 = 80 -> 180 * (100/180) = 100
    with_fixed_random(0.99, function()
        local res = CS.process_hit(3, 2, 180, CS.DamageType.MAGICAL)
        assert(res.success, "magical hit must succeed")
        assert_near(res.damage_dealt, 100, 1e-4, "mag_def_bonus +20 must reduce magical damage")
    end)

    -- Slot 4: divine_resurgence cura +700 e aplica escudo de 400 sem reduzir escudo maior
    CF.update_tick(600)
    ally.props.hp = "3000"
    CS.apply_shield(1, 900, 100, 600) -- cleric já tem escudo 900 > 400
    assert(CF.execute_skill(1, "divine_resurgence", 1, 0) == true)
    assert(ally.props.hp == "3700", "divine_resurgence must heal allies in 24u radius by 700")
    assert(ally.props.shield == "400", "divine_resurgence must grant 400 emergency shield")
    assert(cleric.props.shield == "900", "divine_resurgence must not shrink an existing larger shield")
end)

run_test("enchanter kit: aegis_barrier, gravity_surge pull+stun (no corpse pull), bastion_overload speed boost", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)    -- Time 1 (Enchanter)
    local p2 = env.join_player(2, 38, 0)   -- Time 2 (inimigo vivo)
    local p3 = env.join_player(3, 20, 0)   -- Time 1 (aliado)
    local p4 = env.join_player(4, 38, 2)   -- Time 2 (inimigo quase morto para testar hit letal)
    env.CharacterFactory.create_character(1, "enchanter")
    -- p2 vira warrior: a passiva da Arya não pode paralisar o puxão do gravity_surge
    -- (paralisia é hard CC e, pela regra única, interromperia o dash do puxão)
    env.CharacterFactory.create_character(2, "warrior")

    env.step_ticks(1, 50)
    -- Slot 2: aegis_barrier aplica 850 de escudo ao aliado no cone
    p3.props.mana = "40"
    assert(on_action(1, 2, 1, 0) == true)
    assert(p3.props.shield == "850", "aegis_barrier must grant 850 shield to ally in cone")
    assert(p3.props.mana == "90", "aegis_barrier must restore 50 mana to protected ally")

    -- Self-cast de aegis_barrier (mirando longe de aliados) protege o Enchanter sem restaurar mana
    local p5 = env.join_player(5, 0, 50)
    env.CharacterFactory.create_character(5, "enchanter")
    p5.props.mana = "100"
    assert(on_action(5, 2, 0, 1) == true)
    assert(p5.props.shield == "850", "self-cast aegis_barrier must still grant shield")
    assert(p5.props.mana == "65", "self-cast aegis_barrier must only cost 35 mana without self-restore")

    -- Slot 3: gravity_surge em (32, 0) r=10 pega p2 (vivo) e p4 (hit letal)
    env.step_ticks(51, 80)
    p4.props.hp = "50"
    with_fixed_random(0.99, function()
        assert(on_action(1, 3, 1, 0) == true)
    end)
    assert(tonumber(p2.props.stunned_until) == 98, "gravity_surge must stun surviving enemy for 18 ticks")
    assert(p2.vx < 0, "gravity_surge must pull surviving enemy toward vortex center (32,0)")
    assert(p4.props.is_dead == "true", "lethal gravity_surge hit must kill low-HP enemy")
    assert(p4.props.stunned_until == "0" and p4.props.dashing_until == "0",
        "lethal gravity_surge hit must not apply stun or pull dash to dead player")
    assert(p4.vx == 0 and p4.vy == 0, "dead enemy must keep zero velocity after lethal gravity_surge")

    -- Slot 4: bastion_overload concede 1000 shield e +25% velocidade em on_move_intent
    env.step_ticks(81, 120)
    assert(on_action(1, 4, 1, 0) == true)
    assert(p1.props.shield == "1000" and p3.props.shield == "1000",
        "bastion_overload must grant 1000 shield to caster and allies in 22u")
    assert(p1.props.speed_boost_mult == "1.25", "bastion_overload must set 1.25x speed boost")

    -- Após cast_lock (24 ticks), on_move_intent aplica velocidade com boost 1.25x
    env.step_ticks(121, 145)
    assert(on_move_intent(1, 1, 0) == true)
    local base_spd = tonumber(p1.props.move_speed)
    assert_near(p1.vx, base_spd * 1.25, 1e-4, "on_move_intent must apply 1.25x speed boost")
end)

run_test("archer kit: piercing_arrow pierces multiple enemies with fragile, tactical_roll dashes 26u, arrow_rain 5 pulses + slow", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory
    local CS = env.CombatSystem

    CF.update_tick(100)
    local archer = env.spawn_entity(1, "archer", "1", 0, 0)
    local enemy1 = env.spawn_entity(2, "default", "2", 20, 0)
    local enemy2 = env.spawn_entity(3, "default", "2", 40, 0)
    local ally = env.spawn_entity(4, "default", "1", 30, 0)
    enemy1.props.hp_regen = "0"
    enemy2.props.hp_regen = "0"
    ally.props.hp_regen = "0"

    -- Slot 2: piercing_arrow atravessa enemy1 e enemy2 em linha, poupa ally e aplica fragile=1 por 60 ticks
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "piercing_arrow", 1, 0) == true)
    end)
    assert(env.ProjectileSystem.get_active_count() == 1, "piercing_arrow must spawn a Projectile")

    -- Avança 12 ticks (speed 6.5 * 12 = 78u > range 64u): atravessa ambos os inimigos e expira no alcance
    with_fixed_random(0.99, function()
        env.step_ticks(101, 112)
    end)
    local expected_pierce = 720 * (100 / 180)
    assert_near(tonumber(enemy1.props.hp), 5000 - expected_pierce, 1e-4, "piercing_arrow must hit first enemy")
    assert_near(tonumber(enemy2.props.hp), 5000 - expected_pierce, 1e-4, "piercing_arrow must pierce and hit second enemy")
    assert(ally.props.hp == "5000", "piercing_arrow must spare allies in line")
    assert(enemy1.props.fragile == "1" and enemy2.props.fragile == "1", "piercing_arrow must apply fragile=1")
    assert(env.ProjectileSystem.get_active_count() == 0, "piercing_arrow must expire after max range")

    -- Fragile (+30% dano sofrido) amplifica o próximo hit e expira após 60 ticks
    with_fixed_random(0.99, function()
        local res = CS.process_hit(1, 2, 180, CS.DamageType.PHYSICAL)
        assert_near(res.damage_dealt, 130, 1e-4, "fragile=1 must amplify physical damage by +30%")
    end)
    env.step_ticks(113, 180)
    assert(enemy1.props.fragile == "0", "fragile must expire after 60 ticks")

    -- Slot 3: tactical_roll cancela casting_until e desloca 26u em 4 ticks (speed 6.5)
    archer.props.casting_until = "250"
    assert(CF.execute_skill(1, "tactical_roll", 1, 0) == true)
    assert(archer.props.casting_until == "0", "tactical_roll must cancel cast lock")
    assert(archer.props.dashing_until == "184", "tactical_roll dash = 4 ticks (180 + 4)")
    assert_near(archer.vx, 6.5, 1e-4, "tactical_roll vx = 26 / 4 = 6.5")
    -- Em env.step_ticks, o tick 180 já foi integrado antes do cast, logo 181..183 integram 3 passos (19.5u)
    -- e o tick 184 zera a velocidade ao expirar dashing_until.
    env.step_ticks(181, 184)
    assert_near(archer.x, 19.5, 1e-3, "tactical_roll must displace archer during active dash ticks")
    assert(archer.vx == 0 and archer.vy == 0, "tactical_roll must stop when dashing_until expires")

    -- Slot 4: arrow_rain marca (archer.x + 48, 0) r=16; após 10 ticks dispara 5 pulsos de 130 + slow CC
    local enemy_rain = env.spawn_entity(5, "default", "2", archer.x + 48, 0)
    local ally_rain = env.spawn_entity(6, "default", "1", archer.x + 48, 4)
    enemy_rain.props.hp_regen = "0"
    ally_rain.props.hp_regen = "0"
    archer.props.mana = "120"

    CF.update_tick(300)
    assert(CF.execute_skill(1, "arrow_rain", 1, 0) == true)
    -- Durante os 9 ticks de aviso não há dano
    with_fixed_random(0.99, function()
        env.step_ticks(301, 309)
    end)
    assert(enemy_rain.props.hp == "5000", "arrow_rain must not deal damage during 10-tick warning")

    -- Tick 310: 1º pulso dispara + aplica Slow CC (0.65)
    with_fixed_random(0.99, function()
        env.step_ticks(310, 310)
    end)
    local expected_pulse = 220 * (100 / 180)
    assert_near(tonumber(enemy_rain.props.hp), 5000 - expected_pulse, 1e-4, "arrow_rain 1st pulse at +10 ticks")
    assert_near(tonumber(enemy_rain.props.slow_multiplier), 0.65, 1e-4, "arrow_rain must apply slow CC")

    -- Avança além da duração total (311..380): exatamente 5 pulsos de 130 (650 bruto total)
    with_fixed_random(0.99, function()
        env.step_ticks(311, 380)
    end)
    assert_near(tonumber(enemy_rain.props.hp), 5000 - (5 * expected_pulse), 1e-3, "arrow_rain must deal exactly 5 pulses")
    assert(ally_rain.props.hp == "5000", "arrow_rain must spare allies inside AoE")
end)

run_test("TeamUtils.resolve_aim_and_range and ground_aoe skills support partial distance and authoritative clamp", function()
    local env = make_server_env(false)
    local TeamUtils = require("core.team_utils")
    local CF = require("systems.character_factory")

    -- 1. Teste direto de TeamUtils.resolve_aim_and_range
    local ux, uy, r, ratio = TeamUtils.resolve_aim_and_range(0.5, 0, 48.0)
    assert_near(ux, 1.0, 1e-4, "ux=1")
    assert_near(uy, 0.0, 1e-4, "uy=0")
    assert_near(r, 24.0, 1e-4, "half range=24")
    assert_near(ratio, 0.5, 1e-4, "ratio=0.5")

    local ux2, uy2, r2, ratio2 = TeamUtils.resolve_aim_and_range(2.0, 0, 48.0)
    assert_near(ux2, 1.0, 1e-4, "clamped ux=1")
    assert_near(r2, 48.0, 1e-4, "clamped max range=48")
    assert_near(ratio2, 1.0, 1e-4, "clamped ratio=1.0")

    local ux0, uy0, r0, ratio0 = TeamUtils.resolve_aim_and_range(0, 0, 48.0)
    assert_near(ux0, 1.0, 1e-4, "nil vector fallback ux=1")
    assert_near(r0, 48.0, 1e-4, "nil vector fallback max range=48")
    assert_near(ratio0, 1.0, 1e-4, "nil vector fallback ratio=1.0")

    -- 2. arrow_rain com meia distância (0.5 => x=24) vs alvo no alcance máximo (x=48)
    local archer = env.spawn_entity(1, "archer", "1", 0, 0)
    local enemy_mid = env.spawn_entity(2, "default", "2", 24, 0)
    local enemy_far = env.spawn_entity(3, "default", "2", 48, 0)
    enemy_mid.props.hp_regen = "0"
    enemy_far.props.hp_regen = "0"
    archer.props.mana = "200"

    CF.update_tick(100)
    assert(CF.execute_skill(1, "arrow_rain", 0.5, 0) == true)
    with_fixed_random(0.99, function() env.step_ticks(101, 112) end)
    assert(tonumber(enemy_mid.props.hp) < 5000, "arrow_rain at 0.5x range must hit enemy at 24u")
    assert(enemy_far.props.hp == "5000", "arrow_rain at 0.5x range must NOT hit enemy at 48u")

    -- 3. meteor_strike com meia distância (0.5 => x=28) e clamp autoritativo (2.0 => x=56)
    local mage = env.spawn_entity(4, "mage", "1", 0, 100)
    local m_mid = env.spawn_entity(5, "default", "2", 28, 100)
    local m_far = env.spawn_entity(6, "default", "2", 56, 100)
    local m_too_far = env.spawn_entity(7, "default", "2", 112, 100)
    m_mid.props.hp_regen = "0"
    m_far.props.hp_regen = "0"
    m_too_far.props.hp_regen = "0"
    mage.props.mana = "200"

    CF.update_tick(200)
    assert(CF.execute_skill(4, "meteor_strike", 0.5, 0) == true)
    with_fixed_random(0.99, function() env.step_ticks(201, 226) end)
    assert(tonumber(m_mid.props.hp) < 5000, "meteor_strike at 0.5x range must hit enemy at 28u")
    assert(m_far.props.hp == "5000", "meteor_strike at 0.5x range must NOT hit enemy at 56u")

    -- Reset cooldown e testa clamp de 2.0 -> 1.0 (56u, não 112u)
    CF.update_tick(800)
    mage.props.mana = "200"
    assert(CF.execute_skill(4, "meteor_strike", 2.0, 0) == true)
    with_fixed_random(0.99, function() env.step_ticks(801, 826) end)
    assert(tonumber(m_far.props.hp) < 5000, "meteor_strike with len=2.0 must clamp to 56u and hit")
    assert(m_too_far.props.hp == "5000", "meteor_strike with len=2.0 must NOT exceed max range")

    -- 4. sacred_ground com meia distância (0.5 => x=12)
    local cleric = env.spawn_entity(8, "cleric", "1", 0, -100)
    local ally_mid = env.spawn_entity(9, "default", "1", 12, -100)
    ally_mid.props.hp = "1000"
    ally_mid.props.hp_regen = "0"
    cleric.props.mana = "200"
    CF.update_tick(900)
    assert(CF.execute_skill(8, "sacred_ground", 0.5, 0) == true)
    env.step_ticks(901, 935)
    assert(tonumber(ally_mid.props.hp) > 1000, "sacred_ground at 0.5x range must heal ally at 12u")
    -- 5. gravity_surge com meia distância (0.5 => x=16); y=-70 fica dentro do mapa atual (y de -100 a 100)
    -- 5. gravity_surge com meia distância (0.5 => x=16)
    local enchanter = env.spawn_entity(10, "enchanter", "1", 0, -70)
    local g_mid = env.spawn_entity(11, "default", "2", 16, -70)
    local g_far = env.spawn_entity(12, "default", "2", 34, -70)
    g_mid.props.hp_regen = "0"
    g_far.props.hp_regen = "0"
    enchanter.props.mana = "200"
    CF.update_tick(1000)
    assert(CF.execute_skill(10, "gravity_surge", 0.5, 0) == true)
    assert(tonumber(g_mid.props.hp) < 5000, "gravity_surge at 0.5x range must hit enemy at 16u")
    assert(g_far.props.hp == "5000", "gravity_surge at 0.5x range must NOT hit enemy at 34u")

    -- 6. earthquake_slam com meia distância (0.5 => x=14); y=70 fica dentro do mapa atual
    local warrior = env.spawn_entity(13, "warrior", "1", 0, 70)
    local w_mid = env.spawn_entity(14, "default", "2", 14, 70)
    local w_far = env.spawn_entity(15, "default", "2", 32, 70)
    w_mid.props.hp_regen = "0"
    w_far.props.hp_regen = "0"
    warrior.props.mana = "200"
    CF.update_tick(1100)
    assert(CF.execute_skill(13, "earthquake_slam", 0.5, 0) == true)
    with_fixed_random(0.99, function() env.step_ticks(1101, 1110) end)
    assert(tonumber(w_mid.props.hp) < 5000, "earthquake_slam at 0.5x range must hit enemy at 14u")
    assert(w_far.props.hp == "5000", "earthquake_slam at 0.5x range must NOT hit enemy at 32u")
end)

run_test("dash sets pass-through player collision filter and restores it on natural expiry", function()
    local env = make_server_env(true)
    local CF = env.CharacterFactory
    local DashSystem = require("systems.dash_system")

    local p1 = env.join_player(1, 0, 0)   -- arya, Time 1
    env.join_player(2, 60, 0)            -- arya, Time 2 (longe do percurso)
    env.step_ticks(1, 5)

    assert(CF.execute_skill(1, "whirlwind_dash", 1, 0) == true)
    local e = env.entities[1]
    assert(e.collision_layer == 2, "dash keeps player layer")
    assert(e.collision_mask == 13, "dash mask must drop PLAYER bit (SOLID_WALL|TRIGGER_ZONE|PROJECTILE), got " .. tostring(e.collision_mask))
    assert(e.props.dashing_until == "11", "whirlwind_dash = 6 ticks (5 + 6)")
    assert(e.props.casting_until == "0", "dash must clear cast lock")

    -- Expiração natural no tick 11: on_tick zera a velocidade do impulso
    env.step_ticks(6, 11)
    assert(e.props.dashing_until == "0", "dashing_until must expire")
    assert(e.collision_mask == 15, "collision filter must be restored after dash expiry, got " .. tostring(e.collision_mask))
    assert(e.vx == 0 and e.vy == 0, "velocity must be zeroed at dash end")
end)

run_test("dash distance is identical in open field and while passing through an enemy", function()
    local function dash_distance(with_enemy, keep_default_filter)
        local env = make_server_env(true, true)
        local CF = env.CharacterFactory
        local p1 = env.join_player(1, 0, 0)
        if with_enemy then
            env.join_player(2, 20, 0) -- inimigo parado bem no meio do percurso do dash
        end
        env.step_ticks(1, 5)
        assert(CF.execute_skill(1, "whirlwind_dash", 1, 0) == true)
        if keep_default_filter then
            Loci.Commands.set_collision_filter(1, 2, 15)
        end
        local x0 = p1.x
        local enemy = env.entities[2]
        env.step_ticks(6, 11)
        return (p1.x - x0), enemy and enemy.x or nil
    end

    local d_open = dash_distance(false)
    local d_pass, enemy_x = dash_distance(true)

    local d_blocked = dash_distance(true, true)
    assert(d_blocked < d_open - 5, "control with PLAYER collision must shorten the dash")
    assert_near(d_pass, d_open, 1e-6, "enemy in dash path must not shorten the dash")
    assert(d_open > 30.0, "dash must cover most of its 40u range, got " .. tostring(d_open))
    assert_near(enemy_x, 20.0, 1e-6, "stationary enemy must not be pushed by the dash")
end)

run_test("hard CC (stun) interrupts an active dash and restores collision filter", function()
    local env = make_server_env(true)
    local CF = env.CharacterFactory

    local p1 = env.join_player(1, 0, 0)  -- arya, Time 1 (vai dashar)
    local p2 = env.join_player(2, 5, 0)  -- arya, Time 2 -> vira mage para a frost_nova
    env.step_ticks(1, 5)

    assert(CF.execute_skill(1, "whirlwind_dash", 1, 0) == true)
    local e = env.entities[1]
    assert(e.collision_mask == 13 and e.props.dashing_until == "11")

    -- p2 conjura frost_nova (stun em área) no tick 6, pegando a p1 ainda em dash
    CF.create_character(2, "mage")
    env.entities[2].props.mana = "200"
    assert(CF.execute_skill(2, "frost_nova", 0, 0) == true)

    assert(e.props.stunned_until ~= "0" and tonumber(e.props.stunned_until) > 6,
        "frost_nova must stun the dashing enemy")
    assert(e.props.dashing_until == "0", "stun must cancel the active dash")
    assert(e.collision_mask == 15, "stun must restore the player collision mask")
    assert(e.vx == 0 and e.vy == 0, "stun must zero the dash velocity")

    local x_at_cc = e.x
    env.step_ticks(7, 12)
    assert_near(e.x, x_at_cc, 1e-6, "stunned player must not keep dashing after CC")
end)

run_test("blocking wall/void impact cancels dash and restores collision filter", function()
    local env = make_server_env(true)
    local CF = env.CharacterFactory
    local DashSystem = require("systems.dash_system")
    local ArenaMap = require("core.arena_map")

    local p1 = env.join_player(1, 0, 0)
    env.step_ticks(1, 5)

    -- Muro sólido a partir de x >= 30 (células da grade)
    ArenaMap.cell_at = function(cx, cy)
        if (cx + ArenaMap.MIN_X) >= 30 then return 1 end
        return 0
    end

    -- Dash ativo apontando para o muro, com posição/velocidade que fariam o
    -- pós-passo deste tick cair dentro do sólido (simula knockback/overlap)
    DashSystem.begin_dash(1, 5, 6, 10, 0)
    p1.x, p1.y = 28.0, 0.0
    p1.vx, p1.vy = 10.0, 0.0

    env.step_ticks(6, 6)

    assert(p1.props.dashing_until == "0", "wall impact must cancel dashing_until")
    assert(p1.collision_mask == 15, "wall impact must restore the player collision mask")
    assert(p1.vx == 0 and p1.vy == 0, "wall impact must zero velocity")
    assert(p1.x < 30.0, "player must be returned to walkable position, got x=" .. tostring(p1.x))
end)

run_test("swapping character mid-dash stops the impulse without requiring a move intent", function()
    local env = make_server_env(true)
    local caster = env.join_player(1, 0, 0)
    env.step_ticks(1, 5)
    assert(on_action(1, 3, 1, 0))
    env.step_ticks(6, 6)
    local x = caster.x
    assert(x > 0 and on_action(1, 999, 0, 0))
    env.step_ticks(7, 20)
    assert(caster.props.dashing_until == "0" and caster.collision_mask == 15)
    assert_near(caster.x, x, 1e-6, "swap must stop the old impulse")
end)

run_test("a blocked cast restores collisions immediately and permits retreat", function()
    local env = make_server_env(true)
    local caster = env.join_player(1, 28, 0)
    env.step_ticks(1, 5)
    local map = require("core.arena_map")
    map.cell_at = function(cx)
        return cx + map.MIN_X >= 30 and map.SOLID or map.FREE
    end
    assert(on_action(1, 3, 1, 0))
    assert(caster.vx == 0 and caster.props.dashing_until == "0" and caster.collision_mask == 15)
    assert(on_move_intent(1, -1, 0))
    env.step_ticks(6, 6)
    assert(caster.x < 28, "the player must be able to retreat on the next tick")
end)

run_test("interrupting earthquake_slam invalidates the scheduled impact", function()
    local env = make_server_env(true)
    local warrior = env.join_player(1, 0, 0)
    env.CharacterFactory.create_character(1, "warrior")
    env.join_player(2, -6, 0)
    env.CharacterFactory.create_character(2, "mage")
    local target = env.join_player(3, 28, 0)
    target.props.team = "2"
    local hp = target.props.hp
    env.step_ticks(1, 5)
    assert(env.CharacterFactory.execute_skill(1, "earthquake_slam", 1, 0))
    assert(env.CharacterFactory.execute_skill(2, "frost_nova", 1, 0))
    env.step_ticks(6, 14)
    assert(warrior.props.dashing_until == "0" and warrior.x < 5)
    assert(target.props.hp == hp and target.props.stunned_until == "0",
        "cancelled jump must not hit or stun the target at the intended destination")
end)

run_test("earthquake_slam hitting a wall stops the dash but preserves the scheduled impact", function()
    local env = make_server_env(true)
    local warrior = env.join_player(1, 25, 0)
    env.CharacterFactory.create_character(1, "warrior")
    local target = env.join_player(2, 27, 4)
    target.props.team = "2"
    target.props.hp_regen = "0"
    local hp = tonumber(target.props.hp)
    env.step_ticks(1, 5)

    local map = require("core.arena_map")
    map.cell_at = function(cx)
        return cx + map.MIN_X >= 30 and map.SOLID or map.FREE
    end

    assert(env.CharacterFactory.execute_skill(1, "earthquake_slam", 1, 0))
    env.step_ticks(6, 9)
    assert(warrior.props.dashing_until == "0", "wall impact must end dashing_until")
    assert(warrior.collision_mask == 15, "wall impact must restore player collision mask")
    assert(warrior.vx == 0 and warrior.vy == 0, "wall impact must zero velocity")
    assert(warrior.x < 30, "warrior must remain outside the wall")

    env.step_ticks(10, 14)
    assert(tonumber(target.props.hp) < hp, "wall-stopped slam must still deal landing damage where warrior stopped")
    assert(tonumber(target.props.stunned_until) > 13, "wall-stopped slam must still stun nearby enemies")
end)

run_test("earthquake_slam stopped by wall is still cancelled by hard CC before landing", function()
    local env = make_server_env(true)
    local warrior = env.join_player(1, 28, 0)
    env.CharacterFactory.create_character(1, "warrior")
    env.join_player(2, 24, 0)
    env.CharacterFactory.create_character(2, "mage")
    local target = env.join_player(3, 25, 4)
    target.props.team = "2"
    target.props.hp_regen = "0"
    local hp = target.props.hp
    env.step_ticks(1, 5)

    local map = require("core.arena_map")
    map.cell_at = function(cx)
        return cx + map.MIN_X >= 30 and map.SOLID or map.FREE
    end

    assert(env.CharacterFactory.execute_skill(1, "earthquake_slam", 1, 0))
    assert(warrior.props.dashing_until == "0" and warrior.collision_mask == 15 and warrior.vx == 0)

    env.step_ticks(6, 6)
    env.entities[2].props.mana = "200"
    assert(env.CharacterFactory.execute_skill(2, "frost_nova", 0, 0))

    env.step_ticks(7, 14)
    assert(target.props.hp == hp and target.props.stunned_until == "0",
        "hard CC after wall block must cancel the scheduled slam impact")
end)

run_test("dash lifecycle helpers: cancel restores filter, pull survives its own stun", function()
    local env = make_server_env(true)
    local CF = env.CharacterFactory
    local DashSystem = require("systems.dash_system")

    local p1 = env.join_player(1, 0, 0)
    env.step_ticks(1, 5)
    local e = env.entities[1]

    -- cancel_dash: encerra + restaura filtro + zera velocidade
    DashSystem.begin_dash(1, 5, 6, 4, 0)
    assert(e.collision_mask == 13)
    DashSystem.cancel_dash(1)
    assert(e.props.dashing_until == "0")
    assert(e.collision_mask == 15)
    assert(e.vx == 0 and e.vy == 0)

    -- gravity_surge: stun + puxão no mesmo alvo -> o puxão sobrescreve dashing_until
    -- e mantém o filtro de dash até o fim do puxão
    local enchanter = env.spawn_entity(9, "enchanter", "2", 0, -70)
    local victim = env.spawn_entity(10, "default", "1", 20, -70)
    victim.props.hp_regen = "0"
    enchanter.props.mana = "200"
    CF.update_tick(50)
    -- aim 0.5 -> zona centrada em x=16 (range=32*0.5); vítima a 4u do centro
    assert(CF.execute_skill(9, "gravity_surge", 0.5, 0) == true)

    local v = env.entities[10]
    assert(tonumber(v.props.stunned_until) > 50, "gravity_surge must stun the victim")
    assert(tonumber(v.props.dashing_until) > 50, "gravity_surge pull must keep dashing_until")
    assert(v.collision_mask == 13, "pull must use the dash collision filter")
    assert((v.vx ~= 0 or v.vy ~= 0), "pull must keep its impulse velocity")
end)

run_test("all dash skills keep full distance through enemies and restore collision on expiry", function()
    local cases = {
        { char = "arya",    skill = "whirlwind_dash",  enemy_x = 20, dur = 6 },
        { char = "archer",  skill = "tactical_roll",   enemy_x = 10, dur = 4 },
        { char = "warrior", skill = "shield_bash",     enemy_x = 5,  dur = 4 },
        { char = "warrior", skill = "earthquake_slam", enemy_x = 12, dur = 8 },
    }

    local function run_all(with_enemy)
        local results = {}
        for _, c in ipairs(cases) do
            local env = make_server_env(true, true)
            local CF = env.CharacterFactory
            local p1 = env.join_player(1, 0, 0)
            CF.create_character(1, c.char)
            local enemy = nil
            if with_enemy then
                enemy = env.join_player(2, c.enemy_x, 0)
            end
            env.step_ticks(1, 5)
            assert(CF.execute_skill(1, c.skill, 1, 0) == true, c.skill .. " must execute")
            local e = env.entities[1]
            assert(e.collision_mask == 13, c.skill .. " must use pass-through mask during dash")
            local x0 = p1.x
            env.step_ticks(6, 5 + c.dur)
            results[c.skill] = {
                dist = p1.x - x0,
                enemy_x = enemy and enemy.x or nil,
                mask = e.collision_mask,
                until_ = e.props.dashing_until,
            }
        end
        return results
    end

    local open = run_all(false)
    local thru = run_all(true)

    for _, c in ipairs(cases) do
        local o, t = open[c.skill], thru[c.skill]
        -- O dash nunca pode ser ENCURTADO por outro jogador. Se o jogador terminar
        -- o dash sobre o alvo (< 6.5u de bodyblock), a separação pós-dash pode
        -- empurrá-lo alguns décimos para frente — comportamento já existente.
        assert(t.dist >= o.dist - 1e-6,
            c.skill .. " distance was shortened by an enemy in the path: " ..
            string.format("open=%.3f thru=%.3f", o.dist, t.dist))
        assert(t.dist <= o.dist + 2.0,
            c.skill .. " post-dash separation pushed the caster too far: " ..
            string.format("open=%.3f thru=%.3f", o.dist, t.dist))
        assert(o.dist > 5.0, c.skill .. " must displace the caster, got " .. tostring(o.dist))
        assert(t.mask == 15, c.skill .. " must restore player mask after expiry, got " .. tostring(t.mask))
        assert(t.until_ == "0", c.skill .. " must clear dashing_until after expiry")
        -- O inimigo parado nunca é arrastado para frente pelo dash; a separação
        -- pós-dash só pode afastá-lo (ex.: shield_bash termina sobre o alvo).
        assert(t.enemy_x <= c.enemy_x + 1e-6,
            c.skill .. " must not drag the enemy forward, got x=" .. tostring(t.enemy_x))
    end
end)

run_test("Deferred CommandBuffer: lethal hit prevents same-tick corpse stun and dead-caster delayed slam", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory
    local CS = env.CombatSystem

    local mage = env.spawn_entity(1, "mage", "1", 0, 0)
    local warrior = env.spawn_entity(2, "warrior", "1", 0, 0)
    local victim = env.spawn_entity(3, "default", "2", 5, 0)
    local victim2 = env.spawn_entity(4, "default", "2", 6, 0)
    mage.props.mana = "200"
    warrior.props.mana = "200"

    -- Ativa fila diferida de set_property
    local queue = {}
    local orig_set_prop = _G.Loci.Commands.set_property
    _G.Loci.Commands.set_property = function(id, key, value)
        table.insert(queue, { id = id, key = key, value = value })
    end
    local function flush_props()
        for _, cmd in ipairs(queue) do
            orig_set_prop(cmd.id, cmd.key, cmd.value)
        end
        queue = {}
    end

    CF.update_tick(100)

    -- 1. Mata victim no tick 100 antes do flush; frost_nova e shield_bash no mesmo tick não podem aplicar stunned_until
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 3, 6000, CS.DamageType.TRUE, false)
        assert(r.lethal == true)
        assert(CF.execute_skill(1, "frost_nova", 1, 0) == true)
        assert(CF.execute_skill(2, "shield_bash", 1, 0) == true)
    end)
    flush_props()
    assert(victim.props.hp == "0" and victim.props.is_dead == "true")
    assert(victim.props.stunned_until == "0", "frost_nova/shield_bash must not stun corpse killed in same tick")

    -- 2. earthquake_slam: se o warrior morre no tick da aterrissagem (antes de DelayedCasts.update_tick), slam não dispara
    CF.update_tick(400)
    assert(CF.execute_skill(2, "earthquake_slam", 0.2, 0) == true) -- agenda para tick 408
    flush_props()
    CF.update_tick(408)
    with_fixed_random(0.99, function()
        local r_kill = CS.process_hit(4, 2, 6000, CS.DamageType.TRUE, false)
        assert(r_kill.lethal == true)
    end)
    local hp_before = victim2.props.hp
    env.DelayedCasts.update_tick(408)
    flush_props()
    assert(warrior.props.is_dead == "true")
    assert(victim2.props.hp == hp_before, "dead warrior must not detonate delayed earthquake_slam in same tick")

    -- 3. blade_throw letal não deve aplicar stunned_until > 0 em cadáver
    local archer_or_arya = env.spawn_entity(5, "arya", "1", 0, 30)
    local frag = env.spawn_entity(6, "default", "2", 4, 30)
    flush_props()
    frag.props.hp = "100"
    archer_or_arya.props.mana = "200"
    CF.update_tick(500)
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(5, "blade_throw", 1, 0) == true)
    end)
    flush_props()
    for t = 501, 505 do
        CF.update_tick(t)
        with_fixed_random(0.99, function()
            env.ProjectileSystem.update_tick(t)
            local px, py = frag.x, frag.y
            for id, ent in pairs(env.entities) do
                if ent.entity_type == "Projectile" and math.abs(ent.x - px) < 5 and math.abs(ent.y - py) < 5 then
                    env.ProjectileSystem.on_collision(id, 6)
                end
            end
        end)
        flush_props()
    end
    assert(frag.props.hp == "0" and frag.props.is_dead == "true")
    assert(frag.props.stunned_until == "0", "lethal blade_throw must not leave stunned_until > 0 on corpse")
end)

run_test("TeamUtils.restore_mana respects death/bounds and composes mana_regen + sacred_ground + consume_mana under deferred CommandBuffer", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory
    local CS = env.CombatSystem
    local TU = require("core.team_utils")

    local cleric = env.spawn_entity(1, "cleric", "1", 0, 0)
    local enchanter = env.spawn_entity(2, "enchanter", "1", 10, 0)
    local ally = env.spawn_entity(3, "default", "1", 24, 0) -- default: max_mana=150, mana_regen=10
    local killer = env.spawn_entity(4, "mage", "2", 30, 0)
    enchanter.props.mana = "200"
    cleric.props.mana = "200"

    -- Guardas básicas
    assert(TU.restore_mana(nil, 50) == 0)
    assert(TU.restore_mana(3, 0) == 0)
    assert(TU.restore_mana(3, -10) == 0)
    ally.props.mana = "150"
    assert(TU.restore_mana(3, 50) == 0, "already full mana must return 0")

    -- Ativa fila diferida de set_property
    local queue = {}
    local orig_set_prop = _G.Loci.Commands.set_property
    _G.Loci.Commands.set_property = function(id, key, value)
        table.insert(queue, { id = id, key = key, value = value })
    end
    local function flush_props()
        for _, cmd in ipairs(queue) do
            orig_set_prop(cmd.id, cmd.key, cmd.value)
        end
        queue = {}
    end

    -- 1. Morte no mesmo tick impede restore_mana antes do flush
    CF.update_tick(10)
    ally.props.hp = "100"
    ally.props.mana = "50"
    with_fixed_random(0.99, function()
        local r = CS.process_hit(4, 3, 500, CS.DamageType.TRUE, false)
        assert(r.lethal == true)
    end)
    assert(TU.restore_mana(3, 50) == 0, "restore_mana must reject entity killed earlier in same tick")
    flush_props()
    assert(ally.props.mana == "50", "dead ally mana must remain untouched after flush")

    -- Revive ally para testar composição de mana_regen + sacred_ground no tick 30
    require("respawn_system").mark_alive(3)
    ally.props.hp = "5000"
    ally.props.is_dead = "false"
    ally.props.mana = "40"
    flush_props()

    -- Lança sacred_ground no tick 0 -> 1º pulso no tick 30 (mesmo tick do mana_regen!)
    CF.update_tick(0)
    assert(CF.execute_skill(1, "sacred_ground", 1, 0) == true)
    flush_props()
    ally.props.mana = "40"

    -- Tick 30: CharacterFactory.update_tick aplica +10 mana_regen e ZoneSystem aplica +20 sacred_ground
    CF.update_tick(30)
    require("systems.zone_system").update_tick(30)
    flush_props()
    assert(ally.props.mana == "70", "tick 30 mana_regen (+10) + sacred_ground (+20) must compose to 70, got " .. tostring(ally.props.mana))

    -- 2. Ally gasta mana (-35 de fireball) e recebe aegis_barrier (+50) no mesmo tick
    CF.update_tick(60)
    ally.props.skills_list = "fireball"
    ally.props.mana = "80"
    enchanter.x, enchanter.y = 10, 0
    ally.x, ally.y = 24, 0
    assert(CF.execute_skill(3, "fireball", 1, 0) == true) -- consome 35 -> 45
    assert(CF.execute_skill(2, "aegis_barrier", 1, 0) == true) -- restaura +50 em ally -> 95
    flush_props()
    assert(ally.props.mana == "95", "same-tick consume_mana (-35) + aegis_barrier (+50) must compose to 95, got " .. tostring(ally.props.mana))
end)

run_test("Arya fury grants +20% move speed only inside the fury_until window", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)
    env.join_player(2, 60, 0)
    env.step_ticks(1, 10)

    -- Sem Fúria: velocidade base 2.2
    assert(on_move_intent(1, 1, 0) == true)
    assert_near(p1.vx, 2.2, 1e-4, "base walk speed without fury")

    -- Janela de Fúria ativa: +20% -> 2.64
    p1.props.fury_active = "true"
    p1.props.fury_until = "200"
    assert(on_move_intent(1, 1, 0) == true)
    assert_near(p1.vx, 2.64, 1e-4, "fury speed buff must grant +20%")

    -- Expiração automática no update_tick devolve a velocidade base
    env.step_ticks(11, 200)
    assert(p1.props.fury_active == "false" and p1.props.fury_until == "0",
        "fury must auto-expire at fury_until")
    -- O jogador correu até a parede durante os ticks; teleporta de volta antes de medir
    p1.x, p1.y, p1.vx, p1.vy = 0, 0, 0, 0
    assert(on_move_intent(1, 1, 0) == true)
    assert_near(p1.vx, 2.2, 1e-4, "speed must return to base after fury expiry")
end)

run_test("Arya invulnerability blocks CCs/debuffs across real skills, projectiles, and map_quake", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory
    local CS = env.CombatSystem
    local PS = require("systems.projectile_system")
    local MapQuake = require("systems.map_quake")

    CF.update_tick(100)
    local mage = env.spawn_entity(1, "mage", "1", 0, 0)
    local warrior = env.spawn_entity(2, "warrior", "1", 0, 0)
    local enchanter = env.spawn_entity(3, "enchanter", "1", 0, 0)
    local archer = env.spawn_entity(4, "archer", "1", 0, 0)
    local arya = env.spawn_entity(5, "arya", "2", 5, 0)
    mage.props.mana, warrior.props.mana, enchanter.props.mana, archer.props.mana = "500", "500", "500", "500"

    CS.set_invulnerable(5, 250, 100)
    arya.props.stunned_until = "0"
    arya.props.fragile = "0"
    arya.props.dashing_until = "0"

    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "frost_nova", 1, 0) == true)
        assert(CF.execute_skill(2, "shield_bash", 1, 0) == true)
        assert(CF.execute_skill(3, "gravity_surge", 0.15, 0) == true)
        assert(CF.execute_skill(4, "piercing_arrow", 1, 0) == true)
    end)
    CF.update_tick(101)
    PS.update_tick(101)

    assert(arya.props.hp == "5000", "invulnerable Arya must take 0 damage from skills")
    assert(arya.props.stunned_until == "0", "invulnerable Arya must not be stunned by frost_nova/shield_bash/gravity_surge")
    assert(arya.props.fragile == "0", "invulnerable Arya must not get fragile from piercing_arrow")
    assert(arya.props.dashing_until == "0", "invulnerable Arya must not be pulled by gravity_surge")

    -- earthquake_slam landing while target is invulnerable
    CF.update_tick(110)
    assert(CF.execute_skill(2, "earthquake_slam", 0.15, 0) == true)
    for t = 111, 130 do
        CF.update_tick(t)
        env.DelayedCasts.update_tick(t)
    end
    assert(arya.props.hp == "5000" and arya.props.stunned_until == "0",
        "invulnerable Arya must ignore earthquake_slam damage and stun")

    -- blade_throw projectile stun blocked while invulnerable
    local arya_attacker = env.spawn_entity(6, "arya", "1", 0, 0)
    arya_attacker.props.mana = "500"
    CF.update_tick(140)
    assert(CF.execute_skill(6, "blade_throw", 1, 0) == true)
    PS.on_collision(PS._get_active_id and PS._get_active_id() or nil, 5)
    for t = 141, 146 do
        CF.update_tick(t)
        PS.update_tick(t)
    end
    assert(arya.props.hp == "5000" and arya.props.stunned_until == "0",
        "invulnerable Arya must ignore blade_throw damage and stun")

    -- map_quake wave stun blocked while invulnerable
    MapQuake.reset()
    local q_ids = { 5 }
    local is_alive = function(id) return id == 5 end
    local get_xy = function(id) return 5, 0 end
    assert(MapQuake.activate(1, 150, "test") == true)
    for t = 151, 249 do
        CF.update_tick(t)
        MapQuake.update_tick(t, q_ids, is_alive, get_xy)
        assert(arya.props.stunned_until == "0", "map_quake must not stun invulnerable Arya at tick " .. t)
    end
end)

run_test("Arya grief invulnerability protects immediately in same tick under deferred CommandBuffer", function()
    local env = make_server_env(false)
    local CF = env.CharacterFactory
    local CS = env.CombatSystem

    -- Simula escrita diferida em Loci.Commands.set_property
    local queued = {}
    local orig_set = Loci.Commands.set_property
    Loci.Commands.set_property = function(id, k, v)
        table.insert(queued, { id = id, k = k, v = v })
    end
    local function flush_props()
        for _, cmd in ipairs(queued) do
            orig_set(cmd.id, cmd.k, cmd.v)
        end
        queued = {}
    end

    local mage = env.spawn_entity(1, "mage", "1", 0, 0)
    local ally = env.spawn_entity(2, "default", "2", 3, 0)
    local arya = env.spawn_entity(3, "arya", "2", 5, 0)
    flush_props()
    ally.props.hp = "100"
    mage.props.mana = "500"
    CF.update_tick(100)

    -- No mesmo tick, ally morre (1 hit letal) e em seguida frost_nova tenta atingir Arya
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 200, CS.DamageType.TRUE, false)
        assert(r.lethal == true)
        assert(CF.execute_skill(1, "frost_nova", 1, 0) == true)
    end)
    flush_props()

    assert(arya.props.invulnerable_until == "190", "Arya must enter 90-tick invulnerability")
    assert(arya.props.hp == "5000", "Arya must take 0 damage from same-tick frost_nova after ally death")
    assert(arya.props.stunned_until == "0", "Arya must not be stunned in same tick after ally death")
    Loci.Commands.set_property = orig_set
end)

run_test("fury_reward miss consumes fury, 2nd ally death refreshes grief/fury, create_character clears, speed stacks", function()
    local env = make_server_env(true)
    local CF = env.CharacterFactory
    local CS = env.CombatSystem
    local p1 = env.join_player(1, 0, 0)
    local ally1 = env.join_player(2, -50, 0)
    local ally2 = env.join_player(3, -60, 0)
    local enemy = env.join_player(4, 150, 0)
    ally1.props.team = 1 -- tipo misto numerico vs string "1"
    ally2.props.team = "1"
    p1.props.team = "1"
    enemy.props.team = "2"
    env.step_ticks(1, 50)

    -- 1. 1a baixa aliada (team numerico 1 == "1"): ativa luto (50+90=140) e Furia (50+90+240=380)
    ally1.props.hp = "0"
    CF.on_entity_die(2)
    assert(p1.props.paralyzed_until == "140" and p1.props.invulnerable_until == "140",
        "mixed numeric/string team ally death must trigger Arya grief")
    assert(p1.props.fury_active == "true" and p1.props.fury_until == "380")

    -- 2. 2a baixa aliada no tick 100 reinicia luto e estende Furia (100+90=190, 100+330=430)
    env.step_ticks(51, 100)
    ally2.props.hp = "0"
    CF.on_entity_die(3)
    assert(p1.props.paralyzed_until == "190" and p1.props.invulnerable_until == "190",
        "2nd ally death must refresh grief duration")
    assert(p1.props.fury_until == "430", "2nd ally death must extend fury_until")

    -- 3. Apos luto (tick 200), speed_boost_mult (1.3x) empilha com FURY_SPEED_MULT (1.2x) sem sobrescrever
    env.step_ticks(101, 200)
    p1.props.speed_boost_until = "250"
    p1.props.speed_boost_mult = "1.3"
    assert(on_move_intent(1, 1, 0) == true)
    assert_near(p1.vx, 2.2 * 1.3 * 1.2, 1e-4, "fury speed buff must stack multiplicatively with speed_boost_mult")
    assert(p1.props.speed_boost_mult == "1.3", "fury must not overwrite speed_boost_mult")

    -- 4. Errar fury_reward (0 inimigos no alcance) consome Furia imediatamente
    with_fixed_random(0.99, function()
        assert(CF.execute_skill(1, "fury_reward", -1, 0) == true)
    end)
    assert(p1.props.fury_active == "false" and p1.props.fury_until == "0",
        "missing fury_reward must immediately consume fury_active and fury_until")

    -- 5. Troca de personagem (create_character) limpa fury_active, fury_until e invulnerable_until
    CS.set_fury_state(1, true, 999, 200)
    CS.set_invulnerable(1, 999, 200)
    CF.create_character(1, "warrior")
    assert(p1.props.fury_active == "false" and p1.props.fury_until == "0" and p1.props.invulnerable_until == "0",
        "create_character must clear fury_active, fury_until, and invulnerable_until")
end)

run_test("ProjectileSystem AoE and on_collision ignore teamless entities, teamless projectiles, and projectiles, while normalizing mixed teams", function()
    local env = make_server_env(false)
    local PS = env.ProjectileSystem
    local CF = env.CharacterFactory
    local CS = env.CombatSystem

    local caster1 = env.spawn_entity(1, "mage", "1", 0, 0)
    local caster2 = env.spawn_entity(2, "mage", "2", 100, 0)
    local ally_num = env.spawn_entity(3, "default", 1, 20, 0)     -- numérico 1 == "1"
    local enemy_num = env.spawn_entity(4, "default", 2, 22, 0)    -- numérico 2 ~= "1"
    local teamless = env.spawn_entity(5, "default", "1", 21, 0)
    teamless.props.team = nil
    local other_proj = env.spawn_entity(6, "default", "2", 21, 0)
    other_proj.entity_type = "Projectile"
    other_proj.props.entity_type = "projectile"

    CF.update_tick(50)

    -- 1. Projétil do Time "1" com AoE: atinge enemy_num (2), poupa ally_num (1), teamless (nil) e other_proj
    local proj1_id = PS.spawn({
        caster_id = 1,
        skill_id = "test_aoe_t1",
        x = 20, y = 0, dir_x = 1, dir_y = 0,
        speed = 4, range = 30, radius = 1.5, aoe_radius = 10,
        damage = 500, damage_type = CS.DamageType.MAGICAL,
        stun_duration_ticks = 20,
        team = "1",
        detonate_on_max_range = true,
    })
    assert(proj1_id ~= nil)
    -- on_collision contra teamless não deve detonar nem causar dano
    PS.on_collision(proj1_id, 5)
    assert(tonumber(teamless.props.hp) == 5000, "teamless entity must not be hit by team 1 projectile")
    assert(teamless.props.stunned_until == "0")
    -- on_collision contra enemy_num (2) detona o AoE em (22, 0)
    with_fixed_random(0.99, function()
        PS.on_collision(proj1_id, 4)
    end)
    assert(tonumber(enemy_num.props.hp) < 5000, "enemy team 2 must take AoE damage from team 1 projectile")
    assert(tonumber(ally_num.props.hp) == 5000, "numeric team 1 ally must be spared by string team '1' projectile")
    assert(tonumber(teamless.props.hp) == 5000, "teamless entity must be spared by team 1 AoE (no '2' fallback)")
    assert(teamless.props.stunned_until == "0", "teamless entity must not be stunned by team 1 AoE")
    assert(tonumber(other_proj.props.hp) == 5000, "other projectile in AoE must be spared")

    -- 2. Projétil do Time "2" com AoE: também poupa teamless
    local proj2_id = PS.spawn({
        caster_id = 2,
        skill_id = "test_aoe_t2",
        x = 21, y = 0, dir_x = -1, dir_y = 0,
        speed = 4, range = 30, radius = 1.5, aoe_radius = 10,
        damage = 500, damage_type = CS.DamageType.MAGICAL,
        team = "2",
    })
    with_fixed_random(0.99, function()
        PS.on_collision(proj2_id, 3) -- acerta ally_num (team 1)
    end)
    assert(tonumber(ally_num.props.hp) < 5000, "team 1 must take AoE damage from team 2 projectile")
    assert(tonumber(teamless.props.hp) == 5000, "teamless entity must also be spared by team 2 AoE")

    -- 3. Projétil com proj.team == nil (caster sem time) não atinge ninguém
    caster1.props.team = nil
    local proj_nil_id = PS.spawn({
        caster_id = 1,
        skill_id = "test_aoe_nil",
        x = 21, y = 0, dir_x = 1, dir_y = 0,
        speed = 4, range = 30, radius = 1.5, aoe_radius = 10,
        damage = 500, damage_type = CS.DamageType.TRUE,
    })
    local proj_nil = PS.get_projectile(proj_nil_id)
    assert(proj_nil and proj_nil.team == nil, "spawn without team must keep proj.team == nil")
    local enemy_hp_before = tonumber(enemy_num.props.hp)
    PS.on_collision(proj_nil_id, 4)
    assert(tonumber(enemy_num.props.hp) == enemy_hp_before, "teamless projectile must not damage targets")
end)

run_test("ZoneSystem filters projectiles and teamless entities across enemies, allies, and all zones", function()
    local env = make_server_env(false)
    local ZS = require("systems.zone_system")
    local CF = env.CharacterFactory

    env.spawn_entity(1, "default", "1", 0, 0)
    local ally_num = env.spawn_entity(2, "default", 1, 2, 0)     -- numérico 1
    local enemy_num = env.spawn_entity(3, "default", 2, 3, 0)    -- numérico 2
    local teamless = env.spawn_entity(4, "default", "1", 4, 0)
    teamless.props.team = nil
    local proj_ent = env.spawn_entity(5, "default", "2", 5, 0)
    proj_ent.entity_type = "Projectile"
    proj_ent.props.entity_type = "projectile"

    CF.update_tick(0)

    local enemy_hits, ally_hits, all_hits = nil, nil, nil
    ZS.spawn_zone({
        x = 0, y = 0, radius = 20, team = "1", affects = "enemies",
        duration_ticks = 30, tick_interval = 10,
        on_tick = function(_, ids) enemy_hits = ids end,
    })
    ZS.spawn_zone({
        x = 0, y = 0, radius = 20, team = "1", affects = "allies",
        duration_ticks = 30, tick_interval = 10,
        on_tick = function(_, ids) ally_hits = ids end,
    })
    ZS.spawn_zone({
        x = 0, y = 0, radius = 20, team = "1", affects = "all",
        duration_ticks = 30, tick_interval = 10,
        on_tick = function(_, ids) all_hits = ids end,
    })

    ZS.update_tick(10)

    local function to_set(list)
        local s = {}
        for _, id in ipairs(list or {}) do s[id] = true end
        return s
    end

    local e_set = to_set(enemy_hits)
    assert(e_set[3] == true, "enemies zone must include enemy entity 3")
    assert(not e_set[1] and not e_set[2], "enemies zone must exclude allies (string and numeric)")
    assert(not e_set[4], "enemies zone must exclude teamless entity 4")
    assert(not e_set[5], "enemies zone must exclude projectile entity 5")

    local a_set = to_set(ally_hits)
    assert(a_set[1] == true and a_set[2] == true, "allies zone must include string and numeric team 1 allies")
    assert(not a_set[3], "allies zone must exclude enemy 3")
    assert(not a_set[4], "allies zone must exclude teamless entity 4")
    assert(not a_set[5], "allies zone must exclude projectile entity 5")

    local all_set = to_set(all_hits)
    assert(all_set[1] and all_set[2] and all_set[3] and all_set[4], "all zone must include living non-projectiles")
    assert(not all_set[5], "all zone must exclude projectile entity 5")
end)

run_test("stunned_until zeroes residual walk velocity and clears player_intents in on_tick while preserving active dash", function()
    local env = make_server_env(true)
    local p1 = env.join_player(1, 0, 0)
    env.step_ticks(1, 10)

    assert(on_move_intent(1, 1, 0) == true)
    assert(p1.vx > 0, "player should start walking before stun")

    -- Aplica stunned_until sem enviar novo on_move_intent: on_tick deve zerar vx/vy e descartar intenção
    p1.props.stunned_until = "20"
    on_tick(11)
    assert(p1.vx == 0 and p1.vy == 0, "stunned_until must zero residual walk velocity in on_tick")

    -- Após expirar o stun sem novo input, não deve voltar a andar com intenção antiga
    env.step_ticks(12, 22)
    assert(p1.vx == 0 and p1.vy == 0, "stale player_intents must remain cleared after stun expires")

    -- Durante dash/puxão ativo (ex.: gravity_surge), velocidade é preservada enquanto dashing_until > current_tick
    p1.props.stunned_until = "40"
    p1.props.dashing_until = "30"
    p1.vx = 3.0
    p1.vy = 0.0
    on_tick(25)
    assert(p1.vx == 3.0 and p1.vy == 0.0, "active dash/pull must be preserved during stunned_until")

    -- Ao terminar o dash enquanto ainda stunned, velocidade deve ser zerada
    on_tick(30)
    assert(p1.vx == 0 and p1.vy == 0, "velocity must be zeroed once dash ends while still stunned")
end)

run_test("dead player corpse becomes non-solid and cannot be pushed into wall or abyss by living players", function()
    local env = make_server_env(true, true)
    local CF = env.CharacterFactory
    local RS = env.RespawnSystem
    local map = require("core.arena_map")

    local p1 = env.join_player(1, 28.0, 0.0) -- arya, Time 1 (junto à borda em x >= 30)
    local p2 = env.join_player(2, 16.0, 0.0) -- arya, Time 2
    assert(p1.is_sensor == false and p1.collision_mask == 15, "joined player must start solid with default_mask")
    assert(p2.is_sensor == false and p2.collision_mask == 15)

    -- Muro/abismo a partir de x >= 30
    map.cell_at = function(cx)
        return (cx + map.MIN_X) >= 30 and map.SOLID or map.FREE
    end

    env.step_ticks(1, 5)

    -- Abate p1 em x = 28.0 (próximo ao abismo em x >= 30)
    p1.props.hp = "0"
    RS.mark_dead(1)
    assert(p1.is_sensor == true and p1.collision_mask == 0, "dead corpse must disable physical collision")
    local dead_x, dead_y = p1.x, p1.y

    -- p2 caminha diretamente sobre o cadáver de p1
    assert(on_move_intent(2, 1, 0) == true)
    env.step_ticks(6, 12)
    assert_near(p1.x, dead_x, 1e-6, "walking living player must not push dead corpse X")
    assert_near(p1.y, dead_y, 1e-6, "walking living player must not push dead corpse Y")
    assert(p1.x < 30.0, "dead corpse must remain inside walkable area")

    -- p2 encerra um whirlwind_dash em cima da posição do cadáver
    p2.x, p2.y = 20.0, 0.0
    p2.props.mana = "100"
    assert(CF.execute_skill(2, "whirlwind_dash", 1, 0) == true)
    env.step_ticks(13, 22)
    assert_near(p1.x, dead_x, 1e-6, "dash ending on dead corpse must not push corpse X")
    assert_near(p1.y, dead_y, 1e-6, "dash ending on dead corpse must not push corpse Y")
    assert(p1.x < 30.0, "dead corpse must still remain inside walkable area")

    -- Após 300 ticks, p1 revive e volta a ter colisão sólida normal
    env.step_ticks(23, 306)
    assert(RS.is_dead(1) == false, "player 1 should have revived")
    assert(p1.is_sensor == false and p1.collision_mask == 15, "revived player must restore solid collision")
end)

print(string.format("\n>>> Phase 3: All %d Skills & Combat Flow tests passed! <<<", passed))
