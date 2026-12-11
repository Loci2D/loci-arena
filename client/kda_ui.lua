-- KDA UI para Loci Arena (estilo Valorant - centralizado)
-- Exibe Kills, Deaths e K/D Ratio de TODOS os jogadores
-- Dados sincronizados do servidor

local PlayerName = require("src.player_name")
local ok_sr, SkillRanges = pcall(require, "src.skill_ranges")
if not ok_sr or not SkillRanges then
    local ok_sr2, mod_sr = pcall(require, "skill_ranges")
    SkillRanges = ok_sr2 and mod_sr or nil
end
local ok_ac, AssetCatalog = pcall(require, "src.asset_catalog")
if not ok_ac or not AssetCatalog then
    local ok_ac2, mod_ac = pcall(require, "asset_catalog")
    AssetCatalog = ok_ac2 and mod_ac or nil
end

local kda_ui = {}

-- Configurações
local UI_WIDTH = 700
local UI_HEIGHT = 400
local PADDING = 20
local ROW_HEIGHT = 35
local COL_RANK_X = 0
local COL_PLAYER_X = 55
local COL_TEAM_X = 215
local COL_HERO_X = 310
local COL_KILLS_X = 425
local COL_DEATHS_X = 510
local COL_KD_X = 595
-- Slots internos das colunas: espaço reservado para ícones mantém
-- nomes sempre na mesma posição horizontal, com ou sem o indicador.
local SKULL_SLOT_SIZE = 16
local SKULL_CENTER_OFFSET = 11
local PLAYER_NAME_X = COL_PLAYER_X + SKULL_SLOT_SIZE + 6
local HERO_ICON_SIZE = 18
local HERO_ICON_CENTER_OFFSET = 10
local HERO_NAME_X = COL_HERO_X + HERO_ICON_SIZE + 6
local PLAYER_COL_MAX_WIDTH = COL_TEAM_X - PLAYER_NAME_X - 8
local HERO_COL_MAX_WIDTH = COL_KILLS_X - HERO_NAME_X - 8

-- Estado
local show_kda = false

-- Fontes criadas uma vez (otimização)
local font_title = nil
local font_header = nil
local font_rank = nil
local font_normal = nil
local font_footer = nil

-- Inicializar fontes
local function init_fonts()
    if not font_title then
        font_title = love.graphics.newFont(24)
        font_header = love.graphics.newFont(13)
        font_rank = love.graphics.newFont(16)
        font_normal = love.graphics.newFont(12)
        font_footer = love.graphics.newFont(12)
    end
end

-- Mostrar UI
function kda_ui.show()
    show_kda = true
end

-- Esconder UI
function kda_ui.hide()
    show_kda = false
end

-- Verificar se está visível
function kda_ui.is_visible()
    return show_kda
end

-- Alternar visibilidade (usado no touch mobile)
function kda_ui.toggle()
    show_kda = not show_kda
    return show_kda
end

