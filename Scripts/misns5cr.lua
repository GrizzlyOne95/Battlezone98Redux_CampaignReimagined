-- Faithful stock misns5 port for Battlezone 98 Redux / Lua 5.1.
-- Source: Battlezone_Source/BZ1/from_bz2_dll_src/Misns5Mission.cpp
-- Source blob: 27a86be1800531bf576a211acb4fdd356458260e.
-- All disabled gameplay code is retained inline; exact original declarations,
-- comments, and native serialization are in References/Misns5Source/.
-- No EXU/OpenShim or campaign helper is required.
-- CR co-op layer >>
-- Campaign Reimagined co-op layer (Docs/MISNS5_COOP.md). Everything between `-- CR ... >>` and `<<` is
-- the CR layer (shared runtime Scripts/CRCCARuntime.lua, restorations, Titan weather); outside it this file is
-- the faithful port above, byte for byte (Tools/Test-Misns5CoopSourceParity.py).
-- CR co-op layer <<

local function NewState()
    -- Native Load initializes all fields before Setup, including unused ones.
    return {
        camera1 = false, start_done = false, defender = false,
        com_dead = false, last_phase = false, third_attack = false,
        fourth_attack = false, won = false, lost = false,
        second_message = false, third_message = false,
        art_dead = false, apc_here = false,
        add_defender = 99999.0, wave = 99999.0, chaff = 99999.0,
        camera_time = 99999.0, apc_wave = 99999.0,
        wave_count = 0, wave_type = 0, aud = 0,
        -- Handles a1/a2, t1..t4, h1/h2, geyser1/2, recy, muf, commander,
        -- cam1 (unused), and killme begin nil, equivalent to native NULL.
    }
end

-- Initialize before map AddObject callbacks; Start must not erase discovery.
local M = NewState()
-- CR pilot mode >>
-- N64 Pilot Mode branch (Battlezone 64 table 21, byte g_800B93D5), behind the PDA Pilot Mode toggle; single
-- player only (the runtime owns PlayerPilotMode, Scripts/CRCCARuntime.lua, config.pilotMode). Port of
-- Battlezone_Z64Tools redux_lua/n64ms5.lua, which follows m21_misns5.c (C line numbers below). N64 labels map to
-- this BZN by position (Docs/PILOT_MODE_N64_LABELS.md, "m21_misns5"): 5 = svrecy0_recycler, 23 = svmuf0_factory,
-- 3/4 = eggeizr11/12_geyser, 25/26 = svscav1/2_scavenger, 27/13 = svltnk0/svtank59_wingman, 20-22 = the power
-- plants sblpow2-4, 17-19 = the towers sbtowe0-2. The N64 constructor n64p377 is the stock svcnst (8) and its
-- scavenger svscvn1 is svscav. This region sits before the co-op runtime shadows, so every name below is the real
-- native.
-- Adaptations: the ammo pod is a BuildAt on the player; the constructor's drop-off (C 274-283) is a Dropoff order;
-- the recycler/factory re-send uses PilotBranch.Resend (Goto the geyser). Not ported: voice/text/debrief swaps (the
-- constructor-lost fail uses misns5l1.des instead of debrief 410), the FailMission on g_8006A201 (C 192-195), and
-- the engine countdown globals g_801BFABC.. (C 753-758).
local Pilot = { module = "CRPilotBranch" }
local PILOT_REBUILD = { -- C 346-479: power plants then towers: odf, scrap (base slots 1-6)
    { "sbspow", 4 }, { "sbspow", 4 }, { "sbspow", 4 },
    { "sbtowe", 6 }, { "sbtowe", 6 }, { "sbtowe", 6 },
}

function Pilot.Branch() return require(Pilot.module) end -- lazy: the mod's require paths exist after RequireFix

function Pilot.State()
    local P = M.pilot
    if not P then
        P = Pilot.Branch().NewState()
        -- C 38-83: cached slots (tanks 27/13, scavengers 25/26, six base objects).
        P.tank = { GetHandle("svltnk0_wingman"), GetHandle("svtank59_wingman") }
        P.scav = { GetHandle("svscav1_scavenger"), GetHandle("svscav2_scavenger") }
        P.base = { GetHandle("sblpow2_powerplant"), GetHandle("sblpow3_powerplant"), GetHandle("sblpow4_powerplant"),
                   GetHandle("sbtowe0_turret"), GetHandle("sbtowe1_turret"), GetHandle("sbtowe2_turret") }
        P.pos = {}
        P.wantAmmo, P.ammoArmed, P.buildSlot = 0, true, 0
        P.skip = { GetHandle("svtank2_wingman") } -- label 1 is not an N64 tank slot
        M.pilot = P
    end
    return P
end

function Pilot.InSlots(list, h)
    for i = 1, 4 do
        if list[i] == h then return true end
    end
    return false
end

