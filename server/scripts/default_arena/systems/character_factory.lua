-- Character Factory
-- Responsável por carregar tabelas de dados e instanciar personagens e habilidades.
local CombatSystem = require("core.combat_system")
local DashSystem = require("systems.dash_system")
local RespawnSystem = require("respawn_system")
local ok_bounds, ArenaBounds = pcall(require, "core.arena_bounds")
if not ok_bounds then
    ArenaBounds = nil
end

local CharacterFactory = {}

-- Caches em memória
local character_cache = {}
local skill_cache = {}

-- Rastreamento de cooldowns por entidade: { [entity_id] = { [skill_name] = tick_when_ready } }
local entity_cooldowns = {}
local current_tick = 0
local active_entities = {} -- Array com os IDs das entidades ativas para processar regeneração

-- Atualizado a cada tick do servidor
function CharacterFactory.update_tick(tick)
    current_tick = tick or (current_tick + 1)

    -- Aplicar regeneração a cada 30 ticks (1 segundo)
    if current_tick % 30 == 0 then
        -- Usar ipairs/array e iterar de trás para frente para evitar problemas (sandbox restringe pairs)
        for i = #active_entities, 1, -1 do
            local entity_id = active_entities[i]
            
            local is_dead = Loci.get_entity_property(entity_id, "is_dead") == "true"
                or (RespawnSystem and RespawnSystem.is_dead and RespawnSystem.is_dead(entity_id))
            if not is_dead then
                -- HP Regen
                local hp = CombatSystem.get_effective_hp(entity_id, current_tick)
                local max_hp = tonumber(Loci.get_entity_property(entity_id, "max_hp")) or 100
                local hp_regen = tonumber(Loci.get_entity_property(entity_id, "hp_regen")) or 0
                
                if hp > 0 and hp < max_hp and hp_regen > 0 then
                    CombatSystem.write_hp(entity_id, math.min(max_hp, hp + hp_regen), current_tick)
                end
                
                -- Mana Regen
                local mana = CombatSystem.get_effective_mana(entity_id, current_tick)
                local max_mana = tonumber(Loci.get_entity_property(entity_id, "max_mana")) or 100
                local mana_regen = tonumber(Loci.get_entity_property(entity_id, "mana_regen")) or 0
                
                if mana < max_mana and mana_regen > 0 then
                    CombatSystem.write_mana(entity_id, math.min(max_mana, mana + mana_regen), current_tick)
                end
            end
        end
    end
    
    -- Verificar expiração de status effects temporários a cada tick
    for i = #active_entities, 1, -1 do
        local entity_id = active_entities[i]
        local is_dead = Loci.get_entity_property(entity_id, "is_dead") == "true"
            or (RespawnSystem and RespawnSystem.is_dead and RespawnSystem.is_dead(entity_id))
        if not is_dead then
            local stunned_until = tonumber(Loci.get_entity_property(entity_id, "stunned_until")) or 0
            if stunned_until > 0 and current_tick >= stunned_until then
                Loci.Commands.set_property(entity_id, "stunned_until", "0")
            end

            local disarmed_until = tonumber(Loci.get_entity_property(entity_id, "disarmed_until")) or 0
            if disarmed_until > 0 and current_tick >= disarmed_until then
                Loci.Commands.set_property(entity_id, "disarmed_until", "0")
            end

            local paralyzed_until = tonumber(Loci.get_entity_property(entity_id, "paralyzed_until")) or 0
            if paralyzed_until > 0 and current_tick >= paralyzed_until then
                Loci.Commands.set_property(entity_id, "paralyzed_until", "0")
            end

            local dashing_until = tonumber(Loci.get_entity_property(entity_id, "dashing_until")) or 0
            if dashing_until > 0 and current_tick >= dashing_until then
                DashSystem.end_dash(entity_id)
                Loci.Commands.set_velocity(entity_id, {x = 0, y = 0})
            end

            local casting_until = tonumber(Loci.get_entity_property(entity_id, "casting_until")) or 0
            if casting_until > 0 and current_tick >= casting_until then
                Loci.Commands.set_property(entity_id, "casting_until", "0")
            end

            local slowed_until = tonumber(Loci.get_entity_property(entity_id, "slowed_until")) or 0
            if slowed_until > 0 and current_tick >= slowed_until then
                local old_mult = tonumber(Loci.get_entity_property(entity_id, "slow_multiplier")) or 1.0
                CombatSystem.clear_slow(entity_id, current_tick)

                -- Restaurar velocidade normal se ainda estiver em movimento e sem CC incapacitante/dash
                local active_stun = (stunned_until > 0 and current_tick < stunned_until)
                local active_paralyze = (paralyzed_until > 0 and current_tick < paralyzed_until)
                local active_dash = (dashing_until > 0 and current_tick < dashing_until)
                local active_cast = (casting_until > 0 and current_tick < casting_until)

                if not active_stun and not active_paralyze and not active_dash and not active_cast
                    and old_mult > 0 and old_mult < 1.0 and Loci and Loci.get_velocity then
                    local vel = Loci.get_velocity(entity_id)
                    if vel then
                        local vx = (type(vel.x_float) == "function") and vel:x_float() or (tonumber(vel.x) or 0)
                        local vy = (type(vel.y_float) == "function") and vel:y_float() or (tonumber(vel.y) or 0)
                        if vx ~= 0 or vy ~= 0 then
                            local rest_vx = vx / old_mult
                            local rest_vy = vy / old_mult
                            if ArenaBounds and Loci.get_entity_position then
                                local pos = Loci.get_entity_position(entity_id)
                                if pos then
                                    local px = (type(pos.x_float) == "function") and pos:x_float() or (pos.x or 0)
                                    local py = (type(pos.y_float) == "function") and pos:y_float() or (pos.y or 0)
                                    local ent_radius = ArenaBounds.get_entity_collider_radius and ArenaBounds.get_entity_collider_radius(entity_id) or nil
                                    local post_x, post_y = ArenaBounds.predict_post_step_xy(entity_id, px, py, vx, vy, ent_radius)
                                    rest_vx, rest_vy = ArenaBounds.project_velocity(post_x, post_y, rest_vx, rest_vy, ent_radius)
                                end
                            end
                            CombatSystem.set_velocity_tracked(entity_id, rest_vx, rest_vy, current_tick)
                        end
                    end
                end
            end

            local shield_end = tonumber(Loci.get_entity_property(entity_id, "shield_end_tick")) or 0
            if shield_end > 0 and current_tick >= shield_end then
                CombatSystem.clear_shield(entity_id, current_tick)
            end

            local speed_boost_until = tonumber(Loci.get_entity_property(entity_id, "speed_boost_until")) or 0
            if speed_boost_until > 0 and current_tick >= speed_boost_until then
                Loci.Commands.set_property(entity_id, "speed_boost_until", "0")
            end

            local mag_def_bonus_until = tonumber(Loci.get_entity_property(entity_id, "mag_def_bonus_until")) or 0
            if mag_def_bonus_until > 0 and current_tick >= mag_def_bonus_until then
                Loci.Commands.set_property(entity_id, "mag_def_bonus_until", "0")
            end

            local fragile_until = tonumber(Loci.get_entity_property(entity_id, "fragile_until")) or 0
            if fragile_until > 0 and current_tick >= fragile_until then
                Loci.Commands.set_property(entity_id, "fragile", "0")
                Loci.Commands.set_property(entity_id, "fragile_until", "0")
            end

            local invulnerable_until = tonumber(Loci.get_entity_property(entity_id, "invulnerable_until")) or 0
            if invulnerable_until > 0 and current_tick >= invulnerable_until then
                CombatSystem.set_invulnerable(entity_id, 0, current_tick)
            end

            -- Fúria da Arya: expirar fury_until desativa fury_active e os buffs
            local fury_until = tonumber(Loci.get_entity_property(entity_id, "fury_until")) or 0
            if fury_until > 0 and current_tick >= fury_until then
                CombatSystem.set_fury_state(entity_id, false, 0, current_tick)
            end
        end
    end
