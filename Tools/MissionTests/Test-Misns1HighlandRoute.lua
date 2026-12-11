-- BZR #1323: the misns1 highland route (Scripts/misns1cr.lua, "highland route"). Factory-built CCA combat craft take
-- crs1_canyon round the highland once the AIP is loaded, restored attack waves give their attack at the base front,
-- and nothing else changes. Mock engine (Tools/MissionTests/Misns1Fixture.lua): it checks the script's orders, not
-- Redux pathfinding. Run from the repository root:
--   lua5.1 Tools/MissionTests/Test-Misns1HighlandRoute.lua
assert(_VERSION == "Lua 5.1")
local F = dofile("Tools/MissionTests/Misns1Fixture.lua")
local checks = 0
local function check(ok, why) assert(ok, why); checks = checks + 1 end

local COLORADO, MUF, SVREC = "avrecy1_recycler", "avmuf1_factory", "svrecy2_recycler"
local PATH, END_X, END_Z = "crs1_canyon", 1880, 98730
local CINEMATIC_SECONDS = 70

local function setup(n, withPath)
    local w = F.reset()
    w.cavalry, w.route = 0, 0
    if withPath ~= false then w.pathPos[PATH] = {x = 3787, y = 189, z = 99980} end
    local p = {}
    for i = 1, n do p[i] = F.makePeer(i, i, n > 1, {}) end
    F.connect(); F.run(1); F.run(CINEMATIC_SECONDS)
    -- keep every human far from the factory and the route's end
    for _, q in ipairs(p) do F.place(q.player, 20 * q.id, 40) end
    return w, p, p[1].env.Save()
end
local function routed(peer, h)
    for _, c in ipairs(F.callsOf(peer, "Goto")) do
        if c[3] == PATH and (h == nil or c[2] == h) then return true end
    end
    return false
end
local function routedCount(peer)
    local n = 0
    for _, c in ipairs(F.callsOf(peer, "Goto")) do if c[3] == PATH then n = n + 1 end end
    return n
end
local function nearFactory(odf, dx)
    local f = F.posOf(MUF)
    return F.spawn(odf, 5, f.x + (dx or 30), f.z)
end
local function attacks(peer, h, target)
    local n = 0
    for _, c in ipairs(F.callsOf(peer, "Attack")) do
        if c[2] == h and (target == nil or c[3] == target) then n = n + 1 end
    end
    return n
end

-- ------------------------------------------------------------------ before the AIP: nothing is routed
local w, p, m = setup(1)
local early = nearFactory("bvtank")
F.run(2)
check(not m.coloradosafe and not m.safety1, "the AIP is not loaded yet")
check(not routed(p[1], early), "a factory unit before the AIP keeps its own orders")

-- ------------------------------------------------------------------ the AIP is loaded (Colorado lost: misn14 plan)
F.kill(COLORADO); F.run(2)
check(m.safety1 and F.last(p[1], "SetAIP")[2] == "crns1b.aip", "the body loaded crns1b.aip")
for _, b in ipairs(F.builds(p[1], 0, "bvscav")) do
    check(not routed(p[1], b.h), "scavengers built at the factory are not routed")
end
local raider = nearFactory("bvraz")
local turret = nearFactory("bvturr")
local far = F.spawn("bvtank", 5, F.posOf(MUF).x + 400, F.posOf(MUF).z)
local ours = F.spawn("svtank", 1, F.posOf(MUF).x + 20, F.posOf(MUF).z)
F.place(m.ef1, F.posOf(MUF).x + 10, F.posOf(MUF).z)
p[1].env.AddObject(m.ef1) -- an authored escort seen again near the factory
F.run(2)
check(routed(p[1], raider), "an AIP-built raider at the factory takes the canyon route")
local call
for _, c in ipairs(F.callsOf(p[1], "Goto")) do if c[2] == raider and c[3] == PATH then call = c end end
check(call[4] == 1, "the route order is uncommandable (priority 1) so the AIP does not take it back at once")
check(not routed(p[1], turret), "turrets are not routed")
check(not routed(p[1], far), "craft built away from the factory are not routed")
check(not routed(p[1], ours), "Soviet craft are never routed")
check(not routed(p[1], m.ef1), "the authored escorts are never routed")
check(not routed(p[1], early), "a unit from before the AIP is still not routed")

