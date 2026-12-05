local ApkUpdater = {}

function ApkUpdater.load()
    local ok, native = pcall(require, "arena_updater")
    if not ok then
        -- Android resolves the actual APK library name through its native linker.
        local loader = package.loadlib("libarena_updater.so", "luaopen_arena_updater")
        if loader then
            ok, native = pcall(loader)
        end
    end
    if ok and type(native) == "table" then
        local version = native.version()
        if version then
            return native, version
        end
    end
    print("[APK] Atualizador Android indisponível nesta build.")
end

return ApkUpdater
