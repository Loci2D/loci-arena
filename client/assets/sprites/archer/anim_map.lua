-- Mapeamento de animações e skills para Archer
-- Usado pelo motor genérico sprite_anim.lua

return {
    character = "archer",
    states = {
        idle = "Rotacao",
        walk = "andando",
        run = "correndo",
        death = "morte",
    },
    skills = {
        quick_shot = "Habilidade_1",      -- Habilidade 1: Flecha rápida
        piercing_arrow = "Habilidade_2",  -- Habilidade 2: Flecha Perfurante
        tactical_roll = "Habilidade_3",   -- Habilidade 3: Rolamento Tático
        arrow_rain = "Habilidade_4",      -- Habilidade 4: Ultimate chuva de flechas
        -- Fallback por slot numérico (1 a 4)
        [1] = "Habilidade_1",
        [2] = "Habilidade_2",
        [3] = "Habilidade_3",
        [4] = "Habilidade_4",
    },
    asset_scale = 0.68,
    fps = 11,
}
