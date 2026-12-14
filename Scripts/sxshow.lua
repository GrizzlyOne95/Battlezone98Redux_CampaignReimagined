-- FX bench (replaces the Livewire showcase): fixed, timed camera shots for A/B
-- captures of the DX11 sun and sprite effects. Every launch plays the same
-- 80 s loop, so two runs that differ only in openshim.ini can be captured at
-- the same mission times and compared.
--
--   t=2       setup: lower the sun, find a sun-facing site, build props
--   per loop (80 s, the first starts at t=10):
--     0  sun_sweep  24 s  camera slides sideways; a comm tower crosses the sun
--                          (SunFlareSoftOcclusion, HdrSun, HdrLightShafts, HdrLensFlare)
--    24  sun_cross  12 s  sun clear of the tower; a scout flies through the sun
--                          (flare strobe vs smoothing)
--    36  burn_wide  24 s  low shot across a yard; one tank explodes every 3 s,
--                          three damaged tanks keep burning (HdrHeatHaze, bloom)
--    60  burn_close 20 s  close, low shot where smoke and fire meet the ground
--                          and the hulls (SoftParticles)
--
-- Log lines start with [FXBENCH]; "scene <id> enter t=<start>" marks each cut.
local RequireFix = require("crreqfix")
RequireFix.Initialize({ "campaignReimagined", "3686673790" })
local exuOk, exu = pcall(require, "exu")
if not exuOk or (exu and exu.isStub) then exu = nil end

local SETUP_AT, LOOP_START, LOOP_LEN = 2, 10, 80
local SUN_HOURS = { 7, 6, 5 }   -- tried in order until the sun is low enough for a level shot
local SUN_MAX_ELEV = 0.35       -- sine of the highest usable sun elevation (about 20 deg)
local SUN_DIST = { 40, 25, 15 } -- metres from camera to the aim point, tried in order
local SWEEP_FRAC = 0.2          -- the camera slides this fraction of the distance to each side
local OCCLUDER_AT = 0.35        -- fraction of the way from camera to aim point
local YARD = { x = 4500, z = 98700 } -- the level 131 m plateau surveyed for Livewire

local SCENES = {
    { id = "sun_sweep", at = 0, len = 24 },
    { id = "sun_cross", at = 24, len = 12 },
    { id = "burn_wide", at = 36, len = 24 },
    { id = "burn_close", at = 60, len = 20 },
}

local ready, failed = false, false
local cameraUp, currentScene = false, nil
local sun = nil -- { aim, cam, occ, toSun, perp, dist }
local h = {}
local yardSlots, nextBlast, blastIndex = {}, 0, 0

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

