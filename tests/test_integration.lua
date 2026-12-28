-- Integration Test for loci-arena client and loci_client SDK
package.path = package.path .. ";./client/loci2d/?.lua;./client/loci2d/lib/?.lua;./client/src/?.lua;./client/?.lua;./?.lua"
dofile("tests/open_arena_map.lua") -- arena aberta [-500, +500] para estes cenários
package.cpath = package.cpath .. ";./client/loci2d/lib/?.so;./client/loci2d/?.so;./client/?.so;./lib/?.so"

-- Track printed/rendered text and keyboard state for real integration assertions
local captured_prints = {}
local captured_printf = {}
local keys_down = {}
local sent_udp_packets = {}

-- 1. Stub luasocket UDP so loci.connect() exercises schema loading without real network I/O
local ok_sock, socket = pcall(require, "socket")
if not ok_sock then
    socket = {
        gettime = function() return _G.love.timer._time end
    }
    package.preload["socket"] = function() return socket end
end

socket.udp = function()
    return {
        settimeout = function() return 1 end,
        setpeername = function() return 1 end,
        send = function(_, data)
            table.insert(sent_udp_packets, data)
            return #data
        end,
        receive = function() return nil, "timeout" end,
        close = function() end,
    }
end

-- 2. Mock Love2D minimal environment
-- Compatibilidade: Lua 5.2+/5.3+ não possuem o global `unpack` (usado por módulos do cliente)
_G.unpack = unpack or table.unpack
_G.love = {
    getVersion = function() return 11, 5, 0 end,
    window = {
        getMode = function() return 1280, 720, {} end,
        setMode = function() return true end,
        getDPIScale = function() return 1 end,
    },
    graphics = {
        _font = { getWidth = function() return 100 end, getHeight = function() return 16 end },
        _line_width = 1,
        setDefaultFilter = function() end,
        newFont = function() return { getWidth = function() return 100 end, getHeight = function() return 16 end } end,
        getFont = function() return _G.love.graphics._font end,
        setFont = function(f) _G.love.graphics._font = f or _G.love.graphics._font end,
        setColor = function() end,
        setBackgroundColor = function() end,
        getShader = function() return nil end,
        setShader = function() end,
        getColor = function() return 1, 1, 1, 1 end,
        rectangle = function() end,
        polygon = function() end,
        printf = function(text) table.insert(captured_printf, tostring(text)) end,
        print = function(text) table.insert(captured_prints, tostring(text)) end,
        newCanvas = function() return { setFilter = function() end } end,
        setCanvas = function() end,
        setLineWidth = function(w) _G.love.graphics._line_width = w end,
        getLineWidth = function() return _G.love.graphics._line_width end,
        clear = function() end,
        circle = function() end,
        arc = function() end,
        ellipse = function() end,
        line = function() end,
        push = function() end,
        pop = function() end,
        translate = function() end,
        scale = function() end,
        draw = function() end,
        newQuad = function() return {} end,
        newImage = function() return { getDimensions = function() return 32, 32 end, getWidth = function() return 32 end, getHeight = function() return 32 end, setFilter = function() end } end,
        getWidth = function() return 1280 end,
        getHeight = function() return 720 end,
        getDimensions = function() return 1280, 720 end,
    },
    timer = {
        _time = 100.0,
        getTime = function() return _G.love.timer._time end,
        getFPS = function() return 60 end,
    },
    math = {
        random = function(min) return min and (min + 1) or 0.5 end
    },
    keyboard = {
        isDown = function(k) return keys_down[k] == true end
    },
    mouse = {
        getPosition = function() return 640, 360 end
    },
    filesystem = {
        createDirectory = function() return true end,
        write = function() return true end,
        getInfo = function(path)
            if not path or path == "" then return nil end
            local f = io.open(path, "rb")
            if f then
                local ok, _, code = f:read(1)
                f:close()
                if ok == nil and code == 21 then
                    return { type = "directory" }
                end
                return { type = "file" }
            end
            return nil
        end,
        read = function(path)
            local f = io.open(path, "rb")
            if f then
                local content = f:read("*a")
                f:close()
                return content
            end
            return nil
        end
    }
}

local function reset_draw_captures()
    captured_prints = {}
    captured_printf = {}
end

local function contains_text(list, needle)
    for _, item in ipairs(list) do
        if item:find(needle, 1, true) then
            return true
        end
    end
    return false
end

print(">>> Loading client/main.lua into test harness...")
dofile("client/main.lua")

local loci = require("loci_client")
local entity_mod = require("loci.entity")

-- Initialize client hooks (uses stubbed socket.udp, no real network I/O)
love.load()
loci.netcode.auto_export_csv_on_quit = false

local function confirm_test_session(entity_id)
    local cand = loci._candidate
    if not cand or not cand.codec then return end
    loci._dispatch_raw_packet(cand.codec.encode("loci2d.ServerPacket", {
        sequence_id = cand.pending,
        room_id = 1,
        session_epoch = 1,
        response = {
            sequence_id = cand.pending,
            status = "joined",
            session_token = "test-token",
            room_id = 1,
            session_epoch = 1,
            entity_id = entity_id or 42,
        }
    }), cand.udp)
end

-- Populate real SDK session & entity state (SDK v0.7.0 exige handshake confirmado)
loci._mock_time = 100.0
confirm_test_session(42)
loci._handle_world_state({
    tick = 100,
    timestamp = 3333,
    match_state = 0,
    entities = {
        {
            id = 42,
            name = "Player_1001",
            position = { x_bits = 0, y_bits = 0 },
            velocity = { x_bits = 0, y_bits = 0 },
            properties = {
                { key = "move_speed", value = "3.0" },
                { key = "character_name", value = "arya" },
                { key = "stunned_until", value = "0" },
                { key = "paralyzed_until", value = "0" },
                { key = "dashing_until", value = "0" },
            },
        },
    },
})
loci._last_state_received_time = 100.0
loci._last_packet_received_time = 100.0
loci._last_state_tick = 100
loci.server_tick_rate = 30.0
local my_ent = loci.entities[42]
assert(my_ent, "initial snapshot must materialize entity 42")
my_ent.properties.stunned_until = 0
my_ent.properties.paralyzed_until = 0
my_ent.properties.dashing_until = 0
loci._entities_list_cache = nil

print("[Test 1] Testing Connection UX Callbacks (on_connection_lost & on_reconnected)...")
assert(loci.on_connection_lost ~= nil, "loci.on_connection_lost must be set")
assert(loci.on_reconnected ~= nil, "loci.on_reconnected must be set")

loci.on_connection_lost("heartbeat timeout")
reset_draw_captures()
love.draw()
assert(contains_text(captured_printf, "Conexão instável / Reconectando..."),
    "Connection lost banner must render when on_connection_lost fires")

loci.on_reconnected(42)
reset_draw_captures()
love.draw()
assert(not contains_text(captured_printf, "Conexão instável / Reconectando..."),
    "Connection lost banner must clear after on_reconnected fires")

-- Fallback recovery via love.update when entity is present
loci.on_connection_lost("heartbeat timeout")
love.update(0.016)
reset_draw_captures()
love.draw()
assert(not contains_text(captured_printf, "Conexão instável / Reconectando..."),
    "Connection lost banner must also clear on entity recovery in love.update")
print("  -> Passed: Connection resilience banner and callbacks verified.")

print("[Test 2] Testing Arena Boundary Clamping (-498 to 498) via love.update...")
assert(loci._prediction_handler ~= nil, "loci._prediction_handler must be registered")

-- Move beyond positive border via held 'd' key (frame 1 captures input -> send_move; frame 2 predicts)
my_ent.x = 495.0
my_ent.y = 0.0
keys_down = { d = true }
loci._mock_time = 100.10
_G.love.timer._time = 100.10
loci._last_state_received_time = 100.10
if loci._active then loci._active.committed = 100.10; loci._active.watchdog = 104.10 end
love.update(0.016)
loci._mock_time = 100.35
_G.love.timer._time = 100.35
loci._last_state_received_time = 100.35
if loci._active then loci._active.committed = 100.35; loci._active.watchdog = 104.35 end
love.update(0.25)
assert(my_ent.x == 498.0, string.format("my_ent.x should clamp to 498.0, got: %f", my_ent.x))
assert(my_ent.vx == 0, "outward vx must zero on wall contact")

-- Move beyond negative borders via held 'a' + 'w'
my_ent.x = -495.0
my_ent.y = -495.0
keys_down = { a = true, w = true }
loci._mock_time = 100.40
_G.love.timer._time = 100.40
loci._last_state_received_time = 100.40
if loci._active then loci._active.committed = 100.40; loci._active.watchdog = 104.40 end
love.update(0.016)
loci._mock_time = 100.65
_G.love.timer._time = 100.65
loci._last_state_received_time = 100.65
if loci._active then loci._active.committed = 100.65; loci._active.watchdog = 104.65 end
love.update(0.25)
assert(my_ent.x == -498.0, string.format("my_ent.x should clamp to -498.0, got: %f", my_ent.x))
assert(my_ent.y == -498.0, string.format("my_ent.y should clamp to -498.0, got: %f", my_ent.y))
keys_down = {}
love.update(0.016)
print("  -> Passed: Arena clamping strictly bounds movement to [-498, 498].")

print("[Test 3] Testing Crowd Control Interruption (stunned_until & paralyzed_until)...")
my_ent.x = 0.0
my_ent.y = 0.0
keys_down = { d = true }
my_ent.properties.stunned_until = 150 -- Current tick is 100
love.update(0.016)
love.update(0.1)
assert(my_ent.x == 0.0 and my_ent.vx == 0, "stunned entity must not move via prediction")

my_ent.properties.stunned_until = 0
my_ent.properties.paralyzed_until = 150
love.update(0.1)
assert(my_ent.x == 0.0 and my_ent.vx == 0, "paralyzed entity must not move via prediction")

-- Clear CC and verify immediate movement recovery (frame 1 resyncs move intent, frame 2 predicts)
my_ent.properties.paralyzed_until = 0
love.update(0.016)
love.update(0.1)
assert(my_ent.x > 0.0, "entity must resume predicted movement after CC expires")
keys_down = {}
love.update(0.016)
print("  -> Passed: Crowd control locks and recovers displacement.")

-- Verify SDK default_move_speed and fallback prediction use 2.0 (not legacy 3.0)
assert(loci.netcode and loci.netcode.default_move_speed == 2.0,
    "love.load must configure loci.netcode.default_move_speed = 2.0, got " .. tostring(loci.netcode and loci.netcode.default_move_speed))
local saved_speed = my_ent.move_speed
local saved_prop_speed = my_ent.properties.move_speed
my_ent.move_speed = nil
my_ent.properties.move_speed = nil
my_ent.x = 0.0
keys_down = { d = true }
love.update(0.016)
love.update(0.1) -- 2.0 units/tick * 30 Hz * 0.1s = 6.0 units
assert(math.abs(my_ent.x - 6.0) < 0.01,
    string.format("fallback prediction without move_speed must move at 2.0 un/tick (6.0 in 0.1s), got %.4f", my_ent.x))
keys_down = {}
love.update(0.016)
my_ent.move_speed = saved_speed
my_ent.properties.move_speed = saved_prop_speed
my_ent.x = 0.0

print("[Test 4] Testing Dash Processing (dashing_until) & Border Clamp via love.update...")
my_ent.x = 0.0
my_ent.y = 0.0
my_ent.server_vx, my_ent.server_vy = 10.0, 0.0 -- impulso recebido do servidor
my_ent.vx = 10.0 -- 10 units/tick * 30 ticks = 300 units/sec
my_ent.vy = 0.0
my_ent.properties.dashing_until = 110 -- Active dash (cur_tick = 100)
love.update(0.1)
assert(math.abs(my_ent.x - 30.0) < 0.001, string.format("dash should displace by 30 units, got %f", my_ent.x))

-- Test dash clamping at safe arena border (498)
my_ent.x = 480.0
my_ent.vx = 10.0
love.update(0.5) -- 300 * 0.5 = 150 -> 630 -> clamp to 498
assert(my_ent.x == 498.0, string.format("dash should clamp to 498 at arena boundary, got %f", my_ent.x))
assert(my_ent.vx == 0, "dash outward vx must zero on wall contact")
my_ent.properties.dashing_until = 0
print("  -> Passed: Dash prediction operates with server velocity and respects [-498, 498] borders.")

