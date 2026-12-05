-- Paleta do mapa "Mata-mata da Ayra" (mesmas cores do gerador gerar_mata_mata.py).
-- Todo efeito do mapa usa só estas cores, para combinar com a arte em pixel.

local function hex(h)
    return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 }
end

return {
    OUT = hex("030204"),  -- contorno
    SW = hex("fdfeff"),   -- branco (tingido na hora de desenhar)
    SL1 = hex("8fa4ab"), SM = hex("5d6f86"), SD = hex("3d4a5c"),            -- pedra
    P1 = hex("47284d"),                                                      -- névoa do abismo
    O1 = hex("f1991a"), O2 = hex("da7f15"), K1 = hex("fddabd"), S1 = hex("e6c875"), -- fogo e luz
    G1 = hex("86b06a"), G2 = hex("5a8f5e"), G3 = hex("3f7356"), G4 = hex("2f5a4a"), -- folhas
    D1 = hex("c19566"), D2 = hex("9c6e48"), D3 = hex("7a5238"), D4 = hex("5a3b2e"), -- madeira e terra
    SAND = hex("d9c08e"),
    CY = hex("3fe0f0"), SPARK = hex("5cc3c4"),                               -- runas e faíscas
    RED = hex("c8372d"), HOT = hex("ff5a36"),                                -- perigo
}
