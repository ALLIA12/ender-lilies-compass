-- Minimal fake of the UE4SS Lua API, enough to run the mod outside the game.
-- Usage (Lua 5.4):  lua tests/run.lua   (see tests/run.lua)
local Mock = {loops = {}, keybinds = {}, logs = {}, widgets = {}}

local function obj(t)
    t = t or {}
    t.IsValid = function() return not t.destroyed end
    t.GetFName = function() return {ToString = function() return t.name or "obj" end} end
    t.GetFullName = function() return t.full or ("/Engine/Transient." .. (t.name or "obj")) end
    t.GetClass = function() return obj({name = t.class or "Object"}) end
    t.GetOuter = function() return t.outer end
    return t
end
Mock.obj = obj

local function slot()
    local s = {pos = {X = 0, Y = 0}, size = {X = 0, Y = 0}}
    for _, f in ipairs({"SetAutoSize", "SetAnchors", "SetAlignment", "SetZOrder", "SetOffsets"}) do s[f] = function() end end
    s.SetPosition = function(_, p) s.pos = p end
    s.SetSize = function(_, p) s.size = p end
    return s
end

local function widget(class)
    local w = obj({name = class, class = class, children = {}, vis = 0})
    w.AddChild = function(_, child) local s = slot(); w.children[#w.children + 1] = child; child.slot = s; return s end
    w.SetVisibility = function(_, v) w.vis = v end
    w.SetBrushFromTexture = function(_, t) w.tex = t end
    w.SetColorAndOpacity = function(_, c) w.color = c end
    w.SetRenderTransformAngle = function(_, a) w.angle = a end
    w.SetText = function(_, t) w.text = t.s end
    w.SetShadowOffset = function() end
    w.SetShadowColorAndOpacity = function() end
    w.Font = {Size = 24}
    w.IsVisible = function() return true end
    Mock.widgets[#Mock.widgets + 1] = w
    return w
end
Mock.widget = widget

function Mock.install(scene)
    _G.Key = {F6 = "F6", F7 = "F7"}
    _G.print = function(s) Mock.logs[#Mock.logs + 1] = s end
    _G.RegisterKeyBind = function(k, f) Mock.keybinds[k] = f end
    _G.LoopAsync = function(ms, f) Mock.loops[#Mock.loops + 1] = f end
    _G.ExecuteInGameThread = function(f) f() end
    _G.NotifyOnNewObject = function() end
    _G.FText = function(s) return {s = s} end
    _G.StaticConstructObject = function(class) return widget(class.name) end
    _G.StaticFindObject = function(path)
        local o = obj({name = path:match("[%.:]([^%.:]+)$")})
        o.ImportFileAsTexture2D = function(_, _, file) return obj({name = file}) end
        o.ProjectWorldLocationToWidgetPosition = function(_, _, l, out)
            out.X, out.Y = scene.project(l)
            return true
        end
        return o
    end
    _G.FindFirstOf = function(c) return scene.first[c] end
    _G.FindAllOf = function(c) return scene.all[c] end
end

function Mock.tick(n)
    for _ = 1, n or 1 do
        for _, f in ipairs(Mock.loops) do f() end
    end
end

return Mock
