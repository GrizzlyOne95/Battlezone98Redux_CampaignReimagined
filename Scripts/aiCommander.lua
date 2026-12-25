-- aiCommander: the one tank a Strategy Simulator AI starts with, played as a player would play it.
-- It fights near what it guards, sliding and aiming through EXU's vehicle control, leaves for repairs when hurt,
-- buys better guns from the Armory, snipes when shot down, and comes back in a tank of its own team.
-- CRSkirmish calls Update for each team; aiCore's GuardManager gives it its place to be.
-- All state is in team.commanderState (plain values and handles), so aiCore saves it.
local aiCore = require("aiCore")
local okExu, exu = pcall(require, "exu")
if not okExu or type(exu) ~= "table" then exu = nil end
local AiCommand = aiCore.AiCommand
local M = {}

M.HURT, M.REPAIRED = 0.45, 0.85         -- health
M.EMPTY, M.LOADED = 0.15, 0.85          -- ammo
M.SIGHT = 200.0                         -- picks fights this near itself or what it guards
M.LEASH = 300.0                         -- and drops them this far from what it guards
M.STEER, M.STEER_RATE = 6.0, 0.6         -- weaker steering lagged and lost to the stock AI in test duels
M.SHOTS_INHERIT = false                 -- OpenShim: shots keep the speed of the tank that fired them
M.SNIPE_FROM_BASE = 150.0               -- waiting at base, it comes out on foot for an enemy this close
M.SORTIE_REST = 30.0                    -- s between two such sorties: each one comes with three new shots
M.RESPAWN = 5.0                         -- a dead commander is back at the Recycler after this
M.REST = 30.0                           -- s without a hit before it leaves the base unrepaired
M.UPGRADE_SPARE = 8                     -- scrap that must be left after buying a gun
M.UPGRADE_RETRY, M.UPGRADE_TRIES = 60.0, 4
M.THUMP_HOLD = 1.5                      -- s the Thumper is selected: one shot
M.ON_FOOT_MAX = 120.0                   -- s after which it takes another tank from the base anyway

-- Guns to buy, by the first letter of the tank's ODF: how many, and the weapons that count.
-- The Armory's own list says which item holds one: stock and CR name the items differently.
local SP, BLAST, MORTAR = { gspstab = true, gspstabb = true }, { gblast = true }, { gmortar = true, gsmort = true }
M.Loadouts = {
    a = { { 2, SP }, { 1, MORTAR } },
    s = { { 2, BLAST }, { 1, MORTAR } },
    c = { { 2, SP }, { 1, MORTAR } },
    b = { { 2, SP }, { 1, MORTAR } },
}

local function Alive(h) return h ~= nil and IsValid(h) and IsAlive(h) end
local function Clean(text) return string.lower((string.gsub(tostring(text or ""), "%z.*", ""))) end
local function Odf(h) return Clean(GetOdf(h)) end
local function Log(team, text) print("[aiCommander] team " .. team.teamNum .. " " .. text) end

local function State(team)
    team.commanderState = team.commanderState or {}
    return team.commanderState
end

local function Charge(team)
    local rig = GetConstructorHandle(team.teamNum)
    if Alive(rig) and GetTeamNum(rig) == team.teamNum then return rig end
    local recycler = GetRecyclerHandle(team.teamNum)
    return Alive(recycler) and recycler or nil
end

-- The nearest crewed enemy that the tank or its charge can see.
local function FindFoe(team, tank, charge)
    local best, bestDist = nil, M.SIGHT
    for enemy = 1, 15 do
        if enemy ~= team.teamNum and not IsTeamAllied(team.teamNum, enemy) then
            for _, h in ipairs(aiCore.GetCachedTeamCraft(enemy)) do
                if Alive(h) and IsAliveAndPilot(h) and not IsCloaked(h) then
                    local d = GetDistance(tank, h)
                    if charge then d = math.min(d, GetDistance(charge, h)) end
                    if d < bestDist then best, bestDist = h, d end
                end
            end
        end
    end
    return best
end

----------------------------------------------------------------------------------
-- Gunnery
----------------------------------------------------------------------------------
local shots = {}
local function Shot(tank)
    local name = Clean(GetWeaponClass(tank, 0))
    if not shots[name] then
        local gun = name ~= "" and OpenODF(name .. ".odf")
        local round = gun and OpenODF(Clean(GetODFString(gun, "WeaponClass", "ordName", "")) .. ".odf")
        local speed = round and GetODFFloat(round, "OrdnanceClass", "shotSpeed", 0.0) or 0.0
        local life = round and GetODFFloat(round, "OrdnanceClass", "lifeSpan", 0.0) or 0.0
        if not speed or speed <= 0.0 then speed, life = 150.0, 1.0 end
        shots[name] = { speed = speed, reach = math.min(speed * (life or 1.0), 200.0) }
    end
    return shots[name]
