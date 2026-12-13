-- Faithful misns1 DLL-source port for stock Battlezone 98 Redux / Lua 5.1.
-- Source: Battlezone_Source/BZ1/from_bz2_dll_src/Misns1Mission.cpp
-- Source blob: 2777814cd482d24d7d9aed0ee4b76bb5c937f241.
-- Original disabled C++ is retained at the corresponding locations below.
-- Complete source and native serialization: References/Misns1Source/.
-- Single-player; no EXU/OpenShim or Campaign Reimagined helpers required.
-- CR co-op layer >>
-- Campaign Reimagined co-op layer (Docs/MISNS1_COOP.md). Everything between `-- CR ... >>` and `<<` is
-- the CR layer (shared runtime Scripts/CRCCARuntime.lua, restorations, Venus weather); outside it this file is
-- the faithful port above, byte for byte (Tools/Test-Misns1CoopSourceParity.py).
-- CR co-op layer <<
local M

local function NewState()
    local state = {}
    state.coloradoescapes = false
    state.halfwaywarn = false
    state.coloradodestroyed = false
    state.silodestroyed = false
    state.mufdestroyed = false
    state.retreat = false
    state.missionstart = false
    state.missionwon = false
    state.enterwarning = false
    state.trapset = false
    state.coloradosafe = false
    state.missionfail = false
    state.beginassault = false
    state.convoyseen = false
    state.convoyintrap = false
    state.pickpath = false
    state.cav1pathwarn1 = false
    state.cav1pathwarn2 = false
    state.cav2pathwarn1 = false
    state.cav2pathwarn2 = false
    state.cav3pathwarn1 = false
    state.cav3pathwarn2 = false
    state.cav4pathwarn1 = false
    state.cav4pathwarn2 = false
    state.finish = false
    state.cavalry = false
    state.cavsent = false
    state.cavpath1 = false
    state.cavpath2 = false
    state.cavpath3 = false
    state.cavpath4 = false
    state.coloradoreachedsafepoint = false
    state.possible1 = false
    state.possible2 = false
    state.newobjective = false
    state.escortretreat = false
    state.cindone = false
    state.cindone05 = false
    state.cindone1 = false
    state.cindone2 = false
    state.cindone3 = false
    state.cindone4 = false
    state.cindone5 = false
    state.cindone6 = false
    state.cindone7 = false
    state.cindone8 = false
    state.cindone08 = false
    state.cindone9 = false
    state.cindone10 = false
    state.cindone11 = false
    state.retreatpathset = false
    state.blockaderun = false
    state.aw1amade = false
    state.aw1bmade = false
    state.aw1cmade = false
    state.aw2amade = false
    state.aw2bmade = false
    state.aw2cmade = false
    state.aw3amade = false
    state.aw3bmade = false
    state.aw3cmade = false
    state.du1amade = false
    state.du1bmade = false
    state.safety1 = false
    state.startconvoy = 9999999999.0
    state.wave1 = 999999999.0
    state.cintime = 9999999999.0
    state.cintime05 = 99999999.0
    state.cintime2 = 9999999999.0
    state.cintime3 = 9999999999.0
    state.cintime4 = 9999999999.0
    state.cintime5 = 9999999999.0
    state.cintime6 = 9999999999.0
    state.cintime7 = 9999999999.0
    state.cintime8 = 9999999999.0
    state.cintime9 = 9999999999.0
    state.cintime09 = 999999999999.0
    state.cintime10 = 9999999999.0
    state.cintime11 = 9999999999.0
    state.cintime12 = 99999.0
    state.aw1at = 99999999999.0
    state.aw1bt = 99999999999.0
    state.aw1ct = 99999999999.0
    state.aw2at = 99999999999.0
    state.aw2bt = 99999999999.0
    state.aw2ct = 99999999999.0
    state.aw3at = 99999999999.0
    state.aw3bt = 99999999999.0
    state.aw3ct = 99999999999.0
    state.du1at = 99999999999.0
    state.du1bt = 99999999999.0
    state.colorado = nil
    state.ef1 = nil
    state.ef2 = nil
    state.ef3 = nil
    state.et1 = nil
    state.et2 = nil
    state.et3 = nil
    state.et4 = nil
    state.silo = nil
    state.muf = nil
    state.svrec = nil
    state.player = nil
    state.geyser = nil
    state.geyser2 = nil
    state.guntower = nil
    state.walker1 = nil
    state.walker2 = nil
    state.walker3 = nil
    state.walkcam1 = nil
    state.walkcam2 = nil
    state.walkcam3 = nil
    state.hidcam1 = nil
    state.hidcam2 = nil
    state.hidcam3 = nil
    state.basecam = nil
    state.cav1 = nil
    state.cav2 = nil
    state.cav3 = nil
    state.cav4 = nil
    state.cav5 = nil
    state.scav1 = nil
    state.scav2 = nil
    state.aw1a = nil
    state.aw1b = nil
    state.aw1c = nil
    state.aw2a = nil
    state.aw2b = nil
    state.aw2c = nil
    state.aw3a = nil
    state.aw3b = nil
    state.aw3c = nil
    state.du1a = nil
    state.du1b = nil
    state.hostile = nil
    state.ambase = nil
    state.path = 0
    state.cav = 0
    state.aud20 = 0
    state.aud21 = 0
    state.aud22 = 0
    state.aud23 = 0
    state.aud1 = 0
    -- Per-outcome latches suppress repeated engine requests while preserving
    -- the source's order if multiple outcome conditions coincide in one frame.
    state.success_called = false
    state.escape_failure_called = false
    state.recycler_failure_called = false
    return state
end
M = NewState()

