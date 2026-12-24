-- Config.humanRules (Strategy Simulator): every free advantage is off, and scavengers use
-- utility slots. Each check runs the same step without the rule first, so a step that
-- grants nothing in this harness cannot pass by accident.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
-- aiCore localizes these when it loads.
local scrap, pilots = 0, 0
AddScrap = function(_, n) scrap = scrap + n end
AddPilot = function(_, n) pilots = pilots + n end

local aiCore = H.load(arg and arg[1] or "Scripts/aiCore.lua")
local check, handle = H.check, H.handle

math.random = function(a, b) if b then return a elseif a then return 1 end return 0.5 end
package.loaded.DiffUtils.Get = function() return { enemy = 1.0, timer = 1.0 } end
exu.GetDifficulty = function() return 4 end

-- Runs step(team) on a fresh team without and with the rule; returns count() for each.
local nextTeam = 5
local function both(step, count)
    local out = {}
    for i, rules in ipairs({ false, true }) do
        nextTeam = nextTeam + 1
        H.now = H.now + 10000
        H.built, H.healed, scrap, pilots = {}, {}, 0, 0
        local team = aiCore.AddTeam(nextTeam, 2)
        team:SetConfig("humanRules", rules)
        step(team, nextTeam)
        out[i] = count()
    end
    return out[1], out[2]
end
local function gate(label, step, count)
    H.try(label, function()
        local free, ruled = both(step, count)
        check(label .. ": given without the rule (" .. tostring(free) .. ")", free > 0)
        check(label .. ": not given under player rules (" .. tostring(ruled) .. ")", ruled == 0)
    end)
end
local function built() return #H.built end
local function healed()
    local total = 0
    for _, v in pairs(H.healed) do total = total + v end
    return total
end

gate("periodic scrap and pilots", function(t)
    t:SetConfig("resourceBoost", true)
    H.now = H.now + 1000
    t:UpdateResourceBoosting()
end, function() return scrap + pilots end)

gate("mines", function(t)
    t.Config.minefields = { H.vec(0, 0, 0) }
    H.nearestEnemy = handle { team = 1, odf = "avtank", craft = true, pos = { x = 0, y = 0, z = 0 } }
    t:UpdateDynamicMinefields()
    H.nearestEnemy = nil
end, built)

gate("paratroopers", function(t)
    t:SetConfig("enableParatroopers", true)
    t:SetConfig("paratrooperChance", 100)
    t.FindCriticalTarget = function() return handle { team = 1, odf = "avrecy", building = true, x = 0, y = 0, z = 0 } end
    t.paratrooperTimer = 1
    t:UpdateParatroopers()
end, built)

gate("regeneration", function(t, n)
    t:SetConfig("passiveRegen", true)
    H.maxHealth = 100
    t.combatUnits = { handle { team = n, odf = "svtank", craft = true, hp = 10 } }
    t:UpdateRegen()
    H.maxHealth = nil
end, healed)

gate("decoys", function(_, n)
    aiCore.TryDeployDecoy(handle { team = n, odf = "svtank", craft = true }, 8.0)
end, built)

gate("depot repairs", function(t, n)
    local depot = handle { team = n, odf = "sbrepa", building = true, pos = { x = 0, y = 0, z = 0 } }
    H.maxHealth = 100
    H.objects[#H.objects + 1] = handle { team = n, odf = "svtank", craft = true, hp = 10, pos = { x = 5, y = 0, z = 0 } }
    t.depotMgr.depots = { [depot] = { range = 50, amount = 5, type = "repair" } }
    t.depotMgr.updateTimer = 1000
    t.depotMgr:Update()
    H.maxHealth = nil
end, healed)

gate("the Armory attack's scrap", function(t, n)
    local armory = handle { team = n, odf = "svslf", craft = true, deployed = true }
    t.armorySuicideStates = { [armory] = { stage = "detonate", built = 3, geyser = handle { odf = "eggeizr1" } } }
    t:UpdateArmorySuicide()
end, function() return scrap end)

gate("barracks technicians", function(t, n)
    t:SetConfig("autoManage", true)
    t.pilots = {}
    t.barracksRefreshAt = H.now + 1000
    t.cachedBarracks = { handle { team = n, odf = "sbbarr", class = "barracks", building = true } }
    t.techTimer = 1
    t:UpdatePilots()
end, built)

H.try("scavenger slots", function()
    local free = aiCore.AddTeam(14, 2)
    check("scavengers have their own bucket without the rule", free:GetRuleUnitRoleBucket("scavenger", "svscav") == "economy")
    free:SetConfig("humanRules", true)
    check("scavengers use utility slots under player rules", free:GetRuleUnitRoleBucket("scavenger", "svscav") == "utility")
    local h = handle { team = 14, odf = "svscav", class = "scavenger", craft = true }
    check("the same for a living scavenger", free:GetRuleUnitRoleBucketForHandle(h) == "utility")
end)

H.finish("aiCore player rules")
