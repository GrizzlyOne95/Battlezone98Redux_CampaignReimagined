--**********************************************************************
-- CRWADESTEP: a splash on every footstep of a pilot or walker wading through
-- liquid.
--
-- One shared, render-only module. A weather director owns it: it calls Init()
-- once, Update(dt) from its own Update and Stop() from its Shutdown. It never
-- touches gameplay, objects, AI or the network: every client works out its own
-- local view from the replicated positions (so co-op needs no replication).
-- It fails closed: every engine call is guarded, and any error switches it off
-- after one print.
--
--   WadeStep.Init({ water = resolver, colour = { r, g, b, a }, enabled = true })
--       resolver(x, z, groundY) -> liquid surface y, or nil over dry ground
--       colour   optional tint for both splash kinds (0..1)
--   WadeStep.Update(dt)    -- seconds; every frame
--   WadeStep.Stop()        -- forget everything
--
-- The splashes are CRGroundFX events: "wadestep" (a pilot's boot) and
-- "wadestomp" (a walker's foot). The hover spray (CRWake) and Titan's wakes are
-- continuous; this adds the discrete step.
--
-- LOAD BUDGET: craft are scanned at most 8 times a second, only movers within
-- V.Range of the local player that are persons or walkers, and the distance each
-- one covers is accumulated: one step per stride, the foot alternating left and
-- right of the track.
--**********************************************************************

local V = {}

V.Enabled       = true
V.Range         = 120.0   -- m from the local player
V.ScanInterval  = 0.125   -- s (8 Hz)
V.MinSpeed      = 0.8     -- m/s: slower than this is standing, not wading
V.MaxAirborne   = 1.5     -- m: a pilot higher than this over the ground is jumping or jetting
V.MaxStepsScan  = 3       -- steps one handle may fire per scan (a hitch must not burst)
V.PilotStride   = 1.3     -- m of travel per step
V.WalkerStride  = 4.5
V.PilotOffset   = 0.15    -- m the foot sits to the side of the track
V.WalkerOffset  = 2.2
V.ScaleSlow, V.ScaleFast, V.FastSpeed = 0.7, 1.3, 12.0   -- splash size over speed (m/s)

V.Initialized = false
V.Disabled = false
V.Stats = { steps = 0 }

local GroundFX = nil
local water = nil
local colour = nil
local tinted = {}
local tracks = {}      -- handle -> { x, z, dist, side }
local clock, nextScan, lastScan = 0.0, 0.0, 0.0

local function Fault(where, err)
    if not V.Disabled then print("CRWadeStep: disabled after error in " .. where .. ": " .. tostring(err)) end
    V.Disabled = true
    tracks = {}
end

local function Fields3(p) return p.x, p.y, p.z end

local function ValidHandle(h)
    if h == nil then return false end
    if type(IsValid) == "function" then
        local ok, valid = pcall(IsValid, h)
        return ok and valid and true or false
    end
    return true
end

local function XYZ(h)
    if type(GetPosition) ~= "function" then return nil end
    local ok, p = pcall(GetPosition, h)
    if not ok or p == nil then return nil end
    local okf, x, y, z = pcall(Fields3, p)
    if okf and type(x) == "number" and type(z) == "number" then return x, tonumber(y) or 0.0, z end
    return nil
end

local function GroundY(x, z, fallback)
    if type(GetTerrainHeightAndNormal) == "function" and type(SetVector) == "function" then
        local ok, h = pcall(GetTerrainHeightAndNormal, SetVector(x, 0.0, z))
        if ok and type(h) == "number" then return h end
    end
    return fallback
end

-- "person", "walker" or nil.
local function MoverKind(h)
    if type(IsPerson) == "function" then
        local ok, person = pcall(IsPerson, h)
        if ok and person then return "person" end
    end
    if type(GetClassLabel) == "function" then
        local ok, label = pcall(GetClassLabel, h)
        if ok and label == "walker" then return "walker" end
    end
    return nil
end

local function Fire(kind, x, y, z, scale)
    if not tinted[kind] then
        tinted[kind] = true
        if colour ~= nil then GroundFX.SetColour(kind, colour[1], colour[2], colour[3], colour[4]) end
    end
    GroundFX.Event(kind, { x = x, y = y, z = z }, scale)
    V.Stats.steps = V.Stats.steps + 1
end

-- One mover seen this scan: add its travel and fire the strides it covered.
local function Visit(h, kind, x, y, z, dt)
    local t = tracks[h]
    if t == nil then
        tracks[h] = { x = x, z = z, dist = 0.0, side = 1, seen = clock }
        return
    end
    t.seen = clock
    local dx, dz = x - t.x, z - t.z
    t.x, t.z = x, z
    local step = math.sqrt(dx * dx + dz * dz)
    local speed = nil
    if type(GetVelocity) == "function" then
        local ok, vel = pcall(GetVelocity, h)
        if ok and vel ~= nil then
            local okf, vx, _, vz = pcall(Fields3, vel)
            if okf and type(vx) == "number" and type(vz) == "number" then
                speed = math.sqrt(vx * vx + vz * vz)
            end
        end
    end
    if speed == nil then speed = step / math.max(dt, 1e-3) end
    if speed < V.MinSpeed or step <= 0.0 then
        t.dist = 0.0
        return
    end
    local ground = GroundY(x, z, y)
    if kind == "person" and (y - ground) > V.MaxAirborne then return end   -- no travel counted in the air
    t.dist = t.dist + step

    local stride = kind == "walker" and V.WalkerStride or V.PilotStride
    local offset = kind == "walker" and V.WalkerOffset or V.PilotOffset
    local fired = 0
    while t.dist >= stride do
        t.dist = t.dist - stride
        if fired >= V.MaxStepsScan then t.dist = 0.0 break end
        fired = fired + 1
        local ux, uz = dx / step, dz / step
        local fx = x + (-uz * offset * t.side)
        local fz = z + (ux * offset * t.side)
        t.side = -t.side
        local liquid = water(fx, fz, ground)
        if type(liquid) == "number" then
            local k = math.min(1.0, speed / V.FastSpeed)
            local scale = V.ScaleSlow + (V.ScaleFast - V.ScaleSlow) * k
            Fire(kind == "walker" and "wadestomp" or "wadestep", fx, liquid, fz, scale)
        end
    end
end

local function Scan(dt)
    local px, _, pz = nil, nil, nil
    local player = nil
    if type(GetPlayerHandle) == "function" then
        local ok, h = pcall(GetPlayerHandle)
        if ok and ValidHandle(h) then player = h end
    end
    if player ~= nil then px, _, pz = XYZ(player) end
    if px == nil then return end

    local range2 = V.Range * V.Range
    local function Consider(h)
        if not ValidHandle(h) then return end
        local x, y, z = XYZ(h)
        if x == nil then return end
        local dx, dz = x - px, z - pz
        if dx * dx + dz * dz > range2 then return end   -- range first: the class query is the dearer call
        local kind = MoverKind(h)
        if kind == nil then return end
        Visit(h, kind, x, y, z, dt)
    end

    local seen = {}
    if type(AllCraft) == "function" then
        local ok, iterator = pcall(AllCraft)
        if ok and type(iterator) == "function" then
            for h in iterator do
                seen[h] = true
                Consider(h)
            end
        end
    end
    if not seen[player] then Consider(player) end

    for h, t in pairs(tracks) do
        if t.seen ~= clock then tracks[h] = nil end   -- gone, out of range or no longer a mover
    end
end

function V.Init(options)
    if V.Initialized or V.Disabled then return end
    options = options or {}
    V.Initialized = true
    local ok, err = pcall(function()
        if options.enabled ~= nil then V.Enabled = options.enabled and true or false end
        if type(options.water) ~= "function" then error("Init needs a water resolver") end
        water = options.water
        colour = type(options.colour) == "table" and options.colour or nil
        local okFx, fx = pcall(require, "CRGroundFX")
        if not okFx or type(fx) ~= "table" then error("CRGroundFX unavailable") end
        GroundFX = fx
    end)
    if not ok then Fault("Init", err) end
end

function V.Update(dt)
    if V.Disabled or not V.Initialized or not V.Enabled then return end
    dt = tonumber(dt) or 0.0
    local ok, err = pcall(function()
        clock = clock + dt
        if clock >= nextScan then
            local elapsed = clock - lastScan
            lastScan = clock
            nextScan = clock + V.ScanInterval
            Scan(elapsed)
        end
        GroundFX.Update()
    end)
    if not ok then Fault("Update", err) end
end

function V.Stop()
    tracks = {}
    tinted = {}
    clock, nextScan, lastScan = 0.0, 0.0, 0.0
    V.Initialized = false
    V.Disabled = false
end

return V
