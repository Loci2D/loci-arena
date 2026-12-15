-- Virtual Joystick System - Sistema de controles virtuais simplificado
local VirtualJoystick = {}
local push = nil
local ok_ac, AssetCatalog = pcall(require, "src.asset_catalog")
if not ok_ac or not AssetCatalog then
    local ok_ac2, mod_ac = pcall(require, "asset_catalog")
    AssetCatalog = ok_ac2 and mod_ac or nil
end

function VirtualJoystick.set_push(push_module)
    push = push_module
end

-- Configurações dos botões de habilidade (layout estilo MOBA, ancorado pela borda direita/inferior)
local SKILL_BUTTON_CONFIGS = {
    {
        skill_id = 1,
        right_offset = 128,    -- 1280 * (1 - 0.90)
        bottom_offset = 108,   -- 720 * (1 - 0.85) (botão principal)
        radius = 75,
        color_bg = {0.4, 0.2, 0.2, 0.6},
        color_pressed = {0.8, 0.3, 0.3, 0.9},
        support_aiming = false,  -- Botão 1: quick cast
        hold_to_cast = true      -- Manter pressionado = ataque contínuo até o release
    },
    {
        skill_id = 2,
        right_offset = 320,    -- 1280 * (1 - 0.75) (À esquerda do botão 1)
        bottom_offset = 108,   -- 720 * (1 - 0.85)
        radius = 50,
        color_bg = {0.2, 0.4, 0.6, 0.6},
        color_pressed = {0.3, 0.7, 0.9, 0.9},
        support_aiming = false  -- Botão 2: apenas quick cast
    },
    {
        skill_id = 3,
        right_offset = 256,    -- 1280 * (1 - 0.80) (Diagonal acima-esquerda)
        bottom_offset = 230.4, -- 720 * (1 - 0.68)
        radius = 50,
        color_bg = {0.6, 0.2, 0.6, 0.6},
        color_pressed = {0.9, 0.3, 0.9, 0.9},
        support_aiming = true   -- Botão 3: suporta drag-to-aim
    },
    {
        skill_id = 4,
        right_offset = 128,    -- Acima do botão 1
        bottom_offset = 288,   -- 720 * (1 - 0.60)
        radius = 50,
        color_bg = {0.6, 0.6, 0.2, 0.6},
        color_pressed = {0.9, 0.9, 0.3, 0.9},
        support_aiming = true   -- Botão 4: suporta drag-to-aim
    }
}

-- Configurações do joystick de movimento
local MOVE_JOYSTICK_CONFIG = {
    radius = 75,
    color_bg = {1.0, 1.0, 1.0, 0.5},
    color_handle = {1.0, 1.0, 1.0, 0.8},
    dynamic = true
}

-- Classe base para controles
local Control = {}
Control.__index = Control

function Control.new(config)
    local self = setmetatable({}, Control)
    self.config = config
    self.active = false
    self.touch_id = nil
    self.center_x = 0
    self.center_y = 0
    self.last_action_time = nil
    self.action_cooldown = 0.5
    return self
end

function Control:update_pos(w, h, safe_insets)
    local safe_r = (safe_insets and safe_insets.right) or 0
    local safe_b = (safe_insets and safe_insets.bottom) or 0
    if self.config.right_offset and self.config.bottom_offset then
        self.center_x = w - safe_r - self.config.right_offset
        self.center_y = h - safe_b - self.config.bottom_offset
    elseif self.config.x_ratio then
        self.center_x = w * self.config.x_ratio
        self.center_y = h * self.config.y_ratio
    end
end

function Control:hit_test(x, y)
    local dist = math.sqrt((x - self.center_x)^2 + (y - self.center_y)^2)
    return dist <= (self.config.radius or self.config.touch_radius)
end

function Control:can_trigger_action(t)
    if self.last_action_time == nil then
        return true
    end
    return (t - self.last_action_time) >= self.action_cooldown
end

function Control:trigger_action(t)
    self.last_action_time = t
end

-- Joystick de movimento
local Joystick = {}
setmetatable(Joystick, {__index = Control})
Joystick.__index = Joystick

function Joystick.new(config)
    local self = Control.new(config)
    setmetatable(self, Joystick)
    self.handle_x = 0
    self.handle_y = 0
    self.dx = 0
    self.dy = 0
    self.dynamic = config.dynamic
    return self
end

function Joystick:update_pos(w, h, safe_insets)
    local safe_l = (safe_insets and safe_insets.left) or 0
    local safe_b = (safe_insets and safe_insets.bottom) or 0
    self.center_x = safe_l + 140
    self.center_y = h - safe_b - 140
end

function Joystick:handle_press(x, y, touch_id, w, h, safe_insets)
    if self.dynamic then
        if x < w/2 and y > h/2 then
            local safe_l = (safe_insets and safe_insets.left) or 0
            local safe_b = (safe_insets and safe_insets.bottom) or 0
            local margin = self.config.radius or 20
            local cx = (safe_l > 0) and math.max(safe_l + margin, x) or x
            local cy = (safe_b > 0) and math.min(h - safe_b - margin, y) or y
            self.active = true
            self.touch_id = touch_id
            self.center_x, self.center_y = cx, cy
            self.handle_x, self.handle_y = cx, cy
            self:update_vector()
            return true
        end
    else
        if self:hit_test(x, y) then
            self.active = true
            self.touch_id = touch_id
            self.handle_x, self.handle_y = x, y
            self:update_vector()
            return true
        end
    end
    return false
