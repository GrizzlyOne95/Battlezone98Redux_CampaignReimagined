-- A team's income and builder must not stop for good: parked scavengers drive to known scrap
-- fields, silos go up at them, and a constructor stuck on a build order is freed.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
IsSelected = function() return false end
GetScrap = function() return H.scrap or 100 end
Goto = function(h, target, priority)
    h.command, h.target = AiCommand.GO, target
    table.insert(H.commands, { handle = h, command = AiCommand.GO, target = target, priority = priority })
end
local stops = {}
Stop = function(h) h.command, h.busy = AiCommand.NONE, false; stops[#stops + 1] = h end

local aiCore = H.load(arg and arg[1] or "Scripts/aiCore.lua")
local check, handle = H.check, H.handle

H.try("scrap fields", function()
    H.reset()
    aiCore.ResetObjectCacheTracking()
    -- As in the engine, loose scrap is a building with the class label "scrap".
    local function piece(x)
        local h = H.addObject { class = "scrap", odf = "npscr1", building = true, team = 0, pos = { x = x, y = 0, z = 0 } }
        aiCore.TrackWorldObject(h)
        return h
    end
    local function team(n, rules)
        local t = aiCore.AddTeam(n, 2)
        t:SetConfig("humanRules", rules)
        t.GetNearestFriendlyScrapDropoff = function(_, pos) return nil, math.abs(pos.x) end
        t.GetNearestEnemyProducerDistance = function(_, pos) return math.abs(2000 - pos.x) end
        t.GetRelaxedThreatAtPosition = function() return 0 end
        t.scavengers = {}
        for i = 1, 3 do t.scavengers[i] = handle { team = n, odf = "svscav", class = "scavenger", craft = true } end
        return t
    end
    local function run(t, seconds)
        H.commands = {}
        for _ = 1, seconds do H.now = H.now + 1; t:SendParkedScavengers() end
    end
    local t = team(5, true)
    aiCore.ObjectCache.rescans = 1
    t:RefreshScrapHotspots()
    local near, far = piece(600), piece(900)
    aiCore.ObjectCache.rescans = 0
    t:RefreshScrapHotspots()
    check("loose scrap forms fields", #t.scrapFields == 2)
    local saved = aiCore.StripCircular(t)
    check("saves leave the fields out but keep what lay there at the start",
        saved.scrapFields == nil and saved.scrapHotspots == nil and #saved.startScrap == 2)

    t.scavengers[3].vel = { x = 10, y = 0, z = 0 }
    run(t, 5)
    check("a scavenger that just parked is left alone", #H.commands == 0)
    run(t, 10)
    local a, b = H.commands[1], H.commands[2]
    check("both parked scavengers go, the moving one does not", #H.commands == 2 and a.handle ~= b.handle
        and a.handle ~= t.scavengers[3] and b.handle ~= t.scavengers[3])
    check("nearest piece first, each its own piece, by Goto", a.target == near and b.target == far
        and a.command == AiCommand.GO)
    run(t, 30)
    check("a scavenger on its way is not ordered again", #H.commands == 0)

    -- Later scrap: unknown to a team under player rules, known to the others.
    near.valid, far.valid = false, false
    piece(50)
    local other = team(6, false)
    for _, x in ipairs({ t, other }) do x:RefreshScrapHotspots() end
    check("scrap dropped later is only known without player rules", #t.scrapFields == 0 and #other.scrapFields == 1)

    local scout = handle { team = 5, odf = "svfigh", craft = true }
    aiCore.TrackWorldObject(scout)
    t:RefreshScrapHotspots()
    check("under player rules it counts once an own craft was near it", #t.scrapFields == 1)
    scout.alive = false
    t:RefreshScrapHotspots()
    check("and is remembered", #t.scrapFields == 1)
    saved = aiCore.StripCircular(t)
    check("without going into the save", saved.knownScrap == nil and saved.seenScrap == nil)

    H.scrap = GetMaxScrap(6)
    run(other, 20)
    check("nobody is sent while the scrap store is full", #H.commands == 0)
    H.scrap = nil
    other.scrapFields[1].contested = true
    run(other, 20)
    check("nobody is sent to a field the enemy holds", #H.commands == 0)

    -- Silos go to rich fields far from a dropoff, on our side of the map, in any mode.
    H.reset()
    aiCore.ResetObjectCacheTracking()
    for i = 0, 19 do piece(700 + i); piece(1900 + i); piece(100 + i) end
    local s = team(7, false)
    s:SetConfig("autoBuild", true)
    s:SetConfig("manageConstructor", true)
    s.constructorMgr.handle = handle { team = 7, odf = "svcnst", class = "constructionrig", craft = true }
    s.FindSiloLocationNearHotspot = function(_, pos) return pos end
    local built = {}
    s.AddBuilding = function(_, odf, pos, prio) built[#built + 1] = { odf = odf, x = pos.x, prio = prio }; return true end
    s:RefreshScrapHotspots()
    for _, f in ipairs(s.scrapHotspots) do f.contested = true end
    s:PlanHotspotSilo()
    check("no silo where the enemy stands", #built == 0)
    for _, f in ipairs(s.scrapHotspots) do f.contested = false end
    s:PlanHotspotSilo()
    check("a silo is planned at the far field, not beside base or at the enemy's", #built == 1
        and built[1].prio == 11 and built[1].x > 690 and built[1].x < 730)
    s.GetNearestEnemyProducerDistance = function() return 9999 end
    s.buildingList = { [11] = { odf = aiCore.Units[s.faction].silo, path = H.vec(built[1].x, 0, 0) } }
    local threatened = false
    s.IsBuildSiteThreatened = function() return threatened end
    s:PlanHotspotSilo()
    check("the next silo waits until the first one stands", #built == 1)
    threatened = true
    s:PlanHotspotSilo()
    check("but not for one whose site the enemy holds", #built == 2)
    threatened, built[2] = false, nil
    s.buildingList[11].handle = handle { team = 7, odf = "svsilo", class = "scrapsilo", building = true }
    s:PlanHotspotSilo()
    check("then it is planned behind the rest of the base", #built == 2 and built[2].prio == nil and built[2].x > 1800)
    s.buildingList, built = {}, {}
    for _, f in ipairs(s.scrapHotspots) do f.dropoffDist = f.dropoffDist + 1000 end
    s:PlanHotspotSilo()
    check("a first silo a long drive away waits for the base too", #built == 1 and built[1].prio == nil)

    -- Player rules: many small fields, one more silo in the middle of those it saves driving for.
    s:SetConfig("humanRules", true)
    s.HasPlannedSiloNear = function() return false end
    s.GetNearestEnemyProducerDistance = function() return 5000 end
    s.buildingList = { [11] = { odf = aiCore.Units[s.faction].silo, path = H.vec(0, 0, 0),
        handle = handle { team = 7, odf = "sbsilo", class = "scrapsilo", building = true } } }
    local function field(x, contested) return { position = H.vec(x, 0, 0), totalValue = 10, dropoffDist = x, contested = contested } end
    s.scrapFields, built = { field(600) }, {}
    s:PlanHotspotSilo()
    check("a single field of ten is not worth a silo", #built == 0)
    s.scrapFields = { field(600), field(900), field(1200), field(3000, true) }
    s:PlanHotspotSilo()
    check("three near each other are, in the middle and ahead of the base", #built == 1 and built[1].x == 900 and built[1].prio == 9)
    s:SetConfig("humanRules", false)

    s:SetConfig("scavengerCount", 4)
    s:SetConfig("scrapHotspotMaxExtraScavengers", 5)
    check("rich fields raise the scavengers to five at most", (s:GetDesiredScavengerCountFromHotspots()) == 5)
    s:SetConfig("scavengerCount", 6)
    check("a higher configured count is kept", (s:GetDesiredScavengerCountFromHotspots()) == 6)
    H.objects = {}
    aiCore.ResetObjectCacheTracking()
end)

H.try("scavenger count", function()
    local t = aiCore.AddTeam(13, 2)
    t.scavengers = {}
    for i = 1, 3 do t.scavengers[i] = handle { team = 13, odf = "svscav", class = "scavenger", craft = true } end
    t.naturalProducerObjects = { [t.scavengers[1]] = true }
    check("scripted units are exempt from the caps", t:GetUnitCountByCategory("scavenger") == 1)
    t:SetConfig("humanRules", true)
    check("under player rules every scavenger counts", t:GetUnitCountByCategory("scavenger") == 3)
end)

local function builder(n, fields)
    local t = aiCore.AddTeam(n, 2)
    fields.team, fields.odf, fields.class, fields.craft, fields.canBuild = n, "svcnst", "constructionrig", true, true
    local con = handle(fields)
    H.core.constructor[n] = con
    t.CanIssueBuildingByRules = function() return true end
    t.ValidateBuildingPlacement = function() return true end
    t.constructorMgr.handle = con
    t.constructorMgr.pulseTimer = 0
    H.costs.svtowe = 10
    H.now = H.now + 100
    return t.constructorMgr, con
end
local function run(mgr, seconds) for _ = 1, seconds do H.now = H.now + 1; mgr:update() end end

H.try("constructor lost on a build order", function()
    H.reset()
    local mgr, con = builder(9, {})
    mgr.queue = { { odf = "svtowe", path = H.vec(0, 0, 0), priority = 1 } }
    run(mgr, 1)
    check("the build is ordered", #H.buildAts == 1)
    con.command, con.busy, con.pos = AiCommand.BUILD, true, { x = 190, y = 0, z = 0 }
    stops = {}
    run(mgr, 60)
    check("a rig that drifted away busy is freed once", #stops == 1)
    check("and it is ordered back to work", con.command ~= AiCommand.BUILD)
end)

H.try("build site without a route", function()
    H.reset()
    H.objects = {}
    local mgr, con = builder(16, { pos = { x = 75, y = 0, z = 0 } })
    local plan = { odf = "svtowe", path = H.vec(0, 0, 0), priority = 1 }
    mgr.teamObj.buildingList = { [1] = { odf = "svtowe", path = plan.path } }
    mgr.queue = { plan }
    local waited = 0
    local function drive(seconds) -- the engine drops the order each time
        for _ = 1, seconds do con.command = AiCommand.NONE run(mgr, 1) end
    end
    while plan.blockedReason == nil and waited < 60 do drive(1) waited = waited + 1 end
    check("a dropped drive order is noticed soon", plan.blockedReason == "no_route" and waited <= 15)
    drive(8)
    local site = mgr.teamObj.buildingList[1].path
    check("the plan moves to where the rig got to", GetDistance(H.vec(site.x, site.y, site.z), H.vec(75, 0, 0)) <= 30 and plan.path == site)
end)

H.try("finished building is seen at once", function()
    H.reset()
    local mgr, con = builder(15, {})
    local moved = 0
    H.objects = {}
    mgr.teamObj.ValidateBuildingPlacement = function() return #H.objects == 0, "object-obstruction" end
    mgr.teamObj.FindAlternateBuildingPlacement = function() moved = moved + 1 return H.vec(30, 0, 0) end
    mgr.queue = { { odf = "svtowe", path = H.vec(0, 0, 0), priority = 1 } }
    run(mgr, 1)
    check("the tower is ordered", #H.buildAts == 1)
    con.command, con.busy, con.deployed = AiCommand.BUILD, true, true
    for _ = 1, 80 do H.now = H.now + 0.05; mgr:update() end
    mgr.activeJob.completionCheckAt = H.now + 0.4 -- the regular scan is not due yet
    H.addObject { team = 15, odf = "svtowe", class = "turret", craft = true }
    con.busy, con.deployed = false, false
    for _ = 1, 3 do H.now = H.now + 0.05; mgr:update() end
    check("the job is done and the plan stays where it is", mgr.activeJob == nil and moved == 0)
    H.objects = {}
end)

H.try("from one silo to the next", function()
    for _, rules in ipairs({ true, false }) do
        H.reset()
        H.objects = {}
        local mgr, con = builder(15, {})
        local team = mgr.teamObj
        team.Config = team.Config or {}
        team.Config.humanRules = rules
        team.faction = team.faction or 2
        H.core.factory[15] = handle { team = 15, odf = "svmuf", class = "factory", craft = true, deployed = true }
        team.scrapHotspotTimer = H.now + 12
        local silo = aiCore.Units[team.faction].silo
        mgr.activeJob = { odf = silo, path = H.vec(0, 0, 0), priority = 11, wasBusy = true }
        H.addObject { team = 15, odf = silo, class = "scrapsilo", building = true }
        mgr.queue = { { odf = "svbarr", path = H.vec(500, 0, 0), priority = 10 } }
        mgr:update()
        if rules then
            check("a finished silo has the next one planned before the drive home",
                mgr.activeJob == nil and team.scrapHotspotTimer == 0)
            H.now = H.now + 5
            mgr:update()
            check("then the rig takes its next job", mgr.activeJob ~= nil)
        else
            check("without player rules it goes on at once", mgr.activeJob ~= nil and team.scrapHotspotTimer > H.now)
        end
    end
    H.objects = {}
end)

H.try("an unfolding Factory gets no second order", function()
    H.reset()
    aiCore.ResetObjectCacheTracking()
    local t = aiCore.AddTeam(12, 2)
    aiCore.TrackWorldObject(handle { team = 0, odf = "eggeizr1", class = "geyser" })
    local fac = handle { team = 12, odf = "svmuf", class = "factory", craft = true, command = AiCommand.GO_TO_GEYSER }
    t:ShouldDeferProducerDeploy(fac, H.now)
    fac.command = AiCommand.NONE
    local first = H.now
    check("held on arrival", t:ShouldDeferProducerDeploy(fac, first + 5))
    check("still held when the game runs slowly", t:ShouldDeferProducerDeploy(fac, first + 60))
    check("but not for ever", not t:ShouldDeferProducerDeploy(fac, first + 66))
    local lost = handle { team = 12, odf = "svmuf", class = "factory", craft = true, command = AiCommand.GO_TO_GEYSER, pos = { x = 500, y = 0, z = 0 } }
    t:ShouldDeferProducerDeploy(lost, first)
    lost.command = AiCommand.NONE
    check("one that stopped elsewhere is ordered again soon", not t:ShouldDeferProducerDeploy(lost, first + 20))
end)

H.try("finished tower goes to its own plan", function()
    H.reset()
    H.objects = {}
    local t = aiCore.AddTeam(13, 2)
    local near, far = H.vec(0, 0, 0), H.vec(30, 0, 0)
    t.buildingList = { [1] = { odf = "svtowe", path = near }, [2] = { odf = "svtowe", path = far } }
    t.constructorMgr.activeJob = { odf = "svtowe", path = near, priority = 1 }
    t.constructorMgr.queue = { { odf = "svtowe", path = far, priority = 2 } }
    local tower = H.addObject { team = 13, odf = "svtowe", class = "turret", craft = true }
    t:AddObject(tower)
    check("the neighbour's order stays and does not get the tower",
        #t.constructorMgr.queue == 1 and t.buildingList[2].handle == nil)
    check("the tower's own job can be completed", not t:IsObjectClaimedByOtherPlan(tower, 1, "svtowe", near))
    t.constructorMgr.activeJob = nil
    t.buildingList[1] = nil
    tower = H.addObject { team = 13, odf = "svtowe", class = "turret", craft = true }
    t:AddObject(tower)
    check("without a nearer plan it still links", t.buildingList[2].handle == tower)
    H.objects = {}
end)

H.try("factory before base and armory", function()
    H.reset()
    H.objects = {}
    local t = aiCore.AddTeam(12, 2)
    t.IsBuildSiteThreatened = function() return false end
    t.GetBaseCenter = function() return nil end
    t:SetConfig("manageFactories", true)
    t:SetConfig("manageConstructor", false)
    t:SetConfig("autoBuild", true)
    H.core.recycler[12] = handle { team = 12, odf = "svrecy", class = "recycler", craft = true, deployed = true }
    H.core.factory[12] = nil
    local orders = {}
    t.recyclerMgr.addUnit = function(_, odf) orders[odf] = true end
    local units = aiCore.Units[t.faction]
    local barracks = { odf = units.barracks, path = H.vec(0, 0, 0) }
    local silo = { odf = units.silo, path = H.vec(900, 0, 0) }
    check("without player rules the base does not wait", t:GetBuildJobDeferReason(barracks) == nil)
    t:SetConfig("humanRules", true)
    check("under player rules it waits for the factory, a silo does not",
        t:GetBuildJobDeferReason(barracks) == "factory_first" and t:GetBuildJobDeferReason(silo) == nil)
    t:UpdateBaseMaintenance()
    check("the factory is ordered, the armory is not", orders[units.factory] and not orders[units.armory])
    H.now = H.now + 300
    check("the wait is capped", t:GetBuildJobDeferReason(barracks) == nil)
    H.core.factory[12] = handle { team = 12, odf = units.factory, class = "factory", craft = true, deployed = true }
    H.now = H.now + 60
    t.HoldsExtrasForArmy = function() return true end
    t:UpdateBaseMaintenance()
    check("the armory also waits for the first squad", not orders[units.armory])
    t.HoldsExtrasForArmy = function() return false end
    H.now = H.now + 60
    t:UpdateBaseMaintenance()
    check("then it follows", orders[units.armory] == true)
end)

H.try("opening with the good scrap far away", function()
    H.reset()
    H.objects = {}
    local t = aiCore.AddTeam(13, 2)
    t:SetConfig("manageFactories", true)
    t:SetConfig("manageConstructor", true)
    t:SetConfig("autoBuild", true)
    t:SetConfig("humanRules", true)
    t:SetConfig("minScavengers", 4)
    t.GetNearestEnemyProducerDistance = function() return 5000 end
    t.HasPlannedSiloNear = function() return false end
    H.core.constructor[13] = nil
    local units = aiCore.Units[t.faction]
    local near = { position = H.vec(50, 0, 0), totalValue = 10, dropoffDist = 50 }
    local far = { position = H.vec(900, 0, 0), totalValue = 20, dropoffDist = 900 }
    t.scrapHotspots = { near }
    check("scrap at home: the usual order", t:ScavengersBeforeConstructor() == nil)
    t.scrapHotspots = { near, far }
    check("scrap at both: two scavengers first", t:ScavengersBeforeConstructor() == 2)
    t.scrapHotspots = { far }
    check("only far away: one", t:ScavengersBeforeConstructor() == 1)
    t:SetConfig("humanRules", false)
    check("not without player rules", t:ScavengersBeforeConstructor() == nil)
    t:SetConfig("humanRules", true)

    local queue = aiCore.producer.Queue
    local function first()
        queue[13] = { { odf = units.scavenger, data = { priority = 5 } }, { odf = units.constructor, data = { priority = 0 } } }
        aiCore.producer.SortQueue(13, t)
        return queue[13][1].odf
    end
    t.scavengers = {}
    check("the first scavenger comes before the constructor", first() == units.scavenger)
    t.scavengers = { handle { team = 13, odf = units.scavenger, craft = true } }
    check("the second does not", first() == units.constructor)
    local rig = handle { team = 13, odf = units.constructor, class = "constructionrig", craft = true }
    H.core.constructor[13] = rig
    check("with the constructor out the others follow first", first() == units.scavenger)

    -- Its silo is planned at once, and looked for again each second while it waits.
    t.constructorMgr.handle = rig
    t.scrapHotspotTimer = H.now + 12
    local looks = 0
    t.PlanHotspotSilo = function() looks = looks + 1 end
    t.RefreshScrapHotspots = function() end
    t:UpdateScrapAwareness()
    check("a new constructor has its silo planned at once", looks == 1 and t.constructorMgr.pickJobAt > H.now)
    H.now = H.now + 1.1
    t:UpdateScrapAwareness()
    check("a look that came too early is repeated", looks == 2)
    H.now = H.now + 5
    t:UpdateScrapAwareness()
    H.now = H.now + 1.1
    t:UpdateScrapAwareness()
    check("then the usual interval is back", looks == 3)

    -- Scouts and turrets leave the Factory its scrap.
    local recycler = handle { team = 13, odf = units.recycler, class = "recycler", craft = true, deployed = true }
    t.recyclerMgr.handle = recycler
    t.scavengers = {}
    t:SetConfig("minScavengers", 0)
    t.CanIssueUnitByRules = function() return true end
    local function scoutBought()
        aiCore.producer.Orders = {}
        queue[13] = { { odf = units.scout, data = { producer = "recycler", type = "unit" } } }
        aiCore.producer.ProcessQueues(t)
        return #queue[13] == 0
    end
    t.factoryMgr.handle = nil
    check("no scout before the Factory", not scoutBought())
    t:SetConfig("humanRules", false)
    check("other modes are unchanged", scoutBought())
    t:SetConfig("humanRules", true)
    t.factoryMgr.handle = handle { team = 13, odf = units.factory, class = "factory", craft = true, deployed = true }
    check("with it scouts are bought", scoutBought())
    queue[13] = nil
    H.objects = {}
end)

H.try("constructor on a winding road", function()
    H.reset()
    local mgr, con = builder(14, { pos = { x = 300, y = 0, z = 0 } })
    mgr.queue = { { odf = "svtowe", path = H.vec(0, 0, 0), priority = 1 } }
    run(mgr, 1)
    local job, kept = mgr.activeJob, true
    for _ = 1, 60 do
        con.pos.x = con.pos.x + 5
        run(mgr, 1)
        kept = kept and mgr.activeJob == job
    end
    check("a detour leading away from the site is not a failure", job ~= nil and kept)
    local still = 0
    while mgr.activeJob == job and still < 60 do run(mgr, 1) still = still + 1 end
    check("a rig that stops on the way is", still >= 15 and still <= 30)
    con.pos = { x = 300, y = 0, z = 0 }
    mgr.queue, mgr.activeJob = { { odf = "svtowe", path = H.vec(0, 0, 0), priority = 1 } }, nil
    run(mgr, 1)
    job = mgr.activeJob
    local t = 0
    while mgr.activeJob == job and t < 200 do
        t = t + 1
        con.pos = { x = (math.floor(t / 10) % 2 == 0) and 300 or 380, y = 0, z = 0 }
        run(mgr, 1)
    end
    check("nor may it drive to and fro for ever", t > 100 and t < 140)
end)

H.try("constructor never deploys at the site", function()
    H.reset()
    local mgr, con = builder(10, {})
    mgr.queue = { { odf = "svtowe", path = H.vec(0, 0, 0), priority = 1 } }
    run(mgr, 1)
    con.command, con.busy = AiCommand.BUILD, true
    stops = {}
    run(mgr, 30)
    check("a slow start is given time", #stops == 0)
    run(mgr, 40)
    check("a rig that never deploys is freed once", #stops == 1)
    con.command, con.busy = AiCommand.NONE, false
    H.now = H.now + 60
    run(mgr, 5)
    con.command, con.busy = AiCommand.BUILD, true
    run(mgr, 20)
    check("its next build is left to start", #H.buildAts >= 2 and #stops == 1)

    H.reset()
    mgr, con = builder(11, {})
    mgr.queue = { { odf = "svtowe", path = H.vec(0, 0, 0), priority = 1 } }
    run(mgr, 1)
    con.command, con.busy, con.deployed = AiCommand.BUILD, true, true
    stops = {}
    run(mgr, 200)
    check("a deployed rig is building and is never interrupted", #stops == 0)
end)

H.try("waiting for scrap", function()
    H.reset()
    H.scrap = 5
    local mgr, con = builder(12, { command = AiCommand.GO, pos = { x = 55, y = 0, z = 0 } })
    mgr.queue = { { odf = "svtowe", path = H.vec(0, 0, 0), priority = 1 } }
    stops = {}
    run(mgr, 1)
    check("still driving in at 55 m", #stops == 0)
    con.pos = { x = 40, y = 0, z = 0 }
    run(mgr, 5)
    check("waits outside the footprint", #stops == 1 and #H.buildAts == 0)
    H.scrap = 50
    run(mgr, 1)
    check("builds from there once it can pay", #H.buildAts == 1)
    H.scrap = nil
end)

H.finish("aiCore economy")
