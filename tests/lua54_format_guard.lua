-- Guarda de formatação Lua 5.4 para suítes de teste executadas em Lua 5.1.
-- Em Lua 5.4, string.format("%d", x) (e %i/%u/%o/%x/%X) lança erro quando x
-- é um número com parte fracionária, NaN ou infinito.

local Lua54FormatGuard = {}

local orig_format = string.format
local installed = false

local INTEGER_SPECS = {
    d = true,
    i = true,
    u = true,
    o = true,
    x = true,
    X = true,
}

local function is_non_integer_number(v)
    if type(v) ~= "number" then
        return false
    end
    if v ~= v or v == math.huge or v == -math.huge then
        return true
    end
    return v ~= math.floor(v)
end

local function validate_lua54_format(fmt, ...)
    if type(fmt) ~= "string" then
        return orig_format(fmt, ...)
    end

    local args = { ... }
    local argc = select("#", ...)
    local arg_idx = 0
    local i = 1
    local len = #fmt

    while i <= len do
        local ch = string.sub(fmt, i, i)
        if ch == "%" then
            local next_ch = string.sub(fmt, i + 1, i + 1)
            if next_ch == "%" then
                i = i + 2
            else
                local j = i + 1
                while j <= len and string.match(string.sub(fmt, j, j), "^[-+ #0%d%.]$") do
                    j = j + 1
                end
                local spec = string.sub(fmt, j, j)
                if spec ~= "" then
                    arg_idx = arg_idx + 1
                    if arg_idx <= argc and INTEGER_SPECS[spec] then
                        local v = args[arg_idx]
                        if is_non_integer_number(v) then
                            error(orig_format(
                                "bad argument #%d to 'format' (number has no integer representation)",
                                arg_idx + 1
                            ), 2)
                        end
                    end
                    i = j + 1
                else
                    i = i + 1
                end
            end
        else
            i = i + 1
        end
    end

    return orig_format(fmt, ...)
end

function Lua54FormatGuard.install()
    if installed then return end
    string.format = validate_lua54_format
    installed = true
end

function Lua54FormatGuard.uninstall()
    if not installed then return end
    string.format = orig_format
    installed = false
end

function Lua54FormatGuard.with_strict_format(fn)
    local was_installed = installed
    Lua54FormatGuard.install()
    local ok, res = pcall(fn)
    if not was_installed then
        Lua54FormatGuard.uninstall()
    end
    if not ok then
        error(res, 2)
    end
    return res
end

return Lua54FormatGuard