end

function Joystick:handle_move(x, y, touch_id)
    if self.active and self.touch_id == touch_id then
        self.handle_x, self.handle_y = x, y
        self:update_vector()
        return true
    end
    return false
end

function Joystick:handle_release(touch_id)
    if self.active and self.touch_id == touch_id then
        self.active = false
        self.touch_id = nil
        self.dx, self.dy = 0, 0
        return true
    end
    return false
end

function Joystick:update_vector()
    local dx, dy = self.handle_x - self.center_x, self.handle_y - self.center_y
    local dist = math.sqrt(dx*dx + dy*dy)
    if dist > self.config.radius then
        local angle = math.atan2(dy, dx)
        self.handle_x = self.center_x + math.cos(angle) * self.config.radius
        self.handle_y = self.center_y + math.sin(angle) * self.config.radius
        dx, dy = self.handle_x - self.center_x, self.handle_y - self.center_y
        dist = self.config.radius
    end
    self.dx, self.dy = dist > 0 and dx/self.config.radius or 0, dist > 0 and dy/self.config.radius or 0
end

function Joystick:get_vector()
    return self.dx, self.dy
end

function Joystick:draw()
    if self.dynamic and not self.active then return end
    local base_img = AssetCatalog and AssetCatalog.hud("joystick_base_ring") or nil
    local knob_img = AssetCatalog and AssetCatalog.hud("joystick_knob") or nil
    if base_img and knob_img then
        local r = self.config.radius
        AssetCatalog.draw_centered(base_img, self.center_x, self.center_y, r * 2.15, r * 2.15, 0, 1, 1, 1, 0.85)
        if self.active and (math.abs(self.dx) > 0.1 or math.abs(self.dy) > 0.1) then
            love.graphics.setColor(0.35, 0.88, 1.0, 0.7)
            love.graphics.line(self.center_x, self.center_y, self.handle_x, self.handle_y)
        end
        AssetCatalog.draw_centered(knob_img, self.handle_x, self.handle_y, r * 0.92, r * 0.92, 0, 1, 1, 1, 0.95)
        love.graphics.setColor(1, 1, 1, 1)
        return
    end
    love.graphics.setColor(self.config.color_bg)
    love.graphics.circle("fill", self.center_x, self.center_y, self.config.radius)
    love.graphics.setColor(1, 1, 1, 0.3)
    love.graphics.circle("line", self.center_x, self.center_y, self.config.radius)
    love.graphics.setColor(self.config.color_handle)
    love.graphics.circle("fill", self.handle_x, self.handle_y, self.config.radius * 0.4)
    if self.active and (math.abs(self.dx) > 0.1 or math.abs(self.dy) > 0.1) then
        love.graphics.setColor(1, 1, 1, 0.8)
        love.graphics.line(self.center_x, self.center_y, self.handle_x, self.handle_y)
    end
end

-- Botão de ação
local ActionButton = {}
setmetatable(ActionButton, {__index = Control})
ActionButton.__index = ActionButton

function ActionButton.new(config)
    local self = Control.new(config)
    setmetatable(self, ActionButton)
    -- Campos para drag-to-aim
    self.support_aiming = (config.support_aiming == true) -- Dinâmico via sync_skill_slot; mantém config como padrão
    self.aim_mode = nil
    self.is_aiming = false
    self.drag_start_x = 0
    self.drag_start_y = 0
    self.aim_dx = 0
    self.aim_dy = 0
    self.aim_distance = 1.0 -- Fração 0.0..1.0 do alcance máximo (usada em skills ground_aoe)
    self.aim_deadzone = 15 -- Pixels de deadzone para considerar arrasto
    self.passed_deadzone = false -- Flag para saber se o toque passou da deadzone
    self.is_cancelled = false -- Flag para indicar que o aiming foi cancelado
    self.cancel_deadzone = (config.radius or 50) * 0.75 -- Pixels de deadzone para cancelamento (arrastar de volta para o botão)
    self.aim_max_radius = 120 -- Pixels virtuais de arrasto para atingir 100% do alcance
    -- Sincronização com cooldown real e metadados da skill equipada
    self.enabled = true
    self.skill_name = nil
    self.skill_label = nil
    self.cooldown_remaining = 0
    self.cooldown_duration = 0
    self.locked_reason = nil
    self.buff_remaining = 0 -- segundos restantes de buff temporário (ex.: Fúria da Arya)
    return self
end

function ActionButton:can_trigger_action(t)
    if not self.enabled then
        return false
    end
    if self.locked_reason ~= nil and self.locked_reason ~= "" then
        return false
    end
    if self.cooldown_remaining and self.cooldown_remaining > 0 then
        return false
    end
    if self.last_action_time == nil then
        return true
    end
    return (t - self.last_action_time) >= self.action_cooldown
end

function ActionButton:handle_press(x, y, touch_id)
    if self:hit_test(x, y) then
        if not self.enabled then
            return true
        end
        self.active = true
        self.touch_id = touch_id
        -- Registrar posição inicial para drag-to-aim
        self.drag_start_x = x
        self.drag_start_y = y
        self.is_aiming = false
        self.aim_dx = 0
        self.aim_dy = 0
        self.aim_distance = 1.0
        self.passed_deadzone = false
        self.is_cancelled = false
        return true
    end
    return false
