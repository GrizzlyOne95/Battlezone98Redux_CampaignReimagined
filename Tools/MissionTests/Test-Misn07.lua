-- The real co-op registry loads shared Lua helpers through require().
package.path = "Scripts/?.lua;" .. package.path
-- Run from the repository root with Lua 5.1.
-- Offline (single-player) behavior of the co-op-capable misn07: the real CRCoop
-- runs with single-player semantics, so every check below is the DLL's own test.
-- Multi-player behavior is covered by Tools/MissionTests/Test-Misn07Coop.lua.
local now, objects, labels, calls, distances, serial, deployed
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end
local function record(name, ...)
    calls[#calls + 1] = {name, ...}
end
local function called(name, arg)
    for _, call in ipairs(calls) do
        if call[1] == name and (arg == nil or call[2] == arg) then return true end
    end
    return false
end
function GetHandle(label)
    if not labels[label] then
        serial = serial + 1
        labels[label] = serial
        objects[serial] = {alive = true, health = 1, odf = "avtank"}
    end
    return labels[label]
end
function SetVector(x, y, z) return {x = x or 0, y = y or 0, z = z or 0} end
function GetTerrainHeightAndNormal() return 20, SetVector(0, 1, 0) end
function GetPosition(h) return SetVector(0, 0, 0) end
function GetPathPointCount() return 0 end
function DisplayMessage() end
function Ally() end
function UnAlly() end
function GetPilot() return 10 end
function IsPerson() return false end
function GetTeamNum() return 1 end
function ObjectsInRange() return function() return nil end end
function IsAudioMessageDone() return true end
local function noop() end
local pda = {Initialize = 0, UpdateInputs = 0, UpdateHeadlights = 0, OnObjectCreated = 0}
local modules = {
    CRTeamSkins = {Reset = noop, Update = noop},
    PersistentConfig = {
        Initialize = function() pda.Initialize = pda.Initialize + 1 end,
        UpdateInputs = function() pda.UpdateInputs = pda.UpdateInputs + 1 end,
        UpdateHeadlights = function() pda.UpdateHeadlights = pda.UpdateHeadlights + 1 end,
        OnObjectCreated = function() pda.OnObjectCreated = pda.OnObjectCreated + 1 end},
    crreqfix = {Initialize = noop}, exu = {},
    CRVenusWeather = {Init = noop, Update = noop, Shutdown = noop, OnObjectCreated = noop, Save = function() return {} end,
        Load = noop, SetTargetLevel = noop, ForceLevel = noop, AnnounceState = noop, ApplyNetEvent = noop, Seed = 1},
    CRVenusSites07 = {}, Environment = {Init = noop, Update = noop, OnObjectCreated = noop},
    ScriptSubtitles = {Play = function(file) return AudioMessage(file) end,
        Queue = function(file) return AudioMessage(file) end, Stop = noop, Update = noop, Initialize = noop},
}
modules.CRDifficulty = assert(loadfile("Scripts/CRDifficulty.lua"))()
modules.PlayerPilotMode = {Initialize = function() end, Update = function() end, Save = function() return {} end, IsEnabled = function() return false end}
modules.CRPilotBranch = assert(loadfile("Scripts/CRPilotBranch.lua"))()
function require(name) return assert(modules[name], name) end
function GetPlayerHandle() return GetHandle("player") end
function GetTime() return now end
function IsValid(h) return objects[h] ~= nil end
function IsAlive(h) return objects[h] ~= nil and objects[h].alive end
function GetHealth(h) return objects[h].health end
function IsOdf(h, odf) return objects[h].odf == odf end
function GetDistance(h, target)
    assert(IsValid(h), "invalid distance origin")
    assert(type(target) == "string" or IsValid(target), "invalid distance target")
    return distances[tostring(h) .. ":" .. tostring(target)] or 10000
end
function CountUnitsNearObject() return 0 end
function IsDeployed() return deployed end
function BuildObject(odf, team, where)
    serial = serial + 1
    objects[serial] = {alive = true, health = 1, odf = odf}
    record("BuildObject", odf, team, where)
    return serial
end
function RemoveObject(h) objects[h] = nil; record("RemoveObject", h) end
function AudioMessage(name) record("AudioMessage", name); return 1 end
for _, name in ipairs({"SetObjectiveOff", "SetObjectiveOn", "SetObjectiveName",
    "SetScrap", "AddScrap", "SetPilot", "SetAIP", "SetAIControl", "Patrol", "Stop",
    "SetIndependence", "SetPerceivedTeam", "ClearObjectives", "AddObjective",
    "Attack", "Goto", "Retreat", "Follow", "Defend", "EjectPilot",
    "FailMission", "SucceedMission"}) do
    local operation = name
    _G[operation] = function(...) record(operation, ...) end
end
local function reset()
    now, serial, deployed = 0, 0, false
    objects, labels, calls, distances = {}, {}, {}, {}
    modules.CRCoopDiagnostics = assert(loadfile("Scripts/CRCoopDiagnostics.lua"))()
    modules.CRCoopMru = assert(loadfile("Scripts/CRCoopMru.lua"))()
    modules.CRCoopComms = assert(loadfile("Scripts/CRCoopComms.lua"))()
    modules.CRWire = assert(loadfile("Scripts/CRWire.lua"))()
    modules.CRCoopRespawn = assert(loadfile("Scripts/CRCoopRespawn.lua"))()
    modules.CRCoop = assert(loadfile("Scripts/CRCoop.lua"))()
    for k in pairs(pda) do pda[k] = 0 end
    dofile("Scripts/misn07cr.lua")
    Start()
    Update(0.05)
    return Save()
end
local function near(h, target, distance)
    distances[tostring(h) .. ":" .. tostring(target)] = distance
end
local function kill(h) objects[h].alive = false end

local m = reset()
check(pda.Initialize == 1, "PersistentConfig.Initialize ran exactly once after Start")
check(pda.UpdateInputs >= 1 and pda.UpdateHeadlights >= 1, "the first Update drives PersistentConfig inputs and headlights")
check(pda.Initialize == 1, "the first Update does not re-initialize PersistentConfig")
check(m.start_done and m.mine[0] == "m000" and m.mine[110] == "m110", "startup paths")
check(m.count == 111 and m.mine_check == 11, "native zero-based loop state")
check(not called("AudioMessage"), "briefing remains delayed")
now = 9; Update(0.05)
check(not m.opening_vo, "strict timer boundary")
now = 10; Update(0.05)
check(m.opening_vo and called("AudioMessage", "misn0700.wav"), "opening briefing")
near(m.user, m.wingtank2, 100)
now = 26; Update(0.05)
check(m.rendezvous and IsAlive(m.new_tank1) and IsAlive(m.new_tank2), "rendezvous replacements")
check(not IsValid(m.wingtank2), "old rendezvous tank removed")
local saved = Save()
Load(saved)
check(Save() == saved and Save().rendezvous, "save/load preserves mission state")
near(m.user, m.nav1, 50)
now = 37; Update(0.05)
check(m.tower_warning, "tower warning")
Update(0.05)
check(m.jump_cam_spawned and IsAlive(m.rookie), "rookie lookout sequence")
near(m.user, m.rookie, 30)
now = 48; Update(0.05)
now = 59; Update(0.05)
check(m.rookie_found, "rookie approach")
now = 70; Update(0.05)
check(m.rookie_removed and called("EjectPilot", m.rookie), "rookie jump")
check(not called("BuildObject", "proxmine") and not called("BuildObject", "svtnk7"), "cut content remains disabled")

m = reset()
now = 28; near(m.user, "turret1_spot", 60); Update(0.05)
check(m.alarm_on and m.start_evac and not m.alarm_special, "vehicle entrance alarm")
now = 49; Update(0.05)
check(m.unit_spawn and IsAlive(m.pilot1) and IsAlive(m.spawn_turret1), "standard alarm reinforcements")
objects[m.ccacomtower].health = 0.49; Update(0.05)
check(m.forces_enroute, "damaged radar summons patrols")

m = reset()
near(m.user, m.camera_geyser, 100); Update(0.05)
check(m.out_of_car and not m.alarm_on, "quiet infiltration")
objects[m.powrplnt1].health = 0.94; Update(0.05)
check(m.trigger1 and m.alarm_on and m.alarm_special, "pilot damage alarm")
Update(0.05); now = 21; Update(0.05)
check(m.unit_spawn and objects[m.pilot3].odf == "sssold", "special alarm soldiers")

m = reset()
m.out_of_car = true; m.infiltrated[0] = true; objects[m.user].odf = "svtank.odf"
objects[m.barrack1].health = 0.94; Update(0.05)
check(m.vehicle_stolen and m.alarm_on and not m.alarm_special, "stolen vehicle alarm")

m = reset()
m.rendezvous = true; kill(m.svpatrol1_1); near(m.user, m.svpatrol1_2, 40)
Update(0.05)
check(m.p1_retreat and m.patrola2, "runner retreats")
near(m.svpatrol1_2, m.ccarecycle, 50); Update(0.05)
check(m.retreat_success, "runner reaches recycler")
kill(m.svpatrol1_2); Update(0.05)
check(objects[m.svpatrol1_1].odf == "svtank", "escape upgrades replacement patrol")

m = reset()
kill(m.ccacomtower); Update(0.05)
check(m.first_objective and not m.next_mission, "radar destruction starts handoff")
now = 7.5; Update(0.05)
check(not m.next_mission, "handoff strict boundary")
now = 8; Update(0.05)
check(m.next_mission and called("SetAIP", "misn07.aip"), "Utah and strategic AI handoff")
check(called("BuildObject", "avrec7") and called("BuildObject", "avmu7"), "original producer ODFs")
deployed = true; Update(0.05)
check(m.utah_found and not m.test, "deployment uses local predicate without changing source member")
kill(m.ccarecycle); Update(0.05)
check(m.game_over and called("SucceedMission", 23), "enemy recycler victory")
local count = #calls; Update(0.05)
check(#calls == count, "outcome emitted once")

m = reset(); kill(m.ccacomtower); Update(0.05); now = 8; Update(0.05)
kill(m.nsdfrecycle); kill(m.ccarecycle); Update(0.05)
check(called("FailMission", 23) and not called("SucceedMission"), "source failure wins simultaneous destruction")
print("misn07: " .. checks .. " checks passed (" .. _VERSION .. ")")
