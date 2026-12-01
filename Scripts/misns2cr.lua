-- misns2: faithful BZ1 DLL port for stock Battlezone 98 Redux / Lua 5.1.
-- Source: Battlezone_Source/BZ1/from_bz2_dll_src/Misns2Mission.cpp
-- Source blob: 4b5fbd742130d38863281fb790edca869f4cc86d
-- Original commented-out C++ remains disabled at its source locations.
-- Complete native source and serialization are in References/Misns2Source/.
-- Single-player; requires the stock misns2 map labels, paths and mission assets.
-- No EXU/OpenShim, community mission or alternate Lua behavior is required.
-- CR co-op layer >>
-- Campaign Reimagined co-op layer (Docs/MISNS2_COOP.md). Everything between `-- CR ... >>` and `<<` is
-- the CR layer (shared runtime Scripts/CRCCARuntime.lua, restorations, Venus weather); outside it this file is
-- the faithful port above, byte for byte (Tools/Test-Misns2CoopSourceParity.py).
-- CR co-op layer <<

local M

local function NewState()
    local state = {
-- All original bool save fields, including dormant state.
        cintimeset = false,
        missionstart = false,
        missionwon = false,
        nicetry = false,
        missionfail = false,
        wave1gone = false,
        wave2gone = false,
        wave3gone = false,
        wave4gone = false,
        wave5gone = false,
        bdplatoonspawned = false,
        navpoint1reached = false,
        navpoint2reached = false,
        navpoint3reached = false,
        navpoint4reached = false,
        navpoint5reached = false,
        sneaktimeset = false,
        camnet1found = false,
        camnet2found = false,
        navpoint6reached = false,
        navpoint7reached = false,
        navpoint8reached = false,
        artwarning = false,
        patrolsent = false,
        playerfound = false,
        platooncamdone = false,
        t1arrive = false,
        t2arrive = false,
        t3arrive = false,
        newobjective = false,
        surrender = false,
        cam1done = false,
        cam2done = false,
        cam3done = false,
        cam4done = false,
        openingcindone = false,
        bdcindone = false,
-- All original float save fields, including dormant state.
        wave1start = 99999.0,
        platooncam = 99999.0,
        sneaktime = 99999.0,
        alerttime = 99999.0,
        cintime = 99999.0,
        cam1t = 99999.0,
        cam2t = 99999.0,
        cam3t = 99999.0,
        cam4t = 99999.0,
-- All original Handle save fields, including dormant state.
        player = nil,
        lu = nil,
        e1a = nil,
        e1b = nil,
        e2a = nil,
        e2b = nil,
        e3a = nil,
        e3b = nil,
        t1 = nil,
        t2 = nil,
        t3 = nil,
        bd1 = nil,
        bd2 = nil,
        bd3 = nil,
        bd4 = nil,
        bd5 = nil,
        bd6 = nil,
        bd7 = nil,
        bd8 = nil,
        bd9 = nil,
        bd10 = nil,
        bd11 = nil,
        bd12 = nil,
        bd13 = nil,
        bd14 = nil,
        bd15 = nil,
        bd16 = nil,
        bd17 = nil,
        bd18 = nil,
        bd19 = nil,
        bd20 = nil,
        bd21 = nil,
        bd22 = nil,
        bd23 = nil,
        bd24 = nil,
        bd25 = nil,
        bd26 = nil,
        bd27 = nil,
        bd100 = nil,
        bd101 = nil,
        bd102 = nil,
        bd103 = nil,
        bd104 = nil,
        bd105 = nil,
        bd106 = nil,
        bd107 = nil,
        bd108 = nil,
        bd109 = nil,
        bd110 = nil,
        dummy = nil,
        bdcam1 = nil,
        bdcam2 = nil,
        bdcam3 = nil,
        bdcam4 = nil,
        bdcam5 = nil,
        bdcam6 = nil,
        bdcam7 = nil,
        bdcam8 = nil,
        bdcam9 = nil,
        bdcam10 = nil,
        bdcam11 = nil,
        bdcam12 = nil,
        bdcam13 = nil,
        bdcam14 = nil,
        launchpad = nil,
        enemy1 = nil,
        enemy2 = nil,
        enemy3 = nil,
        cutoff = nil,
        cam1 = nil,
        nav1 = nil,
        nav2 = nil,
        nav3 = nil,
        nav4 = nil,
        nav5 = nil,
        nav6 = nil,
        nav7 = nil,
        nav8 = nil,
        nav9 = nil,
        nav10 = nil,
        nav11 = nil,
        nav12 = nil,
        nav13 = nil,
        nav14 = nil,
        nav1route = nil,
        navmine = nil,
        cutoff1 = nil,
        cutoff2 = nil,
        cutoff3 = nil,
        cutoff4 = nil,
        cutoff5 = nil,
        cutoff6 = nil,
        pat1 = nil,
        pat2 = nil,
        one = nil,
        two = nil,
        three = nil,
        four = nil,
        five = nil,
        six = nil,
        seven = nil,
        eight = nil,
        nine = nil,
        ten = nil,
-- All original int save fields, including dormant state.
        audmsg = 0,
        aud1 = 0,
        aud2 = 0,
        aud3 = 0,
        aud4 = 0,
        aud10 = 0,
        aud51 = 0,
        aud52 = 0,
        aud50 = 0,
-- Lua-only latch: the engine outcome must only be scheduled once.
        outcomeSent = false,
    }
    return state
end

local function Setup()
--[==[/*
	Here's where you
	set the values
	at the start.  
	*/]==]
    M.player = nil
    M.lu = nil
    M.aud50 = 0
    M.aud51 = 0
    M.aud52 = 0
    M.e1a = nil
    M.e1b = nil
    M.e2a = nil
    M.e2b = nil
    M.e3a = nil
    M.e3b = nil
    M.t1 = nil
    M.t2 = nil
    M.t3 = nil
    M.bd1 = nil
    M.bd2 = nil
    M.bd3 = nil
    M.bd4 = nil
    M.bd5 = nil
    M.bd6 = nil
    M.bd7 = nil
    M.bd8 = nil
    M.bd9 = nil
    M.bd10 = nil
    M.bd11 = nil
    M.bd12 = nil
    M.bd13 = nil
    M.bd14 = nil
    M.bd15 = nil
    M.bd16 = nil
    M.bd17 = nil
    M.bd18 = nil
    M.bd19 = nil
    M.bd20 = nil
    M.bd21 = nil
    M.bd22 = nil
    M.bd23 = nil
    M.bd24 = nil
    M.bd25 = nil
    M.bd26 = nil
    M.bd27 = nil
    M.bd100 = nil
    M.bd101 = nil
    M.bd102 = nil
    M.bd103 = nil
    M.bd104 = nil
    M.bd105 = nil
    M.bd106 = nil
    M.bd107 = nil
    M.bd108 = nil
    M.bd109 = nil
    M.bd110 = nil
    M.aud10 = 0
    M.dummy = nil
    M.bdcam1 = nil
    M.bdcam2 = nil
    M.bdcam3 = nil
    M.bdcam4 = nil
    M.bdcam5 = nil
    M.bdcam6 = nil
    M.bdcam7 = nil
    M.bdcam8 = nil
    M.bdcam9 = nil
    M.bdcam10 = nil
    M.bdcam11 = nil
    M.bdcam12 = nil
    M.bdcam13 = nil
    M.bdcam14 = nil
    M.launchpad = nil
    M.enemy1 = nil
    M.enemy2 = nil
    M.enemy3 = nil
    M.cutoff = nil
    M.nav1 = nil
    M.nav2 = nil
    M.nav3 = nil
    M.nav4 = nil
    M.nav5 = nil
    M.nav6 = nil
    M.nav7 = nil
    M.nav8 = nil
    M.nav9 = nil
    M.navmine = nil
    M.nav10 = nil
    M.nav11 = nil
    M.nav12 = nil
    M.nav13 = nil
    M.nav14 = nil
    M.nav1route = nil
    M.cutoff1 = nil
    M.cutoff2 = nil
    M.cutoff3 = nil
    M.cutoff4 = nil
    M.cutoff5 = nil
    M.cutoff6 = nil
    M.aud1 = 0
    M.pat1 = nil
    M.pat2 = nil
    M.one = nil
    M.two = nil
    M.three = nil
    M.four = nil
    M.five = nil
    M.six = nil
    M.seven = nil
    M.eight = nil
    M.nine = nil
    M.ten = nil
    M.missionstart = false
    M.missionwon = false
    M.missionfail = false
    M.patrolsent = false
    M.playerfound = false
    M.sneaktimeset = false
    M.wave1gone = false
    M.wave2gone = false
    M.wave3gone = false
    M.wave4gone = false
    M.wave5gone = false
    M.surrender = false
    M.openingcindone = false
    M.cam1 = nil
    M.bdcindone = false
    M.aud2 = 0
    M.aud3 = 0
    M.aud4 = 0
    M.camnet1found = false
    M.camnet2found = false
    M.nicetry = false
    M.artwarning = false
    M.bdplatoonspawned = false
    M.navpoint1reached = false
    M.navpoint2reached = false
    M.navpoint3reached = false
    M.navpoint4reached = false
    M.navpoint5reached = false
    M.navpoint6reached = false
    M.navpoint7reached = false
    M.navpoint8reached = false
    M.platooncamdone = false
    M.cam1done = false
    M.cam2done = false
    M.cam3done = false
    M.cam4done = false
    M.t1arrive = false
    M.t2arrive = false
    M.t3arrive = false
    M.newobjective = false
    M.cintimeset = false
    M.cintime = 999999999.0
    M.wave1start = 99999999.0
    M.platooncam = 99999999.0
    M.sneaktime = 9999999999.0
    M.alerttime = 99999999999.0
    M.cam1t = 99999999999.0
    M.cam2t = 99999999999.0
    M.cam3t = 99999999999.0
    M.cam4t = 99999999999.0
