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
package.path = "Scripts/?.lua;" .. package.path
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
local statics, failStatic, hidden, destroyed = {}, false, {}, {}
package.preload["exu"] = function()
    return {CreateStaticGeometry = function(name, mesh, material, instances, opts)
        if failStatic then return nil end
        statics[#statics + 1] = {name = name, mesh = mesh, material = material, n = #instances, opts = opts}
        return {name = name}
    end,
    DestroyStaticGeometry = function(name) destroyed[#destroyed + 1] = name; return true end,
    SetEntityVisible = function(h, visible) assert(IsValid(h)); hidden[h] = not visible end}
end
function SetVector(x, y, z) return {x = x, y = y, z = z} end
local seeds = {}
local realSeed = math.randomseed
math.randomseed = function(v) seeds[#seeds + 1] = v; realSeed(v) end
local function reset()
    now, objects, labels, events, nextHandle, distance, failSpawn = 0, {}, {}, {}, 0, 500, false
    dressing, failInit, statics, failStatic, hidden, destroyed = {}, false, {}, false, {}, {}
    package.loaded["CRBenchFlora"], package.loaded["CRBenchSites"], package.loaded["exu"] = nil, nil, nil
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
local battle, trees = 0, 0
for _, e in ipairs(events) do
    if e[1] == "spawn" then if type(e[4]) == "string" then battle = battle + 1 else trees = trees + 1 end end
end
assert(battle == 75 and trees == 420, "75 battle spawns, 420 trees built once")
assert(count("ready") == 1 and count("finish") == 1)
assert(count("success") == 1)
for _, e in ipairs(events) do
    if e[1] == "success" then
        assert(e[3] == "bzbench.des", "ends with the stock bzbench debrief (OpenShim rewrites addonbzbench.des)")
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
-- Scenery: trees survive every KillStuff; ground cover and water are built exactly once from the fixed table.
local Sites = require("CRBenchSites")
local meshes = {}
for _, l in ipairs(Sites.layers) do meshes[l.mesh .. "|" .. (l.distance or 260)] = true end
local groups = 0
for _ in pairs(meshes) do groups = groups + 1 end
local treeBatches, batchedTrees, hiddenCount = 0, 0, 0
for _, st in ipairs(statics) do
    if st.name:find("^CRBench/Trees/") then treeBatches = treeBatches + 1; batchedTrees = batchedTrees + st.n end
end
for _, v in pairs(hidden) do if v then hiddenCount = hiddenCount + 1 end end
assert(#Sites.trees == 420 and #statics == 3 + groups + treeBatches and groups < #Sites.layers, "static batches: water + one per mesh + trees")
assert(treeBatches == 4 and batchedTrees == 420 and hiddenCount == 420, "trees drawn as 4 batches, entities hidden")
assert(statics[1].name == "CRBench/streams" and statics[3].name == "CRBench/cascade")
local planted = 0
for _, s in ipairs(statics) do if not s.name:find("^CRBench/Trees/") then planted = planted + s.n end end
assert(planted > 20000, "undergrowth planted")
for h, o in pairs(objects) do if o.odf and o.odf:find("^c17frst") then assert(o.valid, "tree removed by KillStuff") end end
-- A tree that dies leaves its batch at the next 30-frame check.
local victim
for h, o in pairs(objects) do if o.odf == "c17frst1" and o.valid then victim = h; break end end
objects[victim].alive = false
local before = #statics
for i = 1, 30 do UpdateDressing(0.1) end
assert(destroyed[#destroyed] == "CRBench/Trees/c17frst1", "dead tree's batch rebuilt")
assert(#statics == before + 1 and statics[#statics].name == "CRBench/Trees/c17frst1", "rebuilt once")
local survivors = 0
for _, t in ipairs(Sites.trees) do if t.odf == "c17frst1" then survivors = survivors + 1 end end
assert(statics[#statics].n == survivors - 1, "dead tree dropped")
-- Determinism: a second run produces the identical event stream.
local function key(e)
    local d = e[4]
    if type(d) == "table" then d = d.x .. "," .. d.y .. "," .. d.z end
    return table.concat({tostring(e[1]), tostring(e[2]), tostring(e[3]), tostring(d)}, "|")
end
local first = {}
for i, e in ipairs(events) do first[i] = key(e) end
runBenchmark()
assert(#events == #first)
for i, e in ipairs(events) do
    assert(key(e) == first[i], "event " .. i)
end
-- A dressing failure must not change the benchmark flow.
reset(); failInit = true
Start(); Update(0.1)
for cycle = 1, 5 do now = Save().cycle_time + 55.01; Update(0.1); if cycle < 5 then Update(0.1) end end
assert(Save().lost and count("success") == 1)
-- No EXU static geometry: the benchmark still runs, with trees but no ground cover.
reset(); failStatic = true; statics = {}
Start(); Update(0.1)
assert(#statics == 0 and Save().cycle_count == 0)
-- Failed spawns still complete.
reset(); failSpawn = true
for i = 1, 5 do Update(0.1) end
assert(Save().lost and count("success") == 1 and count("go") == 0)
-- Missing keep label is reported.
reset(); labels.abcafe1_i76building = nil
Start(); assert(count("message") == 1)
print("crbench: Lua 5.1 flow checks passed")