-- Desenhar a UI (estilo Valorant - centralizado)
function kda_ui.draw(entities, my_entity, sw, sh)
    if not show_kda then
        return
    end

    -- Inicializar fontes na primeira chamada
    init_fonts()

    local prev_font = love.graphics.getFont()
    local prev_line_width = love.graphics.getLineWidth and love.graphics.getLineWidth() or 1

    -- Usa a resolução virtual atual do jogo (padrão 1280x720)
    sw = tonumber(sw) or 1280
    sh = tonumber(sh) or 720
    local x = (sw - UI_WIDTH) / 2
    local y = (sh - UI_HEIGHT) / 2

    -- Fundo escuro translúcido (9-slice pixel art ou retângulo fallback)
    local panel_img = AssetCatalog and AssetCatalog.hud("hud_panel_frame") or nil
    if panel_img then
        AssetCatalog.draw_9slice(panel_img, x, y, UI_WIDTH, UI_HEIGHT, 10, 10, 1, 1, 1, 0.96)
    else
        love.graphics.setColor(0.02, 0.02, 0.05, 0.98)
        love.graphics.rectangle("fill", x, y, UI_WIDTH, UI_HEIGHT, 12)

        -- Borda sutil
        love.graphics.setColor(0.2, 0.2, 0.25, 0.5)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", x, y, UI_WIDTH, UI_HEIGHT, 12)
    end

    -- Linha decorativa no topo (estilo Valorant - roxa)
    love.graphics.setColor(0.5, 0.3, 0.7, 0.9)
    love.graphics.setLineWidth(4)
    love.graphics.line(x + 15, y + 18, x + UI_WIDTH - 15, y + 18)

    -- Título "SCOREBOARD"
    love.graphics.setColor(0.95, 0.95, 1, 1)
    love.graphics.setFont(font_title)
    love.graphics.print("SCOREBOARD", x + PADDING, y + PADDING + 8)

    -- Linha separadora
    love.graphics.setColor(0.25, 0.25, 0.3, 0.6)
    love.graphics.setLineWidth(1)
    love.graphics.line(x + PADDING, y + PADDING + 55, x + UI_WIDTH - PADDING, y + PADDING + 55)

    -- Cabeçalho da tabela
    love.graphics.setFont(font_header)
    love.graphics.setColor(0.5, 0.5, 0.6, 1)
    love.graphics.print("RANK", x + PADDING + COL_RANK_X, y + PADDING + 70)
    love.graphics.print("PLAYER", x + PADDING + PLAYER_NAME_X, y + PADDING + 70)
    love.graphics.print("TEAM", x + PADDING + COL_TEAM_X, y + PADDING + 70)
    love.graphics.print("HERO", x + PADDING + HERO_NAME_X, y + PADDING + 70)
    love.graphics.print("KILLS", x + PADDING + COL_KILLS_X, y + PADDING + 70)
    love.graphics.print("DEATHS", x + PADDING + COL_DEATHS_X, y + PADDING + 70)
    love.graphics.print("K/D", x + PADDING + COL_KD_X, y + PADDING + 70)

    -- Ordenar jogadores por ranking: Kills > Deaths <
    -- Entidades não-jogador (projéteis físicos, props, NPCs) não entram no placar.
    local sorted_entities = {}
    for i, ent in ipairs(entities) do
        local et = ent.entity_type
            or (ent.get and ent:get("entity_type"))
            or (ent.properties and ent.properties["entity_type"])
        local lt = et ~= nil and string.lower(tostring(et)) or nil
        local is_non_player = lt == "projectile" or lt == "npc"
        if not is_non_player then
            table.insert(sorted_entities, ent)
        end
    end

    table.sort(sorted_entities, function(a, b)
        local kills_a = tonumber(a.kills or (a.properties and a.properties["kills"]) or 0) or 0
        local kills_b = tonumber(b.kills or (b.properties and b.properties["kills"]) or 0) or 0
        local deaths_a = tonumber(a.deaths or (a.properties and a.properties["deaths"]) or 0) or 0
        local deaths_b = tonumber(b.deaths or (b.properties and b.properties["deaths"]) or 0) or 0

        -- Primeiro critério: mais kills
        if kills_a ~= kills_b then
            return kills_a > kills_b
        end
        -- Segundo critério: menos deaths
        return deaths_a < deaths_b
    end)

    -- Linhas de dados dos jogadores
    local row_y = y + PADDING + 105
    local banner_victory = AssetCatalog and AssetCatalog.hud("banner_victory") or nil
    local dead_skull = AssetCatalog and AssetCatalog.status_badge("dead_skull") or nil

    for rank, ent in ipairs(sorted_entities) do
        if row_y > y + UI_HEIGHT - 40 then
            break
        end

        local is_me = my_entity and ent.id == my_entity.id
        local kills = tonumber(ent.kills or (ent.properties and ent.properties["kills"]) or 0) or 0
        local deaths = tonumber(ent.deaths or (ent.properties and ent.properties["deaths"]) or 0) or 0
        local kd_ratio = deaths > 0 and (kills / deaths) or kills
        local raw_team = (ent.get and ent:get("team")) or ent.team or (ent.properties and ent.properties["team"])
        local team_key = raw_team ~= nil and tostring(raw_team) or "?"
        local raw_hero = (ent.get and ent:get("character_name", "Unknown")) or ent.character_name or (ent.properties and ent.properties["character_name"]) or "Unknown"
        local hero_lower = string.lower(tostring(raw_hero))
        local hero = string.upper(tostring(raw_hero))
        local raw_dead = ent.is_dead or (ent.get and ent:get("is_dead")) or (ent.properties and ent.properties["is_dead"])
        local is_dead = (raw_dead == true or raw_dead == "true")

        if rank == 1 and is_me and kills > 0 and banner_victory then
            AssetCatalog.draw_centered(banner_victory, x + UI_WIDTH - 102, y + 40, 160, 42, 0, 1, 1, 1, 0.95)
        end

        -- Highlight para o jogador atual (estilo Valorant), contido na própria linha
        if is_me then
            love.graphics.setColor(0.1, 0.2, 0.3, 0.8)
            love.graphics.rectangle("fill", x + PADDING - 8, row_y + 2, UI_WIDTH - PADDING * 2 + 16, ROW_HEIGHT - 4, 6)
        end

        -- Rank
        love.graphics.setColor(0.7, 0.7, 0.8, 1)
        love.graphics.setFont(font_rank)
        love.graphics.print(tostring(rank) .. ".", x + PADDING + COL_RANK_X, row_y)

        -- Jogador (+ caveira se morto). O slot do indicador é sempre
        -- reservado, então o nome começa na mesma posição em todas as linhas.
        if is_dead and dead_skull then
            AssetCatalog.draw_centered(dead_skull, x + PADDING + COL_PLAYER_X + SKULL_CENTER_OFFSET, row_y + 7, SKULL_SLOT_SIZE, SKULL_SLOT_SIZE, 0, 1, 1, 1, 0.95)
        end
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.setFont(font_normal)
        local label = PlayerName.truncate_to_width(PlayerName.resolve(ent), font_normal, math.max(40, PLAYER_COL_MAX_WIDTH))
        love.graphics.print(label, x + PADDING + PLAYER_NAME_X, row_y)

        -- Time (azul/vermelho) — cast_property_value converte "1"/"2" para número
        local team_label = team_key
        if team_key == "1" then
            love.graphics.setColor(0.4, 0.6, 1.0, 1)
            team_label = "AZUL"
        elseif team_key == "2" then
            love.graphics.setColor(1.0, 0.4, 0.4, 1)
            team_label = "VERMELHO"
        else
            love.graphics.setColor(0.5, 0.5, 0.5, 1)
        end
        love.graphics.print(team_label, x + PADDING + COL_TEAM_X, row_y)

        -- Herói (+ ícone do slot 1). O slot do ícone é sempre reservado,
        -- mantendo nome e recuo idênticos em todas as linhas.
        local hero_icon = nil
        if AssetCatalog and SkillRanges and SkillRanges.CHARACTER_DEFAULT_SKILLS then
            local skills = SkillRanges.CHARACTER_DEFAULT_SKILLS[hero_lower]
            if skills and skills[1] then
                hero_icon = AssetCatalog.skill_icon(skills[1])
            end
        end
        if hero_icon then
            AssetCatalog.draw_centered(hero_icon, x + PADDING + COL_HERO_X + HERO_ICON_CENTER_OFFSET, row_y + 7, HERO_ICON_SIZE, HERO_ICON_SIZE, 0, 1, 1, 1, 1)
        end
        love.graphics.setColor(0.9, 0.9, 0.9, 1)
        love.graphics.print(PlayerName.truncate_to_width(hero, font_normal, math.max(30, HERO_COL_MAX_WIDTH)), x + PADDING + HERO_NAME_X, row_y)

        -- Kills (verde neon)
        love.graphics.setColor(0.0, 0.95, 0.5, 1)
        love.graphics.print(tostring(kills), x + PADDING + COL_KILLS_X, row_y)

        -- Deaths (vermelho neon)
        love.graphics.setColor(0.95, 0.35, 0.35, 1)
        love.graphics.print(tostring(deaths), x + PADDING + COL_DEATHS_X, row_y)

        -- K/D Ratio (amarelo/branco)
        love.graphics.setColor(1, 1, 0.7, 1)
        love.graphics.print(string.format("%.2f", kd_ratio), x + PADDING + COL_KD_X, row_y)

        row_y = row_y + ROW_HEIGHT
    end

    -- Footer com instruções
    love.graphics.setColor(0.4, 0.4, 0.5, 1)
    love.graphics.setFont(font_footer)
    love.graphics.print("Hold TAB or tap [KDA] to close", x + PADDING, y + UI_HEIGHT - 25)

    -- Restaura estado gráfico para não afetar overlays seguintes
    if prev_font then
        love.graphics.setFont(prev_font)
    end
    love.graphics.setLineWidth(prev_line_width)
    love.graphics.setColor(1, 1, 1, 1)
end

return kda_ui