-- C 86-187: player-team units built in Pilot Mode fill the N64 slots.
function Pilot.AddObject(h)
    if GetTeamNum(h) ~= 1 then return end
    local P = Pilot.State()
    local Branch = Pilot.Branch()
    if not Branch.Claim(P, h) then return end
    local alive = Branch.alive
    if IsOdf(h, "svscav") then -- C 103-109
        if Pilot.InSlots(P.scav, h) then return end
        if not alive(P.scav[1]) then P.scav[1] = h
        elseif not alive(P.scav[2]) then P.scav[2] = h end
    elseif IsOdf(h, "svtank") then -- C 111-127 (svltnk is not re-slotted)
        if Pilot.InSlots(P.tank, h) or Pilot.InSlots(P.skip, h) then return end
        for i = 1, 4 do
            if not alive(P.tank[i]) then P.tank[i] = h; break end
        end
        local player = GetPlayerHandle()
        if alive(player) then Follow(h, player, 1) end -- pilot-order: once, re-sent by FollowPlayer every 30 s
    elseif IsOdf(h, "svcnst") then -- C 129-134
        P.cnst = h
        P.buildSlot = 0
        P.dropPending = false
    elseif IsOdf(h, "sbspow") then -- C 136-154
        if P.buildSlot >= 1 and P.buildSlot <= 3 then P.base[P.buildSlot] = h; P.buildSlot = 0 end
    elseif IsOdf(h, "sbtowe") then -- C 156-176
        if P.buildSlot >= 4 and P.buildSlot <= 6 then P.base[P.buildSlot] = h; P.buildSlot = 0 end
    elseif IsOdf(h, "sspammo") then -- C 178-183
        if not alive(P.ammo) then P.ammo = h; P.ammoArmed = true end
    end
end

