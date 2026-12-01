-- Dropship extraction: the mirror image of CRDropIn. A dropship flies in beside the humans, lands and opens its ramp;
-- when every living human is inside the hold the ramp closes and the mission ends. No lift-off.
-- Mission-agnostic; misn09 is the first user. CRDropIn's pure choreography (sites, flight offsets, ODF set, timings and
-- sound files) is reused, and CRDropIn itself is not touched.
--
-- Only the LEADER (or the offline player) builds and moves the hull: X.Update does nothing elsewhere. Every peer plays
-- the one-shot sounds from what it SEES (X.Observe finds the replicated hull by ODF): descend when the flying hull
-- appears, door when the landed (ramp open) and the closing (avdropx) hulls appear.
-- State is the table `s` the mission saves. Hull handles are not trusted across a load: X.OnLoad marks a recovery that
-- removes every dropship by ODF and rebuilds the phase directly (ship landed and open; a closing ship just ends).
--
-- api (X.Configure): forEachHuman(fn(h)) every human's current object (craft, or the pilot once ejected),
-- mark(h) the board-here beacon, objective(color) "white" while boarding, "green" once everyone is in,
-- finish() the mission's result call, isLeader() (default true), isNetwork() (default false), log(line).
local Drop = require("CRDropIn")
local X = {}

