-- Arena Bounds & Collision Projection Utilities
-- Single source of truth para limites da arena e projeção de velocidade nas bordas.
-- A engine Rust mantém MapBounds::default_arena() [-500, +500]; o mapa principal (core/arena_map.lua,
-- "Mata-mata da Ayra") é menor e retangular: x em [-150, 150], y em [-100, 100]. Os limites seguros
-- abaixo são os do mapa, por eixo, e a projeção de velocidade também respeita muros e abismo da grade.

local ArenaMap = require("core.arena_map")

local ArenaBounds = {}

-- Limites da engine (usados apenas para clamp de projéteis)
ArenaBounds.ARENA_MIN = -500.0
ArenaBounds.ARENA_MAX = 500.0
ArenaBounds.PLAYER_COLLIDER_RADIUS = 2.0
ArenaBounds.SAFE_MIN = ArenaBounds.ARENA_MIN + ArenaBounds.PLAYER_COLLIDER_RADIUS
ArenaBounds.SAFE_MAX = ArenaBounds.ARENA_MAX - ArenaBounds.PLAYER_COLLIDER_RADIUS

-- Limites do mapa principal, por eixo (centro do colisor do jogador)
local function current_bounds()
    local r = ArenaBounds.PLAYER_COLLIDER_RADIUS
    return ArenaMap.MIN_X + r, ArenaMap.MAX_X - r, ArenaMap.MIN_Y + r, ArenaMap.MAX_Y - r
end

--- Atualiza os campos SAFE_MIN_*/SAFE_MAX_* a partir do mapa ativo em ArenaMap.
function ArenaBounds.refresh()
    ArenaBounds.SAFE_MIN_X, ArenaBounds.SAFE_MAX_X, ArenaBounds.SAFE_MIN_Y, ArenaBounds.SAFE_MAX_Y = current_bounds()
end
ArenaBounds.refresh()

--- Clampa coordenadas (x, y) ao retângulo seguro do mapa.
function ArenaBounds.clamp_xy(x, y)
    local min_x, max_x, min_y, max_y = current_bounds()
    local cx = math.max(min_x, math.min(max_x, x or 0))
    local cy = math.max(min_y, math.min(max_y, y or 0))
    return cx, cy
end

--- Projeta o vetor de velocidade (vx, vy) a partir de (x, y) contra os limites do mapa e,
--- em seguida, contra muros e abismo (ArenaMap.project_step), preservando deslize tangencial.
function ArenaBounds.project_velocity(x, y, vx, vy)
    local min_x, max_x, min_y, max_y = current_bounds()
    local px = x or 0
    local py = y or 0
    local out_vx = vx or 0
    local out_vy = vy or 0

    if out_vx > 0 and px + out_vx > max_x then
        out_vx = math.max(0.0, max_x - px)
    elseif out_vx < 0 and px + out_vx < min_x then
        out_vx = math.min(0.0, min_x - px)
    end

    if out_vy > 0 and py + out_vy > max_y then
        out_vy = math.max(0.0, max_y - py)
    elseif out_vy < 0 and py + out_vy < min_y then
        out_vy = math.min(0.0, min_y - py)
    end

    if out_vx ~= 0 or out_vy ~= 0 then
        out_vx, out_vy = ArenaMap.project_step(px, py, out_vx, out_vy, ArenaBounds.PLAYER_COLLIDER_RADIUS)
    end

    return out_vx, out_vy
end

--- Se (x, y) estiver dentro de muro/abismo, devolve a posição livre mais próxima.
function ArenaBounds.resolve_walkable(x, y)
    local cx, cy = ArenaBounds.clamp_xy(x, y)
    if ArenaMap.circle_free(cx, cy, ArenaBounds.PLAYER_COLLIDER_RADIUS) then
        return cx, cy, false
    end
    local nx, ny = ArenaMap.nearest_free(cx, cy, ArenaBounds.PLAYER_COLLIDER_RADIUS)
    return nx, ny, true
end

--- Resolve uma posição alvo (tx, ty) que pode cair dentro de muro/abismo. Se o alvo
--- estiver bloqueado, projeta o deslocamento a partir de (fx, fy) — posição atual
--- presumivelmente livre — com deslize nos eixos, para que o corpo nunca seja colocado
--- do outro lado de um muro fino (ex.: guarda-corpo da ponte). Sem origem válida,
--- cai no ponto livre mais próximo do alvo. Retorna (x, y, adjusted).
function ArenaBounds.resolve_placement(fx, fy, tx, ty)
    local cx, cy = ArenaBounds.clamp_xy(tx, ty)
    local r = ArenaBounds.PLAYER_COLLIDER_RADIUS
    if ArenaMap.circle_free(cx, cy, r) then
        return cx, cy, false
    end
    if fx and fy and ArenaMap.circle_free(fx, fy, r) then
        local sx, sy = ArenaMap.project_step(fx, fy, cx - fx, cy - fy, r)
        local nx, ny = fx + sx, fy + sy
        if ArenaMap.circle_free(nx, ny, r) then
            return nx, ny, true
        end
        return fx, fy, true
    end
    local nx, ny = ArenaMap.nearest_free(cx, cy, r)
    return nx, ny, true
end

--- Obtém a velocidade atual da entidade no estado autoritativo do servidor (ou 0, 0 se indisponível).
function ArenaBounds.get_current_velocity(entity_id)
    if not (Loci and Loci.get_velocity and entity_id) then
        return 0, 0
    end

    local vel = Loci.get_velocity(entity_id)
    if not vel then
        return 0, 0
    end

    if type(vel.x_float) == "function" then
        return vel:x_float(), vel:y_float()
    end

    return vel.x or 0, vel.y or 0
end

--- Estima a posição da entidade após a integração física do tick atual.
--- Necessário em callbacks de tick (`on_tick`), pois o `CommandBuffer` só aplica novos
--- `set_velocity` no fim do tick enquanto a física integra a velocidade já ativa.
function ArenaBounds.predict_post_step_xy(entity_id, x, y, cur_vx, cur_vy)
    if cur_vx == nil or cur_vy == nil then
        cur_vx, cur_vy = ArenaBounds.get_current_velocity(entity_id)
    end
    return ArenaBounds.clamp_xy((x or 0) + (cur_vx or 0), (y or 0) + (cur_vy or 0))
end

return ArenaBounds
