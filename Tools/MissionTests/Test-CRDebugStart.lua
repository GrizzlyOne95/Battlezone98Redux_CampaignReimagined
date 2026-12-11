-- BZR #1321: debug-only "start a mission at phase N" (Scripts/CRDebugStart.lua, CRCCARuntime config.debugPhases).
-- A stand-in bzfile serves campaignReimagined_debug.cfg; the misns1 and misns6 mock worlds
-- (Tools/MissionTests/Misns1Fixture.lua, Misns6Fixture.lua) run the real scripts. Run from the repository root:
--   lua5.1 Tools/MissionTests/Test-CRDebugStart.lua
assert(_VERSION == "Lua 5.1")
local checks = 0
local function check(ok, why) assert(ok, why); checks = checks + 1 end

local DIR = "C:\\Games\\Battlezone 98 Redux"
local CFG = DIR .. "\\campaignReimagined_debug.cfg"
local function fakeBzfile(text)
    local opened = 0
    local fs = {opened = function() return opened end}
    fs.GetWorkingDirectory = function() return DIR .. "\\" end
    fs.Open = function(path, mode)
        assert(mode == "r", "the debug cfg is only read")
        if path ~= CFG or text == nil then return nil end
        opened = opened + 1
        local lines, i = {}, 0
        for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
        return {Readln = function() i = i + 1; return lines[i] end, Close = function() end}
    end
    return fs
end

-- ------------------------------------------------------------------ the module on its own
local D = dofile("Scripts/CRDebugStart.lua")
check(D.FILE == "campaignReimagined_debug.cfg", "the cfg sits next to campaignReimagined_settings.cfg")
check(D.Path(fakeBzfile("")) == CFG, "the cfg path is the working directory's, trailing slash dropped")
local m, n = D.Parse("StartPhase=misns6:2")
check(m == "misns6" and n == 2, "StartPhase=<mission>:<n> parses")
m, n = D.Parse("  startphase = MISNS1 : 1   ; note")
check(m == "misns1" and n == 1, "spaces, case and a trailing comment are fine")
check(D.Parse("; StartPhase=misns6:2") == nil, "a commented-out line is ignored")
check(D.Parse("StartPhase=misns6") == nil and D.Parse("StartPhase=misns6:x") == nil, "a malformed line is ignored")
check(D.Parse("Other=1") == nil, "other keys are ignored")
m, n = D.Read(fakeBzfile("# tester notes\nStartPhase=misns1:1\nStartPhase=misns6:2\n"))
check(m == "misns6" and n == 2, "the last StartPhase line wins")
check(D.Read(fakeBzfile(nil)) == nil, "no cfg: no request")
check(D.Read({}) == nil, "a bzfile without Open: no request")
local phases = {[1] = {name = "one", apply = function() end}}
check(D.Requested("misns6", phases, false, fakeBzfile("StartPhase=misns6:1")) == 1, "a matching request")
check(D.Requested("misns6", phases, true, fakeBzfile("StartPhase=misns6:1")) == nil, "a network game never jumps")
check(D.Requested("misns1", phases, false, fakeBzfile("StartPhase=misns6:1")) == nil, "another mission's request")
check(D.Requested("misns6", phases, false, fakeBzfile("StartPhase=misns6:9")) == nil, "a phase the mission lacks")
check(D.Requested("misns6", nil, false, fakeBzfile("StartPhase=misns6:1")) == nil, "a mission with no phases")
check(D.Apply("x", {[1] = {name = "bad", apply = function() error("boom") end}}, 1, {}, {}) == false,
    "a failing phase reports false instead of raising")

-- ------------------------------------------------------------------ misns6
local F6 = dofile("Tools/MissionTests/Misns6Fixture.lua")
local function misns6(n, cfg)
    F6.reset()
    local fs = fakeBzfile(cfg)
    local p = {}
    for i = 1, n do p[i] = F6.makePeer(i, i, n > 1, {debugStart = {bzfile = fs}}) end
    F6.connect(); F6.run(1)
    return p, fs
