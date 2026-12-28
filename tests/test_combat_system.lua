-- Unit tests for CombatSystem (Phase 1 of Issue #59)
-- Covers mitigation, damage types (physical/magical/true), crits, fragility,
-- shield absorption/expiration, lethal damage, KDA updates, and death hooks.

package.path = "./server/scripts/default_arena/?.lua;./?.lua;" .. package.path
require("tests.lua54_format_guard").install()

local function assert_near(actual, expected, eps, msg)
    eps = eps or 1e-6
    if math.abs((actual or 0) - expected) > eps then
        error(string.format("%s: expected %.6f, got %.6f (eps=%.6f)", msg or "assert_near", expected, actual or 0, eps), 2)
    end
end

local function make_env()
    local props = {}
    local velocities = {}
    local logs = {}

    local function ensure_entity(id)
        if not props[id] then
            props[id] = {}
        end
        return props[id]
    end

    _G.Loci = {
        Log = {
            info = function(msg) table.insert(logs, { level = "info", msg = msg }) end,
            warn = function(msg) table.insert(logs, { level = "warn", msg = msg }) end,
            error = function(msg) table.insert(logs, { level = "error", msg = msg }) end,
        },
        get_entity_property = function(id, key)
            local ent = props[id]
            return ent and ent[key] or nil
        end,
        get_velocity = function(id)
            return velocities[id]
        end,
        Commands = {
            set_property = function(id, key, value)
                ensure_entity(id)[key] = tostring(value)
            end,
            set_velocity = function(id, vec)
                velocities[id] = { x = vec.x, y = vec.y }
            end,
        },
    }

    -- Reset module state between test cases so RespawnSystem / CharacterFactory start clean
    package.loaded["core.combat_system"] = nil
    package.loaded["respawn_system"] = nil
    package.loaded["systems.character_factory"] = nil

    local CombatSystem = require("core.combat_system")
    local RespawnSystem = require("respawn_system")
    local CharacterFactory = require("systems.character_factory")

    return {
        props = props,
        velocities = velocities,
        logs = logs,
        CombatSystem = CombatSystem,
        RespawnSystem = RespawnSystem,
        CharacterFactory = CharacterFactory,
    }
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

local passed = 0
local function run_test(name, fn)
    fn()
    passed = passed + 1
    print("  [PASS] " .. name)
end

print("=== Phase 1: CombatSystem Unit Tests ===")

run_test("Constants and DamageType enum match specification", function()
    local env = make_env()
    local CS = env.CombatSystem
    assert(CS.CONST.DEFENSE_K == 100)
    assert(CS.CONST.CRIT_CHANCE_BASE == 0.0)
    assert(CS.CONST.CRIT_MULTIPLIER == 2.25)
    assert(CS.CONST.FRAGILITY_MULT == 1.30)
    assert(CS.DamageType.PHYSICAL == 1)
    assert(CS.DamageType.MAGICAL == 2)
    assert(CS.DamageType.TRUE == 3)
end)

run_test("init_entity initializes base stats and status flags as strings", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(10, 2500, 120, 80)

    local p = env.props[10]
    assert(p.max_hp == "2500")
    assert(p.hp == "2500")
    assert(p.phys_def == "120")
    assert(p.mag_def == "80")
    assert(p.fragile == "0")
    assert(p.shield == "0")
    assert(p.shield_active == "0")
    assert(p.shield_end_tick == "0")
    assert(p.slowed_until == "0")
    assert(p.slow_multiplier == "1")
end)

run_test("calculate_mitigation handles negative, zero, and diminishing returns values", function()
    local env = make_env()
    local CS = env.CombatSystem

    assert_near(CS.calculate_mitigation(-50), 0.0, 1e-6, "negative defense clamps to 0")
    assert_near(CS.calculate_mitigation(0), 0.0, 1e-6, "zero defense")
    assert_near(CS.calculate_mitigation(100), 0.5, 1e-6, "100 defense -> 50% mitigation")
    assert_near(CS.calculate_mitigation(300), 0.75, 1e-6, "300 defense -> 75% mitigation")
end)

run_test("process_hit rejects missing or already dead targets", function()
    local env = make_env()
    local CS = env.CombatSystem

    -- Entity without hp property
    local res_missing = CS.process_hit(1, 99, 100, CS.DamageType.PHYSICAL)
    assert(res_missing.success == false and res_missing.reason == "target_dead")

    -- Entity with 0 hp
    CS.init_entity(2, 1000, 0, 0)
    env.props[2].hp = "0"
    local res_zero = CS.process_hit(1, 2, 100, CS.DamageType.PHYSICAL)
    assert(res_zero.success == false and res_zero.reason == "target_dead")

    -- Entity with negative hp
    env.props[2].hp = "-15"
    local res_neg = CS.process_hit(1, 2, 100, CS.DamageType.PHYSICAL)
    assert(res_neg.success == false and res_neg.reason == "target_dead")
end)

run_test("process_hit selects correct defense for PHYSICAL, MAGICAL, and TRUE damage", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(1, 5000, 0, 0)
    CS.init_entity(2, 5000, 100, 300) -- phys mitigation = 50%, mag mitigation = 75%

    with_fixed_random(0.99, function()
        -- Physical: 400 * (1 - 0.50) = 200
        local r_phys = CS.process_hit(1, 2, 400, CS.DamageType.PHYSICAL, false)
        assert(r_phys.success == true and r_phys.was_critical == false and r_phys.lethal == false)
        assert_near(r_phys.damage_dealt, 200)
        assert_near(tonumber(env.props[2].hp), 4800)

        -- Magical: 400 * (1 - 0.75) = 100
        local r_mag = CS.process_hit(1, 2, 400, CS.DamageType.MAGICAL, false)
        assert(r_mag.success == true and r_mag.was_critical == false)
        assert_near(r_mag.damage_dealt, 100)
        assert_near(tonumber(env.props[2].hp), 4700)

        -- True damage: ignores phys_def=100 and mag_def=300 -> full 400
        local r_true = CS.process_hit(1, 2, 400, CS.DamageType.TRUE, false)
        assert(r_true.success == true and r_true.was_critical == false)
        assert_near(r_true.damage_dealt, 400)
        assert_near(tonumber(env.props[2].hp), 4300)
    end)
end)

run_test("process_hit applies critical multiplier via force_crit and RNG threshold", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(1, 5000, 0, 0)
    CS.init_entity(2, 5000, 100, 0) -- 50% phys mitigation

    -- force_crit overrides high RNG roll
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 200, CS.DamageType.PHYSICAL, true)
        -- 200 * 0.5 * 2.25 = 225
        assert(r.was_critical == true)
        assert_near(r.damage_dealt, 225)
        assert_near(tonumber(env.props[2].hp), 4775)
    end)

    -- CRIT_CHANCE_BASE == 0.0: RNG never triggers crit on its own
    with_fixed_random(0.0, function()
        local r = CS.process_hit(1, 2, 200, CS.DamageType.PHYSICAL)
        assert(r.was_critical == false)
        assert_near(r.damage_dealt, 100)
    end)

    -- RNG > CRIT_CHANCE_BASE does not crit
    with_fixed_random(0.11, function()
        local r = CS.process_hit(1, 2, 200, CS.DamageType.PHYSICAL)
        assert(r.was_critical == false)
        assert_near(r.damage_dealt, 100)
    end)
