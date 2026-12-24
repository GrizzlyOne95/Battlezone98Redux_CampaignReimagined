-- aiCommander: the one tank a Strategy Simulator AI starts with, played as a player would play it.
-- It fights near what it guards, dodges with EXU's vehicle control, leaves for repairs when hurt,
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
M.UNDER_FIRE = 1.5                      -- s since the last enemy hit
M.DODGE_TIME, M.DODGE_GAP = 0.7, 1.4    -- s of side step, s of normal driving in between
M.REST = 30.0                           -- s without a hit before it leaves the base unrepaired
M.UPGRADE_SPARE = 8                     -- scrap that must be left after buying a gun
M.UPGRADE_RETRY, M.UPGRADE_TRIES = 25.0, 4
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
-- Dodging
----------------------------------------------------------------------------------
local function EndDodge(state, tank, now)
    if state.dodgeUntil then
        state.dodgeUntil, state.nextDodge = nil, now + M.DODGE_GAP
        if exu and exu.ReleaseVehicleControl then pcall(exu.ReleaseVehicleControl, tank) end
    end
end

-- Side step with jets for a moment, then drive and aim normally for a moment. The stock AI does
-- the aiming, so the tank only fires in a side step while its gun already points at the target.
local function Dodge(team, state, tank, now, leaving)
    if not (exu and exu.HasVehicleControl and exu.ClaimVehicleControl and exu.SetVehicleControls) then return end
    if not state.dodgeUntil then
        if now < (state.nextDodge or 0.0) or now - GetLastEnemyShot(tank) > M.UNDER_FIRE then return end
        local ok, has = pcall(exu.HasVehicleControl)
        if not ok or not has then return end
        local called, claimed = pcall(exu.ClaimVehicleControl, tank)
        if not called or not claimed then
            state.nextDodge = now + 5.0
            return
        end
        state.dodgeUntil = now + M.DODGE_TIME
        state.dodgeSide = (state.dodgeSide or 1) * (math.random(100) <= 70 and -1 or 1)
        state.dodgeJump = math.random(100) <= 50
        state.dodges = (state.dodges or 0) + 1
        if state.dodges == 1 then Log(team, "dodges") end
    elseif now >= state.dodgeUntil then
        EndDodge(state, tank, now)
        return
    end
    local target = GetCurrentWho(tank)
    local fire, throttle = false, 1.0
    if not leaving then
        throttle = 0.3
        if Alive(target) then
            local mine, theirs, front = GetPosition(tank), GetPosition(target), GetFront(tank)
            local dx, dz = theirs.x - mine.x, theirs.z - mine.z
            local flat, len = math.sqrt(dx * dx + dz * dz), math.sqrt(front.x * front.x + front.z * front.z)
            if flat > 1.0 and len > 0.01 then
                local aim = (dx * front.x + dz * front.z) / (flat * len)
                fire = GetTeamNum(target) ~= GetTeamNum(tank) and flat < 180.0 and aim > 0.995
                if flat < 60.0 then throttle = -0.5 end
            end
        end
    end
    local called, accepted = pcall(exu.SetVehicleControls, tank, {
        strafe = state.dodgeSide, throttle = throttle, turbo = true, fire = fire,
        jump = state.dodgeJump and state.dodgeUntil - now > M.DODGE_TIME * 0.5, timeout = 0.25,
    })
    if not called or not accepted then EndDodge(state, tank, now) end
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
    if item and now < (state.itemUntil or 0.0) then
        if now >= (state.nextOrder or 0.0) then
            state.nextOrder = now + 3.0
            aiCore.TrySetCommand(tank, AiCommand.GET_WEAPON, 1, item, nil, nil, nil,
                { minInterval = 0.5, overrideProtected = true })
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
                if GetScrap(team.teamNum) < gun.cost + M.UPGRADE_SPARE then return end
                state.tries[gun.item] = (state.tries[gun.item] or 0) + 1
                state.nextUpgrade, state.itemUntil, state.nextOrder = now + M.UPGRADE_RETRY, now + M.UPGRADE_RETRY, 0.0
                team.commanderItemOdf = gun.item -- aiCore's AddObject hands the item over
                BuildAt(armory, gun.item, tank, 1)
                Log(team, "orders " .. gun.item .. ", has " .. has .. " of " .. want[1])
                return
            end
        end
    end
end

----------------------------------------------------------------------------------
-- On foot, and back in a tank
----------------------------------------------------------------------------------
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
                and GetDistance(h, recycler) < 400.0 then
                return h
            end
        end
    end
    return nil
end

local function TakeTank(team, state, tank, how)
    team.commanderPilot, team.commanderItem, team.commanderItemOdf = nil, nil, nil
    team.commanderState = {}
    aiCore.AddObject(tank)
    team:SetCommander(tank)
    Stop(tank, 0)
    Log(team, "commander drives " .. Odf(tank) .. " (" .. how .. ")")
end

local function OnFoot(team, state, now)
    if not state.lostAt then
        state.lostAt, state.mode, state.dodgeUntil = now, nil, nil
        Log(team, "lost the commander tank")
    end
    local pilot = team.commanderPilot
    if not pilot and now - state.lostAt < 10.0 then
        pilot = FindEjectedPilot(team, state)
        if pilot then
            team.commanderPilot = pilot
            Log(team, "commander is on foot")
        end
        return
    end
    if pilot then
        if Alive(pilot) then
            state.craft = team.pilotStealTarget and team.pilotStealTarget[pilot] or state.craft
        elseif Alive(state.craft) and GetTeamNum(state.craft) == team.teamNum and IsAliveAndPilot(state.craft) then
            return TakeTank(team, state, state.craft, "taken")
        else
            team.commanderPilot, pilot = nil, nil
            state.lostAt = now
            Log(team, "commander died on foot")
        end
    end
    -- A living pilot must walk home first.
    local recycler = GetRecyclerHandle(team.teamNum)
    if pilot and now - state.lostAt < M.ON_FOOT_MAX
        and not (Alive(recycler) and GetDistance(pilot, recycler) < 150.0) then return end
    if now >= (state.nextSearch or 0.0) then
        state.nextSearch = now + 2.0
        local tank = FindSpareTank(team)
        if tank then TakeTank(team, state, tank, "from the base") end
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

    if now >= (state.ejectAt or 0.0) then
        state.ejectAt = now + 10.0
        -- A player always ejects. Again now and then: a loaded game may have forgotten it.
        if exu and exu.SetPersonEjectRatio then pcall(exu.SetPersonEjectRatio, tank, 1.0) end
    end
    Dodge(team, state, tank, now, state.mode ~= nil)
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
    if state and tank and IsValid(tank) then EndDodge(state, tank, GetTime()) end
end

return M
