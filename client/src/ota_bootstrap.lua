-- OtaBootstrap - Carregador de pacotes .love atualizados no diretorio de save (love.filesystem)
-- Garante validacao SHA-256 antes do mount, descarte automatico quando o APK/build base supera o OTA
-- e rollback seguro caso o pacote montado apresente falha de inicializacao.

local json = require("src.json")
local Version = require("src.version")
local Sha256 = require("src.sha256")

local OtaBootstrap = {}

OtaBootstrap.UPDATES_DIR = "updates"
OtaBootstrap.CURRENT_PACKAGE = "updates/current.love"
OtaBootstrap.ACTIVE_MANIFEST = "updates/active_manifest.json"
OtaBootstrap.STAGING_PACKAGE = "updates/staging.part"
OtaBootstrap.HEADERS_TEMP = "updates/download.headers"

local function escape_json_str(s)
    return (tostring(s):gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', '\\r'):gsub('\t', '\\t'))
end

function OtaBootstrap.encode_manifest_json(tbl)
    local parts = {}
    for k, v in pairs(tbl) do
        local val_str = nil
        local tv = type(v)
        if tv == "string" then
            val_str = '"' .. escape_json_str(v) .. '"'
        elseif tv == "number" then
            val_str = tostring(v)
        elseif tv == "boolean" then
            val_str = v and "true" or "false"
        end
        if val_str then
            table.insert(parts, '"' .. escape_json_str(k) .. '":' .. val_str)
        end
    end
    table.sort(parts)
    return "{" .. table.concat(parts, ",") .. "}"
end

local function has_love_fs()
    return love and love.filesystem
        and love.filesystem.getInfo
        and love.filesystem.read
        and love.filesystem.write
end

function OtaBootstrap.has_valid_zip_header(bytes)
    return type(bytes) == "string" and #bytes >= 4 and bytes:sub(1, 4) == "PK\003\004"
end

function OtaBootstrap.clear_installed_ota()
    if not has_love_fs() then return end
    if love.filesystem.unmount then
        pcall(love.filesystem.unmount, OtaBootstrap.CURRENT_PACKAGE)
    end
    if love.filesystem.remove then
        pcall(love.filesystem.remove, OtaBootstrap.ACTIVE_MANIFEST)
        pcall(love.filesystem.remove, OtaBootstrap.CURRENT_PACKAGE)
        pcall(love.filesystem.remove, OtaBootstrap.STAGING_PACKAGE)
        pcall(love.filesystem.remove, OtaBootstrap.HEADERS_TEMP)
    end
    _G.__LOCI_OTA_ACTIVE = nil
end

function OtaBootstrap.read_active_manifest()
    if not has_love_fs() then return nil end
    local ok_info, info = pcall(love.filesystem.getInfo, OtaBootstrap.ACTIVE_MANIFEST)
    if not ok_info or not info then return nil end
    local ok_read, raw = pcall(love.filesystem.read, OtaBootstrap.ACTIVE_MANIFEST)
    if not ok_read or type(raw) ~= "string" or raw == "" then return nil end
    local ok_dec, data = pcall(json.decode, raw)
    if not ok_dec or type(data) ~= "table" then return nil end
    return data
end

function OtaBootstrap.write_active_manifest(manifest_tbl)
    if not has_love_fs() or type(manifest_tbl) ~= "table" then return false end
    if love.filesystem.createDirectory then
        pcall(love.filesystem.createDirectory, OtaBootstrap.UPDATES_DIR)
    end
    local raw = OtaBootstrap.encode_manifest_json(manifest_tbl)
    local ok, res = pcall(love.filesystem.write, OtaBootstrap.ACTIVE_MANIFEST, raw)
    return ok and res ~= false
end

local function has_cli_flag(arg_tbl, flag)
    if type(arg_tbl) ~= "table" then return false end
    for _, v in ipairs(arg_tbl) do
        if v == flag then return true end
    end
    return false
end

local CLIENT_MODULES_TO_RESET = {
    "src.version", "version",
    "src.json", "json",
    "src.sha256", "sha256",
    "src.ota_bootstrap", "ota_bootstrap",
    "src.auto_updater", "auto_updater",
    "src.ui.updater_screen", "ui.updater_screen",
    "src.ui.connect_screen", "ui.connect_screen",
    "src.session_store", "session_store",
    "src.audio_system", "audio_system",
    "src.vfx_system", "vfx_system",
    "src.skill_ranges", "skill_ranges",
    "src.auto_aim", "auto_aim",
    "src.local_prediction", "local_prediction",
    "src.movement_sync", "movement_sync",
    "src.procedural_anim", "procedural_anim",
    "src.sprite_anim", "sprite_anim",
    "src.push", "push",
    "kda_ui",
    "virtual_joystick",
}

-- Tenta montar e transferir execucao para `updates/current.love` caso haja uma atualizacao
-- integra e estritamente mais recente do que a versao embutida (`embedded_version`).
-- Retorna `true` quando o handoff para o pacote atualizado foi concluido.
function OtaBootstrap.try_boot(embedded_version, arg_tbl)
    if _G.__LOCI_OTA_ACTIVE ~= nil then
        return false
    end

    if not (has_love_fs() and love.filesystem.mount and love.filesystem.load) then
        return false
    end

    if has_cli_flag(arg_tbl, "--reset-ota") or (os.getenv and os.getenv("LOCI_RESET_OTA") == "1") then
        print("[OTA] Limpando pacote OTA salvo (--reset-ota / LOCI_RESET_OTA=1).")
        OtaBootstrap.clear_installed_ota()
        return false
    end

    if has_cli_flag(arg_tbl, "--no-ota") or (os.getenv and os.getenv("LOCI_DISABLE_OTA") == "1") then
        return false
    end

    local manifest = OtaBootstrap.read_active_manifest()
    if not manifest or type(manifest.version) ~= "string" or manifest.version == "" then
        return false
    end

    local base_ver = embedded_version or Version.EMBEDDED_VERSION
    if not Version.is_newer(manifest.version, base_ver) then
        print(string.format("[OTA] Pacote base (v%s) >= OTA salvo (v%s). Removendo cache OTA antigo.",
            tostring(base_ver), tostring(manifest.version)))
        OtaBootstrap.clear_installed_ota()
        return false
    end

    local min_abi = tonumber(manifest.min_native_abi) or 1
    if min_abi > Version.NATIVE_ABI then
        print(string.format("[OTA] Pacote OTA v%s exige ABI nativa %d (atual %d). Ignorando mount.",
            tostring(manifest.version), min_abi, Version.NATIVE_ABI))
        OtaBootstrap.clear_installed_ota()
        return false
    end

    local ok_info, pkg_info = pcall(love.filesystem.getInfo, OtaBootstrap.CURRENT_PACKAGE)
    if not ok_info or not pkg_info then
        OtaBootstrap.clear_installed_ota()
        return false
    end

    local ok_read, pkg_bytes = pcall(love.filesystem.read, OtaBootstrap.CURRENT_PACKAGE)
    if not ok_read or not OtaBootstrap.has_valid_zip_header(pkg_bytes) then
        print("[OTA] Arquivo updates/current.love ausente ou corrompido (cabecalho ZIP invalido). Revertendo.")
        OtaBootstrap.clear_installed_ota()
        return false
    end

    local hash_ok, _, hash_err = Sha256.verify(pkg_bytes, manifest.sha256)
    if not hash_ok then
        print("[OTA] Falha de checksum em updates/current.love (" .. tostring(hash_err) .. "). Revertendo para versao base.")
        OtaBootstrap.clear_installed_ota()
        return false
    end

    local ok_mount, mounted = pcall(love.filesystem.mount, OtaBootstrap.CURRENT_PACKAGE, "", false)
    if not ok_mount or not mounted then
        print("[OTA] Falha ao montar updates/current.love no VFS. Revertendo para versao base.")
        OtaBootstrap.clear_installed_ota()
        return false
    end

    local just_applied = (manifest.just_applied == true)
    if just_applied then
        manifest.just_applied = false
        OtaBootstrap.write_active_manifest(manifest)
    end

    _G.__LOCI_OTA_ACTIVE = {
        version = Version.normalize(manifest.version),
        sha256 = manifest.sha256,
        just_applied = just_applied,
        notes = manifest.notes,
    }

    -- Limpa modulos carregados pelo bootstrap base para recarregar versoes do novo pacote .love
    for _, mod_name in ipairs(CLIENT_MODULES_TO_RESET) do
        package.loaded[mod_name] = nil
    end

    local ok_load, chunk_or_err = pcall(love.filesystem.load, "main.lua")
    if not ok_load or type(chunk_or_err) ~= "function" then
        print("[OTA] Erro ao compilar main.lua do pacote OTA: " .. tostring(chunk_or_err) .. ". Revertendo.")
        OtaBootstrap.clear_installed_ota()
        return false
    end

    print(string.format("[OTA] Pacote v%s montado com sucesso (SHA-256 verificado).", tostring(_G.__LOCI_OTA_ACTIVE.version)))
    local ok_exec, exec_err = xpcall(function()
        return chunk_or_err(arg_tbl)
    end, debug.traceback)

    if not ok_exec then
        print("[OTA] Erro de execucao no main.lua do pacote OTA:\n" .. tostring(exec_err) .. "\nRevertendo para versao base.")
        OtaBootstrap.clear_installed_ota()
        return false
    end

    return true
end

return OtaBootstrap