end

function CharacterFactory.get_current_tick()
    return current_tick
end

-- Helper para aplicar Slow CC usando o tick atual do CharacterFactory
function CharacterFactory.apply_slow(entity_id, slow_multiplier, duration_ticks)
    return CombatSystem.apply_slow(entity_id, slow_multiplier, duration_ticks, current_tick)
end

-- Helper para limpar Slow CC de uma entidade
function CharacterFactory.clear_slow(entity_id)
    CombatSystem.clear_slow(entity_id, current_tick)
end

-- Carregar arquivo de personagem via require
function CharacterFactory.load_character(character_name)
    if character_cache[character_name] then
        return character_cache[character_name]
    end

    local ok, data = pcall(require, "data.characters." .. character_name)

    if not ok or type(data) ~= "table" then
        if Loci and Loci.Log then
            Loci.Log.error("[CharacterFactory] Falha ao carregar personagem '" .. tostring(character_name) .. "': " .. tostring(data))
        end
        return nil
    end

    character_cache[character_name] = data
    return data
end

-- Carregar arquivo de habilidade via require
function CharacterFactory.load_skill(skill_name)
    if skill_cache[skill_name] then
        return skill_cache[skill_name]
    end

    local ok, data = pcall(require, "data.skills." .. skill_name)

    if not ok or type(data) ~= "table" then
        if Loci and Loci.Log then
            Loci.Log.error("[CharacterFactory] Falha ao carregar habilidade '" .. tostring(skill_name) .. "': " .. tostring(data))
        end
        return nil
    end

    skill_cache[skill_name] = data
    return data
