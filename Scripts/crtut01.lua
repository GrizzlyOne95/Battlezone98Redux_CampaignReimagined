-- crtut01.lua
-- Campaign Reimagined: NSDF Mission 01 - Lunar Proving Grounds
-- Revamped interactive checkpoint tutorial on stitched misn01 + misn02 Lunar terrain.
-- Designed to guide a brand-new player step-by-step through flight, navigation,
-- radar/satellite view, combat, resupply, squad commands, base economy, power,
-- sniping/ship-stealing, and a graduation skirmish.

local RequireFix = require("crreqfix")
RequireFix.Initialize({ "campaignReimagined", "3686673790" })

local exu = nil
do
    local ok, mod = pcall(require, "exu")
    if ok and type(mod) == "table" then exu = mod end
end

local DiffUtils = nil
do
    local ok, mod = pcall(require, "DiffUtils")
    if ok and type(mod) == "table" then DiffUtils = mod end
end

local Subtitles = nil
do
    local ok, mod = pcall(require, "ScriptSubtitles")
    if ok and type(mod) == "table" then Subtitles = mod end
end

local PersistentConfig = nil
do
    local ok, mod = pcall(require, "PersistentConfig")
    if ok and type(mod) == "table" then PersistentConfig = mod end
end

local CRMoonWeather = nil
do
    local ok, mod = pcall(require, "CRMoonWeather")
    if ok and type(mod) == "table" then CRMoonWeather = mod end
end

local Environment = nil
do
    local ok, mod = pcall(require, "Environment")
    if ok and type(mod) == "table" then Environment = mod end
end

local unpackArgs = unpack or table.unpack

local PLAYER_TEAM = 1
local ENEMY_TEAM = 2

-- Mission state (persisted in Save/Load)
local M = {
    started = false,
    checkpoint = 1,       -- 1..8, 9 = graduated
    step = 0,             -- sub-step within current checkpoint
    stepTimer = 0.0,
    hintTimer = 0.0,
    respawnCooldown = 0.0,
    missionWon = false,

    -- CP1 tracking
    cp1Spawned = false,
    cp1StartX = 0.0,
    cp1StartZ = 0.0,
    cp1StartFrontX = 0.0,
    cp1StartFrontZ = 0.0,
    cp1Moved = false,
    cp1Turned = false,
    cp1Strafed = false,
    cp1TriedTank = false,

    -- CP2 tracking
    cp2NavIndex = 0,
    cp2SatChecked = false,
    cp2SatStartTime = 0.0,

    -- CP3 tracking
    cp3Wave = 0,

    -- CP4 tracking
    cp4Ordered = false,

    -- CP5 tracking
    cp5Deployed = false,
    cp5BuiltScav = false,
    cp5ScrapBaseline = 0,

    -- CP6 tracking
    cp6BuiltPower = false,
    cp6BuiltTower = false,
    cp6PowerWarned = false,

    -- CP7 tracking
    cp7StoleTank = false,

    -- Handles
    scout = nil,
    tank = nil,
    activeNav = nil,
    supplyRepair = nil,
    supplyAmmo = nil,
    wingman1 = nil,
    wingman2 = nil,
    cp4Enemy = nil,
    recycler = nil,
    scavenger = nil,
    rig = nil,
    powerPlant = nil,
    gunTower = nil,
    snipeTarget = nil,

    -- Lists
    cp3Targets = {},
    cp8Raiders = {},
}

-- ---- Safe Helpers ----------------------------------------------------------

local function SafeToast(msg, colorKey)
    if not (exu and type(exu.DisplayMessage) == "function") then return end
    local col = nil
    if colorKey and exu.CHAT_COLOR and exu.CHAT_COLOR[colorKey] then
        col = exu.CHAT_COLOR[colorKey]
    end
    pcall(exu.DisplayMessage, msg, col)
end

local function PlayVoice(wav)
    if Subtitles and type(Subtitles.Play) == "function" then
        pcall(Subtitles.Play, wav)
    elseif type(AudioMessage) == "function" then
        pcall(AudioMessage, wav)
    end
end

local function SafeIsAlive(h)
    return h ~= nil and IsValid(h) and IsAlive(h)
end

