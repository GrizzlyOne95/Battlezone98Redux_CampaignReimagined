-- Run from repository root: lua5.1 Tools/MissionTests/Test-Crbench.lua
-- Tests decisions through stock-API stubs; not native AI/rendering/remapping.
local now, objects, labels, events, nextHandle, distance, failSpawn
local function event(kind, ...) events[#events + 1] = {kind, ...} end
local function add(team, label)
    nextHandle = nextHandle + 1
    objects[nextHandle] = {team = team, valid = true, alive = true}
    if label then labels[label] = nextHandle end
    return nextHandle
end
function IsValid(h) return objects[h] ~= nil and objects[h].valid end
function IsAlive(h) assert(IsValid(h)); return objects[h].alive end
function GetTime() return now end
function GetHandle(label) return labels[label] end
function GetPlayerHandle() return labels.user end
function GetTeamNum(h) assert(IsValid(h)); return objects[h].team end
function SetTeamNum(h, team) assert(IsValid(h)); objects[h].team = team end
function BuildObject(odf, team, path)
    event("spawn", odf, team, path)
    if failSpawn then return nil end
    local h = add(team)
    objects[h].odf, objects[h].path = odf, path
    return h
end
function AllObjects()
    local snapshot = {}
    for h, o in pairs(objects) do if o.valid then snapshot[#snapshot + 1] = h end end
    local i = 0
    return function() i = i + 1; return snapshot[i] end
end
function RemoveObject(h) assert(IsValid(h)); objects[h].valid = false; event("remove", h) end
local function order(kind, h, target)
    assert(IsValid(h) and (type(target) == "string" or IsValid(target)))
    event(kind, h, target)
end
function Goto(h, target) order("go", h, target) end
function Follow(h, target) order("follow", h, target) end
function Attack(h, target) order("attack", h, target) end
function GetDistance(a, b) assert(IsValid(a) and IsValid(b)); return distance end
function CameraReady() event("ready"); return true end
function CameraFinish() event("finish"); return true end
function CameraObject(a, x, y, z, b)
    assert(IsValid(a) and IsValid(b)); event("camera", a, x, y, z, b)
end
function CameraPath(path, height, speed, h)
    assert(IsValid(h)); event("path", path, height, speed, h)
end
function Damage(h, amount) assert(IsValid(h)); event("damage", h, amount) end
function DisplayMessage(text) event("message", text) end
function SucceedMission(at, file) event("success", at, file) end
local function count(kind)
    local n = 0
    for _, e in ipairs(events) do if e[1] == kind then n = n + 1 end end
    return n
end
-- CR dressing modules are stubbed (real ones need exu); the mission itself uses only stock globals.
local dressing, failInit
package.preload["crreqfix"] = function() return {Initialize = function() end} end
package.preload["CRWeatherPresets"] = function()
    return {Presets = {AcidRainVisual = {precipitation = {{emitters = {[0] = {}}}}}}}
end
package.preload["CRWeather"] = function()
    return {
        Init = function() dressing.weatherInit = (dressing.weatherInit or 0) + 1 end,
        SetPreset = function(name) dressing.preset = name end,
        Update = function() dressing.weatherUpdate = (dressing.weatherUpdate or 0) + 1 end,
    }
end
package.preload["Environment"] = function()
    return {
        Init = function() if failInit then error("boom") end; dressing.envInit = true end,
        Update = function() dressing.envUpdate = (dressing.envUpdate or 0) + 1 end,
    }
end
local seeds = {}
local realSeed = math.randomseed
math.randomseed = function(v) seeds[#seeds + 1] = v; realSeed(v) end
local function reset()
    now, objects, labels, events, nextHandle, distance, failSpawn = 0, {}, {}, {}, 0, 500, false
    dressing, failInit = {}, false
    package.loaded["CRWeather"], package.loaded["Environment"], package.loaded["CRWeatherPresets"] = nil, nil, nil
    add(1, "user")
    for _, l in ipairs({"abcomm1_commtower", "abspow1_powerplant", "abcafe0_i76building", "abcafe1_i76building"}) do add(0, l) end
    dofile("Scripts/crbench.lua")
    Start()
end
local function runBenchmark()
    reset()
    for cycle = 1, 5 do
        Update(0.1)
        now = Save().cycle_time + 55.01
        Update(0.1)
        assert(Save().cycle_count == cycle)
    end
    return events
end
runBenchmark()
assert(count("spawn") == 75 and count("ready") == 1 and count("finish") == 1)
assert(count("success") == 1)
for _, e in ipairs(events) do
    if e[1] == "success" then
        assert(e[3] == "crbench.des", "ends with the crbench debrief")
        assert(math.abs(e[2] - (now + 2)) < 1e-6, "SucceedMission at GetTime()+2")
    end
end
assert(count("message") == 0, "no keep-label warning")
for _, l in ipairs({"abcomm1_commtower", "abspow1_powerplant", "abcafe0_i76building", "abcafe1_i76building"}) do
    assert(IsValid(labels[l]), l .. " survives KillStuff")
end
assert(dressing.preset == "CRBenchRain" and dressing.envInit and dressing.weatherInit == 1)
assert(dressing.weatherUpdate >= 10 and dressing.envUpdate >= 10)
assert(seeds[1] == 20261208, "fixed seed")
-- Determinism: a second run produces the identical event stream.
local first = {}
for i, e in ipairs(events) do first[i] = table.concat({tostring(e[1]), tostring(e[2]), tostring(e[3]), tostring(e[4])}, "|") end
runBenchmark()
assert(#events == #first)
for i, e in ipairs(events) do
    assert(table.concat({tostring(e[1]), tostring(e[2]), tostring(e[3]), tostring(e[4])}, "|") == first[i], "event " .. i)
end
-- A dressing failure must not change the benchmark flow.
reset(); failInit = true
Start(); Update(0.1)
for cycle = 1, 5 do now = Save().cycle_time + 55.01; Update(0.1); if cycle < 5 then Update(0.1) end end
assert(Save().lost and count("success") == 1)
-- Failed spawns still complete.
reset(); failSpawn = true
for i = 1, 5 do Update(0.1) end
assert(Save().lost and count("success") == 1 and count("go") == 0)
-- Missing keep label is reported.
reset(); labels.abcafe1_i76building = nil
Start(); assert(count("message") == 1)
print("crbench: Lua 5.1 flow checks passed")