-- ------------------------------------------------------------------ restored wave one: routed, attack held to the base front
local mark = #p[1].calls
F.run(40)
local wave = {}
for _, b in ipairs(F.builds(p[1], mark)) do if b.where == MUF and (b.odf == "bvtank" or b.odf == "bvraz") then wave[#wave + 1] = b.h end end
check(#wave == 3, "wave one is three craft offline, got " .. #wave)
for _, h in ipairs(wave) do
    check(routed(p[1], h), "wave unit " .. h .. " takes the canyon route")
    check(attacks(p[1], h, SVREC) == 0, "wave unit " .. h .. " holds its attack while on the route")
end
check(#m.crcca.highland.units == 4, "four craft on the route (raider + wave), got " .. #m.crcca.highland.units)

-- ------------------------------------------------------------------ save and load keep the route; load-time callbacks are ignored
local saved = p[1].env.Save()
p[1].env.Load(saved)
local stray = nearFactory("bvtank", 40) -- the engine announcing an existing object during the load
F.run(2)
check(#m.crcca.highland.units == 4, "the route survives a load")
check(not routed(p[1], stray), "objects announced during a load are not routed")

-- ------------------------------------------------------------------ arrival at the base front
F.place(wave[1], END_X + 30, END_Z - 20)
F.place(raider, END_X - 40, END_Z)
F.run(2)
check(attacks(p[1], wave[1], SVREC) == 1, "a wave unit attacks the Soviet recycler at the base front")
check(F.count(p[1], "Stop", raider) == 1 and F.last(p[1], "Stop")[3] == 0, "an AIP raider goes back to the AIP (commandable stop)")
check(attacks(p[1], raider) == 0, "the raider gets no attack order of its own")
check(F.count(p[1], "SetIndependence", raider) >= 1, "released craft may take initiative")
check(#m.crcca.highland.units == 2, "the two arrivals left the route")

-- ------------------------------------------------------------------ the dead leave the route; the stuck give up
F.kill(wave[2]); F.run(2)
check(#m.crcca.highland.units == 1, "a dead unit leaves the route")
check(attacks(p[1], wave[2]) == 0, "nothing orders a dead unit")
local function onRoute(h)
    for _, unit in ipairs(m.crcca.highland.units) do if unit.h == h then return true end end
    return false
end
check(onRoute(wave[3]), "the last wave-one unit is still on the route")
F.run(430)
check(not onRoute(wave[3]), "a unit that never reaches the end is released after the give-up time")
check(attacks(p[1], wave[3], SVREC) == 1, "the released wave unit still gets its attack")

-- ------------------------------------------------------------------ no path in the map: the stock behaviour
do
    local w2, q, m2 = setup(1, false)
    F.kill(COLORADO); F.run(2)
    local h = nearFactory("bvraz")
    F.run(42)
    check(routedCount(q[1]) == 0, "without crs1_canyon nothing is routed")
    local n = 0
    for _, c in ipairs(F.callsOf(q[1], "Attack")) do if c[3] == SVREC then n = n + 1 end end
    check(n == 3, "the restored wave attacks at once, as before, got " .. n)
    check(m2.crcca.highland == nil or #m2.crcca.highland.units == 0, "no route state")
end

-- ------------------------------------------------------------------ co-op: the host routes, guests never order
do
    local w2, q, m2 = setup(2)
    F.kill(COLORADO); F.run(2)
    local h = nearFactory("bvtank")
    F.run(2)
    check(routed(q[1], h), "the host routes the craft")
    check(routedCount(q[2]) == 0 and F.count(q[2], "Stop") == 0, "a guest never routes or releases")
    local guest = q[2].env.Save().crcca
    check(guest == nil or guest.highland == nil or #guest.highland.pending == 0, "a guest keeps no route queue")
end

print("misns1 highland route: " .. checks .. " checks passed")