end

local function Clamp(v, limit) return math.max(-limit, math.min(limit, v)) end

-- The controls that aim at a target and lead it while the tank slides from side to side.
-- No turbo here: it made the aim worse and lost duels.
-- Signs measured in game: steer +1 turns left at 1.6 rad/s, pitch +1 raises the guns 0.5 rad.
local function Strafe(state, tank, foe, now)
    local shot, m = Shot(tank), GetTransform(tank)
    local mine, theirs, v = GetPosition(tank), GetPosition(foe), GetVelocity(foe)
    if M.SHOTS_INHERIT then
        local own = GetVelocity(tank)
        v = SetVector(v.x - own.x, v.y - own.y, v.z - own.z)
    end
    local flight = math.min(GetDistance(tank, foe) / shot.speed, 1.5)
    local dx, dy, dz = theirs.x + v.x * flight - mine.x, theirs.y + v.y * flight - mine.y, theirs.z + v.z * flight - mine.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    local right = dx * m.right_x + dy * m.right_y + dz * m.right_z
    local up = dx * m.up_x + dy * m.up_y + dz * m.up_z
    local front = dx * m.front_x + dy * m.front_y + dz * m.front_z
    local yaw, pitch = math.atan2(right, front), math.atan2(up, math.sqrt(right * right + front * front))
    local dt = now - (state.aimAt or -1.0)
    local rate = dt > 0.0 and dt < 0.2 and (yaw - state.aimYaw) / dt or 0.0
    state.aimAt, state.aimYaw = now, yaw
    if now >= (state.sideUntil or 0.0) then
        state.side = state.side == 1 and -1 or 1
        state.sideUntil = now + 0.5 + math.random(100) * 0.008
    end
    return {
        steer = -Clamp(M.STEER * yaw + M.STEER_RATE * rate, 1.0), pitch = Clamp(pitch / 0.5, 1.0), strafe = state.side,
        throttle = dist > 0.8 * shot.reach and 1.0 or dist < 0.4 * shot.reach and -0.6 or 0.2,
        fire = math.abs(yaw) < math.max(0.03, 4.0 / dist) and dist < shot.reach,
        timeout = 0.25,
    }
end

-- Give the tank back to the stock AI, which still has its Attack order.
local function EndFight(state, tank)
    if state.fighting then
        state.fighting = nil
        if exu and exu.ReleaseVehicleControl then pcall(exu.ReleaseVehicleControl, tank) end
    end
end

-- In range and with a clear shot the script drives and aims; the stock AI does the rest.
local function Fight(team, state, tank, now)
    if state.thumpUntil and now >= state.thumpUntil then
        state.thumpUntil = nil
        team:ResetWeaponMask(tank)
    end
    if not (exu and exu.HasVehicleControl and exu.ClaimVehicleControl and exu.SetVehicleControls) then return end
    local foe = GetCurrentCommand(tank) == AiCommand.ATTACK and not state.mode and GetCurrentWho(tank) or nil
    if not Alive(foe) or GetTeamNum(foe) == team.teamNum
        or GetDistance(tank, foe) > Shot(tank).reach * (state.fighting and 1.3 or 1.0) then
        return EndFight(state, tank)
    end
    if now >= (state.lookAt or 0.0) then
        state.lookAt, state.clear = now + 0.5, true
        if exu.HasLineOfSight then
            local a, b = GetPosition(tank), GetPosition(foe)
            local ok, clear = pcall(exu.HasLineOfSight, SetVector(a.x, a.y + 1.0, a.z), SetVector(b.x, b.y + 1.0, b.z), { tank, foe })
            state.clear = not ok or clear ~= false
        end
    end
    if not state.clear then return EndFight(state, tank) end
    if not state.fighting then
        if now < (state.nextClaim or 0.0) then return end
        local ok, has = pcall(exu.HasVehicleControl)
        local called, claimed = false, false
        if ok and has then called, claimed = pcall(exu.ClaimVehicleControl, tank) end
        if not called or not claimed then
            state.nextClaim = now + 5.0
            return
        end
        state.fighting, state.fights = true, (state.fights or 0) + 1
        if state.fights == 1 then Log(team, "aims for itself") end
    end
    -- A Thumper shot at the enemy player's own tank, between its normal fire.
    local thumper = not state.thumpUntil and M.WantsThumper and M.WantsThumper(team, tank, foe)
    if thumper then
        SetWeaponMask(tank, thumper)
        state.thumpUntil = now + M.THUMP_HOLD
    end
    local called, accepted = pcall(exu.SetVehicleControls, tank, Strafe(state, tank, foe, now))
    if not called or not accepted then EndFight(state, tank) end
