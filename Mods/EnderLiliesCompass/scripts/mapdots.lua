-- Dots on the game's own map screen, one per missing item, placed inside its room.
--
-- The map is MapLayout_Widget: a CanvasPanel whose children are the rooms, laid out in the same
-- coordinates as data/rooms.lua (rect = left, top, width, height). Our dots live in one extra
-- CanvasPanel added to that root, so the map's own panning and zoom move them for free.
return function(root, DATA, St, COLORS, log)
    local M = {}
    local valid = St.valid
    local LAYOUT_CLASS = "/Game/_Zenith/UI/Map/MapLayout/MapLayout_Widget.MapLayout_Widget_C"
    local DOT, MAX_NEW = 13, 40
    local layouts, classes, textures, skipped = {}, {}, {}, {}
    local importer
    local tick, dirty = 0, true

    local events = _G.LiliesCompassMapEvents
    if not events then
        events = {dirty = true}
        _G.LiliesCompassMapEvents = events
        pcall(NotifyOnNewObject, LAYOUT_CLASS, function() events.dirty = true end)
    end

    local function class(path)
        if not valid(classes[path]) then classes[path] = StaticFindObject(path) end
        return classes[path]
    end
    local function texture(name, ctx)
        if not valid(textures[name]) then
            if not valid(importer) then importer = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end
            textures[name] = importer:ImportFileAsTexture2D(ctx, root .. "\\assets\\" .. name .. ".png")
        end
        return textures[name]
    end

    local function attach(layout)
        local rootw = layout.WidgetTree.RootWidget
        local c = StaticConstructObject(class("/Script/UMG.CanvasPanel"), rootw)
        local slot = rootw:AddChild(c)
        slot:SetAutoSize(false)
        slot:SetAnchors({Minimum = {X = 0, Y = 0}, Maximum = {X = 0, Y = 0}})
        slot:SetAlignment({X = 0, Y = 0})
        slot:SetPosition({X = 0, Y = 0})
        slot:SetSize({X = 6400, Y = 2700})
        slot:SetZOrder(500)
        c:SetVisibility(3)
        log("map markers attached")
        return {layout = layout, canvas = c, pool = {}, stamp = nil}
    end

    local function draw(e)
        local list = {}
        for rid, r in pairs(DATA.rooms) do
            local missing = St.missing(rid)
            if #missing > 0 then
                local x, y, rw, rh = r.rect[1], r.rect[2], r.rect[3], r.rect[4]
                local b = r.bounds
                local alpha = St.visited(rid) and 1 or 0.55
                for _, it in ipairs(missing) do
                    local u = (it.y - b[1]) / math.max(1, b[3] - b[1])
                    local v = (b[4] - it.z) / math.max(1, b[4] - b[2])
                    u = math.min(0.9, math.max(0.1, u)); v = math.min(0.88, math.max(0.12, v))
                    local c = COLORS[it.k] or {1, 1, 1}
                    list[#list + 1] = {x = x + u * rw, y = y + v * rh, c = {R = c[1], G = c[2], B = c[3], A = alpha},
                                       size = rid == St.room and DOT + 5 or DOT}
                end
            end
        end
        local made = 0
        for i, m in ipairs(list) do
            local it = e.pool[i]
            if not it or not valid(it.w) then
                if made >= MAX_NEW then return false end
                local img = StaticConstructObject(class("/Script/UMG.Image"), e.canvas)
                local slot = e.canvas:AddChild(img)
                slot:SetAutoSize(false)
                slot:SetAnchors({Minimum = {X = 0, Y = 0}, Maximum = {X = 0, Y = 0}})
                slot:SetAlignment({X = 0.5, Y = 0.5})
                img:SetBrushFromTexture(texture("dot", e.layout), false)
                it = {w = img, slot = slot}
                e.pool[i] = it
                made = made + 1
            end
            if it.x ~= m.x or it.y ~= m.y then it.slot:SetPosition({X = m.x, Y = m.y}) it.x, it.y = m.x, m.y end
            if it.size ~= m.size then it.slot:SetSize({X = m.size, Y = m.size}) it.size = m.size end
            local ck = m.c.R .. m.c.G .. m.c.B .. m.c.A
            if it.ck ~= ck then it.w:SetColorAndOpacity(m.c) it.ck = ck end
            if not it.shown then it.w:SetVisibility(3) it.shown = true end
        end
        for i = #list + 1, #e.pool do
            local it = e.pool[i]
            if it.shown and valid(it.w) then it.w:SetVisibility(2) it.shown = false end
        end
        return true
    end

    function M.hide_all()
        for _, e in pairs(layouts) do
            if valid(e.canvas) then pcall(function() e.canvas:SetVisibility(2) end) end
            e.hidden = true
        end
    end

    function M.update(show_all)
        tick = tick + 1
        if events.dirty or tick % 200 == 1 then
            events.dirty = false
            for _, l in ipairs(FindAllOf("MapLayout_Widget_C") or {}) do
                local key = l:GetFullName()
                if not layouts[key] and not skipped[key] and not key:find("Default__", 1, true) then
                    local ok, e = pcall(attach, l)
                    if ok then layouts[key] = e
                    else skipped[key] = true end  -- e.g. a template copy with no widget tree: ignore it for good
                end
            end
        end
        if not St.ready() then return end
        for key, e in pairs(layouts) do
            if not (valid(e.layout) and valid(e.canvas)) then layouts[key] = nil
            elseif not show_all then
                if not e.hidden then e.canvas:SetVisibility(2) e.hidden = true end
            else
                if e.hidden then e.canvas:SetVisibility(3) e.hidden = false end
                local visible = true
                pcall(function() visible = e.layout:IsVisible() end)
                local stamp = St.rev .. ":" .. tostring(St.room)
                if visible and e.stamp ~= stamp then
                    if draw(e) then e.stamp = stamp end
                end
            end
        end
    end

    return M
end