end

M = NewState()
Setup()
-- CR pilot mode >>
-- N64 Pilot Mode branch (Battlezone 64 table 18, byte g_800B93D5), behind the PDA Pilot Mode toggle; single
-- player only (PlayerPilotMode is off in MP). Port of Battlezone_Z64Tools redux_lua/n64ms2.lua, which follows
-- mission_scripts m18_misns2.c (C line numbers below). N64 labels map to this BZN by position
-- (Docs/PILOT_MODE_N64_LABELS.md, "m18_misns2"): labels 11-16 = apcamr4..9_camerapod, 17 = cam1.
-- This region sits ahead of the co-op runtime region on purpose: the runtime shadows Goto, GetHandle and the
-- rest with token-based versions, and the pilot code needs the real natives.
-- Skipped: voice 550 at the minefield (C 432) and the other voice or text swaps.
local PILOT_BEACONS = { "apcamr4_camerapod", "apcamr5_camerapod", "apcamr6_camerapod", "apcamr7_camerapod",
    "apcamr8_camerapod", "apcamr9_camerapod", "cam1" } -- labels 11..17 = h_384..h_398, h_2F8
local PILOT_RADIUS = { 70, 70, 70, 70, 100, 70 } -- C 324, 345, 365, 385, 403, 444
local PILOT_MINES = { "mine6", "mine8", "mine10", "mine11", "mine12" } -- PATH_35/37/39/40/41 = h_39C..h_3AC

-- The shared helper loads on use, after the runtime region has set up the mod's require paths.
local PILOT_MODULE = "CRPilotBranch"
local function PilotLib() return require(PILOT_MODULE) end

local function PilotState()
    local P = M.pilot
    if not P then
        P = PilotLib().NewState()
        P.nav, P.sent, P.mines = {}, {}, {}
        M.pilot = P
    end
    return P
end

-- The three svap2 transports (labels 23/24/25 = h_204/h_208/h_20C).
local function PilotEach(fn)
    for i = 1, 3 do
        local t = M["t" .. i]
        if t and IsAlive(t) then fn(t) end
    end
end

local function PilotNear(target, radius)
    if not target then return false end
    local near = false
    PilotEach(function(t) if GetDistance(t, target) < radius then near = true end end)
    return near
end

