-- AutoUpdater - Sistema de atualizacao automatica (OTA .love) e validacao de versao do Loci Arena
-- Suporta:
--   1. Manifesto remoto customizado (version.json via HTTP/HTTPS)
--   2. GitHub Releases API (/releases/latest + SHA256SUMS.txt / digest nativo)
--   3. Download assincrono em love.thread com progresso em tempo real (socket.http, lua-https e curl fallback)
--   4. Validacao criptografica SHA-256 + verificacao estrutural do pacote .love (ZIP + main.lua)
--   5. Substituicao atomica em updates/current.love + reinicializacao automatica via love.event.quit("restart")
--   6. Validacao de compatibilidade de versao cliente <-> servidor antes de entrar na partida

local json = require("src.json")
local Version = require("src.version")
local Sha256 = require("src.sha256")
local OtaBootstrap = require("src.ota_bootstrap")

local AutoUpdater = {}
AutoUpdater.__index = AutoUpdater

AutoUpdater.DEFAULT_CHECK_FALLBACK_SEC = 3.5
AutoUpdater.RESTART_DELAY_SEC = 0.55

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function AutoUpdater.is_safe_http_url(url)
    if type(url) ~= "string" then return false end
    local u = trim(url)
    if #u < 8 or #u > 2048 then return false end
    if not (u:match("^https://") or u:match("^http://")) then
        return false
    end
    -- Bloqueia espacos, caracteres de controle, aspas, crases e metacaracteres de shell perigosos
    if u:match("[%s%c\"'`%$\\;|<>]") then
        return false
    end
    return true
end

-- Resolve URL relativa contra a URL base do manifesto (ex.: "game.love" contra "http://10.0.0.2:8081/sub/version.json")
function AutoUpdater.resolve_url(base_url, target_url)
    if type(target_url) ~= "string" then return nil end
    local t = trim(target_url)
    if t == "" then return nil end
    if t:match("^https?://") then
        return t
    end
    if type(base_url) ~= "string" or not base_url:match("^https?://") then
        return t
    end

    local origin, path = base_url:match("^(https?://[^/]+)(/.*)$")
    if not origin then
        origin = base_url
        path = "/"
    end

    if t:sub(1, 1) == "/" then
        return origin .. t
    end

    local base_dir = path:match("^(.*)/[^/]*$") or ""
    t = t:gsub("^%./", "")
    return origin .. base_dir .. "/" .. t
end

-- Extrai hash SHA-256 de um arquivo SHA256SUMS.txt para `target_filename`
function AutoUpdater.parse_sha256sums(sums_text, target_filename)
    if type(sums_text) ~= "string" or sums_text == "" then return nil end
    local wanted = target_filename and string.lower(trim(target_filename)) or nil
    local first_love_hash = nil

    for line in sums_text:gmatch("[^\r\n]+") do
        local hash, fname = line:match("^%s*([0-9a-fA-F]+)%s+%*?(.+)%s*$")
        if hash and #hash == 64 and fname then
            local clean_name = trim(fname):match("([^/\\]+)$") or trim(fname)
            local lower_name = string.lower(clean_name)
            if wanted and lower_name == wanted then
                return string.lower(hash)
            end
            if not first_love_hash and lower_name:match("%.love$") then
                first_love_hash = string.lower(hash)
            end
        end
    end

    return wanted == nil and first_love_hash or nil
end

