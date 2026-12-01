-- In-game compass: an arrow from Lily to the nearest missing item (or the exit toward the next room
-- with items), a ring around the target, and a one-line status. Drawn with UMG widgets inside the
-- game's own HUD widget, so it hides with the HUD in menus and cutscenes.
return function(root, DATA, St, log)
    local H = {}
    local COLORS = {
        Finding = {0.49, 0.77, 1.00}, Blight = {0.71, 0.55, 1.00}, ["Amulet fragment"] = {1.00, 0.83, 0.30},
        Relic = {0.44, 0.86, 0.55}, ["Chain of Sorcery"] = {0.31, 0.88, 0.84}, ["Priestess' wish"] = {1.00, 0.56, 0.78},
        Elite = {1.00, 0.36, 0.36}, Boss = {1.00, 0.19, 0.19}, Tablet = {1.00, 1.00, 1.00}, Spirit = {0.62, 0.94, 1.00},
        Exit = {0.56, 0.83, 1.00},
    }
    H.COLORS = COLORS
    local valid = St.valid
    local host, canvas, w = nil, nil, {}
    local textures, classes = {}, {}
    local layout, textlib, importer
    local tick, next_host_search, logged_hosts = 0, 0, false
    local target, target_at = nil, -100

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
    local function text(s)
        local ok, t = pcall(function() return FText(s) end)
        if ok and t then return t end
        if not valid(textlib) then textlib = StaticFindObject("/Script/Engine.Default__KismetTextLibrary") end
        return textlib:Conv_StringToText(s)
    end
    local function rgba(c, a) return {R = c[1], G = c[2], B = c[3], A = a or 1} end

    -- The game's gameplay HUD is WBP_PlayerUI; its full-screen canvas "PlayerUIContainer" holds the HP
    -- gauge, heals and minimap, and the game hides it in menus and cutscenes, so the arrow does too.
    local function find_host()
        for _, uw in ipairs(FindAllOf("WBP_PlayerUI_C") or {}) do
            if not uw:GetFullName():find("Default__", 1, true) then
                local ok, inview = pcall(function() return uw:IsInViewport() end)
                local okc, cont = pcall(function() return uw.PlayerUIContainer end)
                if ok and inview and okc and valid(cont) then return uw, cont end
            end
        end
        if not logged_hosts and St.pawn() then  -- in game but no HUD found: list what is on screen
            logged_hosts = true
            local seen = {}
            for _, uw in ipairs(FindAllOf("UserWidget") or {}) do
                local ok, inview = pcall(function() return uw:IsInViewport() end)
                if ok and inview then seen[#seen + 1] = uw:GetClass():GetFName():ToString() end
            end
            log("WBP_PlayerUI not found; widgets in viewport: " .. table.concat(seen, ", "))
        end
        return nil
    end

    local function new_image(name, size)
        local img = StaticConstructObject(class("/Script/UMG.Image"), canvas)
        local slot = canvas:AddChild(img)
        slot:SetAutoSize(false)
        slot:SetAnchors({Minimum = {X = 0, Y = 0}, Maximum = {X = 0, Y = 0}})
        slot:SetAlignment({X = 0.5, Y = 0.5})
        slot:SetSize({X = size[1], Y = size[2]})
        img:SetBrushFromTexture(texture(name, host), false)
        img:SetVisibility(2)
        return {w = img, slot = slot}
    end
    local function new_text(size, align)
        local tb = StaticConstructObject(class("/Script/UMG.TextBlock"), canvas)
        local slot = canvas:AddChild(tb)
        slot:SetAutoSize(true)
        slot:SetAnchors({Minimum = {X = align.ax, Y = align.ay}, Maximum = {X = align.ax, Y = align.ay}})
        slot:SetAlignment({X = align.x, Y = align.y})
        pcall(function() tb.Font.Size = size end)
        pcall(function() tb:SetShadowOffset({X = 2, Y = 2}) end)
        pcall(function() tb:SetShadowColorAndOpacity({R = 0, G = 0, B = 0, A = 0.9}) end)
        tb:SetVisibility(2)
        return {w = tb, slot = slot}
    end

    local function build()
        local container
        host, container = find_host()
        if not host then return false end
        local rootw = container
        canvas = StaticConstructObject(class("/Script/UMG.CanvasPanel"), rootw)
        local slot = rootw:AddChild(canvas)
        slot:SetAnchors({Minimum = {X = 0, Y = 0}, Maximum = {X = 1, Y = 1}})
        slot:SetOffsets({Left = 0, Top = 0, Right = 0, Bottom = 0})
        slot:SetZOrder(1000)
        canvas:SetVisibility(3)
        w = {
            arrow = new_image("arrow", {64, 64}),
            ring = new_image("ring", {76, 76}),
            label = new_text(18, {ax = 0, ay = 0, x = 0.5, y = 1}),
            -- anchored top-left and placed from the real viewport size: right anchors don't work in this HUD
            status = new_text(15, {ax = 0, ay = 0, x = 1, y = 0}),
        }
        log("compass attached to " .. host:GetClass():GetFName():ToString())
        return true
    end

    local function hide(e) if e and e.shown and valid(e.w) then e.w:SetVisibility(2) e.shown = false end end
    local function show(e) if not e.shown then e.w:SetVisibility(3) e.shown = true end end
    function H.hide_all() for _, e in pairs(w) do pcall(hide, e) end end
    local function set_text(e, s, color)
        if e.text ~= s then e.w:SetText(text(s)) e.text = s end
        if e.color ~= color then
            e.w:SetColorAndOpacity({SpecifiedColor = rgba(color), ColorUseRule = 0})
            e.color = color
        end
        show(e)
    end
    local function place(e, x, y, angle)
        if e.x ~= x or e.y ~= y then e.slot:SetPosition({X = x, Y = y}) e.x, e.y = x, y end
        if angle and e.angle ~= angle then e.w:SetRenderTransformAngle(angle) e.angle = angle end
        show(e)
    end

    local function project(pc, l)
        if not valid(layout) then layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") end
        local out = {}
        local ok, hit = pcall(function() return layout:ProjectWorldLocationToWidgetPosition(pc, l, out, false) end)
        if ok and hit and out.X then return out.X, out.Y end
        if not H.project_logged then
            H.project_logged = true
            log("screen projection failed: " .. tostring(ok and "off screen / no result" or hit))
        end
        return nil
    end

    -- Size of the game view in widget units (what ProjectWorldLocationToWidgetPosition returns).
    function H.viewport(ctx)
        if not valid(layout) then layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") end
        local ok, vw, vh = pcall(function()
            local size, scale = layout:GetViewportSize(ctx), layout:GetViewportScale(ctx)
            return size.X / scale, size.Y / scale
        end)
        if ok and vw and vw > 100 then return vw, vh end
        return 1920, 1080
    end

    function H.update(show_all, show_arrow)
        tick = tick + 1
        if valid(host) and tick % 40 == 0 then  -- back at the title screen the HUD leaves the viewport
            local ok, inview = pcall(function() return host:IsInViewport() end)
            if ok and not inview then pcall(H.hide_all) host = nil end
        end
        if not (valid(host) and valid(canvas)) then
            host, canvas, w = nil, nil, {}
            if tick < next_host_search then return end
            next_host_search = tick + 40
            if not build() then return end
        end
        local pawn, pc = St.pawn()
        if not show_all or not pawn or not St.room or not St.ready() then H.hide_all() return end

        local vw, vh = H.viewport(pc)
        place(w.status, vw - 50, 250)            -- right edge, just below the game's minimap
        local room = DATA.rooms[St.room]
        local area_name = room.area
        for _, a in ipairs(DATA.areas) do if a.id == room.area then area_name = a.name end end
        if tick % 10 == 1 or not w.status.text then
            local got, total, area_left = St.counts(room.area)
            local here = #St.missing(St.room)
            if got == total then
                set_text(w.status, string.format("All %d items collected  ·  100%%", total), {1.0, 0.83, 0.3})
            else
                set_text(w.status, string.format("%s  ·  %s  ·  %d left in area  ·  %d/%d (%.1f%%)", area_name,
                    here > 0 and (here .. " left in this room") or "room done", area_left, got, total, 100 * got / total),
                    {0.93, 0.91, 0.88})
            end
        end

        if not show_arrow then hide(w.arrow) hide(w.ring) hide(w.label) return end
        if tick - target_at >= 4 then target, target_at = St.target(pawn), tick end
        local p = pawn:K2_GetActorLocation()
        local px, py = project(pc, {X = p.X, Y = p.Y, Z = p.Z + 40})
        if not target or not target.loc or not px then
            hide(w.arrow) hide(w.ring)
            if target and px then
                set_text(w.label, target.label, COLORS.Exit)
                place(w.label, math.min(vw - 320, math.max(320, px)), py - 120)
            else hide(w.label) end
            return
        end
        local tx, ty = project(pc, target.loc)
        if not tx then hide(w.arrow) hide(w.ring) hide(w.label) return end
        local color = COLORS[target.kind] or {1, 1, 1}
        local dx, dy = tx - px, ty - py
        local d = math.sqrt(dx * dx + dy * dy)
        if d < 1 then d = 1 end
        local ux, uy = dx / d, dy / d
        local reach = math.min(130, math.max(60, d - 60))
        local angle = math.deg(math.atan(dy, dx))
        local ax, ay = px + ux * reach, py + uy * reach
        if w.arrow.color ~= color then w.arrow.w:SetColorAndOpacity(rgba(color)) w.arrow.color = color end
        place(w.arrow, ax, ay, angle)
        if d > 80 then
            if w.ring.color ~= color then w.ring.w:SetColorAndOpacity(rgba(color)) w.ring.color = color end
            place(w.ring, tx, ty)
        else hide(w.ring) end
        set_text(w.label, string.format("%s  ·  %dm", target.label, math.floor(target.dist + 0.5)), color)
        -- label above Lily's head, kept inside the screen so long names aren't cut off
        place(w.label, math.min(vw - 320, math.max(320, px)), math.max(60, py - 120))
    end

    return H
end
