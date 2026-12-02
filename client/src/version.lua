-- Versionamento do cliente Loci Arena e utilitarios SemVer
-- Usado pelo Auto-Updater, OtaBootstrap e validacao de compatibilidade com o servidor.

local Version = {}

-- Versao embutida no pacote base (atualizada pelo scripts/package_love.sh no build/release)
Version.EMBEDDED_VERSION = "0.3.2"

-- Revisao de ABI nativa (libpb.so / love-android). Incrementar apenas quando um novo APK
-- nativo for obrigatorio para rodar o pacote .love.
Version.NATIVE_ABI = 1

-- Repositorio oficial para consulta de releases e manifesto remoto padrao
Version.GITHUB_REPO = "Loci2D/loci-arena"
Version.DEFAULT_MANIFEST_URL = "https://github.com/Loci2D/loci-arena/releases/latest/download/version.json"
Version.GITHUB_API_LATEST_URL = "https://api.github.com/repos/Loci2D/loci-arena/releases/latest"

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function Version.normalize(raw)
    if raw == nil then return nil end
    local s = trim(raw)
    if s == "" then return nil end
    s = s:gsub("^[vV]", "")
    return s
end

-- Faz parse de SemVer: "v1.2.3-rc.1+build" -> { major=1, minor=2, patch=3, prerelease="rc.1", raw="1.2.3-rc.1" }
-- Tambem aceita curingas em regras de compatibilidade ("0.3.x" ou "0.3.*").
function Version.parse(raw)
    local norm = Version.normalize(raw)
    if not norm then return nil end

    -- Remove metadados de build (+...)
    local without_build = norm:gsub("%+.*$", "")
    local core, prerelease = without_build:match("^([^%-]+)%-(.+)$")
    if not core then
        core = without_build
    end

    local maj_s, min_s, pat_s = core:match("^([^%.]+)%.([^%.]+)%.([^%.]+)$")
    if not maj_s then
        maj_s, min_s = core:match("^([^%.]+)%.([^%.]+)$")
        pat_s = "0"
    end
    if not maj_s then
        return nil
    end

    local function parse_part(part)
        if part == "x" or part == "X" or part == "*" then
            return nil, true
        end
        local n = tonumber(part)
        if not n or n < 0 or math.floor(n) ~= n then
            return nil, false
        end
        return n, false
    end

    local maj, maj_wild = parse_part(maj_s)
    local min, min_wild = parse_part(min_s)
    local pat, pat_wild = parse_part(pat_s)

    if (maj == nil and not maj_wild) or (min == nil and not min_wild) or (pat == nil and not pat_wild) then
        return nil
    end

    return {
        major = maj,
        minor = min,
        patch = pat,
        major_wild = maj_wild,
        minor_wild = min_wild,
        patch_wild = pat_wild,
        prerelease = prerelease,
        raw = without_build,
    }
end

local function split_prerelease(pre)
    local parts = {}
    for token in tostring(pre):gmatch("[^%.]+") do
        table.insert(parts, token)
    end
    return parts
end

local function compare_prerelease(a_pre, b_pre)
    if a_pre == b_pre then return 0 end
    -- SemVer 2.0.0: release estavel (sem prerelease) > prerelease (ex: 0.3.2 > 0.3.2-dev.abc)
    if not a_pre or a_pre == "" then return 1 end
    if not b_pre or b_pre == "" then return -1 end

    local ap = split_prerelease(a_pre)
    local bp = split_prerelease(b_pre)
    local len = math.max(#ap, #bp)

    for i = 1, len do
        local ai, bi = ap[i], bp[i]
        if ai == nil then return -1 end
        if bi == nil then return 1 end
        if ai ~= bi then
            local an, bn = tonumber(ai), tonumber(bi)
            if an and bn then
                return (an < bn) and -1 or 1
            elseif an then
                return -1 -- identificadores numericos tem menor precedencia que alfanumericos
            elseif bn then
                return 1
            else
                return (ai < bi) and -1 or 1
            end
        end
    end
    return 0
end

-- Retorna -1 se a < b, 0 se a == b, 1 se a > b, ou nil se invalido
function Version.compare(a_raw, b_raw)
    local a = type(a_raw) == "table" and a_raw or Version.parse(a_raw)
    local b = type(b_raw) == "table" and b_raw or Version.parse(b_raw)
    if not a or not b then return nil end
    if a.major_wild or a.minor_wild or a.patch_wild or b.major_wild or b.minor_wild or b.patch_wild then
        return nil
    end

    if a.major ~= b.major then return (a.major < b.major) and -1 or 1 end
    if a.minor ~= b.minor then return (a.minor < b.minor) and -1 or 1 end
    if a.patch ~= b.patch then return (a.patch < b.patch) and -1 or 1 end

    return compare_prerelease(a.prerelease, b.prerelease)
end

function Version.is_newer(candidate, current)
    local cmp = Version.compare(candidate, current)
    return cmp == 1
end

-- Verifica se `client_ver` atende a `required_ver` exigida pelo servidor.
-- Suporta igualdade exata ("0.3.2"), curingas ("0.3.x", "0.3.*") e prefixo minimo (">=0.3.2").
function Version.is_compatible(client_ver, required_ver)
    local req_norm = trim(required_ver or "")
    if req_norm == "" or req_norm == "*" or req_norm == "any" then
        return true
    end

    local min_expr = req_norm:match("^>=%s*(.+)$")
    if min_expr then
        local cmp = Version.compare(client_ver, min_expr)
        return cmp ~= nil and cmp >= 0
    end

    local c = Version.parse(client_ver)
    local r = Version.parse(req_norm)
    if not c or not r then
        -- Fallback literal caso a versao use tag customizada nao-SemVer
        return Version.normalize(client_ver) == Version.normalize(req_norm)
    end

    if not r.major_wild and c.major ~= r.major then return false end
    if not r.minor_wild and c.minor ~= r.minor then return false end
    if not r.patch_wild and c.patch ~= r.patch then return false end

    if not (r.major_wild or r.minor_wild or r.patch_wild) then
        return compare_prerelease(c.prerelease, r.prerelease) == 0
    end
    return true
end

function Version.get_active_version()
    if _G.__LOCI_OTA_ACTIVE and type(_G.__LOCI_OTA_ACTIVE.version) == "string" and _G.__LOCI_OTA_ACTIVE.version ~= "" then
        return _G.__LOCI_OTA_ACTIVE.version
    end
    local env_ver = os.getenv and os.getenv("LOCI_CLIENT_VERSION")
    if env_ver and trim(env_ver) ~= "" then
        return Version.normalize(env_ver)
    end
    return Version.EMBEDDED_VERSION
end

function Version.is_ota_active()
    return type(_G.__LOCI_OTA_ACTIVE) == "table" and _G.__LOCI_OTA_ACTIVE.version ~= nil
end

function Version.get_display_label()
    local v = Version.get_active_version()
    if Version.is_ota_active() then
        return "v" .. tostring(v) .. " (OTA)"
    end
    return "v" .. tostring(v)
end

return Version