-- Normaliza tanto um manifesto `version.json` quanto um payload da GitHub Releases API
-- `fetch_text_fn(url)` opcional permite buscar `version.json` ou `SHA256SUMS.txt` referenciados nos assets da release.
function AutoUpdater.parse_manifest_payload(raw_json, source_url, fetch_text_fn)
    if type(raw_json) ~= "string" or trim(raw_json) == "" then
        return nil, "Manifesto remoto vazio"
    end

    local ok_dec, data = pcall(json.decode, raw_json)
    if not ok_dec or type(data) ~= "table" then
        return nil, "Manifesto JSON invalido: " .. tostring(data)
    end

    -- Caso 1: Resposta da GitHub Releases API (possui `tag_name` e lista `assets`)
    if type(data.assets) == "table" and type(data.tag_name) == "string" then
        local version_json_asset = nil
        local love_asset = nil
        local apk_asset = nil
        local sums_asset = nil

        for _, asset in ipairs(data.assets) do
            if type(asset) == "table" and type(asset.name) == "string" and type(asset.browser_download_url) == "string" then
                local lname = string.lower(asset.name)
                if lname == "version.json" then
                    version_json_asset = asset
                elseif lname == "game.love" or lname == "client.love" or (not love_asset and lname:match("%.love$")) then
                    love_asset = asset
                elseif lname:match("%.apk$") and not lname:match("%.idsig$") then
                    apk_asset = asset
                elseif lname == "sha256sums.txt" or lname:match("sha256") then
                    sums_asset = asset
                end
            end
        end

        -- Se a release ja publica version.json dedicado, delega para ele (fonte mais rica)
        if version_json_asset and type(fetch_text_fn) == "function" then
            local vj_body = fetch_text_fn(version_json_asset.browser_download_url)
            if type(vj_body) == "string" and vj_body ~= "" then
                local parsed_vj = AutoUpdater.parse_manifest_payload(vj_body, version_json_asset.browser_download_url, nil)
                if parsed_vj then
                    if not parsed_vj.apk_url and apk_asset then
                        parsed_vj.apk_url = apk_asset.browser_download_url
                    end
                    if (not parsed_vj.notes or parsed_vj.notes == "") and type(data.body) == "string" then
                        parsed_vj.notes = data.body
                    end
                    return parsed_vj, nil
                end
            end
        end

        local ver = Version.normalize(data.tag_name)
        if not ver then
            return nil, "Release do GitHub sem tag_name valida"
        end

        local love_url = love_asset and love_asset.browser_download_url or nil
        local sha256 = love_asset and Sha256.normalize_expected(love_asset.digest) or nil
        if not sha256 and love_asset and sums_asset and type(fetch_text_fn) == "function" then
            local sums_body = fetch_text_fn(sums_asset.browser_download_url)
            if sums_body then
                sha256 = AutoUpdater.parse_sha256sums(sums_body, love_asset.name)
            end
        end

        return {
            version = ver,
            url = love_url,
            sha256 = sha256,
            size = love_asset and tonumber(love_asset.size) or nil,
            apk_url = apk_asset and apk_asset.browser_download_url or nil,
            min_native_abi = 1,
            notes = type(data.body) == "string" and data.body or "",
            source_url = source_url,
        }, nil
    end

    -- Caso 2: Manifesto `version.json` direto
    local raw_ver = data.version or data.latest_version or data.tag_name
    local ver = Version.normalize(raw_ver)
    if not ver then
        return nil, "Campo 'version' ausente no manifesto"
    end

    -- Suporta sub-tabela `platforms` ou campos de topo (`love_url` / `url` / `package_url`)
    local raw_url = data.love_url or data.url or data.package_url or data.download_url
    local raw_sha = data.love_sha256 or data.sha256 or data.checksum or data.hash
    local raw_size = data.love_size or data.size or data.bytes
    if type(data.package) == "table" then
        raw_url = raw_url or data.package.url
        raw_sha = raw_sha or data.package.sha256
        raw_size = raw_size or data.package.size
    end

    local resolved_url = raw_url and AutoUpdater.resolve_url(source_url, raw_url) or nil
    local resolved_apk = data.apk_url and AutoUpdater.resolve_url(source_url, data.apk_url) or nil

    return {
        version = ver,
        url = resolved_url,
        sha256 = Sha256.normalize_expected(raw_sha),
        size = tonumber(raw_size),
        apk_url = resolved_apk,
        min_native_abi = tonumber(data.min_native_abi) or 1,
        notes = type(data.notes or data.changelog or data.body) == "string" and (data.notes or data.changelog or data.body) or "",
        source_url = source_url,
    }, nil
end

-- Valida se a versao local do cliente e compativel com a versao publicada pelo servidor
function AutoUpdater.check_server_compatibility(client_version, globals_tbl, entity_server_version)
    local req = nil
    local server_ver = nil
    if type(globals_tbl) == "table" then
        if globals_tbl.required_client_version ~= nil and tostring(globals_tbl.required_client_version) ~= "" then
            req = tostring(globals_tbl.required_client_version)
        end
        if globals_tbl.game_version ~= nil and tostring(globals_tbl.game_version) ~= "" then
            server_ver = tostring(globals_tbl.game_version)
        end
    end
    if not req and entity_server_version ~= nil and tostring(entity_server_version) ~= "" then
        req = tostring(entity_server_version)
    end
    req = req or server_ver

    -- Se o servidor nao publica versao (ex: mocks legados), permite conexao
    if not req or trim(req) == "" then
        return true, nil, nil
    end

    local active_client = Version.normalize(client_version) or Version.get_active_version()
    if Version.is_compatible(active_client, req) then
        return true, Version.normalize(req) or req, nil
    end

    local norm_req = Version.normalize(req) or req
    local msg = string.format(
        "Versao incompativel! Cliente v%s != Servidor v%s. Atualize o jogo para entrar na partida.",
        tostring(active_client),
        tostring(norm_req)
    )
    return false, norm_req, msg
end

-- Extrai o ultimo Content-Length de um dump de cabecalhos HTTP (lida com redirecionamentos 302 -> 200)
function AutoUpdater.parse_last_content_length(headers_raw)
    if type(headers_raw) ~= "string" or headers_raw == "" then return nil end
    local last_len = nil
    for line in headers_raw:gmatch("[^\r\n]+") do
        local k, v = line:match("^%s*([%w%-_]+)%s*:%s*(.-)%s*$")
        if k and string.lower(k) == "content-length" then
            local n = tonumber(v)
            if n and n > 0 then
                last_len = n
            end
        end
    end
    return last_len
end

-- Verifica se um pacote .love em bytes possui cabecalho ZIP valido e contem `main.lua`
function AutoUpdater.validate_love_archive_bytes(pkg_bytes)
    if not OtaBootstrap.has_valid_zip_header(pkg_bytes) then
        return false, "Arquivo baixado nao e um pacote .love (ZIP) valido"
    end
    -- Verifica assinatura de entrada central/local contendo `main.lua` no arquivo ZIP
    if not pkg_bytes:find("main.lua", 1, true) then
        return false, "Pacote .love baixado nao contem main.lua"
    end
    return true, nil
end