end)

run_test("process_hit applies fragility modifier and stacks with critical hit", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(1, 5000, 0, 0)
    CS.init_entity(2, 5000, 0, 0)
    env.props[2].fragile = "1"

    with_fixed_random(0.99, function()
        -- Normal + fragile: 100 * 1.30 = 130
        local r1 = CS.process_hit(1, 2, 100, CS.DamageType.TRUE, false)
        assert_near(r1.damage_dealt, 130)

        -- Crit + fragile: 100 * 2.25 * 1.30 = 292.5
        local r2 = CS.process_hit(1, 2, 100, CS.DamageType.TRUE, true)
        assert(r2.was_critical == true)
        assert_near(r2.damage_dealt, 292.5)
    end)
end)

run_test("apply_shield, partial absorption, full shield break, and clear_shield", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(1, 2000, 0, 0)
    CS.init_entity(2, 2000, 100, 0) -- 50% phys mitigation

    CS.apply_shield(2, 500, 150, 1000)
    assert(env.props[2].shield == "500")
    assert(env.props[2].shield_active == "1")
    assert(env.props[2].shield_end_tick == "1150")

    with_fixed_random(0.99, function()
        -- Partial absorption: 600 phys -> 300 post-mitigation; shield absorbs 300, leaves 200
        local r1 = CS.process_hit(1, 2, 600, CS.DamageType.PHYSICAL, false)
        assert_near(r1.shield_absorbed, 300)
        assert_near(r1.damage_dealt, 0)
        assert(env.props[2].shield == "200")
        assert(env.props[2].shield_active == "1")
        assert(env.props[2].shield_end_tick == "1150")
        assert(env.props[2].hp == "2000")

        -- Overflow break: 500 true damage against 200 shield -> 200 absorbed, 300 HP damage
        local r2 = CS.process_hit(1, 2, 500, CS.DamageType.TRUE, false)
        assert_near(r2.shield_absorbed, 200)
        assert_near(r2.damage_dealt, 300)
        assert(env.props[2].shield == "0")
        assert(env.props[2].shield_active == "0")
        assert(env.props[2].shield_end_tick == "0")
        assert_near(tonumber(env.props[2].hp), 1700)
    end)

    -- clear_shield explicitly clears an active shield
    CS.apply_shield(2, 1000, 90, 2000)
    assert(env.props[2].shield_active == "1")
    CS.clear_shield(2)
    assert(env.props[2].shield == "0")
    assert(env.props[2].shield_active == "0")
    assert(env.props[2].shield_end_tick == "0")
end)

