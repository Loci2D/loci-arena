-- UpdaterScreen - Tela visual de Auto-Updater / Launcher (1280x720 virtual e wide mobile)
-- Exibe status de verificacao, barra de progresso de download em tempo real, validacao SHA-256
-- e acoes seguras de recuperacao/fallback em falhas de rede.

local UpdaterScreen = {}

local CARD_W, CARD_H = 720, 390
local viewport_w, viewport_h = 1280, 720
local CARD_X, CARD_Y = 0, 0
local RECTS = {}
local anim_time = 0

local fonts = {
    title = nil,
    subtitle = nil,
    body = nil,
    small = nil,
    button = nil,
}

local function ensure_fonts()
    if not (love and love.graphics and love.graphics.newFont) then return end
    if not fonts.title then
        fonts.title = love.graphics.newFont(26)
        fonts.subtitle = love.graphics.newFont(16)
        fonts.body = love.graphics.newFont(15)
        fonts.small = love.graphics.newFont(13)
        fonts.button = love.graphics.newFont(16)
    end
end

local function recompute_layout(sw, sh)
    viewport_w = tonumber(sw) or viewport_w or 1280
    viewport_h = tonumber(sh) or viewport_h or 720
    CARD_X = (viewport_w - CARD_W) / 2
    CARD_Y = (viewport_h - CARD_H) / 2

    RECTS = {
        bar = { x = CARD_X + 48, y = CARD_Y + 188, w = CARD_W - 96, h = 26 },
        btn_left = { x = CARD_X + 48, y = CARD_Y + 314, w = 296, h = 48 },
        btn_right = { x = CARD_X + CARD_W - 344, y = CARD_Y + 314, w = 296, h = 48 },
        btn_skip_small = { x = CARD_X + (CARD_W - 220) / 2, y = CARD_Y + 324, w = 220, h = 38 },
    }
end

recompute_layout(1280, 720)

function UpdaterScreen.set_viewport(sw, sh)
    if sw and sh and (sw ~= viewport_w or sh ~= viewport_h) then
        recompute_layout(sw, sh)
    end
end

function UpdaterScreen.update(dt)
    anim_time = anim_time + (tonumber(dt) or 0)
end

local function point_in_rect(px, py, r)
    return r and px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h
end

function UpdaterScreen.format_bytes(bytes)
    local b = tonumber(bytes) or 0
    if b < 1024 then
        return string.format("%d B", math.floor(b))
    elseif b < 1024 * 1024 then
        return string.format("%.1f KB", b / 1024)
    else
        return string.format("%.2f MB", b / (1024 * 1024))
    end
end

