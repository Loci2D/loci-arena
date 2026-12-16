-- Unit tests for client modules: ProceduralAnim and VirtualJoystick (Phase 4 of Issue #59)

package.path = "./client/src/?.lua;./client/?.lua;./?.lua;" .. package.path

local function assert_near(actual, expected, eps, msg)
    eps = eps or 1e-4
    if math.abs((actual or 0) - expected) > eps then
        error(string.format("%s: expected %.6f, got %.6f (eps=%.6f)", msg or "assert_near", expected, actual or 0, eps), 2)
    end
end

local passed = 0
local function run_test(name, fn)
    fn()
    passed = passed + 1
    print("  [PASS] " .. name)
end

print("=== Phase 4: Client Modules Unit Tests ===")

-- ----------------------------------------------------------------------------
-- ProceduralAnim tests
-- ----------------------------------------------------------------------------
run_test("ProceduralAnim computes 8-way directions, facing, legacy mode, and state cleanup", function()
    package.loaded["procedural_anim"] = nil
    local ProceduralAnim = require("procedural_anim")

    local s0 = ProceduralAnim.get_state(1)
    assert(s0.direction == "south" and s0.facing == 1 and s0.is_moving == false)

    -- Cardinal & diagonal directions
    local cases = {
        { vx = 1, vy = 0, dir = "east", facing = 1 },
        { vx = 1, vy = 1, dir = "south-east", facing = 1 },
        { vx = 0, vy = 1, dir = "south", facing = 1 },
        { vx = -1, vy = 1, dir = "south-west", facing = -1 },
        { vx = -1, vy = 0, dir = "west", facing = -1 },
        { vx = -1, vy = -1, dir = "north-west", facing = -1 },
        { vx = 0, vy = -1, dir = "north", facing = -1 }, -- keeps previous facing
        { vx = 1, vy = -1, dir = "north-east", facing = 1 },
    }
    for _, c in ipairs(cases) do
        local st = ProceduralAnim.update_walk(0.016, 1, true, c.vx, c.vy)
        assert(st.direction == c.dir, string.format("expected %s, got %s", c.dir, tostring(st.direction)))
        assert(st.facing == c.facing, string.format("expected facing %d, got %d", c.facing, st.facing))
        assert(st.tilt_angle == 0 and st.bob_offset == 0 and st.squash_x == 1 and st.squash_y == 1)
    end

    -- Stopping preserves last direction
    local stopped = ProceduralAnim.update_walk(0.016, 1, false, 0, 0)
    assert(stopped.is_moving == false and stopped.direction == "north-east")

    -- Legacy facing_dir signature
    local leg_left = ProceduralAnim.update_walk(0.016, 2, true, -1)
    assert(leg_left.direction == "west" and leg_left.facing == -1)
    local fx, fy = ProceduralAnim.get_facing_vector(2)
    assert_near(fx, -1.0, 1e-4, "legacy left facing vector dx")
    assert_near(fy, 0.0, 1e-4, "legacy left facing vector dy")

    local leg_right = ProceduralAnim.update_walk(0.016, 2, true, 1)
    assert(leg_right.direction == "east" and leg_right.facing == 1)
    fx, fy = ProceduralAnim.get_facing_vector(2)
    assert_near(fx, 1.0, 1e-4, "legacy right facing vector dx")
    assert_near(fy, 0.0, 1e-4, "legacy right facing vector dy")

    -- resolve_cast_direction: stopped fallback uses last direction/facing instead of hardcoded (0, -1),
    -- and integrates cleanly with active movement and auto-aim target vector
    ProceduralAnim.update_walk(0.016, 1, true, 0, 1) -- move south
    ProceduralAnim.update_walk(0.016, 1, false, 0, 0) -- stop
    local cdx, cdy = ProceduralAnim.resolve_cast_direction(1, 0, 0)
    assert_near(cdx, 0.0, 1e-4, "stopped cast dx uses last facing (south)")
    assert_near(cdy, 1.0, 1e-4, "stopped cast dy uses last facing (south)")

    -- Active movement overrides stopped facing
    cdx, cdy = ProceduralAnim.resolve_cast_direction(1, -1, 0)
    assert_near(cdx, -1.0, 1e-4, "active movement cast dx")
    assert_near(cdy, 0.0, 1e-4, "active movement cast dy")

    -- Auto-aim target vector takes priority when provided (Card #92 integration)
    cdx, cdy = ProceduralAnim.resolve_cast_direction(1, 0, 0, 3, 4)
    assert_near(cdx, 0.6, 1e-4, "auto-aim cast dx")
    assert_near(cdy, 0.8, 1e-4, "auto-aim cast dy")

    -- clear_state resets entity
    ProceduralAnim.clear_state(1)
    assert(ProceduralAnim.get_state(1).direction == "south")
end)

-- ----------------------------------------------------------------------------
-- VirtualJoystick tests
-- ----------------------------------------------------------------------------
run_test("VirtualJoystick dynamic movement stick activates in bottom-left, clamps radius, and supports multitouch", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.update(1280, 720)
    VJ.reset()

    -- Outside bottom-left quadrant must NOT activate movement joystick
    assert(VJ.handle_touchpress("t_bad1", 700, 500) == false) -- right half
    assert(VJ.handle_touchpress("t_bad2", 200, 200) == false) -- top half
    assert(VJ.is_move_active() == false)

    -- Press in bottom-left (200, 500), drag 150px right (clamped to radius=75 -> dx=1.0, dy=0)
    assert(VJ.handle_touchpress("t_move", 200, 500) == true)
    assert(VJ.is_move_active() == true)
    assert(VJ.handle_touchmove("t_move", 350, 500) == true)
    local dx, dy = VJ.get_move_vector()
    assert_near(dx, 1.0, 1e-4, "clamped joystick dx")
    assert_near(dy, 0.0, 1e-4, "clamped joystick dy")

    -- Different touch ID does not affect move joystick
    assert(VJ.handle_touchmove("t_other", 200, 450) == false)
    dx, dy = VJ.get_move_vector()
    assert_near(dx, 1.0, 1e-4)

    -- Partial drag (37.5px up -> dy=-0.5)
    assert(VJ.handle_touchmove("t_move", 200, 462.5) == true)
    dx, dy = VJ.get_move_vector()
    assert_near(dx, 0.0, 1e-4)
    assert_near(dy, -0.5, 1e-4)

    -- Release resets active and vector
    assert(VJ.handle_touchrelease("t_move") == true)
    assert(VJ.is_move_active() == false)
    dx, dy = VJ.get_move_vector()
    assert_near(dx, 0.0, 1e-4)
    assert_near(dy, 0.0, 1e-4)
end)

run_test("VirtualJoystick drag-to-aim, cancellation, quick tap, and non-aiming button release", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.update(1280, 720)
    VJ.reset()

    -- Button 3 center: (1280*0.80 = 1024, 720*0.68 = 489.6), radius=50, support_aiming=true
    local b3x, b3y = 1024, 489.6

    -- 1. Drag-to-aim release
    assert(VJ.handle_touchpress("t3", b3x, b3y) == true)
    assert(VJ.is_skill_active(3) == true)
    assert(VJ.is_skill_in_deadzone(3) == true)
    assert(VJ.is_aiming(3) == false)

    -- Drag 60px right (past aim_deadzone=15 and cancel_deadzone=37.5)
    assert(VJ.handle_touchmove("t3", b3x + 60, b3y) == true)
    assert(VJ.is_skill_in_deadzone(3) == false)
    assert(VJ.is_aiming(3) == true)
    assert(VJ.is_skill_cancelled(3) == false)
    local adx, ady = VJ.get_aim_vector(3)
    assert_near(adx, 1.0, 1e-4)
    assert_near(ady, 0.0, 1e-4)

    assert(VJ.handle_touchrelease("t3") == true)
    local events = VJ.pop_release_events()
    assert(#events == 1)
    assert(events[1].skill_id == 3 and events[1].was_aiming == true and events[1].is_cancelled == false)
    assert_near(events[1].aim_dx, 1.0, 1e-4)
    assert(#VJ.pop_release_events() == 0, "pop_release_events must clear queue")

    -- 2. Drag out then drag back to center cancels cast
    assert(VJ.handle_touchpress("t3b", b3x, b3y) == true)
    VJ.handle_touchmove("t3b", b3x, b3y - 60)
    assert(VJ.is_aiming(3) == true)
    VJ.handle_touchmove("t3b", b3x + 5, b3y)
    assert(VJ.is_skill_cancelled(3) == true and VJ.is_aiming(3) == false)
    VJ.handle_touchrelease("t3b")
    events = VJ.pop_release_events()
    assert(#events == 1 and events[1].is_cancelled == true and events[1].was_aiming == false)

    -- 3. Quick tap inside deadzone
    assert(VJ.handle_touchpress("t3c", b3x, b3y) == true)
    VJ.handle_touchrelease("t3c")
    events = VJ.pop_release_events()
    assert(#events == 1 and events[1].was_aiming == false and events[1].is_cancelled == false)

    -- 4. Botão 1 (hold_to_cast): permanece ativo mesmo arrastando para fora do raio
    --    (ataque contínuo enquanto segurado); botão 2 sem aiming cancela ao sair do raio
    assert(VJ.handle_mousepressed(1152, 612, 1) == true)
    assert(VJ.is_skill_1_active() == true)
    VJ.handle_mousemoved(1152 + 100, 612)
    assert(VJ.is_skill_1_active() == true, "button 1 hold_to_cast must stay active while held")
    VJ.handle_mousereleased(1152 + 100, 612, 1)
    assert(VJ.is_skill_1_active() == false, "button 1 must deactivate on release")

    -- Botão 2 (sem aiming e sem hold_to_cast) desativa ao sair do raio
    assert(VJ.handle_mousepressed(960, 612, 1) == true)
    assert(VJ.is_skill_2_active() == true)
    VJ.handle_mousemoved(960 + 100, 612)
    assert(VJ.is_skill_2_active() == false, "button without aiming must deactivate when dragged outside radius")
    assert(VJ.handle_mousepressed(960, 612, 2) == false, "right-click must be ignored")
end)

run_test("VirtualJoystick cooldowns and push coordinate transform", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.update(1280, 720)
    VJ.reset()

    -- Cooldown (0.5s)
    assert(VJ.can_trigger_skill_2(1.0) == true)
    VJ.trigger_skill_2(1.0)
    assert(VJ.can_trigger_skill_2(1.4) == false)
    assert(VJ.can_trigger_skill_2(1.5) == true)

    -- Push coordinate mapping (e.g., 2x window -> game coords)
    VJ.set_push({
        toGame = function(_, x, y)
            return x * 0.5, y * 0.5
        end
    })
    -- Screen coords (2304, 1224) -> game coords (1152, 612) = Button 1 center
    assert(VJ.handle_touchpress("t_push", 2304, 1224) == true)
    assert(VJ.is_skill_active(1) == true)
    VJ.handle_touchrelease("t_push")
    VJ.set_push(nil)

    -- Real skill cooldown synchronization (whirlwind_dash=6.0s, blade_throw=14.0s) and disabled slot blocking
    VJ.reset()
    VJ.sync_skill_slot(3, {
        enabled = true,
        skill_name = "whirlwind_dash",
        label = "Dash",
        cooldown = 6.0,
        cooldown_remaining = 4.2,
        cooldown_duration = 6.0,
    })
    assert(VJ.can_trigger_skill(3, 10.0) == false, "slot on active server cooldown must block trigger")
    local st3 = VJ.get_skill_state(3)
    assert(st3.skill_name == "whirlwind_dash" and math.abs(st3.action_cooldown - 6.0) < 1e-6 and math.abs(st3.cooldown_remaining - 4.2) < 1e-6)

    -- While on cooldown, dragging button 3 must not enter aiming state
    assert(VJ.handle_touchpress("t_cd_drag", 1024, 489.6) == true)
    VJ.handle_touchmove("t_cd_drag", 1024 + 60, 489.6)
    assert(VJ.is_aiming(3) == false, "button on cooldown must not enter drag-to-aim")
    VJ.handle_touchrelease("t_cd_drag")
    VJ.pop_release_events()

    -- Unequipped slot (e.g. slot 4 on mage/default/warrior) blocks press activation and trigger
    VJ.sync_skill_slot(4, { enabled = false, skill_name = nil, cooldown_remaining = 0 })
    assert(VJ.can_trigger_skill(4, 20.0) == false, "disabled/unequipped slot must not trigger")
    assert(VJ.handle_touchpress("t_dis", 1152, 432) == true)
    assert(VJ.is_skill_active(4) == false, "disabled slot must consume touch without activating")

    -- Slot with locked_reason ("MANA" or "BLOQ.") must block trigger and drag-to-aim
    VJ.sync_skill_slot(2, {
        enabled = true,
        skill_name = "fury_reward",
        label = "Fúria",
        cooldown = 5.0,
        cooldown_remaining = 0,
        locked_reason = "BLOQ.",
    })
    assert(VJ.can_trigger_skill(2, 30.0) == false, "slot with locked_reason must block trigger")
    local st2 = VJ.get_skill_state(2)
    assert(st2.locked_reason == "BLOQ.", "locked_reason must be preserved in state")
    assert(VJ.handle_touchpress("t_lock_drag", 960, 612) == true)
    VJ.handle_touchmove("t_lock_drag", 960 + 60, 612)
    assert(VJ.is_aiming(2) == false, "locked slot must not enter drag-to-aim")
    VJ.handle_touchrelease("t_lock_drag")
    VJ.pop_release_events()

    -- buff_remaining (timer regressivo da Fúria) é sincronizado por slot e zerado
    VJ.sync_skill_slot(2, { enabled = true, skill_name = "fury_reward", buff_remaining = 7.3 })
    local st_buff = VJ.get_skill_state(2)
    assert(st_buff.buff_remaining == 7.3, "buff_remaining must be preserved in state")
    VJ.sync_skill_slot(2, { enabled = true, skill_name = "fury_reward", buff_remaining = 0 })
    assert(VJ.get_skill_state(2).buff_remaining == 0, "buff_remaining must reset to 0")
end)

-- ----------------------------------------------------------------------------
-- SkillRanges tests (alcances publicados pelo servidor com fallback embutido)
-- ----------------------------------------------------------------------------
run_test("SkillRanges parses the server property, ignores malformed entries and falls back to defaults", function()
    package.loaded["skill_ranges"] = nil
    local SkillRanges = require("skill_ranges")

    -- parse(): entradas válidas, espaços e números decimais
    local parsed = SkillRanges.parse("slash=16:7, fireball=64.5:9,dash=40:10")
    assert_near(parsed.slash.range, 16, 1e-9, "slash range")
    assert_near(parsed.slash.aoe, 7, 1e-9, "slash aoe")
    assert_near(parsed.fireball.range, 64.5, 1e-9, "fireball range")
    assert_near(parsed.dash.aoe, 10, 1e-9, "dash aoe")

    -- parse(): vazio/nil/lixo nunca quebra e entradas inválidas são descartadas
    assert(next(SkillRanges.parse("")) == nil and next(SkillRanges.parse(nil)) == nil, "empty -> {}")
    local bad = SkillRanges.parse("bad,x=1,y=a:b,z=-1:2,w=1:2:3:4,ok=5:2")
    assert(bad.bad == nil and bad.x == nil and bad.y == nil and bad.z == nil and bad.w == nil, "malformed entries dropped")
    assert(bad.ok and bad.ok.range == 5 and bad.ok.aoe == 2, "valid entry kept next to malformed ones")

    -- parse(): terceiro campo opcional = semi-ângulo do cone em graus (hitbox em leque)
    local cone = SkillRanges.parse("fury_reward=24:9:60")
    assert_near(cone.fury_reward.range, 24, 1e-9, "cone range")
    assert_near(cone.fury_reward.aoe, 9, 1e-9, "cone aoe")
    assert_near(cone.fury_reward.half_angle_deg, 60, 1e-9, "cone half_angle_deg")
    assert(SkillRanges.parse("fury_reward=24:9:200").fury_reward == nil, "half-angle >= 180 dropped")
    assert(SkillRanges.parse("fury_reward=24:9:0").fury_reward == nil, "half-angle 0 dropped")

    for _, bad_entry in ipairs({ "24::60", ":9:60", "24:9:", "24::9:60" }) do
        assert(not SkillRanges.parse("fury_reward=" .. bad_entry).fury_reward, "empty fields rejected")
    end
    SkillRanges.update("slash=16:7,fury_reward=24::60")
    assert_near(SkillRanges.half_angle("fury_reward"), math.rad(60), 1e-9, "invalid entry uses default cone")
    -- Sem nada publicado: usa os padrões embutidos (todas as skills com alcance)
    SkillRanges.reset()
    for _, name in ipairs({ "slash", "fury_reward", "whirlwind_dash", "blade_throw", "fireball" }) do
        assert(SkillRanges.range(name) and SkillRanges.range(name) > 0, "default range for " .. name)
        assert(SkillRanges.aoe(name) and SkillRanges.aoe(name) > 0, "default aoe for " .. name)
    end
    assert(SkillRanges.range("unknown_skill") == nil, "unknown skill has no default")
    assert(SkillRanges.range("unknown_skill", 12) == 12, "explicit fallback is returned for unknown skill")

    -- half_angle(): só habilidades em leque retornam semi-ângulo (em radianos)
    assert_near(SkillRanges.half_angle("fury_reward"), math.rad(60), 1e-9, "default cone half-angle for fury_reward")
    assert(SkillRanges.half_angle("slash") == nil, "non-cone skill has no half-angle")
    SkillRanges.update("fury_reward=30:8:45")
    assert_near(SkillRanges.half_angle("fury_reward"), math.rad(45), 1e-9, "published cone half-angle overrides default")
    SkillRanges.reset()

    -- update(): o valor publicado pelo servidor vence o padrão; lixo posterior não apaga o que já valia
    local default_slash = SkillRanges.range("slash")
    SkillRanges.update("slash=99:33")
    assert_near(SkillRanges.range("slash"), 99, 1e-9, "published slash range overrides default")
    assert_near(SkillRanges.aoe("slash"), 33, 1e-9, "published slash aoe overrides default")
    assert(SkillRanges.range("fireball") == SkillRanges.DEFAULTS.fireball.range, "skills not published keep the default")
    SkillRanges.update("???")
    assert_near(SkillRanges.range("slash"), 99, 1e-9, "garbage update keeps the last valid value")
    SkillRanges.update(nil)
    assert_near(SkillRanges.range("slash"), 99, 1e-9, "nil update keeps the last valid value")
    SkillRanges.update("fireball=80:12")
    assert_near(SkillRanges.range("fireball"), 80, 1e-9, "new character skill_ranges updates published")
    assert_near(SkillRanges.range("slash"), default_slash, 1e-9, "old character keys are cleared on valid update")
    SkillRanges.reset()
    assert_near(SkillRanges.range("slash"), default_slash, 1e-9, "reset() returns to the defaults")
end)

-- ---------------------------------------------------------------------------
-- 5. SessionStore: persistencia de servidor e session_token
-- ---------------------------------------------------------------------------
run_test("SessionStore persists connection, session_token and validates grace age", function()
    local fs_files = {}
    local prev_love = _G.love
    _G.love = {
        filesystem = {
            getInfo = function(name) return fs_files[name] ~= nil and { type = "file" } or nil end,
            read = function(name) return fs_files[name] end,
            write = function(name, content) fs_files[name] = content; return true end,
        }
    }

    local SessionStore = require("src.session_store")
    local initial = SessionStore.load()
    assert(initial.last_ip == "127.0.0.1" and initial.last_port == 8080, "defaults loaded")
    assert(not SessionStore.has_valid_token(initial, 30, 1000), "no token initially")

    SessionStore.save_session_token("192.168.0.2", 8080, "AryaPlayer", "tok_abc", 1000)
    local reloaded = SessionStore.load()
    assert(reloaded.last_ip == "192.168.0.2" and reloaded.player_name == "AryaPlayer", "connection fields persisted")
    assert(reloaded.session_token == "tok_abc", "session_token persisted")
    assert(SessionStore.has_valid_token(reloaded, 30, 1020), "token valid within 30s grace period")
    assert(not SessionStore.has_valid_token(reloaded, 30, 1045), "token expired after 30s grace period")

    SessionStore.clear_session_token()
    local cleared = SessionStore.load()
    assert(cleared.session_token == nil and not SessionStore.has_valid_token(cleared, 30, 1005), "token cleared")

    _G.love = prev_love
end)

-- ---------------------------------------------------------------------------
-- 6. ConnectScreen: presets, edicao de campos, validacao e callbacks
-- ---------------------------------------------------------------------------
run_test("ConnectScreen handles presets, textinput, validation and connect/resume callbacks", function()
    local ConnectScreen = require("src.ui.connect_screen")
    local connected_args, resumed_args = nil, nil

    ConnectScreen.init({
        initial_ip = "127.0.0.1",
        initial_port = 8080,
        initial_name = "Tester",
        can_resume = true,
        on_connect = function(ip, port, name) connected_args = { ip, port, name } end,
        on_resume = function(ip, port, name) resumed_args = { ip, port, name } end,
    })

    -- Preset 2 (LAN 192.168.0.2)
    assert(ConnectScreen.handle_press(600, 240) == true, "preset 2 hit")
    local ip, port, name = ConnectScreen.get_values()
    assert(ip == "192.168.0.2" and port == 8080 and name == "Tester", "preset updated ip/port")

    -- Focar campo nome, digitar e apagar
    assert(ConnectScreen.handle_press(400, 400) == true, "name input hit")
    assert(ConnectScreen.textinput("1") == true, "textinput appended")
    local _, _, updated_name = ConnectScreen.get_values()
    assert(updated_name == "Tester1", "name updated via textinput")
    assert(ConnectScreen.keypressed("backspace") == true, "backspace handled")
    local _, _, after_bs = ConnectScreen.get_values()
    assert(after_bs == "Tester", "backspace removed char")

    -- Botao Conectar e Retomar Sessao
    assert(ConnectScreen.handle_press(400, 520) == true, "connect button hit")
    assert(connected_args and connected_args[1] == "192.168.0.2" and connected_args[2] == 8080, "on_connect invoked")
    assert(ConnectScreen.handle_press(750, 520) == true, "resume button hit")
    assert(resumed_args and resumed_args[1] == "192.168.0.2" and resumed_args[3] == "Tester", "on_resume invoked")
end)

-- ---------------------------------------------------------------------------
-- 7. Paridade Touch (VirtualJoystick HUD bar + kda_ui.toggle)
-- ---------------------------------------------------------------------------
run_test("VirtualJoystick top HUD bar emits KDA/swap/mute/disconnect without moving joystick", function()
    local VirtualJoystick = require("virtual_joystick")
    local kda_ui = require("kda_ui")

    VirtualJoystick.set_push(nil)
    VirtualJoystick.update(1280, 720)
    VirtualJoystick.set_hud_state({ safe_top = 14, audio_enabled = true, kda_visible = false })

    -- Centro superior: 4 botoes (72 + 10 + 78 + 10 + 72 + 10 + 72 = 324 -> start_x = 478)
    assert(VirtualJoystick.handle_touchpress(1, 500, 25) == true, "KDA button hit")
    assert(VirtualJoystick.handle_touchpress(2, 580, 25) == true, "Heroi button hit")
    assert(VirtualJoystick.handle_touchpress(3, 660, 25) == true, "Som button hit")
    assert(VirtualJoystick.handle_touchpress(4, 740, 25) == true, "Sair button hit")
    assert(not VirtualJoystick.is_move_active(), "HUD bar taps must not activate movement joystick")

    local evs = VirtualJoystick.pop_hud_events()
    assert(#evs == 4 and evs[1] == "kda" and evs[2] == "swap_hero" and evs[3] == "toggle_mute" and evs[4] == "disconnect",
        "HUD events emitted in expected order")

    local was_visible = kda_ui.is_visible()
    assert(kda_ui.toggle() == (not was_visible), "kda_ui.toggle flips state")
    assert(kda_ui.toggle() == was_visible, "kda_ui.toggle restores state")
end)

run_test("ConnectScreen invokes love.keyboard.setTextInput(true/false) on focus and blur", function()
    local ConnectScreen = require("src.ui.connect_screen")
    local text_input_calls = {}
    local prev_love = _G.love
    _G.love = {
        keyboard = {
            setTextInput = function(enabled)
                table.insert(text_input_calls, enabled)
            end
        }
    }

    ConnectScreen.init({ initial_ip = "127.0.0.1", initial_port = 8080, initial_name = "Tester" })
    assert(ConnectScreen.handle_press(400, 320) == true, "ip input hit")
    assert(text_input_calls[#text_input_calls] == true, "setTextInput(true) called when input focused")

    assert(ConnectScreen.handle_press(100, 100) == false, "outside click blurs")
    assert(text_input_calls[#text_input_calls] == false, "setTextInput(false) called when blurred")

    _G.love = prev_love
end)

-- ---------------------------------------------------------------------------
-- 8. AutoAim: mira automática no inimigo vivo mais próximo
-- ---------------------------------------------------------------------------
run_test("AutoAim targets nearest living enemy of another team within range", function()
    package.loaded["auto_aim"] = nil
    local AutoAim = require("auto_aim")

    local function ent(id, x, y, team, is_dead, entity_type)
        return {
            id = id, x = x, y = y,
            team = team,
            is_dead = is_dead,
            properties = entity_type and { entity_type = entity_type } or nil,
        }
    end

    local me = ent(1, 0, 0, "1", false)
    local entities = {
        me,
        ent(2, 0, 10, "2", false),   -- inimigo a 10u (norte)
        ent(3, 30, 0, "2", false),   -- inimigo mais longe a 30u (leste)
        ent(4, 0, -8, "1", false),   -- aliado mais perto: ignorado
        ent(5, 0, 5, "2", true),     -- inimigo morto: ignorado
        ent(6, 0, 4, "2", false, "projectile"), -- não-jogador: ignorado
        ent(7, 0, 6, nil, false),    -- sem time: ignorado
    }

    -- Inimigo válido mais próximo é o id 2 (dist 10 < 30)
    local target = AutoAim.find_nearest_enemy(me, entities, 20)
    assert(target and target.id == 2, "nearest enemy must be entity 2, got " .. tostring(target and target.id))

    -- Vetor normalizado aponta para (0, +1)
    local dx, dy = AutoAim.aim_at_nearest_enemy(me, entities, 20)
    assert_near(dx, 0.0, 1e-6, "aim dx")
    assert_near(dy, 1.0, 1e-6, "aim dy")

    -- Diagonal normalizada
    entities[2].x, entities[2].y = 30, 40
    entities[3].x, entities[3].y = 300, 0 -- fora de qualquer range
    dx, dy = AutoAim.aim_at_nearest_enemy(me, entities, 100)
    assert_near(dx, 0.6, 1e-6, "diagonal aim dx")
    assert_near(dy, 0.8, 1e-6, "diagonal aim dy")

    -- Fora de alcance -> nil (fallback do chamador assume)
    dx, dy = AutoAim.aim_at_nearest_enemy(me, entities, 10)
    assert(dx == nil and dy == nil, "out of range must return nil")

    -- Sem time próprio -> nunca mira (não dá para distinguir inimigos)
    local teamless = ent(9, 0, 0, nil, false)
    assert(AutoAim.find_nearest_enemy(teamless, entities, 100) == nil, "caster without team must not aim")

    -- Alvo na mesma posição do caster -> nil (vetor degenerado)
    local stacked = ent(10, 0, 0, "2", false)
    assert(AutoAim.aim_at_nearest_enemy(me, { me, stacked }, 50) == nil, "stacked target must not aim")

    -- Suporta entidades com API ent:get(key) (estilo SDK do cliente)
    local sdk_me = {
        id = 20, x = 0, y = 0,
        get = function(_, key)
            return ({ team = "1", is_dead = "false" })[key]
        end,
    }
    local sdk_enemy = {
        id = 21, x = 0, y = -12,
        get = function(_, key)
            return ({ team = "2", is_dead = "false" })[key]
        end,
    }
    dx, dy = AutoAim.aim_at_nearest_enemy(sdk_me, { sdk_me, sdk_enemy }, 20)
    assert_near(dx, 0.0, 1e-6, "sdk aim dx")
    assert_near(dy, -1.0, 1e-6, "sdk aim dy")

    -- Suporta tabelas de entidades associativas/mapas indexadas por ID (pairs)
    local map_entities = {
        [99] = me,
        [101] = ent(101, 0, 15, "2", false),
        [102] = ent(102, 50, 0, "2", false),
    }
    local map_target = AutoAim.find_nearest_enemy(me, map_entities, 50)
    assert(map_target and map_target.id == 101, "map_entities must target id 101")

    -- Caster ou inimigo com time vazio ("") -> ignorado
    local empty_team_me = ent(30, 0, 0, "", false)
    assert(AutoAim.find_nearest_enemy(empty_team_me, entities, 100) == nil, "caster with empty team must not aim")
    local empty_team_enemy = ent(31, 0, 5, "", false)
    assert(AutoAim.find_nearest_enemy(me, { me, empty_team_enemy }, 50) == nil, "enemy with empty team must not be aimed")

    -- Inimigo com hp <= 0 é ignorado como morto mesmo sem is_dead explícito
    local hp_zero_enemy = { id = 32, x = 0, y = 5, team = "2", hp = 0 }
    assert(AutoAim.find_nearest_enemy(me, { me, hp_zero_enemy }, 50) == nil, "enemy with hp <= 0 must be ignored as dead")
end)

-- ----------------------------------------------------------------------------
-- LocalPrediction tests (cast lock casting_until + cinemática de predição)
-- ----------------------------------------------------------------------------
run_test("LocalPrediction blocks displacement during casting_until and resumes after expiry", function()
    package.loaded["local_prediction"] = nil
    local LocalPrediction = require("local_prediction")

    local env = {
        cur_tick = 100,
        tick_rate = 30.0,
        default_speed = 2.0,
        clamp = function() end,
    }

    -- Entidade "casting" até o tick 109 (casting_until > cur_tick)
    local casting_ent = {
        id = 1, x = 10, y = 20, vx = 5, vy = 5,
        properties = { casting_until = "109", move_speed = "2.2" },
    }

    -- Durante o cast lock: não desloca e zera velocidade mesmo com input ativo
    LocalPrediction.predict_local_movement(casting_ent, 1, 0, 0.016, env)
    assert_near(casting_ent.x, 10, 1e-6, "x must not move during cast lock")
    assert_near(casting_ent.y, 20, 1e-6, "y must not move during cast lock")
    assert(casting_ent.vx == 0 and casting_ent.vy == 0, "velocity must be zeroed during cast lock")

    -- Último tick do lock (cur_tick = 108 < 109): ainda bloqueado
    env.cur_tick = 108
    LocalPrediction.predict_local_movement(casting_ent, 1, 0, 0.016, env)
    assert_near(casting_ent.x, 10, 1e-6, "still locked at tick 108")

    -- Lock expira (cur_tick = 109 >= casting_until): predição normal retoma
    env.cur_tick = 109
    casting_ent.properties.casting_until = "0"
    LocalPrediction.predict_local_movement(casting_ent, 1, 0, 0.016, env)
    -- move_speed 2.2 * tick_rate 30 * dt 0.016 = 1.056 unidade para +x
    assert_near(casting_ent.x, 10 + 2.2 * 30 * 0.016, 1e-4, "prediction resumes after cast lock")
    assert_near(casting_ent.vx, 2.2, 1e-4, "vx reflects move_speed after lock")
    assert_near(casting_ent.vy, 0, 1e-6, "vy stays 0 for pure +x input")
end)

run_test("LocalPrediction normal kinematics: diagonal normalization, idle stop and clamp hook", function()
    package.loaded["local_prediction"] = nil
    local LocalPrediction = require("local_prediction")

    local clamp_calls = 0
    local env = {
        cur_tick = 0,
        tick_rate = 30.0,
        default_speed = 2.0,
        clamp = function() clamp_calls = clamp_calls + 1 end,
    }

    -- Sem casting_until: diagonal (1,1) normaliza para ~0.707 e move na velocidade da entidade
    local ent = { id = 2, x = 0, y = 0, properties = { move_speed = "2.0" } }
    LocalPrediction.predict_local_movement(ent, 1, 1, 0.016, env)
    local step = 2.0 * 30 * 0.016
    assert_near(ent.x, step / math.sqrt(2), 1e-4, "diagonal x normalized")
    assert_near(ent.y, step / math.sqrt(2), 1e-4, "diagonal y normalized")
    assert_near(math.sqrt(ent.vx^2 + ent.vy^2), 2.0, 1e-4, "velocity magnitude = move_speed")
    assert(clamp_calls == 1, "clamp hook must run once per prediction")

    -- Input zerado: para a entidade
    LocalPrediction.predict_local_movement(ent, 0, 0, 0.016, env)
    assert(ent.vx == 0 and ent.vy == 0, "idle input must zero velocity")
    assert(clamp_calls == 2, "clamp hook must run on idle frame too")

    -- Entidade nil é no-op seguro
    LocalPrediction.predict_local_movement(nil, 1, 0, 0.016, env)

    -- casting_until como string numérica via ent.get (formato Entity do SDK)
    local sdk_like = {
        x = 0, y = 0, vx = 0, vy = 0,
        get = function(_, key) return ({ casting_until = "5", move_speed = "1.5" })[key] end,
    }
    LocalPrediction.predict_local_movement(sdk_like, 1, 0, 0.016, { cur_tick = 3, tick_rate = 30, default_speed = 2 })
    assert(sdk_like.vx == 0 and sdk_like.x == 0, "ent:get('casting_until') must gate prediction")

    -- Slow CC prediction: slowed_until > cur_tick scales predicted velocity and displacement by slow_multiplier
    local slowed_ent = {
        id = 10, x = 0, y = 0,
        properties = { move_speed = "2.0", slowed_until = "50", slow_multiplier = "0.5" },
    }
    LocalPrediction.predict_local_movement(slowed_ent, 1, 0, 0.1, { cur_tick = 20, tick_rate = 30, default_speed = 2 })
    assert_near(slowed_ent.vx, 1.0, 1e-5, "slowed vx scaled by 0.5")
    assert_near(slowed_ent.x, 1.0 * 30 * 0.1, 1e-4, "slowed displacement scaled by 0.5")

    -- Expired slow (cur_tick >= slowed_until) predicts full speed
    slowed_ent.x = 0
    LocalPrediction.predict_local_movement(slowed_ent, 1, 0, 0.1, { cur_tick = 50, tick_rate = 30, default_speed = 2 })
    assert_near(slowed_ent.vx, 2.0, 1e-5, "expired slow restores full predicted vx")
    assert_near(slowed_ent.x, 2.0 * 30 * 0.1, 1e-4, "expired slow restores full predicted displacement")
end)

run_test("LocalPrediction applies +20% fury speed multiplier only inside the fury_until window", function()
    package.loaded["local_prediction"] = nil
    local LocalPrediction = require("local_prediction")

    local ent = {
        id = 20, x = 0, y = 0,
        properties = { move_speed = "2.0", fury_active = "true", fury_until = "100" },
    }
    assert_near(LocalPrediction.get_fury_multiplier(ent, 50), 1.2, 1e-6, "active fury must grant +20% speed")
    assert_near(LocalPrediction.get_fury_multiplier(ent, 100), 1.0, 1e-6, "expired fury_until must not buff")
    ent.properties.fury_active = "false"
    assert_near(LocalPrediction.get_fury_multiplier(ent, 50), 1.0, 1e-6, "fury_active=false must not buff")

    -- Predicted displacement includes the fury multiplier (2.0 * 1.2 = 2.4 u/tick)
    ent.properties.fury_active = "true"
    LocalPrediction.predict_local_movement(ent, 1, 0, 0.1, { cur_tick = 50, tick_rate = 30, default_speed = 2 })
    assert_near(ent.vx, 2.4, 1e-5, "predicted vx must include fury +20%")
end)

run_test("LocalPrediction stops displacement and zeroes velocity when is_dead is active", function()
    package.loaded["local_prediction"] = nil
    local LocalPrediction = require("local_prediction")

    local env = {
        cur_tick = 100,
        tick_rate = 30.0,
        default_speed = 2.0,
        clamp = function() end,
    }

    local dead_str = {
        id = 1, x = 15, y = -8, vx = 2.2, vy = 1.1,
        properties = { is_dead = "true", move_speed = "2.2" },
    }
    LocalPrediction.predict_local_movement(dead_str, 1, 0, 0.016, env)
    assert_near(dead_str.x, 15, 1e-6, "dead entity (string) must not move x")
    assert_near(dead_str.y, -8, 1e-6, "dead entity (string) must not move y")
    assert(dead_str.vx == 0 and dead_str.vy == 0, "dead entity (string) velocity must be zeroed")

    local dead_bool = {
        id = 2, x = 30, y = 40, vx = -2.0, vy = 0.5,
        get = function(_, key) return ({ is_dead = true, move_speed = 2.0 })[key] end,
    }
    LocalPrediction.predict_local_movement(dead_bool, 0, 1, 0.016, env)
    assert_near(dead_bool.x, 30, 1e-6, "dead entity (boolean) must not move x")
    assert_near(dead_bool.y, 40, 1e-6, "dead entity (boolean) must not move y")
    assert(dead_bool.vx == 0 and dead_bool.vy == 0, "dead entity (boolean) velocity must be zeroed")
end)

-- ---------------------------------------------------------------------------
-- VfxSystem: desacoplamento de VFX, renderização de projéteis e impacto no despawn (Cards #100 e #105)
-- ---------------------------------------------------------------------------
run_test("VfxSystem handles floating damage, screen shake, projectile tracking, and despawn impact at server coordinates", function()
    package.loaded["src.vfx_system"] = nil
    local VfxSystem = require("src.vfx_system")
    VfxSystem.reset()
    VfxSystem.configure({
        visual_scale = 8.0,
        sprite_base_size = 32,
        sprite_scale = 2,
    })

    -- 1. Floating damage & screen shake
    VfxSystem.add_floating_damage({ x = 10, y = 20 }, 420, { is_critical = true, is_shield = false })
    assert(#VfxSystem.get_floating_damage() == 1)
    assert(VfxSystem.get_floating_damage()[1].value == 420 and VfxSystem.get_floating_damage()[1].is_critical == true)

    -- Floating mana (+N MP) com arredondamento seguro para Lua 5.4 %d
    VfxSystem.add_floating_damage({ x = 12, y = 24 }, 19.6, { is_mana = true })
    assert(#VfxSystem.get_floating_damage() == 2)
    assert(VfxSystem.get_floating_damage()[2].is_mana == true)
    do
        local printed, last_color = {}, nil
        local orig_gfx = _G.love and _G.love.graphics
        _G.love = _G.love or {}
        _G.love.graphics = {
            getFont = function() return { getWidth = function(_, s) return #s * 8 end } end,
            setFont = function() end,
            push = function() end,
            pop = function() end,
            translate = function() end,
            scale = function() end,
            setColor = function(r, g, b, a) last_color = { r, g, b, a } end,
            print = function(txt) table.insert(printed, { text = txt, color = last_color }) end,
        }
        VfxSystem.draw_floating_damage()
        _G.love.graphics = orig_gfx
        local found_mp = false
        for _, entry in ipairs(printed) do
            if entry.text == "+20 MP" then
                found_mp = true
                assert(math.abs(entry.color[1] - 0.45) < 1e-6 and math.abs(entry.color[3] - 1.0) < 1e-6,
                    "mana floating text must use blue color")
            end
        end
        assert(found_mp, "draw_floating_damage must render '+20 MP' without Lua 5.4 %d error")
    end

    VfxSystem.trigger_shake(300, 0.2)
    local sx, sy = VfxSystem.get_shake_offset()
    assert(type(sx) == "number" and type(sy) == "number")
    VfxSystem.update(0.25)
    sx, sy = VfxSystem.get_shake_offset()
    assert(sx == 0 and sy == 0, "shake must decay to zero after duration")

    -- 2. Blade Throw cast + Projectile spawn -> early despawn at obstacle/enemy (18.0, -5.0)
    VfxSystem.spawn_skill_fx({
        x = 0, y = 0,
        dir_x = 1, dir_y = 0,
        ability_id = 4,
        skill_name = "blade_throw",
        character_name = "arya",
        caster_id = 1,
    })
    assert(#VfxSystem.get_visual_fx() == 1 and VfxSystem.get_visual_fx()[1].is_impact == false)

    local proj_ent = {
        id = 777,
        blueprint = "blade_throw",
        entity_type = "projectile",
        x = 4.0,
        y = 0.0,
        vx = 4.0,
        vy = 0.0,
        is_projectile = function() return true end,
        properties = { skill_name = "blade_throw", aoe_radius = "8" },
    }
    assert(VfxSystem.is_projectile_entity(proj_ent) == true)
    assert(VfxSystem.on_entity_spawned(proj_ent) == true)
    assert(VfxSystem.get_tracked_projectiles()[777] ~= nil)

    -- Simulate server despawn at impact point (18.0, -5.0) well before max range (56.0)
    local last_ent = {
        id = 777,
        blueprint = "blade_throw",
        entity_type = "projectile",
        x = 18.0,
        y = -5.0,
        is_projectile = function() return true end,
        properties = { skill_name = "blade_throw", aoe_radius = "8" },
    }
    assert(VfxSystem.on_entity_despawned(777, last_ent) == true)
    assert(VfxSystem.get_tracked_projectiles()[777] == nil, "despawned projectile removed from active tracking")

    -- Flight VFX must be terminated and replaced by the impact Stun shockwave at (18.0, -5.0)
    local fx_list = VfxSystem.get_visual_fx()
    assert(#fx_list == 1, "in-flight blade_throw VFX must be terminated on despawn")
    local impact_fx = fx_list[1]
    assert(impact_fx.is_impact == true and impact_fx.skill_name == "blade_throw")
    assert_near(impact_fx.x, 18.0, 1e-6, "impact VFX X matches server despawn X")
    assert_near(impact_fx.y, -5.0, 1e-6, "impact VFX Y matches server despawn Y")
    assert(#VfxSystem.get_particles() > 0, "despawn must emit impact particles")

    -- 3. World/AoE/support skills require world VFX even when character has sprite animations
    local world_skills = {
        "meteor_strike", "arrow_rain", "frost_nova", "earthquake_slam",
        "shield_bash", "tactical_roll", "sacred_ground", "divine_resurgence",
        "healing_light", "gravity_surge", "bastion_overload", "aegis_barrier",
    }
    for _, sk in ipairs(world_skills) do
        assert(VfxSystem.requires_world_fx(sk) == true, sk .. " must require world VFX")
    end
    local non_world_skills = {
        "slash", "fury_reward", "whirlwind_dash", "blade_throw",
        "fireball", "magic_missile", "quick_shot", "piercing_arrow",
        "smite", "kinetic_pulse", "heavy_strike", "shield",
    }
    for _, sk in ipairs(non_world_skills) do
        assert(VfxSystem.requires_world_fx(sk) == false, sk .. " must not require duplicate world VFX")
    end

    -- 4. Spawn and draw Cleric/Enchanter support & AoE VFX cleanly
    VfxSystem.reset()
    local draw_calls = 0
    _G.love = {
        graphics = {
            setColor = function() end,
            setLineWidth = function() end,
            circle = function() draw_calls = draw_calls + 1 end,
            line = function() draw_calls = draw_calls + 1 end,
        }
    }
    VfxSystem.spawn_skill_fx({ x = 0, y = 0, dir_x = 1, dir_y = 0, dist_ratio = 0.8, skill_name = "sacred_ground", character_name = "cleric" })
    assert_near(VfxSystem.get_visual_fx()[1].lifetime, 4.0, 1e-6, "sacred_ground lifetime must match 4.0s duration")
    for _, sk in ipairs({ "divine_resurgence", "healing_light", "gravity_surge", "bastion_overload", "aegis_barrier" }) do
        VfxSystem.spawn_skill_fx({ x = 2, y = -3, dir_x = 0, dir_y = 1, dist_ratio = 1.0, skill_name = sk })
    end
    VfxSystem.draw_world_effects()
    assert(draw_calls >= 12, "draw_world_effects must render Cleric/Enchanter support VFX primitives")
    _G.love = nil
end)

-- ---------------------------------------------------------------------------
-- 10. Card #101 (7NWN2jX9) / derivado do #98: Wide Mobile Viewport & Safe Areas
-- ---------------------------------------------------------------------------
run_test("VirtualJoystick anchors skill buttons, movement half, and top bar on wide 20:9 screen with safe areas", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.reset()

    -- 20:9 virtual viewport (1600x720) with left/right/top/bottom safe area insets
    VJ.update_with_game_dimensions(1600, 720, { left = 40, top = 24, right = 40, bottom = 20 })
    VJ.set_hud_state({ safe_top = 32, audio_enabled = true, kda_visible = false })

    -- Skill 1 anchored at (1600 - 40 - 128 = 1432, 720 - 20 - 108 = 592)
    assert(VJ.handle_touchpress("wide_s1", 1432, 592) == true, "skill 1 hit at right-safe anchor")
    assert(VJ.is_skill_active(1) == true)
    VJ.handle_touchrelease("wide_s1")

    -- Top HUD bar centered at 1600px (start_x = (1600 - 324) / 2 = 638, y = 32)
    assert(VJ.handle_touchpress("wide_hud", 650, 42) == true, "top HUD bar hit at wide center")
    local evs = VJ.pop_hud_events()
    assert(#evs == 1 and evs[1] == "kda", "top HUD bar emitted kda event")

    -- Movement joystick activates anywhere in left half (x < 800, y > 360), e.g., x = 700
    assert(VJ.handle_touchpress("wide_move", 700, 500) == true, "move stick activates in wide left half")
    assert(VJ.is_move_active() == true)
    VJ.handle_touchrelease("wide_move")
end)

run_test("ConnectScreen centers card and hitboxes dynamically on wide viewports", function()
    package.loaded["src.ui.connect_screen"] = nil
    local ConnectScreen = require("src.ui.connect_screen")
    ConnectScreen.init({ initial_ip = "127.0.0.1", initial_port = 8080, initial_name = "Tester" })

    -- On 1600x720, CARD_X = (1600 - 740) / 2 = 430, CARD_Y = 140
    -- Preset 1 is at x = 430 + 36 = 466..678, y = 140 + 86 = 226..264
    ConnectScreen.set_viewport(1600, 720)
    assert(ConnectScreen.handle_press(470, 240) == true, "preset 1 hit in 1600x720 centered card")
    local ip = ConnectScreen.get_values()
    assert(ip == "10.3.17.201", "preset 1 updated IP")

    -- Restore 1280x720 default for any subsequent tests
    ConnectScreen.set_viewport(1280, 720)
end)

run_test("ConnectScreen shows the installed APK version and keeps connection available during an update", function()
    local ConnectScreen = require("src.ui.connect_screen")
    local text, calls, connected = {}, 0, false
    local snapshot = "idle|"
    local prev_love = _G.love
    local noop = function() end
    _G.love = {
        graphics = {
            newFont = function() return {} end,
            getFont = function() return {} end,
            setFont = noop, setColor = noop, setLineWidth = noop, rectangle = noop, print = noop,
            printf = function(label, _, y, width, align)
                text[label] = { y, width, align }
            end,
        },
    }
    ConnectScreen.init({
        version = "0.4.0",
        on_connect = function() connected = true end,
        apk_updater = {
            start = function()
                calls = calls + 1
                snapshot = "busy|Baixando..."
                return snapshot
            end,
            poll = function() return snapshot end,
        },
    })
    ConnectScreen.set_viewport(1280, 720, { right = 24, bottom = 12 })
    ConnectScreen.draw(1280, 720)
    assert(text["v0.4.0"][1] == 678 and text["v0.4.0"][2] == 1232 and text["v0.4.0"][3] == "right")
    assert(text.Atualizar and ConnectScreen.handle_press(900, 175) and calls == 1)
    assert(ConnectScreen.handle_press(900, 175) and calls == 1, "ignore repeated taps during download")
    assert(ConnectScreen.handle_press(400, 520) and connected, "update must not block connecting")

    snapshot = "ready|Atualização pronta"
    ConnectScreen.update(0.2)
    ConnectScreen.draw(1280, 720)
    assert(text.Instalar and text["Atualização pronta"], "download can proceed to installation")
    assert(ConnectScreen.handle_press(900, 175) and calls == 2)

    ConnectScreen.init({})
    ConnectScreen.set_viewport(1280, 720, { right = 0, bottom = 0 })
    assert(not ConnectScreen.handle_press(900, 175), "updater button is Android-only")
    _G.love = prev_love
end)

run_test("VirtualJoystick dynamic stick does not emit involuntary drift when pressed inside safe_insets margin", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.reset()

    VJ.update_with_game_dimensions(1600, 720, { left = 40, top = 24, right = 40, bottom = 20 })

    -- Touch inside left/bottom safe_insets margin (x = 30 < 40 + 75, y = 710 > 720 - 20 - 75)
    assert(VJ.handle_touchpress("safe_edge", 30, 710) == true, "move stick activates in safe edge")
    assert(VJ.is_move_active() == true)
    local dx, dy = VJ.get_move_vector()
    assert(dx == 0 and dy == 0, "touch-down inside safe_insets margin must not produce drift, got " .. tostring(dx) .. "," .. tostring(dy))

    -- Dragging right from clamped center (40 + 75 = 115, 720 - 20 - 75 = 625) responds normally
    assert(VJ.handle_touchmove("safe_edge", 190, 625) == true)
    local mdx, mdy = VJ.get_move_vector()
    assert(mdx > 0.99 and math.abs(mdy) < 0.01, "dragging after clamped touch-down must move right")
    VJ.handle_touchrelease("safe_edge")
end)

run_test("VirtualJoystick.handle_hud_mousepressed clicks top HUD bar without activating joystick or skills", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.reset()
    VJ.update_with_game_dimensions(1280, 720)
    VJ.set_hud_state({ safe_top = 14, audio_enabled = true, kda_visible = false })

    -- Right-click must be ignored
    assert(VJ.handle_hud_mousepressed(500, 25, 2) == false, "right-click on HUD must be ignored")
    -- Arena / movement joystick area must be ignored
    assert(VJ.handle_hud_mousepressed(200, 600, 1) == false, "mouse click in movement area must be ignored")
    assert(VJ.is_move_active() == false, "movement joystick must stay inactive")
    -- Skill button area must be ignored
    assert(VJ.handle_hud_mousepressed(1152, 612, 1) == false, "mouse click on skill button must be ignored")
    assert(VJ.is_skill_active(1) == false, "skill 1 must stay inactive")

    -- Left-click on KDA (500, 25) and Sair/disconnect (750, 25) must work
    assert(VJ.handle_hud_mousepressed(500, 25, 1) == true, "left-click on KDA HUD button must succeed")
    assert(VJ.handle_hud_mousepressed(750, 25, 1) == true, "left-click on Sair HUD button must succeed")
    local evs = VJ.pop_hud_events()
    assert(#evs == 2 and evs[1] == "kda" and evs[2] == "disconnect", "expected kda and disconnect events")
end)

run_test("VirtualJoystick.handle_ui_mouse* triggers skill buttons + drag-to-aim and HUD without movement joystick", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.reset()
    VJ.update_with_game_dimensions(1280, 720)
    VJ.set_hud_state({ safe_top = 14, audio_enabled = true, kda_visible = false })

    -- Open arena / movement half must remain ignored
    assert(VJ.handle_ui_mousepressed(200, 600, 1) == false, "mouse click in movement area must be ignored")
    assert(VJ.is_move_active() == false, "movement joystick must stay inactive")

    -- Top HUD bar works
    assert(VJ.handle_ui_mousepressed(500, 25, 1) == true, "UI mouse must trigger top HUD bar")
    local hud_evs = VJ.pop_hud_events()
    assert(#hud_evs == 1 and hud_evs[1] == "kda")

    -- Skill button 3 (1024, 490) supports press + drag-to-aim + release
    assert(VJ.handle_ui_mousepressed(1024, 490, 1) == true, "UI mouse must press virtual skill button 3")
    assert(VJ.is_skill_active(3) == true, "skill 3 must become active on mouse press")
    assert(VJ.handle_ui_mousemoved(1080, 490) == true, "UI mouse move must drag-to-aim skill 3")
    assert(VJ.is_aiming(3) == true, "skill 3 must enter aiming state on drag")
    assert(VJ.handle_ui_mousereleased(1080, 490, 1) == true, "UI mouse release must trigger skill 3 release")
    local rel = VJ.pop_release_events()
    assert(#rel == 1 and rel[1].skill_id == 3 and rel[1].was_aiming == true and not rel[1].is_cancelled)
    assert(rel[1].aim_dx > 0.9, "dragged right must aim +X")
end)

run_test("SkillRanges aim_mode taxonomy covers all 24 skills accurately", function()
    package.loaded["skill_ranges"] = nil
    local SkillRanges = require("skill_ranges")

    local ground_aoe = { "arrow_rain", "meteor_strike", "sacred_ground", "gravity_surge", "earthquake_slam" }
    for _, s in ipairs(ground_aoe) do
        assert(SkillRanges.aim_mode(s) == "ground_aoe", s .. " must be ground_aoe")
        assert(SkillRanges.supports_drag_aim(s) == true, s .. " must support drag aim")
        assert(SkillRanges.supports_distance_aim(s) == true, s .. " must support distance aim")
    end

    local directional = { "piercing_arrow", "fireball", "blade_throw", "tactical_roll", "whirlwind_dash", "shield_bash", "fury_reward", "healing_light", "aegis_barrier" }
    for _, s in ipairs(directional) do
        assert(SkillRanges.aim_mode(s) == "directional", s .. " must be directional")
        assert(SkillRanges.supports_drag_aim(s) == true, s .. " must support drag aim")
        assert(SkillRanges.supports_distance_aim(s) == false, s .. " must not support distance aim")
    end

    local self_skills = { "frost_nova", "shield", "divine_resurgence", "bastion_overload" }
    for _, s in ipairs(self_skills) do
        assert(SkillRanges.aim_mode(s) == "self", s .. " must be self")
        assert(SkillRanges.supports_drag_aim(s) == false, s .. " must not support drag aim")
        assert(SkillRanges.supports_distance_aim(s) == false, s .. " must not support distance aim")
    end

    local basic_skills = { "slash", "heavy_strike", "quick_shot", "magic_missile", "smite", "kinetic_pulse" }
    for _, s in ipairs(basic_skills) do
        assert(SkillRanges.aim_mode(s) == "basic", s .. " must be basic")
        assert(SkillRanges.supports_drag_aim(s) == false, s .. " must not support drag aim")
        assert(SkillRanges.supports_distance_aim(s) == false, s .. " must not support distance aim")
    end
end)

run_test("VirtualJoystick dynamic slot aiming and ground_aoe distance ratio", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.reset()
    VJ.update(1280, 720)

    -- Slot 2 habilitado dinamicamente para fireball (directional)
    VJ.sync_skill_slot(2, { enabled = true, skill_name = "fireball", aim_mode = "directional", support_aiming = true })
    -- Slot 3 desabilitado dinamicamente para shield (self)
    VJ.sync_skill_slot(3, { enabled = true, skill_name = "shield", aim_mode = "self", support_aiming = false })
    -- Slot 4 habilitado para arrow_rain (ground_aoe)
    VJ.sync_skill_slot(4, { enabled = true, skill_name = "arrow_rain", aim_mode = "ground_aoe", support_aiming = true })

    -- Slot 2 (960, 612) agora suporta drag-to-aim com aim_distance fixo = 1.0
    assert(VJ.handle_touchpress(10, 960, 612) == true)
    assert(VJ.handle_touchmove(10, 960 + 60, 612) == true)
    assert(VJ.is_aiming(2) == true, "Slot 2 with fireball must enter aiming state")
    assert_near(VJ.get_aim_distance(2), 1.0, 1e-4, "Directional skill keeps aim_distance=1.0")
    assert(VJ.handle_touchrelease(10) == true)

    -- Slot 3 (1024, 489.6) com skill self não entra em aiming e não gera release_event
    assert(VJ.handle_touchpress(11, 1024, 489.6) == true)
    assert(VJ.handle_touchmove(11, 1024 + 20, 489.6) == true)
    assert(VJ.is_aiming(3) == false, "Slot 3 with self skill must not enter aiming")
    VJ.pop_release_events() -- limpa evento do slot 2

    -- Slot 4 (1152, 432) com ground_aoe calcula aim_distance proporcional entre cancel_deadzone (37.5) e aim_max_radius (120)
    assert(VJ.handle_touchpress(12, 1152, 432) == true)
    -- Arrasto parcial (~78.75px => ~0.50 da faixa [37.5, 120])
    assert(VJ.handle_touchmove(12, 1152 + 78.75, 432) == true)
    assert(VJ.is_aiming(4) == true, "Slot 4 ground_aoe must enter aiming")
    local partial_dist = VJ.get_aim_distance(4)
    assert(partial_dist > 0.45 and partial_dist < 0.55, string.format("Expected ~0.50 aim_distance, got %.3f", partial_dist))

    -- Arrasto além do máximo (180px) clampa em 1.0
    assert(VJ.handle_touchmove(12, 1152 + 180, 432) == true)
    assert_near(VJ.get_aim_distance(4), 1.0, 1e-4, "Drag past max radius must clamp aim_distance to 1.0")

    -- Volta para meia distância e solta
    assert(VJ.handle_touchmove(12, 1152 + 78.75, 432) == true)
    assert(VJ.handle_touchrelease(12) == true)
    assert_near(VJ.get_aim_distance(4), 1.0, 1e-4, "aim_distance must reset to 1.0 after release")
    local rel = VJ.pop_release_events()
    assert(#rel == 1 and rel[1].skill_id == 4 and rel[1].was_aiming == true)
    assert(rel[1].aim_distance > 0.45 and rel[1].aim_distance < 0.55, "release event must carry aim_distance")
end)

run_test("SkillRanges.target_policy classifies all 24 skills accurately", function()
    package.loaded["skill_ranges"] = nil
    local SkillRanges = require("skill_ranges")

    assert(SkillRanges.target_policy(nil) == "none")
    assert(SkillRanges.target_policy("healing_light") == "ally_lowest_hp")
    assert(SkillRanges.target_policy("sacred_ground") == "ally_lowest_hp")
    assert(SkillRanges.target_policy("aegis_barrier") == "ally_nearest")

    local none_skills = { "tactical_roll", "frost_nova", "shield", "divine_resurgence", "bastion_overload" }
    for _, s in ipairs(none_skills) do
        assert(SkillRanges.target_policy(s) == "none", s .. " must have target_policy 'none'")
    end

    local enemy_skills = {
        "slash", "heavy_strike", "quick_shot", "magic_missile", "smite", "kinetic_pulse",
        "fury_reward", "whirlwind_dash", "blade_throw", "shield_bash", "earthquake_slam",
        "piercing_arrow", "arrow_rain", "fireball", "meteor_strike", "gravity_surge",
    }
    for _, s in ipairs(enemy_skills) do
        assert(SkillRanges.target_policy(s) == "enemy_nearest", s .. " must have target_policy 'enemy_nearest'")
    end
end)

run_test("AutoAim returns target distance/dist_ratio, selects allies by nearest or lowest HP, and respects policies", function()
    package.loaded["auto_aim"] = nil
    local AutoAim = require("auto_aim")

    local me = { id = 1, x = 0, y = 0, properties = { team = "1", hp = "5000", max_hp = "5000", is_dead = "false" } }
    local ally_near_full = { id = 2, x = 12, y = 0, properties = { team = "1", hp = "5000", max_hp = "5000", is_dead = "false" } }
    local ally_far_low   = { id = 3, x = 0, y = 24, properties = { team = "1", hp = "1500", max_hp = "5000", is_dead = "false" } }
    local ally_dead_low  = { id = 4, x = 5, y = 0, properties = { team = "1", hp = "0", max_hp = "5000", is_dead = "true" } }
    local enemy_mid      = { id = 5, x = 0, y = 24, properties = { team = "2", hp = "5000", max_hp = "5000", is_dead = "false" } }
    local enemy_very_close = { id = 6, x = 0.1, y = 0, properties = { team = "2", hp = "5000", max_hp = "5000", is_dead = "false" } }

    local entities = { me, ally_near_full, ally_far_low, ally_dead_low, enemy_mid }

    -- Enemy nearest com dist e dist_ratio (24u em range 48 -> 0.5)
    local edx, edy, etarget, edist, eratio = AutoAim.aim_at_nearest_enemy(me, entities, 48.0)
    assert(etarget == enemy_mid, "must target nearest living enemy")
    assert_near(edx, 0.0, 1e-4)
    assert_near(edy, 1.0, 1e-4)
    assert_near(edist, 24.0, 1e-4)
    assert_near(eratio, 0.5, 1e-4)

    -- Alvo muito próximo clampa dist_ratio >= 0.01
    local _, _, _, _, close_ratio = AutoAim.aim_at_nearest_enemy(me, { me, enemy_very_close }, 100.0)
    assert_near(close_ratio, 0.01, 1e-4, "dist_ratio must clamp at minimum 0.01")

    -- Ally nearest: ignora inimigos e aliados mortos, escolhe ally_near_full (12u)
    local adx, ady, atarget, adist, aratio = AutoAim.aim_at_ally(me, entities, 36.0, "nearest")
    assert(atarget == ally_near_full, "nearest ally must ignore dead allies and enemies")
    assert_near(adx, 1.0, 1e-4)
    assert_near(ady, 0.0, 1e-4)
    assert_near(adist, 12.0, 1e-4)
    assert_near(aratio, 12.0 / 36.0, 1e-4)

    -- Ally lowest_hp: escolhe ally_far_low (30% HP a 24u) em vez de ally_near_full (100% HP a 12u)
    local ldx, ldy, ltarget, ldist, lratio = AutoAim.aim_at_ally(me, entities, 36.0, "lowest_hp")
    assert(ltarget == ally_far_low, "lowest_hp ally must prefer 30% HP ally over 100% HP closer ally")
    assert_near(ldx, 0.0, 1e-4)
    assert_near(ldy, 1.0, 1e-4)
    assert_near(ldist, 24.0, 1e-4)
    assert_near(lratio, 24.0 / 36.0, 1e-4)

    -- Desempate por distância quando % HP é igual
    local ally_same_hp_far = { id = 7, x = 0, y = 30, properties = { team = "1", hp = "1500", max_hp = "5000", is_dead = "false" } }
    local _, _, tie_target = AutoAim.aim_at_ally(me, { me, ally_same_hp_far, ally_far_low }, 36.0, "lowest_hp")
    assert(tie_target == ally_far_low, "equal HP ratio must tie-break by nearest distance")

    -- aim_for_policy: 'none' retorna nil; 'ally_lowest_hp', 'ally_nearest', 'enemy_nearest'
    assert(AutoAim.aim_for_policy(me, entities, 48.0, "none") == nil, "policy 'none' must return nil")
    local _, _, p_ally_low = AutoAim.aim_for_policy(me, entities, 36.0, "ally_lowest_hp")
    assert(p_ally_low == ally_far_low)
    local _, _, p_ally_near = AutoAim.aim_for_policy(me, entities, 36.0, "ally_nearest")
    assert(p_ally_near == ally_near_full)
    local _, _, p_enemy = AutoAim.aim_for_policy(me, entities, 48.0, "enemy_nearest")
    assert(p_enemy == enemy_mid)
end)

run_test("VirtualJoystick micro-jitter inside button triggers reliable quick-tap without accidental cancel", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.reset()
    VJ.update(1280, 720)
    VJ.sync_skill_slot(4, { enabled = true, skill_name = "arrow_rain", aim_mode = "ground_aoe", support_aiming = true })

    -- Micro-deslize de 20px (< cancel_deadzone = 37.5) não pode cancelar nem entrar em drag-to-aim
    assert(VJ.handle_touchpress("qt", 1152, 432) == true)
    assert(VJ.handle_touchmove("qt", 1152 + 20, 432) == true)
    assert(VJ.is_aiming(4) == false, "20px jitter must stay in quick-tap deadzone")
    assert(VJ.is_skill_cancelled(4) == false, "20px jitter must NOT mark skill cancelled")
    assert(VJ.handle_touchrelease("qt") == true)
    local ev = VJ.pop_release_events()
    assert(#ev == 1 and ev[1].skill_id == 4 and ev[1].was_aiming == false and ev[1].is_cancelled == false,
        "20px jitter release must emit clean quick-tap event")

    -- Arrastar para fora (60px) e voltar ao centro continua cancelando
    assert(VJ.handle_touchpress("qt_cancel", 1152, 432) == true)
    VJ.handle_touchmove("qt_cancel", 1152 + 60, 432)
    assert(VJ.is_aiming(4) == true)
    VJ.handle_touchmove("qt_cancel", 1152 + 5, 432)
    assert(VJ.is_skill_cancelled(4) == true)
    VJ.handle_touchrelease("qt_cancel")
    local ev_c = VJ.pop_release_events()
    assert(#ev_c == 1 and ev_c[1].is_cancelled == true)
end)

run_test("VirtualJoystick allows immediate first cast right after boot (t=0.5s) even for 14s-16s cooldown skills", function()
    package.loaded["virtual_joystick"] = nil
    local VJ = require("virtual_joystick")
    VJ.set_push(nil)
    VJ.update(1280, 720)

    VJ.sync_skill_slot(4, {
        enabled = true,
        skill_name = "blade_throw",
        cooldown = 14.0,
        cooldown_remaining = 0,
        cooldown_duration = 14.0,
    })
    assert(VJ.can_trigger_skill(4, 0.5) == true, "slot 4 (14s cd) must be triggerable at t=0.5s before first cast")

    VJ.sync_skill_slot(4, {
        enabled = true,
        skill_name = "meteor_strike",
        cooldown = 16.0,
        cooldown_remaining = 0,
        cooldown_duration = 16.0,
    })
    assert(VJ.can_trigger_skill(4, 0.5) == true, "slot 4 (16s cd) must be triggerable at t=0.5s before first cast")

    -- Após disparar em t=0.5s com 14s de cooldown, bloqueia em t=5.0s e libera em t=14.5s
    VJ.trigger_skill(4, 0.5, 14.0)
    assert(VJ.can_trigger_skill(4, 5.0) == false, "slot 4 must remain on cooldown at t=5.0s")
    assert(VJ.can_trigger_skill(4, 14.5) == true, "slot 4 must be ready again at t=14.5s")

    -- reset_cooldowns e reset() também permitem disparo imediato em t=0.5s
    VJ.reset_cooldowns()
    assert(VJ.can_trigger_skill(4, 0.5) == true, "reset_cooldowns must allow immediate cast at t=0.5s")
    VJ.trigger_skill(4, 0.5, 14.0)
    VJ.reset()
    VJ.sync_skill_slot(4, { enabled = true, skill_name = "blade_throw", cooldown = 14.0, cooldown_remaining = 0 })
    assert(VJ.can_trigger_skill(4, 0.5) == true, "reset() must allow immediate cast at t=0.5s")
end)

run_test("PlayerName resolves fallback chain without empty-string trap and truncates UTF-8 in KDA UI", function()
    package.loaded["player_name"] = nil
    package.loaded["src.player_name"] = nil
    local PlayerName = require("src.player_name")

    -- Prioridade: ent.name > ent:get("name") > ent.blueprint > P<id>
    assert(PlayerName.resolve(nil) == "P?", "nil entity must return P?")
    assert(PlayerName.resolve({ id = 1, name = "  Alice  ", blueprint = "Bp", get = function() return "Prop" end }) == "Alice")
    assert(PlayerName.resolve({ id = 2, blueprint = "Bp", get = function(_, k) return k == "name" and "  Bob  " or nil end }) == "Bob")
    assert(PlayerName.resolve({ id = 3, blueprint = "  Charlie  " }) == "Charlie")
    assert(PlayerName.resolve({ id = 4 }) == "P4")

    -- String vazia / espaços em ent.name ou ent:get("name") deve cair para ent.blueprint
    assert(PlayerName.resolve({ id = 5, name = "", blueprint = "FallbackBp" }) == "FallbackBp")
    assert(PlayerName.resolve({ id = 6, name = "   ", get = function() return "   " end, blueprint = "Bp6" }) == "Bp6")
    assert(PlayerName.resolve({ id = 7, name = "   ", blueprint = "   " }) == "P7")

    -- Truncamento respeitando largura e limites de caractere UTF-8
    local mono_font = { getWidth = function(_, s) return #tostring(s) * 8 end }
    assert(PlayerName.truncate_to_width("Curto", mono_font, 150) == "Curto")

    local long_ascii = PlayerName.truncate_to_width("PlayerComNomeMuitoLongo24", mono_font, 100)
    assert(long_ascii:sub(-3) == "..." and mono_font:getWidth(long_ascii) <= 100,
        "ASCII name must truncate with ellipsis within max_width")

    local utf8_name = "JoãoPedroÁtilaÉricoSuperLongo"
    local trunc_utf8 = PlayerName.truncate_to_width(utf8_name, mono_font, 120)
    assert(trunc_utf8:sub(-3) == "..." and mono_font:getWidth(trunc_utf8) <= 120,
        "UTF-8 name must truncate with ellipsis within max_width")
    local prefix = trunc_utf8:sub(1, -4)
    assert(#prefix > 0, "truncated UTF-8 prefix must be non-empty")
    -- Verifica que o prefixo termina em sequência UTF-8 completa (nenhum lead byte órfão no fim)
    local i = 1
    while i <= #prefix do
        local b = prefix:byte(i)
        local char_len = (b < 128 and 1) or (b < 224 and 2) or (b < 240 and 3) or 4
        assert(i + char_len - 1 <= #prefix, "truncated UTF-8 prefix must not split multibyte character")
        for j = i + 1, i + char_len - 1 do
            local cb = prefix:byte(j)
            assert(cb >= 128 and cb < 192, "invalid UTF-8 continuation byte in truncated prefix")
        end
        i = i + char_len
    end

    -- Integração com kda_ui.draw: nome de 24 chars é truncado dentro da largura da coluna (<= 150px)
    local prev_love = _G.love
    package.loaded["kda_ui"] = nil
    local printed = {}
    local font_stub = {
        getWidth = function(_, s) return #tostring(s) * 8 end,
        getHeight = function() return 14 end,
    }
    _G.love = {
        graphics = {
            newFont = function() return font_stub end,
            getFont = function() return font_stub end,
            setFont = function() end,
            getLineWidth = function() return 1 end,
            setLineWidth = function() end,
            setColor = function() end,
            rectangle = function() end,
            line = function() end,
            print = function(text) table.insert(printed, tostring(text)) end,
        },
    }

    local ok, err = pcall(function()
        local kda_ui = require("kda_ui")
        kda_ui.show()
        local long_24 = "NomeComExatos24Caractere" -- 24 chars * 8px = 192px > 150px
        assert(#long_24 == 24)
        local ent_long = { id = 10, blueprint = long_24, properties = { entity_type = "player", team = 1, character_name = "arya", kills = 2, deaths = 1 } }
        kda_ui.draw({ ent_long }, ent_long, 1280, 720)

        local found_trunc = nil
        for _, txt in ipairs(printed) do
            if txt:sub(1, 7) == "NomeCom" then
                found_trunc = txt
                break
            end
        end
        assert(found_trunc ~= nil, "KDA UI must print truncated player name")
        assert(found_trunc:sub(-3) == "...", "24-char player name must be truncated with ellipsis in KDA UI")
        assert(font_stub:getWidth(found_trunc) <= 150, "truncated KDA player name must fit column max width (<= 150px)")
    end)

    package.loaded["kda_ui"] = nil
    _G.love = prev_love
    assert(ok, err)
end)

-- ----------------------------------------------------------------------------
-- AssetCatalog V2 file integrity, caching, and 9-slice tests
-- ----------------------------------------------------------------------------
run_test("AssetCatalog verifies all 73 V2 PNG files, nearest filter caching, and 9-slice rendering", function()
    package.loaded["src.asset_catalog"] = nil
    package.loaded["asset_catalog"] = nil
    local AssetCatalog = require("src.asset_catalog")
    AssetCatalog.reset()

    assert(#AssetCatalog.ALL_ASSET_PATHS == 73, "ALL_ASSET_PATHS must list 73 assets, got " .. tostring(#AssetCatalog.ALL_ASSET_PATHS))
    for _, rel_path in ipairs(AssetCatalog.ALL_ASSET_PATHS) do
        local f = assert(io.open("client/" .. rel_path, "rb"), "missing curated V2 asset: client/" .. rel_path)
        local data = f:read("*a")
        f:close()
        assert(#data > 100, "asset too small: " .. rel_path)
        assert(data:sub(1, 4) == "\137PNG", "invalid PNG header: " .. rel_path)
    end

    local prev_love = _G.love
    _G.love = nil
    assert(AssetCatalog.is_available() == false, "AssetCatalog must be unavailable without love.graphics")
    assert(AssetCatalog.get(AssetCatalog.ALL_ASSET_PATHS[1]) == nil, "get() must return nil without love")

    local new_image_calls = 0
    local new_quad_calls = 0
    local draw_calls = 0
    local filter_calls = {}
    _G.love = {
        graphics = {
            newImage = function(p)
                new_image_calls = new_image_calls + 1
                return {
                    path = p,
                    setFilter = function(_, minf, magf) filter_calls[#filter_calls + 1] = minf .. ":" .. magf end,
                    getDimensions = function() return 128, 128 end,
                }
            end,
            newQuad = function(x, y, w, h, sw, sh)
                new_quad_calls = new_quad_calls + 1
                return { x = x, y = y, w = w, h = h, sw = sw, sh = sh }
            end,
            draw = function() draw_calls = draw_calls + 1 end,
            setColor = function() end,
        },
    }

    local ok, err = pcall(function()
        assert(AssetCatalog.is_available() == true)
        local img1 = AssetCatalog.vfx("projectiles", "blade_throw_proj")
        local img2 = AssetCatalog.vfx("projectiles", "blade_throw_proj")
        assert(img1 ~= nil and img1 == img2, "image must be cached across calls")
        assert(new_image_calls == 1, "cached lookup must only invoke newImage once")
        assert(filter_calls[1] == "nearest:nearest", "must enforce nearest pixel-art filter")

        assert(AssetCatalog.draw_centered(img1, 100, 100, 64, 64, 0.5) == true)
        assert(draw_calls == 1)

        local frame = AssetCatalog.hud("hud_panel_frame")
        assert(AssetCatalog.draw_9slice(frame, 10, 10, 200, 120, 10, 10) == true)
        assert(new_quad_calls == 9, "9-slice must build 9 quads once")
        assert(draw_calls == 10, "9-slice must draw 9 regions")

        assert(AssetCatalog.draw_9slice(frame, 10, 10, 220, 140, 10, 10) == true)
        assert(new_quad_calls == 9, "9-slice quads must be reused across calls")
        assert(draw_calls == 19)
    end)

    AssetCatalog.reset()
    _G.love = prev_love
    assert(ok, err)
end)

-- ----------------------------------------------------------------------------
-- VfxSystem sprite rendering & extended projectile skills
-- ----------------------------------------------------------------------------
run_test("VfxSystem renders V2 sprites for projectiles, casts, AoEs, despawn impacts, and shield auras", function()
    package.loaded["src.asset_catalog"] = nil
    package.loaded["asset_catalog"] = nil
    package.loaded["src.vfx_system"] = nil

    local prev_love = _G.love
    local draw_calls = 0
    _G.love = {
        timer = { getTime = function() return 1.5 end },
        graphics = {
            newMesh = function() return { setTexture = function() end } end,
            newImage = function(p)
                return {
                    path = p,
                    setFilter = function() end,
                    getDimensions = function() return 128, 128 end,
                }
            end,
            draw = function() draw_calls = draw_calls + 1 end,
            setColor = function() end,
            setLineWidth = function() end,
            circle = function() end,
            line = function() end,
            arc = function() end,
        },
    }

    local ok, err = pcall(function()
        local AssetCatalog = require("src.asset_catalog")
        AssetCatalog.reset()
        local VfxSystem = require("src.vfx_system")
        VfxSystem.reset()
        VfxSystem.configure({ visual_scale = 8.0, sprite_base_size = 32, sprite_scale = 2 })

        -- Recognition of new projectile blueprints
        for _, bp in ipairs({ "smite", "kinetic_pulse", "quick_shot", "piercing_arrow" }) do
            local e = { id = 900, blueprint = bp, x = 0, y = 0, vx = 1, vy = 0 }
            assert(VfxSystem.is_projectile_entity(e) == true, bp .. " must be recognized as projectile")
            assert(VfxSystem.resolve_projectile_skill(e) == bp, bp .. " skill must resolve")
        end

        -- has_sprite_cast_fx vs requires_world_fx separation
        assert(VfxSystem.requires_world_fx("slash") == false, "requires_world_fx('slash') contract preserved")
        assert(VfxSystem.has_sprite_cast_fx("slash") == true, "has_sprite_cast_fx('slash') active with graphics")

        -- All 7 projectile sprites
        for idx, sk in ipairs({ "blade_throw", "fireball", "magic_missile", "quick_shot", "piercing_arrow", "smite", "kinetic_pulse" }) do
            local before = draw_calls
            VfxSystem.draw_projectile({ id = 1000 + idx, blueprint = sk, entity_type = "projectile", x = idx, y = 0, vx = 2, vy = 1 })
            assert(draw_calls > before, "draw_projectile must draw sprite for " .. sk)
        end

        -- Cast/AoE/zone/aura skills
        local all_cast_skills = {
            "slash", "fury_reward", "whirlwind_dash", "heavy_strike",
            "arrow_rain", "frost_nova", "sacred_ground", "gravity_surge",
            "shield_bash", "earthquake_slam", "tactical_roll", "healing_light",
            "divine_resurgence", "aegis_barrier", "bastion_overload",
        }
        for _, sk in ipairs(all_cast_skills) do
            VfxSystem.spawn_skill_fx({ x = 0, y = 0, dir_x = 1, dir_y = 0, dist_ratio = 0.8, skill_name = sk, character_name = "arya" })
        end
        -- Meteor telegraph + late impact
        VfxSystem.spawn_skill_fx({ x = 0, y = 0, dir_x = 1, dir_y = 0, dist_ratio = 0.8, skill_name = "meteor_strike", lifetime = 0.7, max_lifetime = 0.8 })
        VfxSystem.spawn_skill_fx({ x = 0, y = 0, dir_x = 1, dir_y = 0, dist_ratio = 0.8, skill_name = "meteor_strike", lifetime = 0.1, max_lifetime = 0.8 })
        -- Arrow rain active phase
        VfxSystem.spawn_skill_fx({ x = 0, y = 0, dir_x = 1, dir_y = 0, dist_ratio = 0.8, skill_name = "arrow_rain", lifetime = 1.0, max_lifetime = 2.33 })

        local before_world = draw_calls
        VfxSystem.draw_world_effects()
        assert(draw_calls >= before_world + #all_cast_skills + 3, "draw_world_effects must draw sprites for all cast skills")

        -- Despawn impacts (blade_throw & fireball)
        VfxSystem.reset()
        VfxSystem.on_entity_despawned(501, { id = 501, blueprint = "blade_throw", entity_type = "projectile", x = 5, y = 5 })
        VfxSystem.on_entity_despawned(502, { id = 502, blueprint = "fireball", entity_type = "projectile", x = -5, y = 5 })
        local before_imp = draw_calls
        VfxSystem.draw_world_effects()
        assert(draw_calls >= before_imp + 2, "despawn impacts must draw sprites")

        -- Shield aura helper
        local before_aura = draw_calls
        assert(VfxSystem.draw_entity_shield_aura(100, 100, 72, "warrior") == true)
        assert(VfxSystem.draw_entity_shield_aura(120, 100, 72, "enchanter") == true)
        assert(draw_calls == before_aura + 2)

        AssetCatalog.reset()
    end)

    package.loaded["src.vfx_system"] = nil
    _G.love = prev_love
    assert(ok, err)
end)

-- ----------------------------------------------------------------------------
-- VirtualJoystick, ConnectScreen & kda_ui V2 sprite draw smoke test
-- ----------------------------------------------------------------------------
run_test("VirtualJoystick, ConnectScreen, and kda_ui render cleanly with V2 sprites and 9-slice", function()
    package.loaded["src.asset_catalog"] = nil
    package.loaded["asset_catalog"] = nil
    package.loaded["virtual_joystick"] = nil
    package.loaded["src.ui.connect_screen"] = nil
    package.loaded["kda_ui"] = nil

    local prev_love = _G.love
    local draw_calls = 0
    local font_stub = {
        getWidth = function(_, s) return #tostring(s) * 8 end,
        getHeight = function() return 14 end,
    }
    _G.love = {
        graphics = {
            newImage = function(p)
                return {
                    path = p,
                    setFilter = function() end,
                    getDimensions = function() return 128, 128 end,
                }
            end,
            newQuad = function(x, y, w, h, sw, sh) return { x = x, y = y, w = w, h = h, sw = sw, sh = sh } end,
            draw = function() draw_calls = draw_calls + 1 end,
            newFont = function() return font_stub end,
            getFont = function() return font_stub end,
            setFont = function() end,
            getLineWidth = function() return 1 end,
            setLineWidth = function() end,
            setColor = function() end,
            rectangle = function() end,
            circle = function() end,
            arc = function() end,
            line = function() end,
            polygon = function() end,
            print = function() end,
            printf = function() end,
        },
        keyboard = { setTextInput = function() end },
    }

    local ok, err = pcall(function()
        local AssetCatalog = require("src.asset_catalog")
        AssetCatalog.reset()
        local VJ = require("virtual_joystick")
        VJ.reset()
        VJ.update(1280, 720)
        VJ.sync_skill_slot(1, { enabled = true, skill_name = "slash", label = "Slash", cooldown = 0.5, cooldown_remaining = 0 })
        VJ.sync_skill_slot(2, { enabled = true, skill_name = "fury_reward", label = "Fúria", cooldown = 5.0, locked_reason = "BLOQ." })
        VJ.sync_skill_slot(4, { enabled = true, skill_name = "blade_throw", label = "Lâmina", cooldown = 14.0, cooldown_remaining = 3.2 })
        VJ.handle_touchpress("move1", 200, 600)
        VJ.draw()

        local ConnectScreen = require("src.ui.connect_screen")
        ConnectScreen.init({ initial_ip = "127.0.0.1", initial_port = 8080, initial_name = "Tester", can_resume = true, version = "0.1.0" })
        ConnectScreen.draw(1280, 720)

        local kda_ui = require("kda_ui")
        kda_ui.show()
        local me = { id = 1, blueprint = "Arya", properties = { entity_type = "player", team = 1, character_name = "arya", kills = 3, deaths = 0 } }
        local dead_ally = { id = 2, blueprint = "Mage", properties = { entity_type = "player", team = 1, character_name = "mage", kills = 0, deaths = 2, is_dead = "true" } }
        kda_ui.draw({ me, dead_ally }, me, 1280, 720)

        assert(draw_calls > 40, "expected V2 sprites and 9-slice draw calls across UI modules, got " .. tostring(draw_calls))
        AssetCatalog.reset()
    end)

    package.loaded["virtual_joystick"] = nil
    package.loaded["src.ui.connect_screen"] = nil
    package.loaded["kda_ui"] = nil
    _G.love = prev_love
    assert(ok, err)
end)

-- ---------------------------------------------------------------------------
-- RuntimePaths: resolucao de bibliotecas nativas e politica de ConnectScreen
-- ---------------------------------------------------------------------------
run_test("RuntimePaths builds deduplicated native cpaths for Linux AppImage, macOS .app and Windows .exe", function()
    package.loaded["src.runtime_paths"] = nil
    local RuntimePaths = require("src.runtime_paths")

    local linux_paths = RuntimePaths.build_native_cpaths({
        os_name = "Linux",
        appdir = "/tmp/.mount_Loci123/",
        source_base = "/home/user/Downloads/",
        source = "/tmp/.mount_Loci123/game.love",
    })
    assert(linux_paths[1] == "/tmp/.mount_Loci123/lib/lua/5.1/?.so", "AppImage lua/5.1 cpath must be first, got " .. tostring(linux_paths[1]))
    assert(linux_paths[2] == "/tmp/.mount_Loci123/lib/?.so", "AppImage lib/ cpath expected second")
    local seen_linux = {}
    for _, p in ipairs(linux_paths) do
        assert(not seen_linux[p], "duplicate linux cpath: " .. p)
        seen_linux[p] = true
    end
    assert(seen_linux["/home/user/Downloads/?.so"], "source_base linux cpath expected")

    local mac_paths = RuntimePaths.build_native_cpaths({
        os_name = "OS X",
        source = "/Applications/Loci Arena.app/Contents/Resources/game.love",
        source_base = "/Applications/Loci Arena.app/Contents/Resources",
        appdir = "",
    })
    assert(mac_paths[1] == "/Applications/Loci Arena.app/Contents/Frameworks/?.dylib", "macOS Frameworks dylib expected first, got " .. tostring(mac_paths[1]))
    assert(mac_paths[2] == "/Applications/Loci Arena.app/Contents/Frameworks/?.so", "macOS Frameworks so expected second")
    local has_res_dylib = false
    for _, p in ipairs(mac_paths) do
        if p == "/Applications/Loci Arena.app/Contents/Resources/?.dylib" then
            has_res_dylib = true
        end
    end
    assert(has_res_dylib, "macOS Resources dylib expected")

    local win_paths = RuntimePaths.build_native_cpaths({
        os_name = "Windows",
        source = "C:\\Games\\Loci Arena\\LociArena.exe",
        source_base = "C:\\Games\\Loci Arena\\",
        appdir = "",
    })
    assert(win_paths[1] == "C:\\Games\\Loci Arena\\?.dll", "Windows source_base dll expected first, got " .. tostring(win_paths[1]))
    local seen_win = {}
    for _, p in ipairs(win_paths) do
        assert(not seen_win[p], "duplicate windows cpath: " .. p)
        seen_win[p] = true
    end

    local prev_cpath = package.cpath
    local prev_love = _G.love
    _G.love = nil
    local ok, err = pcall(function()
        package.cpath = "/existing/?.so"
        RuntimePaths.apply_native_cpaths({
            os_name = "Linux",
            appdir = "/opt/loci",
            source_base = "/opt/loci",
            source = "/opt/loci/game.love",
        })
        assert(package.cpath:find("^/opt/loci/lib/lua/5%.1/%?%.so;"), "apply_native_cpaths must prepend new cpaths")
        assert(package.cpath:find("/existing/%?%.so$"), "apply_native_cpaths must preserve existing package.cpath")
        local before_second = package.cpath
        RuntimePaths.apply_native_cpaths({
            os_name = "Linux",
            appdir = "/opt/loci",
            source_base = "/opt/loci",
            source = "/opt/loci/game.love",
        })
        assert(package.cpath == before_second, "apply_native_cpaths must be idempotent")
    end)
    _G.love = prev_love
    package.cpath = prev_cpath
    assert(ok, err)
end)

run_test("RuntimePaths.should_show_connect_screen enforces mobile/fused/CLI/env precedence", function()
    package.loaded["src.runtime_paths"] = nil
    local RuntimePaths = require("src.runtime_paths")

    assert(RuntimePaths.should_show_connect_screen({ is_mobile = true, is_fused = false }) == true, "mobile always shows connect screen")
    assert(RuntimePaths.should_show_connect_screen({ is_mobile = false, is_fused = true }) == true, "fused desktop defaults to connect screen")
    assert(RuntimePaths.should_show_connect_screen({ is_mobile = false, is_fused = true, env_server_ip = "10.0.0.5" }) == false, "fused desktop with LOCI_SERVER_IP fast-paths")
    assert(RuntimePaths.should_show_connect_screen({ is_mobile = false, is_fused = false }) == false, "unfused desktop defaults to fast-path")
    assert(RuntimePaths.should_show_connect_screen({ is_mobile = false, is_fused = false, arg = { "--connect-ui" } }) == true, "--connect-ui forces connect screen")
    assert(RuntimePaths.should_show_connect_screen({ is_mobile = false, is_fused = false, env_connect_ui = "1" }) == true, "LOCI_CONNECT_UI=1 forces connect screen")
    assert(RuntimePaths.should_show_connect_screen({ is_mobile = true, is_fused = true, arg = { "--quick-connect" } }) == false, "--quick-connect overrides mobile/fused")
    assert(RuntimePaths.should_show_connect_screen({ is_mobile = false, is_fused = true, env_connect_ui = "0" }) == false, "LOCI_CONNECT_UI=0 overrides fused")
    assert(RuntimePaths.should_show_connect_screen({ is_mobile = false, is_fused = true, arg = { "--connect-ui", "--quick-connect" } }) == true, "--connect-ui beats --quick-connect")
end)

run_test("SkillRanges aim geometry (aim_shape, strike_offsets, cone_dot, aim_reach, case-insensitivity, update)", function()
    package.loaded["skill_ranges"] = nil
    local SkillRanges = require("skill_ranges")
    SkillRanges.reset()

    assert(SkillRanges.aim_shape("SLASH") == "strike")
    assert(SkillRanges.aim_shape("Heavy_Strike") == "strike")
    assert(SkillRanges.aim_shape("fury_reward") == "cone")
    assert(SkillRanges.aim_shape("whirlwind_dash") == "corridor")
    assert(SkillRanges.aim_shape("shield_bash") == "corridor")
    assert(SkillRanges.aim_shape("healing_light") == "cone")
    assert(SkillRanges.aim_shape("aegis_barrier") == "cone")
    assert(SkillRanges.aim_shape("fireball") == "point")

    local slash_offsets = SkillRanges.strike_offsets("SLASH")
    assert(slash_offsets and #slash_offsets == 2 and slash_offsets[1] == 0.25 and slash_offsets[2] == 0.5)
    assert_near(SkillRanges.cone_dot("HEALING_LIGHT"), 0.2, 1e-9)
    assert(SkillRanges.cone_dot("fireball") == nil)

    assert_near(SkillRanges.aim_reach("FURY_REWARD"), 24.0, 1e-6)
    assert_near(SkillRanges.aim_reach("HEALING_LIGHT"), 36.0, 1e-6)
    assert_near(SkillRanges.aim_reach("aegis_barrier"), 36.0, 1e-6)

    -- Dynamic update normalizes case and updates aim_reach
    SkillRanges.update("FURY_REWARD=30:10,Healing_Light=40:2")
    assert_near(SkillRanges.range("fury_reward"), 30.0, 1e-6)
    assert_near(SkillRanges.aim_reach("fury_reward"), 30.0 * 0.5 + 10.0, 1e-6)
    assert_near(SkillRanges.aim_reach("healing_light"), 40.0, 1e-6)
    SkillRanges.reset()
end)

run_test("kda_ui aligns PLAYER/HERO columns across alive/dead rows and centers local highlight", function()
    local prev_love = _G.love
    package.loaded["kda_ui"] = nil
    local printed = {}
    local rects = {}
    local font_stub = {
        getWidth = function(_, s) return #tostring(s) * 8 end,
        getHeight = function() return 14 end,
    }
    _G.love = {
        graphics = {
            newFont = function() return font_stub end,
            getFont = function() return font_stub end,
            setFont = function() end,
            getLineWidth = function() return 1 end,
            setLineWidth = function() end,
            setColor = function() end,
            rectangle = function(mode, rx, ry, rw, rh)
                table.insert(rects, { mode = mode, x = rx, y = ry, w = rw, h = rh })
            end,
            line = function() end,
            print = function(text, px, py)
                printed[tostring(text)] = { x = px, y = py }
            end,
        },
    }

    local ok, err = pcall(function()
        local kda_ui = require("kda_ui")
        kda_ui.show()
        local me = {
            id = 1,
            blueprint = "HeroAlive",
            properties = { entity_type = "player", team = "1", character_name = "arya", kills = 3, deaths = 0, is_dead = "false" },
        }
        local dead_other = {
            id = 2,
            blueprint = "HeroDead",
            properties = { entity_type = "player", team = "2", character_name = "warrior", kills = 1, deaths = 2, is_dead = "true" },
        }
        kda_ui.draw({ me, dead_other }, me, 1280, 720)
        kda_ui.hide()

        local h_player = printed["PLAYER"]
        local n_alive = printed["HeroAlive"]
        local n_dead = printed["HeroDead"]
        assert(h_player and n_alive and n_dead, "expected PLAYER header and both player names")
        assert(n_alive.x == h_player.x and n_dead.x == h_player.x,
            "PLAYER header and alive/dead names must share exact X")

        local h_hero = printed["HERO"]
        local c_arya = printed["ARYA"]
        local c_warrior = printed["WARRIOR"]
        assert(h_hero and c_arya and c_warrior, "expected HERO header and both hero names")
        assert(c_arya.x == h_hero.x and c_warrior.x == h_hero.x,
            "HERO header and hero names must share exact X")

        local hl = nil
        for _, r in ipairs(rects) do
            if r.mode == "fill" and r.w > 600 and r.h < 40 then
                hl = r
                break
            end
        end
        assert(hl ~= nil, "expected local player highlight rectangle")
        assert(hl.y < n_alive.y and (hl.y + hl.h) > (n_alive.y + 14),
            "highlight must vertically wrap the local player's row")
        assert((hl.y + hl.h) < (n_dead.y - 4),
            "highlight must not overlap the next row")
    end)

    package.loaded["kda_ui"] = nil
    _G.love = prev_love
    assert(ok, err)
end)

run_test("MovementSync blocks dead input via ent:get('is_dead') and resyncs on respawn", function()
    local MovementSync = require("src.movement_sync")
    local sync = MovementSync.new()
    local sent = {}
    local loci_api = {
        send_move = function(dx, dy)
            table.insert(sent, { dx = dx, dy = dy })
        end
    }

    local props = { is_dead = "true" }
    local ent = {
        id = 1,
        get = function(_, k) return props[k] end,
    }

    assert(MovementSync.is_entity_incapacitated(ent, 10) == true, "ent:get('is_dead') == 'true' must incapacitate")
    assert(sync:step(ent, 1, 0, 10, 1.0, loci_api) == false, "dead player must not send move intent")
    assert(#sent == 0, "no move intent should be emitted while dead")

    -- Respawn: is_dead volta para "false" e movimento volta a ser enviado via resync
    props.is_dead = "false"
    assert(MovementSync.is_entity_incapacitated(ent, 11) == false, "revived entity must not be incapacitated")
    assert(sync:step(ent, 1, 0, 11, 1.1, loci_api) == true, "respawn must resync held move intent")
    assert(#sent == 1 and sent[1].dx == 1 and sent[1].dy == 0)
end)

run_test("ProceduralAnim.update_walk preserves facing when is_moving is false (dead body)", function()
    local ProceduralAnim = require("src.procedural_anim")
    ProceduralAnim.clear_state("dead_test")

    ProceduralAnim.set_facing_vector("dead_test", 1, 0)
    local st = ProceduralAnim.update_walk(0.016, "dead_test", false, -5, 0)
    assert(st.direction == "east", "dead entity must keep east facing despite residual negative vx")
    assert(st.facing == 1, "dead entity facing sign must remain unchanged")
    ProceduralAnim.clear_state("dead_test")
end)

run_test("EntityScale computes collider/body radii and render metrics across heroes", function()
    local EntityScale = require("src.entity_scale")

    -- Defaults para entidade sem propriedades
    local plain = { id = 1 }
    assert_near(EntityScale.get_size_scale(plain), 1.0, 1e-9, "default size_scale")
    assert_near(EntityScale.get_collider_radius(plain), 2.0, 1e-9, "default collider_radius")
    assert_near(EntityScale.get_body_radius(plain), 3.25, 1e-9, "default body_radius")

    -- Prioridade de collider_radius: get_radius() -> .radius -> property collider_radius -> 2.0
    local sdk_method = { id = 2, radius = 2.1, get_radius = function() return 2.4 end, properties = { collider_radius = "2.2" } }
    assert_near(EntityScale.get_collider_radius(sdk_method), 2.4, 1e-9, "get_radius() priority")

    local sdk_field = { id = 3, radius = 2.4, properties = { collider_radius = "2.1" } }
    assert_near(EntityScale.get_collider_radius(sdk_field), 2.4, 1e-9, "entity.radius priority")

    local prop_only = { id = 4, properties = { collider_radius = "2.4", size_scale = "1.2", body_radius = "3.9" } }
    assert_near(EntityScale.get_collider_radius(prop_only), 2.4, 1e-9, "property collider_radius fallback")
    assert_near(EntityScale.get_size_scale(prop_only), 1.2, 1e-9, "size_scale from property")
    assert_near(EntityScale.get_body_radius(prop_only), 3.9, 1e-9, "body_radius from property")

    -- Distância de bodyblock heterogênea (Arya 3.25 + Warrior 3.9 = 7.15)
    assert_near(EntityScale.get_bodyblock_dist(plain, prop_only), 7.15, 1e-9, "heterogeneous bodyblock dist")
    assert_near(EntityScale.get_bodyblock_dist(prop_only, prop_only), 7.80, 1e-9, "warrior-warrior bodyblock dist")

    -- Métricas de renderização: Warrior (+20%) com asset_scale=0.68
    local warrior_m = EntityScale.compute_render_metrics({
        sprite_scale = 2,
        visual_scale = 8,
        sprite_h = 46,
        has_sprite = true,
        asset_scale = 0.68,
        size_scale = 1.2,
        body_radius = 3.9,
    })
    assert_near(warrior_m.sprite_draw_scale, 2 * 0.68 * 1.2, 1e-9, "warrior sprite_draw_scale")
    assert_near(warrior_m.gameplay_scale, 2.4, 1e-9, "warrior gameplay_scale")
    assert_near(warrior_m.shadow_radius_x, 31.2, 1e-9, "warrior shadow_radius_x")
    assert_near(warrior_m.hp_bar_top_offset, 46 * 2 * 0.68 * 1.2, 1e-6, "warrior hp_bar_top_offset")

    -- Placeholder ignora asset_scale
    local ph_m = EntityScale.compute_render_metrics({
        sprite_scale = 2,
        visual_scale = 8,
        sprite_h = 32,
        has_sprite = false,
        asset_scale = 0.68,
        size_scale = 1.2,
        body_radius = 3.9,
    })
    assert_near(ph_m.sprite_draw_scale, 2.4, 1e-9, "placeholder ignores asset_scale")
end)

print(string.format("\n>>> Phase 4: All %d Client Module unit tests passed! <<<", passed))
