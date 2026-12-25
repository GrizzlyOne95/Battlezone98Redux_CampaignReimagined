-- The kit cockpits' instruments show the player's own ship: hull, ammunition, speed, turn, engine heat, selected
-- hardpoints and weapon types, target lock and what the ship's radar can see. The cabins move by themselves (Shaders/CR_cockpit_live.hlsl,
-- Materials/CR_cockpit_live.material); this only overwrites the shader's ship* values, so without EXU they move for show.
-- Display only: nothing here changes the ship, and a hidden enemy is never drawn.
-- Material values outlive a mission, so PersistentConfig calls Reset when it ends.
local Live = {}

local MATERIALS = { a = "CRV/NSDFCockpitKitLive", s = "CRV/CCACockpitKitLive", c = "CRV/CRACockpitKitLive", b = "CRV/BlackDogCockpitKitLive" }
-- Same order as TILES in Tools/CockpitsAndRigs/livelayer.py: six captions of two bits to a number.
local TILES = { "CANNON", "ROCKET", "MORTAR", "SPECIAL", "ARMED", "SAFE", "LOCK", "HEAT", "BRAKE", "COMM", "LAMPS", "COOLANT",
    "ENG L", "ENG R", "HULL", "AMMO", "HARD1", "HARD2", "HARD3", "HARD4", "HARD5" }
local OFF, ON, BLINK = 0, 1, 2
local WEAPON_TILE = { C = "CANNON", R = "ROCKET", M = "MORTAR", S = "SPECIAL" }
local COSMETIC = {
    shipState = { 1, 1, 0, 0 }, shipDials = { 0, 0, 0, 0 }, shipSystems = { 1, 1, 1, 0 }, shipTiles = { 0, 0, 0, 0 },
    shipDamage = { 0, 0, 0, 0 }, shipSpark = { 0, 0, 0, 0 },
    shipRadar0 = { 90, 90, 90, 90 }, shipRadar1 = { 90, 90, 90, 90 }, shipRadar2 = { 90, 90, 90, 90 }, shipRadar3 = { 90, 90, 90, 90 },
}
local NONE = 90                 -- a radar slot with no contact
local ENEMY = 4                 -- added to a contact's right value
local HULL_LOW, AMMO_LOW = 0.35, 0.20
local HEAT_RED = 10 / 12        -- the TEMP dial's red mark
local SEND_PERIOD = 0.05        -- seconds between shader updates
local LIST_PERIOD = 0.5         -- seconds between radar sweeps
local CONTACTS = 8              -- as many as the shader has room for
local STEPS = 128               -- values are rounded to this, so a still ship sends nothing

local touched = {}              -- materials that hold real values
local ship = nil                -- the player's craft and its smoothed readings

local function clamp(v, a, b) return v < a and a or v > b and b or v end

local function get(fn, default, ...)
    if type(fn) ~= "function" then return default end
    local ok, value = pcall(fn, ...)
    if ok and value ~= nil then return value end
    return default
end

local function send(exu, material, name, a, b, c, d)
    local ok, changed = pcall(exu.SetMaterialShaderVector, material, name, a, b, c, d)
    return ok and changed ~= nil and changed ~= false and changed ~= 0
end

local function push(exu, name, a, b, c, d)
    local key = a .. "," .. b .. "," .. c .. "," .. d
    if ship.sent[name] == key then return end
    -- a faction's shader may lack a value its panels do not show: once shipState is taken, a refusal means just that
    if send(exu, ship.material, name, a, b, c, d) then ship.ready = true; touched[ship.material] = true end
    if ship.ready then ship.sent[name] = key end
end

local function round(v) return math.floor(v * STEPS + 0.5) / STEPS end

local function board(player)
    local odf = tostring(get(GetOdf, "", player)):lower()
    local s = { handle = player, material = MATERIALS[odf:sub(1, 1)], sent = {}, contacts = {}, nextSend = 0, nextList = 0, weapons = {}, topSpeed = 25, sag = 0 }
    if type(OpenODF) == "function" then
        local ok, file = pcall(OpenODF, odf)
        if ok and file then
            for slot = 1, 5 do
                local hard = tostring(get(GetODFString, "", file, "GameObjectClass", "weaponHard" .. slot, ""))
                s.weapons[slot] = WEAPON_TILE[(hard:upper():match("^G(%a)")) or ""]
            end
            for _, section in ipairs({ "HoverCraftClass", "WalkerClass", "TrackedVehicleClass" }) do
                local speed = tonumber(get(GetODFFloat, 0, file, section, "velocForward", 0)) or 0
                if speed > 1 then s.topSpeed = speed break end
            end
        end
    end
    return s
end

