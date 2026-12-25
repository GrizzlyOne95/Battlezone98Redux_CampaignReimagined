-- aiGadgets: the special weapons a Strategy Simulator AI uses as a player would (issues 917, 918).
-- It buys RED Field or Phantom VIR when the enemy keeps using missiles, fires the Thumper to spoil
-- the enemy player's aim, and drops a Solar Flare when a heat missile is coming.
-- Saved state is in team.gadgetState (plain values and handles).
local aiCore = require("aiCore")
local M = {}

M.HALF_LIFE = 90.0          -- s in which the missile score halves
M.THRESHOLD = 6.0           -- score that is "steady use"
M.SCORE_CAP = 12.0
M.CRAFT_RATE = 0.05         -- score per s for each known enemy missile craft
M.CRAFT_COUNTED = 3
M.SPARE = 10                -- scrap left after buying
M.MAX_TANKS, M.TRIES = 2, 3
M.PICKUP_TIME, M.RETRY = 60.0, 45.0
M.THUMP_RANGE = 60.0        -- the shock travels at 25 m/s: further off it is easy to leave
M.THUMP_FACING = 0.9        -- cosine
M.THUMP_HOLD, M.THUMP_COOLDOWN = 1.5, 8.0  -- shotDelay is 3 s, so one hold is one shot
M.THUMP_AMMO = 700          -- a shot costs 200 of 1500: keep some for the guns
M.FLARE_HOLD = 1.5          -- shotDelay is 2 s: one flare
M.FLARE_COOLDOWN, M.FLARE_LIFE, M.FLARE_MAX = 10.0, 10.0, 3

local FIELD = { radar = "gredfld", other = "gphantom" }

local function Alive(h) return h ~= nil and IsValid(h) and IsAlive(h) end
local function Clean(text) return string.lower((string.gsub(tostring(text or ""), "%z.*", ""))) end
local function Odf(h) return Clean(GetOdf(h)) end
local function Log(team, text) print("[aiGadgets] team " .. team.teamNum .. " " .. text) end
local function Human(h) return aiCore.IsHumanCraft(h) end
local function Mask(h, weapon) return aiCore.GetWeaponMask(h, weapon) end -- hardpoint bit of a carried weapon

local function State(team)
    local state = team.gadgetState
    if not state then
        state = { score = 0.0, radar = 0.0, other = 0.0, tries = {}, tanks = {}, thumped = {}, flares = {} }
        team.gadgetState = state
    end
    return state
end

----------------------------------------------------------------------------------
-- What the enemy uses
----------------------------------------------------------------------------------
local function Note(state, threatType, amount)
    state.score = math.min(state.score + amount, M.SCORE_CAP)
    local kind = threatType == "radar" and "radar" or "other"
    state[kind] = math.min(state[kind] + amount, M.SCORE_CAP)
end

-- Missiles already counted, by team number then ordnance handle. Not saved: ordnance is not either.
local counted = {}

-- aiCore's own ordnance hooks fill both tables; each missile at one of ours counts once.
local function NoteMissiles(team, state)
    local threats, allocations = aiCore.TrackedOrdnanceThreats or {}, aiCore.TrackedMissileAllocations or {}
    local seen = counted[team.teamNum]
    if not seen then
        seen = {}
        counted[team.teamNum] = seen
    end
    for ordnance in pairs(seen) do
        if not threats[ordnance] and not allocations[ordnance] then seen[ordnance] = nil end
    end
    for _, list in ipairs({ threats, allocations }) do
        for ordnance, entry in pairs(list) do
            local target, shooter = entry.target, entry.shooter
            if not seen[ordnance] and Alive(target) and GetTeamNum(target) == team.teamNum
                and IsValid(shooter) and not IsTeamAllied(team.teamNum, GetTeamNum(shooter)) then
                seen[ordnance] = true
                Note(state, entry.threatType or aiCore.GetMissileThreatType(entry.odf), 1.0)
            end
        end
    end
end

local missileCraft
local function IsMissileCraft(h)
    if not missileCraft then
        missileCraft = {}
        for _, units in pairs(aiCore.Units) do
            if units.rockettank then missileCraft[Clean(units.rockettank)] = true end
            if units.bomber then missileCraft[Clean(units.bomber)] = true end
        end
    end
    local threatType = aiCore.GetMissileThreatTypeFromHandle(h)
    return threatType ~= nil or missileCraft[Odf(h)] == true, threatType
end

