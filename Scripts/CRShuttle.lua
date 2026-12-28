-- Carrier shuttle: an NSDF carrier the player can walk around in hangs in the sky, and a dropship runs between a
-- landing pad under it and its hangar bay for as long as the mission lasts. Anyone standing or parked in the hold is
-- carried along. Single player only: nothing here is replicated. crtrn01 is the first user.
--
--   Shuttle.Begin(s, { pad = pos, over = pos })  builds the carrier with its bay over `over` and the ship on the pad
--   Shuttle.Update(s)                            every frame, with the state table the mission saves
--   Shuttle.OnLoad()                             from Load(); the next Update rebuilds the ship where it was
--   s.blockedAt                                  since when a parked craft on the ramp keeps the player waiting
--   Shuttle.Away(s)                              true while the player is aboard in flight or on the carrier
--
-- The ship is CRDropIn's avdrop set. Floor collision is snapshotted when an object is added, so a landed ship is
-- always a new object, and riders are pinned to the moving hull with SetTransform. avdropo opens its ramp once when it
-- is built, avdropx folds it once, and avdropc flies with it shut, so swapping them in turn never shows a jump. In
-- flight avdropt then swings the engine pods aft and tucks the legs, and avdroph brings both back for the landing.
local Drop = require("CRDropIn")
local fxOk, FX = pcall(require, "CRDropFX")      -- jets, glow, dust and engine light, as in the campaign drops
if not fxOk then FX = nil end
local Shuttle = {}

Shuttle.BAY, Shuttle.HULL = "ncarbay", "ncarhul"
Shuttle.DECK_UP = 200.0        -- hangar deck over the pad; the keel is 65 m lower
Shuttle.BAY_BACK = 52.5        -- the bay's middle is this far behind the carrier's origin
Shuttle.SIDE, Shuttle.AFT, Shuttle.FORE = 125.0, 190.0, 870.0      -- the hull from its origin, with a margin
Shuttle.PAD_WAIT, Shuttle.DECK_WAIT = 30.0, 12.0                   -- s an empty ship stands
Shuttle.PAD_NEAR = 120.0       -- it stays on the pad while the player is this close
Shuttle.BOARD_HOLD = 3.0       -- s the player must be in the hold before the ramp closes
Shuttle.HEAR_NEAR, Shuttle.HEAR_FAR = 60.0, 350.0               -- full volume to here, silent from there
Shuttle.CRUISE, Shuttle.HOVER = "avdropt", "avdroph"
Shuttle.PODS = { up = { 12.0, 21.0 }, down = { 4.0, 41.0 } }     -- s after lift-off the pods swing aft, and back
Shuttle.LIFT = 5.0             -- it leaves and enters the bay this high over the deck

-- Up: straight up beside the hull, then forward through the port bay door.
Shuttle.UP_T = 28.0
-- Down: out of the starboard door, round the stern, back to the pad from behind.
Shuttle.OUT, Shuttle.TURN, Shuttle.BEHIND = 150.0, 130.0, 170.0
Shuttle.CRUISE_T, Shuttle.GAIN_T, Shuttle.SLOW_T = 45.0, 6.0, 9.0
Shuttle.DOWN_LEAVE, Shuttle.DOWN_SETTLE, Shuttle.FLARE = 3.0, 4.0, 14.0
Shuttle.DOWN_T = Shuttle.DOWN_LEAVE + Shuttle.CRUISE_T + Shuttle.DOWN_SETTLE

local abs, max, min, sqrt, pi, sin, cos = math.abs, math.max, math.min, math.sqrt, math.pi, math.sin, math.cos
local loaded = false

local function V(x, y, z) return SetVector(x, y, z) end
local function valid(h) return h ~= nil and IsValid(h) end
local function ease(a, b, t)
    local u = max(0.0, min(1.0, (t - a) / (b - a)))
    return u * u * (3.0 - 2.0 * u)
end

-- Pure ---------------------------------------------------------------------------------------------------------------

function Shuttle.FlightTime(way) return way == "up" and Shuttle.UP_T or Shuttle.DOWN_T end

function Shuttle.HullAt(way, t)
    local swing = Shuttle.PODS[way]
    return t < swing[1] and Drop.FLYING or t < swing[2] and Shuttle.CRUISE or Shuttle.HOVER
end

