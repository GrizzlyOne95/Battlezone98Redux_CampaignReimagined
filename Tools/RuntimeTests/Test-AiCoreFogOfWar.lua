-- Fog of war for the Strategy Simulator (humanRules): the AI knows only what its own side has seen.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local aiCore = H.load("Scripts/aiCore.lua")
local check = H.check

local function obj(t) t.pos = t.pos or { x = 0, y = 0, z = 0 } return H.handle(t) end
local cache = aiCore.ObjectCache
local function fresh(rules)
    H.now = H.now + 1000
    cache.teamCraft, cache.teamBuildings = {}, {}
    H.core.recycler[1], H.core.recycler[2] = nil, nil
    local t = aiCore.AddTeam(2, 2)
    t.sightings, t.known, t.lookAt = nil, nil, nil
    t:SetConfig("humanRules", rules)
    return t
end
local function has(list, h) for _, x in ipairs(list) do if x == h then return true end end return false end
local function enemies(t, kind)
    return aiCore.AsViewer(t, function() return aiCore["GetCached" .. kind](1) end)
end

H.try("sight and memory", function()
    local t = fresh(true)
    local eye = obj { team = 2, odf = "svfigh", class = "wingman", craft = true }
    local near = obj { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 150, y = 0, z = 0 } }
    local far = obj { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 900, y = 0, z = 0 } }
    local silo = obj { team = 1, odf = "absilo", class = "scrapsilo", building = true, pos = { x = 0, y = 0, z = 150 } }
    cache.teamCraft[2], cache.teamCraft[1], cache.teamBuildings[1] = { eye }, { near, far }, { silo }
    t:Look()
    check("sees what is near", t:Knows(near) and t:Knows(silo))
    check("not what is far", not t:Knows(far) and t:LastSeen(far) == nil)
    check("the lists agree", has(enemies(t, "TeamCraft"), near) and not has(enemies(t, "TeamCraft"), far))
    check("other code still gets everything", has(aiCore.GetCachedTeamCraft(1), far))
    eye.pos, near.pos = { x = -2000, y = 0, z = 0 }, { x = 400, y = 0, z = 0 }
    H.now = H.now + 5
    t:Look()
    local pos, age = t:LastSeen(near)
    check("remembers where a craft was, not where it is", pos and pos.x == 150 and age == 5)
    H.now = H.now + 60
    t:Look()
    check("and forgets it in time", not t:Knows(near))
    check("but not a building", t:Knows(silo) and has(enemies(t, "Buildings"), silo))
    silo.alive = false
    H.now = H.now + 2
    t:Look()
    check("until it is gone", not t:Knows(silo))
end)

H.try("who the enemy is stays known", function()
    local t = fresh(true)
    local rec = obj { team = 1, odf = "avrecy", class = "recycler", craft = true, pos = { x = 3000, y = 0, z = 0 } }
    H.core.recycler[1] = rec
    cache.teamCraft[2], cache.teamCraft[1] = {}, { rec }
    t:Look()
    check("the enemy Recycler is known", t:Knows(rec))
    check("the enemy team too", aiCore.AsViewer(t, function() return t:GetPrimaryEnemyTeam() end) == 1)
end)

H.try("other modes", function()
    local t = fresh(false)
    local far = obj { team = 1, odf = "avtank", class = "wingman", craft = true, pos = { x = 900, y = 0, z = 0 } }
    cache.teamCraft[2], cache.teamCraft[1] = {}, { far }
    t:Look()
    check("see everything as before", t:Knows(far) and has(enemies(t, "TeamCraft"), far))
end)

H.try("scouting", function()
    local t = fresh(true)
    t.scrapHotspots = { { position = SetVector(500, 0, 0) }, { position = SetVector(0, 0, 700) } }
    local a, b = t:PickScoutPoint(), t:PickScoutPoint()
    check("looks at one field after the other", a and b and (a.x ~= b.x or a.z ~= b.z))
end)

H.finish("aiCore fog of war")
