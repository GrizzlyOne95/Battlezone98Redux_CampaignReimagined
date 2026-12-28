-- crtrn01.lua
-- NSDF Combat Training: all four stock trainings as one mission.
-- Part 1 is Training 1's course and target range; part 2 is Trainings 2-4
-- (turret, Recycler, wingmen) grown into building and defending a small base.
--
-- Rules this script keeps, because the first attempt (crtut01) broke all of them:
--   * One voice/text queue. Nothing starts while a line is playing, and lines a
--     faster player no longer needs are dropped at the next step.
--   * Nothing appears near the player. Scenery and actors are placed in the first
--     Update, a kilometre away; drones come from the "drones" point farthest off.
--   * It cannot be failed or stuck: any craft will do, actors are kept alive, and
--     a step whose engine query is unavailable passes after a while.
--   * BuildObject craft come with a pilot, so a craft for the player to board gets
--     RemovePilot.
-- Map and markers: Tools/MissionBuild/Build-TrainingMap.py. Test: Tools/Test-CrTrn01.lua

SetLabel = SetLabel or SettLabel

local RequireFix = require("crreqfix")
RequireFix.Initialize({"campaignReimagined", "3686673790"})

local exu = require("exu")
local DiffUtils = require("DiffUtils")
local Subtitles = require("ScriptSubtitles")
local CRKeyNames = require("CRKeyNames")
local Shuttle = require("CRShuttle")
local keys = CRKeyNames.keys

local PLAYER, ENEMY = 1, 2
local SPAWN_DISTANCE = 350.0     -- drones appear at least this far from the player
local OBJECTIVE_REFRESH = 20.0

-- Everything here is saved: numbers, booleans, strings, handles and tables of them.
local S = {
    stage = 0, step = 0, stepTime = 0.0, nagTime = 0.0, objectiveTime = 0.0,
    point = 0, built = {}, foes = {}, shuttle = {},
}

local voice = {}                 -- lines still to play; not saved
local loaded = false
local STAGES                     -- filled in below

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

local function Valid(h) return h ~= nil and IsValid(h) end
local function Alive(h) return h ~= nil and IsAlive(h) end

local function Dist(a, b)
    if not a or not b then return 1e9 end
    local dx, dz = a.x - b.x, a.z - b.z
    return math.sqrt(dx * dx + dz * dz)
end

local function PlayerPos() return GetPosition(GetPlayerHandle()) end

local function DistTo(target)
    if type(target) == "string" then return Dist(PlayerPos(), GetPosition(target, 0)) end
    return Valid(target) and Dist(PlayerPos(), GetPosition(target)) or 1e9
end

local function Between(h, target)
    if not Valid(h) then return 1e9 end
    local there = type(target) == "string" and GetPosition(target, 0) or (Valid(target) and GetPosition(target))
    return Dist(GetPosition(h), there)
end

local function InCraft()
    return not IsPerson(GetPlayerHandle())
end

local function Exu(name, ...)
    local fn = exu and exu[name]
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return value end
    return nil
end

local function Waited(seconds) return GetTime() > S.stepTime + seconds end

local function Ground(x, z)
    return SetVector(x, GetTerrainHeightAndNormal(SetVector(x, 0, z)) + 1.0, z)
end

local function Place(odf, team, path, index, dx, dz)
    local pos = GetPosition(path, index or 0)
    return BuildObject(odf, team, Ground(pos.x + (dx or 0), pos.z + (dz or 0)))
end

-- The drones use the Scout's mesh; give them the training paint.
local function SkinDrone(h)
    for i = 0, (Exu("GetSubEntityCount", h) or 0) - 1 do
        if string.lower(Exu("GetSubEntityMaterial", h, i) or "") == "avfigh00" then
            Exu("SetSubEntityMaterial", h, i, "avdrne00")
        end
    end
end

local function Drone(odf, path, index)
    local h = Place(odf, ENEMY, path, index)
    SkinDrone(h)
    return h
end

local function Hold(h)
    SetIndependence(h, 0)
    Stop(h, 1)
end

-- The "drones" point farthest from the player, or nil while none is far enough.
local function FarPoint()
    local best, bestDist = nil, SPAWN_DISTANCE
    local here = PlayerPos()
    for i = 0, GetPathPointCount("drones") - 1 do
        local d = Dist(here, GetPosition("drones", i))
        if d > bestDist then best, bestDist = i, d end
    end
    return best
end

-- ---------------------------------------------------------------------------
-- Voice: one queue for spoken lines and on-screen tips
-- ---------------------------------------------------------------------------

