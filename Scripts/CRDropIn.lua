-- Dropship insertion: dropships fly in, land, open their ramps, let their cargo out and lift off.
-- Mission-agnostic and co-op safe; misn04's opening (NSDF avdrop) was the first user, misns1's (CCA svdrop) the second.
-- The ship is a profile (Drop.PROFILES: ODFs and deck geometry): "avdrop" (default), "svdrop", "cvdrop" (a BOW ramp), "bvdrop".
--
-- The mission (the leader) passes the anchors and the cargo: Drop.Begin(state, spec). The plan goes out as numbers
-- on the mission's ordered event stream (DropShip per ship, DropCrew per human, then DropGo) through api.present,
-- which must also apply the event locally. Every pose before the release is a pure function of the plan and the
-- seconds since DropGo (each peer starts its clock when it applies DropGo), so no pose is ever sent:
--   * the LEADER builds and moves the ship objects and the AI cargo it owns, drives that cargo out, lifts the ships;
--   * EVERY peer pins its OWN craft (GetPlayerHandle on that machine) in its hold slot until the release time.
-- Offline the leader is the only peer, so the same code path plays; the EXU control mask locks the player until the
-- release. In network games each peer masks its own player too; if an older exu.dll refuses, pinning every frame
-- (plus a health top-up) is the hold.
--
-- Technique and measured numbers come from CR04Drop (misn04's single-player prototype) and its avdtest fixture:
--   * Ship art is a <ship>c/o/x SDF set (Drop.PROFILES): avdropc (ramps shut) flies in; avdropo (its ANIM index 0
--     swings the ramps open once, when the object is created) is swapped in at touchdown; avdropx (same model, ANIM 0
--     runs open -> shut) is swapped in before lift-off, so the ramps fold up and the ship flies out.
--   * Floor collision is snapshotted when a building is added, so a landed ship must be a NEW object.
--   * Units cannot path into the ship's footprint, so cargo is pinned with SetTransform while carried and pushed
--     down the ramp lanes with SetVelocity once released.
-- Numbers marked "CR guess" are inferences that need a live tune; the rest are CR04Drop's measured ones.
--
-- Sound (BZ2's own dropship set, Assets/Sounds/crd*.wav): the engine loop is not Lua, it is `soundAmbient` on
-- every <ship>c/o/x ODF. The one-shots (descend, door open, door close, take-off roar) are fired by EVERY peer from
-- its own clock and sit on the ship (they follow it); each fires at most once per drop (s.sfx, reset by DropGo).
local Drop = {}

Drop.FLYING, Drop.LANDED, Drop.CLOSING, Drop.POD = "avdropc", "avdropo", "avdropx", "apcamr"
-- DropGo carries one number: the leader's GetTime() at send (optional for a sender that omits it).
-- The mission's event stream must accept exactly these ops (and route them to Drop.Apply).
Drop.OPS = { DropShip = true, DropCrew = true, DropGo = true }

Drop.FLY_T = 16.0          -- s from START_UP to touchdown
Drop.START_UP, Drop.START_BACK = 320.0, 260.0
Drop.OPEN_T = 2.6          -- ANIM index 0 is 30 frames at 15 fps; the lips are down by 2.0 s
Drop.CLOSE_T = 2.4         -- avdropx folds the ramps in the same 2.0 s, then the ship lifts
Drop.HOLD_UP = 6.0         -- carried units ride 1.5 m over the 4.5 m hold floor
Drop.FLOOR = 4.5           -- hold floor over the ground under the hull
Drop.HINGE = 24.0          -- ramp hinge, metres behind the hull centre
Drop.LIP = 40.3            -- ramp lip, metres behind the hull centre (avdtest drive)
Drop.RAMP_SLOPE = 0.2925   -- the 16.3 deg ramp: metres down per metre out
Drop.SPEED = 7.0           -- m/s the AI cargo is pushed down its lane
Drop.LIFT_AFTER = 6.0      -- a ship may leave this long after release, once nobody is within CLEAR_R
Drop.CLEAR_R = 45.0        -- past the ramp lips (40.3 m); stock spots sit 55-75 m out
Drop.SHIP_GAP = 12.0       -- with two anchors each ship moves this far out sideways (77 m wide hulls)
Drop.LIFT_ACCEL = 1.5      -- up = LIFT_ACCEL * a^2 metres, a seconds after lift-off
Drop.LIFT_BACK = -0.6      -- back = LIFT_BACK * a^2 metres (the ship noses forward as it climbs)
Drop.LIFT_GONE = 500.0     -- the climbing ship is removed this high
-- Network games: a leader's builds reach every guest but its later SetTransform moves do not, so the leader builds a
-- ship it will move this high over the landing spot (out of sight) and each guest flies its own local copy.
Drop.HIDE_UP = 2000.0
Drop.GUEST_LIFT_WAIT = 1.0 -- s past CLOSE_T a guest lifts its own copy even if the leader's closing ship is still there
Drop.CAMERA_OUT = 150.0    -- the camera pod stands this far out from the ships, past the ramps
Drop.CAMERA_UP = 1800      -- CameraObject offset over the pod (cm)
Drop.DRIVE_MAX = 40.0      -- s after release an AI unit still pushing down its lane is handed back      CR guess
-- A ship delay that has it landed with its ramps down at DropGo: the drop releases at once and the ship only
-- closes and leaves (no descent, no door-open cue).  Set after FLY_T and OPEN_T above.
Drop.PARKED = -(Drop.FLY_T + Drop.OPEN_T)
Drop.MAX_SHIPS = 2
Drop.AIM_POD_T = 1.0       -- s the camera looks at the pod after the focus hull is swapped
Drop.MAX_LATE = 5.0        -- s a guest's DropGo delay is trusted up to (peers share no clock)
-- Sound files (all BZ2 dropship sounds, see Docs/FOLIAGE_ART_CREDITS.md). idle is played by the ODFs' soundAmbient, not by Lua.
Drop.SOUNDS = { idle = "crdidle.wav", descend = "crddesc.wav", door = "crddoor.wav",
    leave = "crdleav.wav" }
Drop.DESCEND_LEN = 12.28   -- s, crddesc.wav: it starts so that it ends at touchdown (FLY_T 16 leaves 3.7 s of idle first)
Drop.SOUND_SCAN_T = 0.25   -- s between a guest's looks for the replicated ship (AllObjects)
Drop.SOUND_SNAP = 30.0     -- m a replicated ship may be from where the plan puts it (under half the closest
                           -- ship spacing, svdrop ~66 m, so a guest never takes its neighbour's hull)
-- Hold lanes. The hold is 35 m wide; each side lane takes 6 tanks nose to tail. Row 1 is CR04Drop's measured
-- player/wingman spot (6 m back, 7 m out); the further rows are 8 m apart.                         CR guess (rows 2-6)
Drop.LANES = { -7, 7 }
Drop.ROWS = { 6, -2, -10, -18, -26, -34 }
Drop.EXIT = 52.0           -- along the lane, where a load puts a still-carried unit down (past the lip)  CR guess
Drop.PATH = { 12, 24, 32, 40.5, 48 }   -- AI lane legs (metres along), then the unit's own spot

-- Ship profiles. The module constants above are avdrop's; "along" is metres from the hull origin toward the ramp exit
-- (Drop.At's axis), so a profile only says where its ramp is. Numbers come from the dropship build scripts and their
-- reports (Tools/Dropships/build_svdrop.py, build_cvdrop.py, Local/dropships/out/<ship>_report.json):
--   hinge   ramp.hinge (svdrop y 39.1; cvdrop y -16.0, exit side flipped); floor = hold.floor_z 4.5 for all three
--   slope   tan(ramp.slope_deg = 16.33 deg) = 0.2931 (4.5 m of floor height over a 16 m ramp)
--   lip     hinge + 16 m * cos(16.33 deg) = hinge + 15.36, plus the 0.94 m avdrop's measured lip sits past that
--   width   overall.W (avdrop 77.4, svdrop 56.8, cvdrop 73.2); gap scales Drop.SHIP_GAP by it
--   face    which way the bow points relative to the exit direction: the ramp is at the stern (-1) or the bow (+1)
-- Derived like avdrop's (hinge 24, lip 40.3): exit = lip + 11.7, clearR = lip + 4.7, path = hinge-12, hinge, hinge+8,
-- lip+0.2, lip+7.7, dist = lip+14.7 and +10 m steps. CR guess (live tune): holdUp for svdrop (the packed svrecy is 14.64 m
-- tall under a 16 m hold: 0.7 m over the floor keeps it under the roof), every cargo slot, and the scan extents.
-- The hulls, each built in its turn: flying (the descent; avdropa keeps its engine pods aft for 7 s and then swings them
-- upright), landed (ramps swing open), closing (ramps fold shut), climbing (from lift-off; avdropt swings the pods aft).
-- A clip plays when its object is built, so the climb never reuses the closing hull: its ramps would open again.
Drop.DEFAULT = "avdrop"
Drop.PROFILE_ORDER = { "avdrop", "svdrop", "cvdrop", "bvdrop" }   -- a profile's wire id is its index; avdrop is never sent
Drop.PROFILES = {
    avdrop = {
        name = "avdrop", flying = "avdropa", landed = Drop.LANDED, closing = Drop.CLOSING, climbing = "avdropt",
        hinge = Drop.HINGE, lip = Drop.LIP, floor = Drop.FLOOR, slope = Drop.RAMP_SLOPE, holdUp = Drop.HOLD_UP,
        exit = Drop.EXIT, clearR = Drop.CLEAR_R, path = Drop.PATH, rows = Drop.ROWS, lanes = Drop.LANES,
        face = -1, width = 77.4, gap = Drop.SHIP_GAP, dist = { 55, 65, 75 }, scan = { along = 40, lat = 18 },
    },
    -- CCA Hind heavy-lifter: stern ramp plus two clamshell doors; hold 32 W x 77 L (y -38 to 39), packed svrecy 28.95 x
    -- 54.46 x 14.64. The recycler sits at the ramp end (rear face on the closed ramp's inner face, y 37.9, centre
    -- 37.9 - 27.23 = 10.6) so it drives out first; two rows of two tanks (8.56 x 8.39, x +-5.5) sit forward of it.
    svdrop = {
        name = "svdrop", flying = "svdropc", landed = "svdropo", closing = "svdropx", climbing = "svdropc",
        hinge = 39.1, lip = 55.4, floor = 4.5, slope = 0.2931, holdUp = 5.2,
        exit = 67.1, clearR = 60.1, path = { 27.1, 39.1, 47.1, 55.6, 63.1 }, rows = { -22.3, -31.7 }, lanes = { -5.5, 5.5 },
        face = -1, width = 56.8, dist = { 70, 80, 90 }, scan = { along = 50, lat = 27 },
        slots = { recycler = { along = 10.6, lat = 0 } },
    },
    -- CRA Wedge rocket-lander: BOW ramp (the 45 degree chin glacis), hold 36 W; hinge at y -16.0, so the exit is the bow.
    -- Packed cvrecy 13.73 x 16.26 x 8.34 centred 5.17 m toward the ramp; four cvtnk (7.73 x 8.63, x +-4.4, +-13.1) abreast
    -- 8.77 m deeper. The two outer lanes come first so a crew of one or two is never behind the recycler.
    cvdrop = {
        name = "cvdrop", flying = "cvdropc", landed = "cvdropo", closing = "cvdropx", climbing = "cvdropc",
        hinge = 16.0, lip = 32.3, floor = 4.5, slope = 0.2931, holdUp = 6.0,
        exit = 44.0, clearR = 37.0, path = { 4.0, 16.0, 24.0, 32.5, 40.0 }, rows = { -8.77 }, lanes = { 13.1, -13.1, 4.4, -4.4 },
        face = 1, width = 73.2, dist = { 47, 57, 67 }, scan = { along = 40, lat = 36 },
        slots = { recycler = { along = 5.17, lat = 0 } },
    },
}
-- Black Dog bvdrop: avdrop's model, rig and animations retextured (bdrv), so every number is avdrop's.
do
    local b = {}
    for k, v in pairs(Drop.PROFILES.avdrop) do b[k] = v end
    b.name, b.flying, b.landed, b.closing, b.climbing = "bvdrop", "bvdropa", "bvdropo", "bvdropx", "bvdropt"
    Drop.PROFILES.bvdrop = b
end
for _, p in pairs(Drop.PROFILES) do p.gap = p.gap or Drop.SHIP_GAP * p.width / Drop.PROFILES.avdrop.width end

-- The wire id of a profile name.
function Drop.IdOf(name)
    for id, n in ipairs(Drop.PROFILE_ORDER) do if n == name then return id end end
end

-- True for a hull that a guest flies its own copy of. The "c" hulls flew before the pods could swing: an older save may hold one.
function Drop.IsMoving(h, prof)
    return IsOdf(h, prof.flying) or IsOdf(h, prof.closing) or IsOdf(h, prof.climbing)
        or IsOdf(h, prof.name .. "c")
end

-- The profile of a ship frame (or of nothing: avdrop).
function Drop.Profile(ship)
    return Drop.PROFILES[ship and ship.prof or Drop.DEFAULT] or Drop.PROFILES[Drop.DEFAULT]
end

local sqrt, max, min, floor = math.sqrt, math.max, math.min, math.floor
local sin, cos = math.sin, math.cos

-- Pure choreography ----------------------------------------------------------------------------------------------
-- A ship frame: x, z, y (ground) of the landing spot; sx, sz the stern (ramp exit) direction; lx, lz sideways;
-- delay the seconds after DropGo it starts its descent.

-- The j-th automatic hold slot: front row first, alternating lanes. Returns along, lat (nil when the hold is full).
function Drop.Slot(j, prof)
    prof = prof or Drop.Profile()
    local row = floor((j - 1) / #prof.lanes) + 1
    if j < 1 or row > #prof.rows then return nil end
    return prof.rows[row], prof.lanes[(j - 1) % #prof.lanes + 1]
end

-- Seconds after DropGo that the ship touches down.
function Drop.Touchdown(ship) return (ship.delay or 0) + Drop.FLY_T end

-- Seconds after DropGo that every ramp is down: the carried craft are released.
function Drop.ReleaseTime(ships, n)
    local last = n >= 1 and -math.huge or 0   -- not 0: a PARKED ship touches down before DropGo
    for i = 1, n do last = max(last, Drop.Touchdown(ships[i])) end
    return last + Drop.OPEN_T
end

-- "fly" until the touchdown, then "landed".
function Drop.Stage(ship, t)
    if t < Drop.Touchdown(ship) then return "fly" end
    return "landed"
end

-- Height and back-offset (along the stern direction) of the hull centre over its landing spot at time t.
function Drop.Offsets(ship, t)
    local u = min(1, max(0, (t - (ship.delay or 0)) / Drop.FLY_T))
    local k = 1 - u
    -- the ship flies bow first: it comes in from the side its bow does not point to
    return Drop.START_UP * k * k * k, Drop.START_BACK * k * k * -Drop.Profile(ship).face
end

-- Height and back-offset a seconds after lift-off.
function Drop.LiftOffsets(a, ship)
    return Drop.LIFT_ACCEL * a * a, Drop.LIFT_BACK * a * a * -Drop.Profile(ship).face
end

-- World position of the hull centre at time t.
function Drop.HullPos(ship, t)
    local up, back = Drop.Offsets(ship, t)
    return ship.x + ship.sx * back, ship.y + up, ship.z + ship.sz * back
end

-- Point on the ship frame: along the stern direction and sideways, `up` over the landing spot or on the ground.
function Drop.At(ship, along, lat, up, ground)
    local x = ship.x + ship.sx * along + ship.lx * lat
    local z = ship.z + ship.sz * along + ship.lz * lat
    return x, up and (ship.y + up) or (ground and ground(x, z) or ship.y), z
end

-- Deck height along a lane: the hold floor to the hinge, then the ramp down to its lip.
function Drop.Deck(ship, along, lat, ground)
    local p = Drop.Profile(ship)
    local x, y, z = Drop.At(ship, along, lat, nil, ground)
    if along <= p.hinge then y = ship.y + p.floor
    elseif along < p.lip then y = max(y, ship.y + p.floor - (along - p.hinge) * p.slope) end
    return x, y, z
end

-- Where a carried craft rides at time t: its hold slot, travelling with the hull. Returns x, y, z and the heading
-- (a unit vector, x and z): it faces the ramp, so it drives straight out.
function Drop.HoldPos(ship, along, lat, t)
    local up, back = Drop.Offsets(ship, t)
    local x = ship.x + ship.sx * (back + along) + ship.lx * lat
    local z = ship.z + ship.sz * (back + along) + ship.lz * lat
    return x, ship.y + up + Drop.Profile(ship).holdUp, z, ship.sx, ship.sz
end

-- Where a carried craft is set down when the drop cannot finish (a load mid-drop): out past the lip on its lane,
-- each row as far behind the first as it rode, so nothing lands on anything else.
function Drop.ExitPos(ship, along, lat, ground)
    local p = Drop.Profile(ship)
    return Drop.At(ship, p.exit + (p.rows[1] - along), lat, nil, ground)
end

local function flatness(x, z, sx, sz, lx, lz, ground, scan)
    local lo, hi = 1e9, -1e9
    for along = -scan.along, scan.along, 10 do
        for lat = -scan.lat, scan.lat, 9 do
            local h = ground(x + sx * along + lx * lat, z + sz * along + lz * lat)
            lo, hi = min(lo, h), max(hi, h)
        end
    end
    return hi - lo
end

-- Landing sites behind 1 or 2 anchors ({x, z}: where each ship's cargo should end up), sterns toward them, so the
-- cargo drives straight out of the ramp onto its spot. With two anchors the ships stand side by side along the line
-- between them (CR04Drop's layout); with one, `lateral` ({x, z}, default +x) sets that line. The flattest
-- unblocked candidate wins; `blocked(x, z)` (optional) vetoes a site. Deterministic: the same inputs give the
-- same plan. Returns the frames (without delay) and the anchor distance d. `prof` is a Drop.PROFILES entry (default
-- avdrop): it sets the candidate distances, the footprint that is scanned and the side-by-side gap.
function Drop.Sites(anchors, ground, blocked, lateral, prof)
    prof = prof or Drop.Profile()
    local n = #anchors
    local lx, lz
    if n >= 2 then lx, lz = anchors[2].x - anchors[1].x, anchors[2].z - anchors[1].z
    else lx, lz = lateral and lateral.x or 1, lateral and lateral.z or 0 end
    local len = sqrt(lx * lx + lz * lz)
    if len < 1e-3 then lx, lz = 1, 0 else lx, lz = lx / len, lz / len end
    local best
    for _, sgn in ipairs({ 1, -1 }) do
        local sx, sz = lz * sgn, -lx * sgn
        for _, d in ipairs(prof.dist) do
            for _, slide in ipairs({ -20, 0, 20 }) do
                local spots = {}
                for i = 1, n do
                    local a = anchors[i]
                    local side = slide
                    if n >= 2 then side = (i == 1) and -(prof.gap - slide) or (prof.gap + slide) end
                    spots[i] = { x = a.x - sx * d + lx * side, z = a.z - sz * d + lz * side }
                end
                local score = 0
                for i = 1, n do
                    local p = spots[i]
                    score = score + flatness(p.x, p.z, sx, sz, lx, lz, ground, prof.scan)
                    if blocked and blocked(p.x, p.z) then score = score + 1000 end
                end
                if not best or score < best.score then
                    best = { score = score, spots = spots, sx = sx, sz = sz, d = d }
                end
            end
        end
    end
    local frames = {}
    for i, p in ipairs(best.spots) do
        frames[i] = { x = p.x, z = p.z, y = ground(p.x, p.z), sx = best.sx, sz = best.sz, lx = lx, lz = lz,
            prof = prof.name }
    end
    return frames, best.d, best.score
end

-- Runtime ---------------------------------------------------------------------------------------------------------
-- api (Drop.Configure): present(op, ...) the mission's replicated event (applied locally too), isLeader(),
-- isNetwork(), myTeam(), player() this peer's craft, forEachHuman(fn(h)) every human craft the leader knows,
-- cameraReady/cameraObject/cameraFinish/cameraCancelled (the mission's shared-camera wrappers), exu, owner (the
-- control-mask owner id), log(line), turbulence (optional amplitude, see Drop.Wobble; nil/0 = a smooth descent).
local api = {}

local function V(x, y, z) return SetVector(x, y, z) end
local function ground(x, z)
    local ok, h = pcall(GetTerrainHeightAndNormal, V(x, 0, z))
    return ok and type(h) == "number" and h or 0
end
local function alive(h) return h ~= nil and IsValid(h) end
local function call(name, ...) local f = api[name]; if type(f) == "function" then return f(...) end end
local function log(fmt, ...) if api.log then api.log(string.format("[CRDropIn] " .. fmt, ...)) end end
local function isNum(v) return type(v) == "number" and v == v and v > -1e9 and v < 1e9 end
local function network() return call("isNetwork") == true end
local function leading() return not network() or call("isLeader") == true end

function Drop.Configure(options)
    api = options or {}
end

-- "FIRE CONTROLS LOCKED" overlay while the mask is held; absent module = no badge
local badgeOk, Badge = pcall(require, "CRLockBadge")
if not badgeOk or type(Badge) ~= "table" then Badge = nil end
-- Engine jets on the hulls (every peer, presentation only); absent module = no jets
local fxOk, FX = pcall(require, "CRDropFX")
if not fxOk or type(FX) ~= "table" then FX = nil end

local function lock(on)
    -- Called in co-op too: each peer locks its own player. An older bundled EXU that refuses multiplayer
    -- returns false, which is logged and pinning stays the hold.
    local exu = api.exu
    if not (exu and exu.SetPlayerControlMask) then
        if on then log("control lock unavailable: no EXU control mask") end
        return
    end
    local owner = api.owner or "mission:dropship"
    if on then
        if exu.SetPlayerControlMask(owner, exu.CONTROL.ALL) then
            if Badge then Badge.Show(exu) end
        else
            local s = exu.GetPlayerControlState and exu.GetPlayerControlState()
            log("control lock unavailable: %s", tostring(s and s.reason))
        end
    else
        if exu.ClearPlayerControlMask then exu.ClearPlayerControlMask(owner) end
        if Badge then Badge.Hide(exu) end
    end
end

-- Start/restart: the mask is not saved and must not outlive the run that set it.
local cleanupGuest
function Drop.Reset()
    lock(false)
    if cleanupGuest then cleanupGuest() end
    Drop.QuakeStop()
    if FX then FX.Reset() end
end

-- Turbulence (optional, api.turbulence = amplitude; nil or 0 = the plain descent, byte for byte) ----------------------
-- Every peer computes the same shake from the ship's index and the seconds since DropGo, so nothing is sent. Per unit
-- of amplitude the hull heaves 1.2 m, slides 1.2 m sideways, pitches 0.05 rad and rolls 0.08 rad (sums of three sines at
-- incommensurate rates). It ramps in over WOBBLE_RAMP, is full through the descent and fades to exactly 0 at
-- touchdown, so the landed hull never snaps. Carried craft ride the same rigid pose.
Drop.WOBBLE_RAMP, Drop.WOBBLE_FADE = 0.5, 3.0
Drop.WOBBLE_DY, Drop.WOBBLE_DLAT, Drop.WOBBLE_PITCH, Drop.WOBBLE_ROLL = 1.2, 1.2, 0.05, 0.08
Drop.QUAKE_PER_AMP = 1.0   -- StartEarthquake magnitude per unit of amplitude (misn18's big quake is 2.0)
local WOBBLE_RATES = {
    dy = { 2.33, 5.71, 10.93 }, dlat = { 1.91, 4.37, 8.69 }, pitch = { 2.71, 6.13, 11.47 }, roll = { 1.57, 3.83, 7.91 },
}
local WOBBLE_MIX = { 0.5, 0.3, 0.2 }   -- weights sum to 1, so a channel never exceeds its bound

local function smooth(x) return x * x * (3 - 2 * x) end

local function turbulence()
    local a = tonumber(api.turbulence)
    if a and a == a and a > 0 and a < 100 then return a end
    return nil
end

local function channel(rates, seed, k, tl)
    local v = 0
    for n = 1, 3 do v = v + WOBBLE_MIX[n] * sin(rates[n] * tl + seed * (k + n * 0.37)) end
    return v
end

-- dy, dlat (m), pitch, roll (rad) and the envelope (0..1) of ship `ship` (index i) t seconds after DropGo.
-- amp defaults to api.turbulence; all zero without it, before the ship starts and from touchdown on.
function Drop.Wobble(i, t, ship, amp)
    if amp == nil then amp = turbulence() end
    if not amp or amp <= 0 then return 0, 0, 0, 0, 0 end
    local tl = t - ((ship and ship.delay) or 0)
    if tl <= 0 or tl >= Drop.FLY_T then return 0, 0, 0, 0, 0 end
    local env = smooth(min(1, tl / Drop.WOBBLE_RAMP)) * smooth(min(1, (Drop.FLY_T - tl) / Drop.WOBBLE_FADE))
    local seed = (i or 1) * 2.399
    local e = amp * env
    return e * Drop.WOBBLE_DY * channel(WOBBLE_RATES.dy, seed, 1, tl),
        e * Drop.WOBBLE_DLAT * channel(WOBBLE_RATES.dlat, seed, 2, tl),
        e * Drop.WOBBLE_PITCH * channel(WOBBLE_RATES.pitch, seed, 3, tl),
        e * Drop.WOBBLE_ROLL * channel(WOBBLE_RATES.roll, seed, 4, tl), env
end

local function rot(vx, vy, vz, ax, ay, az, ang)   -- Rodrigues: v about the unit axis a by ang
    local c, sn = cos(ang), sin(ang)
    local d = ax * vx + ay * vy + az * vz
    local cx, cy, cz = ay * vz - az * vy, az * vx - ax * vz, ax * vy - ay * vx
    local k = d * (1 - c)
    return vx * c + cx * sn + ax * k, vy * c + cy * sn + ay * k, vz * c + cz * sn + az * k
end

-- The shaken hull: centre (x, y, z) and the unit axes f (bow), u (up), l (lateral), a (toward the ramp exit, the
-- "along" axis of Drop.At), plus the roll angle about f. Slots are rigid in this frame.
function Drop.Pose(ship, t, amp)
    local up, back = Drop.Offsets(ship, t)
    local dy, dlat, pitch, roll = Drop.Wobble(ship.i, t, ship, amp)
    local face = Drop.Profile(ship).face
    local cp, sp = cos(pitch), sin(pitch)
    local f = { face * ship.sx * cp, sp, face * ship.sz * cp }   -- nose up by pitch (about the lateral axis)
    local u = { -face * ship.sx * sp, cp, -face * ship.sz * sp }
    local ux, uy, uz = rot(u[1], u[2], u[3], f[1], f[2], f[3], roll)
    local lx, ly, lz = rot(ship.lx, 0, ship.lz, f[1], f[2], f[3], roll)
    return {
        x = ship.x + ship.sx * back + ship.lx * dlat, y = ship.y + up + dy, z = ship.z + ship.sz * back + ship.lz * dlat,
        f = f, u = { ux, uy, uz }, l = { lx, ly, lz }, a = { face * f[1], face * f[2], face * f[3] },
        roll = roll, face = face,
    }
end

-- Where a carried craft rides in the shaken hull: x, y, z, its heading (the along axis) and the roll about it.
function Drop.SlotPose(ship, along, lat, t, amp)
    local P = Drop.Pose(ship, t, amp)
    local hu = Drop.Profile(ship).holdUp
    return P.x + P.a[1] * along + P.l[1] * lat + P.u[1] * hu,
        P.y + P.a[2] * along + P.l[2] * lat + P.u[2] * hu,
        P.z + P.a[3] * along + P.l[3] * lat + P.u[3] * hu,
        P.a[1], P.a[2], P.a[3], P.face * P.roll
end

-- A failed move must not break the opening (CRMisn18 does the same): the pose is simply not applied.
local function setT(h, m) pcall(SetTransform, h, m) end
local function matrix(x, y, z, dx, dz) return BuildDirectionalMatrix(V(x, y, z), V(dx, 0, dz)) end
-- Facing (fx, fy, fz), then rolled by ang about it by turning the matrix's right and up. Without the matrix fields (or
-- if they refuse) the roll is simply skipped.
local function orient(x, y, z, fx, fy, fz, ang)
    local m = BuildDirectionalMatrix(V(x, y, z), V(fx, fy, fz))
    if ang ~= 0 and m ~= nil then
        pcall(function()
            if m.right_x == nil then return end
            local n = sqrt(fx * fx + fy * fy + fz * fz)
            if n < 1e-6 then return end
            fx, fy, fz = fx / n, fy / n, fz / n
            m.right_x, m.right_y, m.right_z = rot(m.right_x, m.right_y, m.right_z, fx, fy, fz, ang)
            m.up_x, m.up_y, m.up_z = rot(m.up_x, m.up_y, m.up_z, fx, fy, fz, ang)
        end)
    end
    return m
end
-- The bow (GetFront) faces away from a stern ramp's exit, toward a bow ramp's (Drop.Profile(ship).face).
local function hullMatrix(ship, up, back)
    local face = Drop.Profile(ship).face
    return matrix(ship.x + ship.sx * back, ship.y + up, ship.z + ship.sz * back, face * ship.sx, face * ship.sz)
end
-- The hull in flight at time t: shaken when the mission asks for turbulence.
local function flyMatrix(ship, t)
    if turbulence() then
        local P = Drop.Pose(ship, t)
        return orient(P.x, P.y, P.z, P.f[1], P.f[2], P.f[3], P.roll)
    end
    local up, back = Drop.Offsets(ship, t)
    return hullMatrix(ship, up, back)
end

-- Local screen shake (per peer, presentation only): the stock earthquake, scaled by the shake envelope.
local quakeOn = false
function Drop.QuakeStart()
    local a = turbulence()
    if not a or quakeOn then return end
    quakeOn = true
    if type(StartEarthquake) == "function" then pcall(StartEarthquake, a * Drop.QUAKE_PER_AMP) end
end
function Drop.QuakeUpdate(mag)
    if quakeOn and type(UpdateEarthQuake) == "function" then pcall(UpdateEarthQuake, mag) end
end
-- Idempotent; `force` also stops a quake this module did not start (a load replays a persisted one).
function Drop.QuakeStop(force)
    -- A forced stop (load/recover) only fires for a turbulent drop, so a mission-owned earthquake elsewhere is untouched.
    if not quakeOn and not (force and turbulence()) then return end
    quakeOn = false
    if type(StopEarthquake) == "function" then pcall(StopEarthquake) end
end

-- A carried craft's pose in its slot at time t.
local function slotMatrix(ship, along, lat, t)
    if turbulence() then
        local x, y, z, ax, ay, az, roll = Drop.SlotPose(ship, along, lat, t)
        return orient(x, y, z, ax, ay, az, roll)
    end
    local x, y, z, dx, dz = Drop.HoldPos(ship, along, lat, t)
    return matrix(x, y, z, dx, dz)
end

-- Hold a carried craft in its slot and keep it whole.
local function pin(h, ship, along, lat, t)
    if not alive(h) then return end
    setT(h, slotMatrix(ship, along, lat, t))
    SetVelocity(h, V(0, 0, 0))
    if type(SetCurHealth) == "function" and type(GetMaxHealth) == "function" then
        pcall(SetCurHealth, h, GetMaxHealth(h))
    end
end

local function setDown(h, x, z, ship)
    if not alive(h) then return end
    setT(h, matrix(x, ground(x, z) + 1.0, z, ship.sx, ship.sz)) -- 1 m over the ground: CR guess
    SetVelocity(h, V(0, 0, 0))
end

-- Events (every peer, the leader included) -------------------------------------------------------------------------
function Drop.Apply(s, op, ...)
    if type(s) ~= "table" or s.go or s.phase == "done" then return end
    if op == "DropShip" then
        -- `id` (optional, absent for avdrop): the profile's index in Drop.PROFILE_ORDER.
        local i, n, x, z, y, sx, sz, lx, lz, delay, id = ...
        for _, v in ipairs({ i, n, x, z, y, sx, sz, lx, lz, delay }) do if not isNum(v) then return end end
        if i < 1 or i > Drop.MAX_SHIPS or n < 1 or n > Drop.MAX_SHIPS or i ~= floor(i) or n ~= floor(n) then return end
        local prof
        if id ~= nil then
            if not (isNum(id) and id == floor(id) and Drop.PROFILE_ORDER[id]) then return end
            prof = Drop.PROFILE_ORDER[id]
        end
        s.n = n
        s.ships = s.ships or {}
        s.ships[i] = { x = x, z = z, y = y, sx = sx, sz = sz, lx = lx, lz = lz, delay = delay, prof = prof, i = i }
    elseif op == "DropCrew" then
        local team, i, along, lat = ...
        if not (isNum(team) and isNum(i) and isNum(along) and isNum(lat)) then return end
        s.crew = s.crew or {}
        s.crew[team] = { ship = i, along = along, lat = lat }
    elseif op == "DropGo" then
        local sentAt = ...
        local complete = isNum(s.n)
        for i = 1, complete and s.n or 0 do if not (s.ships and s.ships[i]) then complete = false end end
        for _, c in pairs(s.crew or {}) do if not (complete and s.ships[c.ship]) then complete = false end end
        if not complete then
            log("incomplete plan: no drop on this peer")
            s.phase = "done"
            return
        end
        -- The leader's GetTime() when it sent DropGo. A guest that applies it late starts its clock that far in.
        -- CRCoop has no shared clock, so a skewed GetTime() could look like any delay: cap it at a plausible
        -- network stall (well under the release) so skew never skips or shortens the drop much.
        local late = 0
        if isNum(sentAt) and not leading() then late = min(Drop.MAX_LATE, max(0, GetTime() - sentAt)) end
        s.go, s.t0, s.phase = true, GetTime() - late, "drop"
        s.sfx = {}   -- one-shot sound latches, per ship, for this drop
        -- A PARKED drop releases at once: no lock or quake, which would only flash the badge for one frame.
        if Drop.ReleaseTime(s.ships, s.n) > 1e-6 then   -- PARKED gives ~0 up to float error
            lock(true)
            Drop.QuakeStart()
        end
        if FX then FX.Watch() end
    end
end

-- Leader ---------------------------------------------------------------------------------------------------------
-- `guard`: only remove a handle that still is what it was built as (a saved handle can be stale after a load).
local function cleanupLead(L, guard)
    local function ok(h, odf) return not guard or (type(IsOdf) == "function" and IsOdf(h, odf)) end
    for _, hull in ipairs(L.hulls) do
        if alive(hull.h) and ok(hull.h, hull.odf) then RemoveObject(hull.h) end
        hull.h, hull.gone = nil, true
    end
    if alive(L.pod) and ok(L.pod, Drop.POD) then RemoveObject(L.pod) end
    L.pod = nil
end

local recover

-- Take back a start that failed, or stop a drop already under way: whatever was built goes, nothing is held, the
-- stock opening runs. Mid-drop the camera is finished and carried craft are set down, as after a load.
function Drop.Abort(s)
    if type(s) ~= "table" then return end
    if FX then FX.Reset() end
    if s.go and s.phase ~= "done" then
        if s.lead and s.lead.camera then s.lead.camera = false; call("cameraFinish") end
        recover(s, "aborted mid-drop")
        return
    end
    if s.lead then cleanupLead(s.lead) end
    lock(false)
    Drop.QuakeStop()
    s.go, s.phase = false, "done"
end

-- Leader: plan the drop and start it on every peer. spec:
--   ships   = { { anchor = {x, z}, delay = s, crew = {team, ...} (humans riding here), cargo = { {h, goal = pos,
--               along = m, lat = m (optional: else the next free lane slot after the crew)} } }, ... } (1-2 ships)
--   focus   = ship index the camera looks at (default the last); team = ship team (default 1)
--   exclude = { [handle] = true } objects that do not block a site (the cargo itself)
--   keepClear = { {x, z}, ... } points that block a site like an object would, for what the mission builds at the
--             landing (stock spawn paths: the ship would otherwise come down on top of it)
--   lateral = {x, z} the side-by-side line for a single anchor
--   profile = a Drop.PROFILES name (default "avdrop"); a cargo entry may name a profile slot instead of along/lat:
--             { h = recycler, goal = pos, slot = "recycler" }; `fixed = true` (needs goal) is set down on its goal at
--             release instead of driving (turrets)
-- Returns false (state done, nothing built, nothing sent) when the ships cannot be built.
function Drop.Begin(s, spec)
    local ok, result = pcall(Drop.BeginPlan, s, spec)
    if ok then return result end
    log("stock opening: start failed: %s", tostring(result))
    Drop.Abort(s)
    return false
end

function Drop.BeginPlan(s, spec)
    local n = #spec.ships
    if n < 1 or n > Drop.MAX_SHIPS or type(api.present) ~= "function" then s.phase = "done"; return false end
    local prof = Drop.PROFILES[spec.profile or Drop.DEFAULT]
    if not prof then
        log("stock opening: unknown ship profile %s", tostring(spec.profile))
        s.phase = "done"
        return false
    end
    -- Validate the plan before anything is built or sent: the leader never sends a plan it then abandons.
    local anchors = {}
    for i = 1, n do
        local a, delay = spec.ships[i].anchor, spec.ships[i].delay or 0
        if type(a) ~= "table" or not (isNum(a.x) and isNum(a.z) and isNum(delay)) then
            log("stock opening: bad anchor or delay for ship %d", i)
            s.phase = "done"
            return false
        end
        anchors[i] = a
    end
    local exclude = spec.exclude or {}
    local keepClear = {}
    for _, p in ipairs(spec.keepClear or {}) do
        if type(p) == "table" and isNum(p.x) and isNum(p.z) then keepClear[#keepClear + 1] = p end
    end
    local inRange = type(ObjectsInRange) == "function"
    local blocked = nil
    if inRange or #keepClear > 0 then
        blocked = function(x, z)
            for _, p in ipairs(keepClear) do
                local dx, dz = p.x - x, p.z - z
                if dx * dx + dz * dz < 45 * 45 then return true end
            end
            if inRange then
                for h in ObjectsInRange(45, V(x, ground(x, z), z)) do
                    if not exclude[h] and (IsBuilding(h) or IsCraft(h)) then return true end
                end
            end
            return false
        end
    end
    local frames, d, score = Drop.Sites(anchors, ground, blocked, spec.lateral, prof)
    local L = { hulls = {}, cargo = {}, d = d, focus = spec.focus or n, team = spec.team or 1, prof = prof }
    s.lead = L -- from here an abort (Drop.Abort) can take back whatever was built
    local crew = {}
    for i = 1, n do
        local ship, frame = spec.ships[i], frames[i]
        frame.delay = ship.delay or 0
        local j = 0
        for _, team in ipairs(ship.crew or {}) do
            j = j + 1
            local along, lat = Drop.Slot(j, prof)
            if along then crew[#crew + 1] = { team = team, ship = i, along = along, lat = lat }
            else log("hold full: team %d rides nowhere", team) end
        end
        for _, c in ipairs(ship.cargo or {}) do
            local along, lat = c.along, c.lat
            local named = c.slot and prof.slots and prof.slots[c.slot]
            if named then along, lat = named.along, named.lat end
            if not along then j = j + 1; along, lat = Drop.Slot(j, prof) end
            if along and alive(c.h) then
                L.cargo[#L.cargo + 1] = { h = c.h, ship = i, along = along, lat = lat, goal = c.goal, fixed = c.fixed }
            end
        end
        local up, back = Drop.Offsets(frame, 0)
        local h = BuildObject(prof.flying, L.team, hullMatrix(frame, network() and Drop.HIDE_UP or up, back))
        if network() then setT(h, hullMatrix(frame, up, back)) end
        if not alive(h) then
            log("stock opening: could not build %s", prof.flying)
            cleanupLead(L)
            s.lead, s.phase = nil, "done"
            return false
        end
        L.hulls[i] = { h = h, odf = prof.flying }
    end
    for i = 1, n do
        local f = frames[i]
        for _, v in ipairs({ f.x, f.z, f.y, f.sx, f.sz, f.lx, f.lz, f.delay }) do
            if not isNum(v) then
                log("stock opening: plan has a bad number for ship %d", i)
                cleanupLead(L)
                s.lead, s.phase = nil, "done"
                return false
            end
        end
    end
    log("sites score=%.1f d=%d ships=%d crew=%d cargo=%d stern=(%.2f,%.2f)", score, d, n, #crew, #L.cargo,
        frames[1].sx, frames[1].sz)
    -- The camera pod stands out past the ramps, between the ships.
    local mx, mz = 0, 0
    for i = 1, n do mx, mz = mx + frames[i].x / n, mz + frames[i].z / n end
    local cx, cz = mx + frames[1].sx * Drop.CAMERA_OUT, mz + frames[1].sz * Drop.CAMERA_OUT
    L.pod = BuildObject(Drop.POD, 0, V(cx, ground(cx, cz), cz))
    for i = 1, n do
        local f = frames[i]
        if prof.name == Drop.DEFAULT then
            call("present", "DropShip", i, n, f.x, f.z, f.y, f.sx, f.sz, f.lx, f.lz, f.delay)
        else   -- the profile id rides along only when it is not avdrop: avdrop plans are unchanged on the wire
            call("present", "DropShip", i, n, f.x, f.z, f.y, f.sx, f.sz, f.lx, f.lz, f.delay, Drop.IdOf(prof.name))
        end
    end
    for _, c in ipairs(crew) do call("present", "DropCrew", c.team, c.ship, c.along, c.lat) end
    call("present", "DropGo", GetTime())
    if not s.go then
        -- The mission did not apply the plan locally: nothing can play.
        log("stock opening: plan not applied")
        cleanupLead(L)
        s.lead, s.phase = nil, "done"
        return false
    end
    if alive(L.pod) and api.cameraReady then api.cameraReady(); L.camera = true end
    return true
end

local function release(s)
    s.released, s.releasedAt = true, GetTime()
    lock(false)
    Drop.QuakeStop()
    -- A rider is never driven out (only cargo is), so say so: players took a parked ship for a stuck tank.
    if s.crew and s.crew[call("myTeam")] and type(DisplayMessage) == "function" then
        pcall(DisplayMessage, "Ramps down: drive out of the dropship.")
    end
    local L = s.lead
    if L then
        if L.camera then
            L.camera = false
            call("cameraFinish")
        end
        if alive(L.pod) then RemoveObject(L.pod) end
        L.pod = nil
        for _, c in ipairs(L.cargo) do
            if alive(c.h) and c.fixed and c.goal then
                -- A unit that cannot drive (a turret) is set down on its spot as the ramp comes down.
                local ship = s.ships[c.ship]
                setDown(c.h, c.goal.x, c.goal.z, ship)
                Stop(c.h, 0)
            elseif alive(c.h) then
                c.path, c.leg = true, 1
            end
        end
    end
    log("released")
end

-- Off the ramp the unit's own AI drives it: an order the mission gave it at the landing (bd01's start paths) stands,
-- else it is sent on to its spot with a plain Goto, so it turns and paths there itself instead of being slid.
local GUEST_FX_T = 90   -- seconds after release a guest stops waiting on lingering hull jets

local function handBack(c)
    c.path = nil
    if not alive(c.h) then return end
    if type(GetCurrentCommand) == "function" and type(AiCommand) == "table" then
        local ok, cmd = pcall(GetCurrentCommand, c.h)
        if ok and cmd ~= nil and cmd ~= AiCommand.NONE and cmd ~= AiCommand.STOP then return end
    end
    Stop(c.h, 0)   -- clear the priority-1 ramp pin so the lower-priority Goto is not refused
    if c.goal then
        local ok = pcall(Goto, c.h, V(c.goal.x, ground(c.goal.x, c.goal.z), c.goal.z), 0)
        if ok then return end
    end
end

-- Push an AI unit straight down its lane and off the ramp, then hand it back to its AI.
local function drive(s, c)
    if not alive(c.h) then c.path = nil; return end
    local f = s.ships[c.ship]
    if GetTime() - s.releasedAt > Drop.DRIVE_MAX then handBack(c); return end
    local p = GetPosition(c.h)
    local along = (p.x - f.x) * f.sx + (p.z - f.z) * f.sz
    local path = Drop.Profile(f).path
    local legs = #path + 1
    local function leg(k) return path[k] or s.lead.d end
    if c.leg <= legs and along >= leg(c.leg) - 2 then c.leg = c.leg + 1 end
    if c.leg > legs then handBack(c); return end
    local gx, _, gz = Drop.Deck(f, leg(c.leg), c.lat, ground)
    local dx, dz = gx - p.x, gz - p.z
    local len = sqrt(dx * dx + dz * dz)
    if len < 1e-3 then dx, dz = f.sx, f.sz else dx, dz = dx / len, dz / len end
    local v = GetVelocity(c.h)
    setT(c.h, BuildDirectionalMatrix(p, V(dx, 0, dz)))
    SetVelocity(c.h, V(dx * Drop.SPEED, v.y, dz * Drop.SPEED))
end

local function near(h, f)
    if not alive(h) then return false end
    local p = GetPosition(h)
    local dx, dz = p.x - f.x, p.z - f.z
    local r = Drop.Profile(f).clearR
    return dx * dx + dz * dz < r * r
end

local function clear(s, i)
    local f = s.ships[i]
    for _, c in ipairs(s.lead.cargo) do
        if c.ship == i and c.path then return false end
        -- Fixed cargo is set down on its goal and never moves, so it cannot hold the ship on the ground.
        if not c.fixed and near(c.h, f) then return false end
    end
    local free = true
    if api.forEachHuman then
        api.forEachHuman(function(h) if near(h, f) then free = false end end)
    elseif near(call("player"), f) then
        free = false
    end
    return free
end

local function swap(hull, odf, m, team, L)
    if alive(hull.h) then RemoveObject(hull.h) end
    hull.h, hull.odf = BuildObject(odf, team, m), odf
    -- Guests resolve the camera target by a label that does not exist yet for the new hull: look at the pod
    -- (already known to them) for a moment so their camera does not wait for the label. Network games only:
    -- offline the new handle is valid at once, and the pod (a camera pod right under the camera) would flash
    -- a straight-down nav-beacon view on every hull swap.
    if L and L.hulls[L.focus] == hull and network() then L.aimPodUntil = GetTime() + Drop.AIM_POD_T end
end

local function lead(s, t, rel)
    local L, now = s.lead, GetTime()
    for i = 1, s.n do
        local ship, hull = s.ships[i], L.hulls[i]
        if hull.gone then
            -- nothing left of this ship
        elseif hull.liftAt then
            local up, back = Drop.LiftOffsets(now - hull.liftAt, ship)
            if alive(hull.h) and up <= Drop.LIFT_GONE then
                setT(hull.h, hullMatrix(ship, up, back))
            else
                if alive(hull.h) then RemoveObject(hull.h) end
                hull.h, hull.gone = nil, true
            end
        elseif hull.closeAt then
            if now - hull.closeAt >= Drop.CLOSE_T then
                hull.liftAt = now
                -- Network game: built out of sight, so the guests' copy at the landing spot goes and they lift their own.
                swap(hull, Drop.Profile(ship).climbing, hullMatrix(ship, network() and Drop.HIDE_UP or 0, 0), L.team)
                if network() and alive(hull.h) then setT(hull.h, hullMatrix(ship, 0, 0)) end
                log("ship %d lifting", i)
            end
        elseif Drop.Stage(ship, t) == "fly" then
            if alive(hull.h) then setT(hull.h, flyMatrix(ship, t)) end
        else
            local prof = Drop.Profile(ship)
            if hull.odf ~= prof.landed then
                swap(hull, prof.landed, hullMatrix(ship, 0, 0), L.team, L)
                for _, c in ipairs(L.cargo) do
                    if c.ship == i and alive(c.h) then pin(c.h, ship, c.along, c.lat, t); Stop(c.h, 1) end
                end
                log("ship %d landed odf=%s", i, tostring(alive(hull.h) and GetOdf(hull.h)))
            end
            if s.released and not alive(hull.h) then
                hull.gone = true
            elseif s.released and now - s.releasedAt > Drop.LIFT_AFTER and clear(s, i) then
                local m = hullMatrix(ship, 0, 0)
                swap(hull, prof.closing, m, L.team, L)
                if not alive(hull.h) then swap(hull, prof.climbing, m, L.team, L) end
                hull.closeAt = now
                log("ship %d closing odf=%s", i, tostring(alive(hull.h) and GetOdf(hull.h)))
            end
        end
    end
    for _, c in ipairs(L.cargo) do
        if t < rel then pin(c.h, s.ships[c.ship], c.along, c.lat, t)
        elseif c.path then drive(s, c) end
    end
    local focus = L.hulls[L.focus]
    if L.camera and t < rel and alive(L.pod) and focus and alive(focus.h) then
        local target = focus.h
        if L.aimPodUntil and now < L.aimPodUntil then target = L.pod end
        call("cameraObject", L.pod, 0, Drop.CAMERA_UP, 0, target)
    end
    if s.released then
        for _, hull in ipairs(L.hulls) do if not hull.gone then return end end
        for _, c in ipairs(L.cargo) do if c.path then return end end
        s.phase = "done"
        if FX then FX.Reset() end   -- the last hull was removed far overhead: nothing left to fade
        log("done")
    end
end

-- Sound cues (every peer; presentation only) ---------------------------------------------------------------------
local function soundOn() return type(StartSound) == "function" end

-- Seconds after DropGo that the descent roar starts: it ends at touchdown (never before the ship's own start).
function Drop.DescendAt(ship)
    return (ship.delay or 0) + max(0, Drop.FLY_T - Drop.DESCEND_LEN)
end

-- The replicated ship of an ODF nearest the plan's pose (a guest owns no ship handle), or nil.
local function findHull(odf, x, y, z)
    if type(AllObjects) ~= "function" or type(IsOdf) ~= "function" then return nil end
    local ok, best = pcall(function()
        local found, bd = nil, Drop.SOUND_SNAP * Drop.SOUND_SNAP
        for h in AllObjects() do
            if IsOdf(h, odf) then
                local p = GetPosition(h)
                local d = (p.x - x) ^ 2 + (p.y - y) ^ 2 + (p.z - z) ^ 2
                if d < bd then found, bd = h, d end
            end
        end
        return found
    end)
    return ok and best or nil
end

-- Guest ships (network games) ------------------------------------------------------------------------------------
-- A guest flies a local copy of each ship on the plan's pose (the leader's copy waits HIDE_UP over the landing spot),
-- drops it at touchdown (the leader's landed ship is a fresh build, so it replicates in place), and lifts a local
-- climbing copy when the leader's closing ship goes away (it is rebuilt out of sight as it lifts).
local standIn = nil   -- this peer's guest ships, for Drop.StandIn
local GUEST_TEAM = 1  -- the leader's default ship team; a local copy is never seen by anyone else

local function guestBuild(g, odf, m)
    g.h = BuildObject(odf, GUEST_TEAM, m)
    if not alive(g.h) then g.h = nil; log("guest: could not build %s", odf) end
end

-- The engine caps a new object's height (a HIDE_UP build replicates about 490 m over the ground, measured live), so a
-- guest still sees the leader's parked copies: it hides their entity (EXU) and keeps the jets off them.
Drop.HIDE_MIN = 100.0   -- metres over the landing spot: a leader's flying or closing ship this high is a parked copy

local function mine(G, h)
    for _, g in pairs(G.hulls) do if g.h == h then return true end end
    return false
end

local function hideParked(s, G)
    if type(AllObjects) ~= "function" then return end
    G.hidden = G.hidden or {}
    for h in AllObjects() do
        if not G.hidden[h] and not mine(G, h) then
            for i = 1, s.n do
                local ship = s.ships[i]
                local prof = ship and Drop.Profile(ship)
                if prof and Drop.IsMoving(h, prof)
                    and GetPosition(h).y > ship.y + Drop.HIDE_MIN then
                    -- api.setEntityVisible: a mission that passes no EXU (no control lock) can still hide the copies
                    local setVis = api.setEntityVisible or (api.exu and api.exu.SetEntityVisible)
                    local ok = not setVis or pcall(setVis, h, false) -- a failed hide (EXU not ready) retries next scan
                    if ok then
                        G.hidden[h] = true
                        if FX and FX.Ignore then FX.Ignore(h) end
                        log("guest: hid the leader's parked %s", GetOdf(h) or "ship")
                    end
                    break
                end
            end
        end
    end
end

local function guestShips(s, t)
    local G = s.guest
    if not G then G = { hulls = {} }; s.guest = G end
    standIn = { ships = s.ships, hulls = G.hulls, n = s.n }
    local now = GetTime()
    if now >= (G.nextHide or 0) then G.nextHide = now + Drop.SOUND_SCAN_T; hideParked(s, G) end
    for i = 1, s.n do
        local ship = s.ships[i]
        local prof = Drop.Profile(ship)
        local g = G.hulls[i] or {}
        G.hulls[i] = g
        if g.done then
            -- nothing left of this ship
        elseif g.liftAt then
            local up, back = Drop.LiftOffsets(now - g.liftAt, ship)
            if alive(g.h) and up <= Drop.LIFT_GONE then
                setT(g.h, hullMatrix(ship, up, back))
            else
                if alive(g.h) then RemoveObject(g.h) end
                g.h, g.done = nil, true
            end
        elseif Drop.Stage(ship, t) == "fly" then
            if not g.flew then g.flew = true; guestBuild(g, prof.flying, flyMatrix(ship, t)) end
            if alive(g.h) then setT(g.h, flyMatrix(ship, t)) end
        else
            if alive(g.h) then RemoveObject(g.h) end
            g.h = nil
            if s.released then
                if g.closing then
                    if not IsValid(g.closing) or now - g.closeAt > Drop.CLOSE_T + Drop.GUEST_LIFT_WAIT then
                        guestBuild(g, prof.climbing, hullMatrix(ship, 0, 0))
                        g.liftAt, g.done = now, not g.h
                    end
                elseif now >= (g.nextScan or 0) then
                    g.nextScan = now + Drop.SOUND_SCAN_T
                    local x, y, z = Drop.HullPos(ship, Drop.Touchdown(ship))
                    g.closing = findHull(prof.closing, x, y, z)
                    if g.closing then g.closeAt = now end
                end
            end
        end
    end
end

local function guestPending(s)
    if not s.guest then return false end
    for i = 1, s.n or 0 do
        local g = s.guest.hulls[i]
        -- a released guest waits for the leader's closing ship; Update's GUEST_FX_T cap ends a wait for one it never sees
        if g and not g.done and (g.liftAt or g.closing or s.released) then return true end
    end
    return false
end

cleanupGuest = function(s)
    if type(s) == "table" and s.guest then
        for _, g in pairs(s.guest.hulls) do
            if alive(g.h) then RemoveObject(g.h) end
            g.h, g.done = nil, true
        end
    elseif standIn then
        for _, g in pairs(standIn.hulls) do
            if alive(g.h) then RemoveObject(g.h) end
            g.h, g.done = nil, true
        end
    end
    standIn = nil
end

-- A guest's drop camera looks at its own copy of a ship, not the leader's parked copy (any flying ship that is not
-- one of this guest's, or the leader's closing ship once this guest lifts its own; mapped to the nearest landing
-- spot). Returns h unchanged for anything else.
function Drop.StandIn(h)
    local S = standIn
    if not (S and alive(h)) or type(IsOdf) ~= "function" then return h end
    for i = 1, S.n or 0 do if S.hulls[i] and S.hulls[i].h == h then return h end end
    local p = GetPosition(h)
    local best, bd = nil, nil
    for i = 1, S.n or 0 do
        local ship, g = S.ships[i], S.hulls[i]
        local prof = ship and Drop.Profile(ship)
        if prof and g and alive(g.h) and g.h ~= h and Drop.IsMoving(h, prof) then
            local d = (p.x - ship.x) ^ 2 + (p.z - ship.z) ^ 2
            if not bd or d < bd then best, bd = g.h, d end
        end
    end
    return best or h
end

-- The engine silently drops a one-shot attached to an object more than 150 m from the camera (the drop camera
-- stands 150 m out), so cues play unattached (2D), louder the nearer this peer's craft is to the ship.
Drop.SOUND_NEAR, Drop.SOUND_FAR, Drop.SOUND_MIN = 60.0, 400.0, 35
function Drop.CueVolume(d)
    if not isNum(d) or d <= Drop.SOUND_NEAR then return 100 end
    local u = min(1, (d - Drop.SOUND_NEAR) / (Drop.SOUND_FAR - Drop.SOUND_NEAR))
    return floor(100 - (100 - Drop.SOUND_MIN) * u + 0.5)
end
local function play(file, h, x, y, z)
    if alive(h) then local p = GetPosition(h); x, y, z = p.x, p.y, p.z end
    local me, d = call("player"), nil
    if alive(me) and isNum(x) and isNum(y) and isNum(z) then local p = GetPosition(me); d = sqrt((p.x-x)^2+(p.y-y)^2+(p.z-z)^2) end
    pcall(StartSound, file, nil, 60, false, Drop.CueVolume(d))
end

-- t is seconds since DropGo. The leader's handles are its own hulls (lead() has already swapped them this frame);
-- a guest looks the replicated ship up. Ramp close and take-off are decided by the leader's clear() check, which a
-- guest cannot compute, so a guest takes them from the closing model (avdropx) appearing: close now, take-off
-- CLOSE_T later, as the leader's lead() does.
local function cues(s, t, isLead)
    local files = Drop.SOUNDS
    s.sfx = s.sfx or {}
    for i = 1, s.n do
        local ship = s.ships[i]
        local prof = Drop.Profile(ship)
        local f = s.sfx[i] or {}
        s.sfx[i] = f
        local hull = isLead and s.lead.hulls[i] or nil
        local sx, sy, sz = Drop.HullPos(ship, Drop.Touchdown(ship))   -- the landing spot
        local function handle(odf, x, y, z)
            if hull then return hull.odf == odf and hull.h or nil end
            return findHull(odf, x, y, z)
        end
        if not f.descend and t >= Drop.DescendAt(ship) then
            f.descend = true
            if t < Drop.Touchdown(ship) then   -- a skipped drop (touch down at once) has no descent to hear
                local x, y, z = Drop.HullPos(ship, t)
                play(files.descend, handle(prof.flying, x, y, z), x, y, z)
            end
        end
        if not f.open and t >= Drop.Touchdown(ship) then
            f.open = true
            if t < Drop.Touchdown(ship) + Drop.OPEN_T then   -- a ship already landed and open at DropGo opens no door
                play(files.door, handle(prof.landed, sx, sy, sz), sx, sy, sz)
            end
        end
        if f.open and not f.close then
            local h
            if hull then
                if hull.closeAt then h = hull.h end
            elseif GetTime() >= (f.nextScan or 0) then
                f.nextScan = GetTime() + Drop.SOUND_SCAN_T
                h = findHull(prof.closing, sx, sy, sz)
            end
            if h or (hull and hull.closeAt) then
                f.close, f.closeAt = true, GetTime()
                play(files.door, h, sx, sy, sz)
            end
        end
        if f.close and not f.leave then
            local go
            if hull then go = hull.liftAt ~= nil else go = GetTime() - f.closeAt >= Drop.CLOSE_T end
            if go then
                f.leave = true
                play(files.leave, handle(prof.climbing, sx, sy, sz), sx, sy, sz)
            end
        end
    end
end

-- A guest keeps updating until the take-off roar has been cued (capped by the caller).
local function cuesPending(s)
    if not soundOn() or not s.sfx then return false end
    for i = 1, s.n or 0 do
        local f = s.sfx[i]
        if not (f and f.leave) then return true end
    end
    return false
end

-- A save taken mid-drop: the cameras and the control mask did not survive it and the ship handles cannot be
-- trusted. Go straight to the end state: ships and pod gone, AI cargo on its spot, this peer's craft (if it was
-- still carried) set down past the ramp on its lane.
function recover(s, why)
    s.recover = nil
    if FX then FX.Reset() end
    cleanupGuest(s)
    local L = s.lead
    if L and leading() then
        if type(AllObjects) == "function" then
            local prof = Drop.Profile(s.ships and s.ships[1])
            for h in AllObjects() do
                if IsOdf(h, prof.landed) or Drop.IsMoving(h, prof) then RemoveObject(h) end
            end
        end
        cleanupLead(L, true)
        L.camera = false
        for _, c in ipairs(L.cargo) do
            if alive(c.h) and (not s.released or c.path) then
                local ship = s.ships[c.ship]
                if c.goal then setDown(c.h, c.goal.x, c.goal.z, ship)
                else local x, _, z = Drop.ExitPos(ship, c.along, c.lat, ground); setDown(c.h, x, z, ship) end
                Stop(c.h, 0)
            end
            c.path = nil
        end
    end
    local mine = s.crew and s.crew[call("myTeam")]
    if s.go and not s.released and mine and s.ships[mine.ship] then
        local ship = s.ships[mine.ship]
        local x, _, z = Drop.ExitPos(ship, mine.along, mine.lat, ground)
        setDown(call("player"), x, z, ship)
    end
    lock(false)
    Drop.QuakeStop(true)
    s.released, s.phase = true, "done"
    log(why or "recovered after load")
end

-- Network game, every peer: hold the other players' crafts where their own peers pin them (OpenShim remote pose
-- hold). Without it a remote craft trails its descending ship by the network delay. Older natives: no-op.
local function holdOthers(s, t)
    local exu = api.exu
    if not (network() and exu and exu.HoldRemotePose and s.crew and api.forEachHuman) then return end
    local myTeam = call("myTeam")
    api.forEachHuman(function(h)
        if not alive(h) then return end
        local team = GetTeamNum(h)
        local seat = team ~= myTeam and s.crew[team]
        local ship = seat and s.ships[seat.ship]
        if ship then pcall(exu.HoldRemotePose, h, slotMatrix(ship, seat.along, seat.lat, t)) end
    end)
end

-- Every peer, every frame. Returns true while the carried craft are still held (the mission's stock opening waits).
function Drop.Update(s)
    if FX then pcall(FX.Update) end   -- presentation only: an FX error must never abort the drop
    if type(s) ~= "table" or s.phase == "done" then return false end
    if s.recover then recover(s); return false end
    if not s.go then return false end
    local isLead = s.lead ~= nil and leading()
    local t = GetTime() - s.t0
    local rel = Drop.ReleaseTime(s.ships, s.n)
    if isLead and s.lead.camera and t < rel and call("cameraCancelled") then
        -- Offline skip (cameraCancelled is false in network games): touch every ship down now; the ramps still
        -- take OPEN_T.
        local last = rel - Drop.OPEN_T
        if t < last then s.t0 = GetTime() - last; t = last end
    end
    if t < rel then
        local mine = s.crew and s.crew[call("myTeam")]
        if mine then pin(call("player"), s.ships[mine.ship], mine.along, mine.lat, t) end
        holdOthers(s, t)
        if quakeOn then
            local env = 0
            for i = 1, s.n do env = max(env, (select(5, Drop.Wobble(i, t, s.ships[i])))) end
            Drop.QuakeUpdate((turbulence() or 0) * Drop.QUAKE_PER_AMP * env)
        end
    elseif not s.released then
        release(s)
    end
    if isLead then lead(s, t, rel) elseif network() then guestShips(s, t) end
    if soundOn() then pcall(cues, s, t, isLead) end   -- after lead(): the leader's hulls are this frame's
    if not isLead and s.released
        and ((not (FX and FX.Busy()) and not cuesPending(s) and not guestPending(s)) or t > rel + GUEST_FX_T) then
        cleanupGuest(s)
        s.phase = "done"   -- a guest keeps updating the jets and the take-off cue through lift-off, capped
    end
    return t < rel
end

-- Load: the mask is not saved and ship handles cannot be trusted across a save.
function Drop.OnLoad(s)
    if type(s) == "table" and s.phase ~= "done" then s.recover = true; Drop.QuakeStop(true) end
end

return Drop
