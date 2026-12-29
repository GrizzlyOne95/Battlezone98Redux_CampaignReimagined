-- Strategy Simulator squad march, commander escort and flank (Scripts/aiMarch.lua).
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local craft = {}
local ridgeZ = 1 -- +1: a ridge on the +z side of the straight line, -1: on the -z side, 0: flat
local steepZ = 0 -- same, but cliffs
local mapHalf = 2000
GetMapTRNFilename = function() return "test.trn" end
local speedOf = { svfigh = 25, svltnk = 24, svtank = 20 }
local aiCore = H.load("Scripts/aiCore.lua")
package.loaded.aiCore = aiCore
GetODFFloat = function(h, section, key, default)
    if section == "Size" then
        return ({ MinX = -mapHalf, MinZ = -mapHalf, Width = 2 * mapHalf, Depth = 2 * mapHalf })[key]
    end
    if key == "velocForward" then return speedOf[h.odf] or default end
    return default
end
GetTerrainHeightAndNormal = function(p)
    local normal = { x = 0, y = 1, z = 0 }
    if steepZ * p.z > 250 then normal.y = 0.3 end
    if ridgeZ * p.z > 120 and ridgeZ * p.z < 220 then return 60, normal end
    return 0, normal
end
local M = dofile("Scripts/aiMarch.lua")
local check = H.check
local C = aiCore.AiCommand
aiCore.GetCachedTeamCraft = function(team) return craft[team] or {} end
IsPerson = function(h) return h.person == true end
IsAliveAndPilot = function(h) return h.alive ~= false and h.pilot == true end

local function unit(x, z, odf, extra)
    local t = { team = 2, odf = odf or "svtank", class = "wingman", craft = true, pos = { x = x, y = 0, z = z or 0 } }
    for k, v in pairs(extra or {}) do t[k] = v end
    return H.handle(t)
end

local function fresh()
    H.reset()
    H.now = H.now + 1000
    craft, ridgeZ, steepZ, mapHalf = {}, 1, 0, 2000
    aiCore.CommandState = {}
    local t = aiCore.AddTeam(2, 2)
    t:SetConfig("humanRules", true)
    t.pool, t.squads, t.marchState, t.commander, t.firstSquadReady = {}, {}, nil, nil, true
    t.sightings = {}
    return t
end

local function see(t, h) t.sightings[h] = { x = h.pos.x, y = 0, z = h.pos.z, at = H.now } end

local function squadOf(t, odfs, x)
    local leader = unit(x or 0, 0, odfs[1])
    local s = aiCore.Squad:new(leader)
    for i = 2, #odfs do s.members[#s.members + 1] = unit((x or 0) - 10 * i, 0, odfs[i]) end
    s.state, s.teamObj = "attacking", t
    t.squads[1] = s
    return s
end

local function building(t, x, z)
    local b = H.handle({ team = 1, odf = "abbarr", class = "barracks", building = true, pos = { x = x, y = 0, z = z or 0 } })
    see(t, b)
    return b
end

local function step(t, s, target, seconds)
    H.now = H.now + (seconds or 1)
    s.currentTarget = target
    for h in pairs(t.sightings) do t.sightings[h].at = H.now end
    local handled = M.March(s, t, target)
    M.Update(t)
    return handled
end

local function all(units, cmd, who)
    for _, u in ipairs(units) do
        if u.command ~= cmd or (who and u.target ~= who) then return false end
    end
    return true
end

