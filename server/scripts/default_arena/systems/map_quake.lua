-- Terremoto do botão central (evento de mapa).
--
-- O botão fica no disco no meio da ponte. Um golpe (corpo a corpo, área ou projétil que passe por
-- cima) ativa o evento, que atinge TODOS os jogadores, inclusive quem bateu:
--
--   aviso     WARN_TICKS   o chão começa a roncar, todo mundo é avisado
--   tremor    QUAKE_TICKS  tremores fortes (WAVES) fazem quem está no chão tropeçar (atordoado
--                          STUN_TICKS; quem está no ar, no meio de um salto/dash, escapa);
--                          fendas (FISSURE_BATCHES) surgem perto de cada jogador e em pontos
--                          aleatórios: FISSURE_WARN de aviso no chão e depois explodem
--                          (FISSURE_DMG_PCT da vida máxima, dano verdadeiro)
--   recarga                o botão volta COOLDOWN_TICKS depois de ativado
--
-- As fendas nunca estão em aviso durante um tropeço: dá sempre para sair de cima delas.
-- Abates causados pelas fendas contam para quem apertou o botão (se a vítima for do outro time).
--
-- O servidor é a única fonte dos tempos: o cliente (client/src/map_quake.lua) só desenha o que
-- chega nestas propriedades, enviadas a cada jogador quando mudam:
--   map_quake    "<fase>:<seq>:<restante>:<total>:<tremores>"
--                fase r=pronto w=aviso q=tremor c=recarga; seq conta as ativações; restante e
--                total em ticks (total da recarga conta desde a ativação); tremores = quantos
--                tremores fortes já aconteceram neste terremoto
--   map_fissures "f<seq>:<aviso em ticks>:<raio>:x,y;x,y;..."  fendas novas (aviso começa ao chegar)

local ArenaMap = require("core.arena_map")
local CombatSystem = require("core.combat_system")
local Crates = require("systems.crates")
local DashSystem = require("systems.dash_system")
local LociUtil = require("core.loci_util")
local ReplicatedState = require("core.replicated_state")
local SkillAreas = require("systems.skill_areas")

local MapQuake = {}

MapQuake.ENABLED = true            -- false desliga o botão (usado nos testes de combate)

MapQuake.PHASE = { READY = "r", WARNING = "w", QUAKE = "q", COOLDOWN = "c" }
local PHASE = MapQuake.PHASE

MapQuake.BUTTON_X, MapQuake.BUTTON_Y = 0, 0
MapQuake.BUTTON_R = 3.0            -- u: área do botão que o golpe precisa tocar
MapQuake.PROJECTILE_R = 1.0        -- u: raio usado para projéteis passando por cima do botão
MapQuake.WARN_TICKS = LociUtil.seconds(2)
MapQuake.QUAKE_TICKS = LociUtil.seconds(18)
MapQuake.COOLDOWN_TICKS = LociUtil.seconds(90)  -- desde a ativação
MapQuake.WAVES = { 90, 270, 450 }  -- ticks depois do início do tremor (3 s, 9 s, 15 s)
MapQuake.STUN_TICKS = LociUtil.seconds(0.5)
MapQuake.FISSURE_BATCHES = { 0, 135, 315 } -- avisos terminam antes de cada tropeço
MapQuake.FISSURE_WARN = LociUtil.seconds(1)
MapQuake.FISSURE_R = 4.5           -- u
MapQuake.FISSURE_DMG_PCT = 0.12    -- da vida máxima
MapQuake.FISSURE_NEAR = 2.5        -- u: distância máxima da fenda para o jogador
MapQuake.FISSURE_CLEARANCE = 1.0   -- u: a fenda precisa de chão livre neste raio
MapQuake.FISSURE_NEAR_TRIES = 6    -- tentativas de achar chão livre perto de cada jogador
MapQuake.RANDOM_PER_BATCH = 3
MapQuake.RANDOM_TRIES = 20         -- tentativas por fenda aleatória
MapQuake.RANDOM_MARGIN = 8         -- u: fendas aleatórias longe da borda do mapa

local st
local quake_sync = ReplicatedState.new("map_quake")
local fissure_sync = ReplicatedState.new("map_fissures")

function MapQuake.reset()
    st = {
        phase = PHASE.READY, phase_end = 0, phase_total = 0,
        ready_tick = 0, quake_start = 0,
        seq = 0, waves_done = 0,
        activator = nil, activator_team = nil,
        pending = {},                         -- fendas em aviso: { x, y, erupt }
        fissure_seq = 0, fissure_body = nil, fissure_tick = 0,
    }
    quake_sync:reset()
    fissure_sync:reset()
end
MapQuake.reset()

function MapQuake.get_state()
    return st
end

local function set_phase(phase, ends_at, total)
    st.phase, st.phase_end, st.phase_total = phase, ends_at, total
    quake_sync:mark_dirty()
