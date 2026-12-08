-- Módulo de Obstáculos da Arena
-- Define os obstáculos estáticos da arena usando a API do servidor loci2d

local ArenaObstacles = {}

-- Definição ordenada dos obstáculos da arena (ordem determinística para VFS/replay)
-- Nota: `position` representa o centro (cx, cy) tanto para AABB quanto para círculo.
-- Vem do mapa em uso (core/map_config.lua): muros, caixas, pilares e troncos gerados por
-- scripts/build_arena_map.py em data/maps/<mapa>_obstacles.lua. Os obstáculos bloqueiam projéteis; o movimento dos jogadores
-- usa a mesma grade em core/arena_map.lua (muros + abismo). As caixas ("crate_NN") podem ser
-- destruídas e recriadas em jogo (systems/crates.lua).
--- Recarrega a lista de obstáculos e o índice de blueprints para o mapa atualmente ativo em ArenaMap.
function ArenaObstacles.reload()
    ArenaObstacles.obstacle_list = require("data.maps." .. require("core.arena_map").NAME .. "_obstacles")
    ArenaObstacles.blueprints = {}
    for _, blueprint in ipairs(ArenaObstacles.obstacle_list) do
        ArenaObstacles.blueprints[blueprint.name] = blueprint
    end
end
ArenaObstacles.reload()

ArenaObstacles.created_ids = {}  -- [nome] = id da engine
ArenaObstacles.created_list = {} -- ids na ordem de criação
ArenaObstacles.name_by_id = {}   -- [tostring(id)] = nome

--- Cria (ou devolve, se já existe) um obstáculo pelo nome do blueprint. Retorna o id da engine ou nil.
function ArenaObstacles.spawn_named(name)
    local blueprint = ArenaObstacles.blueprints[name]
    if not (blueprint and Loci and Loci.Commands and Loci.Commands.spawn_static_obstacle) then
        return nil
    end
    if ArenaObstacles.created_ids[name] then
        return ArenaObstacles.created_ids[name]
    end

    local obstacle_data = {
        blueprint = name,
        position = { x = blueprint.position.x, y = blueprint.position.y },
        shape = blueprint.shape,
        is_solid = blueprint.is_solid,
        collision_type = blueprint.collision_type or "solid"
    }
    if blueprint.shape == "aabb" then
        obstacle_data.width = blueprint.dimensions.width
        obstacle_data.height = blueprint.dimensions.height
    elseif blueprint.shape == "circle" then
        obstacle_data.radius = blueprint.radius
    end

    local obstacle_id = Loci.Commands.spawn_static_obstacle(obstacle_data)
    if obstacle_id then
        ArenaObstacles.created_ids[name] = obstacle_id
        ArenaObstacles.name_by_id[tostring(obstacle_id)] = name
        table.insert(ArenaObstacles.created_list, obstacle_id)
    elseif Loci and Loci.Log then
        Loci.Log.info(string.format("[ArenaObstacles] Falha ao criar obstáculo %s", name))
    end
    return obstacle_id
end

--- Destrói um obstáculo pelo nome (ex.: caixa quebrada). Retorna true se ele existia.
function ArenaObstacles.destroy_named(name)
    local obstacle_id = ArenaObstacles.created_ids[name]
    if not obstacle_id then return false end
    local destroy_fn = Loci and Loci.Commands and Loci.Commands.destroy_static_obstacle
    if destroy_fn then destroy_fn(obstacle_id) end
    ArenaObstacles.created_ids[name] = nil
    ArenaObstacles.name_by_id[tostring(obstacle_id)] = nil
    for i = #ArenaObstacles.created_list, 1, -1 do
        if ArenaObstacles.created_list[i] == obstacle_id then
            table.remove(ArenaObstacles.created_list, i)
        end
    end
    return true
end

--- Nome do blueprint de um id de obstáculo da engine (ou nil).
function ArenaObstacles.name_of(obstacle_id)
    return ArenaObstacles.name_by_id[tostring(obstacle_id)]
end

function ArenaObstacles.initialize()
    if not (Loci and Loci.Commands and Loci.Commands.spawn_static_obstacle) then
        if Loci and Loci.Log then
            Loci.Log.info("[ArenaObstacles] API de obstáculos não disponível")
        end
        return false
    end

    ArenaObstacles.created_ids = {}
    ArenaObstacles.created_list = {}
    ArenaObstacles.name_by_id = {}
    local count = 0
    for _, blueprint in ipairs(ArenaObstacles.obstacle_list) do
        if ArenaObstacles.spawn_named(blueprint.name) then
            count = count + 1
        end
    end

    if Loci and Loci.Log then
        Loci.Log.info(string.format("[ArenaObstacles] %d obstáculos criados com sucesso", count))
    end
    return count > 0
end

function ArenaObstacles.cleanup()
    local destroy_fn = Loci and Loci.Commands and Loci.Commands.destroy_static_obstacle
    local removed = 0

    if destroy_fn then
        for _, obstacle_id in ipairs(ArenaObstacles.created_list) do
            destroy_fn(obstacle_id)
            removed = removed + 1
        end
    end

    ArenaObstacles.created_ids = {}
    ArenaObstacles.created_list = {}
    ArenaObstacles.name_by_id = {}

    if Loci and Loci.Log then
        Loci.Log.info(string.format("[ArenaObstacles] Cleanup concluído (%d obstáculos removidos)", removed))
    end
    return removed
end

return ArenaObstacles