local function selectedSlots(exu, player)
    local info = get(exu.GetWeaponSelectionInfo, nil, player)
    local mask = type(info) == "table" and tonumber(info.selectedMountedMask) or 0
    if mask <= 0 then mask = tonumber(get(exu.GetSelectedWeaponMask, 0, player)) or 0 end
    local slots = {}
    for slot = 1, 5 do slots[slot] = math.floor(mask / 2 ^ (slot - 1)) % 2 == 1 end
    return slots, mask > 0
end

-- Terrain between the two hides a contact, as it does from the game's own radar.
local function clearLine(from, to)
    if type(GetTerrainHeightAndNormal) ~= "function" then return false end
    local steps = clamp(math.ceil(math.sqrt((to.x - from.x) ^ 2 + (to.z - from.z) ^ 2) / 12), 8, 40)
    for i = 1, steps - 1 do
        local t = i / steps
        local x, y, z = from.x + (to.x - from.x) * t, from.y + 3 + (to.y - from.y) * t, from.z + (to.z - from.z) * t
        if (tonumber(get(GetTerrainHeightAndNormal, 1e9, SetVector(x, y, z))) or 1e9) > y then return false end
    end
    return true
end

local function hiddenByDevice(h)
    for slot = 0, 4 do
        if tostring(get(GetWeaponClass, "", h, slot)):lower():sub(1, 6) == "gredfl" then return true end
    end
    return false
end

