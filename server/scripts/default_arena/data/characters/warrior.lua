-- Warrior Character Data
-- Foco em alta resistência física e combate corpo-a-corpo (Tank do roster 3v3)

return {
    name = "Warrior",
    role = "tank",
    attributes = {
        max_hp = 6000,
        hp = 6000,
        phys_def = 120,   -- ~54.5% mitigação física
        mag_def = 60,     -- ~37.5% mitigação mágica
        mana = 100,
        max_mana = 100,
        move_speed = 1.9,
        hp_regen = 15,
        mana_regen = 5,
        size_scale = 1.2,      -- +20% tamanho visual de gameplay (Tank)
        collider_radius = 2.4, -- +20% raio do colisor físico (padrão 2.0)
        body_radius = 3.9,     -- +20% raio de bodyblock jogador x jogador (padrão 3.25)
    },
    tags = { "MELEE", "TANK" },
    skills = {
        "heavy_strike",     -- Habilidade 1: Ataque Básico pesado (Tank)
        "shield_bash",      -- Habilidade 2: Avanço com Stun frontal
        "shield",           -- Habilidade 3: Escudo de absorção (auto-buff)
        "earthquake_slam"   -- Habilidade 4: Ultimate de impacto em área
    }
}
