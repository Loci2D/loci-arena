-- Versao autoritativa do jogo no servidor (incluida no VFS do mapa default_arena)
-- Sincronizada via Loci.Commands.set_global para que clientes validem compatibilidade antes de entrar na partida.

local GameVersion = {
    VERSION = "0.3.2",
    REQUIRED_CLIENT_VERSION = "0.3.2",
}

function GameVersion.publish_globals()
    if Loci and Loci.Commands and Loci.Commands.set_global then
        Loci.Commands.set_global("game_version", tostring(GameVersion.VERSION))
        Loci.Commands.set_global("required_client_version", tostring(GameVersion.REQUIRED_CLIENT_VERSION))
    end
end

function GameVersion.stamp_player(entity_id)
    if entity_id and Loci and Loci.Commands and Loci.Commands.set_property then
        Loci.Commands.set_property(entity_id, "server_version", tostring(GameVersion.REQUIRED_CLIENT_VERSION))
    end
end

return GameVersion