end

----------------------------------------------------------------------------------
-- Repairs and ammunition
----------------------------------------------------------------------------------
local function NearestDepot(team, tank, kind)
    local best, bestDist = nil, math.huge
    for h, data in pairs(team.depotMgr and team.depotMgr.depots or {}) do
        if data.type == kind and Alive(h) and GetTeamNum(h) == team.teamNum then
            local d = GetDistance(tank, h)
            if d < bestDist then best, bestDist = h, d end
        end
    end
    return best
end

-- True while the tank is away from the fight.
local function Withdraw(team, state, tank, now)
    local health, ammo = GetHealth(tank), GetAmmo(tank)
    if not state.mode then
        if health < M.HURT then state.mode = "repair" elseif ammo < M.EMPTY then state.mode = "ammo" end
        if not state.mode then return false end
        state.restFrom, state.nextOrder = now, 0.0
        Log(team, "breaks off (" .. state.mode .. ")")
    end
    if now - GetLastEnemyShot(tank) < 5.0 then state.restFrom = now end
    local repair = state.mode == "repair"
    local depot = NearestDepot(team, tank, repair and "repair" or "supply")
    local done
    if repair then done = health >= M.REPAIRED else done = ammo >= M.LOADED end
    if done or (not depot and now - state.restFrom > M.REST) then
        state.mode, state.restFrom = nil, nil
        state.ignoreUntil = not done and now + 90.0 or nil
        Stop(tank, 0)
        return false
    end
    if now >= (state.nextOrder or 0.0) then
        state.nextOrder = now + 3.0
        local command = repair and AiCommand.GET_REPAIR or AiCommand.GET_RELOAD
        local where = depot
        if not where then command, where = AiCommand.FOLLOW, GetRecyclerHandle(team.teamNum) end
        if Alive(where) and (GetCurrentCommand(tank) ~= command or GetCurrentWho(tank) ~= where) then
            aiCore.TrySetCommand(tank, command, 1, where, nil, nil, nil,
                { minInterval = 0.5, overrideProtected = true })
        end
    end
    return true
end

----------------------------------------------------------------------------------
-- Weapons
----------------------------------------------------------------------------------
local function CountWeapon(tank, weapons)
    local n = 0
    for slot = 0, 4 do
        if weapons[Clean(GetWeaponClass(tank, slot))] then n = n + 1 end
    end
    return n
end

-- The guns an Armory sells: a list of { item, weapon, cost }, read once per Armory ODF.
local stock = {}
local function ArmoryGuns(armory)
    local name = Odf(armory)
    if stock[name] then return stock[name] end
    local guns, odf = {}, OpenODF(name .. ".odf")
    for _, kind in ipairs({ "cannonItem", "mortarItem" }) do
        for i = 1, 10 do
            local item = odf and Clean(GetODFString(odf, "ArmoryClass", kind .. i, "")) or ""
            local file = item ~= "" and OpenODF(item .. ".odf")
            if file then
                guns[#guns + 1] = { item = item,
                    weapon = Clean(GetODFString(file, "WeaponPowerupClass", "weaponName", "")),
                    cost = GetODFInt(file, "GameObjectClass", "scrapCost", 0) or 0 }
            end
        end
    end
    stock[name] = guns
    return guns
end

