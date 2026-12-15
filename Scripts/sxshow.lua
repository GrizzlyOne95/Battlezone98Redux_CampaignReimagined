-- FX bench (replaces the Livewire showcase): fixed, timed camera shots for A/B
-- captures of the DX11 sun and sprite effects. Every launch plays the same
-- 80 s loop, so two runs that differ only in openshim.ini can be captured at
-- the same mission times and compared.
--
--   t=2       setup: lower the sun, find a sun-facing site, build props
--   per loop (80 s, the first starts at t=10):
--     0  sun_sweep  24 s  fixed camera on the sun; a floating tank slides across it
--                          (SunFlareSoftOcclusion, HdrSun, HdrLightShafts, HdrLensFlare)
--    24  sun_cross  12 s  camera on the sun; a scout flies through it
--                          (flare strobe vs smoothing)
--    36  burn_wide  24 s  low shot across a yard; one tank explodes every 3 s,
--                          three damaged tanks keep burning (HdrHeatHaze, bloom)
--    60  burn_close 20 s  close, low shot of burning hulls (SoftParticles,
--                          HdrHeatHaze in motion)
--    80  blast_close 12 s  camera 1.2 m off the ground, 14 m from two tanks
--                          that explode at +1 s and +6 s: blast sprites cut
--                          into the ground and hulls (SoftParticles)
--
-- Log lines start with [FXBENCH]; "scene <id> enter t=<start>" marks each cut.
local RequireFix = require("crreqfix")
RequireFix.Initialize({ "campaignReimagined", "3686673790" })
local exuOk, exu = pcall(require, "exu")
if not exuOk or (exu and exu.isStub) then exu = nil end

local SETUP_AT, LOOP_START, LOOP_LEN = 2, 10, 92
local SUN_CAM = { x = 4400, z = 98500 } -- south-west corner of the plateau
local SUN_DIST = 60             -- metres from the camera to the floating aim point
local SWEEP_FRAC = 0.2          -- the camera slides this fraction of SUN_DIST to each side
local OCC_DIST = 25             -- metres along the sun line to the floating occluder
local YARD = { x = 4500, z = 98700 } -- the level 131 m plateau surveyed for Livewire

local SCENES = {
    { id = "sun_sweep", at = 0, len = 24 },
    { id = "sun_cross", at = 24, len = 12 },
    { id = "burn_wide", at = 36, len = 24 },
    { id = "burn_close", at = 60, len = 20 },
    { id = "blast_close", at = 80, len = 12 },
}

local ready, failed = false, false
local cameraUp, currentScene = false, nil
local sun = nil -- { aim, cam, occ, toSun, perp, dist }
local h = {}
local yardSlots, nextBlast, blastIndex = {}, 0, 0
local closeBlasts = {}
-- Blasts shove craft and pods around differently each run, which makes two
-- runs incomparable, so every prop is pinned to its spot each frame.
local pins = {}

local function Log(msg) print("[FXBENCH] " .. msg) end
local function Valid(x) return x ~= nil and IsValid(x) end
local function V(x, y, z) return SetVector(x, y, z) end
local function Ground(x, z) return GetTerrainHeightAndNormal(V(x, 0, z)) or 0 end
local function F(v) return string.format("(%.1f,%.1f,%.1f)", v.x, v.y, v.z) end

-- Keep the camera stack balanced: only pop a camera we pushed.
local function CameraBegin()
    if cameraUp then CameraFinish() end
    CameraReady(); cameraUp = true
end
local function CameraEnd()
    if cameraUp then CameraFinish() end
    cameraUp = false
end