-- Ship origin and heading t seconds after lift-off, for a pad at x, y, z and a bay middle at bx, z.
function Shuttle.Pose(s, way, t)
    local deck = s.y + Shuttle.DECK_UP
    if way == "up" then
        local y = s.y + (Shuttle.DECK_UP + Shuttle.LIFT) * ease(0.0, 16.0, t) - Shuttle.LIFT * ease(24.0, Shuttle.UP_T, t)
        return s.x + (s.bx - s.x) * ease(13.0, 25.0, t), y, s.z, 1.0, 0.0
    end
    local r = Shuttle.TURN
    local west = s.x - Shuttle.BEHIND
    local leg = s.bx + Shuttle.OUT - west
    local total = Shuttle.OUT + pi * r + leg + pi * r + Shuttle.BEHIND
    -- Even speed-up and slow-down with a steady cruise between them.
    local c, a, b, T = t - Shuttle.DOWN_LEAVE, Shuttle.GAIN_T, Shuttle.SLOW_T, Shuttle.CRUISE_T
    local v = total / (T - (a + b) / 2)
    local d
    if c <= 0 then d = 0
    elseif c < a then d = v * c * c / (2 * a)
    elseif c < T - b then d = v * (c - a / 2)
    elseif c < T then d = total - v * (T - c) * (T - c) / (2 * b)
    else d = total end
    local y = deck + Shuttle.LIFT * ease(0.0, Shuttle.DOWN_LEAVE, t)
        - (Shuttle.DECK_UP + Shuttle.LIFT - Shuttle.FLARE) * ease(Shuttle.OUT, total, d)
        - Shuttle.FLARE * ease(Shuttle.DOWN_LEAVE + T, Shuttle.DOWN_T, t)
    if d < Shuttle.OUT then return s.bx + d, y, s.z, 1.0, 0.0 end
    d = d - Shuttle.OUT
    if d < pi * r then
        local q = d / r
        return s.bx + Shuttle.OUT + r * sin(q), y, s.z - r + r * cos(q), cos(q), -sin(q)
    end
    d = d - pi * r
    if d < leg then return s.bx + Shuttle.OUT - d, y, s.z - 2 * r, -1.0, 0.0 end
    d = d - leg
    if d < pi * r then
        local q = d / r
        return west - r * sin(q), y, s.z - r - r * cos(q), -cos(q), sin(q)
    end
    return west + d - pi * r, y, s.z, 1.0, 0.0
end

-- A world position in the ship's frame: metres toward the ramp, sideways, and over the ground under the hull.
local function inShip(s, p)
    local dx, dz = p.x - s.px, p.z - s.pz
    return -(dx * s.hx + dz * s.hz), dx * s.hz - dz * s.hx, p.y - s.py
end

local function inHold(s, h, slack)
    local along, lat, up = inShip(s, GetPosition(h))
    return along >= -40.0 and along <= Drop.HINGE + (slack or 0.0) and abs(lat) <= 13.0
        and up >= Drop.FLOOR - 2.0 and up <= 15.0
end

-- On the ramp, or close enough around it to be hit when it folds.
local function onRamp(s, h)
    local along, lat, up = inShip(s, GetPosition(h))
    return along > Drop.HINGE and along < Drop.LIP + 6.0 and abs(lat) < 22.0 and up > -3.0 and up < 15.0
end

function Shuttle.OnCarrier(s, h)
    if not valid(h) then return false end
    local p = GetPosition(h)
    local w = p.z - s.cz
    return p.y > s.y + Shuttle.DECK_UP - 6.0 and abs(p.x - s.bx) < Shuttle.SIDE and w > -Shuttle.AFT and w < Shuttle.FORE
end

function Shuttle.Away(s) return s.phase ~= nil and (s.carried == true or s.visiting == true) end

-- Ship ---------------------------------------------------------------------------------------------------------------

local function hullMatrix(s) return BuildDirectionalMatrix(V(s.px, s.py, s.pz), V(s.hx, 0, s.hz)) end

local function pose(s, way, t) s.px, s.py, s.pz, s.hx, s.hz = Shuttle.Pose(s, way, t) end

local function swap(s, odf)
    if valid(s.ship) then RemoveObject(s.ship) end
    local m = hullMatrix(s)
    s.ship, s.odf = BuildObject(odf, 0, m), odf
    if valid(s.ship) then SetTransform(s.ship, m) end      -- a build is put on the ground; the deck is not ground
end

-- The engine drops a one-shot attached to an object over 150 m away, so cues play unattached, fainter with distance.
function Shuttle.Volume(d)
    return math.floor(100.0 * max(0.0, min(1.0, (Shuttle.HEAR_FAR - d) / (Shuttle.HEAR_FAR - Shuttle.HEAR_NEAR))) + 0.5)
end

local function sound(s, name)
    local p = GetPosition(GetPlayerHandle())
    local volume = Shuttle.Volume(sqrt((p.x - s.px) ^ 2 + (p.y - s.py) ^ 2 + (p.z - s.pz) ^ 2))
    if volume > 0 then pcall(StartSound, Drop.SOUNDS[name], nil, 60, false, volume) end
