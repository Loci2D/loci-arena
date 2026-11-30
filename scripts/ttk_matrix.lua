#!/usr/bin/env lua5.1
-- ============================================================================
-- Loci Arena — Matriz Automática de TTK (Time to Kill) & EHP
-- ============================================================================
-- Lê diretamente os dados autoritativos do servidor:
--   - server/scripts/default_arena/core/combat_system.lua
--   - server/scripts/default_arena/data/characters/*.lua
--   - server/scripts/default_arena/data/skills/*.lua
--
-- Uso:
--   lua5.1 scripts/ttk_matrix.lua
--   lua5.1 scripts/ttk_matrix.lua --format=markdown --crit=none
--   lua5.1 scripts/ttk_matrix.lua --format=markdown --crit=expected
--   lua5.1 scripts/ttk_matrix.lua --format=csv
--   lua5.1 scripts/ttk_matrix.lua --fury --shields
-- ============================================================================

local SERVER_ROOT = "server/scripts/default_arena"
package.path = SERVER_ROOT .. "/?.lua;" .. SERVER_ROOT .. "/?/init.lua;" .. package.path

-- Stub mínimo read-only de `Loci` para carregar módulos do servidor sem engine Rust
_G.Loci = {
    Commands = {
        set_property = function() end,
        set_velocity = function() end,
        set_position = function() end,
        destroy_entity = function() end,
    },
    Log = {
        info = function() end,
        warn = function() end,
        error = function() end,
    },
    get_entity_property = function() return nil end,
    get_entity_position = function() return nil end,
    get_velocity = function() return nil end,
    get_entities_in_radius = function() return {} end,
}

local CombatSystem = require("core.combat_system")

local TICK_RATE = 30
local ROSTER_ORDER = { "warrior", "arya", "archer", "mage", "cleric", "enchanter" }

-- Orçamento inicial de TTK (segundos em duelo 1v1 com rotação completa, sem crítico RNG)
-- Usado para sinalizar outliers automaticamente; o time de Game Design pode ajustar livremente.
local TTK_BUDGET = {
    tank     = { min_s = 10.0, max_s = 16.0, label = "Tank (Warrior)" },
    fighter  = { min_s = 6.5,  max_s = 10.5, label = "Fighter (Arya)" },
    marksman = { min_s = 4.0,  max_s = 6.5,  label = "Squishy DPS (Archer)" },
    mage     = { min_s = 4.0,  max_s = 6.5,  label = "Squishy DPS (Mage)" },
    healer   = { min_s = 4.5,  max_s = 7.5,  label = "Suporte (Cleric)" },
    support  = { min_s = 4.5,  max_s = 7.5,  label = "Suporte (Enchanter)" },
}

-- ============================================================================
-- Parsing de argumentos CLI
-- ============================================================================
local opts = {
    format = "markdown",   -- markdown | csv
    crit = "none",         -- none | expected
    fury = false,          -- simula Arya com passiva fury_active (2.25x em fury_reward)
    shields = false,       -- soma escudo próprio defensivo ao HP inicial do alvo
    include_default = false,
    max_seconds = 30,
}

for _, a in ipairs(arg or {}) do
    if a == "--format=csv" or a == "--csv" then
        opts.format = "csv"
    elseif a == "--format=markdown" or a == "--markdown" then
        opts.format = "markdown"
    elseif a == "--crit=expected" or a == "--with-crit" then
        opts.crit = "expected"
    elseif a == "--crit=none" or a == "--no-crit" then
        opts.crit = "none"
    elseif a == "--fury" then
        opts.fury = true
    elseif a == "--shields" or a == "--with-shields" then
        opts.shields = true
    elseif a == "--include-default" then
        opts.include_default = true
    elseif a:match("^--max%-seconds=") then
        opts.max_seconds = tonumber(a:match("^--max%-seconds=(%d+)")) or 30
    end
end

-- ============================================================================
-- Carregamento dinâmico de personagens e habilidades
-- ============================================================================
local function load_character(id)
    local ok, data = pcall(require, "data.characters." .. id)
    if not ok or type(data) ~= "table" then
        error("Falha ao carregar personagem '" .. tostring(id) .. "': " .. tostring(data))
    end
    data.id = id
    return data
end

local skill_cache = {}
local function load_skill(skill_id)
    if skill_cache[skill_id] ~= nil then
        return skill_cache[skill_id]
    end
    local ok, data = pcall(require, "data.skills." .. skill_id)
    if not ok or type(data) ~= "table" then
        error("Falha ao carregar habilidade '" .. tostring(skill_id) .. "': " .. tostring(data))
    end
    skill_cache[skill_id] = data
    return data
end

local characters = {}
local ids_to_load = {}
for _, id in ipairs(ROSTER_ORDER) do
    table.insert(ids_to_load, id)
end
if opts.include_default then
    table.insert(ids_to_load, "default")
end

for _, id in ipairs(ids_to_load) do
    local c = load_character(id)
    c.loaded_skills = {}
    for slot, skill_id in ipairs(c.skills or {}) do
        c.loaded_skills[slot] = load_skill(skill_id)
    end
    table.insert(characters, c)
end

-- ============================================================================
-- Cálculos de mitigação, EHP e dano líquido
-- ============================================================================
local CRIT_CHANCE = CombatSystem.CONST.CRIT_CHANCE_BASE
local CRIT_MULT = CombatSystem.CONST.CRIT_MULTIPLIER
local FRAGILE_MULT = CombatSystem.CONST.FRAGILITY_MULT
local EXPECTED_CRIT_FACTOR = 1.0 + CRIT_CHANCE * (CRIT_MULT - 1.0)

local function crit_multiplier(force_crit)
    if force_crit then
        return CRIT_MULT
    end
    if opts.crit == "expected" then
        return EXPECTED_CRIT_FACTOR
    end
    return 1.0
end

local function net_damage(raw_damage, dmg_type, target_attrs, is_fragile, force_crit)
    if not raw_damage or raw_damage <= 0 then return 0 end
    local def = 0
    if dmg_type == CombatSystem.DamageType.PHYSICAL then
        def = target_attrs.phys_def or 0
    elseif dmg_type == CombatSystem.DamageType.MAGICAL then
        def = target_attrs.mag_def or 0
    end
    local mitigation = CombatSystem.calculate_mitigation(def)
    local dmg = raw_damage * (1.0 - mitigation)
    dmg = dmg * crit_multiplier(force_crit)
    if is_fragile then
        dmg = dmg * FRAGILE_MULT
    end
    return dmg
end

local function get_self_shield_amount(char)
    local best = 0
    for _, sk in ipairs(char.loaded_skills) do
        local amt = tonumber(sk.shield_amount) or 0
        if sk.id == "shield" and amt == 0 then
            amt = 1000 -- valor definido em shield.lua
        end
        if amt > best then
            best = amt
        end
    end
    return best
end

local function compute_ehp(char)
    local a = char.attributes
    local hp = a.max_hp or a.hp or 0
    local phys_mit = CombatSystem.calculate_mitigation(a.phys_def or 0)
    local mag_mit = CombatSystem.calculate_mitigation(a.mag_def or 0)
    local shield = get_self_shield_amount(char)
    return {
        hp = hp,
        shield = shield,
        phys_mit = phys_mit,
        mag_mit = mag_mit,
        phys_ehp = hp / (1.0 - phys_mit),
        mag_ehp = hp / (1.0 - mag_mit),
        phys_ehp_shield = (hp + shield) / (1.0 - phys_mit),
        mag_ehp_shield = (hp + shield) / (1.0 - mag_mit),
    }
end

-- ============================================================================
-- Simulação 1: Ataque Básico Puro (Slot 1)
-- ============================================================================
local function simulate_basic_only(attacker, target)
    local basic = attacker.loaded_skills[1]
    if not basic or (basic.damage or 0) <= 0 then
        return { dmg = 0, hits = math.huge, ttk = math.huge }
    end
    local target_hp = target.attributes.max_hp or target.attributes.hp
    if opts.shields then
        target_hp = target_hp + get_self_shield_amount(target)
    end
    local dmg = net_damage(basic.damage, basic.damage_type, target.attributes, false, false)
    local hits = math.ceil(target_hp / dmg)
    local cd_sec = (basic.cooldown or 15) / TICK_RATE
    local ttk = (hits - 1) * cd_sec
    return { dmg = dmg, hits = hits, ttk = ttk }
end

-- ============================================================================
-- Simulação 2: Rotação Completa de Skills (30 Hz)
-- ============================================================================
local function is_damaging_skill(sk)
    return sk and ((tonumber(sk.damage) or 0) > 0 or (tonumber(sk.pulse_damage) or 0) > 0)
end

local function simulate_rotation(attacker, target)
    local max_ticks = opts.max_seconds * TICK_RATE
    local a_attrs = attacker.attributes
    local t_attrs = target.attributes

    local target_max_hp = t_attrs.max_hp or t_attrs.hp
    local target_hp = target_max_hp + (opts.shields and get_self_shield_amount(target) or 0)
    local mana = a_attrs.max_mana or a_attrs.mana or 100
    local max_mana = a_attrs.max_mana or mana
    local mana_regen = a_attrs.mana_regen or 5

    local cd_until = { 0, 0, 0, 0 }
    local busy_until = 0
    local disarmed_until = 0
    local fragile_until = 0
    local pending_hits = {}

    local cast_priority = { 4, 2, 3, 1 }

    local burst_3s_dmg = 0
    local total_dmg = 0
    local kill_tick = nil

    for tick = 0, max_ticks do
        if tick > 0 and (tick % 30 == 0) then
            mana = math.min(max_mana, mana + mana_regen)
        end

        for i = #pending_hits, 1, -1 do
            local ev = pending_hits[i]
            if tick >= ev.tick then
                local is_fragile = (tick < fragile_until)
                local d = net_damage(ev.damage, ev.dmg_type, t_attrs, is_fragile, ev.force_crit)
                target_hp = target_hp - d
                total_dmg = total_dmg + d
                if tick <= 90 then
                    burst_3s_dmg = burst_3s_dmg + d
                end
                if ev.apply_fragile and ev.apply_fragile > 0 then
                    fragile_until = math.max(fragile_until, tick + ev.apply_fragile)
                end
                table.remove(pending_hits, i)
                if not kill_tick and target_hp <= 0 then
                    kill_tick = tick
                end
            end
        end

        if tick >= busy_until and tick >= disarmed_until then
            for _, slot in ipairs(cast_priority) do
                local sk = attacker.loaded_skills[slot]
                if is_damaging_skill(sk) and tick >= (cd_until[slot] or 0) then
                    local cost = tonumber(sk.mana_cost) or 0
                    if mana >= cost then
                        mana = mana - cost
                        cd_until[slot] = tick + (tonumber(sk.cooldown) or 15)

                        local lock = tonumber(sk.cast_lock_ticks) or tonumber(sk.dash_duration_ticks) or 0
                        if lock > 0 then
                            busy_until = tick + lock
                        end
                        if tonumber(sk.disarm_duration_ticks) and sk.disarm_duration_ticks > 0 then
                            disarmed_until = tick + sk.disarm_duration_ticks
                        end

                        if sk.id == "arrow_rain" then
                            local delay = tonumber(sk.warning_delay_ticks) or 10
                            local interval = tonumber(sk.tick_interval) or 12
                            local pulse_dmg = tonumber(sk.pulse_damage) or 130
                            for p = 0, 4 do
                                table.insert(pending_hits, {
                                    tick = tick + delay + p * interval,
                                    damage = pulse_dmg,
                                    dmg_type = sk.damage_type,
                                })
                            end
                        elseif sk.id == "meteor_strike" then
                            table.insert(pending_hits, {
                                tick = tick + (tonumber(sk.impact_delay_ticks) or 24),
                                damage = sk.damage,
                                dmg_type = sk.damage_type,
                            })
                        elseif sk.id == "earthquake_slam" then
                            table.insert(pending_hits, {
                                tick = tick + (tonumber(sk.dash_duration_ticks) or 8),
                                damage = sk.damage,
                                dmg_type = sk.damage_type,
                            })
                        else
                            local force_crit = (sk.id == "fury_reward" and opts.fury)
                            local apply_fragile = tonumber(sk.fragile_duration_ticks) or 0
                            local is_fragile = (tick < fragile_until)
                            local d = net_damage(sk.damage, sk.damage_type, t_attrs, is_fragile, force_crit)
                            target_hp = target_hp - d
                            total_dmg = total_dmg + d
                            if tick <= 90 then
                                burst_3s_dmg = burst_3s_dmg + d
                            end
                            if apply_fragile > 0 then
                                fragile_until = math.max(fragile_until, tick + apply_fragile)
                            end
                            if not kill_tick and target_hp <= 0 then
                                kill_tick = tick
                            end
                        end
                        break
                    end
                end
            end
        end

        if kill_tick and tick >= 90 then
            break
        end
    end

    return {
        ttk = kill_tick and (kill_tick / TICK_RATE) or math.huge,
        burst_3s = burst_3s_dmg,
        burst_3s_pct = (burst_3s_dmg / target_max_hp) * 100.0,
    }
end

-- ============================================================================
-- Saída CSV (para planilhas / Google Sheets)
-- ============================================================================
if opts.format == "csv" then
    print("attacker,attacker_role,target,target_role,basic_net_dmg,basic_hits,basic_ttk_s,rotation_ttk_s,burst_3s_dmg,burst_3s_pct")
    for _, atk in ipairs(characters) do
        for _, tgt in ipairs(characters) do
            local b = simulate_basic_only(atk, tgt)
            local r = simulate_rotation(atk, tgt)
            print(string.format(
                "%s,%s,%s,%s,%.1f,%d,%.2f,%.2f,%.1f,%.1f",
                atk.id, atk.role or "?", tgt.id, tgt.role or "?",
                b.dmg, b.hits, b.ttk, r.ttk, r.burst_3s, r.burst_3s_pct
            ))
        end
    end
    os.exit(0)
end

-- ============================================================================
-- Saída Markdown
-- ============================================================================
local crit_label = (opts.crit == "expected")
    and string.format("Esperado (%.0f%% x %.2fx = %.3fx)", CRIT_CHANCE * 100, CRIT_MULT, EXPECTED_CRIT_FACTOR)
    or "Desativado (baseline determinístico)"

print("# Matriz Automática de TTK & EHP — Loci Arena (3v3)")
print("")
print(string.format("- **Constantes (`combat_system.lua`):** `DEFENSE_K = %d` | `CRIT_CHANCE_BASE = %.0f%%` | `CRIT_MULTIPLIER = %.2fx` | `FRAGILITY_MULT = %.2fx`",
    CombatSystem.CONST.DEFENSE_K, CRIT_CHANCE * 100, CRIT_MULT, FRAGILE_MULT))
print(string.format("- **Modo de Crítico nesta execução:** %s | **Arya Fúria:** %s | **Escudos próprios:** %s",
    crit_label, opts.fury and "Ativa (2.25x)" or "Normal (1v1)", opts.shields and "Incluídos" or "Excluídos"))
print("")

print("## 1. Tabela de Atributos & EHP (Effective HP)")
print("")
print("| Personagem | Role | HP | Escudo Próprio | Def. Fís. (Mitig.) | EHP Físico | Def. Mág. (Mitig.) | EHP Mágico | Vel. | Mana / Regen |")
print("| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |")
for _, c in ipairs(characters) do
    local a = c.attributes
    local e = compute_ehp(c)
    local shield_str = e.shield > 0 and tostring(e.shield) or "—"
    print(string.format(
        "| **%s** | `%s` | %d | %s | %d (%.1f%%) | **%.0f** | %d (%.1f%%) | **%.0f** | %.2f | %d / +%d/s |",
        c.name, c.role or "?", e.hp, shield_str,
        a.phys_def or 0, e.phys_mit * 100, e.phys_ehp,
        a.mag_def or 0, e.mag_mit * 100, e.mag_ehp,
        a.move_speed or 2.0, a.max_mana or 0, a.mana_regen or 0
    ))
end
print("")

print("## 2. Matriz `Atacante × Alvo` — Ataque Básico Puro (Slot 1)")
print("_Formato: `TTK (hits × dano líquido)`_")
print("")
local header = "| Atacante \\ Alvo |"
local sep = "| :--- |"
for _, tgt in ipairs(characters) do
    header = header .. " " .. tgt.name .. " |"
    sep = sep .. " :---: |"
end
print(header)
print(sep)
for _, atk in ipairs(characters) do
    local row = "| **" .. atk.name .. "** |"
    for _, tgt in ipairs(characters) do
        local b = simulate_basic_only(atk, tgt)
        row = row .. string.format(" %.1fs (%d×%.0f) |", b.ttk, b.hits, b.dmg)
    end
    print(row)
end
print("")

print("## 3. Matriz `Atacante × Alvo` — Rotação Completa de Skills (30 Hz)")
print("_Formato: `TTK (burst 3s = %HP)` — respeita cooldowns, cast lock, mana/regen, `disarm` da Arya e `fragile` do Archer_")
print("")
print(header)
print(sep)
local alerts = {}
for _, atk in ipairs(characters) do
    local row = "| **" .. atk.name .. "** |"
    local is_carry = (atk.role == "fighter" or atk.role == "marksman" or atk.role == "mage")
    for _, tgt in ipairs(characters) do
        local r = simulate_rotation(atk, tgt)
        local ttk_str = (r.ttk < math.huge) and string.format("%.2fs", r.ttk) or (">" .. opts.max_seconds .. "s")
        row = row .. string.format(" **%s** (%.0f%%) |", ttk_str, r.burst_3s_pct)

        if is_carry then
            local budget = TTK_BUDGET[tgt.role]
            if budget then
                if r.ttk < budget.min_s then
                    table.insert(alerts, string.format("- **[RÁPIDO DEMAIS]** `%s` → `%s`: **%.2fs** (meta %s: `%.1f–%.1fs`)",
                        atk.name, tgt.name, r.ttk, budget.label, budget.min_s, budget.max_s))
                elseif r.ttk > budget.max_s then
                    table.insert(alerts, string.format("- **[LENTO DEMAIS]** `%s` → `%s`: **%.2fs** (meta %s: `%.1f–%.1fs`)",
                        atk.name, tgt.name, r.ttk, budget.label, budget.min_s, budget.max_s))
                end
            end
        end
    end
    print(row)
end
print("")

print("## 4. Alertas Automáticos contra o TTK Budget Inicial (DPS/Fighter → Alvo)")
print("")
if #alerts == 0 then
    print("- Nenhum outlier detectado para as metas configuradas.")
else
    for _, msg in ipairs(alerts) do
        print(msg)
    end
end
