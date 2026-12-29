-- Regression coverage for the aiCore correctness fixes (bug numbers refer to the aiCore audit).
-- Each case fails against the pre-fix aiCore.lua.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local source = arg and arg[1] or "Scripts/aiCore.lua"
local aiCore = H.load(source)
local check, handle = H.check, H.handle

aiCore.Units[1] = { recycler = "avrecy", factory = "avmuf", constructor = "avcnst", armory = "avslf",
    scavenger = "avscav", scout = "avfigh", turret = "avturr", pilot = "aspilo", tank = "avtank", soldier = "aspilo" }
aiCore.Units[2] = { recycler = "svrecy", factory = "svmuf", constructor = "svcnst", armory = "svslf",
    scavenger = "svscav", scout = "svfigh", turret = "svturr", pilot = "sspilo", tank = "svtank" }
aiCore.Units[3] = { recycler = "cvrecy", factory = "cvmuf", constructor = "cvcnst", armory = "cvslf",
    scavenger = "cvscav", scout = "cvfigh", turret = "cvturr", pilot = "cspilo", tank = "cvtnk" }

local function newTeam(num, faction)
    local t = aiCore.Team:new(num, faction or 1)
    -- Fixture teams are AI teams: let the mocks drive them regardless of human defaults.
    t.Config.manageBase, t.Config.manageFactories, t.Config.manageConstructor = true, true, true
    t.Config.autoBuild, t.Config.manageTacticalOrders, t.Config.manageSpecialCombat = true, true, true
    return t
end

-- Bug 1: pilots/basePositions/... were class-level tables shared by every team.
H.try("bug 1", function()
    local a, b = newTeam(2), newTeam(5)
    local shared = false
    for _, key in ipairs({ "pilots", "basePositions", "activeTugJobs", "cargoJobs", "assistedUnits", "enemyTargets" }) do
        if rawget(a, key) == nil or rawget(b, key) == nil or a[key] == b[key] then shared = true end
    end
    check("bug 1: teams own their pilots/basePositions/job tables", not shared)
    a.basePositions.center = { x = 1 }
    check("bug 1: one team's base position does not leak into another", b.basePositions.center == nil)
end)

-- Bug 2: addUnit shadow entries (no build-list slot) were never consumed.
H.try("bug 2", function()
    local t = newTeam(2, 2)
    local rec = handle { team = 2, odf = "svrecy", class = "recycler", craft = true, deployed = true }
    H.core.recycler[2] = rec
    t.recyclerMgr.handle = rec
    t.recyclerMgr:addUnit("sspilo", 0)
    check("bug 2: pilot job queued once", #t.recyclerMgr.queue == 1)
    local pilot = handle { team = 2, odf = "sspilo", class = "person", person = true, pos = { x = 10, y = 0, z = 0 } }
    t:AddObject(pilot)
    check("bug 2: producing the unit consumes its shadow entry", #t.recyclerMgr.queue == 0)
    H.reset()
    t.recyclerMgr:addUnit("sspilo", 0)
    check("bug 2: the slot can be queued again afterwards", #t.recyclerMgr.queue == 1)
end)

-- Bug 3: retaliation must not pick the inert mdmgun, and must restore the prior mask.
H.try("bug 3", function()
    local t = newTeam(2, 2)
    local mgr = t.weaponMgr
    local tank = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [3] = "gmdmgun" }, mask = 3 }
    local sniper = handle { team = 1, odf = "aspilo", class = "person", person = true }
    t.combatUnits = { tank }
    tank.shotBy, tank.lastShot = sniper, H.now
    mgr.retaliationUpdateAt = 0
    mgr:UpdateRetaliation(0.1)
    check("bug 3: inert mdmgun is never selected as the retaliation weapon", tank.mask == 3)

    local gunner = handle { team = 2, odf = "svfigh", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [1] = "gpopgun" }, mask = 1 }
    t.combatUnits = { gunner }
    gunner.shotBy, gunner.lastShot = sniper, H.now
    mgr.retaliationUpdateAt = 0
    mgr:UpdateRetaliation(0.1)
    check("bug 3: popgun is selected against the sniper", gunner.mask == 2)
    H.now = H.now + 10.0
    gunner.shotBy = nil
    mgr.retaliationUpdateAt = 0
    mgr:UpdateRetaliation(0.1)
    check("bug 3: the prior weapon mask is restored when retaliation ends", gunner.mask == 1)
end)