local function SetGuideObjectives(header, lines)
    ClearObjectives()
    AddObjective(header, "yellow", 12.0)
    for i = 1, #lines do
        local entry = lines[i]
        AddObjective(entry[1], entry[2] or "white", 12.0)
    end
end

local function PlaceAtPath(odf, team, pathName, pointIndex)
    local pos = GetPosition(pathName, pointIndex or 0)
    if not pos then return nil end
    local y = GetTerrainHeightAndNormal(pos)
    local spawnPos = SetVector(pos.x, y + 1.5, pos.z)
    return BuildObject(odf, team, spawnPos)
end

local function SpawnNavMarker(pathName, label)
    if SafeIsAlive(M.activeNav) then
        SetObjectiveOff(M.activeNav)
        RemoveObject(M.activeNav)
    end
    local pos = GetPosition(pathName, 0)
    if not pos then return nil end
    local y = GetTerrainHeightAndNormal(pos)
    local nav = BuildObject("apcamr", PLAYER_TEAM, SetVector(pos.x, y + 1.0, pos.z))
    if nav then
        SetObjectiveOn(nav)
        SetObjectiveName(nav, label)
    end
    M.activeNav = nav
    return nav
end

local function ClearNavMarker()
    if SafeIsAlive(M.activeNav) then
        SetObjectiveOff(M.activeNav)
        RemoveObject(M.activeNav)
    end
    M.activeNav = nil
end

local function CheckpointAnchorPath()
    if M.checkpoint == 1 then return "cp1_pad"
    elseif M.checkpoint == 2 then return "cp2_alpha"
    elseif M.checkpoint == 3 then return "cp3_combat"
    elseif M.checkpoint == 4 then return "cp4_command"
    elseif M.checkpoint == 5 or M.checkpoint == 6 then return "cp5_base"
    elseif M.checkpoint == 7 then return "cp7_snipe"
    else return "cp5_base"
    end
end

local function CountAlive(list)
    local n = 0
    for i = 1, #list do
        if SafeIsAlive(list[i]) then n = n + 1 end
    end
    return n
end

local function IsTowerPowered(h)
    if not SafeIsAlive(h) then return false end
    if exu and type(exu.IsPowered) == "function" then
        local ok, powered = pcall(exu.IsPowered, h)
        if ok and type(powered) == "boolean" then
            return powered
        end
    end
    -- Fallback if EXU power query is unavailable: check proximity to our power plant
    if SafeIsAlive(M.powerPlant) then
        return GetDistance(h, M.powerPlant) <= 180.0
    end
    return true
end

local function IsSatelliteActive()
    if exu and type(exu.GetSatState) == "function" then
        local ok, state = pcall(exu.GetSatState)
        if ok and state ~= nil then
            return state ~= 0 and state ~= false
        end
    end
    return false
end

local function EnsurePlayerHasCraft()
    if GetTime() < M.respawnCooldown then return end
    local player = GetPlayerHandle()
    if not SafeIsAlive(player) then return end
    -- During CP1 step 0 (on foot before hopping in) or CP7 (sniping on foot), being on foot is intended!
    if (M.checkpoint == 1 and M.step == 0) or M.checkpoint == 7 then
        return
    end
    if IsOdf(player, "asuser") then
        -- Check if any friendly craft is already within 70m
        local nearShip = (SafeIsAlive(M.tank) and GetDistance(player, M.tank) < 75.0)
            or (SafeIsAlive(M.scout) and GetDistance(player, M.scout) < 75.0)
        if not nearShip then
            M.respawnCooldown = GetTime() + 12.0
            local p = GetPosition(player)
            local y = GetTerrainHeightAndNormal(p)
            local fresh = BuildObject("avtank", PLAYER_TEAM, SetVector(p.x + 12.0, y + 2.0, p.z + 12.0))
            if fresh then
                M.tank = fresh
                SetObjectiveOn(fresh)
                SetObjectiveName(fresh, "Replacement Tank")
                SafeToast("Fresh Grizzly Tank dropped nearby! Walk up and hop in.", "GREEN")
            end
        end
    end
end

-- ---- Checkpoint Transitions ------------------------------------------------

