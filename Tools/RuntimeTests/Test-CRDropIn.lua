-- Dropship insertion (Scripts/CRDropIn.lua): pure choreography, then the runtime against engine mocks.
-- Verifies script decisions only: no Redux physics, floor collision or SDF animation.
package.path = "Scripts/?.lua;" .. package.path
local checks = 0
local function check(value, message)
    assert(value, message)
    checks = checks + 1
end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end

local function V(x, y, z) return { x = x, y = y, z = z } end
_G.SetVector = V
package.loaded.CRDropIn = nil
local Drop = require("CRDropIn")

-- 1. Hold slots: humans first, alternating lanes, front row first; six rows per lane.
do
    local a1, l1 = Drop.Slot(1)
    local a2, l2 = Drop.Slot(2)
    check(a1 == 6 and l1 == -7 and a2 == 6 and l2 == 7, "row 1 is CR04Drop's player/wingman spot")
    local seen = {}
    for j = 1, 12 do
        local along, lat = Drop.Slot(j)
        check(along and lat, "slot " .. j .. " exists")
        local key = along .. ":" .. lat
        check(not seen[key], "slot " .. j .. " is unique")
        seen[key] = true
        check(math.abs(lat) + 3 < 35 / 2, "slot " .. j .. " fits the 35 m hold")
        check(along < Drop.HINGE, "slot " .. j .. " is inside the hold, not on the ramp")
    end
    check(Drop.Slot(13) == nil and Drop.Slot(0) == nil, "the hold takes 12")
end

-- 2. Poses at key times are pure functions of the plan and the clock.
local ship = { x = 100, z = 200, y = 20, sx = 0, sz = 1, lx = 1, lz = 0, delay = 2.5 }
do
    local up, back = Drop.Offsets(ship, 0)
    check(near(up, Drop.START_UP) and near(back, Drop.START_BACK), "waiting ships hold at the start pose")
    up, back = Drop.Offsets(ship, 2.5)
    check(near(up, 320) and near(back, 260), "the descent starts at its delay")
    up, back = Drop.Offsets(ship, 2.5 + 8)
    check(near(up, 40) and near(back, 65), "halfway down: k^3 and k^2 of the start pose")
    up, back = Drop.Offsets(ship, Drop.Touchdown(ship))
    check(near(up, 0) and near(back, 0), "touchdown is on the spot")
    up, back = Drop.Offsets(ship, 99)
    check(near(up, 0) and near(back, 0), "a landed ship stays on the spot")
    check(Drop.Touchdown(ship) == 18.5 and Drop.Stage(ship, 18.4) == "fly" and Drop.Stage(ship, 18.5) == "landed",
        "stage switches at touchdown")
    local x, y, z = Drop.HullPos(ship, 2.5)
    check(near(x, 100) and near(y, 340) and near(z, 460), "hull starts up and out behind its stern")
    x, y, z = Drop.HoldPos(ship, 6, -7, Drop.Touchdown(ship))
    check(near(x, 93) and near(y, 20 + Drop.HOLD_UP) and near(z, 206), "a carried craft rides its slot on the deck")
    local hx, hy, hz, dx, dz = Drop.HoldPos(ship, 6, -7, 5)
    local sx, sy, sz = Drop.HullPos(ship, 5)
    check(near(hy - sy, Drop.HOLD_UP) and near(hx - sx, -7) and near(hz - sz, 6), "carried craft travel with the hull")
    check(dx == ship.sx and dz == ship.sz, "carried craft face the ramp")
    local ships = { { delay = 0 }, ship }
    check(near(Drop.ReleaseTime(ships, 2), 2.5 + 16 + 2.6), "release follows the last ship's ramps")
    up, back = Drop.LiftOffsets(4)
    check(near(up, 24) and near(back, -9.6), "lift-off climbs and noses forward")
    local flat = function() return 20 end
    local _, deckIn = Drop.Deck(ship, 10, 0, flat)
    local _, deckMid = Drop.Deck(ship, 32, 0, flat)
    local _, deckLip = Drop.Deck(ship, Drop.LIP, 0, flat)
    check(near(deckIn, 24.5) and deckMid < deckIn and deckMid > 20 and near(deckLip, 20), "deck: floor, ramp, ground")
    local ex, _, ez = Drop.ExitPos(ship, 6, -7, flat)
    check(near(ex, 93) and ez - 200 > Drop.LIP, "a load sets a carried craft down past the lip")
    local _, _, ez2 = Drop.ExitPos(ship, -2, 7, flat)
    check(ez2 > ez, "rear rows are set down behind the front rows")
end