-- C 190-633, run by PlayerPilotMode.Update while the toggle is on.
function Pilot.Update()
    local Branch = Pilot.Branch()
    local alive = Branch.alive
    local player = GetPlayerHandle()
    if not alive(player) or not M.start_done then return end
    local P = Pilot.State()
    local now = GetTime()
    local rec, muf = M.recy, M.muf
    Branch.Lock(P, now)

    -- C 243-270, at the end of the intro: the two starting tanks follow and the base positions are cached.
    if not M.camera1 and not P.started then
        P.started = true
        for i = 1, 2 do
            if alive(P.tank[i]) then Follow(P.tank[i], player, 1) end -- pilot-order: once, re-sent by FollowPlayer every 30 s
        end
        for i = 1, 6 do
            if alive(P.base[i]) then
                local p = GetPosition(P.base[i])
                P.pos[i] = { x = p.x, y = p.y, z = p.z }
            end
        end
    end

    -- C 285-297: an ammo pickup is requested when the player is low and none stands.
    if GetAmmo(player) < 0.75 and not alive(P.ammo) and P.ammoArmed then P.wantAmmo = 1 end
    -- C 299-335: an idle recycler/factory is sent to its geyser again.
    Branch.Resend(P, "rec", rec, M.geyser1, now)
    Branch.Resend(P, "muf", muf, M.geyser2, now)

    -- C 337-344: the constructor is the extra fail condition. Armed only once it was seen alive with the mode on,
    -- so a mid-mission toggle after it fell does not fail the mission at once.
    if alive(P.cnst) then P.cnstSeen = true end
    if P.cnstSeen and not alive(P.cnst) and not P.ending and not M.won and not M.lost then
        P.ending = true
        M.lost = true
        FailMission(now + 10.0, "misns5l1.des")
        return
    end

    -- C 274-283: the constructor takes its building to the cached position.
    if P.dropPending and alive(P.cnst) then
        local pos = P.pos[P.buildSlot]
        if pos then Dropoff(P.cnst, SetVector(pos.x, pos.y, pos.z), 1) end -- pilot-order: once, base-building extra, not win-critical (judged, per-mission check pending)
        P.dropPending = false
    end
    -- C 346-479: the constructor rebuilds each destroyed plant or tower at its recorded position.
    if alive(P.cnst) and not P.dropPending and P.buildSlot == 0 and not IsBusy(P.cnst) then
        for i, r in ipairs(PILOT_REBUILD) do
            if not alive(P.base[i]) and P.pos[i] and GetScrap(1) >= r[2] then
                Build(P.cnst, r[1], 1)
                P.buildSlot, P.dropPending = i, true
                break
            end
        end
    end

    -- C 481-507: the four tank slots re-follow on a craft change and every 30 s (not the scavengers).
    local tanks = {}
    for i = 1, 4 do
        if P.tank[i] ~= nil then tanks[#tanks + 1] = P.tank[i] end
    end
    Branch.FollowPlayer(P, tanks, player, now, 30)

    -- C 508-632: one blocking chain; the first step whose need holds wins the frame.
    local recAlive = alive(rec)
    if recAlive and (not alive(P.scav[1]) or not alive(P.scav[2])) then -- C 509-537, with the scrap/pilot top-up
        if Branch.Ready(rec) then
            if GetScrap(1) < 4 then AddScrap(1, 4) end
            if GetPilot(1) == 0 then AddPilot(1, 1) end
            if GetScrap(1) >= 4 and GetPilot(1) > 0 then Build(rec, "svscav", 1) end
        end
    elseif P.wantAmmo > 0 and recAlive then -- C 541-558
        if Branch.Ready(rec) and GetScrap(1) > 0 then
            BuildAt(rec, "sspammo", player, 1)
            P.ammoArmed = false
            P.wantAmmo = P.wantAmmo - 1
        end
    elseif alive(muf) and (not alive(P.tank[1]) or not alive(P.tank[2])) then -- C 561-576
        if Branch.Ready(muf) and GetScrap(1) >= 8 and GetPilot(1) > 0 then Build(muf, "svtank", 1) end
    elseif alive(muf) and M.last_phase and (not alive(P.tank[3]) or not alive(P.tank[4])) then -- C 577-605
        if Branch.Ready(muf) and GetScrap(1) >= 8 and GetPilot(1) > 0 then Build(muf, "svtank", 1) end
    elseif recAlive and not alive(P.cnst) and Branch.Ready(rec) and GetScrap(1) >= 8 and GetPilot(1) > 0 then -- C 609-627
        Build(rec, "svcnst", 1)
    end
end

function Pilot.Enable() Pilot.Branch().Adopt(Pilot.State(), Pilot.AddObject) end
function Pilot.Disable() Pilot.Branch().Release(Pilot.State()) end
-- CR pilot mode <<
-- CR co-op runtime >>
-- Offline and co-op share this adapter (Scripts/CRCCARuntime.lua); the faithful tests set CR_TEST_FAITHFUL.
-- Lexical wrappers affect this mission only. Docs/MISNS5_COOP.md lists every wrapped call and restoration.
-- Each RESTORED_* flag switches one cut-content restoration off (Docs/MISNS5_COOP.md, "Restored content").
local RESTORED_INTEL = true
local SCRAP_PER_GUEST = 10
local Restored
if not CR_TEST_FAITHFUL then require("crreqfix").Initialize({"campaignReimagined", "3686673790"}) end -- the asset searcher cuts module names to 11 chars
local campaignRuntime = not CR_TEST_FAITHFUL and require("CRCCARuntime").Create(function() return M end, {
    id = "misns5", leaderTeam = 1, enemyTeam = 5, mapEnemyTeam = 2, blackDogUnits = true,
    rallyPoints = { [0] = "svrecy0_recycler" },
    pilotMode = { update = Pilot.Update, addObject = Pilot.AddObject, enable = Pilot.Enable, disable = Pilot.Disable },
    -- The chaff fighters, the APC strike and the factory waves are the scaled spawns; the artillery, the
    -- commander walker, the enemy recycler with its guards and the scavengers are not.
    scaledOdfs = { avfigh = true, avapc = true, bvltnk = true, bvhraz = true },
    -- spawn3/spawn4 sit inside the player base; the three outer approaches and the map edge are the fallbacks.
    fallbackEntries = { "spawn5", "spawn6", "spawn7", "edge_path" },
    scrapPerGuest = SCRAP_PER_GUEST,
    failDes = "misns5l1.des",
    wonFlags = { "won" },
    endedFlags = { "won", "lost" },
    weather = { module = "CRTitanWeather", sites = "CRTitanSitesS5", ops = { "TitanState", "TitanRoll" },
        startLevel = 1, targetLevel = 2,
        beats = function(titan, state, s)
            local beats = s.titanBeats
            if beats == nil then beats = {}; s.titanBeats = beats end
            -- Hazy once the opening briefing is over and the defenders are out.
            if (not beats.hazy) and state.defender then
                beats.hazy = true
                titan.SetTargetLevel(2)
            end
            -- Drizzle closes in with the APC strike on the factory.
            if (not beats.drizzle) and state.h1 ~= nil then
                beats.drizzle = true
                titan.SetTargetLevel(3)
            end
            -- The shroud falls for the last phase: the enemy recycler and the intelligence briefing.
            if (not beats.shroud) and state.last_phase then
                beats.shroud = true
                titan.SetTargetLevel(4)
            end
            if (not beats.easing) and state.won then
                beats.easing = true
                titan.SetTargetLevel(2)
            end
        end },
})
local RESTORED = campaignRuntime ~= nil and campaignRuntime ~= false
local spawn = campaignRuntime and campaignRuntime.Spawn
local BuildObject = campaignRuntime and function(odf, team, where)
    local h = spawn(odf, team, where)
    if odf == "spcamr" and Restored then Restored.Pod(h) end
    return h
end or BuildObject
local IsOdf = campaignRuntime and campaignRuntime.IsOdf or IsOdf
local IsValid = campaignRuntime and campaignRuntime.IsValid or IsValid
local IsAlive = campaignRuntime and campaignRuntime.IsAlive or IsAlive
local GetDistance = campaignRuntime and campaignRuntime.GetDistance or GetDistance
-- The Black Dog base brain (the "CR Black Dog base" region below fills this table). With the base running, the
-- final phase's SetAIP goes to it instead of the native planner: one brain per team.
local BD = {}
local SetAIP = campaignRuntime and function(name, team)
    if BD.Final and BD.Final(name) then return end
    return campaignRuntime.SetAIP(name, team)
end or SetAIP
local Goto = campaignRuntime and campaignRuntime.Goto or Goto
local Attack = campaignRuntime and campaignRuntime.Attack or Attack
local Defend2 = campaignRuntime and campaignRuntime.Defend2 or Defend2
local AudioMessage = campaignRuntime and campaignRuntime.AudioMessage or AudioMessage
local StopAudioMessage = campaignRuntime and campaignRuntime.StopAudioMessage or StopAudioMessage
local CameraReady = campaignRuntime and campaignRuntime.CameraReady or CameraReady
local CameraPath = campaignRuntime and campaignRuntime.CameraPath or CameraPath
local CameraFinish = campaignRuntime and campaignRuntime.CameraFinish or CameraFinish
local CameraCancelled = campaignRuntime and campaignRuntime.CameraCancelled or CameraCancelled
local ClearObjectives = campaignRuntime and campaignRuntime.ClearObjectives or ClearObjectives
local AddObjective = campaignRuntime and campaignRuntime.AddObjective or AddObjective
local SetObjectiveOn = campaignRuntime and campaignRuntime.SetObjectiveOn or SetObjectiveOn
local SucceedMission = campaignRuntime and campaignRuntime.SucceedMission or SucceedMission
local FailMission = campaignRuntime and campaignRuntime.FailMission or FailMission
-- The enemy is team 5 in the co-op map; the body still reads and writes the DLL's team 2.
-- Stock fix: AddObject's `GetTeamNum(h) ~= 2` filter would otherwise ignore every enemy (commander, routing).
local GetTeamNum = campaignRuntime and function(h)
    local team = GetTeamNum(h)
    if team == 5 then return 2 end
    return team
end or GetTeamNum
-- Stock fix: the DLL's strategic AI for team 2 is Start()'s SetAIControl(2, true); the runtime already enables
-- team 5 at chunk load (SetAIControl is a chunk-root call), so Start's call becomes a no-op.
local SetAIControl = campaignRuntime and function() end or SetAIControl
local SetPilot = campaignRuntime and function(team, amount)
    if team == 2 then team = 5 end
    return SetPilot(team, amount)
end or SetPilot
-- The 10 starting scrap is the shared base's: each guest adds a bounded bonus (same rule as SetScrap).
local AddScrap = campaignRuntime and function(team, amount)
    if team == 1 then amount = amount + SCRAP_PER_GUEST * (campaignRuntime.HumanCount() - 1)
    elseif team == 2 then team = 5 end
    return AddScrap(team, amount)
end or AddScrap
-- Combat-only aiCore (Docs/MISNS5_COOP.md): the enemy units get aiCore's combat layer (special combat, sniping, craft
-- stealing) and nothing else; this script keeps every order, wave and the native AIP. Authority only.
-- The "CR Black Dog base" region below turns aiCore's base brain on for what the enemy base itself produces.
local aiCore = campaignRuntime and require("aiCore")
local COMBAT_TEAM = 5 -- the real enemy team (the body sees it as 2 through the GetTeamNum shadow)
local combatReady = false
local function CombatAuthority()
    return aiCore and (not campaignRuntime.Coop.IsNetworkGame() or campaignRuntime.Coop.IsAuthority())