local function Say(...)
    for _, line in ipairs({...}) do voice[#voice + 1] = line end
end

local function Tip(text, seconds)
    voice[#voice + 1] = { text = text, seconds = seconds or 7.0 }
end

local function UpdateVoice()
    if #voice == 0 or Subtitles.IsActive() then return end
    local line = table.remove(voice, 1)
    if type(line) == "table" then
        Subtitles.Display(line.text, 0.85, 0.98, 1.0, line.seconds)
    else
        Subtitles.Play(line)
    end
end

local function Nag(line, wait)
    if GetTime() < S.nagTime or #voice > 0 or Subtitles.IsActive() then return end
    S.nagTime = GetTime() + (wait or 25.0)
    Say(line)
end

-- ---------------------------------------------------------------------------
-- Objective panel and beacons
-- ---------------------------------------------------------------------------

local function ClearBeacon()
    if Valid(S.beacon) then RemoveObject(S.beacon) end
    S.beacon = nil
end

-- A nav camera; never give it unit commands.
local function Beacon(pos, name)
    ClearBeacon()
    if type(pos) == "string" then pos = GetPosition(pos, 0) end
    S.beacon = BuildObject("apcamr", PLAYER, Ground(pos.x, pos.z))
    SetObjectiveOn(S.beacon)
    SetObjectiveName(S.beacon, name)
end

local function Mark(h, name)
    if Valid(S.marked) and S.marked ~= h then SetObjectiveOff(S.marked) end
    S.marked = h
    if Valid(h) then
        SetObjectiveOn(h)
        SetObjectiveName(h, name)
    end
end

local function ShowObjectives()
    local st = STAGES[S.stage]
    if not st then return end
    local line, tip = st.lines[S.step + 1] or st.lines[#st.lines], nil
    if type(line) == "function" then line, tip = line() end
    ClearObjectives()
    AddObjective("crtrn01_title", "yellow", 30.0, string.format("TRAINING %d/%d: %s", S.stage, #STAGES, st.title))
    if line then AddObjective("crtrn01_step", "white", 30.0, line) end
    if tip then AddObjective("crtrn01_tip", "green", 30.0, tip) end
    S.objectiveTime = GetTime() + OBJECTIVE_REFRESH
end

-- Lines the player has already overtaken are dropped, never cut off mid-word.
local function SetStep(step)
    voice = {}
    S.step = step
    S.stepTime = GetTime()
    S.nagTime = GetTime() + 30.0
    ShowObjectives()
end

local function SetStage(stage)
    ClearBeacon()
    Mark(nil)
    S.stage = stage
    S.point = 0
    SetStep(0)
    STAGES[stage].enter()
end

-- ---------------------------------------------------------------------------
-- Keeping the lesson going
-- ---------------------------------------------------------------------------

local function Supply(scrap)
    if GetScrap(PLAYER) < scrap then SetScrap(PLAYER, scrap) end
    if GetPilot(PLAYER) < 10 then SetPilot(PLAYER, 10) end
end

-- The stock trainings wait for the player to select the unit before the line that
-- says what to do with it. True once, when that happens in the current step.
local function OnSelect(h)
    if S.selectedStep == S.stage * 10 + S.step or not Valid(h) or not IsSelected(h) then return false end
    S.selectedStep = S.stage * 10 + S.step
    return true
end

local function KeepUp(h, share)
    if not Alive(h) then return end
    local max = GetMaxHealth(h)
    if max > 0 and GetCurHealth(h) < max * share then SetCurHealth(h, max * share) end
end

-- A lost training unit comes back at its own marker, once the player is away from it.
local function Ensure(slot, odf, path)
    if Valid(S[slot]) then return true end
    if DistTo(path) > SPAWN_DISTANCE or S.step == 0 then
        S[slot] = Place(odf, PLAYER, path)
    end
    return Valid(S[slot])
end

local function EnsureRide()
    local player = GetPlayerHandle()
    if InCraft() then
        S.ride = player
    elseif S.stage ~= 9 and not Valid(S.ride) then
        local pos = PlayerPos()
        S.placing = true
        S.ride = BuildObject("avfigh", PLAYER, Ground(pos.x + 14.0, pos.z + 14.0))
        S.placing = nil
        RemovePilot(S.ride)
        Mark(S.ride, "Replacement Scout")
        Tip("Here's a replacement Scout, Commander. Walk into it to climb in.")
    end
end

-- Lessons wait for drones and pilots to be shot, so running dry must never end one.
local function KeepArmed(h)
    if GetCurAmmo(h) < GetMaxAmmo(h) * 0.1 then SetCurAmmo(h, GetMaxAmmo(h)) end
end

-- Climbing out brings back whoever was in the seat, and only the starting pilot
-- carries the rifle the sniping lesson needs.
local function EnsureRifle(h)
    for slot = 0, 4 do
        if string.find(GetWeaponClass(h, slot) or "", "gsnipe", 1, true) then return end
    end
    GiveWeapon(h, "gsnipe", 1)
end

local function AllDown(list)
    for _, h in ipairs(list) do
        if Alive(h) then return false end
    end
    return true
end

-- Follow a marker path; true at its last point.
local function FollowPath(path, reach, name, offCourse)
    local count = GetPathPointCount(path)
    local here = PlayerPos()
    if S.point < count and Dist(here, GetPosition(path, S.point)) > reach * 2.0 then Nag(offCourse) end
    local best = nil
    -- Look a few points ahead, so cutting a corner never strands the player.
    for i = S.point, math.min(S.point + 4, count - 1) do
        if Dist(here, GetPosition(path, i)) < reach then best = i end
    end
    if best then
        S.point = best + 1
        if S.point >= count then
            S.point = 0
            return true
        end
    end
    local ahead = math.min(S.point + 1, count - 1)
    if S.beaconPoint ~= ahead or not Valid(S.beacon) then
        S.beaconPoint = ahead
        Beacon(GetPosition(path, ahead), name)
    end
    return false
end

-- Send the next drone once a far point is free. True when it is on its way.
local function SendDrone(odf, victim)
    local i = FarPoint()
    if not i then return false end
    local h = Drone(odf, "drones", i)
    S.foes[#S.foes + 1] = h
    if Alive(victim) then Attack(h, victim, 0) end
    return true
end

-- Producers and their products, by the ODF they are built from.
local LESSON_BUILDS = { "avscav", "avfigh", "avmuf", "avtank", "avcnst", "abspow", "abtowe", "abcomm" }

function AddObject(h)
    if IsOdf(h, "avdrne") or IsOdf(h, "avdrnl") then
        SkinDrone(h)
    end
    if S.stage < 12 or S.placing or GetTeamNum(h) ~= PLAYER then return end
    for _, odf in ipairs(LESSON_BUILDS) do
        if IsOdf(h, odf) then
            S.built[odf] = h
            return
        end
    end
end

-- ---------------------------------------------------------------------------
-- The course
-- ---------------------------------------------------------------------------

STAGES = {
    { -- 1
        title = "SUIT UP",
        lines = { function()
            return "Walk into the Scout to climb in.",
                "Look around with the mouse. " .. keys.objectives .. " shows this panel again."
        end },
        enter = function()
            Mark(S.ride, "Your Scout")
            Say("misn0101.wav")
        end,
        update = function()
            if InCraft() then SetStage(2) end
        end,
    },
    { -- 2
        title = "PYLON COURSE",
        lines = { function()
            return "Drive with " .. keys.forward .. "/" .. keys.reverse .. " and steer with the mouse.",
                "Follow the beacon between the pylons."
        end },
        enter = function() S.course = "path_1" end,
        update = function()
            if not InCraft() then
                Nag("misn0122.wav")
            elseif FollowPath(S.course, 45.0, "Pylon Course", "misn0103.wav") then
                if S.course == "path_1" then S.course = "path_2" else SetStage(3) end
            end
        end,
    },
    { -- 3
        title = "QUARRY JUMP",
        lines = { function()
            return "Drive over the quarry rim and hold " .. keys.jump .. " to cushion the landing.",
                "Then head for the beacon on the quarry floor."
        end },
        enter = function() Say("misn0104.wav") end,
        update = function()
            if S.step == 0 then
                if FollowPath("path_3", 45.0, "Quarry Rim", "misn0103.wav") or DistTo("path_5") < 90.0 then
                    SetStep(1)
                    Beacon("path_5", "Quarry Floor")
                end
            elseif DistTo("path_5") < 90.0 then
                SetStage(4)
            end
        end,
    },
    { -- 4
        title = "LEDGE CLIMB",
        lines = { function()
            return "Hold " .. keys.jump .. " to jump from ledge to ledge out of the quarry.",
                "The beacon marks the way up."
        end },
        enter = function() Say("misn0105.wav", "misn0107.wav") end,
        update = function()
            if not InCraft() then
                Nag("misn0122.wav")
            elseif FollowPath("path_5", 50.0, "Jump Ledge", "misn0108.wav") then
                SetStage(5)
            end
        end,
    },
    { -- 5
        title = "TARGET RANGE",
        lines = {
            function()
                return "Aim at the dummy and press " .. keys.target .. " to target it.",
                    "It stays in your target camera while it is in radar range."
            end,
            function()
                return "Destroy it: " .. keys.fire .. " fires, " .. keys.cycleWeapon .. " changes weapon.",
                    keys.linkWeapons .. " links weapons so they fire together."
            end,
        },
        enter = function()
            Mark(S.dummy, "Target Dummy")
            Say("misn0109.wav", "misn0110.wav")
        end,
        update = function()
            if not Alive(S.dummy) then
                SetStage(6)
            elseif S.step == 0 then
                if not S.toldTarget and DistTo(S.dummy) < 220.0 then
                    S.toldTarget = true
                    Say("misn0116.wav")
                end
                if GetUserTarget() == S.dummy then SetStep(1) end
            end
        end,
    },
    { -- 6
        title = "RESUPPLY",
        lines = { function()
            return "Drive over the repair or ammo pod to resupply.",
                "In battle these keep your ship in the fight."
        end },
        enter = function()
            local ride = S.ride
            if Valid(ride) then
                SetCurHealth(ride, math.min(GetCurHealth(ride), GetMaxHealth(ride) * 0.6))
                SetCurAmmo(ride, math.min(GetCurAmmo(ride), GetMaxAmmo(ride) * 0.5))
            end
            Mark(Valid(S.repairPod) and S.repairPod or S.ammoPod, "Supply Pod")
            Say("misn0121.wav")
            Tip("You're low on ammo and armor. Drive over a supply pod to top up.")
        end,
        update = function()
            if not Valid(S.repairPod) or not Valid(S.ammoPod) or Waited(90.0) then SetStage(7) end
        end,
    },
    { -- 7
        title = "PAINTBALL DUEL",
        lines = { function()
            return "Shoot down both training drones. They fire paintballs.",
                "Strafe with " .. keys.strafeLeft .. "/" .. keys.strafeRight .. " so they miss."
        end },
        enter = function()
            Beacon("duel", "Paintball Range")
            Say("misn0113.wav", "misn0111.wav")
        end,
        update = function()
            if S.step == 0 and DistTo("duel") < 160.0 then
                SetStep(1)
                ClearBeacon()
                for _, h in ipairs(S.duel) do
                    if Alive(h) then
                        SetIndependence(h, 1)
                        Attack(h, GetPlayerHandle(), 0)
                    end
                end
            end
            if S.step == 1 then
                for _, h in ipairs(S.duel) do
                    if Alive(h) and S.marked ~= h and not Alive(S.marked) then Mark(h, "Training Drone") end
                end
            end
            if AllDown(S.duel) then SetStage(8) end
        end,
    },
    { -- 8
        title = "RADAR",
        lines = { function()
            return "Press " .. keys.radar .. " to switch the radar between its two views.",
                "Green is friendly, red is hostile."
        end },
        enter = function()
            S.radar = Exu("GetRadarState")
            Say("misn0114.wav")
            Tip("Your radar has two views. Press " .. keys.radar .. " to switch between them.")
        end,
        update = function()
            local state = Exu("GetRadarState")
            if (S.radar and state and state ~= S.radar) or Waited(45.0) then SetStage(9) end
        end,
    },
    { -- 9
        title = "SNIPE AND STEAL",
        lines = {
            function() return "Drive to the overlook. A Soviet tank is parked below.", "Its guns are empty. We want it in one piece." end,
            function() return "Press " .. keys.hop .. " to climb out of your ship.", "On foot you carry a sniper rifle." end,
            function()
                return "Snipe the tank's pilot: aim at the cockpit and press " .. keys.fire .. ".",
                    keys.cycleWeapon .. " switches between your gun and the rifle."
            end,
            function() return "Walk into the empty tank to take it.", "Any empty ship is yours if you reach it on foot." end,
        },
        enter = function()
            Beacon("foot", "Overlook")
            Tip("There's an enemy tank parked to the west, out of ammo. Let's steal it. Drive to the overlook.")
        end,
        update = function()
            if S.step < 3 and not Alive(S.tank) then
                SetStep(3)
                ClearBeacon()
                if Valid(S.tank) then
                    SetMaxHealth(S.tank, S.tankHealth)
                    SetCurHealth(S.tank, S.tankHealth)
                    SetCurAmmo(S.tank, GetMaxAmmo(S.tank))
                    Mark(S.tank, "Empty Tank")
                    Say("misn0121.wav")
                    Tip("The pilot's down. Walk over and climb in.")
                end
            elseif S.step == 0 then
                if DistTo("foot") < 35.0 then
                    SetStep(1)
                    ClearBeacon()
                    Mark(S.tank, "Soviet Tank")
                    Tip("Press " .. keys.hop .. " to climb out here.")
                end
            elseif S.step == 1 then
                if not InCraft() then
                    SetStep(2)
                    EnsureRifle(GetPlayerHandle())
                    Tip("Pick your sniper rifle with " .. keys.cycleWeapon .. ", aim at the cockpit and fire.")
                end
            elseif S.step == 2 then
                if InCraft() and Waited(3.0) then SetStep(1) end
            elseif S.step == 3 then
                local player = GetPlayerHandle()
                if player == S.tank or (InCraft() and (not Valid(S.tank) or Waited(150.0))) then
                    SetStage(10)
                elseif not Valid(S.tank) and not Valid(S.ride) then
                    SetStage(10)
                end
            end
        end,
    },
    { -- 10
        title = "THE PASS",
        lines = { function() return "Drive west through the pass to the forward base.", "Follow the beacon." end },
        enter = function()
            Say("misn0121.wav")
            Tip("Now take her west through the pass. Your base is on the other side.")
        end,
        update = function()
            if not InCraft() then return end
            if FollowPath("pass", 55.0, "The Pass", nil) or DistTo("turret") < 130.0 then SetStage(11) end
        end,
    },
    { -- 11
        title = "COMMAND A TURRET",
        lines = {
            function() return "Press 2 for your defenses, then 1 to select the turret.", "Or aim at it and press " .. keys.command .. "." end,
            function() return "Press 1 to order it to follow you, then drive to the beacon.", "A turret can't fire while it moves." end,
            function() return "Select it, aim at flat ground and press " .. keys.command .. ".", "It drives there and deploys." end,
            function() return "Watch the turret deal with the drone.", nil end,
        },
        enter = function()
            Mark(S.turret, "Badger Turret")
            Say("tran0201.wav", "tran0202.wav", "tran0205.wav")
        end,
        update = function()
            if not Ensure("turret", "avturr", "turret") then return end
            KeepUp(S.turret, 0.6)
            if S.step == 0 then
                if IsSelected(S.turret) or GetCurrentCommand(S.turret) == AiCommand.FOLLOW then
                    SetStep(1)
                    Beacon("turret_post", "Checkpoint")
                    Say("tran0206.wav", "tran0213.wav")
                end
            elseif S.step == 1 then
                if Between(S.turret, "turret_post") < 75.0 then
                    SetStep(2)
                    ClearBeacon()
                    S.ordered = false
                    Say("tran0207.wav")
                end
            elseif S.step == 2 then
                if OnSelect(S.turret) then Say("tran0208.wav") end
                if GetCurrentCommand(S.turret) == AiCommand.GO then S.ordered = true end
                -- A turret also deploys by itself when its leader stops: wait for the order.
                if IsDeployed(S.turret) and (S.ordered or Waited(90.0)) then
                    if SendDrone("avdrne", S.turret) then
                        SetStep(3)
                        Mark(S.foes[#S.foes], "Training Drone")
                        Say("tran0209.wav")
                    end
                end
            elseif AllDown(S.foes) then
                SetStage(12)
            end
        end,
    },
    { -- 12
        title = "RECYCLER AND SCRAP",
        lines = {
            function() return "Select the Recycler: aim at it and press " .. keys.command .. ".", "It builds everything else you need." end,
            function() return "Press 0 to pack the Recycler up.", "It can only move when it is packed." end,
            function() return "Press 1 to make it follow you to the new geyser.", "It is slow. Wait for it." end,
            function() return "Select it, aim at the geyser and press " .. keys.command .. ".", "The marker turns into a line on a geyser." end,
            function() return "Select the Recycler and press 1 to build a Scavenger.", "Scavengers turn scrap into building material." end,
            function() return "Destroy the drone before it reaches the Scavenger!", "Scavengers can't defend themselves." end,
        },
        enter = function()
            S.foes = {}
            Mark(S.recycler, "Recycler")
            Say("misn0121.wav", "tran0301.wav", "tran0302.wav")
        end,
        update = function()
            local r = S.recycler
            -- Either new geyser will do; the Factory gets the other one.
            local site = Between(r, "geyser_factory") < Between(r, "geyser_base") and "geyser_factory" or "geyser_base"
            local atBase = Between(r, site) < 40.0
            if S.step < 4 and atBase and IsDeployed(r) then
                S.factorySite = site == "geyser_base" and "geyser_factory" or "geyser_base"
                SetStep(4)
                ClearBeacon()
                Mark(r, "Recycler")
                Supply(12)
                Say("tran0307.wav")
            elseif S.step == 0 then
                if IsSelected(r) then
                    SetStep(1)
                    Say("tran0303.wav")
                elseif not IsDeployed(r) then
                    SetStep(1)
                end
            elseif S.step == 1 then
                if not IsDeployed(r) then
                    SetStep(2)
                    Beacon("geyser_base", "Checkpoint 1")
                    Say("tran0304.wav", "tran0312.wav")
                end
            elseif S.step == 2 then
                if Between(r, "geyser_base") < 90.0 then
                    SetStep(3)
                    Say("tran0305.wav")
                end
            elseif S.step == 3 then
                if OnSelect(r) then Say("tran0306.wav") end
            elseif S.step == 4 then
                Supply(5)
                if OnSelect(r) then Say("tran0309.wav") end
                if Alive(S.built.avscav) and Waited(2.0) and SendDrone("avdrne", S.built.avscav) then
                    SetStep(5)
                    Mark(S.foes[1], "Hostile Drone")
                    Say("tran0308.wav")
                end
            elseif S.step == 5 then
                KeepUp(S.built.avscav, 0.5)
                if AllDown(S.foes) then SetStage(13) end
            end
        end,
    },
    { -- 13
        title = "WINGMEN",
        lines = {
            function() return "Select the Recycler and press 5 to build a Scout.", nil end,
            function() return "Press 4, then 1, to pick the nav beacon.", "Its camera view opens on your HUD." end,
            function() return "Now select your Scout and press Alt to send it there.", "Press 1 for your offensive units, or aim at it and press " .. keys.command .. "." end,
            function() return "Your wingman engages anything it meets.", "It blinks on radar while it is under attack." end,
            function()
                return "Select your Scout, then aim at the drone and press " .. keys.command .. " to attack it.",
                    "Or shoot it down yourself. " .. keys.target .. " targets it."
            end,
        },
        enter = function()
            S.foes = {}
            S.built.avfigh = nil
            Supply(14)
            Mark(S.recycler, "Recycler")
            Say("tran0314.wav", "tran0310.wav", "tran0401.wav", "tran0402.wav")
        end,
        update = function()
            local w = S.built.avfigh
            if S.step == 0 then
                Supply(6)
                if Alive(w) then
                    SetStep(1)
                    Mark(w, "Your Wingman")
                    if DistTo("nav_drone") > SPAWN_DISTANCE then
                        S.foes[1] = Drone("avdrne", "nav_drone")
                        SetIndependence(S.foes[1], 1)
                    end
                    Say("tran0405.wav", "tran0407.wav", "tran0408.wav")
                end
                return
            end
            if not Alive(w) then
                -- Lost it: build another; the drone waits.
                S.built.avfigh = nil
                SetStep(0)
                Tip("You lost your wingman. Select the Recycler and press 5 to build another Scout.")
                return
            end
            KeepUp(w, 0.4)
            if S.step == 1 or S.step == 2 then
                if Between(w, "nav_combat") < 220.0 or (#S.foes > 0 and AllDown(S.foes)) then
                    if #S.foes == 0 then SendDrone("avdrne", w) end
                    SetStep(3)
                    Say("tran0412.wav", "tran0414.wav")
                elseif S.step == 1 then
                    if GetUserTarget() == S.nav or Waited(120.0) then
                        SetStep(2)
                        Say("tran0409.wav", "tran0410.wav")
                    end
                elseif OnSelect(w) then
                    Say("tran0411.wav")
                end
            elseif S.step == 3 then
                if #S.foes == 0 then
                    SendDrone("avdrne", w)
                elseif AllDown(S.foes) then
                    S.foes = {}
                    if SendDrone("avdrne", nil) then
                        Hold(S.foes[1])
                        SetStep(4)
                        Mark(S.foes[1], "Training Drone")
                        Say("tran0415.wav", "tran0418.wav")
                    else
                        -- Too close to every spawn point: count the first drone twice.
                        SetStep(4)
                    end
                end
            else
                if OnSelect(w) then Say("tran0420.wav") end
                if AllDown(S.foes) then SetStage(14) end
            end
        end,
    },
    { -- 14
        title = "FACTORY",
        lines = {
            function() return "Select the Recycler and press 6 to build a Factory.", "The Factory builds your heavier ships." end,
            function() return "Select the Factory, aim at the second geyser and press " .. keys.command .. ".", "Every factory needs its own geyser." end,
            function() return "Select the Factory and press 1 to build a tank.", nil end,
        },
        enter = function()
            S.foes = {}
            Supply(16)
            Mark(S.recycler, "Recycler")
            Say("tran0421.wav", "tran0403.wav")
        end,
        update = function()
            local f = S.built.avmuf
            if S.step == 0 then
                Supply(10)
                if Alive(f) then
                    SetStep(1)
                    Mark(f, "Factory")
                    Beacon(S.factorySite, "Factory Geyser")
                    Say("tran0404.wav")
                end
            elseif not Alive(f) then
                S.built.avmuf = nil
                SetStep(0)
            elseif S.step == 1 then
                if OnSelect(f) then Say("tran0423.wav") end
                if IsDeployed(f) then
                    SetStep(2)
                    ClearBeacon()
                    Tip("Factory's up. Select it and press 1 to build a tank.")
                end
            elseif S.step == 2 then
                Supply(10)
                if Alive(S.built.avtank) then SetStage(15) end
            end
        end,
    },
    { -- 15
        title = "BUILD A BASE",
        lines = {
            function() return "Select the Recycler and press 8 to build a Constructor.", "It is a rig that puts up buildings." end,
            function() return "Select the Rig, press 3 for S-Power, and place it.", "Aim at flat ground. Says Drop Off? Press " .. keys.command .. "." end,
            function() return "Select the Rig, press 4 for a Gun Tower, and place it.", "Keep it next to the power plant or it won't work." end,
            function() return "Select the Rig, press 5 for a Comm Tower, and place it.", "It's big: leave a wide gap. It needs power too." end,
            function() return "Press Backspace for the satellite view.", "Press it again to come back." end,
        },
        enter = function()
            Supply(30)
            Mark(S.recycler, "Recycler")
            Say("misn0121.wav")
            Tip("Last lesson: a base that defends itself. Select the Recycler and press 8 for a Constructor, your building rig.")
        end,
        update = function()
            local rig = S.built.avcnst
            Supply(12)
            -- Nothing can be built on top of the beacon, so it goes once the player is there.
            if S.step > 0 and S.step < 4 and DistTo("tower") < 60.0 then ClearBeacon() end
            if S.step < 4 and S.step > 0 and not Alive(rig) then
                S.built.avcnst = nil
                SetStep(0)
            end
            if S.step == 0 then
                if Alive(rig) then
                    Mark(rig, "Construction Rig")
                    Beacon("tower", "Building Site")
                    SetStep(Alive(S.built.abspow) and (Alive(S.built.abtowe) and 3 or 2) or 1)
                    if S.step == 1 then
                        Tip("Select the Rig and press 3 for S-Power, a solar power plant. Then aim at flat ground, and when it says Drop Off press " .. keys.command .. ".")
                    end
                end
            elseif S.step == 1 then
                if Valid(S.built.abspow) then
                    SetStep(2)
                    Tip("Power's up. Now a Gun Tower, key 4. Put it right next to the power plant.")
                end
            elseif S.step == 2 then
                local tower = S.built.abtowe
                if Valid(tower) then
                    if Exu("IsPowered", tower) ~= false or Waited(180.0) then
                        SetStep(3)
                        Tip("That tower will hold the line. Now a Comm Tower, key 5. It is a big one, so put it well clear of the other buildings.")
                    elseif S.coldTower ~= tower then
                        S.coldTower = tower
                        Tip("That tower has no power. Build another one closer to the power plant.")
                    end
                end
            elseif S.step == 3 then
                if Valid(S.built.abcomm) then
                    SetStep(4)
                    Mark(nil)
                    ClearBeacon()
                    Tip("The Comm Tower gives you a satellite view. Press Backspace to open it, and again to close it.")
                end
            elseif S.step == 4 then
                if Exu("GetSatState") == 1 then S.sawSatellite = true end
                if (S.sawSatellite and Exu("GetSatState") ~= 1) or Waited(60.0) then SetStage(16) end
            end
        end,
    },
    { -- 16
        title = "GRADUATION",
        lines = {
            function() return "Live-fire drones are coming from the west. Defend your base!", "Give your squad orders. Repair pods are at the Recycler, key 2." end,
        },
        enter = function()
            S.foes = {}
            S.wave = 0
            S.waveTime = GetTime() + 25.0
            Supply(25)
            Tip("Graduation, Commander. These drones fire live rounds and they want your base. Use everything you've built.")
        end,
        update = function()
            Supply(10)
            if S.wave < 4 and GetTime() > S.waveTime then
                if SendDrone("avdrnl", S.wave % 2 == 0 and S.recycler or GetPlayerHandle()) then
                    S.wave = S.wave + 1
                    S.waveTime = GetTime() + 12.0
                    if S.wave == 1 then Mark(S.foes[1], "Live-Fire Drone") end
                end
            end
            if S.wave > 0 and not Alive(S.marked) then
                for _, h in ipairs(S.foes) do
                    if Alive(h) then
                        Mark(h, "Live-Fire Drone")
                        break
                    end
                end
            end
            if S.wave == 4 and AllDown(S.foes) then
                S.won = true
                voice = {}
                Say("misn0121.wav", "tran0315.wav")
                ClearObjectives()
                AddObjective("crtrn01_title", "green", 30.0, "TRAINING COMPLETE. You're ready for the campaign, Commander.")
                SucceedMission(GetTime() + 9.0, "misn01w1.des")
            end
        end,
    },
}

-- ---------------------------------------------------------------------------
-- Engine callbacks
-- ---------------------------------------------------------------------------

-- Scenery beside the shuttle's pad: ODF and which way it faces, one per "shuttle_outpost" point.
local OUTPOST = {
    { "abhqcp", 1, 0 }, { "abstor", 0, 1 }, { "abcafe", 0, 1 }, { "abspow", 0, 1 }, { "absupp", 0, 1 },
}

-- An optional trip: a dropship runs between a pad near the start and the carrier overhead.
local function PlaceShuttle()
    for i, b in ipairs(OUTPOST) do
        local pos = GetPosition("shuttle_outpost", i - 1)
        pos.y = GetTerrainHeightAndNormal(pos)
        BuildObject(b[1], 0, BuildDirectionalMatrix(pos, SetVector(b[2], 0, b[3])))
    end
    Shuttle.Begin(S.shuttle, { pad = GetPosition("shuttle_pad", 0), over = GetPosition("shuttle_carrier", 0) })
    local pad = GetPosition("shuttle_pad", 0)
    SetName(BuildObject("apcamr", PLAYER, Ground(pad.x - 60.0, pad.z + 60.0)), "Carrier Shuttle")
end

-- The lesson waits while the player is up there. True while it does.
local function RideShuttle()
    if not S.shuttle.phase then return false end    -- a save from before the shuttle
    Shuttle.Update(S.shuttle)
    local now = GetTime()
    local blocked = S.shuttle.blockedAt
    if blocked and now > blocked + 6.0 and now > (S.toldBlocked or 0) and #voice == 0 and not Subtitles.IsActive() then
        S.toldBlocked = now + 20.0
        Tip("Something is parked on the ramp. The dropship leaves once it is clear.")
    end
    if Shuttle.Away(S.shuttle) then
        local gone = now - (S.awayAt or now)
        for _, key in ipairs({ "stepTime", "nagTime", "waveTime", "objectiveTime" }) do
            if S[key] then S[key] = S[key] + gone end
        end
        S.awayAt = now
        return true
    end
    if S.awayAt then
        S.awayAt = nil
        if not InCraft() then Shuttle.FetchDown(S.shuttle, S.ride) end
        ShowObjectives()
    end
    if not S.toldShuttle and S.stage >= 2 and #voice == 0 and not Subtitles.IsActive() then
        S.toldShuttle = true
        Tip("That's one of our carriers overhead. To look around aboard, take the dropship from the pad south-west of the start.")
    elseif not S.toldPad and DistTo("shuttle_pad") < 130.0 and #voice == 0 and not Subtitles.IsActive() then
        S.toldPad = true
        Tip("The dropship runs up to the carrier and back. Walk or drive up its ramp and wait. Your training holds until you return.")
    end
    return false
end

-- Everything the mission needs, placed while the player stands a kilometre away.
local function SetTheScene()
    S.ride = GetHandle("avfigh0_wingman")
    S.dummy = GetHandle("svturr0_turrettank")
    Hold(S.dummy)
    SetCurAmmo(S.dummy, 0)

    S.ammoPod = GetHandle("apammo0_ammopack")
    local pos = GetPosition(S.ammoPod)
    S.repairPod = BuildObject("aprepa", PLAYER, Ground(pos.x + 14.0, pos.z))

    S.duel = {}
    for i = 0, 1 do
        S.duel[i + 1] = Drone("avdrne", "duel_drones", i)
        Hold(S.duel[i + 1])
    end

    S.tank = Place("svtank", ENEMY, "enemy_tank")
    Hold(S.tank)
    S.tankHealth = GetMaxHealth(S.tank)
    SetCurAmmo(S.tank, 0)

    -- The first camera in the list, so "4, then 1" picks it.
    S.nav = Place("apcamr", PLAYER, "nav_combat")
    SetName(S.nav, "Combat Area")
    PlaceShuttle()
    S.turret = Place("avturr", PLAYER, "turret")
    S.recycler = Place("avrecy", PLAYER, "geyser_old", 0, 0, -30.0)
    SetMaxScrap(PLAYER, 40)
    SetScrap(PLAYER, 0)
    SetPilot(PLAYER, 10)
end

function Start()
    Subtitles.Initialize("durations.csv")
    CRKeyNames.Load()
    DiffUtils.SetupTeams(PLAYER, ENEMY, 0)
end

function Update()
    if loaded then
        loaded = false
        Subtitles.Initialize("durations.csv")
        CRKeyNames.Load()
        ShowObjectives()
    end
    Subtitles.Update()
    if exu and exu.UpdateOrdnance then exu.UpdateOrdnance() end
    UpdateVoice()
    if S.won or not Alive(GetPlayerHandle()) then return end

    if S.stage == 0 then
        SetTheScene()
        SetStage(1)
        return
    end

    -- The Recycler arrives beside its first geyser and settles on it by itself.
    if not S.settled and Alive(S.recycler) then
        if IsDeployed(S.recycler) then
            S.settled = true
        elseif not S.settling then
            S.settling = true
            Goto(S.recycler, GetHandle("geyser_old"), 0)
        end
    end

    local away = RideShuttle()
    if not away then EnsureRide() end
    KeepUp(GetPlayerHandle(), 0.35)
    KeepArmed(GetPlayerHandle())
    KeepUp(S.recycler, 0.5)
    -- The parked tank must survive until its pilot is sniped.
    if S.stage < 10 and S.step < 3 and Alive(S.tank) and S.tankHealth then
        SetCurHealth(S.tank, S.tankHealth)
    end
    if away then return end
    if GetTime() > S.objectiveTime then ShowObjectives() end
    STAGES[S.stage].update()
end

function Save()
    return S
end

-- Only copies state: engine calls are not safe until the first Update.
function Load(saved)
    if type(saved) == "table" then S = saved end
    S.shuttle = S.shuttle or {}
    voice = {}
    loaded = true
    Shuttle.OnLoad()
end

-- Read by Tools/Test-CrTrn01.lua and the live self-playing probe.
CRTRN01_TEST = {
    State = function() return S end,
    Quiet = function() return #voice == 0 and not Subtitles.IsActive() end,
}
