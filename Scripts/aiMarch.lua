-- aiMarch: how a Strategy Simulator AI moves its army (issue 916). Config.squadMarch gives any other
-- AI (Skirmish Advanced) the march and the flank, without the commander's escort.
-- Squads travel on FOLLOW behind their leader (faster than GO/ATTACK over distance) and attack once close
-- or threatened; two idle tanks escort the commander; a big squad sends its fastest units round a hidden
-- side of an enemy building. Squad:IssueAttackOrders calls aiCore.SquadMarch, CRSkirmish calls Update.
-- All state is in team.marchState (plain values and handles), so aiCore saves it.
local aiCore = require("aiCore")
local AiCommand = aiCore.AiCommand
local M = {}

M.INTERVAL = 0.5                      -- s between two looks at a squad
M.REORDER = 2.0                       -- s before one unit gets another order
M.ATTACK_RANGE, M.MARCH_RANGE = 250.0, 300.0 -- attack inside the first, march again beyond the second
M.THREAT_RANGE = 200.0                -- known enemy this near the leader
M.SHOT_AGE, M.HOT = 5.0, 8.0          -- s a hit counts, and s a squad stays on the attack after a threat
M.STRAGGLE, M.WAIT, M.WAIT_REST = 200.0, 15.0, 30.0
M.REPLAN = 40.0                       -- a GO is repeated only when its point moved this far
M.ESCORTS = 2
M.FLANK_SIZE, M.FLANK_MIN = 4, 400.0  -- units in the squad, distance to the target
M.FLANK_OFFSETS = { 400.0, 300.0, 500.0 }
M.FLANK_ARRIVE, M.FLANK_TIMEOUT = 60.0, 90.0
M.FLANK_PACE = 10.0                   -- m/s a long march is allowed, when that takes longer than the timeout
M.SAME_PLACE = 300.0                     -- targets this close count as one place
M.STEEP = 0.75                        -- lowest ground normal.y a flank route crosses
M.MIN_RIDGE = 0.0                     -- m of ridge a side needs; 0 = any drivable side
M.MARGIN = 40.0                       -- m kept from the map edge

local function Log(team, msg) print("[aiMarch] team " .. tostring(team.teamNum) .. " " .. msg) end

local function Alive(h) return h ~= nil and IsValid(h) and IsAlive(h) end

-- aiRush set the unit on a dropped soldier, or aiGadgets sent it for a weapon: that comes first.
local function HasOtherJob(h)
    if aiCore.Fetching and GetTime() < (aiCore.Fetching[h] or 0.0) then return true end
    return GetCurrentCommand(h) == AiCommand.ATTACK and Alive(GetCurrentWho(h)) and IsPerson(GetCurrentWho(h))
end

local function Flat(a, b)
    local dx, dz = a.x - b.x, a.z - b.z
    return math.sqrt(dx * dx + dz * dz)
end

local function HumanRules(team) return team and team.Config and team.Config.humanRules and true or false end

-- Teams whose squads this module moves.
local function Marches(team)
    return HumanRules(team) or (team and team.Config and team.Config.squadMarch) or false
end

local function State(team)
    team.marchState = team.marchState or { nextId = 0, squads = {}, escort = {}, next = 0.0 }
    return team.marchState
end

-- One order, only when the unit is not already doing it.
local function Order(h, command, who, where)
    if not Alive(h) then return end
    local current = GetCurrentCommand(h)
    if HasOtherJob(h) then return end
    local last = aiCore.CommandState[h]
    if current == command then
        if command == AiCommand.GO then
            if last and last.cmd == command and last.where and Flat(last.where, where) < M.REPLAN then return end
        elseif GetCurrentWho(h) == who or (last and last.cmd == command and last.target == who) then
            return
        end
    end
    local opts = { minInterval = M.REORDER }
    if command == AiCommand.ATTACK then
        aiCore.TryAttack(h, who, 1, opts)
    else
        aiCore.TrySetCommand(h, command, 1, who, where, nil, nil, opts)
    end
end

local function Halt(h)
    if HasOtherJob(h) then return end
    local current = GetCurrentCommand(h)
    if current ~= AiCommand.NONE and current ~= AiCommand.STOP and aiCore.CanIssueCommand(h, AiCommand.STOP,
            { minInterval = 0.0 }) then
        Stop(h, 0)
        aiCore.RecordCommand(h, AiCommand.STOP)
    end
end