end
local function printed(peer, text)
    local count = 0
    for _, c in ipairs(F6.callsOf(peer, "print")) do
        if tostring(c[2]):find(text, 1, true) then count = count + 1 end
    end
    return count
end

do -- no cfg: the stock start
    local p, fs = misns6(1, nil)
    F6.run(10)
    check(F6.count(p[1], "SetAIP") == 0, "misns6 without a cfg: no AIP before 120 s")
    check(fs.opened() == 0, "no cfg to open")
end
do -- phase 1: the AIP now
    local p = misns6(1, "StartPhase=misns6:1")
    F6.run(3)
    check(F6.count(p[1], "SetAIP", "crns6.aip") == 1, "misns6 phase 1 loads the Black Dog AIP at once")
    check(printed(p[1], "misns6 phase 1 (Black Dog AIP): applied") == 1, "the jump is logged once")
    check(F6.count(p[1], "DisplayMessage") >= 1, "the tester sees which phase started")
    p[1].env.Load(p[1].env.Save())
    F6.run(3)
    check(printed(p[1], "phase 1") == 1, "a load never applies the phase again")
end
do -- phase 2: at the command centre
    local p = misns6(1, "StartPhase=misns6:2")
    F6.run(3)
    local moved = F6.callsOf(p[1], "SetPosition")
    check(#moved == 1 and moved[1][2] == p[1].player, "misns6 phase 2 moves the player once")
    local pos = F6.posOf(p[1].player)
    check(pos.x == 2680 and pos.z == 101620, "the player stands on the command centre's mesa")
    check(p[1].env.Save().last_objective == true, "the body turns the last objective on")
    check(F6.count(p[1], "SetObjectiveOn", "abcafe8_i76building") == 1, "the command centre is marked")
    F6.run(300)
    check(p[1].env.Save().last_objective == true and not p[1].env.Save().lost, "300 s on, the mission runs on")
end
do -- co-op: never
    local p, fs = misns6(2, "StartPhase=misns6:2")
    F6.run(10)
    for i = 1, 2 do
        check(F6.count(p[i], "SetPosition") == 0 and printed(p[i], "[CRDebugStart]") == 0,
            "co-op peer " .. i .. " ignores the cfg")
    end
    check(F6.count(p[1], "SetAIP") == 0, "the co-op host keeps the stock AIP timer")
    check(fs.opened() == 0, "a network game does not even read the cfg")
end
do -- another mission's request
    local p = misns6(1, "StartPhase=misns1:1")
    F6.run(5)
    check(F6.count(p[1], "SetAIP") == 0 and printed(p[1], "[CRDebugStart]") == 0, "misns6 ignores misns1's line")
end

-- ------------------------------------------------------------------ misns1
local F1 = dofile("Tools/MissionTests/Misns1Fixture.lua")
local COLORADO = "avrecy1_recycler"
local function misns1(cfg)
    F1.reset()
    local p = F1.makePeer(1, 1, false, {debugStart = {bzfile = fakeBzfile(cfg)}})
    F1.connect(); F1.run(1)
    return p
end
local function routed(peer)
    for _, c in ipairs(F1.callsOf(peer, "Goto")) do
        if c[2] == COLORADO and (c[3] == "upperpath" or c[3] == "midpath" or c[3] == "lowerpath") then return true end
    end
    return false
end
do
    local p = misns1(nil)
    F1.run(60)
    check(not routed(p), "misns1 without a cfg: the convoy waits")
end
do
    local p = misns1("StartPhase=misns1:1")
    F1.run(3)
    check(routed(p), "misns1 phase 1 sends the Colorado down its pass at once")
end
do
    local p = misns1("StartPhase=misns1:2")
    F1.run(3)
    check(F1.count(p, "Damage", COLORADO) == 1 and not F1.alive(COLORADO), "misns1 phase 2 destroys the Colorado")
    check(p.env.Save().safety1 == true, "the body starts the base assault")
    check(F1.count(p, "SetAIP") == 1, "the base-assault AIP loads")
    F1.run(300)
    check(not p.env.Save().missionfail, "300 s on, the mission runs on")
end

print("CR debug start: " .. checks .. " checks passed")
