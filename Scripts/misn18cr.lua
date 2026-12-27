-- Faithful stock misn18 port for Battlezone 98 Redux / Lua 5.1.
-- Source: Battlezone_Source/BZ1/from_bz2_dll_src/Misn18Mission.cpp.
-- Disabled C++ is retained verbatim at its original locations below.
-- Full original C++ and header, including native save/load and unused fields,
-- are preserved in References/Misn18Source/. Everything between `-- CR ... >>` and `<<` is the
-- Campaign Reimagined co-op/restoration layer (Docs/MISN18_COOP.md); outside it the port is stock-only.
local M
-- CR pilot mode >>
local RequireFix = require("crreqfix")
RequireFix.Initialize({"campaignReimagined", "3686673790"})
local PlayerPilotMode = require("PlayerPilotMode")
local PilotBranch = require("CRPilotBranch")
-- CR pilot mode <<

local function NewState()
    local state = {}
    state.openingcin = false
    state.camera1 = false
    state.camera2 = false
    state.camera3 = false
    state.wave1start = false
    state.wave2start = false
    state.wave3start = false
    state.wave4start = false
    state.wave5start = false
    state.wave6start = false
    state.missionstart = false
    state.missionfail = false
    state.transdestroyed = false
    state.transportfound = false
    state.returnwave = false
    state.missionwon = false
    state.alternateroute = false
    state.rand1brk = false
    state.rand2brk = false
    state.rand3brk = false
    state.newobjective = false
    state.dontgo = false
    state.dg1 = false
    state.dg2 = false
    state.dg3 = false
    state.builddone = false
    state.fail1 = false
    state.fail2 = false
    state.win1 = false
    state.blastoff = false
    state.thrust1 = false
    state.thrust2 = false
    state.thrust3 = false
    state.thrust4 = false
    state.fail3 = false
    state.openingcindone = false
    state.transblownup = false
    state.message1 = false
    state.message2 = false
    state.message3 = false
    state.message4 = false
    state.savwaves = false
    state.explosions = 99999.0
    state.rand1 = 99999.0
    state.rand2 = 99999.0
    state.rand3 = 99999.0
    state.gettosavtrans = 99999.0
    state.hurry1 = 99999.0
    state.hurry2 = 99999.0
    state.hurry3 = 99999.0
    state.hurry4 = 99999.0
    state.savattack = 99999.0
    state.quake_check = 99999.0
    state.next_second = 99999.0
    state.enemycheck = 99999.0
    state.transport = nil
    state.avrec = nil
    state.player = nil
    state.enemy = nil
    state.thrusterone = nil
    state.thrustertwo = nil
    state.thrusterthree = nil
    state.thrusterfour = nil
    state.w1u1 = nil
    state.w1u2 = nil
    state.w1u3 = nil
    state.w1u4 = nil
    state.w2u1 = nil
    state.w2u2 = nil
    state.w2u3 = nil
    state.w2u4 = nil
    state.w3u1 = nil
    state.w3u2 = nil
    state.w3u3 = nil
    state.w3u4 = nil
    state.w4u1 = nil
    state.w4u2 = nil
    state.w4u3 = nil
    state.w4u4 = nil
    state.w5u1 = nil
    state.w5u2 = nil
    state.w5u3 = nil
    state.w5u4 = nil
    state.w6u1 = nil
    state.w6u2 = nil
    state.w6u3 = nil
    state.w6u4 = nil
    state.aud1 = nil
    state.basenav = nil
    state.rand1a = nil
    state.rand1b = nil
    state.rand1c = nil
    state.rand2a = nil
    state.rand2b = nil
    state.rand2c = nil
    state.rand3a = nil
    state.rand3b = nil
    state.rand3c = nil
    state.dg1a = nil
    state.dg1b = nil
    state.dg1c = nil
    state.dg1d = nil
    state.dg2a = nil
    state.dg2b = nil
    state.dg2c = nil
    state.dg2d = nil
    state.dg3a = nil
    state.dg3b = nil
    state.dg3c = nil
    state.dg3d = nil
    state.fury1 = nil
    state.fury2 = nil
    state.fury3 = nil
    state.fury4 = nil
    state.sav1 = nil
    state.sav2 = nil
    state.sav3 = nil
    state.scrapcam = nil
    state.scrapcam2 = nil
    state.x = 0
    state.y = 0
    state.z = 0
    state.quake_level = 0
    state.quake_count = 0
    return state
end
M = NewState()

-- PORT FIX: the C++ enemy handle starts at 0 and GetNearestEnemy can return
-- no object, or a previously cached enemy can disappear before the next poll.
-- Guard absent/invalid object handles instead of passing them into a Lua
-- GetDistance overload. Infinity makes the proximity condition false until
-- a real object is present; all valid distances, thresholds, and routes stay
-- unchanged. This also protects player/recycler distance checks after removal.
local function Distance(from, to)
    if from == nil or from == 0 or not IsValid(from) then return math.huge end
    if to == nil or to == 0 then return math.huge end
    if type(to) ~= "string" and not IsValid(to) then return math.huge end
    return GetDistance(from, to)