end

-- Presentation only: an effects error must never stop the ship.
local function effects(s)
    if not FX then return end
    pcall(FX.Reset)
    pcall(FX.SetFloor, function(x, y, z)
        local deck, w = s.y + Shuttle.DECK_UP, z - s.cz
        if y > deck - 3.0 and abs(x - s.bx) < Shuttle.SIDE and w > -Shuttle.AFT and w < Shuttle.FORE then return deck end
    end)
    pcall(FX.Watch)
end

local function land(s, at)
    s.at, s.phase, s.t0, s.boardedAt = at, "open", GetTime(), nil
    pose(s, at == "pad" and "up" or "down", 0.0)
    swap(s, Drop.LANDED)
    sound(s, "door")
end

local function buildCarrier(s)
    local m = BuildDirectionalMatrix(V(s.bx, s.y + Shuttle.DECK_UP, s.cz), V(0, 0, 1))
    s.carrier = {}
    for i, odf in ipairs({ Shuttle.BAY, Shuttle.HULL }) do
        local h = BuildObject(odf, 0, m)
        SetTransform(h, m)
        s.carrier[i] = h
    end
end

function Shuttle.Begin(s, spec)
    s.x, s.z, s.bx = spec.pad.x, spec.pad.z, spec.over.x
    s.y = GetTerrainHeightAndNormal(V(s.x, 0, s.z))
    s.cz = s.z + Shuttle.BAY_BACK
    s.riders = {}
    buildCarrier(s)
    land(s, "pad")
    effects(s)
end

-- Riders -------------------------------------------------------------------------------------------------------------