-- CR pilot mode >>
-- N64 Pilot Mode branch (Battlezone 64 table 17, byte g_800B93D5), behind the PDA Pilot Mode toggle; single
-- player only (the CCA runtime owns PlayerPilotMode: Pilot.Mode is its config.pilotMode). Port of
-- Battlezone_Z64Tools redux_lua/n64ms1.lua, which follows mission_scripts m17_misns1.c (C line numbers below).
-- N64 labels map to this BZN by position (Docs/PILOT_MODE_N64_LABELS.md, "m17_misns1"): label 4 = Colorado
-- (avrecy1_recycler), 18 = svrecy2_recycler, 23/26 = the towers abtowe0_turret/abtowe3_turret, 13 = walkcam1,
-- 14/12/10 = hidcamupper/hidcammiddle/hidcamlower. This region sits before the co-op runtime region so its
-- natives are the engine's, not the runtime's shadows.
-- Adaptations: the recycler builds the CR Soviet pods (ssprepa/sspammo, its own build items; N64 sprepa/spammo);
-- the howitzer drives to the last point of N64 path 26 (the route's waypoints are not in the CR map); the
-- howitzer-lost debrief reuses misns1l2.des (N64 text 395). Not ported: the intro voice 553, the 554 voice, the
-- objective-text swaps (OBJ500 hold, OBJ502) and the 434/435 debrief swaps.
local Pilot = {}
Pilot.Branch = nil -- CRPilotBranch, set once crreqfix has added the mod paths (CR co-op runtime region)
Pilot.FIGHTERS = 6
Pilot.FIGHTER_SPOTS = { -- C 314-318: paths 27-31 (the CR map has no paths for them), labels-doc coordinates
    { 1933, 98543 }, { 1917, 98547 }, { 1951, 98541 }, { 1917, 98525 }, { 1933, 98523 },
}
Pilot.HOWITZER_START = { 2817, 101123 } -- C 419: path 25
Pilot.HOWITZER_GOAL = { 3815, 100219 }  -- C 420: path 26 ends here (it starts at 2827, 101084)

function Pilot.Valid(h) return h ~= nil and IsValid(h) end

function Pilot.Spot(x, z)
    return SetVector(x, GetTerrainHeightAndNormal(SetVector(x, 0, z)), z)
end

function Pilot.State()
    local P = M.pilot
    if not P then
        P = Pilot.Branch.NewState()
        M.pilot = P
    end
    return P
end

-- C 219-271: player-team units built in Pilot Mode fill the N64 slots.
function Pilot.AddObject(h)
    if GetTeamNum(h) ~= 1 then return end
    local PB = Pilot.Branch
    local P = Pilot.State()
    if not PB.Claim(P, h) then return end
    local alive = PB.alive
    local player = GetPlayerHandle()
    if IsOdf(h, "svscav") then -- C 222-229
        if not alive(P.scav1) then P.scav1 = h
        elseif not alive(P.scav2) then P.scav2 = h end
    elseif IsOdf(h, "svfigh") then -- C 230-255
        for i = 1, Pilot.FIGHTERS do
            if not alive(P["f" .. i]) then P["f" .. i] = h; break end
        end
        if alive(player) then Follow(h, player, 1) end -- pilot-order: once, re-sent by FollowPlayer every 30 s
    elseif IsOdf(h, "svtank") then -- C 311-312, 356-363: the two start tanks follow the player
        for _, key in ipairs({ "t1", "t2" }) do
            if not alive(P[key]) then
                P[key] = h
                if alive(player) then Follow(h, player, 1) end -- pilot-order: once, re-sent by FollowPlayer every 30 s
                break
            end
        end
    else -- C 256-267: the pods the recycler builds re-arm the supply request
        PB.NoteSupply(P, h, "ssprepa", "sspammo")
        PB.NoteSupply(P, h, "sprepa", "spammo")
    end
end

-- C 275-1205, run by PlayerPilotMode.Update while the toggle is on.
function Pilot.Update()
    local PB = Pilot.Branch
    local alive = PB.alive
    local player = GetPlayerHandle()
    if not M.missionstart or not alive(player) then return end -- the stock opening (dropship) has not landed yet
    local P = Pilot.State()
    local now = GetTime()
    local rec, col = M.svrec, M.colorado

    if not P.started then -- C 310-366
        P.started = true
        P.tower1, P.tower2 = GetHandle("abtowe0_turret"), GetHandle("abtowe3_turret") -- C 364-365
        -- The body builds two svtank and one svfigh; Pilot Mode adds fighters up to six. A toggle mid-mission
        -- tops up what is missing at the same start spots.
        local have = 0
        for i = 1, Pilot.FIGHTERS do
            if alive(P["f" .. i]) then have = have + 1 end
        end
        for i = 1, Pilot.FIGHTERS - have do
            local spot = Pilot.FIGHTER_SPOTS[i]
            if not spot then break end
            local h = BuildObject("svfigh", 1, Pilot.Spot(spot[1], spot[2]))
            if h then Pilot.AddObject(h) end
        end
        if not M.pickpath then M.startconvoy = M.startconvoy - 150 end -- C 326-331: first attack +30 s, not +180 s
    end
    PB.Lock(P, now)
    PB.KeepSpots(P, now) -- CR adaptation: re-send the howitzer's Goto
    PB.WatchSupply(P, player) -- C 375-395

    -- C 398-406: the howitzer lost after it was called in fails the mission. Armed only once seen alive.
    if alive(P.how) then P.howSeen = true end
    if P.howArmed and P.howSeen and not P.howFailed and not alive(P.how) then
        P.howFailed = true
        if not (M.missionwon or M.success_called or M.escape_failure_called or M.recycler_failure_called) then
            FailMission(now + 5, "misns1l2.des")
        end
    end

    -- C 408-465: Colorado dead -> a howitzer shells the two towers, then the way is clear.
    if not alive(col) then P.recLost = true end
    if not alive(P.tower1) then P.hit1 = false end
    if not alive(P.tower2) then P.hit2 = false end
    if P.recLost and not P.howBuilt and not P.howFailed then -- C 416-424 (m_140 latch)
        P.howBuilt = true
        local from, goal = Pilot.HOWITZER_START, Pilot.HOWITZER_GOAL
        P.how = BuildObject("svartl", 1, Pilot.Spot(from[1], from[2]))
        if P.how then
            PB.AssignSpot(P, P.how, { goal[1], goal[2] }) -- CR adaptation: the Goto is re-sent by KeepSpots until it arrives or deploys
            SetObjectiveOn(P.how) -- C 674-692
            P.howArmed, P.howSeen = true, alive(P.how)
        end
    end
    if alive(P.how) and not P.howDone then -- C 425-465
        if not P.hit1 and not P.hit2 then
            local deployed = IsDeployed(P.how)
            if alive(P.tower1) then
                if deployed then P.hit1 = true; Attack(P.how, P.tower1, 1) end -- pilot-order: once, Attack on a fixed target persists until it dies
            elseif alive(P.tower2) then
                if deployed then P.hit2 = true; Attack(P.how, P.tower2, 1) end -- pilot-order: once, Attack on a fixed target persists until it dies
            end
        end
        if not alive(P.tower1) and not alive(P.tower2) then
            P.howArmed, P.howDone = false, true
            SetObjectiveOff(P.how)
        end
    end

    -- C 467-505: the wingmen follow on a craft change and every 30 s.
    local wingmen = {}
    for i = 1, Pilot.FIGHTERS do
        if P["f" .. i] ~= nil then wingmen[#wingmen + 1] = P["f" .. i] end
    end
    for _, key in ipairs({ "t1", "t2" }) do
        if P[key] ~= nil then wingmen[#wingmen + 1] = P[key] end
    end
    PB.FollowPlayer(P, wingmen, player, now, 30)

    -- C 507-598: the Soviet recycler queue. Scavengers first (topped up), then pods, then fighters.
    if alive(rec) then
        if not alive(P.scav1) or not alive(P.scav2) then -- C 508-535
            if PB.Ready(rec) then
                if GetScrap(1) < 4 then AddScrap(1, 4) end
                if GetPilot(1) == 0 then AddPilot(1, 1) end
                if GetScrap(1) >= 4 and GetPilot(1) > 0 then Build(rec, "svscav", 1) end
            end
        elseif PB.BuildSupply(P, rec, "ssprepa", "sspammo") then -- C 536-559: a pod request holds the queue
        else -- C 571-598: rebuild into an empty fighter slot
            local missing = false
            for i = 1, Pilot.FIGHTERS do
                if not alive(P["f" .. i]) then missing = true; break end
            end
            if missing and PB.Ready(rec) and GetScrap(1) >= 6 and GetPilot(1) > 0 then
                Build(rec, "svfigh", 1)
            end
        end
    end

    -- C 801-805: contact with the enemy turns the three route navs off.
    if M.retreat and not P.navsOff then
        P.navsOff = true
        for _, key in ipairs({ "hidcam1", "hidcam2", "hidcam3" }) do
            if Pilot.Valid(M[key]) then SetObjectiveOff(M[key]) end
        end
    end
    -- C 1097-1123: the convoy reaches the first nav; the route's exit nav is marked and the walker joins it.
    if not P.arrived and alive(col) and Pilot.Valid(M.walkcam1) and GetDistance(col, M.walkcam1) < 70 then
        P.arrived = true
        local nav = M.hidcam3
        if M.path == 0 then nav = M.hidcam1 elseif M.path == 1 then nav = M.hidcam2 end
        if Pilot.Valid(nav) then SetObjectiveOn(nav) end
    end
    -- CR adaptation: the walker's Goto to the cut-off nav (sent once on the cart) is re-sent every 10 s until it is there.
    if P.arrived and Pilot.Valid(M.walkcam1) then PB.KeepGoto(P, "walker1", M.walker1, M.walkcam1, now, 40) end -- inside the trapset trigger (< 50 m)
end

Pilot.Mode = {
    update = function() return Pilot.Update() end,
    addObject = function(h) return Pilot.AddObject(h) end,
    enable = function() Pilot.Branch.Adopt(Pilot.State(), Pilot.AddObject) end,
    disable = function() Pilot.Branch.Release(Pilot.State()) end,
}
-- CR pilot mode <<
-- CR co-op runtime >>
-- Offline and co-op share this adapter (Scripts/CRCCARuntime.lua); the faithful tests set CR_TEST_FAITHFUL.
-- Lexical wrappers affect this mission only. Docs/MISNS1_COOP.md lists every wrapped call and restoration.
-- Each RESTORED_* flag switches one cut-content restoration off (Docs/MISNS1_COOP.md, "Restored content").
local RESTORED_CINEMATIC, RESTORED_ESCORTS, RESTORED_CAVALRY, RESTORED_DISPATCH = true, true, true, true
local Restored
if not CR_TEST_FAITHFUL then require("crreqfix").Initialize({"campaignReimagined", "3686673790"}) end -- the asset searcher cuts module names to 11 chars
Pilot.Branch = not CR_TEST_FAITHFUL and require("CRPilotBranch") or nil -- after the asset searcher is fixed
-- The dropship opening (Scripts/CRDropIn.lua, Docs/MISNS1_COOP.md "Dropship opening"), offline and co-op: one CCA svdrop
-- lands the Soviet recycler and every human's craft at the stock start, and the stock body waits for it (Update returns
-- before the body, so the briefing, the AIP, every timer and the opening film start at the landing). A missing module or
-- missing ship art falls back to the stock start. The plan rides the runtime's ordered stream as the presentation ops
-- below, so a guest without the module still acknowledges them. Natives here are the engine's, not the shadows below.
local DropIn
if not CR_TEST_FAITHFUL then
    local okDropIn, module = pcall(require, "CRDropIn")
    if okDropIn then DropIn = module else print("[misns1] stock opening: CRDropIn unavailable: " .. tostring(module)) end
end
local dropOps = {}
for _, op in ipairs({ "DropShip", "DropCrew", "DropGo" }) do
    dropOps[op] = function(...)
        if DropIn then
            M.dropin = M.dropin or {}
            DropIn.Apply(M.dropin, op, ...)
        end
    end
end
local function DropStart(R)
    if not DropIn then return end
    DropIn.Configure({
        present = R.Present, exu = R.Exu, log = print, owner = "mission:misns1-dropship",
        isNetwork = R.Coop.IsNetworkGame, isLeader = R.Coop.IsAuthority,
        myTeam = R.Coop.GetLocalTeam, player = R.Native.GetPlayerHandle,
        forEachHuman = function(fn) R.Coop.ForEachPlayerHandle(function(h) fn(h) end) end,
        cameraReady = R.CameraReady, cameraObject = R.CameraObject,
        cameraFinish = R.CameraFinish, cameraCancelled = function() return R.CameraCancelled() or (not R.Coop.IsNetworkGame() and R.CameraSkipped()) end,
    })
    DropIn.Reset()
end
local function DropFlat(h)
    local pos = GetPosition(h)
    return { x = pos.x, z = pos.z }
end
-- Leader: true while the stock body must wait (the ship descending, its ramps opening). The drop keeps running
-- after the release (cargo driving out, ramps folding, lift-off) alongside the mission.
local function DropUpdate(R)
    if not DropIn then return false end
    if not M.dropin then
        if M.missionstart then return false end -- a save from before the opening: the mission is already under way
        M.dropin = {}
        local recy = GetHandle("svrecy2_recycler")
        -- The stock player spot: the authored user tank. In co-op the humans start elsewhere and it is a plain team 1 tank.
        local spot = GetHandle("svtank0_wingman")
        if not IsValid(spot) then spot = R.Native.GetPlayerHandle() end
        if not (IsValid(recy) and IsValid(spot)) then
            print("[misns1] stock opening: recycler or player spot missing")
            M.dropin.phase = "done"
            return false
        end
        local pr, ps = DropFlat(recy), DropFlat(spot)
        local exclude, humans = { [recy] = true, [spot] = true }, {}
        R.Coop.ForEachPlayerHandle(function(h) humans[h] = true; exclude[h] = true end)
        local teams = {}
        R.Coop.ForEachHumanTeam(function(team) teams[#teams + 1] = team end)
        table.sort(teams)
        local cargo = { { h = recy, goal = pr, slot = "recycler" } }
        if not humans[spot] then cargo[#cargo + 1] = { h = spot, goal = ps } end
        -- The stock body builds two turrets, two tanks and a fighter on these paths at the landing; turr1/turr2 sit
        -- 52-73 m north of the anchor, inside the 70-90 m landing ring, so the ship came down on the turrets.
        local keepClear = {}
        for _, path in ipairs({ "turr1", "turr2", "tank1", "tank2", "figh1" }) do
            local ok, pos = pcall(GetPosition, path)
            if ok and (type(pos) == "userdata" or type(pos) == "table") then keepClear[#keepClear + 1] = { x = pos.x, z = pos.z } end
        end
        local begun = pcall(DropIn.Begin, M.dropin, { profile = "svdrop", exclude = exclude, keepClear = keepClear, ships = {
            { anchor = { x = (pr.x + ps.x) / 2, z = (pr.z + ps.z) / 2 }, delay = 0, crew = teams, cargo = cargo },
        } })
        if not begun then
            -- Whatever was built goes; the stock opening runs.
            pcall(DropIn.Abort, M.dropin)
            M.dropin.phase = "done"
            return false
        end
    end
    return DropIn.Update(M.dropin)
end
-- Every frame the body does not run for this peer: a guest holds its own craft in the hold, and a co-op warn state
-- (host gone, late joiner, bad team) takes the drop down so no peer stays locked.
local function DropStandby(R)
    if not (DropIn and M.dropin) or M.dropin.phase == "done" then return end
    local coop = R.Coop
    if coop.IsNetworkGame() then
        if coop.HasLeaderDeparted() or coop.HasUnsupportedPlayerTeam() or coop.HasLateJoiners() then
            pcall(DropIn.Abort, M.dropin)
            return
        end
        if not coop.IsSessionReady() then return end
    end
    if not coop.IsAuthority() then DropIn.Update(M.dropin) end
end
-- BZR #1323, highland route: the plateau of the CCA base (about 189 m) and the Soviet base (about 66 m) are split by a
-- highland ridge that peaks near 380 m on the straight line between them (Missions/misns1.hg2). crns1b.aip's
-- attack_enemy_base_priority sends what the factory builds along that line, over the highland and into the rear of
-- the Soviet base. The owner's rule: only scripted attacks come that way. Host only: combat craft the AIP builds at
-- the factory (within 150 m of it, once the body has loaded its AIP) take crs1_canyon (lowerpath down off the plateau
-- and west, then south down the valley to the base front) and go back to the AIP at its end. Everything the script
-- builds or names (the factory waves, the escorts, the cavalry) keeps its stock orders. State: M.crcca.highland.
local HighlandRoute = {}
do
    local PATH, END_X, END_Z = "crs1_canyon", 1880, 98730 -- the path's last point (Test-Misns1HighlandRoute.py)
    local NEAR_FACTORY, ARRIVED, GIVE_UP, CHECK = 150, 80, 420, 1
    local COMBAT = { bvraz = true, bvtank = true, bvltnk = true, bvhraz = true, bvwalk = true, bvfigh = true,
        bvrckt = true, bvhtnk = true, bvapc = true }
    local SCRIPTED = { "ef1", "ef2", "ef3", "et1", "et2", "et3", "et4", "cav1", "cav2", "cav3", "cav4", "cav5" }
    local function Alive(h) return h ~= nil and h ~= 0 and IsValid(h) and IsAlive(h) end
    local function Odf(h) return string.lower(tostring(GetOdf(h) or "")):gsub("%.odf$", "") end
    local function Flat(h, x, z)
        local p = GetPosition(h)
        if not p then return math.huge end
        local dx, dz = p.x - x, p.z - z
        return math.sqrt(dx * dx + dz * dz)
    end
    local function Find(list, h)
        for i, entry in ipairs(list) do if entry.h == h then return i end end
    end
    local function Data(R)
        local s = R.State()
        s.highland = s.highland or { pending = {}, units = {}, scripted = {}, next = 0 }
        return s.highland
    end
    local function Armed()
        return M ~= nil and (M.coloradosafe == true or M.safety1 == true)
    end
    function HighlandRoute.AddObject(R, h)
        if not R.Coop.IsAuthority() or not Armed() then return end
        local d = Data(R)
        if d.loading or not R.PathExists(PATH) then return end
        if Find(d.pending, h) or Find(d.units, h) or Find(d.scripted, h) then return end
        d.pending[#d.pending + 1] = { h = h }
    end
    -- A unit the script built (hooks.built: the factory waves and every other scaled spawn) is never routed.
    function HighlandRoute.Scripted(R, h)
        local d = Data(R)
        local i = Find(d.pending, h)
        if i then table.remove(d.pending, i) end
        if not Find(d.scripted, h) then d.scripted[#d.scripted + 1] = { h = h } end
    end
    local function Release(unit)
        if not Alive(unit.h) then return end
        Stop(unit.h, 0) -- commandable again: the AIP takes it back at the base front
        SetIndependence(unit.h, 1)
    end
    local function Scripted(d, h)
        if Find(d.scripted, h) then return true end
        for _, key in ipairs(SCRIPTED) do if M[key] == h then return true end end
        return false
    end
    function HighlandRoute.Update(R, authority)
        if not authority then return end
        local d = Data(R)
        d.loading = nil
        local now = GetTime()
        if #d.pending > 0 then
            local factory = M and M.muf
            for _, entry in ipairs(d.pending) do
                local h = entry.h
                if Alive(h) and Alive(factory) and GetTeamNum(h) == 5 and COMBAT[Odf(h)] and not Scripted(d, h)
                    and GetDistance(h, factory) <= NEAR_FACTORY then
                    Goto(h, PATH, 1)
                    d.units[#d.units + 1] = { h = h, since = now }
                end
            end
            d.pending = {}
        end
        if now < (d.next or 0) then return end
        d.next = now + CHECK
        local keep = {}
        for _, unit in ipairs(d.units) do
            if Alive(unit.h) then -- the dead just leave the route
                if Flat(unit.h, END_X, END_Z) <= ARRIVED or now - (unit.since or now) >= GIVE_UP then
                    Release(unit)
                else
                    keep[#keep + 1] = unit
                end
            end
        end
        d.units = keep
        local scripted = {}
        for _, entry in ipairs(d.scripted) do if Alive(entry.h) then scripted[#scripted + 1] = entry end end
        d.scripted = scripted
    end
    -- A load drops the queue and ignores the engine's object callbacks until the next update.
    function HighlandRoute.Load(R)
        local d = Data(R)
        d.pending, d.loading, d.next = {}, true, 0
    end
end
-- Debug only (BZR #1321, Docs/DEBUG_START_PHASE.md): a tester's campaignReimagined_debug.cfg line
-- StartPhase=misns1:<n> jumps here after the first frame, single player only. Players never have that file.
local DebugPhases = {
    -- The Colorado convoy leaves now instead of 180 s in (the body picks its pass next frame).
    [1] = { name = "convoy", apply = function(M) M.startconvoy = GetTime() end },
    -- The Colorado is destroyed before it escapes: next frame the body loads misn14.aip and marks the silo and
    -- factory (the base assault).
    [2] = { name = "base assault", apply = function(M)
        assert(IsAlive(M.colorado), "the Colorado is already gone")
        Damage(M.colorado, 1000000)
    end },
}
local campaignRuntime = not CR_TEST_FAITHFUL and require("CRCCARuntime").Create(function() return M end, {
    cameraTarget = function(h) return DropIn and DropIn.StandIn and DropIn.StandIn(h) or h end, -- a guest's own copy of a flying dropship
    id = "misns1", leaderTeam = 1, enemyTeam = 5, mapEnemyTeam = 2, blackDogUnits = true,
    rallyPoints = { [0] = "svrecy2_recycler" },
    -- Factory reinforcements and the cavalry wave are the scaled spawns; scavengers and turrets are not.
    scaledOdfs = { avfigh = true, avtank = true },
    fallbackEntries = { "cavpath1", "cavpath2" },
    failDes = "misns1l2.des",
    debugPhases = DebugPhases,
    pilotMode = Pilot.Mode,
    wonFlags = { "missionwon" },
    endedFlags = { "success_called", "escape_failure_called", "recycler_failure_called" },
    holdCamera = true, -- the loss shot is one CameraObject call; hold it for every peer
    weather = { module = "CRVenusWeather", sites = "CRVenusSitesS1", startLevel = 1, targetLevel = 2,
        beats = function(venus, state, s)
            local beats = s.venusBeats
            if beats == nil then beats = {}; s.venusBeats = beats end
            if (not beats.rising) and (state.retreat or state.safety1) then
                beats.rising = true
                venus.SetTargetLevel(3)
            end
            if (not beats.storm) and state.cavalry then
                beats.storm = true
                venus.SetTargetLevel(4)
            end
            if (not beats.easing) and state.missionwon then
                beats.easing = true
                venus.SetTargetLevel(2)
            end
        end },
    presentationOps = dropOps,
    hooks = {
        start = function(R) DropStart(R) end,
        built = function(R, h, request)
            HighlandRoute.Scripted(R, h)
            if Restored then Restored.Built(h, request) end
        end,
        addObject = function(R, h) HighlandRoute.AddObject(R, h) end,
        update = function(R, _, authority) HighlandRoute.Update(R, authority) end,
        load = function(R)
            if Restored then Restored.OnLoad() end
            if DropIn then DropIn.OnLoad(M.dropin) end
            HighlandRoute.Load(R)
        end,
    },
})
local RESTORED = campaignRuntime ~= nil and campaignRuntime ~= false
local BuildObject = campaignRuntime and campaignRuntime.Spawn or BuildObject
local IsValid = campaignRuntime and campaignRuntime.IsValid or IsValid
local IsAlive = campaignRuntime and campaignRuntime.IsAlive or IsAlive
local GetDistance = campaignRuntime and campaignRuntime.GetDistance or GetDistance
local GetNearestEnemy = campaignRuntime and campaignRuntime.GetNearestEnemy or GetNearestEnemy
local SetScrap = campaignRuntime and campaignRuntime.SetScrap or SetScrap
local SetAIP = campaignRuntime and campaignRuntime.SetAIP or SetAIP
local Goto = campaignRuntime and campaignRuntime.Goto or Goto
local Follow = campaignRuntime and campaignRuntime.Follow or Follow
local Attack = campaignRuntime and campaignRuntime.Attack or Attack
local SetIndependence = campaignRuntime and campaignRuntime.SetIndependence or SetIndependence
local AudioMessage = campaignRuntime and campaignRuntime.AudioMessage or AudioMessage
local CameraReady = campaignRuntime and campaignRuntime.CameraReady or CameraReady
local CameraPath = campaignRuntime and campaignRuntime.CameraPath or CameraPath
local CameraObject = campaignRuntime and campaignRuntime.CameraObject or CameraObject
local CameraFinish = campaignRuntime and campaignRuntime.CameraFinish or CameraFinish
local CameraCancelled = campaignRuntime and campaignRuntime.CameraCancelled or CameraCancelled
local SetObjectiveName = campaignRuntime and campaignRuntime.SetObjectiveName or SetObjectiveName
local SetObjectiveOn = campaignRuntime and campaignRuntime.SetObjectiveOn or SetObjectiveOn
local ClearObjectives = campaignRuntime and campaignRuntime.ClearObjectives or ClearObjectives
local AddObjective = campaignRuntime and campaignRuntime.AddObjective or AddObjective
local RemoveObject = campaignRuntime and campaignRuntime.RemoveObject or RemoveObject
local SucceedMission = campaignRuntime and campaignRuntime.SucceedMission or SucceedMission
local FailMission = campaignRuntime and campaignRuntime.FailMission or FailMission
-- Restored convoy escorts: the DLL removes the two extra tank followers (et3, et4) at startup; with the
-- restoration on they stay and follow Colorado like the other escorts.
if RESTORED and RESTORED_ESCORTS then
    local removeObject = RemoveObject
    RemoveObject = function(h)
        if h ~= nil and (h == M.et3 or h == M.et4) then return end
        return removeObject(h)
    end
end
-- CR co-op runtime <<
local function Valid(h)
    return h ~= nil and h ~= 0 and IsValid(h)
end

-- BUG FIX: removed escorts and never-created camera pods have no position.
-- Return infinity for missing handles so they cannot trip proximity warnings;
-- every valid-handle distance and all source thresholds remain unchanged.
local function MissionDistance(from, to)
    if not Valid(from) or to == nil or to == 0 then return math.huge end
    if type(to) ~= "string" and not Valid(to) then return math.huge end
    return GetDistance(from, to)
end

local function NearestEnemy(h)
    if Valid(h) then return GetNearestEnemy(h) end
    return nil
end

-- BUG FIX: the source removes et3 at startup but later commands it to follow.
-- Skip calls on absent craft/targets; do not replace that cut escort or change
-- any surviving escort's command. The same guard covers destruction mid-flight.
local function MissionGoto(h, where, priority)
    if Valid(h) and (type(where) == "string" or Valid(where)) then
        Goto(h, where, priority)
    end
end

local function MissionFollow(h, target, priority)
    if Valid(h) and Valid(target) then Follow(h, target, priority) end
end

local function MissionAttack(h, target)
    if Valid(h) and Valid(target) then Attack(h, target) end
end

local function Independence(h, level)
    if Valid(h) then SetIndependence(h, level) end
end

local function ObjectiveOn(h)
    if Valid(h) then SetObjectiveOn(h) end
end

local function ObjectiveName(h, name)
    if Valid(h) then SetObjectiveName(h, name) end
end

local function MissionRemove(h)
    if Valid(h) then RemoveObject(h) end
end

-- BUG FIX: scavenger/turret creation could use a removed factory as its
-- position. Never invent a replacement spawn point. Valid factories still
-- produce the exact source units at the exact source times. A still-valid wreck
-- remains a usable position as in the source; only missing objects are skipped.
-- Caller latches still advance, so these are one-shot attempts.
local function BuildAtFactory(odf, team, factory)
    if Valid(factory) then
        return BuildObject(odf, team, factory)
    end
    return nil
end

local function AudioDone(message)
    if message == nil or message == 0 then return true end
    return IsAudioMessageDone(message)
end
-- CR restored content >>
-- Content the DLL cut, restored in the CR layer only (Docs/MISNS1_COOP.md lists each one with the cut block it
-- comes from). Everything is gated by a RESTORED_* flag and by the map actually carrying the object or path,
-- so a map without them runs the faithful mission.
Restored = {}
if campaignRuntime then
    MissionDistance = campaignRuntime.WrapDistance(MissionDistance)
    local runtime = campaignRuntime
    -- {from, to, kind, subject or path, a, b, c-or-target}. The DLL's walkcam2/walkcam3 shots are skipped
    -- (those pods stay cut); walkcam1 holds until the approach shot. geyser2 does not exist: the geyser stands in.
    local CINEMATIC = {
        { 0.0, 11.1, "path", "cinpath3", 200, 600, "svrec" },
        { 11.1, 20.0, "path", "cinpath4", 300, 500, "colorado" },
        { 20.0, 27.0, "path", "geyserpath", 500, 5000, "geyser" },
        { 27.0, 29.0, "object", "hidcam1", 1100, 300, 200 },
        { 29.0, 31.0, "object", "hidcam2", 300, 200, 1500 },
        { 31.0, 33.0, "object", "hidcam3", 600, 1000, 300 },
        { 33.0, 44.0, "object", "walker1", -1200, 1500, 1100 },
        { 44.0, 50.0, "object", "walkcam1", 500, 300, 1200 },
        { 50.0, 60.0, "path", "approach", 400, 5000, "hidcam3" },
        { 60.0, 66.0, "path", "cinpath1", 300, 500, "muf" },
    }
    local function State()
        local s = runtime.State()
        s.r = s.r or {}
        return s.r
    end
    local function Available(shot)
        if shot[3] == "path" then
            local target = M[shot[7]]
            if shot[7] == "geyser" and Valid(M.geyser2) then target = M.geyser2 end
            return runtime.PathExists(shot[4]) and Valid(target), target
        end
        return Valid(M[shot[4]]), M[shot[4]]
    end
    function Restored.Cinematic(r)
        if not RESTORED_CINEMATIC or r.cinDone then return end
        local now = GetTime()
        if not r.cinT0 then
            -- The shipped map carries only some of the cinematic's paths: the film runs from its first to its
            -- last shot the map can actually show, and does not start at all when none can.
            local first, last
            for _, shot in ipairs(CINEMATIC) do
                if (Available(shot)) then first = first or shot[1]; last = shot[2] end
            end
            if not first then r.cinDone = true; return end
            r.cinT0, r.cinEnd = now - first, last
            CameraReady()
        end
        local t = now - r.cinT0
        -- Shared and unskippable in a network game (CameraCancelled is false there); skippable offline.
        if t >= r.cinEnd or CameraCancelled() then
            r.cinDone = true
            CameraFinish()
            return
        end
        for _, shot in ipairs(CINEMATIC) do
            if t >= shot[1] and t < shot[2] then
                local ok, target = Available(shot)
                if ok then
                    if shot[3] == "path" then CameraPath(shot[4], shot[5], shot[6], target)
                    else CameraObject(target, shot[5], shot[6], shot[7], target) end
                end
                return
            end
        end
    end
    function Restored.Escorts(r)
        -- Cut: Follow(et3, colorado, 1); Follow(et4, colorado, 1); SetIndependence(et3/et4, 1).
        if not RESTORED_ESCORTS or r.escorts or not M.pickpath then return end
        r.escorts = true
        MissionFollow(M.et3, M.colorado, 1)
        MissionFollow(M.et4, M.colorado, 1)
        Independence(M.et3, 1)
        Independence(M.et4, 1)
    end
    function Restored.Cavalry(r)
        -- Cut: cav4 and cav5 (two more avtank at cavspawn), their route Goto, and their share of the
        -- walkcam1 route-1 warning ("misns118"). The route-2 warning needs walkcam2, which stays cut.
        if not RESTORED_CAVALRY or not M.cavalry then return end
        if not r.cav45 then
            r.cav45 = true
            M.cav4 = BuildObject("avtank", 2, "cavspawn")
            M.cav5 = BuildObject("avtank", 2, "cavspawn")
        end
        if M.cavsent and not r.cav45route then
            r.cav45route = true
            local path = M.cavpath1 and "cavpath1" or "cavpath2"
            MissionGoto(M.cav4, path)
            MissionGoto(M.cav5, path)
        end
        if r.cav45 and M.cavpath1 and (M.cav1pathwarn1 == false)
            and ((MissionDistance(M.cav4, M.walkcam1) < 200.0) or (MissionDistance(M.cav5, M.walkcam1) < 200.0)) then
            AudioMessage("misns118.wav")
            M.cav1pathwarn1 = true
        end
    end
    -- Cut: explicit attack-wave dispatch (aw1sent..aw3sent). Each factory wave of three attacks the Soviet
    -- recycler together once all three exist, with the co-op extras (built right after their primary) joining.
    function Restored.Built(h, request)
        if not RESTORED_DISPATCH or request.team ~= 5 or not Valid(M.muf) or request.where ~= M.muf then return end
        local r = State()
        r.aw = r.aw or { primaries = 0, waves = {} }
        local aw = r.aw
        local index
        if request.extra then index = math.floor((aw.primaries - 1) / 3) + 1
        else index = math.floor(aw.primaries / 3) + 1; aw.primaries = aw.primaries + 1 end
        local wave = aw.waves[index]
        if not wave then wave = { units = {}, done = 0 }; aw.waves[index] = wave end
        wave.units[#wave.units + 1] = h
        if not request.extra and aw.primaries == index * 3 then wave.sent = true end
        if wave.sent then
            for i = wave.done + 1, #wave.units do
                MissionAttack(wave.units[i], M.svrec)
                Independence(wave.units[i], 1)
            end
            wave.done = #wave.units
        end
    end
    function Restored.Step()
        if not M.missionstart then return end
        local r = State()
        if not r.init then
            r.init = true
            -- The geyser2 lookup the DLL commented out: the loss shot prefers it when the map carries it.
            M.geyser2 = GetHandle("geyser2")
        end
        Restored.Cinematic(r)
        Restored.Escorts(r)
        Restored.Cavalry(r)
    end
    -- A load cannot resume a cinematic (the cameras are gone): it ends there.
    function Restored.OnLoad()
        local r = State()
        if r.cinT0 and not r.cinDone then r.cinDone = true end
    end
end
-- CR restored content <<

function Start()
    --[=[/*
	Here's where you
	set the values
	at the start.  
	*/]=]
    M = NewState()
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Start() end
-- CR co-op callback <<
end

function AddObject(h)
    -- Misns1Mission::AddObject(Handle) is empty in the DLL source.
end

function Save()
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Save() end
-- CR co-op callback <<
    return M
end

function Load(state)
    M = state
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Load() end
-- CR co-op callback <<
end

-- Stock bug: the body loads the Soviet misn09/misn14 plans for the American base, whose factory cannot build any
-- of their sv* items, so the enemy never rebuilt. crns1a/crns1b are the same plans with av* build items.
local SetAIP = (function()
    local stockSetAIP = SetAIP
    local AIP = { ["misn09.aip"] = "crns1a.aip", ["misn14.aip"] = "crns1b.aip" }
    return function(name, ...) return stockSetAIP(AIP[name] or name, ...) end
end)()

function Update(dt)
-- CR co-op callback >>
    if campaignRuntime then
        if not campaignRuntime.Update(dt) then DropStandby(campaignRuntime); return end
        M.dropHold = DropUpdate(campaignRuntime)
        if M.dropHold then return end -- the stock opening waits for the landing
    end
-- CR co-op callback <<
    --[=[/*
		Here is where you 
		put what happens 
		every frame.  
	*/]=]
    if (M.missionstart == false) then
        AudioMessage("misns101.wav")
        M.geyser = GetHandle("eggeizr10_geyser")
        M.muf = GetHandle("avmuf1_factory")
        M.silo = GetHandle("absilo1_i76building")
        M.colorado = GetHandle("avrecy1_recycler")
        M.svrec = GetHandle("svrecy2_recycler")
        SetScrap(2, 50)
        SetScrap(1, 20)
        --[=[//geyser2 = GetHandle ("geyser2");]=]
        M.ef1 = GetHandle("avfigh3_wingman")
        M.ef2 = GetHandle("avfigh4_wingman")
        M.ef3 = GetHandle("avfigh5_wingman")
        M.et1 = GetHandle("avtank5_wingman")
        M.et2 = GetHandle("avtank6_wingman")
        M.et3 = GetHandle("avtank7_wingman")
        M.et4 = GetHandle("avtank8_wingman")
        M.ambase = GetHandle("ambase")
        --[=[// temporary ]=]
        M.walker1 = BuildObject("svwalk", 1, "spawnwalker1")
        --[=[//walker2 = BuildObject ("svwalk", 1, "spawnwalker2"); ]=]
        --[=[//walker3 = BuildObject ("svwalk", 1, "walkstart3"); ]=]
        M.walkcam1 = BuildObject("spcamr", 1, "walkcam1")
        --[=[//walkcam2 = BuildObject ("spcamr", 1, "walkcam2");]=]
        --[=[//walkcam3 = BuildObject ("spcamr", 1, "walkcam3");]=]
        M.hidcam1 = BuildObject("spcamr", 1, "hidcamupper")
        M.hidcam2 = BuildObject("spcamr", 1, "hidcammiddle")
        M.hidcam3 = BuildObject("spcamr", 1, "hidcamlower")
        M.basecam = GetHandle("apcamr0_camerapod")
        ObjectiveName(M.walkcam1, "Walker Cut Off")
        --[=[//GameObjectHandle :: GetObj(walkcam2) ->SetName ("Middle Pass Exit");]=]
        ObjectiveName(M.ambase, "American Outpost")
        ObjectiveName(M.hidcam1, "Upper Pass Exit")
        ObjectiveName(M.hidcam2, "Middle Pass Exit")
        ObjectiveName(M.hidcam3, "Lower Pass Exit")
        ObjectiveName(M.basecam, "Home Base")
        --[=[//Goto (walker1, "spawnwalker1");]=]
        --[=[//Goto (walker2, "spawnwalker2");]=]
        --[=[//Goto (walker3, "spawnwalker3");]=]
        --[=[//RemoveObject (ef2);]=]
        --[=[//RemoveObject (ef3);]=]
        --[=[//RemoveObject (et1);]=]
        --[=[//RemoveObject (et2);]=]
        MissionRemove(M.et3)
        MissionRemove(M.et4)
        BuildObject("svtank", 1, "tank1")
        BuildObject("svtank", 1, "tank2")
        BuildObject("svfigh", 1, "figh1")
        BuildObject("svturr", 1, "turr1")
        BuildObject("svturr", 1, "turr2")
        M.startconvoy = GetTime() + 180.0
        M.missionstart = true
        SetScrap(1, 20)
        SetScrap(2, 50)
        M.path = math.random(0, 2)
        M.cav = math.random(0, 3)
        M.newobjective = true
        --[=[//CameraReady();]=]
        M.cintime = GetTime() + 11.0
        --[=[//11]=]
        M.cintime05 = GetTime() + 11.1
        --[=[//11]=]
        M.cintime2 = GetTime() + 20.0
        M.cintime3 = GetTime() + 27.0
        M.cintime4 = GetTime() + 29.0
        M.cintime5 = GetTime() + 31.0
        M.cintime6 = GetTime() + 33.0
        M.cintime7 = GetTime() + 44.0
        M.cintime8 = GetTime() + 46.0
        M.cintime9 = GetTime() + 48.0
        M.cintime09 = GetTime() + 50.0
        M.cintime10 = GetTime() + 60.0
        M.cintime11 = GetTime() + 66.0
    end
-- CR restored content >>
    if campaignRuntime then Restored.Step(dt) end
-- CR restored content <<
    IsAlive(M.colorado)
    --[=[/*if
		(
		(cindone == false) && (cintime > GetTime())
		)
	{
		CameraPath("cinpath3", 200, 600, svrec);
	}
	if
		(
		(cindone05 == false) && (cintime05 < GetTime())
		)
	{
		CameraPath("cinpath4", 300, 500, colorado);
		cindone = true;
	}
	if
		(
		(cindone1 == false) && (cintime2 < GetTime())
		)
	{
		//CameraObject(geyser2, 3000, 600, 3000, geyser2);
		CameraPath("geyserpath", 500, 5000, geyser2);
		cindone05 = true;
	}
	//CameraObject(walker1, -1200, 1500, -1100, walker2);
	if
		(
		(cintime3 < GetTime()) && (cindone2 == false)
		)
	{
		CameraObject(hidcam1, 1100, 300, 200, hidcam1);
		cindone1 = true;
	}
	if
		(
		(cintime4 < GetTime()) && (cindone3 == false)
		)
	{
		CameraObject(hidcam2, 300, 200, 1500, hidcam2);
		cindone2 = true;
	}
	if
		(
		(cintime5 < GetTime()) && (cindone4 == false)
		)
	{
		CameraObject(hidcam3, 600, 1000, 300, hidcam3);
		cindone3 = true;
	}
	if
		(
		(cintime6 < GetTime()) && (cindone5 == false)
		)
	{
		CameraObject(walker1, -1200, 1500, 1100, walker2);
		cindone4 = true;
	}
	if
		(
		(cintime7 < GetTime()) && (cindone6 == false)
		)
	{
		CameraObject(walkcam1, 500, 300, 1200, walkcam1);
		cindone5 = true;
	}
	if
		(
		(cintime8 < GetTime()) && (cindone7 == false)
		)
	{
		CameraObject(walkcam2, 1300, 200, 500, walkcam2);
		cindone6 = true;
	}
	if
		(
		(cintime9 < GetTime()) && (cindone8 == false)
		)
	{
		CameraObject(walkcam3, 600, 400, 1300, walkcam3);
		cindone7 = true;
	}
	if
		(
		(cindone08 == false) && (cintime09 < GetTime())
		)
	{
		CameraPath("approach", 400, 5000, hidcam3);
		cindone8 = true;
	}
	if
		(
		(cindone9 == false) && (cintime10 < GetTime())
		)
	{
		CameraPath("cinpath1", 300, 500, muf);
		cindone08 = true;
	}
	if
		(
		(cintime11 < GetTime()) && (cindone10 == false)
		)
	{
		CameraFinish();
		cindone9 = true;
		cindone10 = true;
	}*/]=]
    if (M.newobjective == true) then
        ClearObjectives()
        if ((IsAlive(M.colorado)) and (M.coloradosafe == false)) then
            AddObjective("misns101.otf", "white")
        end
        if ((not IsAlive(M.colorado)) and (M.coloradosafe == false)) then
            AddObjective("misns101.otf", "green")
        end
        if (M.coloradoreachedsafepoint == true) then
            AddObjective("misns101.otf", "red")
        end
        if (M.coloradosafe == false) then
            if ((IsAlive(M.muf)) or (IsAlive(M.silo))) then
                AddObjective("misns102.otf", "white")
            end
        end
        if (M.coloradosafe == true) then
            if ((IsAlive(M.muf)) or (IsAlive(M.silo)) or (IsAlive(M.colorado))) then
                AddObjective("misns102.otf", "white")
            end
        end
        if (M.coloradosafe == false) then
            if ((not IsAlive(M.muf)) and (not IsAlive(M.silo))) then
                AddObjective("misns102.otf", "green")
            end
        end
        if (M.coloradosafe == true) then
            if ((not IsAlive(M.muf)) and (not IsAlive(M.silo)) and (not IsAlive(M.colorado))) then
                AddObjective("misns102.otf", "green")
            end
        end
        if ((IsAlive(M.svrec)) and (M.missionwon == false)) then
            AddObjective("misns103.otf", "white")
        end
        if (not IsAlive(M.svrec)) then
            AddObjective("misns103.otf", "red")
        end
        if (M.missionwon == true) then
            -- BUG FIX: source "misn103.otf" omits this mission's "s" prefix.
            -- Complete this mission's existing recycler objective; UI-only change,
            -- with no change to victory conditions, radio, or debrief timing.
            AddObjective("misns103.otf", "green")
        end
        if ((M.coloradosafe == true) and (M.missionwon == false)) then
            AddObjective("misns101.otf", "red")
        end
        M.newobjective = false
    end
    if ((M.pickpath == false) and (M.startconvoy < GetTime())) then
        if M.path == 0 then
            MissionFollow(M.ef1, M.colorado)
            MissionFollow(M.ef2, M.colorado)
            MissionFollow(M.ef3, M.colorado)
            MissionGoto(M.colorado, "upperpath")
            MissionFollow(M.et1, M.colorado, 1)
            MissionFollow(M.et2, M.colorado, 1)
            --[=[//Follow (et3, colorado, 1);]=]
            --[=[//Follow (et4, colorado, 1);]=]
        elseif M.path == 1 then
            MissionFollow(M.ef1, M.colorado)
            MissionFollow(M.ef2, M.colorado)
            MissionFollow(M.ef3, M.colorado)
            MissionGoto(M.colorado, "midpath")
            MissionFollow(M.et1, M.colorado, 1)
            MissionFollow(M.et2, M.colorado, 1)
            --[=[//Follow (et3, colorado, 1);]=]
            --[=[//Follow (et4, colorado, 1);]=]
        elseif M.path == 2 then
            MissionFollow(M.ef1, M.colorado)
            MissionFollow(M.ef2, M.colorado)
            MissionFollow(M.ef3, M.colorado)
            MissionGoto(M.colorado, "lowerpath")
            MissionFollow(M.et1, M.colorado, 1)
            MissionFollow(M.et2, M.colorado, 1)
            --[=[//Follow (et3, colorado, 1);]=]
            --[=[//Follow (et4, colorado, 1);]=]
        end
        Independence(M.ef1, 1)
        Independence(M.ef2, 1)
        Independence(M.ef3, 1)
        Independence(M.et1, 1)
        Independence(M.et2, 1)
        --[=[//SetIndependence(et3, 1);]=]
        --[=[//SetIndependence(et4, 1);]=]
        M.pickpath = true
        AudioMessage("misns125.wav")
    end
    --[=[//||]=]
    --[=[//(GetDistance(walker2, walkcam1) < 50.0f) ||]=]
    --[=[//(GetDistance(walker3, walkcam1) < 50.0f)]=]
    if (((MissionDistance(M.walker1, M.walkcam1) < 50.0)) and (M.trapset == false) and (M.blockaderun == false) and (IsAlive(M.colorado))) then
        M.trapset = true
        AudioMessage("misns123.wav")
    end
    --[=[/*if 
		(
		(
		(GetDistance(walker1, walkcam2) < 50.0f) ||
		(GetDistance(walker2, walkcam2) < 50.0f) //||
		//(GetDistance(walker3, walkcam2) < 50.0f)
		) && (trapset == false) && (blockaderun == false)
		)
	{
		trapset = true;
		AudioMessage("misns123.wav");
	}

	if 
		(
		(
		(GetDistance(walker1, walkcam3) < 50.0f) ||
		(GetDistance(walker2, walkcam3) < 50.0f) //||
		//(GetDistance(walker3, walkcam3) < 50.0f)
		) && (trapset == false) && (blockaderun == false)
		)
	{
		trapset = true;
		AudioMessage("misns123.wav");
	}*/]=]
    if ((M.halfwaywarn == true) and (M.blockaderun == false)) then
        if ((M.path == 0) and (MissionDistance(M.colorado, M.hidcam1) < 70.0)) then
            M.blockaderun = true
            AudioMessage("misns124.wav")
        end
        if ((M.path == 1) and (MissionDistance(M.colorado, M.hidcam2) < 70.0)) then
            M.blockaderun = true
            AudioMessage("misns124.wav")
        end
        if ((M.path == 2) and (MissionDistance(M.colorado, M.hidcam3) < 70.0)) then
            M.blockaderun = true
            AudioMessage("misns124.wav")
        end
    end
    if ((M.retreat == false) and (M.blockaderun == false)) then
        M.hostile = NearestEnemy(M.colorado)
        if (MissionDistance(M.hostile, M.colorado) < 200.0) then
            --[=[//Attack (walker1, colorado);]=]
            --[=[//Attack (walker2, ef2);]=]
            --[=[//Attack (walker3, ef1);]=]
            --[=[//SetIndependence (walker1, 1);]=]
            --[=[//SetIndependence (walker2, 1);]=]
            --[=[//SetIndependence (walker3, 1);]=]
            M.retreat = true
            AudioMessage("misns114.wav")
        end
    end
    if ((M.retreatpathset == false) and (M.retreat == true)) then
        MissionGoto(M.colorado, "retreat1")
        MissionAttack(M.ef1, M.hostile)
        MissionFollow(M.ef2, M.ef1)
        MissionFollow(M.et3, M.ef1)
        Independence(M.ef1, 1)
        Independence(M.ef2, 1)
        Independence(M.et3, 1)
        M.retreatpathset = true
    end
    if ((M.retreat == true) and (MissionDistance(M.colorado, M.geyser) < 50.0) and (M.coloradosafe == false)) then
        M.coloradosafe = true
        SetAIP("misn09.aip")
        ObjectiveOn(M.colorado)
        ObjectiveOn(M.silo)
        ObjectiveOn(M.muf)
        AudioMessage("misns106.wav")
        M.aw1at = GetTime() + 25.0
        M.aw1bt = GetTime() + 30.0
        M.aw1ct = GetTime() + 35.0
        M.aw2at = GetTime() + 90.0
        M.aw2bt = GetTime() + 95.0
        M.aw2ct = GetTime() + 100.0
        M.aw3at = GetTime() + 190.0
        M.aw3bt = GetTime() + 195.0
        M.aw3ct = GetTime() + 200.0
        M.du1at = GetTime() + 60.0
        M.du1bt = GetTime() + 75.0
        M.newobjective = true
    end
    if ((not IsAlive(M.colorado)) and (M.escortretreat == false)) then
        MissionGoto(M.ef1, M.muf, 1000)
        MissionGoto(M.ef2, M.muf, 1000)
        MissionGoto(M.ef3, M.muf, 1000)
        --[=[//Goto(et1, muf, 1000);]=]
        M.escortretreat = true
    end
    if ((M.safety1 == false) and (M.coloradosafe == false) and (not IsAlive(M.colorado))) then
        SetAIP("misn14.aip")
        M.scav1 = BuildAtFactory("avscav", 2, M.muf)
        M.scav2 = BuildAtFactory("avscav", 2, M.muf)
        ObjectiveOn(M.silo)
        ObjectiveOn(M.muf)
        --[=[//coloradosafe = true;]=]
        M.safety1 = true
        AudioMessage("misns105.wav")
        M.aw1at = GetTime() + 25.0
        M.aw1bt = GetTime() + 35.0
        M.aw1ct = GetTime() + 40.0
        M.aw2at = GetTime() + 90.0
        M.aw2bt = GetTime() + 95.0
        M.aw2ct = GetTime() + 100.0
        M.aw3at = GetTime() + 190.0
        M.aw3bt = GetTime() + 195.0
        M.aw3ct = GetTime() + 200.0
        M.du1at = GetTime() + 60.0
        M.du1bt = GetTime() + 75.0
        M.newobjective = true
    end
    if ((M.aw1at < GetTime()) and (M.aw1amade == false) and (IsAlive(M.muf))) then
-- CR co-op scaling >>
    if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR co-op scaling <<
        BuildAtFactory("avtank", 2, M.muf)
        M.aw1amade = true
    end
    if ((M.aw1bt < GetTime()) and (M.aw1bmade == false) and (IsAlive(M.muf))) then
        BuildAtFactory("avfigh", 2, M.muf)
        M.aw1bmade = true
    end
    if ((M.aw1ct < GetTime()) and (M.aw1cmade == false) and (IsAlive(M.muf))) then
        BuildAtFactory("avfigh", 2, M.muf)
        M.aw1cmade = true
    end
    if ((M.aw2at < GetTime()) and (M.aw2amade == false) and (IsAlive(M.muf))) then
-- CR co-op scaling >>
    if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR co-op scaling <<
        BuildAtFactory("avtank", 2, M.muf)
        M.aw2amade = true
    end
    if ((M.aw2bt < GetTime()) and (M.aw2bmade == false) and (IsAlive(M.muf))) then
        BuildAtFactory("avfigh", 2, M.muf)
        M.aw2bmade = true
    end
    if ((M.aw2ct < GetTime()) and (M.aw2cmade == false) and (IsAlive(M.muf))) then
        BuildAtFactory("avtank", 2, M.muf)
        M.aw2cmade = true
    end
    if ((M.aw3at < GetTime()) and (M.aw3amade == false) and (IsAlive(M.muf)) and (IsAlive(M.silo))) then
-- CR co-op scaling >>
    if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR co-op scaling <<
        BuildAtFactory("avtank", 2, M.muf)
        M.aw3amade = true
    end
    if ((M.aw3bt < GetTime()) and (M.aw3bmade == false) and (IsAlive(M.muf)) and (IsAlive(M.silo))) then
        BuildAtFactory("avtank", 2, M.muf)
        M.aw3bmade = true
    end
    if ((M.aw3ct < GetTime()) and (M.aw3cmade == false) and (IsAlive(M.muf)) and (IsAlive(M.silo))) then
        BuildAtFactory("avfigh", 2, M.muf)
        M.aw3cmade = true
    end
    if ((M.du1at < GetTime()) and (M.du1amade == false)) then
        BuildAtFactory("avturr", 2, M.muf)
        M.du1amade = true
    end
    if ((M.du1bt < GetTime()) and (M.du1bmade == false)) then
        BuildAtFactory("avturr", 2, M.muf)
        M.du1bmade = true
    end
    --[=[/*if
		(
		(aw1sent == false) && (aw1amade == true) &&
		(aw1bmade == true) && (aw1cmade == true)
		)
	{
		Attack(aw1a, svrec);
		Attack(aw1b, svrec);
		Attack(aw1c, svrec);
		SetIndependence(aw1a, 1);
		SetIndependence(aw1b, 1);
		SetIndependence(aw1c, 1);
		aw1sent = true;
	}
	if
		(
		(aw2sent == false) && (aw2amade == true) &&
		(aw2bmade == true) && (aw2cmade == true)
		)
	{
		Attack(aw2a, svrec);
		Attack(aw2b, svrec);
		Attack(aw2c, svrec);
		SetIndependence(aw2a, 1);
		SetIndependence(aw2b, 1);
		SetIndependence(aw2c, 1);
		aw2sent = true;
	}
	if
		(
		(aw3sent == false) && (aw3amade == true) &&
		(aw3bmade == true) && (aw3cmade == true)
		)
	{
		Attack(aw3a, svrec);
		Attack(aw3b, svrec);
		Attack(aw3c, svrec);
		SetIndependence(aw3a, 1);
		SetIndependence(aw3b, 1);
		SetIndependence(aw3c, 1);
		aw3sent = true;
	}*/]=]
    if ((not IsAlive(M.colorado)) and (M.coloradodestroyed == false)) then
        M.coloradodestroyed = true
        M.wave1 = GetTime() + 180.0
    end
    if ((not IsAlive(M.muf)) and (M.mufdestroyed == false)) then
        AudioMessage("misns108.wav")
        M.mufdestroyed = true
        M.possible1 = true
    end
    if ((not IsAlive(M.silo)) and (M.silodestroyed == false)) then
        M.possible2 = true
        AudioMessage("misns107.wav")
        M.silodestroyed = true
    end
    if ((M.possible1 == true) and (M.possible2 == true)) then
        M.newobjective = true
    end
    if ((M.mufdestroyed == true) and (M.silodestroyed == true) and (M.coloradodestroyed == true) and (M.missionwon == false)) then
        M.newobjective = true
        M.missionwon = true
    end
    if ((M.missionwon == true) and (M.finish == false)) then
        M.aud1 = AudioMessage("misns110.wav")
        M.finish = true
    end
    if ((M.finish == true) and (AudioDone(M.aud1))) then
        -- BUG FIX: issue this outcome once, at the first source-eligible frame.
        -- No delay, precedence, or other branch is changed. The latch is saved.
        if not M.success_called then
            M.success_called = true
            SucceedMission(GetTime(), "misns1w1.des")
        end
    end
    if ((M.enterwarning == false) and (MissionDistance(M.colorado, M.walkcam1) < 70.0)) then
        if (M.path == 0) then
            AudioMessage("misns117.wav")
            M.enterwarning = true
        end
        if (M.path == 1) then
            AudioMessage("misns116.wav")
            M.enterwarning = true
        end
        if (M.path == 2) then
            AudioMessage("misns115.wav")
            M.enterwarning = true
        end
    end
    if ((MissionDistance(M.colorado, "halfwayupper") < 100.0) and (M.halfwaywarn == false)) then
        M.halfwaywarn = true
        AudioMessage("misns102.wav")
    end
    if ((MissionDistance(M.colorado, "halfwaymid") < 100.0) and (M.halfwaywarn == false)) then
        M.halfwaywarn = true
        AudioMessage("misns103.wav")
    end
    if ((MissionDistance(M.colorado, "halfwaylower") < 100.0) and (M.halfwaywarn == false)) then
        M.halfwaywarn = true
        AudioMessage("misns104.wav")
    end
    --[=[// I know succeds is not the correct spelling but it was easier to leave it then to change it.  I'm not dumb.  I'm just lazy. hehe]=]
    if ((M.blockaderun == true) and (MissionDistance(M.colorado, "safepoint") < 60.0) and (M.coloradoreachedsafepoint == false)) then
        M.aud20 = AudioMessage("misns109.wav")
        M.aud21 = AudioMessage("misns111.wav")
        M.coloradoreachedsafepoint = true
        M.newobjective = true
        CameraReady()
        -- BUG FIX: geyser2's lookup is commented out, so the source's
        -- CameraObject(geyser2, 1200, 500, 1200, colorado) has no anchor.
        -- Prefer that anchor if restored later; otherwise use the escaping
        -- recycler for this loss shot. Only framing changes; failure still
        -- waits for both original radio messages, with unchanged triggers.
        local anchor = Valid(M.geyser2) and M.geyser2 or M.colorado
        if Valid(anchor) and Valid(M.colorado) then
            CameraObject(anchor, 1200, 500, 1200, M.colorado)
        end
    end
    if ((M.coloradoreachedsafepoint == true) and (AudioDone(M.aud20)) and (AudioDone(M.aud21))) then
        -- BUG FIX: issue this outcome once, at the first source-eligible frame.
        -- No delay, precedence, or other branch is changed. The latch is saved.
        if not M.escape_failure_called then
            M.escape_failure_called = true
            FailMission(GetTime(), "misns1l1.des")
        end
    end
    if ((not IsAlive(M.svrec)) and (M.missionfail == false)) then
        M.aud22 = AudioMessage("misns112.wav")
        M.aud23 = AudioMessage("misns113.wav")
        M.missionfail = true
        M.newobjective = true
    end
    if ((M.missionfail == true) and (AudioDone(M.aud22)) and (AudioDone(M.aud23))) then
        -- BUG FIX: issue this outcome once, at the first source-eligible frame.
        -- No delay, precedence, or other branch is changed. The latch is saved.
        if not M.recycler_failure_called then
            M.recycler_failure_called = true
            FailMission(GetTime(), "misns1l2.des")
        end
    end
    if ((M.wave1 < GetTime()) and (M.cavalry == false)) then
        M.wave1 = 99999999999.0
        M.cavalry = true
-- CR co-op scaling >>
    if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR co-op scaling <<
        M.cav1 = BuildObject("avfigh", 2, "cavspawn")
        M.cav2 = BuildObject("avtank", 2, "cavspawn")
        M.cav3 = BuildObject("avfigh", 2, "cavspawn")
        --[=[//cav4 = BuildObject ("avtank", 2, "cavspawn");]=]
        --[=[//cav5 = BuildObject ("avtank", 2, "cavspawn");]=]
        AudioMessage("misns122.wav")
    end
    if ((M.cavalry == true) and (M.cavsent == false)) then
        if M.cav == 0 then
            MissionGoto(M.cav1, "cavpath1")
            MissionGoto(M.cav2, "cavpath1")
            MissionGoto(M.cav3, "cavpath1")
            --[=[//Goto (cav4, "cavpath1");]=]
            --[=[//Goto (cav5, "cavpath1");]=]
            M.cavpath1 = true
        elseif M.cav == 1 then
            MissionGoto(M.cav1, "cavpath2")
            MissionGoto(M.cav2, "cavpath2")
            MissionGoto(M.cav3, "cavpath2")
            --[=[//Goto (cav4, "cavpath2");]=]
            --[=[//Goto (cav5, "cavpath2");]=]
            M.cavpath2 = true
        elseif M.cav == 2 then
            MissionGoto(M.cav1, "cavpath1")
            MissionGoto(M.cav2, "cavpath1")
            MissionGoto(M.cav3, "cavpath1")
            --[=[//Goto (cav4, "cavpath1");]=]
            --[=[//Goto (cav5, "cavpath1");]=]
            M.cavpath1 = true
        elseif M.cav == 3 then
            MissionGoto(M.cav1, "cavpath2")
            MissionGoto(M.cav2, "cavpath2")
            MissionGoto(M.cav3, "cavpath2")
            --[=[//Goto (cav4, "cavpath2");]=]
            --[=[//Goto (cav5, "cavpath2");]=]
            M.cavpath2 = true
        end
        M.cavsent = true
    end
    --[=[//||]=]
    --[=[//(GetDistance (cav4, walkcam1) < 200.0f) ||]=]
    --[=[//(GetDistance (cav5, walkcam1) < 200.0f)]=]
    if ((M.cavpath1 == true) and ((MissionDistance(M.cav1, M.walkcam1) < 200.0) or (MissionDistance(M.cav2, M.walkcam1) < 200.0) or (MissionDistance(M.cav3, M.walkcam1) < 200.0)) and (M.cav1pathwarn1 == false)) then
        AudioMessage("misns118.wav")
        M.cav1pathwarn1 = true
    end
    --[=[//||]=]
    --[=[//(GetDistance (cav4, walkcam2) < 50.0f) ||]=]
    --[=[//(GetDistance (cav5, walkcam2) < 50.0f)]=]
    if ((M.cavpath2 == true) and ((MissionDistance(M.cav1, M.walkcam2) < 50.0) or (MissionDistance(M.cav2, M.walkcam2) < 50.0) or (MissionDistance(M.cav3, M.walkcam2) < 50.0)) and (M.cav2pathwarn1 == false)) then
        AudioMessage("misns119.wav")
        M.cav2pathwarn1 = true
    end
    --[=[/*if 
		(
		(cavpath3 == true) && 
		(
		(GetDistance (cav1, walkcam1) < 200.0f) ||
		(GetDistance (cav2, walkcam1) < 200.0f) ||
		(GetDistance (cav3, walkcam1) < 200.0f) ||
		(GetDistance (cav4, walkcam1) < 200.0f) ||
		(GetDistance (cav5, walkcam1) < 200.0f)
		) && (cav3pathwarn1 == false)
		)
	{
		AudioMessage("misns118.wav");
		cav3pathwarn1 = true;
	}

	if 
		(
		(cavpath3 == true) && 
		(
		(GetDistance (cav1, hidcam2) < 60.0f) ||
		(GetDistance (cav2, hidcam2) < 60.0f) ||
		(GetDistance (cav3, hidcam2) < 60.0f) ||
		(GetDistance (cav4, hidcam2) < 60.0f) ||
		(GetDistance (cav5, hidcam2) < 60.0f)
		) && (cav3pathwarn2 == false)
		)
	{
		AudioMessage("misns120.wav");
		cav3pathwarn2 = true;
	}
	
	if 
		(
		(cavpath4 == true) && 
		(
		(GetDistance (cav1, walkcam2) < 50.0f) ||
		(GetDistance (cav2, walkcam2) < 50.0f) ||
		(GetDistance (cav3, walkcam2) < 50.0f) ||
		(GetDistance (cav4, walkcam2) < 50.0f) ||
		(GetDistance (cav5, walkcam2) < 50.0f)
		) && (cav4pathwarn1 == false)
		)
	{
		AudioMessage("misns119.wav");
		cav4pathwarn1 = true;
	}

	if 
		(
		(cavpath4 == true) && 
		(
		(GetDistance (cav1, hidcam1) < 100.0f) ||
		(GetDistance (cav2, hidcam1) < 100.0f) ||
		(GetDistance (cav3, hidcam1) < 100.0f) ||
		(GetDistance (cav4, hidcam1) < 100.0f) ||
		(GetDistance (cav5, hidcam1) < 100.0f)
		) && (cav4pathwarn2 == false)
		)
	{
		AudioMessage("misns121.wav");
		cav4pathwarn2 = true;
	}*/]=]
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.AfterUpdate() end
-- CR co-op callback <<
end
-- CR co-op callbacks >>
function AddObject(h) if campaignRuntime then return campaignRuntime.AddObject(h) end end
function CreatePlayer(id,name,team) if campaignRuntime then return campaignRuntime.CreatePlayer(id,name,team) end end
function AddPlayer(id,name,team) if campaignRuntime then return campaignRuntime.AddPlayer(id,name,team) end end
function DeletePlayer(id) if campaignRuntime then return campaignRuntime.DeletePlayer(id) end end
function Receive(from,kind,...) if campaignRuntime then return campaignRuntime.Receive(from,kind,...) end end
-- CR co-op callbacks <<