end

-- CR co-op runtime >>
-- Offline and co-op share this adapter (Scripts/CRMisn18.lua); the faithful tests set CR_TEST_FAITHFUL.
-- Lexical wrappers affect this mission only. Docs/MISN18_COOP.md lists every wrapped call.
local campaignRuntime = not CR_TEST_FAITHFUL and require("CRMisn18").Create(function() return M end)
local RESTORED = campaignRuntime ~= nil and campaignRuntime ~= false
local QUAKE_CAP = campaignRuntime and campaignRuntime.QUAKE_CAP
local BuildObject = campaignRuntime and campaignRuntime.Spawn or BuildObject
local IsAlive = campaignRuntime and campaignRuntime.IsAlive or IsAlive
local GetPlayerHandle = campaignRuntime and campaignRuntime.GetPlayerHandle or GetPlayerHandle
local Goto = campaignRuntime and campaignRuntime.Goto or Goto
local SetIndependence = campaignRuntime and campaignRuntime.SetIndependence or SetIndependence
local Attack = campaignRuntime and campaignRuntime.Attack or Attack
local AudioMessage = campaignRuntime and campaignRuntime.AudioMessage or AudioMessage
local StopAudioMessage = campaignRuntime and campaignRuntime.StopAudioMessage or StopAudioMessage
local CameraReady = campaignRuntime and campaignRuntime.CameraReady or CameraReady
local CameraPath = campaignRuntime and campaignRuntime.CameraPath or CameraPath
local CameraObject = campaignRuntime and campaignRuntime.CameraObject or CameraObject
local CameraFinish = campaignRuntime and campaignRuntime.CameraFinish or CameraFinish
local CameraCancelled = campaignRuntime and campaignRuntime.CameraCancelled or CameraCancelled
local SetObjectiveName = campaignRuntime and campaignRuntime.SetObjectiveName or SetObjectiveName
local SetObjectiveOn = campaignRuntime and campaignRuntime.SetObjectiveOn or SetObjectiveOn
local SetObjectiveOff = campaignRuntime and campaignRuntime.SetObjectiveOff or SetObjectiveOff
local ClearObjectives = campaignRuntime and campaignRuntime.ClearObjectives or ClearObjectives
local AddObjective = campaignRuntime and campaignRuntime.AddObjective or AddObjective
local RemoveObject = campaignRuntime and campaignRuntime.RemoveObject or RemoveObject
local SucceedMission = campaignRuntime and campaignRuntime.SucceedMission or SucceedMission
local FailMission = campaignRuntime and campaignRuntime.FailMission or FailMission
local SetScrap = campaignRuntime and campaignRuntime.SetScrap or SetScrap
local StartEarthquake = campaignRuntime and campaignRuntime.StartEarthquake or StartEarthquake
local UpdateEarthQuake = campaignRuntime and campaignRuntime.UpdateEarthQuake or UpdateEarthQuake
local StartCockpitTimer = campaignRuntime and campaignRuntime.StartCockpitTimer or StartCockpitTimer
local GetCockpitTimer = campaignRuntime and campaignRuntime.GetCockpitTimer or GetCockpitTimer
local Damage = campaignRuntime and campaignRuntime.Damage or Damage
if campaignRuntime then Distance = campaignRuntime.WrapDistance(Distance) end
-- CR co-op runtime <<

-- CR pilot mode >>
-- N64 Pilot Mode branch (Battlezone 64 table 16, byte g_800B93D5), behind the
-- PDA Pilot Mode toggle; single player only (PlayerPilotMode is off in MP).
-- Port of Battlezone_Z64Tools redux_lua/n64m18.lua, which follows
-- mission_scripts m16_misn18.c (C line numbers are the sub_801FD51C /
-- Execute offsets in that file). N64 labels map to this BZN by position
-- (Docs/PILOT_MODE_N64_LABELS.md, "m16_misn18"): label 4 = recycler
-- (M.avrec), 6/7 = avtank0/1_wingman, 12 = transport (M.transport), 13-16 =
-- the four thrusters (M.thrusterone..four). N64 paths 44-47 have no CR path
-- (47 is 20 m off opencam1), so the four free avturr use their positions.
-- Not ported: the armory (label 18 avslf) that launches repair/ammo pods
-- (C 323-396): this BZN has no armory, only a sfield at that spot; the
-- objective 436 text swap; the Pilot end-state overrides (C 1201-1210).
local PILOT_TURRET_SPOTS = { -- paths 44-47 (z already includes the +96000)
    { 1824, 98036 }, { 1916, 98010 }, { 1931, 98060 }, { 2019, 98044 },
}

local function PilotAuthority()
    return not campaignRuntime or campaignRuntime.Coop.IsAuthority()
end

local function PilotSpot(x, z)
    return SetVector(x, GetTerrainHeightAndNormal(SetVector(x, 0, z)), z)