end

function ActionButton:handle_move(x, y, touch_id)
    if self.active and self.touch_id == touch_id then
        if not self.enabled or (self.cooldown_remaining and self.cooldown_remaining > 0) or (self.locked_reason and self.locked_reason ~= "") then
            self.is_aiming = false
            self.is_cancelled = false
            self.aim_dx = 0
            self.aim_dy = 0
            self.aim_distance = 1.0
            return true
        end
        -- Apenas botões com support_aiming ativado usam drag-to-aim
        if self.support_aiming then
            -- Calcular deslocamento desde o início do toque
            local dx = x - self.drag_start_x
            local dy = y - self.drag_start_y
            local dist = math.sqrt(dx * dx + dy * dy)

            -- Calcular distância até o centro do botão (onde fica o número da habilidade)
            local cdx = x - self.center_x
            local cdy = y - self.center_y
            local dist_center = math.sqrt(cdx * cdx + cdy * cdy)

            -- Só entra em modo drag-to-aim quando o dedo sair da zona do botão (>= cancel_deadzone),
            -- evitando que micro-deslizes entre aim_deadzone e cancel_deadzone cancelem o quick-tap.
            if not self.passed_deadzone and dist >= self.cancel_deadzone and dist_center >= self.cancel_deadzone then
                self.passed_deadzone = true
            end

            -- Atualizar vetor de mira sempre que houver deslocamento
            if dist > 0.001 then
                local angle = math.atan2(dy, dx)
                self.aim_dx = math.cos(angle)
                self.aim_dy = math.sin(angle)
            end

            if self.passed_deadzone then
                -- Se já passou da deadzone e agora o toque voltou para a deadzone do botão (ao redor do centro) ou do toque inicial, cancela
                if dist_center < self.cancel_deadzone or dist < self.cancel_deadzone then
                    self.is_cancelled = true
                    self.is_aiming = false
                    self.aim_distance = 1.0
                else
                    self.is_cancelled = false
                    self.is_aiming = true
                    if self.aim_mode == "ground_aoe" then
                        local span = math.max(1, (self.aim_max_radius or 120) - self.cancel_deadzone)
                        self.aim_distance = math.max(0.0, math.min(1.0, (dist - self.cancel_deadzone) / span))
                    else
                        self.aim_distance = 1.0
                    end
                end
            else
                self.is_aiming = false
                self.is_cancelled = false
                self.aim_dx = 0
                self.aim_dy = 0
                self.aim_distance = 1.0
            end
        else
            -- Comportamento original para botões sem aiming: cancela se sair do raio.
            -- Exceção: botões hold_to_cast (ataque básico) permanecem ativos até o release,
            -- permitindo ataque contínuo mesmo com o dedo arrastando para fora do botão.
            if not self.config.hold_to_cast and not self:hit_test(x, y) then
                self.active = false
                self.touch_id = nil
            end
        end
        return true
    end
    return false
end

-- Verifica se o toque ainda está na deadzone (para quick tap imediato)
function ActionButton:is_in_deadzone()
    return not self.passed_deadzone
end

function ActionButton:handle_release(touch_id)
    if self.active and self.touch_id == touch_id then
        local was_aiming = self.is_aiming
        local aim_dx = self.aim_dx
        local aim_dy = self.aim_dy
        local is_cancelled = self.is_cancelled
        local aim_distance = self.aim_distance or 1.0

        self.active = false
        self.touch_id = nil
        self.is_aiming = false
        self.aim_dx = 0
        self.aim_dy = 0
        self.aim_distance = 1.0
        self.is_cancelled = false
        self.passed_deadzone = false

        -- Retorna true para indicar release, com informações de aiming, cancelamento e distância
        -- Botões sem support_aiming sempre retornam was_aiming = false (quick cast)
        return true, was_aiming, aim_dx, aim_dy, is_cancelled, aim_distance
    end
    return false, false, 0, 0, false, 1.0
end

