-- Ender Lilies Compass: points you to every item you still need for 100%.
--   * an arrow from Lily to the nearest missing item (or the exit toward the next room with items)
--   * a dot per missing item on the game's own map screen
--   * F6 shows/hides the arrow, F7 shows/hides everything
-- Progress comes from your save (read-only) plus the game's own "is this cleared" check for the
-- room you are in, so pickups count immediately.
local source = debug.getinfo(1, "S").source:sub(2)
local root = source:match("^(.*)[/\\][Ss]cripts[/\\][^/\\]+$")
local function log(msg) print("[LiliesCompass] " .. tostring(msg) .. "\n") end
if not root then log("cannot locate the mod folder") return end

local DATA = dofile(root .. "\\data\\rooms.lua")
local save = dofile(root .. "\\scripts\\save.lua")
local St = dofile(root .. "\\scripts\\state.lua")(DATA, save, log)
local hud = dofile(root .. "\\scripts\\hud.lua")(root, DATA, St, log)
local mapdots = dofile(root .. "\\scripts\\mapdots.lua")(root, DATA, St, hud.COLORS, log)

-- A hot reload starts a new generation; the previous loop notices and stops itself.
_G.LiliesCompassGeneration = (_G.LiliesCompassGeneration or 0) + 1
local generation = _G.LiliesCompassGeneration

local show_all, show_arrow = true, true
RegisterKeyBind(Key.F6, function()
    if generation ~= _G.LiliesCompassGeneration then return end
    show_arrow = not show_arrow
    log(show_arrow and "Arrow shown" or "Arrow hidden")
end)
RegisterKeyBind(Key.F7, function()
    if generation ~= _G.LiliesCompassGeneration then return end
    show_all = not show_all
    log(show_all and "Compass shown" or "Compass hidden")
end)

local busy, failed_with = false, nil
LoopAsync(50, function()
    if generation ~= _G.LiliesCompassGeneration then
        ExecuteInGameThread(function() pcall(hud.hide_all) pcall(mapdots.hide_all) end)
        return true
    end
    if busy then return false end
    busy = true
    ExecuteInGameThread(function()
        local ok, err = pcall(function()
            St.update()
            hud.update(show_all, show_arrow)
            mapdots.update(show_all)
        end)
        if not ok then
            err = tostring(err)
            if err ~= failed_with then log("error: " .. err) failed_with = err end
            pcall(hud.hide_all)
        end
        busy = false
    end)
    return false
end)
log(string.format("loaded: %d items in %d areas. F6: arrow, F7: everything.", DATA.total, #DATA.areas))
