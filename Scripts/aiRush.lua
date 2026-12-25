-- aiRush: the APC rush and the defence against one (issue 915). Strategy Simulator teams only.
-- A rush gathers four APCs, waits for the player to be elsewhere, drives them in together and attacks:
-- the engine's APC unloads its soldiers itself once it is within 75 m of the target it was told to attack.
-- All state is in team.rushState (numbers, handles, plain tables), so aiCore saves it.
local aiCore = require("aiCore")
local AiCommand = aiCore.AiCommand
local M = {}

M.PERIOD = 0.5
M.APCS, M.APCS_LATE = 4, 3       -- a full rush, and what goes when the deadline passes
M.GATHER_TIME = 180.0            -- s to get them together
M.HOLD_TIME = 240.0              -- s a complete convoy waits for its moment
M.DRIVE_TIME = 240.0
M.REST = 120.0                   -- s between rushes
M.RETRY = 20.0                   -- s after turning back before the next try
M.DROP_TIME = 30.0               -- s the APCs get to unload before they are handed back
M.GATHER_BACK, M.GATHER_RADIUS = 70.0, 45.0
M.STAGE, M.STAGE_STOP = 200.0, 180.0 -- stragglers are waited for here, this far from the target
M.STRAGGLE = 10.0
M.PLAYER_CLEAR = 250.0           -- never drop, or drive, this near the player's tank
M.PLAYER_SEEN = 10.0             -- s: a sighting this new turns the convoy back
M.ARMY_SIZE, M.ARMY_SPREAD, M.ARMY_FRESH = 3, 120.0, 20.0
M.BATTLE_AWAY = 400.0

M.DEF_COUNT = 3                  -- enemy persons that call for a defence
M.DEF_NEAR, M.DEF_KEEP = 150.0, 200.0
M.DEF_UNITS = 4

local function Alive(h) return h ~= nil and IsValid(h) and IsAlive(h) end
local function Log(team, text) print("[aiRush] team " .. team.teamNum .. " " .. text) end
local function Class(h) return string.lower((string.gsub(tostring(GetClassLabel(h) or ""), "%z.*", ""))) end
local function Dist(a, b) -- horizontal, between positions
    local dx, dz = a.x - b.x, a.z - b.z
    return math.sqrt(dx * dx + dz * dz)
end
local function At(x, z) return SetVector(x, GetTerrainHeight(x, z), z) end
local function Has(list, h)
    for i = 1, #list do if list[i] == h then return i end end
    return nil
end

local function State(team)
    local s = team.rushState
    if not s then
        s = { apcs = {}, spent = {}, defenders = {}, restUntil = 0.0, nextAt = 0.0 }
        team.rushState = s
    end
    return s
end

----------------------------------------------------------------------------------
-- What the team knows about the enemy
----------------------------------------------------------------------------------
local function PlayerPos(team)
    local _, pos, age = team:EnemyPlayer()
    return pos, age
end

local SKIP = { "scavenger", "recycler", "factory", "armory", "construction", "tug" }
local function Fighting(h)
    local cls = Class(h)
    for i = 1, #SKIP do if string.find(cls, SKIP[i], 1, true) then return false end end
    return true
end