-- Pinned as a matrix facing +z: CameraObject offsets follow the target's
-- rotation, so a pod spun by a blast would swing the camera.
local function Pin(o, pos)
    if o then pins[#pins + 1] = { h = o, m = BuildDirectionalMatrix(pos, V(0, 0, 1)) } end
    return o
end
local function HoldPins()
    for i = #pins, 1, -1 do
        local p = pins[i]
        if Valid(p.h) then
            SetPosition(p.h, p.m); SetVelocity(p.h, V(0, 0, 0))
        else
            table.remove(pins, i)
        end
    end
end

-- Script-held craft: parked and unarmed.
local function Park(odf, team, pos)
    local o = BuildObject(odf, team, pos)
    if not Valid(o) then Log("BLOCKED build " .. odf .. " at " .. F(pos)); return nil end
    SetIndependence(o, 0); Stop(o, 1); SetCurAmmo(o, 0)
    return o
end

-- Direction toward the sun in simulation space. The terrain master light
-- shines away from the sun, and Redux mirrors Z between sim and Ogre space.
local function SunToward()
    if not exu or type(exu.GetSunDirection) ~= "function" then return nil end
    local ok, d = pcall(exu.GetSunDirection)
    if not ok or d == nil then return nil end
    local t = V(-d.x, -d.y, d.z)
    if t.y < 0 then t = V(d.x, d.y, -d.z) end
    Log("sun light dir ogre=" .. F(d) .. " toward-sun sim=" .. F(t))
    return t
end

-- The sun shot: a camera 2 m above the plateau looks straight at the sun.
-- The native camera aims at an object, so a camera pod is held in the air
-- SUN_DIST along the sun direction. A tank is held in the air OCC_DIST
-- along the unswept sun line (a building there would block the camera's
-- path); it slides sideways through the sun line, crossing the disc mid-scene.
local function PlanSunShot(toSun)
    local horiz = math.sqrt(toSun.x * toSun.x + toSun.z * toSun.z)
    if horiz < 0.05 then Log("BLOCKED sun is overhead"); return nil end
    local az = V(toSun.x / horiz, 0, toSun.z / horiz)
    local plan = { toSun = toSun, perp = V(-az.z, 0, az.x), sweep = SUN_DIST * SWEEP_FRAC }
    plan.cam = V(SUN_CAM.x, Ground(SUN_CAM.x, SUN_CAM.z) + 2, SUN_CAM.z)
    plan.occ = V(plan.cam.x + toSun.x * OCC_DIST, plan.cam.y + toSun.y * OCC_DIST, plan.cam.z + toSun.z * OCC_DIST)
    Log(string.format("sun shot cam=%s occluder=%s elev=%.0fdeg", F(plan.cam), F(plan.occ),
        math.deg(math.asin(math.min(1, toSun.y)))))
    return plan
end

local function Setup()
    -- exu.SetTimeOfDay re-aims the light but not the sun disc, so the
    -- map's own sun is used as it is.
    local toSun = SunToward()
    if toSun then sun = PlanSunShot(toSun) else Log("BLOCKED exu.GetSunDirection unavailable") end
    if sun then
        h.sunAim = BuildObject("sxanchor", 0, sun.cam)
        h.occ = Park("avtank", 1, V(sun.cam.x - 40, Ground(sun.cam.x - 40, sun.cam.z) + 2, sun.cam.z))
        h.flier = Park("avfigh", 1, V(sun.cam.x + 30, Ground(sun.cam.x + 30, sun.cam.z) + 2, sun.cam.z))
    end

    local yy = Ground(YARD.x, YARD.z)
    h.yardPos = V(YARD.x, yy, YARD.z)
    h.yardAim = Pin(BuildObject("sxanchor", 0, h.yardPos), h.yardPos)
    -- six slots explode in turn; three tanks 20 m back stay damaged and burn
    h.burning = {}
    h.burnPos = V(YARD.x, Ground(YARD.x, YARD.z + 22), YARD.z + 22)
    h.burnAim = Pin(BuildObject("sxanchor", 0, h.burnPos), h.burnPos)
    for i, dx in ipairs({ -15, -9, -3, 3, 9, 15 }) do
        yardSlots[i] = { pos = V(YARD.x + dx, yy, YARD.z - 4), h = nil }
    end
    Log("setup done yard=" .. F(V(YARD.x, yy, YARD.z)) .. " sun=" .. tostring(sun ~= nil))
end

local function RefillYard()
    for _, slot in ipairs(yardSlots) do
        if not Valid(slot.h) then slot.h = Pin(Park("avtank", 1, slot.pos), slot.pos) end
    end
    for i, dx in ipairs({ -5, 0, 5 }) do
        if not Valid(h.burning[i]) then
            local x, z = YARD.x + dx, YARD.z + 24
            local pos = V(x, Ground(x, z), z)
            local o = Pin(Park("svtank", 1, pos), pos)
            -- low health set directly does not start the fire; taking damage does
            if o then SetMaxHealth(o, 2000); SetCurHealth(o, 2000); Damage(o, 1840); h.burning[i] = o end
        end
    end
end

local function SceneAt(t)
    local lt = (t - LOOP_START) % LOOP_LEN
    for _, s in ipairs(SCENES) do
        if lt >= s.at and lt < s.at + s.len then return s, lt - s.at end
    end
    return SCENES[1], 0
end

-- Camera at world point (cx, cy, cz) looking at target. Anchors face +z, so
-- the native offsets (cm) are east, up, north.
local function Aim(target, cx, cy, cz, at)
    local p = at or GetPosition(target)
    CameraObject(target, math.floor((cx - p.x) * 100), math.floor((cy - p.y) * 100),
        math.floor((cz - p.z) * 100), target)
end

local function SunShot(scene, st)
    if not sun or not Valid(h.sunAim) then return end
    -- The camera never moves (a sideways camera sweep lost the sun behind
    -- the occluder); the occluders slide through the sun line instead.
    local sw = sun.sweep
    local cx, cz = sun.cam.x, sun.cam.z
    local cy = Ground(cx, cz) + 2
    local d = sun.toSun
    -- hold the pod in the air on the sun line, then aim at it
    SetPosition(h.sunAim, V(cx + d.x * SUN_DIST, cy + d.y * SUN_DIST, cz + d.z * SUN_DIST))
    SetVelocity(h.sunAim, V(0, 0, 0))
    Aim(h.sunAim, cx, cy, cz)
    if Valid(h.occ) then
        if scene.id == "sun_sweep" then
            -- 20 m to each side over the scene; the sun is clear except
            -- for a couple of seconds around the middle
            local off = -20 + 40 * (st / scene.len)
            SetPosition(h.occ, V(sun.occ.x + sun.perp.x * off, sun.occ.y, sun.occ.z + sun.perp.z * off))
        else -- parked out of shot behind the camera
            SetPosition(h.occ, V(sun.cam.x - 40 * sun.toSun.x, sun.cam.y + 20, sun.cam.z - 40 * sun.toSun.z))
        end
        SetVelocity(h.occ, V(0, 0, 0))
    end
    if scene.id == "sun_cross" and Valid(h.flier) then
        -- the scout crosses the sun line 30 m out, one pass every 4 s
        local lx, ly, lz = cx + d.x * 30, cy + d.y * 30, cz + d.z * 30
        local off = -sw + 2 * sw * ((st % 4) / 4)
        SetPosition(h.flier, V(lx + sun.perp.x * off, ly, lz + sun.perp.z * off))
        SetVelocity(h.flier, V(0, 0, 0))
    end
end

local function BurnShot(scene, st)
    if not Valid(h.yardAim) then return end
    local p = h.yardPos
    if scene.id == "burn_wide" then
        Aim(h.yardAim, p.x - 6, p.y + 3, p.z - 40, p)
        if st >= nextBlast then
            blastIndex = blastIndex % #yardSlots + 1
            local slot = yardSlots[blastIndex]
            if Valid(slot.h) then Damage(slot.h, 100000); Log("blast slot " .. blastIndex) end
            nextBlast = nextBlast + 3
        end
    elseif scene.id == "blast_close" then
        Aim(h.yardAim, p.x, p.y + 1.2, p.z - 18, p)
        for _, b in ipairs(closeBlasts) do
            if st >= b.at and not b.done then
                local slot = yardSlots[b.slot]
                if Valid(slot.h) then Damage(slot.h, 100000); Log("close blast slot " .. b.slot) end
                b.done = true
            end
        end
    elseif Valid(h.burnAim) then
        local q = h.burnPos
        Aim(h.burnAim, q.x + 4, q.y + 1.5, q.z - 9, q)
    end
end

function Start()
    Log("FX bench start")
end

function Update()
    if failed then return end
    local t = GetTime()
    if not ready then
        if t < SETUP_AT then return end
        local ok, err = pcall(Setup)
        if not ok then failed = true; Log("BLOCKED setup error " .. tostring(err)); return end
        ready = true
        return
    end
    HoldPins()
    if t < LOOP_START then return end
    local scene, st = SceneAt(t)
    if scene ~= currentScene then
        CameraBegin()
        currentScene = scene
        Log(string.format("scene %s enter t=%.1f", scene.id, t - st))
        if scene.id == "burn_wide" then nextBlast = 1 end
        if scene.id == "blast_close" then
            RefillYard()
            closeBlasts = { { at = 1, slot = 3 }, { at = 6, slot = 4 } }
        end
        if scene.id == "sun_sweep" or scene.id == "burn_wide" then RefillYard() end
    end
    if scene.id == "sun_sweep" or scene.id == "sun_cross" then SunShot(scene, st) else BurnShot(scene, st) end
end
