-- Ender Lilies EXP Boost: multiplies the experience you earn.
-- Uses the game's own EXP bonus (the one the EXP relics add to), so it stacks with them.
-- F8 cycles the multiplier: 2x -> 3x -> 5x -> 10x -> off -> 2x ...
local MULTIPLIERS = {2, 3, 5, 10, 1}
local choice = 2                      -- start at 3x; change to pick another default

local function log(msg) print("[ExpBoost] " .. tostring(msg) .. "\n") end
local function valid(o)
    local ok, v = pcall(function() return o ~= nil and o:IsValid() end)
    return ok and v
end

_G.ExpBoostGeneration = (_G.ExpBoostGeneration or 0) + 1
local generation = _G.ExpBoostGeneration

local applied = {}                    -- [component address] = percent we added to it

local function bonus_percent() return (MULTIPLIERS[choice] - 1) * 100 end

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
                    log(string.format("EXP x%d (game's total EXP bonus now %s%%)", MULTIPLIERS[choice], total))
                else
                    log("could not change the EXP bonus: " .. tostring(err))
                end
            end
        end
    end
end

RegisterKeyBind(Key.F8, function()
    if generation ~= _G.ExpBoostGeneration then return end
    choice = choice % #MULTIPLIERS + 1
    ExecuteInGameThread(function() pcall(apply) end)
end)

-- Re-apply whenever the player's stats component is (re)created: loading a save, respawning.
LoopAsync(1000, function()
    if generation ~= _G.ExpBoostGeneration then return true end
    ExecuteInGameThread(function()
        local ok, err = pcall(apply)
        if not ok then log("error: " .. tostring(err)) end
    end)
    return false
end)
log(string.format("loaded: EXP x%d, F8 to change", MULTIPLIERS[choice]))