-- 3. Sites: deterministic, sterns toward the anchors, the flattest unblocked candidate wins.
do
    local bumpy = function(x, z) return 20 + math.sin(x * 0.05) * 3 + math.cos(z * 0.03) * 4 end
    local anchors = { { x = 1916, z = 100683 }, { x = 1908, z = 100764 } }
    local a, d1 = Drop.Sites(anchors, bumpy)
    local b, d2 = Drop.Sites(anchors, bumpy)
    check(d1 == d2 and #a == 2, "same inputs, same anchor distance")
    for i = 1, 2 do
        for _, k in ipairs({ "x", "z", "y", "sx", "sz", "lx", "lz" }) do check(a[i][k] == b[i][k], "same inputs, same plan") end
    end
    for i = 1, 2 do
        -- the anchor lies d metres out along the stern, give or take the side-by-side slide
        local f = a[i]
        local out = (anchors[i].x - f.x) * f.sx + (anchors[i].z - f.z) * f.sz
        check(near(out, d1, 1e-6), "ship " .. i .. " stern faces its anchor at d")
        check(near(f.sx * f.lx + f.sz * f.lz, 0), "stern and lateral are perpendicular")
    end
    local apart = math.sqrt((a[1].x - a[2].x) ^ 2 + (a[1].z - a[2].z) ^ 2)
    check(apart > 2 * Drop.SHIP_GAP - 1, "two ships stand apart")
    local blockedFirst = function(x, z) return math.abs(x - a[1].x) < 1 and math.abs(z - a[1].z) < 1 end
    local c = Drop.Sites(anchors, bumpy, blockedFirst)
    check(not (near(c[1].x, a[1].x) and near(c[1].z, a[1].z)), "a blocked site is not chosen")
    local one = Drop.Sites({ { x = 0, z = 0 } }, function() return 5 end, nil, { x = 0, z = 1 })
    check(#one == 1 and near(one[1].lz, 1) and one[1].y == 5, "a single anchor uses the given lateral line")
end

-- 5. Ship profiles: the default stays avdrop, svdrop and cvdrop carry their build-script numbers.
do
    local P = Drop.PROFILES
    local a = P.avdrop
    check(Drop.DEFAULT == "avdrop" and Drop.Profile() == a and Drop.Profile({}) == a and Drop.Profile({ prof = "nope" }) == a,
        "no profile means avdrop")
    check(a.flying == "avdropa" and a.landed == "avdropo" and a.closing == "avdropx" and a.climbing == "avdropt" and a.hinge == 24.0 and a.lip == 40.3
        and a.floor == 4.5 and a.slope == 0.2925 and a.holdUp == 6.0 and a.exit == 52.0 and a.clearR == 45.0 and a.face == -1
        and a.gap == Drop.SHIP_GAP and a.rows == Drop.ROWS and a.lanes == Drop.LANES and a.path == Drop.PATH,
        "the avdrop profile is the module's original constants")
    check(a.dist[1] == 55 and a.dist[2] == 65 and a.dist[3] == 75 and a.scan.along == 40 and a.scan.lat == 18,
        "avdrop's site search is unchanged")
    check(Drop.PROFILE_ORDER[1] == "avdrop" and Drop.IdOf("svdrop") == 2 and Drop.IdOf("cvdrop") == 3 and Drop.IdOf("bvdrop") == 4, "wire ids")
    local bv = P.bvdrop
    check(bv.flying == "bvdropa" and bv.landed == "bvdropo" and bv.closing == "bvdropx" and bv.climbing == "bvdropt", "bvdrop has its own ODF set")
    for k, v in pairs(a) do
        if k ~= "name" and k ~= "flying" and k ~= "landed" and k ~= "closing" and k ~= "climbing" then
            check(bv[k] == v, "bvdrop shares avdrop's geometry: " .. k)
        end
    end
    for _, name in ipairs(Drop.PROFILE_ORDER) do
        local p = P[name]
        check(p.name == name and p.landed == name:gsub("drop$", "dropo")
            and p.closing == name:gsub("drop$", "dropx"), name .. " ODF names follow the <ship>o/x set")
        local pods = name == "avdrop" or name == "bvdrop"   -- swinging engine pods: a descent and a climb clip of their own
        check(p.flying == name:gsub("drop$", pods and "dropa" or "dropc")
            and p.climbing == name:gsub("drop$", pods and "dropt" or "dropc"), name .. " flies in and out with its ramps shut")
        check(p.floor == 4.5 and p.holdUp > p.floor and p.slope > 0.29 and p.slope < 0.30, name .. ": 4.5 m deck, 16.3 deg ramp")
        local reach = p.lip - p.hinge
        check(near(reach, p.floor / p.slope, 1.3), name .. ": lip is where the 16.3 deg ramp meets the ground (plus 1 m)")
        check(p.exit > p.lip + 10 and p.clearR > p.lip and p.dist[1] > p.lip + 10, name .. ": exit, clear radius and sites are past the lip")
        check(near(p.exit - p.lip, 11.7, 1e-6) and near(p.clearR - p.lip, 4.7, 1e-6) and near(p.dist[1] - p.lip, 14.7, 0.4),
            name .. ": same margins as avdrop")
        for k = 2, #p.path do check(p.path[k] > p.path[k - 1], name .. ": lane legs ascend") end
        check(p.path[2] == p.hinge and p.path[4] > p.lip and p.path[#p.path] > p.path[4], name .. ": lane legs cross the hinge and the lip")
        check(p.gap > 0 and near(p.gap, Drop.SHIP_GAP * p.width / 77.4, 1e-9), name .. ": gap scales with the hull width")
        check(p.face == (name == "cvdrop" and 1 or -1), name .. ": the bow points away from a stern ramp, toward a bow ramp")
        -- every slot is inside the hold
        local n, seen = #p.rows * #p.lanes, {}
        for j = 1, n do
            local along, lat = Drop.Slot(j, p)
            check(along and lat and not seen[along .. ":" .. lat], name .. ": slot " .. j .. " exists and is unique")
            seen[along .. ":" .. lat] = true
            check(along < p.hinge - 4 and math.abs(lat) + 4 < p.width / 2, name .. ": slot " .. j .. " is in the hold")
        end
        check(Drop.Slot(n + 1, p) == nil and Drop.Slot(0, p) == nil, name .. ": the hold takes " .. n)
    end
    check(near(P.svdrop.hinge, 39.1) and near(P.cvdrop.hinge, 16.0) and near(P.svdrop.width, 56.8) and near(P.cvdrop.width, 73.2),
        "hinge and hull widths are the build reports'")
    check(near(P.svdrop.lip, 39.1 + 16 * math.cos(math.asin(4.5 / 16)) + 0.94, 0.05), "svdrop lip from the 16 m ramp")
    check(near(P.cvdrop.lip, 16.0 + 16 * math.cos(math.asin(4.5 / 16)) + 0.94, 0.05), "cvdrop lip from the 16 m ramp")
    -- svdrop: the recycler sits at the ramp end, the tanks forward of it; each unit clear of the next
    local sv = P.svdrop
    local rs = sv.slots.recycler
    local half = 54.46 / 2
    check(rs.lat == 0 and rs.along + half <= sv.hinge - 1.1 and rs.along - half > sv.rows[1] + 8.39 / 2 + 1.0,
        "svdrop: recycler between the ramp and the first tank row")
    check(sv.rows[#sv.rows] - 8.39 / 2 > -38 and sv.holdUp + 14.64 < 20.5, "svdrop: tanks inside the bulkhead, recycler under the roof")
    check(5.5 + 8.56 / 2 < 16 and 5.5 - 8.56 / 2 > 0, "svdrop: tank lanes inside the 32 m hold")
    -- cvdrop: the recycler is nearest the bow ramp, four tanks abreast deeper in
    local cv = P.cvdrop
    local cs = cv.slots.recycler
    check(cs.along + 16.26 / 2 <= 14.3 and cs.along - 16.26 / 2 > cv.rows[1] + 8.63 / 2 + 1.0, "cvdrop: recycler ahead of the tank row")
    local worst = 0
    for _, lat in ipairs(cv.lanes) do worst = math.max(worst, math.abs(lat) + 7.73 / 2) end
    check(worst < 18 and cv.holdUp + 8.34 < 15.5, "cvdrop: four tanks abreast fit the 36 m hold, recycler under the roof")
    check(cv.lanes[1] > 9 and cv.lanes[2] < -9, "cvdrop: the outer lanes fill first")
    -- the deck follows each ship's own hinge and lip
    local flat = function() return 20 end
    for _, name in ipairs({ "svdrop", "cvdrop" }) do
        local p = P[name]
        local fr = { x = 0, z = 0, y = 20, sx = 0, sz = 1, lx = 1, lz = 0, prof = name }
        local _, inHold = Drop.Deck(fr, p.hinge - 1, 0, flat)
        local _, mid = Drop.Deck(fr, p.hinge + 8, 0, flat)
        local _, atLip = Drop.Deck(fr, p.lip, 0, flat)
        check(near(inHold, 24.5) and near(mid, 24.5 - 8 * p.slope) and near(atLip, 20), name .. ": deck: floor, ramp, ground")
        local _, hy = Drop.HoldPos(fr, p.rows[1], p.lanes[1], Drop.Touchdown(fr))
        check(near(hy, 20 + p.holdUp), name .. ": carried craft ride holdUp over the landing spot")
        local x, _, z = Drop.ExitPos(fr, p.rows[1], p.lanes[1], flat)
        check(near(z, p.exit) and near(x, p.lanes[1]), name .. ": the first row is set down at the profile's exit")
    end
    -- bow first: the approach comes from the side the bow does not point to, and the lift-off noses forward
    local fa = { x = 0, z = 0, y = 0, sx = 0, sz = 1, lx = 1, lz = 0 }
    local fc = { x = 0, z = 0, y = 0, sx = 0, sz = 1, lx = 1, lz = 0, prof = "cvdrop" }
    local _, ba = Drop.Offsets(fa, 0)
    local _, bc = Drop.Offsets(fc, 0)
    check(near(ba, Drop.START_BACK) and near(bc, -Drop.START_BACK), "cvdrop comes in the other way round")
    local _, la = Drop.LiftOffsets(4, fa)
    local _, lc = Drop.LiftOffsets(4, fc)
    check(near(la, -9.6) and near(lc, 9.6), "cvdrop lifts off the other way round")
    -- Sites: profile distances, footprint and the frames carry the profile
    local bumpy = function(x, z) return 20 + math.sin(x * 0.05) * 3 + math.cos(z * 0.03) * 4 end
    for _, name in ipairs({ "svdrop", "cvdrop" }) do
        local p = P[name]
        local fr, d = Drop.Sites({ { x = 1916, z = 100683 } }, bumpy, nil, nil, p)
        local ok = false
        for _, c in ipairs(p.dist) do ok = ok or d == c end
        check(ok and fr[1].prof == name, name .. ": the site distance is one of the profile's, the frame names the profile")
        local out = (1916 - fr[1].x) * fr[1].sx + (100683 - fr[1].z) * fr[1].sz
        check(near(out, d, 1e-6) and d > p.lip + 10, name .. ": the anchor lies past the ramp lip")
        local two = Drop.Sites({ { x = 1916, z = 100683 }, { x = 1908, z = 100764 } }, bumpy, nil, nil, p)
        check(math.sqrt((two[1].x - two[2].x) ^ 2 + (two[1].z - two[2].z) ^ 2) > 2 * p.gap - 1, name .. ": two ships stand apart by the profile gap")
    end
    local plain = Drop.Sites({ { x = 1916, z = 100683 } }, bumpy)
    local named = Drop.Sites({ { x = 1916, z = 100683 } }, bumpy, nil, nil, P.avdrop)
    check(plain[1].x == named[1].x and plain[1].z == named[1].z, "no profile in Sites is avdrop")
end

-- 4. Runtime against engine mocks.
local now, objects, nextId, calls, log, masks, camera, owned
local function dist2(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end
local function count(name, odf)
    local n = 0
    for _, c in ipairs(calls) do if c[1] == name and (odf == nil or c[2] == odf) then n = n + 1 end end
    return n
end
local function locked() return next(masks) ~= nil end
-- the "FIRE CONTROLS LOCKED" overlay (CRLockBadge) as the fake EXU sees it
local overlay = {}
local function badge() return overlay.visible == true and overlay.caption == "FIRE CONTROLS LOCKED" end

-- opts: noExu, noShips, network, leader (default true), team (default 1), player (default 3), turbulence
local function reset(opts)
    opts = opts or {}
    now, objects, nextId, calls, log, masks = 0, {}, 0, {}, {}, {}
    camera = { ready = 0, finish = 0, cancel = false }
    owned = {}
    local function add(odf, pos, label)
        nextId = nextId + 1
        objects[nextId] = { odf = odf, pos = pos, vel = V(0, 0, 0), label = label, health = 500, max = 1000 }
        return nextId
    end
    -- stock misn04 layout (Missions/misn04cr.bzn), on flat ground at y 20
    add("avrec4", V(1933, 20, 100685), "avrecy-1_recycler")
    add("avmuf4", V(1899, 20, 100681), "avmuf0_factory")
    add("player", V(1908, 20, 100764), "player-1_hover")
    add("avfigh", V(1915, 20, 100770), "avfigh0_wingman")
    add("avtank", V(1950, 20, 100780), "guest_tank")
    _G.GetTime = function() return now end
    _G.GetTeamNum = function(h) return h == 3 and 1 or h == 5 and 2 or 0 end -- the player 1, the guest 2
    _G.GetTerrainHeightAndNormal = function() return 20, V(0, 1, 0) end
    _G.BuildDirectionalMatrix = function(p, d) return { pos = V(p.x, p.y, p.z), dir = d } end
    _G.IsValid = function(h) return h ~= nil and objects[h] ~= nil end
    _G.IsBuilding = function() return false end
    _G.IsCraft = function() return true end
    _G.GetPosition = function(h) local p = objects[h].pos; return V(p.x, p.y, p.z) end
    _G.GetVelocity = function(h) local v = objects[h].vel; return V(v.x, v.y, v.z) end
    _G.SetTransform = function(h, m)
        if opts.network and not opts.leaderSim then
            check(owned[h], "a peer moved an object it does not own: " .. tostring(objects[h].label or objects[h].odf))
        end
        calls[#calls + 1] = { "SetTransform", objects[h].label or objects[h].odf }
        objects[h].pos = V(m.pos.x, m.pos.y, m.pos.z)
        objects[h].dir = m.dir
    end
    _G.SetVelocity = function(h, v) objects[h].vel = V(v.x, v.y, v.z) end
    _G.SetCurHealth = function(h, v) objects[h].health = v end
    _G.GetMaxHealth = function(h) return objects[h].max end
    _G.BuildObject = function(odf, team, where)
        calls[#calls + 1] = { "BuildObject", odf, team }
        if opts.noShips and odf:find("^avdrop") then return nil end
        local id = add(odf, where.pos or where)
        objects[id].dir = where.dir
        owned[id] = true   -- a peer owns (and may move) what it builds itself
        return id
    end
    _G.RemoveObject = function(h) calls[#calls + 1] = { "RemoveObject", objects[h].odf }; objects[h] = nil end
    _G.Stop = function(h, priority)   -- Stop brakes a hovercraft; the mock simply halts it
        calls[#calls + 1] = { "Stop", objects[h].label, priority }
        objects[h].vel = V(0, 0, 0)
        objects[h].gotoPoint, objects[h].command = nil, nil
    end
    -- mock AI: a Goto point-target is driven by step() until the unit is within 2 m
    _G.AiCommand = { NONE = 0, STOP = 1, GO = 3 }
    _G.GetCurrentCommand = function(h) return objects[h] and objects[h].command or 0 end
    _G.Goto = function(h, target, priority)
        calls[#calls + 1] = { "Goto", objects[h].label, priority, target, #calls + 1 }
        objects[h].gotoPoint, objects[h].command = V(target.x, target.y, target.z), AiCommand.GO
    end
    _G.GetOdf = function(h) return objects[h].odf end
    _G.IsOdf = function(h, odf) return objects[h].odf == odf end
    _G.AllObjects = function()
        local list = {}
        for h in pairs(objects) do list[#list + 1] = h end
        local i = 0
        return function() i = i + 1; return list[i] end
    end
    _G.ObjectsInRange = nil
    package.loaded.CRDropIn = nil
    local D = require("CRDropIn")
    local exu = not opts.noExu and {
        CONTROL = { ALL = 4095 },
        SetPlayerControlMask = function(owner, mask)
            if opts.maskRefuses then return false end -- an older bundled EXU refuses multiplayer
            masks[owner] = mask; return true
        end,
        GetPlayerControlState = function() return { reason = "multiplayer-unsupported" } end,
        ClearPlayerControlMask = function(owner) masks[owner] = nil end,
        SetEntityVisible = function(h, v) entityVisible[h] = v; return true end,
        HoldRemotePose = function(h, m) if HOLD_SINK then return HOLD_SINK(h, m) end return false end,
    } or nil
    entityVisible = {}
    overlay = {}
    if exu then
        for _, f in ipairs({ "CreateOverlayElement", "AddOverlay2D", "SetOverlayZOrder", "SetOverlayMetricsMode",
            "AddOverlayElementChild", "SetOverlayTextFont", "SetOverlayMaterial", "SetOverlayParameter",
            "SetOverlayPosition", "SetOverlayDimensions", "SetOverlayTextCharHeight", "SetOverlayTextColor",
            "ShowOverlayElement", "HideOverlay", "RemoveOverlayElementChild", "DestroyOverlayElement",
            "RemoveOverlay2D" }) do exu[f] = function() return true end end
        exu.CreateOverlay = function() overlay.created = true; return true end
        exu.SetOverlayCaption = function(_, text) overlay.caption = text; return true end
        exu.ShowOverlay = function() overlay.visible = overlay.created; return true end
        exu.DestroyOverlay = function() overlay.created, overlay.visible = false, false; return true end
    end
    local player = opts.player or 3
    local state = {}
    D.Configure({
        present = function(op, ...) calls[#calls + 1] = { "present", op, ... }; D.Apply(state, op, ...) end,
        isLeader = function() return opts.leader ~= false end,
        isNetwork = function() return opts.network == true end,
        myTeam = function() return opts.team or 1 end,
        player = function() return player end,
        forEachHuman = function(fn) fn(3); if opts.network then fn(5) end end,
        exu = exu, owner = "mission:test-drop",
        turbulence = opts.turbulence,
        log = function(line) log[#log + 1] = line end,
        cameraReady = function() camera.ready = camera.ready + 1 end,
        cameraObject = function(base, r, u, f, target)
            check(camera.ready > camera.finish, "CameraObject without a ready camera")
            check(objects[base] and objects[target], "camera on a missing object")
            camera.frames = (camera.frames or 0) + 1
            if target == base then camera.podFrames = (camera.podFrames or 0) + 1 end
        end,
        cameraFinish = function() camera.finish = camera.finish + 1 end,
        cameraCancelled = function() return camera.cancel end,
    })
    D.Reset()
    return D, state
end

local function spec(teams)
    local pr, pf, pw = objects[1].pos, objects[2].pos, objects[4].pos
    return { exclude = { [1] = true, [2] = true, [3] = true, [4] = true }, ships = {
        { anchor = { x = (pr.x + pf.x) / 2, z = (pr.z + pf.z) / 2 }, delay = 0, cargo = {
            { h = 1, goal = { x = pr.x, z = pr.z }, along = 0, lat = -8 },
            { h = 2, goal = { x = pf.x, z = pf.z }, along = 2, lat = 10 } } },
        { anchor = { x = objects[3].pos.x, z = objects[3].pos.z }, delay = 2.5, crew = teams or { 1 },
            cargo = { { h = 4, goal = { x = pw.x, z = pw.z } } } },
    } }
end

local function step(D, s, dt, onTick)
    now = now + dt
    for _, o in pairs(objects) do
        o.pos = V(o.pos.x + o.vel.x * dt, o.pos.y, o.pos.z + o.vel.z * dt)
    end
    for _, o in pairs(objects) do
        if o.gotoPoint then
            local dx, dz = o.gotoPoint.x - o.pos.x, o.gotoPoint.z - o.pos.z
            local len = math.sqrt(dx * dx + dz * dz)
            if len < 2 then
                o.gotoPoint, o.command, o.vel = nil, nil, V(0, 0, 0)
            else
                o.vel = V(dx / len * 9, 0, dz / len * 9)
            end
        end
    end
    if onTick then onTick() end
    return D.Update(s)
end

-- 4a. Offline: the full landing, release and lift-off (CR04Drop's sequence).
do
    local D, s = reset()
    check(D.Begin(s, spec()) == true, "the leader begins the drop")
    check(D.Update(s) == true, "the drop holds the stock start while ships descend")
    check(count("BuildObject", "avdropa") == 2 and count("BuildObject", "apcamr") == 1, "two flying ships, one camera pod")
    check(camera.ready == 1 and masks["mission:test-drop"] == 4095, "camera up and controls locked at once")
    check(badge(), "the FIRE CONTROLS LOCKED overlay shows while locked")
    do -- an abort mid-drop must take the badge down with the mask
        local D2, s2 = reset()
        D2.Begin(s2, spec()); D2.Update(s2)
        check(badge(), "badge up before the abort")
        for _ = 1, 30 * 5 do step(D2, s2, 1 / 30) end
        check(objects[3].pos.y > 100, "the player is aloft before the abort")
        D2.Abort(s2)
        check(not locked() and not badge(), "an abort clears the mask and the badge")
        check(camera.finish == 1, "an abort mid-drop finishes the drop camera")
        check(objects[3].pos.y < 40 and objects[1].pos.y < 40, "an abort mid-drop sets the carried craft down")
        for _, o in pairs(objects) do check(not o.odf:find("^avdrop") and o.odf ~= "apcamr", "abort leaves no ship or pod") end
        check(s2.phase == "done" and D2.Update(s2) == false, "an aborted drop holds nothing")
        D, s = reset(); D.Begin(s, spec()); D.Update(s)
    end
    check(s.crew[1].ship == 2 and s.crew[1].along == 6 and s.crew[1].lat == -7, "the player rides row 1 of the personnel ship")
    check(s.lead.cargo[3].along == 6 and s.lead.cargo[3].lat == 7, "the wingman takes the next lane slot")
    local inFlight, released
    for _ = 1, 30 * 60 do
        local hold = step(D, s, 1 / 30)
        if now > 5 and now < 6 then inFlight = objects[3].pos.y end
        if not hold and not released then released = now; break end
    end
    check(inFlight and inFlight > 100, "the player rides the descending ship")
    check(objects[1].health == 1000 and objects[3].health == 1000, "carried craft are kept whole")
    check(count("BuildObject", "avdropo") == 2, "both ships swapped to the landed model")
    check(released and released >= 16 + 2.5 + 2.6 - 0.05 and released < 16 + 2.5 + 2.6 + 0.2,
        "release follows the second ship's ramps")
    check(not locked() and camera.finish == 1 and count("RemoveObject", "apcamr") == 1, "release: unlock, camera, pod")
    check(not badge(), "release hides the overlay")
    check(camera.frames > 0, "the shared camera follows the personnel ship")
    check((camera.podFrames or 0) == 0, "offline the camera never looks down at its own pod (no nav-beacon flash on a hull swap)")
    for _ = 1, 30 * 120 do
        step(D, s, 1 / 30, function() objects[3].pos = V(objects[3].pos.x, 20, objects[3].pos.z + 0.5) end)
        if s.phase == "done" then break end
    end
    local goals = { ["avrecy-1_recycler"] = V(1933, 0, 100685), ["avmuf0_factory"] = V(1899, 0, 100681),
        ["avfigh0_wingman"] = V(1915, 0, 100770) }
    for label, g in pairs(goals) do
        local at
        for _, c in ipairs(calls) do
            if c[1] == "Goto" and c[2] == label and c[3] == 0 and dist2(c[4], g) < 5 then at = c[5]; break end
        end
        check(at, label .. " is sent to its spot with a priority 0 Goto")
        for i, c in ipairs(calls) do
            check(not (i > at and c[1] == "SetTransform" and c[2] == label), label .. " is not turned or moved after the hand-back")
        end
    end
    check(dist2(objects[1].pos, V(1933, 0, 100685)) < 5 and dist2(objects[2].pos, V(1899, 0, 100681)) < 5,
        "recycler and factory park on their stock spots")
    check(objects[1].pos.y < 40, "recycler is back on the ground")
    check(s.phase == "done" and count("BuildObject", "avdropx") == 2 and count("BuildObject", "avdropt") == 2, "both ships close their ramps and leave")
    for _, o in pairs(objects) do check(not o.odf:find("^avdrop"), "no ship left behind") end
    check(D.Update(s) == false, "done stays done")
end

-- 4b. Offline skip: both ships touch down at once; the ramps still take OPEN_T.
do
    local D, s = reset()
    D.Begin(s, spec())
    for _ = 1, 30 * 3 do step(D, s, 1 / 30) end
    camera.cancel = true
    step(D, s, 1 / 30)
    check(count("BuildObject", "avdropo") == 2, "skip touches both ships down")
    local released
    for _ = 1, 30 * 5 do if not step(D, s, 1 / 30) then released = now; break end end
    check(released and released < 3 + 2.6 + 0.2, "skip still waits only for the ramps")
    check(not locked() and camera.finish == 1, "skip unlocks and finishes the camera")
end

-- 4c. A save mid-drop: ships gone, AI cargo on its spot, the player set down past the ramp, unlocked.
do
    local D, s = reset()
    D.Begin(s, spec())
    for _ = 1, 30 * 8 do step(D, s, 1 / 30) end
    masks = {}   -- EXU masks are not saved
    D.OnLoad(s)
    check(D.Update(s) == false, "a loaded drop does not hold the mission")
    for _, o in pairs(objects) do check(not o.odf:find("^avdrop") and o.odf ~= "apcamr", "no ship survives the load") end
    check(s.phase == "done" and not locked() and camera.finish == 0, "finished, unlocked, no camera popped")
    check(dist2(objects[1].pos, V(1933, 0, 100685)) < 1 and objects[1].pos.y < 25, "recycler set down on its spot")
    check(objects[3].pos.y < 25 and objects[3].pos.y > 20, "the player is set down, not left in the air")
    local f = s.ships[2]
    local out = (objects[3].pos.x - f.x) * f.sx + (objects[3].pos.z - f.z) * f.sz
    check(out > Drop.LIP, "the player is set down past the ramp lip")
end

-- 4d. No EXU control mask: the landing still plays.
do
    local D, s = reset({ noExu = true })
    D.Begin(s, spec())
    check(D.Update(s) == true, "landing plays without the mask")
    local found
    for _, line in ipairs(log) do if line:find("control lock unavailable") then found = true end end
    check(found, "missing mask is logged")
end

-- 4e. Ship art missing: fail closed, nothing sent, the stock opening runs.
do
    local D, s = reset({ noShips = true })
    check(D.Begin(s, spec()) == false and D.Update(s) == false, "no ships, no hold")
    check(s.phase == "done" and not locked() and camera.ready == 0 and count("present") == 0, "stock opening untouched")
end

-- 4f. Network leader: the plan goes out as numbers, the mask locks this peer, the camera cannot be skipped
--     through the module (the mission's CameraCancelled is false in network games).
do
    local D, s = reset({ network = true, leaderSim = true })
    D.Begin(s, spec({ 1, 2, 3, 4 }))
    check(masks["mission:test-drop"] == 4095, "the mask locks the leader in co-op too")
    check(badge(), "the overlay shows in co-op too")
    local ships, crew, go = 0, 0, 0
    for _, c in ipairs(calls) do
        if c[1] == "present" then
            for i = 3, #c do check(type(c[i]) == "number", "plan events carry numbers only") end
            if c[2] == "DropShip" then ships = ships + 1 elseif c[2] == "DropCrew" then crew = crew + 1 else go = go + 1 end
        end
    end
    check(ships == 2 and crew == 4 and go == 1, "DropShip x2, DropCrew per human, one DropGo")
    local lats = {}
    for team = 1, 4 do
        local c = s.crew[team]
        check(c and c.ship == 2, "team " .. team .. " rides the personnel ship")
        lats[c.along .. ":" .. c.lat] = true
    end
    local n = 0; for _ in pairs(lats) do n = n + 1 end
    check(n == 4, "four humans, four slots")
    check(s.lead.cargo[3].along == -10, "the wingman rides behind four humans")
end

-- 4g. Network guest: applies the leader's plan, pins only its own craft, builds nothing, cannot advance time.
do
    local D, s = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    local plan = {
        { "DropShip", 1, 2, 1900, 100600, 20, 0, -1, 1, 0, 0 },
        { "DropShip", 2, 2, 1910, 100700, 20, 0, -1, 1, 0, 2.5 },
        { "DropCrew", 1, 2, 6, -7 }, { "DropCrew", 2, 2, 6, 7 },
        { "DropGo" },
    }
    D.Apply(s, "DropShip", 1, 2, 0 / 0, 0, 0, 0, 1, 1, 0, 0)
    check(s.ships == nil, "a NaN plan field is rejected")
    D.Apply(s, "DropShip", 3, 2, 0, 0, 0, 0, 1, 1, 0, 0)
    check(s.ships == nil, "an out-of-range ship index is rejected")
    for _, e in ipairs(plan) do D.Apply(s, unpack(e)) end
    check(s.go and s.t0 == 0, "DropGo starts this peer's clock")
    local pins = 0
    camera.cancel = true -- a guest skip never reaches the module; even if it did, a guest has no lead
    for _ = 1, 30 * 10 do
        step(D, s, 1 / 30)
        pins = count("SetTransform")
    end
    check(pins > 0 and count("present") == 0, "guest pins its craft and sends nothing")
    local flying = 0
    for _, c in ipairs(calls) do
        if c[1] == "BuildObject" then
            check(c[2] == "avdropa" and c[3] == 1, "a guest builds only local flying ships, got " .. tostring(c[2]))
            flying = flying + 1
        end
    end
    check(flying == 2, "a guest builds one local flying copy per ship, got " .. flying)
    check(s.t0 == 0 and not s.released, "a guest cannot move the shared timeline")
    local x, y, z = Drop.HoldPos(s.ships[2], 6, 7, now)
    check(near(objects[5].pos.x, x) and near(objects[5].pos.y, y) and near(objects[5].pos.z, z),
        "the guest rides its own slot at the plan's pose")
    local held = true
    for _ = 1, 30 * 12 do held = step(D, s, 1 / 30) end
    check(s.released and held == false, "the guest releases at the plan's time")
    for _ = 1, 30 * 100 do step(D, s, 1 / 30); if s.phase == "done" then break end end
    check(s.phase == "done", "a guest that never sees the closing ships stops waiting")
    local after = count("SetTransform")
    step(D, s, 1)
    check(count("SetTransform") == after, "a released guest no longer pins")
    -- an incomplete plan never strands a peer
    local D2, s2 = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    D2.Apply(s2, "DropCrew", 2, 2, 6, 7)
    D2.Apply(s2, "DropGo")
    check(s2.phase == "done" and D2.Update(s2) == false, "a plan missing its ships is dropped, not held")
end

-- 4i. A guest that applies DropGo late joins at the leader's clock; a skewed clock is capped and still drops.
do
    local plan = {
        { "DropShip", 1, 2, 1900, 100600, 20, 0, -1, 1, 0, 0 },
        { "DropShip", 2, 2, 1910, 100700, 20, 0, -1, 1, 0, 2.5 },
        { "DropCrew", 2, 2, 6, 7 },
    }
    local D, s = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    now = 30
    for _, e in ipairs(plan) do D.Apply(s, unpack(e)) end
    D.Apply(s, "DropGo", 25)   -- sent 5 s ago: still holding
    check(s.go and s.t0 == 25, "a slightly late DropGo starts the clock at the leader's elapsed time")
    D, s = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    now = 40
    for _, e in ipairs(plan) do D.Apply(s, unpack(e)) end
    D.Apply(s, "DropGo", 10)   -- 30 s by this peer's clock: skew, not a real stall
    check(s.go and s.phase == "drop" and s.t0 == 40 - 5 and locked(), "a skewed clock is capped at MAX_LATE and still drops")
end

-- 4j. An invalid plan is rejected before anything is built or sent.
do
    local D, s = reset()
    local bad = spec()
    bad.ships[2].anchor.x = 0 / 0
    check(D.Begin(s, bad) == false and s.phase == "done", "a NaN anchor aborts the drop")
    check(count("present") == 0 and count("BuildObject") == 0 and not locked(), "no Drop event sent, nothing built")
    D, s = reset()
    bad = spec()
    bad.ships[1].delay = "soon"
    check(D.Begin(s, bad) == false and count("present") == 0, "a non-numeric delay aborts the drop")
end

-- 4k. A recovered (post-load) drop removes ships only by ODF: a stale saved handle may name anything.
do
    local D, s = reset()
    D.Begin(s, spec())
    for _ = 1, 30 * 4 do step(D, s, 1 / 30) end
    local hull1 = s.lead.hulls[1].h
    s.lead.hulls[1].h = 5      -- stale: now a tank (guest_tank)
    s.lead.pod = 4             -- stale: now the wingman
    D.OnLoad(s)
    D.Update(s)
    check(objects[5] ~= nil and objects[4] ~= nil, "stale hull and pod handles are not removed")
    check(objects[hull1] == nil, "the real ship is still removed by the ODF sweep")
end

-- 4l. A failing SetTransform or BuildObject does not break the opening.
do
    local D, s = reset()
    D.Begin(s, spec())
    _G.SetTransform = function() error("boom") end
    local ok = pcall(function() for _ = 1, 30 * 25 do step(D, s, 1 / 30) end end)
    check(ok and s.released, "SetTransform errors are contained")
    D, s = reset()
    local base, built = _G.BuildObject, 0
    _G.BuildObject = function(...) built = built + 1; if built == 3 then error("no pod") end return base(...) end
    check(D.Begin(s, spec()) == false and s.phase == "done", "an error while building aborts the drop")
    for _, o in pairs(objects) do check(not o.odf:find("^avdrop"), "an aborted start leaves no ship behind") end
    check(count("present") == 0 and not locked(), "an aborted start sends nothing")
end

-- 4h. Determinism: two runs of the same plan put every carried craft at the same place at the same time.
do
    local function trace()
        local D, s = reset()
        D.Begin(s, spec())
        local out = {}
        for i = 1, 30 * 20 do
            step(D, s, 1 / 30)
            if i % 30 == 0 then out[#out + 1] = string.format("%.6f,%.6f,%.6f", objects[3].pos.x, objects[3].pos.y, objects[3].pos.z) end
        end
        return table.concat(out, ";")
    end
    check(trace() == trace(), "the same plan replays the same poses")
end

-- 4h. An older bundled EXU refuses the mask in co-op: logged, and the drop still runs pinned.
do
    local D, s = reset({ network = true, leaderSim = true, maskRefuses = true })
    D.Begin(s, spec({ 1, 2, 3, 4 }))
    check(not locked(), "a refused mask leaves nothing set")
    check(not badge(), "a refused mask shows no overlay: fire is not locked")
    local logged = false
    for _, l in ipairs(log) do if tostring(l):find("control lock unavailable", 1, true) then logged = true end end
    check(logged, "a refused mask is logged")
    check(s.phase ~= "done", "the drop goes on without the mask")
end

-- 4m. svdrop (CCA, stern ramp): the whole opening with the recycler in its named slot and a crew of one.
local function shipSpec(profile, teams)
    local pr, pp = objects[1].pos, objects[3].pos
    return { profile = profile, exclude = { [1] = true, [2] = true, [3] = true, [4] = true }, ships = {
        { anchor = { x = (pr.x + pp.x) / 2, z = (pr.z + pp.z) / 2 }, delay = 0, crew = teams or { 1 },
            cargo = { { h = 1, goal = { x = pr.x, z = pr.z }, slot = "recycler" } } },
    } }
end
local function hullDir(odf)
    for h, o in pairs(objects) do if o.odf == odf then return o.dir end end
end
-- 4l. keepClear: a point the mission builds on at the landing (misns1's stock turr1/turr2) vetoes a site within
-- 45 m like an object would, so the ship does not come down on top of what spawns there.
do
    local function sitePlan(spec)
        local D, s = reset()
        check(D.Begin(s, spec) == true, "keepClear: the leader begins the drop")
        local plan
        for _, c in ipairs(calls) do if c[1] == "present" and c[2] == "DropShip" then plan = c end end
        return plan[5], plan[6]
    end
    local x0, z0 = sitePlan(shipSpec("svdrop"))
    local spec = shipSpec("svdrop")
    spec.keepClear = { { x = x0, z = z0 }, { x = 0 / 0, z = 1 }, "junk" }
    local x1, z1 = sitePlan(spec)
    check(math.sqrt((x1 - x0) ^ 2 + (z1 - z0) ^ 2) >= 45, "keepClear: no site within 45 m of a keep-clear point")
end

for _, name in ipairs({ "svdrop", "cvdrop" }) do
    local P = Drop.PROFILES[name]
    local D, s = reset()
    check(D.Begin(s, shipSpec(name)) == true, name .. ": the leader begins the drop")
    check(D.Update(s) == true and count("BuildObject", name .. "c") == 1 and count("BuildObject", "avdropa") == 0,
        name .. ": one flying ship of the profile's art, holding the stock start")
    local plan
    for _, c in ipairs(calls) do if c[1] == "present" and c[2] == "DropShip" then plan = c end end
    check(#plan == 13 and plan[#plan] == Drop.IdOf(name), name .. ": the DropShip event carries the profile id last")
    check(s.ships[1].prof == name and s.lead.prof.name == name, name .. ": the leader's plan is the profile's")
    check(s.lead.cargo[1].along == P.slots.recycler.along and s.lead.cargo[1].lat == 0, name .. ": the recycler takes its named slot")
    check(s.crew[1].along == P.rows[1] and s.crew[1].lat == P.lanes[1], name .. ": the crew takes the profile's first slot")
    -- facing: the bow points away from a stern ramp, toward a bow ramp
    local f = s.ships[1]
    local d0 = hullDir(name .. "c")
    check(d0.x == P.face * f.sx and d0.z == P.face * f.sz, name .. ": the hull faces " .. (P.face > 0 and "the exit" or "away from the exit"))
    local released
    for _ = 1, 30 * 60 do
        local hold = step(D, s, 1 / 30)
        if now > 5 and now < 6 then
            check(objects[3].pos.y > 100 and near(objects[3].pos.y - objects[1].pos.y, 0, 1e-6), name .. ": cargo and crew ride the ship")
        end
        if not hold then released = now; break end
    end
    check(released and near(released, 16 + 2.6, 0.2), name .. ": release follows the ramps")
    check(count("BuildObject", name .. "o") == 1 and hullDir(name .. "o").x == P.face * f.sx, name .. ": landed model faces the same way")
    for _ = 1, 30 * 120 do
        step(D, s, 1 / 30, function() objects[3].pos = V(objects[3].pos.x, 20, objects[3].pos.z + 0.5) end)
        if s.phase == "done" then break end
    end
    check(s.phase == "done" and count("BuildObject", name .. "x") == 1, name .. ": the ramps fold and the ship leaves")
    for _, o in pairs(objects) do check(not o.odf:find("^[asc]vdrop") and o.odf ~= "apcamr", name .. ": no ship left behind") end
    check(dist2(objects[1].pos, V(1933, 0, 100685)) < 5, name .. ": the recycler parks on its stock spot")
    local at
    for _, c in ipairs(calls) do
        if c[1] == "Goto" and c[2] == "avrecy-1_recycler" and c[3] == 0 and dist2(c[4], V(1933, 0, 100685)) < 5 then at = c[5]; break end
    end
    check(at, name .. ": the recycler is handed back to its AI with a Goto to its spot")
    for i, c in ipairs(calls) do
        check(not (i > at and c[1] == "SetTransform" and c[2] == "avrecy-1_recycler"), name .. ": the recycler is not turned after the hand-back")
    end
    check(not locked(), name .. ": released")
end

-- 4n. A guest learns the profile from the plan: it pins at the profile's hold height; avdrop plans stay ten numbers.
do
    local D, s = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    D.Apply(s, "DropShip", 1, 1, 1900, 100600, 20, 0, -1, 1, 0, 0, 9)
    check(s.ships == nil, "an unknown profile id is rejected")
    D.Apply(s, "DropShip", 1, 1, 1900, 100600, 20, 0, -1, 1, 0, 0, 1.5)
    check(s.ships == nil, "a fractional profile id is rejected")
    D.Apply(s, "DropShip", 1, 1, 1900, 100600, 20, 0, -1, 1, 0, 0, 2)
    D.Apply(s, "DropCrew", 2, 1, Drop.PROFILES.svdrop.rows[1], Drop.PROFILES.svdrop.lanes[1])
    D.Apply(s, "DropGo")
    check(s.go and s.ships[1].prof == "svdrop", "the guest applies the svdrop plan")
    for _ = 1, 30 * 4 do step(D, s, 1 / 30) end
    local x, y, z = Drop.HoldPos(s.ships[1], Drop.PROFILES.svdrop.rows[1], Drop.PROFILES.svdrop.lanes[1], now)
    check(near(objects[5].pos.x, x) and near(objects[5].pos.y, y) and near(objects[5].pos.z, z), "the guest rides the svdrop hold")
    local up = Drop.Offsets(s.ships[1], now)
    check(near(y - 20 - up, Drop.PROFILES.svdrop.holdUp), "the guest holds at svdrop's hold height")
    local D2, s2 = reset({ network = true, leaderSim = true })
    D2.Begin(s2, spec({ 1, 2 }))
    for _, c in ipairs(calls) do
        if c[1] == "present" and c[2] == "DropShip" then check(#c == 12, "an avdrop DropShip event is unchanged on the wire") end
    end
    local D3, s3 = reset({ network = true, leaderSim = true })
    D3.Begin(s3, shipSpec("svdrop", { 1, 2, 3, 4 }))
    check(s3.crew[4] and s3.crew[4].along == Drop.PROFILES.svdrop.rows[2], "four humans take the two tank rows of the svdrop hold")
    local D4, s4 = reset({ network = true, leaderSim = true })
    D4.Begin(s4, shipSpec("cvdrop", { 1, 2, 3, 4 }))
    local lats = {}
    for t = 1, 4 do lats[s4.crew[t].lat] = true; check(s4.crew[t].along == Drop.PROFILES.cvdrop.rows[1], "cvdrop crew share one row") end
    local n = 0; for _ in pairs(lats) do n = n + 1 end
    check(n == 4, "four humans abreast in the cvdrop hold")
    local D5, s5 = reset()
    check(D5.Begin(s5, shipSpec("nosuchdrop")) == false and s5.phase == "done" and count("BuildObject") == 0 and count("present") == 0,
        "an unknown profile name fails closed")
end

-- 4o. A recovered svdrop drop removes its own ships by ODF.
do
    local D, s = reset()
    D.Begin(s, shipSpec("svdrop"))
    for _ = 1, 30 * 4 do step(D, s, 1 / 30) end
    masks = {}
    D.OnLoad(s)
    check(D.Update(s) == false and s.phase == "done", "a loaded svdrop drop finishes")
    for _, o in pairs(objects) do check(not o.odf:find("^svdrop") and o.odf ~= "apcamr", "no svdrop survives the load") end
    check(dist2(objects[1].pos, V(1933, 0, 100685)) < 1, "the recycler is set down on its spot")
end

-- 4p. Dropship sounds: descend, door open, door close and take-off roar, once per ship per drop, on every peer.
--     The engine loop is the ODFs' soundAmbient (checked by Validate-CampaignRepository's file rules, not here).
local function recorder(cues)
    return function(file, where, prio, loop, vol)
        -- cues are unattached 2D one-shots (the engine drops an attached one beyond 150 m of the camera)
        cues[#cues + 1] = { file = file, t = now, where = where, prio = prio, loop = loop, vol = vol,
            plain = where == nil and loop == false and type(vol) == "number" and vol == math.floor(vol) and vol >= 35 and vol <= 100 }
    end
end
local function ofFile(cues, file)
    local out = {}
    for _, c in ipairs(cues) do if c.file == file then out[#out + 1] = c end end
    return out
end
-- 4p-0. Cue volume by distance: full inside SOUND_NEAR, falling to SOUND_MIN at SOUND_FAR.
do
    local V0 = Drop.CueVolume
    check(V0(nil) == 100 and V0(60) == 100 and V0(400) == 35 and V0(1000) == 35, "cue volume: unknown/near is 100, far is 35")
    local mid = V0(230)
    check(mid > 35 and mid < 100 and math.floor(mid) == mid, "cue volume: in between at 230 m, got " .. tostring(mid))
end
-- 4p-1. The leader (offline here; a co-op leader runs the same code): the cues are unattached one-shots, volume 35..100.
do
    local D, s = reset()
    local cues = {}
    _G.StartSound = recorder(cues)
    D.Begin(s, spec())
    for _ = 1, 30 * 200 do
        step(D, s, 1 / 30, function() objects[3].pos = V(objects[3].pos.x, 20, objects[3].pos.z + 0.5) end)
        if s.phase == "done" then break end
    end
    _G.StartSound = nil
    local S = Drop.SOUNDS
    local desc, door, leave = ofFile(cues, S.descend), ofFile(cues, S.door), ofFile(cues, S.leave)
    check(#cues == 8 and #desc == 2 and #door == 4 and #leave == 2, "leader: descend x2, door x4, leave x2, got " .. #cues)
    for i = 1, 2 do
        local td = Drop.Touchdown(s.ships[i])
        check(desc[i].plain and near(desc[i].t, td - Drop.DESCEND_LEN, 0.1), "leader: descent roar ends at touchdown, on the flying hull")
        check(door[i].plain and near(door[i].t, td, 0.1), "leader: the opening door sounds at touchdown on the landed hull")
        check(door[2 + i].plain, "leader: the closing door cue is a plain 2D one-shot")
        check(leave[i].plain and near(leave[i].t - door[2 + i].t, Drop.CLOSE_T, 0.1), "leader: the take-off roar follows the ramps by CLOSE_T")
    end
    for i = 2, #cues do check(cues[i - 1].t <= cues[i].t, "leader: cues are in time order") end
    check(D.Update(s) == false and #cues == 8, "no cue repeats once the drop is done")
    -- offline skip: the descent is never heard, the doors and take-off still are
    local D2, s2 = reset()
    local c2 = {}
    _G.StartSound = recorder(c2)
    D2.Begin(s2, spec())
    for _ = 1, 30 * 3 do step(D2, s2, 1 / 30) end
    camera.cancel = true
    for _ = 1, 30 * 200 do
        step(D2, s2, 1 / 30, function() objects[3].pos = V(objects[3].pos.x, 20, objects[3].pos.z + 0.5) end)
        if s2.phase == "done" then break end
    end
    _G.StartSound = nil
    check(#ofFile(c2, S.descend) == 0 and #ofFile(c2, S.door) == 4 and #ofFile(c2, S.leave) == 2, "a skipped descent plays no roar")
    -- no StartSound: nothing is played and nothing breaks
    local D3, s3 = reset()
    D3.Begin(s3, spec())
    for _ = 1, 30 * 200 do
        step(D3, s3, 1 / 30, function() objects[3].pos = V(objects[3].pos.x, 20, objects[3].pos.z + 0.5) end)
        if s3.phase == "done" then break end
    end
    check(s3.phase == "done", "no StartSound: the drop still runs")
    -- a failing StartSound is contained
    local D4, s4 = reset()
    _G.StartSound = function() error("no audio") end
    D4.Begin(s4, spec())
    for _ = 1, 30 * 200 do
        step(D4, s4, 1 / 30, function() objects[3].pos = V(objects[3].pos.x, 20, objects[3].pos.z + 0.5) end)
        if s4.phase == "done" then break end
    end
    _G.StartSound = nil
    check(s4.phase == "done", "a failing StartSound does not break the drop")
end
-- 4p-2. A guest cues from its own clock and the replicated hulls (it builds nothing itself).
local function guestRun(replicate)
    local D, s = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    for _, e in ipairs({
        { "DropShip", 1, 2, 1900, 100600, 20, 0, -1, 1, 0, 0 }, { "DropShip", 2, 2, 1910, 100700, 20, 0, -1, 1, 0, 2.5 },
        { "DropCrew", 2, 2, 6, 7 }, { "DropGo" } }) do D.Apply(s, unpack(e)) end
    local cues, hulls = {}, {}
    _G.StartSound = recorder(cues)
    local closeAt = 30
    for _ = 1, 30 * 200 do
        step(D, s, 1 / 30, replicate and function()
            for i = 1, s.n do
                local ship, t = s.ships[i], now - s.t0
                local want = t < Drop.Touchdown(ship) and "avdropa" or (now < closeAt and "avdropo" or "avdropx")
                local x, y, z = Drop.HullPos(ship, math.min(t, Drop.Touchdown(ship)))
                if not hulls[i] or hulls[i].odf ~= want then
                    if hulls[i] then objects[hulls[i].h] = nil end
                    nextId = nextId + 1
                    objects[nextId] = { odf = want, pos = V(x, y, z), vel = V(0, 0, 0) }
                    hulls[i] = { h = nextId, odf = want }
                else
                    objects[hulls[i].h].pos = V(x, y, z)
                end
            end
        end)
        if s.phase == "done" then break end
    end
    _G.StartSound = nil
    return cues, s, D
end
do
    local S = Drop.SOUNDS
    local cues, s = guestRun(true)
    local desc, door, leave = ofFile(cues, S.descend), ofFile(cues, S.door), ofFile(cues, S.leave)
    check(#cues == 8 and #desc == 2 and #door == 4 and #leave == 2, "guest: descend x2, door x4, leave x2, got " .. #cues)
    for i = 1, 2 do
        local td = Drop.Touchdown(s.ships[i])
        check(desc[i].plain and near(desc[i].t, td - Drop.DESCEND_LEN, 0.1), "guest: descent roar on the replicated flying hull")
        check(door[i].plain and near(door[i].t, td, 0.1), "guest: the opening door at touchdown on the landed hull")
        check(door[2 + i].plain and door[2 + i].t >= 30 and door[2 + i].t < 30 + Drop.SOUND_SCAN_T + 0.1,
            "guest: the closing door sounds when the closing hull appears")
        check(leave[i].plain and near(leave[i].t - door[2 + i].t, Drop.CLOSE_T, 0.1), "guest: take-off roar CLOSE_T after the close")
    end
    check(s.phase == "done" and s.released, "the guest finishes once the take-off cue has played")
    -- without replicated hulls: the descent and the opening door sound at the plan's pose, the rest cannot be known
    local c2, s2 = guestRun(false)
    check(#c2 == 4 and #ofFile(c2, S.descend) == 2 and #ofFile(c2, S.door) == 2 and #ofFile(c2, S.leave) == 0,
        "guest without hulls: descend x2 and open door x2 at the plan's pose, got " .. #c2)
    for _, c in ipairs(c2) do check(c.plain, "guest without hulls: still an unattached 2D one-shot") end
    check(s2.phase == "done", "the guest does not wait forever for a take-off it cannot see")
    -- no StartSound: the guest releases on time, then waits (capped) for a lift-off it cannot see
    local D3, s3 = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    for _, e in ipairs({ { "DropShip", 1, 1, 1900, 100600, 20, 0, -1, 1, 0, 0 }, { "DropCrew", 2, 1, 6, 7 }, { "DropGo" } }) do D3.Apply(s3, unpack(e)) end
    for _ = 1, 30 * 30 do step(D3, s3, 1 / 30) end
    check(s3.released, "no StartSound: the guest releases at the plan's time")
    for _ = 1, 30 * 100 do step(D3, s3, 1 / 30); if s3.phase == "done" then break end end
    check(s3.phase == "done", "no StartSound: the guest's wait for the lift-off is capped")
    check(not _G.StartSound, "the test restored StartSound")
end

-- 4q. Network leader: a ship it will move is built HIDE_UP over its spot (the guests' frozen copy waits out of
--     sight), then set to its real pose; at lift-off the closing ship is rebuilt out of sight before it climbs.
do
    local D, s = reset({ network = true, leaderSim = true })
    local base, builds = _G.BuildObject, {}
    _G.BuildObject = function(odf, team, where)
        builds[#builds + 1] = { odf = odf, y = (where.pos or where).y }
        return base(odf, team, where)
    end
    D.Begin(s, spec({ 1, 2 }))
    local hidden = 0
    for _, b in ipairs(builds) do
        if b.odf == "avdropa" then check(b.y > 20 + Drop.HIDE_UP - 1, "a flying ship is built out of sight"); hidden = hidden + 1 end
    end
    check(hidden == 2, "two flying ships built out of sight, got " .. hidden)
    for _, o in pairs(objects) do
        if o.odf == "avdropa" then check(o.pos.y < 20 + Drop.HIDE_UP / 2, "the leader's flying ship is set to its real pose") end
    end
    for _ = 1, 30 * 120 do
        step(D, s, 1 / 30, function() objects[3].pos = V(objects[3].pos.x, 20, objects[3].pos.z + 0.5) end)
        if s.phase == "done" then break end
    end
    local low, high = 0, 0
    for _, b in ipairs(builds) do
        if b.odf == "avdropx" then low = low + (b.y < 20 + Drop.HIDE_UP - 1 and 1 or 100) end
        if b.odf == "avdropt" then high = high + (b.y > 20 + Drop.HIDE_UP - 1 and 1 or 100) end
    end
    check(low == 2 and high == 2, "each ship closes in sight and its climbing hull is built out of sight, got "
        .. low .. "/" .. high)
    check(s.phase == "done", "the network leader finishes the drop")
    for _, o in pairs(objects) do check(not o.odf:find("^avdrop"), "network leader: no ship left behind") end
    _G.BuildObject = base
end

-- 4r. A guest flies its own copy of each ship (the leader's waits out of sight), drops it at touchdown, and lifts
--     its own climbing copy once the leader's closing ship goes. The drop camera looks at the guest's copy.
do
    local D, s = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    for _, e in ipairs({
        { "DropShip", 1, 2, 1900, 100600, 20, 0, -1, 1, 0, 0 }, { "DropShip", 2, 2, 1910, 100700, 20, 0, -1, 1, 0, 2.5 },
        { "DropCrew", 2, 2, 6, 7 }, { "DropGo" } }) do D.Apply(s, unpack(e)) end
    local closeAt, reps = 30, {}
    local PARK = 490   -- the engine caps a new object's replicated height: a HIDE_UP build shows about 490 m up
    local function replica(i, odf, x, y, z)
        local r = reps[i]
        if r and r.odf == odf and objects[r.h] then objects[r.h].pos = V(x, y, z); return end
        if r and objects[r.h] then objects[r.h] = nil end
        nextId = nextId + 1
        objects[nextId] = { odf = odf, pos = V(x, y, z), vel = V(0, 0, 0) }
        reps[i] = { h = nextId, odf = odf }
    end
    local function leader()   -- what a leader's builds look like on this peer: never moved after the build
        for i = 1, s.n do
            local ship, t = s.ships[i], now - s.t0
            local x, y, z = Drop.HullPos(ship, Drop.Touchdown(ship))
            if t < Drop.Touchdown(ship) then
                local hx, hy, hz = Drop.HullPos(ship, 0)
                if not reps[i] then replica(i, "avdropa", hx, y + PARK, hz) end
            elseif now < closeAt then replica(i, "avdropo", x, y, z)
            elseif now < closeAt + Drop.CLOSE_T then replica(i, "avdropx", x, y, z)
            elseif reps[i] and objects[reps[i].h] and objects[reps[i].h].pos.y < 20 + PARK / 2 then
                replica(i, "avdropt", x, y + PARK, z)   -- the climbing hull, built out of sight
            end
        end
    end
    local function locals(odf)
        local n = 0
        for h, o in pairs(objects) do if o.odf == odf and owned[h] then n = n + 1 end end
        return n
    end
    for _ = 1, 30 * 4 do step(D, s, 1 / 30, leader) end
    check(locals("avdropa") == 2, "the guest flies two local ships, got " .. locals("avdropa"))
    local stand = D.StandIn(reps[1].h)
    check(stand ~= reps[1].h and owned[stand] and objects[stand].odf == "avdropa", "StandIn maps the hidden ship to the local copy")
    local _, y1 = Drop.HullPos(s.ships[1], now - s.t0)
    check(near(objects[stand].pos.y, y1, 1e-3), "the local copy flies the plan's pose")
    check(D.StandIn(5) == 5, "StandIn leaves other objects alone")
    check(D.StandIn(stand) == stand, "StandIn leaves the guest's own copy alone")
    check(entityVisible[reps[1].h] == false and entityVisible[reps[2].h] == false, "the guest hides the leader's parked ships")
    for h in pairs(entityVisible) do check(not owned[h], "the guest never hides its own ship") end
    for _ = 1, 30 * 20 do step(D, s, 1 / 30, leader) end
    check(locals("avdropa") == 0 and count("RemoveObject", "avdropa") == 2, "the local copies go at touchdown")
    check(D.StandIn(reps[1].h) == reps[1].h, "StandIn passes a landed ship through")
    check(s.released and s.phase ~= "done", "a released guest is still waiting for the lift-off")
    local seenClosing, lifted = false, false
    local mappedClose, standClose = false, true
    for _ = 1, 30 * 60 do
        step(D, s, 1 / 30, leader)
        if locals("avdropt") > 0 then
            seenClosing = true
            for h, o in pairs(objects) do if o.odf == "avdropt" and owned[h] and o.pos.y > 25 then lifted = true end end
            for i = 1, 2 do
                local r = reps[i]
                if r.odf == "avdropt" and objects[r.h] then
                    local st = D.StandIn(r.h)
                    if st ~= r.h then standClose = standClose and owned[st] and objects[st].odf == "avdropt" end
                    if st ~= r.h then mappedClose = true end
                end
            end
        end
        if s.phase == "done" then break end
    end
    check(mappedClose and standClose, "StandIn maps the leader's closing ship to the guest's lifting copy")
    check(seenClosing and lifted and count("BuildObject", "avdropt") == 2 and count("BuildObject", "avdropx") == 0,
        "the guest lifts two local ships, ramps shut")
    local hidOpen, hidClose = 0, 0
    for h, v in pairs(entityVisible) do
        if v == false and objects[h] and objects[h].odf == "avdropo" then hidOpen = hidOpen + 1 end
    end
    for i = 1, 2 do if reps[i].odf == "avdropt" and entityVisible[reps[i].h] == false then hidClose = hidClose + 1 end end
    check(hidOpen == 0, "the guest never hides a landed ship")
    check(hidClose == 2, "the guest hides the leader's parked closing ships, got " .. hidClose)
    check(s.phase == "done", "the guest finishes after its ships have gone")
    for h in pairs(objects) do check(not (owned[h] and objects[h].odf:find("^avdrop")), "no local ship left behind") end
    -- a reset mid-flight removes the guest's local ships
    local D2, s2 = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    for _, e in ipairs({ { "DropShip", 1, 1, 1900, 100600, 20, 0, -1, 1, 0, 0 }, { "DropCrew", 2, 1, 6, 7 }, { "DropGo" } }) do
        D2.Apply(s2, unpack(e))
    end
    for _ = 1, 30 * 2 do step(D2, s2, 1 / 30) end
    check(count("BuildObject", "avdropa") == 1, "the guest is flying its copy")
    D2.Reset()
    check(count("RemoveObject", "avdropa") == 1, "Reset removes the guest's local ship")
end

-- 5. Turbulence (api.turbulence): off is the plain descent; on is deterministic, rigid and ends smooth.
do
    local ts = { x = 100, z = 200, y = 20, sx = 0, sz = 1, lx = 1, lz = 0, delay = 2.5, i = 1 }
    local zero = true
    for t = 0, 30, 0.37 do
        local dy, dl, p, r, env = Drop.Wobble(1, t, ts)   -- this module instance has no api.turbulence
        if dy ~= 0 or dl ~= 0 or p ~= 0 or r ~= 0 or env ~= 0 then zero = false end
    end
    check(zero, "without turbulence the wobble is zero everywhere")
    local up, back = Drop.Offsets(ts, 9)
    local px, py, pz = Drop.HoldPos(ts, 6, -7, 9)
    local sx, sy, sz = Drop.SlotPose(ts, 6, -7, 9)
    local P = Drop.Pose(ts, 9)
    check(near(P.y, ts.y + up) and near(P.z, ts.z + ts.sz * back) and near(sx, px) and near(sy, py) and near(sz, pz),
        "turbulence nil: the pose and the slot are Offsets and HoldPos unchanged")
    local a1 = { Drop.Wobble(1, 7.3, ts, 1.5) }
    local a2 = { Drop.Wobble(1, 7.3, ts, 1.5) }
    local b = { Drop.Wobble(2, 7.3, ts, 1.5) }
    check(a1[1] == a2[1] and a1[2] == a2[2] and a1[3] == a2[3] and a1[4] == a2[4], "the wobble is deterministic")
    check(a1[1] ~= b[1] or a1[3] ~= b[3], "each ship index shakes differently")
    local dy0, dl0, p0, r0, e0 = Drop.Wobble(1, ts.delay, ts, 1)
    check(dy0 == 0 and dl0 == 0 and p0 == 0 and r0 == 0 and e0 == 0, "no wobble when the descent starts")
    local early = { Drop.Wobble(1, ts.delay + 0.02, ts, 1) }
    check(math.abs(early[1]) < 0.02 and math.abs(early[4]) < 0.005, "the wobble ramps in")
    local late = { Drop.Wobble(1, Drop.Touchdown(ts) - 0.05, ts, 1) }
    check(math.abs(late[1]) < 0.02 and math.abs(late[3]) < 0.001, "the wobble has all but faded just before touchdown")
    local td = { Drop.Wobble(1, Drop.Touchdown(ts), ts, 1) }
    check(td[1] == 0 and td[2] == 0 and td[3] == 0 and td[4] == 0 and td[5] == 0, "no wobble at touchdown, exactly")
    local landed = { Drop.SlotPose(ts, 6, -7, Drop.Touchdown(ts), 2) }
    local lx, ly, lz = Drop.HoldPos(ts, 6, -7, Drop.Touchdown(ts))
    check(near(landed[1], lx) and near(landed[2], ly) and near(landed[3], lz), "the landed slot is the plain slot")
    local amp, full, bound = 2, 0, true
    for t = ts.delay, Drop.Touchdown(ts), 0.05 do
        local dy, dl, p, r, env = Drop.Wobble(1, t, ts, amp)
        full = math.max(full, env)
        if math.abs(dy) > amp * Drop.WOBBLE_DY + 1e-9 or math.abs(dl) > amp * Drop.WOBBLE_DLAT + 1e-9
            or math.abs(p) > amp * Drop.WOBBLE_PITCH + 1e-9 or math.abs(r) > amp * Drop.WOBBLE_ROLL + 1e-9 then bound = false end
        -- the slot stays rigid inside the shaken hull: its coordinates on the hull's axes never change
        local Pp = Drop.Pose(ts, t, amp)
        local x, y, z, ax, ay, az = Drop.SlotPose(ts, -34, 7, t, amp)
        local dx, dy2, dz = x - Pp.x, y - Pp.y, z - Pp.z
        local along = dx * Pp.a[1] + dy2 * Pp.a[2] + dz * Pp.a[3]
        local lat = dx * Pp.l[1] + dy2 * Pp.l[2] + dz * Pp.l[3]
        local upc = dx * Pp.u[1] + dy2 * Pp.u[2] + dz * Pp.u[3]
        if not (near(along, -34, 1e-6) and near(lat, 7, 1e-6) and near(upc, Drop.PROFILES.avdrop.holdUp, 1e-6)
            and near(ax, Pp.a[1]) and near(ay, Pp.a[2]) and near(az, Pp.a[3])) then bound = false end
    end
    check(bound, "wobble stays inside its bounds and every slot stays rigid inside the hull")
    check(full > 0.99, "the shake reaches full strength during the descent")
end

-- 5b. A guest with turbulence: its own craft rides the shaken slot, the screen shakes and stops at the release.
do
    local quakes = { start = 0, update = {}, stop = 0 }
    _G.StartEarthquake = function(m) quakes.start = quakes.start + 1; quakes.mag = m end
    _G.UpdateEarthQuake = function(m) quakes.update[#quakes.update + 1] = m end
    _G.StopEarthquake = function() quakes.stop = quakes.stop + 1 end
    local plan = { { "DropShip", 1, 1, 1900, 100600, 20, 0, -1, 1, 0, 0 }, { "DropCrew", 2, 1, 6, 7 }, { "DropGo" } }
    local D, s = reset({ network = true, leader = false, team = 2, player = 5, turbulence = 1.5 })
    owned[5] = true
    for _, e in ipairs(plan) do D.Apply(s, unpack(e)) end
    check(quakes.start == 1 and quakes.mag == 1.5 * D.QUAKE_PER_AMP, "the drop starts one local earthquake")
    local differs, maxMag = false, 0
    for _ = 1, 30 * 20 do
        step(D, s, 1 / 30)
        if now < 15.5 then
            local x, y, z = D.SlotPose(s.ships[1], 6, 7, now)
            check(near(objects[5].pos.x, x) and near(objects[5].pos.y, y) and near(objects[5].pos.z, z),
                "the guest rides the shaken slot")
            local _, py = D.HoldPos(s.ships[1], 6, 7, now)
            if math.abs(py - y) > 0.01 then differs = true end
        end
    end
    for _, m in ipairs(quakes.update) do maxMag = math.max(maxMag, m) end
    check(differs, "the shaken slot differs from the plain one")
    check(#quakes.update > 100 and maxMag <= 1.5 * D.QUAKE_PER_AMP + 1e-9 and maxMag > 0.5, "the earthquake follows the envelope")
    check(s.released and quakes.stop == 1, "the earthquake stops once, at the release ")
    -- an abort mid-drop and a load also stop it
    local D2, s2 = reset({ network = true, leader = false, team = 2, player = 5, turbulence = 1.5 })
    owned[5] = true
    for _, e in ipairs(plan) do D2.Apply(s2, unpack(e)) end
    for _ = 1, 30 * 3 do step(D2, s2, 1 / 30) end
    local before = quakes.stop
    D2.Abort(s2)
    check(quakes.stop == before + 1, "an abort mid-drop stops the earthquake")
    D2.Abort(s2)
    check(quakes.stop == before + 1, "stopping is idempotent")
    local D3, s3 = reset({ network = true, leader = false, team = 2, player = 5, turbulence = 1.5 })
    owned[5] = true
    for _, e in ipairs(plan) do D3.Apply(s3, unpack(e)) end
    before = quakes.stop
    D3.OnLoad(s3)
    check(quakes.stop > before, "a load mid-drop stops a replayed earthquake")
    _G.StartEarthquake, _G.UpdateEarthQuake, _G.StopEarthquake = nil, nil, nil
end

-- 5c. The leader with turbulence: the hull and the cargo ride the same shake; a fixed cargo is set down on its goal.
do
    local D, s = reset({ turbulence = 1 })
    local sp = spec()
    sp.ships[2].cargo[1].fixed = true
    check(D.Begin(s, sp) == true, "the leader begins a shaken drop")
    local tilted = false
    for _ = 1, 30 * 12 do
        step(D, s, 1 / 30)
        for _, o in pairs(objects) do
            if o.odf == "avdropa" and o.dir and o.dir.y and math.abs(o.dir.y) > 1e-4 then tilted = true end
        end
    end
    check(tilted, "the flying hull pitches")
    for _ = 1, 30 * 30 do if not step(D, s, 1 / 30) then break end end
    check(s.released, "the shaken drop releases")
    local goal = s.lead.cargo[3].goal
    check(math.abs(objects[4].pos.x - goal.x) < 1 and math.abs(objects[4].pos.z - goal.z) < 1,
        "a fixed cargo is set down on its goal at the release")
    check(not s.lead.cargo[3].path, "a fixed cargo never drives")
end

-- 6. Drop.PARKED: ships already landed with their ramps down at DropGo (misn08's opening). No crew, no cargo, no camera.
do
    check(near(Drop.PARKED, -(Drop.FLY_T + Drop.OPEN_T)), "PARKED is minus flight plus ramp time")
    local ship = { x = 0, z = 0, y = 20, sx = 0, sz = 1, lx = 1, lz = 0, delay = Drop.PARKED }
    local up, back = Drop.Offsets(ship, 0)
    check(near(up, 0) and near(back, 0) and Drop.Stage(ship, 0) == "landed", "a parked ship is on the ground from t=0")
    check(near(Drop.ReleaseTime({ ship }, 1), 0, 1e-9), "a parked drop releases at once")
    local D, s = reset()
    local cues = {}
    _G.StartSound = recorder(cues)
    local pr, pf = objects[1].pos, objects[3].pos
    local ok = D.Begin(s, { exclude = {}, ships = {
        { anchor = { x = (pr.x + objects[2].pos.x) / 2, z = (pr.z + objects[2].pos.z) / 2 }, delay = D.PARKED },
        { anchor = { x = pf.x, z = pf.z }, delay = D.PARKED },
    } })
    check(ok and s.go and s.n == 2 and s.ships[1].delay == D.PARKED and s.ships[2].delay == D.PARKED, "two parked ships planned")
    check(next(s.crew or {}) == nil and #s.lead.cargo == 0, "no crew or cargo (the mission omits cameraReady, so no camera)")
    check(not locked(), "a parked DropGo takes no control mask (no one-frame lock or badge flash)")
    step(D, s, 1 / 30)
    check(s.released and not locked(), "released and unlocked on the first update")
    check(count("BuildObject", "avdropo") == 2 and not (s.lead.hulls[1].odf ~= "avdropo"), "the landed ODF is built on frame one")
    for i = 1, 2 do
        local h = s.lead.hulls[i].h
        check(objects[h].pos.y < 25, "ship " .. i .. " stands on the ground")
    end
    local S = Drop.SOUNDS
    check(#ofFile(cues, S.descend) == 0 and #ofFile(cues, S.door) == 0, "no descent or door-open cue at the start")
    for _ = 1, 30 * 120 do
        step(D, s, 1 / 30, function() objects[3].pos = V(objects[3].pos.x, 20, objects[3].pos.z + 0.5) end)
        if s.phase == "done" then break end
    end
    _G.StartSound = nil
    check(s.phase == "done", "the parked ships close, lift and finish")
    check(#ofFile(cues, S.descend) == 0 and #ofFile(cues, S.door) == 2 and #ofFile(cues, S.leave) == 2,
        "only the door-close and leave cues play (got door " .. #ofFile(cues, S.door) .. ")")
    for _, c in ipairs(ofFile(cues, S.door)) do check(c.plain and c.t > Drop.LIFT_AFTER, "the door cue is the closing one") end
    check(count("RemoveObject") >= 2 and not locked(), "ships gone, nothing locked")
end

-- 4s. Network game: every peer holds the OTHER players' crafts in their slots (OpenShim remote pose hold), never its
--     own, only until release; an older EXU without the call still drops.
do
    local D, s = reset({ network = true, leader = false, team = 2, player = 5 })
    owned[5] = true
    local holds = {}
    local plan = {
        { "DropShip", 1, 2, 1900, 100600, 20, 0, -1, 1, 0, 0 },
        { "DropShip", 2, 2, 1910, 100700, 20, 0, -1, 1, 0, 2.5 },
        { "DropCrew", 1, 2, 6, -7 }, { "DropCrew", 2, 2, 6, 7 },
        { "DropGo" },
    }
    for _, e in ipairs(plan) do D.Apply(s, unpack(e)) end
    HOLD_SINK = function(h, m) holds[#holds + 1] = { h = h, m = m, t = now } return true end
    for _ = 1, 30 * 5 do step(D, s, 1 / 30) end
    local own, other, bad = 0, 0, 0
    for _, c in ipairs(holds) do
        if c.h == 5 then own = own + 1 elseif c.h == 3 then other = other + 1 else bad = bad + 1 end
    end
    check(other >= 100 and own == 0 and bad == 0,
        "a guest holds only the other player's craft every frame (other " .. other .. ", own " .. own .. ")")
    local last = holds[#holds]
    local x, y, z = Drop.HoldPos(s.ships[2], 6, -7, last.t)
    check(last and near(last.m.pos.x, x) and near(last.m.pos.y, y) and near(last.m.pos.z, z),
        "the held pose is the other player's slot")
    for _ = 1, 30 * 60 do step(D, s, 1 / 30); if s.released then break end end
    check(s.released, "released")
    local n = #holds
    step(D, s, 1 / 30)
    check(#holds == n, "no holds after release")
    HOLD_SINK = nil
end

-- Every ship that can be in the air counts as moving, also the "c" hull of a save from before the pods could swing.
do
    local isOdf, odf = IsOdf, nil
    IsOdf = function(_, name) return name == odf end
    for name, prof in pairs(Drop.PROFILES) do
        for suffix, want in pairs({ a = prof.flying == name .. "a", c = true, x = true, t = prof.climbing == name .. "t", o = false }) do
            odf = name .. suffix
            check((Drop.IsMoving(1, prof) or false) == want, odf .. " moving: " .. tostring(want))
        end
    end
    IsOdf = isOdf
end

print(string.format("CRDropIn: %d checks passed", checks))