local function Upgrade(team, state, tank, now)
    local item = team.commanderItem
    if item and not IsValid(item) then
        team.commanderItem, item = nil, nil
        state.nextUpgrade = now + 5.0
    end
    if item and state.itemSeen ~= item then
        -- The Armory may need a while, and the item can land far from the tank.
        state.itemPos = nil
        state.itemSeen, state.itemUntil = item, now + 45.0 + GetDistance(tank, item) / 8.0
        state.nextUpgrade = state.itemUntil
    end
    if item and now < (state.itemUntil or 0.0) then
        if now >= (state.nextOrder or 0.0) then
            state.nextOrder = now + 3.0
            -- Not GET_WEAPON: with that the engine only crawls and never gets there.
            if aiCore.ItemLanded(state, item) then
                aiCore.TrySetCommand(tank, AiCommand.GO, 1, nil, GetPosition(item), nil, nil,
                    { minInterval = 0.5, overrideProtected = true })
            end
        end
        return
    end
    if now < (state.nextUpgrade or 0.0) then return end
    state.nextUpgrade = now + 5.0
    team.commanderItem, team.commanderItemOdf = nil, nil
    if not team.firstSquadReady or team:IsReplacingFactory() then return end
    local armory = GetArmoryHandle(team.teamNum)
    if not Alive(armory) or not CanBuild(armory) then return end
    state.tries = state.tries or {}
    for _, want in ipairs(M.Loadouts[Odf(tank):sub(1, 1)] or {}) do
        local has = CountWeapon(tank, want[2])
        for _, gun in ipairs(has < want[1] and ArmoryGuns(armory) or {}) do
            if want[2][gun.weapon] and (state.tries[gun.item] or 0) < M.UPGRADE_TRIES then
                local left = team:LeftoverWeapon(gun.item, tank)
                if left then
                    team.commanderItem, state.itemSeen, state.nextOrder = left, nil, 0.0
                    return
                end
                if GetScrap(team.teamNum) < gun.cost + M.UPGRADE_SPARE then return end
                state.tries[gun.item] = (state.tries[gun.item] or 0) + 1
                state.nextUpgrade, state.nextOrder = now + M.UPGRADE_RETRY, 0.0
                team.commanderItemOdf = gun.item -- aiCore's AddObject hands the item over
                team:OrderWeapon(armory, gun.item, tank)
                Log(team, "orders " .. gun.item .. ", has " .. has .. " of " .. want[1])
                return
            end
        end
    end
end

----------------------------------------------------------------------------------
-- On foot, and back in a tank
----------------------------------------------------------------------------------
-- CRSkirmish hands ejected pilots to aiCore, which lists them a moment later.
local function FindEjectedPilot(team, state)
    local best, bestDist, known = nil, 150.0, {}
    for _, p in ipairs(state.oldPilots or {}) do known[p] = true end
    for _, p in ipairs(team.pilots or {}) do
        if Alive(p) and IsPerson(p) and GetTeamNum(p) == team.teamNum and not known[p] then
            local d = GetDistance(p, SetVector(state.x, state.y, state.z))
            if d < bestDist then best, bestDist = p, d end
        end
    end
    return best
end

-- An idle tank of the team: near the Recycler, in no squad.
local function FindSpareTank(team)
    local units = aiCore.Units[team.faction] or {}
    local recycler = GetRecyclerHandle(team.teamNum)
    for _, key in ipairs({ "tank", "lighttank" }) do
        for _, h in ipairs(team.pool or {}) do
            if units[key] and Alive(h) and IsAliveAndPilot(h) and Odf(h) == string.lower(units[key]) and Alive(recycler)
                and (GetHealth(h) or 1.0) >= 0.7 -- not a wreck that is about to go
                and GetDistance(h, recycler) < 400.0 then
                return h
            end
        end
    end
    return nil
end

local function TakeTank(team, state, tank, how)
    team.commanderPilot, team.commanderItem, team.commanderItemOdf = nil, nil, nil
    team.commanderTankWantedUntil = nil
    team.commanderState = {}
    aiCore.AddObject(tank)
    team:SetCommander(tank)
    Stop(tank, 0)
    Log(team, "commander drives " .. Odf(tank) .. " (" .. how .. ")")
end

-- The commander is dead, or home: the game takes an idle pilot back in within some 20 m of its base
-- and gives the team the pilot. Either way it starts again from the Recycler, as a player does.
local function WaitAtBase(team, state, now)
    local recycler = GetRecyclerHandle(team.teamNum)
    if now < (state.nextSearch or 0.0) or not Alive(recycler) then return end
    state.nextSearch = now + 2.0
    local tank = FindSpareTank(team)
    if tank then return TakeTank(team, state, tank, "from the base") end
    team.commanderTankWantedUntil = now + 5.0 -- aiCore buys one
    -- Meanwhile it comes out on foot only for somebody to snipe: without orders the game takes it back in.
    local units = aiCore.Units[team.faction] or {}
    if not units.pilot or now < (state.sortieAt or 0.0) or GetPilot(team.teamNum) < 1
        or not aiCore.FindBestSniperTarget(recycler, M.SNIPE_FROM_BASE) then return end
    local pilot = BuildObject(units.pilot, team.teamNum, GetPositionNear(GetPosition(recycler), 45.0, 65.0))
    if not IsValid(pilot) then return end
    AddPilot(team.teamNum, -1) -- it comes back when it goes in again
    aiCore.AddObject(pilot)
    team.commanderPilot = pilot
    state.lostAt, state.waiting, state.craft, state.deadSince = now, nil, nil, nil
    Log(team, "commander is out on foot at the Recycler")
