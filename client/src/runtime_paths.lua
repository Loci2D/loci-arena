-- Runtime path resolution for native C modules (lua-protobuf) and
-- ConnectScreen startup policy across desktop (fused/unfused) and mobile builds.

local M = {}

local function is_non_empty(val)
    return type(val) == "string" and val ~= ""
end

local function normalize_dir(path)
    if not is_non_empty(path) then
        return nil
    end
    if path == "/" then
        return "/"
    end
    if path:match("^[A-Za-z]:[/\\]$") then
        return path:sub(1, 2) .. "\\"
    end
    local trimmed = path:gsub("[/\\]+$", "")
    if trimmed == "" then
        return "/"
    end
    if trimmed:match("^[A-Za-z]:$") then
        return trimmed .. "\\"
    end
    return trimmed
end

local function dirname(path)
    if not is_non_empty(path) then
        return nil
    end
    local clean = path:gsub("[/\\]+$", "")
    local parent = clean:match("^(.*)[/\\][^/\\]+$")
    if not parent or parent == "" then
        if clean:sub(1, 1) == "/" then
            return "/"
        end
        return nil
    end
    return normalize_dir(parent)
end

local function join(dir, rel, sep)
    if not is_non_empty(dir) then
        return nil
    end
    local s = sep or "/"
    local clean_dir = normalize_dir(dir)
    if not clean_dir then
        return nil
    end
    local clean_rel = rel:gsub("^[/\\]+", ""):gsub("[/\\]+", s)
    if clean_dir == "/" then
        return "/" .. clean_rel
    end
    if clean_dir:sub(-1) == "\\" or clean_dir:sub(-1) == "/" then
        return clean_dir .. clean_rel
    end
    return clean_dir .. s .. clean_rel
end

local function add_unique(list, seen, entry)
    if is_non_empty(entry) and not seen[entry] then
        seen[entry] = true
        table.insert(list, entry)
    end
end

local function safe_love_os()
    if love and love.system and type(love.system.getOS) == "function" then
        local ok, val = pcall(love.system.getOS)
        if ok and is_non_empty(val) then
            return val
        end
    end
    return nil
end

local function safe_love_source()
    if love and love.filesystem and type(love.filesystem.getSource) == "function" then
        local ok, val = pcall(love.filesystem.getSource)
        if ok and is_non_empty(val) then
            return val
        end
    end
    return nil
end

local function safe_love_source_base()
    if love and love.filesystem and type(love.filesystem.getSourceBaseDirectory) == "function" then
        local ok, val = pcall(love.filesystem.getSourceBaseDirectory)
        if ok and is_non_empty(val) then
            return val
        end
    end
    return nil
end

