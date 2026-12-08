-- crbench: Campaign Reimagined benchmark mission (single player, instant action).
-- Faithful Lua port of the stock Battlezone benchmark: native DemoMission on demo01.bzn, five cycles of the scripted
-- battle with auto cameras and KillStuff between cycles. The mission logic below is Scripts/demo01.lua (see its header
-- and appended C++ source for every PORT FIX/ADAPTATION); this file adds only the CR dressing and the benchmark ending.
--   * Ending: at the end of cycle 5 it calls SucceedMission(GetTime()+2, "bzbench.des"). It writes nothing and never
--     quits: OpenShim times the run natively (first sim frame to mission end) and shows the result.
--   * Determinism: fixed math.randomseed, no other randomness; rain is the fixed AchillesJungle-style preset with no
--     lightning, and the CR Achilles sky dome is driven by Environment with the map's own lighting.
--   * Keep set: the stock KillStuff spares native sequence numbers 5..8; in demo01 those are abcomm1, abspow1, abcafe0
--     and abcafe1 (the map's own labels), so no relabelling is needed.
--   * Dressing here: rain (CRWeather), Achilles sky (Environment/CRWorldArt), HD terrain paint (Config/cr_terrain_hd.json,
--     keyed by the demo01 terrain fingerprint), and fixed-table scenery (CRBenchFlora/CRBenchSites): 420 solid trees built once,
--     undergrowth and water as StaticGeometry built once. The trees join the KillStuff keep set; see Docs/CRBENCH.md.
local RequireFix = require("crreqfix")
RequireFix.Initialize({"campaignReimagined", "3686673790"})
local Weather = require("CRWeather")
local Presets = require("CRWeatherPresets")
local Environment = require("Environment")
local Flora = require("CRBenchFlora")
local Sites = require("CRBenchSites")

local SEED = 20261208
local KEEP_LABELS = {"abcomm1_commtower", "abspow1_powerplant", "abcafe0_i76building", "abcafe1_i76building"}

local function NewState()
    return {
        camera1 = false, camera2 = false, start_done = false,
        lost = false, first_start = false, angle = 3,
        camera_time = -99999, cycle_count = 0, frame_count = 0,
        cycle_time = 0, time = 0, keep = {},
        -- PORT FIX: explicit state replaces native unions whose arrays are
        -- too short (floats 5 vs 6, handles 12 vs 17, ints 5 vs 6). LuaMission
        -- saves/remaps the entire table, including cycle_time and all handles;
        -- this repairs save corruption without changing Execute's live flow.
        -- Unused training fields remain named for reconstruction.
        hop_in = false, first_objective = false, second_objective = false,
        third_objecitve = false, combat_start = false, combat_start2 = false,
        start_path1 = false, start_path2 = false, start_path3 = false,
        start_path4 = false, hint1 = false, hint2 = false,
        done_message = false, jump_start = false,
        repeat_time = 0, forgiveness = 0, jump_done = 0,
        num_reps = 0, on_point = 0,
        -- Unused native get_in_me/target2 and p1..p4 remain nil.
    }
end
local M = NewState()
local function Valid(h) return h ~= nil and h ~= 0 and IsValid(h) end
local function Alive(h) return Valid(h) and IsAlive(h) end

function Start()
    M = NewState()
    local missing = false
    for _, label in ipairs(KEEP_LABELS) do
        local h = GetHandle(label)
        if Valid(h) then M.keep[#M.keep + 1] = h else missing = true end
    end
    if missing then
        DisplayMessage("crbench: a keep object (native seq 5-8) is missing from the map.")
    end
    for _, h in ipairs(Flora.BuildTrees(Sites)) do M.keep[#M.keep + 1] = h end
    StartDressing()
end
function Save() return M end
function Load(state)
    if state ~= nil then M = state end
end

local function Order(command, h, destination)
    -- PORT FIX: failed spawns/deleted destinations must not receive native
    -- handle commands. Successful spawns keep the source's default priority.
    if Valid(h) and (type(destination) == "string" or Valid(destination)) then
        command(h, destination)
    end
end

local function KillStuff()
    local user = GetPlayerHandle()
    local protected = {}
    for _, h in ipairs(M.keep) do protected[h] = true end
    local remove = {}
    -- PORT FIX: snapshot before removal, rather than resetting/mutating a live
    -- iterator. This removes every eligible object exactly once; user, the
    -- four authored keep handles and team 3 retain the source exemptions.
    -- IsValid includes live noncombat objects such as scrap; IsAlive would
    -- incorrectly filter those out of the native object-list cleanup.
    for h in AllObjects() do
        if Valid(h) and h ~= user and not protected[h] and GetTeamNum(h) ~= 3 then
            remove[#remove + 1] = h
        end
    end
    for _, h in ipairs(remove) do
        if Valid(h) then
            SetTeamNum(h, 3)
            RemoveObject(h)
        end
    end
end

local function AdvanceAngle(maximum)
    if GetTime() > M.camera_time then
        M.camera_time = GetTime() + 7
        M.angle = M.angle + 1
        if M.angle > maximum then M.angle = 0 end
    end
end

local function FinishBenchmark()
    M.lost = true
    CameraFinish()
    -- OpenShim times the run natively and shows the result; nothing is written and the process is not quit.
    SucceedMission(GetTime() + 2, "bzbench.des")
end

function Update(timestep)
    -- PORT FIX: QuickExit never returned in the native mission. Once the Lua
    -- replacement ends the benchmark, do not keep incrementing cycle_count
    -- or damaging build2 while waiting for the completion screen.
    UpdateDressing(timestep)
    if M.lost then return end
    M.frame_count = M.frame_count + 1
    -- spawn_point go_path
    if not M.start_done then
        M.cycle_time = GetTime()
        if not M.first_start then
            M.first_start = true
            M.time = GetTime()
            CameraReady()
        end
        -- Native: int flags = 0; StartProfiler(flags); no stock Lua equivalent.
        M.target = BuildObject("avdemo", 1, "spawn_point")
        Order(Goto, M.target, "go_path")
        M.start_done, M.camera1 = true, true
        M.foe1 = BuildObject("svhraz", 2, "foe1") -- foe1 foe2 foe3
        M.foe2 = BuildObject("svltnk", 2, "foe2")
        M.foe3 = BuildObject("svltnk", 2, "foe2")
        M.foe4 = BuildObject("svrckt", 2, "foe2")
        M.friend1 = BuildObject("avhraz", 1, "friend1")
        M.art1 = BuildObject("avartl", 1, "art1")
        M.build1 = BuildObject("sbcomm", 2, "build1")
        M.build2 = BuildObject("sbspow", 2, "build2")
        M.build3 = BuildObject("sbhang", 2, "build3")
        M.build4 = BuildObject("sblpow", 2, "build4")
        M.build5 = BuildObject("sbhqcp", 2, "build5")
        M.build6 = BuildObject("sbwpow", 2, "build6")
        M.build7 = BuildObject("sbwpow", 2, "build7")
        M.build8 = BuildObject("sbwpow", 2, "build8")
        Order(Goto, M.foe1, M.build1)
        Order(Goto, M.foe2, M.build1)
        Order(Goto, M.foe3, M.build1)
        Order(Goto, M.foe4, M.build1)
        Order(Follow, M.friend1, M.target)
    end
    if M.camera1 then
        -- PORT FIX: omit unused user/target position dereferences and guard
        -- camera subjects. A destroyed target still ends this cycle below;
        -- intact targets retain the same shots and strict > timer checks.
        if Valid(M.target) then
            if M.angle == 0 then CameraObject(M.target, 0, 800, -1500, M.target)
            elseif M.angle == 1 then CameraObject(M.target, -1500, 800, 0, M.target)
            elseif M.angle == 2 then CameraObject(M.target, 0, 800, 1500, M.target) end
        end
        AdvanceAngle(2)
        if Valid(M.foe1) and Valid(M.target) and GetDistance(M.foe1, M.target) < 200 then
            M.camera1, M.camera2 = false, true
            Order(Attack, M.art1, M.foe1)
        end
        -- Source repeats the timer check here. Keep it, though the first
        -- check normally moved camera_time into the future.
        AdvanceAngle(2)
    end
    -- Independent if, not elseif: camera2 can run on its transition frame.
    if M.camera2 then
        -- Preserve native 50 damage per Update, not damage per second.
        if Alive(M.build2) then Damage(M.build2, 50) end
        if Valid(M.target) then
            if M.angle == 0 then CameraPath("camera1", 1000, 0, M.target)
            elseif M.angle == 1 then
                if Alive(M.foe1) then CameraObject(M.target, -600, 400, 0, M.foe1)
                elseif Alive(M.foe2) then CameraObject(M.target, -600, 400, 0, M.foe2) end
            end
        end
        AdvanceAngle(1)
    end
    if not Alive(M.target) or GetTime() > M.cycle_time + 55 then
        M.cycle_count = M.cycle_count + 1
        if M.cycle_count > 4 then -- (!EndProfiler(flags))
            FinishBenchmark()
        else
            -- kill everything and restart (#if 1 in source).
            KillStuff()
            M.start_done, M.camera1, M.camera2 = false, false, false
            -- angle/camera_time/first_start/time/frame_count deliberately carry
            -- over between cycles, exactly as in native Execute.
        end
    end
end

-- Rain and sky. Everything is wrapped in pcall: a dressing failure must never change the benchmark's flow.
local dressed = false
staticBuilt = false
local function Copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, a in pairs(v) do t[k] = Copy(a) end
    return t
end

local function RainPreset()
    -- Same recipe as CRJungle17's level 2 (downpour), fixed, with no lightning (no math.random in the weather).
    local f = 0.5
    local p = Copy(Presets.Presets.AcidRainVisual)
    p.name = "CRBenchRain"; p.sky = nil; p.lightning = nil
    p.wind = {x = .04 + .2 * f, y = -1, z = .03 + .12 * f}; p.windSpeed = 7
    p.gusts = {period = 14 - 6 * f, depth = .1 + .35 * f}
    p.fog = {r = .20 - .06 * f, g = .31 - .07 * f, b = .44 - .05 * f, fogStart = 30 - 15 * f, fogEnd = 320 - 170 * f}
    p.ambient = {r = .24 - .08 * f, g = .36 - .08 * f, b = .52 - .08 * f}
    p.diffuse = {r = .50 - .24 * f, g = .66 - .24 * f, b = .85 - .24 * f}; p.sunPowerScale = .9 - .6 * f
    local rain = p.precipitation[1].emitters[0]
    rain.rate = 60 + 420 * f
    local a = .3 + .2 * f
    rain.color = {start = {r = .8, g = .8, b = .8, a = a}, finish = {r = .65, g = .65, b = .65, a = a / 3}}
    Presets.Presets[p.name] = p
    return p.name
end

function StartDressing()
    math.randomseed(SEED)
    dressed = false
    local ok, err = pcall(function()
        Environment.Init({nativeBaseline = true})
        Weather.Init()
        Weather.SetPreset(RainPreset(), 0.1)
        dressed = true
    end)
    if not ok then print("crbench: dressing disabled: " .. tostring(err)) end
    staticBuilt = false
    TryStatic()
end

-- Ground cover and water are built once; retried on the first frames only if EXU was not ready in Start.
local staticTries = 0
function TryStatic()
    if staticBuilt or staticTries >= 3 then return end
    staticTries = staticTries + 1
    local ok, exu = pcall(require, "exu")
    local built, result = pcall(Flora.BuildStatic, Sites, ok and exu or nil)
    if built and result then staticBuilt = true
    elseif not built then staticTries = 3; print("crbench: scenery disabled: " .. tostring(result)) end
end

function UpdateDressing(dt)
    Flora.UpdateTrees()
    if not dressed then return end
    if not staticBuilt then TryStatic() end
    local ok, err = pcall(function()
        Environment.Update(dt)
        Weather.Update(dt)
    end)
    if not ok then dressed = false; print("crbench: dressing stopped: " .. tostring(err)) end
end
