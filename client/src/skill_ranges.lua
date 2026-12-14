-- Alcances das habilidades (em unidades do mundo) conhecidos pelo cliente.
--
-- O servidor é a fonte da verdade: ele publica a propriedade de entidade `skill_ranges`
-- (formato "slash=16:7,fireball=64:9", ou seja, "<skill>=<alcance>:<raio da AoE>") junto de
-- `skills_list`. Habilidades com hitbox em leque publicam um terceiro campo opcional com o
-- semi-ângulo do cone em graus ("fury_reward=24:9:60"). Este módulo interpreta essa
-- propriedade para o indicador de mira e o VFX acompanharem exatamente o que o servidor
-- calcula.
--
-- Enquanto a propriedade não chegou (ou se o servidor for mais antigo), valem os DEFAULTS
-- abaixo. Um teste (tests/test_skills_and_combat_flow.lua) garante que eles nunca divergem
-- de server/scripts/default_arena/data/skills/*.lua.
--
-- Todos os valores estão em unidades do mundo; multiplique por VISUAL_SCALE para obter pixels.

local SkillRanges = {}

SkillRanges.DEFAULTS = {
    slash          = { range = 16.0, aoe = 7.0 },
    heavy_strike   = { range = 16.0, aoe = 7.0 },
    fury_reward    = { range = 24.0, aoe = 9.0, half_angle_deg = 60 },
    whirlwind_dash = { range = 40.0, aoe = 10.0 },
    blade_throw    = { range = 56.0, aoe = 8.0 },
    fireball       = { range = 64.0, aoe = 9.0 },
    quick_shot     = { range = 52.0, aoe = 4.0 },
    piercing_arrow = { range = 64.0, aoe = 0.0 },
    tactical_roll  = { range = 26.0, aoe = 0.0 },
    arrow_rain     = { range = 48.0, aoe = 16.0 },
    smite          = { range = 38.0, aoe = 4.5 },
    kinetic_pulse  = { range = 28.0, aoe = 6.0 },
    shield_bash    = { range = 14.0, aoe = 6.0 },
    earthquake_slam = { range = 28.0, aoe = 14.0 },
    magic_missile  = { range = 46.0, aoe = 0.0 },
    frost_nova     = { range = 0.0, aoe = 14.0 },
    meteor_strike  = { range = 56.0, aoe = 18.0 },
    healing_light  = { range = 36.0, aoe = 1.5 },
    sacred_ground  = { range = 24.0, aoe = 12.0 },
    divine_resurgence = { range = 0.0, aoe = 24.0 },
    aegis_barrier  = { range = 36.0, aoe = 1.5 },
    gravity_surge  = { range = 32.0, aoe = 10.0 },
    bastion_overload = { range = 0.0, aoe = 22.0 },
}

-- Metadados de habilidades (cooldown em segundos a 30 Hz e custo de mana, alinhados a data/skills/*.lua)
SkillRanges.SKILL_META = {
    slash          = { label = "Slash",     cooldown = 0.5,  mana_cost = 0  },
    heavy_strike   = { label = "Golpe",     cooldown = 0.6,  mana_cost = 0  },
    fireball       = { label = "Fireball",  cooldown = 5.0,  mana_cost = 35 },
    fury_reward    = { label = "Fúria",     cooldown = 5.0,  mana_cost = 0  },
    whirlwind_dash = { label = "Dash",      cooldown = 6.0,  mana_cost = 25 },
    blade_throw    = { label = "Lâmina",    cooldown = 14.0, mana_cost = 45 },
    shield         = { label = "Escudo",    cooldown = 10.0, mana_cost = 30 },
    quick_shot     = { label = "Tiro",       cooldown = 0.6,  mana_cost = 0  },
    piercing_arrow = { label = "Perfurante", cooldown = 6.0,  mana_cost = 25 },
    tactical_roll  = { label = "Rolamento",  cooldown = 6.0,  mana_cost = 20 },
    arrow_rain     = { label = "Chuva",      cooldown = 14.0, mana_cost = 45 },
    smite          = { label = "Punição",   cooldown = 2/3,  mana_cost = 0  },
    kinetic_pulse  = { label = "Pulso",     cooldown = 0.6,  mana_cost = 0  },
    shield_bash    = { label = "Escudo",    cooldown = 7.0,  mana_cost = 25 },
    earthquake_slam = { label = "Terramoto", cooldown = 15.0, mana_cost = 50 },
    magic_missile  = { label = "Míssil",    cooldown = 0.6,  mana_cost = 0  },
    frost_nova     = { label = "Gelo",      cooldown = 8.0,  mana_cost = 30 },
    meteor_strike  = { label = "Meteoro",   cooldown = 16.0, mana_cost = 65 },
    healing_light  = { label = "Cura",      cooldown = 6.0,  mana_cost = 35 },
    sacred_ground  = { label = "Santuário", cooldown = 9.0,  mana_cost = 40 },
    divine_resurgence = { label = "Ressurgimento", cooldown = 16.0, mana_cost = 65 },
    aegis_barrier  = { label = "Égide",     cooldown = 7.0,  mana_cost = 35 },
    gravity_surge  = { label = "Vórtice",   cooldown = 8.0,  mana_cost = 35 },
    bastion_overload = { label = "Bastião", cooldown = 15.0, mana_cost = 55 },
}

-- Modos de mira por habilidade:
--   "ground_aoe"  : drag-to-aim com direção + distância variável (0..1 do alcance)
--   "directional" : drag-to-aim apenas com direção (alcance fixo)
--   "self"        : instantânea / AoE centrada no próprio personagem (sem arrasto manual)
--   "basic"       : ataque básico (hold-to-cast no slot 1 com auto-aim)
SkillRanges.AIM_MODES = {
    -- Área no chão (direção + distância)
    arrow_rain        = "ground_aoe",
    meteor_strike     = "ground_aoe",
    sacred_ground     = "ground_aoe",
    gravity_surge     = "ground_aoe",
    earthquake_slam   = "ground_aoe",

    -- Direcional / Projétil / Dash / Suporte direcionado (apenas direção)
    piercing_arrow    = "directional",
    fireball          = "directional",
    blade_throw       = "directional",
    tactical_roll     = "directional",
    whirlwind_dash    = "directional",
    shield_bash       = "directional",
    fury_reward       = "directional",
    healing_light     = "directional",
    aegis_barrier     = "directional",

    -- Instantânea / AoE no próprio personagem (sem mira manual)
    frost_nova        = "self",
    shield            = "self",
    divine_resurgence = "self",
    bastion_overload  = "self",

    -- Ataques básicos (slot 1, hold-to-cast)
    slash             = "basic",
    heavy_strike      = "basic",
    quick_shot        = "basic",
    magic_missile     = "basic",
    smite             = "basic",
    kinetic_pulse     = "basic",
}

-- Geometria real da hitbox por habilidade, usada pelo indicador de mira
-- (drag-to-aim) para desenhar exatamente a região que o servidor atinge:
--   "point"    : linha até o ponto de impacto + círculo de AoE na ponta
--                (projéteis, zonas no chão, deslocamentos)
--   "corridor" : cápsula de raio `aoe` ao longo de todo o percurso até `range`
--                (dash/avanço que amostra inimigos no caminho: whirlwind_dash,
--                shield_bash — ver os loops `while d < skill_data.range` no servidor)
--   "strike"   : golpe corpo a corpo que só faz hit test em frações do `range`
--                declarado (ver STRIKE_OFFSETS)
--   "cone"     : setor cônico originado no jogador até `range`, com abertura
--                definida pelo ângulo publicado ou pelo dot-product mínimo em CONE_DOTS (ex.: healing_light, aegis_barrier)
SkillRanges.AIM_SHAPES = {
    slash            = "strike",
    heavy_strike     = "strike",
    fury_reward      = "cone",
    whirlwind_dash   = "corridor",
    shield_bash      = "corridor",
    healing_light    = "cone",
    aegis_barrier    = "cone",
}

-- Frações do `range` em que as skills "strike" fazem hit test no servidor
-- (espelha os test_points de server/scripts/default_arena/data/skills/*.lua;
-- o teste anti-deriva garante que não divergem de `strike_offsets` no data file).
local LEGACY_FURY_OFFSETS = { 0.2, 0.5 }
SkillRanges.STRIKE_OFFSETS = {
    slash        = { 0.25, 0.5 },
    heavy_strike = { 0.25, 0.5 },
}

-- Produto escalar mínimo (cos do semi-ângulo) para skills em cone no servidor
-- (espelha `cone_dot` de server/scripts/default_arena/data/skills/*.lua).
SkillRanges.CONE_DOTS = {
    healing_light = 0.2,
    aegis_barrier = 0.2,
}

-- Política de alvo para auto-aim (quick-tap no mobile e teclado no PC):
--   "enemy_nearest"  : inimigo vivo mais próximo dentro do alcance
--   "ally_lowest_hp" : aliado vivo com menor fração de HP dentro do alcance
--   "ally_nearest"   : aliado vivo mais próximo dentro do alcance
--   "none"           : sem auto-aim (skills self-cast ou evasivas que respeitam movimento/facing)
SkillRanges.TARGET_POLICIES = {
    -- Suporte / Aliados
    healing_light     = "ally_lowest_hp",
    sacred_ground     = "ally_lowest_hp",
    aegis_barrier     = "ally_nearest",

    -- Sem auto-aim (self-cast ou rolamento evasivo na direção do movimento)
    tactical_roll     = "none",
    frost_nova        = "none",
    shield            = "none",
    divine_resurgence = "none",
    bastion_overload  = "none",

    -- Ofensivas / Inimigo mais próximo
    slash             = "enemy_nearest",
    heavy_strike      = "enemy_nearest",
    quick_shot        = "enemy_nearest",
    magic_missile     = "enemy_nearest",
    smite             = "enemy_nearest",
    kinetic_pulse     = "enemy_nearest",
    fury_reward       = "enemy_nearest",
    whirlwind_dash    = "enemy_nearest",
    blade_throw       = "enemy_nearest",
    shield_bash       = "enemy_nearest",
    earthquake_slam   = "enemy_nearest",
    piercing_arrow    = "enemy_nearest",
    arrow_rain        = "enemy_nearest",
    fireball          = "enemy_nearest",
    meteor_strike     = "enemy_nearest",
    gravity_surge     = "enemy_nearest",
}

-- Fallback de skills por personagem apenas quando a propriedade `skills_list` ainda não chegou da rede
SkillRanges.CHARACTER_DEFAULT_SKILLS = {
    arya      = { "slash", "fury_reward", "whirlwind_dash", "blade_throw" },
    default   = { "slash" },
    warrior   = { "heavy_strike", "shield_bash", "shield", "earthquake_slam" },
    archer    = { "quick_shot", "piercing_arrow", "tactical_roll", "arrow_rain" },
    mage      = { "magic_missile", "fireball", "frost_nova", "meteor_strike" },
    cleric    = { "smite", "healing_light", "sacred_ground", "divine_resurgence" },
    enchanter = { "kinetic_pulse", "aegis_barrier", "gravity_surge", "bastion_overload" },
}

local function get_entity_str_prop(entity, key)
    if not entity then return "" end
    local val = (entity.get and entity:get(key))
        or entity[key]
        or (entity.properties and entity.properties[key])
    if val == nil then return "" end
    return tostring(val)
end

--- Resolve o nome da habilidade equipada no `slot_index` (1..4) para a entidade,
--- respeitando `skills_list` e `character_name` ativos (retorna `nil` se o slot não existir no herói).
function SkillRanges.resolve_entity_skill(entity, slot_index)
    if not entity or type(slot_index) ~= "number" or slot_index < 1 then
        return nil
    end

    local list_str = get_entity_str_prop(entity, "skills_list")
    if list_str ~= "" then
        local idx = 1
        for skill in string.gmatch(list_str, "[^,]+") do
            local trimmed = string.match(skill, "^%s*(.-)%s*$")
            if idx == slot_index then
                return (trimmed and trimmed ~= "") and string.lower(trimmed) or nil
            end
            idx = idx + 1
        end
        return nil
    end

    local char_name = string.lower(get_entity_str_prop(entity, "character_name"))
    if char_name == "" then
        char_name = "default"
    end
    local defaults = SkillRanges.CHARACTER_DEFAULT_SKILLS[char_name] or SkillRanges.CHARACTER_DEFAULT_SKILLS.default
    return defaults and defaults[slot_index] or nil
end

--- Retorna os metadados (`label`, `cooldown`, `mana_cost`) de uma habilidade.
function SkillRanges.meta(skill_name)
    if not skill_name then return nil end
    return SkillRanges.SKILL_META[string.lower(tostring(skill_name))]
end

--- Retorna o modo de mira de uma habilidade ("ground_aoe", "directional", "self", "basic").
--- Habilidades desconhecidas assumem "directional" como fallback seguro.
function SkillRanges.aim_mode(skill_name)
    if not skill_name then return nil end
    local key = string.lower(tostring(skill_name))
    return SkillRanges.AIM_MODES[key] or "directional"
end

--- Indica se a habilidade suporta drag-to-aim no touch.
function SkillRanges.supports_drag_aim(skill_name)
    local mode = SkillRanges.aim_mode(skill_name)
    return mode == "ground_aoe" or mode == "directional"
end

--- Indica se a habilidade suporta controle de distância além de direção.
function SkillRanges.supports_distance_aim(skill_name)
    return SkillRanges.aim_mode(skill_name) == "ground_aoe"
end

--- Retorna a geometria da hitbox para o indicador de mira:
--- "point" (padrão), "corridor", "strike" ou "cone".
function SkillRanges.aim_shape(skill_name)
    if not skill_name then return "point" end
    local key = string.lower(tostring(skill_name))
    -- Servidores anteriores ao cone publicam fury_reward com dois campos.
    if key == "fury_reward" and not SkillRanges.half_angle(key) then return "strike" end
    return SkillRanges.AIM_SHAPES[key] or "point"
end

--- Para skills "strike", retorna as frações do alcance em que o servidor
--- faz hit test (ordenadas). nil para demais habilidades.
function SkillRanges.strike_offsets(skill_name)
    if not skill_name then return nil end
    local key = string.lower(tostring(skill_name))
    if key == "fury_reward" and not SkillRanges.half_angle(key) then return LEGACY_FURY_OFFSETS end
    return SkillRanges.STRIKE_OFFSETS[key]
end

--- Para skills "cone", retorna o dot-product mínimo (cos do semi-ângulo).
--- nil para demais habilidades.
function SkillRanges.cone_dot(skill_name)
    if not skill_name then return nil end
    local key = string.lower(tostring(skill_name))
    return SkillRanges.CONE_DOTS[key]
end

--- Retorna a política de alvo para auto-aim ("enemy_nearest", "ally_lowest_hp", "ally_nearest", "none").
function SkillRanges.target_policy(skill_name)
    if not skill_name then return "none" end
    local key = string.lower(tostring(skill_name))
    return SkillRanges.TARGET_POLICIES[key] or "enemy_nearest"
end

local published = {}
local last_raw = nil

--- Interpreta "slash=16:7,fireball=64:9" em { slash = {range=16, aoe=7}, ... }.
--- Um terceiro campo numérico opcional é o semi-ângulo do cone em graus
--- ("fury_reward=24:9:60" -> half_angle_deg = 60). Entradas malformadas (sem "=",
--- sem ":", campos não numéricos ou negativos) são descartadas.
function SkillRanges.parse(raw)
    local result = {}
    if type(raw) ~= "string" or raw == "" then
        return result
    end
    for entry in string.gmatch(raw, "[^,]+") do
        local name, rest = string.match(entry, "^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if name and rest then
            local fields = {}
            for field in string.gmatch(rest .. ":", "([^:]*):") do
                fields[#fields + 1] = field
            end
            local range = tonumber(fields[1])
            local aoe = tonumber(fields[2])
            local half_angle = tonumber(fields[3])
            if #fields <= 3 and range and aoe and range >= 0 and aoe >= 0
                and (fields[3] == nil or (half_angle and half_angle > 0 and half_angle < 180)) then
                result[string.lower(name)] = { range = range, aoe = aoe, half_angle_deg = half_angle }
            end
        end
    end
    return result
end

--- Atualiza os valores publicados pelo servidor. Chamar a cada frame é barato: só reinterpreta
--- quando a string muda. Uma string vazia/inválida não apaga o que já era válido.
function SkillRanges.update(raw)
    if type(raw) ~= "string" or raw == last_raw then
        return
    end
    last_raw = raw
    local parsed = SkillRanges.parse(raw)
    if next(parsed) ~= nil then
        published = parsed
    end
end

--- Volta para os padrões embutidos (descarta o que o servidor publicou).
function SkillRanges.reset()
    published = {}
    last_raw = nil
end

local function lookup(skill_name)
    if not skill_name then return nil end
    local key = string.lower(tostring(skill_name))
    return published[key] or SkillRanges.DEFAULTS[key]
end

--- Alcance da habilidade em unidades do mundo (ou `fallback` se desconhecida).
function SkillRanges.range(skill_name, fallback)
    local entry = lookup(skill_name)
    return entry and entry.range or fallback
end

--- Raio da AoE da habilidade em unidades do mundo (ou `fallback` se desconhecida).
function SkillRanges.aoe(skill_name, fallback)
    local entry = lookup(skill_name)
    return entry and entry.aoe or fallback
end

--- Semi-ângulo do cone de corte em radianos (ou `nil` se a habilidade não é em leque).
function SkillRanges.half_angle(skill_name)
    local entry = lookup(skill_name)
    local deg = entry and entry.half_angle_deg
    return deg and math.rad(deg) or nil
end

--- Alcance máximo em que a habilidade pode efetivamente acertar (unidades do mundo):
--- "strike" usa a maior fração de STRIKE_OFFSETS + AoE; as demais somam a AoE
--- ao alcance (impacto de projétil, fim do corredor de dash, borda da zona).
--- Usado pelo auto-aim para não travar em alvos que a skill não alcança.
function SkillRanges.aim_reach(skill_name, fallback)
    local entry = lookup(skill_name)
    if not entry then return fallback end
    local shape = SkillRanges.aim_shape(skill_name)
    if shape == "strike" then
        local offsets = SkillRanges.strike_offsets(skill_name)
        local far = (offsets and offsets[#offsets]) or 0.5
        return entry.range * far + (entry.aoe or 0)
    elseif shape == "cone" then
        return entry.range
    end
    return entry.range + (entry.aoe or 0)
end

return SkillRanges
