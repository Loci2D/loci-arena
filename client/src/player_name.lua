-- PlayerName - Resolução e truncamento de nomes exibidos de jogadores
local PlayerName = {}

local function trim_non_empty(val)
    if val == nil then
        return nil
    end
    local trimmed = tostring(val):gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" then
        return nil
    end
    return trimmed
end

local function pop_last_utf8_char(str)
    if #str == 0 then
        return ""
    end
    local i = #str
    while i > 1 and str:byte(i) >= 128 and str:byte(i) < 192 do
        i = i - 1
    end
    return str:sub(1, i - 1)
end

--- Resolve o nome de exibição da entidade na prioridade:
--- ent.name -> ent:get("name") -> ent.blueprint -> "P<id>".
function PlayerName.resolve(ent)
    if not ent then
        return "P?"
    end
    local name = trim_non_empty(ent.name)
    if not name and ent.get then
        name = trim_non_empty(ent:get("name"))
    end
    if not name then
        name = trim_non_empty(ent.blueprint)
    end
    if not name then
        name = "P" .. tostring(ent.id)
    end
    return name
end

--- Trunca `text` no último caractere UTF-8 completo que caiba em `max_width`
--- com sufixo `"..."` usando `font:getWidth(...)`.
function PlayerName.truncate_to_width(text, font, max_width)
    local s = tostring(text or "")
    if not font or not font.getWidth or not max_width or max_width <= 0 then
        return s
    end
    if font:getWidth(s) <= max_width then
        return s
    end

    local ellipsis = "..."
    if font:getWidth(ellipsis) > max_width then
        return ellipsis
    end

    local prefix = s
    while #prefix > 0 do
        prefix = pop_last_utf8_char(prefix)
        local trimmed = prefix:gsub("%s+$", "")
        if trimmed == "" then
            break
        end
        local candidate = trimmed .. ellipsis
        if font:getWidth(candidate) <= max_width then
            return candidate
        end
    end

    return ellipsis
end

return PlayerName