local function sanitize_notes(notes)
    if type(notes) ~= "string" then return "" end
    local clean = notes:gsub("\r", ""):gsub("\n+", " • "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #clean > 130 then
        clean = clean:sub(1, 127) .. "..."
    end
    return clean
end

function UpdaterScreen.handle_press(gx, gy, updater)
    if not gx or not gy or not updater then return false end
    local snap = updater:get_snapshot()

    if snap.state == "checking" then
        if point_in_rect(gx, gy, RECTS.btn_skip_small) then
            updater:skip_or_continue()
            return true
        end
    elseif snap.state == "error" then
        if point_in_rect(gx, gy, RECTS.btn_left) then
            updater:retry()
            return true
        elseif point_in_rect(gx, gy, RECTS.btn_right) then
            updater:skip_or_continue()
            return true
        end
    elseif snap.state == "apk_required" then
        if snap.apk_url and point_in_rect(gx, gy, RECTS.btn_left) then
            updater:open_apk_download()
            return true
        elseif point_in_rect(gx, gy, snap.apk_url and RECTS.btn_right or RECTS.btn_skip_small) then
            updater:skip_or_continue()
            return true
        end
    end
    return false
end

function UpdaterScreen.keypressed(key, updater)
    if not updater then return false end
    local snap = updater:get_snapshot()

    if snap.state == "checking" then
        if key == "escape" then
            updater:skip_or_continue()
            return true
        end
    elseif snap.state == "error" then
        if key == "return" or key == "kpenter" or key == "r" then
            updater:retry()
            return true
        elseif key == "escape" or key == "space" then
            updater:skip_or_continue()
            return true
        end
    elseif snap.state == "apk_required" then
        if (key == "return" or key == "kpenter") and snap.apk_url then
            updater:open_apk_download()
            return true
        elseif key == "escape" then
            updater:skip_or_continue()
            return true
        end
    end
    return false
end

function UpdaterScreen.draw(sw, sh, snapshot)
    UpdaterScreen.set_viewport(sw, sh)
    ensure_fonts()
    local snap = snapshot or { state = "checking", status_message = "Verificando atualizacoes...", progress = 0 }

    local prev_font = love.graphics.getFont()
    local prev_lw = love.graphics.getLineWidth and love.graphics.getLineWidth() or 1

    -- Fundo escuro da arena
    love.graphics.setColor(0.05, 0.06, 0.09, 1)
    love.graphics.rectangle("fill", 0, 0, sw, sh)

    -- Card central
    love.graphics.setColor(0.11, 0.13, 0.19, 0.98)
    love.graphics.rectangle("fill", CARD_X, CARD_Y, CARD_W, CARD_H, 12, 12)

    if snap.state == "error" then
        love.graphics.setColor(0.75, 0.28, 0.28, 0.9)
    elseif snap.state == "applying" then
        love.graphics.setColor(0.22, 0.72, 0.42, 0.9)
    else
        love.graphics.setColor(0.25, 0.42, 0.68, 0.85)
    end
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", CARD_X, CARD_Y, CARD_W, CARD_H, 12, 12)

    -- Titulo
    love.graphics.setFont(fonts.title)
    love.graphics.setColor(0.95, 0.97, 1.0, 1)
    love.graphics.printf("LOCI ARENA", CARD_X, CARD_Y + 26, CARD_W, "center")

    -- Subtitulo de versao
    love.graphics.setFont(fonts.subtitle)
    local ver_line = "Versao atual: v" .. tostring(snap.current_version or "0.0.0")
    if snap.target_version and snap.target_version ~= snap.current_version then
        love.graphics.setColor(0.45, 0.85, 1.0, 1)
        ver_line = string.format("Atualizacao disponivel: v%s  ->  v%s",
            tostring(snap.current_version or "?"),
            tostring(snap.target_version))
    else
        love.graphics.setColor(0.68, 0.75, 0.88, 1)
    end
    love.graphics.printf(ver_line, CARD_X + 36, CARD_Y + 66, CARD_W - 72, "center")

    -- Notas da versao (quando disponiveis)
    local notes_clean = sanitize_notes(snap.notes)
    if notes_clean ~= "" and snap.state ~= "error" then
        love.graphics.setFont(fonts.small)
        love.graphics.setColor(0.72, 0.78, 0.88, 0.9)
        love.graphics.printf(notes_clean, CARD_X + 48, CARD_Y + 98, CARD_W - 96, "center")
    end

    -- Mensagem principal de status
    love.graphics.setFont(fonts.body)
    if snap.state == "error" then
        love.graphics.setColor(0.98, 0.42, 0.40, 1)
    elseif snap.state == "applying" or snap.state == "up_to_date" then
        love.graphics.setColor(0.38, 0.92, 0.55, 1)
    elseif snap.state == "apk_required" then
        love.graphics.setColor(0.98, 0.82, 0.35, 1)
    else
        love.graphics.setColor(0.90, 0.94, 1.0, 1)
    end
    love.graphics.printf(tostring(snap.status_message or ""), CARD_X + 48, CARD_Y + 144, CARD_W - 96, "center")

    -- Barra de progresso
    local bar = RECTS.bar
    love.graphics.setColor(0.07, 0.09, 0.14, 1)
    love.graphics.rectangle("fill", bar.x, bar.y, bar.w, bar.h, 7, 7)

    if snap.state == "checking" or (snap.state == "downloading" and (not snap.total_bytes or snap.total_bytes <= 0)) then
        -- Barra indeterminada animada
        local seg_w = math.floor(bar.w * 0.30)
        local travel = bar.w - seg_w
        local phase = (math.sin(anim_time * 3.2) + 1) * 0.5
        local seg_x = bar.x + travel * phase
        love.graphics.setColor(0.25, 0.62, 0.98, 0.92)
        love.graphics.rectangle("fill", seg_x, bar.y + 2, seg_w, bar.h - 4, 6, 6)
    else
        local pct = math.max(0, math.min(1, tonumber(snap.progress) or 0))
        if snap.state == "verifying" or snap.state == "applying" or snap.state == "up_to_date" then
            pct = 1.0
        end
        if snap.state == "error" then
            love.graphics.setColor(0.82, 0.26, 0.26, 0.85)
            pct = math.max(pct, 1.0)
        elseif snap.state == "applying" or snap.state == "up_to_date" then
            love.graphics.setColor(0.22, 0.78, 0.44, 0.95)
        elseif snap.state == "verifying" then
            love.graphics.setColor(0.95, 0.78, 0.25, 0.95)
        else
            love.graphics.setColor(0.24, 0.65, 0.98, 0.95)
        end
        local fill_w = math.floor((bar.w - 4) * pct + 0.5)
        if fill_w > 0 then
            love.graphics.rectangle("fill", bar.x + 2, bar.y + 2, fill_w, bar.h - 4, 6, 6)
        end
    end

    love.graphics.setColor(0.32, 0.42, 0.60, 0.9)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", bar.x, bar.y, bar.w, bar.h, 7, 7)

    -- Detalhes numericos abaixo da barra (bytes / porcentagem / contador de fallback)
    love.graphics.setFont(fonts.small)
    if snap.state == "downloading" then
        love.graphics.setColor(0.75, 0.82, 0.94, 1)
        local dl_label = UpdaterScreen.format_bytes(snap.downloaded_bytes or 0)
        local progress_detail
        if snap.total_bytes and snap.total_bytes > 0 then
            local pct_num = math.floor((tonumber(snap.progress) or 0) * 100 + 0.5)
            progress_detail = string.format("%d%%  (%s / %s)", pct_num, dl_label, UpdaterScreen.format_bytes(snap.total_bytes))
        else
            progress_detail = string.format("Baixado: %s", dl_label)
        end
        love.graphics.printf(progress_detail, bar.x, bar.y + 34, bar.w, "center")
    elseif snap.state == "verifying" then
        love.graphics.setColor(0.95, 0.85, 0.45, 1)
        love.graphics.printf("Verificando assinatura SHA-256 e estrutura do pacote...", bar.x, bar.y + 34, bar.w, "center")
    elseif snap.state == "error" and snap.fallback_remaining and snap.fallback_remaining > 0 then
        love.graphics.setColor(0.78, 0.84, 0.94, 0.95)
        love.graphics.printf(
            string.format("Continuando com a versao local (v%s) em %.0fs...",
                tostring(snap.current_version or "?"),
                math.ceil(snap.fallback_remaining)),
            bar.x, bar.y + 34, bar.w, "center"
        )
    end

    -- Botoes de acao conforme o estado
    love.graphics.setFont(fonts.button)
    if snap.state == "checking" then
        local b = RECTS.btn_skip_small
        love.graphics.setColor(0.18, 0.22, 0.30, 0.92)
        love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, 7, 7)
        love.graphics.setColor(0.35, 0.42, 0.56, 0.9)
        love.graphics.rectangle("line", b.x, b.y, b.w, b.h, 7, 7)
        love.graphics.setColor(0.85, 0.90, 0.98, 1)
        love.graphics.printf("Pular (Esc)", b.x, b.y + 10, b.w, "center")
    elseif snap.state == "error" then
        local bl = RECTS.btn_left
        local br = RECTS.btn_right
        love.graphics.setColor(0.20, 0.52, 0.82, 1)
        love.graphics.rectangle("fill", bl.x, bl.y, bl.w, bl.h, 8, 8)
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.printf("TENTAR NOVAMENTE", bl.x, bl.y + 14, bl.w, "center")

        love.graphics.setColor(0.22, 0.27, 0.36, 1)
        love.graphics.rectangle("fill", br.x, br.y, br.w, br.h, 8, 8)
        love.graphics.setColor(0.92, 0.95, 1.0, 1)
        love.graphics.printf("CONTINUAR (v" .. tostring(snap.current_version or "?") .. ")", br.x, br.y + 14, br.w, "center")
    elseif snap.state == "apk_required" then
        if snap.apk_url then
            local bl = RECTS.btn_left
            local br = RECTS.btn_right
            love.graphics.setColor(0.18, 0.60, 0.36, 1)
            love.graphics.rectangle("fill", bl.x, bl.y, bl.w, bl.h, 8, 8)
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.printf("BAIXAR NOVO APK", bl.x, bl.y + 14, bl.w, "center")

            love.graphics.setColor(0.22, 0.27, 0.36, 1)
            love.graphics.rectangle("fill", br.x, br.y, br.w, br.h, 8, 8)
            love.graphics.setColor(0.92, 0.95, 1.0, 1)
            love.graphics.printf("CONTINUAR", br.x, br.y + 14, br.w, "center")
        else
            local b = RECTS.btn_skip_small
            love.graphics.setColor(0.22, 0.27, 0.36, 1)
            love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, 8, 8)
            love.graphics.setColor(1, 1, 1, 1)
            love.graphics.printf("CONTINUAR", b.x, b.y + 10, b.w, "center")
        end
    end

    if prev_font then love.graphics.setFont(prev_font) end
    love.graphics.setLineWidth(prev_lw)
    love.graphics.setColor(1, 1, 1, 1)
end

return UpdaterScreen