function M.build_native_cpaths(opts)
    opts = opts or {}
    local os_name = opts.os_name or safe_love_os()
    local source = opts.source or safe_love_source()
    local source_base = opts.source_base or safe_love_source_base()
    local appdir = opts.appdir
    if appdir == nil and os and type(os.getenv) == "function" then
        appdir = os.getenv("APPDIR")
    end

    local patterns = {}
    local seen = {}

    if os_name == "Windows" then
        if is_non_empty(source_base) then
            add_unique(patterns, seen, join(source_base, "?.dll", "\\"))
            add_unique(patterns, seen, join(source_base, "lib\\?.dll", "\\"))
            add_unique(patterns, seen, join(source_base, "loci2d\\lib\\?.dll", "\\"))
        end
        local src_dir = dirname(source)
        if is_non_empty(src_dir) then
            add_unique(patterns, seen, join(src_dir, "?.dll", "\\"))
            add_unique(patterns, seen, join(src_dir, "lib\\?.dll", "\\"))
        end
    elseif os_name == "OS X" then
        if is_non_empty(source) then
            local contents_dir = source:match("^(.*[/\\]Contents)[/\\]Resources[/\\]?")
            if is_non_empty(contents_dir) then
                local res_dir = join(contents_dir, "Resources", "/")
                add_unique(patterns, seen, join(contents_dir, "Frameworks/?.dylib", "/"))
                add_unique(patterns, seen, join(contents_dir, "Frameworks/?.so", "/"))
                add_unique(patterns, seen, join(res_dir, "?.dylib", "/"))
                add_unique(patterns, seen, join(res_dir, "?.so", "/"))
                add_unique(patterns, seen, join(res_dir, "lib/?.dylib", "/"))
            elseif source:match("%.app[/\\]?$") then
                local app_root = normalize_dir(source)
                add_unique(patterns, seen, join(app_root, "Contents/Frameworks/?.dylib", "/"))
                add_unique(patterns, seen, join(app_root, "Contents/Frameworks/?.so", "/"))
                add_unique(patterns, seen, join(app_root, "Contents/Resources/?.dylib", "/"))
            end

            local src_dir = dirname(source)
            if is_non_empty(src_dir) then
                add_unique(patterns, seen, join(src_dir, "?.dylib", "/"))
                add_unique(patterns, seen, join(src_dir, "?.so", "/"))
                add_unique(patterns, seen, join(src_dir, "lib/?.dylib", "/"))
            end
        end

        if is_non_empty(source_base) then
            add_unique(patterns, seen, join(source_base, "?.dylib", "/"))
            add_unique(patterns, seen, join(source_base, "?.so", "/"))
            add_unique(patterns, seen, join(source_base, "lib/?.dylib", "/"))
            add_unique(patterns, seen, join(source_base, "loci2d/lib/?.dylib", "/"))
        end
    elseif os_name == "Linux" then
        if is_non_empty(appdir) then
            add_unique(patterns, seen, join(appdir, "lib/lua/5.1/?.so", "/"))
            add_unique(patterns, seen, join(appdir, "lib/?.so", "/"))
        end
        if is_non_empty(source_base) then
            add_unique(patterns, seen, join(source_base, "?.so", "/"))
            add_unique(patterns, seen, join(source_base, "lib/?.so", "/"))
            add_unique(patterns, seen, join(source_base, "loci2d/lib/?.so", "/"))
        end
        local src_dir = dirname(source)
        if is_non_empty(src_dir) then
            add_unique(patterns, seen, join(src_dir, "?.so", "/"))
            add_unique(patterns, seen, join(src_dir, "lib/?.so", "/"))
        end
    else
        if is_non_empty(source_base) then
            add_unique(patterns, seen, join(source_base, "?.so", "/"))
            add_unique(patterns, seen, join(source_base, "?.dylib", "/"))
            add_unique(patterns, seen, join(source_base, "?.dll", "/"))
        end
    end

    return patterns
end

function M.apply_native_cpaths(opts)
    local candidates = M.build_native_cpaths(opts)
    local current = package.cpath or ""
    local to_prepend = {}

    for _, pat in ipairs(candidates) do
        if not current:find(pat, 1, true) then
            table.insert(to_prepend, pat)
        end
    end

    if #to_prepend > 0 then
        local prefix = table.concat(to_prepend, ";")
        if current ~= "" then
            package.cpath = prefix .. ";" .. current
        else
            package.cpath = prefix
        end
    end

    return package.cpath
end

function M.should_show_connect_screen(opts)
    opts = opts or {}
    local arg = opts.arg
    local has_connect_ui = false
    local has_quick_connect = false

    if type(arg) == "table" then
        for _, v in ipairs(arg) do
            if v == "--connect-ui" then
                has_connect_ui = true
            elseif v == "--quick-connect" then
                has_quick_connect = true
            end
        end
    end

    if has_connect_ui or opts.env_connect_ui == "1" then
        return true
    end
    if has_quick_connect or opts.env_connect_ui == "0" then
        return false
    end
    if opts.is_mobile then
        return true
    end
    if opts.is_fused then
        return not is_non_empty(opts.env_server_ip)
    end
    return false
end

return M
