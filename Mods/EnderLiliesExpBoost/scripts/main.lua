-- Ender Lilies EXP Boost: multiplies the experience you earn.
-- Uses the game's own EXP bonus (the one the EXP relics add to), so it stacks with them.
-- F8 cycles the multiplier: 1000x -> 100x -> 10x -> 3x -> off -> 1000x ...
-- F9 turns the boost off and back on (keeping the multiplier you picked).
-- The current multiplier is shown on the HUD, top right.
local MULTIPLIERS = {1000, 100, 10, 3, 1}
local choice = 1                      -- start at 1000x; change to pick another default
local enabled = true                  -- F9

local function log(msg) print("[ExpBoost] " .. tostring(msg) .. "\n") end
local function valid(o)
    local ok, v = pcall(function() return o ~= nil and o:IsValid() end)
    return ok and v
end

_G.ExpBoostGeneration = (_G.ExpBoostGeneration or 0) + 1
local generation = _G.ExpBoostGeneration

local applied = {}                    -- [component address] = percent we added to it

local function multiplier() return enabled and MULTIPLIERS[choice] or 1 end
local function bonus_percent() return (multiplier() - 1) * 100 end

local function apply()
    local want = bonus_percent()
    for _, comp in ipairs(FindAllOf("ParameterPlayerComponent") or {}) do
        if valid(comp) and not comp:GetFullName():find("Default__", 1, true) then
            local key = comp:GetAddress()
            local have = applied[key] or 0
            if have > 0 then  -- a new component at a reused address won't have our bonus yet
                local ok, total = pcall(function() return comp:GetExpBonusPercent() end)
                if ok and type(total) == "number" and total < have then have = 0 end
            end
            if have ~= want then
                local ok, err = pcall(function()
                    if have > 0 then comp:SubExpPercentBonus(have) end
                    if want > 0 then comp:AddExpPercentBonus(want) end
                end)
                if ok then
                    applied[key] = want
                    local total = "?"
                    pcall(function() total = tostring(comp:GetExpBonusPercent()) end)
                    log(string.format("EXP x%d (game's total EXP bonus now %s%%)", multiplier(), total))
                else
                    log("could not change the EXP bonus: " .. tostring(err))
                end
            end
        end
    end
end

-- ------------------------------------------------------------------ HUD label
-- A TextBlock in the game's HUD (WBP_PlayerUI's full-screen PlayerUIContainer), so it hides with it.

local host, label, shown_text, textlib, tb_class, label_slot, placed, layout
local flash_until = 0

local function text(s)
    local ok, t = pcall(function() return FText(s) end)
    if ok and t then return t end
    if not valid(textlib) then textlib = StaticFindObject("/Script/Engine.Default__KismetTextLibrary") end
    return textlib:Conv_StringToText(s)
end

local function attach()
    for _, uw in ipairs(FindAllOf("WBP_PlayerUI_C") or {}) do
        if not uw:GetFullName():find("Default__", 1, true) then
            local ok, inview = pcall(function() return uw:IsInViewport() end)
            local okc, cont = pcall(function() return uw.PlayerUIContainer end)
            if ok and inview and okc and valid(cont) then
                if not valid(tb_class) then tb_class = StaticFindObject("/Script/UMG.TextBlock") end
                local tb = StaticConstructObject(tb_class, cont)
                local slot = cont:AddChild(tb)
                slot:SetAutoSize(true)
                -- top-left anchor + position from the viewport size: right anchors don't work in this HUD
                slot:SetAnchors({Minimum = {X = 0, Y = 0}, Maximum = {X = 0, Y = 0}})
                slot:SetAlignment({X = 1, Y = 0})
                slot:SetZOrder(1001)
                pcall(function() tb.Font.Size = 16 end)
                pcall(function() tb:SetShadowOffset({X = 2, Y = 2}) end)
                pcall(function() tb:SetShadowColorAndOpacity({R = 0, G = 0, B = 0, A = 0.9}) end)
                tb:SetVisibility(3)
                host, label, shown_text, label_slot, placed = uw, tb, nil, slot, nil
                log("EXP label attached to the HUD")
                return true
            end
        end
    end
    return false
end

local function update_label()
    if valid(host) then
        local ok, inview = pcall(function() return host:IsInViewport() end)
        if ok and not inview then host, label = nil, nil end
    end
    if not (valid(host) and valid(label)) then
        if not attach() then return end
    end
    -- right edge of the screen, under the game's minimap and the compass status line
    if not valid(layout) then layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") end
    local ok, vw = pcall(function() return layout:GetViewportSize(host).X / layout:GetViewportScale(host) end)
    if not ok or not vw or vw < 100 then vw = 1920 end
    if placed ~= vw then label_slot:SetPosition({X = vw - 50, Y = 278}) placed = vw end
    local m = multiplier()
    local s = m > 1 and string.format("EXP x%d", m) or "EXP boost off"
    if os.clock() < flash_until then s = s .. (enabled and "   (F8 to change, F9 off)" or "   (F9 to turn on)") end
    if s ~= shown_text then
        label:SetText(text(s))
        local c = m > 1 and {R = 1.0, G = 0.83, B = 0.3, A = 1} or {R = 0.6, G = 0.62, B = 0.68, A = 1}
        label:SetColorAndOpacity({SpecifiedColor = c, ColorUseRule = 0})
        shown_text = s
    end
end

-- ------------------------------------------------------------------ input and loop

RegisterKeyBind(Key.F8, function()
    if generation ~= _G.ExpBoostGeneration then return end
    choice = choice % #MULTIPLIERS + 1
    enabled = true
    flash_until = os.clock() + 3
    ExecuteInGameThread(function() pcall(apply) pcall(update_label) end)
end)
RegisterKeyBind(Key.F9, function()
    if generation ~= _G.ExpBoostGeneration then return end
    enabled = not enabled
    flash_until = os.clock() + 3
    log(enabled and "EXP boost on" or "EXP boost off")
    ExecuteInGameThread(function() pcall(apply) pcall(update_label) end)
end)

-- Re-apply whenever the player's stats component is (re)created: loading a save, respawning.
local ticks, last_label_err = 0, nil
LoopAsync(250, function()
    if generation ~= _G.ExpBoostGeneration then
        ExecuteInGameThread(function() if valid(label) then pcall(function() label:SetVisibility(2) end) end end)
        return true
    end
    ExecuteInGameThread(function()
        ticks = ticks + 1
        if ticks % 4 == 1 then
            local ok, err = pcall(apply)
            if not ok then log("error: " .. tostring(err)) end
        end
        local ok, err = pcall(update_label)
        if not ok and err ~= last_label_err then log("label: " .. tostring(err)) last_label_err = err end
    end)
    return false
end)
log(string.format("loaded: EXP x%d, F8 to change, F9 to turn off", MULTIPLIERS[choice]))
