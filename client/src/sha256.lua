-- SHA-256 utilitario para verificacao de integridade do Auto-Updater.
-- Prioriza love.data.hash("sha256", ...) nativo em C++ quando disponivel no Love2D,
-- mantendo implementacao pure-Lua (Lua 5.1 / LuaJIT) para testes headless e ferramentas CLI.

local Sha256 = {}

local ok_bit, bit_lib = pcall(require, "bit")
if not ok_bit then
    ok_bit, bit_lib = pcall(require, "bit32")
end

local band, bor, bxor, bnot, rshift, rrotate

if ok_bit and type(bit_lib) == "table" then
    local to_u32 = function(x) return x % 4294967296 end
    band = function(a, b) return to_u32(bit_lib.band(a, b)) end
    bor = function(a, b) return to_u32(bit_lib.bor(a, b)) end
    bxor = function(a, b) return to_u32(bit_lib.bxor(a, b)) end
    bnot = function(a) return to_u32(bit_lib.bnot(a)) end
    rshift = function(a, n) return to_u32(bit_lib.rshift(a, n)) end
    if bit_lib.ror then
        rrotate = function(a, n) return to_u32(bit_lib.ror(a, n)) end
    elseif bit_lib.rrotate then
        rrotate = function(a, n) return to_u32(bit_lib.rrotate(a, n)) end
    else
        rrotate = function(a, n)
            a = to_u32(a)
            return to_u32(bit_lib.bor(bit_lib.rshift(a, n), bit_lib.lshift(a, 32 - n)))
        end
    end
else
    -- Fallback aritmetico puro para Lua 5.1 padrao (sem modulo C bit/bit32)
    local MOD = 4294967296
    local POW2 = {}
    for i = 0, 32 do POW2[i] = 2 ^ i end

    bxor = function(a, b)
        a = a % MOD
        b = b % MOD
        local res = 0
        local bit_val = 1
        while a > 0 or b > 0 do
            local aa = a % 2
            local bb = b % 2
            if aa ~= bb then res = res + bit_val end
            a = (a - aa) / 2
            b = (b - bb) / 2
            bit_val = bit_val * 2
        end
        return res
    end

    band = function(a, b)
        a = a % MOD
        b = b % MOD
        return ((a + b) - bxor(a, b)) / 2
    end

    bnot = function(a)
        return (MOD - 1) - (a % MOD)
    end

    bor = function(a, b)
        return (MOD - 1) - band(bnot(a), bnot(b))
    end

    rshift = function(a, n)
        return math.floor((a % MOD) / POW2[n])
    end

    rrotate = function(a, n)
        a = a % MOD
        local right = math.floor(a / POW2[n])
        local left = (a % POW2[n]) * POW2[32 - n]
        return (right + left) % MOD
    end
end

local K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local function u32_to_be4(n)
    n = n % 4294967296
    local b1 = math.floor(n / 16777216) % 256
    local b2 = math.floor(n / 65536) % 256
    local b3 = math.floor(n / 256) % 256
    local b4 = n % 256
    return string.char(b1, b2, b3, b4)
end

function Sha256.pure_lua_hex(msg)
    msg = tostring(msg or "")
    local len = #msg
    local bit_len_hi = math.floor((len * 8) / 4294967296)
    local bit_len_lo = (len * 8) % 4294967296

    local pad_zeros = (56 - ((len + 1) % 64)) % 64
    local padded = msg .. "\128" .. string.rep("\0", pad_zeros) .. u32_to_be4(bit_len_hi) .. u32_to_be4(bit_len_lo)

    local h0 = 0x6a09e667
    local h1 = 0xbb67ae85
    local h2 = 0x3c6ef372
    local h3 = 0xa54ff53a
    local h4 = 0x510e527f
    local h5 = 0x9b05688c
    local h6 = 0x1f83d9ab
    local h7 = 0x5be0cd19

    local w = {}
    for chunk_start = 1, #padded, 64 do
        for i = 0, 15 do
            local off = chunk_start + i * 4
            local b1, b2, b3, b4 = padded:byte(off, off + 3)
            w[i + 1] = ((b1 * 256 + b2) * 256 + b3) * 256 + b4
        end
        for i = 17, 64 do
            local w15 = w[i - 15]
            local s0 = bxor(bxor(rrotate(w15, 7), rrotate(w15, 18)), rshift(w15, 3))
            local w2 = w[i - 2]
            local s1 = bxor(bxor(rrotate(w2, 17), rrotate(w2, 19)), rshift(w2, 10))
            w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % 4294967296
        end

        local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
        for i = 1, 64 do
            local S1 = bxor(bxor(rrotate(e, 6), rrotate(e, 11)), rrotate(e, 25))
            local ch = bxor(band(e, f), band(bnot(e), g))
            local temp1 = (h + S1 + ch + K[i] + w[i]) % 4294967296
            local S0 = bxor(bxor(rrotate(a, 2), rrotate(a, 13)), rrotate(a, 22))
            local maj = bxor(bxor(band(a, b), band(a, c)), band(b, c))
            local temp2 = (S0 + maj) % 4294967296

            h = g
            g = f
            f = e
            e = (d + temp1) % 4294967296
            d = c
            c = b
            b = a
            a = (temp1 + temp2) % 4294967296
        end

        h0 = (h0 + a) % 4294967296
        h1 = (h1 + b) % 4294967296
        h2 = (h2 + c) % 4294967296
        h3 = (h3 + d) % 4294967296
        h4 = (h4 + e) % 4294967296
        h5 = (h5 + f) % 4294967296
        h6 = (h6 + g) % 4294967296
        h7 = (h7 + h) % 4294967296
    end

    return string.format("%08x%08x%08x%08x%08x%08x%08x%08x", h0, h1, h2, h3, h4, h5, h6, h7)
end

function Sha256.hex(data)
    local str = tostring(data or "")
    if love and love.data and love.data.hash and love.data.encode then
        local ok_hash, raw = pcall(love.data.hash, "sha256", str)
        if ok_hash and type(raw) == "string" and #raw == 32 then
            local ok_enc, encoded = pcall(love.data.encode, "string", "hex", raw)
            if ok_enc and type(encoded) == "string" and #encoded == 64 then
                return string.lower(encoded)
            end
        end
    end
    return Sha256.pure_lua_hex(str)
end

function Sha256.normalize_expected(expected)
    if type(expected) ~= "string" then return nil end
    local s = expected:gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("^[sS][hH][aA]256:", "")
    s = string.lower(s)
    if #s == 64 and s:match("^[0-9a-f]+$") then
        return s
    end
    return nil
end

function Sha256.verify(data, expected_hex)
    local norm = Sha256.normalize_expected(expected_hex)
    if not norm then
        return false, nil, "Hash SHA-256 esperado ausente ou malformado"
    end
    local actual = Sha256.hex(data)
    if actual ~= norm then
        return false, actual, string.format("Falha de integridade SHA-256 (esperado %s..., obtido %s...)", norm:sub(1, 12), actual:sub(1, 12))
    end
    return true, actual, nil
end

return Sha256