-- Bug 4: time-sliced managers got one frame's step instead of the time since their last run.
H.try("bug 4", function()
    local t = newTeam(2, 2)
    t.Config.manageBase, t.Config.autoBuild = false, false
    local seen = {}
    t.cloakMgr.Update = function(_, dt) seen[#seen + 1] = dt end
    for _ = 1, 9 do
        H.now = H.now + 0.1
        pcall(t.Update, t)
    end
    check("bug 4: cloak manager receives the elapsed time between its runs",
        #seen >= 2 and math.abs(seen[2] - 0.4) < 0.05)
    local cm = aiCore.CloakingManager.new(2)
    cm.teamObj = t
    local u = handle { team = 2, odf = "cvfigh", class = "wingman", craft = true }
    cm.cloakers = { u }
    H.cloaks = {}
    cm:Update(1.5); cm:Update(1.5)
    check("bug 4: cloak pulse period is measured in elapsed time, not frames", #H.cloaks == 1)
end)

-- Bug 5: a destroyed factory (MUF) is a recycler build, never a constructor job.
H.try("bug 5", function()
    local t = newTeam(2, 2)
    local rec = handle { team = 2, odf = "svrecy", class = "recycler", craft = true, deployed = true }
    local con = handle { team = 2, odf = "svcnst", class = "constructionrig", craft = true }
    H.core.recycler[2], H.core.constructor[2], H.core.factory[2] = rec, con, nil
    t.recyclerMgr.handle, t.constructorMgr.handle = rec, con
    t.basePositions.factory = { x = 5, y = 0, z = 5 }
    t.expandTimer = H.now + 1000
    t:UpdateAutoBase()
    check("bug 5: no constructor job is created for the factory vehicle", #t.constructorMgr.queue == 0 and next(t.buildingList) == nil)
    local queued = false
    for _, q in ipairs(t.recyclerMgr.queue) do if q.odf == "svmuf" then queued = true end end
    check("bug 5: the recycler is asked to build the replacement factory", queued)
end)

-- Bug 6: neighbouring same-type plans must not alias to one building.
H.try("bug 6", function()
    local t = newTeam(2, 2)
    local rec = handle { team = 2, odf = "svrecy", class = "recycler", craft = true }
    H.core.recycler[2] = rec
    t.constructorMgr.handle = nil
    t.buildingList = {
        [10] = { odf = "svtowe", path = { x = 0, y = 0, z = 0 }, priority = 10 },
        [11] = { odf = "svtowe", path = { x = 35, y = 0, z = 0 }, priority = 11 },
    }
    H.objects = {}
    H.addObject { team = 2, odf = "svtowe", building = true, class = "turret", pos = { x = 0, y = 0, z = 0 } }
    t:CheckConstruction()
    check("bug 6: first tower links to the existing tower", t.buildingList[10].handle ~= nil)
    check("bug 6: the second tower plan is not aliased to the first tower", t.buildingList[11].handle == nil)
    local queuedSecond = false
    for _, q in ipairs(t.constructorMgr.queue) do if q.priority == 11 then queuedSecond = true end end
    check("bug 6: the second tower is queued to be built", queuedSecond)
    H.objects = {}
end)

-- Bug 7: one failing team/manager must not stop every other team.
H.try("bug 7", function()
    local savedTeams = aiCore.ActiveTeams
    local ran = {}
    aiCore.ActiveTeams = {
        [2] = { Update = function() error("boom from team 2") end },
        [5] = { Update = function() ran[5] = (ran[5] or 0) + 1 end },
    }
    local out = {}
    local realPrint = print
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok1 = pcall(aiCore.Update)
    H.now = H.now + 0.2
    local ok2 = pcall(aiCore.Update)
    print = realPrint
    aiCore.ActiveTeams = savedTeams
    check("bug 7: aiCore.Update survives a failing team", ok1 and ok2)
    check("bug 7: the other team keeps updating", ran[5] == 2)
    local logged = 0
    for _, line in ipairs(out) do if string.find(line, "boom from team 2", 1, true) then logged = logged + 1 end end
    check("bug 7: the same error is logged once", logged == 1)
end)

-- Bug 8: CRA scavengers (cv* odfs) must not enter the combat pool.
H.try("bug 8", function()
    local t = newTeam(3, 3)
    local rec = handle { team = 3, odf = "cvrecy", class = "recycler", craft = true }
    H.core.recycler[3] = rec
    t.recyclerMgr.handle = rec
    t.recyclerBuildList[1] = { odf = "cvscav", priority = 1 }
    t.recyclerMgr.queue = { { odf = "cvscav", priority = 1 } }
    local scav = handle { team = 3, odf = "cvscav", class = "scavenger", craft = true, pos = { x = 5, y = 0, z = 0 } }
    t:AddObject(scav)
    local inPool, inCloakers = false, false
    for _, u in ipairs(t.pool) do if u == scav then inPool = true end end
    for _, u in ipairs(t.cloakers) do if u == scav then inCloakers = true end end
    check("bug 8: a linked CRA scavenger is not added to the combat pool", not inPool and not inCloakers)
    t.recyclerBuildList[2] = { odf = "cvtnk", priority = 2 }
    t.recyclerMgr.queue = { { odf = "cvtnk", priority = 2 } }
    local tank = handle { team = 3, odf = "cvtnk", class = "wingman", craft = true, pos = { x = 5, y = 0, z = 0 } }
    t:AddObject(tank)
    local tankInPool = false
    for _, u in ipairs(t.pool) do if u == tank then tankInPool = true end end
    check("bug 8: a CRA combat tank still joins the pool", tankInPool)
end)

-- Bug 9: the cloak manager never touches a human-piloted craft.
H.try("bug 9", function()
    local t = newTeam(1, 3)
    local mine = handle { team = 1, odf = "cvfigh", class = "wingman", craft = true }
    H.playerHandle = mine
    t.cloakMgr.cloakers = { mine }
    H.cloaks = {}
    t.cloakMgr.pulseTimer = 100.0
    t.cloakMgr:Update(10.0)
    check("bug 9: a human-piloted CRA craft is not re-cloaked", #H.cloaks == 0)
    H.playerHandle = nil
end)

-- Bug 10: weapon-mask resets must not hit a human-piloted craft.
H.try("bug 10", function()
    local t = newTeam(1, 1)
    local mine = handle { team = 1, odf = "avtank", class = "wingman", craft = true,
        weapons = { [0] = "gquake", [1] = "gchain" }, mask = 2 }
    H.playerHandle = mine
    local mgr = t.weaponMgr
    mgr.thumperUsers = { { handle = mine, mask = 1, timer = 5.0 } }
    mgr.fieldUsers = { { handle = mine, mask = 1, timer = 15.0 } }
    mgr.mineUsers = { { handle = mine, mask = 1, timer = 5.0 } }
    H.weaponMasks = {}
    mgr:UpdateThumpers(0.1)
    mgr:UpdateFields(0.1)
    mgr:UpdateMines(0.1)
    check("bug 10: the player's weapon mask is never rewritten", #H.weaponMasks == 0 and mine.mask == 2)
    H.playerHandle = nil
end)

-- Bug 12: StripCircular drops only true cycles, not shared (DAG) tables.
H.try("bug 12", function()
    local shared = { x = 1, y = 2 }
    local data = { plan = { path = shared }, job = { path = shared } }
    local out = aiCore.StripCircular(data)
    check("bug 12: a table referenced twice survives in both places", out.plan.path and out.job.path
        and out.plan.path.x == 1 and out.job.path.y == 2)
    local cyc = { name = "a" }
    cyc.self = cyc
    local out2 = aiCore.StripCircular({ c = cyc })
    check("bug 12: a real cycle is still cut", out2.c.name == "a" and out2.c.self == nil)
end)

-- Bug 13: Load restores squad.teamObj and rebuilds the object cache.
H.try("bug 13", function()
    local t = newTeam(2, 2)
    local leader = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    local sq = aiCore.Squad:new(leader)
    sq.teamObj = t
    t.squads = { sq }
    aiCore.ActiveTeams = { [2] = t }
    local saved = aiCore.Save()
    H.objects = {}
    local alive1 = H.addObject { team = 2, odf = "svtank", class = "wingman", craft = true }
    aiCore.ResetObjectCacheTracking()
    aiCore.Load(saved)
    aiCore.Update()   -- the object cache rebuild waits for the first Update after Load
    local loadedTeam = aiCore.ActiveTeams[2]
    check("bug 13: loaded squads point back at their team", loadedTeam.squads[1].teamObj == loadedTeam)
    check("bug 13: the object cache is repopulated after Load", #aiCore.GetCachedTeamCraft(2) == 1
        and aiCore.GetCachedTeamCraft(2)[1] == alive1)
    check("bug 1/13: loaded teams keep their own tables",
        type(rawget(loadedTeam, "pilots")) == "table" and type(rawget(loadedTeam, "basePositions")) == "table")
    H.objects = {}
    aiCore.ActiveTeams = {}
end)

-- Bug 14: a constructor job the engine keeps rejecting must time out and free the queue.
H.try("bug 14", function()
    H.buildAts = {}
    local t = newTeam(2, 2)
    local con = handle { team = 2, odf = "svcnst", class = "constructionrig", craft = true, canBuild = true }
    H.core.constructor[2] = con
    t.constructorMgr.handle = con
    t.Config.buildingPlacementRetryDelay = 1
    t.CanIssueBuildingByRules = function() return true end
    t.ValidateBuildingPlacement = function() return true end
    t.constructorMgr.queue = {
        { odf = "svtowe", path = { x = 0, y = 0, z = 0 }, priority = 1 },
        { odf = "svpowr", path = { x = 200, y = 0, z = 0 }, priority = 2 },
    }
    H.costs.svtowe = 10
    local mgr = t.constructorMgr
    local reachedSecond = false
    for _ = 1, 600 do
        H.now = H.now + 3.0
        mgr.pulseTimer = 0
        mgr:update()
        if mgr.activeJob and mgr.activeJob.odf == "svpowr" then reachedSecond = true break end
    end
    check("bug 14: a rejected constructor job eventually lets the next job start", reachedSecond)
    local attempts = 0
    for _, b in ipairs(H.buildAts) do if b.odf == "svtowe" then attempts = attempts + 1 end end
    check("bug 14: BuildAt retries are capped", attempts <= 6 * 3)
end)

-- Live 557: an idle constructor left holding a stale BUILD command must still travel and build.
H.try("live 557 stale build", function()
    H.buildAts, H.commands = {}, {}
    local t = newTeam(2, 2)
    local con = handle { team = 2, odf = "svcnst", class = "constructionrig", craft = true, canBuild = true,
        command = AiCommand.BUILD, busy = false }
    H.core.constructor[2] = con
    t.constructorMgr.handle = con
    t.CanIssueBuildingByRules = function() return true end
    t.ValidateBuildingPlacement = function() return true end
    local mgr = t.constructorMgr
    mgr.queue = { { odf = "svtowe", path = H.vec(300, 0, 0), priority = 1 } }
    H.costs.svtowe = 10
    H.now = H.now + 1.0
    mgr.pulseTimer = 0
    mgr:update()
    local go = false
    for _, c in ipairs(H.commands) do if c.handle == con and c.command == AiCommand.GO then go = true end end
    check("live 557: a stale BUILD does not stop the GO to a far site", go)
    -- At the site, still holding the stale BUILD: BuildAt is issued.
    con.command = AiCommand.BUILD
    mgr.activeJob.path = H.vec(0, 0, 0)
    mgr.activeJob.placementValidUntil = nil
    H.now = H.now + 1.0
    mgr.pulseTimer = 0
    mgr:update()
    check("live 557: a stale BUILD at the site still gets a BuildAt", #H.buildAts == 1)
    -- Right after our own BuildAt the BUILD is fresh: no second BuildAt inside the grace window.
    H.now = H.now + 1.0
    mgr.pulseTimer = 0
    mgr:update()
    check("live 557: a fresh BuildAt is not repeated inside the grace window", #H.buildAts == 1)
    -- Past the grace window an idle BUILD is stale again: BuildAt is retried.
    H.now = H.now + aiCore.Constants.CONSTRUCTOR_BUILD_GRACE + 1.0
    mgr.pulseTimer = 0
    mgr:update()
    check("live 557: an idle BUILD past the grace window gets a retry", #H.buildAts == 2)
    mgr.activeJob, mgr.queue = nil, {}
end)

-- Bug 15: SetStrategy must not requeue a composition that is already in the producer.
H.try("bug 15", function()
    H.reset()
    local t = newTeam(2, 2)
    local rec = handle { team = 2, odf = "svrecy", class = "recycler", craft = true, deployed = true }
    H.core.recycler[2] = rec
    t.recyclerMgr.handle = rec
    t:SetStrategy("Balanced")
    t:CheckBuildList(t.recyclerBuildList, t.recyclerMgr)
    t:CheckBuildList(t.factoryBuildList, t.factoryMgr)
    local before = #(producer.Queue[2] or {})
    t:SetStrategy("Balanced")
    t:CheckBuildList(t.recyclerBuildList, t.recyclerMgr)
    t:CheckBuildList(t.factoryBuildList, t.factoryMgr)
    local after = #(producer.Queue[2] or {})
    check("bug 15: the composition was queued", before > 0)
    check("bug 15: re-setting the strategy does not double the queued work", after == before)
end)

-- Bug 16: a failed double-weapon roll resets to single weapons; no unbounded list growth.
H.try("bug 16", function()
    local t = newTeam(2, 2)
    local tank = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [1] = "gcannon" }, mask = 1 }
    local realRandom = math.random
    math.random = function() return 1 end
    t:SetDoubleWeaponMask(tank, 100, 0)
    check("bug 16: a successful roll applies the double mask", tank.mask == 3)
    math.random = function() return 100 end
    t:SetDoubleWeaponMask(tank, 1, 0)
    math.random = realRandom
    check("bug 16: a failed roll puts the unit back on single weapons", tank.mask == 1)
    local grew = t.doubleUsers and #t.doubleUsers or 0
    math.random = function() return 1 end
    for _ = 1, 10 do t:SetDoubleWeaponMask(tank, 100, 0) end
    math.random = realRandom
    check("bug 16: repeated successes do not grow the team list", (t.doubleUsers and #t.doubleUsers or 0) == grew)
    -- The manager holds each roll for 30-45 s; it must not re-roll every second.
    local mgr = t.weaponMgr
    mgr.doubleUsers = { tank }
    mgr.doubleMaskCheckAt = {}
    local rolls = 0
    local realSet = t.SetDoubleWeaponMask
    t.SetDoubleWeaponMask = function(self, h, ...) rolls = rolls + 1 end
    local start = H.now
    for s = 0, 29 do H.now = start + s; mgr:UpdateDoubleWeapons(1.0) end
    check("bug 16: one roll in the first 30 s, not one per second", rolls == 1)
    for s = 30, 46 do H.now = start + s; mgr:UpdateDoubleWeapons(1.0) end
    check("bug 16: the unit re-rolls once the hold expires", rolls == 2)
    t.SetDoubleWeaponMask = realSet
    H.now = start
end)

-- Bug 17: a minelayer with no reachable depot must retry instead of sticking in "reloading".
H.try("bug 17", function()
    local t = newTeam(2, 2)
    local mgr = t.minelayerMgr
    local ml = handle { team = 2, odf = "svmine", class = "minelayer", craft = true, ammo = 0.05 }
    mgr.minelayers = { ml }
    mgr.minefields = { { x = 100, y = 0, z = 0 } }
    mgr.currentField[ml], mgr.outbound[ml], mgr.laying[ml], mgr.reloading[ml] = 0, false, false, false
    H.objects = {}
    H.commands = {}
    mgr:Update()
    check("bug 17: no depot yet, nothing issued", #H.commands == 0)
    local depot = H.addObject { team = 2, odf = "svsupp", class = "supplydepot", building = true, pos = { x = 50, y = 0, z = 0 } }
    H.now = H.now + 6.0
    mgr:Update()
    check("bug 17: the unit is sent to the depot once one exists",
        #H.commands == 1 and H.commands[1].command == AiCommand.GO and H.commands[1].target == depot)
    H.objects = {}
end)

-- Bug 18: fewer than three howitzers still form a squad and get orders.
H.try("bug 18", function()
    local t = newTeam(2, 2)
    local mgr = t.howitzerMgr
    local how = handle { team = 2, odf = "svartl", class = "howitzer", craft = true, pos = { x = 0, y = 0, z = 0 } }
    mgr.howitzers = { how }
    mgr:Update(100.0)
    check("bug 18: a single howitzer forms a squad", mgr.squads[1] ~= nil and mgr.squads[1][1] == how)
    mgr.howitzers = {}
    mgr:Update(100.0)
    check("bug 18: losing every howitzer clears the stale squads", next(mgr.squads) == nil)
end)

-- Bug 19: a built-but-unforwarded unit must not be rebuilt by stuck-order recovery.
H.try("bug 19", function()
    H.reset()
    H.objects = {}
    local t = newTeam(2, 2)
    local rec = handle { team = 2, odf = "svrecy", class = "recycler", craft = true, deployed = true }
    H.core.recycler[2] = rec
    t.recyclerMgr.handle = rec
    t.constructorMgr.handle = nil
    t.CanIssueUnitByRules = function() return true end
    t.UpdateBuildAccountState = function() end
    H.objects[1] = rec
    producer.QueueJob("svtank", 2, nil, nil, { priority = 1, type = "unit", producer = "recycler" })
    producer.ProcessQueues(t)
    check("bug 19: the build was ordered", #H.builds == 1 and producer.Orders[rec] ~= nil)
    -- The unit appears, but nothing calls aiCore.AddObject for it.
    H.addObject { team = 2, odf = "svtank", class = "wingman", craft = true, pos = { x = 20, y = 0, z = 0 } }
    H.now = H.now + 25.0
    producer.ProcessQueues(t)
    check("bug 19: the finished build is not requeued", producer.Orders[rec] == nil and #producer.Queue[2] == 0)
    H.objects = {}
end)

-- Bug 20: craft whose team changed leave the per-team lists.
H.try("bug 20", function()
    local t = newTeam(2, 2)
    local stolen = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    t.combatUnits = { stolen }
    t.pool = { stolen }
    t.weaponMgr.mortarUsers = { { handle = stolen, mask = 1 } }
    stolen.team = 5
    t:PruneForeignUnits()
    check("bug 20: stolen craft are dropped from the team lists",
        #t.combatUnits == 0 and #t.pool == 0 and #t.weaponMgr.mortarUsers == 0)
end)

-- Bug 21: overrides for a team that does not exist yet must not rewrite the global default.
H.try("bug 21", function()
    local before = aiCore.DefaultNativeConfig.nativeStandoffFraction
    aiCore.SetNativeTacticsConfig(9, { nativeStandoffFraction = 0.123 })
    check("bug 21: the global default config is untouched", aiCore.DefaultNativeConfig.nativeStandoffFraction == before)
    local team = aiCore.AddTeam(9, 1)
    check("bug 21: the parked override applies once the team exists", team.Config.nativeStandoffFraction == 0.123)
    aiCore.ActiveTeams[9] = nil
end)

-- Bug 22: negative missile-threat lookups are cached.
H.try("bug 22", function()
    H.openOdfCalls = {}
    for _ = 1, 20 do aiCore.GetMissileThreatType("gplainbullet") end
    check("bug 22: a non-missile ordnance odf is opened once, not per bullet", (H.openOdfCalls["gplainbullet"] or 0) == 1)
end)

-- Bug 23: empty native-tactics results are not re-probed every second.
H.try("bug 23", function()
    local t = aiCore.AddTeam(7, 1)
    t.Config.nativeTactics = true
    H.addObject { team = 7, odf = "avfighx", class = "wingman", craft = true, weapons = { [0] = "gnorange" } }
    H.now = H.now + 2.0
    aiCore.SyncNativeTactics()
    local first = (H.openOdfCalls["gnorange"] or 0)
    H.now = H.now + 2.0
    aiCore.SyncNativeTactics()
    H.now = H.now + 2.0
    aiCore.SyncNativeTactics()
    check("bug 23: no ODF re-probe every second for an empty policy", (H.openOdfCalls["gnorange"] or 0) == first)
    H.objects = {}
    aiCore.ActiveTeams[7] = nil
end)

-- Bug 25: class labels are compared after stripping null padding.
H.try("bug 25", function()
    local t = newTeam(1, 1)
    local w = handle { team = 1, odf = "avfigh", class = "wingman\0\0", craft = true }
    t.wingmanMgr:AddObject(w)
    check("bug 25: a null-padded wingman class still registers", t.wingmanMgr.wingmen[w] ~= nil)
    local d = handle { team = 1, odf = "abhang", class = "repairdepot\0", building = true }
    t.wingmanMgr:AddObject(d)
    check("bug 25: a null-padded depot class still registers", t.wingmanMgr.repairDepots[d] == true)
end)

-- Bug 27: maintain list priority order is deterministic.
H.try("bug 27", function()
    local t = newTeam(2, 2)
    t:SetMaintainList({ tank = 1, scout = 2, turret = 1 }, { tank = 2, scout = 1 }, false)
    local strat = aiCore.Strategies["__custom__2"]
    local rec = table.concat(strat.Recycler, ",")
    local fac = table.concat(strat.Factory, ",")
    check("bug 27: maintain list order is sorted by unit type", rec == "scout,scout,tank,turret" and fac == "scout,tank,tank")
end)

-- Bug 30: a throttled/blocked wingman command must not commit its bookkeeping.
H.try("bug 30", function()
    local t = newTeam(1, 1)
    local w = handle { team = 1, odf = "avfigh", class = "wingman", craft = true, health = 0.1, command = AiCommand.FOLLOW }
    t.wingmanMgr:AddObject(w)
    local depot = handle { team = 1, odf = "abhang", class = "repairdepot", building = true, pos = { x = 30, y = 0, z = 0 } }
    t.wingmanMgr.repairDepots[depot] = true
    aiCore.CommandState[w] = { time = H.now, cmd = AiCommand.FOLLOW }   -- throttled
    local entry = t.wingmanMgr.wingmen[w]
    entry.lastCommandTime = -1000
    t.wingmanMgr:UpdateWingman(entry)
    check("bug 30: a rejected command leaves previousCommand and the cooldown untouched",
        entry.previousCommand == nil and entry.lastCommandTime == -1000)
    H.now = H.now + 2.0
    t.wingmanMgr:UpdateWingman(entry)
    check("bug 30: once allowed, the previous command is saved", entry.previousCommand == AiCommand.FOLLOW)
end)

-- exu.GetMass/SetMass casing and no global shadowing.
H.try("mass", function()
    local u = handle { team = 2, odf = "svtank", class = "walker", craft = true }
    aiCore.ApplyDynamicMass(u)
    check("exu.SetMass (not the lowercase name) is used", H.exuMass[u] == 4000)
    check("aiCore no longer defines global GetMass/SetMass", rawget(_G, "GetMass") == nil and rawget(_G, "SetMass") == nil)
end)

-- TrySetTurbo has no lowercase fallback.
H.try("turbo", function()
    local u = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    aiCore.TrySetTurbo(u, true)
    check("TrySetTurbo uses exu.SetUnitTurbo only", H.lowerTurboCalls == 0 and H.turbo[u] ~= nil)
    local saved = exu.SetUnitTurbo
    exu.SetUnitTurbo = nil
    local ok = aiCore.TrySetTurbo(u, true)
    exu.SetUnitTurbo = saved
    check("TrySetTurbo does not fall back to a lowercase name", ok == false and H.lowerTurboCalls == 0)
end)

-- Bug 31: dynamic minefields used a non-existent "<minelayer>m" ODF and counted the wrong mine.
H.try("bug 31", function()
    aiCore.Units[4] = { minelayer = "cvmine", mine = "cvmineo", recycler = "cvrecy" }
    local t = newTeam(2, 4)
    local pos = { x = 0, y = 0, z = 0 }
    t.Config.minefields = { pos }
    local enemy = handle { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 10, y = 0, z = 0 } }
    H.nearestEnemy = enemy
    H.reset()
    t.dynamicMinefieldAt = 0
    t:UpdateDynamicMinefields()
    check("bug 31: the faction's mine ODF is laid (not the minelayer vehicle + 'm')",
        #H.built == 1 and H.built[1].odf == "cvmineo")
    for i = 1, 3 do H.addObject { team = 2, odf = "cvmineo", pos = { x = i, y = 0, z = 0 } } end
    H.reset()
    t.dynamicMinefieldAt = 0
    t:UpdateDynamicMinefields()
    check("bug 31: existing mines of that ODF are counted", #H.built == 0)
    H.nearestEnemy = nil
    H.objects = {}
end)

-- Bug 32: regen compared a 0..1 fraction with absolute HP and ran per frame without dt.
H.try("bug 32", function()
    local t = newTeam(2, 2)
    t.Config.passiveRegen, t.Config.regenRate = true, 10.0
    H.maxHealth = 1000
    local rec = handle { team = 2, odf = "svrecy", class = "recycler", craft = true, hp = 500 }
    local full = handle { team = 2, odf = "svmuf", class = "factory", craft = true, hp = 1000 }
    t.recyclerMgr.handle, t.factoryMgr.handle = rec, full
    H.reset()
    H.now = 200.0
    t:UpdateRegen()                    -- seeds the clock
    H.now = 200.5
    t:UpdateRegen()
    check("bug 32: regen is rate * elapsed seconds", math.abs((H.healed[rec] or 0) - 5.0) < 1e-6)
    check("bug 32: a unit at max health is not healed", H.healed[full] == nil)
    H.now = 260.0
    t:UpdateRegen()
    check("bug 32: a long gap is clamped to one second", math.abs((H.healed[rec] or 0) - 15.0) < 1e-6)
    H.maxHealth = nil
end)

-- Bug 33: DecoyState and friends were never pruned.
H.try("bug 33", function()
    local t = newTeam(2, 2)
    aiCore.ActiveTeams[2] = t
    local dead = handle { team = 2, odf = "svtank", craft = true }
    local live = handle { team = 2, odf = "svtank", craft = true }
    aiCore.DecoyState[dead], aiCore.DecoyState[live] = { nextTime = 1 }, { nextTime = 1 }
    aiCore.CommandState[dead] = { time = 0 }
    aiCore.CountermeasureState[dead] = {}
    t.producerDeployState[dead] = {}
    t.scrapClaims[dead] = {}
    dead.valid = false
    aiCore._commandStateCleanupTimer = 0
    aiCore.UpdateCombatOnly()
    check("bug 33: the shared 60 s cleanup drops dead handles from every state table",
        aiCore.DecoyState[dead] == nil and aiCore.CommandState[dead] == nil
        and aiCore.CountermeasureState[dead] == nil and t.producerDeployState[dead] == nil
        and t.scrapClaims[dead] == nil and aiCore.DecoyState[live] ~= nil)
    aiCore.DeleteObject(live)
    check("bug 33: DeleteObject clears the decoy state", aiCore.DecoyState[live] == nil)
    aiCore.ActiveTeams[2] = nil
end)

-- Bug 34: team 1 was hard-coded as the human team (command priority, turbo, difficulty source).
H.try("bug 34", function()
    aiCore.SetHumanTeam(3, true)
    local u = handle { team = 3, odf = "avtank", class = "wingman", craft = true }
    H.reset()
    aiCore.TrySetCommand(u, AiCommand.GO, 1, nil, { x = 1, y = 0, z = 1 })
    check("bug 34: a configured human team gets commandable priority", H.commands[#H.commands].priority == 0)
    H.turbo[u] = nil
    aiCore.TrySetTurbo(u, false)
    check("bug 34: a configured human team keeps turbo", H.turbo[u] == true)
    aiCore.SetHumanTeam(3, nil)
    local ai = handle { team = 3, odf = "avtank", class = "wingman", craft = true }
    local savedExu = exu.GetDifficulty
    exu.GetDifficulty = function() return 4 end
    aiCore.TrySetTurbo(ai, true)
    check("bug 34: AI turbo follows exu.GetDifficulty (very hard)", H.turbo[ai] == true)
    exu.GetDifficulty = function() return 1 end
    aiCore.TrySetTurbo(ai, true)
    check("bug 34: AI turbo is off below very hard", H.turbo[ai] == false)
    exu.GetDifficulty = savedExu
end)

-- Bug 35: units that change team stayed in manager lists.
H.try("bug 35", function()
    local t = newTeam(2, 2)
    local u = handle { team = 2, odf = "svhowi", class = "howitzer", craft = true }
    t.howitzerMgr.howitzers[1] = u
    t.apcMgr.apcs[1] = u
    t.minelayerMgr.minelayers[1] = u
    t.wingmanMgr.wingmen[u] = { unit = u }
    t.offensiveRetaliation[u] = { lastHealth = 1 }
    u.team = 1
    t:PruneForeignUnits()
    check("bug 35: howitzer/apc/minelayer/wingman/retaliation entries drop a captured unit",
        #t.howitzerMgr.howitzers == 0 and #t.apcMgr.apcs == 0 and #t.minelayerMgr.minelayers == 0
        and t.wingmanMgr.wingmen[u] == nil and t.offensiveRetaliation[u] == nil)
    local mgr = aiCore.OffenseRetaliationManager.new(5)
    local v = handle { team = 5, odf = "avtank", class = "wingman", craft = true }
    mgr:AddObject(v)
    v.team = 1
    mgr.updateTimer = 10
    mgr:Update()
    check("bug 35: the global offense manager drops a unit that changed team", mgr.units[v] == nil)
end)

-- Bug 36: human teams never ran offensive retaliation; the Team copy used teamNum == 1.
H.try("bug 36", function()
    aiCore.SetHumanTeam(4, true)
    local t = aiCore.Team:new(4, 1)
    check("bug 36: human defaults switch tactical orders off", t.Config.manageTacticalOrders == false)
    local w = handle { team = 4, odf = "avtank", class = "wingman", craft = true, command = AiCommand.NONE }
    local enemy = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    t.combatUnits = { w }
    w.shotBy, w.lastShot = enemy, H.now
    H.reset()
    t.offensiveRetaliationTimer = 10
    t:UpdateOffensiveRetaliation()
    check("bug 36: an idle human-team wingman retaliates (non-1 human team)",
        #H.commands == 1 and H.commands[1].command == AiCommand.ATTACK and H.commands[1].target == enemy)
    local called = false
    t.UpdateOffensiveRetaliation = function() called = true end
    pcall(t.Update, t)
    check("bug 36: Team:Update still dispatches it for a human team", called)
    aiCore.SetHumanTeam(4, nil)
end)

-- Bug 37: retreat picked the first depot, pulled artillery and never restored the order.
H.try("bug 37", function()
    local t = newTeam(2, 2)
    local far = handle { team = 2, odf = "sbrepair", class = "repairdepot", building = true, pos = { x = 500, y = 0, z = 0 } }
    local near = handle { team = 2, odf = "sbrepair", class = "repairdepot", building = true, pos = { x = 40, y = 0, z = 0 } }
    t.depotMgr.depots = { [far] = { type = "repair" }, [near] = { type = "repair" } }
    local target = handle { team = 1, odf = "avtank", class = "wingman", craft = true }
    local walker = handle { team = 2, odf = "svwalk", class = "walker", craft = true, health = 0.1,
        command = AiCommand.ATTACK, target = target }
    local howi = handle { team = 2, odf = "svhowi", class = "howitzer", craft = true, health = 0.1 }
    t.combatUnits = { walker, howi }
    H.reset()
    H.now = H.now + 10
    t.retreatTimer = 0
    t:UpdateRetreat()
    check("bug 37: the nearest repair depot is chosen", walker.command == AiCommand.GET_REPAIR and walker.target == near)
    check("bug 37: artillery is left alone", howi.command ~= AiCommand.GET_REPAIR)
    walker.health, walker.command, walker.target = 1.0, AiCommand.NONE, nil
    H.now = H.now + 3
    t:UpdateRetreat()
    check("bug 37: the interrupted order is restored after repair",
        walker.command == AiCommand.ATTACK and walker.target == target)
end)

-- Bug 38: stale isCloaked made a damaged cloaker flip-flop in combat; max health could be 0.
H.try("bug 38", function()
    local t = newTeam(2, 2)
    local u = handle { team = 2, odf = "cvtnk", class = "wingman", craft = true, health = 0.2, command = AiCommand.ATTACK }
    t.cloakMgr.cloakers = { u }
    H.reset()
    for _ = 1, 3 do
        t.cloakMgr.pulseTimer = 10
        t.cloakMgr:Update(0)
    end
    local decloaks = 0
    for _, c in ipairs(H.cloaks) do if not c.cloak then decloaks = decloaks + 1 end end
    check("bug 38: a damaged cloaker stays cloaked in combat", u.cloaked == true and decloaks == 0)
    H.maxHealth = 0
    t.cloakMgr.pulseTimer = 10
    local ok = pcall(t.cloakMgr.Update, t.cloakMgr, 0)
    H.maxHealth = nil
    check("bug 38: zero max health does not divide by zero", ok)
end)

-- Bug 39: the first WeaponManager:Update saw dt = whole game time.
H.try("bug 39", function()
    H.now = 5000.0
    local mgr = aiCore.WeaponManager.new(2)
    local seen
    mgr.UpdateThumpers = function(_, dt) seen = dt end
    mgr:Update()
    check("bug 39: the first update has dt 0", seen == 0)
    mgr.lastUpdate = 1.0
    mgr:Update()
    check("bug 39: dt is clamped to 5 s", seen == 5.0)
end)

-- Bug 40: failed native pushes were never retried; policies of dead handles lingered.
H.try("bug 40", function()
    local aiNative = require("aiNative")
    local savedFloat, savedString = GetODFFloat, GetODFString
    GetODFFloat = function(odf, _, key, default)
        if key == "maxRange" and type(odf) == "table" and odf.odf == "cpgun2" then return 120.0 end
        return default
    end
    GetODFString = function(odf, _, key, default)
        if type(odf) == "table" and odf.odf == "avtank" and key == "aiName" then return "RocketTankFriend" end
        return default
    end
    local u = H.addObject { team = 2, odf = "avtank", class = "wingman", craft = true, weapons = { [0] = "cpgun2" } }
    aiNative.ClearUnit(u)
    aiCore._nativeSyncChecked, aiCore._nextNativeTacticsSync = {}, 0
    H.nativeAttempts, H.nativeFail = 0, true
    H.now = H.now + 100
    aiCore.SyncNativeTactics()
    check("bug 40: the first sweep tries the push", H.nativeAttempts == 1)
    H.now = H.now + 1.5
    aiCore.SyncNativeTactics()
    check("bug 40: a failed push is not retried every second", H.nativeAttempts == 1)
    H.nativeFail = false
    H.now = H.now + 11
    aiCore.SyncNativeTactics()
    check("bug 40: a failed push is retried after 10 s", H.nativeAttempts == 2 and aiNative.GetUnitPolicy(u) ~= nil)
    H.objects = {}
    GetODFFloat, GetODFString = savedFloat, savedString

    local real = loadfile("Scripts/aiNative.lua")()
    local dead = { valid = false }
    real.policies[dead] = { engageRange = 1 }
    real.PruneInvalid()
    check("bug 40: aiNative.PruneInvalid drops invalid handles", real.policies[dead] == nil)
end)

-- Bug 41: a Lua error in the native target-score handler must not reach the engine.
H.try("bug 41", function()
    local t = newTeam(2, 2)
    aiCore.ActiveTeams[2] = t
    aiCore._nativeTargetScoringInstalled = false
    aiCore.InstallNativeTargetScoring()
    local unit = handle { team = 2, odf = "avtank", class = "wingman", craft = true, weapons = { [0] = "cpgun2" } }
    local cand = handle { team = 1, odf = "svtank", class = "wingman", craft = true, pos = { x = 100, y = 0, z = 0 } }
    local base = H.scoreHandler(unit, cand, 100.0, 0)
    check("bug 41: the handler scores a normal candidate", type(base) == "number")
    local savedTarget = GetTarget
    GetTarget = function() error("boom") end
    local okCall, result = pcall(H.scoreHandler, unit, cand, 100.0, 0)
    GetTarget = savedTarget
    check("bug 41: a Lua error returns nil (stock score) instead of propagating", okCall and result == nil)
    t.squads = { { leader = unit, members = {}, currentTarget = cand } }
    t.Config.nativeFocusFire = true
    aiCore.LaneCache = {}
    H.now = H.now + 10
    local focused = H.scoreHandler(unit, cand, 100.0, 0)
    t.squads[1].currentTarget = nil
    local cached = H.scoreHandler(unit, cand, 100.0, 0)
    H.now = H.now + 0.5
    local fresh = H.scoreHandler(unit, cand, 100.0, 0)
    check("bug 41: the squad target is cached for ~0.25 s, then refreshed", cached == focused and fresh > focused)
    aiCore.ActiveTeams[2] = nil
end)

-- Bug 42: raiders left the pool even when the attack order failed, and never came back.
H.try("bug 42", function()
    local t = newTeam(2, 2)
    local victim = handle { team = 1, odf = "avscav", class = "scavenger", craft = true }
    t.scrapHotspots = { { denyTarget = victim } }
    local r = handle { team = 2, odf = "svfigh", class = "wingman", craft = true, command = AiCommand.NONE }
    t.pool = { r }
    H.now = H.now + 100
    aiCore.CommandState[r] = { time = H.now, cmd = AiCommand.FOLLOW }   -- throttled: TryAttack fails
    t.raiderTimer = 0
    t:UpdateRaiders()
    check("bug 42: a failed raid order leaves the unit in the pool", #t.pool == 1)
    aiCore.CommandState[r] = nil
    H.now = H.now + 20
    t:UpdateRaiders()
    check("bug 42: a dispatched raider leaves the pool", #t.pool == 0 and r.command == AiCommand.ATTACK)
    victim.alive = false
    H.now = H.now + 20
    t:UpdateRaiders()
    check("bug 42: the raider returns to the pool when its target is dead", #t.pool == 1)
end)

-- Bug 43: a player briefly in a wingman craft must not unregister it; players on foot are not soldiers.
H.try("bug 43", function()
    local t = newTeam(1, 1)
    local w = handle { team = 1, odf = "avfigh", class = "wingman", craft = true }
    t.wingmanMgr:AddObject(w)
    H.playerHandle = w
    t.wingmanMgr.updateTimer = 100
    t.wingmanMgr:Update()
    check("bug 43: a human hop-in only skips the tick", t.wingmanMgr.wingmen[w] ~= nil)
    H.playerHandle = nil
    w.team = 3
    t.wingmanMgr.updateTimer = 100
    t.wingmanMgr:Update()
    check("bug 43: a foreign-team craft is removed", t.wingmanMgr.wingmen[w] == nil)

    local onFoot = handle { team = 1, odf = "aspilo", class = "person", person = true }
    H.playerHandle = onFoot
    t:AddObject(onFoot)
    H.playerHandle = nil
    check("bug 43: a human on foot is not registered", not t.trackedSet[onFoot])
end)

-- Misc: APC sweep skip, PlayerRush cleanup, faction guard.
H.try("bug 44", function()
    local t = newTeam(2, 2)
    H.allCraftCalls = 0
    t.apcMgr.updateTimer = 100
    t.apcMgr:Update(0)
    check("bug 44: an APC manager without APCs skips the AllCraft sweep", H.allCraftCalls == 0)

    local savedExu = exu.GetDifficulty
    exu.GetDifficulty = function() return 3 end
    local stale = handle { team = 2, odf = "svtank", craft = true }
    aiCore.PlayerRushState = { nextCheck = 1e9, cleanupTime = 0, shooterCooldown = { [stale] = 1.0 } }
    stale.valid = false
    aiCore.UpdatePlayerRushAggression()
    exu.GetDifficulty = savedExu
    check("bug 44: shooter cooldown cleanup runs before the early returns",
        aiCore.PlayerRushState.shooterCooldown[stale] == nil)

    local noUnits = aiCore.Team:new(2, 9)
    local person = handle { team = 2, odf = "sspilo", class = "person", person = true }
    check("bug 44: a team with an unknown faction registers a person without error",
        pcall(noUnits.AddObject, noUnits, person))
end)

-- Save/load keeps SetHumanTeam overrides; older saves without them still load.
H.try("bug 45", function()
    aiCore.SetHumanTeam(7, true)
    local data = aiCore.Save()
    aiCore.SetHumanTeam(7, nil)
    check("bug 45: override cleared before load", aiCore.IsHumanTeam(7) == false)
    aiCore.Load(data)
    check("bug 45: human team overrides survive a save/load", aiCore.IsHumanTeam(7) == true)
    local older = aiCore.Save()
    older.humanTeamOverrides = nil
    aiCore.Load(older)
    check("bug 45: saves without overrides still load", aiCore.IsHumanTeam(7) == true)
    aiCore.SetHumanTeam(7, nil)
end)


-- Bugs 46-51: special-weapon switching (thumper/field/mine/retaliation) is context driven.
-- Weapon ranges the mock engine reports for the names below (fresh names: ranges are cached).
local specialRange = { gquake2 = 100.0, gpopgun2 = 150.0, gmortar2 = 400.0, gthrower2 = 60.0,
    cpgun2 = 100.0, cprkt2 = 400.0 }
local priorGetODFFloat = GetODFFloat
GetODFFloat = function(odf, section, key, default)
    if key == "maxRange" and type(odf) == "table" and specialRange[odf.odf] then return specialRange[odf.odf] end
    return priorGetODFFloat(odf, section, key, default)
end

local function maskWrites(u)
    local n = 0
    for _, w in ipairs(H.weaponMasks) do if w.handle == u then n = n + 1 end end
    return n
end
local function selections(u, mask)
    local n = 0
    for _, w in ipairs(H.weaponMasks) do if w.handle == u and w.mask == mask then n = n + 1 end end
    return n
end

-- Bug 46: an idle thumper user reset its mask every frame, wiping the double-weapon pick.
H.try("bug 46", function()
    local t = newTeam(2, 2)
    local mgr = t.weaponMgr
    H.now, H.nearestEnemy = 500.0, nil
    local u = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [1] = "gchain", [2] = "gcannon", [3] = "gquake2" }, mask = 7 }
    mgr.thumperUsers = { { handle = u, mask = 8 } }
    H.weaponMasks = {}
    for _ = 1, 150 do
        H.now = H.now + 0.1
        mgr:UpdateThumpers(0.1)
    end
    check("bug 46: an idle thumper user never writes the mask", maskWrites(u) == 0)
    check("bug 46: the double-weapon mask survives", u.mask == 7)
    check("bug 46: an idle thumper user is not a mask owner", next(mgr.thumperUsers[1]) ~= nil
        and not mgr.thumperUsers[1].active)
end)

-- Bug 47: the thumper fires at a walker in reach, ignores one out of reach, and switches off
-- after the walker is gone for 3 s.
H.try("bug 47", function()

    local t = newTeam(2, 2)
    local mgr = t.weaponMgr
    H.now = 600.0
    local walker = handle { team = 1, odf = "avwalk", class = "walker", craft = true, pos = { x = 0, y = 0, z = 500 } }
    local u = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [1] = "gchain", [3] = "gquake2" }, mask = 3 }
    local user = { handle = u, mask = 8 }
    mgr.thumperUsers = { user }
    H.nearestEnemy = walker
    H.weaponMasks = {}
    u.target = walker                       -- targeted walker at 500 m: out of the 100 m reach
    for _ = 1, 20 do H.now = H.now + 0.1; mgr:UpdateThumpers(0.1) end
    check("bug 47: a walker at 500 m draws no thumper", not user.active and maskWrites(u) == 0 and u.mask == 3)

    walker.pos = { x = 0, y = 0, z = 80 }
    H.now = H.now + 0.1
    mgr:UpdateThumpers(0.1)
    check("bug 47: a walker in reach switches the thumper on", user.active and u.mask == 8 and maskWrites(u) == 1)
    H.now = H.now + 0.1
    mgr:UpdateThumpers(0.1)
    check("bug 47: it stays on without rewriting the mask", user.active and maskWrites(u) == 1)

    walker.pos = { x = 0, y = 0, z = 500 }
    H.now = H.now + 2.0
    mgr:UpdateThumpers(0.1)
    check("bug 47: it stays on for the 3 s hold", user.active)
    H.now = H.now + 1.5
    mgr:UpdateThumpers(0.1)
    check("bug 47: it switches off once, restoring the mask", not user.active and u.mask == 3 and maskWrites(u) == 2)
    for _ = 1, 20 do H.now = H.now + 0.1; mgr:UpdateThumpers(0.1) end
    check("bug 47: no further mask writes while idle", maskWrites(u) == 2)

    -- Unknown weapon range falls back to the 60 m constant; a human-piloted craft is never touched.
    local u2 = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [3] = "gthumper9" }, mask = 1 }
    local user2 = { handle = u2, mask = 8 }
    mgr.thumperUsers = { user2 }
    walker.pos = { x = 0, y = 0, z = 80 }
    H.weaponMasks = {}
    mgr:UpdateThumpers(0.1)
    check("bug 47: unknown range uses the 60 m fallback", not user2.active)
    walker.pos = { x = 0, y = 0, z = 50 }
    mgr:UpdateThumpers(0.1)
    check("bug 47: a walker inside the fallback reach is thumped", user2.active)
    H.playerHandle = u2
    mgr:UpdateThumpers(0.1)
    H.playerHandle = nil
    check("bug 47: a human-piloted craft is released without touching its mask", not user2.active and u2.mask == 8)
    H.nearestEnemy = nil
end)

-- Bug 48: the random thumper trigger rolled every frame; it rolls once per period.
H.try("bug 48", function()
    local t = newTeam(2, 2)
    local mgr = t.weaponMgr
    H.now = 700.0
    local tank = handle { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 0, y = 0, z = 30 } }
    local u = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [1] = "gchain", [3] = "gquake2" }, mask = 3 }
    local user = { handle = u, mask = 8 }
    mgr.thumperUsers = { user }
    H.nearestEnemy = tank
    local rolls, roll = 0, 99
    local realRandom = math.random
    math.random = function() rolls = rolls + 1; return roll end
    for _ = 1, 100 do H.now = H.now + 0.1; mgr:UpdateThumpers(0.1) end
    check("bug 48: one failed roll in 10 s, no thump", rolls == 1 and not user.active and u.mask == 3)
    H.now = H.now + 6.0
    roll = 1
    mgr:UpdateThumpers(0.1)
    check("bug 48: the next period rolls again and a success switches the thumper on", rolls == 2 and user.active)
    H.now = H.now + 0.6
    mgr:UpdateThumpers(0.1)
    check("bug 48: the burst ends after thumperDuration", not user.active and u.mask == 3 and rolls == 2)
    math.random = realRandom
    H.nearestEnemy = nil
end)

-- Bug 49: an inactive thumper user is range gated; an active one is left alone.
H.try("bug 49", function()
    local t = newTeam(2, 2)
    local mgr = t.weaponMgr
    H.now = 800.0
    local foe = handle { team = 1, odf = "avfigh", class = "wingman", craft = true, pos = { x = 0, y = 0, z = 300 } }
    local u = handle { team = 2, odf = "svfigh", class = "wingman", craft = true,
        weapons = { [0] = "cpgun2", [1] = "cprkt2", [3] = "gthumper9" }, mask = 11,
        command = AiCommand.ATTACK, target = foe }
    t.combatUnits = { u }
    local user = { handle = u, mask = 8 }
    mgr.thumperUsers, mgr.retaliationState, mgr.rangeGateState = { user }, {}, {}
    mgr.rangeGateAt = 0.0
    mgr:UpdateRangeGating()
    check("bug 49: an inactive thumper user is range gated", u.mask == 10)
    u.mask, mgr.rangeGateState, mgr.rangeGateAt, user.active = 11, {}, 0.0, true
    mgr:UpdateRangeGating()
    check("bug 49: an active thumper user keeps its mask", u.mask == 11)
end)

-- Bug 50: person retaliation respects weapon range, the mortar minimum and aiming.
H.try("bug 50", function()
    local t = newTeam(2, 2)
    local mgr = t.weaponMgr
    H.now = 900.0
    local function shotBy(u, sniper)
        u.shotBy, u.lastShot = sniper, H.now
        mgr.retaliationUpdateAt = 0
        mgr:UpdateRetaliation(0.1)
    end
    local function sniperAt(z)
        return handle { team = 1, odf = "aspilo", class = "person", person = true, pos = { x = 0, y = 0, z = z } }
    end
    local function unit(weapons, mask)
        local u = handle { team = 2, odf = "svfigh", class = "wingman", craft = true, weapons = weapons, mask = mask }
        t.combatUnits = { u }
        mgr.retaliationState = {}
        return u
    end

    H.weaponMasks = {}
    local u = unit({ [0] = "gchain", [1] = "gpopgun2", [2] = "gproxmin2" }, 1)
    shotBy(u, sniperAt(250))
    check("bug 50: a sniper at 250 m draws neither popgun nor mine", u.mask == 1 and maskWrites(u) == 0
        and mgr.retaliationState[u] == nil)

    -- Popgun in range: selected once and held, not rewritten every tick.
    u = unit({ [0] = "gchain", [1] = "gpopgun2" }, 1)
    local s = sniperAt(100)
    H.weaponMasks = {}
    shotBy(u, s)
    check("bug 50: the popgun is selected at 100 m", u.mask == 2)
    H.now = H.now + 0.25
    shotBy(u, s)
    check("bug 50: the selection is not rewritten every tick", maskWrites(u) == 1)

    -- Person at 15 m: the mortar's minimum range rules it out, the mine is considered.
    u = unit({ [0] = "gchain", [1] = "gmortar2", [2] = "gproxmin2" }, 1)
    H.weaponMasks = {}
    s = sniperAt(15)
    shotBy(u, s)
    check("bug 50: at 15 m the mortar is skipped and the mine is selected", u.mask == 4)
    H.now = H.now + 0.25
    shotBy(u, s)
    check("bug 50: the mine mask is a short burst, then the prior mask returns", u.mask == 1)
    for _ = 1, 7 do H.now = H.now + 0.25; shotBy(u, s) end
    check("bug 50: no second mine within 3 s", selections(u, 4) == 1 and u.mask == 1)
    H.now = H.now + 1.5
    shotBy(u, s)
    check("bug 50: a second mine after 3 s", selections(u, 4) == 2)

    -- Same mortar at 100 m is fine.
    u = unit({ [0] = "gchain", [1] = "gmortar2" }, 1)
    shotBy(u, sniperAt(100))
    check("bug 50: the mortar is used outside its minimum range", u.mask == 2)

    -- Walker: the thumper needs the walker inside its reach.
    u = unit({ [0] = "gchain", [1] = "gquake2" }, 1)
    local walker = handle { team = 1, odf = "avwalk", class = "walker", craft = true, pos = { x = 0, y = 0, z = 500 } }
    shotBy(u, walker)
    check("bug 50: a far walker draws no retaliation thumper", u.mask == 1)
    walker.pos = { x = 0, y = 0, z = 50 }
    shotBy(u, walker)
    check("bug 50: a walker in reach does", u.mask == 2)
end)

-- Bug 51: field/mine users roll once per period, mines need an enemy close by, and absolute
-- timestamps are cleared when a game is loaded.
H.try("bug 51", function()
    local t = newTeam(2, 2)
    local mgr = t.weaponMgr
    H.now = 1000.0
    local foe = handle { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 0, y = 0, z = 100 } }
    local u = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [3] = "gproxmin2" }, mask = 1 }
    mgr.mineUsers = { { handle = u, mask = 8 } }
    H.nearestEnemy = foe
    local rolls = 0
    local realRandom = math.random
    math.random = function() rolls = rolls + 1; return 1 end
    H.weaponMasks = {}
    for _ = 1, 50 do H.now = H.now + 0.1; mgr:UpdateMines(0.1) end
    check("bug 51: no mine with the enemy 100 m away", rolls == 0 and maskWrites(u) == 0)
    foe.pos = { x = 0, y = 0, z = 30 }
    for _ = 1, 50 do H.now = H.now + 0.1; mgr:UpdateMines(0.1) end
    check("bug 51: one roll and one mine burst in 5 s with the enemy near",
        rolls == 1 and selections(u, 8) == 1 and maskWrites(u) == 2 and u.mask == 1)
    math.random = realRandom

    local f = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [3] = "gphantom" }, mask = 1 }
    local fuser = { handle = f, mask = 8 }
    mgr.fieldUsers = { fuser }
    math.random = function() rolls = rolls + 1; return 1 end
    rolls = 0
    for _ = 1, 150 do H.now = H.now + 0.1; mgr:UpdateFields(0.1) end   -- 15 s
    check("bug 51: a field rolls once per 40 s period", rolls == 1)
    math.random = realRandom
    check("bug 51: the field burst is over: one switch on, one reset", not fuser.active and f.mask == 1
        and maskWrites(f) == 2)

    -- Load: stale timestamps and active flags are dropped.
    local th = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [1] = "gchain", [3] = "gquake2" }, mask = 8 }
    local tuser = { handle = th, mask = 8, active = true, holdUntil = 99999.0, nextRollAt = 99999.0 }
    mgr.thumperUsers = { tuser }
    fuser.nextRollAt, fuser.holdUntil = 99999.0, 99999.0
    mgr.retaliationUpdateAt = 99999.0
    local prevTeams = aiCore.ActiveTeams
    aiCore.ActiveTeams = { [2] = t }
    aiCore.ResetCombatStateAfterLoad()
    aiCore.ActiveTeams = prevTeams
    check("bug 51: a load clears thumper state and restores the mask",
        not tuser.active and tuser.holdUntil == nil and tuser.nextRollAt == nil and th.mask == 3)
    check("bug 51: a load clears field and retaliation timestamps", fuser.nextRollAt == nil
        and fuser.holdUntil == nil and mgr.retaliationUpdateAt == 0.0)
    H.nearestEnemy = nil
end)

-- Pilot/sniper audit (A1, A2, A5): any non-rifle slot-0 weapon is the sidearm, allies are never
-- sniped or stolen from, and an unreachable target is blacklisted after a timeout.
H.try("pilot sniper audit", function()
    local realRandom = math.random
    GiveWeapon = function(h, w, slot) h.weapons = h.weapons or {}; h.weapons[slot] = w end
    GetIn = function(h, target) h.gotIn = target end
    IsAliveAndPilot = function(h) return IsAlive(h) and h.occupied == true end
    SetTarget = function(h, target) h.aimedAt = target end

    local function refresh()
        aiCore.ResetObjectCacheTracking()
        for _, o in ipairs(H.objects) do aiCore.TrackWorldObject(o) end
        aiCore.RefreshObjectCache(true)
    end
    local function setup(pilotWeapon, sniper)
        H.objects, H.nearestEnemy = {}, nil
        H.reset()
        local t = newTeam(2, 2)
        local p = H.addObject { team = 2, odf = "sspilo", class = "person", person = true,
            weapons = { [0] = pilotWeapon } }
        t.pilots = { p }
        t.sniperState = { [p] = sniper }
        return t, p
    end
    local function tick(t, n)
        for _ = 1, n or 1 do H.now = H.now + 1.0; t.pilotUpdateAt = 0.0; t:UpdatePilots() end
    end
    local function gos(target)
        local n = 0
        for _, c in ipairs(H.commands) do
            if c.command == AiCommand.GO and c.target == target then n = n + 1 end
        end
        return n
    end

    -- A1: an aprifle pilot arms gsnipe, and the saved rifle comes back (not "handgun").
    H.now = 500.0
    math.random = function() return 1 end
    local t, p = setup("aprifle", true)
    local enemy = H.addObject { team = 1, odf = "avtank", class = "wingman", craft = true, occupied = true,
        pos = { x = 0, y = 0, z = 100 } }
    refresh()
    H.nearestEnemy = enemy
    tick(t, 2)
    check("A1: the pilot is ordered to attack the occupied enemy craft", p.command == AiCommand.ATTACK and p.target == enemy)
    tick(t, 2)
    check("A1: an aprifle pilot equips gsnipe", p.weapons[0] == "gsnipe" and t.pilotOrigWeapon[p] == "aprifle")
    enemy.alive = false
    tick(t, 2)
    check("A1: the original sidearm is restored, not handgun", p.weapons[0] == "aprifle")

    -- In position with a shot that never goes off (a hill in between): look for another target.
    t, p = setup("sprifle", true)
    enemy = H.addObject { team = 1, odf = "avtank", class = "wingman", craft = true, occupied = true,
        pos = { x = 0, y = 0, z = 60 } }
    refresh()
    H.nearestEnemy = enemy
    tick(t, 4)
    check("a sniper gives a blocked shot time", t.sniperAttackTarget[p] == enemy)
    tick(t, 8)
    check("but not for ever", t.sniperAttackTarget[p] == nil and (t.pilotBlacklist[p][enemy] or 0) > H.now)

    -- It fired and missed: 5 to 10 s with the rifle, then the sidearm, and a new try later.
    t, p = setup("sprifle", true)
    enemy = H.addObject { team = 1, odf = "avtank", class = "wingman", craft = true, occupied = true,
        pos = { x = 0, y = 0, z = 60 } }
    refresh()
    H.nearestEnemy = enemy
    tick(t, 3)
    p.ammo = 0.7
    tick(t, 1)
    check("one miss does not end the attack", t.sniperAttackTarget[p] == enemy and p.weapons[0] == "gsnipe")
    tick(t, 7)
    check("after 5 to 10 s the rifle goes away", t.sniperAttackTarget[p] == nil and p.weapons[0] == "sprifle")
    check("the target stays fair game", not (t.pilotBlacklist[p] and t.pilotBlacklist[p][enemy]))
    for _ = 1, 12 do if t.sniperAttackTarget[p] == nil then tick(t) end end
    check("and he tries again", t.sniperAttackTarget[p] == enemy)

    -- A2: never snipe an allied or own-team occupied craft.
    H.allied["2:3"] = true
    t, p = setup("sprifle", true)
    local allyCraft = H.addObject { team = 3, odf = "avtank", class = "wingman", craft = true, occupied = true,
        pos = { x = 0, y = 0, z = 100 } }
    local ownCraft = H.addObject { team = 2, odf = "svtank", class = "wingman", craft = true, occupied = true,
        pos = { x = 0, y = 0, z = 90 } }
    refresh()
    for _, cand in ipairs({ allyCraft, ownCraft }) do
        H.nearestEnemy = cand
        tick(t, 4)
    end
    check("A2: allied/own occupied craft are not sniped", p.weapons[0] == "sprifle" and p.command ~= AiCommand.ATTACK)

    -- A2/A3/A6: steal the nearest empty, armed craft that is not an ally's; two pilots never share one.
    t, p = setup("sprifle", false)
    local allyEmpty = H.addObject { team = 3, odf = "avtank", class = "wingman", craft = true,
        weapons = { [0] = "gcannon" }, pos = { x = 30, y = 0, z = 0 } }
    local farEmpty = H.addObject { team = 0, odf = "avtank", class = "wingman", craft = true,
        weapons = { [0] = "gcannon" }, pos = { x = 120, y = 0, z = 0 } }
    local nearEmpty = H.addObject { team = 0, odf = "avtank", class = "wingman", craft = true,
        weapons = { [0] = "gcannon" }, pos = { x = 60, y = 0, z = 0 } }
    local unarmed = H.addObject { team = 0, odf = "avscav", class = "scavenger", craft = true,
        pos = { x = 20, y = 0, z = 0 } }
    refresh()
    tick(t, 1)
    check("A2/A3: the nearest armed, non-allied empty craft is chosen",
        t.pilotStealTarget[p] == nearEmpty and gos(nearEmpty) == 1 and gos(allyEmpty) == 0 and gos(unarmed) == 0)
    local p2 = H.addObject { team = 2, odf = "sspilo", class = "person", person = true, weapons = { [0] = "sprifle" } }
    t.pilots = { p, p2 }
    t.sniperState[p2] = false
    tick(t, 2)
    check("A6: a second pilot takes a different craft",
        t.pilotStealTarget[p2] == farEmpty and t.pilotStealTarget[p] == nearEmpty)

    -- As the game reports a sniped craft: not alive, independence 0. A mission locks its story craft the same way.
    t, p = setup("sprifle", false)
    local emptied = H.addObject { team = 1, odf = "avtank", class = "wingman", craft = true, alive = false, health = 0.9,
        independence = 0, weapons = { [0] = "gatstab" }, pos = { x = 60, y = 0, z = 0 } }
    local realHealth, realIndependence = GetHealth, GetIndependence
    GetHealth = function(h) return h.health or 1.0 end
    GetIndependence = function(h) return h.independence or 1 end
    refresh()
    tick(t, 3)
    check("a locked empty craft is left alone", t.pilotStealTarget[p] == nil)
    t.Config.humanRules = true
    tick(t, 3)
    check("the Strategy Simulator takes a sniped craft", t.pilotStealTarget[p] == emptied and gos(emptied) == 1)
    local realAdd, added = aiCore.AddObject, nil
    aiCore.AddObject = function(h) added = h end
    p.valid, p.alive, emptied.team, emptied.alive, emptied.occupied = false, false, 2, true, true
    tick(t, 1)
    check("and the team gets it as a unit", added == emptied)
    aiCore.AddObject = realAdd
    t, p = setup("sprifle", false)
    t.Config.humanRules = true
    emptied = H.addObject { team = 1, odf = "avtank", class = "wingman", craft = true, alive = false, health = 0.9,
        independence = 0, weapons = { [0] = "gatstab" }, pos = { x = 60, y = 0, z = 0 } }
    refresh()
    tick(t, 3)
    emptied.health = 0
    tick(t, 1)
    check("but not a wreck", t.pilotStealTarget[p] == nil)
    GetHealth, GetIndependence = realHealth, realIndependence

    -- A5: no progress for 20 s blacklists the target for this pilot for ~60 s.
    t, p = setup("sprifle", false)
    local stuck = H.addObject { team = 0, odf = "avtank", class = "wingman", craft = true,
        weapons = { [0] = "gcannon" }, pos = { x = 100, y = 0, z = 0 } }
    refresh()
    tick(t, 12)
    check("A5: still pursuing before the timeout", t.pilotStealTarget[p] == stuck)
    tick(t, 12)
    check("A5: the unreachable craft is dropped and blacklisted",
        t.pilotStealTarget[p] == nil and (t.pilotBlacklist[p][stuck] or 0) > H.now)
    tick(t, 30)
    check("A5: it is not picked again during the blacklist", t.pilotStealTarget[p] == nil)
    tick(t, 40)
    check("A5: it is eligible again once the blacklist expires", t.pilotStealTarget[p] == stuck)

    math.random = realRandom
    H.nearestEnemy = nil
    H.allied = {}
    H.objects = {}
    local human = aiCore.AddTeam(1, 1)
    check("A4: human teams default to no pilot specials/stealing",
        human.Config.managePilotSpecials == false and human.Config.sniperSteal == false)
    aiCore.ActiveTeams = {}
end)

-- Howitzer squads (B1-B4): persistent target, range-based stand-off, once-per-target player assist.
H.try("howitzer squads", function()
    local realRandom = math.random
    local function refresh()
        aiCore.ResetObjectCacheTracking()
        for _, o in ipairs(H.objects) do aiCore.TrackWorldObject(o) end
        aiCore.RefreshObjectCache(true)
    end
    H.objects, H.nearestEnemy = {}, nil
    H.reset()
    H.now = 1000.0
    local t = newTeam(2, 2)
    t.Config.howitzerChance = 100
    local mgr = t.howitzerMgr
    local how = H.addObject { team = 2, odf = "svartl", class = "howitzer", craft = true, pos = { x = 0, y = 0, z = 0 } }
    local recy = H.addObject { team = 1, odf = "avrecy", class = "recycler", building = true,
        pos = { x = 1000, y = 0, z = 0 } }
    H.core.recycler[1] = recy
    refresh()
    mgr.howitzers = { how }

    -- B2: out of range (250 m fallback) -> GO to a stand-off point at 0.8 x range from the target.
    mgr:Update(100.0)
    local go = H.commands[1]
    check("B2: an out-of-range target draws a GO, not an attack", go and go.command == AiCommand.GO and #H.commands == 1)
    local sx = go and go.position and go.position.x or 0
    check("B2: the stand-off point is 0.8 x range from the target", math.abs((1000 - sx) - 200) < 1.0)
    local state = mgr.squadState[how]
    check("B1: the squad has a persistent target", state and state.target == recy)

    -- B3: idle at the stand-off point -> immediate attack without waiting for the 30 s cycle.
    how.pos = { x = 800, y = 0, z = 0 }
    how.command = AiCommand.NONE
    H.commands = {}
    H.now = H.now + 3.0
    mgr:Update(0.1)
    check("B3/B2: an idle howitzer in range is ordered to attack at once",
        #H.commands == 1 and H.commands[1].command == AiCommand.ATTACK and H.commands[1].target == recy)

    -- Hysteresis: between 0.9 x and 1.0 x range it keeps attacking (no new GO).
    how.pos = { x = 760, y = 0, z = 0 }   -- 240 m
    H.commands = {}
    H.now = H.now + 3.0
    mgr:UpdateSquadOrders(true)
    check("B2: an attacking howitzer keeps attacking until past full range", #H.commands == 0)

    -- B1: a higher-priority target appearing does not steal the squad's target.
    H.addObject { team = 1, odf = "avslf", class = "supplydepot", building = true, pos = { x = 500, y = 0, z = 0 } }
    refresh()
    for _ = 1, 3 do H.now = H.now + 31.0; mgr:Update(100.0) end
    check("B1: the target persists across evaluations", mgr.squadState[how].target == recy)
    recy.alive = false
    H.now = H.now + 3.0
    mgr:Update(0.1)
    local depot = mgr.squadState[how] and mgr.squadState[how].target
    check("B1: a dead target is replaced at once", depot ~= nil and depot ~= recy and depot.class == "supplydepot")

    -- B6: a howitzer is registered once.
    mgr.howitzers = {}
    mgr:AddObject(how)
    mgr:AddObject(how)
    check("B6: AddObject does not duplicate a howitzer", #mgr.howitzers == 1)

    -- B4: the player-team assist sends one stand-off GO per target and never overrides a player GO.
    H.objects, H.commands = {}, {}
    local human = aiCore.AddTeam(1, 1)
    local pm = human.howitzerMgr
    local ph = H.addObject { team = 1, odf = "avartl", class = "howitzer", craft = true, pos = { x = 0, y = 0, z = 0 } }
    local far = H.addObject { team = 2, odf = "svrecy", class = "recycler", building = true,
        pos = { x = 3000, y = 0, z = 0 } }
    pm.howitzers = { ph }
    ph.command, ph.target = AiCommand.ATTACK, far
    for _ = 1, 4 do H.now = H.now + 1.0; pm:UpdatePlayerHowitzerOrders() end
    local goCount = 0
    for _, c in ipairs(H.commands) do if c.command == AiCommand.GO then goCount = goCount + 1 end end
    check("B4: the stand-off GO is issued once per target", goCount == 1)
    ph.command, ph.target = AiCommand.GO, nil          -- the player now gives their own GO
    H.commands = {}
    for _ = 1, 3 do H.now = H.now + 1.0; pm:UpdatePlayerHowitzerOrders() end
    check("B4: a GO the player gave is never overridden", #H.commands == 0)

    math.random = realRandom
    H.objects = {}
    aiCore.ActiveTeams = {}
end)

-- ===== Base building / constructor audit =====
-- Positions are userdata here (H.vec / H.mat), exactly like the engine's VECTOR_3D / MAT_3D, so a
-- `type(v) == "table"` check anywhere in the building path fails these cases.
local function buildingTeam()
    local t = newTeam(2, 2)
    local rec = handle { team = 2, odf = "svrecy", class = "recycler", craft = true, deployed = true,
        pos = { x = 0, y = 0, z = 0 } }
    local con = handle { team = 2, odf = "svcnst", class = "constructionrig", craft = true, canBuild = true,
        pos = { x = 0, y = 0, z = 0 } }
    H.core.recycler[2], H.core.constructor[2] = rec, con
    t.recyclerMgr.handle, t.constructorMgr.handle = rec, con
    return t, rec, con
end
local function resetBuildingWorld()
    H.objects, H.commands, H.buildAts, H.builds = {}, {}, {}, {}
    H.core = { recycler = {}, factory = {}, constructor = {}, armory = {} }
    aiCore.ActiveTeams = {}
end

-- Item 1: userdata vectors and matrices through the real placement path; facing survives relocation.
H.try("building 1", function()
    local t = buildingTeam()
    check("building 1: the vector is userdata (mock sanity)", type(H.vec(1, 2, 3)) == "userdata")
    local okVec = t:AddBuilding("svbld1", H.vec(300, 0, 300), 1)
    check("building 1: AddBuilding accepts a userdata vector", okVec == true and t.buildingList[1] ~= nil)
    local okMat = t:AddBuilding("svbld1", H.mat(600, 0, 600, 1, 0), 2)
    check("building 1: AddBuilding accepts a userdata matrix", okMat == true)
    local reason = select(2, t:ValidateBuildingPlacement("svbld1", H.mat(300, 0, 300, 0, 1)))
    check("building 1: a userdata matrix on a planned site is an obstruction (position resolved)",
        reason == "planned-obstruction")
    local ok, why = t:ValidateBuildingPlacement("svbld1", H.vec(900, 0, 900))
    check("building 1: a free userdata vector validates", ok == true and why == nil)

    -- Relocation: the matrix facing (+x) is kept and the site moved.
    local added = t:AddBuilding("svbld1", H.mat(600, 0, 600, 1, 0), 3)
    local plan = t.buildingList[3]
    check("building 1: the blocked matrix is relocated and accepted", added == true and plan ~= nil)
    check("building 1: the relocated site is a matrix whose facing is preserved",
        plan and plan.path.posit_x ~= nil and math.abs(plan.path.front_x - 1) < 0.01
        and math.abs(plan.path.front_z) < 0.01
        and (plan.path.posit_x ~= 600 or plan.path.posit_z ~= 600))
    resetBuildingWorld()
end)

-- Item 2: a nil priority goes after everything already planned.
H.try("building 2", function()
    local t = buildingTeam()
    t.buildingList[5] = { odf = "svbld1", priority = 5, path = H.vec(2000, 0, 2000) }
    t.buildingList[12] = { odf = "svbld1", priority = 12, path = H.vec(2500, 0, 2500) }
    t:AddBuilding("svbld1", H.vec(300, 0, 300))
    check("building 2: nil priority is appended after the highest existing priority",
        t.buildingList[13] ~= nil and t.buildingList[13].odf == "svbld1")
    local empty = buildingTeam()
    empty:AddBuilding("svbld1", H.vec(300, 0, 300))
    check("building 2: an empty list starts at priority 1", empty.buildingList[1] ~= nil)
    resetBuildingWorld()
end)

-- Item 3: a plan whose building exists is counted once.
H.try("building 3", function()
    local t = buildingTeam()
    local tower = handle { team = 2, odf = "svtowe", class = "turret", building = true, pos = { x = 50, y = 0, z = 0 } }
    t.buildingList[1] = { odf = "svtowe", priority = 1, path = H.vec(50, 0, 0), handle = tower }
    t.buildingList[2] = { odf = "svtowe", priority = 2, path = H.vec(60, 0, 0) }
    local realTargets = aiCore.GetCachedTeamTargets
    aiCore.GetCachedTeamTargets = function() return { tower } end
    local count = t:CountExistingOrPlannedBuildingsNear(H.vec(0, 0, 0), 100,
        function(odf) return odf == "svtowe" end)
    aiCore.GetCachedTeamTargets = realTargets
    check("building 3: built plan + live object + one unbuilt plan = 2, not 3", count == 2)
    resetBuildingWorld()
end)

-- Item 4: a rejected hotspot silo/outpost is banned so the next candidate is tried.
H.try("building 4", function()
    local t = buildingTeam()
    aiCore.Units[2].silo = "svsilo"
    local attempts = {}
    t.AddBuilding = function(_, odf, pos) attempts[#attempts + 1] = { odf = odf, pos = pos }; return false end
    t.scrapHotspots = { { position = H.vec(800, 0, 0), totalValue = 40, dropoffDist = 500 } }
    t:PlanHotspotSilo()
    t:PlanHotspotSilo()
    check("building 4: both silo attempts happened", #attempts == 2)
    local a, b = attempts[1] and attempts[1].pos, attempts[2] and attempts[2].pos
    check("building 4: the rejected silo site is not proposed again",
        a ~= nil and b ~= nil and (a.x ~= b.x or a.z ~= b.z))

    attempts = {}
    local hotspot = { position = H.vec(800, 0, 0), totalValue = 40, dropoffDist = 500 }
    t.scrapHotspots = { hotspot }
    t.bannedPlanningSites = nil
    H.now = H.now + 100
    t.scrapOutpostTimer = 0
    t:PlanHotspotOutpost()
    check("building 4: a rejected outpost silo clears the cached anchor", #attempts == 1 and hotspot.outpostAnchor == nil)
    H.now = H.now + 100
    t:PlanHotspotOutpost()
    local c, d = attempts[1] and attempts[1].pos, attempts[2] and attempts[2].pos
    check("building 4: the next outpost pass uses a different anchor",
        c ~= nil and d ~= nil and (c.posit_x ~= d.posit_x or c.posit_z ~= d.posit_z))
    resetBuildingWorld()
end)

-- Item 5: scrap reservation, local scrap decrement and ODF cost caching.
H.try("building 5", function()
    H.reset()
    local realGetScrap = GetScrap
    local scrapNow = 100
    GetScrap = function() return scrapNow end
    local t, rec = buildingTeam()
    local fac = handle { team = 2, odf = "svmuf", class = "factory", craft = true, deployed = true }
    H.core.factory[2] = fac
    t.factoryMgr.handle = fac
    H.costs.rsvtowe, H.costs.rsvscav, H.costs.rsvtank, H.costs.rsvbig = 80, 30, 60, 150

    -- Constructor reserve.
    t.constructorMgr.activeJob = { odf = "rsvtowe", priority = 1, buildAttempts = 0, path = H.vec(0, 0, 0) }
    producer.QueueJob("rsvscav", 2, nil, nil, { priority = 1, type = "unit", producer = "recycler" })
    producer.ProcessQueues(t)
    check("building 5: scrap held for the constructor's building is not spent by a lower job", #H.builds == 0)
    t.constructorMgr.activeJob.buildAttempts = 1
    producer.ProcessQueues(t)
    check("building 5: the order alone does not release the reserve, the scrap is not taken yet", #H.builds == 0)
    t.constructorMgr.handle.busy = true
    producer.ProcessQueues(t)
    check("building 5: once the constructor works on it the reserve is released", #H.builds == 1)
    t.constructorMgr.handle.busy = nil
    t.constructorMgr.activeJob = nil

    -- Local scrap decrement: two producers, 100 scrap, 60 + 60.
    H.reset()
    H.builds = {}
    H.costs.rsvscav2 = 60
    producer.QueueJob("rsvscav2", 2, nil, nil, { priority = 1, type = "unit", producer = "recycler" })
    producer.QueueJob("rsvtank", 2, nil, nil, { priority = 2, type = "unit", producer = "factory" })
    producer.ProcessQueues(t)
    check("building 5: scrap is decremented per issued Build in the same pass", #H.builds == 1)

    -- Unaffordable head reserve (after it has waited).
    H.reset()
    H.builds = {}
    producer.QueueJob("rsvbig", 2, nil, nil, { priority = 1, type = "unit", producer = "recycler" })
    producer.QueueJob("rsvscav", 2, nil, nil, { priority = 2, type = "unit", producer = "recycler" })
    producer.ProcessQueues(t)
    check("building 5: a fresh unaffordable head does not stall cheaper work", #H.builds == 1)
    producer.Orders = {}
    H.builds = {}
    H.now = H.now + 30.0
    producer.QueueJob("rsvscav", 2, nil, nil, { priority = 3, type = "unit", producer = "recycler" })
    producer.ProcessQueues(t)
    check("building 5: a long-unaffordable head reserves its cost against lower jobs", #H.builds == 0)

    local calls = H.openOdfCalls.rsvbig or 0
    producer.ProcessQueues(t)
    producer.ProcessQueues(t)
    check("building 5: further passes do not re-open the ODF", (H.openOdfCalls.rsvbig or 0) == calls)
    GetScrap = realGetScrap
    H.reset()
    resetBuildingWorld()
end)

-- Item 6/9: threat gate, remote-site ordering, rebuild cooldown.
H.try("building 6/9", function()
    local t, rec, con = buildingTeam()
    t.CanIssueBuildingByRules = function() return true end
    t.ValidateBuildingPlacement = function() return true end
    local mgr = t.constructorMgr
    H.addObject { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 400, y = 0, z = 0 } }
    mgr.queue = { { odf = "svtowe", path = H.vec(500, 0, 0), priority = 1 } }
    H.now = H.now + 10
    mgr:update()
    check("building 6: a job whose site has an enemy within 150 m is deferred", mgr.activeJob == nil and #mgr.queue == 1)
    H.objects = {}
    H.now = H.now + 3
    mgr:update()
    check("building 6: it runs once the enemy is gone", mgr.activeJob ~= nil and mgr.activeJob.odf == "svtowe")

    -- Remote site waits for unbuilt base plans.
    mgr.activeJob = nil
    mgr.queue = { { odf = "svsilo", path = H.vec(800, 0, 0), priority = 11 } }
    t.buildingList = { [2] = { odf = "svpowr", priority = 2, path = H.vec(100, 0, 0) },
        [11] = { odf = "svsilo", priority = 11, path = H.vec(800, 0, 0) } }
    H.now = H.now + 10
    mgr:update()
    check("building 6: a remote job waits while a nearer base plan is unbuilt", mgr.activeJob == nil)
    t.buildingList[2].handle = handle { team = 2, odf = "svpowr", building = true }
    H.now = H.now + 3
    mgr:update()
    check("building 6: the remote job runs once the base plans are built", mgr.activeJob ~= nil)

    -- Item 9: rebuild cooldown after the building dies.
    local t2 = buildingTeam()
    local tower = handle { team = 2, odf = "svtowe", class = "turret", building = true }
    t2.buildingList[1] = { odf = "svtowe", priority = 1, path = H.vec(50, 0, 0), handle = tower }
    t2:CheckConstruction()
    check("building 9: a live building is not queued", #t2.constructorMgr.queue == 0)
    tower.valid = false
    H.now = H.now + 1
    t2:CheckConstruction()
    check("building 9: a destroyed building is not rebuilt during the cooldown", #t2.constructorMgr.queue == 0)
    H.now = H.now + 26
    t2:CheckConstruction()
    check("building 9: it is queued after the cooldown", #t2.constructorMgr.queue == 1)
    resetBuildingWorld()
end)

-- Item 7: placement failures count toward the give-up; a given-up site is relocated next time.
H.try("building 7", function()
    local t, rec, con = buildingTeam()
    t.CanIssueBuildingByRules = function() return true end
    t.Config.buildingPlacementRetryDelay = 1
    local validations = 0
    t.ValidateBuildingPlacement = function() validations = validations + 1; return false, "object-obstruction" end
    t.FindAlternateBuildingPlacement = function() return nil end
    t.buildingList[1] = { odf = "svtowe", priority = 1, path = H.vec(10, 0, 0) }
    local mgr = t.constructorMgr
    mgr.queue = { { odf = "svtowe", path = H.vec(10, 0, 0), priority = 1 } }
    for _ = 1, 60 do
        H.now = H.now + 2.0
        mgr:update()
        if mgr.activeJob == nil and #mgr.queue == 0 then break end
    end
    check("building 7: repeated placement failures end in a give-up", mgr.activeJob == nil and #mgr.queue == 0)
    check("building 7: the give-up bans the plan's site and starts a cooldown",
        t.buildingList[1].siteBanned == true and (t.buildingList[1].blockedUntil or 0) > H.now)

    -- The banned site is relocated (not retried) on the next attempt.
    local newSite = H.vec(200, 0, 0)
    t.ValidateBuildingPlacement = function() return true, nil end
    local relocations = 0
    t.FindAlternateBuildingPlacement = function() relocations = relocations + 1; return newSite end
    mgr.queue = { { odf = "svtowe", path = H.vec(10, 0, 0), priority = 1 } }
    H.now = H.now + 2.0
    mgr:update()
    H.now = H.now + 2.0
    mgr:update()
    check("building 7: a banned site is relocated", relocations == 1 and t.buildingList[1].path == newSite
        and t.buildingList[1].siteBanned == nil)

    -- Validation is throttled to the retry timer.
    validations = 0
    t.ValidateBuildingPlacement = function() validations = validations + 1; return true, nil end
    mgr.activeJob = { odf = "svtowe", path = H.vec(10, 0, 0), priority = 1 }
    for _ = 1, 20 do H.now = H.now + 0.1; mgr.pulseTimer = H.now + 100; mgr:update() end
    check("building 7: placement is re-validated at most once per retry delay", validations <= 3)
    resetBuildingWorld()
end)

-- Item 8: a power the planner rejected is not counted; the search starts toward the enemy.
H.try("building 8", function()
    local t, rec = buildingTeam()
    aiCore.Units[2].sPower, aiCore.Units[2].gunTower = "svpowr", "svtowe"
    local realKey = aiCore.WorldPowerKey
    aiCore.WorldPowerKey = "sPower"
    H.core.recycler[1] = handle { team = 1, odf = "avrecy", class = "recycler", craft = true, pos = { x = 0, y = 0, z = 1000 } }
    local powerTries = {}
    t.AddBuilding = function(_, odf, pos)
        if odf == "svpowr" then powerTries[#powerTries + 1] = pos end
        return false
    end
    t:PlanDefensivePerimeter(2, 1)
    check("building 8: rejected powers are not counted as found (search continues)", #powerTries > 2)
    check("building 8: the last angle of the circle is tried too", #powerTries >= 8)
    local first = powerTries[1]
    check("building 8: the first candidate faces the enemy base (+z)",
        first and first.posit_z > 50 and math.abs(first.posit_x) < 50)
    aiCore.WorldPowerKey = realKey
    resetBuildingWorld()
end)

-- Item 10: remote buildings do not drag the base centre.
H.try("building 10", function()
    local t, rec = buildingTeam()
    local near = handle { team = 2, odf = "svpowr", class = "powerplant", building = true, pos = { x = 100, y = 0, z = 0 } }
    local far = handle { team = 2, odf = "svsilo", class = "scrapsilo", building = true, pos = { x = 1500, y = 0, z = 0 } }
    local realBuildings = aiCore.GetCachedBuildings
    aiCore.GetCachedBuildings = function() return { near, far } end
    local center = t:UpdateBaseCenter(true)
    aiCore.GetCachedBuildings = realBuildings
    check("building 10: a silo 1500 m away does not move the base centre", center and center.x < 40)
    resetBuildingWorld()
end)

-- A rig still holding the GO to an abandoned site must be sent to the next one. It used to keep
-- the old order (its command already read GO) and push against a cliff for the rest of the game.
H.try("constructor new site", function()
    local t, rec, con = buildingTeam()
    t.CanIssueBuildingByRules = function() return true end
    t.ValidateBuildingPlacement = function() return true, nil end
    con.busy, con.command = false, AiCommand.NONE
    local mgr = t.constructorMgr
    local function lastGo() -- the destination of the last GO aiCore issued
        local s = aiCore.CommandState[con]
        return s and s.cmd == AiCommand.GO and s.where or { x = -1, z = -1 }
    end
    local function goCount()
        local n = 0
        for _, c in ipairs(H.commands) do if c.handle == con and c.command == AiCommand.GO then n = n + 1 end end
        return n
    end
    H.commands = {}
    mgr.queue = { { odf = "svtowe", path = H.vec(900, 0, 0), priority = 1 } }
    for _ = 1, 10 do H.now = H.now + 1.5; mgr:update(); con.command = AiCommand.GO end
    check("constructor: one GO is enough while the site stays the same", goCount() == 1 and lastGo().x == 900)
    -- Site moved while driving.
    mgr.activeJob.path = H.vec(-600, 0, 0)
    H.now = H.now + 1.5; mgr:update()
    check("constructor: a moved site gets a new GO", lastGo().x == -600)
    -- Next job after giving up on the old site.
    mgr.activeJob, mgr.queue = nil, { { odf = "svtowe", path = H.vec(0, 0, 700), priority = 2 } }
    H.now = H.now + 1.5; mgr:update()
    check("constructor: the next job's site gets a new GO", lastGo().z == 700)
    -- Stuck on the way: the retry orders the drive again.
    H.commands = {}
    for _ = 1, 40 do H.now = H.now + 1.5; mgr:update() end
    check("constructor: a stuck drive is ordered again", goCount() >= 1)
end)

-- Item 11/16: distance-progress stuck detection, throttled completion scan, one spend record per job.
H.try("building 11", function()
    local t, rec, con = buildingTeam()
    t.CanIssueBuildingByRules = function() return true end
    t.ValidateBuildingPlacement = function() return true, nil end
    t.Config.buildingPlacementRetryDelay = 1
    con.busy = true           -- a wedged constructor reports busy forever
    con.command = AiCommand.GO
    local mgr = t.constructorMgr
    mgr.queue = { { odf = "svtowe", path = H.vec(900, 0, 0), priority = 1 } }
    local failedAt = nil
    for i = 1, 40 do
        H.now = H.now + 1.0
        mgr:update()
        if mgr.activeJob == nil and failedAt == nil then failedAt = i end
    end
    check("building 11: a busy constructor that stops closing distance fails the job within ~25 s",
        failedAt ~= nil and failedAt <= 26)

    -- Progress keeps it alive.
    mgr.queue, mgr.activeJob = { { odf = "svtowe", path = H.vec(900, 0, 0), priority = 1 } }, nil
    con.pos = { x = 0, y = 0, z = 0 }
    local stillActive = true
    for _ = 1, 40 do
        H.now = H.now + 1.0
        con.pos.x = con.pos.x + 10
        mgr:update()
        if mgr.activeJob == nil then stillActive = false end
    end
    check("building 11: a constructor making progress is not failed", stillActive)

    -- Completion scan throttle.
    local realRange, rangeCalls = ObjectsInRange, 0
    ObjectsInRange = function(...) rangeCalls = rangeCalls + 1; return realRange(...) end
    con.pos = { x = 0, y = 0, z = 0 }
    mgr.activeJob = { odf = "svtowe", path = H.vec(900, 0, 0), priority = 1, bestSiteDist = 900, bestSiteDistAt = H.now }
    for _ = 1, 20 do H.now = H.now + 0.1; mgr:update() end
    ObjectsInRange = realRange
    check("building 11: the completion scan runs at most every 0.5 s", rangeCalls <= 5)

    -- Item 16: spend recorded once per job even with several BuildAt attempts.
    local spends = 0
    t.RecordBuildAccountSpend = function() spends = spends + 1 end
    con.busy, con.command, con.pos = false, AiCommand.NONE, { x = 0, y = 0, z = 0 }
    H.costs.svtowe = 10
    mgr.activeJob = { odf = "svtowe", path = H.vec(10, 0, 0), priority = 1, account = "defense" }
    for _ = 1, 3 do
        H.now = H.now + 1.0
        mgr.pulseTimer = 0
        mgr:update()
    end
    check("building 16: BuildAt was issued repeatedly", #H.buildAts >= 2)
    check("building 16: the construction spend is recorded once", spends == 1)
    resetBuildingWorld()
end)

-- ===== Review fixes (items 1-9) =====
local function reviewTeam()
    H.objects, H.nearestEnemy = {}, nil
    H.reset()
    H.now = 2000.0
    return newTeam(2, 2)
end

-- Review 1: only buildable base plans defer a remote site, and the deferral expires after 90 s.
H.try("review 1", function()
    local t = buildingTeam()
    H.now = 2000.0
    local far = aiCore.Constants.BUILD_REMOTE_DISTANCE + 200
    t.buildingList[1] = { odf = "svbld1", priority = 1, path = H.vec(20, 0, 0) }
    local job = { odf = "svsilo", priority = 2, path = H.vec(far, 0, 0) }
    check("review 1: an unbuilt buildable base plan defers the remote site",
        t:GetBuildJobDeferReason(job) == "base_plans_first")
    t.CanQueueBuildingByRules = function() return false, "cap" end
    check("review 1: a capped (unbuildable) base plan does not defer",
        t:GetBuildJobDeferReason({ odf = "svsilo", priority = 2, path = H.vec(far, 0, 0) }) == nil)
    t.CanQueueBuildingByRules = nil
    H.now = H.now + 91.0
    check("review 1: the remote-site deferral stops after 90 s", t:GetBuildJobDeferReason(job) == nil)
    resetBuildingWorld()
end)

-- Review 2: the sniper attack roll is redone after 10 s for the same candidate.
H.try("review 2", function()
    local realRandom = math.random
    GiveWeapon = function(h, w, slot) h.weapons = h.weapons or {}; h.weapons[slot] = w end
    IsAliveAndPilot = function(h) return IsAlive(h) and h.occupied == true end
    SetTarget = function(h, target) h.aimedAt = target end
    local t = reviewTeam()
    local p = H.addObject { team = 2, odf = "sspilo", class = "person", person = true, weapons = { [0] = "sprifle" } }
    t.pilots = { p }
    t.sniperState = { [p] = true }
    local enemy = H.addObject { team = 1, odf = "avtank", class = "wingman", craft = true, occupied = true,
        pos = { x = 0, y = 0, z = 100 } }
    aiCore.ResetObjectCacheTracking()
    for _, o in ipairs(H.objects) do aiCore.TrackWorldObject(o) end
    aiCore.RefreshObjectCache(true)
    H.nearestEnemy = enemy
    local function tick(n)
        for _ = 1, n do H.now = H.now + 1.0; t.pilotUpdateAt = 0.0; t:UpdatePilots() end
    end
    math.random = function() return 100 end
    tick(3)
    check("review 2: a failed roll means no attack", p.command ~= AiCommand.ATTACK)
    math.random = function() return 1 end
    tick(3)
    check("review 2: the failed roll holds within 10 s", p.command ~= AiCommand.ATTACK)
    tick(10)
    check("review 2: the roll is redone after 10 s", p.command == AiCommand.ATTACK and p.target == enemy)
    math.random = realRandom
    H.nearestEnemy = nil
    aiCore.ActiveTeams = {}
end)

-- Review 3/4: load keeps pilotOrigWeapon; planning-site bans expire and reset on load.
H.try("review 3/4", function()
    local t = reviewTeam()
    local p = handle { team = 2, odf = "sspilo", class = "person", person = true }
    t.pilotOrigWeapon = { [p] = "aprifle" }
    t:BanPlanningSite(H.vec(500, 0, 500))
    check("review 4: a banned site is reported", t:IsPlanningSiteBanned(H.vec(500, 0, 500)) == true)
    H.now = H.now + 121.0
    check("review 4: the ban expires after 120 s",
        t:IsPlanningSiteBanned(H.vec(500, 0, 500)) == false and #t.bannedPlanningSites == 0)
    t:BanPlanningSite(H.vec(500, 0, 500))
    local prev = aiCore.ActiveTeams
    aiCore.ActiveTeams = { [2] = t }
    aiCore.ResetCombatStateAfterLoad()
    aiCore.ActiveTeams = prev
    check("review 3: a load keeps pilotOrigWeapon", t.pilotOrigWeapon[p] == "aprifle")
    check("review 4: a load clears planning-site bans", t.bannedPlanningSites == nil)
    aiCore.ActiveTeams = {}
end)

-- Review 5: the constructor's cost is reserved only once it is at the site.
H.try("review 5", function()
    H.reset()
    local realGetScrap = GetScrap
    GetScrap = function() return 100 end
    local t = buildingTeam()
    local fac = handle { team = 2, odf = "svmuf", class = "factory", craft = true, deployed = true }
    H.core.factory[2] = fac
    t.factoryMgr.handle = fac
    H.costs.rsvtowe, H.costs.rsvscav = 80, 30
    t.constructorMgr.activeJob = { odf = "rsvtowe", priority = 1, buildAttempts = 0,
        path = H.vec(aiCore.Constants.BUILDING_DETECTION_RANGE + 500, 0, 0) }
    producer.QueueJob("rsvscav", 2, nil, nil, { priority = 1, type = "unit", producer = "recycler" })
    producer.ProcessQueues(t)
    check("review 5: no reserve while the constructor is still travelling", #H.builds == 1)
    t.constructorMgr.activeJob = nil
    GetScrap = realGetScrap
    resetBuildingWorld()
end)

-- Review 6: snipe and steal pursuit state do not reset each other.
H.try("review 6", function()
    GiveWeapon = function(h, w, slot) h.weapons = h.weapons or {}; h.weapons[slot] = w end
    local t = reviewTeam()
    local p = H.addObject { team = 2, odf = "sspilo", class = "person", person = true, weapons = { [0] = "sprifle" } }
    t.pilots = { p }
    t.sniperState = { [p] = false }
    H.addObject { team = 0, odf = "avtank", class = "wingman", craft = true,
        weapons = { [0] = "gcannon" }, pos = { x = 100, y = 0, z = 0 } }
    aiCore.ResetObjectCacheTracking()
    for _, o in ipairs(H.objects) do aiCore.TrackWorldObject(o) end
    aiCore.RefreshObjectCache(true)
    H.now = H.now + 1.0; t.pilotUpdateAt = 0.0; t:UpdatePilots()
    local st = t.pilotPursuit[p]
    check("review 6: steal pursuit is keyed by kind", st ~= nil and st.steal ~= nil and st.snipe == nil)
    st.snipe = { target = p, best = 1, at = H.now }
    H.now = H.now + 1.0; t.pilotUpdateAt = 0.0; t:UpdatePilots()
    check("review 6: a steal tick leaves the snipe entry alone",
        t.pilotPursuit[p].snipe ~= nil and t.pilotPursuit[p].snipe.target == p)
    aiCore.ActiveTeams = {}
end)

-- Review 7: with no enemy near, a mine layer does not scan GetNearestEnemy every frame.
H.try("review 7", function()
    local t = reviewTeam()
    local mgr = t.weaponMgr
    local u = handle { team = 2, odf = "svtank", class = "wingman", craft = true,
        weapons = { [0] = "gchain", [3] = "gproxmin2" }, mask = 1 }
    local user = { handle = u, mask = 8 }
    mgr.mineUsers = { user }
    H.nearestEnemy = nil
    H.now = H.now + 0.1
    local t0 = H.now
    mgr:UpdateMines(0.1)
    check("review 7: with no enemy near the next scan is pushed ~1 s out",
        user.nextRollAt ~= nil and math.abs(user.nextRollAt - (t0 + 1.0)) < 0.001)
end)

-- Review 8: howitzer members get spread GO points; a threat-everywhere map still gets a stand-off.
H.try("review 8", function()
    local t = reviewTeam()
    t.Config.howitzerChance = 100
    local mgr = t.howitzerMgr
    local h1 = H.addObject { team = 2, odf = "svartl", class = "howitzer", craft = true, pos = { x = 0, y = 0, z = 0 } }
    local h2 = H.addObject { team = 2, odf = "svartl", class = "howitzer", craft = true, pos = { x = 0, y = 0, z = 10 } }
    local recy = H.addObject { team = 1, odf = "avrecy", class = "recycler", building = true,
        pos = { x = 1000, y = 0, z = 0 } }
    H.core.recycler[1] = recy
    aiCore.ResetObjectCacheTracking()
    for _, o in ipairs(H.objects) do aiCore.TrackWorldObject(o) end
    aiCore.RefreshObjectCache(true)
    mgr.howitzers = { h1, h2 }
    mgr:Update(100.0)
    local gos = {}
    for _, c in ipairs(H.commands) do
        if c.command == AiCommand.GO and c.position then gos[#gos + 1] = c.position end
    end
    check("review 8: both members got a GO", #gos == 2)
    check("review 8: the two GO points are about 15 m apart",
        #gos == 2 and math.abs(math.sqrt((gos[1].x - gos[2].x) ^ 2 + (gos[1].z - gos[2].z) ^ 2) - 15.0) < 1.0)
    t.GetRelaxedThreatAtPosition = function() return math.huge end
    local p = mgr:ChooseStandoff(recy, { h1 }, 250, 1)
    check("review 8: all-infinite threat falls back to the direct 0.8 x range point",
        p ~= nil and math.abs((1000 - p.x) - 200) < 1.0)
    aiCore.ActiveTeams = {}
end)

-- Review 9: re-applying native tactics also resets the sync-failure table.
H.try("review 9", function()
    aiCore._nativeSyncFails = { [1] = 5 }
    aiCore._nativeSyncChecked = { [1] = true }
    aiCore.ReapplyNativeTactics()
    check("review 9: _nativeSyncFails is reset with _nativeSyncChecked",
        next(aiCore._nativeSyncFails or {}) == nil)
end)

-- Strategy order: built-in strategies build the END of each list first, as aiRecProd/aiFacProd
-- did (ByPriorityDesc); custom strategies keep front-first; scavengers jump the queue until
-- the team has its scavengerCount.
H.try("strategy order", function()
    H.reset()
    local t = newTeam(2, 2)
    t:SetStrategy("Balanced")
    local function first(list)
        local best
        for p, item in pairs(list) do if not best or p < best then best = p end end
        return best and list[best].category
    end
    check("strategy order: Balanced Recycler builds a scavenger first", first(t.recyclerBuildList) == "scavenger")
    local tail
    for i = #aiCore.Strategies.Balanced.Factory, 1, -1 do
        local unitType = aiCore.Strategies.Balanced.Factory[i]
        if aiCore.Units[2][unitType] and unitType ~= "scout" and unitType ~= "turret" then tail = unitType; break end
    end
    check("strategy order: Balanced Factory builds the tail of its list first", first(t.factoryBuildList) == tail)
    t:SetCustomStrategy({ Recycler = { "turret", "scavenger" }, Factory = { "tank", "scout" } }, false)
    check("strategy order: a custom strategy keeps front-first order", first(t.recyclerBuildList) == "turret")

    t.Config.scavengerCount, t.Config.minScavengers = 2, 0
    t.scavengers = {}
    local scav = { odf = "svscav", data = { priority = 9 } }
    local cnst = { odf = "svcnst", data = { priority = 0 } }
    check("strategy order: below scavengerCount a scavenger outranks the constructor",
        producer.GetJobSortScore(scav, t) < producer.GetJobSortScore(cnst, t))
    t.scavengers = { handle { team = 2, odf = "svscav", craft = true }, handle { team = 2, odf = "svscav", craft = true } }
    check("strategy order: at scavengerCount the scavenger keeps its own priority",
        producer.GetJobSortScore(scav, t) > producer.GetJobSortScore(cnst, t))
end)

-- Review 1: a strategy change re-links the live army, so it is not queued a second time.
H.try("review relink", function()
    H.reset()
    local t = newTeam(2, 2)
    local rec = handle { team = 2, odf = "svrecy", class = "recycler", craft = true, deployed = true }
    H.core.recycler[2] = rec
    t.recyclerMgr.handle = rec
    H.addObject { team = 2, odf = "svscav", craft = true }
    H.addObject { team = 2, odf = "svscav", craft = true }
    H.addObject { team = 2, odf = "svturr", craft = true }
    t:SetStrategy("Balanced")
    local linked = { svscav = 0, svturr = 0 }
    for _, item in pairs(t.recyclerBuildList) do
        if IsValid(item.handle) and linked[item.odf] then linked[item.odf] = linked[item.odf] + 1 end
    end
    check("review relink: both live scavengers fill scavenger slots", linked.svscav == 2)
    check("review relink: the live turret fills a turret slot", linked.svturr == 1)
end)

-- Review 6: wanted scavengers never exceed the difficulty cap; review caller: Recycler-built
-- types in a Factory list (misn05's armory) go to the Recycler list.
H.try("review cap and routing", function()
    H.reset()
    local t = newTeam(2, 2)
    t.Config.minScavengers, t.Config.scavengerCount = 4, 2
    t.Config.unitCaps = { scavenger = 3 }
    check("review 6: minScavengers is clamped to the scavenger cap", aiCore.WantedScavengers(t, false) == 3)
    t.Config.unitCaps = nil
    check("review 6: without a cap minScavengers stands", aiCore.WantedScavengers(t, true) == 4)
    t:SetMaintainList({ scavenger = 1 }, { armory = 1, tank = 1 }, false)
    local onRecycler, onFactory = false, false
    for _, item in pairs(t.recyclerBuildList) do if item.category == "armory" then onRecycler = true end end
    for _, item in pairs(t.factoryBuildList) do if item.category == "armory" then onFactory = true end end
    check("review caller: a Factory-list armory is built by the Recycler", onRecycler and not onFactory)
end)

-- Review 4: squads end and give their survivors back to the pool.
H.try("review squads disband", function()
    H.reset()
    local t = newTeam(2, 2)
    local function squadOf(leader, member)
        local sq = aiCore.Squad:new(leader)
        sq.teamObj, sq.members, sq.state, sq.goalMode = t, { member }, "attacking", "attack"
        return sq
    end
    H.nearestEnemy = nil
    local leader = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    local member = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    t.pool, t.squads = {}, { squadOf(leader, member) }
    t:UpdateSquads()
    check("review squads: a squad with a living member is kept", #t.squads == 1)
    member.alive = false
    t:UpdateSquads()
    check("review squads: the lone survivor's squad disbands", #t.squads == 0)
    check("review squads: the survivor rejoins the pool", t.pool[1] == leader)

    local l2 = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    local m2 = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    t.pool, t.squads = {}, { squadOf(l2, m2) }
    t:UpdateSquads()
    H.now = H.now + aiCore.Constants.SQUAD_IDLE_DISBAND + 1
    t:UpdateSquads()
    check("review squads: a squad with nothing to fight disbands after the idle time", #t.squads == 0 and #t.pool == 2)

    local far = handle { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 5000, y = 0, z = 0 } }
    H.nearestEnemy = far
    local l3 = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    local m3 = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    local sq3 = squadOf(l3, m3)
    sq3.goalPos = { x = 0, y = 0, z = 0 }
    t.pool, t.squads = {}, { sq3 }
    H.commands = {}
    t:UpdateSquads()
    local chased = false
    for _, c in ipairs(H.commands) do if c.target == far then chased = true end end
    check("review squads: an attack squad does not chase an enemy across the map", not chased)
    H.nearestEnemy = nil
end)

-- Armory: faction powerups (the Armory cannot build generic ap*) and aiSpecial's spy cameras.
H.try("armory powerups and cameras", function()
    H.reset()
    local t = newTeam(2, 2)
    local armory = H.addObject { team = 2, odf = "svslf", class = "armory", craft = true, deployed = true, ammo = 1.0 }
    H.core.armory[2] = armory
    local turret = H.addObject { team = 2, odf = "svturr", class = "turret", craft = true, health = 0.2, ammo = 1.0 }
    t.upgradeTimer = 0
    aiCore.Units[2].repair, aiCore.Units[2].ammo, aiCore.Units[2].camera = "ssprepa", "sspammo", "sspcamr"
    t:UpdateUpgrades()
    check("armory: a damaged unit gets the CCA repair powerup", H.buildAts[#H.buildAts]
        and H.buildAts[#H.buildAts].odf == "ssprepa" and H.buildAts[#H.buildAts].where == turret)
    turret.health = 1.0
    local enemyRecycler = H.addObject { team = 1, odf = "avrecy", class = "recycler", craft = true }
    H.core.recycler[1] = enemyRecycler
    local realRandom = math.random
    math.random = function(a, b) return a end
    t.upgradeTimer, H.buildAts = 0, {}
    t.FindCriticalTarget = function() return enemyRecycler end
    t:UpdateUpgrades()
    math.random = realRandom
    check("armory: with nothing to resupply it lobs a spy camera at the enemy",
        H.buildAts[1] and H.buildAts[1].odf == "sspcamr" and H.buildAts[1].where == enemyRecycler)
    t.liveCameras = { H.addObject { team = 1, odf = "sspcamr" }, H.addObject { team = 1, odf = "sspcamr" },
        H.addObject { team = 1, odf = "sspcamr" } }
    math.random = function(a, b) return a end
    t.upgradeTimer, H.buildAts = 0, {}
    t:UpdateUpgrades()
    math.random = realRandom
    check("armory: no camera past the live-camera limit", #H.buildAts == 0)
end)

-- Review 5/8/9/10/12: the rest of the aiCore review.
H.try("review rest", function()
    resetBuildingWorld()
    H.reset()
    -- 5: a stale, unbacked shadow entry no longer blocks its slot.
    local t, rec = buildingTeam()
    t.Config.unitCaps = nil
    t.recyclerBuildList = { [1] = { odf = "svscav", category = "scavenger", account = "economy" } }
    t.recyclerMgr.queue = { { odf = "svscav", priority = 1, queuedAt = H.now - 1000 } }
    producer.Queue[2] = {}
    t:CheckBuildList(t.recyclerBuildList, t.recyclerMgr)
    local q = t.recyclerMgr.queue
    check("review 5: a stale unbacked shadow entry is replaced by a fresh one",
        #q == 1 and q[1].queuedAt == H.now and #(producer.Queue[2] or {}) == 1)
    t:CheckBuildList(t.recyclerBuildList, t.recyclerMgr)
    check("review 5: a fresh entry still blocks double-queueing", #(producer.Queue[2] or {}) == 1)

    -- 8: scavengers are outside the shared utility clamp.
    check("review 8: scavengers have their own unclamped bucket",
        t:GetRuleUnitRoleBucket("scavenger", "svscav") == "economy" and t:GetRuleSlotCap("economy") == nil
        and t:GetRuleUnitRoleBucket("apc", "svapc") == "utility")

    -- 9: no scrap is reserved for a job whose producer is dead.
    resetBuildingWorld()
    H.reset()
    local realGetScrap = GetScrap
    GetScrap = function() return 100 end
    t, rec = buildingTeam()
    H.costs.rsvbig9, H.costs.rsvscav9 = 150, 30
    producer.QueueJob("rsvbig9", 2, nil, nil, { priority = 1, type = "unit", producer = "factory" })
    producer.ProcessQueues(t)
    H.now = H.now + 30.0
    producer.QueueJob("rsvscav9", 2, nil, nil, { priority = 2, type = "unit", producer = "recycler" })
    producer.ProcessQueues(t)
    check("review 9: a job with no Factory does not hold back Recycler work", #H.builds == 1
        and H.builds[1].odf == "rsvscav9")
    GetScrap = realGetScrap

    -- 10: our own production joins the pool without a build-list link.
    resetBuildingWorld()
    H.reset()
    t = newTeam(2, 2)
    local realCreated = producer.ProcessCreated
    producer.ProcessCreated = function() return true end
    local tank = H.addObject { team = 2, odf = "svtank", class = "wingman", craft = true }
    t:AddObject(tank)
    producer.ProcessCreated = realCreated
    local pooled = false
    for _, u in ipairs(t.pool) do if u == tank then pooled = true end end
    check("review 10: a produced unit with no build-list slot joins the pool", pooled)

    resetBuildingWorld()
    H.reset()
end)

-- Strategy variety and the per-switch log line.
H.try("strategy variety", function()
    H.reset()
    GetPilot = GetPilot or function() return 10 end
    GetMaxPilot = GetMaxPilot or function() return 20 end
    local t = newTeam(2, 2)
    local seen = {}
    local realRandom = math.random
    for i = 0, 40 do
        math.random = function(a, b) if a then return a end return i / 40 end
        seen[t:ChooseFallbackStrategy()] = true
    end
    math.random = realRandom
    check("strategy variety: the rotation can pick Light_Force, APC_Heavy and Minelayer_Heavy",
        seen.Light_Force and seen.APC_Heavy and seen.Minelayer_Heavy)
    local lines = {}
    local realPrint = print
    print = function(msg) lines[#lines + 1] = tostring(msg) end
    local ok, err = pcall(function()
        t:SetStrategy("Balanced")
        t._strategyReason = "rotation, test"
        t:SetStrategy("Tank_Heavy")
        t:SetStrategy("Tank_Heavy")
    end)
    print = realPrint
    if not ok then error(err) end
    local switches = {}
    for _, l in ipairs(lines) do if l:find("strategy", 1, true) and l:find("->", 1, true) then switches[#switches + 1] = l end end
    check("strategy log: one line per actual switch (none when unchanged)", #switches == 1)
    check("strategy log: the line names both plans and the reason",
        switches[1] and switches[1]:find("Balanced -> Tank_Heavy (rotation, test)", 1, true) ~= nil)
end)

-- Strategy pacing: plans hold, counters need confirming.
H.try("strategy pacing", function()
    H.reset()
    local t = newTeam(2, 2)
    t.strategyLocked, t.strategicMode = false, "balanced"
    t:SetStrategy("Balanced")
    local counterNow = nil
    t.GetCounterStrategy = function() return counterNow end
    t.ChooseFallbackStrategy = function() return "Tank_Heavy" end
    local I = aiCore.Constants.STRATEGY_ROTATION_INTERVAL
    local function tick() t.strategyTimer = 0; t:UpdateStrategyRotation() end
    H.now = H.now + I + 1; tick()
    check("strategy pacing: no change inside the hold time", t.strategy == "Balanced")
    counterNow = "Anti_APC_Spam"
    H.now = H.now + I; tick()
    check("strategy pacing: a counter seen once does not switch", t.strategy == "Balanced")
    H.now = H.now + I; tick()
    check("strategy pacing: a counter confirmed twice switches even inside the hold", t.strategy == "Anti_APC_Spam")
    counterNow = nil
    H.now = H.now + I; tick()
    check("strategy pacing: the counter plan holds after the trigger drops", t.strategy == "Anti_APC_Spam")
    H.now = H.now + aiCore.Constants.STRATEGY_MIN_DWELL; tick()
    check("strategy pacing: after the hold the rotation may move on", t.strategy == "Tank_Heavy")
    -- A flip into pressure (or balanced) must not reset the rotation's plan.
    t.EvaluateStrategicMode = function() return "pressure", "test" end
    t.strategicMode = "balanced"
    t:UpdateStrategicFSM()
    check("strategy pacing: entering pressure keeps the current plan", t.strategy == "Tank_Heavy")
    t.EvaluateStrategicMode = function() return "defend", "base under attack" end
    t.ChooseModeStrategy = function(_, mode) return mode == "defend" and "Rocket_Heavy" or "Balanced" end
    t.strategicModeTimer = 0
    t:UpdateStrategicFSM()
    check("strategy pacing: entering defend switches at once", t.strategy == "Rocket_Heavy")
    -- A siege entered too soon after a switch is applied once the mode hold has passed.
    t.EvaluateStrategicMode = function() return "siege", "test" end
    t.ChooseModeStrategy = function(_, mode) return mode == "siege" and "Howitzer_Heavy" or "Balanced" end
    H.now = H.now + 30; t.strategicModeTimer = 0; t:UpdateStrategicFSM()
    check("strategy pacing: a tactical mode waits out the mode hold", t.strategy == "Rocket_Heavy")
    H.now = H.now + aiCore.Constants.STRATEGY_MODE_MIN_DWELL; t.strategicModeTimer = 0; t:UpdateStrategicFSM()
    check("strategy pacing: the pending mode plan applies once settled", t.strategy == "Howitzer_Heavy")
end)

-- Armory items come from the deployed Armory's own buildItems (stock ODFs in a stock-map skirmish).
H.try("armory stock items", function()
    H.reset()
    local t = newTeam(2, 2)
    aiCore.Units[2].repair, aiCore.Units[2].ammo, aiCore.Units[2].camera = "ssprepa", "sspammo", "sspcamr"
    local stock = { buildItem1 = "sprepa", buildItem2 = "spammo", buildItem3 = "spcamr", buildItem4 = "apwrck" }
    local realGet = GetODFString
    GetODFString = function(h, section, key, default)
        if h and h.odf == "svslf_stock" and section == "ProducerClass" then return stock[key] or default end
        return realGet(h, section, key, default)
    end
    local armory = H.addObject { team = 2, odf = "svslf_stock", class = "armory", craft = true, deployed = true, ammo = 1.0 }
    H.core.armory[2] = armory
    check("armory stock: repair resolves to the stock item", aiCore.GetArmoryItem(armory, "repair", "ssprepa") == "sprepa")
    check("armory stock: camera resolves to the stock item", aiCore.GetArmoryItem(armory, "camera", "sspcamr") == "spcamr")
    check("armory stock: wrecker resolves from the list", aiCore.GetArmoryItem(armory, "wrecker", "x") == "apwrck")
    local turret = H.addObject { team = 2, odf = "svturr", class = "turret", craft = true, health = 0.2, ammo = 1.0 }
    t.upgradeTimer = 0
    t:UpdateUpgrades()
    check("armory stock: the stock Armory is asked for its own repair item",
        H.buildAts[#H.buildAts] and H.buildAts[#H.buildAts].odf == "sprepa" and H.buildAts[#H.buildAts].where == turret)
    local plain = H.addObject { team = 2, odf = "svslf_none", class = "armory", craft = true }
    check("armory stock: no list falls back to the faction table", aiCore.GetArmoryItem(plain, "repair", "ssprepa") == "ssprepa")
    GetODFString = realGet
end)

-- An ejected enemy pilot is reported only through CreateObject, before it is ready: Hard and Very Hard register it.
H.try("ejected pilots", function()
    local realIndependence, realDifficulty = GetIndependence, exu.GetDifficulty
    local value, difficulty = {}, 3
    GetIndependence = function(h) return value[h] or 1 end
    exu.GetDifficulty = function() return difficulty end
    local t = newTeam(2, 2)
    local teams = aiCore.ActiveTeams
    aiCore.ActiveTeams = { [2] = t }
    local function eject(fields)
        local p = handle { team = 2, odf = "sspilo", class = "person", person = true }
        for k, v in pairs(fields or {}) do p[k] = v end
        value[p] = 0
        aiCore.WatchEjectedPilot(p, 2)
        return p
    end
    local function managed(p) return t.specialTrackedSet[p] == true end
    local pilot = eject()
    aiCore.RegisterEjectedPilots()
    check("ejected pilots: not before it is ready", not managed(pilot))
    value[pilot] = 1
    aiCore.RegisterEjectedPilots()
    local listed = false
    for _, p in ipairs(t.pilots) do if p == pilot then listed = true end end
    check("ejected pilots: on Hard it is registered and gets the pilot behaviour", managed(pilot) and listed)
    check("ejected pilots: nothing is left waiting", next(aiCore.EjectedPilots) == nil)
    local locked = eject()
    H.now = H.now + 2
    aiCore.RegisterEjectedPilots()
    value[locked] = 1
    aiCore.RegisterEjectedPilots()
    check("ejected pilots: one a script holds stays out", not managed(locked))
    difficulty = 2
    local easy = eject()
    value[easy] = 1
    aiCore.RegisterEjectedPilots()
    check("ejected pilots: not on Medium", not managed(easy))
    difficulty = 4
    local friend, craft = eject { team = 1 }, eject { person = false, craft = true }
    value[friend], value[craft] = 1, 1
    aiCore.RegisterEjectedPilots()
    check("ejected pilots: only persons of the enemy team", not managed(friend) and not managed(craft))
    -- A pilot the team builds comes through AddObject as well, while it still reads as locked.
    local built = eject()
    aiCore.AddObject(built)
    aiCore.RegisterEjectedPilots()
    value[built] = 1
    aiCore.ProcessPendingAdds()
    aiCore.RegisterEjectedPilots()
    check("ejected pilots: a built pilot is registered in full", t.trackedSet[built] == true and not managed(built))
    aiCore.ActiveTeams, GetIndependence, exu.GetDifficulty = teams, realIndependence, realDifficulty
end)

-- Goal recompute cost: engine reads grow with the number of targets, not buildings x targets
-- (that was a 45-65 ms frame every 8 s in a grown skirmish).
H.try("goal recompute cost", function()
    H.reset()
    for i = #H.objects, 1, -1 do H.objects[i] = nil end
    H.now = H.now + 100
    local t = newTeam(2, 2)
    for i = 1, 60 do
        local building = i % 2 == 0
        H.addObject { team = 1 + (i % 4 < 2 and 0 or 1), odf = "obj" .. i, class = building and "turret" or "wingman",
            craft = not building, building = building, pos = { x = (i * 97) % 900, y = 0, z = (i * 61) % 900 } }
    end
    aiCore.ResetObjectCacheTracking()
    for _, o in ipairs(H.objects) do aiCore.TrackWorldObject(o) end
    aiCore.RefreshObjectCache(true)
    H.classReads = 0
    local goals = t:RecomputeStrategicGoals(true)
    local calls = H.classReads
    check("goal recompute: goals are found", #goals > 0)
    check("goal recompute: class reads stay linear in the object count", calls <= 60 * 6)
    local threat, who = t:GetRelaxedThreatAtPosition(io.stdout, 1, 220)
    check("goal recompute: a reference with no position is zero threat, not an error", threat == 0.0 and who == nil)
    H.now = H.now + 1
    local mover = aiCore.GetCachedTeamCraft(1)[1]
    local far = SetVector(50000, 0, 50000)
    local before = t:GetEnemyThreatAtPosition(far, 1, 50)
    mover.pos = { x = 50000, y = 0, z = 50000 }
    H.now = H.now + 1
    check("goal recompute: the next tick sees moved units", before == 0.0 and t:GetEnemyThreatAtPosition(far, 1, 50) > 0.0)
end)

-- An allied Recycler is no reference point for a minefield.
H.try("minefields", function()
    H.core.recycler[1] = handle { team = 1, odf = "avrecy", class = "recycler", pos = { x = 0, y = 0, z = 1000 } }
    H.core.recycler[2] = handle { team = 2, odf = "svrecy", class = "recycler", pos = { x = 0, y = 0, z = 0 } }
    H.core.recycler[3] = handle { team = 3, odf = "cvrecy", class = "recycler", pos = { x = 1000, y = 0, z = 0 } }
    H.allied["1:2"] = true
    local mgr = aiCore.MinelayerManager.new(2)
    mgr:CalculateMinefields()
    H.allied["1:2"] = nil
    H.core.recycler[1], H.core.recycler[2], H.core.recycler[3] = nil, nil, nil
    local field = mgr.minefields[1]
    check("minefields: laid toward the enemy, not the ally", field and field.x > 100 and math.abs(field.z) < 1)
end)

-- Minefields and turret posts follow a Recycler that deploys somewhere else.
H.try("moved base", function()
    local recycler = handle { team = 2, odf = "svrecy", class = "recycler", pos = { x = 0, y = 0, z = 0 } }
    H.core.recycler[2] = recycler
    local mines, turrets = aiCore.MinelayerManager.new(2), aiCore.TurretManager.new(2)
    local function at()
        mines:Update(); turrets:Update(0.1)
        return mines.minefields[1].x, turrets.deployPositions[1].x
    end
    local mine0, post0 = at()
    recycler.pos = { x = 900, y = 0, z = 0 }
    local mine1, post1 = at()
    check("moved base: nothing changes while the Recycler drives", mine1 == mine0 and post1 == post0)
    recycler.deployed = true
    local mine2, post2 = at()
    check("moved base: the minefields follow", mine2 == mine0 + 900 and #mines.minefields == 3)
    check("moved base: the turret posts follow", post2 == post0 + 900 and #turrets.deployPositions == 6)
    recycler.pos = { x = 940, y = 0, z = 0 }
    local mine3, post3 = at()
    check("moved base: a short move changes nothing", mine3 == mine2 and post3 == post2)
    mines:SetMinefields({ SetVector(5, 0, 5) })
    recycler.pos = { x = 3000, y = 0, z = 0 }
    mines:Update()
    check("moved base: a script's own minefields stay", #mines.minefields == 1 and mines.minefields[1].x == 5)
    H.core.recycler[2] = nil
end)

-- Every setting aiCore reads can be set; a misspelt one is reported.
H.try("config keys", function()
    local file = assert(io.open(source, "rb"))
    local text = file:read("*a")
    file:close()
    local realPrint, lines = print, {}
    print = function(line) lines[#lines + 1] = tostring(line) end
    local t, refused = newTeam(2, 2), {}
    for _, pattern in ipairs({ "[^%w_][Cc]onfig%.([%a_][%w_]*)", "[^%w_]cfg%.([%a_][%w_]*)" }) do
        for key in text:gmatch(pattern) do
            local before = t.Config[key]
            t:SetConfig(key, before == nil and 1 or before)
            if t.Config[key] == nil then refused[#refused + 1] = key end
        end
    end
    local quiet = #lines == 0
    t:SetConfig("snipreRange", 5); t:SetConfig("snipreRange", 5)
    print = realPrint
    check("config keys: none is refused: " .. table.concat(refused, " "), #refused == 0 and quiet)
    check("config keys: an unknown key is reported once", t.Config.snipreRange == nil and #lines == 1)
end)

-- A wingman stuck on its way to the player is pushed; every other one is left alone.
H.try("wingman help", function()
    local realTrack = aiCore.GetCachedTeamCraft
    local player = handle { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 0, y = 0, z = 0 } }
    H.playerHandle = player
    local function wingman(fields)
        local u = handle { team = 1, odf = "avfigh", class = "wingman", craft = true, occupied = true, command = AiCommand.FOLLOW,
            target = player, pos = { x = 300, y = 0, z = 0 } }
        for k, v in pairs(fields or {}) do u[k] = v end
        return u
    end
    local units = {
        stuck = wingman(), driving = wingman(), near = wingman { pos = { x = 100, y = 0, z = 0 } },
        far = wingman { pos = { x = 900, y = 0, z = 0 } }, ordered = wingman { command = AiCommand.GO },
        other = wingman { target = handle { team = 1 } }, hauler = wingman { class = "tug" },
    }
    aiCore.GetCachedTeamCraft = function(team)
        local list = { player }
        if team == 1 then for _, u in pairs(units) do list[#list + 1] = u end end
        return list
    end
    local pushes = 0
    local function look(n)
        for _ = 1, n do
            H.now = H.now + 1.1
            units.driving.pos = { x = units.driving.pos.x - 5, y = 0, z = 0 }
            units.stuck.vel = nil
            aiCore.HelpStuckWingmen()
            if units.stuck.vel then pushes = pushes + 1 end
        end
    end
    look(3)
    check("wingman help: not at once", pushes == 0)
    look(3)
    check("wingman help: a stuck wingman is pushed toward the player", pushes >= 1 and units.stuck.pos.x == 300)
    look(30)
    check("wingman help: it stops after a few tries", pushes == aiCore.WingmanHelpTuning.tries)
    for name, u in pairs(units) do
        if name ~= "stuck" then check("wingman help: leaves alone: " .. name, u.vel == nil) end
    end
    units.stuck.pos = { x = 260, y = 0, z = 0 }
    look(8)
    check("wingman help: a new place starts over", pushes > aiCore.WingmanHelpTuning.tries)
    pushes, units.stuck = 0, wingman()
    aiCore.WingmanHelp = false
    look(10)
    check("wingman help: a mission can switch it off", pushes == 0)
    aiCore.WingmanHelp = true
    local team = newTeam(1, 1)
    local teams = aiCore.ActiveTeams
    aiCore.ActiveTeams = { [1] = team }
    look(10)
    check("wingman help: Pilot Mode's own assist runs instead", pushes == 0)
    team.Config.manageTacticalOrders = false
    look(10)
    check("wingman help: it runs for a manual player team", pushes > 0)
    aiCore.ActiveTeams, aiCore.GetCachedTeamCraft, H.playerHandle = teams, realTrack, nil
end)

-- The bonus for mines is not for the minelayer (class "minelayer", ODF "svmine").
H.try("minelayer bonus", function()
    local bonuses = newTeam(2, 2).Config.nativeTargetClassBonuses
    check("minelayer bonus: its own entry outranks the one for mines", bonuses.mine == 110.0 and bonuses.minelayer == 0.0
        and aiCore.DefaultNativeConfig.nativeTargetClassBonuses.minelayer == 0.0)
    local teams = aiCore.ActiveTeams
    aiCore.ActiveTeams = { [2] = newTeam(2, 2) }
    local saved = aiCore.Save()
    aiCore.ActiveTeams = teams
    saved.teams[2].Config.nativeTargetClassBonuses.minelayer = nil
    aiCore.Load(saved)
    check("minelayer bonus: a save from before it gets the entry",
        aiCore.ActiveTeams[2].Config.nativeTargetClassBonuses.minelayer == 0.0)
    aiCore.ActiveTeams = teams
end)

-- Constructors report class "constructionrig", and can build only the solar plant.
check("targeting: the constructor bonus uses the real class label",
    newTeam(2, 2).Config.nativeTargetClassBonuses.constructionrig == 70.0)
check("power: the AI plans the plant its Constructor can build", aiCore.DetectWorldPower() == "sPower")

-- ODFs that omit pilotCost inherit their native prototype default (1 for manned craft/person classes, 0 for producers/buildings/SAV/turret).
H.try("default pilotCost by classLabel", function()
    aiCore.producer.CostCache = {}
    local savedLabels, savedPilots = H.classLabels, H.pilotCosts
    H.classLabels = {
        test_tank = "wingman",
        test_drone = "wingman",
        test_scav = "scavenger",
        test_turrtank = "turrettank",
        test_person = "person",
        test_factory = "factory",
        test_sav = "sav",
        test_gtower = "turret",
        test_bldg = "building",
    }
    H.pilotCosts = {
        test_drone = 0,
    }
    local _, pTank = aiCore.producer.GetOdfCosts("test_tank")
    local _, pDrone = aiCore.producer.GetOdfCosts("test_drone")
    local _, pScav = aiCore.producer.GetOdfCosts("test_scav")
    local _, pTurrTank = aiCore.producer.GetOdfCosts("test_turrtank")
    local _, pPerson = aiCore.producer.GetOdfCosts("test_person")
    local _, pFactory = aiCore.producer.GetOdfCosts("test_factory")
    local _, pSav = aiCore.producer.GetOdfCosts("test_sav")
    local _, pGTower = aiCore.producer.GetOdfCosts("test_gtower")
    local _, pBldg = aiCore.producer.GetOdfCosts("test_bldg")
    check("pilotCost: wingman/scavenger/turrettank/person default to 1",
        pTank == 1 and pScav == 1 and pTurrTank == 1 and pPerson == 1)
    check("pilotCost: explicit pilotCost = 0 in ODF is honored", pDrone == 0)
    check("pilotCost: factory/sav/turret/building default to 0",
        pFactory == 0 and pSav == 0 and pGTower == 0 and pBldg == 0)

    -- ProcessQueues refuses to order a manned craft with 0 pilots even when humanRules is false.
    local t = newTeam(2, 2)
    t.Config.humanRules = false
    t.Config.manageFactories = true
    local fac = H.addObject { team = 2, odf = "svmuf", class = "factory", craft = true, deployed = true, pos = { x = 0, y = 0, z = 0 } }
    t.factoryMgr.handle = fac
    local oldPilot = GetPilot
    GetPilot = function() return 0 end
    H.scrap = 30
    aiCore.producer.Orders = {}
    aiCore.producer.Queue[2] = { { odf = "test_tank", data = { producer = "factory", type = "unit" } } }
    aiCore.producer.ProcessQueues(t)
    check("pilotCost: ProcessQueues holds tank when pilots == 0 (humanRules=false)", #aiCore.producer.Queue[2] == 1)
    GetPilot = function() return 1 end
    aiCore.producer.ProcessQueues(t)
    check("pilotCost: ProcessQueues builds tank once a pilot is available", #aiCore.producer.Queue[2] == 0)
    GetPilot, H.scrap = oldPilot, nil
    H.classLabels, H.pilotCosts = savedLabels, savedPilots
    aiCore.producer.CostCache = {}
end)

-- Missions 2B, 4 and 5 lock their scripted enemies during Bootstrap so that the scan leaves them alone, then restore
-- them. They must stay out for good; a unit is managed only once the script passes it to AddObject.
H.try("Bootstrap leaves units locked for the scan alone", function()
    local teams, realIndependence = aiCore.ActiveTeams, GetIndependence
    aiCore.ActiveTeams = { [2] = newTeam(2, 2) }
    GetIndependence = function(h) return h.independence or 1 end
    local scripted = H.addObject { team = 2, odf = "svtank", class = "wingman", craft = true, independence = 0, pos = { x = 900, y = 0, z = 900 } }
    local free = H.addObject { team = 2, odf = "svtank", class = "wingman", craft = true, pos = { x = 950, y = 0, z = 900 } }
    aiCore.Bootstrap()
    scripted.independence = 1
    for _ = 1, 5 do
        H.now = H.now + 2.0
        aiCore.ProcessPendingAdds()
    end
    check("Bootstrap: a unit locked for the scan is not picked up later", not aiCore.IsTracked(scripted, 2))
    check("Bootstrap: an unlocked unit is registered", aiCore.IsTracked(free, 2) == true)
    aiCore.AddObject(scripted)
    check("Bootstrap: the script can still hand the unit over", aiCore.IsTracked(scripted, 2) == true)
    aiCore.ActiveTeams, GetIndependence = teams, realIndependence
end)

-- Idle pilot wander must not override a pilot executing an active command (IsBusy is false on non-producers).
H.try("idle pilot wander command check", function()
    local t = newTeam(2, 2)
    t.Config.autoManage = true
    t.Config.managePilotSpecials = true
    local rec = H.addObject { team = 2, odf = "svrecy", class = "recycler", craft = true, deployed = true, pos = { x = 0, y = 0, z = 0 } }
    t.recyclerMgr.handle = rec
    local busyPilot = H.addObject { team = 2, odf = "sspilo", class = "person", person = true, command = AiCommand.ATTACK, pos = { x = 20, y = 0, z = 0 } }
    local idlePilot = H.addObject { team = 2, odf = "sspilo", class = "person", person = true, command = AiCommand.NONE, pos = { x = 25, y = 0, z = 0 } }
    t.pilots = { busyPilot, idlePilot }
    t.pilotPatrolTimer = { [busyPilot] = 0, [idlePilot] = 0 }
    H.now = H.now + 30
    local issued = {}
    local origTry = aiCore.TrySetCommand
    aiCore.TrySetCommand = function(h, cmd, ...)
        issued[h] = cmd
        return origTry(h, cmd, ...)
    end
    t:UpdatePilots()
    aiCore.TrySetCommand = origTry
    check("idle pilot wander: does not override pilot with active ATTACK command", issued[busyPilot] == nil)
    check("idle pilot wander: issues GO wander order to idle pilot", issued[idlePilot] == AiCommand.GO)
end)

H.finish("aiCore fix")