end

-- Monta a propriedade `skill_ranges` ("slash=16:7,fireball=64:9"): alcance e raio da AoE
-- (em unidades do mundo) de cada habilidade que tem alcance. Habilidades com hitbox em
-- leque publicam um terceiro campo opcional com o semi-ângulo do cone em graus
-- ("fury_reward=24:9:60"). É assim que o cliente conhece os valores autoritativos sem
-- precisar dos arquivos do servidor (indicador de mira e VFX).
-- Habilidades sem alcance (ex.: shield) ou inexistentes são omitidas.
function CharacterFactory.build_skill_ranges(skill_names)
    local parts = {}
    for _, skill_name in ipairs(skill_names or {}) do
        local skill = CharacterFactory.load_skill(skill_name)
        if skill and type(skill.range) == "number" and type(skill.aoe_radius) == "number" then
            local entry = string.format("%s=%g:%g", skill_name, skill.range, skill.aoe_radius)
            if type(skill.cone_half_angle_deg) == "number" then
                entry = entry .. string.format(":%g", skill.cone_half_angle_deg)
            end
            table.insert(parts, entry)
        end
    end
    return table.concat(parts, ",")
end

-- Instancia os atributos e habilidades do personagem em uma entidade
function CharacterFactory.create_character(entity_id, character_name)
    character_name = character_name or "default"
    local char_data = CharacterFactory.load_character(character_name)

    if not char_data then
        if Loci and Loci.Log then
            Loci.Log.warn("[CharacterFactory] Personagem '" .. character_name .. "' não encontrado, usando fallback 'default'")
        end
        char_data = CharacterFactory.load_character("default")
    end

    if not char_data then
        if Loci and Loci.Log then
            Loci.Log.error("[CharacterFactory] Não foi possível instanciar nenhum personagem para " .. tostring(entity_id))
        end
        return false
    end

    local attrs = char_data.attributes or {}
    local max_hp = attrs.max_hp or 5000
    local phys_def = attrs.phys_def or 100
    local mag_def = attrs.mag_def or 50
    local mana = attrs.mana or 100
    local max_mana = attrs.max_mana or mana
    local move_speed = attrs.move_speed or 2.0
    local raw_size_scale = tonumber(attrs.size_scale or char_data.size_scale)
    local size_scale = (raw_size_scale and raw_size_scale > 0) and raw_size_scale or 1.0
    local raw_collider_radius = tonumber(attrs.collider_radius or char_data.collider_radius)
    local default_collider_radius = (ArenaBounds and ArenaBounds.PLAYER_COLLIDER_RADIUS) or 2.0
    local collider_radius = (raw_collider_radius and raw_collider_radius > 0) and raw_collider_radius or default_collider_radius
    local raw_body_radius = tonumber(attrs.body_radius or char_data.body_radius)
    local default_body_radius = (ArenaBounds and ArenaBounds.DEFAULT_BODY_RADIUS) or 3.25
    local body_radius = (raw_body_radius and raw_body_radius > 0) and raw_body_radius or default_body_radius

    -- 1. Inicializa atributos base no CombatSystem
    CombatSystem.init_entity(entity_id, max_hp, phys_def, mag_def)

    -- 1.1. Aplica raio físico autoritativo na engine (loci2d >= v0.6.5-rev.7)
    if Loci and Loci.Commands and type(Loci.Commands.set_collider_radius) == "function" then
        Loci.Commands.set_collider_radius(entity_id, collider_radius)
    end
    if ArenaBounds and type(ArenaBounds.register_collider_radius) == "function" then
        ArenaBounds.register_collider_radius(collider_radius)
    end

    -- 2. Define propriedades de controle e gameplay
    Loci.Commands.set_property(entity_id, "character_name", string.lower(char_data.name or character_name))
    Loci.Commands.set_property(entity_id, "role", char_data.role or "fighter")
    Loci.Commands.set_property(entity_id, "size_scale", tostring(size_scale))
    Loci.Commands.set_property(entity_id, "collider_radius", tostring(collider_radius))
    Loci.Commands.set_property(entity_id, "body_radius", tostring(body_radius))
    CombatSystem.write_mana(entity_id, mana, current_tick)
    Loci.Commands.set_property(entity_id, "max_mana", tostring(max_mana))
    Loci.Commands.set_property(entity_id, "move_speed", tostring(move_speed))
    Loci.Commands.set_property(entity_id, "hp_regen", tostring(attrs.hp_regen or 10))
    Loci.Commands.set_property(entity_id, "mana_regen", tostring(attrs.mana_regen or 5))
    Loci.Commands.set_property(entity_id, "stunned_until", "0")
    Loci.Commands.set_property(entity_id, "disarmed_until", "0")
    Loci.Commands.set_property(entity_id, "paralyzed_until", "0")
    DashSystem.cancel_dash(entity_id)
    Loci.Commands.set_property(entity_id, "casting_until", "0")
    CombatSystem.clear_slow(entity_id, current_tick)
    CombatSystem.clear_shield(entity_id, current_tick)
    Loci.Commands.set_property(entity_id, "speed_boost_until", "0")
    Loci.Commands.set_property(entity_id, "speed_boost_mult", "1")
    Loci.Commands.set_property(entity_id, "mag_def_bonus", "0")
    Loci.Commands.set_property(entity_id, "mag_def_bonus_until", "0")
    Loci.Commands.set_property(entity_id, "fragile", "0")
    Loci.Commands.set_property(entity_id, "fragile_until", "0")
    CombatSystem.set_fury_state(entity_id, false, 0, current_tick)
    CombatSystem.set_invulnerable(entity_id, 0, current_tick)

    -- 3. Lista de habilidades
    local skills_list = char_data.skills or {}
    Loci.Commands.set_property(entity_id, "skills_list", table.concat(skills_list, ","))
    Loci.Commands.set_property(entity_id, "skill_ranges", CharacterFactory.build_skill_ranges(skills_list))

    -- 4. Inicializa tabela de cooldowns local
    entity_cooldowns[entity_id] = {}

    if Loci and Loci.Log then
        local display_name = string.lower(char_data.name or character_name)
        Loci.Log.info(string.format("[CharacterFactory] Entidade %s configurada como '%s' (HP: %d, Mana: %d)",
            tostring(entity_id), display_name, math.floor(max_hp), math.floor(mana)))
    end

    -- Registrar como entidade ativa para regeneração
    local found = false
    for _, id in ipairs(active_entities) do
        if id == entity_id then found = true; break end
    end
    if not found then table.insert(active_entities, entity_id) end

    return true