run_test("lethal damage clamps HP to 0, updates KDA, marks dead, and calls on_entity_die", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(1, 1000, 0, 0)
    CS.init_entity(2, 500, 0, 0)
    env.props[1].kills = "2"
    env.props[2].deaths = "1"

    local dead_hook_calls = {}
    local die_hook_calls = {}
    local orig_mark_dead = env.RespawnSystem.mark_dead
    local orig_on_die = env.CharacterFactory.on_entity_die

    env.RespawnSystem.mark_dead = function(id)
        table.insert(dead_hook_calls, id)
        return orig_mark_dead(id)
    end
    env.CharacterFactory.on_entity_die = function(id)
        table.insert(die_hook_calls, id)
        return orig_on_die(id)
    end

    with_fixed_random(0.99, function()
        -- Overkill damage (900 > 500 HP) must clamp HP to 0
        local r = CS.process_hit(1, 2, 900, CS.DamageType.TRUE, false)
        assert(r.success == true)
        assert(r.lethal == true)
        assert_near(r.damage_dealt, 900)
        assert(env.props[2].hp == "0")
        assert(env.props[2].is_dead == "true")
        assert(env.props[2].deaths == "2", "target deaths should increment from 1 to 2")
        assert(env.props[1].kills == "3", "attacker kills should increment from 2 to 3")
        assert(#dead_hook_calls == 1 and dead_hook_calls[1] == 2)
        assert(#die_hook_calls == 1 and die_hook_calls[1] == 2)
        assert(env.RespawnSystem.is_dead(2) == true)
    end)
end)

run_test("lethal self-damage or nil attacker increments deaths without awarding kill", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(5, 100, 0, 0)
    env.props[5].kills = "0"
    env.props[5].deaths = "0"

    with_fixed_random(0.99, function()
        -- Self-kill must not award a kill to attacker == target
        local r_self = CS.process_hit(5, 5, 200, CS.DamageType.TRUE, false)
        assert(r_self.lethal == true)
        assert(env.props[5].deaths == "1")
        assert(env.props[5].kills == "0", "self-kill must not increment own kills")
    end)

    -- Nil attacker (e.g., environmental hazard) with unset deaths starts at 1
    CS.init_entity(6, 100, 0, 0)
    with_fixed_random(0.99, function()
        local r_env = CS.process_hit(nil, 6, 100, CS.DamageType.TRUE, false)
        assert(r_env.lethal == true)
        assert(env.props[6].deaths == "1")
    end)
end)

run_test("apply_slow reduces moving velocity immediately, avoids compounding on refresh, and cancels on death", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(1, 1000, 0, 0)
    env.velocities[1] = { x = 2.0, y = 0.0 }

    -- 50% slow for 60 ticks at tick 10 -> immediately halves velocity on the same tick
    assert(CS.apply_slow(1, 0.5, 60, 10) == true)
    assert(env.props[1].slowed_until == "70")
    assert(env.props[1].slow_multiplier == "0.5")
    assert_near(env.velocities[1].x, 1.0, 1e-6, "immediate 50% velocity reduction")
    assert_near(env.velocities[1].y, 0.0, 1e-6)

    -- Refreshing same 0.5 slow at tick 20 extends duration without compounding velocity to 0.5
    assert(CS.apply_slow(1, 0.5, 60, 20) == true)
    assert(env.props[1].slowed_until == "80")
    assert_near(env.velocities[1].x, 1.0, 1e-6, "refresh must not compound velocity")

    -- Stronger slow (0.25 -> 75% slow) scales velocity from 1.0 to 0.5 (= 2.0 * 0.25)
    assert(CS.apply_slow(1, 0.25, 30, 25) == true)
    assert(env.props[1].slow_multiplier == "0.25")
    assert(env.props[1].slowed_until == "80", "longer existing duration preserved")
    assert_near(env.velocities[1].x, 0.5, 1e-6, "stronger slow scales velocity proportionally")

    -- Lethal hit cancels active slow immediately
    with_fixed_random(0.99, function()
        local r = CS.process_hit(nil, 1, 2000, CS.DamageType.TRUE, false)
        assert(r.lethal == true)
    end)
    assert(env.props[1].slowed_until == "0", "death must reset slowed_until")
    assert(env.props[1].slow_multiplier == "1", "death must reset slow_multiplier")
    assert(CS.apply_slow(1, 0.5, 60, 30) == false, "dead entity cannot be slowed")
end)

run_test("process_hit blocks invulnerable targets entirely and apply_slow rejects them", function()
    local env = make_env()
    local CS = env.CombatSystem
    local CF = env.CharacterFactory

    CS.init_entity(1, 5000, 0, 0)
    CS.init_entity(2, 5000, 0, 0)

    -- Alvo invulnerável até o tick 100: nenhum dano (nem TRUE) e nenhum slow
    env.props[2].invulnerable_until = "100"
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 500, CS.DamageType.TRUE, true)
        assert(r.success == false and r.reason == "invulnerable")
    end)
    assert(env.props[2].hp == "5000", "invulnerable target must not lose hp")
    assert(CS.apply_slow(2, 0.5, 60, 0) == false, "invulnerable target cannot be slowed")
    assert(env.props[2].slowed_until == nil or env.props[2].slowed_until == "0")

    -- No tick 100 a invulnerabilidade expira: dano e slow voltam a funcionar
    CF.update_tick(100)
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 100, CS.DamageType.TRUE, false)
        assert(r.success == true and r.damage_dealt == 100)
    end)
    assert(CS.apply_slow(2, 0.5, 60, 100) == true)
