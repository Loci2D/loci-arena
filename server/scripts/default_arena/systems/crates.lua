-- Caixas quebráveis do mapa principal.
--
-- Cada caixa (ArenaMap.crates) aguenta HITS golpes. Conta como golpe:
--   * projétil que bate no obstáculo da caixa (on_static_collision);
--   * habilidade de dano cuja área no chão toca a caixa (on_skill_cast, ver systems/skill_areas.lua);
--   * explosão de fenda do terremoto (hit_circle).
-- Ao quebrar, o obstáculo some da engine, as células dela abrem na grade de movimento e a caixa
-- volta depois de RESPAWN_TICKS (esperando o lugar ficar livre de jogadores).
--
-- Estado para os clientes: propriedade "map_crates", uma letra por caixa, de STATE_LETTERS
-- ("a" inteira, "b" 2 golpes restantes, "c" 1 golpe, "x" quebrada). Letras e não dígitos
-- porque a rede converte texto numérico em número.

local ArenaMap = require("core.arena_map")
local ArenaObstacles = require("data.arena_obstacles")
local LociUtil = require("core.loci_util")
local ReplicatedState = require("core.replicated_state")
local SkillAreas = require("systems.skill_areas")

local Crates = {}

Crates.HITS = 3
Crates.RESPAWN_TICKS = LociUtil.seconds(45)
Crates.PLAYER_RADIUS = ArenaMap.PLAYER_RADIUS
Crates.RESPAWN_CLEARANCE = 0.5 -- u além do colisor do jogador

-- golpes restantes -> letra (0 = quebrada)
local STATE_LETTERS = { [0] = "x", [1] = "c", [2] = "b", [3] = "a" }
local CRATE_NAME_PATTERN = "^crate_(%d+)$"

local hp = {}           -- [id] = golpes restantes
local respawn_tick = {} -- [id] = tick em que pode voltar
local sync = ReplicatedState.new("map_crates")

local function set_intact(id)
    hp[id] = Crates.HITS
    respawn_tick[id] = 0
    ArenaMap.set_crate_broken(id, false)
end

function Crates.reset()
    hp, respawn_tick = {}, {}
    for id = 1, #ArenaMap.crates do set_intact(id) end
    sync:reset()
end
Crates.reset()

function Crates.name(id)
    return string.format("crate_%02d", id)
end

function Crates.get_state(id)
    if not hp[id] then return nil end
    return { hp = hp[id], respawn_tick = respawn_tick[id] }
end

function Crates.state_string()
    local t = {}
    for id = 1, #ArenaMap.crates do
        t[id] = STATE_LETTERS[math.max(0, math.min(Crates.HITS, hp[id]))]
    end
    return table.concat(t)
end

local function is_intact(id)
    return (hp[id] or 0) > 0
end

--- Aplica um golpe na caixa. Retorna true se ela quebrou com este golpe.
function Crates.hit(id, current_tick, source)
    if not is_intact(id) then return false end
    hp[id] = hp[id] - 1
    sync:mark_dirty()
    if hp[id] > 0 then
        LociUtil.log("[Caixa] %02d levou golpe (%s), resta %d", id, tostring(source), hp[id])
        return false
    end
    respawn_tick[id] = (current_tick or 0) + Crates.RESPAWN_TICKS
    ArenaObstacles.destroy_named(Crates.name(id))
    ArenaMap.set_crate_broken(id, true)
    LociUtil.log("[Caixa] %02d quebrou (%s); volta no tick %d", id, tostring(source), respawn_tick[id])
    return true
end

--- Golpeia as caixas inteiras que o círculo toca, cada uma no máximo uma vez por chamada
--- (already guarda as já golpeadas entre chamadas). Retorna quantas levaram golpe.
function Crates.hit_circle(x, y, r, current_tick, source, already)
    local count = 0
    already = already or {}
    for _, id in ipairs(ArenaMap.crates_in_circle(x, y, r)) do
        if not already[id] and is_intact(id) then
            already[id] = true
            Crates.hit(id, current_tick, source)
            count = count + 1
        end
    end
    return count
end

--- Projétil bateu num obstáculo estático: se for caixa, conta um golpe.
function Crates.on_static_collision(obstacle_id, current_tick)
    local name = ArenaObstacles.name_of(obstacle_id)
    local id = name and tonumber(name:match(CRATE_NAME_PATTERN))
    if not id then return false end
    Crates.hit(id, current_tick, "projétil")
    return true
end

--- Habilidade lançada com sucesso: golpeia as caixas na área dela. Retorna quantas.
function Crates.on_skill_cast(skill_name, skill, x, y, aim_x, aim_y, current_tick)
    local seen, count = {}, 0
    for _, area in ipairs(SkillAreas.for_cast(skill_name, skill, x, y, aim_x, aim_y)) do
        if area.sector then
            for id, crate in ipairs(ArenaMap.crates) do
                if is_intact(id) and area.sector:touches_rect(crate) then
                    Crates.hit(id, current_tick, skill_name)
                    count = count + 1
                end
            end
        else
            count = count + Crates.hit_circle(area.x, area.y, area.r, current_tick, skill_name, seen)
        end
    end
    return count
end

local function area_clear(crate, player_ids, is_alive, get_xy)
    local r = Crates.PLAYER_RADIUS + Crates.RESPAWN_CLEARANCE
    for _, entity_id in ipairs(player_ids) do
        if is_alive(entity_id) then
            local px, py = get_xy(entity_id)
            if px and px > crate.x0 - r and px < crate.x1 + r and py > crate.y0 - r and py < crate.y1 + r then
                return false
            end
        end
    end
    return true
end

local function respawn_due(current_tick, player_ids, is_alive, get_xy)
    for id, crate in ipairs(ArenaMap.crates) do
        if not is_intact(id) and current_tick >= respawn_tick[id]
            and area_clear(crate, player_ids, is_alive, get_xy) then
            set_intact(id)
            ArenaObstacles.spawn_named(Crates.name(id))
            sync:mark_dirty()
            LociUtil.log("[Caixa] %02d voltou", id)
        end
    end
end

--- A cada tick: devolve caixas cujo tempo acabou (se o lugar estiver livre) e envia o estado.
function Crates.update_tick(current_tick, player_ids, is_alive, get_xy)
    respawn_due(current_tick, player_ids, is_alive, get_xy)
    sync:flush(player_ids, Crates.state_string)
end

function Crates.on_player_leave(entity_id)
    sync:forget(entity_id)
end

return Crates