end

local function OnFoot(team, state, now)
    if not state.lostAt then
        state.lostAt, state.mode, state.fighting = now, nil, nil
        Log(team, "lost the commander tank")
    end
    if state.waiting then return WaitAtBase(team, state, now) end
    local recycler = GetRecyclerHandle(team.teamNum)
    local pilot = team.commanderPilot
    if not pilot then
        pilot = FindEjectedPilot(team, state)
        if pilot then
            team.commanderPilot = pilot
            Log(team, "commander is on foot")
        elseif now - state.lostAt >= 10.0 then
            state.waiting = true
        end
        return
    end
    if not Alive(pilot) then
        if Alive(state.craft) and GetTeamNum(state.craft) == team.teamNum and IsAliveAndPilot(state.craft) then
            return TakeTank(team, state, state.craft, "taken")
        end
        state.deadSince = state.deadSince or now
        if IsValid(pilot) and now - state.deadSince < 2.0 then return end
        team.commanderPilot, state.waiting = nil, true
        if state.nearHome then state.sortieAt = now + M.SORTIE_REST end
        state.nextSearch = now + (state.nearHome and 2.0 or M.RESPAWN)
        Log(team, state.nearHome and "commander is home" or "commander died on foot")
        return
    end
    state.deadSince = nil
    state.craft = team.pilotStealTarget and team.pilotStealTarget[pilot] or state.craft
    local toHome = Alive(recycler) and GetDistance(pilot, recycler) or math.huge
    state.nearHome = toHome < 60.0
    -- It must walk home first.
    if now - state.lostAt < M.ON_FOOT_MAX and toHome >= 150.0 then return end
    if now >= (state.nextSearch or 0.0) then
        state.nextSearch = now + 2.0
        local tank = FindSpareTank(team)
        if tank then
            RemoveObject(pilot) -- it is the one in the tank now
            AddPilot(team.teamNum, 1)
            return TakeTank(team, state, tank, "from the base")
        end
        team.commanderTankWantedUntil = now + 5.0
    end
end

----------------------------------------------------------------------------------
-- Entry points
----------------------------------------------------------------------------------
function M.Update(team)
    if not team or not team.commander then return end -- it never had one
    local now, state = GetTime(), State(team)
    local tank = team:GetCommander()
    if not tank then return OnFoot(team, state, now) end
    if state.lostAt then -- another pilot of the team has recovered its tank
        state.lostAt, state.waiting, state.craft, team.commanderPilot = nil, nil, nil, nil
    end

    if now >= (state.ejectAt or 0.0) then
        state.ejectAt = now + 10.0
        -- A player always ejects. Again now and then: a loaded game may have forgotten it.
        if exu and exu.SetPersonEjectRatio then pcall(exu.SetPersonEjectRatio, tank, 1.0) end
    end
    Fight(team, state, tank, now)
    if now < (state.thinkAt or 0.0) then return end
    state.thinkAt = now + 0.5

    local pos = GetPosition(tank)
    state.x, state.y, state.z = pos.x, pos.y, pos.z
    state.oldPilots = {}
    for i, p in ipairs(team.pilots or {}) do state.oldPilots[i] = p end

    -- After a rest without repairs it fights on hurt, until there is a hangar.
    if (state.mode or now >= (state.ignoreUntil or 0.0) or NearestDepot(team, tank, "repair")) and Withdraw(team, state, tank, now) then
        return
    end
    local charge = Charge(team)
    local foe = FindFoe(team, tank, charge)
    if GetCurrentCommand(tank) == AiCommand.ATTACK then
        if not Alive(GetCurrentWho(tank)) or (charge and GetDistance(tank, charge) > M.LEASH) then Stop(tank, 0) end
    elseif foe and not (charge and GetDistance(tank, charge) > M.LEASH) then
        aiCore.TryAttack(tank, foe, 1, { minInterval = 1.0 })
    elseif not foe then
        Upgrade(team, state, tank, now)
    end
end

-- EXU does not save its claims: hand the tank back before a save.
function M.BeforeSave(team)
    local state, tank = team and team.commanderState, team and team.commander
    if state and tank and IsValid(tank) then EndFight(state, tank) end
end

return M
