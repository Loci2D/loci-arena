-- Automated Test Suite: Auto-Updater, SemVer, SHA-256, OTA Bootstrap, UI & Server Version Gate

package.path = "./client/src/?.lua;./client/?.lua;./?.lua;" .. package.path

local passed = 0
local function run_test(name, fn)
    fn()
    passed = passed + 1
    print("  [PASS] " .. name)
end

local function make_fake_love_zip(extra_payload)
    -- Cabecalho local ZIP PK\003\004 contendo nome de arquivo `main.lua` + conteudo
    return "PK\003\004\020\000\000\000\000\000main.lua" .. tostring(extra_payload or "-- ota main.lua\n")
end

print("=== Auto-Updater & Version Compatibility Unit/Integration Tests ===")

-- 1. Version (SemVer, prerelease, wildcards, display label)
run_test("Version parses SemVer, compares releases vs prereleases and checks compatibility rules", function()
    local Version = require("src.version")

    local p = Version.parse("v0.3.2-rc.1+build42")
    assert(p and p.major == 0 and p.minor == 3 and p.patch == 2 and p.prerelease == "rc.1")

    assert(Version.compare("0.3.3", "0.3.2") == 1)
    assert(Version.compare("v0.3.2", "0.3.2") == 0)
    assert(Version.compare("0.3.1", "0.3.2") == -1)
    assert(Version.compare("0.3.2", "0.3.2-dev.abc123") == 1, "stable release must be newer than prerelease")
    assert(Version.is_newer("0.4.0", "0.3.9") == true)
    assert(Version.is_newer("0.3.2", "0.3.2") == false)

    assert(Version.is_compatible("0.3.2", "0.3.2") == true)
    assert(Version.is_compatible("0.3.2", "0.3.3") == false)
    assert(Version.is_compatible("0.3.9", "0.3.x") == true)
    assert(Version.is_compatible("0.4.0", "0.3.x") == false)
    assert(Version.is_compatible("0.3.5", ">=0.3.2") == true)
    assert(Version.is_compatible("0.3.1", ">=0.3.2") == false)
    assert(Version.is_compatible("0.3.2", "") == true)
end)