function ActionButton:draw()
    local is_on_cd = (self.cooldown_remaining and self.cooldown_remaining > 0)
    local is_locked = (self.locked_reason ~= nil and self.locked_reason ~= "")
    local r = self.config.radius
    local frame_img = AssetCatalog and AssetCatalog.hud(self.config.skill_id == 4 and "skill_btn_ultimate" or "skill_btn_normal") or nil
    local icon_img = (AssetCatalog and self.skill_name) and AssetCatalog.skill_icon(self.skill_name) or nil
    local lock_img = AssetCatalog and AssetCatalog.hud("skill_btn_locked") or nil

    if frame_img or icon_img then
        -- Fundo escuro circular para contraste do ícone contra a arena
        love.graphics.setColor(0.06, 0.08, 0.12, self.enabled and 0.75 or 0.40)
        love.graphics.circle("fill", self.center_x, self.center_y, r * 0.92)

        if icon_img then
            local icon_sz = r * 1.28 * (self.active and 1.06 or 1.0)
            local ir, ig, ib, ia = 1, 1, 1, 1
            if not self.enabled then
                ir, ig, ib, ia = 0.25, 0.25, 0.30, 0.45
            elseif self.is_cancelled then
                ir, ig, ib, ia = 1.0, 0.35, 0.35, 0.95
            elseif self.is_aiming then
                ir, ig, ib, ia = 1.0, 0.98, 0.82, 1.0
            elseif is_on_cd or is_locked then
                ir, ig, ib, ia = 0.45, 0.45, 0.55, 0.75
            end
            AssetCatalog.draw_centered(icon_img, self.center_x, self.center_y, icon_sz, icon_sz, 0, ir, ig, ib, ia)
        end

        -- Overlay radial de progresso de cooldown real
        if self.enabled and is_on_cd and love.graphics.arc then
            local dur = (self.cooldown_duration and self.cooldown_duration > 0) and self.cooldown_duration or self.action_cooldown
            local ratio = (dur and dur > 0) and math.max(0, math.min(1, self.cooldown_remaining / dur)) or 1
            love.graphics.setColor(0.05, 0.05, 0.08, 0.65)
            love.graphics.arc("fill", self.center_x, self.center_y, r * 0.92, -math.pi / 2, -math.pi / 2 + 2 * math.pi * ratio)
        end

        if frame_img then
            local fr, fg, fb, fa = 1, 1, 1, 0.95
            if not self.enabled then
                fr, fg, fb, fa = 0.45, 0.45, 0.50, 0.45
            elseif self.is_cancelled then
                fr, fg, fb, fa = 1.0, 0.35, 0.35, 1.0
            elseif self.is_aiming then
                fr, fg, fb, fa = 1.0, 0.95, 0.65, 1.0
            elseif is_on_cd or is_locked then
                fr, fg, fb, fa = 0.65, 0.65, 0.72, 0.75
            end
            AssetCatalog.draw_centered(frame_img, self.center_x, self.center_y, r * 2.16, r * 2.16, 0, fr, fg, fb, fa)
        else
            love.graphics.setColor(1, 1, 1, self.enabled and 0.6 or 0.3)
            love.graphics.circle("line", self.center_x, self.center_y, r)
        end

        local font = love.graphics.getFont()
        local fh = font and font:getHeight() or 14
        if not self.enabled then
            love.graphics.setColor(0.55, 0.55, 0.65, 0.6)
            local label = "-"
            local tw = font and font:getWidth(label) or 8
            love.graphics.print(label, self.center_x - tw / 2, self.center_y - fh / 2)
        elseif is_on_cd then
            local cd_text = string.format("%.1fs", self.cooldown_remaining)
            local tw_cd = font and font:getWidth(cd_text) or 24
            love.graphics.setColor(0, 0, 0, 0.85)
            love.graphics.print(cd_text, self.center_x - tw_cd / 2 + 1, self.center_y - fh / 2 + 1)
            love.graphics.setColor(0.98, 0.88, 0.40, 1.0)
            love.graphics.print(cd_text, self.center_x - tw_cd / 2, self.center_y - fh / 2)
        elseif is_locked then
            if lock_img then
                AssetCatalog.draw_centered(lock_img, self.center_x, self.center_y - 6, r * 0.70, r * 0.70, 0, 1, 1, 1, 0.95)
            end
            local tw_lock = font and font:getWidth(self.locked_reason) or 28
            love.graphics.setColor(0, 0, 0, 0.85)
            love.graphics.print(self.locked_reason, self.center_x - tw_lock / 2 + 1, self.center_y + r * 0.25 + 1)
            love.graphics.setColor(0.95, 0.60, 0.60, 1.0)
            love.graphics.print(self.locked_reason, self.center_x - tw_lock / 2, self.center_y + r * 0.25)
        elseif icon_img then
            local slot_txt = tostring(self.config.skill_id or 1)
            local px = self.center_x + r * 0.56
            local py = self.center_y + r * 0.54
            love.graphics.setColor(0.06, 0.08, 0.14, 0.88)
            love.graphics.circle("fill", px, py, 10)
            love.graphics.setColor(0.92, 0.94, 1.0, 0.95)
            local tw = font and font:getWidth(slot_txt) or 8
            love.graphics.print(slot_txt, px - tw / 2, py - fh / 2)
        else
            love.graphics.setColor(1, 1, 1, 0.9)
            local label = tostring(self.config.skill_id or 1)
            local tw = font and font:getWidth(label) or 8
            love.graphics.print(label, self.center_x - tw / 2, self.center_y - fh / 2)
        end
        love.graphics.setColor(1, 1, 1, 1)
    else
        -- Cor do botão: desabilitado, cancelado, aiming, em cooldown/bloqueado ou normal
        if not self.enabled then
            love.graphics.setColor(0.12, 0.12, 0.16, 0.35)
        elseif self.is_cancelled then
            love.graphics.setColor(0.8, 0.2, 0.2, 0.95) -- Vermelho quando cancelado
        elseif self.is_aiming then
            love.graphics.setColor(0.9, 0.9, 0.9, 0.95) -- Branco brilhante quando aiming
        elseif is_on_cd or is_locked then
            love.graphics.setColor(0.18, 0.18, 0.24, 0.75)
        else
            love.graphics.setColor(self.active and self.config.color_pressed or self.config.color_bg)
        end
        love.graphics.circle("fill", self.center_x, self.center_y, r)

        -- Overlay radial de progresso de cooldown real
        if self.enabled and is_on_cd then
            local dur = (self.cooldown_duration and self.cooldown_duration > 0) and self.cooldown_duration or self.action_cooldown
            local ratio = (dur and dur > 0) and math.max(0, math.min(1, self.cooldown_remaining / dur)) or 1
            if love.graphics.arc then
                love.graphics.setColor(0.05, 0.05, 0.08, 0.65)
                love.graphics.arc("fill", self.center_x, self.center_y, r, -math.pi / 2, -math.pi / 2 + 2 * math.pi * ratio)
            end
        end

        if not self.enabled then
            love.graphics.setColor(0.4, 0.4, 0.45, 0.3)
        elseif is_on_cd then
            love.graphics.setColor(0.95, 0.85, 0.35, 0.85)
        else
            love.graphics.setColor(1, 1, 1, 0.5)
        end
        love.graphics.circle("line", self.center_x, self.center_y, r)

        -- Desenhar o rótulo/número da habilidade e o contador de cooldown real
        local font = love.graphics.getFont()
        local fh = font:getHeight()
        if not self.enabled then
            love.graphics.setColor(0.55, 0.55, 0.65, 0.5)
            local label = "-"
            local tw = font:getWidth(label)
            love.graphics.print(label, self.center_x - tw / 2, self.center_y - fh / 2)
        elseif is_on_cd then
            local top_label = self.skill_label or tostring(self.config.skill_id or 1)
            love.graphics.setColor(1, 1, 1, 0.55)
            local tw_top = font:getWidth(top_label)
            love.graphics.print(top_label, self.center_x - tw_top / 2, self.center_y - fh - 1)

            local cd_text = string.format("%.1fs", self.cooldown_remaining)
            love.graphics.setColor(0.95, 0.85, 0.4, 1.0)
            local tw_cd = font:getWidth(cd_text)
            love.graphics.print(cd_text, self.center_x - tw_cd / 2, self.center_y + 1)
        elseif is_locked then
            local top_label = self.skill_label or tostring(self.config.skill_id or 1)
            love.graphics.setColor(1, 1, 1, 0.55)
            local tw_top = font:getWidth(top_label)
            love.graphics.print(top_label, self.center_x - tw_top / 2, self.center_y - fh - 1)

            love.graphics.setColor(0.85, 0.55, 0.55, 0.95)
            local tw_lock = font:getWidth(self.locked_reason)
            love.graphics.print(self.locked_reason, self.center_x - tw_lock / 2, self.center_y + 1)
        else
            love.graphics.setColor(1, 1, 1, 0.9)
            local label = tostring(self.config.skill_id or 1)
            local tw = font:getWidth(label)
            love.graphics.print(label, self.center_x - tw / 2, self.center_y - fh / 2)
        end
    end

    -- Timer regressivo de buff temporário (ex.: Fúria da Arya) em pílula no topo do botão
    if self.buff_remaining and self.buff_remaining > 0 then
        local font = love.graphics.getFont()
        local fh = font and font:getHeight() or 14
        local btxt = string.format("%.1fs", self.buff_remaining)
        local bw = (font and font:getWidth(btxt) or 20) + 12
        local bh = fh + 4
        local bx = self.center_x - bw / 2
        local by = self.center_y - (self.config.radius or 50) - bh * 0.45
        love.graphics.setColor(0.14, 0.08, 0.02, 0.92)
        love.graphics.rectangle("fill", bx, by, bw, bh, 5, 5)
        love.graphics.setColor(1.0, 0.78, 0.25, 0.98)
        love.graphics.setLineWidth(1.5)
        love.graphics.rectangle("line", bx, by, bw, bh, 5, 5)
        love.graphics.setLineWidth(1)
        love.graphics.setColor(1.0, 0.90, 0.45, 1.0)
        love.graphics.print(btxt, bx + 6, by + 2)
    end

    -- Indicador visual de arrasto (quando aiming)
    if self.is_aiming then
        local aim_length = 60
        if self.aim_mode == "ground_aoe" then
            aim_length = 20 + 40 * (self.aim_distance or 1.0)
        end
        local end_x = self.center_x + self.aim_dx * aim_length
        local end_y = self.center_y + self.aim_dy * aim_length

        -- Linha de direção
        love.graphics.setColor(1.0, 1.0, 0.3, 0.9)
        love.graphics.setLineWidth(4)
        love.graphics.line(self.center_x, self.center_y, end_x, end_y)

        -- Ponta da seta
        local arrow_size = 12
        local angle = math.atan2(self.aim_dy, self.aim_dx)
        love.graphics.polygon("fill",
            end_x,
            end_y,
            end_x - math.cos(angle - 0.5) * arrow_size,
            end_y - math.sin(angle - 0.5) * arrow_size,
            end_x - math.cos(angle + 0.5) * arrow_size,
            end_y - math.sin(angle + 0.5) * arrow_size
        )
        love.graphics.setLineWidth(1)
    end

    -- Indicador de cancelamento (X vermelho)
    if self.is_cancelled then
        love.graphics.setColor(1.0, 0.2, 0.2, 0.9)
        love.graphics.setLineWidth(4)
        local cross_size = self.config.radius * 0.4
        love.graphics.line(
            self.center_x - cross_size, self.center_y - cross_size,
            self.center_x + cross_size, self.center_y + cross_size
        )
        love.graphics.line(
            self.center_x + cross_size, self.center_y - cross_size,
            self.center_x - cross_size, self.center_y + cross_size
        )
        love.graphics.setLineWidth(1)
    end