end

-- Limpa estado da entidade ao sair
function CharacterFactory.on_entity_remove(entity_id)
    DashSystem.interrupt_landing(entity_id)
    entity_cooldowns[entity_id] = nil
    CombatSystem.clear_slow(entity_id)
    if CombatSystem.clear_pending_hp then
        CombatSystem.clear_pending_hp(entity_id)
    end
    if CombatSystem.clear_pending_mana then
        CombatSystem.clear_pending_mana(entity_id)
    end
    if CombatSystem.clear_pending_shield then
        CombatSystem.clear_pending_shield(entity_id)
    end
    
    for i = #active_entities, 1, -1 do
        if active_entities[i] == entity_id then
            table.remove(active_entities, i)
            break
        end
    end
end

-- Hook chamado quando uma entidade morre para processar limpeza e passivas
function CharacterFactory.on_entity_die(dead_entity_id)
    CombatSystem.clear_slow(dead_entity_id, current_tick)
    local dead_team = Loci.get_entity_property(dead_entity_id, "team")
    
    for i = 1, #active_entities do
        local entity_id = active_entities[i]
        local is_dead = Loci.get_entity_property(entity_id, "is_dead") == "true"
            or (RespawnSystem and RespawnSystem.is_dead and RespawnSystem.is_dead(entity_id))
        
        if not is_dead and entity_id ~= dead_entity_id then
            local team = Loci.get_entity_property(entity_id, "team")
            local char_name = Loci.get_entity_property(entity_id, "character_name")
            
            -- Passiva da Arya: Protetora Tática / Adrenalina
            if string.lower(char_name or "") == "arya" and team ~= nil and dead_team ~= nil and tostring(team) == tostring(dead_team) then
                -- Luto de 3s: paralisia + invulnerabilidade total (90 ticks a 30Hz).
                -- Uma nova baixa aliada reinicia o luto e renova a janela da Fúria.
                local grief_end = current_tick + CombatSystem.CONST.FURY_GRIEF_TICKS
                Loci.Commands.set_property(entity_id, "paralyzed_until", tostring(grief_end))
                CombatSystem.set_invulnerable(entity_id, grief_end, current_tick)
                DashSystem.cancel_dash(entity_id)
                -- Ativa a Fúria
                CombatSystem.set_fury_state(entity_id, true,
                    current_tick + CombatSystem.CONST.FURY_GRIEF_TICKS + CombatSystem.CONST.FURY_DURATION_TICKS,
                    current_tick)
                if Loci and Loci.Log then
                    Loci.Log.info("[Arya] Aliado morreu! " .. tostring(entity_id) .. " em choque térmico/emocional por 3s. Fúria ativada.")
                end
            end
        end
    end
