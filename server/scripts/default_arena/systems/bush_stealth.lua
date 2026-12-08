-- Esconderijo nas moitas (estilo moita de MOBA).
--
-- Quem está com o pé dentro de uma moita (ArenaMap.bush_at) fica invisível para os inimigos, a
-- não ser que:
--   * o inimigo esteja dentro da MESMA moita (moitas que se tocam contam como uma só);
--   * quem está escondido tenha atacado/usado habilidade ou levado dano há pouco tempo
--     (fica revelado por REVEAL_TICKS).
--
-- O cliente esconde o desenho (client/src/bush_stealth.lua, mesmas regras); aqui o servidor só
-- garante que a trava automática do ataque básico não mire em quem o atacante não enxerga.
-- Habilidades miradas na moita acertam normalmente.

local ArenaMap = require("core.arena_map")
local LociUtil = require("core.loci_util")

local BushStealth = {}

BushStealth.REVEAL_TICKS = LociUtil.seconds(ArenaMap.BUSH_REVEAL_SECONDS)

local revealed_until = {} -- [entity_id] = tick
local last_hp = {}        -- [entity_id] = vida no tick anterior
local last_shield = {}    -- [entity_id] = escudo no tick anterior
local now_tick = 0

function BushStealth.reset()
    revealed_until, last_hp, last_shield, now_tick = {}, {}, {}, 0
end

--- Revela quem atacou ou apanhou por REVEAL_TICKS.
function BushStealth.reveal(entity_id, tick)
    if entity_id == nil then return end
    revealed_until[entity_id] = (tick or now_tick) + BushStealth.REVEAL_TICKS
end

function BushStealth.is_revealed(entity_id, tick)
    return (revealed_until[entity_id] or -1) > (tick or now_tick)
end

--- true se o alvo (em tx, ty) está escondido para quem olha de (vx, vy).
function BushStealth.hidden_from(target_id, tx, ty, vx, vy, tick)
    if tx == nil or ty == nil then return false end
    local group = ArenaMap.bush_at(tx, ty)
    if not group then return false end
    if BushStealth.is_revealed(target_id, tick) then return false end
    if vx ~= nil and vy ~= nil and ArenaMap.bush_at(vx, vy) == group then return false end
    return true
end

local function dropped(previous, current)
    return previous ~= nil and current ~= nil and current < previous
end

--- Por tick: quem perdeu vida ou escudo é revelado.
function BushStealth.update_tick(tick, ids)
    now_tick = tick or now_tick
    for _, id in ipairs(ids or {}) do
        local hp = LociUtil.get_number(id, "hp", nil)
        local shield = LociUtil.get_number(id, "shield", 0)
        if dropped(last_hp[id], hp) or dropped(last_shield[id], shield) then
            BushStealth.reveal(id, now_tick)
        end
        last_hp[id], last_shield[id] = hp, shield
    end
end

function BushStealth.on_player_leave(entity_id)
    revealed_until[entity_id] = nil
    last_hp[entity_id] = nil
    last_shield[entity_id] = nil
end

return BushStealth