end
local function CombatUpdate()
    if not CombatAuthority() then return end
    if not combatReady then
        combatReady = true
        aiCore.EnableCombatOnly(COMBAT_TEAM, aiCore.Factions.CCA)
        aiCore.BootstrapCombatOnly(COMBAT_TEAM)
    end
    -- Pilot specials stay on: pilot persons of team 5 can be retasked by sniping/craft stealing.
    aiCore.UpdateCombatOnly()
end
-- CR co-op runtime <<
local function Valid(h)
    return h ~= nil and h ~= 0 and IsValid(h)
end
local function Command(command, h, target)
    -- PORT FIX: native null/stale handles cannot issue useful orders. Guard
    -- Lua's handle overloads on failed spawns/missing map objects; valid orders,
    -- flags and timers remain in the same source order without adding retries.
    if Valid(h) and Valid(target) then command(h, target) end
end
-- CR restored content >>
-- Content the DLL left unfinished, restored in the CR layer only (Docs/MISNS5_COOP.md lists the source block).
-- Gated by a RESTORED_* flag and by the object actually existing.
Restored = {}
if campaignRuntime then
    -- Source: `SetObjectiveOn(killme);  // should be sam`. The intelligence pod (spcamr at path camera1) is built
    -- for the last phase but only the enemy recycler is ever marked. With the restoration the pod is marked too.
    function Restored.Pod(h)
        if not RESTORED_INTEL or not Valid(h) then return end
        pcall(campaignRuntime.SetObjectiveOn, h)
        pcall(campaignRuntime.SetObjectiveName, h, "Intelligence Camera")
    end
