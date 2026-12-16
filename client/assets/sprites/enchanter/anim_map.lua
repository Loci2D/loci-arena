-- Mapeamento de animações e skills para Enchanter
-- Usado pelo motor genérico sprite_anim.lua

return {
    character = "enchanter",
    states = {
        idle = "Rotacao",
        walk = "andando",
        run = "correndo",
        death = "morte",
    },
    skills = {
        kinetic_pulse = "Habilidade_1",     -- Habilidade 1: Pulso cinético básico
        aegis_barrier = "Habilidade_2",     -- Habilidade 2: Escudo em aliado
        gravity_surge = "Habilidade_3",     -- Habilidade 3: Vórtice gravitacional (CC)
        bastion_overload = "Habilidade_4",  -- Habilidade 4: Ultimate de cúpula
        -- Fallback por slot numérico (1 a 4)
        [1] = "Habilidade_1",
        [2] = "Habilidade_2",
        [3] = "Habilidade_3",
        [4] = "Habilidade_4",
    },
    asset_scale = 0.67,
    fps = 11,
}