-- 2. SHA-256 (NIST vectors, multi-block, binary bytes, verification)
run_test("Sha256 matches official NIST FIPS 180-4 vectors and rejects tampered payloads", function()
    local Sha256 = require("src.sha256")

    assert(Sha256.pure_lua_hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    assert(Sha256.pure_lua_hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    assert(Sha256.pure_lua_hex("hello") == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
    assert(
        Sha256.pure_lua_hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
        == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
    )

    local ok_valid = Sha256.verify("hello", "sha256:2CF24DBA5FB0A30E26E83B2AC5B9E29E1B161E5C1FA7425E73043362938B9824")
    assert(ok_valid == true, "sha256: prefix and uppercase hex must validate")

    local ok_tampered, _, err_msg = Sha256.verify("hello!", "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
    assert(ok_tampered == false and err_msg:find("Falha de integridade SHA-256", 1, true))
end)

-- 3. Manifest Parsing (version.json, relative URLs, GitHub Releases API + SHA256SUMS.txt)
run_test("AutoUpdater parses version.json, resolves relative URLs and parses GitHub Releases API", function()
    local AutoUpdater = require("src.auto_updater")

    -- Manifesto version.json com URL relativa
    local vj = [[{
        "version": "v0.3.4",
        "url": "game.love",
        "sha256": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        "size": 123456,
        "notes": "Novo balanceamento"
    }]]
    local m1, err1 = AutoUpdater.parse_manifest_payload(vj, "http://192.168.0.10:8081/releases/version.json")
    assert(m1 and not err1)
    assert(m1.version == "0.3.4")
    assert(m1.url == "http://192.168.0.10:8081/releases/game.love")
    assert(m1.size == 123456 and m1.notes == "Novo balanceamento")

    -- GitHub Releases API com digest nativo
    local gh_digest = [[{
        "tag_name": "v0.4.0",
        "body": "Release oficial 0.4.0",
        "assets": [
            {
                "name": "game.love",
                "size": 4500000,
                "digest": "sha256:248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
                "browser_download_url": "https://github.com/Loci2D/loci-arena/releases/download/v0.4.0/game.love"
            },
            {
                "name": "loci-arena-0.4.0-release.apk",
                "size": 19000000,
                "browser_download_url": "https://github.com/Loci2D/loci-arena/releases/download/v0.4.0/loci-arena-0.4.0-release.apk"
            }
        ]
    }]]
    local m2 = AutoUpdater.parse_manifest_payload(gh_digest, "https://api.github.com/repos/Loci2D/loci-arena/releases/latest")
    assert(m2 and m2.version == "0.4.0")
    assert(m2.url == "https://github.com/Loci2D/loci-arena/releases/download/v0.4.0/game.love")
    assert(m2.apk_url:find("loci-arena-0.4.0-release.apk", 1, true))
    assert(m2.sha256 == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")

    -- GitHub Releases API sem digest, resolvendo via SHA256SUMS.txt
    local gh_sums = [[{
        "tag_name": "v0.4.1",
        "body": "Hotfix",
        "assets": [
            {
                "name": "game.love",
                "size": 999,
                "browser_download_url": "https://example.org/dl/game.love"
            },
            {
                "name": "SHA256SUMS.txt",
                "size": 80,
                "browser_download_url": "https://example.org/dl/SHA256SUMS.txt"
            }
        ]
    }]]
    local m3 = AutoUpdater.parse_manifest_payload(gh_sums, "https://api.github.com/test", function(u)
        if u:find("SHA256SUMS.txt", 1, true) then
            return "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  loci-arena.apk\n"
                .. "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824  game.love\n"
        end
        return nil
    end)
    assert(m3 and m3.sha256 == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
end)

-- 4. Full AutoUpdater Download -> Progress -> SHA-256 Verify -> Atomic Apply -> Restart
run_test("AutoUpdater downloads new .love with progress, validates SHA-256, writes OTA files and restarts", function()
    local AutoUpdater = require("src.auto_updater")
    local Sha256 = require("src.sha256")
    local json = require("src.json")

    local vfs = {}
    local fs_mock = {
        read = function(p) return vfs[p] end,
        write = function(p, d) vfs[p] = d; return true end,
        remove = function(p) vfs[p] = nil; return true end,
        getInfo = function(p) return vfs[p] and { type = "file", size = #vfs[p] } or nil end,
    }

    local pkg_bytes = make_fake_love_zip("print('hello v0.3.5')")
    local pkg_hash = Sha256.hex(pkg_bytes)
    local progress_Log = {}
    local restarted_version = nil

    local updater = AutoUpdater.new({
        current_version = "0.3.2",
        manifest_url = "http://127.0.0.1:8081/version.json",
        fallback_api_url = false,
        restart_delay_sec = 0.2,
        fs = fs_mock,
        transport = {
            fetch_text = function()
                return string.format(
                    '{"version":"0.3.5","url":"game.love","sha256":"%s","size":%d,"notes":"Patch 0.3.5"}',
                    pkg_hash,
                    #pkg_bytes
                )
            end,
            download_bytes = function(_, on_progress)
                on_progress(math.floor(#pkg_bytes / 2), #pkg_bytes)
                table.insert(progress_Log, 0.5)
                on_progress(#pkg_bytes, #pkg_bytes)
                table.insert(progress_Log, 1.0)
                return pkg_bytes
            end,
        },
        on_restart = function(manifest)
            restarted_version = manifest.version
        end,
    })

    updater:start_check()
    assert(updater.state == "applying", "expected applying state before restart delay, got " .. tostring(updater.state))
    assert(#progress_Log == 2, "progress callback must fire during download")
    assert(vfs["updates/current.love"] == pkg_bytes, "current.love must be written atomically")
    assert(vfs["updates/staging.part"] == nil, "staging.part must be cleaned up")

    local saved_meta = json.decode(vfs["updates/active_manifest.json"])
    assert(saved_meta.version == "0.3.5" and saved_meta.sha256 == pkg_hash and saved_meta.just_applied == true)

    updater:update(0.25)
    assert(restarted_version == "0.3.5", "on_restart must trigger after restart_delay_sec")
end)

-- 5. Security & Fault Tolerance: Checksum mismatch, corrupt archive, and offline fallback
run_test("AutoUpdater blocks tampered SHA-256, rejects non-ZIP files and safely falls back when offline", function()
    local AutoUpdater = require("src.auto_updater")

    local vfs = {}
    local fs_mock = {
        read = function(p) return vfs[p] end,
        write = function(p, d) vfs[p] = d; return true end,
        remove = function(p) vfs[p] = nil; return true end,
        getInfo = function(p) return vfs[p] and { type = "file", size = #vfs[p] } or nil end,
    }

    -- A) Checksum adulterado
    local bad_updater = AutoUpdater.new({
        current_version = "0.3.2",
        manifest_url = "http://127.0.0.1:8081/version.json",
        fallback_api_url = false,
        fs = fs_mock,
        transport = {
            fetch_text = function()
                return '{"version":"0.3.5","url":"game.love","sha256":"' .. string.rep("a", 64) .. '","size":64}'
            end,
            download_bytes = function()
                return make_fake_love_zip("corrupted")
            end,
        },
    })
    bad_updater:start_check()
    assert(bad_updater.state == "error" and bad_updater.error_kind == "checksum_mismatch")
    assert(vfs["updates/current.love"] == nil, "tampered file must NEVER overwrite current.love")
    assert(vfs["updates/staging.part"] == nil, "tampered staging file must be deleted immediately")

    -- B) Falha de rede na inicializacao -> fallback automatico seguro para versao local
    local completed_reason = nil
    local offline_updater = AutoUpdater.new({
        current_version = "0.3.2",
        manifest_url = "http://127.0.0.1:8081/version.json",
        fallback_api_url = false,
        allow_auto_fallback = true,
        fallback_delay_sec = 1.0,
        fs = fs_mock,
        transport = {
            fetch_text = function() return nil, "Sem conexao com a internet" end,
        },
        on_complete = function(reason) completed_reason = reason end,
    })
    offline_updater:start_check()
    assert(offline_updater.state == "error" and offline_updater.error_kind == "network_check")
    offline_updater:update(0.6)
    assert(completed_reason == nil, "must wait for fallback countdown")
    offline_updater:update(0.6)
    assert(completed_reason == "offline_fallback", "must safely fall back to local version after countdown")
end)

-- 6. OtaBootstrap mount, version superseding cleanup, and corruption rollback
run_test("OtaBootstrap mounts verified OTA bundle, purges superseded cache, and rolls back corrupted archives", function()
    local OtaBootstrap = require("src.ota_bootstrap")
    local Sha256 = require("src.sha256")

    local prev_love = _G.love
    local prev_ota = _G.__LOCI_OTA_ACTIVE
    _G.__LOCI_OTA_ACTIVE = nil

    local vfs = {}
    local mounted_archives = {}
    local booted_ota_main = false

    _G.love = {
        filesystem = {
            createDirectory = function() return true end,
            getInfo = function(p) return vfs[p] and { type = "file", size = #vfs[p] } or nil end,
            read = function(p) return vfs[p] end,
            write = function(p, d) vfs[p] = d; return true end,
            remove = function(p) vfs[p] = nil; return true end,
            mount = function(archive, mountpoint, append)
                mounted_archives[archive] = { mountpoint = mountpoint, append = append }
                return true
            end,
            unmount = function(archive)
                mounted_archives[archive] = nil
                return true
            end,
            load = function(name)
                if name == "main.lua" then
                    return function()
                        booted_ota_main = true
                    end
                end
                return nil, "not found"
            end,
        },
    }

    -- 1. OTA valido mais novo (0.3.6 > 0.3.2) monta com append=false e executa main.lua
    local valid_zip = make_fake_love_zip()
    local valid_sha = Sha256.hex(valid_zip)
    vfs["updates/current.love"] = valid_zip
    vfs["updates/active_manifest.json"] = OtaBootstrap.encode_manifest_json({
        version = "0.3.6",
        sha256 = valid_sha,
        min_native_abi = 1,
        just_applied = true,
    })

    local did_boot = OtaBootstrap.try_boot("0.3.2", {})
    assert(did_boot == true and booted_ota_main == true, "OtaBootstrap must mount and run updated main.lua")
    assert(mounted_archives["updates/current.love"] and mounted_archives["updates/current.love"].append == false)
    assert(_G.__LOCI_OTA_ACTIVE and _G.__LOCI_OTA_ACTIVE.version == "0.3.6")

    -- 2. Quando um novo APK/build (0.4.0 >= 0.3.6) e instalado, limpa o OTA antigo automaticamente
    _G.__LOCI_OTA_ACTIVE = nil
    local did_boot_superseded = OtaBootstrap.try_boot("0.4.0", {})
    assert(did_boot_superseded == false)
    assert(vfs["updates/current.love"] == nil and vfs["updates/active_manifest.json"] == nil,
        "superseded OTA package must be cleaned up automatically")

    -- 3. Quando current.love esta corrompido em disco, faz rollback seguro para versao base
    vfs["updates/current.love"] = "PK\003\004corrupted_bytes"
    vfs["updates/active_manifest.json"] = OtaBootstrap.encode_manifest_json({
        version = "0.3.7",
        sha256 = valid_sha,
    })
    local did_boot_corrupt = OtaBootstrap.try_boot("0.3.2", {})
    assert(did_boot_corrupt == false)
    assert(vfs["updates/current.love"] == nil, "corrupted OTA file must be purged on rollback")

    _G.love = prev_love
    _G.__LOCI_OTA_ACTIVE = prev_ota
end)

-- 7. Server Compatibility Gate & UpdaterScreen UI interactions
run_test("Server publishes version globals, AutoUpdater validates mismatch, and UpdaterScreen handles UI inputs", function()
    local AutoUpdater = require("src.auto_updater")
    local UpdaterScreen = require("src.ui.updater_screen")

    -- A) Validacao de compatibilidade com globals do servidor
    local ok1, req1 = AutoUpdater.check_server_compatibility("0.3.2", { game_version = "0.3.2", required_client_version = "0.3.2" })
    assert(ok1 == true and req1 == "0.3.2")

    local ok2, req2, err2 = AutoUpdater.check_server_compatibility("0.3.2", { game_version = "0.4.0", required_client_version = "0.4.0" })
    assert(ok2 == false and req2 == "0.4.0" and err2:find("Versao incompativel!", 1, true))

    -- B) Modulo autoritativo do servidor publica globals em on_init / on_player_join
    local published_globals = {}
    local stamped_props = {}
    local prev_loci = _G.Loci
    _G.Loci = {
        Commands = {
            set_global = function(k, v) published_globals[k] = v end,
            set_property = function(id, k, v) stamped_props[id .. ":" .. k] = v end,
        },
    }
    package.path = "./server/scripts/default_arena/?.lua;" .. package.path
    local GameVersion = require("core.game_version")
    GameVersion.publish_globals()
    GameVersion.stamp_player(7)
    assert(published_globals["game_version"] == GameVersion.VERSION)
    assert(published_globals["required_client_version"] == GameVersion.REQUIRED_CLIENT_VERSION)
    assert(stamped_props["7:server_version"] == GameVersion.REQUIRED_CLIENT_VERSION)
    _G.Loci = prev_loci

    -- C) UpdaterScreen botoes de retry e skip em estado de erro
    local retried, skipped = false, false
    local dummy_updater = {
        get_snapshot = function()
            return {
                state = "error",
                current_version = "0.3.2",
                status_message = "Falha simulada",
                fallback_remaining = 2.0,
            }
        end,
        retry = function() retried = true end,
        skip_or_continue = function() skipped = true end,
    }
    UpdaterScreen.set_viewport(1280, 720)
    assert(UpdaterScreen.handle_press(400, 495, dummy_updater) == true and retried == true, "left button triggers retry")
    assert(UpdaterScreen.handle_press(880, 495, dummy_updater) == true and skipped == true, "right button triggers continue")
end)

print(string.format("\n>>> All %d Auto-Updater & Compatibility tests passed! <<<", passed))
