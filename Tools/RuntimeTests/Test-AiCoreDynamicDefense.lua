-- aiCore dynamic defense and forward outposts (Config.dynamicDefense /
-- Config.forwardOutposts, off by default; CRSkirmish full mode turns them on).
-- Drives the planners against a stub team so placement decisions are checked
-- without the rest of the base logic.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local source = arg and arg[1] or "Scripts/aiCore.lua"
local aiCore = H.load(source)
local check = H.check

-- aiCore keeps local copies of the engine globals: drive the harness state instead.
local enemyRecycler = H.handle({ team = 1, pos = { x = 1000, y = 0, z = 0 } })
H.core.recycler[1] = enemyRecycler
aiCore.DetectWorldPower = function() return "sPower" end
local function advance(s) H.now = H.now + s end

local function dist2(a, b) local dx, dz = a.x - b.x, a.z - b.z return dx * dx + dz * dz end

-- Stub team: planned buildings are recorded; towers and power are counted from them.
local function StubTeam(threatAt)
    local t = setmetatable({
        teamNum = 2, faction = 1, planned = {},
        Config = { dynamicDefense = true, forwardOutposts = true, forwardOutpostDelay = 0 },
    }, { __index = aiCore.Team })
    t.GetBaseCenter = function() return { x = 0, y = 0, z = 0 } end
    t.GetPrimaryEnemyTeam = function() return 1 end
    t.GetEnemyThreatAtPosition = function(_, pos) return threatAt and threatAt(pos) or 0.0 end
    t.CanQueueBuildingByRules = function() return true end
    t.IsPlanningSiteBanned = function() return false end
    t.GetNearestEnemyProducerDistance = function(_, pos) return math.sqrt(dist2(pos, enemyRecycler.pos)) end
    t.FindOutpostStructureLocation = function(_, anchor, focus, odf, minD)
        return { x = anchor.x + minD, y = 0, z = anchor.z, odf = odf }
    end
    t.AddBuilding = function(self, odf, pos) self.planned[#self.planned + 1] = { odf = odf, pos = pos } return true end
    t.HasBuildingPower = function(self, pos)
        for _, b in ipairs(self.planned) do
            if b.odf == aiCore.Units[1].sPower and dist2(b.pos, pos) < 150 * 150 then return true end
        end
        return false
    end
    t.CountExistingOrPlannedBuildingsNear = function(self, pos, radius, matcher)
        local n = 0
        for _, b in ipairs(self.planned) do
            if dist2(b.pos, pos) <= radius * radius and matcher(b.odf, nil) then n = n + 1 end
        end
        return n
    end
    return t
end

local units = aiCore.Units[1]

H.try("defaults", function()
    local team = aiCore.Team:new(9, 1)
    check("dynamicDefense defaults off", team.Config.dynamicDefense == false)
    check("forwardOutposts defaults off", team.Config.forwardOutposts == false)
end)

H.try("dynamic defense faces the enemy first", function()
    local t = StubTeam()
    t:UpdateDynamicDefense()
    check("first pass plans power", #t.planned == 1 and t.planned[1].odf == units.sPower)
    check("power on the enemy side (+x)", t.planned[1].pos.x > 100)
    advance(31); t:UpdateDynamicDefense()
    check("second pass plans a tower there", #t.planned == 2 and t.planned[2].odf == units.gunTower
        and t.planned[2].pos.x > 100)
    local before = #t.planned
    t:UpdateDynamicDefense()
    check("interval respected", #t.planned == before)
end)

H.try("dynamic defense follows observed threat", function()
    -- Attacks arrive from -z (south); the enemy base is +x.
    local t = StubTeam(function(pos) return (pos.z < -100) and 6.0 or 0.0 end)
    advance(100); t:UpdateDynamicDefense()
    check("threat sector beats the enemy-facing bias", t.planned[1] and t.planned[1].pos.z < -100)
end)

H.try("forward outpost toward the enemy", function()
    local t = StubTeam()
    t.Config.dynamicDefense = false
    advance(100); t:UpdateForwardOutposts()
    local a = t.forwardOutpostAnchors and t.forwardOutpostAnchors[1]
    check("anchor between the bases", a and a.x > 300 and a.x < 500 and math.abs(a.z) < 1)
    check("power first", #t.planned == 1 and t.planned[1].odf == units.sPower)
    for _ = 1, 4 do advance(46); t:UpdateForwardOutposts() end
    local towers, supply = 0, 0
    for _, b in ipairs(t.planned) do
        if b.odf == units.gunTower then towers = towers + 1 end
        if b.odf == units.supply then supply = supply + 1 end
    end
    check("two towers then a supply depot", towers == 2 and supply == 1)
end)

H.try("no forward outpost when bases are close", function()
    local t = StubTeam()
    enemyRecycler.pos = { x = 500, y = 0, z = 0 }
    advance(100); t:UpdateForwardOutposts()
    check("bases 500 m apart: none", #t.planned == 0)
    enemyRecycler.pos = { x = 1000, y = 0, z = 0 }
end)

H.try("hotspot outposts build a repair depot, not a repair kit", function()
    local text = assert(io.open(source, "rb")):read("*a")
    check("outpost repair ODF is the hangar", text:find("local repairOdf = units.hangar", 1, true) ~= nil)
end)

H.finish("aiCore dynamic defense")
