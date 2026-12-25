-- The APC rush and the defence against one (Scripts/aiRush.lua).
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local aiCore = H.load("Scripts/aiCore.lua")
package.loaded.aiCore = aiCore
local M = dofile("Scripts/aiRush.lua")
local check = H.check
local C = aiCore.AiCommand

local craft, buildings, persons, known = {}, {}, {}, {}
aiCore.GetCachedTeamCraft = function(team) return craft[team] or {} end
aiCore.GetCachedBuildings = function(team) return buildings[team] or {} end
aiCore.GetCachedPilotPersons = function() return persons end

local function obj(t) t.pos = t.pos or { x = 0, y = 0, z = 0 } return H.handle(t) end
local function at(x, z, t)
    t.pos = { x = x, y = 0, z = z or 0 }
    return obj(t)
end
local function unit(team, odf, class, x, z) return at(x, z, { team = team, odf = odf, class = class, craft = true, ammo = 1 }) end

-- A team at the origin whose enemy (team 1) lives at z = 2000.
local function fresh(human)
    craft, buildings, persons, known = {}, {}, {}, {}
    H.now = H.now + 1000
    H.commands = {}
    local t = aiCore.AddTeam(2, 2)
    t:SetConfig("humanRules", human ~= false)
    t.pool, t.squads, t.rushState, t.commander, t.wantedApcs = {}, {}, nil, nil, nil
    t.firstSquadReady = true
    t.scavengers = {}
    for i = 1, 3 do t.scavengers[i] = unit(2, "svscav", "scavenger", i * 10, 0) end
    H.core.recycler[2] = unit(2, "svrecy", "recycler", 0, 0)
    H.core.recycler[1] = unit(1, "avrecy", "recycler", 0, 2000)
    t.factoryMgr.handle = at(30, 0, { team = 2, odf = "svfact", class = "factory", craft = true, deployed = true })
    craft[1] = { H.core.recycler[1] }
    known[H.core.recycler[1]] = true
    t.Knows = function(_, h) return h ~= nil and known[h] == true end
    t.LastSeen = function(_, h) if known[h] then return GetPosition(h), h.age or 0 end end
    t.player = nil
    t.EnemyPlayer = function(self)
        local p = self.player
        if p and known[p] then return p, GetPosition(p), p.age or 0 end
    end
    t.GetPrimaryEnemyTeam = function() return 1 end
    t.armySize, H.scrap = 4, 40
    t.CountArmy = function(self) return self.armySize end
    craft[2] = {}
    return t
end

local function see(team, h)
    craft[team] = craft[team] or {}
    table.insert(craft[team], h)
    known[h] = true
    return h
end
local function step(t, seconds) H.now = H.now + (seconds or 1) M.Update(t) end
local function apc(t, x, z)
    local h = unit(2, "svapc", "apc", x, z)
    table.insert(t.apcMgr.apcs, h)
    table.insert(craft[2], h)
    return h
end
local function army(x, z)
    local out = {}
    for i = 1, 3 do out[i] = see(1, unit(1, "avtank", "wingman", x + i * 20, z)) end
    return out
end
local function player(t, x, z)
    t.player = see(1, unit(1, "avtank", "wingman", x, z))
    return t.player
end
local function arrive(list, p)
    for _, h in ipairs(list) do h.pos = { x = p.x, y = 0, z = p.z } h.command = C.NONE end
end

GetScrap = function() return H.scrap end
aiCore.producer.GetOdfCosts = function() return 5 end

H.try("cannot afford it", function()
    local t = fresh()
    army(0, 1000)
    player(t, 0, 2000)
    H.scrap = 2
    step(t)
    check("no rush without scrap", t.rushState.phase == nil)
    H.scrap, t.armySize = 40, 3
    step(t)
    check("no rush without an army", t.rushState.phase == nil)
end)