----------------------------------------------------------------------------------
-- Terrain and map
----------------------------------------------------------------------------------

local bounds = nil

-- The terrain rectangle from the TRN, narrowed by the edge_path where the map has one.
local function MapBounds()
    if bounds then return bounds end
    local ok, result = pcall(function()
        local trn = OpenODF(GetMapTRNFilename())
        local minX = GetODFFloat(trn, "Size", "MinX", 0)
        local minZ = GetODFFloat(trn, "Size", "MinZ", 0)
        local width = GetODFFloat(trn, "Size", "Width", 0)
        local depth = GetODFFloat(trn, "Size", "Depth", 0)
        if not width or not depth or width <= 0 or depth <= 0 then return nil end
        return { minX = minX, maxX = minX + width, minZ = minZ, maxZ = minZ + depth }
    end)
    if not ok or not result then return nil end
    pcall(function()
        local count = GetPathPointCount("edge_path") or 0
        if count < 3 then return end
        local e = { minX = math.huge, maxX = -math.huge, minZ = math.huge, maxZ = -math.huge }
        for i = 0, count - 1 do
            local p = GetPosition("edge_path", i)
            e.minX, e.maxX = math.min(e.minX, p.x), math.max(e.maxX, p.x)
            e.minZ, e.maxZ = math.min(e.minZ, p.z), math.max(e.maxZ, p.z)
        end
        result = { minX = math.max(result.minX, e.minX), maxX = math.min(result.maxX, e.maxX),
            minZ = math.max(result.minZ, e.minZ), maxZ = math.min(result.maxZ, e.maxZ) }
    end)
    bounds = result
    return bounds
end

local function Inside(map, p)
    return p.x >= map.minX + M.MARGIN and p.x <= map.maxX - M.MARGIN
        and p.z >= map.minZ + M.MARGIN and p.z <= map.maxZ - M.MARGIN
end

local function Ground(p)
    local height, normal = GetTerrainHeightAndNormal(SetVector(p.x, 0.0, p.z))
    return height, normal and normal.y or 1.0
end

local function Lerp(a, b, t) return { x = a.x + (b.x - a.x) * t, z = a.z + (b.z - a.z) * t } end

local function Drivable(map, from, route)
    local samples, steep = 0, 0
    local previous = from
    for _, w in ipairs(route) do
        local _, ny = Ground(w)
        if not Inside(map, w) or ny < M.STEEP then return false end
        local steps = math.max(1, math.ceil(Flat(previous, w) / 40.0))
        for i = 1, steps - 1 do
            local p = Lerp(previous, w, i / steps)
            local _, slope = Ground(p)
            if not Inside(map, p) then return false end
            samples = samples + 1
            if slope < M.STEEP then steep = steep + 1 end
        end
        previous = w
    end
    return steep <= samples * 0.1
end

-- Height of what stands between a waypoint and the straight line, above both ends.
local function Ridge(w, foot)
    local top = -math.huge
    for i = 1, 7 do
        local h = Ground(Lerp(w, foot, i / 8))
        top = math.max(top, h)
    end
    local a, b = Ground(w), Ground(foot)
    return math.max(0.0, top - math.max(a, b))
end

-- Waypoints round the better hidden side, or nil.
local function ChooseRoute(from, to)
    local map = MapBounds()
    if not map then return nil end
    local length = Flat(from, to)
    local dx, dz = (to.x - from.x) / length, (to.z - from.z) / length
    local best, bestScore, bestSide = nil, nil, nil
    for _, side in ipairs({ 1, -1 }) do
        local nx, nz = -dz * side, dx * side
        local function At(along, out) return { x = from.x + dx * along + nx * out, z = from.z + dz * along + nz * out } end
        for _, offset in ipairs(M.FLANK_OFFSETS) do
            local route = { At(length * 0.3, offset), At(length * 0.65, offset), At(length, offset), At(length + 180.0, 300.0) }
            if Drivable(map, from, route) then
                local score = (Ridge(route[1], At(length * 0.3, 0)) + Ridge(route[2], At(length * 0.65, 0))
                    + Ridge(route[3], At(length, 0))) / 3
                if score >= M.MIN_RIDGE and (not bestScore or score > bestScore) then
                    best, bestScore, bestSide = route, score, side
                end
            end
        end
    end
    return best, bestScore, bestSide
end

----------------------------------------------------------------------------------
-- Flank
----------------------------------------------------------------------------------

local speeds = {}

