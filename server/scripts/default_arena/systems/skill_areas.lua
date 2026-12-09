-- Áreas no chão que uma habilidade lançada acerta, para objetos do mapa que não são entidades
-- (caixas quebráveis, botão do terremoto). As próprias habilidades continuam calculando o dano
-- nos jogadores; aqui é só uma aproximação em círculos {x, y, r} do alcance do golpe.
--
-- Formatos:
--   projectile  nada no lançamento (o projétil conta quando bate em algo)
--   self        área em volta do conjurador (range 0, ex.: Nova de Gelo)
--   ground      área no ponto mirado (conjurador + direção * alcance * força da mira)
--   dash        rastro de círculos ao longo do avanço
--   cone        leque frontal (conjurador -> direção * alcance, semi-ângulo do skill)
--   melee       golpe na frente do personagem (padrão)
--
-- O formato vem de SHAPES quando a habilidade está listada; se não estiver, é deduzido dos
-- dados (projectile_speed = projétil, range 0 = em volta). Habilidade nova só precisa entrar
-- em SHAPES se for de área mirada ou de avanço.

local SkillAreas = {}

SkillAreas.SHAPES = {
    arrow_rain = "ground", earthquake_slam = "ground", meteor_strike = "ground",
    gravity_surge = "ground",
    fury_reward = "cone",
    whirlwind_dash = "dash", shield_bash = "dash",
}

SkillAreas.MIN_RADIUS = 4         -- u: golpes muito finos ainda acertam algo do tamanho de uma caixa
SkillAreas.MELEE_MAX_REACH = 8    -- u: centro do golpe corpo a corpo, no máximo
SkillAreas.MELEE_EXTRA_RADIUS = 1 -- u
SkillAreas.DASH_STEP = 4          -- u entre os círculos do rastro
SkillAreas.DASH_RADIUS_RATIO = 0.6
SkillAreas.CONE_STEP = 4          -- u entre os círculos do leque

--- Formato da área da habilidade (ver o topo do arquivo).
function SkillAreas.shape_of(skill_name, skill)
    local shape = SkillAreas.SHAPES[skill_name]
    if shape then return shape end
    if skill.projectile_speed then return "projectile" end
    if (tonumber(skill.range) or 0) <= 0 then return "self" end
    return "melee"
end

-- Direção unitária da mira e quanto do alcance foi usado (0..1). Mira nula = direita, alcance cheio.
local function aim_direction(aim_x, aim_y)
    local ax, ay = tonumber(aim_x) or 0, tonumber(aim_y) or 0
    local len = math.sqrt(ax * ax + ay * ay)
    if len <= 1e-6 then return 1, 0, 1 end
    return ax / len, ay / len, math.min(1, len)
end

--- Círculos {x, y, r} que a habilidade acerta no chão. Habilidades sem dano (cura, escudo,
--- buff) e projéteis não acertam nada aqui.
function SkillAreas.circles(skill_name, skill, x, y, aim_x, aim_y)
    if not (skill and x and y) then return {} end
    if (tonumber(skill.damage) or 0) <= 0 then return {} end

    local shape = SkillAreas.shape_of(skill_name, skill)
    if shape == "projectile" then return {} end

    local range = tonumber(skill.range) or 0
    local aoe = tonumber(skill.aoe_radius) or 0
    local r = math.max(aoe, SkillAreas.MIN_RADIUS)
    local ux, uy, ratio = aim_direction(aim_x, aim_y)

    if shape == "self" then
        return { { x = x, y = y, r = r } }
    elseif shape == "ground" then
        local d = range * ratio
        return { { x = x + ux * d, y = y + uy * d, r = r } }
    elseif shape == "dash" then
        local out = {}
        local trail_r = math.max(aoe * SkillAreas.DASH_RADIUS_RATIO, SkillAreas.MIN_RADIUS)
        for d = 0, range, SkillAreas.DASH_STEP do
            out[#out + 1] = { x = x + ux * d, y = y + uy * d, r = trail_r }
        end
        return out
    elseif shape == "cone" then
        -- Aproxima o setor cônico por discos cujo raio é a semi-largura do cone
        -- naquela distância (d * tan(half_angle)); o círculo central cobre o corpo a corpo.
        local half = math.rad(tonumber(skill.cone_half_angle_deg) or 60)
        local tan_half = math.tan(half)
        local out = { { x = x, y = y, r = math.max(aoe, SkillAreas.MIN_RADIUS) } }
        local last_d = 0
        for d = SkillAreas.CONE_STEP, range, SkillAreas.CONE_STEP do
            local half_w = math.max(d * tan_half, SkillAreas.MIN_RADIUS)
            out[#out + 1] = { x = x + ux * d, y = y + uy * d, r = half_w }
            last_d = d
        end
        if last_d < range then
            local d = range
            local half_w = math.max(d * tan_half, SkillAreas.MIN_RADIUS)
            out[#out + 1] = { x = x + ux * d, y = y + uy * d, r = half_w }
        end
        return out
    end
    local reach = math.min(range * 0.5, SkillAreas.MELEE_MAX_REACH)
    return { { x = x + ux * reach, y = y + uy * reach, r = r + SkillAreas.MELEE_EXTRA_RADIUS } }
end

return SkillAreas