local function listContacts(player, range)
    local here, found = GetPosition(player), {}
    local mine = GetTeamNum(player)
    for h in ObjectsInRange(range, here) do
        if h ~= player and get(IsCraft, false, h) and not get(IsPerson, false, h) and get(IsAlive, true, h) then
            local team = get(GetPerceivedTeam, 0, h)
            if team ~= 0 then
                local friend = team == mine or get(IsTeamAllied, false, mine, team)
                if friend or not (get(IsCloaked, false, h) or hiddenByDevice(h)) then
                    found[#found + 1] = { h = h, enemy = not friend, far = GetDistance(player, h) }
                end
            end
        end
    end
    -- enemies first: a crowd of friends must not push them off the scope
    table.sort(found, function(a, b) if a.enemy ~= b.enemy then return a.enemy end return a.far < b.far end)
    local shown = {}
    for _, c in ipairs(found) do
        if #shown == CONTACTS then break end
        if not c.enemy or clearLine(here, GetPosition(c.h)) then shown[#shown + 1] = c end
    end
    return shown
end

local function radar(exu, player, now)
    local range = tonumber(get(exu.GetRadarRange, 0, player)) or 0
    if range < 1 then      -- no scanner, or a blinded one: an empty scope
        ship.contacts, ship.nextList = {}, 0
    elseif now >= ship.nextList or ship.nextList - now > LIST_PERIOD then
        ship.nextList = now + LIST_PERIOD
        ship.contacts = get(listContacts, {}, player, range)
    end
    local m = GetTransform(player)
    local fx, fz = m.front_x, m.front_z
    local n = math.max(math.sqrt(fx * fx + fz * fz), 1e-4)
    fx, fz = fx / n, fz / n
    local v, k = {}, 0
    for _, c in ipairs(ship.contacts) do
        local p = get(IsValid, false, c.h) and not (c.enemy and get(IsCloaked, false, c.h)) and GetPosition(c.h)
        if p then
            local dx, dz = (p.x - m.posit_x) / range, (p.z - m.posit_z) / range
            if dx * dx + dz * dz < 1 then
                v[k + 1] = round(dx * fz - dz * fx) + (c.enemy and ENEMY or 0)
                v[k + 2] = round(dx * fx + dz * fz)
                k = k + 2
            end
        end
    end
    for i = 0, 3 do
        push(exu, "shipRadar" .. i, v[i * 4 + 1] or NONE, v[i * 4 + 2] or NONE, v[i * 4 + 3] or NONE, v[i * 4 + 4] or NONE)
    end
end

local function readings(exu, player, now)
    local s = ship
    local dt = clamp(now - (s.last or now), 0, 0.5)
    s.last = now
    local hull = clamp(tonumber(get(GetHealth, 1, player)) or 1, 0, 1)
    local hasAmmo = (tonumber(get(GetMaxAmmo, 0, player)) or 0) > 0
    local ammo = hasAmmo and clamp(tonumber(get(GetAmmo, 1, player)) or 1, 0, 1) or 1
    local velocity, omega = get(GetVelocity, nil, player), get(GetOmega, nil, player)
    local speed = velocity and clamp(math.sqrt(velocity.x ^ 2 + velocity.y ^ 2 + velocity.z ^ 2) / s.topSpeed, 0, 1) or 0
    local turn = omega and clamp(omega.y / 1.5, -1, 1) or 0

    -- needles have weight: they follow, they do not jump
    local function follow(name, value, seconds)
        local old = s[name] or value
        s[name] = old + (value - old) * (1 - math.exp(-dt / seconds))
        return s[name]
    end
    -- the electrics sag when a gun fires or a hit lands, then recover
    s.sag = s.sag * math.exp(-dt / 0.4)
    if s.lastAmmo and ammo < s.lastAmmo - 1e-4 then s.sag = math.max(s.sag, 0.10) end
    if s.lastHull and hull < s.lastHull - 1e-3 then s.sag = math.max(s.sag, 0.32) end
    s.lastAmmo, s.lastHull = ammo, hull

    local shownSpeed, shownTurn = follow("speed", speed, 0.25), follow("turn", turn, 0.2)
    local heat = follow("heat", 0.33 + 0.35 * speed + 0.32 * (1 - hull), 2.5)
    local cool = clamp(1.15 - heat * 0.75, 0.05, 1)
    local talking = false
    local okS, subtitles = pcall(require, "ScriptSubtitles")
    if okS and type(subtitles) == "table" then talking = get(subtitles.IsActive, false) == true end
    local radio = talking and (0.55 + 0.4 * math.abs(math.sin(now * 7.3) * math.sin(now * 3.1))) or 0.8
    local fourth = s.material == MATERIALS.c and 0.86 or 0.45 + 0.5 * shownSpeed      -- CRA prints a fuel row there, the others a pump

    push(exu, "shipState", round(hull), round(ammo), round(shownSpeed), 1)
    push(exu, "shipDials", round(clamp(heat, 0, 1)), round(0.08 + 0.67 * follow("press", ammo, 0.5)), round(0.8 * follow("oil", hull, 0.8)), round(0.70 - s.sag))
    push(exu, "shipSystems", round(cool), round(fourth), round(radio), round(shownTurn))

    local slots, armed = selectedSlots(exu, player)
    armed = armed and ammo > 0
    local target = get(GetUserTarget, nil)
    local lit = {
        ARMED = armed and ON or OFF, SAFE = armed and OFF or ON,
        LOCK = target and get(IsValid, false, target) and ON or OFF,
        HEAT = heat > HEAT_RED and ON or OFF, BRAKE = speed < 0.03 and ON or OFF,
        COMM = talking and BLINK or ON, LAMPS = ON,
        COOLANT = heat > HEAT_RED and BLINK or OFF,
        ["ENG L"] = hull < 0.25 and BLINK or hull < 0.50 and ON or OFF,
        ["ENG R"] = hull < 0.30 and BLINK or OFF,
        HULL = hull < HULL_LOW and BLINK or OFF, AMMO = ammo < AMMO_LOW and BLINK or OFF,
    }
    for slot = 1, 5 do
        if slots[slot] then
            lit["HARD" .. slot] = ON        -- the numbered key of this hardpoint
            if s.weapons[slot] then lit[s.weapons[slot]] = ON end
        end
    end
    local packed = { 0, 0, 0, 0 }
    for i, name in ipairs(TILES) do
        local number, place = math.floor((i - 1) / 6) + 1, (i - 1) % 6
        packed[number] = packed[number] + (lit[name] or OFF) * 4 ^ place
    end
    push(exu, "shipTiles", packed[1], packed[2], packed[3], packed[4])
end

-- The cabin's lights flicker, soot over and arc when the hull is failing (CRSurfaceEffects); the instruments follow.
local function damage(exu, player)
    local surface = package.loaded.CRSurfaceEffects
    if type(surface) ~= "table" or type(surface.CockpitDamage) ~= "function" then return end
    local ok, hurt, critical, clock, brown, spark = pcall(surface.CockpitDamage, player)
    if not ok or not hurt or (hurt < 0.002 and brown <= 0) then hurt, critical, clock, brown, spark = 0, 0, 0, 0, nil end
    push(exu, "shipDamage", hurt, critical, clock, brown)
    if spark and spark[1] > 0 then push(exu, "shipSpark", spark[1], spark[2], spark[3], spark[4]) else push(exu, "shipSpark", 0, 0, 0, 0) end
end

function Live.Update(exu)
    if type(exu) ~= "table" or type(exu.SetMaterialShaderVector) ~= "function" then return end
    local player = GetPlayerHandle()
    if not player or not IsValid(player) or IsPerson(player) then ship = nil return end
    if not ship or ship.handle ~= player then ship = board(player) end
    if not ship.material then return end
    local now = GetTime()
    if ship.ready then damage(exu, player) end      -- every frame, in step with the cabin
    if now < ship.nextSend and ship.nextSend - now <= SEND_PERIOD then return end
    ship.nextSend = now + SEND_PERIOD
    readings(exu, player, now)
    radar(exu, player, now)
end

-- Back to moving for show: material values stay in the engine after the mission's Lua is gone.
function Live.Reset(exu)
    ship = nil
    if type(exu) ~= "table" or type(exu.SetMaterialShaderVector) ~= "function" then return end
    for material in pairs(touched) do
        for name, v in pairs(COSMETIC) do send(exu, material, name, v[1], v[2], v[3], v[4]) end
    end
    touched = {}
end

return Live