end

-- Sistema principal
local move_joystick = Joystick.new(MOVE_JOYSTICK_CONFIG)
local skill_buttons = {}
for i, cfg in ipairs(SKILL_BUTTON_CONFIGS) do
    skill_buttons[i] = ActionButton.new(cfg)
end
local MOUSE_ID = -1

-- Dimensões virtuais do jogo e margens de safe area
local game_w, game_h = 1280, 720
local safe_insets = { left = 0, top = 0, right = 0, bottom = 0 }

-- Barra superior compacta de paridade touch (KDA, Trocar Herói, Som/Mudo, Sair)
local hud_state = {
    audio_enabled = true,
    kda_visible = false,
    safe_top = 14,
}
local hud_events = nil

local HUD_BUTTON_SPECS = {
    { id = "kda",         label = "KDA",   w = 72, h = 34 },
    { id = "swap_hero",   label = "Heroi", w = 78, h = 34 },
    { id = "toggle_mute", label = "Som",   w = 72, h = 34 },
    { id = "disconnect",  label = "Sair",  w = 72, h = 34 },
}

local function get_hud_buttons()
    local gap = 10
    local total_w = 0
    for i, spec in ipairs(HUD_BUTTON_SPECS) do
        total_w = total_w + spec.w + (i > 1 and gap or 0)
    end
    local start_x = (game_w - total_w) / 2
    local y = hud_state.safe_top or 14
    local buttons = {}
    local cur_x = start_x
    for _, spec in ipairs(HUD_BUTTON_SPECS) do
        local label = spec.label
        if spec.id == "toggle_mute" then
            label = hud_state.audio_enabled and "Som" or "Mudo"
        end
        table.insert(buttons, {
            id = spec.id,
            label = label,
            x = cur_x,
            y = y,
            w = spec.w,
            h = spec.h,
            active = (spec.id == "kda" and hud_state.kda_visible) or (spec.id == "toggle_mute" and not hud_state.audio_enabled),
        })
        cur_x = cur_x + spec.w + gap
    end
    return buttons