-- Hold box, in the ship frame (Drop.At's axes: `along` toward the ramp, `lat` sideways, height over the landing spot).
-- along: from the last cargo row (-34) less a 6 m margin (one tank length) to the ramp hinge, so the ramp is outside it;
-- lat: the cargo lanes sit at +-7 m, 11 m takes a hovertank's width on a lane in the 35 m wide hold;
-- height: the hold floor (4.5 m) less 2 m (a craft sags on its suspension) to 15 m (under the 16 m hold roof).
X.HOLD_ALONG_MIN = Drop.ROWS[#Drop.ROWS] - 6.0
X.HOLD_ALONG_MAX = Drop.HINGE
X.HOLD_LAT = 11.0
X.HOLD_Y_MIN = Drop.FLOOR - 2.0
X.HOLD_Y_MAX = 15.0
X.BOARD_HOLD = 1.0      -- s everyone must stay inside before the ramp closes (a craft sweeping through does not count)
X.CLOSE_SETTLE = 1.0    -- s after the ramp is shut before the mission is ended
X.OPEN_TIMEOUT = 120.0  -- s the ramp waits for everyone; then it closes on whoever is aboard (or if nobody is alive)
X.SITE_CLEAR_R = 45.0   -- a landing site is vetoed when a building or craft stands this close (CRDropIn's value)
X.SCAN_T = 0.5          -- s between a peer's looks for the replicated hull (AllObjects)

local api = {}
local sqrt, max, min, abs = math.sqrt, math.max, math.min, math.abs

local function V(x, y, z) return SetVector(x, y, z) end
local function alive(h) return h ~= nil and IsValid(h) end
local function log(fmt, ...) if api.log then api.log(string.format("[CRExtract] " .. fmt, ...)) end end
local function leading() return api.isLeader == nil or api.isLeader() == true end
local function network() return api.isNetwork ~= nil and api.isNetwork() == true end
local function ground(x, z)
    local ok, h = pcall(GetTerrainHeightAndNormal, V(x, 0, z))
    return ok and type(h) == "number" and h or 0
end

function X.Configure(options) api = options or {} end

-- Pure ---------------------------------------------------------------------------------------------------------------

-- True when a world position is inside the hold of `ship` (a CRDropIn ship frame).
function X.Aboard(ship, x, y, z)
    local dx, dz = x - ship.x, z - ship.z
    local along = dx * ship.sx + dz * ship.sz
    local lat = dx * ship.lx + dz * ship.lz
    local up = y - ship.y
    return along >= X.HOLD_ALONG_MIN and along <= X.HOLD_ALONG_MAX and abs(lat) <= X.HOLD_LAT
        and up >= X.HOLD_Y_MIN and up <= X.HOLD_Y_MAX
end

-- Leader: are all living humans inside, and at least one of them?
local function allAboard(ship)
    local n, inside = 0, 0
    if api.forEachHuman then
        api.forEachHuman(function(h)
            if alive(h) and IsAlive(h) then
                n = n + 1
                local p = GetPosition(h)
                if X.Aboard(ship, p.x, p.y, p.z) then inside = inside + 1 end
            end
        end)
    end
    return n > 0 and inside == n, n, inside
end

-- Hull ---------------------------------------------------------------------------------------------------------------

-- The stern ramp faces the humans, the bow points away (Drop.Profile(ship).face = -1).
local function hullMatrix(ship, up, back)
    local face = Drop.Profile(ship).face
    return BuildDirectionalMatrix(V(ship.x + ship.sx * back, ship.y + up, ship.z + ship.sz * back),
        V(face * ship.sx, 0, face * ship.sz))
end

local function remove(h) if alive(h) then pcall(RemoveObject, h) end end

local function swap(s, odf, m, team)
    remove(s.hull)
    s.hull, s.odf = BuildObject(odf, team or 1, m), odf
    return alive(s.hull)
end

local function keepWhole(h)
    if alive(h) and type(SetCurHealth) == "function" and type(GetMaxHealth) == "function" then
        pcall(SetCurHealth, h, GetMaxHealth(h))
    end
end

local function removeAllShips()
    if type(AllObjects) ~= "function" then return end
    local prof = Drop.Profile()
    local doomed = {}
    for h in AllObjects() do
        if IsOdf(h, prof.flying) or IsOdf(h, prof.landed) or IsOdf(h, prof.closing) then doomed[#doomed + 1] = h end
    end
    for _, h in ipairs(doomed) do remove(h) end
end

local function touchDown(s)
    local prof = Drop.Profile(s.ship)
    if not swap(s, prof.landed, hullMatrix(s.ship, 0, 0), s.team) then return false end
    s.phase, s.openAt, s.boardedAt = "open", GetTime(), nil
    if api.mark then api.mark(s.hull) end
    if api.objective then api.objective("white") end
    log("landed odf=%s", tostring(s.odf))
    return true
end

local function finish(s)
    s.phase = "ended"
    log("ended")
    if api.finish then api.finish() end
end

-- Leader/offline: pick a site behind the anchor ({x, z}) and start the flight. Returns false when it could not start
-- (the mission then ends without it).
function X.Begin(s, spec)
    local prof = Drop.PROFILES[spec.profile or Drop.DEFAULT]
    local a = spec.anchor
    if not (prof and type(a) == "table" and type(a.x) == "number" and type(a.z) == "number") then return false end
    local blocked = nil
    if type(ObjectsInRange) == "function" then
        blocked = function(x, z)
            for h in ObjectsInRange(X.SITE_CLEAR_R, V(x, ground(x, z), z)) do
                if IsBuilding(h) or IsCraft(h) then return true end
            end
            return false
        end
    end
    local frames = Drop.Sites({ a }, ground, blocked, spec.lateral, prof)
    local ship = frames[1]
    ship.delay = 0
    s.ship, s.team, s.t0, s.phase = ship, spec.team or 1, GetTime(), "fly"
    local up, back = Drop.Offsets(ship, 0)
    -- Network games: the guests' copy of a ship the leader moves stays where it was built, so build it out of sight
    -- (CRDropIn's HIDE_UP) and let each guest fly its own (X.GuestFly).
    if not swap(s, prof.flying, hullMatrix(ship, network() and Drop.HIDE_UP or up, back), s.team) then
        s.phase = "ended"
        return false
    end
    if network() then pcall(SetTransform, s.hull, hullMatrix(ship, up, back)) end
    if api.announce then api.announce(ship) end
    log("flying in at %.0f, %.0f", ship.x, ship.z)
    return true
end

local function recover(s)
    s.recover = nil
    if not (s.ship and s.phase and s.phase ~= "ended") then return end
    removeAllShips()
    s.hull, s.odf = nil, nil
    if s.phase == "closing" then
        finish(s)   -- the ramp was already shut: nothing left to wait for
    elseif not touchDown(s) then
        finish(s)   -- no hull to board: do not strand the mission
    end
    log("recovered after load")
end

-- Leader/offline, every frame.
function X.Update(s)
    if type(s) ~= "table" or not s.phase or s.phase == "ended" or not leading() then return end
    if s.recover then recover(s); return end
    local now, prof = GetTime(), Drop.Profile(s.ship)
    if s.phase == "fly" then
        local t = now - s.t0
        if t < Drop.FLY_T then
            if alive(s.hull) then
                local up, back = Drop.Offsets(s.ship, t)
                pcall(SetTransform, s.hull, hullMatrix(s.ship, up, back))
            end
        elseif not touchDown(s) then
            finish(s)
        end
    elseif s.phase == "open" then
        if not alive(s.hull) then
            if not swap(s, prof.landed, hullMatrix(s.ship, 0, 0), s.team) then return end
            if api.mark then api.mark(s.hull) end
        end
        keepWhole(s.hull)
        local all, n, inside = allAboard(s.ship)
        -- A stuck or idle co-op player, or nobody left alive, must not strand the mission behind an open ramp.
        local late = now - (s.openAt or now) >= X.OPEN_TIMEOUT and (n == 0 or inside > 0)
        if all or late then
            s.boardedAt = s.boardedAt or now
            if late or now - s.boardedAt >= X.BOARD_HOLD then
                if swap(s, prof.closing, hullMatrix(s.ship, 0, 0), s.team) then
                    s.phase, s.closeAt = "closing", now
                    if api.objective then api.objective("green") end
                    log("closing")
                else
                    finish(s)
                end
            end
        else
            s.boardedAt = nil
        end
    elseif s.phase == "closing" then
        keepWhole(s.hull)
        if now - s.closeAt >= Drop.CLOSE_T + X.CLOSE_SETTLE then finish(s) end
    end
end

-- Guest flight (presentation only) -----------------------------------------------------------------------------------
-- The leader's SetTransform moves never reach guests, and a guest cannot move the leader's copy (measured live in
-- misn05). So the leader builds its flying hull out of sight (X.Begin) and announces the ship frame (api.announce);
-- each guest builds and flies its own local copy along the same plan, on its own clock from when the announcement
-- arrived, and removes it at touchdown. The landed and closing hulls are fresh BuildObjects, which replicate in place.
local guest = nil
X.HIDE_MIN = 100.0   -- metres over the ground: the leader's flying hull this high is its parked copy

-- The engine caps a new object's height (a HIDE_UP build replicates about 490 m over the ground, measured live), so a
-- guest still sees the leader's parked hull: it hides that entity (EXU). Once per handle.
local hidden = {}
local function hideParked(h)
    if hidden[h] or (guest and h == guest.h) then return end
    local p = GetPosition(h)
    if not p or p.y < ground(p.x, p.z) + X.HIDE_MIN then return end
    hidden[h] = true
    local exu = api.exu
    if exu and exu.SetEntityVisible then pcall(exu.SetEntityVisible, h, false) end
    log("guest: hid the leader's parked flying ship")
end

local function guestDrop()
    if guest then remove(guest.h) end
    guest = nil
end

function X.GuestFly(ship)
    if type(ship) == "table" and type(ship.x) == "number" then
        guestDrop()
        guest = { ship = ship, t0 = GetTime() }
    end
end

local function guestStep(now)
    local t = now - guest.t0
    if t >= Drop.FLY_T then guestDrop(); return end
    local up, back = Drop.Offsets(guest.ship, t)
    local m = hullMatrix(guest.ship, up, back)
    if not guest.built then
        guest.built = true   -- one try: a failed build is not retried every frame
        local ok, h = pcall(BuildObject, Drop.Profile(guest.ship).flying, 1, m)
        guest.h = ok and alive(h) and h or nil
        if not guest.h then log("guest: could not build the flying ship") end
    end
    if alive(guest.h) then pcall(SetTransform, guest.h, m) end
end

-- Sounds (every peer; presentation only) -----------------------------------------------------------------------------
local seen, pending, nextScan = {}, {}, 0

local function play(file, h)
    local d = nil
    local me = GetPlayerHandle()
    if alive(h) and alive(me) then
        local p, q = GetPosition(h), GetPosition(me)
        d = sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2)
    end
    if type(StartSound) == "function" then pcall(StartSound, file, nil, 60, false, Drop.CueVolume(d)) end
end

-- The leader passes its state (and only once the extraction has begun); a guest passes nil and always looks.
function X.Observe(s)
    if type(s) == "table" and s.phase == "ended" then return end
    local now = GetTime()
    if guest then guestStep(now) end
    for i = #pending, 1, -1 do
        if now >= pending[i].at then play(pending[i].file, pending[i].h); table.remove(pending, i) end
    end
    if now < nextScan or type(AllObjects) ~= "function" or type(IsOdf) ~= "function" then return end
    nextScan = now + X.SCAN_T
    local prof, files = Drop.Profile(), Drop.SOUNDS
    for h in AllObjects() do
        if guest and IsOdf(h, prof.flying) then hideParked(h) end
        if not seen.fly and IsOdf(h, prof.flying) then
            seen.fly = true
            if guest and alive(guest.h) then h = guest.h end   -- a guest hears its own copy, not the hidden one
            pending[#pending + 1] = { at = now + max(0, Drop.FLY_T - Drop.DESCEND_LEN), file = files.descend, h = h }
        elseif not seen.open and IsOdf(h, prof.landed) then
            seen.open = true
            play(files.door, h)
        elseif not seen.close and IsOdf(h, prof.closing) then
            seen.close = true
            play(files.door, h)
        end
    end
end

-- A mission result: Observe stops with the mission's Update, so a guest's copy still flying in goes now.
function X.StopGuest() guestDrop() end

-- A load: the hull handle cannot be trusted and nothing fired before it is owed again.
function X.OnLoad(s)
    guestDrop()
    seen, pending, nextScan, hidden = {}, {}, 0, {}
    if type(s) == "table" and s.phase and s.phase ~= "ended" then s.recover = true end
end

return X
