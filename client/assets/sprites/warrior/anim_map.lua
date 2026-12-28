-- Mapeamento de animações e skills para Warrior
-- Usado pelo motor genérico sprite_anim.lua

return {
    character = "warrior",
    states = {
        idle = "Rotacao",
        walk = "andando",
        run = "correndo",
        death = "morte",
    },
    skills = {
        heavy_strike = "Habilidade_1",      -- Habilidade 1: Ataque Básico pesado
        shield_bash = "Habilidade_2",       -- Habilidade 2: Avanço com Stun
        shield = "Habilidade_3",            -- Habilidade 3: Escudo de absorção
        earthquake_slam = "Habilidade_4",   -- Habilidade 4: Ultimate de impacto em área
        -- Fallback por slot numérico (1 a 4)
        [1] = "Habilidade_1",
        [2] = "Habilidade_2",
        [3] = "Habilidade_3",
        [4] = "Habilidade_4",
    },
    asset_scale = 0.68,
    fps = 11,
}