end

local function handle_hud_press(gx, gy)
    for _, btn in ipairs(get_hud_buttons()) do
        if gx >= btn.x and gx <= btn.x + btn.w and gy >= btn.y and gy <= btn.y + btn.h then
            if not hud_events then hud_events = {} end
            table.insert(hud_events, btn.id)
            return true
        end
    end
    return false
end

-- Conversão de coordenadas da janela real para coordenadas do jogo virtual
local function to_game(x, y)
    if push then
        return push:toGame(x, y)
    end
    return x, y
end

-- API pública
function VirtualJoystick.set_hud_state(opts)
    if type(opts) ~= "table" then return end
    if opts.audio_enabled ~= nil then hud_state.audio_enabled = opts.audio_enabled == true end
    if opts.kda_visible ~= nil then hud_state.kda_visible = opts.kda_visible == true end
    if opts.safe_top ~= nil then hud_state.safe_top = tonumber(opts.safe_top) or 14 end
end

function VirtualJoystick.pop_hud_events()
    local events = hud_events
    hud_events = nil
    return events or {}
end

function VirtualJoystick.update(w, h, insets)
    game_w = w or game_w
    game_h = h or game_h
    if type(insets) == "table" then
        safe_insets.left = tonumber(insets.left) or 0
        safe_insets.top = tonumber(insets.top) or 0
        safe_insets.right = tonumber(insets.right) or 0
        safe_insets.bottom = tonumber(insets.bottom) or 0
    end
    move_joystick:update_pos(game_w, game_h, safe_insets)
    for _, btn in ipairs(skill_buttons) do
        btn:update_pos(game_w, game_h, safe_insets)
    end
end

function VirtualJoystick.update_with_game_dimensions(w, h, insets)
    VirtualJoystick.update(w, h, insets)
end

function VirtualJoystick.handle_touchpress(id, x, y)
    local gx, gy = to_game(x, y)
    if not gx or not gy then return false end
    if handle_hud_press(gx, gy) then
        return true
    end
    if move_joystick:handle_press(gx, gy, id, game_w, game_h, safe_insets) then
        return true
    end
    for _, btn in ipairs(skill_buttons) do
        if btn:handle_press(gx, gy, id) then
            return true
        end
    end
    return false
end

function VirtualJoystick.handle_touchmove(id, x, y)
    local gx, gy = to_game(x, y)
    if not gx or not gy then return false end
    local handled = move_joystick:handle_move(gx, gy, id)
    for _, btn in ipairs(skill_buttons) do
        if btn:handle_move(gx, gy, id) then
            handled = true
        end
    end
    return handled
end

local function release_skill_buttons(id)
    local handled = false
    for _, btn in ipairs(skill_buttons) do
        local released, was_aiming, aim_dx, aim_dy, is_cancelled, aim_distance = btn:handle_release(id)
        if released then
            handled = true
            -- Armazenar informações de release apenas para botões que usam release-to-cast
            if btn.support_aiming then
                if not VirtualJoystick.release_events then
                    VirtualJoystick.release_events = {}
                end
                table.insert(VirtualJoystick.release_events, {
                    skill_id = btn.config.skill_id,
                    was_aiming = was_aiming,
                    aim_dx = aim_dx,
                    aim_dy = aim_dy,
                    aim_distance = aim_distance,
                    is_cancelled = is_cancelled
                })
            end
        end
    end
    return handled
