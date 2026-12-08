-- Testes do esconderijo nas moitas (systems/bush_stealth.lua + ArenaMap.bush_at).
package.path = "server/scripts/default_arena/?.lua;" .. package.path

local function check(cond, msg)
    if not cond then error(msg, 2) end
    print("  [PASS] " .. msg)
end

print("=== Esconderijo nas moitas ===")

local ArenaMap = require("core.arena_map")
ArenaMap.use("mata_mata") -- estes cenários descrevem o mapa original 1200x800 (o padrão do servidor é o grande)
local BS = require("systems.bush_stealth")
BS.reset()

-- moita 1 tem duas células: (-130..-120, -50..-40) e (-120..-110, -50..-40)
local b1 = ArenaMap.bushes[1]
local in1x, in1y = (b1.x0 + b1.x1) / 2, (b1.y0 + b1.y1) / 2
local in1bx = in1x + 10   -- célula vizinha, mesma moita
check(ArenaMap.bush_at(in1x, in1y) == b1.group, "pé no meio da célula está na moita")
check(ArenaMap.bush_at(in1bx, in1y) == b1.group, "células que se tocam são a mesma moita")
check(ArenaMap.bush_at(0, 0) == nil, "centro do mapa não é moita")
check(ArenaMap.bush_at(b1.x0 - 0.5, in1y) == b1.group, "folga de 1u na borda")
check(ArenaMap.bush_at(b1.x0 - 2, in1y) == nil, "2u fora da borda já não é moita")

local groups = {}
for _, b in ipairs(ArenaMap.bushes) do groups[b.group] = true end
local ng = 0
for _ in pairs(groups) do ng = ng + 1 end
check(ng == 8, "8 moitas no mapa (22 células)")

-- quem olha de fora não vê; quem está na mesma moita vê
check(BS.hidden_from(7, in1x, in1y, 0, 0, 10) == true, "inimigo na moita some para quem está fora")
check(BS.hidden_from(7, in1x, in1y, in1bx, in1y, 10) == false, "quem está na mesma moita enxerga")
local other = ArenaMap.bushes[#ArenaMap.bushes]
check(BS.hidden_from(7, in1x, in1y, (other.x0 + other.x1) / 2, (other.y0 + other.y1) / 2, 10) == true,
    "estar em outra moita não ajuda")
check(BS.hidden_from(7, 0, 0, in1x, in1y, 10) == false, "fora da moita sempre aparece")

-- atacar revela por 1,5 s
BS.reveal(7, 100)
check(BS.hidden_from(7, in1x, in1y, 0, 0, 120) == false, "atacou: visível logo depois")
check(BS.hidden_from(7, in1x, in1y, 0, 0, 145) == true, "45 ticks depois some de novo")

-- levar dano (vida ou escudo) revela
local props = { [7] = { hp = "1000", shield = "0" } }
_G.Loci = { get_entity_property = function(id, k) return props[id][k] end }
BS.update_tick(200, { 7 })
check(BS.hidden_from(7, in1x, in1y, 0, 0, 201) == true, "sem dano continua escondido")
props[7].hp = "900"
BS.update_tick(202, { 7 })
check(BS.hidden_from(7, in1x, in1y, 0, 0, 203) == false, "levou dano: revelado")
props[7].hp = "1200"
BS.update_tick(260, { 7 })
check(BS.hidden_from(7, in1x, in1y, 0, 0, 261) == true, "cura não revela")
props[7].shield = "300"; BS.update_tick(262, { 7 })
props[7].shield = "100"; BS.update_tick(263, { 7 })
check(BS.hidden_from(7, in1x, in1y, 0, 0, 264) == false, "dano no escudo revela")

BS.on_player_leave(7)
check(BS.hidden_from(7, in1x, in1y, 0, 0, 264) == true, "saiu do jogo: estado limpo")
print("Todos os testes do esconderijo passaram.")
