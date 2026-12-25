-- Lua 5.1 host regression: DynamicDust writes the per-object surfaceDustCoat
-- uniform only when the setting is on, in a dust world (Mars), for the 16
-- nearest records within 150 m. Still units gain coat over about 60 s, moving
-- ones lose it within about 3 s, 120..150 m fades linearly, turning the
-- setting off writes 0.
local E, objects, vel, dist, coatOf, nonZeroWrites, coatWrites = {}, {}, {}, {}, {}, 0, 0
local atlas = "ma_detail_atlas"
local N = 40
local function reset()
    for h = 1, N do
        objects[h] = { material = "mat" .. h, class = "tank", pos = { x = 100 + h * 20, y = 42, z = 97500 } }
        vel[h], dist[h] = 0, 50
    end
    coatOf, nonZeroWrites, coatWrites = {}, 0, 0
end
reset()
function GetPosition(h) return objects[h] and objects[h].pos end
function GetTerrainHeightAndNormal() return 40 end
-- Userdata, like the game's vectors.
function GetVelocity(h)
    local v = newproxy(true)
    getmetatable(v).__index = { x = vel[h] or 0, y = 0, z = 0 }
    return v
end
function GetDistance(a, b) return dist[a == 1 and b or a] or 10 end
package.loaded.exu = E
package.loaded.CRWeather = { GetSurfaceWetness = function() return 0 end }
package.loaded.CRWorldArt = { Detect = function(trn)
    local stems = { eu = "europa", ma = "mars" }
    return stems[string.sub(trn.atlas, 1, 2)]
end }
package.loaded.CRTerrainShape = {}
function GetMapTRNFilename() return "Missions\misn06.trn" end
function OpenODF() return { atlas = atlas } end
function GetODFString(trn, section, key, default)
    if section == "Atlases" and key == "MaterialName" then return trn.atlas, true end
    return default, false
end
function IsValid(h) return objects[h] ~= nil end
function GetPlayerHandle() return 1 end
function IsCraft() return true end
function GetClassLabel(h) return objects[h].class end
function GetHealth() return 1 end
function SetVector(x, y, z) return { x = x, y = y, z = z } end
local function obj(t) return objects[type(t) == "table" and t.handle or t] end
function E.GetSubEntityCount() return 1 end
function E.GetSubEntityMaterial(t) return type(t) == "table" and (obj(t).cockpit or "panel") or obj(t).material end
function E.SetSubEntityMaterial(t, _, name) if type(t) == "table" then obj(t).cockpit = name else obj(t).material = name end return true end
E.SetSurfaceMaterial = E.SetSubEntityMaterial
function E.CloneSurfaceMaterial() return true end
function E.ReleaseSurfaceMaterial() return true end
function E.SetMaterialShaderVector(name, key, a)
    if key == "surfaceDustCoat" then
        coatWrites = coatWrites + 1
        if a ~= 0 then nonZeroWrites = nonZeroWrites + 1 end
        coatOf[name] = a; return 1
    end
    if string.sub(key, 1, 7) == "surface" then return 1 end
    return 0
end
function E.EntityLocalPoint(_, p) return p end
function E.GetWeaponMuzzlePosition() end
function E.IsGunTowerPowered() return true end
function E.GetCameraView() return 0 end
function E.GetCameraTransformMatrix() return { posit_x = 100, posit_y = 40, posit_z = 97500 } end
function E.GetSatState() return 0 end
function E.SetReactiveChunksEnabled() end
function E.GetEffectiveRenderProfile() return "Enhanced" end
function E.SetSurfaceFragmentProgram() return 1 end

local S = assert(loadfile("Scripts/CRSurfaceEffects.lua"))()
local function run(seconds) for _ = 1, math.floor(seconds / 0.05 + 0.5) do S.Update(0.05) end end
local function coat(h) return coatOf[objects[h].material] or 0 end
local function scene(first, last)
    S.ResetScene(); reset()
    for h = first, last do S.Register(h) end
end

-- On by default (CR-only effect); switched off, no coat writes at all, however long the units stand.
assert(S.DynamicDust == true, "DynamicDust defaults on")
assert(S.SetDynamicDustEnabled(false) == true, "setter reports change to off")
scene(2, 6); run(70)
assert(coatWrites == 0, "off writes no surfaceDustCoat")

-- On, Mars: still 50 m unit ramps, 135 m is half faded, 200 m gets nothing.
assert(S.SetDynamicDustEnabled(true) == true and S.SetDynamicDustEnabled(true) == false, "setter reports change")
scene(2, 4); dist[2], dist[3], dist[4] = 50, 135, 200
run(30)
assert(coat(2) > 0.4 and coat(2) < 0.6, "coat ramps linearly, half at 30 s: " .. coat(2))
run(32)
assert(coat(2) > 0.95, "still unit reaches ~1 by 60 s: " .. coat(2))
assert(math.abs(coat(3) - 0.5) < 0.04, "135 m unit is about half faded: " .. coat(3))
assert(coat(4) == 0 and objects[4].material == "mat4", "200 m unit gets 0 and no clone")
-- Moving drops the coat to about 0 within about 3 s.
vel[2] = 8
run(3.5)
assert(coat(2) < 0.1, "moving unit loses its coat: " .. coat(2))
-- Leaving range decays the written value to 0 and resets the timer.
vel[2] = 0; run(20)
assert(coat(2) > 0.2, "regrows after standing still: " .. coat(2))
dist[2] = 300; run(8)
assert(coat(2) == 0, "unit out of range decays to 0: " .. coat(2))

-- A moving unit in range gets no clone; a still one that leaves range
-- gets its clone released once its coat has faded.
dist[4], vel[4] = 50, 8; run(5)
assert(objects[4].material == "mat4", "moving unit with no coat gets no clone: " .. objects[4].material)
vel[4], dist[4] = 0, 200
dist[3] = 300; run(8)
assert(objects[3].material == "mat3", "faded unit's clone is released: " .. objects[3].material)
dist[3] = 135

-- Turning the setting off writes 0 to every slot that had a coat.
dist[2] = 50; run(40)
assert(coat(2) > 0.5, "coat before off")
S.SetDynamicDustEnabled(false); run(1)
assert(coat(2) == 0 and coat(3) == 0, "off writes 0")

-- 20 units in range: only the 16 nearest get coat.
S.SetDynamicDustEnabled(true)
scene(2, 21)
for h = 2, 21 do dist[h] = 10 + h end
run(62)
local lit, nearest = 0, true
for h = 2, 21 do
    if coat(h) > 0 then lit = lit + 1; if h > 17 then nearest = false end end
end
assert(lit == 16 and nearest, "16 nearest units get coat, got " .. lit)

-- A non-dust world gives 0.
atlas = "eu_detail_atlas"
scene(2, 6)
run(62)
assert(coatWrites == 0 or nonZeroWrites == 0, "Europa gets no coat")
for h = 2, 6 do assert(coat(h) == 0, "no coat on Europa") end

-- Suspending drops the world's terrain look; it is detected again afterwards.
S.snow, S.dust = true, true
S.Suspend()
assert(S.snow == nil and S.dust == nil, "Suspend forgets the detected terrain")

S.ResetScene()
print("SurfaceDustCoat: on by default, Mars ramp, move decay, edge fade, range, 16 nearest, other worlds, off writes 0 PASS")