local function Speed(h)
    local odf = string.lower((string.gsub(GetOdf(h) or "", "%z.*", "")))
    if speeds[odf] == nil then
        local ok, value = pcall(function()
            return GetODFFloat(OpenODF(odf), "HoverCraftClass", "velocForward", 0)
        end)
        speeds[odf] = ok and tonumber(value) or 0
    end
    return speeds[odf]
end

local function IsFlanker(entry, h)
    for _, f in ipairs(entry.flank or aiCore.EmptyList) do
        if f.h == h then return true end
    end
    return false
end

local function DriveFlank(team, squad, entry)
    if not entry.flank then return end
    local target, now = entry.target, GetTime()
    for i = #entry.flank, 1, -1 do
        local f = entry.flank[i]
        -- A flanker promoted to leader belongs to the main force again.
        if not Alive(f.h) or f.h == squad.leader then table.remove(entry.flank, i) end
    end
    if not Alive(target) then return end
    local reason = nil
    if now >= entry.deadline then reason = "timed out" end
    for _, f in ipairs(entry.flank) do
        if not f.joined and IsValid(GetWhoShotMe(f.h)) and now - GetLastEnemyShot(f.h) < M.SHOT_AGE then
            reason = "under fire"
        end
    end
    for _, f in ipairs(entry.flank) do
        local point = entry.route[f.wp]
        while point and Flat(GetPosition(f.h), point) <= M.FLANK_ARRIVE do
            f.wp = f.wp + 1
            point = entry.route[f.wp]
        end
        if not f.joined and (reason or (not point and entry.near)) then
            f.joined = true
            Log(team, "flanker attacks, " .. (reason or "with the main force"))
        end
        if f.joined then
            Order(f.h, AiCommand.ATTACK, target)
        elseif point then
            Order(f.h, AiCommand.GO, nil, SetVector(point.x, (Ground(point)), point.z))
        end
    end
end

-- True when another squad drives straight at the same place and none goes round to it yet.
local function OthersMarchOn(team, entry, targetPos)
    local found = false
    for _, e in pairs(State(team).squads) do
        if e ~= entry and e.targetPos and Alive(e.target) and Flat(e.targetPos, targetPos) < M.SAME_PLACE then
            if e.detour or e.flank then return false end
            found = true
        end
    end
    return found
end