print("[Test 5] Testing Telemetry Overlay & Keybindings (F3, F4, F5, F6)...")
if loci.network_stats then
    loci.network_stats:record_rtt(42)
    loci.network_stats:record_snapshot(100, 100.000)
    loci.network_stats:record_snapshot(101, 100.033)
end

love.keypressed("f3") -- Toggle debug overlay ON
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "Ping: 42 ms"), "F3 overlay must display real Ping metric")
assert(contains_text(captured_prints, "Jitter:"), "F3 overlay must display Jitter metric")
assert(contains_text(captured_prints, "Loss:"), "F3 overlay must display Packet Loss metric")
assert(contains_text(captured_prints, "Tick Rate:"), "F3 overlay must display Tick Rate metric")
assert(contains_text(captured_prints, "Touch UI:"), "F3 overlay must preserve Touch UI status")

love.keypressed("f5")
assert(math.abs(loci.netcode.simulate_latency - 0.050) < 1e-6, "F5 #1 should set simulated latency to 50ms")
love.keypressed("f5")
assert(math.abs(loci.netcode.simulate_latency - 0.100) < 1e-6, "F5 #2 should set simulated latency to 100ms")
love.keypressed("f5")
assert(loci.netcode.simulate_latency == 0, "F5 #3 should reset simulated latency to 0ms")

love.keypressed("f6")
assert(math.abs(loci.netcode.simulate_packet_loss - 0.10) < 1e-6, "F6 #1 should set packet loss to 10%")
love.keypressed("f6")
assert(math.abs(loci.netcode.simulate_packet_loss - 0.25) < 1e-6, "F6 #2 should set packet loss to 25%")
love.keypressed("f6")
assert(loci.netcode.simulate_packet_loss == 0, "F6 #3 should reset packet loss to 0%")

-- Test F4 CSV export invokes the real SDK method name (export_network_stats_csv)
local orig_export = loci.export_network_stats_csv
local csv_exported = false
loci.export_network_stats_csv = function()
    csv_exported = true
    return "logs/network_stats_test.csv"
end
love.keypressed("f4")
assert(csv_exported == true, "F4 must trigger loci.export_network_stats_csv()")
print("  -> Passed: F3, F4, F5, F6 hotkeys work with real SDK APIs.")

print("[Test 6] Testing Combat HUD, Hotbar, Respawn Countdown & KDA Scoreboard...")
-- Restore clean local entity state
my_ent.properties.stunned_until = 0
my_ent.properties.paralyzed_until = 0
my_ent.properties.disarmed_until = 0
my_ent.properties.is_dead = false
my_ent.properties.hp = 2500
my_ent.properties.max_hp = 5500
my_ent.properties.shield = 400
my_ent.properties.mana = 20
my_ent.properties.max_mana = 100
my_ent.properties.fury_active = true
my_ent.properties.character_name = "arya"
my_ent.properties.skills_list = "slash,fury_reward,whirlwind_dash,blade_throw"
my_ent.properties.team = 1 -- cast_property_value converts "1" -> number 1

local enemy_ent = entity_mod.new_entity(99) -- no name -> exercises P<id> fallback
enemy_ent.properties = {
    entity_type = "player",
    character_name = "mage",
    team = 2,
    kills = 3,
    deaths = 1,
}
loci.entities = { [42] = my_ent, [99] = enemy_ent }
loci._entities_list_cache = nil

-- Verify font & lineWidth preservation across draw
local orig_new_font = _G.love.graphics.newFont
local new_font_calls = 0
_G.love.graphics.newFont = function(...)
    new_font_calls = new_font_calls + 1
    return orig_new_font(...)
end

local saved_font = love.graphics.getFont()
local saved_lw = love.graphics.getLineWidth()
_G.love.timer._time = 100.65
loci._last_state_tick = 100

reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "HP: 2500/5500"), "Combat HUD must display HP")
assert(contains_text(captured_prints, "Escudo: 400"), "Combat HUD must display Shield")
assert(contains_text(captured_prints, "Mana: 20/100"), "Combat HUD must display Mana")
assert(contains_text(captured_prints, "Slash") and contains_text(captured_prints, "Fúria"), "Hotbar must show Arya skill labels")
assert(contains_text(captured_prints, "MANA"), "Hotbar must flag skills lacking mana (Dash=25, Lâmina=45 when mana=20)")
assert(contains_text(captured_prints, "PRONTA!"), "Hotbar must highlight Fury active on fury_reward")
assert(love.graphics.getFont() == saved_font, "love.draw must restore font after HUD/Hotbar")
assert(love.graphics.getLineWidth() == saved_lw, "love.draw must restore lineWidth after HUD/Hotbar")

-- Fury inactive with allied player shows BLOQ. on fury_reward slot
local ally_ent = entity_mod.new_entity(77, "Ally_77")
ally_ent.properties = { entity_type = "player", character_name = "warrior", team = 1 }
my_ent.properties.fury_active = false
loci.entities = { [42] = my_ent, [77] = ally_ent, [99] = enemy_ent }
loci._entities_list_cache = nil
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "BLOQ."), "Hotbar must show BLOQ. on fury_reward when fury_active is false and allies exist")
assert(contains_text(captured_prints, "Player_1001") and contains_text(captured_prints, "Ally_77") and contains_text(captured_prints, "P99"),
    "Nameplates with KDA closed must display player names and P<id> fallback")
assert(not contains_text(captured_prints, "YOU"), "Nameplates must not display hardcoded YOU")
my_ent.properties.fury_active = true
loci.entities = { [42] = my_ent, [99] = enemy_ent }
loci._entities_list_cache = nil

-- Real cooldown duration (whirlwind_dash = 6.0s) and nil-entity guard
loci.on_action_cast(nil, 1, 1, 0) -- must not crash
loci.on_action_cast(my_ent, 3, 1, 0)
_G.love.timer._time = 102.0 -- 1.35s elapsed -> 4.65s -> 4.7s remaining
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "4.7s"), "Hotbar must show real 6.0s cooldown countdown for whirlwind_dash")

-- Tick-based CC feedback (blade_throw stun = 36 ticks = 1.2s; disarm = 60 ticks = 2.0s)
my_ent.properties.stunned_until = 136
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "CC ATIVO: STUN (1.2s)"), "Hotbar must display exact tick-based STUN duration")

my_ent.properties.stunned_until = 0
my_ent.properties.disarmed_until = 160
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "CC ATIVO: DESARME (2.0s)"), "Hotbar must display exact tick-based DESARME duration")
my_ent.properties.disarmed_until = 0

-- Respawn countdown
_G.love.timer._time = 105.0
my_ent.properties.is_dead = true
reset_draw_captures()
love.draw()
assert(contains_text(captured_printf, "YOU DIED"), "Respawn overlay must show YOU DIED")
assert(contains_text(captured_printf, "Respawn em 10.0s"), "Respawn overlay must start 10.0s countdown")
assert(contains_text(captured_prints, "Player_1001 (DEAD)"), "Dead player nameplate must append (DEAD) suffix to player name")

_G.love.timer._time = 108.5
reset_draw_captures()
love.draw()
assert(contains_text(captured_printf, "Respawn em 6.5s"), "Respawn overlay must decrement countdown")
my_ent.properties.is_dead = false

-- Character swap resets cooldowns and adapts hotbar slots
loci.on_property_changed(my_ent, "character_name", "arya", "mage")
my_ent.properties.character_name = "mage"
my_ent.properties.skills_list = "fireball"
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "Fireball"), "Hotbar must adapt to swapped character skills_list")
assert(not contains_text(captured_prints, "4.7s"), "Cooldowns must clear after character swap")

-- KDA Scoreboard: numeric team cast, font caching, font restoration
love.keypressed("tab")
new_font_calls = 0
reset_draw_captures()
love.draw()
local calls_first_draw = new_font_calls
assert(contains_text(captured_prints, "AZUL"), "KDA UI must render numeric team 1 as AZUL")
assert(contains_text(captured_prints, "VERMELHO"), "KDA UI must render numeric team 2 as VERMELHO")
assert(contains_text(captured_prints, "Player_1001") and contains_text(captured_prints, "P99"), "KDA UI must show player names with P<id> fallback")
assert(not contains_text(captured_prints, "YOU"), "KDA UI must not display hardcoded YOU")
assert(contains_text(captured_prints, "MAGE"), "KDA UI must show HERO column")
assert(love.graphics.getFont() == saved_font, "KDA UI must restore original font")

new_font_calls = 0
love.draw()
assert(new_font_calls == 0, "KDA UI must not allocate new fonts on subsequent frames (first draw calls=" .. tostring(calls_first_draw) .. ")")
love.keyreleased("tab")

-- Connection HUD stays visible even before player entity spawns
local saved_my_id = loci.my_entity_id
loci.my_entity_id = nil
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "Loci Arena"), "Connection HUD must render even when my_entity is nil")
loci.my_entity_id = saved_my_id
loci.entities = { [42] = my_ent }
loci._entities_list_cache = nil
_G.love.graphics.newFont = orig_new_font
print("  -> Passed: Combat HUD, Hotbar, Respawn Countdown, and KDA Scoreboard verified.")

print("[Test 7] Testing Audio System (WAV loading, Placeholder Fallback, Caster Skill SFX & Mute)...")
local AudioSystem = require("src.audio_system")
local played_sounds = {}
local stopped_all_audio = 0
local placeholder_generated = 0

local function make_mock_source(tag)
    local src = { tag = tag, volume = 1.0 }
    function src:setVolume(v) self.volume = v end
    function src:clone()
        return make_mock_source(self.tag)
    end
    function src:play()
        table.insert(played_sounds, self.tag)
    end
    function src:stop() end
    return src
end

local orig_fs_get_info = _G.love.filesystem.getInfo
_G.love.filesystem.getInfo = function(path)
    local f = io.open(path, "rb")
    if f then
        f:close()
        return { type = "file" }
    end
    return nil
end

_G.love.sound = {
    newSoundData = function(samples, rate, bits, ch)
        assert(type(samples) == "number" and samples == math.floor(samples) and samples > 0,
            "newSoundData samples must be a positive integer")
        placeholder_generated = placeholder_generated + 1
        return { samples = samples, rate = rate, bits = bits, ch = ch, setSample = function() end }
    end
}

local simulate_missing_slash = false
_G.love.audio = {
    newSource = function(src_or_path, src_type)
        if type(src_or_path) == "string" then
            if simulate_missing_slash and src_or_path:find("slash.wav", 1, true) then
                error("file not found")
            end
            local name = src_or_path:match("([^/]+)%.wav$") or src_or_path
            return make_mock_source(name)
        end
        return make_mock_source("placeholder")
    end,
    stop = function()
        stopped_all_audio = stopped_all_audio + 1
    end
}

local loaded_count = AudioSystem.init()
assert(loaded_count == 9, "All 9 audio catalog entries must load from client/assets/audio/, got " .. tostring(loaded_count))
assert(placeholder_generated == 0, "No placeholders needed when all .wav files exist")

-- Test procedural placeholder fallback when a .wav is missing
simulate_missing_slash = true
_G.love.filesystem.getInfo = function(path)
    if path:find("slash.wav", 1, true) then return nil end
    local f = io.open(path, "rb")
    if f then f:close(); return { type = "file" } end
    return nil
