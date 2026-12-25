-- Player-rules plans: a turret for each far silo, special orders (APCs), and depots near the front.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local aiCore = H.load("Scripts/aiCore.lua")
local check = H.check
local function obj(t) t.pos = t.pos or { x = 0, y = 0, z = 0 } return H.handle(t) end
local scrap = 40
GetScrap = function() return scrap end
GetPilot = function() return 10 end

local cache = aiCore.ObjectCache
local function fresh(rules)
    H.now = H.now + 1000
    H.builds, H.commands = {}, {}
    cache.teamCraft, cache.teamBuildings = {}, {}
    aiCore.producer.Queue[2], aiCore.producer.Orders = {}, {}
    local t = aiCore.AddTeam(2, 2)
    local units = aiCore.Units[2]
    t.siloTurrets, t.wantedApcs, t.factoryRecycling, t.factoryRebuildUntil = {}, nil, nil, nil
    t:SetConfig("humanRules", rules)
    local rec = obj { team = 2, odf = units.recycler, class = "recycler", craft = true, deployed = true }
    local fac = obj { team = 2, odf = units.factory, class = "factory", craft = true, deployed = true }
    H.core.recycler[2], H.core.factory[2] = rec, fac
    H.core.constructor[2] = obj { team = 2, odf = units.constructor, class = "constructor", craft = true }
    t.recyclerMgr.handle, t.factoryMgr.handle = rec, fac
    t.scavengers = {}
    for i = 1, 4 do t.scavengers[i] = obj { team = 2, odf = units.scavenger, class = "scavenger", craft = true } end
    t.CountArmy = function() return 5, 0 end
    t.missingDefenders, t.defenderCheckAt = 0, math.huge
    H.core.recycler[1] = obj { team = 1, odf = "avrecy", class = "recycler", craft = true, pos = { x = 0, y = 0, z = 2000 } }
    cache.teamCraft[1] = { H.core.recycler[1] }
    return t, units, rec, fac
end
local function built(odf) for _, b in ipairs(H.builds) do if b.odf == odf or b[2] == odf then return true end end return false end

H.try("a silo gets its turret", function()
    local t, units = fresh(true)
    local near = obj { team = 2, odf = units.silo, class = "scrapsilo", building = true, pos = { x = 0, y = 0, z = 100 } }
    cache.teamBuildings[2] = { near }
    check("not one beside the base", t:SiloWithoutTurret() == nil)
    local far = obj { team = 2, odf = units.silo, class = "scrapsilo", building = true, pos = { x = 0, y = 0, z = 900 } }
    cache.teamBuildings[2] = { near, far }
    check("the far one wants a turret", t:SiloWithoutTurret() == far)
    check("and it is ordered", t:BuildSpecialOrder() and built(units.turret))
    aiCore.producer.Orders = {}
    local turret = obj { team = 2, odf = units.turret, class = "turrettank", craft = true }
    cache.teamCraft[2] = { turret }
    check("no second while it is on its way", not t:BuildSpecialOrder())
    local post = t:GetTurretPost(turret)
    check("it stands on the enemy's side of the silo", post and post.z > 900 and post.z < 1000)
    check("one turret is enough", t:SiloWithoutTurret() == nil)
    turret.alive = false
    check("a lost one is replaced", t:SiloWithoutTurret() == far)
end)

H.try("special orders save up, but not at any price", function()
    local t, units = fresh(true)
    cache.teamBuildings[2] = {}
    check("nothing wanted, nothing held", not t:BuildSpecialOrder())
    t.wantedApcs = 4
    scrap = 0
    H.costs[units.apc] = 5
    check("waits for the scrap", t:BuildSpecialOrder() and not built(units.apc))
    scrap = 40
    check("then builds an APC", t:BuildSpecialOrder() and built(units.apc))
    aiCore.producer.Orders = {}
    t.scavengers = {}
    check("scavengers come first", not t:BuildSpecialOrder())
end)

H.try("other modes", function()
    local t, units = fresh(false)
    cache.teamBuildings[2] = { obj { team = 2, odf = units.silo, class = "scrapsilo", building = true, pos = { x = 0, y = 0, z = 900 } } }
    t.wantedApcs = 4
    check("make no special orders", not t:BuildSpecialOrder())
    check("and keep the turret ring", t:GetTurretPost(obj { team = 2, odf = units.turret, craft = true }) == nil)
end)

H.try("builds beside a far silo", function()
    local t, units = fresh(true)
    t.firstSquadReady, t.buildingList = true, {}
    t.GetBaseCenter = function() return SetVector(0, 0, 0) end
    aiCore.IsAreaFlat = function() return true end
    t.CheckBuildingSpacing = function() return true end
    local rig = H.core.constructor[2]
    local home = SetVector(50, 0, 50)
    local queue = {
        { odf = units.silo, priority = 9, path = SetVector(0, 0, 1500) },
        { odf = units.supply, priority = 12, path = home },
        { odf = units.barracks, priority = 10, path = home },
    }
    for _, job in ipairs(queue) do t.buildingList[job.priority] = { odf = job.odf, path = job.path } end
    check("nothing special at home", t:PickFieldJob(queue, rig, H.now) == nil)
    rig.pos = { x = 0, y = 0, z = 900 }
    check("nor without a silo there", t:PickFieldJob(queue, rig, H.now) == nil)
    cache.teamBuildings[2] = { obj { team = 2, odf = units.silo, class = "scrapsilo", building = true, pos = { x = 0, y = 0, z = 920 } } }
    local price = aiCore.producer.GetOdfCosts
    aiCore.producer.GetOdfCosts = function() return 5 end
    scrap = 1
    check("nor without the scrap", t:PickFieldJob(queue, rig, H.now) == nil)
    scrap = 40
    check("the supply depot goes up there", t:PickFieldJob(queue, rig, H.now) == 2 and queue[2].fieldJob)
    check("and the plan moves with it", t.buildingList[12].path == queue[2].path and queue[2].path ~= home)
    GetPilot = function() return 0 end
    check("the barracks first when pilots run out", t:PickFieldJob(queue, rig, H.now) == 3)
    GetPilot = function() return 10 end
    t:SetConfig("humanRules", false)
    aiCore.producer.GetOdfCosts = price
    check("not in the other modes", t:PickFieldJob(queue, rig, H.now) == nil)
end)

H.finish("aiCore plans")