end

local function PilotState()
    local P = M.pilot
    if not P then
        P = PilotBranch.NewState()
        P.fighters = {}
        P.fighterCount = 0
        P.scavBuilt = false
        P.turretsSpawned = false
        M.pilot = P
    end
    return P
end

local function PilotThrusters()
    return { M.thrusterone, M.thrustertwo, M.thrusterthree, M.thrusterfour }
end

local function PilotFirstThruster()
    for _, t in ipairs(PilotThrusters()) do
        if PilotBranch.alive(t) then return t end
    end
end

-- C 195-258 (sub_801FD51C): a new avfigh takes a slot and gets its order.
local function PilotAddObject(h)
    if not IsValid(h) or not PlayerPilotMode.IsEnabled() or GetTeamNum(h) ~= 1 then return end
    if not IsOdf(h, "avfigh") then return end
    local P = PilotState()
    if not PilotBranch.Claim(P, h) then return end
    P.fighterCount = P.fighterCount + 1
    for i = 1, 8 do
        if not PilotBranch.alive(P.fighters[i]) then P.fighters[i] = h; break end
    end
    local player = GetPlayerHandle()
    if P.near then
        local target = PilotFirstThruster()
        if target then Attack(h, target, 1) end -- pilot-order: once, fighters are re-ordered every 10 s by the fighter block
    elseif PilotBranch.alive(player) then
        Follow(h, player, 1) -- pilot-order: once, fighters are re-ordered every 10 s by the fighter block
    end
end

-- C 718-1080 (Execute), run by PlayerPilotMode.Update while the toggle is on.
local function PilotUpdate()
    local player = GetPlayerHandle()
    local alive = PilotBranch.alive
    if not alive(player) or not M.missionstart then return end
    local P = PilotState()
    local now = GetTime()
    local tanks = { GetHandle("avtank0_wingman"), GetHandle("avtank1_wingman") }

    if not P.started then -- C 311-322
        P.started = true
        for _, t in ipairs(tanks) do
            if alive(t) then Follow(t, player, 1) end -- pilot-order: once, tanks are re-sent Follow by the periodic tank block below
        end
        P.fighterAt = now + 10
        -- One-shot per mission: the saved flag keeps a toggle or a save/load
        -- from placing the four free turrets twice.
        if not P.turretsSpawned then
            P.turretsSpawned = true
            for _, spot in ipairs(PILOT_TURRET_SPOTS) do
                BuildObject("avturr", 1, PilotSpot(spot[1], spot[2]))
            end
        end
    end
    PilotBranch.Lock(P, now)

    -- C 398-440: near the transport (150 m) the fighters go for the thrusters.
    P.near = alive(M.transport) and Distance(player, M.transport) < 150.0

    -- C 441-620: every 10 s the fighters attack the first standing thruster
    -- (near the transport) or follow the player; the tanks always follow.
    if P.fighterAt and P.fighterAt < now then
        P.fighterAt = now + 10
        local target = P.near and PilotFirstThruster() or nil
        for _, f in ipairs(P.fighters) do
            if alive(f) then
                if target then Attack(f, target, 1)
                elseif not P.near then Follow(f, player, 1) end
            end
        end
        for _, t in ipairs(tanks) do
            if alive(t) then Follow(t, player, 1) end
        end
    end

    -- C 621-690: one scavenger, then rebuild a fighter whenever a slot is empty.
    local rec = M.avrec
    if alive(rec) and PilotBranch.Ready(rec) then
        if not P.scavBuilt then
            if GetScrap(1) < 4 then AddScrap(1, 4) end
            if GetPilot(1) == 0 then AddPilot(1, 1) end
            if GetScrap(1) >= 4 and GetPilot(1) > 0 then
                Build(rec, "avscav", 1)
                P.scavBuilt = true
            end
        else
            local needFighter = false
            for i = 1, 8 do
                if not alive(P.fighters[i]) then needFighter = true; break end
            end
            if needFighter and GetScrap(1) >= 6 and GetPilot(1) > 0 then
                Build(rec, "avfigh", 1)
            end
        end
    end
end

local function InitializePilotMode()
    PlayerPilotMode.Initialize({ scripted = true, update = PilotUpdate,
        enable = function() PilotBranch.Adopt(PilotState(), PilotAddObject) end,
        disable = function() PilotBranch.Release(PilotState()) end }, M.playerPilotModeState)
end
-- CR pilot mode <<

function Start()
    M = NewState()
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Start() end
-- CR co-op callback <<
-- CR pilot mode >>
    if PilotAuthority() then InitializePilotMode() end
