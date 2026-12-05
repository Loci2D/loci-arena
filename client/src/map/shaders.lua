-- Shaders dos efeitos do mapa. Trabalham em pixels inteiros do mapa (1 px do mapa = 2 px na tela),
-- usam só cores da paleta e pontilhado Bayer 2x2 (o mesmo do gerador) nas transições.
-- Se a placa de vídeo não compilar algum, o efeito fica desligado e o mapa aparece sem ele.

local Shaders = {}

local GLSL_COMMON = [==[
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
    vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
// Bayer 2x2 igual ao do gerador do mapa: [[0,2],[3,1]][y%2][x%2], normalizado
float bayer2(vec2 px) {
    vec2 m = mod(px, 2.0);
    float v = (m.y < 1.0) ? ((m.x < 1.0) ? 0.0 : 2.0) : ((m.x < 1.0) ? 3.0 : 1.0);
    return v / 4.0;
}
]==]

-- Abismo: aplicado sobre void.png (R = profundidade, G = distância da borda, A = máscara)
local VOID_SRC = GLSL_COMMON .. [==[
extern number time;
extern vec2 mapSize;
extern vec3 cFog;
extern vec3 cDeep;
extern vec3 cSpark;
extern vec3 cSpark2;
vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    vec2 px = floor(tc * mapSize);
    vec4 v = Texel(tex, (px + 0.5) / mapSize);
    if (v.a < 0.5) discard;
    float depth = v.r;
    float edge = v.g;
    float b = bayer2(px) - 0.375;
    vec4 outc = vec4(0.0);

    // 1. escuridão do fundo que "puxa" para baixo e pulsa devagar
    float pulse = 0.5 + 0.5 * sin(time * 0.55 - depth * 7.0);
    float dark = smoothstep(0.30, 1.0, depth) * (0.75 + 0.35 * pulse) + b * 0.18;
    if (dark > 0.62) outc = vec4(cDeep, 0.55);
    else if (dark > 0.42) outc = vec4(cDeep, 0.30);
    else if (dark > 0.26) outc = vec4(cDeep, 0.14);

    // 2. névoa em duas camadas derivando em sentidos opostos (parallax lento)
    float n1 = vnoise(px / vec2(52.0, 20.0) + vec2(time * 0.045, time * 0.012));
    float n2 = vnoise(px / vec2(26.0, 10.0) + vec2(-time * 0.08, time * 0.02) + 13.7);
    float fog = n1 * 0.62 + n2 * 0.38 - depth * 0.30 + b * 0.10;
    if (fog > 0.60) outc = vec4(cFog, 0.70);
    else if (fog > 0.53) outc = vec4(cFog, 0.38);

    // 3. faíscas afundando: uma por célula 18x18, descendo e sumindo
    vec2 cell = floor(px / 18.0);
    float h = hash(cell + 3.1);
    if (h > 0.55) {
        float speed = 0.06 + 0.05 * hash(cell + 9.7);
        float life = fract(h * 7.0 + time * speed);
        vec2 p0 = cell * 18.0 + vec2(floor(hash(cell + 1.7) * 16.0) + 1.0, floor(life * 17.0));
        if (px.x == p0.x && px.y == p0.y && life < 0.85) {
            outc = vec4(h > 0.8 ? cSpark2 : cSpark, 0.9 - life);
        }
    }

    // 4. beirada: faixa escura logo abaixo do platô (sensação de queda)
    if (edge < 0.05 + b * 0.04) outc = vec4(cDeep, max(outc.a, 0.45));
    return outc * color;
}
]==]

-- Ilhas: sobem e descem 3 px em ~12 s, com deriva lateral de 2 px em ~27 s (sempre em px inteiros)
local ISLAND_SRC = [==[
extern number time;
extern number phase;
#ifdef VERTEX
vec4 position(mat4 transform_projection, vec4 vertex_position) {
    float bob = floor(sin(time * 0.5 + phase) * 3.0 + 0.5);
    float drift = floor(sin(time * 0.23 + phase * 1.7) * 2.0 + 0.5);
    vertex_position.xy += vec2(drift, bob);
    return transform_projection * vertex_position;
}
#endif
#ifdef PIXEL
vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    return Texel(tex, tc) * color;
}
#endif
]==]