local function pickUp(s)
    s.riders = {}
    local player = GetPlayerHandle()
    for h in ObjectsInRange(60.0, V(s.px, s.py, s.pz)) do
        if (IsCraft(h) or IsPerson(h)) and inHold(s, h, 4.0) then
            local along, lat, up = inShip(s, GetPosition(h))
            s.riders[#s.riders + 1] = { h = h, along = along, lat = lat, up = up, health = GetCurHealth(h) }
            if h == player then s.carried = true end
        end
    end
end

-- Hold every rider in its place. Only the ship's own turn is added to where a rider faces, so looking around works.
local function carry(s, ohx, ohz)
    local c, k = ohx * s.hx + ohz * s.hz, ohx * s.hz - ohz * s.hx
    for i = #s.riders, 1, -1 do
        local r = s.riders[i]
        if not valid(r.h) then
            -- Climbing in or out in flight swaps the player's object: carry the new one from the same place.
            table.remove(s.riders, i)
        else
            local f = GetFront(r.h)
            local fx, fz = f.x * c - f.z * k, f.x * k + f.z * c
            if fx * fx + fz * fz < 0.01 then fx, fz = s.hx, s.hz end
            local x = s.px - s.hx * r.along + s.hz * r.lat
            local z = s.pz - s.hz * r.along - s.hx * r.lat
            SetTransform(r.h, BuildDirectionalMatrix(V(x, s.py + r.up, z), V(fx, 0, fz)))
            SetVelocity(r.h, V(0, 0, 0))
            if r.health and GetCurHealth(r.h) < r.health then SetCurHealth(r.h, r.health) end
        end
    end
    if s.carried then
        local player = GetPlayerHandle()
        for _, r in ipairs(s.riders) do if r.h == player then return end end
        local along, lat = inShip(s, GetPosition(player))
        s.riders[#s.riders + 1] = { h = player, along = max(-34.0, min(20.0, along)), lat = max(-11.0, min(11.0, lat)),
            up = Drop.HOLD_UP, health = GetCurHealth(player) }
    end
end

local function putOnPad(s, h, side)
    local x, z = s.x - 62.0, s.z + (side or 0.0)
    SetTransform(h, BuildDirectionalMatrix(V(x, GetTerrainHeightAndNormal(V(x, 0, z)) + 2.0, z), V(1, 0, 0)))
    SetVelocity(h, V(0, 0, 0))
end

-- A craft the player left up there would be lost to the mission.
function Shuttle.FetchDown(s, h)
    if Shuttle.OnCarrier(s, h) then putOnPad(s, h, 18.0) end
end

-- Whoever stands where the ship comes down would end up inside its hull.
local function clearBelow(s)
    local caught = {}
    for h in ObjectsInRange(60.0, V(s.px, s.py, s.pz)) do
        local along, lat, up = inShip(s, GetPosition(h))
        if (IsCraft(h) or IsPerson(h)) and along > -45.0 and along < Drop.LIP + 6.0 and abs(lat) < 25.0
            and up > -15.0 and up < 12.0 then
            local rider = false
            for _, r in ipairs(s.riders) do rider = rider or r.h == h end
            if not rider then caught[#caught + 1] = h end
        end
    end
    for i, h in ipairs(caught) do putOnPad(s, h, 18.0 * (i - 1)) end
end

-- Every frame --------------------------------------------------------------------------------------------------------

local function leave(s)
    s.phase, s.t0 = "shut", GetTime()
    swap(s, Drop.CLOSING)
    sound(s, "door")
end

local function waiting(s, now)
    local player = GetPlayerHandle()
    local age = now - s.t0
    if s.carried or #s.riders > 0 then
        if age < Drop.OPEN_T then return carry(s, s.hx, s.hz) end
        if s.carried and s.at == "deck" then s.visiting = true end
        s.riders, s.carried = {}, false
    end
    for h in ObjectsInRange(60.0, V(s.px, s.py, s.pz)) do
        if (IsCraft(h) or IsPerson(h)) and onRamp(s, h) then
            s.boardedAt = nil
            s.blockedAt = h ~= player and inHold(s, player) and (s.blockedAt or now) or nil
            return
        end
    end
    s.blockedAt = nil
    if inHold(s, player) then
        -- Whoever just rode here is not taken straight back: they have to step out first, or stay a while.
        s.boardedAt = s.boardedAt or now
        if now - s.boardedAt >= (s.stepped and Shuttle.BOARD_HOLD or Shuttle.PAD_WAIT) then leave(s) end
        return
    end
    s.boardedAt, s.stepped = nil, true
    local p = GetPosition(player)
    local near = sqrt((p.x - s.x) ^ 2 + (p.z - s.z) ^ 2) < Shuttle.PAD_NEAR and p.y < s.y + 60.0
    if s.at == "pad" then
        if not near and age > Shuttle.PAD_WAIT then leave(s) end
    elseif not s.visiting and age > (near and Drop.OPEN_T or Shuttle.DECK_WAIT) then
        leave(s)
    end
end

local function flying(s, now)
    local way = s.at == "pad" and "up" or "down"
    local t, T = now - s.t0, Shuttle.FlightTime(way)
    local ohx, ohz = s.hx, s.hz
    if t >= T - 3.0 then clearBelow(s) end
    if t >= T then
        land(s, way == "up" and "deck" or "pad")
        s.stepped = not s.carried
        return carry(s, ohx, ohz)
    end
    pose(s, way, t)
    local hull = Shuttle.HullAt(way, t)
    if s.odf ~= hull then swap(s, hull)
    else SetTransform(s.ship, hullMatrix(s)) end
    if way == "down" and not s.humming and t >= T - Drop.DESCEND_LEN then
        s.humming = true
        sound(s, "descend")
    end
    carry(s, ohx, ohz)
end

local function recover(s)
    local doomed = {}
    for h in AllObjects() do
        for _, odf in ipairs({ Drop.FLYING, Drop.LANDED, Drop.CLOSING, Shuttle.CRUISE, Shuttle.HOVER }) do
            if IsOdf(h, odf) then doomed[#doomed + 1] = h end
        end
    end
    for _, h in ipairs(doomed) do RemoveObject(h) end
    s.ship = nil
    swap(s, s.odf)
    effects(s)
end

function Shuttle.OnLoad() loaded = true end

function Shuttle.Update(s)
    if not s.phase then return end
    if loaded then
        loaded = false
        recover(s)
    end
    local now, player = GetTime(), GetPlayerHandle()
    if not valid(s.ship) then swap(s, s.odf) end
    for _, h in ipairs(s.carrier) do
        if valid(h) then SetCurHealth(h, GetMaxHealth(h)) end
    end
    SetCurHealth(s.ship, GetMaxHealth(s.ship))

    if not s.carried then
        if Shuttle.OnCarrier(s, player) then
            s.visiting = true
        elseif s.visiting then
            -- Over the side: back to the pad in one piece.
            s.visiting = false
            putOnPad(s, player)
        end
    end

    if s.phase == "open" then waiting(s, now)
    elseif s.phase == "shut" then
        if now - s.t0 >= Drop.CLOSE_T then
            pickUp(s)
            if s.carried then s.visiting = false end
            s.phase, s.t0, s.humming = "fly", now, false
            swap(s, Drop.FLYING)
            sound(s, "leave")
        end
    elseif s.phase == "fly" then flying(s, now) end
    if FX then pcall(FX.Update) end      -- after the move, so the jets sit on this frame's hull
end

return Shuttle