H.try("gathers", function()
    local t = fresh()
    army(0, 1000)
    player(t, 0, 2000)
    step(t)
    check("plans a rush and asks for four APCs", t.rushState.phase == "gather" and M.WantedApcs(t) == 4)
    check("the factory hook is told", t.wantedApcs == 4)
    local a = { apc(t, 100, 100), apc(t, 100, 100), apc(t, 100, 100) }
    step(t)
    check("takes them from the APC manager", #t.apcMgr.apcs == 0 and #t.rushState.apcs == 3)
    check("sends them to the gathering point", a[1].command == C.GO)
    arrive(a, t.rushState.gather)
    step(t)
    check("on the own side of the base", t.rushState.gather.z < 0)
    check("three are not enough yet", t.rushState.phase == "gather")
    a[4] = apc(t, 100, 100)
    step(t)
    check("waits for the fourth to arrive", t.rushState.phase == "gather" and M.WantedApcs(t) == 0)
    arrive(a, t.rushState.gather)
    step(t)
    check("then rushes the army while the player is away", t.rushState.phase == "drive" and t.rushState.kind == "army")
end)

-- A complete convoy at its gathering point, with whatever the enemy setup gives it to see.
local function ready(setup)
    local t = fresh()
    step(t)
    local extra = setup(t)
    step(t)
    if not t.rushState.phase then step(t) end
    local a = {}
    for i = 1, 4 do a[i] = apc(t, 100, 100) end
    step(t)
    arrive(a, t.rushState.gather)
    step(t)
    return t, a, extra
end

H.try("army only without the player", function()
    local t = ready(function(t) army(0, 1000) player(t, 60, 1100) end)
    check("player beside the army: waits", t.rushState.phase == "gather")
    t.player.pos = { x = 0, y = 0, z = 2000 }
    step(t)
    check("player gone: goes", t.rushState.phase == "drive")
    local u = ready(function() army(0, 1000) end)
    check("player unknown: no attack on the army", u.rushState.phase == "gather")
end)

H.try("buildings while the fight is elsewhere", function()
    local silo
    local t = ready(function()
        silo = at(0, 1500, { team = 1, odf = "absilo", class = "scrapsilo", building = true })
        buildings[1] = { silo }
        known[silo] = true
        known[H.core.recycler[1]] = nil
    end)
    check("no battle: waits", t.rushState.phase == "gather")
    local far = see(1, unit(1, "avtank", "wingman", 800, 1500))
    t.squads = { { members = {}, state = "attacking", currentTarget = far } }
    step(t)
    check("battle far off: raids the building, player unknown", t.rushState.target == silo)
end)

H.try("turns back, drops together, hands back", function()
    local t, a = ready(function(t) army(0, 1000) player(t, 0, 2000) end)
    local s = t.rushState
    check("drives to a point short of the target", s.phase == "drive" and a[1].command == C.GO)
    t.player.pos = { x = 0, y = 0, z = 900 }
    step(t)
    check("player near the drop point: turns back", s.phase == "gather" and a[1].command == C.GO)
    t.player.pos = { x = 0, y = 0, z = 2000 }
    step(t)
    check("and does not go again at once", s.phase == "gather")
    arrive(a, s.gather)
    step(t, M.RETRY)
    check("another moment", s.phase == "drive")

    arrive({ a[1], a[2], a[3] }, s.stage)
    step(t)
    check("waits for the straggler", s.phase == "drive" and a[1].command ~= C.ATTACK)
    arrive({ a[4] }, s.stage)
    step(t)
    local all = true
    for i = 1, 4 do all = all and a[i].command == C.ATTACK and a[i].target == s.target end
    check("drops all together", s.phase == "drop" and all)
    for i = 1, 3 do a[i].command = C.GET_RELOAD end -- the engine does that once they are empty
    a[4].command = C.NONE
    step(t)
    check("a full one is sent in again", s.phase == "drop" and a[4].command == C.ATTACK and a[1].command == C.GET_RELOAD)
    a[4].command = C.GET_RELOAD
    step(t)
    check("hands the APCs back", #t.apcMgr.apcs == 4 and #s.apcs == 0 and s.phase == nil)
    check("the empty ones go on to reload", a[1].command == C.GET_RELOAD)
    step(t, 5)
    check("rests before the next", s.phase == nil)
    step(t, M.REST) step(t)
    check("empty APCs are not taken again", s.phase == "gather" and #s.apcs == 0)
    check("so new ones are ordered on top of them", t.wantedApcs == 8)
    arrive({ a[1] }, { x = 50, z = 50 })
    step(t)
    check("nor without barracks", #s.apcs == 0)
    t.HasBuilding = function(_, key) return key == "barracks" end
    buildings[2] = { at(60, 60, { team = 2, odf = "sbbarr", class = "barracks", building = true }) }
    step(t)
    check("a reloaded one is", #s.apcs == 1)
end)

H.try("straggler limit", function()
    local t, a = ready(function(t) army(0, 1000) player(t, 0, 2000) end)
    local s = t.rushState
    arrive({ a[1], a[2], a[3] }, s.stage)
    step(t)
    step(t, M.STRAGGLE)
    check("drops after ten seconds anyway", s.phase == "drop")
end)

H.try("timeout", function()
    local t = fresh()
    army(0, 1000)
    step(t)
    local a = { apc(t, 100, 100), apc(t, 100, 100) }
    step(t)
    arrive(a, t.rushState.gather)
    step(t, M.GATHER_TIME)
    check("two in time: gives up and hands them back",
        t.rushState.phase == nil and #t.apcMgr.apcs == 2 and t.wantedApcs == 0)

    local u = fresh()
    army(0, 1000)
    player(u, 0, 2000)
    step(u)
    local b = { apc(u, 100, 100), apc(u, 100, 100), apc(u, 100, 100) }
    step(u)
    arrive(b, u.rushState.gather)
    step(u, M.GATHER_TIME)
    check("three at the deadline go", u.rushState.phase == "drive")
end)

H.try("defence", function()
    local t = fresh()
    local tanks = {}
    for i = 1, 6 do tanks[i] = unit(2, "svtank", "wingman", i * 10, 0) end
    local commander = unit(2, "svtank", "wingman", 0, 0)
    t.commander = commander
    t.pool = { tanks[1], tanks[2], tanks[3], commander }
    t.squads = { { leader = tanks[4], members = { tanks[5], tanks[6] } } }
    local function soldier(x) return at(x, 50, { team = 1, odf = "aspers", class = "person", person = true }) end
    persons = { soldier(20), soldier(40) }
    step(t)
    check("two soldiers are not a drop", tanks[1].command ~= C.ATTACK)
    persons[3] = soldier(60)
    step(t)
    local n = 0
    for i = 1, 6 do if tanks[i].command == C.ATTACK and tanks[i].target.person then n = n + 1 end end
    check("three are: four units turn on them", n == 4)
    check("never the commander", commander.command ~= C.ATTACK)
    check("pool units are taken out", #t.pool < 4)
    persons[1].alive, persons[2].alive = false, false
    step(t)
    check("hunts the last one", t.rushState.defending == true)
    persons[3].alive = false
    step(t)
    check("then lets the units go", not t.rushState.defending and #t.pool == 4)
    persons = { soldier(900), soldier(920), soldier(940) }
    step(t)
    check("soldiers out of sight are ignored", not t.rushState.defending)
end)

H.try("no player rules", function()
    local t = fresh(false)
    army(0, 1000)
    player(t, 0, 2000)
    local a = apc(t, 100, 100)
    persons = {}
    for i = 1, 3 do persons[i] = at(i * 10, 0, { team = 1, odf = "aspers", class = "person", person = true }) end
    t.pool = { unit(2, "svtank", "wingman", 0, 0) }
    H.commands = {}
    for _ = 1, 5 do step(t) end
    check("nothing happens without humanRules",
        t.rushState == nil and #H.commands == 0 and #t.apcMgr.apcs == 1 and M.WantedApcs(t) == 0 and a.command == nil)
end)

H.finish("aiRush")
