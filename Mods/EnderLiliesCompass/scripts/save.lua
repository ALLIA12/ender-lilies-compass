-- Read-only parser for Ender Lilies saves (Unreal GVAS). Never writes anything.
-- Returns what the compass needs: cleared actors per room, opened rooms, inventory item ids.
local S = {}

local unpack = string.unpack

local function fstring(s, p)
    local n; n, p = unpack("<i4", s, p)
    if n == 0 then return "", p end
    -- garbage lengths mean we are not looking at a string (unknown struct): bail out, the caller skips it
    if n > 1024 or n < -1024 or p + math.abs(n) * (n < 0 and 2 or 1) > #s + 1 then error("bad string") end
    if n > 0 then return s:sub(p, p + n - 2), p + n end
    -- UTF-16: keep the low bytes (all ids in the save are ASCII)
    local t = {}
    for i = 0, -n - 2 do t[#t + 1] = s:sub(p + i * 2, p + i * 2) end
    return table.concat(t), p - n * 2
end

local read_props

local function read_value(s, p, typ, tag, inner)
    if typ == "NameProperty" or typ == "StrProperty" or typ == "EnumProperty" then
        return fstring(s, p)
    elseif typ == "IntProperty" then
        return unpack("<i4", s, p)
    elseif typ == "FloatProperty" then
        return unpack("<f", s, p)
    elseif typ == "BoolProperty" then
        if inner then return s:byte(p) ~= 0, p + 1 end
        return tag.bool, p
    elseif typ == "ByteProperty" then
        if tag.enum and tag.enum ~= "None" then return fstring(s, p) end
        return s:byte(p), p + 1
    elseif typ == "StructProperty" then
        return read_props(s, p)
    elseif typ == "ArrayProperty" or typ == "SetProperty" then
        if typ == "SetProperty" then p = p + 4 end
        local n; n, p = unpack("<i4", s, p)
        local it = tag.inner
        if it == "StructProperty" then return nil, nil end -- not needed: caller skips by size
        local out = {}
        for i = 1, n do out[i], p = read_value(s, p, it, {}, true) end
        return out, p
    elseif typ == "MapProperty" then
        p = p + 4
        local n; n, p = unpack("<i4", s, p)
        local out = {}
        for _ = 1, n do
            local k, v
            if tag.inner == "StructProperty" then return nil, nil end
            k, p = read_value(s, p, tag.inner, {}, true)
            if tag.value == "StructProperty" then v, p = read_props(s, p)
            else v, p = read_value(s, p, tag.value, {}, true) end
            out[#out + 1] = {k, v}
        end
        return out, p
    end
    return nil, nil
end

read_props = function(s, p)
    local out = {}
    while true do
        local name; name, p = fstring(s, p)
        if name == "None" or name == "" then return out, p end
        local typ; typ, p = fstring(s, p)
        local size; size, p = unpack("<i4", s, p)
        p = p + 4 -- array index
        local tag = {}
        if typ == "StructProperty" then tag.struct, p = fstring(s, p); p = p + 16
        elseif typ == "BoolProperty" then tag.bool = s:byte(p) ~= 0; p = p + 1
        elseif typ == "ByteProperty" or typ == "EnumProperty" then tag.enum, p = fstring(s, p)
        elseif typ == "ArrayProperty" or typ == "SetProperty" then tag.inner, p = fstring(s, p)
        elseif typ == "MapProperty" then tag.inner, p = fstring(s, p); tag.value, p = fstring(s, p) end
        if s:byte(p) ~= 0 then p = p + 17 else p = p + 1 end
        local start = p
        local native = tag.struct == "Vector" or tag.struct == "Rotator" or tag.struct == "Guid"
            or tag.struct == "DateTime" or tag.struct == "Timespan" or tag.struct == "LinearColor"
        if not native then
            local ok, v = pcall(read_value, s, p, typ, tag, false)
            if ok then out[name] = v end
        end
        p = start + size
    end
end

function S.parse(s)
    if not s or s:sub(1, 4) ~= "GVAS" then return nil end
    local p = 5 + 8          -- magic, save game version, package version
    p = p + 6 + 4            -- engine version, changelist
    local _; _, p = fstring(s, p)
    p = p + 4                -- custom version format
    local n; n, p = unpack("<i4", s, p)
    p = p + n * 20
    _, p = fstring(s, p)     -- save game class
    local root = read_props(s, p)
    local gm = root.GameMode or {}
    local player = root.Player or {}
    local cleared = {}
    local co = gm.ClearedObjects and gm.ClearedObjects.ClearedSavedActors or {}
    for _, kv in ipairs(co) do
        local set = {}
        if type(kv[2]) == "table" then
            for _, list in pairs(kv[2]) do
                if type(list) == "table" then for _, name in ipairs(list) do set[name] = true end end
            end
        end
        cleared[kv[1]] = set
    end
    local opened = {}
    for _, m in ipairs(player.OpenedGameMapIDs or {}) do opened[m] = true end
    local tablets = 0
    for _, id in ipairs(player.Inventory and player.Inventory.ItemParameters or {}) do
        if id == "i_FinalPassivePart_Up" then tablets = tablets + 1 end
    end
    local playtime = gm.GameStats and gm.GameStats.PlayTime or 0
    return {cleared = cleared, opened = opened, tablets = tablets, playtime = playtime}
end

-- The save of the slot being played: the one that changed most recently this session,
-- or (before any change) the one with the most play time.
local dir = (os.getenv("LOCALAPPDATA") or "") .. "\\EnderLilies\\Saved\\SaveGames\\"
local last_text, last_changed, current = {}, {}, nil
local clock = 0

function S.poll()
    clock = clock + 1
    local best, best_key, changed = nil, nil, false
    for slot = 0, 9 do
        local f = io.open(dir .. "GameSlot_" .. slot .. ".sav", "rb")
        if f then
            local text = f:read("a"); f:close()
            if text ~= last_text[slot] then
                if last_text[slot] then last_changed[slot] = clock end
                last_text[slot] = text
                changed = true
            end
        end
    end
    if not changed and current then return nil end
    for slot, text in pairs(last_text) do
        local key = (last_changed[slot] or 0) * 1e9
        if key == 0 then
            local ok, d = pcall(S.parse, text)
            key = ok and d and d.playtime or 0
        end
        if not best_key or key > best_key then best, best_key = slot, key end
    end
    if best == nil then return nil end
    local ok, data = pcall(S.parse, last_text[best])
    if ok and data then current = data; return data end
    return nil
end

return S
