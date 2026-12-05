-- Objetos e eventos do mapa principal, ligados ao ciclo do servidor por um ponto só.
--
-- main.lua chama só MapEvents; cada sistema do mapa (poços, caixas, terremoto, moitas) recebe
-- daqui os eventos de que precisa. Para um evento novo de mapa, basta incluir o módulo aqui.

local BushStealth = require("systems.bush_stealth")
local Crates = require("systems.crates")
local HealthWells = require("systems.health_wells")
local MapQuake = require("systems.map_quake")

local MapEvents = {}

local SYSTEMS = { HealthWells, Crates, MapQuake, BushStealth }

--- Por tick, antes da física.
--- player_ids: lista ordenada dos jogadores conectados (ordem determinística)
--- is_alive(entity_id) -> bool; get_xy(entity_id) -> x, y (ou nil)
--- each_projectile(fn(proj_id, proj)): percorre os projéteis ativos
function MapEvents.update_tick(current_tick, player_ids, is_alive, get_xy, each_projectile)
    HealthWells.update_tick(current_tick, player_ids, is_alive, get_xy)
    Crates.update_tick(current_tick, player_ids, is_alive, get_xy)
    MapQuake.update_tick(current_tick, player_ids, is_alive, get_xy, each_projectile)
    BushStealth.update_tick(current_tick, player_ids)
end

--- Habilidade lançada com sucesso. skill pode ser nil (dados não encontrados) e x, y também
--- (posição desconhecida): aí só a revelação da moita acontece.
function MapEvents.on_skill_cast(entity_id, skill_name, skill, x, y, aim_x, aim_y, current_tick)
    BushStealth.reveal(entity_id, current_tick)
    if not (skill and x and y) then return end
    Crates.on_skill_cast(skill_name, skill, x, y, aim_x, aim_y, current_tick)
    MapQuake.on_skill_cast(entity_id, skill_name, skill, x, y, aim_x, aim_y, current_tick)
end

--- Projétil bateu num obstáculo estático.
function MapEvents.on_static_collision(obstacle_id, current_tick)
    Crates.on_static_collision(obstacle_id, current_tick)
end

--- false se o alvo (em tx, ty) está escondido de quem olha de (vx, vy).
function MapEvents.is_visible(target_id, tx, ty, vx, vy)
    return not BushStealth.hidden_from(target_id, tx, ty, vx, vy)
end

function MapEvents.on_player_leave(entity_id)
    for _, system in ipairs(SYSTEMS) do
        system.on_player_leave(entity_id)
    end
end

return MapEvents