end)

run_test("process_hit applies +20% fury damage buff only inside fury_until window", function()
    local env = make_env()
    local CS = env.CombatSystem
    local CF = env.CharacterFactory

    CS.init_entity(1, 5000, 0, 0)
    CS.init_entity(2, 5000, 0, 0)

    -- Atacante com Fúria ativa e janela válida (fury_until=200, tick atual 0)
    env.props[1].fury_active = "true"
    env.props[1].fury_until = "200"
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 100, CS.DamageType.TRUE, false)
        assert_near(r.damage_dealt, 120, 1e-6, "fury must add +20% damage")
    end)

    -- Fora da janela (tick 200) o buff não se aplica
    CF.update_tick(200)
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 100, CS.DamageType.TRUE, false)
        assert_near(r.damage_dealt, 100, 1e-6, "expired fury must not buff damage")
    end)

    -- Flag sem janela (fury_until=0, ex.: estado inconsistente) também não buffa
    env.props[1].fury_until = "0"
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 100, CS.DamageType.TRUE, false)
        assert_near(r.damage_dealt, 100, 1e-6, "fury without fury_until must not buff")
    end)
end)

run_test("apply_shield handles fractional shield amounts under strict Lua 5.4 %d formatting", function()
    local env = make_env()
    local CS = env.CombatSystem

    CS.init_entity(1, 1000, 0, 0)
    CS.apply_shield(1, 891.55, 120, 50)
    assert(env.props[1].shield == "891.55")
    assert(env.props[1].shield_active == "1")
    assert(env.props[1].shield_end_tick == "170")

    local found = false
    for _, entry in ipairs(env.logs) do
        if entry.msg == "[Combat] Escudo de 891 aplicado a 1 ate tick 170" then
            found = true
            break
        end
    end
    assert(found, "expected formatted shield log without Lua 5.4 %d error")
end)