end
AudioSystem.init()
assert(placeholder_generated == 1, "Missing .wav must trigger generate_placeholder_sound once")
assert(AudioSystem.play("slash") == true, "Placeholder sound must be playable")
assert(played_sounds[#played_sounds] == "placeholder", "Missing slash.wav should play procedural placeholder")

-- Restore full .wav loading
simulate_missing_slash = false
_G.love.filesystem.getInfo = orig_fs_get_info
AudioSystem.init()

-- Test remote caster vs local player skill sound resolution
played_sounds = {}
my_ent.properties.character_name = "arya"
my_ent.properties.skills_list = "slash,fury_reward,whirlwind_dash,blade_throw"
enemy_ent.properties.character_name = "mage"
enemy_ent.properties.skills_list = "fireball"

loci.on_action_cast(enemy_ent, 1, 1, 0) -- Enemy Mage slot 1 -> fireball (NOT local slash!)
assert(played_sounds[#played_sounds] == "fireball",
    "on_action_cast must resolve skill from casting entity (expected fireball, got " .. tostring(played_sounds[#played_sounds]) .. ")")

local before_meta = #played_sounds
loci.on_action_cast(my_ent, 999, 0, 0) -- Meta action swap must not play SFX
assert(#played_sounds == before_meta, "Meta action 999 must not trigger skill SFX")

-- Test combat & death SFX (including boolean and string is_dead + no duplicate on repeat)
loci.on_property_changed(my_ent, "hp", 1000, 800) -- 200 dmg -> hit
assert(played_sounds[#played_sounds] == "hit", "Normal damage must play hit SFX")
loci.on_property_changed(my_ent, "hp", 800, 400) -- 400 dmg >= 350 -> critical
assert(played_sounds[#played_sounds] == "critical", "Critical damage (>=350) must play critical SFX")
loci.on_property_changed(my_ent, "shield", 200, 50) -- shield absorbed 150 -> shield_hit
assert(played_sounds[#played_sounds] == "shield_hit", "Shield absorption must play shield_hit SFX")

loci.on_property_changed(my_ent, "is_dead", false, true) -- boolean true -> death
assert(played_sounds[#played_sounds] == "death", "Boolean is_dead=true must play death SFX")
local count_after_death = #played_sounds
loci.on_property_changed(my_ent, "is_dead", true, true) -- repeated death update -> no duplicate
assert(#played_sounds == count_after_death, "Repeated is_dead=true must not replay death SFX")
loci.on_property_changed(my_ent, "is_dead", false, false)

-- Test M mute toggle and HUD label
love.keypressed("m")
assert(AudioSystem.is_enabled() == false, "M key must mute AudioSystem")
assert(stopped_all_audio >= 1, "Muting must stop currently playing sounds")
local muted_count = #played_sounds
assert(AudioSystem.play("slash") == false and #played_sounds == muted_count, "Muted AudioSystem must not play SFX")
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "M: Mudo"), "HUD controls bar must show M: Mudo when muted")

love.keypressed("m")
assert(AudioSystem.is_enabled() == true, "Second M press must unmute AudioSystem")
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "M: Som ON"), "HUD controls bar must show M: Som ON when active")

_G.love.audio = nil
_G.love.sound = nil
print("  -> Passed: AudioSystem WAV loading, fallback, caster SFX, combat/death SFX, and mute verified.")

print("[Test 8] Testing Clean Shutdown in love.quit()...")
csv_exported = false
loci.netcode.auto_export_csv_on_quit = true
local quit_called = false
local disconnect_called = false
local orig_quit = loci.quit
local orig_disconnect = loci.disconnect
loci.quit = function()
    quit_called = true
    return orig_quit()
end
loci.disconnect = function(reason)
    disconnect_called = true
    return orig_disconnect(reason)
end
love.quit()
loci.export_network_stats_csv = orig_export
loci.netcode.auto_export_csv_on_quit = false
assert(quit_called == true, "love.quit() must invoke loci.quit()")
assert(csv_exported == true, "loci.quit() must trigger export_network_stats_csv when auto_export_csv_on_quit=true")
assert(disconnect_called == true, "love.quit() must invoke loci.disconnect()")
print("  -> Passed: love.quit invokes loci.quit() and loci.disconnect() cleanly.")

print("[Test 9] Testing BGM System (Streaming, Loop, Track Switching, Mute/Unmute & Headless)...")

-- Mock de fonte de BGM com estado real (stopped/playing/paused) e posição de reprodução,
-- para que as assertions verifiquem o ESTADO do áudio e não apenas "alguém chamou play".
local bgm_sources_created = {}
local function make_mock_bgm_source(path)
    local src = { path = path, state = "stopped", pos = 0, looping = false, volume = 1.0, play_calls = 0, stop_calls = 0 }
    function src:setVolume(v) self.volume = v end
    function src:setLooping(l) self.looping = l end
    function src:isPlaying() return self.state == "playing" end
    function src:play() self.state = "playing"; self.play_calls = self.play_calls + 1 end
    function src:pause() if self.state == "playing" then self.state = "paused" end end
    function src:stop() self.state = "stopped"; self.pos = 0; self.stop_calls = self.stop_calls + 1 end
    function src:tell() return self.pos end
    function src:seek(p) self.pos = p end
    table.insert(bgm_sources_created, src)
    return src
end

local function count_playing_bgm()
    local n = 0
    for _, s in ipairs(bgm_sources_created) do
        if s.state == "playing" then n = n + 1 end
    end
    return n
end

local function bgm_by_name(name)
    for i = #bgm_sources_created, 1, -1 do
        local s = bgm_sources_created[i]
        if s.path:find(name, 1, true) then return s end
    end
    return nil
end

local bgm_stream_requests = 0
local function install_audio_mock()
    bgm_sources_created = {}
    _G.love.filesystem.getInfo = function(path)
        if path:find("bgm_", 1, true) then return { type = "file" } end
        local f = io.open(path, "rb")
        if f then f:close(); return { type = "file" } end
        return nil
    end
    _G.love.sound = nil
    _G.love.audio = {
        newSource = function(path, src_type)
            if type(path) == "string" and path:find("bgm_", 1, true) then
                assert(src_type == "stream", "BGM must be loaded with the 'stream' source type")
                bgm_stream_requests = bgm_stream_requests + 1
                return make_mock_bgm_source(path)
            end
            -- SFX: fonte estática mínima com clone()
            local sfx = { setVolume = function() end, stop = function() end, play = function() end }
            sfx.clone = function() return sfx end
            return sfx
        end,
        -- love.audio.stop() real para TODAS as fontes e zera a posição
        stop = function()
            for _, s in ipairs(bgm_sources_created) do s:stop() end
        end,
    }
end

-- Segunda faixa só para o teste de troca (o catálogo real tem apenas 'arena').
install_audio_mock()
AudioSystem.register_bgm("boss", { file = "bgm_boss.mp3", volume = 0.4 })
AudioSystem.init()
assert(AudioSystem.is_enabled() == true, "Audio must start enabled")
assert(bgm_stream_requests == 2, "init() must create 2 BGM stream sources (arena + boss), got " .. bgm_stream_requests)
assert(count_playing_bgm() == 0, "BGM must not auto-start on init")

local arena = bgm_by_name("bgm_arena")
local boss = bgm_by_name("bgm_boss")
assert(arena and boss, "BGM sources must be created for arena and boss")
assert(arena.looping == true and boss.looping == true, "BGM sources must be configured with setLooping(true)")

-- play_bgm: toca em loop, faixa única
assert(AudioSystem.play_bgm("arena") == true, "play_bgm('arena') must succeed")
assert(arena.state == "playing" and AudioSystem.get_current_bgm() == "arena", "arena must be playing and current")

-- Chamar a mesma faixa de novo (ex.: respawn) não reinicia nem para a música
local arena_plays = arena.play_calls
arena.pos = 42
AudioSystem.play_bgm("arena")
assert(arena.stop_calls == 0 and arena.pos == 42, "Replaying the current track must not restart it (position kept)")
assert(arena.play_calls == arena_plays, "Replaying a track that is already playing must not call play() again")

-- Troca de faixa: a anterior para, nunca duas tocando
assert(AudioSystem.play_bgm("boss") == true, "play_bgm('boss') must succeed")
assert(arena.state == "stopped", "Previous BGM must be stopped when switching tracks")
assert(boss.state == "playing" and count_playing_bgm() == 1, "Exactly one BGM must play after switching")
assert(AudioSystem.get_current_bgm() == "boss", "get_current_bgm() must return 'boss'")

-- Faixa inexistente: falha sem derrubar a faixa atual
assert(AudioSystem.play_bgm("nao_existe") == false, "Unknown BGM must return false")
assert(boss.state == "playing" and AudioSystem.get_current_bgm() == "boss", "Unknown BGM must not disturb the current track")

-- stop_bgm
AudioSystem.stop_bgm()
assert(boss.state == "stopped" and AudioSystem.get_current_bgm() == nil, "stop_bgm() must stop and clear current BGM")

-- pause / resume
AudioSystem.play_bgm("arena")
arena.pos = 10
AudioSystem.pause_bgm()
assert(arena.state == "paused" and arena.pos == 10, "pause_bgm() must pause and keep the position")
AudioSystem.resume_bgm()
assert(arena.state == "playing" and arena.pos == 10, "resume_bgm() must resume from the same position")

-- Mute: silencia tudo e Unmute: retoma a BGM na MESMA posição
arena.pos = 77
AudioSystem.set_enabled(false)
assert(count_playing_bgm() == 0, "Muting must silence the BGM")
AudioSystem.set_enabled(true)
assert(arena.state == "playing", "Unmuting must resume the BGM that was playing")
assert(arena.pos == 77, "Unmuting must resume the BGM at the position it had when muted, got " .. tostring(arena.pos))

-- Bug 1: play_bgm com áudio mutado NÃO pode tocar, mas deve tocar ao desmutar
AudioSystem.stop_bgm()
AudioSystem.set_enabled(false)
assert(AudioSystem.play_bgm("arena") == true, "play_bgm while muted must register the track")
assert(count_playing_bgm() == 0, "play_bgm while muted must stay silent")
assert(AudioSystem.get_current_bgm() == "arena", "play_bgm while muted must still set the current track")
AudioSystem.resume_bgm()
assert(count_playing_bgm() == 0, "resume_bgm while muted must stay silent")
AudioSystem.set_enabled(true)
assert(arena.state == "playing", "BGM requested while muted must start when unmuted")

-- Bug 2: pausa explícita + mute + unmute NÃO retoma a música
AudioSystem.pause_bgm()
AudioSystem.set_enabled(false)
AudioSystem.set_enabled(true)
assert(arena.state ~= "playing", "A BGM paused explicitly must stay paused after mute/unmute")
AudioSystem.resume_bgm()
assert(arena.state == "playing", "resume_bgm() must resume a BGM paused before the mute")

-- Mute repetido / unmute repetido são idempotentes
local plays_before = arena.play_calls
AudioSystem.set_enabled(true)
assert(arena.play_calls == plays_before, "set_enabled(true) while already enabled must not call play() again")

-- Mute também interrompe SFX em andamento via love.audio.stop()
local stops_before = arena.stop_calls
AudioSystem.set_enabled(false)
assert(arena.stop_calls > stops_before, "Muting must call love.audio.stop() so in-flight SFX are cut")
AudioSystem.set_enabled(true)

-- Volume: BGM é independente do SFX e aplicado na hora
AudioSystem.set_sfx_volume(0.5)
assert(AudioSystem.get_sfx_volume() == 0.5, "set_sfx_volume(0.5) must set SFX volume")
assert(math.abs(arena.volume - 0.5) < 1e-9, "SFX volume must not change BGM volume")
AudioSystem.set_bgm_volume(0.3)
assert(AudioSystem.get_bgm_volume() == 0.3, "set_bgm_volume(0.3) must set BGM volume")
assert(math.abs(arena.volume - 0.5 * 0.3) < 1e-9, "BGM volume must be applied immediately (catalog 0.5 * 0.3), got " .. tostring(arena.volume))
AudioSystem.set_bgm_volume(5)
assert(AudioSystem.get_bgm_volume() == 1.0, "Volume must be clamped to [0, 1]")
AudioSystem.set_bgm_volume(-1)
assert(AudioSystem.get_bgm_volume() == 0.0, "Volume must be clamped to [0, 1]")
AudioSystem.set_sfx_volume(1.0)
AudioSystem.set_bgm_volume(1.0)

-- love.quit() para a BGM (não deixa música tocando ao fechar o cliente)
install_audio_mock()
AudioSystem.init()
AudioSystem.play_bgm("arena")
assert(count_playing_bgm() == 1, "BGM must be playing before love.quit()")
love.quit()
assert(count_playing_bgm() == 0 and AudioSystem.get_current_bgm() == nil, "love.quit() must stop the BGM")
-- SDK v0.7.0 encerra a sessão em love.quit(); restaura conexão mock para os testes seguintes.
do
    local saved_ent = my_ent
    loci.connect("127.0.0.1", 8080, "Player_1001", "client/loci2d/lib/")
    confirm_test_session(42)
    loci._handle_world_state({
        tick = 100,
        timestamp = 3333,
        match_state = 0,
        entities = {
            {
                id = 42,
                name = "Player_1001",
                position = { x_bits = 0, y_bits = 0 },
                velocity = { x_bits = 0, y_bits = 0 },
            },
        },
    })
    loci.entities[42] = saved_ent
    loci._entities_list_cache = nil
    loci._last_state_tick = 100
    loci._last_state_received_time = 200.0
    loci._mock_time = 200.0
    if loci._active then
        loci._active.committed = 200.0
        loci._active.watchdog = 204.0
    end
end

-- Arquivo de BGM ausente: não quebra, não gera placeholder/beep
install_audio_mock()
_G.love.filesystem.getInfo = function() return nil end
local placeholders_requested = 0
_G.love.sound = { newSoundData = function() placeholders_requested = placeholders_requested + 1; return nil end }
AudioSystem.init()
local bgm_placeholders = placeholders_requested
assert(AudioSystem.play_bgm("arena") == false, "Missing BGM file must make play_bgm return false")
assert(count_playing_bgm() == 0 and AudioSystem.get_current_bgm() == nil, "Missing BGM file must not play anything")
assert(placeholders_requested == bgm_placeholders, "Missing BGM must never fall back to a procedural beep")

-- Headless (sem love.audio): nenhuma função da API pode quebrar
_G.love.audio = nil
_G.love.sound = nil
AudioSystem.init()
assert(AudioSystem.play_bgm("arena") == false, "BGM play must fail silently in headless mode")
assert(AudioSystem.get_current_bgm() == nil, "Headless mode must have no current BGM")
assert(pcall(AudioSystem.pause_bgm), "pause_bgm() must not crash in headless mode")
assert(pcall(AudioSystem.resume_bgm), "resume_bgm() must not crash in headless mode")
assert(pcall(AudioSystem.stop_bgm), "stop_bgm() must not crash in headless mode")
assert(pcall(AudioSystem.set_bgm_volume, 0.5), "set_bgm_volume() must not crash in headless mode")
assert(pcall(AudioSystem.set_sfx_volume, 0.5), "set_sfx_volume() must not crash in headless mode")
assert(pcall(AudioSystem.set_enabled, false), "set_enabled(false) must not crash in headless mode")
assert(AudioSystem.is_enabled() == false, "set_enabled(false) must still update the flag in headless mode")
assert(pcall(AudioSystem.set_enabled, true), "set_enabled(true) must not crash in headless mode")
assert(AudioSystem.is_enabled() == true, "set_enabled(true) must still update the flag in headless mode")
AudioSystem.set_bgm_volume(1.0)
AudioSystem.set_sfx_volume(1.0)

print("  -> Passed: BGM streaming, loop, track switching, pause/mute/unmute state, volume control, missing file and headless verified.")

print("[Test 10] Testing VirtualControls Sync: Real Cooldowns, Dynamic SkillRanges on Character Swap & Stopped Facing Fallback...")
local virtual_joystick = require("virtual_joystick")
local procedural_anim = require("src.procedural_anim")
local SkillRanges = require("src.skill_ranges")

virtual_joystick.reset()
my_ent.properties.is_dead = false
my_ent.properties.character_name = "arya"
my_ent.properties.skills_list = "slash,fury_reward,whirlwind_dash,blade_throw"
my_ent.properties.skill_ranges = "slash=16:7,fury_reward=24:9,whirlwind_dash=40:10,blade_throw=56:8"
my_ent.properties.mana = 200
my_ent.properties.max_mana = 200
my_ent.properties.fury_active = true
loci.on_property_changed(my_ent, "character_name", "mage", "arya")

local captured_actions = {}
local orig_send_action = loci.send_action
loci.send_action = function(slot, dx, dy)
    table.insert(captured_actions, { slot = slot, dx = dx, dy = dy })
end

-- 1. Move south (0, 1), then stop -> stopped quick-cast on slot 1 must use last facing (0, 1), NOT hardcoded (0, -1)
_G.love.timer._time = 200.0
keys_down = { s = true }
love.update(0.016)
keys_down = {}
love.update(0.016)

-- Touch press slot 1 (center: 1152, 612) while movement stick is neutral
assert(virtual_joystick.handle_touchpress("t_s1", 1152, 612) == true)
love.update(0.016)
virtual_joystick.handle_touchrelease("t_s1")
assert(#captured_actions == 1, "Slot 1 touch press must send action")
assert(captured_actions[1].slot == 1, "Expected slot 1")
assert(math.abs(captured_actions[1].dx - 0.0) < 1e-4 and math.abs(captured_actions[1].dy - 1.0) < 1e-4,
    string.format("Stopped touch cast must use last facing (0, 1), got (%.3f, %.3f)", captured_actions[1].dx, captured_actions[1].dy))

-- 2. Move west (-1, 0), then stop -> quick-cast on slot 2 (fury_reward, 5.0s cooldown) uses (-1, 0) and locks for 5.0s (not 0.5s)
_G.love.timer._time = 201.0
keys_down = { a = true }
love.update(0.016)
keys_down = {}
love.update(0.016)

captured_actions = {}
-- Slot 2 center: (960, 612)
assert(virtual_joystick.handle_touchpress("t_s2", 960, 612) == true)
love.update(0.016)
virtual_joystick.handle_touchrelease("t_s2")
love.update(0.016)
assert(#captured_actions == 1 and captured_actions[1].slot == 2)
assert(math.abs(captured_actions[1].dx - (-1.0)) < 1e-4 and math.abs(captured_actions[1].dy - 0.0) < 1e-4,
    string.format("Stopped touch cast on slot 2 must use last facing (-1, 0), got (%.3f, %.3f)", captured_actions[1].dx, captured_actions[1].dy))

-- At +1.0s (past old 0.5s fixed cooldown, but inside real 5.0s cooldown), slot 2 must remain blocked and render remaining cooldown on button
_G.love.timer._time = 202.0
captured_actions = {}
assert(virtual_joystick.handle_touchpress("t_s2_retry", 960, 612) == true)
love.update(0.016)
virtual_joystick.handle_touchrelease("t_s2_retry")
love.update(0.016)
assert(#captured_actions == 0, "Slot 2 must be blocked by real 5.0s cooldown after 1.0s")
local st2 = virtual_joystick.get_skill_state(2)
assert(st2 and math.abs(st2.cooldown_remaining - 4.0) < 0.05, "Virtual button 2 must track ~4.0s remaining cooldown")

-- 3. Slot 3 (whirlwind_dash = 6.0s) and Slot 4 (blade_throw = 14.0s) drag-to-aim and real cooldowns
_G.love.timer._time = 210.0
love.update(0.016)
captured_actions = {}
-- Slot 3 center: (1024, 489.6), drag right
assert(virtual_joystick.handle_touchpress("t_s3", 1024, 489.6) == true)
assert(virtual_joystick.handle_touchmove("t_s3", 1024 + 60, 489.6) == true)
assert(virtual_joystick.is_aiming(3) == true)
assert(virtual_joystick.handle_touchrelease("t_s3") == true)
love.update(0.016)
assert(#captured_actions == 1 and captured_actions[1].slot == 3)
assert(math.abs(captured_actions[1].dx - 1.0) < 1e-4)

-- Slot 4 center: (1152, 432), quick tap (no drag) uses updated facing from slot 3 cast (1, 0) and locks for 14.0s
assert(virtual_joystick.handle_touchpress("t_s4", 1152, 432) == true)
assert(virtual_joystick.handle_touchrelease("t_s4") == true)
love.update(0.016)
assert(#captured_actions == 2 and captured_actions[2].slot == 4)
assert(math.abs(captured_actions[2].dx - 1.0) < 1e-4 and math.abs(captured_actions[2].dy - 0.0) < 1e-4)
local st4 = virtual_joystick.get_skill_state(4)
assert(st4 and math.abs(st4.action_cooldown - 14.0) < 1e-4 and st4.cooldown_remaining > 13.5, "Button 4 must track 14.0s blade_throw cooldown")

-- 4. Swap characters (arya -> default -> mage -> warrior) and verify dynamic SkillRanges & equipped slots
local swap_configs = {
    { name = "default", skills = "slash",    ranges = "slash=16:7",    s1 = "slash",    cd = 0.5, range = 16.0,
      slots = { [1] = "slash" } },
    { name = "mage",    skills = "magic_missile,fireball,frost_nova,meteor_strike",
      ranges = "magic_missile=46:0,fireball=64:9,frost_nova=0:14,meteor_strike=56:18",
      s1 = "magic_missile", cd = 0.6, range = 46.0,
      slots = { [1] = "magic_missile", [2] = "fireball", [3] = "frost_nova", [4] = "meteor_strike" } },
    { name = "warrior", skills = "heavy_strike,shield_bash,shield,earthquake_slam",
      ranges = "heavy_strike=16:7,shield_bash=14:6,earthquake_slam=28:14",
      s1 = "heavy_strike", cd = 0.6, range = 16.0,
      slots = { [1] = "heavy_strike", [2] = "shield_bash", [3] = "shield", [4] = "earthquake_slam" } },
}
for idx, cfg in ipairs(swap_configs) do
    local prev_name = my_ent.properties.character_name
    my_ent.properties.character_name = cfg.name
    my_ent.properties.skills_list = cfg.skills
    my_ent.properties.skill_ranges = cfg.ranges
    loci.on_property_changed(my_ent, "character_name", prev_name, cfg.name)
    _G.love.timer._time = 230.0 + idx * 10.0
    love.update(0.016)

    for slot = 1, 4 do
        local expected = cfg.slots[slot]
        assert(SkillRanges.resolve_entity_skill(my_ent, slot) == expected,
            string.format("Slot %d skill for %s (expected %s)", slot, cfg.name, tostring(expected)))
        local s_state = virtual_joystick.get_skill_state(slot)
        assert(s_state.enabled == (expected ~= nil),
            string.format("Slot %d enabled state for %s", slot, cfg.name))
        if expected then
            assert(s_state.skill_name == expected, string.format("Slot %d skill_name for %s", slot, cfg.name))
        end
    end
    assert(math.abs(SkillRanges.range(cfg.s1) - cfg.range) < 1e-4, "Dynamic range for " .. cfg.name)

    local s1_state = virtual_joystick.get_skill_state(1)
    assert(s1_state.enabled == true and s1_state.skill_name == cfg.s1 and math.abs(s1_state.action_cooldown - cfg.cd) < 1e-4)

    if not cfg.slots[3] then
        -- Attempting to drag-to-aim on slot 3 when character has no slot 3 skill must not enter aiming or send action
        captured_actions = {}
        virtual_joystick.handle_touchpress("t_unequip_" .. cfg.name, 1024, 489.6)
        virtual_joystick.handle_touchmove("t_unequip_" .. cfg.name, 1024 + 60, 489.6)
        assert(virtual_joystick.is_aiming(3) == false, "Disabled slot 3 must not aim on " .. cfg.name)
        virtual_joystick.handle_touchrelease("t_unequip_" .. cfg.name)
        love.update(0.016)
        assert(#captured_actions == 0, "Disabled slot 3 must not send action on " .. cfg.name)
    end

    -- Slot 1 must cast normally for each swapped character
    captured_actions = {}
    virtual_joystick.handle_touchpress("t_cast1_" .. cfg.name, 1152, 612)
    love.update(0.016)
    virtual_joystick.handle_touchrelease("t_cast1_" .. cfg.name)
    assert(#captured_actions == 1 and captured_actions[1].slot == 1, "Slot 1 must cast on " .. cfg.name)
end

loci.send_action = orig_send_action
print("  -> Passed: Real cooldown sync, dynamic SkillRanges on character swap, and stopped facing fallback verified.")

-- ============================================================================
-- Test 11: VfxSystem Projectile Rendering & Despawn Impact Sync (Cards #100 & #105)
-- ============================================================================
print("[Test 11] Testing VfxSystem Projectile Rendering & on_entity_despawned Impact Sync...")
local VfxSystem = require("src.vfx_system")
VfxSystem.reset()

-- 1. Spawn a blade_throw projectile entity and verify it is tracked and rendered as a projectile
local blade_proj = {
    id = 901,
    blueprint = "blade_throw",
    entity_type = "projectile",
    x = 12.0,
    y = 0.0,
    vx = 4.0,
    vy = 0.0,
    is_projectile = function() return true end,
    properties = {
        entity_type = "projectile",
        skill_name = "blade_throw",
        aoe_radius = "8",
        dir_x = "1",
        dir_y = "0",
    },
}
loci.entities[901] = blade_proj
loci.on_entity_spawned(blade_proj)
assert(VfxSystem.get_tracked_projectiles()[901] ~= nil, "Blade projectile must be tracked on spawn")

-- Trigger a blade_throw cast VFX and then despawn the projectile at (14.5, -3.0)
VfxSystem.spawn_skill_fx({
    x = 0, y = 0,
    dir_x = 1, dir_y = 0,
    ability_id = 4,
    skill_name = "blade_throw",
    character_name = "arya",
    caster_id = 42,
})
love.draw()

-- Despawn at authoritative impact point (14.5, -3.0)
blade_proj.x = 14.5
blade_proj.y = -3.0
loci.entities[901] = nil
loci.on_entity_despawned(901, blade_proj)

local active_fx = VfxSystem.get_visual_fx()
assert(#active_fx == 1 and active_fx[1].is_impact == true, "Blade flight FX must terminate and spawn impact shockwave")
assert(math.abs(active_fx[1].x - 14.5) < 1e-4 and math.abs(active_fx[1].y - (-3.0)) < 1e-4,
    "Impact shockwave must be placed at exact server despawn coordinates")
love.update(0.1)
love.draw()
print("  -> Passed: VfxSystem projectile rendering and despawn impact synchronization verified.")

-- Test 11b: Floating +N MP (ignora spawn, regen natural, mortos e inimigos escondidos em moita)
do
    local BushStealth = require("src.bush_stealth")
    local ArenaMap = require("src.arena_map")
    VfxSystem.reset()
    my_ent.x, my_ent.y = 0, 0
    my_ent.properties.is_dead = "false"
    my_ent.properties.mana_regen = "10"

    -- 1. Spawn (old_val == nil) não deve gerar "+N MP"
    loci.on_property_changed(my_ent, "mana", nil, "200")
    assert(#VfxSystem.get_floating_damage() == 0, "Spawn mana sync (old_val=nil) must not show +N MP")

    -- 2. Regen natural (<= mana_regen) não deve gerar "+N MP"
    loci.on_property_changed(my_ent, "mana", "50", "60")
    assert(#VfxSystem.get_floating_damage() == 0, "Natural mana_regen (<=10) must not show +N MP")

    -- 3. Restauração acima do regen a partir de 0 mana deve gerar "+20 MP"
    loci.on_property_changed(my_ent, "mana", "0", "20")
    assert(#VfxSystem.get_floating_damage() == 1 and VfxSystem.get_floating_damage()[1].is_mana == true,
        "Support mana restore from 0 must show +20 MP")
    assert(VfxSystem.get_floating_damage()[1].value == 20)

    -- 4. Entidade morta não deve exibir "+N MP"
    VfxSystem.reset()
    local dead_ent = {
        id = 950, x = 10, y = 0, is_dead = true,
        properties = { team = "1", is_dead = "true", mana_regen = "10" },
        get = function(self, k, d) return self.properties[k] ~= nil and self.properties[k] or d end,
    }
    loci.on_property_changed(dead_ent, "mana", "40", "90")
    assert(#VfxSystem.get_floating_damage() == 0, "Dead entity must not show +N MP")

    -- 5. Inimigo escondido na moita não deve vazar "+N MP"
    local b = ArenaMap.bushes and ArenaMap.bushes[1]
    if b then
        local bx = (b.x0 + b.x1) * 0.5
        local by = (b.y0 + b.y1) * 0.5
        -- Garante que my_ent está fora da moita
        my_ent.x, my_ent.y = 0, 0
        local hidden_enemy = {
            id = 951, x = bx, y = by, is_dead = false,
            properties = { team = "2", is_dead = "false", mana_regen = "10" },
            get = function(self, k, d) return self.properties[k] ~= nil and self.properties[k] or d end,
        }
        assert(BushStealth.is_hidden(hidden_enemy, my_ent) == true, "hidden_enemy must be hidden in bush")
        loci.on_property_changed(hidden_enemy, "mana", "40", "90")
        assert(#VfxSystem.get_floating_damage() == 0, "Hidden enemy in bush must not reveal +N MP")
    end
    VfxSystem.reset()
end

print("[Test 12] Testing Slow CC Visual Indicator (* SLOW *) & Prediction...")
loci._last_state_tick = 200
my_ent.properties.is_dead = false
my_ent.properties.stunned_until = 0
my_ent.properties.disarmed_until = 0
my_ent.properties.slowed_until = 260
my_ent.properties.slow_multiplier = 0.5
my_ent.properties.move_speed = 2.0

reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "* SLOW *"), "Entity with active slowed_until must render * SLOW * above head")
assert(not contains_text(captured_prints, "SLOW ZONE"), "Main map must not render removed test SLOW ZONE marker")

-- Verify predicted speed is scaled while slowed
my_ent.x = 0.0
my_ent.y = 0.0
keys_down = { d = true }
loci._mock_time = 110.0
_G.love.timer._time = 110.0
loci._last_state_received_time = 110.0
if loci._active then loci._active.committed = 110.0; loci._active.watchdog = 114.0 end
love.update(0.016)
loci._mock_time = 110.116
_G.love.timer._time = 110.116
loci._last_state_received_time = 110.116
if loci._active then loci._active.committed = 110.116; loci._active.watchdog = 114.116 end
love.update(0.100) -- 2.0 * 0.5 * 30 Hz * 0.1s = 3.0 units
assert(math.abs(my_ent.x - 3.0) < 0.05, string.format("Slowed local prediction expected ~3.0, got %.4f", my_ent.x))
keys_down = {}
love.update(0.016)

-- Once slowed_until expires (tick >= slowed_until), * SLOW * disappears
loci._last_state_tick = 260
my_ent.properties.slowed_until = 0
my_ent.properties.slow_multiplier = 1.0
reset_draw_captures()
love.draw()
assert(not contains_text(captured_prints, "* SLOW *"), "* SLOW * indicator must clear once slow expires")

-- Paralisia da Arya deve aparecer acima da cabeça enquanto paralyzed_until estiver ativo
my_ent.properties.paralyzed_until = 320
reset_draw_captures()
love.draw()
assert(contains_text(captured_prints, "* PARALISIA *"), "Entity with active paralyzed_until must render * PARALISIA * above head")

-- Expiração natural por tick (cur_tick >= paralyzed_until) deve limpar * PARALISIA *
loci._last_state_tick = 320
reset_draw_captures()
love.draw()
assert(not contains_text(captured_prints, "* PARALISIA *"), "* PARALISIA * must clear when cur_tick reaches paralyzed_until")

my_ent.properties.paralyzed_until = 0
loci._last_state_tick = 260

-- Outro jogador (entidade remota) também exibe * PARALISIA * quando paralyzed_until está ativo
do
    local orig_get_entities = loci.get_entities
    local remote_arya = {
        id = 777, x = 8, y = 0, vx = 0, vy = 0,
        properties = {
            entity_type = "player", character_name = "arya",
            hp = "100", max_hp = "100", is_dead = false,
            paralyzed_until = 320,
        },
        get = function(self, k, d) local v = self.properties[k]; if v == nil then return d end; return v end,
    }
    loci.get_entities = function() return { my_ent, remote_arya } end
    reset_draw_captures()
    love.draw()
    assert(contains_text(captured_prints, "* PARALISIA *"), "Remote entity with active paralyzed_until must render * PARALISIA *")

    -- Quando AssetCatalog fornece o badge "paralyzed", ele é desenhado em >= 20px E o rótulo PARALISIA continua visível na pílula
    local AssetCatalog = require("src.asset_catalog")
    local orig_badge = AssetCatalog.status_badge
    local orig_draw_centered = AssetCatalog.draw_centered
    local requested_badges = {}
    local drawn_w, drawn_h = 0, 0
    local fake_img = {}
    AssetCatalog.status_badge = function(name)
        requested_badges[name] = true
        if name == "paralyzed" then return fake_img end
        return orig_badge(name)
    end
    AssetCatalog.draw_centered = function(img, cx, cy, w, h, ...)
        if img == fake_img then
            drawn_w, drawn_h = w or 0, h or 0
            return true
        end
        return orig_draw_centered(img, cx, cy, w, h, ...)
    end
    reset_draw_captures()
    love.draw()
    assert(requested_badges["paralyzed"] == true and drawn_w >= 20 and drawn_h >= 20,
        "Entity with active paralyzed_until must draw 'paralyzed' badge at >= 20px when AssetCatalog is available")
    assert(contains_text(captured_prints, "PARALISIA"),
        "Entity with active paralyzed_until must keep PARALISIA banner text visible even when AssetCatalog badge is active")

    AssetCatalog.status_badge = orig_badge
    AssetCatalog.draw_centered = orig_draw_centered
    loci.get_entities = orig_get_entities
end
print("  -> Passed: Slow/Paralysis CC visual feedback, floor zone rendering, and local prediction verified.")

-- ============================================================================
-- Test 13: Local Player Death Clears Velocity & Reconciliation Drift (Card #116)
-- ============================================================================
print("[Test 13] Testing Local Player Death Clears Velocity & Reconciliation Error...")
local hero_dead = loci.get_my_entity()
assert(hero_dead ~= nil, "Local hero entity must exist for death test")
hero_dead.x = 18.0
hero_dead.y = -4.0
hero_dead.server_x = 12.5
hero_dead.server_y = -4.0
hero_dead.vx = 2.2
hero_dead.vy = 0.0
hero_dead._error_x = -5.5
hero_dead._error_y = 0.5

loci.on_property_changed(hero_dead, "is_dead", "false", "true")
assert(hero_dead.vx == 0 and hero_dead.vy == 0, "is_dead -> true must zero entity velocity")
assert(hero_dead._error_x == 0 and hero_dead._error_y == 0, "is_dead -> true must clear reconciliation error")
assert(math.abs(hero_dead.x - 12.5) < 1e-4 and math.abs(hero_dead.y - (-4.0)) < 1e-4,
    "is_dead -> true must snap local hero to authoritative death coordinates")
print("  -> Passed: Local player death clears velocity and reconciliation drift.")

-- ============================================================================
-- Test 14: Slot 1 Basic Attack Never Shows MANA Lock at 0 Mana (Card #118)
-- ============================================================================
print("[Test 14] Testing Slot 1 Basic Attack Remains Unlocked at 0 Mana...")
hero_dead.is_dead = false
hero_dead.properties.is_dead = "false"
hero_dead.properties.mana = "0"
hero_dead.properties.skills_list = "slash,fury_reward,whirlwind_dash,blade_throw"
hero_dead.properties.character_name = "arya"
love.update(0.016)
local slot1_state = virtual_joystick.get_skill_slot_state and virtual_joystick.get_skill_slot_state(1)
if slot1_state then
    assert(slot1_state.locked_reason ~= "MANA", "Slot 1 basic attack must not be locked for MANA at 0 mana")
end
print("  -> Passed: Slot 1 basic attack remains unlocked at 0 mana.")

-- ============================================================================
-- Test 15: Keyboard-Only PC Controls (WASD + Space/J/K/L hold-to-aim + P swap, No Combat Mouse)
-- ============================================================================
print("[Test 15] Testing Keyboard-Only PC Controls (J/K/L hold-to-aim along facing, P swap, no mouse)...")
local kb_actions = {}
local orig_send_action_t15 = loci.send_action
loci.send_action = function(slot, dx, dy)
    table.insert(kb_actions, { slot = slot, dx = dx, dy = dy })
    return orig_send_action_t15(slot, dx, dy)
end

-- Simula movimento para o norte (W segurado) -> facing = (0, -1)
local orig_isDown_t15 = love.keyboard.isDown
love.keyboard.isDown = function(k)
    return k == "w"
end
love.update(0.016)

-- Pressionar J (slot 2) não dispara imediatamente; exibe preview de trajetória e dispara ao soltar para o norte
local count_before = #kb_actions
love.keypressed("j")
assert(#kb_actions == count_before, "Holding J must preview aim without casting until released")

local aim_lines = 0
local orig_line_t15 = love.graphics.line
love.graphics.line = function(...)
    aim_lines = aim_lines + 1
    if orig_line_t15 then return orig_line_t15(...) end
end
reset_draw_captures()
love.draw()
love.graphics.line = orig_line_t15
assert(aim_lines > 0, "Holding J must draw trajectory preview line")
assert(contains_text(captured_prints, "Espaço/J/K/L: Skills"), "HUD controls bar must show Espaço/J/K/L: Skills")
assert(contains_text(captured_prints, "P: Trocar"), "HUD controls bar must show P: Trocar")

love.keyreleased("j")
assert(#kb_actions == count_before + 1, "Releasing J must cast slot 2")
assert(kb_actions[#kb_actions].slot == 2, "J must trigger slot 2")
assert(math.abs(kb_actions[#kb_actions].dx - 0) < 1e-4 and math.abs(kb_actions[#kb_actions].dy - (-1)) < 1e-4,
    "J cast must follow north facing direction (0, -1)")

-- K (slot 3) e L (slot 4) seguem a mesma mecânica de segurar e soltar
love.keypressed("k")
love.keyreleased("k")
assert(kb_actions[#kb_actions].slot == 3, "K must trigger slot 3")

love.keypressed("l")
love.keyreleased("l")
assert(kb_actions[#kb_actions].slot == 4, "L must trigger slot 4")

-- Teclas antigas Q/E/R e clique do mouse na arena aberta não disparam habilidades
local count_after_jkl = #kb_actions
love.keypressed("q"); love.keyreleased("q")
love.keypressed("e"); love.keyreleased("e")
love.keypressed("r"); love.keyreleased("r")
assert(love.mousepressed(400, 300, 1, false, 1) == false, "In-game open arena mouse click must be ignored")
assert(#kb_actions == count_after_jkl, "Old Q/E/R keys and open arena mouse must not cast skills")

-- Botões virtuais de skill (slot 3 em 1024, 490) continuam clicáveis/arrastáveis com o mouse no desktop (para testes rápidos da Touch UI)
hero_dead.properties.mana = "100"
_G.love.timer._time = _G.love.timer._time + 20.0
love.update(0.016)
assert(love.mousepressed(1024, 490, 1, false, 1) == true, "Mouse press on virtual skill 3 button must succeed")
assert(love.mousemoved(1080, 490, 56, 0, false) == true, "Mouse drag on virtual skill 3 button must update aim")
assert(love.mousereleased(1080, 490, 1, false, 1) == true, "Mouse release on virtual skill 3 button must release")
love.update(0.016)
assert(#kb_actions == count_after_jkl + 1 and kb_actions[#kb_actions].slot == 3,
    "Mouse click+drag+release on virtual skill 3 button must cast slot 3")

-- Barra HUD superior continua clicável com o mouse no PC (KDA / Sair)
local kda_ui_mod = require("kda_ui")
local kda_before_click = kda_ui_mod.is_visible()
assert(love.mousepressed(500, 25, 1, false, 1) == true, "Top HUD bar KDA button must accept mouse click in-game")
love.update(0.016)
assert(kda_ui_mod.is_visible() ~= kda_before_click, "Clicking KDA HUD button must toggle KDA scoreboard")
-- Restaurar estado do KDA
love.mousepressed(500, 25, 1, false, 1)
love.update(0.016)

-- P troca de personagem (ability 999)
love.keypressed("p")
assert(kb_actions[#kb_actions].slot == 999, "P must trigger hero swap (ability 999)")

love.keyboard.isDown = orig_isDown_t15
loci.send_action = orig_send_action_t15
print("  -> Passed: Keyboard-only PC controls (J/K/L hold-to-aim, P swap, no combat mouse) verified.")

print("[Test 16] Testing Scaled Action Aiming via loci.send_action_scaled (ground_aoe vs directional)...")
local orig_send_action_t16 = loci.send_action
local orig_send_scaled_t16 = loci.send_action_scaled
local orig_get_my_t16 = loci.get_my_entity

local archer_ent = {
    id = 777,
    x = 0,
    y = 0,
    vx = 0,
    vy = 0,
    properties = {
        character_name = "archer",
        skills_list = "quick_shot,piercing_arrow,tactical_roll,arrow_rain",
        mana = "200",
        hp = "5000",
        max_hp = "5000",
        team = "1",
        is_dead = "false",
    },
    get = function(self, k, d)
        local v = self.properties[k]
        if v == nil then return d end
        return v
    end,
}
loci.get_my_entity = function() return archer_ent end

local action_calls = {}
local scaled_calls = {}
loci.send_action = function(slot, dx, dy)
    table.insert(action_calls, { slot = slot, dx = dx, dy = dy })
end
loci.send_action_scaled = function(slot, dx, dy)
    table.insert(scaled_calls, { slot = slot, dx = dx, dy = dy })
end

_G.love.timer._time = _G.love.timer._time + 30.0
virtual_joystick.reset()
virtual_joystick.update(1280, 720)
love.update(0.016) -- sincroniza slots do archer (slot 2=directional, slot 4=ground_aoe)

-- Slot 4 (arrow_rain, ground_aoe) em (1152, 432): arrasto parcial (~78.75px -> ~0.50 do alcance)
assert(virtual_joystick.handle_touchpress("t16_rain", 1152, 432) == true)
assert(virtual_joystick.handle_touchmove("t16_rain", 1152 + 78.75, 432) == true)
assert(virtual_joystick.is_aiming(4) == true, "Slot 4 arrow_rain must enter aiming")
assert(virtual_joystick.handle_touchrelease("t16_rain") == true)
love.update(0.016)

assert(#scaled_calls == 1 and scaled_calls[1].slot == 4, "ground_aoe partial drag must call loci.send_action_scaled")
assert(#action_calls == 0, "ground_aoe partial drag must not fall back to normalized loci.send_action")
local scaled_len = math.sqrt(scaled_calls[1].dx ^ 2 + scaled_calls[1].dy ^ 2)
assert(scaled_len > 0.45 and scaled_len < 0.55,
    string.format("Expected scaled vector len ~0.50, got %.4f", scaled_len))

-- Slot 2 (piercing_arrow, directional) em (960, 612): arrasto parcial usa loci.send_action (alcance fixo)
assert(virtual_joystick.handle_touchpress("t16_pierce", 960, 612) == true)
assert(virtual_joystick.handle_touchmove("t16_pierce", 960 + 78.75, 612) == true)
assert(virtual_joystick.is_aiming(2) == true, "Slot 2 piercing_arrow must enter aiming")
assert(virtual_joystick.handle_touchrelease("t16_pierce") == true)
love.update(0.016)

assert(#action_calls == 1 and action_calls[1].slot == 2, "directional skill drag must call loci.send_action")
assert(#scaled_calls == 1, "directional skill drag must not call loci.send_action_scaled")

loci.send_action = orig_send_action_t16
loci.send_action_scaled = orig_send_scaled_t16
loci.get_my_entity = orig_get_my_t16
print("  -> Passed: Scaled action aiming via loci.send_action_scaled verified.")

-- ============================================================================
-- Test 17: Auto-Aim in PC Keyboard (J/K/L), Ground AoE Distance, Allies & Mobile Quick-Tap (Card #125)
-- ============================================================================
print("[Test 17] Testing Auto-Aim on PC Keyboard (J/K/L), Ground AoE Distance, Allies & Mobile Quick-Tap...")
local orig_send_action_t17 = loci.send_action
local orig_send_scaled_t17 = loci.send_action_scaled
local orig_send_move_t17 = loci.send_move
local orig_get_my_t17 = loci.get_my_entity
local orig_get_entities_t17 = loci.get_entities
local orig_isDown_t17 = love.keyboard.isDown

local t17_actions = {}
local t17_scaled = {}
loci.send_move(0, 0)
loci.send_move = function() end
loci.send_action = function(slot, dx, dy)
    table.insert(t17_actions, { slot = slot, dx = dx, dy = dy })
end
loci.send_action_scaled = function(slot, dx, dy)
    table.insert(t17_scaled, { slot = slot, dx = dx, dy = dy })
end

local my_t17 = {
    id = 800,
    x = 0,
    y = 0,
    vx = 0,
    vy = 0,
    properties = {
        character_name = "archer",
        skills_list = "quick_shot,piercing_arrow,tactical_roll,arrow_rain",
        mana = "300",
        hp = "5000",
        max_hp = "5000",
        team = "1",
        is_dead = "false",
    },
    get = function(self, k, d)
        local v = self.properties[k]
        if v == nil then return d end
        return v
    end,
}
local enemy_south = {
    id = 801,
    x = 0,
    y = 24,
    properties = { team = "2", hp = "5000", max_hp = "5000", is_dead = "false", entity_type = "player" },
    get = function(self, k, d) local v = self.properties[k]; if v == nil then return d end; return v end,
}
local ally_close_full = {
    id = 802,
    x = 12,
    y = 0,
    properties = { team = "1", hp = "5000", max_hp = "5000", is_dead = "false", entity_type = "player" },
    get = function(self, k, d) local v = self.properties[k]; if v == nil then return d end; return v end,
}
local ally_mid_low = {
    id = 803,
    x = -12,
    y = 0,
    properties = { team = "1", hp = "1500", max_hp = "5000", is_dead = "false", entity_type = "player" },
    get = function(self, k, d) local v = self.properties[k]; if v == nil then return d end; return v end,
}

local t17_entities = { my_t17, enemy_south }
loci.get_my_entity = function() return my_t17 end
loci.get_entities = function() return t17_entities end

-- Segura W (move para norte 0, -1), enquanto inimigo está ao sul (0, +24)
love.keyboard.isDown = function(k) return k == "w" end
_G.love.timer._time = _G.love.timer._time + 30.0
virtual_joystick.reset()
virtual_joystick.update(1280, 720)
love.update(0.016)

-- 1. PC J (slot 2 = piercing_arrow): auto-aim no inimigo ao sul (0, +1)
love.keypressed("j"); love.keyreleased("j")
assert(#t17_actions == 1 and t17_actions[1].slot == 2, "PC J must cast slot 2")
assert(math.abs(t17_actions[1].dx - 0) < 1e-4 and math.abs(t17_actions[1].dy - 1) < 1e-4,
    string.format("PC J must auto-aim south at enemy (0, 1), got (%.3f, %.3f)", t17_actions[1].dx, t17_actions[1].dy))

-- 2. PC L (slot 4 = arrow_rain, ground_aoe): auto-aim com distância exata (0, 0.5) via send_action_scaled
love.keypressed("l"); love.keyreleased("l")
assert(#t17_scaled == 1 and t17_scaled[1].slot == 4, "PC L ground_aoe must call send_action_scaled")
assert(math.abs(t17_scaled[1].dx - 0) < 1e-4 and math.abs(t17_scaled[1].dy - 0.5) < 1e-4,
    string.format("PC L must drop arrow_rain on enemy at (0, 0.5), got (%.3f, %.3f)", t17_scaled[1].dx, t17_scaled[1].dy))

-- 3. PC K (slot 3 = tactical_roll, policy 'none'): mantém direção de movimento (0, -1)
love.keypressed("k"); love.keyreleased("k")
assert(#t17_actions == 2 and t17_actions[2].slot == 3, "PC K must cast slot 3")
assert(math.abs(t17_actions[2].dx - 0) < 1e-4 and math.abs(t17_actions[2].dy - (-1)) < 1e-4,
    string.format("PC K tactical_roll must follow movement (0, -1), got (%.3f, %.3f)", t17_actions[2].dx, t17_actions[2].dy))

-- 4. Mobile quick-tap com micro-deslize (20px) no slot 4 (arrow_rain) cai exatamente sobre o inimigo
_G.love.timer._time = _G.love.timer._time + 20.0
love.update(0.016)
assert(virtual_joystick.handle_touchpress("t17_qt", 1152, 432) == true)
assert(virtual_joystick.handle_touchmove("t17_qt", 1152 + 20, 432) == true)
assert(virtual_joystick.handle_touchrelease("t17_qt") == true)
love.update(0.016)
assert(#t17_scaled == 2 and t17_scaled[2].slot == 4, "Mobile quick-tap with 20px jitter must trigger arrow_rain auto-aim")
assert(math.abs(t17_scaled[2].dy - 0.5) < 1e-4, "Mobile quick-tap arrow_rain must scale to enemy distance (0.5)")

-- 5. Suporte aliado (Cleric: healing_light slot 2, sacred_ground slot 3 -> ally_lowest_hp em -12, 0)
my_t17.properties.character_name = "cleric"
my_t17.properties.skills_list = "smite,healing_light,sacred_ground,divine_resurgence"
t17_entities = { my_t17, enemy_south, ally_close_full, ally_mid_low }
_G.love.timer._time = _G.love.timer._time + 20.0
love.update(0.016)

love.keypressed("j"); love.keyreleased("j")
assert(#t17_actions == 3 and t17_actions[3].slot == 2)
assert(math.abs(t17_actions[3].dx - (-1)) < 1e-4 and math.abs(t17_actions[3].dy - 0) < 1e-4,
    "Cleric healing_light must auto-aim at lowest HP ally (-1, 0)")

love.keypressed("k"); love.keyreleased("k")
assert(#t17_scaled == 3 and t17_scaled[3].slot == 3, "Cleric sacred_ground must call send_action_scaled")
-- sacred_ground range = 24, ally_mid_low at (-12, 0) -> (-0.5, 0)
assert(math.abs(t17_scaled[3].dx - (-0.5)) < 1e-4 and math.abs(t17_scaled[3].dy - 0) < 1e-4,
    string.format("Cleric sacred_ground must drop at (-0.5, 0), got (%.3f, %.3f)", t17_scaled[3].dx, t17_scaled[3].dy))

-- 6. Suporte aliado (Enchanter: aegis_barrier slot 2 -> ally_nearest em +12, 0)
my_t17.properties.character_name = "enchanter"
my_t17.properties.skills_list = "kinetic_pulse,aegis_barrier,gravity_surge,bastion_overload"
ally_mid_low.x = -20 -- ally_close_full (+12, 0) é mais próximo
_G.love.timer._time = _G.love.timer._time + 20.0
love.update(0.016)

love.keypressed("j"); love.keyreleased("j")
assert(#t17_actions == 4 and t17_actions[4].slot == 2)
assert(math.abs(t17_actions[4].dx - 1) < 1e-4 and math.abs(t17_actions[4].dy - 0) < 1e-4,
    "Enchanter aegis_barrier must auto-aim at nearest ally (+1, 0)")

-- 7. Fallback quando não há alvo no alcance: usa direção de movimento (0, -1)
t17_entities = { my_t17 }
_G.love.timer._time = _G.love.timer._time + 20.0
love.update(0.016)
love.keypressed("j"); love.keyreleased("j")
assert(#t17_actions == 5 and t17_actions[5].slot == 2)
assert(math.abs(t17_actions[5].dx - 0) < 1e-4 and math.abs(t17_actions[5].dy - (-1)) < 1e-4,
    "With no valid target in range, PC J must fall back to movement direction (0, -1)")

loci.send_action = orig_send_action_t17
loci.send_action_scaled = orig_send_scaled_t17
loci.send_move = orig_send_move_t17
loci.get_my_entity = orig_get_my_t17
loci.get_entities = orig_get_entities_t17
love.keyboard.isDown = orig_isDown_t17
print("  -> Passed: Auto-aim on PC keyboard, ground AoE distance, allies, and mobile quick-tap verified.")

-- 18. Arya passive paralysis on client: zeroes vx/vy on paralyzed_until (even if fury_active is already true) and preserves active dash
do
    local saved_tick = loci._last_state_tick
    loci._last_state_tick = 100

    local p_ent = entity_mod.new_entity(555, "Arya_Para")
    p_ent.properties = {
        entity_type = "player",
        character_name = "arya",
        fury_active = true,
        dashing_until = 0,
    }
    p_ent.vx = 4.0
    p_ent.vy = -2.0

    -- 2o aliado morre com fury_active ja true: apenas paralyzed_until muda e precisa zerar vx/vy
    loci.on_property_changed(p_ent, "paralyzed_until", 0, 190)
    assert(p_ent.vx == 0 and p_ent.vy == 0, "paralyzed_until > cur_tick must zero local client vx/vy when not dashing")

    -- Durante dash ativo (dashing_until = 110 > cur_tick = 100), nem paralyzed_until nem fury_active devem zerar vx/vy
    p_ent.properties.dashing_until = 110
    p_ent.vx = 5.0
    p_ent.vy = 1.0
    loci.on_property_changed(p_ent, "paralyzed_until", 0, 190)
    assert(p_ent.vx == 5.0 and p_ent.vy == 1.0, "paralyzed_until must preserve active dash vx/vy")
    loci.on_property_changed(p_ent, "fury_active", false, true)
    assert(p_ent.vx == 5.0 and p_ent.vy == 1.0, "fury_active must preserve active dash vx/vy")

    -- Expiração da paralisia (new_val = 0) não zera velocidade indevidamente
    p_ent.properties.dashing_until = 90
    p_ent.vx = 2.0
    p_ent.vy = 0.0
    loci.on_property_changed(p_ent, "paralyzed_until", 190, 0)
    assert(p_ent.vx == 2.0 and p_ent.vy == 0.0, "paralyzed_until expiry must not clear velocity")

    loci._last_state_tick = saved_tick
    print("  -> Passed: Client paralyzed_until/fury_active velocity zeroing and dash preservation verified.")
end

-- 19. Server map_name sync updates ArenaMap & clamp bounds BEFORE clamping entities in love.update
do
    local ArenaMap = require("src.arena_map")
    local orig_get_my = loci.get_my_entity
    local orig_get_ents = loci.get_entities
    local map_ent = entity_mod.new_entity(909, "MapSyncHero")
    map_ent.x = -207.75
    map_ent.y = 0.0
    map_ent.vx = 0.0
    map_ent.vy = 0.0
    map_ent.properties = {
        entity_type = "player",
        character_name = "arya",
        is_dead = "false",
        map_name = "mata_mata_grande",
    }
    loci.get_my_entity = function() return map_ent end
    loci.get_entities = function() return { map_ent } end

    -- Começa no mapa pequeno (-150..150); receber map_name="mata_mata_grande" precisa atualizar
    -- os limites ANTES do clamp de love.update, preservando spawn em x=-207.75.
    assert(ArenaMap.use("mata_mata"))
    loci.on_property_changed(map_ent, "map_name", nil, "mata_mata_grande")
    assert(ArenaMap.NAME == "mata_mata_grande", "on_property_changed(map_name) must switch ArenaMap to mata_mata_grande")

    love.update(0.016)
    assert(math.abs(map_ent.x - (-207.75)) < 1e-4,
        string.format("Spawn at -207.75 on mata_mata_grande must not be clamped to -148, got %.2f", map_ent.x))

    -- Troca de volta para mata_mata -> limites passam para [-148, +148]
    map_ent.properties.map_name = "mata_mata"
    love.update(0.016)
    assert(ArenaMap.NAME == "mata_mata", "love.update must switch ArenaMap back to mata_mata")
    assert(math.abs(map_ent.x - (-148.0)) < 1e-4,
        string.format("After switching to mata_mata, x=-207.75 must clamp to -148, got %.2f", map_ent.x))

    loci.get_my_entity = orig_get_my
    loci.get_entities = orig_get_ents
    print("  -> Passed: map_name sync updates ArenaMap and clamp bounds before entity clamping.")
end

-- 20. Auto-aim real reach (cone/strike) and love.draw() aim indicator geometry at entity feet
do
    local orig_send_action = loci.send_action
    local orig_get_my = loci.get_my_entity
    local orig_get_entities = loci.get_entities
    local orig_isDown = love.keyboard.isDown
    local orig_circle = love.graphics.circle
    local orig_arc = love.graphics.arc
    local orig_polygon = love.graphics.polygon
    local orig_line = love.graphics.line

    local recorded_actions = {}
    loci.send_action = function(slot, dx, dy)
        table.insert(recorded_actions, { slot = slot, dx = dx, dy = dy })
    end

    -- 20a: Cone auto-aim reach (healing_light / aegis_barrier): ignores ally at 36.8u, hits ally at 35.0u
    local cleric = entity_mod.new_entity(920, "Cleric_Reach")
    cleric.x, cleric.y = 0, 0
    cleric.vx, cleric.vy = 0, 0
    cleric.properties = {
        entity_type = "player",
        character_name = "cleric",
        skills_list = "smite,healing_light,sacred_ground,divine_resurgence",
        team = "1",
        hp = "100", max_hp = "100",
        mana = "300", max_mana = "300",
        is_dead = false,
    }
    local ally_too_far = entity_mod.new_entity(921, "Ally_36_8")
    ally_too_far.x, ally_too_far.y = 36.8, 0
    ally_too_far.properties = { entity_type = "player", team = "1", hp = "10", max_hp = "100", is_dead = false }

    local ally_in_cone = entity_mod.new_entity(922, "Ally_35_0")
    ally_in_cone.x, ally_in_cone.y = 0, 35.0
    ally_in_cone.properties = { entity_type = "player", team = "1", hp = "50", max_hp = "100", is_dead = false }

    loci.get_my_entity = function() return cleric end
    loci.get_entities = function() return { cleric, ally_too_far, ally_in_cone } end
    love.keyboard.isDown = function(k) return k == "d" end -- fallback dir (1, 0)

    virtual_joystick.reset()
    virtual_joystick.update(1280, 720)
    _G.love.timer._time = _G.love.timer._time + 20.0
    love.update(0.016)
    cleric.x, cleric.y = 0, 0
    love.keypressed("j"); love.keyreleased("j")
    assert(#recorded_actions == 1 and recorded_actions[1].slot == 2,
        "expected 1 action on slot 2, got " .. tostring(#recorded_actions))
    assert(math.abs(recorded_actions[1].dx) < 1e-4 and recorded_actions[1].dy > 0.99,
        "healing_light must ignore ally at 36.8u (beyond cone range 36.0) and aim at ally at 35.0u")

    -- aegis_barrier (enchanter, slot 2, ally_nearest): ignores ally at 36.8u, falls back to (1, 0)
    local enchanter = entity_mod.new_entity(927, "Enchanter_Reach")
    enchanter.x, enchanter.y = 0, 0
    enchanter.vx, enchanter.vy = 0, 0
    enchanter.properties = {
        entity_type = "player",
        character_name = "enchanter",
        skills_list = "kinetic_pulse,aegis_barrier,gravity_surge,bastion_overload",
        team = "1",
        hp = "100", max_hp = "100",
        mana = "300", max_mana = "300",
        is_dead = false,
    }
    loci.get_my_entity = function() return enchanter end
    loci.get_entities = function() return { enchanter, ally_too_far } end
    _G.love.timer._time = _G.love.timer._time + 20.0
    love.update(0.016)
    enchanter.x, enchanter.y = 0, 0
    love.keypressed("j"); love.keyreleased("j")
    assert(#recorded_actions == 2 and recorded_actions[2].slot == 2,
        "expected 2 actions after aegis_barrier, got " .. tostring(#recorded_actions))
    assert(recorded_actions[2].dx > 0.99 and math.abs(recorded_actions[2].dy) < 1e-4,
        "aegis_barrier must ignore ally at 36.8u (beyond cone range 36.0) and fall back to (1, 0)")

    -- 20b: Fury cone auto-aim: reaches a target at 23u
    local arya = entity_mod.new_entity(923, "Arya_Reach")
    arya.x, arya.y = 0, 0
    arya.vx, arya.vy = 0, 0
    arya.properties = {
        entity_type = "player",
        character_name = "arya",
        skills_list = "slash,fury_reward,whirlwind_dash,blade_throw",
        team = "1",
        hp = "100", max_hp = "100",
        mana = "300", max_mana = "300",
        is_dead = false,
    }
    local enemy_too_far = entity_mod.new_entity(924, "Enemy_30")
    enemy_too_far.x, enemy_too_far.y = 30, 0
    enemy_too_far.properties = { entity_type = "player", team = "2", hp = "100", max_hp = "100", is_dead = false }

    local enemy_in_cone = entity_mod.new_entity(925, "Enemy_23")
    enemy_in_cone.x, enemy_in_cone.y = 0, -23
    enemy_in_cone.properties = { entity_type = "player", team = "2", hp = "100", max_hp = "100", is_dead = false }

    loci.get_my_entity = function() return arya end
    loci.get_entities = function() return { arya, enemy_too_far, enemy_in_cone } end
    _G.love.timer._time = _G.love.timer._time + 20.0
    love.update(0.016)
    arya.x, arya.y = 0, 0
    love.keypressed("j"); love.keyreleased("j")
    assert(#recorded_actions == 3 and recorded_actions[3].slot == 2)
    assert(math.abs(recorded_actions[3].dx) < 1e-4 and recorded_actions[3].dy < -0.99,
        "fury_reward must ignore enemy at 30u and aim at enemy at 23u")

    -- 20c: love.draw() aim indicator origin at entity feet (my_entity.y * VISUAL_SCALE) and shapes
    local captured = { circles = {}, arcs = {}, polygons = {}, lines = {} }
    love.graphics.circle = function(mode, x, y, r)
        table.insert(captured.circles, { mode = mode, x = x, y = y, r = r })
    end
    love.graphics.arc = function(mode, arctype, x, y, r, a1, a2)
        table.insert(captured.arcs, { mode = mode, arctype = arctype, x = x, y = y, r = r, a1 = a1, a2 = a2 })
    end
    love.graphics.polygon = function(mode, ...)
        table.insert(captured.polygons, { mode = mode, args = { ... } })
    end
    love.graphics.line = function(x1, y1, x2, y2)
        table.insert(captured.lines, { x1 = x1, y1 = y1, x2 = x2, y2 = y2 })
    end

    local function draw_while_holding(entity, key, x, y)
        captured.circles, captured.arcs, captured.polygons, captured.lines = {}, {}, {}, {}
        loci.get_my_entity = function() return entity end
        loci.get_entities = function() return { entity } end
        love.keyboard.isDown = function(k) return k == "d" end
        _G.love.timer._time = _G.love.timer._time + 20.0
        love.update(0.016)
        entity.x, entity.y = x, y
        love.keypressed(key)
        love.draw()
        love.keyreleased(key)
    end

    -- Fury uses the published angle, anchored at the caster's feet.
    arya.properties.skill_ranges = "fury_reward=24:9:60"
    draw_while_holding(arya, "j", 0, 20)
    local fury_arcs = 0
    for _, a in ipairs(captured.arcs) do
        if a.arctype == "pie" and a.y == 160 and a.x == 0 and a.r == 192 then
            assert(math.abs(a.a2 - a.a1 - math.rad(120)) < 1e-4)
            fury_arcs = fury_arcs + 1
        end
    end
    assert(fury_arcs == 2, "fury aim preview must fill and outline the 120-degree sector")

    -- Corridor (whirlwind_dash, slot 3 / "k", aoe = 10 * 8 = 80px) -> 4 semicircles closing both ends
    draw_while_holding(arya, "k", 0, 20)
    local corridor_arcs = 0
    for _, a in ipairs(captured.arcs) do
        if math.abs(a.y - 160) < 1e-4 and math.abs(a.r - 80) < 1e-4 then
            corridor_arcs = corridor_arcs + 1
        end
    end
    assert(#captured.polygons >= 2 and corridor_arcs == 4,
        "corridor aim preview must render closed capsule with 4 semicircles (r=80) at entity feet y=160")

    -- Cone (healing_light, slot 2 / "j", range = 36 * 8 = 288px) -> 2 pie arcs (fill + outline) at feet, no tip circle (r=12)
    draw_while_holding(cleric, "j", 0, 20)
    local cone_pies = 0
    for _, a in ipairs(captured.arcs) do
        if a.arctype == "pie" and math.abs(a.y - 160) < 1e-4 and math.abs(a.r - 288) < 1e-4 then
            cone_pies = cone_pies + 1
        end
    end
    assert(cone_pies == 2, "cone aim preview must render 2 pie arcs (fill+line, r=288) at entity feet y=160")
    for _, c in ipairs(captured.circles) do
        assert(not (math.abs(c.y - 160) < 1e-4 and math.abs(c.r - 12) < 1e-4),
            "cone aim preview must not draw protruding visual aoe=1.5 circle (r=12)")
    end

    -- Point with aoe == 0 (piercing_arrow, slot 2 / "j") -> no zero-radius circle, centerline at y=160
    local archer = entity_mod.new_entity(926, "Archer_Point0")
    archer.x, archer.y = 0, 20
    archer.vx, archer.vy = 0, 0
    archer.properties = {
        entity_type = "player",
        character_name = "archer",
        skills_list = "quick_shot,piercing_arrow,tactical_roll,arrow_rain",
        team = "1",
        hp = "100", max_hp = "100",
        mana = "300", max_mana = "300",
        is_dead = false,
    }
    draw_while_holding(archer, "j", 0, 20)
    for _, c in ipairs(captured.circles) do
        assert(c.r > 0.5, "point skill with aoe == 0 must not draw degenerate zero-radius circle")
    end
    local has_point_centerline = false
    for _, l in ipairs(captured.lines) do
        if math.abs(l.y1 - 160) < 1e-4 and math.abs(l.y2 - 160) < 1e-4 then
            has_point_centerline = true
        end
    end
    assert(has_point_centerline, "point skill with aoe == 0 must still draw aim centerline at y=160")

    loci.send_action = orig_send_action
    loci.get_my_entity = orig_get_my
    loci.get_entities = orig_get_entities
    love.keyboard.isDown = orig_isDown
    love.graphics.circle = orig_circle
    love.graphics.arc = orig_arc
    love.graphics.polygon = orig_polygon
    love.graphics.line = orig_line
    print("  -> Passed: Auto-aim real reach (cone/strike) and love.draw() aim indicator shapes verified.")
end

-- 21. Arya Fury HUD countdown pill (PC + mobile), invulnerability/Fury visuals, and trigger_ally_death dedup
do
    local sprite_anim = require("src.sprite_anim")
    local orig_get_my = loci.get_my_entity
    local orig_get_entities = loci.get_entities
    local orig_ellipse = love.graphics.ellipse
    local orig_trigger = sprite_anim.trigger_ally_death

    local arya = entity_mod.new_entity(930, "Arya_Fury_UI")
    arya.x, arya.y = 0, 0
    arya.vx, arya.vy = 0, 0
    arya.properties = {
        entity_type = "player",
        character_name = "arya",
        skills_list = "slash,fury_reward,whirlwind_dash,blade_throw",
        team = "1",
        hp = "100", max_hp = "100",
        mana = "300", max_mana = "300",
        is_dead = false,
        fury_active = "true",
        fury_until = 280,
        paralyzed_until = 160,
        invulnerable_until = 160,
    }

    local captured_ellipses = {}
    love.graphics.ellipse = function(mode, x, y, rx, ry)
        table.insert(captured_ellipses, { mode = mode, x = x, y = y, rx = rx, ry = ry })
    end

    loci.get_my_entity = function() return arya end
    loci.get_entities = function() return { arya } end
    loci._last_state_tick = 100 -- 180 ticks remaining = 6.0s Fury; paralyzed & invuln active (160 > 100)
    virtual_joystick.reset()
    virtual_joystick.update(1280, 720)
    _G.love.timer._time = _G.love.timer._time + 20.0
    love.update(0.016)
    reset_draw_captures()
    love.draw()

    -- 21a: PC hotbar mostra "6.0s" e mobile virtual_joystick recebe buff_remaining=6.0
    assert(contains_text(captured_printf, "6.0s"), "PC hotbar must show Fury countdown pill '6.0s'")
    assert(math.abs((virtual_joystick.get_skill_state(2).buff_remaining or 0) - 6.0) < 0.05,
        "Mobile virtual_joystick must sync buff_remaining=6.0 for fury_reward")

    -- 21b: Luto com invulnerabilidade mostra "* PARALISIA • IMUNE *" e halos no plano do chão
    assert(contains_text(captured_prints, "PARALISIA • IMUNE"),
        "Paralyzed + invulnerable Arya must render PARALISIA • IMUNE pill")
    assert(#captured_ellipses >= 4, "Invulnerable + paralyzed Arya must render team shadow + ground halos")

    -- 21c: Mesmo se fury_reward entrar em cooldown (ex.: 2a baixa aliada), pílula "6.0s" continua visível
    love.keypressed("j"); love.keyreleased("j")
    reset_draw_captures()
    love.draw()
    assert(contains_text(captured_printf, "6.0s"),
        "Fury countdown pill '6.0s' must remain visible even when fury_reward is on cooldown")

    -- 21d: Pós-luto (tick 180 >= 160): invulnerabilidade/paralisia encerram e Fúria mantém aura no chão
    loci._last_state_tick = 180 -- 100 ticks remaining (~3.3s)
    arya.properties.paralyzed_until = 0
    arya.properties.invulnerable_until = 0
    captured_ellipses = {}
    love.update(0.016)
    reset_draw_captures()
    love.draw()
    assert(contains_text(captured_printf, "3.3s") and contains_text(captured_prints, "3.3s"),
        "Fury countdown must update to 3.3s on both PC hotbar and mobile button")
    assert(not contains_text(captured_prints, "PARALISIA"), "PARALISIA must clear after grief ends")
    assert(#captured_ellipses >= 3, "Post-grief active Fury must render Fury ground aura alongside shadow")

    -- 21e: Expiração de fury_until (tick 280) limpa timer e buff_remaining
    loci._last_state_tick = 280
    love.update(0.016)
    reset_draw_captures()
    love.draw()
    assert(not contains_text(captured_prints, "3.3s") and not contains_text(captured_prints, "0.0s"),
        "Expired Fury must clear countdown pill")
    assert((virtual_joystick.get_skill_state(2).buff_remaining or 0) == 0,
        "Expired Fury must clear virtual_joystick buff_remaining")

    -- 21f: trigger_ally_death dispara apenas 1x na 1a morte aliada (paralyzed_until + fury_active) e 1x na 2a morte
    local grief_calls = 0
    sprite_anim.trigger_ally_death = function(...)
        grief_calls = grief_calls + 1
        return orig_trigger(...)
    end
    local a2 = entity_mod.new_entity(931, "Arya_Dedup")
    a2.properties = { entity_type = "player", character_name = "arya", dashing_until = 0, paralyzed_until = 0, fury_active = false }
    loci._last_state_tick = 400
    a2.properties.paralyzed_until = 490
    loci.on_property_changed(a2, "paralyzed_until", 0, 490)
    a2.properties.fury_active = true
    loci.on_property_changed(a2, "fury_active", false, true)
    assert(grief_calls == 1, "1st ally death updating paralyzed_until + fury_active must trigger grief animation once, got " .. tostring(grief_calls))

    loci._last_state_tick = 450
    a2.properties.paralyzed_until = 540
    loci.on_property_changed(a2, "paralyzed_until", 490, 540)
    assert(grief_calls == 2, "2nd ally death increasing paralyzed_until must re-trigger grief animation, got " .. tostring(grief_calls))

    sprite_anim.trigger_ally_death = orig_trigger
    love.graphics.ellipse = orig_ellipse
    loci.get_my_entity = orig_get_my
    loci.get_entities = orig_get_entities
    print("  -> Passed: Fury HUD countdown pill, invulnerability/Fury visuals, and grief dedup verified.")
end

print("\n>>> ALL CLIENT INTEGRATION TESTS PASSED SUCCESSFULLY! <<<")