-- C 268-749, run by PlayerPilotMode.Update while the toggle is on.
local function PilotUpdate()
    if not M.missionstart then return end
    local B = PilotLib()
    local player = GetPlayerHandle()
    if not B.alive(player) then return end
    local P, now = PilotState(), GetTime()
    local beacon = {}
    for i, name in ipairs(PILOT_BEACONS) do beacon[i] = GetHandle(name) end

    if not P.started then -- C 268-277: user target = the launch pad nav, escorts follow their transport
        P.started = true
        if beacon[7] then SetUserTarget(beacon[7]) end
        for _, pair in ipairs({ { M.e2a, M.t1 }, { M.lu, M.t1 }, { M.e1b, M.t2 }, { M.e1a, M.t2 },
                                { M.e3b, M.t3 }, { M.e2b, M.t3 }, { M.e3a, M.t3 } }) do
            if B.alive(pair[1]) and B.alive(pair[2]) then Follow(pair[1], pair[2], 1) end -- pilot-order: once, escort order is not win-critical
        end
    end
    B.Lock(P, now)

    -- C 299-319: after the minefield nav, the five tracked mines all dead clears the way.
    if P.minefield and not P.minesClear then
        P.minesClear = true
        for _, mine in ipairs(P.mines) do
            if B.alive(mine) then P.minesClear = false end
        end
    end

    -- C 320-459: a nav latches when any transport comes within range (70 m, 100 m at the minefield nav).
    for k = 1, 6 do
        if not P.nav[k] and PilotNear(beacon[k], PILOT_RADIUS[k]) then
            P.nav[k] = true
            if k == 5 then -- C 420-438: halt at the minefield and mark the mines
                PilotEach(function(t) Stop(t, 1) end)
                P.target = nil -- CR adaptation: this stop is intentional, so the stall resend must not undo it
                P.minefield = true
                for _, path in ipairs(PILOT_MINES) do
                    for h in AllObjects() do
                        if IsOdf(h, "proxmine") and GetDistance(h, path) < 5 then
                            P.mines[#P.mines + 1] = h
                            break
                        end
                    end
                end
                for _, mine in ipairs(P.mines) do SetObjectiveOn(mine) end
            end
        end
    end

    -- C 461-572: with the player within 100 m of a transport, all three go to the next nav. The newest
    -- latched nav without an order wins; the minefield nav also needs its mines gone.
    local escorted = false
    PilotEach(function(t) if GetDistance(player, t) < 100 then escorted = true end end)
    if escorted then
        local k
        if P.nav[6] and not P.sent[6] then k = 6
        elseif P.nav[5] and not P.sent[5] and P.minesClear then k = 5
        else
            for j = 4, 1, -1 do
                if P.nav[j] and not P.sent[j] then k = j break end
            end
        end
        if k and beacon[k + 1] then
            PilotEach(function(t) Goto(t, beacon[k + 1], 1) end) -- pilot-order: once, re-sent every 10 s by the stall resend block (P.target)
            P.sent[k] = true
            P.target, P.resendAt = beacon[k + 1], now + 10 -- CR adaptation: remembered for the stall resend
        elseif not k and not P.nudged and not next(P.nav) and not next(P.sent) then
            -- CR adaptation: the transports start ~500 m from the first nav and nothing orders them, so
            -- nav 1 would never latch. Send them once to the nearest unlatched nav (nav 1 at mission start;
            -- a mid-mission toggle with the convoy between navs picks the next one).
            local lead
            PilotEach(function(t) lead = lead or t end)
            local best, bestDist
            for j = 1, 6 do
                if beacon[j] and not P.nav[j] and lead then
                    local d = GetDistance(lead, beacon[j])
                    if not bestDist or d < bestDist then best, bestDist = beacon[j], d end
                end
            end
            if best then
                P.nudged = true
                PilotEach(function(t) Goto(t, best, 1) end) -- pilot-order: once, re-sent every 10 s by the stall resend block (P.target)
                P.target, P.resendAt = best, now + 10
            end
        end
    end

    -- CR adaptation: a transport that stopped short (blocked, or its order cleared) is re-sent to the
    -- last ordered nav every 10 s. P.target is nil after the intentional minefield stop.
    if P.target and IsAlive(P.target) and now >= (P.resendAt or 0) then
        P.resendAt = now + 10
        PilotEach(function(t)
            if GetCurrentCommand(t) ~= AiCommand.GO and GetDistance(t, P.target) > 70 then
                Goto(t, P.target, 1)
            end
        end)
    end

    -- C 739-749: once the ambush film ends, all three go back to the first nav. Only if the film was seen
    -- running with the mode on, so a toggle after it does not turn the convoy around.
    if not P.ambushSent then
        if not M.bdcindone then
            P.ambushWait = true
        elseif P.ambushWait then
            P.ambushSent = true
            if beacon[1] then
                PilotEach(function(t) Goto(t, beacon[1], 1) end) -- pilot-order: once, re-sent every 10 s by the stall resend block (P.target)
                P.target, P.resendAt = beacon[1], now + 10 -- CR adaptation: the return order replaces the old target
            end
        end
    end
end

-- This mission builds and claims no team-1 units, so the adapter has no AddObject or enable hook.
local PilotAdapter = { update = PilotUpdate,
    disable = function() PilotLib().Release(PilotState()) end }
-- CR pilot mode <<
-- CR co-op runtime >>
-- Offline and co-op share this adapter (Scripts/CRCCARuntime.lua); the faithful tests set CR_TEST_FAITHFUL.
-- Lexical wrappers affect this mission only. Docs/MISNS2_COOP.md lists every wrapped call and restoration.
-- Each RESTORED_* flag switches one cut-content restoration off (Docs/MISNS2_COOP.md, "Restored content").
local RESTORED_OPENING_FILM, RESTORED_WAVE1_RAZ, RESTORED_CUTOFF, RESTORED_NET1, RESTORED_WAVE5_TANKS =
    true, true, true, true, true
local RESTORED_WAVE5_VOICE = true
local Restored
-- The three enemy craft the waves are made of become concealed, head-count-scaled tickets.
local SCALED_ODFS = { bvtank = true, bvraz = true, bvartl = true }
if not CR_TEST_FAITHFUL then require("crreqfix").Initialize({"campaignReimagined", "3686673790"}) end -- the asset searcher cuts module names to 11 chars
local campaignRuntime = not CR_TEST_FAITHFUL and require("CRCCARuntime").Create(function() return M end, {
    id = "misns2", leaderTeam = 1, enemyTeam = 5, mapEnemyTeam = 2, combatAI = true, blackDogUnits = true,
    rallyPoints = { [0] = "svapc0_apc" }, -- no base in this mission: respawn with the convoy
    scaledOdfs = SCALED_ODFS,
    pilotMode = PilotAdapter, -- N64 Pilot Mode branch (the CR pilot mode region above)
    -- A wave whose entry has a human within 460 m comes from the next hidden enemy staging point instead.
    liveCap = 16, -- the nav3 pass springs three groups at once (waves 3 and 4 and the cutoff raiders)
    fallbackEntries = { "bdspmain", "bdsp5", "bdsp4", "bdsp3", "bdsp2", "bdsp1" },
    failDes = "misns2l1.des",
    -- No wonFlags: the port lets an APC lost during the victory radio queue still fail the mission.
    endedFlags = { "outcomeSent" },
    weather = { module = "CRVenusWeather", sites = "CRVenusSitesS2", startLevel = 1, targetLevel = 2,
        beats = function(venus, state, s)
            local beats = s.venusBeats
            if beats == nil then beats = {}; s.venusBeats = beats end
            if (not beats.rising) and state.wave2gone then
                beats.rising = true
                venus.SetTargetLevel(3)
            end
            if (not beats.storm) and state.wave3gone then
                beats.storm = true
                venus.SetTargetLevel(4)
            end
            if (not beats.easing) and state.missionwon then
                beats.easing = true
                venus.SetTargetLevel(2)
            end
        end },
    hooks = {
        built = function(_, h, _, id) if Restored then Restored.Built(h, id) end end,
        load = function() if Restored then Restored.OnLoad() end end,
        -- Once the convoy has arrived (or an APC is lost) no further reinforcement is built.
        heldArrivals = function(_, state) return state.missionwon == true or state.missionfail == true end,
    },
})
local NativeBuildObject, NativeGetHandle, NativeGetTeamNum = BuildObject, GetHandle, GetTeamNum
local IsValid = campaignRuntime and campaignRuntime.IsValid or IsValid
local IsAlive = campaignRuntime and campaignRuntime.IsAlive or IsAlive
local GetDistance = campaignRuntime and campaignRuntime.GetDistance or GetDistance
local GetNearestEnemy = campaignRuntime and campaignRuntime.GetNearestEnemy or GetNearestEnemy
local Goto = campaignRuntime and campaignRuntime.Goto or Goto
local Follow = campaignRuntime and campaignRuntime.Follow or Follow
local Attack = campaignRuntime and campaignRuntime.Attack or Attack
local SetIndependence = campaignRuntime and campaignRuntime.SetIndependence or SetIndependence
local Retreat = campaignRuntime and campaignRuntime.Retreat or Retreat
local AudioMessage = campaignRuntime and campaignRuntime.AudioMessage or AudioMessage
local StopAudioMessage = campaignRuntime and campaignRuntime.StopAudioMessage or StopAudioMessage
local CameraReady = campaignRuntime and campaignRuntime.CameraReady or CameraReady
local CameraFinish = campaignRuntime and campaignRuntime.CameraFinish or CameraFinish
local CameraCancelled = campaignRuntime and campaignRuntime.CameraCancelled or CameraCancelled
local SetObjectiveName = campaignRuntime and campaignRuntime.SetObjectiveName or SetObjectiveName
local ClearObjectives = campaignRuntime and campaignRuntime.ClearObjectives or ClearObjectives
local AddObjective = campaignRuntime and campaignRuntime.AddObjective or AddObjective
local RemoveObject = campaignRuntime and campaignRuntime.RemoveObject or RemoveObject
local SucceedMission = campaignRuntime and campaignRuntime.SucceedMission or SucceedMission
local FailMission = campaignRuntime and campaignRuntime.FailMission or FailMission
-- The platoon of the surrender film (spawn paths "100".."110") is a stage prop the camera must be able to see:
-- built directly (enemy team), never as a concealed ticket. Every other bvtank/bvraz/bvartl is a ticket, and a
-- new scripted wave (a new frame or a new entry path) is a new scaling event: the first unit of each wave is
-- mirrored by min(floor(humans / 2), 2) extras with its orders.
local PLATOON_PATHS = {}
for n = 100, 110 do PLATOON_PATHS[tostring(n)] = true end
local eventFrame, eventWhere
local BuildObject = campaignRuntime and function(odf, team, where)
    if PLATOON_PATHS[where] then return NativeBuildObject(odf, team == 2 and 5 or team, where) end
    if SCALED_ODFS[odf] then
        local now = GetTime()
        if eventFrame ~= now or eventWhere ~= where then
            eventFrame, eventWhere = now, where
            campaignRuntime.BeginEvent()
        end
    end
    return campaignRuntime.Spawn(odf, team, where)
end or BuildObject
-- The DLL's "player" is the authored tank svtank0_wingman. In co-op every human is the player: that label is the
-- nearest-human token (WrapDistance, below), so the pass ambushes and the launch-pad wave fire for ANY human.
local GetHandle = campaignRuntime and function(label)
    if label == "svtank0_wingman" then return campaignRuntime.GetPlayerHandle() end
    return NativeGetHandle(label)
end or GetHandle
-- Humans are teams 1-4; the body's test for "a Soviet vehicle" is team 1.
local GetTeamNum = campaignRuntime and function(h)
    if h == nil or h == 0 then return 0 end
    local team = NativeGetTeamNum(h)
    if type(team) == "number" and team >= 1 and team <= 4 then return 1 end
    return team
end or GetTeamNum
-- The opening may show the cut multi-shot film (Restored.OpeningShot); the shot is still the body's one call.
local CameraPath = campaignRuntime and function(path, height, speed, target)
    if Restored and path == "cinpath1" then path, height, speed, target = Restored.OpeningShot(path, height, speed, target) end
    return campaignRuntime.CameraPath(path, height, speed, target)
end or CameraPath
-- A marker on a unit that is still a ticket waits for the real unit (Restored.Built).
local SetObjectiveOn = campaignRuntime and function(h)
    if type(h) == "number" and h < 0 then
        if Restored then Restored.DeferMark(-h) end
        return
    end
    return campaignRuntime.SetObjectiveOn(h)
end or SetObjectiveOn
-- CR co-op runtime <<

-- PORT SAFETY: nil/removed native handles are not a location. Return an
-- unreachable distance, so missing craft cannot accidentally trigger ambushes
-- or arrivals. Every valid-object distance and all source thresholds are intact.
local function Distance(from, to)
    if from == nil or from == 0 or not IsValid(from) then return math.huge end
    if to == nil or to == 0 then return math.huge end
    if type(to) ~= "string" and not IsValid(to) then return math.huge end
    return GetDistance(from, to)
end

local function NearestEnemy(h)
    if h == nil or h == 0 or not IsValid(h) then return nil end
    return GetNearestEnemy(h)
end

local function MarkObjective(h)
    if h ~= nil and h ~= 0 and IsValid(h) then SetObjectiveOn(h) end
end
-- CR restored content >>
-- Content the DLL cut, restored in the CR layer only (Docs/MISNS2_COOP.md lists each one with the cut block it
-- comes from), plus the co-op fixes that need state. Each restoration is gated by a RESTORED_* flag and by the
-- map actually carrying the path or object, so a map without them runs the faithful mission.
Restored = {}
if campaignRuntime then
    local runtime = campaignRuntime
    Distance = runtime.WrapDistance(Distance) -- M.player is the nearest-human token
    local function Valid(h) return h ~= nil and h ~= 0 and IsValid(h) end
    local function RState()
        local s = runtime.State()
        s.r = s.r or {}
        return s.r
    end
    local function Safe(where)
        local safe = true
        runtime.Coop.ForEachPlayerHandle(function(h)
            if Valid(h) and GetDistance(h, where) < runtime.SAFE_RADIUS then safe = false end
        end)
        return safe
    end
    -- Cut: the timed opening (cam1t..cam4t): cinpath1 for 9 s, cinpath2 on the camera pod nav1route until +24 s,
    -- cinpath4 on the launch pad until +34 s. The film rides the body's audio-gated opening; before +9 s and after
    -- +34 s (and when the map lacks a path or pod) the shot is the body's own cinpath1.
    function Restored.OpeningShot(path, height, speed, target)
        if not RESTORED_OPENING_FILM or M.openingcindone or not M.cam1t then return path, height, speed, target end
        local now = GetTime()
        if now < M.cam1t then
            return path, height, speed, target
        elseif now < M.cam3t then
            if runtime.PathExists("cinpath2") and Valid(M.nav1route) then return "cinpath2", 600, 7000, M.nav1route end
        elseif now < M.cam4t then
            if runtime.PathExists("cinpath4") and Valid(M.launchpad) then return "cinpath4", 400, 4000, M.launchpad end
        end
        return path, height, speed, target
    end
    function Restored.DeferMark(id)
        local r = RState()
        r.marks = r.marks or {}
        r.marks[id] = true
    end
    function Restored.Built(h, id)
        local r = RState()
        if r.marks and r.marks[id] then
            r.marks[id] = nil
            runtime.SetObjectiveOn(h)
        end
    end
    -- A load cannot resume a cinematic (the cameras are gone): finish the one that was running, as the body would.
    function Restored.OnLoad()
        RState().afterLoad = true
    end
    function Restored.AfterLoad()
        if M.missionstart and not M.openingcindone then
            M.openingcindone = true
            AudioMessage("misns202.wav")
        end
        if M.surrender and not M.bdcindone then
            M.bdcindone = true
            M.platooncamdone = true
            Attack(M.bd103, M.t3)
            Attack(M.bd104, M.t2)
            for _, key in ipairs({ "bd100", "bd101", "bd102", "bd105", "bd106", "bd107", "bd108", "bd109", "bd110" }) do
                if M[key] ~= nil then RemoveObject(M[key]) end
            end
            M.aud4 = AudioMessage("misns206.wav")
        end
    end
    -- Runs at the end of the body's Update, in the frame the triggering block ran, so every restored unit joins
    -- its wave's scaling event.
    function Restored.Step()
        if not M.missionstart then return end
        local r = RState()
        if r.afterLoad then r.afterLoad = nil; Restored.AfterLoad() end
        -- Cut: bd3, bd4 = BuildObject("bvraz", 2, "bdsp1"), Attack(bd3/bd4, t3, 1), SetIndependence(bd3/bd4, 1).
        if RESTORED_WAVE1_RAZ and M.wave1gone and not r.wave1raz and M.bd1 ~= nil and runtime.PathExists("bdsp1") then
            r.wave1raz = true
            M.bd3 = BuildObject("bvraz", 2, "bdsp1")
            M.bd4 = BuildObject("bvraz", 2, "bdsp1")
            Attack(M.bd3, M.t3, 1)
            Attack(M.bd4, M.t3, 1)
            SetIndependence(M.bd3, 1)
            SetIndependence(M.bd4, 1)
        end
        -- Cut (nav3 branch, with the artillery and the mines): bdcutoff1..3 = BuildObject("bvraz", 2, "nav5"),
        -- Attack(bdcutoff1, t1), Attack(bdcutoff2, t2), Attack(bdcut0ff2 [sic], t3). The typo named a variable that
        -- never existed; the third raider attacks t3. The branch is the only one that arms alerttime.
        if RESTORED_CUTOFF and M.alerttime < 1000000000.0 and not r.cutoff and runtime.PathExists("nav5") then
            r.cutoff = true
            M.bdcutoff1 = BuildObject("bvraz", 2, "nav5")
            M.bdcutoff2 = BuildObject("bvraz", 2, "nav5")
            M.bdcutoff3 = BuildObject("bvraz", 2, "nav5")
            Attack(M.bdcutoff1, M.t1)
            Attack(M.bdcutoff2, M.t2)
            Attack(M.bdcutoff3, M.t3)
        end
        -- Cut: bd25, bd26 = BuildObject("bvtank", 2, "bdsp5") beside the three raiders (no orders, as cut).
        if RESTORED_WAVE5_TANKS and M.wave5gone and not r.wave5tanks and M.bd22 ~= nil and runtime.PathExists("bdsp5") then
            r.wave5tanks = true
            M.bd25 = BuildObject("bvtank", 2, "bdsp5")
            M.bd26 = BuildObject("bvtank", 2, "bdsp5")
        end
        -- Unused shipped line misns211 ("American units on the hill") warns of wave 5 as it spawns.
        if RESTORED_WAVE5_VOICE and M.wave5gone and not r.wave5voice then
            r.wave5voice = true
            AudioMessage("misns211.wav")
        end
        -- Cut: the first camera network, nav1..nav6 = BuildObject("bpcamr", 2, "bdnet1".."bdnet6"). Nothing reads
        -- them, so each pod waits until no human is within the safe radius of its post.
        if RESTORED_NET1 and M.camnet1found and not r.net1done then
            r.net1 = r.net1 or {}
            local remaining = 0
            for i = 1, 6 do
                local path = "bdnet" .. i
                if not r.net1[i] and runtime.PathExists(path) then
                    if Safe(path) then
                        r.net1[i] = true
                        M["nav" .. i] = BuildObject("bpcamr", 2, path)
                    else
                        remaining = remaining + 1
                    end
                end
            end
            if remaining == 0 then r.net1done = true end
        end
        -- Co-op extras are not in the body's lists: when the convoy arrives every live raider retreats.
        if M.missionwon and not r.retreat then
            r.retreat = true
            for _, h in ipairs(runtime.State().live) do
                if IsAlive(h) then Retreat(h, "bdspmain", 1000) end
            end
        end
    end
    local failed
    function Restored.Run()
        local ok, err = pcall(Restored.Step)
        if not ok and not failed then
            failed = true
            print("[misns2] restored content failed: " .. tostring(err))
        end
    end
end
-- CR restored content <<

function Start()
    M = NewState()
    Setup()
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Start() end
-- CR co-op callback <<
end

-- The source AddObject(Handle) callback is empty; spawns are tracked in Execute.
function AddObject(h)
end

function Update(dt)
-- CR co-op callback >>
    if campaignRuntime and not campaignRuntime.Update(dt) then return end
-- CR co-op callback <<
--[==[/*
		Here is where you 
		put what happens 
		every frame.  
	*/]==]
    if (M.missionstart == false) then
        M.aud1 = AudioMessage("misns200.wav")
--[==[//AudioMessage ("misns202.wav");]==]
        M.launchpad = GetHandle("sblpad59_i76building")
        M.player = GetHandle("svtank0_wingman")
        M.lu = GetHandle("svfigh2_wingman")
        M.nav1route = GetHandle("apcamr5_camerapod")
--[==[//navmine = GetHandle("navmine");]==]
        M.e1a = GetHandle("svfigh3_wingman")
        M.e2b = GetHandle("svfigh5_wingman")
        M.e3a = GetHandle("svfigh6_wingman")
        M.e2a = GetHandle("svtank5_wingman")
        M.e1b = GetHandle("svtank4_wingman")
        M.e3b = GetHandle("svtank12_wingman")
        M.t1 = GetHandle("svapc0_apc")
        M.t2 = GetHandle("svapc1_apc")
        M.t3 = GetHandle("svapc2_apc")
        M.wave1start = GetTime() + 10.0
        M.missionstart = true
        AddObjective("misns201.otf", "white")
        AddObjective("misns202.otf", "white")
        AddObjective("misns203.otf", "white")
        CameraReady()
        M.cam1 = GetHandle("cam1")
        M.cam1t = GetTime() + 9.0
        M.cam2t = GetTime() + 9.01
        M.cam3t = GetTime() + 24.0
        M.cam4t = GetTime() + 34.0
-- PORT SAFETY: native GetObj(cam1)->SetName dereferenced a missing label.
-- Skip only that invalid-object call; a valid Launch Pad retains its name.
        if IsValid(M.cam1) then SetObjectiveName(M.cam1, "Launch Pad") end
    end
    if (M.openingcindone == false) then
        CameraPath("cinpath1", 500, 200, M.t1)
        if ((IsAudioMessageDone(M.aud1)) or (CameraCancelled())) then
            M.openingcindone = true
            CameraFinish()
            StopAudioMessage(M.aud1)
            AudioMessage("misns202.wav")
        end
    end
--[==[/*if
		(
		(cam1t > GetTime()) && (cam1done == false)
		)
	{
		CameraPath("cinpath1", 500, 800, t1);
	}
	if
		(
		(cam2t < GetTime()) && (cam2done == false)
		)
	{
		CameraPath("cinpath2", 600, 7000, nav1route);
		cam1done = true;
	}
	if
		(
		(cam3t < GetTime()) && (cam3done == false)
		)
	{
		CameraPath("cinpath4", 400, 4000, launchpad);
		cam2done = true;
	}
	if
		(
		(cam4t < GetTime()) && (cam4done == false)
		)
	{
		CameraFinish();
		cam3done = true;
		cam4done = true;
	}*/]==]
    if (M.newobjective == true) then
        ClearObjectives()
        if (not IsAlive(M.t1)) then
            AddObjective("misns201.otf", "red")
        end
        if (not IsAlive(M.t2)) then
            AddObjective("misns202.otf", "red")
        end
        if (not IsAlive(M.t3)) then
            AddObjective("misns203.otf", "red")
        end
        if ((IsAlive(M.t1)) and (M.t1arrive == false)) then
            AddObjective("misns201.otf", "white")
        end
        if ((IsAlive(M.t1)) and (M.t1arrive == true)) then
            AddObjective("misns201.otf", "green")
        end
        if ((IsAlive(M.t2)) and (M.t2arrive == true)) then
            AddObjective("misns202.otf", "green")
        end
        if ((IsAlive(M.t2)) and (M.t2arrive == false)) then
            AddObjective("misns202.otf", "white")
        end
        if ((IsAlive(M.t3)) and (M.t3arrive == true)) then
            AddObjective("misns203.otf", "green")
        end
        if ((IsAlive(M.t3)) and (M.t3arrive == false)) then
            AddObjective("misns203.otf", "white")
        end
        M.newobjective = false
    end
    if ((M.wave1start < GetTime()) and (M.wave1gone == false)) then
        M.bd1 = BuildObject("bvtank", 2, "bdsp1")
        M.bd2 = BuildObject("bvraz", 2, "bdsp1")
--[==[//bd3 = BuildObject ("bvraz", 2, "bdsp1");]==]
--[==[//bd4 = BuildObject ("bvraz", 2, "bdsp1");]==]
        Attack(M.bd1, M.t1, 1)
        Attack(M.bd2, M.t3, 1)
--[==[//Attack (bd3, t3, 1);]==]
--[==[//Attack (bd4, t3, 1);]==]
        SetIndependence(M.bd1, 1)
        SetIndependence(M.bd2, 1)
--[==[//SetIndependence (bd3, 1);]==]
--[==[//SetIndependence (bd4, 1);]==]
        M.wave1gone = true
        M.wave1start = 999999999999.0
    end
    if ((M.wave1gone == true) and (not IsAlive(M.bd1)) and (not IsAlive(M.bd2)) and (M.cintimeset == false)) then
        AudioMessage("misns203.wav")
        M.cintime = GetTime() +3.0
        M.cintimeset = true
    end
    if ((not IsAlive(M.bd1))
        and (not IsAlive(M.bd2))
        and (M.surrender == false)
        and (M.wave1gone == true)
        and (M.cintime < GetTime())) then
        M.aud2 = AudioMessage("misns204.wav")
        M.aud3 = AudioMessage("misns205.wav")
        M.surrender = true
        CameraReady()
        M.platooncam = GetTime() + 20.0
        M.bd100 = BuildObject("bvtank", 2, "100")
        M.bd101 = BuildObject("bvtank", 2, "101")
        M.bd102 = BuildObject("bvtank", 2, "102")
        M.bd103 = BuildObject("bvtank", 2, "103")
        M.bd104 = BuildObject("bvtank", 2, "104")
        M.bd105 = BuildObject("bvtank", 2, "105")
        M.bd106 = BuildObject("bvtank", 2, "106")
        M.bd107 = BuildObject("bvtank", 2, "107")
        M.bd108 = BuildObject("bvtank", 2, "108")
        M.bd109 = BuildObject("bvtank", 2, "109")
        M.bd110 = BuildObject("bvtank", 2, "110")
    end
    if (M.bdcindone == false) then
        if (M.surrender == true) then
            CameraPath("platooncam", 1000, 600, M.bd100)
            if (((IsAudioMessageDone(M.aud2)) and (IsAudioMessageDone(M.aud3))) or (CameraCancelled())) then
                CameraFinish()
                StopAudioMessage(M.aud2)
                StopAudioMessage(M.aud3)
                M.aud4 = AudioMessage("misns206.wav")
                M.platooncamdone = true
                Attack(M.bd103, M.t3)
                Attack(M.bd104, M.t2)
                RemoveObject(M.bd100)
                RemoveObject(M.bd101)
                RemoveObject(M.bd102)
                RemoveObject(M.bd105)
                RemoveObject(M.bd106)
                RemoveObject(M.bd107)
                RemoveObject(M.bd108)
                RemoveObject(M.bd109)
                RemoveObject(M.bd110)
                M.bdcindone = true
            end
        end
    end
--[==[/*	if 
		(
		(surrender == true) && (platooncam > GetTime())
		)

	{
		CameraPath("platooncam", 1000, 600, bd100);
	}

	if 
		(
		(platooncam < GetTime()) && (platooncamdone == false)
		)
	{
		CameraFinish();
		platooncamdone = true;
		Attack (bd103, t3);
		Attack (bd104, t2);
		RemoveObject(bd100);
		RemoveObject(bd101);
		RemoveObject(bd102);
		RemoveObject(bd105);
		RemoveObject(bd106);
		RemoveObject(bd107);
		RemoveObject(bd108);
		RemoveObject(bd109);
		RemoveObject(bd110);
	}*/]==]
-- GetNearestVehicle(path, 1) samples path point 1, as in native ScriptUtils.
-- It is not a team filter; the explicit team tests below remain unchanged.
    if (M.wave2gone == false) then
        M.enemy3 = GetNearestVehicle("bdsp2", 1)
    end
    if ((M.wave2gone == false) and (Distance(M.enemy3, "bdsp2") < 420.0)) then
        M.bd5 = BuildObject("bvraz", 2, "bdsp2")
        M.bd6 = BuildObject("bvraz", 2, "bdsp2")
        M.bd7 = BuildObject("bvraz", 2, "bdsp2")
        M.bd8 = BuildObject("bvtank", 2, "bdsp2")
        Attack(M.bd5, M.t3, 1)
        Attack(M.bd6, M.t1, 1)
        Attack(M.bd7, M.t3, 1)
        Attack(M.bd8, M.t2, 1)
        SetIndependence(M.bd5, 1)
        SetIndependence(M.bd6, 1)
        SetIndependence(M.bd7, 1)
        SetIndependence(M.bd8, 1)
        M.wave2gone = true
    end
    if (((Distance(M.t1, "nav1") < 200.0)
        or (Distance(M.t2, "nav1") < 200.0)
        or (Distance(M.t3, "nav1") < 200.0))
        and (M.wave2gone == false)) then
        M.bd5 = BuildObject("bvraz", 2, "bdsp2")
        M.bd6 = BuildObject("bvraz", 2, "bdsp2")
        M.bd7 = BuildObject("bvraz", 2, "bdsp2")
        M.bd8 = BuildObject("bvtank", 2, "bdsp2")
        Attack(M.bd5, M.t1, 1)
        Attack(M.bd6, M.t2, 1)
        Attack(M.bd7, M.t2, 1)
        Attack(M.bd8, M.t3, 1)
        SetIndependence(M.bd5, 1)
        SetIndependence(M.bd6, 1)
        SetIndependence(M.bd7, 1)
        SetIndependence(M.bd8, 1)
        M.wave2gone = true
    end
    if (M.wave3gone == false) then
        M.enemy1 = GetNearestVehicle("bdsp3", 1)
    end
    if ((M.wave3gone == false) and (Distance(M.enemy1, "bdsp3") < 450.0) and (GetTeamNum(M.enemy1) == 1)) then
        M.bd9 = BuildObject("bvartl", 2, "bdsp3")
        M.bd10 = BuildObject("bvartl", 2, "bdsp3")
        M.bd11 = BuildObject("bvtank", 2, "bdsp3")
        SetIndependence(M.bd11, 1)
        M.wave3gone = true
    end
    if ((M.wave3gone == false)
        and ((Distance(M.t1, "nav3") < 400.0)
        or (Distance(M.t2, "nav3") < 400.0)
        or (Distance(M.t3, "nav3") < 400.0))) then
        M.bd9 = BuildObject("bvartl", 2, "bdsp3")
        M.bd10 = BuildObject("bvartl", 2, "bdsp3")
        M.bd11 = BuildObject("bvtank", 2, "bdsp3")
--[==[//bdcutoff1 = BuildObject("bvraz", 2, "nav5");]==]
--[==[//bdcutoff2 = BuildObject("bvraz", 2, "nav5");]==]
--[==[//bdcutoff3 = BuildObject("bvraz", 2, "nav5");]==]
--[==[//Attack(bdcutoff1, t1);]==]
--[==[//Attack(bdcutoff2, t2);]==]
--[==[//Attack(bdcut0ff2, t3);]==]
        BuildObject("proxmine", 2, "mine1")
        BuildObject("proxmine", 2, "mine2")
        BuildObject("proxmine", 2, "mine3")
        BuildObject("proxmine", 2, "mine4")
        BuildObject("proxmine", 2, "mine5")
        BuildObject("proxmine", 2, "mine6")
        BuildObject("proxmine", 2, "mine7")
        BuildObject("proxmine", 2, "mine8")
        BuildObject("proxmine", 2, "mine9")
        BuildObject("proxmine", 2, "mine10")
        BuildObject("proxmine", 2, "mine11")
        BuildObject("proxmine", 2, "mine12")
        BuildObject("proxmine", 2, "mine13")
        BuildObject("proxmine", 2, "mine14")
        BuildObject("proxmine", 2, "mine15")
        BuildObject("proxmine", 2, "mine16")
        BuildObject("proxmine", 2, "mine17")
        BuildObject("proxmine", 2, "mine18")
        BuildObject("proxmine", 2, "mine19")
        Attack(M.bd9, M.t3)
        Attack(M.bd10, M.t2)
        Follow(M.bd11, M.bd9)
        SetIndependence(M.bd11, 1)
        M.wave3gone = true
        M.alerttime = GetTime() + 15.0
    end
    if ((M.alerttime < GetTime()) and (M.artwarning == false)) then
        MarkObjective(M.bd9)
        MarkObjective(M.bd10)
        AudioMessage("misns210.wav")
        MarkObjective(M.bd12)
        MarkObjective(M.bd13)
        M.artwarning = true
    end
    if (M.wave4gone == false) then
        M.enemy2 = GetNearestVehicle("bdsp4", 1)
    end
    if ((M.wave4gone == false) and (Distance(M.enemy2, "bdsp4") < 450.0) and (GetTeamNum(M.enemy2) == 1)) then
        M.bd12 = BuildObject("bvartl", 2, "bdsp4")
        M.bd13 = BuildObject("bvtank", 2, "bdsp4")
        M.bd14 = BuildObject("bvtank", 2, "bdsp4")
        SetIndependence(M.bd14, 1)
        M.wave4gone = true
    end
    if ((M.wave4gone == false)
        and ((Distance(M.t1, "nav3") < 200.0)
        or (Distance(M.t2, "nav3") < 200.0)
        or (Distance(M.t3, "nav3") < 200.0))) then
        M.bd12 = BuildObject("bvartl", 2, "bdsp4")
        M.bd13 = BuildObject("bvartl", 2, "bdsp4")
        M.bd14 = BuildObject("bvtank", 2, "bdsp4")
        Attack(M.bd12, M.t1)
        Attack(M.bd13, M.t2)
        Follow(M.bd14, M.bd12)
        SetIndependence(M.bd14, 1)
        M.wave4gone = true
    end
    if ((M.wave4gone == true)
        and (M.wave3gone == true)
        and (M.bdplatoonspawned == false)
        and (not IsAlive(M.bd9))
        and (not IsAlive(M.bd10))
        and (not IsAlive(M.bd12))
        and (not IsAlive(M.bd13))) then
        M.bd15 = BuildObject("bvtank", 2, "bdspmain")
        M.bd16 = BuildObject("bvtank", 2, "bdspmain")
        M.bd17 = BuildObject("bvtank", 2, "bdspmain")
        M.bd18 = BuildObject("bvtank", 2, "bdspmain")
        M.bdplatoonspawned = true
        Attack(M.bd15, M.t1)
        Attack(M.bd16, M.t1)
        Attack(M.bd17, M.t2)
        Attack(M.bd18, M.t2)
    end
    if ((M.wave5gone == false)
        and ((Distance(M.player, M.launchpad) < 550.0)
        or (Distance(M.t1, M.launchpad) < 550.0)
        or (Distance(M.t2, M.launchpad) < 550.0)
        or (Distance(M.t3, M.launchpad) < 550.0))) then
        M.bd22 = BuildObject("bvraz", 2, "bdsp5")
        M.bd23 = BuildObject("bvraz", 2, "bdsp5")
        M.bd24 = BuildObject("bvraz", 2, "bdsp5")
--[==[//bd25 = BuildObject ("bvtank", 2, "bdsp5");]==]
--[==[//bd26 = BuildObject ("bvtank", 2, "bdsp5");]==]
        Attack(M.bd22, M.t1)
        Attack(M.bd23, M.t2)
        Attack(M.bd24, M.t3)
        M.wave5gone = true
    end
    if (M.bdplatoonspawned == false) then
        M.dummy = GetNearestVehicle("bdspmain", 1)
    end
    if ((Distance(M.dummy, "bdspmain") < 420.0) and (M.bdplatoonspawned == false) and (GetTeamNum(M.dummy) == 1)) then
        M.bd15 = BuildObject("bvtank", 2, "bdspmain")
        M.bd16 = BuildObject("bvtank", 2, "bdspmain")
        M.bd17 = BuildObject("bvtank", 2, "bdspmain")
        M.bd18 = BuildObject("bvtank", 2, "bdspmain")
        M.bd19 = BuildObject("bvraz", 2, "bdspmain")
        M.bd20 = BuildObject("bvraz", 2, "bdspmain")
        M.bd21 = BuildObject("bvraz", 2, "bdspmain")
        M.bdplatoonspawned = true
    end
    if ((Distance(M.player, "bdnet4") < 550.0) and (M.camnet1found == false)) then
--[==[/*nav1 = BuildObject ("bpcamr", 2, "bdnet1");
		nav2 = BuildObject ("bpcamr", 2, "bdnet2");
		nav3 = BuildObject ("bpcamr", 2, "bdnet3");
		nav4 = BuildObject ("bpcamr", 2, "bdnet4");
		nav5 = BuildObject ("bpcamr", 2, "bdnet5");
		nav6 = BuildObject ("bpcamr", 2, "bdnet6");*/]==]
        M.cutoff1 = BuildObject("bvtank", 2, "bdnet4")
        M.cutoff2 = BuildObject("bvtank", 2, "bdnet4")
        M.cutoff3 = BuildObject("bvraz", 2, "bdnet4")
        M.cutoff4 = BuildObject("bvraz", 2, "bdnet4")
        M.cutoff5 = BuildObject("bvraz", 2, "bdnet4")
        M.cutoff6 = BuildObject("bvraz", 2, "bdnet4")
        Attack(M.cutoff1, M.t1)
        SetIndependence(M.cutoff1, 1)
        Attack(M.cutoff2, M.t1)
        SetIndependence(M.cutoff2, 1)
        Attack(M.cutoff3, M.t2)
        SetIndependence(M.cutoff3, 1)
        Attack(M.cutoff4, M.t2)
        SetIndependence(M.cutoff4, 1)
        Attack(M.cutoff5, M.t3)
        SetIndependence(M.cutoff5, 1)
        Attack(M.cutoff6, M.t3)
        SetIndependence(M.cutoff6, 1)
        M.camnet1found = true
        M.bd12 = BuildObject("bvartl", 2, "bdsp4")
        M.bd13 = BuildObject("bvartl", 2, "bdsp4")
        M.bd14 = BuildObject("bvtank", 2, "bdsp4")
-- BUG FIX: source sets wave3gone here, but these are wave 4 handles
-- (bd12-bd14 at bdsp4). That suppresses wave 3 and lets wave 4 overwrite
-- this group later. Track wave4gone instead, preserving this ambush's
-- units, orders and timing and the intended independent wave sequence.
-- Original: wave3gone = true;
        M.wave4gone = true
        Attack(M.bd12, M.t3)
        Follow(M.bd13, M.bd12)
        Follow(M.bd14, M.bd12)
    end
    if ((M.camnet1found == true) and (M.nicetry == false)) then
        M.cutoff = NearestEnemy(M.cutoff1)
    end
    if ((Distance(M.cutoff, M.cutoff1) < 400.0) and (M.nicetry == false)) then
        AudioMessage("misns209.wav")
        M.nicetry = true
    end
    if (((Distance(M.player, "bdnet9") < 410.0)
        or (Distance(M.player, "bdnet12") < 410.0))
        and (M.camnet2found == false)) then
        M.nav7 = BuildObject("bpcamr", 2, "bdnet7")
        M.nav8 = BuildObject("bpcamr", 2, "bdnet8")
        M.nav9 = BuildObject("bpcamr", 2, "bdnet9")
        M.nav10 = BuildObject("bpcamr", 2, "bdnet10")
        M.nav11 = BuildObject("bpcamr", 2, "bdnet11")
        M.nav12 = BuildObject("bpcamr", 2, "bdnet12")
        M.nav13 = BuildObject("bpcamr", 2, "bdnet13")
        M.nav14 = BuildObject("bpcamr", 2, "bdnet14")
        M.camnet2found = true
        AudioMessage("misns207.wav")
    end
    if (M.camnet2found == true) then
        M.one = GetNearestVehicle("bdnet7", 1)
        M.two = GetNearestVehicle("bdnet8", 1)
        M.three = GetNearestVehicle("bdnet9", 1)
        M.four = GetNearestVehicle("bdnet10", 1)
        M.five = GetNearestVehicle("bdnet11", 1)
        M.six = GetNearestVehicle("bdnet12", 1)
        M.seven = GetNearestVehicle("bdnet13", 1)
        M.eight = GetNearestVehicle("bdnet14", 1)
        if (((Distance(M.one, "bdnet7") < 20.0)
            or (Distance(M.two, "bdnet8") < 20.0)
            or (Distance(M.three, "bdnet9") < 20.0)
            or (Distance(M.four, "bdnet10") < 20.0)
            or (Distance(M.five, "bdnet11") < 20.0)
            or (Distance(M.six, "bdnet12") < 20.0)
            or (Distance(M.seven, "bdnet13") < 20.0)
            or (Distance(M.eight, "bdnet14") < 20.0))
            and (M.wave3gone == false)) then
            M.bd9 = BuildObject("bvartl", 2, "bdsp3")
            M.bd10 = BuildObject("bvartl", 2, "bdsp3")
            M.bd11 = BuildObject("bvtank", 2, "bdsp3")
            Attack(M.bd9, M.t3)
            Attack(M.bd10, M.t2)
            Follow(M.bd11, M.bd9)
            M.wave3gone = true
        end
    end
    if ((M.camnet2found == true)
        and ((not IsAlive(M.nav7))
        or (not IsAlive(M.nav8))
        or (not IsAlive(M.nav9))
        or (not IsAlive(M.nav10))
        or (not IsAlive(M.nav11))
        or (not IsAlive(M.nav12))
        or (not IsAlive(M.nav13))
        or (not IsAlive(M.nav14)))
        and (M.sneaktimeset == false)) then
        M.sneaktime = GetTime() + 45.0
        M.sneaktimeset = true
        AudioMessage("misns208.wav")
    end
    if ((M.sneaktime < GetTime()) and (M.patrolsent == false)) then
        M.pat1 = BuildObject("svfigh", 2, "bdspmain")
        M.pat2 = BuildObject("svfigh", 2, "bdspmain")
        M.patrolsent = true
        Goto(M.pat1, "bdnet9")
        Goto(M.pat2, "bdnet12")
    end
    if ((M.patrolsent == true) and (M.playerfound == false)) then
        M.ten = NearestEnemy(M.pat1)
        M.nine = NearestEnemy(M.pat2)
-- BUG FIX: nine comes from pat2, ten from pat1. The source tested
-- nine/pat1 twice, making the second scout branch unreachable. Pair
-- each enemy with its querying scout; keep the 50 m trigger, original
-- spawn/retarget orders and wave3gone latch. No new mission phase.
-- Original (both branches): GetDistance(nine, pat1) < 50.0f
        if ((Distance(M.nine, M.pat2) < 50.0) and (M.wave3gone == false)) then
            if (M.wave3gone == false) then
                M.bd9 = BuildObject("bvartl", 2, "bdsp3")
                M.bd10 = BuildObject("bvartl", 2, "bdsp3")
                M.bd11 = BuildObject("bvtank", 2, "bdsp3")
                Attack(M.bd9, M.t3)
                Attack(M.bd10, M.t2)
                Follow(M.bd11, M.bd9)
                M.wave3gone = true
            end
            if (M.wave3gone == true) then
                if (IsAlive(M.bd9)) then
                    Attack(M.bd9, M.nine)
                end
                if (IsAlive(M.bd10)) then
                    Attack(M.bd10, M.nine)
                end
                if (IsAlive(M.bd11)) then
                    Follow(M.bd11, M.bd9)
                end
                M.wave3gone = true
            end
        end
        if ((Distance(M.ten, M.pat1) < 50.0) and (M.wave3gone == false)) then
            if (M.wave3gone == false) then
                M.bd9 = BuildObject("bvartl", 2, "bdsp3")
                M.bd10 = BuildObject("bvartl", 2, "bdsp3")
                M.bd11 = BuildObject("bvtank", 2, "bdsp3")
                Attack(M.bd9, M.ten)
                Attack(M.bd10, M.ten)
                Follow(M.bd11, M.bd9)
                M.wave3gone = true
            end
            if (M.wave3gone == true) then
                if (IsAlive(M.bd9)) then
                    Attack(M.bd9, M.ten)
                end
                if (IsAlive(M.bd10)) then
                    Attack(M.bd10, M.ten)
                end
                if (IsAlive(M.bd11)) then
                    Follow(M.bd11, M.ten)
                end
            end
            M.wave3gone = true
        end
    end
    if ((M.patrolsent == true)
        and (M.playerfound == false)
        and ((Distance(M.pat1, "bdnet9") < 20.0)
        or (Distance(M.pat2, "bdnet12") < 20.0))
        and (M.bdplatoonspawned == false)) then
        M.bd15 = BuildObject("bvtank", 2, "bdspmain")
        M.bd16 = BuildObject("bvtank", 2, "bdspmain")
        M.bd17 = BuildObject("bvtank", 2, "bdspmain")
        M.bd18 = BuildObject("bvtank", 2, "bdspmain")
        M.bd19 = BuildObject("bvraz", 2, "bdspmain")
        M.bd20 = BuildObject("bvraz", 2, "bdspmain")
        M.bd21 = BuildObject("bvraz", 2, "bdspmain")
        M.bdplatoonspawned = true
        Attack(M.bd15, M.t1)
        SetIndependence(M.bd15, 1)
        Attack(M.bd16, M.t1)
        SetIndependence(M.bd16, 1)
        Attack(M.bd17, M.t2)
        SetIndependence(M.bd17, 1)
        Attack(M.bd18, M.t2)
        SetIndependence(M.bd18, 1)
        Attack(M.bd19, M.t3)
        SetIndependence(M.bd19, 1)
        Attack(M.bd20, M.t3)
        SetIndependence(M.bd20, 1)
        Attack(M.bd21, M.t1)
        SetIndependence(M.bd21, 1)
    end
    if ((M.patrolsent == true)
        and (M.playerfound == false)
        and ((Distance(M.pat1, "bdnet9") < 20.0)
        or (Distance(M.pat2, "bdnet12") < 20.0))) then
        if (M.wave3gone == false) then
            M.bd9 = BuildObject("bvartl", 2, "bdsp3")
            M.bd10 = BuildObject("bvartl", 2, "bdsp3")
            M.bd11 = BuildObject("bvtank", 2, "bdsp3")
            Attack(M.bd9, M.t3)
            Attack(M.bd10, M.t2)
            Follow(M.bd11, M.bd9)
            M.wave3gone = true
        end
        if (M.wave3gone == true) then
            if (IsAlive(M.bd9)) then
                Attack(M.bd9, M.t3)
            end
            if (IsAlive(M.bd10)) then
                Attack(M.bd10, M.t2)
            end
            if (IsAlive(M.bd11)) then
                Follow(M.bd11, M.bd9)
            end
        end
        M.wave3gone = true
    end
--[==[//victory points]==]
    if ((not IsAlive(M.t1)) and (M.missionfail == false)) then
        M.aud10 = AudioMessage("misns212.wav")
        M.missionfail = true
        M.newobjective = true
    end
    if ((not IsAlive(M.t2)) and (M.missionfail == false)) then
        M.aud10 = AudioMessage("misns212.wav")
        M.missionfail = true
        M.newobjective = true
    end
    if ((not IsAlive(M.t3)) and (M.missionfail == false)) then
        M.aud10 = AudioMessage("misns212.wav")
        M.missionfail = true
        M.newobjective = true
    end
-- BUG FIX: source reissues FailMission/SucceedMission every frame once
-- audio finishes. Schedule once at the same source time and debrief; all
-- preceding radio, arrival and retreat logic still runs in source order.
    if not M.outcomeSent and ((M.missionfail == true) and (IsAudioMessageDone(M.aud10))) then
        FailMission(GetTime(), "misns2l1.des")
        M.outcomeSent = true
    end
-- BUG FIX: a destroyed APC may still have a valid wreck handle. Only a
-- living APC can arrive; otherwise failure and arrival/success could fire
-- together. Living APCs retain the exact 100 m trigger and radio sequence.
    if IsAlive(M.t1) and ((Distance(M.t1, M.launchpad) < 100.0) and (M.t1arrive == false)) then
        AudioMessage("misns216.wav")
        M.t1arrive = true
        M.newobjective = true
    end
    if IsAlive(M.t2) and ((Distance(M.t2, M.launchpad) < 100.0) and (M.t2arrive == false)) then
        AudioMessage("misns217.wav")
        M.t2arrive = true
        M.newobjective = true
    end
    if IsAlive(M.t3) and ((Distance(M.t3, M.launchpad) < 100.0) and (M.t3arrive == false)) then
        AudioMessage("misns218.wav")
        M.t3arrive = true
        M.newobjective = true
    end
-- BUG FIX: source arrival flags remain true after an APC dies. Failure
-- takes precedence over victory, including during the victory radio queue.
-- This preserves "escort all three APCs" and the source's audio-gated ending;
-- it prevents contradictory debriefs without changing a successful convoy.
    if not M.missionfail
        and ((M.missionwon == false)
        and (M.t1arrive == true)
        and (M.t2arrive == true)
        and (M.t3arrive == true)) then
        M.missionwon = true
        M.aud50 = AudioMessage("misns213.wav")
        M.aud51 = AudioMessage("misns214.wav")
        M.aud52 = AudioMessage("misns215.wav")
        if (IsAlive(M.bd3)) then
            Retreat(M.bd3, "bdspmain", 1000)
        end
        if (IsAlive(M.bd4)) then
            Retreat(M.bd4, "bdspmain", 1000)
        end
        if (IsAlive(M.bd5)) then
            Retreat(M.bd5, "bdspmain", 1000)
        end
        if (IsAlive(M.bd6)) then
            Retreat(M.bd6, "bdspmain", 1000)
        end
        if (IsAlive(M.bd7)) then
            Retreat(M.bd7, "bdspmain", 1000)
        end
        if (IsAlive(M.bd8)) then
            Retreat(M.bd8, "bdspmain", 1000)
        end
        if (IsAlive(M.bd9)) then
            Retreat(M.bd9, "bdspmain", 1000)
        end
        if (IsAlive(M.bd10)) then
            Retreat(M.bd10, "bdspmain", 1000)
        end
        if (IsAlive(M.bd11)) then
            Retreat(M.bd11, "bdspmain", 1000)
        end
        if (IsAlive(M.bd12)) then
            Retreat(M.bd12, "bdspmain", 1000)
        end
        if (IsAlive(M.bd13)) then
            Retreat(M.bd13, "bdspmain", 1000)
        end
        if (IsAlive(M.bd14)) then
            Retreat(M.bd14, "bdspmain", 1000)
        end
        if (IsAlive(M.bd15)) then
            Retreat(M.bd15, "bdspmain", 1000)
        end
        if (IsAlive(M.bd16)) then
            Retreat(M.bd16, "bdspmain", 1000)
        end
        if (IsAlive(M.bd17)) then
            Retreat(M.bd17, "bdspmain", 1000)
        end
        if (IsAlive(M.bd18)) then
            Retreat(M.bd18, "bdspmain", 1000)
        end
        if (IsAlive(M.bd19)) then
            Retreat(M.bd19, "bdspmain", 1000)
        end
        if (IsAlive(M.bd20)) then
            Retreat(M.bd20, "bdspmain", 1000)
        end
        if (IsAlive(M.bd21)) then
            Retreat(M.bd21, "bdspmain", 1000)
        end
        if (IsAlive(M.bd22)) then
            Retreat(M.bd22, "bdspmain", 1000)
        end
        if (IsAlive(M.bd23)) then
            Retreat(M.bd23, "bdspmain", 1000)
        end
        if (IsAlive(M.bd24)) then
            Retreat(M.bd24, "bdspmain", 1000)
        end
        if (IsAlive(M.bd25)) then
            Retreat(M.bd25, "bdspmain", 1000)
        end
        if (IsAlive(M.bd26)) then
            Retreat(M.bd26, "bdspmain", 1000)
        end
        if (IsAlive(M.bd27)) then
            Retreat(M.bd27, "bdspmain", 1000)
        end
        if (IsAlive(M.bd100)) then
            Retreat(M.bd100, "bdspmain", 1000)
        end
        if (IsAlive(M.bd101)) then
            Retreat(M.bd101, "bdspmain", 1000)
        end
        if (IsAlive(M.bd102)) then
            Retreat(M.bd102, "bdspmain", 1000)
        end
        if (IsAlive(M.bd103)) then
            Retreat(M.bd103, "bdspmain", 1000)
        end
        if (IsAlive(M.bd104)) then
            Retreat(M.bd104, "bdspmain", 1000)
        end
        if (IsAlive(M.bd105)) then
            Retreat(M.bd105, "bdspmain", 1000)
        end
        if (IsAlive(M.bd106)) then
            Retreat(M.bd106, "bdspmain", 1000)
        end
        if (IsAlive(M.bd107)) then
            Retreat(M.bd107, "bdspmain", 1000)
        end
        if (IsAlive(M.bd108)) then
            Retreat(M.bd108, "bdspmain", 1000)
        end
        if (IsAlive(M.bd109)) then
            Retreat(M.bd109, "bdspmain", 1000)
        end
        if (IsAlive(M.bd110)) then
            Retreat(M.bd110, "bdspmain", 1000)
        end
        if (IsAlive(M.cutoff1)) then
            Retreat(M.cutoff1, "bdspmain", 1000)
        end
        if (IsAlive(M.cutoff2)) then
            Retreat(M.cutoff2, "bdspmain", 1000)
        end
        if (IsAlive(M.cutoff3)) then
            Retreat(M.cutoff3, "bdspmain", 1000)
        end
        if (IsAlive(M.cutoff4)) then
            Retreat(M.cutoff4, "bdspmain", 1000)
        end
        if (IsAlive(M.cutoff5)) then
            Retreat(M.cutoff5, "bdspmain", 1000)
        end
        if (IsAlive(M.cutoff6)) then
            Retreat(M.cutoff6, "bdspmain", 1000)
        end
        if (IsAlive(M.pat1)) then
            Retreat(M.pat1, "bdspmain", 1000)
        end
        if (IsAlive(M.pat2)) then
            Retreat(M.pat2, "bdspmain", 1000)
        end
    end
    if not M.outcomeSent
        and not M.missionfail
        and ((M.missionwon == true)
        and (IsAudioMessageDone(M.aud50))
        and (IsAudioMessageDone(M.aud51))
        and (IsAudioMessageDone(M.aud52))) then
        SucceedMission(GetTime() + 0.0, "misns2w1.des")
        M.outcomeSent = true
    end
-- CR restored content >>
    if campaignRuntime then Restored.Run() end
-- CR restored content <<
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.AfterUpdate() end
-- CR co-op callback <<
end

-- BZR serializes table values and remaps saved game handles. Do not rerun
-- Setup, recreate objects or restart audio/cinematics when restoring a save.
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
-- CR co-op callbacks >>
function AddObject(h) if campaignRuntime then return campaignRuntime.AddObject(h) end end
function CreatePlayer(id,name,team) if campaignRuntime then return campaignRuntime.CreatePlayer(id,name,team) end end
function AddPlayer(id,name,team) if campaignRuntime then return campaignRuntime.AddPlayer(id,name,team) end end
function DeletePlayer(id) if campaignRuntime then return campaignRuntime.DeletePlayer(id) end end
function Receive(from,kind,...) if campaignRuntime then return campaignRuntime.Receive(from,kind,...) end end
-- CR co-op callbacks <<
