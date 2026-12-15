-- Setor circular fechado no plano do chão. A direção (ux, uy) é unitária.
local Sector = {}
Sector.__index = Sector

function Sector.new(x, y, ux, uy, range, half_angle_deg)
    local half = math.rad(half_angle_deg)
    return setmetatable({
        x = x, y = y, ux = ux, uy = uy, range = range,
        cos_half = math.cos(half), sin_half = math.sin(half),
    }, Sector)
end

function Sector:touches_circle(x, y, radius)
    local dx, dy = x - self.x, y - self.y
    local forward = dx * self.ux + dy * self.uy
    local side = math.abs(dy * self.ux - dx * self.uy)
    if side * self.cos_half <= forward * self.sin_half then
        return dx * dx + dy * dy <= (self.range + radius) ^ 2
    end
    -- Fora da abertura, o ponto mais próximo está na lateral finita (inclusive nas pontas).
    local along = math.max(0, math.min(self.range, forward * self.cos_half + side * self.sin_half))
    return (forward - along * self.cos_half) ^ 2 + (side - along * self.sin_half) ^ 2 <= radius ^ 2
end

-- Teste dos eixos separadores de um segmento e um retângulo alinhado aos eixos.
local function segment_touches_rect(x, y, dx, dy, rect)
    local hx, hy = dx / 2, dy / 2
    local rx, ry = (rect.x1 - rect.x0) / 2, (rect.y1 - rect.y0) / 2
    local mx = x + hx - (rect.x0 + rx)
    local my = y + hy - (rect.y0 + ry)
    return math.abs(mx) <= rx + math.abs(hx)
        and math.abs(my) <= ry + math.abs(hy)
        and math.abs(mx * hy - my * hx) <= rx * math.abs(hy) + ry * math.abs(hx)
end

function Sector:touches_rect(rect)
    local x = math.max(rect.x0, math.min(self.x, rect.x1))
    local y = math.max(rect.y0, math.min(self.y, rect.y1))
    if self:touches_circle(x, y, 0) then return true end
    -- Se o ponto mais próximo da origem fica fora do setor, qualquer interseção
    -- entre a caixa e o setor precisa cruzar um dos dois segmentos laterais.
    local axial = self.range * self.cos_half
    local lateral = self.range * self.sin_half
    for sign = -1, 1, 2 do
        local dx = axial * self.ux - sign * lateral * self.uy
        local dy = axial * self.uy + sign * lateral * self.ux
        if segment_touches_rect(self.x, self.y, dx, dy, rect) then return true end
    end
    return false
end

return Sector