-- CR pilot mode <<
    --[==[/*
	Here's where you
	set the values
	at the start.  
	*/]==]
    M.wave1start = false
    M.wave2start = false
    M.wave3start = false
    M.wave4start = false
    M.wave5start = false
    M.wave6start = false
    M.rand1brk = false
    M.rand2brk = false
    M.rand3brk = false
    M.dontgo = false
    M.builddone = false
    M.thrust1 = false
    M.thrust2 = false
    M.thrust3 = false
    M.thrust4 = false
    M.enemy = nil
    M.enemycheck = 999999999999.0
    M.dg1 = false
    M.dg2 = false
    M.dg3 = false
    M.next_second = 99999999999.0
    M.message1 = false
    M.message2 = false
    M.message3 = false
    M.message4 = false
    M.missionstart = false
    M.missionwon = false
    M.missionfail = false
    M.transdestroyed = false
    M.transportfound = false
    M.alternateroute = false
    M.transblownup = false
    M.returnwave = false
    M.camera1 = false
    M.camera2 = false
    M.camera3 = false
    M.openingcin = false
    M.fail1 = false
    M.fail2 = false
    M.win1 = false
    M.blastoff = false
    M.newobjective = false
    M.transport = nil
    M.basenav = nil
    M.savattack = 99999999999999.0
    M.avrec = nil
    M.player = nil
    M.thrusterone = nil
    M.thrustertwo = nil
    M.thrusterthree = nil
    M.thrusterfour = nil
    M.w1u1 = nil
    M.w1u2 = nil
    M.w1u3 = nil
    M.w1u4 = nil
    M.w2u1 = nil
    M.w2u2 = nil
    M.w2u3 = nil
    M.w2u4 = nil
    M.w3u1 = nil
    M.w3u2 = nil
    M.w3u3 = nil
    M.w3u4 = nil
    M.w4u1 = nil
    M.w4u2 = nil
    M.w4u3 = nil
    M.w4u4 = nil
    M.w5u1 = nil
    M.w5u2 = nil
    M.w5u3 = nil
    M.w5u4 = nil
    M.w6u1 = nil
    M.w6u2 = nil
    M.w6u3 = nil
    M.w6u4 = nil
    M.scrapcam = nil
    M.scrapcam2 = nil
    M.rand1a = nil
    M.rand1b = nil
    M.rand1c = nil
    M.rand2a = nil
    M.rand2b = nil
    M.rand2c = nil
    M.rand3a = nil
    M.rand3b = nil
    M.rand3c = nil
    M.aud1 = nil
    M.dg1a = nil
    M.dg1b = nil
    M.dg1c = nil
    M.dg1d = nil
    M.dg2a = nil
    M.dg2b = nil
    M.dg2c = nil
    M.dg2d = nil
    M.dg3a = nil
    M.dg3b = nil
    M.dg3c = nil
    M.dg3d = nil
    M.sav1 = nil
    M.sav2 = nil
    M.sav3 = nil
    M.fail3 = false
    M.savwaves = false
    M.openingcindone = false
    M.fury1 = nil
    M.fury2 = nil
    M.fury3 = nil
    M.fury4 = nil
    M.x = 6000
    M.y = 1500
    M.z = 0
    M.rand1 = 9999999.0
    M.rand2 = 9999999.0
    M.rand3 = 9999999.0
    M.hurry1 = 999999.0
    M.hurry2 = 999999.0
    M.hurry3 = 999999.0
    M.hurry4 = 999999.0
    M.gettosavtrans = 9999999.0
    --[==[/*
		Harmless but unnessecary
		initialization of 
		quake variables.
	*/]==]
    M.quake_count = 0
    M.quake_level = 0
end

function Update(dt)
-- CR co-op callback >>
    if campaignRuntime and not campaignRuntime.Update(dt) then return end
-- CR co-op callback <<
-- CR pilot mode >>
    PlayerPilotMode.Update()
-- CR pilot mode <<
    --[==[/*
		Here is where you 
		put what happens 
		every frame.  
	*/]==]
    if M.missionstart == false then
        M.aud1 = AudioMessage("misn1801.wav")
        M.avrec = GetHandle("avrecy2_recycler")
        SetScrap(1, 80)
        M.scrapcam = GetHandle("scrapcam")
        M.scrapcam2 = GetHandle("scrapcam2")
        M.rand1 = GetTime() + 150.0
        M.rand2 = GetTime() + 230.0
        M.rand3 = GetTime() + 310.0
        M.gettosavtrans = GetTime() + 600.0
        M.basenav = GetHandle("basenav")
        SetObjectiveName(M.basenav, "Home Base")
        M.missionstart = true
        M.thrusterone = GetHandle("hbtrn20049_i76building")
        M.thrustertwo = GetHandle("hbtrn20050_i76building")
        M.thrusterthree = GetHandle("hbtrn20051_i76building")
        M.thrusterfour = GetHandle("hbtrn20052_i76building")
        M.transport = GetHandle("hbtran0038_i76building")
        StartEarthquake(2.0)
        M.quake_level = 2
        M.quake_check = GetTime() + 2.0
        M.newobjective = true
        SetObjectiveOn(M.transport)
        M.next_second = GetTime() + 5.0
        M.enemycheck = GetTime() + 3.0
    end
    M.player = GetPlayerHandle()
    if (M.transportfound == false) and (M.enemycheck < GetTime()) then
        if IsAlive(M.transport) then
            M.enemy = GetNearestEnemy(M.transport)
            M.enemycheck = GetTime() + 3.0
        end
    end
    if M.newobjective == true then
        ClearObjectives()
        if M.missionwon == true then
            AddObjective("misn1803.otf", "green")
            AddObjective("misn1802.otf", "green")
        end
        if (M.transdestroyed == true) and (M.missionwon == false) then
            AddObjective("misn1803.otf", "white")
            AddObjective("misn1802.otf", "green")
        end
        if (M.transdestroyed == false) and (M.transportfound == true) then
            AddObjective("misn1802.otf", "white")
        end
        if M.transportfound == false then
            AddObjective("misn1801.otf", "white")
        end
        M.newobjective = false
    end
    --[==[/*
		After four seconds the
		quake gets bigger for 
		two seconds.
	*/]==]
    --[==[/*if (GetTime()>quake_check)
	{
		quake_count++;
		quake_check=GetTime()+3.0f;
		if (quake_count%4==1)
		{
			UpdateEarthQuake(quake_level*3.0f);
		}
		else UpdateEarthQuake(quake_level*0.9f);

	}*/]==]