end
-- CR restored content <<
-- CR early ladder >>
-- Early pressure before the commander walker falls (Docs/MISNS5_COOP.md, "Early ladder"): an APC raid, bombers, then
-- bomber and howitzer attacks on the player recycler. Black Dog ODFs: bvapc (via avapc), bvhraz (the Bomber),
-- bvartl (howitzer, deployed), bvtank (patrols), bsheav (the sniper). Authority only: the runtime stops Update on
-- guests. State lives in M.cr_t0 / M.cr_step, so it saves and loads with the rest of M.
local CR_LADDER = {
    { at = 105, apc = 1, entry = "spawn6", target = "muf" },
    { at = 180, bombers = 2, entry = "spawn5", target = "muf" },
    { at = 300, bombers = 1, entry = "spawn6", target = "recy", howitzer = true },
    { at = 600, bombers = 2, entry = "spawn5", target = "recy" },
    { at = 900, bombers = 3, entry = "spawn6", target = "recy" },
}
local function CRLadderStep(step)
    if campaignRuntime then campaignRuntime.BeginEvent() end
    local target = step.target == "recy" and M.recy or M.muf
    if not Valid(target) then target = M.recy end
    if not Valid(target) then return end
    for _ = 1, step.apc or 0 do Command(Attack, BuildObject("avapc", 2, step.entry), target) end
    for _ = 1, step.bombers or 0 do Command(Attack, BuildObject("bvhraz", 2, step.entry), target) end
    if step.howitzer then
        local h = BuildObject("bvartl", 2, "cr_howitzer")
        if Valid(h) then Deploy(h) end
    end
end
-- CR early ladder <<
-- CR Black Dog base >>
-- A small Black Dog base round the enemy recycler, run by aiCore (Docs/MISNS5_COOP.md, "Black Dog base").
-- The stock mission leaves the recycler (M.killme, built at path spawn7 with the APC strike) parked with two guard
-- tanks until the final phase. Here aiCore's base brain takes team 5 as soon as that recycler exists: it deploys the
-- recycler and a factory on the two geysers, runs scavengers and turrets, has a constructor raise one power plant
-- and two gun towers, and sends what the factory builds out in squads. Everything the script itself spawns (waves,
-- ladder, guards, patrols) stays combat-only, so the script keeps those orders.
-- Authority only (BD.Update runs after the body, which guests never reach). The stage is M.cr_base: nil = not set
-- up, 1 = set up, 2 = starter scrap granted, -1 = released to the native planner. aiCore saves the lists itself.
-- The Black Dog recycler (bvrecy) builds avcnst, not the bvcnst that raises bb* buildings, so the script supplies
-- the constructor; and it builds bvraz, not aiCore's BDOG "scout" bvfigh, so slots name their ODF.
BD.plan = {
    enabled = true,
    entry = "spawn7",                  -- where the recycler arrives; the constructor arrives there too
    recyclerGeyser = "eggeizr15_geyser",
    factoryGeyser = "cr_bd_geyser",
    radius = 400,                      -- production this close to the recycler belongs to the base
    pilots = 30,                       -- the stock "in case we load AIP" amount
    starterScrap = 30,                 -- once, when the recycler has deployed (its hold is 30)
    constructors = 3,                  -- the first and two replacements
    constructorDelay = 180,            -- seconds before a lost constructor is replaced
    config = {
        manageBase = true, manageFactories = true, manageConstructor = true, autoManage = true,
        resourceBoost = true, autoBuild = false, manageTacticalOrders = false, requireConstructorFirst = false,
        enableParatroopers = false, scavengerCount = 2,
    },
    -- { category, odf }, built in this order.
    recycler = { { "scavenger", "bvscav" }, { "scavenger", "bvscav" }, { "factory", "bvmuf" },
                 { "turret", "bvturr" }, { "turret", "bvturr" } },
    factory = { { "tank", "bvtank" }, { "rockettank", "bvrckt" } },
    -- { odf, path }: power first (bbspow powers 200 m), then the towers.
    buildings = { { "bbspow", "cr_bd_power" }, { "bbtowe", "cr_bd_tower1" }, { "bbtowe", "cr_bd_tower2" } },
    -- Final phase, in place of crns5.aip (its two scavengers come from the script itself).
    finalRecycler = { { "turret", "bvturr" }, { "turret", "bvturr" }, { "turret", "bvturr" },
                      { "scout", "bvraz" }, { "scout", "bvraz" } },
    finalFactory = { { "tank", "bvtank" }, { "tank", "bvtank" }, { "rockettank", "bvrckt" } },
}
function BD.Team()
    if not (BD.plan.enabled and aiCore and combatReady) then return nil end
    return aiCore.ActiveTeams and aiCore.ActiveTeams[COMBAT_TEAM]
end
function BD.AddSlots(team, slots, list, producerType)
    local priority = 0
    for p in pairs(list) do
        if type(p) == "number" and p > priority then priority = p end
    end
    for _, slot in ipairs(slots) do
        -- No factory without a second geyser (a save made before the map had one).
        if slot[1] ~= "factory" or Valid(GetHandle(BD.plan.factoryGeyser)) then
            priority = priority + 1
            team:AddUnitToBuildList(list, slot[2], priority, slot[1], producerType)
        end
    end
end
function BD.Configure(team)
    local plan = BD.plan
    team.faction = aiCore.Factions.BDOG
    for key, value in pairs(plan.config) do team:SetConfig(key, value) end
    team:SetMaintainList({}, {}, true) -- an empty, locked plan: only the slots below exist
    BD.AddSlots(team, plan.recycler, team.recyclerBuildList, "recycler")
    BD.AddSlots(team, plan.factory, team.factoryBuildList, "factory")
    for i, building in ipairs(plan.buildings) do
        if campaignRuntime.PathExists(building[2]) then team:AddBuilding(building[1], building[2], i) end
    end