-- Find an aim point with the sun straight behind it, a camera position just
-- above the terrain, a clear sight line for the whole sweep, and ground under
-- the sight line where a comm tower can reach it.
local function FindSunShot(toSun)
    local horiz = math.sqrt(toSun.x * toSun.x + toSun.z * toSun.z)
    if horiz < 0.05 then Log("BLOCKED sun is overhead; no level shot"); return nil end
    local perp = V(-toSun.z / horiz, 0, toSun.x / horiz)
    local stats = {}
    for _, dist in ipairs(SUN_DIST) do
        local SWEEP = dist * SWEEP_FRAC
        local best, bestScore = nil, -1e9
        local nCam, nSweep = 0, 0
        for x = 3700, 4900, 20 do
            for z = 97900, 99500, 20 do
                local ay = Ground(x, z) + 1
                local cx, cy, cz = x - toSun.x * dist, ay - toSun.y * dist, z - toSun.z * dist
                local clear = cy - Ground(cx, cz)
                if clear > 1.5 and clear < 20 then
                    nCam = nCam + 1
                    local minClear = 1e9
                    for _, s in ipairs({ -SWEEP, 0, SWEEP }) do
                        for k = 0, 10 do
                            local f = k / 10
                            local px = cx + perp.x * s * (1 - f) + (x - cx) * f
                            local pz = cz + perp.z * s * (1 - f) + (z - cz) * f
                            local c = cy + (ay - cy) * f - Ground(px, pz)
                            if c < minClear then minClear = c end
                        end
                    end
                    local ox, oz = cx + (x - cx) * OCCLUDER_AT, cz + (z - cz) * OCCLUDER_AT
                    local lineAt = cy + (ay - cy) * OCCLUDER_AT - Ground(ox, oz)
                    if minClear > 0.5 then nSweep = nSweep + 1 end
                    if minClear > 0.5 and lineAt > 1 and lineAt < 15 then
                        local score = minClear - math.abs(clear - 5)
                        if score > bestScore then
                            bestScore = score
                            best = { aim = V(x, ay - 1, z), cam = V(cx, cy, cz), occ = V(ox, Ground(ox, oz), oz),
                                lineAt = lineAt }
                        end
                    end
                end
            end
        end
        stats[#stats + 1] = string.format("d%d cam=%d sweep=%d", dist, nCam, nSweep)
        if best then
            best.toSun, best.perp, best.dist, best.sweep = toSun, perp, dist, SWEEP
            Log(string.format("sun shot dist=%d aim=%s cam=%s occluder=%s lineAt=%.1f", dist, F(best.aim),
                F(best.cam), F(best.occ), best.lineAt))
            return best
        end
    end
    Log("BLOCKED no sun-facing site on this map: " .. table.concat(stats, "; "))
    return nil
end

local function Setup()
    local toSun = SunToward()
    if exu and type(exu.SetTimeOfDay) == "function" then
        -- the native light model takes whole hours; walk toward dawn until the
        -- sun is low but still up
        for _, hr in ipairs(SUN_HOURS) do
            if toSun and toSun.y > 0.05 and toSun.y <= SUN_MAX_ELEV then break end
            local ok, err = pcall(exu.SetTimeOfDay, hr * 100, true)
            local t = SunToward()
            Log("SetTimeOfDay " .. hr * 100 .. " " .. (ok and "ok" or tostring(err)))
            if t and t.y > 0.05 then toSun = t end
        end
    else
        Log("exu.SetTimeOfDay unavailable; keeping the TRN time")
    end
    if toSun then sun = FindSunShot(toSun) else Log("BLOCKED exu.GetSunDirection unavailable") end
    if sun then
        h.sunAim = BuildObject("sxanchor", 0, sun.aim)
        h.tower = BuildObject("abcomm", 0, sun.occ)
        if Valid(h.tower) then SetMaxHealth(h.tower, 100000); SetCurHealth(h.tower, 100000) end
        h.flier = Park("avfigh", 1, V(sun.cam.x + 30, Ground(sun.cam.x + 30, sun.cam.z) + 2, sun.cam.z))
    end

    local yy = Ground(YARD.x, YARD.z)
    h.yardAim = BuildObject("sxanchor", 0, V(YARD.x, yy, YARD.z))
    -- six slots explode in turn; three tanks 20 m back stay damaged and burn
    h.burning = {}
    h.burnAim = BuildObject("sxanchor", 0, V(YARD.x, Ground(YARD.x, YARD.z + 22), YARD.z + 22))
    for i, dx in ipairs({ -15, -9, -3, 3, 9, 15 }) do
        yardSlots[i] = { pos = V(YARD.x + dx, yy, YARD.z - 4), h = nil }
    end
    Log("setup done yard=" .. F(V(YARD.x, yy, YARD.z)) .. " sun=" .. tostring(sun ~= nil))
end

local function RefillYard()
    for _, slot in ipairs(yardSlots) do
        if not Valid(slot.h) then slot.h = Park("avtank", 1, slot.pos) end
    end
    for i, dx in ipairs({ -5, 0, 5 }) do
        if not Valid(h.burning[i]) then
            local x, z = YARD.x + dx, YARD.z + 24
            local o = Park("svtank", 1, V(x, Ground(x, z), z))
            if o then SetMaxHealth(o, 2000); SetCurHealth(o, 160); h.burning[i] = o end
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
local function Aim(target, cx, cy, cz)
    local p = GetPosition(target)
    CameraObject(target, math.floor((cx - p.x) * 100), math.floor((cy - p.y) * 100),
        math.floor((cz - p.z) * 100), target)
end

local function SunShot(scene, st)
    if not sun or not Valid(h.sunAim) then return end
    local sw = sun.sweep
    local s = sw * 0.6 -- sun_cross: tower clear of the sun
    if scene.id == "sun_sweep" then s = -sw + 2 * sw * (st / scene.len) end
    local cx, cz = sun.cam.x + sun.perp.x * s, sun.cam.z + sun.perp.z * s
    Aim(h.sunAim, cx, sun.cam.y, cz)
    if scene.id == "sun_cross" and Valid(h.flier) then
        -- the scout crosses the sun line halfway out, one pass every 4 s
        local lx, lz = cx + (sun.aim.x - cx) * 0.5, cz + (sun.aim.z - cz) * 0.5
        local ly = sun.cam.y + (sun.aim.y - sun.cam.y) * 0.5 - 1
        local off = -sw + 2 * sw * ((st % 4) / 4)
        SetPosition(h.flier, V(lx + sun.perp.x * off, ly, lz + sun.perp.z * off))
        SetVelocity(h.flier, V(0, 0, 0))
    end
end

local function BurnShot(scene, st)
    if not Valid(h.yardAim) then return end
    local p = GetPosition(h.yardAim)
    if scene.id == "burn_wide" then
        Aim(h.yardAim, p.x - 6, p.y + 3, p.z - 40)
        if st >= nextBlast then
            blastIndex = blastIndex % #yardSlots + 1
            local slot = yardSlots[blastIndex]
            if Valid(slot.h) then Damage(slot.h, 100000); Log("blast slot " .. blastIndex) end
            nextBlast = nextBlast + 3
        end
    elseif Valid(h.burnAim) then
        local q = GetPosition(h.burnAim)
        Aim(h.burnAim, q.x + 4, q.y + 1.5, q.z - 9)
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
    if t < LOOP_START then return end
    local scene, st = SceneAt(t)
    if scene ~= currentScene then
        CameraBegin()
        currentScene = scene
        Log(string.format("scene %s enter t=%.1f", scene.id, t - st))
        if scene.id == "burn_wide" then nextBlast = 1 end
        if scene.id == "sun_sweep" or scene.id == "burn_wide" then RefillYard() end
    end
    if scene.id == "sun_sweep" or scene.id == "sun_cross" then SunShot(scene, st) else BurnShot(scene, st) end
end
