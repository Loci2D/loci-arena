-- Testes do terremoto do botão central (systems/map_quake.lua) com um Loci falso.
package.path = "server/scripts/default_arena/?.lua;" .. package.path

local function check(cond, msg)
    if not cond then error(msg, 2) end
    print("  [PASS] " .. msg)
end

print("=== Terremoto do botão central ===")

local props, pos, vel, next_id = {}, {}, {}, 100
_G.Loci = {
    get_entity_property = function(id, k) return props[id] and props[id][k] end,
    get_entity_position = function(id) return pos[id] end,
    Commands = {
        set_property = function(id, k, v) props[id] = props[id] or {}; props[id][k] = v end,
        set_velocity = function(id, v) vel[id] = v end,
        spawn_static_obstacle = function() next_id = next_id + 1; return next_id end,
        destroy_static_obstacle = function() end,
    },
    Log = { info = function() end },
}
math.randomseed(7)

local ArenaObstacles = require("data.arena_obstacles")
ArenaObstacles.initialize()
local Crates = require("systems.crates")
Crates.reset()
local Q = require("systems.map_quake")
Q.reset()

-- dois jogadores de times diferentes
local A, B = "a1", "b2"
props[A] = { team = "1", hp = "5000", max_hp = "5000", shield = "0" }
props[B] = { team = "2", hp = "5000", max_hp = "5000", shield = "0" }
pos[A] = { x = -6, y = 0 }
pos[B] = { x = 30, y = 10 }
local ids = { A, B }
local alive = function(id) return tonumber(props[id].hp) > 0 end
local get_xy = function(id) local p = pos[id]; if p then return p.x, p.y end end
local projs = {}
local each_proj = function(fn) for id, p in next, projs do fn(id, p) end end
local tick = 1000
local function run(n)
    for _ = 1, n do
        tick = tick + 1
        Q.update_tick(tick, ids, alive, get_xy, each_proj)
    end
end

local slash = { damage = 100, range = 6, aoe_radius = 3 }
local heal = { damage = 0, range = 0, aoe_radius = 10 }

run(1)
check(props[A].map_quake == "r:0:0:0:0", "botão começa pronto e todos recebem o estado")

-- golpe longe do botão não ativa; cura em cima não ativa
check(Q.on_skill_cast(B, "slash", slash, 30, 10, 1, 0, tick) == false, "golpe longe do botão não ativa")
check(Q.on_skill_cast(A, "healing_light", heal, 0, 0, 0, 0, tick) == false, "cura em cima do botão não ativa")

local fury = require("data.skills.fury_reward")
check(not Q.on_skill_cast(A, "fury_reward", fury, -60, 0, 1, 0, tick), "Fúria a 60u do botão não ativa")
check(not Q.on_skill_cast(A, "fury_reward", fury, -8, 0, -1, 0, tick), "botão atrás do cone fica pronto")
check(Q.on_skill_cast(A, "fury_reward", fury, -27, 0, 1, 0, tick), "botão tangente ao arco ativa")
Q.reset()

-- golpe na direção do botão ativa
check(Q.on_skill_cast(A, "slash", slash, -6, 0, 1, 0, tick) == true, "golpe de espada no botão ativa")
local t0 = tick
run(1)
check(props[B].map_quake:sub(1, 4) == "w:1:", "fase de aviso enviada a todos")
check(Q.on_skill_cast(B, "slash", slash, -6, 0, 1, 0, tick) == false, "segundo golpe não reativa")

run(t0 + 60 - tick)
check(Q.get_state().phase == "q", "tremor começa 2 s depois")
local qs = Q.get_state().quake_start
check(props[A].map_fissures and props[A].map_fissures:match("^f1:30:4%.5:"), "primeiras fendas enviadas com aviso e raio")
local n_f = #Q.get_state().pending
check(n_f >= 2, "fendas perto dos jogadores e aleatórias (" .. n_f .. ")")