end
-- Back to combat-only: the native planner takes the team (the recycler never deployed under aiCore).
function BD.Release(team)
    for _, key in ipairs({ "manageBase", "manageFactories", "manageConstructor", "autoManage", "resourceBoost" }) do
        team:SetConfig(key, false)
    end
    M.cr_base = -1
end
function BD.HumanDistance(where)
    BD.humanDistance = BD.humanDistance or campaignRuntime.WrapDistance(GetDistance)
    return BD.humanDistance(campaignRuntime.PLAYERS, where)
end
-- The constructor arrives at the recycler's own entry, and only with no human near it (no pop-in).
function BD.Constructor(now)
    local plan = BD.plan
    if Valid(M.cr_base_cnst) and IsAlive(M.cr_base_cnst) then return end
    if M.cr_base_cnst ~= nil then
        M.cr_base_cnst = nil
        M.cr_base_cnst_at = now + plan.constructorDelay
    end
    if (M.cr_base_cnst_n or 0) >= plan.constructors or now < (M.cr_base_cnst_at or 0) then return end
    if BD.HumanDistance(plan.entry) < campaignRuntime.SAFE_RADIUS then return end
    BD.spawning = true
    local h = BuildObject("bvcnst", 2, plan.entry)
    BD.spawning = false
    if Valid(h) then
        M.cr_base_cnst = h
        M.cr_base_cnst_n = (M.cr_base_cnst_n or 0) + 1
    end
end
function BD.Update()
    local team = BD.Team()
    if not team or M.won or M.lost or M.cr_base == -1 then return end
    local recycler = M.killme
    if not (Valid(recycler) and IsAlive(recycler)) then return end
    local plan = BD.plan
    if M.cr_base == nil then
        -- A save from before the base, already in the final phase, keeps the native planner it loaded with.
        if M.last_phase then M.cr_base = -1; return end
        M.cr_base = 1
        BD.Configure(team)
        if not IsDeployed(recycler) then Command(Goto, recycler, GetHandle(plan.recyclerGeyser)) end
        SetPilot(2, plan.pilots)
    end
    if M.cr_base == 1 and IsDeployed(recycler) then
        M.cr_base = 2
        AddScrap(2, plan.starterScrap)
    end
    BD.Constructor(GetTime())
