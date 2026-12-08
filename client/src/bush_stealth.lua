-- Esconderijo nas moitas, do lado do cliente (mesmas regras de server/.../systems/bush_stealth.lua).
--
-- Inimigo com o pé dentro de uma moita some da tela, a não ser que você esteja na mesma moita ou
-- que ele tenha atacado/apanhado há pouco (ArenaMap.BUSH_REVEAL_SECONDS). O servidor só usa a
-- mesma regra para a trava do ataque básico; o desenho é decidido aqui.

local ArenaMap = require("src.arena_map")
local View = require("src.map.view")

local BushStealth = {}

local clock = 0
local reveal_until = {} -- [entity_id] = clock

function BushStealth.update(dt)
    clock = clock + (dt or 0)
end

function BushStealth.reset()
    clock = 0
    reveal_until = {}
end

local function bush_group(ent)
    return ArenaMap.bush_at(ent.x or 0, ent.y or 0)
end

local function same_team(a, b)
    local ta, tb = View.prop(a, "team"), View.prop(b, "team")
    return ta ~= nil and tb ~= nil and tostring(ta) == tostring(tb)
end

--- Revela por BUSH_REVEAL_SECONDS quem atacou ou levou dano.
function BushStealth.reveal(entity_id)
    if entity_id ~= nil then reveal_until[entity_id] = clock + ArenaMap.BUSH_REVEAL_SECONDS end
end

--- Jogador vivo com o pé dentro de uma moita (você e aliados são desenhados meio apagados).
function BushStealth.in_bush(ent)
    if not (ent and View.ready() and View.is_player(ent)) then return false end
    return bush_group(ent) ~= nil
end

--- true se `ent` (inimigo) está escondido de `viewer`.
function BushStealth.is_hidden(ent, viewer)
    if not (ent and viewer and View.ready()) or ent.id == viewer.id then return false end
    if not View.is_player(ent) or same_team(ent, viewer) then return false end
    local group = bush_group(ent)
    if not group then return false end
    if (reveal_until[ent.id] or -1) > clock then return false end
    return not (View.is_player(viewer) and bush_group(viewer) == group)
end

return BushStealth
