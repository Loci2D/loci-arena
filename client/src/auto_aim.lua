-- AutoAim - Mira automática em touch/quick-cast.
--
-- Quando o jogador aciona uma habilidade sem direção manual explícita
-- (botões touch 1-2 e quick tap dos botões 3-4), este módulo procura o
-- inimigo vivo mais próximo (outro time, dentro do alcance de detecção)
-- e devolve o vetor de direção normalizado até ele. Sem inimigo próximo,
-- retorna nil para o chamador aplicar o fallback (direção de movimento /
-- última direção).
--
-- Módulo puro (sem dependência de love.*) para permitir testes unitários.

local AutoAim = {}

-- Alcance de detecção padrão (unidades do mundo) quando a habilidade do slot
-- não tem alcance conhecido via SkillRanges.
AutoAim.DEFAULT_MAX_RANGE = 64.0

local function read_prop(ent, key)
    if not ent then return nil end
    if type(ent.get) == "function" then
        local v = ent:get(key)
        if v ~= nil then return v end
    end
    if ent.properties then
        local v = ent.properties[key]
        if v ~= nil then return v end
    end
    return ent[key]
end

local function is_dead(ent)
    local d = read_prop(ent, "is_dead")
    if d == true or d == "true" or d == 1 or d == "1" then return true end
    local hp = tonumber(read_prop(ent, "hp"))
    if hp and hp <= 0 then return true end
    return false
end

local function is_player_entity(ent)
    local t = read_prop(ent, "entity_type")
    if t == nil then return true end
    local lt = string.lower(tostring(t))
    return lt == "player" or lt == "hero" or lt == "character"
end

--- Encontra o inimigo vivo mais próximo dentro de `max_range` (unidades do mundo).
--- Retorna a entidade alvo ou nil. Requer que ambos os times sejam conhecidos
--- e diferentes — entidades sem `team` sincronizado nunca são miradas.
function AutoAim.find_nearest_enemy(my_entity, entities, max_range)
    if not my_entity or type(entities) ~= "table" then return nil end
    local range = tonumber(max_range) or AutoAim.DEFAULT_MAX_RANGE
    if range <= 0 then return nil end

    local my_team = read_prop(my_entity, "team")
    if my_team == nil or my_team == "" then return nil end
    my_team = tostring(my_team)

    local mx = tonumber(my_entity.x) or 0
    local my = tonumber(my_entity.y) or 0
    local max_d2 = range * range

    local best, best_d2 = nil, nil
    for _, ent in pairs(entities) do
        if ent and ent.id ~= my_entity.id
            and is_player_entity(ent)
            and not is_dead(ent) then
            local team = read_prop(ent, "team")
            if team ~= nil and team ~= "" and tostring(team) ~= my_team then
                local dx = (tonumber(ent.x) or 0) - mx
                local dy = (tonumber(ent.y) or 0) - my
                local d2 = dx * dx + dy * dy
                if d2 <= max_d2 and (best_d2 == nil or d2 < best_d2) then
                    best, best_d2 = ent, d2
                end
            end
        end
    end
    return best
end

--- Calcula direção normalizada, distância e razão de alcance (0.01..1.0) até um alvo.
--- Retorna dx, dy, target, dist, dist_ratio (ou nil se o alvo estiver na mesma posição).
function AutoAim.aim_at_target(my_entity, target, max_range)
    if not my_entity or not target then return nil end

    local dx = (tonumber(target.x) or 0) - (tonumber(my_entity.x) or 0)
    local dy = (tonumber(target.y) or 0) - (tonumber(my_entity.y) or 0)
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist <= 1e-6 then return nil end

    local range = tonumber(max_range)
    local dist_ratio = (range and range > 0) and math.max(0.01, math.min(1.0, dist / range)) or 1.0
    return dx / dist, dy / dist, target, dist, dist_ratio
end

--- Retorna dx, dy normalizados apontando para o inimigo mais próximo,
--- além de target, dist e dist_ratio (ou nil quando não há alvo válido).
function AutoAim.aim_at_nearest_enemy(my_entity, entities, max_range)
    local target = AutoAim.find_nearest_enemy(my_entity, entities, max_range)
    if not target then return nil end
    return AutoAim.aim_at_target(my_entity, target, max_range)
end

--- Encontra um aliado vivo (mesmo time, diferente do próprio caster) dentro de `max_range`.
--- `strategy`: "lowest_hp" (menor fração HP/max_hp, desempate por distância) ou "nearest" (padrão).
function AutoAim.find_ally(my_entity, entities, max_range, strategy)
    if not my_entity or type(entities) ~= "table" then return nil end
    local range = tonumber(max_range) or AutoAim.DEFAULT_MAX_RANGE
    if range <= 0 then return nil end

    local my_team = read_prop(my_entity, "team")
    if my_team == nil or my_team == "" then return nil end
    my_team = tostring(my_team)

    local mx = tonumber(my_entity.x) or 0
    local my = tonumber(my_entity.y) or 0
    local max_d2 = range * range
    local use_lowest_hp = (strategy == "lowest_hp")

    local best, best_ratio, best_d2 = nil, nil, nil
    for _, ent in pairs(entities) do
        if ent and ent.id ~= my_entity.id
            and is_player_entity(ent)
            and not is_dead(ent) then
            local team = read_prop(ent, "team")
            if team ~= nil and team ~= "" and tostring(team) == my_team then
                local dx = (tonumber(ent.x) or 0) - mx
                local dy = (tonumber(ent.y) or 0) - my
                local d2 = dx * dx + dy * dy
                if d2 <= max_d2 then
                    if use_lowest_hp then
                        local hp = tonumber(read_prop(ent, "hp"))
                        local max_hp = tonumber(read_prop(ent, "max_hp"))
                        local ratio = (hp and max_hp and max_hp > 0) and math.max(0.0, math.min(1.0, hp / max_hp)) or 1.0
                        if best == nil
                            or ratio < (best_ratio - 1e-4)
                            or (math.abs(ratio - best_ratio) <= 1e-4 and d2 < best_d2) then
                            best, best_ratio, best_d2 = ent, ratio, d2
                        end
                    elseif best_d2 == nil or d2 < best_d2 then
                        best, best_d2 = ent, d2
                    end
                end
            end
        end
    end
    return best
end

--- Retorna dx, dy, target, dist, dist_ratio para o aliado selecionado segundo `strategy`.
function AutoAim.aim_at_ally(my_entity, entities, max_range, strategy)
    local target = AutoAim.find_ally(my_entity, entities, max_range, strategy)
    if not target then return nil end
    return AutoAim.aim_at_target(my_entity, target, max_range)
end

--- Seleciona e mira no alvo apropriado conforme a política da habilidade:
--- "none" | "ally_lowest_hp" | "ally_nearest" | "enemy_nearest" (padrão).
function AutoAim.aim_for_policy(my_entity, entities, max_range, policy)
    if policy == "none" then
        return nil
    elseif policy == "ally_lowest_hp" then
        return AutoAim.aim_at_ally(my_entity, entities, max_range, "lowest_hp")
    elseif policy == "ally_nearest" then
        return AutoAim.aim_at_ally(my_entity, entities, max_range, "nearest")
    end
    return AutoAim.aim_at_nearest_enemy(my_entity, entities, max_range)
end

return AutoAim
