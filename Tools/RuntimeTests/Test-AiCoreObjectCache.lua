-- The aiCore object cache is incremental: AddObject/DeleteObject feed it, and the world is only
-- fully scanned on Load.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local source = arg and arg[1] or "Scripts/aiCore.lua"
local aiCore = H.load(source)
local check, handle = H.check, H.handle

local function contains(list, h)
    for _, v in ipairs(list) do if v == h then return true end end
    return false
end

H.try("tracking", function()
    aiCore.ResetObjectCacheTracking()
    local tank = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    local tank2 = handle { team = 2, odf = "svfigh", class = "wingman", craft = true }
    local tower = handle { team = 2, odf = "sbtowe", class = "turret", building = true }
    local pilot = handle { team = 2, odf = "sspilo", class = "person", person = true }
    local scrap = handle { team = 0, odf = "npscr1", class = "scrap", building = true }
    for _, h in ipairs({ tank, tank2, tower, pilot, scrap }) do aiCore.TrackWorldObject(h) end
    check("craft, buildings, persons and scrap land in their own lists",
        contains(aiCore.GetCachedTeamCraft(2), tank) and contains(aiCore.GetCachedBuildings(2), tower)
        and contains(aiCore.GetCachedPilotPersons(), pilot) and contains(aiCore.GetCachedScrapObjects(), scrap)
        and not contains(aiCore.GetCachedTeamCraft(2), tower))
    check("scrap, a building to the engine, is not listed as one", not contains(aiCore.GetCachedBuildings(), scrap))
    check("the most recently tracked craft comes first", aiCore.GetCachedTeamCraft(2)[1] == tank2)
    local targets = aiCore.GetCachedTeamTargets(2)
    check("team targets are the team's craft plus buildings", #targets == 3 and contains(targets, tower))
    aiCore.UntrackWorldObject(tank)
    check("untracking removes the handle from every list and from the target list",
        not contains(aiCore.GetCachedTeamCraft(2), tank) and not contains(aiCore.GetCachedTeamTargets(2), tank))
end)

H.try("late map scrap", function()
    H.objects = {}
    aiCore.ResetObjectCacheTracking()
    H.now = H.now + 100
    aiCore.RefreshObjectCache(true)
    local scrap = H.addObject { team = 0, odf = "npscr1", class = "scrap", building = true }
    H.now = H.now + 9
    aiCore.RefreshObjectCache(false)
    check("scrap the engine lists only after the start is found", contains(aiCore.GetCachedScrapObjects(), scrap))
    for _ = 1, 3 do H.now = H.now + 9; aiCore.RefreshObjectCache(false) end
    local real, scans = AllObjects, 0
    AllObjects = function() scans = scans + 1 return real() end
    H.now = H.now + 9
    aiCore.RefreshObjectCache(false)
    AllObjects = real
    check("the world is not scanned for good", scans == 0 and aiCore.ObjectCache.rescans == 0)
    H.objects = {}
end)

H.try("independence not set yet", function()
    H.objects = {}
    aiCore.ResetObjectCacheTracking()
    local real, value, added = GetIndependence, {}, {}
    GetIndependence = function(h) return value[h] or 1 end
    local realMass = aiCore.ApplyDynamicMass
    aiCore.ApplyDynamicMass = function(h) added[h] = (added[h] or 0) + 1 end
    local new = H.addObject { team = 2, odf = "svmuf", class = "factory", craft = true }
    local locked = H.addObject { team = 2, odf = "svtank", class = "wingman", craft = true }
    value[new], value[locked] = 0, 0
    aiCore.AddObject(new)
    aiCore.AddObject(locked)
    check("a unit that reads as locked is not registered yet", not added[new] and not added[locked])
    value[new] = 3
    H.now = H.now + 0.05
    aiCore.ProcessPendingAdds()
    aiCore.ProcessPendingAdds()
    check("it is registered once its independence is set", added[new] == 1 and not added[locked])
    H.now = H.now + 2
    aiCore.ProcessPendingAdds()
    check("a unit a script locked stays out", not added[locked] and next(aiCore.PendingAdds) == nil)
    aiCore.AddObject(locked)
    check("and is not looked at every update again", next(aiCore.PendingAdds) == nil)
    local saved = aiCore.Save()
    H.now = H.now + 5
    aiCore.ProcessPendingAdds()
    check("however long it stays locked", not added[locked])
    value[locked] = 1
    aiCore.ProcessPendingAdds()
    check("the next look is not due yet", not added[locked])
    H.now = H.now + 5
    aiCore.ProcessPendingAdds()
    aiCore.ProcessPendingAdds()
    check("it is registered once when the script releases it", added[locked] == 1 and next(aiCore.LockedUnits) == nil)
    local teams = aiCore.ActiveTeams
    check("a save lists it", #saved.lockedUnits == 1)
    saved.lockedUnits[1] = locked -- the mock's handles are tables, which the save copies
    aiCore.Load(saved)
    aiCore.ProcessPendingAdds()
    check("also when it was saved while locked", added[locked] == 2 and next(aiCore.LockedUnits) == nil)
    aiCore.ActiveTeams = teams
    GetIndependence, aiCore.ApplyDynamicMass = real, realMass
    H.objects = {}
end)

H.try("revalidation", function()
    aiCore.ResetObjectCacheTracking()
    local a = handle { team = 2, odf = "svtank", class = "wingman", craft = true }
    local b = handle { team = 2, odf = "svfigh", class = "wingman", craft = true }
    aiCore.TrackWorldObject(a); aiCore.TrackWorldObject(b)
    local listBefore = aiCore.GetCachedTeamCraft(2)
    a.team = 5
    b.alive = false
    H.now = H.now + 2.0
    aiCore.RefreshObjectCache(false)
    check("a craft that changed team moves to the new team's list",
        contains(aiCore.GetCachedTeamCraft(5), a) and not contains(aiCore.GetCachedTeamCraft(2), a))
    check("a dead craft leaves the lists but is still tracked until DeleteObject",
        not contains(aiCore.GetCachedTeamCraft(2), b) and aiCore.ObjectCache.handleSet[b] == true)
    check("revalidation edits lists in place (no rebuild)", aiCore.GetCachedTeamCraft(2) == listBefore)
    b.valid = false
    H.now = H.now + 2.0
    aiCore.RefreshObjectCache(false)
    check("a handle the engine no longer knows is dropped", aiCore.ObjectCache.handleSet[b] == nil)
end)

H.try("no world scans", function()
    H.allObjectsCalls = 0
    aiCore.ResetObjectCacheTracking()
    local h = H.addObject { team = 2, odf = "svtank", class = "wingman", craft = true }
    aiCore.AddObject(h)
    for _ = 1, 60 do
        H.now = H.now + 1.0
        aiCore.RefreshObjectCache(false)
        aiCore.GetCachedTeamCraft(2)
        aiCore.GetCachedTeamTargets(2)
    end
    check("AddObject feeds the cache; refreshes scan the world only three times after a reset", H.allObjectsCalls == 3
        and contains(aiCore.GetCachedTeamCraft(2), h))
    aiCore.DeleteObject(h)
    check("DeleteObject removes the handle", not contains(aiCore.GetCachedTeamCraft(2), h))
    H.allObjectsCalls = 0
    aiCore.Load({ teams = {}, producer = {} })
    -- Load() runs before the engine attaches AI processes, so it must not touch live objects.
    check("Load itself does not scan the world", H.allObjectsCalls == 0)
    aiCore.Update()
    check("the first Update after Load is the one place that rebuilds from the world", H.allObjectsCalls == 1)
    aiCore.Update()
    check("the post-load rebuild runs once", H.allObjectsCalls == 1)
    H.objects = {}
end)

-- The EXU callback multiplexer is registered once; modules that chain onto it later (CRReactive
-- style) must neither be overwritten nor recurse forever.
H.try("exu mux", function()
    local calls = 0
    aiCore.RegisterExuCallback("BulletInit", function() calls = calls + 1 end)
    local wrapper = exu.BulletInit
    check("registering installs the multiplexer on exu", type(wrapper) == "function")
    local previous = exu.BulletInit
    local chainedCalls = 0
    exu.BulletInit = function(...)
        chainedCalls = chainedCalls + 1
        return previous(...)
    end
    local chained = exu.BulletInit
    aiCore.RegisterExuCallback("BulletInit", function() end)   -- a later registration must not re-arm
    for _ = 1, 5 do
        H.now = H.now + 1.5
        aiCore.Update()
    end
    check("later modules' chain stays in place (no per-second re-arm)", exu.BulletInit == chained)
    local ok = pcall(exu.BulletInit, "odf", nil, nil, nil)
    check("the chained callback reaches our handler exactly once", ok and calls == 1 and chainedCalls == 1)
    -- Explicit re-arm adopts the chain as `external`; the re-entry guard stops the recursion.
    aiCore.EnsureExuCallbackMultiplexer()
    calls, chainedCalls = 0, 0
    local ok2 = pcall(exu.BulletInit, "odf", nil, nil, nil)
    check("re-adopting a chained callback does not recurse", ok2 and calls == 1)
end)

H.finish("aiCore object-cache")