local function make_deferred_env()
    local props = {}
    local velocities = {}
    local logs = {}
    local queue = {}

    local function ensure_entity(id)
        if not props[id] then
            props[id] = {}
        end
        return props[id]
    end

    _G.Loci = {
        Log = {
            info = function(msg) table.insert(logs, { level = "info", msg = msg }) end,
            warn = function(msg) table.insert(logs, { level = "warn", msg = msg }) end,
            error = function(msg) table.insert(logs, { level = "error", msg = msg }) end,
        },
        get_entity_property = function(id, key)
            local ent = props[id]
            return ent and ent[key] or nil
        end,
        get_velocity = function(id)
            return velocities[id]
        end,
        Commands = {
            set_property = function(id, key, value)
                table.insert(queue, { id = id, key = key, value = tostring(value) })
            end,
            set_velocity = function(id, vec)
                velocities[id] = { x = vec.x, y = vec.y }
            end,
        },
    }

    package.loaded["core.combat_system"] = nil
    package.loaded["respawn_system"] = nil
    package.loaded["systems.character_factory"] = nil
    package.loaded["core.team_utils"] = nil

    local CombatSystem = require("core.combat_system")
    local RespawnSystem = require("respawn_system")
    local CharacterFactory = require("systems.character_factory")
    local TeamUtils = require("core.team_utils")

    local function flush()
        for _, cmd in ipairs(queue) do
            ensure_entity(cmd.id)[cmd.key] = cmd.value
        end
        queue = {}
    end

    return {
        props = props,
        velocities = velocities,
        logs = logs,
        flush = flush,
        CombatSystem = CombatSystem,
        RespawnSystem = RespawnSystem,
        CharacterFactory = CharacterFactory,
        TeamUtils = TeamUtils,
    }
end

run_test("Deferred CommandBuffer: lethal hit + heal in same tick keeps HP=0 and is_dead=true", function()
    local env = make_deferred_env()
    local CS, TU, CF = env.CombatSystem, env.TeamUtils, env.CharacterFactory

    CF.update_tick(100)
    CS.init_entity(1, 1000, 0, 0)
    CS.init_entity(2, 500, 0, 0)
    env.flush()

    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 600, CS.DamageType.TRUE, false)
        assert(r.success == true and r.lethal == true)
    end)
    assert(env.props[2].hp == "500", "raw HP not flushed yet")
    assert(TU.heal(2, 300) == 0, "heal must reject target killed earlier in same tick")
    env.flush()

    assert(env.props[2].hp == "0", "HP must remain 0 after flush, got " .. tostring(env.props[2].hp))
    assert(env.props[2].is_dead == "true", "is_dead must be true after flush")