local function SplitFlank(team, squad, entry, targetPos)
    entry.flankTried = true
    local members = {}
    for _, m in ipairs(squad.members) do
        if Alive(m) then members[#members + 1] = { h = m, speed = Speed(m) } end
    end
    local size = #members + 1
    -- Too small to split: the whole squad goes round while another one keeps the enemy busy.
    local whole = size < M.FLANK_SIZE
    if whole and (size < 2 or not OthersMarchOn(team, entry, targetPos)) then return end
    local route, ridge, side = ChooseRoute(GetPosition(squad.leader), targetPos)
    if not route then
        Log(team, "finds no covered way round")
        return
    end
    if whole then
        entry.detour = { route = route, wp = 1 }
        Log(team, string.format("squad of %d goes round %s, ridge %.0f m", size, side > 0 and "left" or "right", ridge))
        return
    end
    table.sort(members, function(a, b) return a.speed > b.speed end)
    entry.route, entry.flank = route, {}
    for i = 1, (size >= 6) and 3 or 2 do entry.flank[i] = { h = members[i].h, wp = 1 } end
    entry.deadline = GetTime() + math.max(M.FLANK_TIMEOUT, Flat(GetPosition(squad.leader), targetPos) / M.FLANK_PACE)
    Log(team, string.format("flank of %d goes %s, ridge %.0f m", #entry.flank, side > 0 and "left" or "right", ridge))
    DriveFlank(team, squad, entry)
end

----------------------------------------------------------------------------------
-- March
----------------------------------------------------------------------------------

local BASE = { recycler = true, factory = true, armory = true }

-- Producers are vehicles to the engine, but part of the base, deployed or not.
local function IsBaseTarget(h)
    if IsBuilding(h) then return true end
    return BASE[string.lower((string.gsub(GetClassLabel(h) or "", "%z.*", "")))] == true
end

local function InReach(team, foe, leaderPos)
    return Alive(foe) and team:Knows(foe) and Flat(GetPosition(foe), leaderPos) <= M.MARCH_RANGE
end

-- True when a unit was just hit or a known enemy is near the leader, and the enemy to turn on
-- (nil: an unseen one). A known shooter that is dead or out of reach does not count: the squad would
-- break up and race to a target far away, one by one.
local function Threat(team, units, leaderPos, target)
    local now, hit, foe = GetTime(), false, nil
    for _, u in ipairs(units) do
        local attacker = GetWhoShotMe(u)
        if Alive(attacker) and now - GetLastEnemyShot(u) < M.SHOT_AGE then
            if InReach(team, attacker, leaderPos) then
                hit, foe = true, attacker
                break
            elseif not team:Knows(attacker) then
                hit = true
            end
        end
    end
    local best = M.THREAT_RANGE
    local teams = { [GetTeamNum(target)] = true, [team:GetPrimaryEnemyTeam()] = true }
    for enemyTeam in pairs(teams) do
        if enemyTeam > 0 and enemyTeam ~= team.teamNum and not IsTeamAllied(enemyTeam, team.teamNum) then
            for _, e in ipairs(aiCore.GetCachedTeamCraft(enemyTeam)) do
                if Alive(e) and team:Knows(e) then
                    local pos, age = team:LastSeen(e)
                    if pos and age <= M.SHOT_AGE and Flat(pos, leaderPos) <= best then
                        best, hit = Flat(pos, leaderPos), true
                        if not foe then foe = e end
                    end
                end
            end
        end
    end
    return hit, foe
end

local function Entry(state, squad, target)
    if not squad.marchId then
        state.nextId = state.nextId + 1
        squad.marchId = state.nextId
    end
    local entry = state.squads[squad.marchId]
    if not entry or entry.target ~= target then
        entry = { target = target, next = 0.0, hotUntil = 0.0 }
        state.squads[squad.marchId] = entry
    end
    return entry
end

-- Orders a squad on its way to target. True when the squad has its orders from here.
function M.March(squad, team, target)
    if not Marches(team) or not squad or not Alive(target) or not Alive(squad.leader) then return false end
    local entry = Entry(State(team), squad, target)
    local now = GetTime()
    if now < entry.next then return true end
    local targetPos = team:LastSeen(target)
    if not targetPos then -- lost in the fog: ResolveStrategicTarget picks another
        squad.currentTarget = nil
        return true
    end
    entry.next = now + M.INTERVAL

    local leader = squad.leader
    local leaderPos = GetPosition(leader)
    local units, followers = { leader }, {}
    for _, m in ipairs(squad.members) do
        if Alive(m) and not IsFlanker(entry, m) then
            units[#units + 1] = m
            followers[#followers + 1] = m
        end
    end

    local distance = Flat(leaderPos, targetPos)
    entry.targetPos = targetPos
    local hit, foe = Threat(team, units, leaderPos, target)
    if hit then
        entry.hotUntil = now + M.HOT
        if foe or not InReach(team, entry.foe, leaderPos) then entry.foe = foe end
    end
    local foeHere = InReach(team, entry.foe, leaderPos)
    entry.near = distance <= (entry.near and M.MARCH_RANGE or M.ATTACK_RANGE)
    local attack = entry.near or (now < entry.hotUntil and (foeHere or entry.foe == nil))
    if attack ~= entry.attacking then
        entry.attacking = attack
        Log(team, (attack and "squad attacks" or "squad marches in follow") .. string.format(" at %.0f m", distance))
    end

    if attack then
        entry.waitUntil = nil
        -- Far from the target the fight is with whoever is here.
        local victim = not entry.near and foeHere and entry.foe or target
        for _, u in ipairs(units) do Order(u, AiCommand.ATTACK, victim) end
        return true
    end

    entry.foe, entry.hotUntil = nil, 0.0
    if not entry.flankTried and IsBaseTarget(target) and distance >= M.FLANK_MIN then
        SplitFlank(team, squad, entry, targetPos)
        if entry.flank then
            for i = #followers, 1, -1 do
                if IsFlanker(entry, followers[i]) then table.remove(followers, i) end
            end
        end
    end

    local behind = 0
    for _, m in ipairs(followers) do
        local p = GetPosition(m)
        if Flat(p, leaderPos) > M.STRAGGLE and Flat(p, targetPos) > distance then behind = behind + 1 end
    end
    local most = behind * 2 > #followers
    if entry.waitUntil then
        if now >= entry.waitUntil or not most then
            entry.waitUntil, entry.waitAfter = nil, now + M.WAIT_REST
        end
    elseif most and now >= (entry.waitAfter or 0.0) then
        entry.waitUntil = now + M.WAIT
        Log(team, "leader waits for " .. behind .. " stragglers")
    end

    local goal, detour = targetPos, entry.detour
    if detour then
        local point = detour.route[detour.wp]
        while point and Flat(leaderPos, point) <= M.FLANK_ARRIVE do
            detour.wp = detour.wp + 1
            point = detour.route[detour.wp]
        end
        if point then goal = SetVector(point.x, (Ground(point)), point.z) end
    end
    if entry.waitUntil then Halt(leader) else Order(leader, AiCommand.GO, nil, goal) end
    for _, m in ipairs(followers) do Order(m, AiCommand.FOLLOW, leader) end
    return true
end

----------------------------------------------------------------------------------
-- Commander escort
----------------------------------------------------------------------------------

local function Remove(list, h)
    for i = #list, 1, -1 do
        if list[i] == h then table.remove(list, i) end
    end
end

local function Contains(list, h)
    for _, v in ipairs(list) do
        if v == h then return true end
    end
    return false
end

local function InSquad(team, h)
    for _, squad in ipairs(team.squads or aiCore.EmptyList) do
        if squad.leader == h or Contains(squad.members, h) then return true end
    end
    return false
end

local function ReturnToPool(team, h)
    if Alive(h) and GetTeamNum(h) == team.teamNum and not InSquad(team, h) and not Contains(team.pool, h) then
        Halt(h)
        team.pool[#team.pool + 1] = h
    end
end

local function UpdateEscort(team, state)
    local commander = HumanRules(team) and team:GetCommander() or nil
    if commander and IsPerson(commander) then commander = nil end
    for i = #state.escort, 1, -1 do
        local h = state.escort[i]
        if not Alive(h) or GetTeamNum(h) ~= team.teamNum or InSquad(team, h) then
            table.remove(state.escort, i)
        elseif not commander then
            table.remove(state.escort, i)
            ReturnToPool(team, h)
            Log(team, "escort returns to the pool")
        else
            Remove(team.pool, h)
        end
    end
    if not commander then return end

    local units = aiCore.Units[team.faction] or aiCore.EmptyList
    local classes = {}
    if units.tank then classes[string.lower(units.tank)] = true end
    if units.lighttank then classes[string.lower(units.lighttank)] = true end
    local keep = team.Config.tacticalMinSquadUnits or 3
    local holds = team.HoldsExtrasForArmy and team:HoldsExtrasForArmy()
    while not holds and #state.escort < M.ESCORTS and #team.pool > keep do
        local best, bestDistance = nil, math.huge
        for _, h in ipairs(team.pool) do
            if Alive(h) and classes[string.lower((string.gsub(GetOdf(h) or "", "%z.*", "")))] then
                local d = GetDistance(h, commander)
                if d < bestDistance then best, bestDistance = h, d end
            end
        end
        if not best then break end
        Remove(team.pool, best)
        state.escort[#state.escort + 1] = best
        Log(team, "escort takes a tank from the pool")
    end

    local foe = GetCurrentCommand(commander) == AiCommand.ATTACK and GetCurrentWho(commander) or nil
    if foe and not (Alive(foe) and team:Knows(foe)) then foe = nil end
    for _, h in ipairs(state.escort) do
        if foe then Order(h, AiCommand.ATTACK, foe) else Order(h, AiCommand.FOLLOW, commander) end
    end
end

function M.Update(team)
    if not team or (not Marches(team) and not team.marchState) then return end
    local state = State(team)
    local now = GetTime()
    if now < state.next then return end
    state.next = now + M.INTERVAL
    team.pool = team.pool or {}
    UpdateEscort(team, state)
    if not Marches(team) then
        team.marchState = nil
        return
    end
    local live = {}
    for _, squad in ipairs(team.squads or aiCore.EmptyList) do
        local entry = squad.marchId and state.squads[squad.marchId]
        if entry then
            live[squad.marchId] = true
            -- Squad:Update does not ask again while everybody is on one target.
            if squad.state == "attacking" and Alive(squad.currentTarget) then
                M.March(squad, team, squad.currentTarget)
            end
            entry = state.squads[squad.marchId]
            DriveFlank(team, squad, entry)
        end
    end
    for id in pairs(state.squads) do
        if not live[id] then state.squads[id] = nil end
    end
end

aiCore.SquadMarch = M.March -- aiCore cannot require this module back
return M