end
-- From AddObject (authority): true when the base brain took the object. The base owns what its recycler,
-- factory and constructor make (objects that appear outside the script's Update), its own constructor, and
-- scavengers near the recycler; every other team-5 object stays combat-only.
function BD.Claim(h)
    if (M.cr_base or 0) < 1 or not BD.Team() then return false end
    if not Valid(h) or GetTeamNum(h) ~= 2 then return false end
    local recycler = M.killme
    if not Valid(recycler) or h == recycler then return false end
    if not (IsCraft(h) or IsBuilding(h)) then return false end
    if GetDistance(h, recycler) > BD.plan.radius then return false end
    if BD.inScript and not BD.spawning and not IsOdf(h, "bvscav") then return false end
    aiCore.AddObject(h)
    if IsOdf(h, "bvmuf") then Command(Goto, h, GetHandle(BD.plan.factoryGeyser)) end
    return true
end
-- From the SetAIP shadow, at the final phase: true when the base brain took the escalation.
function BD.Final(name)
    local team = BD.Team()
    if not team or (M.cr_base or 0) < 1 or M.cr_base_final then return false end
    local recycler = M.killme
    if not (Valid(recycler) and IsAlive(recycler) and IsDeployed(recycler)) then
        BD.Release(team)
        return false
    end
    M.cr_base_final = true
    BD.AddSlots(team, BD.plan.finalRecycler, team.recyclerBuildList, "recycler")
    BD.AddSlots(team, BD.plan.finalFactory, team.factoryBuildList, "factory")
    return true
end
-- CR Black Dog base <<

function Start()
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Start() end
-- CR co-op callback <<
    -- LuaMission must enable the native AiMission's strategic AI at startup
    -- so the later SetAIP works. Never call SetAIControl from Update or Load.
    SetAIControl(2, true)
end

-- CR co-op callback >>
-- An ejected Black Dog pilot reaches no other callback.
function CreateObject(h)
    if combatReady and CombatAuthority() then aiCore.WatchEjectedPilot(h, COMBAT_TEAM, aiCore.AddCombatObject) end
end
-- CR co-op callback <<

function AddObject(h)
-- CR co-op callback >>
    if campaignRuntime then
        campaignRuntime.AddObject(h)
        -- Only the authority orders units; guests see the replicated objects.
        if not campaignRuntime.Coop.IsAuthority() then return end
        if combatReady and not BD.Claim(h) then
            aiCore.TrackWorldObject(h) -- keeps the target cache complete for every team
            if GetTeamNum(h) == 2 then aiCore.AddCombatObject(h) end
        end
    end
-- CR co-op callback <<
    if not Valid(h) or GetTeamNum(h) ~= 2 then return end
    if IsOdf(h, "avwalk") then
        --[[
				The first walker is
					"the commander"
        ]]
        -- PORT FIX: native commander=h overwrites the first walker whenever
        -- the final AIP builds another. Capture only the first, even after its
        -- death, so reinforcements cannot postpone the intended death trigger.
        -- The original single-commander sequence and 120-second delay are kept.
        if M.commander == nil or M.commander == 0 then M.commander = h end
    end
    if IsOdf(h, "bvltnk") or IsOdf(h, "bvhraz") or IsOdf(h, "avfigh") then
        -- Map objects can arrive before Execute binds recy. Resolve the same
        -- named recycler for those callbacks; later waves use the stored handle.
        Command(Goto, h, M.recy or GetHandle("svrecy0_recycler"))
    end
end

-- Stock bug: misns5.aip asks the Black Dog base for Soviet svturr turrets it cannot build; crns5.aip is the same plan
-- with bvturr.
local SetAIP = (function()
    local stockSetAIP = SetAIP
    local AIP = { ["misns5.aip"] = "crns5.aip" }
    return function(name, ...) return stockSetAIP(AIP[name] or name, ...) end
end)()

function Update(dt)
-- CR co-op callback >>
    BD.inScript = true -- objects made from here to the end of Update are the script's, not the base's production
    if campaignRuntime and not campaignRuntime.Update(dt) then return end
    if campaignRuntime then CombatUpdate() end
-- CR co-op callback <<
    if not M.start_done then
        M.recy = GetHandle("svrecy0_recycler")
        AddScrap(1, 10)
        M.camera1 = true
        M.camera_time = GetTime() + 17.0
        M.apc_wave = GetTime() + 70.0
        M.start_done = true
        M.t4 = GetHandle("sbhang0_repairdepot")
        M.a1 = BuildObject("avartl", 2, "spawn1")
        M.a2 = BuildObject("avartl", 2, "spawn2")
        CameraReady()
        M.aud = AudioMessage("misns501.wav")
    end
    if M.camera1 then
        if Valid(M.t4) then CameraPath("campath", 5000, 2500, M.t4) end
        if IsAudioMessageDone(M.aud) and not M.second_message then
            M.aud = AudioMessage("misns503.wav")
            M.second_message = true
        end
        --[[
		if ((second_message) && (IsAudioMessageDone(aud))
			&& (!third_message))
		{
			aud=AudioMessage("misns503.wav");
			third_message=true;
		}
        ]]
        -- (GetTime()>camera_time)) -- source's disabled camera deadline.
        -- Keep the audio-driven ending: camera_time is intentionally unused.
        if CameraCancelled() or IsAudioMessageDone(M.aud) then
            M.chaff = GetTime() + 180.0
            M.t1 = GetHandle("sblpow2_powerplant")
            M.t2 = GetHandle("sblpow3_powerplant")
            M.t3 = GetHandle("sblpow4_powerplant")
            M.recy = GetHandle("svrecy0_recycler")
            M.muf = GetHandle("svmuf0_factory")
            M.geyser1 = GetHandle("eggeizr11_geyser")
            M.geyser2 = GetHandle("eggeizr12_geyser")
            Command(Goto, M.recy, M.geyser1)
            Command(Goto, M.muf, M.geyser2)
            Command(Attack, M.a1, M.t1)
            Command(Attack, M.a2, M.t2)
            M.add_defender = GetTime() + 10.0
            CameraFinish()
            ClearObjectives()
            AddObjective("misns501.otf", "white")
            StopAudioMessage(M.aud)
            M.camera1 = false
        end
    end
    if M.defender and not M.third_attack and not IsAlive(M.t1) then
        Command(Attack, M.a1, M.t3)
        M.third_attack = true
    end
    if M.defender and not M.fourth_attack and not IsAlive(M.t2) then
        Command(Attack, M.a2, M.t4)
        M.fourth_attack = true
    end
    if GetTime() > M.add_defender then
        BuildObject("avwalk", 2, "spawn3")
        -- BuildObject("avtank",2,"spawn3");
        M.add_defender = 99999.0
        SetPilot(2, 30) -- in case we load AIP
        M.defender = true
    end
    if M.defender and not M.art_dead and not IsAlive(M.a1) and not IsAlive(M.a2) then
        AudioMessage("misns504.wav")
        M.art_dead = true
    end
    -- PORT FIX: the source tests h1!=NULL but not whether either distance
    -- operand survives. A deleted APC/factory must not announce arrival or
    -- enter a bad overload. The living-APC <100m trigger is unchanged.
    if M.defender and Valid(M.h1) and Valid(M.muf) and not M.apc_here
        and GetDistance(M.h1, M.muf) < 100.0 then
        M.apc_here = true
        AudioMessage("misns505.wav")
    end
-- CR early ladder >>
    if M.start_done and not M.won and not M.lost then
        if M.cr_t0 == nil and not M.last_phase then
            -- Opening: three tanks patrol west of the base and one sniper holds the south-east overlook.
            M.cr_t0 = GetTime()
            M.cr_step = 1
            for i = 1, 3 do
                local h = BuildObject("bvtank", 2, "cr_patrol" .. i)
                if Valid(h) then Patrol(h, "cr_patrol" .. i, 1) end
            end
            BuildObject("bsheav", 2, "cr_sniper")
        end
        -- The ladder ends when the final phase opens (the enemy recycler itself exists from the APC strike).
        local step = CR_LADDER[M.cr_step or 1]
        if step and not M.last_phase and GetTime() >= M.cr_t0 + step.at then
            M.cr_step = (M.cr_step or 1) + 1
            CRLadderStep(step)
        end
    end