end)

run_test("Deferred CommandBuffer: lethal hit + second hit in same tick (CPU repro) keeps HP=0 and single KDA", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(881)
    CS.init_entity(1, 1000, 0, 0)
    CS.init_entity(5, 400, 0, 0)
    env.flush()
    env.props[1].kills = "0"
    env.props[5].deaths = "0"

    with_fixed_random(0.99, function()
        local r1 = CS.process_hit(1, 5, 451, CS.DamageType.TRUE, false)
        assert(r1.success == true and r1.lethal == true)
        local r2 = CS.process_hit(1, 5, 193, CS.DamageType.TRUE, false)
        assert(r2.success == false and r2.reason == "target_dead")
    end)
    env.flush()

    assert(env.props[5].hp == "0", "second hit must not overwrite 0 with positive HP")
    assert(env.props[5].is_dead == "true")
    assert(env.props[5].deaths == "1", "deaths must increment only once")
    assert(env.props[1].kills == "1", "kills must increment only once")
end)

run_test("Deferred CommandBuffer: two non-lethal hits whose sum is lethal kill target cleanly", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(200)
    CS.init_entity(1, 1000, 0, 0)
    CS.init_entity(2, 500, 0, 0)
    env.flush()

    with_fixed_random(0.99, function()
        local r1 = CS.process_hit(1, 2, 300, CS.DamageType.TRUE, false)
        assert(r1.success == true and r1.lethal == false)
        local r2 = CS.process_hit(1, 2, 300, CS.DamageType.TRUE, false)
        assert(r2.success == true and r2.lethal == true)
    end)
    env.flush()

    assert(env.props[2].hp == "0")
    assert(env.props[2].is_dead == "true")
end)

run_test("Deferred CommandBuffer: non-lethal hit + heal compose on effective HP", function()
    local env = make_deferred_env()
    local CS, TU, CF = env.CombatSystem, env.TeamUtils, env.CharacterFactory

    CF.update_tick(250)
    CS.init_entity(1, 1000, 0, 0)
    CS.init_entity(2, 500, 0, 0)
    env.flush()

    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 200, CS.DamageType.TRUE, false)
        assert(r.success == true and r.lethal == false)
    end)
    local healed = TU.heal(2, 150)
    assert_near(healed, 150)
    env.flush()

    assert(env.props[2].hp == "450", "500 - 200 + 150 = 450, got " .. tostring(env.props[2].hp))
end)

run_test("Deferred CommandBuffer: lethal hit blocks apply_shield, apply_slow, and tick regen in same tick", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.create_character(1, "arya")
    CF.create_character(2, "default")
    env.flush()
    env.props[2].hp = "100"

    -- Simula morte na primeira fase do tick 300 e regen no mesmo tick
    CF.update_tick(299)
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 200, CS.DamageType.TRUE, false)
        assert(r.success == true and r.lethal == true)
    end)
    assert(CS.apply_shield(2, 500, 60, 299) == false, "apply_shield must reject corpse in same tick")
    assert(CS.apply_slow(2, 0.5, 60, 299) == false, "apply_slow must reject corpse in same tick")
    -- Ainda antes do flush: regen no tick 300 nao pode ressuscitar HP
    CF.update_tick(300)
    env.flush()

    assert(env.props[2].hp == "0", "regen/shield/slow must not restore HP > 0")
    assert(env.props[2].is_dead == "true")
    assert(env.props[2].shield == "0")
    assert(env.props[2].slowed_until == "0")
end)