end

-- ------------------------------------------------------------------ ativação

--- Ativa o terremoto. Retorna true se o botão estava pronto.
function MapQuake.activate(entity_id, current_tick, source)
    if not MapQuake.ENABLED or st.phase ~= PHASE.READY then return false end
    st.seq = st.seq + 1
    st.activator = entity_id
    st.activator_team = entity_id and LociUtil.get_prop(entity_id, "team") or nil
    st.ready_tick = current_tick + MapQuake.COOLDOWN_TICKS
    set_phase(PHASE.WARNING, current_tick + MapQuake.WARN_TICKS, MapQuake.WARN_TICKS)
    LociUtil.log("[Terremoto] botão ativado por %s (%s)", tostring(entity_id), tostring(source))
    return true
end

local function touches_button(x, y, r)
    local dx, dy = x - MapQuake.BUTTON_X, y - MapQuake.BUTTON_Y
    local reach = r + MapQuake.BUTTON_R
    return dx * dx + dy * dy <= reach * reach
end

--- Habilidade lançada: se a área do golpe tocar o botão, ativa.
function MapQuake.on_skill_cast(entity_id, skill_name, skill, x, y, aim_x, aim_y, current_tick)
    if st.phase ~= PHASE.READY then return false end
    for _, area in ipairs(SkillAreas.for_cast(skill_name, skill, x, y, aim_x, aim_y)) do
        local hit
        if area.sector then
            hit = area.sector:touches_circle(MapQuake.BUTTON_X, MapQuake.BUTTON_Y, MapQuake.BUTTON_R)
        else
            hit = touches_button(area.x, area.y, area.r)
        end
        if hit then
            return MapQuake.activate(entity_id, current_tick, skill_name)
        end
    end
    return false
end

-- Projétil passando por cima do botão pronto ativa em nome de quem atirou.
local function check_projectiles(current_tick, get_xy, each_projectile)
    if st.phase ~= PHASE.READY or not each_projectile then return end
    local hit = nil
    each_projectile(function(proj_id, proj)
        if hit then return end
        local x, y = get_xy(proj_id)
        if x and touches_button(x, y, MapQuake.PROJECTILE_R) then hit = proj end
    end)
    if hit then MapQuake.activate(hit.caster_id, current_tick, "projétil") end
end

-- ------------------------------------------------------------------ fendas

local function walkable(x, y)
    return ArenaMap.circle_free(x, y, MapQuake.FISSURE_CLEARANCE)
end

-- Ponto livre a até FISSURE_NEAR do jogador, ou nil.
local function point_near(px, py)
    for _ = 1, MapQuake.FISSURE_NEAR_TRIES do
        local a = math.random() * math.pi * 2
        local d = math.random() * MapQuake.FISSURE_NEAR
        local x, y = px + math.cos(a) * d, py + math.sin(a) * d
        if walkable(x, y) then return x, y end
    end
    return nil
end

-- Ponto livre aleatório no mapa, ou nil.
local function random_point()
    local m = MapQuake.RANDOM_MARGIN
    for _ = 1, MapQuake.RANDOM_TRIES do
        local x = ArenaMap.MIN_X + m + math.random() * (ArenaMap.MAX_X - ArenaMap.MIN_X - 2 * m)
        local y = ArenaMap.MIN_Y + m + math.random() * (ArenaMap.MAX_Y - ArenaMap.MIN_Y - 2 * m)
        if walkable(x, y) then return x, y end
    end
    return nil
end