-- A fica parado em cima de uma fenda; B sai de perto da sua
local nearA = false
for _, f in ipairs(Q.get_state().pending) do
    if (f.x - pos[A].x) ^ 2 + (f.y - pos[A].y) ^ 2 <= Q.FISSURE_NEAR ^ 2 + 1e-6 then nearA = true end
end
check(nearA, "uma fenda nasce a até 2,5u do jogador")
pos[B] = { x = 30 + 12, y = 10 }   -- B fugiu 12u

-- B está no ar (dash) no primeiro tremor
props[B].dashing_until = tostring(qs + 100)
run(qs + 90 - tick)
check(tonumber(props[A].hp) == 5000 - 600, "fenda explode em quem ficou em cima: 12% da vida")
check(tonumber(props[B].hp) == 5000, "quem saiu de cima não toma dano")
check(tonumber(props[A].stunned_until) == tick + Q.STUN_TICKS, "primeiro tremor: tropeço de 0,5 s")
check(props[B].stunned_until == nil, "quem está no ar não tropeça")
check(props[A].map_quake:match("^q:1:%d+:540:1$") ~= nil, "clientes sabem que o primeiro tremor aconteceu")

-- tropeço nunca cai durante o aviso de uma fenda
for _, w in ipairs(Q.WAVES) do
    for _, b in ipairs(Q.FISSURE_BATCHES) do
        check(not (w > b and w < b + Q.FISSURE_WARN), string.format("tremor %d fora do aviso das fendas de %d", w, b))
    end
end

run(qs + 540 - tick)
check(Q.get_state().phase == "c", "tremor dura 18 s e o botão entra em recarga")
check(props[A].map_quake:match("^c:1:%d+:2700:3$") ~= nil, "recarga enviada com o tempo restante e o total")
local left = tonumber(props[A].map_quake:match("^c:1:(%d+):"))
check(left == t0 + Q.COOLDOWN_TICKS - tick, "recarga termina 90 s depois da ativação")

-- projétil passando por cima do botão não faz nada na recarga e ativa quando pronto
projs["p1"] = { caster_id = B }; pos["p1"] = { x = 0.5, y = 0.5 }
run(5)
check(Q.get_state().phase == "c", "projétil na recarga não ativa")
run(t0 + Q.COOLDOWN_TICKS - tick + 1)
check(Q.get_state().phase == "w" and Q.get_state().activator == B, "pronto de novo e projétil por cima ativa")

-- abate pela fenda conta para quem apertou (B); vítima do outro time
projs = {}
-- A pode ter morrido em tremores anteriores: reviver de verdade (limpa is_dead
-- e a lista do RespawnSystem) antes de simular um jogador quase morto.
require("respawn_system").mark_alive(A)
props[A].hp = "100"
props[A].is_dead = "false"
run(60 + 1)
pos[A] = { x = Q.get_state().pending[1].x, y = Q.get_state().pending[1].y }
local before = tonumber(props[B].kills) or 0
run(Q.FISSURE_WARN)
check(tonumber(props[A].hp) == 0, "fenda pode matar")
check((tonumber(props[B].kills) or 0) == before + 1, "abate conta para quem apertou o botão")

-- late join durante aviso de fenda recebe apenas os ticks restantes (não FISSURE_WARN cheio)
local seq_before_late = Q.get_state().fissure_seq
while Q.get_state().fissure_seq == seq_before_late and Q.get_state().phase == "q" do
    run(1)
end
check(Q.get_state().fissure_seq > seq_before_late, "novo lote de fendas disparado para teste de late join")
run(20) -- 20 ticks após spawn_batch -> restam 10 ticks de aviso
local C = "c3"
props[C] = { team = "1", hp = "5000", max_hp = "5000", shield = "0" }
pos[C] = { x = -120, y = 0 }
Q.update_tick(tick + 1, { A, B, C }, alive, get_xy, each_proj) -- 21 ticks após -> restam 9
check(props[C].map_fissures and props[C].map_fissures:match("^f%d+:9:4%.5:") ~= nil,
    "late join durante aviso de fenda recebe tempo restante exato (9 ticks)")

print("Todos os testes do terremoto passaram.")