H.try("march in follow", function()
    local t = fresh()
    local s = squadOf(t, { "svtank", "svtank", "svtank" })
    local b = building(t, 900)
    check("handles the orders", step(t, s, b) == true)
    check("leader drives", s.leader.command == C.GO)
    check("members follow the leader", all(s.members, C.FOLLOW, s.leader))
    local n = #H.commands
    for _ = 1, 20 do step(t, s, b, 0.6) end
    check("no order spam on the march", #H.commands == n)
    s.leader.pos = { x = 660, y = 0, z = 0 }
    step(t, s, b, 3)
    check("everybody attacks within 250 m", all(s.members, C.ATTACK, b) and s.leader.command == C.ATTACK)
    n = #H.commands
    for _ = 1, 10 do step(t, s, b, 0.6) end
    check("no order spam in the attack", #H.commands == n)
end)

H.try("threats", function()
    local t = fresh()
    local s = squadOf(t, { "svtank", "svtank", "svtank" })
    local b = building(t, 900)
    step(t, s, b)
    local foe = unit(-600, 0, "avtank", { team = 1 })
    s.members[1].shotBy, s.members[1].lastShot = foe, H.now + 3
    step(t, s, b, 3)
    check("under fire by an unseen enemy it attacks the target", s.leader.command == C.ATTACK and s.leader.target == b)
    s.members[1].shotBy = nil
    step(t, s, b, 12)
    check("marches again afterwards", s.leader.command == C.GO and all(s.members, C.FOLLOW, s.leader))
    local near = unit(100, 0, "avtank", { team = 1 })
    craft[1] = { near }
    step(t, s, b, 3)
    check("an enemy it does not know is ignored", s.leader.command == C.GO)
    see(t, near)
    step(t, s, b, 3)
    check("a known enemy near the leader is attacked", all(s.members, C.ATTACK, near) and s.leader.target == near)
end)

H.try("dead and distant shooters", function()
    local t = fresh()
    local s = squadOf(t, { "svtank", "svtank", "svtank" })
    local b = building(t, 1800)
    local far = unit(-900, 0, "avartl", { team = 1 })
    see(t, far)
    s.members[1].shotBy, s.members[1].lastShot = far, H.now + 3
    step(t, s, b, 3)
    check("a known shooter out of reach does not break up the march", s.leader.command == C.GO
        and all(s.members, C.FOLLOW, s.leader))
    local near = unit(100, 0, "avtank", { team = 1 })
    craft[1] = { near }
    see(t, near)
    s.members[1].lastShot = H.now + 3
    step(t, s, b, 3)
    check("nor hides an enemy close by", s.leader.target == near and all(s.members, C.ATTACK, near))
    near.alive, craft[1] = false, {}
    s.members[1].shotBy, s.members[1].lastShot = near, H.now + 2
    step(t, s, b, 2)
    check("once that enemy is dead the squad marches on", s.leader.command == C.GO
        and all(s.members, C.FOLLOW, s.leader))
    step(t, s, b, 1)
    check("and keeps marching", s.leader.command == C.GO)
end)

H.try("stragglers", function()
    local t = fresh()
    local s = squadOf(t, { "svtank", "svtank", "svtank" })
    local b = building(t, 900, 0)
    b.building, b.craft = false, true -- no flank for this one
    for i = 1, 2 do s.members[i].pos = { x = -300, y = 0, z = 0 } end
    step(t, s, b)
    check("leader waits for more than half behind", s.leader.command ~= C.GO and all(s.members, C.FOLLOW, s.leader))
    step(t, s, b, 10)
    check("still waiting", s.leader.command ~= C.GO)
    step(t, s, b, 6)
    check("gives up after 15 s", s.leader.command == C.GO)
    step(t, s, b, 3)
    check("and does not stop again at once", s.leader.command == C.GO)
    step(t, s, b, 40)
    for i = 1, 2 do s.members[i].pos = { x = -10, y = 0, z = 0 } end
    step(t, s, b, 3)
    check("drives on once they caught up", s.leader.command == C.GO)
end)

H.try("escort", function()
    local t = fresh()
    local boss = unit(0, 0, "svtank", { pilot = true })
    t.commander = boss
    local scout = unit(5, 0, "svfigh")
    local tanks = { unit(10), unit(20), unit(30) }
    t.pool = { scout, tanks[1], tanks[2], tanks[3] }
    local function tick() H.now = H.now + 3 M.Update(t) end
    tick()
    check("takes one tank and keeps three in the pool", #t.marchState.escort == 1 and #t.pool == 3
        and tanks[1].command == C.FOLLOW and tanks[1].target == boss)
    t.pool[#t.pool + 1] = unit(40)
    tick()
    check("takes a second, never the scout", #t.marchState.escort == 2 and scout.command ~= C.FOLLOW and #t.pool == 3)
    local escort = t.marchState.escort
    local foe = unit(100, 0, "avtank", { team = 1 })
    see(t, foe)
    boss.command, boss.target = C.ATTACK, foe
    tick()
    check("escort attacks the commander's target", all(escort, C.ATTACK, foe))
    boss.command, boss.target = C.NONE, nil
    tick()
    check("and follows again", all(escort, C.FOLLOW, boss))
    boss.alive = false
    tick()
    check("back to the pool without a commander", #t.marchState.escort == 0 and #t.pool == 5)
end)

local five = { "svtank", "svtank", "svfigh", "svtank", "svltnk" }

H.try("flank", function()
    local t = fresh()
    local s = squadOf(t, five)
    local b = building(t, 900)
    step(t, s, b)
    local e = t.marchState.squads[s.marchId]
    check("splits off two", e.flank and #e.flank == 2)
    check("the fastest two", e.flank[1].h == s.members[2] and e.flank[2].h == s.members[4])
    check("round the side with the ridge", e.route[1].z > 250)
    local a, c = e.flank[1].h, e.flank[2].h
    check("flankers drive, others follow", a.command == C.GO and c.command == C.GO
        and s.members[1].command == C.FOLLOW and s.members[3].command == C.FOLLOW)
    check("flankers stay squad members", #s.members == 4)
    local n = #H.commands
    for _ = 1, 10 do step(t, s, b, 0.6) end
    check("no order spam with a flank", #H.commands == n)
    for i = 1, 4 do
        a.pos = { x = e.route[i].x, y = 0, z = e.route[i].z }
        c.pos = a.pos
        step(t, s, b, 3)
    end
    check("arrived, they wait for the main force", a.command ~= C.ATTACK and e.flank[1].wp == 5)
    s.leader.pos = { x = 660, y = 0, z = 0 }
    step(t, s, b, 3)
    check("and attack with it", a.command == C.ATTACK and c.command == C.ATTACK and a.target == b)
end)

H.try("flank side and timeout", function()
    local t = fresh()
    local s = squadOf(t, five)
    ridgeZ = -1
    local b = building(t, 900)
    step(t, s, b)
    local e = t.marchState.squads[s.marchId]
    check("takes the other side when the ridge is there", e.route[1].z < -250)
    local a = e.flank[1].h
    step(t, s, b, 60)
    check("not yet timed out", a.command == C.GO)
    step(t, s, b, 40)
    check("attacks after 90 s without arriving", a.command == C.ATTACK and a.target == b)

    t = fresh()
    s = squadOf(t, five)
    steepZ = 1
    b = building(t, 900)
    step(t, s, b)
    check("a side too steep to drive is rejected", t.marchState.squads[s.marchId].route[1].z < -250)

    t = fresh()
    mapHalf = 200
    package.loaded.aiCore = aiCore
    local M2 = dofile("Scripts/aiMarch.lua") -- the map size is read once
    s = squadOf(t, five)
    b = building(t, 900)
    M2.March(s, t, b)
    check("no flank when both sides leave the map", not t.marchState.squads[s.marchId].flank
        and all(s.members, C.FOLLOW, s.leader))

    t = fresh()
    s = squadOf(t, { "svtank", "svtank", "svtank" })
    b = building(t, 900)
    step(t, s, b)
    local e1 = t.marchState.squads[s.marchId]
    check("no flank with three units", not e1.flank and not e1.detour)
    local s2 = squadOf(t, { "svtank", "svtank", "svtank" })
    M.March(s2, t, b)
    local e2 = t.marchState.squads[s2.marchId]
    check("a second small squad goes round as a whole", e2.detour and e2.detour.wp == 1 and not e2.flank
        and s2.leader.command == C.GO and all(s2.members, C.FOLLOW, s2.leader))
    local s3 = squadOf(t, { "svtank", "svtank", "svtank" })
    M.March(s3, t, b)
    check("a third does not", not t.marchState.squads[s3.marchId].detour)
    s2.leader.pos = { x = e2.detour.route[1].x, y = 0, z = e2.detour.route[1].z }
    H.now = H.now + 3
    M.March(s2, t, b)
    check("and drives on along the route", e2.detour.wp == 2)
end)

H.try("other modes", function()
    local t = fresh()
    t:SetConfig("humanRules", false)
    local s = squadOf(t, five)
    local b = building(t, 900)
    t.commander = unit(0, 0, "svtank", { pilot = true })
    t.pool = { unit(1), unit(2), unit(3), unit(4), unit(5) }
    check("does not handle the orders", M.March(s, t, b) == false)
    M.Update(t)
    check("no orders, no state", #H.commands == 0 and t.marchState == nil and #t.pool == 5)
end)

-- Skirmish Advanced: the march without fog, commander or the player's other rules.
H.try("squadMarch alone", function()
    local t = fresh()
    t:SetConfig("humanRules", false)
    t:SetConfig("squadMarch", true)
    local s = squadOf(t, { "svtank", "svtank", "svtank" })
    local b = building(t, 900)
    t.sightings = {}
    t.commander = unit(0, 0, "svtank", { pilot = true })
    t.pool = { unit(1), unit(2), unit(3), unit(4), unit(5) }
    check("the squad marches in follow", step(t, s, b) == true and s.leader.command == C.GO
        and all(s.members, C.FOLLOW, s.leader))
    check("no escort is taken", #t.pool == 5 and #t.marchState.escort == 0)
    s.leader.pos.x = 700
    for _, m in ipairs(s.members) do m.pos.x = 690 end
    step(t, s, b, 3)
    check("and attacks together once close", s.leader.command == C.ATTACK and all(s.members, C.ATTACK, b))
end)

H.finish("aiMarch")
