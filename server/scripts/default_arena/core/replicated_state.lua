-- Estado global do mapa replicado para os clientes.
--
-- A engine só replica propriedades de entidade, então cada estado do mapa (caixas, poços,
-- terremoto...) vira uma propriedade de texto em todos os jogadores. Para não gastar rede, o
-- valor só é reenviado a quem ainda não recebeu a versão atual: o sistema chama mark_dirty()
-- quando algo muda e flush() uma vez por tick.

local LociUtil = require("core.loci_util")

local ReplicatedState = {}
ReplicatedState.__index = ReplicatedState

--- key: nome da propriedade enviada a cada jogador.
function ReplicatedState.new(key)
    return setmetatable({ key = key, version = 1, sent = {} }, ReplicatedState)
end

function ReplicatedState:mark_dirty()
    self.version = self.version + 1
end

--- Esquece tudo o que foi enviado (todos recebem de novo no próximo flush).
function ReplicatedState:reset()
    self.version = self.version + 1
    self.sent = {}
end

--- Envia o valor a quem está desatualizado. build() monta o texto só se alguém precisar;
--- se devolver nil, nada é enviado, mas o jogador conta como atualizado.
function ReplicatedState:flush(player_ids, build)
    local value, built = nil, false
    for _, entity_id in ipairs(player_ids) do
        if self.sent[entity_id] ~= self.version then
            if not built then
                value, built = build(), true
            end
            if value ~= nil then
                LociUtil.set_prop(entity_id, self.key, value)
            end
            self.sent[entity_id] = self.version
        end
    end
end

function ReplicatedState:forget(entity_id)
    self.sent[entity_id] = nil
end

return ReplicatedState