-- Codigo da love.thread para operacoes de rede HTTP/HTTPS sem bloquear o loop de 60 FPS do Love2D
local WORKER_THREAD_CODE = [[
local mode, primary_url, fallback_url, dest_rel, headers_rel, expected_size = ...

require("love.filesystem")
require("love.timer")
require("love.system")

local evt_ch = love.thread.getChannel("loci_updater_evt")
local socket_http = require("socket.http")
local ltn12 = require("ltn12")

local os_name = (love.system and love.system.getOS and love.system.getOS()) or ""

-- Carrega lua-https (nativo no Love2D 12+ ou modulo libhttps.so compilado no APK Android)
local https_mod = nil
do
    local ok_h, mod_h = pcall(require, "https")
    if ok_h and type(mod_h) == "table" and type(mod_h.request) == "function" then
        https_mod = mod_h
    elseif os_name == "Android" and package and package.loadlib then
        local loader = package.loadlib("libhttps.so", "luaopen_https")
        if type(loader) == "function" then
            local ok_init, loaded = pcall(loader)
            if ok_init and type(loaded) == "table" then
                https_mod = loaded
                package.loaded["https"] = loaded
            end
        end
    end
end

local luasec_https = nil
if not https_mod then
    local ok_s, mod_s = pcall(require, "ssl.https")
    if ok_s and type(mod_s) == "table" then
        luasec_https = mod_s
    end
end

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function is_safe_url(u)
    if type(u) ~= "string" then return false end
    u = trim(u)
    if #u < 8 or #u > 2048 then return false end
    if not (u:match("^https://") or u:match("^http://")) then return false end
    if u:match("[%s%c\"'`%$\\;|<>]") then return false end
    return true
end

local function resolve_redirect(base_url, location)
    if type(location) ~= "string" or location == "" then return nil end
    location = trim(location)
    if location:match("^https?://") then return location end
    local origin, path = base_url:match("^(https?://[^/]+)(/.*)$")
    if not origin then origin, path = base_url, "/" end
    if location:sub(1, 1) == "/" then return origin .. location end
    local dir = path:match("^(.*)/[^/]*$") or ""
    return origin .. dir .. "/" .. location
end

local function header_ci(headers, name)
    if type(headers) ~= "table" then return nil end
    local target = string.lower(name)
    for k, v in pairs(headers) do
        if type(k) == "string" and string.lower(k) == target then
            return v
        end
    end
    return nil
end

local function quote_arg(val)
    if os_name == "Windows" then
        return '"' .. tostring(val):gsub('"', '') .. '"'
    end
    return "'" .. tostring(val):gsub("'", "'\\''") .. "'"
end

local function curl_request_to_files(url, body_rel, hdr_rel, timeout_sec)
    if os_name == "Android" or os_name == "iOS" then
        return nil, "HTTPS nativo indisponivel neste build mobile"
    end
    love.filesystem.createDirectory("updates")
    local save_dir = love.filesystem.getSaveDirectory()
    local body_abs = save_dir .. "/" .. body_rel
    local hdr_abs = save_dir .. "/" .. hdr_rel
    local code_rel = body_rel .. ".code"
    local code_abs = save_dir .. "/" .. code_rel

    pcall(love.filesystem.remove, body_rel)
    pcall(love.filesystem.remove, hdr_rel)
    pcall(love.filesystem.remove, code_rel)

    local curl_bin = (os_name == "Windows") and "curl.exe" or "curl"
    local max_t = tostring(math.max(8, tonumber(timeout_sec) or 20))
    local cmd = string.format(
        "%s -sSL --connect-timeout 6 --max-time %s -H %s -D %s -o %s -w %s %s > %s 2>/dev/null",
        curl_bin,
        max_t,
        quote_arg("User-Agent: LociArena-AutoUpdater/1.0"),
        quote_arg(hdr_abs),
        quote_arg(body_abs),
        quote_arg("%{http_code}"),
        quote_arg(url),
        quote_arg(code_abs)
    )
    if os_name == "Windows" then
        cmd = string.format(
            "%s -sSL --connect-timeout 6 --max-time %s -H %s -D %s -o %s -w %s %s > %s 2>NUL",
            curl_bin,
            max_t,
            quote_arg("User-Agent: LociArena-AutoUpdater/1.0"),
            quote_arg(hdr_abs),
            quote_arg(body_abs),
            quote_arg("%{http_code}"),
            quote_arg(url),
            quote_arg(code_abs)
        )
    end

    os.execute(cmd)
    local status_str = love.filesystem.read(code_rel)
    pcall(love.filesystem.remove, code_rel)
    local http_code = tonumber(trim(status_str or "")) or 0
    if http_code == 0 then
        return nil, "Falha de conexao HTTPS / sem acesso a rede"
    end
    return http_code, nil
end

local function fetch_text(url)
    local cur_url = url
    for _ = 1, 5 do
        if not is_safe_url(cur_url) then
            return nil, "URL de atualizacao invalida"
        end
        local is_https = (cur_url:sub(1, 8) == "https://")
        if not is_https then
            socket_http.TIMEOUT = 6
            local chunks = {}
            local ok, code, headers = socket_http.request({
                url = cur_url,
                sink = ltn12.sink.table(chunks),
                redirect = false,
                headers = { ["User-Agent"] = "LociArena-AutoUpdater/1.0", ["Accept"] = "*/*" },
            })
            local num_code = tonumber(code) or 0
            if not ok or num_code == 0 then
                return nil, "Sem resposta do servidor de atualizacao (" .. tostring(code) .. ")"
            end
            if num_code >= 300 and num_code < 400 then
                local loc = header_ci(headers, "location")
                cur_url = resolve_redirect(cur_url, loc)
                if not cur_url then return nil, "Redirecionamento HTTP sem destino" end
            elseif num_code >= 200 and num_code < 300 then
                return table.concat(chunks), nil
            else
                return nil, "Servidor de atualizacao retornou HTTP " .. tostring(num_code)
            end
        elseif https_mod then
            local code, body, headers = https_mod.request(cur_url, {
                method = "GET",
                headers = { ["User-Agent"] = "LociArena-AutoUpdater/1.0", ["Accept"] = "*/*" },
            })
            local num_code = tonumber(code) or 0
            if num_code == 0 or not body then
                return nil, "Falha de conexao HTTPS (" .. tostring(body or "offline") .. ")"
            end
            if num_code >= 300 and num_code < 400 then
                local loc = header_ci(headers, "location")
                cur_url = resolve_redirect(cur_url, loc)
                if not cur_url then return nil, "Redirecionamento HTTPS sem destino" end
            elseif num_code >= 200 and num_code < 300 then
                return body, nil
            else
                return nil, "Servidor HTTPS retornou HTTP " .. tostring(num_code)
            end
        elseif luasec_https then
            luasec_https.TIMEOUT = 6
            local chunks = {}
            local ok, code, headers = luasec_https.request({
                url = cur_url,
                sink = ltn12.sink.table(chunks),
                headers = { ["User-Agent"] = "LociArena-AutoUpdater/1.0", ["Accept"] = "*/*" },
            })
            local num_code = tonumber(code) or 0
            if not ok or num_code == 0 then
                return nil, "Falha TLS/HTTPS (" .. tostring(code) .. ")"
            end
            if num_code >= 300 and num_code < 400 then
                local loc = header_ci(headers, "location")
                cur_url = resolve_redirect(cur_url, loc)
            elseif num_code >= 200 and num_code < 300 then
                return table.concat(chunks), nil
            else
                return nil, "Servidor HTTPS retornou HTTP " .. tostring(num_code)
            end
        else
            local code, err = curl_request_to_files(cur_url, "updates/manifest_tmp.body", "updates/manifest_tmp.hdr", 12)
            local body = love.filesystem.read("updates/manifest_tmp.body")
            pcall(love.filesystem.remove, "updates/manifest_tmp.body")
            pcall(love.filesystem.remove, "updates/manifest_tmp.hdr")
            if not code then
                return nil, err
            end
            if code >= 200 and code < 300 and body then
                return body, nil
            end
            return nil, "Servidor HTTPS retornou HTTP " .. tostring(code)
        end
    end
    return nil, "Limite de redirecionamentos excedido"
end

local function download_binary(url, out_rel, hdr_rel, known_total)
    local cur_url = url
    love.filesystem.createDirectory("updates")
    pcall(love.filesystem.remove, out_rel)
    pcall(love.filesystem.remove, hdr_rel)

    for _ = 1, 5 do
        if not is_safe_url(cur_url) then
            return false, "URL do pacote invalida"
        end
        local is_https = (cur_url:sub(1, 8) == "https://")

        if not is_https then
            socket_http.TIMEOUT = 15
            local out_file, open_err = love.filesystem.newFile(out_rel, "w")
            if not out_file then
                return false, "Erro ao criar arquivo temporario: " .. tostring(open_err)
            end

            local downloaded = 0
            local total = tonumber(known_total) or nil
            local last_push = 0
            local write_failed = nil

            local function sink(chunk, sink_err)
                if chunk == nil then
                    out_file:close()
                    if sink_err then write_failed = tostring(sink_err) end
                    return nil
                end
                if #chunk > 0 then
                    local ok_w, w_err = out_file:write(chunk)
                    if not ok_w then
                        write_failed = tostring(w_err)
                        out_file:close()
                        return nil, w_err
                    end
                    downloaded = downloaded + #chunk
                    local now = love.timer.getTime()
                    if (now - last_push) >= 0.03 then
                        last_push = now
                        evt_ch:push({ type = "progress", downloaded = downloaded, total = total })
                    end
                end
                return 1
            end

            local ok, code, headers = socket_http.request({
                url = cur_url,
                redirect = false,
                headers = { ["User-Agent"] = "LociArena-AutoUpdater/1.0" },
                sink = function(chunk, err)
                    return sink(chunk, err)
                end,
            })
            pcall(function() out_file:close() end)

            local num_code = tonumber(code) or 0
            if num_code >= 300 and num_code < 400 then
                pcall(love.filesystem.remove, out_rel)
                local loc = header_ci(headers, "location")
                cur_url = resolve_redirect(cur_url, loc)
                if not cur_url then return false, "Redirecionamento de download sem destino" end
            elseif ok and num_code >= 200 and num_code < 300 and not write_failed then
                local hdr_len = tonumber(header_ci(headers, "content-length"))
                evt_ch:push({ type = "progress", downloaded = downloaded, total = hdr_len or total or downloaded })
                return true, nil
            else
                pcall(love.filesystem.remove, out_rel)
                return false, write_failed or ("Falha no download HTTP (" .. tostring(code) .. ")")
            end
        elseif https_mod then
            -- Streaming em blocos de 256 KB via HTTP Range para barra de progresso suave no Android/Desktop
            local out_file, open_err = love.filesystem.newFile(out_rel, "w")
            if not out_file then
                return false, "Erro ao criar arquivo de download: " .. tostring(open_err)
            end

            local CHUNK_SIZE = 262144
            local offset = 0
            local total = tonumber(known_total) or nil

            while true do
                local range_hdr = string.format("bytes=%d-%d", offset, offset + CHUNK_SIZE - 1)
                local code, body, headers = https_mod.request(cur_url, {
                    method = "GET",
                    headers = {
                        ["User-Agent"] = "LociArena-AutoUpdater/1.0",
                        ["Range"] = range_hdr,
                    },
                })
                local num_code = tonumber(code) or 0
                if num_code == 206 and type(body) == "string" and #body > 0 then
                    local cr = header_ci(headers, "content-range")
                    if cr then
                        local parsed_total = tonumber(cr:match("/(%d+)%s*$"))
                        if parsed_total and parsed_total > 0 then
                            total = parsed_total
                        end
                    end
                    local ok_w, w_err = out_file:write(body)
                    if not ok_w then
                        out_file:close()
                        pcall(love.filesystem.remove, out_rel)
                        return false, "Erro de escrita em disco: " .. tostring(w_err)
                    end
                    offset = offset + #body
                    evt_ch:push({ type = "progress", downloaded = offset, total = total })
                    if total and offset >= total then
                        break
                    end
                    if #body < CHUNK_SIZE then
                        break
                    end
                elseif num_code == 200 and type(body) == "string" then
                    -- Servidor ignorou Range e devolveu o arquivo completo de uma vez
                    local ok_w, w_err = out_file:write(body)
                    out_file:close()
                    if not ok_w then
                        pcall(love.filesystem.remove, out_rel)
                        return false, "Erro de escrita em disco: " .. tostring(w_err)
                    end
                    evt_ch:push({ type = "progress", downloaded = #body, total = #body })
                    return true, nil
                elseif offset == 0 and num_code >= 300 and num_code < 400 then
                    out_file:close()
                    local loc = header_ci(headers, "location")
                    cur_url = resolve_redirect(cur_url, loc)
                    if not cur_url then return false, "Redirecionamento HTTPS invalido" end
                    break
                else
                    out_file:close()
                    pcall(love.filesystem.remove, out_rel)
                    return false, "Falha no download HTTPS (codigo " .. tostring(code) .. ")"
                end
            end

            if offset > 0 then
                out_file:close()
                return true, nil
            end
        else
            -- Desktop Love2D 11.5 (Linux/macOS/Windows): download via curl enquanto a main thread monitora o tamanho do arquivo
            local code, err = curl_request_to_files(cur_url, out_rel, hdr_rel, 180)
            if not code then
                pcall(love.filesystem.remove, out_rel)
                return false, err
            end
            if code >= 200 and code < 300 then
                local info = love.filesystem.getInfo(out_rel)
                local sz = info and info.size or 0
                evt_ch:push({ type = "progress", downloaded = sz, total = sz })
                return true, nil
            end
            pcall(love.filesystem.remove, out_rel)
            return false, "Falha ao baixar pacote HTTPS (HTTP " .. tostring(code) .. ")"
        end
    end

    return false, "Limite de redirecionamentos excedido no download"
end

if mode == "check" then
    local body, err = fetch_text(primary_url)
    local used_url = primary_url
    if not body and fallback_url and fallback_url ~= "" and fallback_url ~= primary_url then
        local fb_body, fb_err = fetch_text(fallback_url)
        if fb_body then
            body = fb_body
            used_url = fallback_url
            err = nil
        else
            err = err or fb_err
        end
    end

    if not body then
        evt_ch:push({ type = "check_error", error = tostring(err or "Erro de rede ao consultar manifesto") })
        return
    end

    -- Se for resposta da GitHub API, busca tambem version.json ou SHA256SUMS.txt caso referenciados nos assets
    local aux_files = {}
    if body:find('"tag_name"', 1, true) and body:find('"assets"', 1, true) then
        for asset_url in body:gmatch('"browser_download_url"%s*:%s*"([^"]+)"') do
            local lower_u = string.lower(asset_url)
            if lower_u:match("version%.json$") or lower_u:match("sha256sums%.txt$") then
                local aux_body = fetch_text(asset_url)
                if aux_body then
                    aux_files[asset_url] = aux_body
                end
            end
        end
    end

    evt_ch:push({
        type = "check_done",
        body = body,
        source_url = used_url,
        aux_files = aux_files,
    })
elseif mode == "download" then
    local ok, err = download_binary(primary_url, dest_rel, headers_rel, expected_size)
    if ok then
        evt_ch:push({ type = "download_done", path = dest_rel })
    else
        evt_ch:push({ type = "download_error", error = tostring(err or "Falha no download da atualizacao") })
    end
end
]]

function AutoUpdater.new(opts)
    opts = opts or {}
    local self = setmetatable({}, AutoUpdater)

    local env_url = os.getenv and os.getenv("LOCI_UPDATE_URL")
    self.manifest_url = trim(opts.manifest_url or (env_url and env_url ~= "" and env_url) or Version.DEFAULT_MANIFEST_URL)
    self.fallback_api_url = (opts.fallback_api_url ~= false)
        and (opts.fallback_api_url or (self.manifest_url == Version.DEFAULT_MANIFEST_URL and Version.GITHUB_API_LATEST_URL or nil))
        or nil

    self.current_version = Version.normalize(opts.current_version) or Version.get_active_version()
    self.native_abi = tonumber(opts.native_abi) or Version.NATIVE_ABI
    self.allow_auto_fallback = (opts.allow_auto_fallback ~= false)
    self.fallback_delay_sec = tonumber(opts.fallback_delay_sec) or AutoUpdater.DEFAULT_CHECK_FALLBACK_SEC
    self.restart_delay_sec = tonumber(opts.restart_delay_sec) or AutoUpdater.RESTART_DELAY_SEC

    -- Hooks injetaveis para testes automatizados sem depender de rede externa ou reinicio real do processo
    self.transport = opts.transport
    self.fs = opts.fs
    self.on_complete = opts.on_complete
    self.on_restart = opts.on_restart

    self.state = "idle" -- idle | checking | up_to_date | downloading | verifying | applying | apk_required | error
    self.status_message = ""
    self.error_kind = nil
    self.manifest = nil
    self.downloaded_bytes = 0
    self.total_bytes = nil
    self.progress = 0
    self.fallback_remaining = nil
    self.restart_remaining = nil
    self._thread = nil
    self._evt_channel = nil

    return self
end

function AutoUpdater:_fs_read(path)
    if self.fs and self.fs.read then return self.fs.read(path) end
    if love and love.filesystem and love.filesystem.read then
        local content = love.filesystem.read(path)
        return content
    end
    return nil
end

function AutoUpdater:_fs_write(path, data)
    if self.fs and self.fs.write then return self.fs.write(path, data) end
    if love and love.filesystem and love.filesystem.write then
        if love.filesystem.createDirectory then
            local dir = path:match("^(.*)/[^/]+$")
            if dir then pcall(love.filesystem.createDirectory, dir) end
        end
        return love.filesystem.write(path, data)
    end
    return false
end

function AutoUpdater:_fs_remove(path)
    if self.fs and self.fs.remove then return self.fs.remove(path) end
    if love and love.filesystem and love.filesystem.remove then
        return pcall(love.filesystem.remove, path)
    end
    return false
end

function AutoUpdater:_fs_get_info(path)
    if self.fs and self.fs.getInfo then return self.fs.getInfo(path) end
    if love and love.filesystem and love.filesystem.getInfo then
        local ok, info = pcall(love.filesystem.getInfo, path)
        return ok and info or nil
    end
    return nil
end

function AutoUpdater:_wait_worker()
    if self._thread then
        if self._thread.isRunning and self._thread:isRunning() and self._thread.wait then
            pcall(function() self._thread:wait() end)
        end
        self._thread = nil
    end
end

function AutoUpdater:_enter_error(kind, message, enable_auto_fallback)
    self:_wait_worker()
    self.state = "error"
    self.error_kind = kind
    self.status_message = tostring(message or "Falha ao atualizar")
    if enable_auto_fallback and self.allow_auto_fallback then
        self.fallback_remaining = self.fallback_delay_sec
    else
        self.fallback_remaining = nil
    end
end

function AutoUpdater:_finish_without_update(reason)
    self:_wait_worker()
    if self.on_complete then
        self.on_complete(reason or "up_to_date", self.manifest)
    end
end

function AutoUpdater:_handle_manifest_loaded(raw_body, source_url, aux_files)
    local fetch_aux = function(u)
        if type(aux_files) == "table" and aux_files[u] then
            return aux_files[u]
        end
        if self.transport and self.transport.fetch_text then
            return self.transport.fetch_text(u)
        end
        return nil
    end

    local manifest, parse_err = AutoUpdater.parse_manifest_payload(raw_body, source_url, fetch_aux)
    if not manifest then
        self:_enter_error("network_check", "Manifesto invalido: " .. tostring(parse_err), true)
        return
    end

    self.manifest = manifest

    if not Version.is_newer(manifest.version, self.current_version) then
        self.state = "up_to_date"
        self.progress = 1.0
        self.status_message = string.format("Jogo atualizado (v%s).", tostring(self.current_version))
        self:_finish_without_update("up_to_date")
        return
    end

    -- Verifica se a nova versao exige reinstalacao de APK nativo (ex.: mudanca de ABI C/JNI ou release somente APK)
    if (manifest.min_native_abi and manifest.min_native_abi > self.native_abi) or (not manifest.url and manifest.apk_url) then
        self.state = "apk_required"
        self.status_message = string.format(
            "A versao v%s requer instalacao do novo pacote nativo (APK).",
            tostring(manifest.version)
        )
        return
    end

    if not manifest.url or not AutoUpdater.is_safe_http_url(manifest.url) then
        self:_enter_error("network_check", "Manifesto v" .. tostring(manifest.version) .. " nao contem URL valida do pacote .love", false)
        return
    end

    if not manifest.sha256 then
        self:_enter_error("network_check", "Manifesto v" .. tostring(manifest.version) .. " sem hash SHA-256 para validacao de seguranca", false)
        return
    end

    self:start_download()
end

function AutoUpdater:start_check(opts)
    opts = opts or {}
    if opts.manifest_url and trim(opts.manifest_url) ~= "" then
        self.manifest_url = trim(opts.manifest_url)
    end
    if opts.allow_auto_fallback ~= nil then
        self.allow_auto_fallback = (opts.allow_auto_fallback == true)
    end

    self:_wait_worker()
    self.state = "checking"
    self.error_kind = nil
    self.manifest = nil
    self.downloaded_bytes = 0
    self.total_bytes = nil
    self.progress = 0
    self.fallback_remaining = nil
    self.restart_remaining = nil
    self.status_message = "Verificando atualizacoes..."

    -- Modo sincrono/injetado para testes unitarios
    if self.transport then
        local body, err = self.transport.fetch_text(self.manifest_url)
        local used_url = self.manifest_url
        if not body and self.fallback_api_url then
            body, err = self.transport.fetch_text(self.fallback_api_url)
            used_url = self.fallback_api_url
        end
        if not body then
            self:_enter_error("network_check", tostring(err or "Sem conexao com servidor de atualizacoes"), true)
            return
        end
        self:_handle_manifest_loaded(body, used_url, nil)
        return
    end

    if not (love and love.thread and love.thread.newThread and love.thread.getChannel) then
        self.state = "up_to_date"
        self:_finish_without_update("threads_unavailable")
        return
    end

    self._evt_channel = love.thread.getChannel("loci_updater_evt")
    self._evt_channel:clear()
    self._thread = love.thread.newThread(WORKER_THREAD_CODE)
    self._thread:start("check", self.manifest_url, self.fallback_api_url or "")
end

function AutoUpdater:start_download()
    if not self.manifest or not self.manifest.url then
        self:_enter_error("network_download", "Nenhum pacote de atualizacao selecionado", false)
        return
    end

    self:_wait_worker()
    self.state = "downloading"
    self.error_kind = nil
    self.downloaded_bytes = 0
    self.total_bytes = self.manifest.size
    self.progress = 0
    self.fallback_remaining = nil
    self.status_message = string.format("Baixando atualizacao v%s...", tostring(self.manifest.version))

    self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
    self:_fs_remove(OtaBootstrap.HEADERS_TEMP)

    if self.transport then
        local bytes, err = self.transport.download_bytes(self.manifest.url, function(dl, tot)
            self.downloaded_bytes = dl
            self.total_bytes = tot or self.total_bytes
            if self.total_bytes and self.total_bytes > 0 then
                self.progress = math.max(0, math.min(1, dl / self.total_bytes))
            end
        end)
        if not bytes then
            self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
            self:_enter_error("network_download", tostring(err or "Falha de rede durante o download"), false)
            return
        end
        self:_fs_write(OtaBootstrap.STAGING_PACKAGE, bytes)
        self:_verify_and_stage_package()
        return
    end

    self._evt_channel = love.thread.getChannel("loci_updater_evt")
    self._evt_channel:clear()
    self._thread = love.thread.newThread(WORKER_THREAD_CODE)
    self._thread:start(
        "download",
        self.manifest.url,
        "",
        OtaBootstrap.STAGING_PACKAGE,
        OtaBootstrap.HEADERS_TEMP,
        self.manifest.size or 0
    )
end

function AutoUpdater:_verify_and_stage_package()
    self:_wait_worker()
    self.state = "verifying"
    self.progress = 1.0
    self.status_message = "Validando integridade SHA-256 do pacote..."

    local pkg_bytes = self:_fs_read(OtaBootstrap.STAGING_PACKAGE)
    if type(pkg_bytes) ~= "string" or #pkg_bytes == 0 then
        self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
        self:_enter_error("corrupt_package", "Arquivo de atualizacao vazio ou inacessivel", false)
        return false
    end

    local ok_hash, _, hash_err = Sha256.verify(pkg_bytes, self.manifest.sha256)
    if not ok_hash then
        self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
        self:_enter_error("checksum_mismatch", tostring(hash_err), false)
        return false
    end

    local ok_zip, zip_err = AutoUpdater.validate_love_archive_bytes(pkg_bytes)
    if not ok_zip then
        self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
        self:_enter_error("corrupt_package", tostring(zip_err), false)
        return false
    end

    -- Se estivermos no Love2D real, valida tambem que o PhysFS consegue montar e localizar main.lua
    if not self.fs and love and love.filesystem and love.filesystem.mount and love.filesystem.unmount then
        local probe_mount = "__ota_verify_probe__"
        local ok_m, mounted = pcall(love.filesystem.mount, OtaBootstrap.STAGING_PACKAGE, probe_mount, true)
        if not ok_m or not mounted then
            self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
            self:_enter_error("corrupt_package", "Pacote .love nao pode ser montado pelo Love2D", false)
            return false
        end
        local main_info = love.filesystem.getInfo(probe_mount .. "/main.lua")
        pcall(love.filesystem.unmount, OtaBootstrap.STAGING_PACKAGE)
        if not main_info then
            self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
            self:_enter_error("corrupt_package", "Pacote .love sem entrypoint main.lua na raiz", false)
            return false
        end
    end

    -- Substituicao atomica: grava updates/current.love + updates/active_manifest.json
    self.state = "applying"
    self.status_message = string.format("Atualizacao v%s verificada! Aplicando e reiniciando...", tostring(self.manifest.version))

    if not self.fs and love and love.filesystem and love.filesystem.unmount then
        pcall(love.filesystem.unmount, OtaBootstrap.CURRENT_PACKAGE)
    end

    local ok_write = self:_fs_write(OtaBootstrap.CURRENT_PACKAGE, pkg_bytes)
    if not ok_write then
        self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
        self:_enter_error("corrupt_package", "Falha ao gravar updates/current.love no armazenamento local", false)
        return false
    end

    local active_record = {
        version = self.manifest.version,
        sha256 = self.manifest.sha256,
        size = #pkg_bytes,
        min_native_abi = self.manifest.min_native_abi or 1,
        notes = self.manifest.notes or "",
        applied_at = os.time(),
        just_applied = true,
    }
    local manifest_json = OtaBootstrap.encode_manifest_json(active_record)
    local ok_meta = self:_fs_write(OtaBootstrap.ACTIVE_MANIFEST, manifest_json)
    self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
    self:_fs_remove(OtaBootstrap.HEADERS_TEMP)

    if not ok_meta then
        self:_enter_error("corrupt_package", "Falha ao salvar manifesto de ativacao da atualizacao", false)
        return false
    end

    self.restart_remaining = self.restart_delay_sec
    if self.restart_remaining <= 0 then
        self:_trigger_restart()
    end
    return true
end

function AutoUpdater:_trigger_restart()
    self:_wait_worker()
    if self.on_restart then
        self.on_restart(self.manifest)
        return
    end
    if love and love.event and love.event.quit then
        love.event.quit("restart")
    end
end

function AutoUpdater:update(dt)
    dt = tonumber(dt) or 0

    -- Verifica falha inesperada de runtime na thread de rede
    if self._thread and self._thread.getError then
        local thread_err = self._thread:getError()
        if thread_err then
            local kind = (self.state == "downloading") and "network_download" or "network_check"
            self:_enter_error(kind, "Erro interno de rede: " .. tostring(thread_err), kind == "network_check")
            return
        end
    end

    -- Consome eventos da love.thread
    if self._evt_channel then
        while true do
            local ev = self._evt_channel:pop()
            if not ev then break end

            if ev.type == "progress" then
                self.downloaded_bytes = tonumber(ev.downloaded) or self.downloaded_bytes
                if ev.total and tonumber(ev.total) and tonumber(ev.total) > 0 then
                    self.total_bytes = tonumber(ev.total)
                end
                if self.total_bytes and self.total_bytes > 0 then
                    self.progress = math.max(0, math.min(1, self.downloaded_bytes / self.total_bytes))
                end
            elseif ev.type == "check_done" then
                self:_wait_worker()
                self:_handle_manifest_loaded(ev.body, ev.source_url, ev.aux_files)
                return
            elseif ev.type == "check_error" then
                self:_enter_error("network_check", ev.error, true)
                return
            elseif ev.type == "download_done" then
                self:_verify_and_stage_package()
                return
            elseif ev.type == "download_error" then
                self:_fs_remove(OtaBootstrap.STAGING_PACKAGE)
                self:_fs_remove(OtaBootstrap.HEADERS_TEMP)
                self:_enter_error("network_download", ev.error, false)
                return
            end
        end
    end

    -- Monitoramento em tempo real do arquivo .part (para o backend curl no Desktop Love2D 11.5)
    if self.state == "downloading" and self._thread and self._thread.isRunning and self._thread:isRunning() then
        if not self.total_bytes or self.total_bytes <= 0 then
            local hdr_raw = self:_fs_read(OtaBootstrap.HEADERS_TEMP)
            local parsed_len = AutoUpdater.parse_last_content_length(hdr_raw)
            if parsed_len and parsed_len > 0 then
                self.total_bytes = parsed_len
            end
        end
        local part_info = self:_fs_get_info(OtaBootstrap.STAGING_PACKAGE)
        if part_info and type(part_info.size) == "number" and part_info.size > self.downloaded_bytes then
            self.downloaded_bytes = part_info.size
            if self.total_bytes and self.total_bytes > 0 then
                self.progress = math.max(0, math.min(1, self.downloaded_bytes / self.total_bytes))
            end
        end
    end

    -- Contagem regressiva para reinicio apos aplicar pacote .love
    if self.state == "applying" and self.restart_remaining ~= nil then
        self.restart_remaining = self.restart_remaining - dt
        if self.restart_remaining <= 0 then
            self.restart_remaining = nil
            self:_trigger_restart()
        end
        return
    end

    -- Fallback automatico seguro quando offline na verificacao inicial
    if self.state == "error" and self.fallback_remaining ~= nil then
        self.fallback_remaining = self.fallback_remaining - dt
        if self.fallback_remaining <= 0 then
            self.fallback_remaining = nil
            self:_finish_without_update("offline_fallback")
        end
    end
end

function AutoUpdater:retry()
    if self.state == "error" and (self.error_kind == "network_download" or self.error_kind == "checksum_mismatch" or self.error_kind == "corrupt_package") and self.manifest then
        self:start_download()
    else
        self:start_check({ allow_auto_fallback = false })
    end
end

function AutoUpdater:skip_or_continue()
    self.fallback_remaining = nil
    self:_finish_without_update("skipped")
end

function AutoUpdater:open_apk_download()
    if self.manifest and self.manifest.apk_url and love and love.system and love.system.openURL then
        pcall(love.system.openURL, self.manifest.apk_url)
        return true
    end
    return false
end

function AutoUpdater:get_snapshot()
    return {
        state = self.state,
        status_message = self.status_message,
        error_kind = self.error_kind,
        current_version = self.current_version,
        target_version = self.manifest and self.manifest.version or nil,
        notes = self.manifest and self.manifest.notes or nil,
        apk_url = self.manifest and self.manifest.apk_url or nil,
        downloaded_bytes = self.downloaded_bytes,
        total_bytes = self.total_bytes,
        progress = self.progress,
        fallback_remaining = self.fallback_remaining,
        manifest_url = self.manifest_url,
    }
end

return AutoUpdater
