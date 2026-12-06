-- Acesso curto e seguro à API Loci para os sistemas do mapa.
--
-- Os sistemas também rodam nos testes com um Loci falso (ou sem Loci), então toda chamada
-- confere se a função existe antes de usar.

local LociUtil = {}

LociUtil.TICK_RATE = 30 -- ticks por segundo do servidor

--- Converte segundos em ticks do servidor.
function LociUtil.seconds(s)
    return math.floor(s * LociUtil.TICK_RATE + 0.5)
end

--- Log de informação; aceita formato e argumentos como string.format.
function LociUtil.log(fmt, ...)
    if not (Loci and Loci.Log and Loci.Log.info) then return end
    if select("#", ...) > 0 then
        local ok, formatted = pcall(string.format, fmt, ...)
        if ok then
            fmt = formatted
        else
            fmt = tostring(fmt) .. " [log format error: " .. tostring(formatted) .. "]"
        end
    end
    Loci.Log.info(fmt)
end

function LociUtil.get_prop(entity_id, key)
    if Loci and Loci.get_entity_property then
        return Loci.get_entity_property(entity_id, key)
    end
    return nil
end

--- Propriedade numérica (texto convertido) com valor padrão.
function LociUtil.get_number(entity_id, key, default)
    return tonumber(LociUtil.get_prop(entity_id, key)) or default
end

function LociUtil.set_prop(entity_id, key, value)
    if Loci and Loci.Commands and Loci.Commands.set_property then
        Loci.Commands.set_property(entity_id, key, value)
    end
end

--- Zera a velocidade da entidade.
function LociUtil.stop(entity_id)
    if Loci and Loci.Commands and Loci.Commands.set_velocity then
        Loci.Commands.set_velocity(entity_id, { x = 0, y = 0 })
    end
end

--- Teleporta a entidade e zera a velocidade.
function LociUtil.place(entity_id, x, y)
    if Loci and Loci.Commands and Loci.Commands.set_position then
        Loci.Commands.set_position(entity_id, { x = x, y = y })
    end
    LociUtil.stop(entity_id)
end

--- true se os dois valores de time são iguais (a rede pode mandar número ou texto).
function LociUtil.same_team(a, b)
    return a ~= nil and b ~= nil and tostring(a) == tostring(b)
end

return LociUtil
