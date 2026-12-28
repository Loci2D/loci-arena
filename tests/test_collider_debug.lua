-- Unit tests for client/src/collider_debug.lua (overlay de diagnóstico F7)

package.path = "./client/src/?.lua;./client/?.lua;./?.lua;" .. package.path

local function assert_near(actual, expected, eps, msg)
    eps = eps or 1e-4
    if math.abs((actual or 0) - expected) > eps then
        error(string.format("%s: expected %.6f, got %.6f (eps=%.6f)", msg or "assert_near", expected, actual or 0, eps), 2)
    end
end

local passed = 0
local function run_test(name, fn)
    fn()
    passed = passed + 1
    print("  [PASS] " .. name)
end

print("=== ColliderDebug Unit Tests ===")

local ColliderDebug = require("collider_debug")

run_test("snapshot_pos lê server_x/server_y e variações de nome de campo", function()
    -- SDK atual: server_x/server_y como campos crus da entidade
    local ent = { x = 10, y = 20, server_x = 10.5, server_y = 20.5 }
    local sx, sy = ColliderDebug.snapshot_pos(ent)
    assert_near(sx, 10.5, 1e-6, "server_x")
    assert_near(sy, 20.5, 1e-6, "server_y")

    -- Variações de nome em outras versões do SDK
    local alt = { snapshot_x = 1, snapshot_y = 2 }
    sx, sy = ColliderDebug.snapshot_pos(alt)
    assert_near(sx, 1, 1e-6, "snapshot_x")
    assert_near(sy, 2, 1e-6, "snapshot_y")

    -- Entidade sem coordenada autoritativa -> nil
    assert(ColliderDebug.snapshot_pos({ x = 5, y = 5 }) == nil, "sem snapshot deve retornar nil")
    assert(ColliderDebug.snapshot_pos(nil) == nil, "entidade nula")
end)

run_test("snapshot_pos aceita propriedades via ent:get e ent.properties", function()
    local ent = {
        get = function(_, key) return ({ server_x = 7, server_y = 8 })[key] end,
    }
    local sx, sy = ColliderDebug.snapshot_pos(ent)
    assert_near(sx, 7, 1e-6, "get server_x")
    assert_near(sy, 8, 1e-6, "get server_y")

    local prop_ent = { properties = { authoritative_x = 3, authoritative_y = 4 } }
    sx, sy = ColliderDebug.snapshot_pos(prop_ent)
    assert_near(sx, 3, 1e-6, "properties authoritative_x")
    assert_near(sy, 4, 1e-6, "properties authoritative_y")
end)

run_test("obstacle_tag prefere blueprint e cai para id/collision_type", function()
    assert(ColliderDebug.obstacle_tag({ blueprint = "crate_03", shape = "aabb" }) == "crate_03")
    assert(ColliderDebug.obstacle_tag({ name = "map_solid_07" }) == "map_solid_07")
    assert(ColliderDebug.obstacle_tag({ id = 42 }) == "42")
    assert(ColliderDebug.obstacle_tag({ collision_type = "solid" }) == "solid")
    assert(ColliderDebug.obstacle_tag(nil) == "?")
end)

run_test("projectile_radius só retorna raio positivo e nil quando indisponível", function()
    assert(ColliderDebug.projectile_radius({ radius = 1.5 }) == 1.5)
    assert(ColliderDebug.projectile_radius({ hitbox_radius = 0.75 }) == 0.75)
    assert(ColliderDebug.projectile_radius({ properties = { projectile_radius = 2.0 } }) == 2.0)
    -- Protocolo atual não expõe raio para entidades dinâmicas -> nil
    assert(ColliderDebug.projectile_radius({ x = 1, y = 2 }) == nil)
    -- Raio zero/negativo não é um raio físico válido
    assert(ColliderDebug.projectile_radius({ radius = 0 }) == nil)
    assert(ColliderDebug.projectile_radius({ radius = -1 }) == nil)
    assert(ColliderDebug.projectile_radius(nil) == nil)
end)

run_test("constantes de colisão espelham o servidor (2.0u colisor, 6.5u bloqueio)", function()
    assert_near(ColliderDebug.PLAYER_RADIUS, 2.0, 1e-9, "PLAYER_RADIUS")
    assert_near(ColliderDebug.BODYBLOCK_DIST, 6.5, 1e-9, "BODYBLOCK_DIST")
end)

print(string.format("\n%d/%d tests passed", passed, passed))
