-- Offline test of the whole mod against a fake game: lua tests/run.lua <repo root>
-- Reads your real save (read-only) but forgets the test room's progress in memory, so it works at
-- any point in a playthrough. Puts Lily in Twin Spires 14 and checks the arrow, instant pickup
-- detection and the map dots.
local repo = arg and arg[1] or "."
local stdout_print = print   -- the mock replaces print; keep the real one for results
package.path = repo .. "/tests/?.lua;" .. package.path
local Mock = require("mock_ue4ss")
local obj = Mock.obj

local DATA = dofile(repo .. "/Mods/EnderLiliesCompass/data/rooms.lua")
local ROOM = "map_fort_14"      -- 4 completion items spread across the room
local r = DATA.rooms[ROOM]

-- the mod loads save.lua with dofile: hand it a save where the test room is visited but untouched
local real_dofile = dofile
dofile = function(path)
    local m = real_dofile(path)
    if path:find("save%.lua$") then
        local poll = m.poll
        m.poll = function()
            local d = poll()
            if d then d.cleared[ROOM] = nil; d.opened[ROOM] = true end
            return d
        end
    end
    return m
end

-- actors of the room, with their level instance as outer chain
local level = obj({name = "PersistentLevel", outer = obj({name = r.level .. "_GAMEPLAY"})})
-- MODE picks how the fake game reports a pickup: IsCleared, interactable off, destroyed, or only the room count
local MODE = MODE or "IsCleared"
local actors, cleared, room_count = {}, {}, 10
local function actor(name, y, z)
    local a = obj({name = name, outer = level, loc = {X = 0, Y = y, Z = z}})
    a.K2_GetActorLocation = function() return a.loc end
    a.ClearableComponent = {
        IsClearStatusChecked = function() return true end,
        IsCleared = function() return MODE == "IsCleared" and cleared[name] == true end,
    }
    a.IsInteractableActive = function() return not (MODE == "interactable" and cleared[name]) end
    a.bHidden = false
    actors[#actors + 1] = a
    return a
end
for _, it in ipairs(r.items) do actor(it.a, it.y, it.z) end
for i, ex in ipairs(r.exits) do actor(ex.a, -4000 + i * 3000, 0) end
local other = obj({name = "PersistentLevel", outer = obj({name = "Forest_10_GAMEPLAY"})})
actors[#actors + 1] = obj({name = "BP_SCR_LV1M_2120_2", outer = other})   -- same name, other room: must be ignored

local pawn = obj({name = "Lily"}); pawn.loc = {X = 0, Y = 6000, Z = -4900}
pawn.K2_GetActorLocation = function() return pawn.loc end
local pc = obj({name = "PC", Pawn = pawn})
local engine = obj({name = "Engine"})
engine.GameViewport = {GameInstance = {LocalPlayers = {{PlayerController = pc}}}}
local manager = obj({name = "ClearedObjectManagerComponent"})
manager.GetGameMapCompletionActorCount = function() return room_count end
_G.FName = function(s) return s end
local loader = obj({name = "WorldLoaderSubsystem"})
loader.GetCurrentGameMapID = function() return {ToString = function() return ROOM end} end

-- the real gameplay HUD: root is an InvalidationBox, the full-screen canvas is PlayerUIContainer
local container = Mock.widget("CanvasPanel")
local hud = obj({name = "WBP_PlayerUI_C", class = "WBP_PlayerUI_C", PlayerUIContainer = container,
                 WidgetTree = {RootWidget = Mock.widget("InvalidationBox")}})
hud.IsInViewport = function() return true end
-- decoys the old heuristic latched onto
local splash = obj({name = "WBP_SplashScreens_C", class = "WBP_SplashScreens_C", WidgetTree = {RootWidget = Mock.widget("CanvasPanel")}})
splash.IsInViewport = function() return true end
local map_root = Mock.widget("CanvasPanel")
local map = obj({name = "MapLayout_Widget_C", class = "MapLayout_Widget_C", WidgetTree = {RootWidget = map_root},
                 full = "MapLayout_Widget_C /Engine/Transient.GameEngine.MainMenu.MapLayout"})
map.IsVisible = function() return true end

local scene = {
    first = {Engine = engine, WorldLoaderSubsystem = loader, ClearedObjectManagerComponent = manager},
    all = {Actor = actors, UserWidget = {splash, hud}, WBP_PlayerUI_C = {hud}, MapLayout_Widget_C = {map}},
    project = function(l) return 1720 + (l.Y - pawn.loc.Y) * 0.25, 720 - (l.Z - pawn.loc.Z) * 0.25 end,
}
Mock.install(scene)
dofile(repo .. "/Mods/EnderLiliesCompass/scripts/main.lua")

local function find_text(pred)
    for _, w in ipairs(Mock.widgets) do if w.class == "TextBlock" and w.text and pred(w.text) then return w end end
end
local function check(cond, msg) stdout_print((cond and "PASS  " or "FAIL  ") .. msg); if not cond then FAILED = true end end

Mock.tick(80)
local label = find_text(function(t) return t:find("·") and t:find("m$") end)
local status = find_text(function(t) return t:find("/" .. DATA.total, 1, true) end)
stdout_print("status: " .. tostring(status and status.text))
stdout_print("arrow label: " .. tostring(label and label.text))

-- which item is the save still missing here?
local missing_before = {}
for _, it in ipairs(r.items) do missing_before[#missing_before + 1] = it.a end

-- pick up whatever the arrow points at, then the arrow must move on without a save write
local first = label and label.text
local target_actor
for _, it in ipairs(r.items) do if first and first:find(it.n, 1, true) then target_actor = it.a end end
if target_actor then
    cleared[target_actor] = true
    room_count = room_count + 1
    for _, a in ipairs(actors) do
        if a.name == target_actor then
            if MODE == "destroyed" then a.destroyed = true end
            pawn.loc = {X = 0, Y = a.loc.Y + 20, Z = a.loc.Z}   -- Lily stands on the item she picks up
        end
    end
end
Mock.tick(10)
local after = find_text(function(t) return t:find("·") and (t:find("m$") or t:find("Exit")) end)

print = stdout_print
for _, l in ipairs(Mock.logs) do print("log: " .. l:gsub("\n", "")) end
local dots = 0
for _, w in ipairs(Mock.widgets) do if w.class == "Image" and w.tex and w.tex.name:find("dot") and w.vis == 3 then dots = dots + 1 end end
local arrow
for _, w in ipairs(Mock.widgets) do if w.class == "Image" and w.tex and w.tex.name:find("arrow") then arrow = w end end
print("after pickup: " .. tostring(after and after.text))
check(status ~= nil, "status line shown")
check(label ~= nil, "arrow label shown")
check(arrow and arrow.vis == 3, "arrow visible")
check(after and after.text ~= first, "[" .. MODE .. "] arrow moved on after pickup (no save write needed)")
Mock.tick(20)   -- the status line refreshes every 10 ticks
local status_after = find_text(function(t) return t:find("/" .. DATA.total, 1, true) end)
local got = status_after and tonumber(status_after.text:match("(%d+)/" .. DATA.total))
check(got and dots == DATA.total - got, "one map dot per missing item: " .. dots .. " dots, " .. tostring(got and DATA.total - got) .. " missing")
local picks = 0
for _, l in ipairs(Mock.logs) do if l:find("picked up", 1, true) then picks = picks + 1 end end
check(picks == 1, "exactly one item marked for one pickup (got " .. picks .. ")")
check(arrow and arrow.slot and #container.children > 0 and container.children[1].children[1] == arrow, "arrow lives in WBP_PlayerUI.PlayerUIContainer")
if FAILED then os.exit(1) end
