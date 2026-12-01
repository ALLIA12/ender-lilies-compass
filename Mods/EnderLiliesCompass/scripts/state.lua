-- Progress model: which completion items are still missing, where you are, and what to go for next.
--
-- Rooms you have left are up to date in the save (the game writes it on every room change). The
-- room you are in is watched live, because the save only catches up when you leave. A pickup is
-- any of these changing while you are in the room:
--   * ClearableComponent:IsCleared() turns true
--   * the item's interactable switches off, or the actor is hidden or destroyed
--   * the game's own completion count for the room goes up (then the missing item nearest to Lily
--     is the one taken)
-- Pickups seen this way are provisional: once you leave, the save must confirm them or they return.
return function(DATA, save, log)
    local St = {rev = 0, room = nil}
    local session = {}            -- [room][actor] = signal name: picked up, not yet in the save
    local progress = nil          -- parsed save
    local live, live_room, scan_tries, scan_at = {}, nil, 0, 0
    local watch = {}              -- [actor] = signals when first seen in this visit
    local base_count, last_count = nil, nil
    local marked_since_count = 0  -- pickups caught by a direct signal since the room count was last read
    local loader, engine, manager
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

    -- Item and exit actors of the current room (rooms stream in as level instances).
    local function scan(room)
        local r = DATA.rooms[room]
        local want, prefixes = {}, {}
        for _, it in ipairs(r.items) do
            if it.a:sub(1, 1) == "*" then prefixes[#prefixes + 1] = it.a else want[it.a] = true end
        end
        for _, ex in ipairs(r.exits) do want[ex.a] = true end
        local prefix = r.level .. "_"
        local found, n = {}, 0
        for _, a in ipairs(FindAllOf("Actor") or {}) do
            local ok, name = pcall(function() return a:GetFName():ToString() end)
            local key = ok and want[name] and name or nil
            if ok and not key then
                for _, p in ipairs(prefixes) do
                    if name:sub(1, #p - 1) == p:sub(2) then key = p end
                end
            end
            if key then
                local okl, lv = pcall(function() return a:GetOuter():GetOuter():GetFName():ToString() end)
                if okl and lv:sub(1, #prefix) == prefix then found[key] = a; n = n + 1 end
            end
        end
        for name, a in pairs(found) do live[name] = a end
        live_room = room
        scan_tries, scan_at = scan_tries + 1, tick
        return n
    end

    -- ------------------------------------------------------------------ cleared?

    -- An actor name starting with '*' is a prefix: the item is spawned at runtime under a generated
    -- name (the Luminant Aegis Curio in White Parish 13), so any cleared actor with that prefix counts.
    local function in_set(set, actor)
        if not set then return false end
        if actor:sub(1, 1) ~= "*" then return set[actor] ~= nil and set[actor] ~= false end
        local prefix = actor:sub(2)
        for name in pairs(set) do
            if name:sub(1, #prefix) == prefix then return true end
        end
        return false
    end

    function St.cleared_saved(room, actor)
        if session[room] and session[room][actor] then return true end
        return in_set(progress and progress.cleared[room], actor)
    end

    function St.is_cleared(room, it) return St.cleared_saved(room, it.a) end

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

    -- ------------------------------------------------------------------ live pickup detection

    local function signals(a)
        local s = {valid = valid(a)}
        if not s.valid then return s end
        pcall(function() local c = a.ClearableComponent; s.cleared = c:IsClearStatusChecked() and c:IsCleared() end)
        pcall(function() s.active = a:IsInteractableActive() end)
        pcall(function() s.hidden = a.bHidden end)
        return s
    end
    local function sig_text(s)
        return string.format("valid=%s cleared=%s active=%s hidden=%s", tostring(s.valid), tostring(s.cleared),
            tostring(s.active), tostring(s.hidden))
    end

    local function room_count(room)
        if not valid(manager) then manager = FindFirstOf("ClearedObjectManagerComponent") end
        if not valid(manager) then return nil end
        local ok, n = pcall(function() return manager:GetGameMapCompletionActorCount(FName(room)) end)
        if ok and type(n) == "number" then return n end
        return nil
    end

    local function mark(room, actor, why)
        session[room] = session[room] or {}
        if session[room][actor] then return end
        session[room][actor] = {why = why, misses = 0}
        if why ~= "already cleared" and not why:find("room count", 1, true) then marked_since_count = marked_since_count + 1 end
        St.rev = St.rev + 1
        log(string.format("picked up %s in %s (%s)", actor, room, why))
    end

    local function loc_of(actor)
        local ok, v = pcall(function() return actor:K2_GetActorLocation() end)
        if ok and v then return {X = v.X, Y = v.Y, Z = v.Z} end
        return nil
    end

    local function watch_room(room)
        for _, it in ipairs(St.missing(room)) do
            local a = live[it.a]
            if a then
                local s = signals(a)
                local w = watch[it.a]
                if not w then
                    watch[it.a] = s
                    if s.cleared then mark(room, it.a, "already cleared") end
                else
                    if s.cleared and not w.cleared then mark(room, it.a, "IsCleared")
                    elseif w.valid and not s.valid then mark(room, it.a, "destroyed")
                    elseif w.active and s.active == false then mark(room, it.a, "interactable off")
                    elseif w.hidden == false and s.hidden == true then mark(room, it.a, "hidden")
                    end
                    if s.valid ~= w.last_valid or s.active ~= w.last_active or s.hidden ~= w.last_hidden or s.cleared ~= w.last_cleared then
                        if w.last_valid ~= nil then log("signals " .. it.a .. ": " .. sig_text(s)) end
                        w.last_valid, w.last_active, w.last_hidden, w.last_cleared = s.valid, s.active, s.hidden, s.cleared
                    end
                end
            end
        end
        -- the game's completion counter for the room: a rise means something was taken right where Lily is
        local n = room_count(room)
        if n then
            if not base_count then base_count, last_count = n, n end
            -- only pickups the direct signals did not already account for
            local extra = (n - last_count) - marked_since_count
            for _ = 1, extra do
                local pawn = St.pawn()
                local p = pawn and loc_of(pawn)
                local best, best_d
                for _, it in ipairs(St.missing(room)) do
                    local l = live[it.a] and valid(live[it.a]) and loc_of(live[it.a])
                    if l and p then
                        local d = (l.Y - p.Y) ^ 2 + (l.Z - p.Z) ^ 2
                        if not best_d or d < best_d then best, best_d = it, d end
                    end
                end
                if best then mark(room, best.a, "room count " .. last_count .. "->" .. n) end
            end
            last_count, marked_since_count = n, 0
        end
    end

    -- ------------------------------------------------------------------ what next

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

    local function on_save(data)
        progress = data
        for room, set in pairs(session) do
            for actor, m in pairs(set) do
                if data.cleared[room] and data.cleared[room][actor] then
                    set[actor] = nil                                  -- confirmed: the save has it now
                elseif room ~= St.room then
                    m.misses = m.misses + 1                           -- left the room and the save disagrees
                    if m.misses >= 2 then
                        set[actor] = nil
                        log(string.format("%s in %s was not confirmed by the save (%s); showing it again", actor, room, m.why))
                    end
                end
            end
        end
        St.rev = St.rev + 1
    end

    function St.update()
        tick = tick + 1
        if tick % 20 == 1 then
            local ok, data = pcall(save.poll)
            if ok and data then on_save(data)
            elseif not ok then log("save read failed: " .. tostring(data)) end
        end
        local room = current_room()
        if room ~= St.room then
            St.room, scan_tries, live, live_room, watch = room, 0, {}, nil, {}
            base_count, last_count, marked_since_count = nil, nil, 0
            St.rev = St.rev + 1
        end
        if not room then return end
        local expected = #DATA.rooms[room].items + #DATA.rooms[room].exits
        local have = 0
        for _, a in pairs(live) do if valid(a) then have = have + 1 end end
        if (live_room ~= room or have < expected) and scan_tries < 6 and tick - scan_at >= 20 then
            local n = scan(room)
            if scan_tries == 1 then log(string.format("%s: found %d/%d actors", room, n, expected)) end
        end
        if live_room == room and progress and tick % 4 == 0 then watch_room(room) end
    end

    return St
end
