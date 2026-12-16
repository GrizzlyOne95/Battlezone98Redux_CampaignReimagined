-- The misns5cr "Black Dog base" recipe against the real aiCore (Docs/MISNS5_COOP.md, "Black Dog base").
--
-- Tools/MissionTests/Test-Misns5Coop.lua checks the mission's side with a stand-in aiCore. This test does the other
-- half: it loads the mission's own `-- CR Black Dog base` region (no copy of the recipe here), runs it against
-- Scripts/aiCore.lua on a combat-only team 5, answers ODF reads from the repo's ODF folder, and plays the engine's
-- part for production (a Build or BuildAt order makes the object, which goes back through the mission's AddObject
-- routing). What it cannot show is listed in the mission doc's live-test checklist: real pathing, deploying on a
-- geyser, team 5 scrap, squad behaviour in a fight.
local H = dofile("Tools/RuntimeTests/AiCoreTestHarness.lua")
local source = arg and arg[1] or "Scripts/aiCore.lua"
local missionSource = arg and arg[2] or "Scripts/misns5cr.lua"
local check = H.check

-- ODF reads from the real files (first occurrence of a key wins). A stock ODF the repo does not carry reads as defaults.
local odfCache = {}
local function readOdf(name)
    name = string.lower(tostring(name or ""))
    if odfCache[name] ~= nil then return odfCache[name] end
    local file = io.open("ODF/" .. name .. ".odf", "rb")
    if not file then
        odfCache[name] = false
        return false
    end
    local sections, section = {}, nil
    for line in file:read("*a"):gmatch("[^\r\n]+") do
        line = line:gsub("//.*$", "")
        local header = line:match("^%s*%[([^%]]+)%]")
        if header then
            section = {}
            sections[string.lower(header)] = sections[string.lower(header)] or section
            section = sections[string.lower(header)]
        elseif section then
            local key, value = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
            if key and section[string.lower(key)] == nil then
                section[string.lower(key)] = (value:gsub('^"(.*)"$', "%1"))
            end
        end
    end
    file:close()
    odfCache[name] = sections
    return sections
end
local function odfValue(handle, section, key)
    local odf = handle and readOdf(handle.odf)
    local values = odf and odf[string.lower(tostring(section))]
    return values and values[string.lower(tostring(key))]
end
OpenODF = function(odf) return { odf = string.lower(tostring(odf)) } end
GetODFString = function(handle, section, key, default)
    local value = odfValue(handle, section, key)
    if value == nil then return default, false end
    return value, true
end
local function odfNumber(handle, section, key, default)
    local value = tonumber(odfValue(handle, section, key))
    if value == nil then return default, false end
    return value, true
end
GetODFInt, GetODFFloat = odfNumber, odfNumber
local function odfClass(odf)
    local sections = readOdf(odf)
    return sections and sections.gameobjectclass and sections.gameobjectclass.classlabel or "wingman"
end

-- The map: the two geysers and the three building spots of Missions/misns5cr.bzn, and the recycler's entry path.
local POINTS = {
    spawn7 = { x = 3161, y = 5, z = 100191 },
    cr_bd_power = { x = 3200, y = 5, z = 100205 },
    cr_bd_tower1 = { x = 3150, y = 5, z = 100075 },
    cr_bd_tower2 = { x = 3130, y = 5, z = 100165 },
}
local harnessPosition, harnessDistance = GetPosition, GetDistance
GetPathPointCount = function(name) return POINTS[name] and 1 or 0 end
GetPosition = function(ref, point)
    if type(ref) == "string" then
        local p = POINTS[ref]
        return p and H.vec(p.x, p.y, p.z) or nil
    end
    return harnessPosition(ref, point)
end
GetDistance = function(a, b)
    if type(a) == "string" then a = POINTS[a] end
    if type(b) == "string" then b = POINTS[b] end
    return harnessDistance(a, b)
end
GetTerrainHeight = function() return 5 end
GetTerrainHeightAndNormal = function() return 5, { x = 0, y = 1, z = 0 } end
SetTeamNum = function(h, team) h.team = team end
IsSelected = function() return false end
-- Team resources: the starter scrap and aiCore's own resource boost are the only income here (no scavenging), and
-- every Build order pays its ODF cost, so the test also shows the queue waits for scrap instead of overdrawing.
local scrap, pilots, overdraft = {}, {}, 0
GetScrap = function(team) return scrap[team] or 0 end
GetMaxScrap = function() return 40 end
GetPilot = function(team) return pilots[team] or 0 end
AddScrap = function(team, amount) scrap[team] = math.min(GetMaxScrap(team), (scrap[team] or 0) + amount) end
AddPilot = function(team, amount) pilots[team] = (pilots[team] or 0) + amount end
package.preload.DiffUtils = function()
    return {
        Get = function() return { enemy = 1.0, timer = 1.0 } end,
        ScaleTimer = function(value) return value end,
        ApplyAiCoreDifficulty = function() return {} end,
    }
