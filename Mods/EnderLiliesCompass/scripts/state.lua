-- Progress model: which completion items are still missing, where you are, and what to go for next.
--
-- Rooms you have left are always up to date in the save (the game writes it on every room change).
-- For the room you are in, each item's ClearableComponent:IsCleared() is asked directly, so a pickup
-- counts the moment it happens.
return function(DATA, save, log)
    local St = {rev = 0, room = nil}
    local session = {}            -- [room][actor] = true: cleared this session, not yet in the save
    local progress = nil          -- parsed save
    local live, live_room, scan_tries, scan_at = {}, nil, 0, 0
    local loader, engine
    local tick = 0

    local function valid(o)
        local ok, v = pcall(function() return o ~= nil and o:IsValid() end)
        return ok and v
    end
    St.valid = valid

    -- ------------------------------------------------------------------ where are we

    local function current_room()
        if not valid(loader) then loader = FindFirstOf("WorldLoaderSubsystem") end
        if not valid(loader) then return nil end
        local ok, id = pcall(function() return loader:GetCurrentGameMapID():ToString() end)
        if ok and DATA.rooms[id] then return id end
        return nil
    end

    function St.pawn()
        if not valid(engine) then engine = FindFirstOf("Engine") end
        local ok, pc = pcall(function() return engine.GameViewport.GameInstance.LocalPlayers[1].PlayerController end)
        if not ok or not valid(pc) then return nil end
        local okp, pawn = pcall(function() return pc.Pawn end)
        if okp and valid(pawn) then return pawn, pc end
        return nil
    end

    -- Item and exit actors of the current room, found once per room (rooms stream in as level instances).
    local function scan(room)
        local r = DATA.rooms[room]
        local want = {}
        for _, it in ipairs(r.items) do want[it.a] = true end
        for _, ex in ipairs(r.exits) do want[ex.a] = true end
        local prefix = r.level .. "_"
        local found, n = {}, 0
        for _, a in ipairs(FindAllOf("Actor") or {}) do
            local ok, name = pcall(function() return a:GetFName():ToString() end)
            if ok and want[name] then
                local okl, lv = pcall(function() return a:GetOuter():GetOuter():GetFName():ToString() end)
                if okl and lv:sub(1, #prefix) == prefix then found[name] = a; n = n + 1 end
            end
        end
        live, live_room = found, room
        scan_tries, scan_at = scan_tries + 1, tick
        return n
    end

    -- ------------------------------------------------------------------ cleared?

    local function placed_tablets_cleared()
        local n = 0
        for rid, r in pairs(DATA.rooms) do
            for _, it in ipairs(r.items) do
                if it.k == "Tablet" and it.a ~= "*FinalPassiveSpawn" and St.cleared_saved(rid, it.a) then n = n + 1 end
            end
        end
        return n
    end

    function St.cleared_saved(room, actor)
        if session[room] and session[room][actor] then return true end
        local c = progress and progress.cleared[room]
        return c ~= nil and c[actor] == true
    end

    local live_cache = {}         -- per tick: actor -> cleared (current room only)
    function St.is_cleared(room, it)
        if it.a == "*FinalPassiveSpawn" then
            return progress ~= nil and progress.tablets > placed_tablets_cleared()
        end
        if St.cleared_saved(room, it.a) then return true end
        if room == St.room and live_room == room then
            local v = live_cache[it.a]
            if v ~= nil then return v end
            v = false
            local a = live[it.a]
            if valid(a) then
                local ok, c = pcall(function()
                    local comp = a.ClearableComponent
                    return comp:IsClearStatusChecked() and comp:IsCleared()
                end)
                v = ok and c == true
            end
            live_cache[it.a] = v
            if v then
                session[room] = session[room] or {}
                session[room][it.a] = true
                St.rev = St.rev + 1
            end
            return v
        end
        return false
    end

    function St.missing(room)
        local out = {}
        for _, it in ipairs(DATA.rooms[room].items) do
            if not St.is_cleared(room, it) then out[#out + 1] = it end
        end
        return out
    end

    function St.visited(room) return progress ~= nil and progress.opened[room] == true end
    function St.ready() return progress ~= nil end

    function St.counts(area)
        local got, total, area_left = 0, 0, 0
        for rid, r in pairs(DATA.rooms) do
            for _, it in ipairs(r.items) do
                total = total + 1
                if St.is_cleared(rid, it) then got = got + 1
                elseif r.area == area then area_left = area_left + 1 end
            end
        end
        return got, total, area_left
    end

    -- ------------------------------------------------------------------ what next

    local function loc_of(actor)
        local ok, v = pcall(function() return actor:K2_GetActorLocation() end)
        if ok and v then return {X = v.X, Y = v.Y, Z = v.Z} end
        return nil
    end

    -- Nearest missing item in this room; otherwise the exit toward the closest room with items left.
    function St.target(pawn)
        local room = St.room
        if not room or live_room ~= room then return nil end
        local p = loc_of(pawn)
        if not p then return nil end
        local best, best_d
        for _, it in ipairs(St.missing(room)) do
            local a = live[it.a]
            local l = valid(a) and loc_of(a)
            if l then
                local d = (l.Y - p.Y) ^ 2 + (l.Z - p.Z) ^ 2
                if not best_d or d < best_d then best, best_d = {loc = l, label = it.n, kind = it.k}, d end
            end
        end
        if best then best.dist = math.sqrt(best_d) / 100 return best end
        -- breadth-first search over room exits
        local prev, queue, head, goal = {[room] = false}, {room}, 1, nil
        while head <= #queue do
            local cur = queue[head]; head = head + 1
            if cur ~= room and #St.missing(cur) > 0 then goal = cur break end
            for _, ex in ipairs(DATA.rooms[cur].exits) do
                if prev[ex.to] == nil then prev[ex.to] = cur; queue[#queue + 1] = ex.to end
            end
        end
        if not goal then return nil end
        local step = goal
        while prev[step] ~= room do step = prev[step] end
        for _, ex in ipairs(DATA.rooms[room].exits) do
            local a = live[ex.a]
            local l = ex.to == step and valid(a) and loc_of(a)
            if l then
                local n = #St.missing(goal)
                return {loc = l, kind = "Exit", dist = math.sqrt((l.Y - p.Y) ^ 2 + (l.Z - p.Z) ^ 2) / 100,
                        label = string.format("Exit to %s (%d item%s)", DATA.rooms[goal].name, n, n == 1 and "" or "s")}
            end
        end
        return {kind = "Exit", label = "Head to " .. DATA.rooms[goal].name}
    end

    -- ------------------------------------------------------------------ per tick

    function St.update()
        tick = tick + 1
        live_cache = {}
        if tick % 20 == 1 then
            local ok, data = pcall(save.poll)
            if ok and data then
                progress = data
                -- anything the save now confirms no longer needs the session copy
                for room, set in pairs(session) do
                    for actor in pairs(set) do
                        if data.cleared[room] and data.cleared[room][actor] then set[actor] = nil end
                    end
                end
                St.rev = St.rev + 1
            elseif not ok then log("save read failed: " .. tostring(data)) end
        end
        local room = current_room()
        if room ~= St.room then
            St.room, scan_tries, live, live_room = room, 0, {}, nil
            St.rev = St.rev + 1
        end
        if room then
            -- scan shortly after arriving, and retry a few times while the room finishes streaming in
            local expected = #DATA.rooms[room].items + #DATA.rooms[room].exits
            local have = 0
            for _, a in pairs(live) do if valid(a) then have = have + 1 end end
            if (live_room ~= room or have < expected) and scan_tries < 6 and tick - scan_at >= 20 then
                local n = scan(room)
                if scan_tries == 1 or n >= expected then log(string.format("%s: found %d/%d actors", room, n, expected)) end
            end
        end
    end

    return St
end
