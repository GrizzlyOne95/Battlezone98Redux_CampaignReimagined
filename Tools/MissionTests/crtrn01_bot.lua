-- Plays crtrn01 from start to finish. Appended to a copy of the mission: offline by
-- Tools/Test-CrTrn01.lua, and by hand to a deployed copy for a live run.
-- It presses the real command-menu keys the lesson text names, so a wrong key number
-- stalls the run. Prints [PROBE] lines; POPIN, CUTOFF and STUCK are failures.
do
    local missionUpdate, build = Update, BuildObject
    local Voice = require("ScriptSubtitles")
    local bot = { nextTick = 0, stage = -1, step = -1, since = 0, acted = -100, shot = 0, said = {} }
    BOT = bot

    local function p(f, ...) print("[PROBE] " .. string.format("t=%.0f ", GetTime()) .. string.format(f, ...) .. "\n") end
    local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end
    local function me() return GetPlayerHandle() end
    local function odfName(h) return (string.gsub(string.gsub(GetOdf(h) or "?", "%z", ""), "%.odf$", "")) end

    function BuildObject(odf, team, pos)
        local h = build(odf, team, pos)
        local player = me()
        if odf ~= "apcamr" and type(pos) ~= "string" and player and IsValid(player) then
            local d = dist(GetPosition(player), pos)
            if d < 250 and odf ~= bot.expected then p("POPIN %s at %.0f m", odf, d) end
        end
        return h
    end
    for _, name in ipairs({ "Play", "Display" }) do
        local original = Voice[name]
        Voice[name] = function(what, ...)
            if Voice.IsActive() then p("CUTOFF %s", what) end
            bot.said[#bot.said + 1] = what
            p("voice %s", what)
            return original(what, ...)
        end
    end

    local function put(h, x, z, dx, dz, up, dy)
        local v = SetVector(x, 0, z)
        v.y = GetTerrainHeightAndNormal(v) + (up or 3.0)
        SetTransform(h, BuildDirectionalMatrix(v, SetVector(dx, dy or 0, dz)))
        SetVelocity(h, SetVector(0, 0, 0))
    end
    -- 40 m/s toward a handle, a marker path or a position; true once within range.
    local function drive(to, range)
        if to == nil or (type(to) ~= "string" and type(to) ~= "table" and not IsValid(to)) then return false end
        local goal = type(to) == "string" and GetPosition(to, 0) or GetPosition(to)
        local here = GetPosition(me())
        local d = dist(goal, here)
        if d <= range then return true end
        local dx, dz, go = (goal.x - here.x) / d, (goal.z - here.z) / d, math.min(8.0, d)
        put(me(), here.x + dx * go, here.z + dz * go, dx, dz)
        return false
    end
    -- Do something once per step, and again if the mission has not moved on after a while.
    local function once(retry)
        if GetTime() - bot.acted < (retry or 20) then return false end
        bot.acted = GetTime()
        return true
    end
    -- The test driver sees this line and presses the key in the game window.
    local function key(code) p("KEY %s", code) end
    -- Boarding is a collision: the pilot has to be moving into the hull, so put them down
    -- beside the ship once and push from there. Teleporting into it never boards.
    local function walkInto(h)
        if not IsPerson(me()) or not drive(h, 14) then return end
        if bot.walk and GetTime() < bot.walk.till then return end
        bot.side = (bot.side or 0) + 1
        local a = bot.side * math.pi * 0.5
        local to = GetPosition(h)
        put(me(), to.x + math.cos(a) * 11, to.z + math.sin(a) * 11, -math.cos(a), -math.sin(a), 0.5)
        bot.walk = { h = h, till = GetTime() + 5 }
        p("walk %d into %s", bot.side, odfName(h))
    end
    local function push()
        local w = bot.walk
        if not w then return end
        if not IsPerson(me()) or not IsValid(w.h) then bot.walk = nil return end
        if GetTime() > w.till then return end
        local to, here = GetPosition(w.h), GetPosition(me())
        local d = math.max(0.1, dist(to, here))
        SetVelocity(me(), SetVector((to.x - here.x) / d * 5, 0, (to.z - here.z) / d * 5))
    end
    -- Low and slow over a pod, then back off and try again.
    local function touch(h)
        if not drive(h, 8) then return end
        local to, here = GetPosition(h), GetPosition(me())
        local d = dist(to, here)
        if d < 0.6 then
            put(me(), to.x + 7, to.z, -1, 0, 0.3)
        else
            local dx, dz = (to.x - here.x) / d, (to.z - here.z) / d
            put(me(), here.x + dx * 0.5, here.z + dz * 0.5, dx, dz, 0.3)
        end
    end
    local function showMenu()
        local items = exu.GetCommandMenuItems and exu.GetCommandMenuItems()
        local out = {}
        for _, item in ipairs(items or {}) do
            if item.id ~= 0 then out[#out + 1] = item.key .. "=" .. tostring(item.name or item.id) end
        end
        if #out > 0 then p("menu %s", table.concat(out, " | ")) end
    end
    -- Select a unit (nil for none), then press menu keys on later ticks, as a player would.
    local function menu(h, ...)
        if bot.keys then
            if #bot.keys > 0 then
                showMenu()
                exu.PressCommandMenuKey(table.remove(bot.keys, 1))
            else
                bot.keys = nil
            end
        elseif once(25) then
            if h then exu.SelectOne(h) else exu.SelectNone() end
            bot.keys = { ... }
        end
    end
    -- Select a unit, give the mission time to say what to do with it, then order it.
    local function order(h, action, again)
        if bot.ordering then
            if GetTime() < bot.ordering then return end
            bot.ordering = nil
            action()
        elseif once(again or 25) then
            exu.SelectOne(h)
            bot.ordering = GetTime() + 3
        end
    end
    local function shoot(list, after)
        if GetTime() - bot.since < after or GetTime() < bot.shot then return end
        bot.shot = GetTime() + 1.0
        for _, h in ipairs(list) do
            if IsAlive(h) then
                if dist(GetPosition(h), GetPosition(me())) < 300 then Damage(h, 400) else drive(h, 200) end
                return
            end
        end
    end
    -- Place a building as the lesson says: select the Rig, press its key, look at the ground
    -- and press Space. One key press per 1.5 s, as a player would.
    local place
    function place(rig, digit, odf, dx, dz)
        if GetTime() - bot.since > 90 then
            bot.hold = nil
            return bot.raise(rig, odf, dx, dz)
        end
        if not bot.place then
            if not once(35) then return end
            bot.place = { at = 0, step = 0 }
        end
        local q, at = bot.place, GetPosition("tower", 0)
        local x, z = at.x + dx, at.z + dz
        if q.step == 3 then
            -- The view follows the look keys, not the hull: C is held down and Space goes in as
            -- the reticle sweeps over the site.
            local kind, _, hit = exu.GetReticleHit()
            if kind == "terrain" and hit and dist(hit, { x = x, z = z }) < 14 then
                p("command at %.0f,%.0f for %s", hit.x, hit.z, odf)
                exu.PressCommandMenuKey("space")
                bot.place = nil
            elseif GetTime() > q.at + 8 then bot.place = nil end
            return
        end
        if GetTime() < q.at then return end
        q.at, q.step = GetTime() + 1.5, q.step + 1
        if q.step == 1 then
            put(me(), x - 40, z, 1, 0, 4.0)
            exu.SelectOne(rig)
        elseif q.step == 2 then showMenu() p("press %d for %s", digit, odf) exu.PressCommandMenuKey(digit)
        else
            bot.hold = function() if bot.place == q then place(rig, digit, odf, dx, dz) end end
            key("43L")
        end
    end
    function bot.raise(rig, odf, dx, dz)
        if GetTime() - bot.acted > 70 then p("no building yet, placing %s by script", odf) end
        if bot.site then
            Dropoff(rig, bot.site, 0)
            bot.site = nil
        elseif once(70) then
            local at = GetPosition("tower", 0)
            local v = SetVector(at.x + dx, 0, at.z + dz)
            v.y = GetTerrainHeightAndNormal(v)
            bot.site = v
            Build(rig, odf, 0)
        end
    end

    local play = {
        function(s) if GetTime() - bot.since > 4 then walkInto(s.ride) end end,
        function(s) drive(s.beacon, 1) end,
        function(s) drive(s.beacon, 1) end,
        function(s) drive(s.beacon, 1) end,
        function(s)
            if drive(s.dummy, 120) then
                if s.step == 0 then SetUserTarget(s.dummy) else shoot({ s.dummy }, 3) end
            end
        end,
        function(s)
            local pod = GetTime() - bot.since > 40 and s.ammoPod or s.repairPod
            touch(pod)
            if once(10) then
                p("on the pod: health %.0f/%.0f ammo %.0f/%.0f", GetCurHealth(me()), GetMaxHealth(me()), GetCurAmmo(me()), GetMaxAmmo(me()))
            end
        end,
        function(s) if s.step == 0 then drive("duel", 20) else shoot(s.duel, 12) end end,
        function(s) if exu.SetRadarState and once() then exu.SetRadarState(s.radar == 1 and 0 or 1) end end,
        function(s)
            if s.step == 0 then drive("foot", 5)
            elseif s.step == 1 then if once(6) then bot.expected = "aspilo" key("48") end
            elseif s.step == 2 then
                if once(100) then
                    for slot = 0, 1 do p("weapon %d %s", slot, tostring(GetWeaponClass(me(), slot))) end
                elseif GetTime() - bot.since > 45 then
                    if GetTime() - bot.since < 45.3 then
                        p("no snipe yet, killing the pilot by script")
                        KillPilot(s.tank)
                    end
                elseif GetTime() - bot.since > 6 and GetTime() - bot.shot > 7 then
                    -- Stand 30 m from the tank, look down at the cockpit with C, and pull the
                    -- rifle's trigger while the aim comes down. These are real rounds.
                    bot.shot = GetTime()
                    local here, to = GetPosition(me()), GetPosition(s.tank)
                    local d = dist(here, to)
                    local dx, dz = (to.x - here.x) / d, (to.z - here.z) / d
                    put(me(), to.x - dx * 30, to.z - dz * 30, dx, dz, 0.2)
                    p("fire at the tank, %.1f m lower, %.0f shots left", GetPosition(me()).y - to.y, GetCurAmmo(me()))
                    key("43L")
                    bot.hold = function()
                        if GetTime() > bot.shot + 1 and GetTime() < bot.shot + 4 then exu.FireWeapons(me(), 2) end
                    end
                end
            else walkInto(s.tank) end
        end,
        function(s) drive(s.beacon, 1) end,
        function(s)
            if s.step == 0 then
                if drive(s.turret, 40) and once() then exu.SelectOne(s.turret) end
            elseif s.step == 1 then
                menu(s.turret, 1)
                if GetTime() - bot.since > 5 then drive(s.beacon, 15) end
            elseif s.step == 2 then
                order(s.turret, function() Goto(s.turret, "turret_post", 0) end)
            else shoot(s.foes, 45) end
        end,
        function(s)
            if s.step == 0 then
                if drive(s.recycler, 50) and once() then exu.SelectOne(s.recycler) end
            elseif s.step == 1 then menu(s.recycler, 0)
            elseif s.step == 2 then
                menu(s.recycler, 1)
                if GetTime() - bot.since > 5 then drive(s.beacon, 20) end
            elseif s.step == 3 then order(s.recycler, function() Goto(s.recycler, GetHandle("geyser_base"), 0) end, 60)
            elseif s.step == 4 then menu(s.recycler, 1)
            else shoot(s.foes, 25) end
        end,
        function(s)
            local w = s.built.avfigh
            if s.step == 0 then menu(s.recycler, 5)
            elseif s.step == 1 then menu(nil, 4, 1)
            elseif s.step == 2 then menu(w, "alt")
            elseif s.step == 3 then shoot(s.foes, 60)
            else
                order(w, function() Attack(w, s.foes[1], 0) end)
                shoot(s.foes, 60)
            end
        end,
        function(s)
            if s.step == 0 then menu(s.recycler, 6)
            elseif s.step == 1 then order(s.built.avmuf, function() Goto(s.built.avmuf, GetHandle(s.factorySite), 0) end, 60)
            else menu(s.built.avmuf, 1) end
        end,
        function(s)
            local rig = s.built.avcnst
            if s.step == 0 then menu(s.recycler, 8)
            elseif s.step == 1 then place(rig, 3, "abspow", 0, 0)
            elseif s.step == 2 then place(rig, 4, "abtowe", 0, -35)
            elseif s.step == 3 then place(rig, 5, "abcomm", -40, 25)
            elseif once(3) then
                if exu.GetSatState() == 1 then exu.DeactivateSatellite() else exu.ActivateSatellite() end
            end
        end,
        function(s) shoot(s.foes, 40) end,
    }

    function Update(dt)
        missionUpdate(dt)
        local t, s, player = GetTime(), CRTRN01_TEST.State(), me()
        if not player or not IsValid(player) then return end
        push()
        if s.stage ~= 6 then SetCurHealth(player, GetMaxHealth(player)) end -- a full ship takes no pod
        if s.won then
            if not bot.done then bot.done = t p("WON") end
            return
        end
        if s.stage ~= bot.stage or s.step ~= bot.step then
            if bot.stage == 6 and t - bot.since > 85 then p("STUCK no pod was picked up") end
            bot.stage, bot.step, bot.since, bot.acted, bot.keys, bot.site, bot.ordering, bot.place, bot.hold = s.stage, s.step, t, -100
            p("stage %d step %d scrap %d pilot %d", s.stage, s.step, GetScrap(1), GetPilot(1))
        elseif t - bot.since > 200 then
            bot.since = t
            p("STUCK stage %d step %d", s.stage, s.step)
        end
        if bot.hold then bot.hold() end
        if BOT_JUMP and s.stage > 1 and s.stage < BOT_JUMP then SetStage(BOT_JUMP) return end
        if t < bot.nextTick or (BOT_PATIENT and not CRTRN01_TEST.Quiet()) then return end
        bot.nextTick = t + 0.2
        if IsPerson(player) and s.stage ~= 9 and s.ride and IsValid(s.ride) then return walkInto(s.ride) end
        if play[s.stage] then play[s.stage](s) end
    end
end