end

local aiCore = H.load(source)
math.randomseed(5)

local ENEMY = 5
local labels = {}
GetHandle = function(label) return labels[label] end
local gotos = {}
Goto = function(h, target)
    gotos[#gotos + 1] = { handle = h, target = target }
    h.command, h.target = AiCommand.GO, target
end

local function spawn(odf, team, pos, fields)
    fields = fields or {}
    fields.odf, fields.team = odf, team
    fields.class = fields.class or odfClass(odf)
    fields.building = string.sub(odf, 1, 2) == "bb"
    fields.craft = not fields.building and fields.class ~= "geyser"
    fields.pos = { x = pos.x, y = pos.y or 5, z = pos.z }
    return H.addObject(fields)
end

labels.eggeizr15_geyser = spawn("eggeizr1", 0, { x = 3190, z = 100157 }, { class = "geyser" })
labels.cr_bd_geyser = spawn("eggeizr1", 0, { x = 3140, z = 100225 }, { class = "geyser" })
local humanRecycler = spawn("avrecy", 1, { x = 1700, z = 100100 }, { class = "recycler", deployed = true })
local player = spawn("avtank", 1, { x = 1760, z = 100131 })
H.playerHandle, H.isPlayer[player] = player, true
H.core.recycler[1] = humanRecycler

-- The mission's Black Dog base region, loaded as the mission compiles it: same code, its upvalues supplied here.
local missionText = assert(io.open(missionSource, "rb")):read("*a"):gsub("\r\n", "\n")
local region = missionText:match("\n(%-%- CR Black Dog base >>\n%-%- A small Black Dog base.-\n%-%- CR Black Dog base <<)\n")
assert(region, "misns5cr.lua has no Black Dog base region")
local M = {}
local humanDistance = 1500
local runtime = {
    PLAYERS = {},
    SAFE_RADIUS = 460,
    PathExists = function(name) return POINTS[name] ~= nil end,
    WrapDistance = function() return function() return humanDistance end end,
}
local route
local chunk = assert(loadstring([[
local BD, M, campaignRuntime, aiCore, COMBAT_TEAM, env = ...
local combatReady = true
local function Valid(h) return h ~= nil and h ~= 0 and IsValid(h) end
local function Command(command, h, target) if Valid(h) and Valid(target) then command(h, target) end end
local GetTeamNum, BuildObject, SetPilot, AddScrap = env.GetTeamNum, env.BuildObject, env.SetPilot, env.AddScrap
]] .. region .. "\nreturn BD", "=misns5cr Black Dog base"))
local BD = chunk({}, M, runtime, aiCore, ENEMY, {
    -- The CCA runtime's shadows: the script says team 2, the engine has team 5.
    GetTeamNum = function(h)
        local team = GetTeamNum(h)
        return team == ENEMY and 2 or team
    end,
    BuildObject = function(odf, team, where)
        local h = spawn(odf, team == 2 and ENEMY or team, POINTS[where] or harnessPosition(where))
        if odfClass(odf) == "constructionrig" then H.core.constructor[ENEMY] = h end
        route(h)
        return h
    end,
    SetPilot = function(team, count) pilots[team == 2 and ENEMY or team] = count end,
    AddScrap = function(team, amount) AddScrap(team == 2 and ENEMY or team, amount) end,
})

-- The mission's AddObject routing: the base brain claims the object, or it stays combat-only.
route = function(h)
    if not BD.Claim(h) then
        aiCore.TrackWorldObject(h)
        if GetTeamNum(h) == ENEMY then aiCore.AddCombatObject(h) end
        return false
    end
    return true
end

-- The engine's part: orders from the producers and the constructor become objects.
local made = {}          -- odf -> count, by producer class
local madeBy = {}        -- "recycler:bvscav" -> count
local order = {}         -- "bvscav", "bvmuf", ... in build order
local seenBuilds, seenBuildAts = 0, 0
local function produce()
    -- What aiCore saw when it placed this tick's orders: two producers may each order something affordable at once.
    local available = scrap[ENEMY] or 0
    while seenBuilds < #H.builds do
        seenBuilds = seenBuilds + 1
        local job = H.builds[seenBuilds]
        local builder = job.builder
        local key = builder.class .. ":" .. job.odf
        madeBy[key] = (madeBy[key] or 0) + 1
        made[job.odf] = (made[job.odf] or 0) + 1
        order[#order + 1] = job.odf
        local cost = GetODFInt({ odf = job.odf }, "GameObjectClass", "scrapCost", 0)
        scrap[ENEMY] = (scrap[ENEMY] or 0) - cost
        overdraft = math.max(overdraft, cost - available)
        local at = harnessPosition(builder)
        local h = spawn(job.odf, builder.team, { x = at.x + 20 + made[job.odf] * 6, y = at.y, z = at.z + 20 })
        if h.class == "factory" then H.core.factory[ENEMY] = h end
        route(h)
    end
    while seenBuildAts < #H.buildAts do
        seenBuildAts = seenBuildAts + 1
        local job = H.buildAts[seenBuildAts]
        local key = job.builder.class .. ":" .. job.odf
        madeBy[key] = (madeBy[key] or 0) + 1
        made[job.odf] = (made[job.odf] or 0) + 1
        order[#order + 1] = job.odf
        local cost = GetODFInt({ odf = job.odf }, "GameObjectClass", "scrapCost", 0)
        scrap[ENEMY] = (scrap[ENEMY] or 0) - cost
        overdraft = math.max(overdraft, cost - available)
        local at = harnessPosition(job.where)
        route(spawn(job.odf, job.builder.team, at))
    end
end
-- Units told to go somewhere arrive; a producer told to go to a geyser deploys on it.
local function move()
    for _, h in ipairs(H.objects) do
        if h.valid ~= false and h.craft then
            local last
            for i = #H.commands, 1, -1 do
                if H.commands[i].handle == h then last = H.commands[i]; break end
            end
            if h.class == "constructionrig" and last and last.command == AiCommand.GO and last.position then
                local p = last.position
                h.pos = { x = p.x, y = p.y, z = p.z }
                h.command = AiCommand.NONE
            end
            if (h.class == "recycler" or h.class == "factory") and h.team == ENEMY and not h.deployed
                and h.command == AiCommand.GO and h.target and h.target.class == "geyser" then
                h.goingSince = h.goingSince or H.now
                if H.now - h.goingSince >= 20 then
                    local p = h.target.pos
                    h.pos = { x = p.x, y = p.y, z = p.z }
                    h.deployed, h.command = true, AiCommand.NONE
                end
            end
        end
    end
end
local function run(seconds, each)
    local stop = H.now + seconds
    while H.now < stop do
        H.now = H.now + 0.5
        aiCore.UpdateCombatOnly()
        BD.Update()
        produce()
        move()
        if each then each() end
    end
end
local function errors()
    local list = {}
    for key in pairs(aiCore.UpdateErrors or {}) do list[#list + 1] = key end
    table.sort(list)
    return table.concat(list, "; ")
end
local function count(list)
    local n = 0
    for _ in pairs(list) do n = n + 1 end
    return n
end
local function inList(list, h)
    for _, v in ipairs(list or {}) do
        if v == h then return true end
    end
    return false
end

-- The mission's combat-only start, then the stock strike: the recycler and its two guard tanks at spawn7.
H.now = 100
scrap[ENEMY], pilots[ENEMY] = 0, 0
aiCore.EnableCombatOnly(ENEMY, aiCore.Factions.CCA)
aiCore.BootstrapCombatOnly(ENEMY)
local team = aiCore.ActiveTeams[ENEMY]
run(5)
check("combat-only team: no base brain before the recycler exists",
    team.combatOnly == true and team.Config.manageBase == false and M.cr_base == nil and #H.builds == 0)

local recycler = spawn("bvrecy", ENEMY, POINTS.spawn7)
H.core.recycler[ENEMY] = recycler
M.killme = recycler
route(recycler)
local guards = {
    spawn("bvtank", ENEMY, { x = 3170, z = 100200 }),
    spawn("bvtank", ENEMY, { x = 3150, z = 100180 }),
}
for _, guard in ipairs(guards) do route(guard) end

H.try("set-up", function()
    run(0.5)
    check("the base is set up once the recycler exists", M.cr_base == 1)
    local wrong = {}
    for key, value in pairs(BD.plan.config) do
        if team.Config[key] ~= value then wrong[#wrong + 1] = key end
    end
    check("every config key of the plan is one aiCore knows and took (" .. table.concat(wrong, ",") .. ")", #wrong == 0)
    check("the team stays combat-only (ticked by UpdateCombatOnly) with special combat on",
        team.combatOnly == true and team.Config.manageSpecialCombat == true)
    check("the team is Black Dog for aiCore", team.faction == aiCore.Factions.BDOG)
    check("the plan is locked: the strategy rotation cannot replace it", team.strategyLocked == true)
    local odfs = {}
    for priority = 1, 5 do
        local slot = team.recyclerBuildList[priority]
        odfs[#odfs + 1] = slot and (slot.odf .. "/" .. tostring(slot.producer)) or "?"
    end
    check("recycler slots, in order (" .. table.concat(odfs, " ") .. ")",
        table.concat(odfs, " ") == "bvscav/recycler bvscav/recycler bvmuf/recycler bvturr/recycler bvturr/recycler"
        and count(team.recyclerBuildList) == 5)
    check("factory slots", count(team.factoryBuildList) == 2
        and team.factoryBuildList[1].odf == "bvtank" and team.factoryBuildList[2].odf == "bvrckt")
    check("no slot is filled by a unit the script placed (the guard tanks stay the script's)",
        team.factoryBuildList[1].handle == nil and team.recyclerBuildList[4].handle == nil)
    check("three buildings planned: power, then two towers inside its range",
        count(team.buildingList) == 3 and team.buildingList[1].odf == "bbspow"
        and team.buildingList[2].odf == "bbtowe" and team.buildingList[3].odf == "bbtowe"
        and team.buildingList[1].path == "cr_bd_power" and team.buildingList[2].path == "cr_bd_tower1"
        and team.buildingList[3].path == "cr_bd_tower2")
    check("the recycler is sent to its geyser", gotos[1] and gotos[1].handle == recycler
        and gotos[1].target == labels.eggeizr15_geyser)
    check("pilots for the producers", pilots[ENEMY] == BD.plan.pilots)
    check("the constructor arrives at the recycler's entry and belongs to the base",
        M.cr_base_cnst ~= nil and M.cr_base_cnst.odf == "bvcnst" and team.constructorMgr.handle == M.cr_base_cnst
        and harnessDistance(M.cr_base_cnst, POINTS.spawn7) < 1)
    check("the recycler and the guard tanks stay combat-only",
        team.specialTrackedSet[recycler] and team.specialTrackedSet[guards[1]] and team.specialTrackedSet[guards[2]]
        and not inList(team.pool, guards[1]) and not inList(team.pool, guards[2]))
    check("nothing is ordered before the recycler deploys", #H.builds == 0 and (scrap[ENEMY] or 0) == 0)
end)

H.try("a tower needs the planned power plant", function()
    local probe = aiCore.Team:new(9, aiCore.Factions.BDOG)
    local ok, reason = probe:AddBuilding("bbtowe", "cr_bd_tower1", 1)
    check("without power in the plan aiCore refuses the tower (" .. tostring(reason) .. ")",
        ok == false and reason == "power")
    check("with the power plant planned first it takes both towers",
        probe:AddBuilding("bbspow", "cr_bd_power", 1) and probe:AddBuilding("bbtowe", "cr_bd_tower1", 2)
        and probe:AddBuilding("bbtowe", "cr_bd_tower2", 3))
    check("the towers sit inside the power plant's range", harnessDistance(POINTS.cr_bd_tower1, POINTS.cr_bd_power) < 200
        and harnessDistance(POINTS.cr_bd_tower2, POINTS.cr_bd_power) < 200)
end)

H.try("the base builds itself", function()
    run(30)
    check("the recycler deployed on its geyser and the starter scrap came once",
        recycler.deployed == true and M.cr_base == 2 and harnessDistance(recycler, labels.eggeizr15_geyser) < 1)
    run(600)
    check("no aiCore error while the base ran (" .. errors() .. ")", errors() == "")
    check("the recycler built two scavengers, one factory and two turrets (" .. table.concat(order, " ") .. ")",
        madeBy["recycler:bvscav"] == 2 and madeBy["recycler:bvmuf"] == 1 and madeBy["recycler:bvturr"] == 2)
    local strays = {}
    for key in pairs(madeBy) do
        if not ({ ["recycler:bvscav"] = 1, ["recycler:bvmuf"] = 1, ["recycler:bvturr"] = 1, ["factory:bvtank"] = 1,
                ["factory:bvrckt"] = 1, ["constructionrig:bbspow"] = 1, ["constructionrig:bbtowe"] = 1 })[key] then
            strays[#strays + 1] = key
        end
    end
    check("nothing else was ordered: no constructor, scout, armory or second factory from aiCore's own tables ("
        .. table.concat(strays, ",") .. ")", #strays == 0)
    local recyclerOrder = {}
    for _, job in ipairs(H.builds) do
        if job.builder == recycler then recyclerOrder[#recyclerOrder + 1] = job.odf end
    end
    check("the recycler works through its slots in order",
        table.concat(recyclerOrder, " ") == "bvscav bvscav bvmuf bvturr bvturr")
    check("the queue waits for scrap instead of overdrawing it", overdraft <= 0)
    local factory = H.core.factory[ENEMY]
    check("the factory was sent to the second geyser and deployed there",
        factory ~= nil and factory.deployed == true and harnessDistance(factory, labels.cr_bd_geyser) < 1)
    check("the factory built one tank and one rocket tank",
        madeBy["factory:bvtank"] == 1 and madeBy["factory:bvrckt"] == 1)
    check("the constructor raised the power plant, then both towers",
        madeBy["constructionrig:bbspow"] == 1 and madeBy["constructionrig:bbtowe"] == 2)
    local powerAt, towerAt
    for i, odf in ipairs(order) do
        if odf == "bbspow" then powerAt = powerAt or i end
        if odf == "bbtowe" then towerAt = towerAt or i end
    end
    check("power before the first tower", powerAt and towerAt and powerAt < towerAt)
    local spots = {}
    for _, job in ipairs(H.buildAts) do
        local at = harnessPosition(job.where)
        spots[#spots + 1] = string.format("%s@%d,%d", job.odf, at.x, at.z)
    end
    check("on the three map spots (" .. table.concat(spots, " ") .. ")",
        table.concat(spots, " ") == "bbspow@3200,100205 bbtowe@3150,100075 bbtowe@3130,100165")
    local tank
    for _, h in ipairs(H.objects) do
        if h.odf == "bvtank" and h ~= guards[1] and h ~= guards[2] then tank = h end
    end
    check("the factory's tank is the base's to command, the guard tanks are not",
        tank ~= nil and team.trackedSet[tank] == true and not team.specialTrackedSet[tank]
        and not team.trackedSet[guards[1]])
    local guardOrders, tankOrders = 0, 0
    for _, command in ipairs(H.commands) do
        if command.handle == guards[1] or command.handle == guards[2] then guardOrders = guardOrders + 1 end
        if command.handle == tank then tankOrders = tankOrders + 1 end
    end
    check("the base brain orders its own tank about and leaves the guard tanks' orders to the script",
        tankOrders > 0 and guardOrders == 0 and inList(team.pool, tank))
    check("every slot is filled, so production stops", (function()
        for _, slot in pairs(team.recyclerBuildList) do if not IsValid(slot.handle) then return false end end
        for _, slot in pairs(team.factoryBuildList) do if not IsValid(slot.handle) then return false end end
        return true
    end)())
    local before = #H.builds + #H.buildAts
    run(300)
    check("a full base orders nothing more", #H.builds + #H.buildAts == before)
end)

-- Seen live: for a moment after a load the deployed recycler and factory read as undeployed. An order to a geyser then
-- packs them up and sends them to another one, away from the base.
H.try("a load does not move the producers", function()
    local factory = H.core.factory[ENEMY]
    local function producerOrders()
        local n = 0
        for _, command in ipairs(H.commands) do
            if command.handle == recycler or command.handle == factory then n = n + 1 end
        end
        return n
    end
    local before = producerOrders()
    recycler.deployed, factory.deployed = false, false
    aiCore._postLoadPending = true -- what Load leaves for the first update (Save would copy this harness's handles)
    run(5)
    check("no order while the engine still reports them undeployed", producerOrders() == before)
    recycler.deployed, factory.deployed = true, true
    run(60)
    check("and none once they read as deployed again", producerOrders() == before)
    recycler.deployed = false
    run(40)
    check("a recycler that stays undeployed is still sent to a geyser", producerOrders() > before)
    -- Arrived by the script's Goto, still unfolding: the order is done but it does not read as deployed yet.
    recycler.command, recycler.target = AiCommand.GO, nil
    run(30) -- past the grace and the throttle of the order above
    recycler.command = AiCommand.NONE
    before = producerOrders()
    run(8)
    check("no second order while a recycler unfolds after the script's Goto", producerOrders() == before)
    recycler.deployed, recycler.command = true, AiCommand.NONE
    check("no aiCore error after the load (" .. errors() .. ")", errors() == "")
end)

H.try("losses are replaced", function()
    local tank = team.factoryBuildList[1].handle
    tank.valid, tank.alive = false, false
    run(240)
    check("a lost factory tank is built again", madeBy["factory:bvtank"] == 2
        and IsValid(team.factoryBuildList[1].handle))
    local constructor = M.cr_base_cnst
    constructor.valid, constructor.alive = false, false
    H.core.constructor[ENEMY] = nil
    run(BD.plan.constructorDelay - 20)
    check("a lost constructor is not replaced at once", M.cr_base_cnst == nil and M.cr_base_cnst_n == 1)
    run(40)
    check("it is replaced after the delay, by the script", M.cr_base_cnst ~= nil and M.cr_base_cnst_n == 2
        and team.constructorMgr.handle == M.cr_base_cnst and (madeBy["recycler:bvcnst"] or 0) == 0)
    check("no aiCore error (" .. errors() .. ")", errors() == "")
end)

H.try("save and load", function()
    local data = aiCore.Save()
    local lists = { count(team.recyclerBuildList), count(team.factoryBuildList), count(team.buildingList) }
    aiCore.ActiveTeams = {}
    aiCore.Load(data)
    team = aiCore.ActiveTeams[ENEMY]
    check("the team comes back combat-only with the base brain on",
        team ~= nil and team.combatOnly == true and team.Config.manageBase == true
        and team.Config.manageFactories == true and team.Config.manageConstructor == true
        and team.Config.autoManage == true and team.Config.autoBuild == false)
    check("as Black Dog, with the plan still locked",
        team.faction == aiCore.Factions.BDOG and team.strategyLocked == true)
    check("with the same slots and building plans", count(team.recyclerBuildList) == lists[1]
        and count(team.factoryBuildList) == lists[2] and count(team.buildingList) == lists[3]
        and team.recyclerBuildList[3].odf == "bvmuf" and team.buildingList[1].odf == "bbspow")
    local before = #H.builds + #H.buildAts
    run(120)
    check("and a loaded full base orders nothing new (" .. errors() .. ")",
        #H.builds + #H.buildAts == before and errors() == "")
end)

H.try("final phase", function()
    local taken = BD.Final("crns5.aip")
    check("the base brain takes the final phase", taken == true and M.cr_base_final == true)
    check("the first plan is kept and the escalation added behind it",
        count(team.recyclerBuildList) == 10 and count(team.factoryBuildList) == 5
        and team.recyclerBuildList[1].odf == "bvscav" and team.recyclerBuildList[10].odf == "bvraz"
        and team.factoryBuildList[5].odf == "bvrckt")
    check("asking twice adds nothing", BD.Final("crns5.aip") == false and count(team.recyclerBuildList) == 10)
    run(900)
    check("three more turrets and two razors from the recycler (" .. errors() .. ")",
        madeBy["recycler:bvturr"] == 5 and madeBy["recycler:bvraz"] == 2 and errors() == "")
    check("two more tanks and one more rocket tank from the factory",
        madeBy["factory:bvtank"] == 4 and madeBy["factory:bvrckt"] == 2)
    check("still one factory, and aiCore never asked the recycler for a constructor",
        madeBy["recycler:bvmuf"] == 1 and madeBy["recycler:bvcnst"] == nil and madeBy["recycler:avcnst"] == nil)
end)

H.try("release", function()
    BD.Release(team)
    check("released: the base brain is off and the team is plain combat-only again",
        M.cr_base == -1 and team.Config.manageBase == false and team.Config.manageFactories == false
        and team.Config.manageConstructor == false and team.Config.autoManage == false
        and team.Config.resourceBoost == false and team.combatOnly == true)
    local before = #H.builds + #H.buildAts
    local tank = team.factoryBuildList[1].handle
    if tank then tank.valid, tank.alive = false, false end
    scrap[ENEMY] = 40
    run(120)
    check("and orders nothing, even with a slot empty (" .. errors() .. ")",
        #H.builds + #H.buildAts == before and errors() == "")
end)

H.finish("aiCore misns5 Black Dog base")
