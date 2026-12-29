-- The army must be used: squads form against a Recycler, stay together on the way, are not taken
-- for guard duty, and one damaged building or the Armory does not disturb them.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
IsSelected = function() return false end
GetScrap = function() return H.scrap or 100 end
GetMaxScrap = function() return H.maxScrap or 200 end
local harnessRecycler = GetRecyclerHandle
GetRecyclerHandle = function(team) return H.recycler or harnessRecycler and harnessRecycler(team) or nil end

local aiCore = H.load(arg and arg[1] or "Scripts/aiCore.lua")
local check = H.check

local function obj(t)
    if t.alive == nil then t.alive = true end
    local h = H.addObject(t)
    aiCore.TrackWorldObject(h)
    return h
end
local function tank(x, odf, class)
    return obj { team = 2, odf = odf or "svtank", class = class or "wingman", craft = true, pos = { x = x, y = 0, z = 0 } }
end
local function fresh()
    H.reset()
    H.objects = {}
    aiCore.ResetObjectCacheTracking()
    aiCore.ActiveTeams[2] = nil
    H.now = H.now + 1000
    local t = aiCore.AddTeam(2, 2)
    t:SetConfig("autoManage", true)
    return t
end
local function enemyRecycler()
    return obj { team = 1, odf = "avrecy", class = "recycler", craft = true, pos = { x = 3000, y = 0, z = 0 } }
end