run_test("Deferred CommandBuffer: shield break + second hit same tick does not absorb phantom shield", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(500)
    CS.init_entity(1, 10000, 0, 0)
    CS.init_entity(2, 5000, 0, 0)
    env.flush()

    -- Escudo de 400 aplicado e descarregado antes do tick de teste
    assert(CS.apply_shield(2, 400, 300, 499) == true)
    env.flush()
    assert(env.props[2].shield == "400")

    with_fixed_random(0.99, function()
        -- Hit 1 de 500 (true): quebra o escudo (400 absorvidos, 100 no HP)
        local r1 = CS.process_hit(1, 2, 500, CS.DamageType.TRUE, false)
        assert(r1.success == true and r1.lethal == false)
        assert_near(r1.shield_absorbed, 400)
        assert_near(r1.damage_dealt, 100)
        -- Hit 2 de 300 no MESMO tick: nao pode absorver os 400 antigos;
        -- deve ir integralmente para o HP (400 efetivos restantes -> 100)
        local r2 = CS.process_hit(1, 2, 300, CS.DamageType.TRUE, false)
        assert(r2.success == true and r2.lethal == false)
        assert_near(r2.shield_absorbed, 0)
        assert_near(r2.damage_dealt, 300)
    end)
    env.flush()

    assert(env.props[2].shield == "0", "shield must stay 0 after break, got " .. tostring(env.props[2].shield))
    assert(env.props[2].shield_active == "0")
    assert(env.props[2].shield_end_tick == "0")
    assert_near(tonumber(env.props[2].hp), 4600, 1e-6, "HP must be 5000 - 100 - 300")
end)

run_test("Deferred CommandBuffer: multiple partial absorptions compose on effective shield", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(600)
    CS.init_entity(1, 10000, 0, 0)
    CS.init_entity(2, 5000, 0, 0)
    env.flush()

    assert(CS.apply_shield(2, 400, 300, 599) == true)
    env.flush()

    with_fixed_random(0.99, function()
        -- 300 absorvidos -> escudo efetivo 100
        local r1 = CS.process_hit(1, 2, 300, CS.DamageType.TRUE, false)
        assert_near(r1.shield_absorbed, 300)
        assert_near(r1.damage_dealt, 0)
        -- +50 absorvidos -> escudo efetivo 50
        local r2 = CS.process_hit(1, 2, 50, CS.DamageType.TRUE, false)
        assert_near(r2.shield_absorbed, 50)
        assert_near(r2.damage_dealt, 0)
        -- +200: absorve os 50 restantes, 150 vão para o HP
        local r3 = CS.process_hit(1, 2, 200, CS.DamageType.TRUE, false)
        assert_near(r3.shield_absorbed, 50)
        assert_near(r3.damage_dealt, 150)
    end)
    env.flush()

    assert(env.props[2].shield == "0")
    assert(env.props[2].shield_active == "0")
    assert_near(tonumber(env.props[2].hp), 4850, 1e-6)
end)

run_test("Deferred CommandBuffer: apply_shield + hit same tick composes (no stale shield)", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(700)
    CS.init_entity(1, 10000, 0, 0)
    CS.init_entity(2, 5000, 0, 0)
    env.flush()

    with_fixed_random(0.99, function()
        assert(CS.apply_shield(2, 400, 90, 700) == true)
        -- get_effective_shield deve ver o escudo pendente antes do flush
        assert_near(CS.get_effective_shield(2, 700), 400)
        local r = CS.process_hit(1, 2, 500, CS.DamageType.TRUE, false)
        assert_near(r.shield_absorbed, 400)
        assert_near(r.damage_dealt, 100)
        -- Reaplicar escudo no mesmo tick usa o valor efetivo (0), nao o antigo
        assert(CS.apply_shield(2, 250, 90, 700) == true)
        assert_near(CS.get_effective_shield(2, 700), 250)
    end)
    env.flush()

    assert(env.props[2].shield == "250")
    assert(env.props[2].shield_active == "1")
    assert_near(tonumber(env.props[2].hp), 4900, 1e-6)
end)