local function BeginCheckpoint(cp)
    M.checkpoint = cp
    M.step = 0
    M.stepTimer = GetTime()
    M.hintTimer = GetTime() + 25.0
    ClearNavMarker()

    if cp == 1 then
        SafeToast("CHECKPOINT 1 / 8: Suit Up & Basic Flight", "YELLOW")
        PlayVoice("misn0101.wav")
        SetGuideObjectives("CHECKPOINT 1/8: SUIT UP & DRIVE", {
            { "- Walk toward the Razor Scout in front of you.", "white" },
            { "- Press your Hop-In key (E or C) to climb into the cockpit.", "green" },
        })

    elseif cp == 2 then
        SafeToast("CHECKPOINT 2 / 8: Radar, Nav Beacons & Satellite View", "YELLOW")
        PlayVoice("misn0105.wav")
        M.cp2NavIndex = 1
        SpawnNavMarker("cp2_alpha", "Nav Alpha")
        SetGuideObjectives("CHECKPOINT 2/8: NAVIGATION & RADAR", {
            { "- Follow the green radar blip to Nav Alpha.", "white" },
            { "- Your radar at the bottom shows beacons and units around you.", "green" },
        })

    elseif cp == 3 then
        SafeToast("CHECKPOINT 3 / 8: Targeting, Weapons & Resupply", "YELLOW")
        PlayVoice("misn0114.wav")
        M.cp3Wave = 1
        M.cp3Targets = {}
        for i = 0, 2 do
            local t = PlaceAtPath("svturr", ENEMY_TEAM, "cp3_targets", i)
            if t then
                -- Safe fixture policy: svturr is a known craft; hold fire for calm aiming practice
                SetIndependence(t, 0)
                Stop(t, 1)
                SetObjectiveOn(t)
                SetObjectiveName(t, "Practice Target " .. tostring(i + 1))
                M.cp3Targets[#M.cp3Targets + 1] = t
            end
        end
        M.supplyRepair = PlaceAtPath("aprepa", PLAYER_TEAM, "cp3_supply", 0)
        local sp = GetPosition("cp3_supply", 0)
        if sp then
            local sy = GetTerrainHeightAndNormal(sp)
            M.supplyAmmo = BuildObject("apammo", PLAYER_TEAM, SetVector(sp.x + 12.0, sy + 1.0, sp.z))
        end
        SetGuideObjectives("CHECKPOINT 3/8: LIVE-FIRE RANGE", {
            { "- Aim your reticle at the 3 Practice Targets and fire (Left Click).", "white" },
            { "- Press 1-4 to switch weapons. Drive over Repair/Ammo pods if needed.", "green" },
        })

    elseif cp == 4 then
        SafeToast("CHECKPOINT 4 / 8: Squad Commands & Wingmen", "YELLOW")
        PlayVoice("tran0201.wav")
        M.cp4Ordered = false
        M.wingman1 = PlaceAtPath("avfigh", PLAYER_TEAM, "cp4_wingmen", 0)
        M.wingman2 = PlaceAtPath("avtank", PLAYER_TEAM, "cp4_wingmen", 1)
        if M.wingman1 then
            SetObjectiveOn(M.wingman1)
            SetObjectiveName(M.wingman1, "Wingman Alpha-1")
        end
        if M.wingman2 then
            SetObjectiveOn(M.wingman2)
            SetObjectiveName(M.wingman2, "Wingman Alpha-2")
        end
        M.cp4Enemy = PlaceAtPath("svturr", ENEMY_TEAM, "cp4_enemy", 0)
        if M.cp4Enemy then
            SetIndependence(M.cp4Enemy, 0)
            Stop(M.cp4Enemy, 1)
            SetObjectiveOn(M.cp4Enemy)
            SetObjectiveName(M.cp4Enemy, "Squad Target")
        end
        SpawnNavMarker("cp4_command", "Command Yard")
        SetGuideObjectives("CHECKPOINT 4/8: COMMANDING WINGMEN", {
            { "- Drive to the Command Yard to meet Alpha-1 and Alpha-2.", "white" },
            { "- Select a wingman (1 or 2), then press Space -> Follow or Attack!", "green" },
        })

    elseif cp == 5 then
        SafeToast("CHECKPOINT 5 / 8: Recycler & Scrap Economy", "YELLOW")
        PlayVoice("tran0301.wav")
        if SafeIsAlive(M.wingman1) then SetObjectiveOff(M.wingman1) end
        if SafeIsAlive(M.wingman2) then SetObjectiveOff(M.wingman2) end
        M.cp5Deployed = false
        M.cp5BuiltScav = false
        M.cp5ScrapBaseline = GetScrap(PLAYER_TEAM)
        M.recycler = PlaceAtPath("avrecy", PLAYER_TEAM, "cp5_base", 0)
        if M.recycler then
            SetObjectiveOn(M.recycler)
            SetObjectiveName(M.recycler, "NSDF Recycler")
        end
        for i = 0, 3 do
            local sp = GetPosition("cp5_scrap", i)
            if sp then
                local sy = GetTerrainHeightAndNormal(sp)
                BuildObject("npscr1", 0, SetVector(sp.x, sy + 0.5, sp.z))
                BuildObject("npscr2", 0, SetVector(sp.x + 8.0, sy + 0.5, sp.z + 6.0))
            end
        end
        if GetScrap(PLAYER_TEAM) < 25 then
            AddScrap(PLAYER_TEAM, 25 - GetScrap(PLAYER_TEAM))
        end
        SetGuideObjectives("CHECKPOINT 5/8: BASE & SCRAP ECONOMY", {
            { "- Drive to the NSDF Recycler on the plateau ahead.", "white" },
            { "- Select the Recycler and order it to DEPLOY.", "green" },
            { "- Then build a Scavenger (avscav) to harvest the scrap field!", "white" },
        })

    elseif cp == 6 then
        SafeToast("CHECKPOINT 6 / 8: Construction Rig, Power & Defense", "YELLOW")
        PlayVoice("tran0401.wav")
        M.cp6BuiltPower = false
        M.cp6BuiltTower = false
        M.cp6PowerWarned = false
        if SafeIsAlive(M.recycler) then SetObjectiveOff(M.recycler) end
        M.rig = PlaceAtPath("avcnst", PLAYER_TEAM, "cp5_rig", 0)
        if M.rig then
            SetObjectiveOn(M.rig)
            SetObjectiveName(M.rig, "Construction Rig")
        end
        if GetScrap(PLAYER_TEAM) < 40 then
            AddScrap(PLAYER_TEAM, 40 - GetScrap(PLAYER_TEAM))
        end
        SetGuideObjectives("CHECKPOINT 6/8: POWER & GUN TOWERS", {
            { "- Select your Construction Rig and build a Solar Power Plant.", "white" },
            { "- Then build a Gun Tower close enough to be POWERED by it!", "green" },
        })

    elseif cp == 7 then
        SafeToast("CHECKPOINT 7 / 8: Pilot Ops & Ship Stealing", "YELLOW")
        if SafeIsAlive(M.rig) then SetObjectiveOff(M.rig) end
        M.cp7StoleTank = false
        M.snipeTarget = PlaceAtPath("svtank", ENEMY_TEAM, "cp7_snipe", 0)
        if M.snipeTarget then
            SetIndependence(M.snipeTarget, 0)
            Stop(M.snipeTarget, 1)
            SetObjectiveOn(M.snipeTarget)
            SetObjectiveName(M.snipeTarget, "Parked CCA Tank")
        end
        SetGuideObjectives("CHECKPOINT 7/8: SNIPE & STEAL A TANK", {
            { "- Drive near the Parked CCA Tank on the ridge ahead.", "white" },
            { "- Hop out on foot, switch to Sniper Rifle, snipe the pilot, and STEAL IT!", "green" },
            { "- (You may also destroy the tank if you prefer.)", "white" },
        })

    elseif cp == 8 then
        SafeToast("CHECKPOINT 8 / 8: Graduation Skirmish!", "YELLOW")
        PlayVoice("misn0120.wav")
        M.cp8Raiders = {}
        local odfs = { "svfigh", "svfigh", "svtank" }
        for i = 1, #odfs do
            local r = PlaceAtPath(odfs[i], ENEMY_TEAM, "cp8_raid", i - 1)
            if r then
                SetObjectiveOn(r)
                SetObjectiveName(r, "CCA Raider " .. tostring(i))
                if SafeIsAlive(M.recycler) then
                    Attack(r, M.recycler, 0)
                else
                    Attack(r, GetPlayerHandle(), 0)
                end
                M.cp8Raiders[#M.cp8Raiders + 1] = r
            end
        end
        if SafeIsAlive(M.wingman1) and SafeIsAlive(M.cp8Raiders[1]) then
            Attack(M.wingman1, M.cp8Raiders[1], 0)
        end
        if SafeIsAlive(M.wingman2) and SafeIsAlive(M.cp8Raiders[3]) then
            Attack(M.wingman2, M.cp8Raiders[3], 0)
        end
        SetGuideObjectives("FINAL CHECKPOINT 8/8: GRADUATION SKIRMISH", {
            { "- Defeat all 3 CCA Raiders approaching your Lunar outpost!", "white" },
            { "- Use your wingmen, Gun Tower, and driving skills together!", "green" },
        })

    elseif cp == 9 then
        M.missionWon = true
        SafeToast("CONGRATULATIONS! Lunar Proving Grounds Complete!", "GREEN")
        PlayVoice("misn0123.wav")
        SetGuideObjectives("GRADUATION COMPLETE!", {
            { "- Outstanding work, Commander! You've mastered Battlezone basics.", "green" },
            { "- Preparing launch to Mission 2: Red Arrival...", "white" },
        })
        SucceedMission(GetTime() + 6.0)
    end
end

-- ---- Checkpoint Update Loops -----------------------------------------------

local function UpdateCP1(player)
    if not M.cp1Spawned then
        M.cp1Spawned = true
        M.scout = PlaceAtPath("avfigh", PLAYER_TEAM, "cp1_scout", 0)
        if M.scout then
            SetObjectiveOn(M.scout)
            SetObjectiveName(M.scout, "Your Razor Scout")
        end
        local pad = GetPosition("cp1_pad", 0)
        if pad then
            local py = GetTerrainHeightAndNormal(pad)
            M.tank = BuildObject("avtank", PLAYER_TEAM, SetVector(pad.x - 16.0, py + 1.5, pad.z + 18.0))
            if M.tank then
                SetObjectiveName(M.tank, "Grizzly Tank")
            end
        end
    end

    if M.step == 0 then
        -- Waiting for player to hop into a ship
        if not IsOdf(player, "asuser") then
            M.step = 1
            if SafeIsAlive(M.scout) then SetObjectiveOff(M.scout) end
            local pos = GetPosition(player)
            local xf = GetTransform(player)
            M.cp1StartX, M.cp1StartZ = pos.x, pos.z
            M.cp1StartFrontX, M.cp1StartFrontZ = xf.front_x, xf.front_z
            SafeToast("Nice! Now test your thrusters: drive, strafe, and turn!", "GREEN")
            PlayVoice("misn0103.wav")
            SetGuideObjectives("CHECKPOINT 1/8: TEST YOUR THRUSTERS", {
                { "- Drive forward/back (W / S) at least 20 metres.", "white" },
                { "- Turn your nose left or right (Mouse / Arrows).", "white" },
                { "- Strafe sideways (A / D).", "white" },
            })
        end
    elseif M.step == 1 then
        local pos = GetPosition(player)
        local xf = GetTransform(player)
        local dx = pos.x - M.cp1StartX
        local dz = pos.z - M.cp1StartZ
        local dist = math.sqrt(dx * dx + dz * dz)
        if dist >= 20.0 then M.cp1Moved = true end

        local dot = xf.front_x * M.cp1StartFrontX + xf.front_z * M.cp1StartFrontZ
        if dot < 0.82 then M.cp1Turned = true end

        -- Lateral displacement relative to initial facing
        local rightX = M.cp1StartFrontZ
        local rightZ = -M.cp1StartFrontX
        local lat = math.abs(dx * rightX + dz * rightZ)
        if lat >= 6.0 then M.cp1Strafed = true end

        if M.cp1Moved and M.cp1Turned and M.cp1Strafed then
            SafeToast("Awesome piloting! Moving on to Navigation & Radar!", "GREEN")
            BeginCheckpoint(2)
        end
    end
end

local function UpdateCP2(player)
    if M.cp2NavIndex == 1 then
        if SafeIsAlive(M.activeNav) and GetDistance(player, M.activeNav) < 35.0 then
            M.cp2NavIndex = 2
            SpawnNavMarker("cp2_bravo", "Nav Bravo")
            SafeToast("Nav Alpha reached! Follow your radar to Nav Bravo.", "GREEN")
            SetGuideObjectives("CHECKPOINT 2/8: NAVIGATION & RADAR", {
                { "- Nav Alpha reached!", "green" },
                { "- Follow the radar blip through the canyon to Nav Bravo.", "white" },
            })
        end
    elseif M.cp2NavIndex == 2 then
        if SafeIsAlive(M.activeNav) and GetDistance(player, M.activeNav) < 35.0 then
            M.cp2NavIndex = 3
            SpawnNavMarker("cp2_charlie", "Nav Charlie")
            SafeToast("Nav Bravo reached! Head to Nav Charlie ahead.", "GREEN")
            SetGuideObjectives("CHECKPOINT 2/8: NAVIGATION & RADAR", {
                { "- Nav Alpha & Bravo reached!", "green" },
                { "- Proceed to Nav Charlie at the canyon exit.", "white" },
            })
        end
    elseif M.cp2NavIndex == 3 then
        if SafeIsAlive(M.activeNav) and GetDistance(player, M.activeNav) < 40.0 then
            M.cp2NavIndex = 4
            M.cp2SatStartTime = GetTime()
            ClearNavMarker()
            SafeToast("Nav Charlie reached! Tap 9 to peek at Satellite View!", "GREEN")
            SetGuideObjectives("CHECKPOINT 2/8: SATELLITE VIEW", {
                { "- Press 9 to open your overhead Satellite View.", "green" },
                { "- Press 9 again when ready to return to the cockpit.", "white" },
            })
        end
    elseif M.cp2NavIndex == 4 then
        if IsSatelliteActive() then
            M.cp2SatChecked = true
        end
        if M.cp2SatChecked and not IsSatelliteActive() then
            SafeToast("Great! Satellite View lets you command your whole army from above.", "GREEN")
            BeginCheckpoint(3)
        elseif GetTime() > M.cp2SatStartTime + 18.0 then
            SafeToast("Proceeding to the Live-Fire Combat Range!", "GREEN")
            BeginCheckpoint(3)
        end
    end
end

local function UpdateCP3(player)
    -- Replenish supply pods if the player uses them during training
    if M.supplyRepair ~= nil and not SafeIsAlive(M.supplyRepair) then
        M.supplyRepair = PlaceAtPath("aprepa", PLAYER_TEAM, "cp3_supply", 0)
    end
    if M.supplyAmmo ~= nil and not SafeIsAlive(M.supplyAmmo) then
        local sp = GetPosition("cp3_supply", 0)
        if sp then
            local sy = GetTerrainHeightAndNormal(sp)
            M.supplyAmmo = BuildObject("apammo", PLAYER_TEAM, SetVector(sp.x + 12.0, sy + 1.0, sp.z))
        end
    end

    if M.cp3Wave == 1 then
        if CountAlive(M.cp3Targets) == 0 then
            M.cp3Wave = 2
            M.cp3Targets = {}
            for i = 0, 1 do
                local s = PlaceAtPath("svfigh", ENEMY_TEAM, "cp3_targets", i)
                if s then
                    SetObjectiveOn(s)
                    SetObjectiveName(s, "Moving Drone " .. tostring(i + 1))
                    Attack(s, player, 0)
                    M.cp3Targets[#M.cp3Targets + 1] = s
                end
            end
            SafeToast("Bullseye! Now take down 2 moving CCA Scouts! Grab Repair/Ammo pods if needed.", "YELLOW")
            SetGuideObjectives("CHECKPOINT 3/8: MOVING TARGETS", {
                { "- Destroy the 2 live CCA Scout drones!", "white" },
                { "- Strafe to dodge shots, and drive over green Repair/Ammo pods to refill.", "green" },
            })
        end
    elseif M.cp3Wave == 2 then
        if CountAlive(M.cp3Targets) == 0 then
            SafeToast("Sharpshooter! Next up: Commanding your own wingmen!", "GREEN")
            BeginCheckpoint(4)
        end
    end
end

local function UpdateCP4(player)
    if SafeIsAlive(M.activeNav) and GetDistance(player, M.activeNav) < 45.0 then
        ClearNavMarker()
    end
    if not M.cp4Ordered then
        local c1 = SafeIsAlive(M.wingman1) and GetCurrentCommand(M.wingman1) or 0
        local c2 = SafeIsAlive(M.wingman2) and GetCurrentCommand(M.wingman2) or 0
        if c1 ~= 0 or c2 ~= 0 then
            M.cp4Ordered = true
            SafeToast("Order received! Now target the Squad Target and order them to ATTACK!", "GREEN")
            SetGuideObjectives("CHECKPOINT 4/8: ATTACK ORDER", {
                { "- Wingman order confirmed!", "green" },
                { "- Target the Squad Target and order your wingmen to Attack (or help destroy it).", "white" },
            })
        end
    end

    if not SafeIsAlive(M.cp4Enemy) then
        SafeToast("Squad Target destroyed! Time to deploy your mobile base!", "GREEN")
        BeginCheckpoint(5)
    end
end

local function UpdateCP5(player)
    if not SafeIsAlive(M.recycler) then
        M.recycler = PlaceAtPath("avrecy", PLAYER_TEAM, "cp5_base", 0)
        if M.recycler then
            SetObjectiveOn(M.recycler)
            SetObjectiveName(M.recycler, "NSDF Recycler")
            SafeToast("Replacement Recycler deployed on the plateau!", "YELLOW")
        end
        return
    end

    if not M.cp5Deployed and IsDeployed(M.recycler) then
        M.cp5Deployed = true
        SafeToast("Recycler deployed! Now open its menu and build a Scavenger (avscav).", "GREEN")
        SetGuideObjectives("CHECKPOINT 5/8: BUILD A SCAVENGER", {
            { "- Recycler deployed!", "green" },
            { "- Select the Recycler and build a Scavenger to collect Lunar scrap.", "white" },
        })
    end

    if M.cp5Deployed and M.cp5BuiltScav then
        if GetScrap(PLAYER_TEAM) >= M.cp5ScrapBaseline + 10 or GetTime() > M.stepTimer + 35.0 then
            SafeToast("Scrap is flowing! Next: Building Power & Base Defenses!", "GREEN")
            BeginCheckpoint(6)
        end
    elseif M.cp5Deployed and GetScrap(PLAYER_TEAM) < 20 then
        AddScrap(PLAYER_TEAM, 20 - GetScrap(PLAYER_TEAM))
    end
end

local function UpdateCP6(player)
    if not SafeIsAlive(M.rig) then
        M.rig = PlaceAtPath("avcnst", PLAYER_TEAM, "cp5_rig", 0)
        if M.rig then
            SetObjectiveOn(M.rig)
            SetObjectiveName(M.rig, "Construction Rig")
        end
        return
    end
    if GetScrap(PLAYER_TEAM) < 25 and not (M.cp6BuiltPower and M.cp6BuiltTower) then
        AddScrap(PLAYER_TEAM, 25 - GetScrap(PLAYER_TEAM))
    end

    if M.cp6BuiltPower and M.cp6BuiltTower then
        if IsTowerPowered(M.gunTower) then
            SafeToast("Gun Tower is ONLINE and POWERED! Outstanding base engineering!", "GREEN")
            BeginCheckpoint(7)
        elseif not M.cp6PowerWarned then
            M.cp6PowerWarned = true
            SafeToast("Your Gun Tower is unpowered! Build a Solar Power Plant right next to it.", "YELLOW")
            SetGuideObjectives("CHECKPOINT 6/8: POWER THE GUN TOWER", {
                { "- That Gun Tower is too far from power!", "yellow" },
                { "- Build a Solar Power Plant right beside your Gun Tower to bring it online.", "white" },
            })
        end
    end
end

local function UpdateCP7(player)
    if SafeIsAlive(M.snipeTarget) then
        -- Did the player steal the enemy tank?
        if player == M.snipeTarget or GetTeamNum(M.snipeTarget) == PLAYER_TEAM then
            M.cp7StoleTank = true
            SetObjectiveOff(M.snipeTarget)
            SafeToast("JACKPOT! You sniped the pilot and stole a CCA Tank! Ready for the Final Test!", "GREEN")
            BeginCheckpoint(8)
        end
    else
        SafeToast("Target neutralized! Incoming CCA raid — time for your Graduation Skirmish!", "GREEN")
        BeginCheckpoint(8)
    end
end

local function UpdateCP8(player)
    if CountAlive(M.cp8Raiders) == 0 then
        BeginCheckpoint(9)
    end
end

-- ---- Mission Lifecycle Hooks -----------------------------------------------

function Start()
    if Subtitles and type(Subtitles.Initialize) == "function" then
        pcall(Subtitles.Initialize, "durations.csv")
    end
    if DiffUtils and type(DiffUtils.SetupTeams) == "function" then
        pcall(DiffUtils.SetupTeams, PLAYER_TEAM, ENEMY_TEAM, 0)
    end
    if PersistentConfig and type(PersistentConfig.Initialize) == "function" then
        pcall(PersistentConfig.Initialize)
    end
    if Environment and type(Environment.Initialize) == "function" then
        pcall(Environment.Initialize)
    end
    if CRMoonWeather and type(CRMoonWeather.Initialize) == "function" then
        pcall(CRMoonWeather.Initialize)
    end
end

function AddObject(h)
    if not SafeIsAlive(h) then return end
    if GetTeamNum(h) ~= PLAYER_TEAM then return end

    if M.checkpoint == 5 and not M.cp5BuiltScav and IsOdf(h, "avscav") then
        M.cp5BuiltScav = true
        M.scavenger = h
        M.stepTimer = GetTime()
        SafeToast("Scavenger built! Watch it gather Lunar scrap automatically!", "GREEN")
        SetGuideObjectives("CHECKPOINT 5/8: HARVESTING SCRAP", {
            { "- Scavenger launched!", "green" },
            { "- Watch your Scrap meter rise as it collects scrap.", "white" },
        })
    elseif M.checkpoint == 6 then
        if IsOdf(h, "abwpow") then
            M.cp6BuiltPower = true
            M.powerPlant = h
            M.cp6PowerWarned = false
            SafeToast("Solar Power Plant online! Now build a Gun Tower nearby!", "GREEN")
            if not M.cp6BuiltTower then
                SetGuideObjectives("CHECKPOINT 6/8: BUILD A GUN TOWER", {
                    { "- Solar Power Plant built!", "green" },
                    { "- Now order your Construction Rig to build a Gun Tower near it.", "white" },
                })
            end
        elseif IsOdf(h, "abtowe") then
            M.cp6BuiltTower = true
            M.gunTower = h
            M.cp6PowerWarned = false
        end
    end
end

function Update()
    if Subtitles and type(Subtitles.Update) == "function" then
        pcall(Subtitles.Update)
    end
    if CRMoonWeather and type(CRMoonWeather.Update) == "function" then
        pcall(CRMoonWeather.Update)
    end
    if exu and type(exu.UpdateOrdnance) == "function" then
        pcall(exu.UpdateOrdnance)
    end

    if M.missionWon then return end

    local player = GetPlayerHandle()
    if not SafeIsAlive(player) then return end

    if not M.started then
        M.started = true
        BeginCheckpoint(1)
        return
    end

    EnsurePlayerHasCraft()

    if M.checkpoint == 1 then UpdateCP1(player)
    elseif M.checkpoint == 2 then UpdateCP2(player)
    elseif M.checkpoint == 3 then UpdateCP3(player)
    elseif M.checkpoint == 4 then UpdateCP4(player)
    elseif M.checkpoint == 5 then UpdateCP5(player)
    elseif M.checkpoint == 6 then UpdateCP6(player)
    elseif M.checkpoint == 7 then UpdateCP7(player)
    elseif M.checkpoint == 8 then UpdateCP8(player)
    end
end

function Save()
    return M
end

function Load(saved)
    if type(saved) == "table" then
        for k, v in pairs(saved) do
            M[k] = v
        end
    end
end