local function spawn_batch(current_tick, ids, is_alive, get_xy)
    local points = {}
    local function add(x, y)
        if not x then return end
        points[#points + 1] = { x = x, y = y }
        st.pending[#st.pending + 1] = { x = x, y = y, erupt = current_tick + MapQuake.FISSURE_WARN }
    end
    for _, id in ipairs(ids) do
        if is_alive(id) then
            local px, py = get_xy(id)
            if px then add(point_near(px, py)) end
        end
    end
    for _ = 1, MapQuake.RANDOM_PER_BATCH do
        add(random_point())
    end
    if #points == 0 then return end
    local parts = {}
    for i, p in ipairs(points) do parts[i] = string.format("%.1f,%.1f", p.x, p.y) end
    st.fissure_seq = st.fissure_seq + 1
    st.fissure_body = table.concat(parts, ";")
    st.fissure_tick = current_tick
    fissure_sync:mark_dirty()
end

-- Quem recebe o abate se a fenda matar a vítima: quem apertou o botão, se for do outro time.
local function kill_credit(victim_id)
    if not st.activator or st.activator == victim_id or st.activator_team == nil then return nil end
    if LociUtil.same_team(LociUtil.get_prop(victim_id, "team"), st.activator_team) then return nil end
    return st.activator
end

local function erupt(fissure, current_tick, ids, is_alive, get_xy)
    local r2 = MapQuake.FISSURE_R * MapQuake.FISSURE_R
    for _, id in ipairs(ids) do
        if is_alive(id) then
            local px, py = get_xy(id)
            if px and (px - fissure.x) ^ 2 + (py - fissure.y) ^ 2 <= r2 then
                local damage = LociUtil.get_number(id, "max_hp", 1000) * MapQuake.FISSURE_DMG_PCT
                CombatSystem.process_hit(kill_credit(id), id, damage, CombatSystem.DamageType.TRUE)
            end
        end
    end
    Crates.hit_circle(fissure.x, fissure.y, MapQuake.FISSURE_R, current_tick, "terremoto")
end

-- Fendas que chegaram na hora de explodir (inclusive depois do fim do tremor).
local function erupt_due(current_tick, ids, is_alive, get_xy)
    for i = #st.pending, 1, -1 do
        local fissure = st.pending[i]
        if current_tick >= fissure.erupt then
            table.remove(st.pending, i)
            erupt(fissure, current_tick, ids, is_alive, get_xy)
        end
    end
end

-- ------------------------------------------------------------------ tremores

local function is_airborne(id, current_tick)
    return LociUtil.get_number(id, "dashing_until", 0) > current_tick
end

local function wave(current_tick, ids, is_alive)
    st.waves_done = st.waves_done + 1
    quake_sync:mark_dirty()
    local until_tick = current_tick + MapQuake.STUN_TICKS
    for _, id in ipairs(ids) do
        if is_alive(id) and not is_airborne(id, current_tick)
            and LociUtil.get_number(id, "stunned_until", 0) < until_tick
            and not CombatSystem.is_invulnerable(id, current_tick) then
            LociUtil.set_prop(id, "stunned_until", tostring(until_tick))
            LociUtil.set_prop(id, "casting_until", "0")
            -- Stun é hard CC: garante interrupção de dash caso o estado tenha mudado
            DashSystem.cancel_dash(id)
        end
    end
end

local function contains(list, value)
    for _, v in ipairs(list) do
        if v == value then return true end
    end
    return false
end

-- ------------------------------------------------------------------ ciclo

local function advance_phase(current_tick, ids, is_alive, get_xy)
    if st.phase == PHASE.WARNING and current_tick >= st.phase_end then
        st.quake_start = current_tick
        st.waves_done = 0
        set_phase(PHASE.QUAKE, current_tick + MapQuake.QUAKE_TICKS, MapQuake.QUAKE_TICKS)
    end
    if st.phase == PHASE.QUAKE then
        local t = current_tick - st.quake_start
        if contains(MapQuake.FISSURE_BATCHES, t) then spawn_batch(current_tick, ids, is_alive, get_xy) end
        if contains(MapQuake.WAVES, t) then wave(current_tick, ids, is_alive) end
        if current_tick >= st.phase_end then
            set_phase(PHASE.COOLDOWN, st.ready_tick, MapQuake.COOLDOWN_TICKS)
        end
    end
end

local function finish_cooldown(current_tick)
    if st.phase == PHASE.COOLDOWN and current_tick >= st.ready_tick then
        set_phase(PHASE.READY, 0, 0)
        st.activator, st.activator_team = nil, nil
        LociUtil.log("[Terremoto] botão pronto de novo")
    end
end

local function quake_message(current_tick)
    local left = 0
    if st.phase ~= PHASE.READY then left = math.max(0, st.phase_end - current_tick) end
    return string.format("%s:%d:%d:%d:%d", st.phase, st.seq, left, st.phase_total, st.waves_done)
end

local function send_state(current_tick, ids)
    quake_sync:flush(ids, function() return quake_message(current_tick) end)
    -- quem entrou depois que as fendas explodiram não recebe fendas velhas;
    -- quem entra no meio do aviso recebe só o tempo restante
    fissure_sync:flush(ids, function()
        local left = MapQuake.FISSURE_WARN - (current_tick - st.fissure_tick)
        if st.fissure_body and left > 0 then
            return string.format("f%d:%d:%.1f:%s", st.fissure_seq, left, MapQuake.FISSURE_R, st.fissure_body)
        end
        return nil
    end)
end

--- Por tick. each_projectile(fn(proj_id, proj)) e get_xy servem para projéteis que passam no botão.
function MapQuake.update_tick(current_tick, ids, is_alive, get_xy, each_projectile)
    check_projectiles(current_tick, get_xy, each_projectile)
    advance_phase(current_tick, ids, is_alive, get_xy)
    erupt_due(current_tick, ids, is_alive, get_xy)
    finish_cooldown(current_tick)
    send_state(current_tick, ids)
end

function MapQuake.on_player_leave(entity_id)
    quake_sync:forget(entity_id)
    fissure_sync:forget(entity_id)
    if st.activator == entity_id then st.activator = nil end
end

return MapQuake