-- CR early ladder <<
    if GetTime() > M.chaff then
        -- rand()%4*10.0f: keep the four discrete 50/60/70/80-second gaps.
        M.chaff = GetTime() + 50.0 + math.random(0, 3) * 10.0
-- CR co-op scaling >>
    if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR co-op scaling <<
        BuildObject("avfigh", 2, "spawn5")
    end
    if GetTime() > M.apc_wave then
-- CR co-op scaling >>
    if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR co-op scaling <<
        M.h1 = BuildObject("avapc", 2, "spawn6")
        M.h2 = BuildObject("avapc", 2, "spawn6")
        M.killme = BuildObject("avrecy", 2, "spawn7")
        local protect = BuildObject("bvtank", 2, "spawn7")
        -- Native Defend(protect,killme) maps to Lua Defend2, not Defend's
        -- priority overload; both guards must defend the enemy recycler.
        Command(Defend2, protect, M.killme)
        protect = BuildObject("bvtank", 2, "spawn7")
        Command(Defend2, protect, M.killme)
        Command(Attack, M.h1, M.muf)
        Command(Attack, M.h2, M.muf)
        M.apc_wave = 99999.0
    end
    if M.defender and not IsAlive(M.commander) and not M.com_dead then
        M.wave = GetTime() + 120.0
        M.com_dead = true
    end
    if GetTime() > M.wave then
        M.wave_count = M.wave_count + 1
        M.wave = GetTime() + 180.0
        --wave_type=rand()%2
        AudioMessage("misns505.wav")
-- CR co-op scaling >>
    if campaignRuntime then campaignRuntime.BeginEvent() end
-- CR co-op scaling <<
        if M.wave_count ~= 1 then
            BuildObject("bvltnk", 2, "spawn5")
            BuildObject("bvltnk", 2, "spawn5")
            BuildObject("bvltnk", 2, "spawn5")
        else
            BuildObject("bvhraz", 2, "spawn6")
            BuildObject("bvhraz", 2, "spawn6")
            BuildObject("bvhraz", 2, "spawn6")
        end
        if M.wave_count == 3 then
            --[[
				Build a recycler
				at spawn7 avrecy
				
            ]]
            M.last_phase = true
            -- killme=BuildObject("avrecy",2,"spawn7");
            BuildObject("avscav", 2, "spawn7")
            BuildObject("avscav", 2, "spawn7")
            local sam = BuildObject("spcamr", 1, "camera1")
            if Valid(M.killme) then SetObjectiveOn(M.killme) end -- should be sam
            -- The source comment suggests sam, but the active code marks
            -- killme. Keep that marker and unused camera pod; changing the
            -- intelligence presentation requires an explicit design decision.
            AddObjective("misns502.otf", "white")
            AudioMessage("misns506.wav")
            --[[
				Now LoadAIP.
            ]]
            SetAIP("misns5.aip")
            --[[
				Our intelligence.
            ]]
        end
    end
    if M.last_phase and not IsAlive(M.killme) and not M.won and not M.lost then
        M.won = true
        AudioMessage("misns508.wav")
        SucceedMission(GetTime() + 10.0, "misns5w1.des")
    end
    if not IsAlive(M.recy) and not M.lost and not M.won then
        M.lost = true
        AudioMessage("misns507.wav")
        FailMission(GetTime() + 10.0, "misns5l1.des")
    end
-- CR Black Dog base >>
    BD.Update()
    BD.inScript = false
-- CR Black Dog base <<
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.AfterUpdate() end
-- CR co-op callback <<
end

function Save()
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Save() end
-- CR co-op callback <<
    return M
end

function Load(state)
    -- LuaMission restores game handles/audio and primitive table fields;
    -- never replay Setup, briefing, spawns or timers on load.
    M = state
-- CR co-op callback >>
    if campaignRuntime then campaignRuntime.Load() end
-- CR co-op callback <<
end
-- CR co-op callbacks >>
function CreatePlayer(id,name,team) if campaignRuntime then return campaignRuntime.CreatePlayer(id,name,team) end end
function AddPlayer(id,name,team) if campaignRuntime then return campaignRuntime.AddPlayer(id,name,team) end end
function DeletePlayer(id) if campaignRuntime then return campaignRuntime.DeletePlayer(id) end end
function Receive(from,kind,...) if campaignRuntime then return campaignRuntime.Receive(from,kind,...) end end
-- aiCore's state is a new trailing Save value; a save without it loads and enables combat-only mode on the first Update.
local stockSave, stockLoad = Save, Load
function Save()
    local state = stockSave()
    if combatReady then return state, aiCore.Save() end
    return state
end
function Load(state, aiData)
    stockLoad(state)
    combatReady = false
    if aiCore and aiData ~= nil and CombatAuthority() then
        aiCore.Load(aiData)
        combatReady = true
    end
end
-- CR co-op callbacks <<