end

-- Valida se a entidade possui a habilidade
function CharacterFactory.has_skill(entity_id, skill_name)
    local list_str = Loci.get_entity_property(entity_id, "skills_list")
    if not list_str or list_str == "" then return false end
    for skill in string.gmatch(list_str, "[^,]+") do
        if skill == skill_name then
            return true
        end
    end
    return false
end

-- Retorna a habilidade equipada pelo slot/índice (1-based)
function CharacterFactory.get_skill_by_slot(entity_id, slot_index)
    local list_str = Loci.get_entity_property(entity_id, "skills_list")
    if not list_str or list_str == "" then return nil end
    local idx = 1
    for skill in string.gmatch(list_str, "[^,]+") do
        if idx == slot_index then
            return skill
        end
        idx = idx + 1
    end
    return nil
end

-- Verifica se pode executar a habilidade (vida, mana, cooldown)
function CharacterFactory.can_cast(entity_id, skill_data)
    if (RespawnSystem and RespawnSystem.is_dead and RespawnSystem.is_dead(entity_id))
        or Loci.get_entity_property(entity_id, "is_dead") == "true"
        or CombatSystem.get_effective_hp(entity_id, current_tick) <= 0 then
        return false, "Entity is dead"
    end

    local mana = CombatSystem.get_effective_mana(entity_id, current_tick)
    if skill_data.mana_cost and mana < skill_data.mana_cost then
        return false, "Insufficient mana"
    end

    local cooldowns = entity_cooldowns[entity_id]
    if cooldowns and cooldowns[skill_data.id] then
        if current_tick < cooldowns[skill_data.id] then
            return false, "Skill is on cooldown"
        end
    end

    return true
