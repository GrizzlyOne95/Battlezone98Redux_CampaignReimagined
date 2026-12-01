-- Dropship extraction (Scripts/CRExtract.lua): the hold box derived from CRDropIn's constants, the phase machine against
-- engine mocks, and the observational sounds. Verifies script decisions only: no Redux physics or SDF animation.
-- Run from the repository root: lua5.1 Tools/RuntimeTests/Test-CRExtract.lua
package.path = "Scripts/?.lua;" .. package.path
assert(_VERSION == "Lua 5.1", "Run this suite with Lua 5.1")
local checks = 0
local function check(value, message) assert(value, message); checks = checks + 1 end

local now, serial, objects, calls
local function V(x, y, z) return { x = x, y = y, z = z } end
_G.SetVector = V
local function record(...) calls[#calls + 1] = { ... } end
local function count(name, a)
    local n = 0
    for _, c in ipairs(calls) do if c[1] == name and (a == nil or c[2] == a) then n = n + 1 end end
    return n
end
function GetTime() return now end
function IsValid(h) return objects[h] ~= nil and objects[h].alive end
IsAlive = IsValid
function IsOdf(h, odf) return IsValid(h) and objects[h].odf == odf end
function GetPosition(h) local p = objects[h].pos; return V(p.x, p.y, p.z) end
function GetTerrainHeightAndNormal() return 20, V(0, 1, 0) end
function BuildDirectionalMatrix(pos, dir) return { x = pos.x, y = pos.y, z = pos.z, dir = dir } end
function BuildObject(odf, team, m)
    serial = serial + 1
    objects[serial] = { odf = odf, team = team, alive = true, pos = V(m.x, m.y, m.z) }
    record("BuildObject", odf)
    return serial
end
function RemoveObject(h) record("RemoveObject", h); objects[h].alive = false end
function SetTransform(h, m) record("SetTransform", h); objects[h].pos = V(m.x, m.y, m.z) end
function StartSound(file) record("StartSound", file) end
function GetPlayerHandle() return objects.me and "me" or nil end
function AllObjects()
    local list = {}
    for h, o in pairs(objects) do if type(h) == "number" and o.alive then list[#list + 1] = h end end
    local i = 0
    return function() i = i + 1; return list[i] end
end

package.loaded.CRDropIn, package.loaded.CRExtract = nil, nil
local Drop = require("CRDropIn")
local X = require("CRExtract")

-- 1. The hold box follows CRDropIn's constants.
check(X.HOLD_ALONG_MIN == Drop.ROWS[#Drop.ROWS] - 6 and X.HOLD_ALONG_MAX == Drop.HINGE, "the hold runs from the last row (less a margin) to the hinge")
check(X.HOLD_LAT > Drop.LANES[2] and X.HOLD_LAT < 35 / 2, "the hold takes the cargo lanes and fits the 35 m hold")
check(X.HOLD_Y_MIN < Drop.FLOOR and X.HOLD_Y_MAX < 16, "the hold is the deck up to under the roof")
local ship = { x = 100, y = 20, z = 200, sx = 0, sz = 1, lx = 1, lz = 0 }
local function at(along, lat, up) return X.Aboard(ship, 100 + lat, 20 + up, 200 + along) end
check(at(0, 0, 6) and at(Drop.ROWS[1], -Drop.LANES[2], Drop.HOLD_UP) and at(Drop.ROWS[#Drop.ROWS], Drop.LANES[2], Drop.HOLD_UP),
    "every cargo slot is aboard")
check(not at(Drop.HINGE + 1, 0, 6) and not at(Drop.LIP, 0, 0) and not at(Drop.HINGE + 10, 0, 3), "the ramp is not aboard")
check(not at(X.HOLD_ALONG_MIN - 1, 0, 6) and not at(0, X.HOLD_LAT + 1, 6) and not at(0, 0, 0) and not at(0, 0, 30), "outside the box is not aboard")

-- 2. The phase machine.
local function setup()
    now, serial, objects, calls = 0, 0, { me = { odf = "avtank", team = 1, alive = true, pos = V(0, 20, 0) } }, {}
    local finished = 0
    X.Configure({
        forEachHuman = function(fn) for _, h in ipairs({ "me", "friend" }) do if objects[h] then fn(h) end end end,
        mark = function(h) record("mark", h) end, objective = function(c) record("objective", c) end,
        finish = function() finished = finished + 1; record("finish") end,
    })
    return function() return finished end
end
local finished = setup()
local s = {}
check(X.Begin(s, { anchor = { x = 0, z = 0 }, team = 1 }) and s.phase == "fly" and count("BuildObject", "avdropc") == 1, "begin builds the flying hull")
local f = s.ship
check(math.abs((0 - f.x) * f.sx + (0 - f.z) * f.sz - 55) < 1e-6 or (0 - f.x) * f.sx + (0 - f.z) * f.sz >= 55,
    "the stern faces the anchor from at least the nearest candidate distance")
now = 8; X.Update(s)
check(count("SetTransform") == 1 and s.phase == "fly", "the hull is flown each frame")
now = Drop.FLY_T; X.Update(s)
check(s.phase == "open" and count("BuildObject", "avdropo") == 1 and count("RemoveObject") == 1 and count("mark") == 1, "touchdown swaps in the open hull")
local function board(along) objects.me.pos = V(f.x + f.sx * along, f.y + 6, f.z + f.sz * along) end
board(0); objects.friend = { odf = "avtank", team = 2, alive = true, pos = V(f.x + 100, 20, f.z) }
now = now + 5; X.Update(s); now = now + 5; X.Update(s)
check(s.phase == "open", "one human still outside: it waits")
objects.friend.pos = V(f.x + f.sx * -10 + f.lx * 7, f.y + 6, f.z + f.sz * -10 + f.lz * 7)
X.Update(s); check(s.phase == "open", "everyone inside must hold for a moment")
now = now + X.BOARD_HOLD; X.Update(s)
check(s.phase == "closing" and count("BuildObject", "avdropx") == 1 and finished() == 0, "all aboard: the ramp closes")
now = now + Drop.CLOSE_T; X.Update(s); check(finished() == 0, "the ramp is still settling")
now = now + X.CLOSE_SETTLE + 0.01; X.Update(s)
check(s.phase == "ended" and finished() == 1, "the result is requested once the ramp is shut")
now = now + 10; X.Update(s); check(finished() == 1, "and never again")

-- 2b. The ramp does not wait forever: after OPEN_TIMEOUT it closes on whoever is aboard, or when nobody is alive.
do
    finished = setup()
    local t = {}
    X.Begin(t, { anchor = { x = 0, z = 0 }, team = 1 })
    now = now + Drop.FLY_T; X.Update(t)
    local g = t.ship
    objects.friend = { odf = "avtank", team = 2, alive = true, pos = V(g.x + 100, 20, g.z) }
    objects.me.pos = V(g.x + 100, 20, g.z + 10)
    now = now + X.OPEN_TIMEOUT + 1; X.Update(t)
    check(t.phase == "open", "nobody aboard after the timeout: it keeps waiting")
    objects.me.pos = V(g.x, g.y + 6, g.z)
    X.Update(t)
    check(t.phase == "closing" and finished() == 0, "one aboard, one stuck outside after the timeout: the ramp closes")
    local u = {}
    X.Begin(u, { anchor = { x = 0, z = 0 }, team = 1 })
    now = now + Drop.FLY_T; X.Update(u)
    objects.me.alive, objects.friend.alive = false, false
    now = now + X.OPEN_TIMEOUT - 1; X.Update(u)
    check(u.phase == "open", "nobody alive before the timeout: it waits")
    now = now + 2; X.Update(u)
    check(u.phase == "closing", "nobody alive after the timeout: the ramp closes")
    objects.me.alive, objects.friend = true, nil
end

-- 3. A guest (not the leader) does nothing to the hull.
finished = setup()
X.Configure({ isLeader = function() return false end, finish = function() record("finish") end })
s = { phase = "open", ship = f, team = 1, t0 = 0 }
X.Update(s)
check(#calls == 0 and s.phase == "open", "a guest's Update never builds, moves or ends")

-- 4. A load rebuilds the phase.
finished = setup()
s = {}
X.Begin(s, { anchor = { x = 0, z = 0 } }); now = Drop.FLY_T; X.Update(s)
local stale = s.hull
X.OnLoad(s); X.Update(s)
check(s.phase == "open" and s.hull ~= stale and not IsValid(stale) and count("BuildObject", "avdropo") == 2, "a load while open rebuilds it open")
s.phase, s.closeAt = "closing", now
X.OnLoad(s); X.Update(s)
check(s.phase == "ended" and finished() == 1, "a load while closing ends")
local before = #calls
X.OnLoad(s); X.Update(s)
check(#calls == before, "an ended extraction stays ended")

-- 5. Sounds are observed from the hulls, on every peer.
finished = setup()
X.OnLoad(nil)
serial = serial + 1; objects[serial] = { odf = "avdropc", team = 1, alive = true, pos = V(0, 20, 200) }
X.Observe(nil)
check(count("StartSound") == 0, "the descent roar waits until it ends at touchdown")
now = Drop.FLY_T - Drop.DESCEND_LEN + 0.1; X.Observe(nil)
check(count("StartSound", "crddesc.wav") == 1, "descend cue")
serial = serial + 1; objects[serial] = { odf = "avdropo", team = 1, alive = true, pos = V(0, 20, 200) }
now = now + 1; X.Observe(nil); X.Observe(nil)
check(count("StartSound", "crddoor.wav") == 1, "door cue once for the open hull")
serial = serial + 1; objects[serial] = { odf = "avdropx", team = 1, alive = true, pos = V(0, 20, 200) }
now = now + 1; X.Observe(nil)
check(count("StartSound", "crddoor.wav") == 2, "door cue again for the closing hull")
now = now + 5; X.Observe(nil); check(count("StartSound") == 3, "nothing plays twice")
-- 6. The leader announces the ship frame; a guest flies its own local copy of the flying hull along that plan (it
--    cannot move the leader's), and removes it at touchdown.
finished = setup()
local announced = nil
X.Configure({ announce = function(sh) announced = sh end })
local ls = {}
check(X.Begin(ls, { anchor = { x = 0, z = 0 }, team = 1 }) and announced == ls.ship, "begin announces the ship frame")
local stranded = ls.hull
local built = GetPosition(stranded)
check(count("SetTransform") == 0, "a single-player leader builds the flying hull in place")
-- on a guest the leader's copy is parked about 490 m up (the engine caps a new object's replicated height)
local vis = {}
X.Configure({ exu = { SetEntityVisible = function(h, v) vis[h] = v; return true end } })
objects[stranded].pos = V(built.x, 20 + 490, built.z); built = GetPosition(stranded)
X.OnLoad(nil)
now = 10
local plan = { x = announced.x, y = announced.y, z = announced.z, sx = announced.sx, sz = announced.sz,
    lx = announced.lx, lz = announced.lz, prof = announced.prof }
X.GuestFly(plan)
now = 10 + Drop.FLY_T / 2; X.Observe(nil)
local mine = serial
check(count("BuildObject", "avdropc") == 2 and objects[mine].odf == "avdropc" and objects[mine].team == 1,
    "a guest builds its own flying hull")
local up, back = Drop.Offsets(announced, Drop.FLY_T / 2)
local p = GetPosition(mine)
check(math.abs(p.y - (announced.y + up)) < 1e-6 and math.abs(p.z - (announced.z + announced.sz * back)) < 1e-6,
    "the guest's hull flies the plan")
check(count("SetTransform", stranded) == 0 and GetPosition(stranded).y == built.y, "the leader's copy is left alone")
X.Observe(nil)
check(count("BuildObject", "avdropc") == 2, "it is built once")
check(vis[stranded] == false, "the guest hides the leader's parked flying hull")
check(vis[mine] == nil, "the guest never hides its own hull")
now = 10 + Drop.FLY_T + 0.1; X.Observe(nil); X.Observe(nil)
check(not IsValid(mine) and count("RemoveObject", mine) == 1, "the guest's hull goes at touchdown")
-- a load mid-flight removes the guest's hull
now = 50; X.GuestFly(plan); now = 51; X.Observe(nil)
local again = serial
check(IsValid(again) and objects[again].odf == "avdropc", "the guest flies again")
X.OnLoad(nil)
check(not IsValid(again), "a load removes the guest's hull")
now = 52; X.Observe(nil)
check(serial == again, "and nothing flies after the load")
-- a mission result mid-flight (Observe stops with the mission's Update) removes the guest's hull
now = 60; X.GuestFly(plan); now = 61; X.Observe(nil)
local ended = serial
check(IsValid(ended) and objects[ended].odf == "avdropc", "the guest flies before the result")
X.StopGuest()
check(not IsValid(ended) and count("RemoveObject", ended) == 1, "a mission result removes the guest's hull")
X.StopGuest()
check(count("RemoveObject", ended) == 1, "stopping twice removes it once")

-- 7. A network leader builds the flying hull out of sight (the guests' copy never moves), then sets it to its pose.
finished = setup()
X.Configure({ isNetwork = function() return true end })
local ns, buildY = {}, nil
local baseBuild = BuildObject
BuildObject = function(odf, team, m) if odf == "avdropc" then buildY = m.y end; return baseBuild(odf, team, m) end
check(X.Begin(ns, { anchor = { x = 0, z = 0 }, team = 1 }), "a network leader begins")
local firstY = nil
for _, c in ipairs(calls) do if c[1] == "BuildObject" and c[2] == "avdropc" then firstY = true end end
local nh = ns.hull
local up0 = Drop.Offsets(ns.ship, 0)
BuildObject = baseBuild
check(buildY and buildY > ns.ship.y + Drop.HIDE_UP - 1, "the network leader builds the flying hull out of sight")
check(firstY and count("SetTransform", nh) == 1 and math.abs(GetPosition(nh).y - (ns.ship.y + up0)) < 1e-6,
    "the network leader's hull is set to its real pose after the build")
X.Configure({})
print("CRExtract: " .. checks .. " checks passed")