H.try("goals", function()
    local t = fresh()
    enemyRecycler()
    local goals = t:RecomputeStrategicGoals(true)
    check("a lone enemy Recycler is an attack goal", #goals == 1 and goals[1].mode == "attack")
    local power = obj { team = 2, odf = "sbspow", class = "powerplant", building = true, health = 0.5, pos = { x = 0, y = 0, z = 0 } }
    GetCurHealth = function(h) return h == power and 50 or 100 end
    GetMaxHealth = function() return 100 end
    local defend = 0
    for _, g in ipairs(t:RecomputeStrategicGoals(true)) do if g.mode == "defend" then defend = defend + 1 end end
    check("a damaged building without an enemy near is no alarm", defend == 0)
end)

H.try("squads", function()
    local t = fresh()
    local goal = { mode = "attack", key = "k", requiredMinForce = 0.0 }
    for i = 1, 12 do t.pool[i] = tank(i * 10) end
    local one = aiCore.EstimateCombatStrength(t.pool[1])
    goal.requiredMinForce = one * 8 - 0.1
    local squad, leader = t:BuildSquadFromPoolForGoal(goal)
    check("a goal that needs eight tanks gets eight", leader ~= nil and #squad.members == 7 and #t.pool == 4)

    t = fresh()
    local target = enemyRecycler()
    local lead = tank(0)
    squad = aiCore.Squad:new(lead)
    squad.teamObj = t
    for i = 1, 2 do squad:AddMember(tank(i * 10)) end
    squad:SetStrategicGoal({ mode = "attack", target = target, anchor = target, position = target.pos, radius = 260, key = target }, t)
    squad.state = "attacking"
    squad:IssueAttackOrders(target)
    local result
    for _ = 1, 60 do H.now = H.now + 1 result = squad:Update() if result == "disband" then break end end
    check("a squad on its way to the target stays together", result ~= "disband")
    target.alive = false
    for _ = 1, 60 do H.now = H.now + 1 result = squad:Update() if result == "disband" then break end end
    check("and breaks up when there is nothing left to fight", result == "disband")
end)

H.try("squad orders", function()
    local t = fresh()
    local target = enemyRecycler()
    t.Config.flankAttackChance, t.Config.flankFormationRushChance = 0, 0
    for i = 1, 6 do t.pool[i] = tank(i * 10) end
    t:UpdateSquads()
    local squad = t.squads[1]
    check("six tanks form a squad", squad ~= nil)
    for _ = 1, 5 do H.now = H.now + 1 t:UpdateSquads() end
    local behind = 0
    for _, m in ipairs(squad.members) do if m.command ~= AiCommand.ATTACK then behind = behind + 1 end end
    check("the whole squad attacks, not only its leader", #squad.members > 0 and behind == 0)

    target.alive = false
    obj { team = 1, odf = "proxmine", class = "weaponmine", building = true, pos = { x = 3010, y = 0, z = 0 } }
    obj { team = 1, odf = "abspow", class = "powerplant", building = true, pos = { x = -6000, y = 0, z = 0 } }
    check("a mine is no goal", #t:RecomputeStrategicGoals(true) == 1)
    local result
    for _ = 1, 60 do H.now = H.now + 1 result = squad:Update() if result == "disband" then break end end
    check("a squad whose goal is gone does not go on across the map", result == "disband")

    t = fresh()
    target = enemyRecycler()
    squad = aiCore.Squad:new(tank(0))
    squad.teamObj = t
    squad:AddMember(tank(10))
    squad:SetStrategicGoal({ mode = "attack", target = target, anchor = target, position = target.pos, radius = 260, key = target }, t)
    squad.state = "attacking"
    result = nil
    for _ = 1, 90 do H.now = H.now + 1 squad.leader.pos.x = squad.leader.pos.x + 5 result = squad:Update() if result == "disband" then break end end
    check("a squad that keeps moving goes on", result ~= "disband")
    for _ = 1, 90 do H.now = H.now + 1 result = squad:Update() if result == "disband" then break end end
    check("one that stands far away for a minute breaks up", result == "disband")
end)

-- Skirmish "Dynamic": a native AIP gives its own orders to every unit whose current order has priority 0.
H.try("squads beside a native plan", function()
    local setCommand, attack = SetCommand, Attack
    SetCommand = function(h, command, priority, ...) h.priority = priority; return setCommand(h, command, priority, ...) end
    Attack = function(h, target, priority) h.priority = priority; return attack(h, target, priority) end
    aiCore = H.load(arg and arg[1] or "Scripts/aiCore.lua") -- it keeps the engine functions it saw when it loaded
    local t = fresh()
    for _, key in ipairs({ "autoBuild", "manageBase", "manageFactories", "manageConstructor" }) do t:SetConfig(key, false) end
    t:SetConfig("nativePlan", true)
    t.Config.flankAttackChance, t.Config.flankFormationRushChance = 0, 0
    local target = enemyRecycler()
    local planOrders, tanks = 0, {}
    local function run(seconds)
        for _ = 1, seconds * 4 do
            H.now = H.now + 0.25
            t:Update()
            for _, u in ipairs(tanks) do
                if u.alive and (u.priority or 0) == 0 then
                    planOrders = planOrders + 1
                    u.command, u.target, u.priority = AiCommand.PATROL, nil, 0
                end
            end
        end
    end
    local function addTank()
        local u = tank(#tanks * 10)
        tanks[#tanks + 1] = u
        t:AddObject(u)
        return u
    end
    addTank(); addTank()
    run(10)
    check("native plan: two tanks stay with the plan", #t.squads == 0 and tanks[1].command == AiCommand.PATROL
        and tanks[2].command == AiCommand.PATROL)
    for _ = 1, 4 do addTank() end
    run(10)
    planOrders = 0
    run(30)
    local squad, size, together, lead = t.squads[1], 0, true, false
    if squad then
        for _, u in ipairs(squad:GetActiveUnits()) do
            size = size + 1
            if u.command == AiCommand.ATTACK and u.target == target then lead = true end
            if (u.command ~= AiCommand.ATTACK and u.command ~= AiCommand.FORMATION) or u.priority ~= 1 then together = false end
        end
    end
    check("native plan: a squad forms and attacks as one", squad ~= nil and size >= 3 and lead and together)
    local loose = 0
    for _, u in ipairs(tanks) do if u.priority == 0 then loose = loose + 1 end end
    local inSquads = 0
    for _, sq in ipairs(t.squads) do inSquads = inSquads + #sq:GetActiveUnits() end
    check("native plan: only squad members leave the plan", loose + inSquads == #tanks)
    target.alive = false
    run(90)
    check("native plan: the squad's units go back to the plan", #t.squads == 0 and t.squadUnits == nil)
    local back = true
    for _, u in ipairs(tanks) do if u.command ~= AiCommand.PATROL then back = false end end
    check("native plan: and it orders them again", back)

    -- A failed launch must not keep wiping the plan's orders.
    local stops = 0
    local realResolve = aiCore.Squad.ResolveStrategicTarget
    aiCore.Squad.ResolveStrategicTarget = function() return nil end
    target = enemyRecycler()
    run(10)
    local before = #H.commands
    run(4)
    for i = before + 1, #H.commands do if H.commands[i].command == AiCommand.STOP then stops = stops + 1 end end
    check("native plan: a launch that fails is not tried every frame", stops <= #tanks)
    aiCore.Squad.ResolveStrategicTarget = realResolve
    target.alive = false
    run(10)

    -- A repaired unit outside a squad goes back to the plan, one inside a squad to its squad.
    local wm, u = t.wingmanMgr, tanks[1]
    local entry = { unit = u }
    wm:SavePreviousCommand(entry, AiCommand.DEFEND, tanks[2])
    check("native plan: a loose unit resumes its order at priority 0", entry.restorePriority == 0)
    t.squadUnits = { [u] = true }
    wm:SavePreviousCommand(entry, AiCommand.DEFEND, tanks[2])
    check("native plan: a squad member resumes at priority 1", entry.restorePriority == 1)
    u.command, u.priority = AiCommand.GET_REPAIR, 1
    t:ReleaseSquadUnits()
    check("native plan: a unit in repair is not called away", u.command == AiCommand.GET_REPAIR and t.squadUnits[u] == true)
    u.command = AiCommand.DEFEND
    t:ReleaseSquadUnits()
    check("native plan: and is handed back afterwards", u.command == AiCommand.STOP and u.priority == 0 and t.squadUnits == nil)

    -- A member that was in repair when its squad left joins the attack once the plan has ordered it off.
    target = enemyRecycler()
    local late = tanks[3]
    late.command, late.priority = AiCommand.GET_REPAIR, 0
    H.now = H.now + 20
    t:Update()
    late.command, late.priority = AiCommand.PATROL, 0
    run(10)
    check("native plan: a late member joins its squad", #t.squads > 0 and (late.priority == 1))
    SetCommand, Attack = setCommand, attack
end)

H.try("guards", function()
    local t = fresh()
    t:SetConfig("manageFactories", true)
    H.core.recycler[2] = obj { team = 2, odf = "svrecy", class = "recycler", craft = true, pos = { x = 0, y = 0, z = 0 } }
    H.core.constructor[2] = obj { team = 2, odf = "svcnst", class = "constructionrig", craft = true, pos = { x = 50, y = 0, z = 0 } }
    local guards
    for _, m in pairs(t) do if type(m) == "table" and rawget(m, "recyclerGuards") then guards = m end end
    check("the team has a guard manager", guards ~= nil)
    for i = 1, 3 do t.pool[i] = tank(i * 10) t.combatUnits[i] = t.pool[i] end
    guards:Update(1000)
    check("three tanks are a squad, not guards", #guards.recyclerGuards + #guards.constructorGuards == 0)
    for i = 4, 7 do t.pool[i] = tank(i * 10) t.combatUnits[i] = t.pool[i] end
    local raider = table.remove(t.pool, 1)
    t.activeRaiders = { { unit = raider } }
    guards:Update(1000)
    local seen, double = {}, false
    for _, list in ipairs({ guards.recyclerGuards, guards.constructorGuards }) do
        for _, g in ipairs(list) do double = double or seen[g] or g == raider seen[g] = true end
    end
    check("only spare units guard, each one thing, never a raider",
        not double and #guards.recyclerGuards + #guards.constructorGuards == 3)
end)

H.try("the constructor is not sent out alone", function()
    local t = fresh()
    t:SetConfig("humanRules", true)
    t:SetConfig("manageFactories", true)
    local rig = obj { team = 2, odf = "svcnst", class = "constructionrig", craft = true, pos = { x = 900, y = 0, z = 0 } }
    H.core.constructor[2], t.constructorMgr.handle = rig, rig
    t.GetBaseCenter = function() return H.vec(0, 0, 0) end
    local guards = t.guardMgr
    local lone = tank(10)
    t.pool[1], t.combatUnits[1] = lone, lone
    guards:Update(1000)
    check("the only tank goes along", guards.constructorGuards[1] == lone and lone.command == AiCommand.FOLLOW and #t.pool == 0)
    lone.command = AiCommand.NONE
    H.core.recycler[2] = obj { team = 2, odf = "svrecy", class = "recycler", craft = true, pos = { x = 0, y = 0, z = 0 } }
    t.roleTimer, H.now = 0, H.now + 30
    t:UpdateUnitRoles()
    H.core.recycler[2] = nil
    check("an idle escort gets no other job", lone.command == AiCommand.NONE)
    rig.pos = { x = 20, y = 0, z = 0 }
    guards:Update(1000)
    check("back home it is free again", #guards.constructorGuards == 0 and t.pool[1] == lone)

    -- Scavengers for the silo it builds.
    local units = aiCore.Units[t.faction]
    rig.pos = { x = 700, y = 0, z = 0 }
    t.constructorMgr.activeJob = { odf = units.silo, path = H.vec(900, 0, 0) }
    local scrap = {}
    for i = 1, 6 do scrap[i] = obj { team = 0, odf = "sscr_1", class = "scrap", building = true, pos = { x = 880 + i, y = 0, z = 0 } } end
    t.GetKnownScrap = function() return scrap end
    t.scavengers = {}
    local oldGoto = Goto
    Goto = function(h, target) h.command, h.target = AiCommand.GO, target end
    for i = 1, 5 do t.scavengers[i] = obj { team = 2, odf = "svscav", class = "scavenger", craft = true, pos = { x = i * 10, y = 0, z = 0 } } end
    local function away() local n = 0 for _, v in ipairs(t.scavengers) do if v.command == AiCommand.GO then n = n + 1 end end return n end
    t:SendScavengersToNewSilo()
    check("three of five scavengers go there, each to its own piece", away() == 3
        and t.scavengers[5].target ~= t.scavengers[4].target)
    for _, v in ipairs(t.scavengers) do v.command = AiCommand.NONE end
    t:SendScavengersToNewSilo()
    check("once per silo", away() == 0)
    Goto = oldGoto
    H.core.constructor[2] = nil
end)

H.try("the commander tank", function()
    local t = fresh()
    t:SetConfig("humanRules", true)
    t:SetConfig("manageFactories", true)
    t.GetBaseCenter = function() return H.vec(0, 0, 0) end
    local recycler = obj { team = 2, odf = "svrecy", class = "recycler", craft = true, pos = { x = 0, y = 0, z = 0 } }
    H.core.recycler[2], H.core.constructor[2] = recycler, nil
    local commander, scout = tank(20), tank(30)
    t.combatUnits = { commander, scout }
    t.pool = { commander, scout }
    t:SetCommander(commander)
    check("no squad gets the commander", #t.pool == 1 and t.pool[1] == scout)
    t.guardMgr:Update(1000)
    check("it stays with the Recycler at first", commander.command == AiCommand.FOLLOW and GetCurrentWho(commander) == recycler)
    local rig = obj { team = 2, odf = "svcnst", class = "constructionrig", craft = true, pos = { x = 900, y = 0, z = 0 } }
    H.core.constructor[2], t.constructorMgr.handle = rig, rig
    H.now = H.now + 5
    t.guardMgr:Update(1000)
    check("then with the constructor, and is escort enough", GetCurrentWho(commander) == rig
        and #t.guardMgr.constructorGuards == 0 and t.pool[1] == scout)
    commander.alive = false
    t.guardMgr:Update(1000)
    check("without it another unit goes", t:GetCommander() == nil and t.guardMgr.constructorGuards[1] == scout)
    H.core.constructor[2] = nil
end)

H.try("raiders", function()
    local t = fresh()
    local scav = obj { team = 1, odf = "avscav", class = "scavenger", craft = true, pos = { x = 900, y = 0, z = 0 } }
    t.scrapHotspots = { { denyTarget = scav } }
    local a, b, scout = tank(0), tank(10), tank(20, "svfigh")
    for _, h in ipairs({ a, b, scout }) do h.command = AiCommand.DEFEND end
    t.pool = { a, b }
    t:UpdateRaiders()
    check("two tanks wait for a squad", #t.pool == 2)
    t.pool = { a, b, scout }
    H.now = H.now + 20
    t:UpdateRaiders()
    check("a scout on DEFEND goes raiding", #t.pool == 2 and scout.command == AiCommand.ATTACK)
    local armory = obj { team = 2, odf = "svslf", class = "armory", craft = true }
    t:AddObject(armory)
    local fights = false
    for _, u in ipairs(t.combatUnits) do fights = fights or u == armory end
    for _, u in ipairs(t.pool) do fights = fights or u == armory end
    check("the Armory is no combat unit", not fights)
end)

H.try("spending", function()
    local t = fresh()
    t.IsBuildSiteThreatened = function() return false end
    t.GetBaseCenter = function() return nil end
    H.costs.sbhqcp, H.costs.sbsilo = 50, 4
    H.maxScrap = 45
    local hq = { odf = "sbhqcp", path = H.vec(0, 0, 0) }
    check("a building above the storage limit waits", t:GetBuildJobDeferReason(hq) == "over_max_scrap")
    H.maxScrap = 60
    check("until storage has grown", t:GetBuildJobDeferReason(hq) == nil)

    t:SetConfig("autoBuild", true)
    t:SetConfig("humanRules", true)
    local planned = {}
    for _, n in ipairs({ "Barracks", "SupplyDepot", "CommTower", "Hangar", "HQ" }) do
        t["Plan" .. n] = function() planned[#planned + 1] = n return false end
    end
    t.HasBuilding = function(_, key) return key == "barracks" end
    t:ExpandBase()
    check("player rules: the first squad comes before the rest of the base", #planned == 0)
    for i = 1, 3 do t.pool[i] = tank(i * 10) end
    t:ExpandBase()
    check("units that wait do not count as a squad", #planned == 0)
    local units = aiCore.Units[t.faction]
    local function allowed(odf) return (t:CanIssueUnitByRules({ odf = odf, data = {} })) end
    check("no APC or minelayer before the first squad", not allowed(units.apc) and not allowed(units.minelayer))
    check("tanks and a first turret are allowed", allowed(units.tank) and allowed(units.turret))
    tank(500, units.turret, "turrettank")
    check("a second turret waits", not allowed(units.turret))
    for i = 4, 5 do tank(i * 10) end
    t.squads = { {} }
    t:ExpandBase()
    check("with the squad on its way APCs are allowed", allowed(units.apc) and allowed(units.turret))
    t.squads = {}
    t.pool = {}
    planned = {}
    t:ExpandBase()
    check("then it follows and stays allowed, without the HQ", table.concat(planned, " ") == "SupplyDepot Hangar CommTower Hangar")
end)

-- Skirmish Advanced: armyFirst alone holds the same spending, without the player's other rules.
H.try("army first", function()
    local t = fresh()
    enemyRecycler()
    H.recycler = obj { team = 2, odf = "svrecy", class = "recycler", craft = true, pos = { x = 0, y = 0, z = 0 } }
    t:SetConfig("autoBuild", true)
    local planned = {}
    for _, n in ipairs({ "Barracks", "SupplyDepot", "CommTower", "Hangar", "HQ" }) do
        t["Plan" .. n] = function() planned[#planned + 1] = n return false end
    end
    t.HasBuilding = function(_, key) return key == "barracks" end
    local units = aiCore.Units[t.faction]
    local function allowed(odf) return (t:CanIssueUnitByRules({ odf = odf, data = {} })) end
    t:ExpandBase()
    check("missions are unchanged: the base is planned at once, with the HQ",
        table.concat(planned, " ") == "SupplyDepot CommTower Hangar HQ" and allowed(units.minelayer))
    planned = {}
    t:SetConfig("armyFirst", true)
    t:ExpandBase()
    check("army first: the first squad comes before the rest of the base", #planned == 0)
    check("army first: no minelayer before the first squad, tanks are allowed",
        not allowed(units.minelayer) and allowed(units.tank))
    t.squads = { {} }
    t:ExpandBase()
    check("army first: then the base without the HQ", table.concat(planned, " ") == "SupplyDepot Hangar CommTower Hangar")
    check("army first: gun towers wait for combat units", t:BaseWaitsForArmy())
    for i = 1, 4 do tank(i * 10) end
    check("army first: four are enough for the first", not t:BaseWaitsForArmy())
    H.recycler = nil
end)

H.try("hold limit", function()
    local t = fresh()
    t:SetConfig("humanRules", true)
    check("other spending waits for the first squad", t:HoldsExtrasForArmy())
    H.now = H.now + 500
    check("but not forever", not t:HoldsExtrasForArmy())
    t = fresh()
    check("only under player rules", not t:HoldsExtrasForArmy())
end)

H.try("scrap for the building being started", function()
    local t = fresh()
    local units = aiCore.Units[t.faction]
    H.costs[units.barracks], H.costs[units.turret] = 8, 6
    local recycler = obj { team = 2, odf = units.recycler, class = "recycler", craft = true, deployed = true, pos = { x = 0, y = 0, z = 0 } }
    local rig = obj { team = 2, odf = units.constructor, class = "constructionrig", craft = true, pos = { x = 10, y = 0, z = 0 } }
    t:SetConfig("manageFactories", true)
    t.recyclerMgr.handle, t.constructorMgr.handle = recycler, rig
    t.constructorMgr.activeJob = { odf = units.barracks, path = H.vec(20, 0, 0), buildAttempts = 1 }
    t.CanIssueUnitByRules = function() return true end
    local function turretBought()
        aiCore.producer.Orders = {}
        aiCore.producer.Queue[2] = { { odf = units.turret, data = { producer = "recycler", type = "unit" } } }
        aiCore.producer.ProcessQueues(t)
        return #aiCore.producer.Queue[2] == 0
    end
    H.scrap = 10
    check("the ordered building keeps its scrap until work starts", not turretBought())
    rig.busy = true
    check("once work has started it is paid for", turretBought())
    rig.busy = false
    H.scrap = 14
    check("scrap above that is free", turretBought())
    H.scrap = nil
end)

H.try("buying without pilots", function()
    local t = fresh()
    local units = aiCore.Units[t.faction]
    t:SetConfig("humanRules", true)
    t:SetConfig("manageFactories", true)
    local recycler = obj { team = 2, odf = units.recycler, class = "recycler", craft = true, deployed = true, pos = { x = 0, y = 0, z = 0 } }
    t.recyclerMgr.handle = recycler
    t.CanIssueUnitByRules = function() return true end
    local oldPilot, pilots = GetPilot, 0
    GetPilot = function() return pilots end
    H.scrap = 30
    local function bought(odf)
        aiCore.producer.Orders = {}
        aiCore.producer.Queue[2] = { { odf = odf, data = { producer = "recycler", type = "unit" } } }
        aiCore.producer.ProcessQueues(t)
        return #aiCore.producer.Queue[2] == 0
    end
    check("a scavenger needs a pilot", not bought(units.scavenger))
    check("a constructor does not", bought(units.constructor))
    pilots = 1
    check("with one the scavenger is bought", bought(units.scavenger))
    GetPilot, H.scrap = oldPilot, nil
end)

H.try("enemies in a base without defenders", function()
    local t = fresh()
    local units = aiCore.Units[t.faction]
    t:SetConfig("humanRules", true)
    t:SetConfig("manageFactories", true)
    H.costs[units.tank], H.costs[units.lighttank], H.costs[units.scout], H.costs[units.armory] = 8, 8, 6, 10
    aiCore.producer.CostCache = {}
    local recycler = obj { team = 2, odf = units.recycler, class = "recycler", craft = true, deployed = true, pos = { x = 0, y = 0, z = 0 } }
    local factory = obj { team = 2, odf = units.factory, class = "factory", craft = true, deployed = true, pos = { x = 50, y = 0, z = 0 } }
    t.recyclerMgr.handle, t.factoryMgr.handle, H.recycler = recycler, factory, recycler
    local scav = obj { team = 2, odf = units.scavenger, class = "scavenger", craft = true, pos = { x = 20, y = 0, z = 0 } }
    t.scavengers = { scav }
    t.CanIssueUnitByRules = function() return true end
    local oldPilot, oldBuild, built = GetPilot, Build, nil
    GetPilot = function() return 5 end
    Build = function(_, odf) built = odf end
    local function ordered(scrap)
        H.now, H.scrap, built = H.now + 2, scrap, nil
        aiCore.producer.Orders = {}
        aiCore.producer.Queue[2] = { { odf = units.armory, data = { producer = "recycler", type = "unit" } } }
        aiCore.producer.ProcessQueues(t)
        return built
    end
    check("in peace the Armory is built", ordered(20) == units.armory)
    local harmless = obj { team = 1, odf = "avscav", class = "scavenger", craft = true, pos = { x = 100, y = 0, z = 0 } }
    check("an enemy scavenger is no emergency", ordered(20) == units.armory)
    local foe = obj { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 100, y = 0, z = 0 } }
    check("an enemy tank in the base: a tank before the Armory", ordered(20) == units.tank)
    check("a scout when that is all it can pay", ordered(7) == units.scout)
    check("else it saves up", ordered(5) == nil)
    local second = obj { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 120, y = 0, z = 0 } }
    H.now, H.scrap, built = H.now + 2, 20, nil
    aiCore.producer.Orders = { [factory] = { job = { odf = units.tank, data = { emergency = true } } } }
    t:BuildEmergencyDefender()
    check("two enemies, one tank on order: a scout as well", built == units.scout)
    second.alive, second.pos = false, { x = 900, y = 0, z = 0 }
    check("buildings wait as well", t:GetBuildJobDeferReason({ odf = units.silo, path = H.vec(900, 0, 0) }) == "base_emergency")
    local own = tank(30)
    check("a defender ends it", ordered(20) == units.armory)
    own.alive = false
    foe.pos = { x = 900, y = 0, z = 0 }
    check("so does the enemy leaving", ordered(20) == units.armory)
    local oldRig = GetConstructorHandle
    GetConstructorHandle = function() return recycler end
    t.commanderTankWantedUntil = H.now + 1000
    check("one scavenger: no tank for the commander yet", ordered(20) == units.armory)
    t.scavengers = { scav, scav, scav }
    check("a commander on foot gets a tank first", ordered(20) == units.tank)
    check("a scout is no use to it: it saves up", ordered(7) == nil)
    t.commanderTankWantedUntil, GetConstructorHandle = nil, oldRig
    foe.pos = { x = 100, y = 0, z = 0 }
    t:SetConfig("humanRules", false)
    check("only under player rules", ordered(20) == units.armory)
    GetPilot, Build, H.recycler, H.scrap = oldPilot, oldBuild, nil, nil
end)

H.try("spare pilots", function()
    local t = fresh()
    t:SetConfig("autoBuild", true)
    t:SetConfig("manageFactories", true)
    local dead = obj { team = 2, odf = "sspilo", class = "person", person = true, alive = false }
    t.pilots = { dead }
    local asked = 0
    t.recyclerMgr.addUnit = function() asked = asked + 1 end
    t:UpdatePilotResources()
    check("does not queue spare pilots that immediately retreat into the Recycler", asked == 0 and #t.pilots == 0)
    t:SetConfig("humanRules", true)
    H.now = H.now + 100
    t:UpdatePilotResources()
    check("a team under player rules also keeps them for tanks", asked == 0)
end)

H.try("waiting orders take no slot", function()
    for _, mode in ipairs({ "strategy", "advanced", "missions" }) do
        local rules = mode ~= "missions"
        local t = fresh()
        t:SetConfig("humanRules", mode == "strategy")
        if mode == "advanced" then t:SetConfig("waitingOrdersTakeSlots", false) end
        aiCore.producer.Queue[2], aiCore.producer.Orders = {}, {}
        t:SetStrategy("Light_Force") -- its Recycler list alone holds more scouts than there are slots
        t:CheckBuildList(t.recyclerBuildList, t.recyclerMgr)
        t:CheckBuildList(t.factoryBuildList, t.factoryMgr)
        local units, tanks, scout = aiCore.Units[t.faction], 0, nil
        for _, job in ipairs(aiCore.producer.Queue[2]) do
            if job.odf == units.tank or job.odf == units.lighttank then tanks = tanks + 1 end
            if job.odf == units.scout then scout = job end
        end
        if rules then
            check(mode .. ": tanks are ordered behind a long list of scouts", tanks >= 6)
            check("and a waiting order may be built", (t:CanIssueUnitByRules(scout)))
            for i = 1, 9 do aiCore.producer.Orders[obj { team = 2 }] = { team = 2, job = { odf = units.tank, data = { category = "tank", type = "unit" } } } end
            check("nine being built leave one slot", (t:CanIssueUnitByRules(scout)))
            aiCore.producer.Orders[obj { team = 2 }] = { team = 2, job = { odf = units.tank, data = { category = "tank", type = "unit" } } }
            check("ten leave none", not t:CanIssueUnitByRules(scout))
        else
            check("missions still count waiting orders", tanks == 0)
        end
        aiCore.producer.Queue[2], aiCore.producer.Orders = {}, {}
    end
end)

H.try("the scavenger limit holds when building", function()
    local t = fresh()
    t:SetConfig("humanRules", true)
    t:SetConfig("unitCaps", { scavenger = 5 })
    aiCore.producer.Queue[2], aiCore.producer.Orders = {}, {}
    local units = aiCore.Units[t.faction]
    local job = { odf = units.scavenger, data = { type = "unit" } }
    for i = 1, 4 do obj { team = 2, odf = units.scavenger, class = "scavenger", craft = true } end
    t.scavengers = {} -- not registered with the team yet
    check("a fifth may be built", (t:CanIssueUnitByRules(job)))
    local recycler = obj { team = 2, odf = units.recycler, class = "recycler", craft = true }
    aiCore.producer.Orders[recycler] = { team = 2, job = { odf = units.scavenger, data = { type = "unit" } } }
    check("not a sixth while it is being built", not t:CanIssueUnitByRules(job))
    aiCore.producer.Orders = {}
    local fifth = obj { team = 2, odf = units.scavenger, class = "scavenger", craft = true }
    check("nor once it has rolled out", not t:CanIssueUnitByRules(job))
    fifth.alive = false
    check("a lost one is replaced", (t:CanIssueUnitByRules(job)))
    t:SetConfig("humanRules", false)
    for i = 1, 3 do obj { team = 2, odf = units.scavenger, class = "scavenger", craft = true } end
    check("other modes are unchanged", (t:CanIssueUnitByRules(job)))
end)

H.try("extras grow with the army", function()
    local t = fresh()
    local units = aiCore.Units[t.faction]
    local function allowed(odf) return (t:CanIssueUnitByRules({ odf = odf, data = {} })) end
    t.firstSquadReady = true
    tank(500, units.turret, "turrettank")
    check("a normal team is not limited", allowed(units.turret))
    t:SetConfig("humanRules", true)
    for i = 1, 3 do tank(i * 10) end
    check("three combat units: one turret", not allowed(units.turret) and not allowed(units.apc))
    tank(40)
    check("four: a second one", allowed(units.turret))
    tank(510, units.turret, "turrettank")
    check("but no third", not allowed(units.turret) and allowed(units.tank))

    check("four units: the first gun tower may start", not t:BaseWaitsForArmy())
    obj { team = 2, odf = units.gunTower, class = "turret", building = true, pos = { x = 0, y = 0, z = 50 } }
    check("the next one waits for more units", t:BaseWaitsForArmy())
    t.IsBuildSiteThreatened = function() return false end
    t.GetBaseCenter = function() return nil end
    t:SetConfig("manageFactories", false)
    check("so does its power", t:GetBuildJobDeferReason({ odf = units.gunTower, path = H.vec(0, 0, 0) }) == "army_first"
        and t:GetBuildJobDeferReason({ odf = units.sPower, path = H.vec(0, 0, 0) }) == "army_first")
    check("silos and the supply depot do not", t:GetBuildJobDeferReason({ odf = units.silo, path = H.vec(0, 0, 0) }) == nil
        and t:GetBuildJobDeferReason({ odf = units.supply, path = H.vec(0, 0, 0) }) == nil)
    H.now = H.now + 200
    check("and nothing waits forever", not t:BaseWaitsForArmy())
end)

H.try("Factory recycled for pilots", function()
    local t = fresh()
    local units = aiCore.Units[t.faction]
    t:SetConfig("humanRules", true)
    H.costs[units.factory] = 10
    local oldPilot, oldInt, oldDeploy = GetPilot, GetODFInt, Deploy
    local pilots, toggles = 5, 0
    GetPilot = function() return pilots end
    GetODFInt = function(o, s, k, d)
        if k == "pilotHold" then return s == "ProducerClass" and 5 or d, true end
        if k == "scrapValue" then return s == "GameObjectClass" and 8 or d, true end
        return oldInt(o, s, k, d)
    end
    local factory = obj { team = 2, odf = units.factory, class = "factory", craft = true, deployed = true, pos = { x = 100, y = 0, z = 0 } }
    H.recycler = obj { team = 2, odf = units.recycler, class = "recycler", craft = true, deployed = true, pos = { x = 0, y = 0, z = 0 } }
    Deploy = function(h) toggles = toggles + 1 h.deployed = not h.deployed end
    H.scrap = 4
    check("not while there are pilots", not t:UpdateFactoryRecycling(factory, H.now))
    pilots = 1
    H.scrap = 1
    check("not when the new one is too expensive", not t:UpdateFactoryRecycling(factory, H.now))
    H.core.factory[2] = factory
    t:SetConfig("manageFactories", true)
    H.scrap = 1
    t.IsBuildSiteThreatened = function() return false end
    local function reason(odf) return t:GetBuildJobDeferReason({ odf = odf, path = { x = 50, y = 0, z = 0 } }) end
    check("meanwhile the constructor leaves the scrap alone", reason(units.supply) == "pilots_first"
        and reason(units.silo) == nil and reason(units.barracks) == nil)
    pilots = 3
    t.GetBaseCenter = function() return { x = 0, y = 0, z = 0 } end
    t.HasUnbuiltBasePlanNear = function() return true end
    local function remote(odf) return t:GetBuildJobDeferReason({ odf = odf, path = { x = 900, y = 0, z = 0 } }) end
    check("a far silo does not wait for the base, other buildings do",
        remote(units.silo) == nil and remote(units.supply) == "base_plans_first")
    t:SetConfig("humanRules", false)
    check("without player rules it does", remote(units.silo) == "base_plans_first")
    t:SetConfig("humanRules", true)
    check("not with pilots", reason(units.supply) ~= "pilots_first")
    pilots = 1
    H.scrap = 4
    H.costs[units.barracks] = 8
    t.constructorMgr.activeJob = { odf = units.barracks }
    check("not when the constructor needs that scrap", not t:UpdateFactoryRecycling(factory, H.now))
    t.constructorMgr.activeJob = nil
    factory.busy = true
    check("not while it builds", not t:UpdateFactoryRecycling(factory, H.now))
    factory.busy = false
    t.IsBuildSiteThreatened = function() return true end
    check("not with an enemy near", not t:UpdateFactoryRecycling(factory, H.now))
    t.IsBuildSiteThreatened = function() return false end
    check("out of pilots: it packs up", t:UpdateFactoryRecycling(factory, H.now) and toggles == 1 and factory.command ~= AiCommand.RECYCLE)
    check("nothing else is bought meanwhile", not (t:CanIssueUnitByRules({ odf = units.tank, data = {} })))
    H.core.factory[2] = factory
    t:SetConfig("manageFactories", true)
    local job = { odf = units.barracks, path = { x = 50, y = 0, z = 0 } }
    check("nor built, though the old one still stands", t:GetBuildJobDeferReason(job) == "factory_first")
    local run = t.factoryRecycling
    t.factoryRecycling = nil
    t:GetBuildJobDeferReason(job)
    check("a standing Factory ends that wait", job.factoryDeferredAt == nil)
    t.armyBuildingSince, t.factoryRecycling = 9999, run
    aiCore.ResetCombatStateAfterLoad()
    check("a load drops the timers", t.factoryRecycling == nil and t.nextFactoryRecycle == nil and t.armyBuildingSince == nil)
    t.factoryRecycling, t.nextFactoryRecycle = run, H.now + 180
    H.now = H.now + 5
    check("then it is recycled", t:UpdateFactoryRecycling(factory, H.now) and toggles == 1 and factory.command == AiCommand.RECYCLE)
    factory.alive = false
    t.factoryRebuildUntil = H.now + 200
    check("and done when it is gone", not t:UpdateFactoryRecycling(factory, H.now) and t.factoryRecycling == nil)
    factory.valid = false
    t:UpdateFactoryRecycling(factory, H.now)
    check("its scrap is kept until the new one is ordered", not (t:CanIssueUnitByRules({ odf = units.scout, data = {} }))
        and (t:CanIssueUnitByRules({ odf = units.factory, data = {} })) and (t:CanIssueUnitByRules({ odf = units.scavenger, data = {} })))
    factory.valid, factory.alive = true, true
    t:UpdateFactoryRecycling(factory, H.now)
    check("the new one ends that", not t:IsReplacingFactory())
    factory.alive, factory.deployed = true, true
    check("not again right away", not t:UpdateFactoryRecycling(factory, H.now))
    t:SetConfig("humanRules", false)
    H.now = H.now + 1000
    check("a normal team never does it", not t:UpdateFactoryRecycling(factory, H.now))
    GetPilot, GetODFInt, Deploy, H.recycler, H.scrap = oldPilot, oldInt, oldDeploy, nil, nil
    H.core.factory[2] = nil
    local before = t:CountArmy()
    aiCore.TrackWorldObject(obj { team = 2, odf = units.walker, class = "walker", craft = true, pos = { x = 0, y = 0, z = 0 } })
    check("walkers count as army", t:CountArmy() == before + 1)
end)

H.try("killProducers: the Recycler, then the Factory, outrank the rest", function()
    local t = fresh()
    local function value(class)
        return t:GetEconomicTargetValue(obj { team = 1, odf = class, class = class, pos = { x = 0, y = 0, z = 0 } })
    end
    check("off: a Constructor is worth more than a Recycler", value("constructionrig") > value("recycler"))
    t:SetConfig("killProducers", true)
    check("on: Recycler over Factory", value("recycler") > value("factory"))
    check("on: Factory over Constructor", value("factory") > value("constructionrig"))
    check("on: the Armory keeps its value", value("armory") == 3.25)
end)

H.try("attackForceMargin: more force right after an attack, fading", function()
    local t = fresh()
    local function need() return t:FinalizeStrategicGoal({ mode = "attack", threat = 10.0 }).requiredMinForce end
    local plain = need()
    t:SetConfig("attackForceMargin", 0.5)
    check("half again at first", math.abs(need() - plain * 1.5) < 0.01)
    H.now = H.now + 90
    check("half of that after 90 s", math.abs(need() - plain * 1.25) < 0.01)
    H.now = H.now + 200
    check("nothing after the fade", math.abs(need() - plain) < 0.01)
    t.attackWaitFrom = H.now + 500
    check("a clock that went back starts over", math.abs(need() - plain * 1.5) < 0.01)
    t:SetConfig("attackForceMargin", 0.5)
    check("defence is not held back", t:FinalizeStrategicGoal({ mode = "defend", threat = 10.0 }).requiredMinForce < plain * 1.01)
end)

H.try("an attack leaving restarts the margin, and only there", function()
    local t = fresh()
    t.strategicGoalTimer = 77.0
    t:NoteAttackLaunched()
    check("without a margin the goal schedule is untouched", t.strategicGoalTimer == 77.0 and t.attackWaitFrom == nil)
    t:SetConfig("attackForceMargin", 0.5)
    t:NoteAttackLaunched()
    check("with one the goals are weighed again", t.strategicGoalTimer == 0.0 and t.attackWaitFrom == H.now)
end)

H.try("Advanced's bigger army: units past the tenth slot count too", function()
    local t = fresh()
    local units = {}
    for i = 1, 12 do
        units[i] = tank(i * 10)
        t.naturalProducerObjects[units[i]] = true
    end
    local slots = GetTeamSlot
    GetTeamSlot = function(slot) return slot >= 5 and slot <= 14 and units[slot - 4] or nil end
    check("the player's ten by default", t:GetRuleUnitRoleCount("offense") == 10 and not t:CanQueueUnitByRules("tank", "svtank"))
    t:SetConfig("naturalProducerUnitClamp", { offense = 14, defense = 10, utility = 10 })
    check("twelve of fourteen", t:GetRuleUnitRoleCount("offense") == 12 and t:CanQueueUnitByRules("tank", "svtank") == true)
    t:SetConfig("attackForceMargin", 0.5)
    check("an army that can still grow waits", t:GetAttackMargin() == 1.5)
    for i = 13, 14 do t.naturalProducerObjects[tank(i * 10)] = true end
    check("fourteen is the limit", not t:CanQueueUnitByRules("tank", "svtank"))
    check("a full army does not wait", t:GetAttackMargin() == 1.0)
    GetTeamSlot = slots
end)

H.finish("aiCore army")
