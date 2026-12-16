-- Mapeamento de animações e skills para Cleric
-- Usado pelo motor genérico sprite_anim.lua

return {
    character = "cleric",
    states = {
        idle = "Rotacao",
        walk = "andando",
        run = "correndo",
        death = "morte",
    },
    skills = {
        smite = "Habilidade_1",             -- Habilidade 1: Disparo sagrado básico
        healing_light = "Habilidade_2",     -- Habilidade 2: Cura direcionada
        sacred_ground = "Habilidade_3",     -- Habilidade 3: Zona sagrada de regeneração
        divine_resurgence = "Habilidade_4", -- Habilidade 4: Ultimate de cura em área
        -- Fallback por slot numérico (1 a 4)
        [1] = "Habilidade_1",
        [2] = "Habilidade_2",
        [3] = "Habilidade_3",
        [4] = "Habilidade_4",
    },
    asset_scale = 0.70,
    fps = 11,
}
