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

    local function put(h, x, z, dx, dz)
        local v = SetVector(x, 0, z)
        v.y = GetTerrainHeightAndNormal(v) + 3.0
        SetTransform(h, BuildDirectionalMatrix(v, SetVector(dx, 0, dz)))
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
    -- H beside an empty craft climbs in, as the lesson says.
    local function board(h)
        if drive(h, 5) and once(6) then key("48") end
    end
    -- Select a unit, then press menu keys on later ticks, as a player would.
    local function menu(h, ...)
        if bot.keys then
            if #bot.keys > 0 then
                exu.PressCommandMenuKey(table.remove(bot.keys, 1))
            else
                bot.keys = nil
            end
        elseif once(25) then
            exu.SelectOne(h)
            bot.keys = { ... }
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
    local function raise(rig, odf, dx, dz)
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
        function(s) if GetTime() - bot.since > 4 then board(s.ride) end end,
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
            if drive(pod, 1) and once(10) then
                p("on the pod: health %.0f/%.0f ammo %.0f/%.0f", GetCurHealth(me()), GetMaxHealth(me()), GetCurAmmo(me()), GetMaxAmmo(me()))
            end
        end,
        function(s) if s.step == 0 then drive("duel", 20) else shoot(s.duel, 12) end end,
        function(s) if exu.SetRadarState and once() then exu.SetRadarState(s.radar == 1 and 0 or 1) end end,
        function(s)
            if s.step == 0 then drive("foot", 5)
            elseif s.step == 1 then if once(6) then bot.expected = "aspilo" key("48") end
            elseif s.step == 2 then if GetTime() - bot.since > 6 and once() then KillPilot(s.tank) end
            else board(s.tank) end
        end,
        function(s) drive(s.beacon, 1) end,
        function(s)
            if s.step == 0 then
                if drive(s.turret, 40) and once() then exu.SelectOne(s.turret) end
            elseif s.step == 1 then
                menu(s.turret, 1)
                if GetTime() - bot.since > 5 then drive(s.beacon, 15) end
            elseif s.step == 2 then
                if once() then Goto(s.turret, "turret_post", 0) end
            else shoot(s.foes, 45) end
        end,
        function(s)
            if s.step == 0 then
                if drive(s.recycler, 50) and once() then exu.SelectOne(s.recycler) end
            elseif s.step == 1 then menu(s.recycler, 0)
            elseif s.step == 2 then
                menu(s.recycler, 1)
                if GetTime() - bot.since > 5 then drive(s.beacon, 20) end
            elseif s.step == 3 then if once() then Goto(s.recycler, GetHandle("geyser_base"), 0) end
            elseif s.step == 4 then menu(s.recycler, 1)
            else shoot(s.foes, 25) end
        end,
        function(s)
            local w = s.built.avfigh
            if s.step == 0 then menu(s.recycler, 5)
            elseif s.step == 1 then if once() then Goto(w, s.nav, 0) end
            elseif s.step == 2 then shoot(s.foes, 60)
            else
                if once() then Attack(w, s.foes[1], 0) end
                shoot(s.foes, 60)
            end
        end,
        function(s)
            if s.step == 0 then menu(s.recycler, 6)
            elseif s.step == 1 then if once(40) then Goto(s.built.avmuf, GetHandle(s.factorySite), 0) end
            else menu(s.built.avmuf, 1) end
        end,
        function(s)
            local rig = s.built.avcnst
            if s.step == 0 then menu(s.recycler, 8)
            elseif s.step == 1 then raise(rig, "abspow", 0, 0)
            elseif s.step == 2 then raise(rig, "abtowe", 0, 45)
            elseif s.step == 3 then raise(rig, "abcomm", 40, 0)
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
        if s.stage ~= 6 then SetCurHealth(player, GetMaxHealth(player)) end -- a full ship takes no pod
        if s.won then
            if not bot.done then bot.done = t p("WON") end
            return
        end
        if s.stage ~= bot.stage or s.step ~= bot.step then
            if bot.stage == 6 and t - bot.since > 85 then p("STUCK no pod was picked up") end
            bot.stage, bot.step, bot.since, bot.acted, bot.keys, bot.site = s.stage, s.step, t, -100, nil, nil
            p("stage %d step %d scrap %d pilot %d", s.stage, s.step, GetScrap(1), GetPilot(1))
        elseif t - bot.since > 200 then
            bot.since = t
            p("STUCK stage %d step %d", s.stage, s.step)
        end
        if BOT_JUMP and s.stage > 1 and s.stage < BOT_JUMP then SetStage(BOT_JUMP) return end
        if t < bot.nextTick or (BOT_PATIENT and not CRTRN01_TEST.Quiet()) then return end
        bot.nextTick = t + 0.2
        if play[s.stage] then play[s.stage](s) end
    end
end