end

-- Consome mana da entidade
function CharacterFactory.consume_mana(entity_id, amount)
    local mana = CombatSystem.get_effective_mana(entity_id, current_tick)
    mana = math.max(0, mana - amount)
    CombatSystem.write_mana(entity_id, mana, current_tick)
end

-- Registra cooldown
function CharacterFactory.trigger_cooldown(entity_id, skill_id, cooldown_ticks)
    if not entity_cooldowns[entity_id] then
        entity_cooldowns[entity_id] = {}
    end
    entity_cooldowns[entity_id][skill_id] = current_tick + (cooldown_ticks or 0)
end

-- Executa a habilidade
function CharacterFactory.execute_skill(entity_id, skill_name, aim_x, aim_y, opts)
    local skill_data = CharacterFactory.load_skill(skill_name)
    if not skill_data then
        return false, "Skill '" .. tostring(skill_name) .. "' not found"
    end

    if not CharacterFactory.has_skill(entity_id, skill_name) then
        return false, "Entity does not possess skill '" .. tostring(skill_name) .. "'"
    end

    local can_cast, reason = CharacterFactory.can_cast(entity_id, skill_data)
    if not can_cast then
        return false, reason
    end

    if skill_data.on_execute then
        local ok, err = skill_data.on_execute(entity_id, aim_x, aim_y, skill_data, opts)
        if not ok then
            return false, err or "Failed to execute skill"
        end
    end

    if skill_data.mana_cost and skill_data.mana_cost > 0 then
        CharacterFactory.consume_mana(entity_id, skill_data.mana_cost)
    end

    if skill_data.cooldown and skill_data.cooldown > 0 then
        CharacterFactory.trigger_cooldown(entity_id, skill_data.id, skill_data.cooldown)
    end

    -- Cast lock autoritativo: durante `casting_until` o jogador fica enraizado
    -- (ver main.lua on_move_intent/on_tick). Habilidades de mobilidade como
    -- whirlwind_dash não definem cast_lock_ticks e seguem via dashing_until.
    local cast_lock_ticks = tonumber(skill_data.cast_lock_ticks) or 0
    if cast_lock_ticks > 0 then
        -- Mantém o maior casting_until ativo: cooldowns são por habilidade e uma
        -- skill de lock curto não pode encurtar o lock de uma conjuração anterior.
        local existing_until = tonumber(Loci.get_entity_property(entity_id, "casting_until")) or 0
        local new_until = math.max(existing_until, current_tick + cast_lock_ticks)
        Loci.Commands.set_property(entity_id, "casting_until", tostring(new_until))
        -- Um golpe com cast lock encerra o dash por completo: zerar só a
        -- velocidade deixaria dashing_until ativo e o jogador congelado até
        -- o fim do dash sem impulso físico.
        DashSystem.cancel_dash(entity_id)
    end

    return true
end

-- Limpar cache
function CharacterFactory.clear_cache()
    character_cache = {}
    skill_cache = {}
end

return CharacterFactory