local function NoteCraft(team, state, dt)
    local n = 0
    for enemy = 1, 15 do
        if enemy ~= team.teamNum and not IsTeamAllied(team.teamNum, enemy) then
            for _, h in ipairs(aiCore.GetCachedTeamCraft(enemy)) do
                if n < M.CRAFT_COUNTED and Alive(h) and team:Knows(h) then
                    local uses, threatType = IsMissileCraft(h)
                    if uses then
                        n = n + 1
                        Note(state, threatType, M.CRAFT_RATE * dt)
                    end
                end
            end
        end
    end
end

----------------------------------------------------------------------------------
-- Buying a field
----------------------------------------------------------------------------------
local function HasField(h) return Mask(h, { "gredfld", "gphantom" }) > 0 end

-- "empty", "used" (holds another special) or nil (no special hardpoint).
local hardpoints = {}
local function SpecialSlot(h)
    local name = Odf(h)
    local slots = hardpoints[name]
    if not slots then
        slots = {}
        local odf = OpenODF(name .. ".odf")
        for i = 0, 4 do
            local point = odf and Clean(GetODFString(odf, "GameObjectClass", "weaponHard" .. (i + 1), "")) or ""
            if point:sub(1, 2) == "gs" then slots[#slots + 1] = i end
        end
        hardpoints[name] = slots
    end
    local used
    for _, slot in ipairs(slots) do
        if Clean(GetWeaponClass(h, slot)) == "" then return "empty" end
        used = "used"
    end
    return used
end

local function SquadTanks(team)
    local out = {}
    for _, squad in ipairs(team.squads or {}) do
        if squad.leader then out[#out + 1] = squad.leader end
        for _, h in ipairs(squad.members or {}) do
            if h ~= squad.leader then out[#out + 1] = h end
        end
    end
    for _, h in ipairs(team.pool or {}) do out[#out + 1] = h end
    return out
end

local function PickTank(team)
    local units, commander = aiCore.Units[team.faction] or {}, team:GetCommander()
    local fallback
    for _, h in ipairs(SquadTanks(team)) do
        if Alive(h) and h ~= commander and IsAliveAndPilot(h) and not Human(h) and GetTeamNum(h) == team.teamNum
            and (Odf(h) == Clean(units.tank) or Odf(h) == Clean(units.lighttank)) and not HasField(h) then
            local slot = SpecialSlot(h)
            if slot == "empty" then return h end
            if slot then fallback = fallback or h end
        end
    end
    return fallback
end

-- The Armory's own list says which item holds a weapon: stock and CR name the items differently.
local stock = {}
local function ArmorySpecial(armory, weapon)
    local name = Odf(armory)
    if not stock[name] then
        local items, odf = {}, OpenODF(name .. ".odf")
        for i = 1, 10 do
            local item = odf and Clean(GetODFString(odf, "ArmoryClass", "specialItem" .. i, "")) or ""
            local file = item ~= "" and OpenODF(item .. ".odf")
            if file then
                items[Clean(GetODFString(file, "WeaponPowerupClass", "weaponName", ""))] =
                    { item = item, cost = GetODFInt(file, "GameObjectClass", "scrapCost", 0) or 0 }
            end
        end
        stock[name] = items
    end
    return stock[name][weapon]
end

local function AddUser(team, key, h, mask)
    local users = team.weaponMgr and team.weaponMgr[key]
    if not users then return nil end
    for _, user in ipairs(users) do
        if user.handle == h then
            user.mask = mask
            return user
        end
    end
    local user = { handle = h, mask = mask }
    users[#users + 1] = user
    return user
end

-- WeaponManager only registers a unit once, when it appears: enter the new field by hand.
local function Register(team, state, h)
    local mask = Mask(h, { "gredfld", "gphantom" })
    AddUser(team, "fieldUsers", h, mask)
    local thumpers = team.weaponMgr and team.weaponMgr.thumperUsers or {}
    for i = #thumpers, 1, -1 do
        -- The field may have taken the Thumper's hardpoint.
        if thumpers[i].handle == h and Mask(h, { "gquake" }) == 0 then table.remove(thumpers, i) end
    end
    state.tanks[#state.tanks + 1] = { h = h }
end

local function Pickup(team, state, now)
    local order = state.order
    local tank, item = order.tank, team.gadgetItem
    if item and not order.seen and IsValid(item) and Alive(tank) then
        order.seen, order.until_ = true, now + 45.0 + GetDistance(tank, item) / 8.0
    end
    local done = Alive(tank) and Mask(tank, { order.weapon }) > 0
    local failed = not Alive(tank) or now >= order.until_
    if done or failed then
        state.order, team.gadgetItem, team.gadgetItemOdf = nil, nil, nil
        if Alive(tank) and order.seen then Stop(tank, 0) end
        if done then
            state.tries[order.item] = 0
            Register(team, state, tank)
            Log(team, Odf(tank) .. " now carries " .. order.weapon)
        else
            state.nextBuy = now + M.RETRY
            Log(team, "gave up on " .. order.item)
        end
    elseif item and IsValid(item) and now >= (order.nextOrder or 0.0) then
        order.nextOrder = now + 3.0
        aiCore.Fetching = aiCore.Fetching or {}
        aiCore.Fetching[tank] = now + 5.0 -- aiMarch leaves it alone meanwhile
        -- Not GET_WEAPON: with that the engine only crawls and never gets there.
        local goal = aiCore.ItemLanded(order, item) and GetPosition(item) or order.spot or GetPosition(item)
        aiCore.TrySetCommand(tank, aiCore.AiCommand.GO, 1, nil, goal, nil, nil,
            { minInterval = 0.5, overrideProtected = true })
    end
end

local function Buy(team, state, now)
    for i = #state.tanks, 1, -1 do
        local h = state.tanks[i].h
        if not Alive(h) or GetTeamNum(h) ~= team.teamNum or not HasField(h) then table.remove(state.tanks, i) end
    end
    if state.order then return Pickup(team, state, now) end
    if state.score < M.THRESHOLD or now < (state.nextBuy or 0.0) or #state.tanks >= M.MAX_TANKS then return end
    -- The commander's gun comes first: the Armory does one job at a time.
    if team.commanderItem or not team.firstSquadReady or team:IsReplacingFactory() then return end
    local armory = GetArmoryHandle(team.teamNum)
    if not Alive(armory) or not CanBuild(armory) then return end
    local weapon = state.radar > state.other and FIELD.radar or FIELD.other
    local special = ArmorySpecial(armory, weapon)
    if not special or (state.tries[special.item] or 0) >= M.TRIES then return end
    local tank = PickTank(team)
    if not tank then return end
    local left = team:LeftoverWeapon(special.item, tank)
    if not left and GetScrap(team.teamNum) < special.cost + M.SPARE then return end
    state.tries[special.item] = (state.tries[special.item] or 0) + 1
    state.order = { item = special.item, weapon = weapon, tank = tank, until_ = now + M.PICKUP_TIME }
    if left then
        team.gadgetItem, team.gadgetItemOdf = left, nil
        return
    end
    state.order.spot = GetPosition(tank)
    team.gadgetItem, team.gadgetItemOdf = nil, special.item -- aiCore's AddObject hands the item over
    team:OrderWeapon(armory, special.item, tank)
    Log(team, "orders " .. special.item .. " for " .. Odf(tank) .. " (score " .. math.floor(state.score) .. ")")
end

-- A missile reaction (aiCore.TryUseMissileCountermeasure) leaves the field as the only weapon, and
-- the game has no way to ask which weapon is selected: go by when it was last used.
local function RestoreGuns(team, state, now)
    for _, entry in ipairs(state.tanks) do
        local used = aiCore.CountermeasureState and aiCore.CountermeasureState[entry.h]
        local ready = used and used.nextFieldTime or 0.0 -- 3.5 s after the last use
        if ready > 0.0 and entry.restored ~= ready and now >= ready + 6.5 then
            entry.restored = ready
            team:ResetWeaponMask(entry.h)
        end
    end
end

----------------------------------------------------------------------------------
-- Thumper
----------------------------------------------------------------------------------
local function Recent(list, h, now, age)
    for i = #list, 1, -1 do
        local e = list[i]
        if not IsValid(e.h) or now - e.at >= age or e.at > now then table.remove(list, i)
        elseif e.h == h then return true end
    end
    return false
end

local function Retaliating(team, h)
    local states = team.weaponMgr and team.weaponMgr.retaliationState
    return states ~= nil and states[h] ~= nil
end

-- The enemy player's craft if seen just now.
local function PlayerTank(team)
    local foe, _, age = team:EnemyPlayer()
    if foe and age < 2.0 and Alive(foe) and IsCraft(foe) then return foe end
    return nil
end

local function CanThump(team, state, h, foe, now)
    local mask = Mask(h, { "gquake" })
    if mask == 0 or Recent(state.thumped, h, now, M.THUMP_COOLDOWN) then return nil end
    if GetDistance(h, foe) > M.THUMP_RANGE or GetCurAmmo(h) < M.THUMP_AMMO then return nil end
    local m, a, b = GetTransform(h), GetPosition(h), GetPosition(foe)
    local dx, dz = b.x - a.x, b.z - a.z
    local length = math.sqrt(dx * dx + dz * dz)
    if length < 1.0 or (dx * m.front_x + dz * m.front_z) / length < M.THUMP_FACING then return nil end
    return mask
end

-- Only one tank of the team thumps at a time.
local function Thumping(state, now)
    local t = state.thumping
    if t and now < t.until_ and t.until_ - now <= M.THUMP_HOLD and Alive(t.h) then return t end
    state.thumping = nil
    return nil
end

local function StartThump(team, state, h, now)
    state.thumping = { h = h, until_ = now + M.THUMP_HOLD }
    state.thumped[#state.thumped + 1] = { h = h, at = now }
    Log(team, Odf(h) .. " fires its Thumper at the player")
end

-- For aiCommander, which fires for itself: the mask to hold while this returns one, else nil.
function M.WantsThumper(team, tank, foe)
    if not (team and team.Config and team.Config.humanRules) or not Alive(tank) then return nil end
    local now, state = GetTime(), State(team)
    local active = Thumping(state, now)
    if active then return active.h == tank and Mask(tank, { "gquake" }) or nil end
    if foe ~= PlayerTank(team) or not foe then return nil end
    local mask = CanThump(team, state, tank, foe, now)
    if mask then StartThump(team, state, tank, now) end
    return mask
end

-- The engine fires the selected weapon at what the unit attacks, so only units attacking the player.
-- The user is marked active, so WeaponManager:UpdateThumpers owns the mask and puts it back.
local function Thump(team, state, now)
    if Thumping(state, now) then return end
    local foe = PlayerTank(team)
    if not foe then return end
    local commander = team:GetCommander()
    for _, user in ipairs(team.weaponMgr and team.weaponMgr.thumperUsers or {}) do
        local h = user.handle
        if Alive(h) and h ~= commander and not Human(h) and not user.active and not Retaliating(team, h)
            and GetCurrentCommand(h) == aiCore.AiCommand.ATTACK and GetCurrentWho(h) == foe then
            local mask = CanThump(team, state, h, foe, now)
            if mask then
                user.mask, user.active, user.holdUntil = mask, true, now + M.THUMP_HOLD
                SetWeaponMask(h, mask)
                return StartThump(team, state, h, now)
            end
        end
    end
end

----------------------------------------------------------------------------------
-- Flares
----------------------------------------------------------------------------------
-- Only heat missiles retarget every frame to the brightest thing ahead, and a Solar Flare
-- (heatSignature 100, a tank 1.2) is that. Image and radar missiles keep their target.
local function Decoys(team, state, now)
    for _, threat in pairs(aiCore.TrackedOrdnanceThreats or {}) do
        local h = threat.target
        if threat.threatType == "heat" and Alive(h) and GetTeamNum(h) == team.teamNum and IsCraft(h)
            and not Human(h) and not Retaliating(team, h) then
            local mask = Mask(h, { "gflare" })
            if mask > 0 and not Recent(state.flares, h, now, math.max(M.FLARE_COOLDOWN, M.FLARE_LIFE))
                and #state.flares < M.FLARE_MAX then
                local user = AddUser(team, "mineUsers", h, mask)
                if user then
                    user.active, user.holdUntil = true, now + M.FLARE_HOLD
                    SetWeaponMask(h, mask)
                    state.flares[#state.flares + 1] = { h = h, at = now }
                    Log(team, Odf(h) .. " drops a flare")
                end
            end
        end
    end
end

----------------------------------------------------------------------------------
-- Entry point
----------------------------------------------------------------------------------
function M.Update(team)
    if not (team and team.Config and team.Config.humanRules) then return end
    local now, state = GetTime(), State(team)
    if next(aiCore.TrackedOrdnanceThreats or {}) ~= nil or next(aiCore.TrackedMissileAllocations or {}) ~= nil then
        if now >= (state.missileAt or 0.0) or (state.missileAt or 0.0) > now + 1.0 then
            state.missileAt = now + 0.1
            NoteMissiles(team, state)
            Decoys(team, state, now)
        end
    end
    if now < (state.thinkAt or 0.0) then return end
    state.thinkAt = now + 0.5
    local dt = math.max(0.0, math.min(now - (state.scoredAt or now), 5.0))
    state.scoredAt = now
    local keep = 0.5 ^ (dt / M.HALF_LIFE)
    state.score, state.radar, state.other = state.score * keep, state.radar * keep, state.other * keep
    NoteCraft(team, state, dt)
    Buy(team, state, now)
    RestoreGuns(team, state, now)
    Thump(team, state, now)
end

return M