-- CR restored earthquake pulse >>
    -- The cut block above, active again [owner]: every third second the quake follows quake_level, with a
    -- larger pulse on every fourth. The pulse is bounded because no live value for level 6 x 3 exists.
    if RESTORED and (GetTime() > M.quake_check) then
        M.quake_count = M.quake_count + 1
        M.quake_check = GetTime() + 3.0
        if M.quake_count % 4 == 1 then
            UpdateEarthQuake(math.min(M.quake_level * 3.0, QUAKE_CAP))
        else
            UpdateEarthQuake(M.quake_level * 0.9)
        end
    end
-- CR restored earthquake pulse <<
    if M.openingcin == false then
        CameraReady()
        M.camera1 = true
        M.openingcin = true
    end
    if M.camera2 == true then
        if CameraPath("opencam1", 1500, 8000, M.scrapcam) then
            --[==[//	(PanDone())]==]
            M.camera2 = false
            M.camera3 = true
        end
    end
    if M.camera3 == true then
        if CameraPath("opencam2", 1500, 9000, M.scrapcam2) then
            --[==[//				(PanDone())]==]
            M.camera3 = false
            RemoveObject(M.scrapcam)
            RemoveObject(M.scrapcam2)
        end
    end
    if M.camera1 == true then
        -- SOURCE BEHAVIOR: x changes by 20 per Update, not by elapsed seconds.
        -- Keep the native camera increment; dt-scaling would alter this shot.
        M.x = M.x - 20
        if CameraPath("opencam3", M.x, 2000, M.transport) then
            --[==[//				(PanDone())]==]
            M.camera1 = false
            M.camera2 = true
        end
    end
    if M.openingcindone == false then
        if (IsAudioMessageDone(M.aud1)) or (CameraCancelled()) then
            StopAudioMessage(M.aud1)
            M.openingcindone = true
            M.camera1 = false
            M.camera2 = false
            M.camera3 = false
            CameraFinish()
        end
    end
    -- SOURCE BEHAVIOR: next_second is advanced only by the undiscovered
    -- thruster-healing block below. Once found, the transport gains 100 health
    -- every Update after that deadline; thrusters stop healing. Giving the
    -- transport a separate one-second timer would change combat difficulty.
    if M.transdestroyed == false then
        if (IsAlive(M.transport)) and (GetTime() > M.next_second) then
            AddHealth(M.transport, 100.0)
        end
    end
    if (M.transdestroyed == true) and (M.transblownup == false) then
        Damage(M.transport, 999999999.0)
        M.transblownup = true
    end
    if M.transportfound == false then
        if GetTime() > M.next_second then
            if IsAlive(M.thrusterone) then
                AddHealth(M.thrusterone, 50.0)
            end
            if IsAlive(M.thrustertwo) then
                AddHealth(M.thrustertwo, 50.0)
            end
            if IsAlive(M.thrusterthree) then
                AddHealth(M.thrusterthree, 50.0)
            end
            if IsAlive(M.thrusterfour) then
                AddHealth(M.thrusterfour, 50.0)
            end
            M.next_second = GetTime() + 1.0
        end
    end
    if (M.wave1start == false) and (
        (Distance(M.player, "spawn1a") < 100.0) or
        (Distance(M.player, "spawnalt1a") < 100.0) or
        (Distance(M.player, "cheat1a") < 200.0) or
        (Distance(M.player, "cheatalt1a") < 200.0)) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.w1u1 = BuildObject("hvsat", 2, "spawn1b")
        M.w1u3 = BuildObject("hvsat", 2, "spawnalt1b")
        Goto(M.w1u1, "transport1")
        Goto(M.w1u3, "transport2")
        SetIndependence(M.w1u1, 1)
        SetIndependence(M.w1u3, 1)
        M.wave1start = true
    end
    if (M.wave2start == false) and (
        (Distance(M.player, "spawn2a") < 100.0) or
        (Distance(M.player, "spawnalt2a") < 100.0) or
        (Distance(M.player, "cheat2a") < 200.0) or
        (Distance(M.player, "cheatalt2a") < 200.0)) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.w2u2 = BuildObject("hvsat", 2, "spawn2b")
        M.w2u4 = BuildObject("hvsat", 2, "spawnalt2b")
        Goto(M.w2u2, "transport3")
        Goto(M.w2u4, "transport4")
        SetIndependence(M.w2u2, 1)
        SetIndependence(M.w2u4, 1)
        M.wave2start = true
    end
    if (M.wave3start == false) and (
        (Distance(M.player, "spawn3a") < 100.0) or
        (Distance(M.player, "spawnalt3a") < 100.0) or
        (Distance(M.player, "cheat3a") < 200.0) or
        (Distance(M.player, "cheatalt3a") < 200.0)) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.w3u1 = BuildObject("hvsat", 2, "spawn3b")
        M.w3u3 = BuildObject("hvsat", 2, "spawnalt3b")
        Goto(M.w3u1, "transport5")
        Goto(M.w3u3, "transport6")
        SetIndependence(M.w3u1, 1)
        SetIndependence(M.w3u3, 1)
        M.wave3start = true
    end
    if (M.rand1 < GetTime()) and (M.rand1brk == false) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.rand1a = BuildObject("hvsav", 2, "spawnrand")
        Goto(M.rand1a, "transport7")
        SetIndependence(M.rand1a, 1)
        M.rand1brk = true
    end
    if (M.rand2 < GetTime()) and (M.rand2brk == false) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.rand2a = BuildObject("hvsav", 2, "spawnrand")
        Goto(M.rand2a, "transport8")
        SetIndependence(M.rand2a, 1)
        M.rand2brk = true
    end
    if (M.rand3 < GetTime()) and (M.rand3brk == false) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.rand3a = BuildObject("hvsav", 2, "spawnrand")
        Goto(M.rand3a, "transport9")
        SetIndependence(M.rand3a, 1)
        M.rand3brk = true
    end
    if (M.transdestroyed == true) and (M.dontgo == false) and (Distance(M.player, "dontgo") < 50.0) then
        AudioMessage("misn1805.wav")
        M.dontgo = true
    end
    if (M.dontgo == true) and (Distance(M.player, "dontgo1") < 100.0) and (M.dg1 == false) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.dg1a = BuildObject("hvsat", 2, "dgs1")
        M.dg1b = BuildObject("hvsav", 2, "spawn1")
        M.dg1 = true
    end
    if (M.dontgo == true) and (Distance(M.player, "dontgo2") < 100.0) and (M.dg2 == false) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.dg2a = BuildObject("hvsat", 2, "dgs2")
        M.dg2b = BuildObject("hvsav", 2, "spawn1")
        M.dg2 = true
    end
    if (M.dontgo == true) and (Distance(M.player, "dontgo3") < 100.0) and (M.dg3 == false) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.dg3a = BuildObject("hvsat", 2, "dgs3")
        M.dg3b = BuildObject("hvsav", 2, "spawn1")
        M.dg3 = true
    end
    if (not IsAlive(M.thrusterone)) and (not IsAlive(M.thrustertwo)) and (not IsAlive(M.thrusterthree)) and (not IsAlive(M.thrusterfour)) and (M.transdestroyed == false) then
        AudioMessage("misn1804.wav")
        M.transdestroyed = true
        M.newobjective = true
        M.hurry1 = GetTime() + 60.0
        M.hurry2 = GetTime() + 85.0
        M.hurry3 = GetTime() + 115.0
        M.hurry4 = GetTime() + 140.0
        M.quake_level = 6
        StartCockpitTimer(180.0, 120.0, 30.0)
    end
    if (M.hurry1 < GetTime()) and (M.missionwon == false) then
        AudioMessage("misn1809.wav")
        M.hurry1 = GetTime() + 99999999.0
    end
    if (M.hurry2 < GetTime()) and (M.missionwon == false) then
        AudioMessage("misn1810.wav")
        M.hurry2 = GetTime() + 99999999.0
    end
    if (M.hurry3 < GetTime()) and (M.missionwon == false) then
        AudioMessage("misn1811.wav")
        M.hurry3 = GetTime() + 99999999.0
    end
    if (M.hurry4 < GetTime()) and (M.missionwon == false) then
        AudioMessage("misn1812.wav")
        M.hurry4 = GetTime() + 99999999.0
    end
    if (M.transportfound == false) and (
        (Distance(M.player, "transfound") < 100.0) or
        (Distance(M.enemy, M.transport) < 200.0)) then
        AudioMessage("misn1816.wav")
        M.transportfound = true
        if IsAlive(M.transport) then
            SetObjectiveOff(M.transport)
        end
        if IsAlive(M.thrusterone) then
            SetObjectiveOn(M.thrusterone)
        end
        if IsAlive(M.thrustertwo) then
            SetObjectiveOn(M.thrustertwo)
        end
        if IsAlive(M.thrusterthree) then
            SetObjectiveOn(M.thrusterthree)
        end
        if IsAlive(M.thrusterfour) then
            SetObjectiveOn(M.thrusterfour)
        end
        M.savattack = GetTime() + 180.0
        M.newobjective = true
        if M.wave1start == false then
-- CR Fury scaling >>
            if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
            M.w1u1 = BuildObject("hvsat", 2, "spawn1b")
            M.w1u3 = BuildObject("hvsat", 2, "spawnalt1b")
            Goto(M.w1u1, "transport1")
            Goto(M.w1u3, "transport2")
            SetIndependence(M.w1u1, 1)
            SetIndependence(M.w1u3, 1)
            M.wave1start = true
        end
        if M.wave2start == false then
-- CR Fury scaling >>
            if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
            M.w2u2 = BuildObject("hvsat", 2, "spawn2b")
            M.w2u4 = BuildObject("hvsat", 2, "spawnalt2b")
            Goto(M.w2u2, "transport3")
            Goto(M.w2u4, "transport4")
            SetIndependence(M.w2u2, 1)
            SetIndependence(M.w2u4, 1)
            M.wave2start = true
        end
        if M.wave3start == false then
-- CR Fury scaling >>
            if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
            M.w3u1 = BuildObject("hvsat", 2, "spawn3b")
            M.w3u3 = BuildObject("hvsat", 2, "spawnalt3b")
            Goto(M.w3u1, "transport5")
            Goto(M.w3u3, "transport6")
            SetIndependence(M.w3u1, 1)
            SetIndependence(M.w3u3, 1)
            M.wave3start = true
        end
    end
    if (M.transdestroyed == false) and (M.savwaves == false) and (M.savattack < GetTime()) then
        M.savwaves = true
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.fury1 = BuildObject("hvsav", 2, "spawnrand")
        M.fury2 = BuildObject("hvsav", 2, "spawnrand")
        M.fury3 = BuildObject("hvsav", 2, "spawnrand2")
        M.fury4 = BuildObject("hvsav", 2, "spawnrand2")
        Attack(M.fury1, M.avrec)
        Attack(M.fury2, M.avrec)
        Attack(M.fury3, M.avrec)
        Attack(M.fury4, M.avrec)
-- CR restored voice >>
        if RESTORED then AudioMessage("misn1817.wav") end
-- CR restored voice <<
    end
    -- SOURCE BEHAVIOR: once enabled, this wave replaces itself only when all
    -- four units die, and continues even after transport destruction. Adding a
    -- transdestroyed gate here would reduce pressure during the escape.
    if M.savwaves == true then
        if (not IsAlive(M.fury1)) and (not IsAlive(M.fury2)) and (not IsAlive(M.fury3)) and (not IsAlive(M.fury4)) then
-- CR Fury scaling >>
            if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
            M.fury1 = BuildObject("hvsav", 2, "spawnrand")
            M.fury2 = BuildObject("hvsav", 2, "spawnrand")
            M.fury3 = BuildObject("hvsav", 2, "spawnrand2")
            M.fury4 = BuildObject("hvsav", 2, "spawnrand2")
            Attack(M.fury1, M.avrec)
            Attack(M.fury2, M.avrec)
            Attack(M.fury3, M.avrec)
            Attack(M.fury4, M.avrec)
        end
    end
    if (M.transportfound == false) and (M.gettosavtrans < GetTime()) and (M.fail1 == false) then
        FailMission(GetTime() + 5.0, "misn18l1.des")
        AudioMessage("misn1806.wav")
        M.fail1 = true
    end
    -- SOURCE BEHAVIOR: victory uses <200 m, while timer failure requires >400 m.
    -- The 200..400 m band and the independent failure latches are intentional
    -- fidelity choices here; tightening them would change escape outcomes.
    if (M.transdestroyed == true) and (Distance(M.player, M.avrec) > 400.0) and (GetCockpitTimer() <= 0) and (M.fail2 == false) then
        CameraReady()
        FailMission(GetTime() + 7.0, "misn18l2.des")
        AudioMessage("misn1807.wav")
        M.fail2 = true
        M.blastoff = true
    end
    if (not IsAlive(M.avrec)) and (M.fail3 == false) then
        M.fail3 = true
        FailMission(GetTime() + 7.0, "misn18l3.des")
        -- The DLL really references misn1704.wav for recycler loss; retain it.
        AudioMessage("misn1704.wav")
    end
    if M.blastoff == true then
        M.y = M.y + 500
        CameraObject(M.player, 1, M.y, 1000, M.player)
    end
    if ((Distance(M.player, "return1") < 100.0) or
        (Distance(M.player, "return2") < 100.0)) and
        (M.returnwave == false) and (M.transdestroyed == true) then
-- CR Fury scaling >>
        if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR Fury scaling <<
        M.sav1 = BuildObject("hvsat", 2, "spawnreturn")
        --[==[//sav2 = BuildObject ("hvsat",2, "spawnreturn");]==]
        --[==[//sav3 = BuildObject ("hvsav",2, "spawnreturn");]==]
-- CR restored return units >>
        if RESTORED then
            M.sav2 = BuildObject("hvsat", 2, "spawnreturn")
            M.sav3 = BuildObject("hvsav", 2, "spawnreturn")
        end
-- CR restored return units <<
        M.returnwave = true
    end
    if (Distance(M.player, M.avrec) < 200.0) and (M.transdestroyed == true) and (M.missionwon == false) then
        AudioMessage("misn1808.wav")
        SucceedMission(GetTime() + 12.0)
        M.fail2 = true
        M.missionwon = true
        M.newobjective = true
    end
    if (not IsAlive(M.thrusterone)) and (M.thrust1 == false) then
        M.z = M.z + 1
        M.thrust1 = true
    end
    if (not IsAlive(M.thrustertwo)) and (M.thrust2 == false) then
        M.z = M.z + 1
        M.thrust2 = true
    end
    if (not IsAlive(M.thrusterthree)) and (M.thrust3 == false) then
        M.z = M.z + 1
        M.thrust3 = true
    end
    if (not IsAlive(M.thrusterfour)) and (M.thrust4 == false) then
        M.z = M.z + 1
        M.thrust4 = true
    end
    if (M.z == 1) and (M.message1 == false) then
        AudioMessage("misn1813.wav")
        M.message1 = true
    end
    if (M.z == 2) and (M.message2 == false) then
        AudioMessage("misn1814.wav")
        M.message2 = true
    end
    if (M.z == 3) and (M.message3 == false) then
        AudioMessage("misn1815.wav")
        M.message3 = true
    end
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.AfterUpdate() end
-- CR co-op callback <<
end

-- Stock LuaMission serializes this table's primitive values and engine types,
-- including object handles and the AudioMessage token; it remaps handles on load.
-- Load restores the saved flags, timers, and camera counters without Setup or
-- replaying the first-frame mission initialization.
function Save()
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Save() end
-- CR co-op callback <<
-- CR pilot mode >>
    M.playerPilotModeState = PlayerPilotMode.Save()
-- CR pilot mode <<
    return M, M.playerPilotModeState
end

function Load(state, pilotModeData)
    M = state
-- CR pilot mode >>
    M.playerPilotModeState = pilotModeData or M.playerPilotModeState
    if PilotAuthority() then InitializePilotMode() end
-- CR pilot mode <<
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Load() end
-- CR co-op callback <<
end

-- CR co-op callbacks >>
function AddObject(h)
    PilotAddObject(h)
    if campaignRuntime then return campaignRuntime.AddObject(h) end
end
function CreatePlayer(id,name,team) if campaignRuntime then return campaignRuntime.CreatePlayer(id,name,team) end end
function AddPlayer(id,name,team) if campaignRuntime then return campaignRuntime.AddPlayer(id,name,team) end end
function DeletePlayer(id) if campaignRuntime then return campaignRuntime.DeletePlayer(id) end end
function Receive(from,kind,...) if campaignRuntime then return campaignRuntime.Receive(from,kind,...) end end
-- CR co-op callbacks <<

-- aiCore combat-only layer >>
-- Scripted CCA units get aiCore's per-unit combat layer only (Scripts/CRCombatAI.lua); this script keeps every
-- order, wave and production. Single player only (enemy team 2 is a human slot in co-op, so CRCombatAI skips network games).
;(function() -- an anonymous function: the main chunk is at the 200-local limit
    local okCombat, CRCombatAI = pcall(require, 'CRCombatAI')
    if not okCombat then print('[CRCombatAI] not loaded: ' .. tostring(CRCombatAI)) end
    if okCombat then
        local COMBAT_TEAM = 2
        local bodyAddObject, bodyUpdate, bodySave, bodyLoad = AddObject, Update, Save, Load
        function AddObject(h)
            local result = bodyAddObject(h)
            CRCombatAI.OnAddObject(h, COMBAT_TEAM)
            return result
        end
        function CreateObject(h) CRCombatAI.OnCreateObject(h, COMBAT_TEAM) end
        function Update(dt)
            bodyUpdate(dt)
            CRCombatAI.Update(COMBAT_TEAM)
        end
        -- aiCore's state is a new trailing Save value; a save without it enables the layer on the first Update.
        function Save()
            local state, pilotModeData = bodySave()
            return state, pilotModeData, CRCombatAI.Save()
        end
        function Load(state, pilotModeData, combatData)
            bodyLoad(state, pilotModeData)
            CRCombatAI.Load(combatData)
        end
    end
end)()
-- aiCore combat-only layer <<