end

function VirtualJoystick.handle_touchrelease(id)
    local handled = move_joystick:handle_release(id)
    if release_skill_buttons(id) then
        handled = true
    end
    return handled
end

function VirtualJoystick.handle_hud_mousepressed(x, y, button)
    if button ~= 1 then return false end
    local gx, gy = to_game(x, y)
    if not gx or not gy then return false end
    return handle_hud_press(gx, gy)
end

-- Mouse para UI desktop: barra superior + botões virtuais de skill (sem ativar o joystick de movimento)
function VirtualJoystick.handle_ui_mousepressed(x, y, button)
    if button ~= 1 then return false end
    local gx, gy = to_game(x, y)
    if not gx or not gy then return false end
    if handle_hud_press(gx, gy) then
        return true
    end
    for _, btn in ipairs(skill_buttons) do
        if btn:handle_press(gx, gy, MOUSE_ID) then
            return true
        end
    end
    return false
end

function VirtualJoystick.handle_ui_mousemoved(x, y)
    local gx, gy = to_game(x, y)
    if not gx or not gy then return false end
    local handled = false
    for _, btn in ipairs(skill_buttons) do
        if btn:handle_move(gx, gy, MOUSE_ID) then
            handled = true
        end
    end
    return handled
end

function VirtualJoystick.handle_ui_mousereleased(x, y, button)
    if button ~= 1 then return false end
    return release_skill_buttons(MOUSE_ID)
end

function VirtualJoystick.handle_mousepressed(x, y, button)
    if button ~= 1 then return false end
    return VirtualJoystick.handle_touchpress(MOUSE_ID, x, y)
end

function VirtualJoystick.handle_mousemoved(x, y)
    return VirtualJoystick.handle_touchmove(MOUSE_ID, x, y)
end

function VirtualJoystick.handle_mousereleased(x, y, button)
    if button ~= 1 then return false end
    return VirtualJoystick.handle_touchrelease(MOUSE_ID)
end

function VirtualJoystick.get_move_vector()
    return move_joystick:get_vector()
end

function VirtualJoystick.is_move_active()
    return move_joystick.active
end

function VirtualJoystick.is_skill_active(slot)
    local btn = skill_buttons[slot]
    return btn and btn.active or false
end

function VirtualJoystick.can_trigger_skill(slot, t)
    local btn = skill_buttons[slot]
    return btn and btn:can_trigger_action(t) or false
end

function VirtualJoystick.trigger_skill(slot, t, cooldown_duration)
    local btn = skill_buttons[slot]
    if btn then
        if type(cooldown_duration) == "number" and cooldown_duration > 0 then
            btn.action_cooldown = cooldown_duration
            btn.cooldown_duration = cooldown_duration
        end
        btn:trigger_action(t)
    end
end

function VirtualJoystick.set_skill_cooldown(slot, cooldown_duration)
    local btn = skill_buttons[slot]
    if btn and type(cooldown_duration) == "number" and cooldown_duration >= 0 then
        btn.action_cooldown = cooldown_duration
        btn.cooldown_duration = cooldown_duration
    end
end

function VirtualJoystick.sync_skill_slot(slot, state)
    local btn = skill_buttons[slot]
    if not btn or type(state) ~= "table" then return end

    if state.enabled ~= nil then
        btn.enabled = (state.enabled == true)
    end
    if state.skill_name ~= nil then
        btn.skill_name = state.skill_name
    end
    if state.label ~= nil then
        btn.skill_label = state.label
    end
    if state.aim_mode ~= nil then
        btn.aim_mode = state.aim_mode
    end
    if state.support_aiming ~= nil then
        btn.support_aiming = (state.support_aiming == true)
        if not btn.support_aiming and btn.is_aiming then
            btn.is_aiming = false
            btn.is_cancelled = false
            btn.aim_dx = 0
            btn.aim_dy = 0
            btn.aim_distance = 1.0
            btn.passed_deadzone = false
        end
    end
    if type(state.cooldown) == "number" and state.cooldown >= 0 then
        btn.action_cooldown = state.cooldown
    end
    if type(state.cooldown_duration) == "number" and state.cooldown_duration >= 0 then
        btn.cooldown_duration = state.cooldown_duration
    elseif type(state.cooldown) == "number" and state.cooldown >= 0 then
        btn.cooldown_duration = state.cooldown
    end
    if type(state.cooldown_remaining) == "number" then
        btn.cooldown_remaining = math.max(0, state.cooldown_remaining)
    end
    btn.locked_reason = state.locked_reason
    if type(state.buff_remaining) == "number" then
        btn.buff_remaining = math.max(0, state.buff_remaining)
    end

    if not btn.enabled or (btn.cooldown_remaining and btn.cooldown_remaining > 0) or (btn.locked_reason and btn.locked_reason ~= "") then
        btn.is_aiming = false
        btn.is_cancelled = false
        btn.aim_dx = 0
        btn.aim_dy = 0
        btn.aim_distance = 1.0
    end
end