-- A known enemy craft with at least two more beside it, the biggest such group.
local function FindArmy(team, enemy)
    local hs, ps = {}, {}
    local player = team:EnemyPlayer()
    for _, h in ipairs(aiCore.GetCachedTeamCraft(enemy)) do
        if Alive(h) and h ~= player and team:Knows(h) and Fighting(h) then
            local pos, age = team:LastSeen(h)
            if pos and age <= M.ARMY_FRESH then hs[#hs + 1], ps[#ps + 1] = h, pos end
        end
    end
    local best, bestPos, most = nil, nil, M.ARMY_SIZE - 1
    for i = 1, #hs do
        local n = 0
        for j = 1, #hs do if Dist(ps[i], ps[j]) <= M.ARMY_SPREAD then n = n + 1 end end
        if n > most then best, bestPos, most = hs[i], ps[i], n end
    end
    return best, bestPos
end

local CORE = { "recycler", "factory", "armory", "power", "silo" }
local function CoreRank(h)
    local cls = Class(h)
    for i = 1, #CORE do if string.find(cls, CORE[i], 1, true) then return i end end
    return nil
end

-- True when a squad of ours is attacking something far from this place.
local function BattleAway(team, pos)
    for _, squad in ipairs(team.squads or aiCore.EmptyList) do
        local target = squad.currentTarget
        if (squad.state == "attacking" or squad.state == "moving_to_flank") and Alive(target) then
            local where = team:LastSeen(target)
            if where and Dist(where, pos) > M.BATTLE_AWAY then return true end
        end
    end
    return false
end

-- The most valuable known core building. With `quiet` any one counts; else only while we fight elsewhere.
local function FindBuilding(team, enemy, quiet)
    local player = PlayerPos(team)
    local best, bestPos, bestRank = nil, nil, 99
    for pass = 1, 2 do
        local list = pass == 1 and aiCore.GetCachedTeamCraft(enemy) or aiCore.GetCachedBuildings(enemy)
        for _, h in ipairs(list) do
            local rank = Alive(h) and team:Knows(h) and CoreRank(h)
            if rank and rank < bestRank then
                local pos = team:LastSeen(h)
                if pos and (quiet or ((not player or Dist(player, pos) > M.PLAYER_CLEAR)
                    and BattleAway(team, pos))) then
                    best, bestPos, bestRank = h, pos, rank
                end
            end
        end
    end
    return best, bestPos
end

-- The army while the player is away from it, or else a building while the fight is elsewhere.
local function PickTarget(team)
    local enemy = team:GetPrimaryEnemyTeam()
    if enemy < 0 then return nil end
    local h, pos = FindArmy(team, enemy)
    if h then
        local player = PlayerPos(team) -- unknown: not allowed
        if player and Dist(player, pos) > M.PLAYER_CLEAR then return h, pos, "army" end
    end
    h, pos = FindBuilding(team, enemy, false)
    if h then return h, pos, "building" end
    return nil
end

----------------------------------------------------------------------------------
-- The rush
----------------------------------------------------------------------------------
local function Go(h, pos, fresh)
    if fresh or GetCurrentCommand(h) ~= AiCommand.GO then
        aiCore.TrySetCommand(h, AiCommand.GO, 1, nil, pos, nil, nil,
            { minInterval = 0.8, overrideProtected = true, ignoreThrottle = fresh })
    end
end

local function GatherPoint(team, targetPos)
    local recycler = GetRecyclerHandle(team.teamNum)
    if not Alive(recycler) then return nil end
    local home = GetPosition(recycler)
    local from = targetPos
    if not from then
        local enemy = GetRecyclerHandle(team:GetPrimaryEnemyTeam())
        if enemy and team:Knows(enemy) then from = team:LastSeen(enemy) end
    end
    local dx, dz = 0.0, -1.0
    if from then dx, dz = home.x - from.x, home.z - from.z end
    local d = math.max(1.0, math.sqrt(dx * dx + dz * dz))
    return { x = home.x + dx / d * M.GATHER_BACK, z = home.z + dz / d * M.GATHER_BACK }
end

-- The point short of the target where the APCs close up, on the side they come from.
local function Stage(s)
    local dx, dz = s.gather.x - s.pos.x, s.gather.z - s.pos.z
    local d = math.max(1.0, math.sqrt(dx * dx + dz * dz))
    local back = math.min(M.STAGE_STOP, d)
    s.stage = { x = s.pos.x + dx / d * back, z = s.pos.z + dz / d * back }
    s.stagedFor = { x = s.pos.x, z = s.pos.z }
    local at = At(s.stage.x, s.stage.z)
    for i = 1, #s.apcs do Go(s.apcs[i], at, true) end
end

-- Lua cannot read an APC's soldiers, but the engine sends an empty one to reload at the barracks by itself.
local function Full(team, h)
    if GetCurrentCommand(h) == AiCommand.GET_RELOAD then return false end
    local odf = aiCore.Units[team.faction].barracks
    for _, b in ipairs(aiCore.GetCachedBuildings(team.teamNum)) do
        if Alive(b) and IsOdf(b, odf) and GetDistance(h, b) < 300.0 then return true end
    end
    return false
end

local function Claim(team, s)
    local mgr = team.apcMgr
    if not mgr then return end
    for i = #mgr.apcs, 1, -1 do
        if #s.apcs >= M.APCS then return end
        local h = mgr.apcs[i]
        local spent = Alive(h) and Has(s.spent, h)
        if Alive(h) and GetTeamNum(h) == team.teamNum and not aiCore.IsHumanCraft(h)
            and (not spent or Full(team, h)) then
            if spent then table.remove(s.spent, spent) end
            table.remove(mgr.apcs, i)
            s.apcs[#s.apcs + 1] = h
            if s.gather then Go(h, At(s.gather.x, s.gather.z), true) end
        end
    end
end

local function HandBack(team, s)
    local mgr = team.apcMgr
    for i = #s.apcs, 1, -1 do
        local h = s.apcs[i]
        if mgr and Alive(h) and GetTeamNum(h) == team.teamNum and not Has(mgr.apcs, h) then
            mgr.apcs[#mgr.apcs + 1] = h
        end
        s.apcs[i] = nil
    end
end

local function EndRush(team, s, why)
    HandBack(team, s)
    s.phase, s.target, s.gather, s.stage, s.completeAt, s.waitFrom, s.stagedFor = nil, nil, nil, nil, nil, nil, nil
    s.restUntil = GetTime() + M.REST
    Log(team, "rush over: " .. why)
end

local function Scavengers(team)
    local n = 0
    for _, h in ipairs(team.scavengers or aiCore.EmptyList) do if Alive(h) then n = n + 1 end end
    return n
end

local function CanPlan(team)
    if not team.firstSquadReady or Scavengers(team) < 3 then return false end
    local units = aiCore.Units[team.faction]
    if not units or not units.apc then return false end
    -- APCs are on the Factory's build lists.
    local factory = team.factoryMgr and team.factoryMgr.handle
    if not factory or not IsValid(factory) or not IsDeployed(factory) then return false end
    -- A rush is a luxury: only with an army behind it and half the price in hand.
    if team:CountArmy() < 4
        or GetScrap(team.teamNum) < aiCore.producer.GetOdfCosts(units.apc) * M.APCS * 0.5 then return false end
    local enemy = team:GetPrimaryEnemyTeam()
    if enemy < 0 then return false end
    return FindArmy(team, enemy) ~= nil or FindBuilding(team, enemy, true) ~= nil
end

local function TurnBack(team, s, why)
    local now = GetTime()
    s.phase, s.target, s.stage, s.waitFrom = "gather", nil, nil, nil
    s.retryAt, s.deadline, s.completeAt = now + M.RETRY, now + M.GATHER_TIME, nil
    local g = At(s.gather.x, s.gather.z)
    for i = 1, #s.apcs do Go(s.apcs[i], g, true) end
    Log(team, "turns back: " .. why)
end

local function Gather(team, s, now)
    Claim(team, s)
    local g = At(s.gather.x, s.gather.z)
    local ready = 0
    for i = 1, #s.apcs do
        local h = s.apcs[i]
        if Dist(GetPosition(h), g) <= M.GATHER_RADIUS then ready = ready + 1 else Go(h, g) end
    end
    local late = now >= s.deadline
    local complete = ready >= M.APCS or (late and ready >= M.APCS_LATE)
    if not complete then
        if late then EndRush(team, s, "only " .. ready .. " APCs in time") end
        return
    end
    s.completeAt = s.completeAt or now
    if now - s.completeAt > M.HOLD_TIME then return EndRush(team, s, "no moment came") end
    if now < (s.retryAt or 0.0) then return end
    local target, pos, kind = PickTarget(team)
    if not target then return end
    s.phase, s.target, s.kind, s.pos = "drive", target, kind, { x = pos.x, z = pos.z }
    s.deadline, s.waitFrom = now + M.DRIVE_TIME, nil
    Stage(s)
    Log(team, "rushes the " .. kind .. " with " .. #s.apcs .. " APCs")
end

-- Keeps the drop on something the team knows: the chosen target, or what stands where it was.
local function Retarget(team, s)
    local t = s.target
    if Alive(t) and team:Knows(t) then
        local pos = team:LastSeen(t)
        if pos then
            s.pos.x, s.pos.z = pos.x, pos.z
            return true
        end
    end
    local enemy = team:GetPrimaryEnemyTeam()
    for pass = 1, 2 do
        local list = pass == 1 and aiCore.GetCachedTeamCraft(enemy) or aiCore.GetCachedBuildings(enemy)
        for _, h in ipairs(list) do
            if Alive(h) and team:Knows(h) then
                local pos = team:LastSeen(h)
                if pos and Dist(pos, s.pos) <= M.ARMY_SPREAD then
                    s.target = h
                    return true
                end
            end
        end
    end
    return false
end

local function Drop(apcs, target)
    for i = 1, #apcs do
        aiCore.TryAttack(apcs[i], target, 1, { minInterval = 1.0, overrideProtected = true })
    end
end

local function Drive(team, s, now)
    if not Retarget(team, s) then return TurnBack(team, s, "the target is gone") end
    local player, age = PlayerPos(team)
    if player and age <= M.PLAYER_SEEN then
        local near = Dist(player, s.pos) <= M.PLAYER_CLEAR
        for i = 1, #s.apcs do near = near or Dist(player, GetPosition(s.apcs[i])) <= M.PLAYER_CLEAR end
        if near then return TurnBack(team, s, "the player is near") end
    end
    if now >= s.deadline then return EndRush(team, s, "never arrived") end
    local arrived = 0
    for i = 1, #s.apcs do
        if Dist(GetPosition(s.apcs[i]), s.pos) <= M.STAGE then arrived = arrived + 1 end
    end
    if arrived > 0 then s.waitFrom = s.waitFrom or now end
    if arrived == #s.apcs or (s.waitFrom and now - s.waitFrom >= M.STRAGGLE) then
        s.phase, s.dropAt = "drop", now
        Drop(s.apcs, s.target)
        Log(team, "drops " .. #s.apcs .. " APCs")
        return
    end
    if Dist(s.pos, s.stagedFor) > 40.0 then Stage(s) end -- the army moved
    local stage = At(s.stage.x, s.stage.z)
    for i = 1, #s.apcs do
        local h = s.apcs[i]
        -- The first ones wait at the stage point for the rest.
        if Dist(GetPosition(h), stage) > 30.0 then Go(h, stage) end
    end
end

local function Dropping(team, s, now)
    local loaded = {}
    for i = 1, #s.apcs do
        local h = s.apcs[i]
        if GetCurrentCommand(h) == AiCommand.GET_RELOAD and not Has(s.spent, h) then s.spent[#s.spent + 1] = h end
        if not Has(s.spent, h) then loaded[#loaded + 1] = h end
    end
    if #loaded > 0 and now - s.dropAt < M.DROP_TIME then
        if Retarget(team, s) then Drop(loaded, s.target) end
        return
    end
    -- The empty ones are on their way to the barracks already.
    local g = At(s.gather.x, s.gather.z)
    for i = 1, #loaded do Go(loaded[i], g, true) end
    EndRush(team, s, "soldiers dropped")
end

-- APCs wanted now: 0 or 4.
function M.WantedApcs(team)
    local s = team.rushState
    if not (team.Config and team.Config.humanRules and s and s.phase == "gather") then return 0 end
    return #s.apcs < M.APCS and M.APCS or 0
end

-- Team:BuildSpecialOrder compares team.wantedApcs with every APC alive, so the ones that are
-- alive but not in the rush (empty, not handed over yet) are added on top.
local function Order(team, s)
    local want = M.WantedApcs(team)
    if want > 0 then
        local odf, total = aiCore.Units[team.faction].apc, 0
        for _, h in ipairs(aiCore.GetCachedTeamCraft(team.teamNum)) do
            if Alive(h) and IsOdf(h, odf) then total = total + 1 end
        end
        -- With barracks the empty ones come back full.
        if not team:HasBuilding("barracks") then want = want + math.max(0, total - #s.apcs) end
    end
    team.wantedApcs = want
end

local function Rush(team, s, now)
    for i = #s.apcs, 1, -1 do
        local h = s.apcs[i]
        if not Alive(h) or GetTeamNum(h) ~= team.teamNum then table.remove(s.apcs, i) end
    end
    for i = #s.spent, 1, -1 do
        if not Alive(s.spent[i]) then table.remove(s.spent, i) end
    end
    if not s.phase then
        if now < s.restUntil or not CanPlan(team) then return end
        s.gather = GatherPoint(team)
        if not s.gather then return end
        s.phase, s.deadline, s.retryAt, s.completeAt = "gather", now + M.GATHER_TIME, nil, nil
        Log(team, "plans an APC rush")
    end
    if s.phase == "gather" then
        Gather(team, s, now)
    elseif #s.apcs == 0 then
        EndRush(team, s, "the APCs are lost")
    elseif s.phase == "drive" then
        Drive(team, s, now)
    else
        Dropping(team, s, now)
    end
end

----------------------------------------------------------------------------------
-- Defence against a drop
----------------------------------------------------------------------------------
local function AddUnit(list, team, h)
    if Alive(h) and h ~= team.commander and GetTeamNum(h) == team.teamNum and not aiCore.IsHumanCraft(h) then
        local cls = Class(h)
        if not (string.find(cls, "scavenger", 1, true) or string.find(cls, "construction", 1, true)
            or string.find(cls, "apc", 1, true)) then
            list[#list + 1] = h
        end
    end
end

local function Release(team, s)
    for i = #s.defenders, 1, -1 do
        local d = s.defenders[i]
        if d.pool and Alive(d.h) and GetTeamNum(d.h) == team.teamNum and not Has(team.pool, d.h) then
            team.pool[#team.pool + 1] = d.h
        end
        s.defenders[i] = nil
    end
    s.defending = nil
    Log(team, "enemy soldiers dealt with")
end

local function Defend(team, s)
    local persons = nil
    for _, h in ipairs(aiCore.GetCachedPilotPersons()) do
        if Alive(h) and IsPerson(h) then
            local t = GetTeamNum(h)
            if t ~= 0 and t ~= team.teamNum and not IsTeamAllied(t, team.teamNum) then
                persons = persons or {}
                persons[#persons + 1] = h
            end
        end
    end
    if not persons then
        if s.defending then Release(team, s) end
        return
    end

    local units = {}
    for _, h in ipairs(team.pool or aiCore.EmptyList) do AddUnit(units, team, h) end
    for _, squad in ipairs(team.squads or aiCore.EmptyList) do
        AddUnit(units, team, squad.leader)
        for _, h in ipairs(squad.members or aiCore.EmptyList) do AddUnit(units, team, h) end
    end
    for _, d in ipairs(s.defenders) do
        if d.pool then AddUnit(units, team, d.h) end
    end

    -- Persons near our units; that also keeps to the fog of war (seen within 200 m).
    local range = s.defending and M.DEF_KEEP or M.DEF_NEAR
    local near, positions = {}, {}
    for i = 1, #units do positions[i] = GetPosition(units[i]) end
    for _, p in ipairs(persons) do
        local pos = GetPosition(p)
        for i = 1, #units do
            if Dist(pos, positions[i]) <= range then
                near[#near + 1] = { h = p, pos = pos }
                break
            end
        end
    end
    if #near == 0 or (not s.defending and #near < M.DEF_COUNT) then
        if s.defending then Release(team, s) end
        return
    end
    if not s.defending then
        s.defending = true
        Log(team, "turns on " .. #near .. " enemy soldiers")
    end

    for i = #s.defenders, 1, -1 do
        if not Alive(s.defenders[i].h) then table.remove(s.defenders, i) end
    end
    -- Fill up with the units closest to a soldier.
    while #s.defenders < M.DEF_UNITS do
        local best, bestDist = nil, M.DEF_KEEP
        for i = 1, #units do
            local taken = false
            for _, d in ipairs(s.defenders) do taken = taken or d.h == units[i] end
            if not taken then
                for _, n in ipairs(near) do
                    local d = Dist(n.pos, positions[i])
                    if d <= bestDist then best, bestDist = units[i], d end
                end
            end
        end
        if not best then break end
        local at = Has(team.pool or aiCore.EmptyList, best)
        if at then table.remove(team.pool, at) end
        s.defenders[#s.defenders + 1] = { h = best, pool = at ~= nil }
    end

    for _, d in ipairs(s.defenders) do
        local pos, best, bestDist = GetPosition(d.h), nil, nil
        local current = GetCurrentCommand(d.h) == AiCommand.ATTACK and GetCurrentWho(d.h) or nil
        for _, n in ipairs(near) do
            if n.h == current then best = current break end -- finish the one it is on
            local dist = Dist(pos, n.pos)
            if not bestDist or dist < bestDist then best, bestDist = n.h, dist end
        end
        aiCore.TryAttack(d.h, best, 1, { minInterval = 1.0 })
    end
end

function M.Update(team)
    if not (team and team.Config and team.Config.humanRules) then return end
    local now = GetTime()
    local s = State(team)
    if now < s.nextAt then return end
    s.nextAt = now + M.PERIOD
    Defend(team, s)
    Rush(team, s, now)
    Order(team, s)
end

return M