-- Luz dos lampiões (desenhada com blend aditivo sobre um quad de 2*radius px do mapa)
local LIGHT_SRC = GLSL_COMMON .. [==[
extern number time;
extern number phase;
extern number radius;
extern vec3 cLight;
vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    vec2 p = floor((tc - 0.5) * radius * 2.0);
    vec2 q = vec2(p.x, p.y * 1.45);                 // poça achatada (chão em perspectiva)
    float fl = 1.0 + 0.05 * sin(time * 9.0 + phase) + 0.035 * sin(time * 15.7 + phase * 2.3)
             + 0.06 * (hash(vec2(floor(time * 7.0), phase)) - 0.5);
    float r = length(q) / (radius * fl) + (bayer2(p) - 0.375) * 0.09;
    float a = 0.0;
    if (r < 0.16) a = 0.38;
    else if (r < 0.36) a = 0.23;
    else if (r < 0.62) a = 0.12;
    else if (r < 0.95) a = 0.055;
    return vec4(cLight * a, 1.0) * color;
}
]==]

-- Moitas: deslocamento horizontal em px inteiros em volta de quem passa
local BUSH_SRC = [==[
extern number time;
extern vec2 mapSize;
extern vec4 pushers[8];   // x, y (px do mapa), força 0..1, semente
extern vec3 me;           // x, y (px do mapa), 1 = jogador local dentro da moita
vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    vec2 px = floor(tc * mapSize);
    float dx = 0.0;
    for (int i = 0; i < 8; i++) {
        vec4 pu = pushers[i];
        if (pu.z > 0.0) {
            vec2 d = px - pu.xy;
            d.y *= 1.4;
            float dist = length(d);
            float fall = pu.z * max(0.0, 1.0 - dist / 28.0);
            dx += fall * (sin(time * 15.0 - dist * 0.35 + pu.w) * 2.0 + sign(d.x) * 1.5);
        }
    }
    vec2 off = vec2(floor(dx + 0.5), 0.0);
    vec4 c = Texel(tex, (px - off + 0.5) / mapSize);
    if (me.z > 0.5 && c.a > 0.0) {
        vec2 d = px - me.xy + vec2(0.0, 18.0);
        d.y *= 0.8;
        if (length(d) < 20.0) {
            vec2 m = mod(px, 2.0);
            c.a = (m.x == m.y) ? 0.65 : 0.40;   // pontilhado em vez de transparência lisa
        }
    }
    return c * color;
}
]==]

-- Copas: cada linha da copa desliza em px inteiros; a ponta mexe mais que a base.
local TREE_SRC = GLSL_COMMON .. [==[
extern number time;
extern vec2 mapSize;
extern vec4 box;      // x, y, w, h da copa (px do mapa)
extern number gust;   // 0..1 força da rajada nesta árvore
extern number phase;
extern vec3 cHi;
vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    vec2 px = floor(tc * mapSize);
    float v = clamp((px.y - box.y) / box.w, 0.0, 1.0);      // 0 = ponta, 1 = base da copa
    float bend = pow(1.0 - v, 1.5);
    float wave = sin(time * 2.6 + phase - px.y * 0.09);
    float dx = gust * bend * (1.3 + 1.1 * wave);              // vento vem da esquerda
    vec4 c = Texel(tex, (px - vec2(floor(dx + 0.5), 0.0) + 0.5) / mapSize);
    // folhas que viram com o vento: brilho de 1 px que pisca durante a rajada
    if (c.a > 0.0 && gust > 0.15 && dot(c.rgb, vec3(0.33)) > 0.12) {
        float h = hash(px + floor(time * 7.0) * vec2(3.1, 1.7));
        if (h > 1.0 - 0.035 * gust) c.rgb = cHi;
    }
    return c * color;
}
]==]

local SOURCES = {
    void = VOID_SRC, island = ISLAND_SRC, light = LIGHT_SRC, bush = BUSH_SRC, tree = TREE_SRC,
}

--- Compila todos; devolve { void, island, light, bush, tree } (nil nos que falharam).
function Shaders.load()
    local out = {}
    for name, src in pairs(SOURCES) do
        local ok, sh = pcall(love.graphics.newShader, src)
        if ok then
            out[name] = sh
        else
            print("[Mapa] shader " .. name .. " desligado: " .. tostring(sh))
        end
    end
    return out
end

--- Envia um valor ao shader, se ele existir (uniform otimizado fora não é erro).
function Shaders.send(sh, name, ...)
    if sh then pcall(sh.send, sh, name, ...) end
end

return Shaders