run_test("Deferred CommandBuffer: shield expiry + hit same tick does not absorb stale shield", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(800)
    -- create_character registra a entidade em active_entities (necessario para a expiracao)
    CF.create_character(1, "default")
    CF.create_character(2, "default")
    env.flush()
    -- Neutraliza regen para o assert de HP ser deterministico
    env.props[1].hp_regen = "0"
    env.props[2].hp_regen = "0"
    env.props[1].mana_regen = "0"
    env.props[2].mana_regen = "0"
    local hp_before = tonumber(env.props[2].hp)

    -- Escudo que expira no tick 810
    assert(CS.apply_shield(2, 400, 10, 800) == true)
    env.flush()
    assert(env.props[2].shield == "400")
    assert(env.props[2].shield_end_tick == "810")

    CF.update_tick(810) -- expiracao no inicio do tick
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 300, CS.DamageType.TRUE, false)
        assert_near(r.shield_absorbed, 0, 1e-6, "expired shield must not absorb same-tick damage")
        assert_near(r.damage_dealt, 300)
    end)
    env.flush()

    assert(env.props[2].shield == "0")
    assert(env.props[2].shield_active == "0")
    assert(env.props[2].shield_end_tick == "0")
    assert_near(tonumber(env.props[2].hp), hp_before - 300, 1e-6)
end)

run_test("Deferred CommandBuffer: clear_shield + hit same tick sees zero effective shield", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(900)
    CS.init_entity(1, 10000, 0, 0)
    CS.init_entity(2, 5000, 0, 0)
    env.flush()

    assert(CS.apply_shield(2, 400, 300, 899) == true)
    env.flush()

    with_fixed_random(0.99, function()
        CS.clear_shield(2, 900)
        assert_near(CS.get_effective_shield(2, 900), 0)
        local r = CS.process_hit(1, 2, 300, CS.DamageType.TRUE, false)
        assert_near(r.shield_absorbed, 0)
        assert_near(r.damage_dealt, 300)
    end)
    env.flush()

    assert(env.props[2].shield == "0")
    assert_near(tonumber(env.props[2].hp), 4700, 1e-6)
end)

run_test("Deferred CommandBuffer: init_entity (character swap) updates effective HP for same-tick hits", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(400)
    CS.init_entity(1, 1000, 0, 0)
    CS.init_entity(2, 100, 0, 0)
    env.flush()

    -- Troca para personagem com 5000 HP e toma hit de 200 antes do flush
    CS.init_entity(2, 5000, 0, 0)
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 200, CS.DamageType.TRUE, false)
        assert(r.success == true and r.lethal == false)
    end)
    env.flush()

    assert(env.props[2].hp == "4800", "hit after init_entity must apply on new 5000 HP, got " .. tostring(env.props[2].hp))
end)

run_test("Deferred CommandBuffer: set_invulnerable and set_fury_state take effect immediately in same tick", function()
    local env = make_deferred_env()
    local CS, CF = env.CombatSystem, env.CharacterFactory

    CF.update_tick(500)
    CS.init_entity(1, 5000, 0, 0)
    CS.init_entity(2, 5000, 0, 0)
    env.flush()

    -- Ativa invulnerabilidade no tick 500 antes do flush -> process_hit e apply_slow ja devem bloquear
    CS.set_invulnerable(2, 590, 500)
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 2, 300, CS.DamageType.TRUE, false)
        assert(r.success == false and r.reason == "invulnerable", "same-tick set_invulnerable must block process_hit before flush")
    end)
    assert(CS.apply_slow(2, 0.5, 60, 500) == false, "same-tick set_invulnerable must block apply_slow before flush")

    -- Ativa Furia e depois consome no mesmo tick antes do flush
    CS.set_fury_state(1, true, 800, 500)
    assert(CS.is_fury_active(1, 500) == true, "same-tick set_fury_state(true) must be visible before flush")
    env.flush()

    CS.init_entity(3, 5000, 0, 0)
    env.flush()
    CS.set_fury_state(1, false, 0, 500)
    assert(CS.is_fury_active(1, 500) == false, "same-tick set_fury_state(false) must clear fury before flush")
    with_fixed_random(0.99, function()
        local r = CS.process_hit(1, 3, 100, CS.DamageType.TRUE, false)
        assert_near(r.damage_dealt, 100, 1e-6, "consumed fury in same tick must not grant +20% damage")
    end)
end)

print(string.format("\n>>> Phase 1: All %d CombatSystem unit tests passed! <<<", passed))
