-- BZR #1322: the misns6 goal base (Scripts/misns6cr.lua, Restored.GoalBase). The Black Dogs get one scrap stock for
-- the command centre's factory when the body loads its AIP, and only while that factory stands. Mock engine
-- (Tools/MissionTests/Misns6Fixture.lua): it checks the script's calls, not what the AIP builds. Run from the
-- repository root:
--   lua5.1 Tools/MissionTests/Test-Misns6GoalBase.lua
assert(_VERSION == "Lua 5.1")
local F = dofile("Tools/MissionTests/Misns6Fixture.lua")
local checks = 0
local function check(ok, why) assert(ok, why); checks = checks + 1 end

local FACTORY, GOAL = "crs6_factory", "abcafe8_i76building"
F.LABELS[FACTORY] = {odf = "bvmuf", team = 5, pos = {2770, 22, 101840}, craft = true}

local function setup(n)
    F.reset()
    local p = {}
    for i = 1, n do p[i] = F.makePeer(i, i, n > 1, {}) end
    F.connect(); F.run(1)
    return p, p[1].env.Save()
end
local function enemyScrap(peer)
    local out = {}
    for _, c in ipairs(F.callsOf(peer, "SetScrap")) do if c[2] == 5 then out[#out + 1] = c[3] end end
    return out
end

-- ------------------------------------------------------------------ offline: one stock when the AIP loads
local p, m = setup(1)
F.run(100)
check(#enemyScrap(p[1]) == 0, "no enemy scrap before the AIP loads")
F.run(25)
check(F.count(p[1], "SetAIP", "crns6.aip") == 1, "the body loaded crns6.aip")
local given = enemyScrap(p[1])
check(#given == 1 and given[1] == 40, "the goal base gets 40 scrap once offline, got " .. table.concat(given, ","))
check(F.count(p[1], "SetScrap", 2) == 0, "nothing is left on the authored team 2")
F.run(60)
check(#enemyScrap(p[1]) == 1, "the stock is given once")
-- save and load keep the latch
p[1].env.Load(p[1].env.Save())
F.run(5)
check(#enemyScrap(p[1]) == 1, "a load does not give the stock again")

-- ------------------------------------------------------------------ co-op: a share per extra human, host only
do
    local q = setup(3)
    F.run(125)
    local got = enemyScrap(q[1])
    check(#got == 1 and got[1] == 60, "three humans: 40 + 2 x 10 scrap, got " .. table.concat(got, ","))
    for i = 2, 3 do check(F.count(q[i], "SetScrap") == 0, "guest " .. i .. " never sets scrap") end
end

-- ------------------------------------------------------------------ the factory is gone: nothing to fund
do
    local q = setup(1)
    F.kill(FACTORY)
    F.run(125)
    check(F.count(q[1], "SetAIP", "crns6.aip") == 1 and #enemyScrap(q[1]) == 0, "a destroyed factory gets no scrap")
end

-- ------------------------------------------------------------------ the mission is already over
do
    local q = setup(1)
    F.kill(GOAL); F.run(10)
    check(F.count(q[1], "SucceedMission") == 1, "the goal fell first")
    F.run(120)
    check(#enemyScrap(q[1]) == 0, "a won mission funds nothing")
end

print("misns6 goal base: " .. checks .. " checks passed")