function VirtualJoystick.get_skill_state(slot)
    local btn = skill_buttons[slot]
    if not btn then return nil end
    return {
        enabled = btn.enabled,
        skill_name = btn.skill_name,
        label = btn.skill_label,
        aim_mode = btn.aim_mode,
        support_aiming = btn.support_aiming,
        action_cooldown = btn.action_cooldown,
        cooldown_remaining = btn.cooldown_remaining,
        cooldown_duration = btn.cooldown_duration,
        locked_reason = btn.locked_reason,
        buff_remaining = btn.buff_remaining,
    }
end

function VirtualJoystick.reset_cooldowns()
    for _, btn in ipairs(skill_buttons) do
        btn.last_action_time = nil
        btn.cooldown_remaining = 0
        btn.cooldown_duration = 0
        btn.locked_reason = nil
        btn.buff_remaining = 0
    end
end

-- Aliases para retrocompatibilidade
for slot = 1, 4 do
    VirtualJoystick["is_skill_" .. slot .. "_active"] = function() return VirtualJoystick.is_skill_active(slot) end
    VirtualJoystick["can_trigger_skill_" .. slot] = function(t) return VirtualJoystick.can_trigger_skill(slot, t) end
    VirtualJoystick["trigger_skill_" .. slot] = function(t, cd) return VirtualJoystick.trigger_skill(slot, t, cd) end
end

function VirtualJoystick.reset()
    move_joystick.active = false
    move_joystick.touch_id = nil
    move_joystick.dx = 0
    move_joystick.dy = 0
    for _, btn in ipairs(skill_buttons) do
        btn.active = false
        btn.touch_id = nil
        btn.support_aiming = (btn.config.support_aiming == true)
        btn.aim_mode = nil
        btn.is_aiming = false
        btn.aim_dx = 0
        btn.aim_dy = 0
        btn.aim_distance = 1.0
        btn.passed_deadzone = false
        btn.is_cancelled = false
        btn.enabled = true
        btn.skill_name = nil
        btn.skill_label = nil
        btn.action_cooldown = 0.5
        btn.last_action_time = nil
        btn.cooldown_remaining = 0
        btn.cooldown_duration = 0
        btn.locked_reason = nil
        btn.buff_remaining = 0
    end
    VirtualJoystick.release_events = nil
    hud_events = nil
end

function VirtualJoystick.draw()
    move_joystick:draw()
    for _, btn in ipairs(skill_buttons) do
        btn:draw()
    end

    -- Barra superior compacta de paridade touch (KDA, Trocar Herói, Som/Mudo, Sair)
    local font = love.graphics.getFont()
    local text_h = font and font:getHeight() or 14
    local btn_frame = AssetCatalog and AssetCatalog.hud("btn_primary_frame") or nil
    for _, btn in ipairs(get_hud_buttons()) do
        if btn_frame then
            local tr, tg, tb, ta = 0.85, 0.90, 1.0, 0.92
            if btn.active then
                tr, tg, tb, ta = 0.65, 0.88, 1.0, 1.0
            elseif btn.id == "disconnect" then
                tr, tg, tb, ta = 1.0, 0.60, 0.60, 0.95
            end
            AssetCatalog.draw_9slice(btn_frame, btn.x, btn.y, btn.w, btn.h, 8, 5, tr, tg, tb, ta)
        else
            if btn.active then
                love.graphics.setColor(0.22, 0.45, 0.78, 0.9)
            elseif btn.id == "disconnect" then
                love.graphics.setColor(0.45, 0.18, 0.18, 0.78)
            else
                love.graphics.setColor(0.1, 0.13, 0.19, 0.78)
            end
            love.graphics.rectangle("fill", btn.x, btn.y, btn.w, btn.h, 6, 6)
            love.graphics.setColor(1, 1, 1, 0.45)
            love.graphics.rectangle("line", btn.x, btn.y, btn.w, btn.h, 6, 6)
        end
        love.graphics.setColor(1, 1, 1, 0.95)
        love.graphics.printf(btn.label, btn.x, btn.y + (btn.h - text_h) / 2, btn.w, "center")
    end
    love.graphics.setColor(1, 1, 1, 1)
end

-- API para obter estado de aiming de um botão
function VirtualJoystick.is_aiming(slot)
    local btn = skill_buttons[slot]
    return btn and btn.is_aiming or false
end

-- API para obter vetor de aiming de um botão
function VirtualJoystick.get_aim_vector(slot)
    local btn = skill_buttons[slot]
    if btn then
        return btn.aim_dx, btn.aim_dy
    end
    return 0, 0
end

-- API para obter a fração de distância de aiming (0.0..1.0) de um botão
function VirtualJoystick.get_aim_distance(slot)
    local btn = skill_buttons[slot]
    if btn then
        return btn.aim_distance or 1.0
    end
    return 1.0
end

-- API para verificar se o toque ainda está na deadzone (para quick tap)
function VirtualJoystick.is_skill_in_deadzone(slot)
    local btn = skill_buttons[slot]
    return btn and btn:is_in_deadzone() or false
end

-- API para verificar se o aiming foi cancelado
function VirtualJoystick.is_skill_cancelled(slot)
    local btn = skill_buttons[slot]
    return btn and btn.is_cancelled or false
end

-- API para obter e limpar eventos de release
function VirtualJoystick.pop_release_events()
    local events = VirtualJoystick.release_events
    VirtualJoystick.release_events = nil
    return events or {}
end

return VirtualJoystick
