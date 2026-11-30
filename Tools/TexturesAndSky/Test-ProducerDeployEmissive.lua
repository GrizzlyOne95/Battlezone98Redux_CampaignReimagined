-- Lua 5.1 host regression: a deployable producer (recycler/factory/armory) wears
-- the lit emissive variant when deployed and the dark one when packed, whatever
-- the team and the pilot-visuals option. A constructor stays untouched.
-- Run from the repository root: lua5.1 Tools/TexturesAndSky/Test-ProducerDeployEmissive.lua
package.path = "Scripts/?.lua;" .. package.path

local E, objects, aliases = {}, {}, {}
local now = 0
objects[1] = { material = "avrecy00", class = "recycler", deployed = false }
objects[2] = { material = "avcnst00", class = "constructionrig", deployed = false }

package.loaded.exu = E
package.loaded.bzfile = {}
package.loaded.LogPaths = { Path = function(name) return name end }
package.loaded.CRWeather = { GetSurfaceWetness = function() return 0 end }

function GetTime() return now end
function IsValid(h) return objects[h] ~= nil end
function GetPlayerHandle() return nil end
function IsCraft(h) return objects[h] ~= nil end
function IsBuilding() return false end
function CanBuild(h) return objects[h].class ~= "recycler" or objects[h].deployed end
function IsDeployed(h) return objects[h].deployed end
function GetClassLabel(h) return objects[h].class end
function GetHealth() return 1 end
function GetTeamNum() return 1 end
function GetDistance() return 10 end
function SetVector(x, y, z) return { x = x, y = y, z = z } end
function AllObjects()
    local i = 0
    return function() i = i + 1; if objects[i] then return i end end
end

local function obj(t) return objects[type(t) == "table" and t.handle or t] end
local made = {}
function E.MaterialExists(name) return made[name] == true end
function E.CloneMaterial(_, name) made[name] = true; return true end
function E.GetMaterialPassColors() return { emissive = { r = 1, g = 1, b = 1, a = 1 } } end
function E.SetMaterialPassColors() return true end
function E.SetMaterialTextureAlias(name, alias, tex) aliases[name] = alias .. "=" .. tex; return true end
function E.GetMaterialName(t) return obj(t) and obj(t).material end
function E.SetMaterialName(t, name) obj(t).material = name; return true end
function E.SetEntityMaterial(t, name) obj(t).material = name; return true end
function E.GetSubEntityCount() return 1 end
local skinned = false
local applies = 0
function E.GetSubEntityMaterial(t)
    local m = obj(t) and obj(t).material
    return (skinned and m) and ("OpenShim/GpuSkin/1/w1/" .. m) or m
end
function E.SetSubEntityMaterial(t, _, name) applies = applies + 1; obj(t).material = name; return true end
function E.GetCameraView() return 1 end
function E.GetSatState() return 0 end
function E.SetReactiveChunksEnabled() end
function E.GetEffectiveRenderProfile() return "Enhanced" end

local RE = assert(loadfile("Scripts/RuntimeEnhancements.lua"))()

local function step(n)
    for _ = 1, n do now = now + 0.05; RE.Update() end
end
local function isEmpty(name) return string.find(name, "_empty$") ~= nil end
local function isLit(name) return name == "avrecy00" or string.find(name, "_occupied$") ~= nil end

for _, pilotVisuals in ipairs({ true, false }) do
    RE.SetPilotVisualsEnabled(pilotVisuals)
    objects[1].deployed = false
    RE.OnObjectCreated(1); RE.OnObjectCreated(2)
    step(20)
    local packed = objects[1].material
    assert(isEmpty(packed), "packed recycler is dark, got " .. tostring(packed))
    assert(aliases[packed] == "EmissiveMap=black.dds", "dark variant blacks out the emissive map")

    objects[1].deployed = true; step(20)
    assert(isLit(objects[1].material), "deployed recycler is lit, got " .. tostring(objects[1].material))

    -- The engine swaps the mesh material back on deploy: the fix re-applies.
    objects[1].material = "avrecy00"; objects[1].deployed = false; step(20)
    assert(isEmpty(objects[1].material), "re-packed recycler goes dark again, got " .. tostring(objects[1].material))
end

-- A GPU-skinned readback carries a prefix; it must not re-apply every tick.
skinned = true; step(5); applies = 0; step(40)
assert(applies == 0, "skinned readback does not re-apply, got " .. applies)
skinned = false

assert(objects[2].material == "avcnst00", "constructor material is untouched, got " .. objects[2].material)

print("Test-ProducerDeployEmissive: OK")
