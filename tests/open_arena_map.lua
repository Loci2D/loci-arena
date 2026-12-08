-- Mapa aberto 1000x1000 (sem muros nem abismo) para as suítes que simulam a arena antiga
-- [-500, +500]. Carregue com dofile antes de requerer módulos do servidor ou do cliente.
-- O mapa real ("Mata-mata da Ayra") é coberto por tests/test_arena_map.lua.
local SERVER_PATH = "./server/scripts/default_arena/?.lua;"
if not package.path:find(SERVER_PATH, 1, true) then
    package.path = SERVER_PATH .. package.path
end
local M = dofile("server/scripts/default_arena/core/arena_map.lua")
M.MIN_X, M.MAX_X, M.MIN_Y, M.MAX_Y = -500, 500, -500, 500
function M.cell_at() return M.FREE end
function M.spawn_point() return nil end -- sem teleporte para a base: os cenários posicionam os jogadores
package.loaded["core.arena_map"] = M
package.loaded["src.arena_map"] = M
return M
