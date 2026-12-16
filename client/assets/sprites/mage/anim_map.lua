-- Mapeamento de animações e skills para Mage
-- Usado pelo motor genérico sprite_anim.lua

return {
    character = "mage",
    states = {
        idle = "Rotacao",
        walk = "andando",
        run = "correndo",
        death = "morte",
    },
    skills = {
        magic_missile = "Habilidade_1", -- Habilidade 1: Disparo arcano
        fireball = "Habilidade_2",      -- Habilidade 2: Projétil explosivo
        frost_nova = "Habilidade_3",    -- Habilidade 3: Onda congelante 360º
        meteor_strike = "Habilidade_4",  -- Habilidade 4: Ultimate meteoro
        -- Fallback por slot numérico (1 a 4)
        [1] = "Habilidade_1",
        [2] = "Habilidade_2",
        [3] = "Habilidade_3",
        [4] = "Habilidade_4",
    },
    asset_scale = 0.70,
    fps = 11,
}
