-- aiCore.lua
---@diagnostic disable: lowercase-global
-- Consolidated AI System for Battlezone 98 Redux
-- Combines functionality from pilotMode, autorepair, aiFacProd, aiRecProd, aiBuildOS, and aiSpecial
-- Supported Factions: NSDF, CCA, CRA, BDOG
--
-- Performance & Logic Audit 2025:
-- 1. Optimized unit tracking (IsTracked) using O(1) set-based lookups.
-- 2. Implemented Geyser Caching to eliminate expensive full-world scans during resource discovery.
-- 3. Added Time-Slicing to stagger high-frequency manager updates across multiple frames.
-- 4. Localized core API and math functions to minimize global lookup overhead.
-- 5. Hardened resource logic (IsGeyserOpen) and improved special behaviors (Armory Suicide).

local DiffUtils = require("DiffUtils")

-- Localize frequently used globals for performance optimization.
-- This reduces the cost of looking up functions in the global environment during tight loops.
local GetTime = GetTime
local GetTimeStep = GetTimeStep
local IsValid = IsValid
local IsAlive = IsAlive
local IsCraft = IsCraft
local IsBuilding = IsBuilding
local IsPerson = IsPerson
local GetTeamNum = GetTeamNum
local GetDistance = GetDistance
local GetPosition = GetPosition
local SetVector = SetVector
local GetOdf = GetOdf
local GetClassLabel = GetClassLabel
local GetClassSig = GetClassSig
local GetLabel = GetLabel
local GetCurrentCommand = GetCurrentCommand
local GetCurrentWho = GetCurrentWho
local SetCommand = SetCommand
local IsDeployed = IsDeployed
local AddScrap = AddScrap
local AddHealth = AddHealth
local AddAmmo = AddAmmo
local GetCurHealth = GetCurHealth
local GetMaxHealth = GetMaxHealth
local GetCurAmmo = GetCurAmmo
local GetMaxAmmo = GetMaxAmmo
local GetPlayerHandle = GetPlayerHandle
local GetRecyclerHandle = GetRecyclerHandle
local GetFactoryHandle = GetFactoryHandle
local GetNearestEnemy = GetNearestEnemy
local GetNearestBuilding = GetNearestBuilding
local GetNearestObject = GetNearestObject
local IsOdf = IsOdf
local IsTeamAllied = IsTeamAllied
local ObjectsInRange = ObjectsInRange
local AllObjects = AllObjects

-- Localize table and math
local tinsert = table.insert
local tremove = table.remove
local mmax = math.max
local mmin = math.min
local mfloor = math.floor

-- Optional native-tactics bridge (per-unit standoff/retarget knobs via exu+OpenShim).
-- Everything degrades gracefully when the module or the native API is absent.
local aiNativeOk, aiNative = pcall(require, "aiNative")
if not aiNativeOk then aiNative = nil end

-- Polyfills

---@diagnostic disable-next-line: undefined-global
local bit = bit
if not bit then
    -- Minimal bitwise operations for float parsing (if native bit lib missing)
    bit = {}
    function bit.band(a, b)
        local r = 0
        local p = 1
        for i = 1, 32 do
            local ra, rb = a % 2, b % 2
            if ra == 1 and rb == 1 then r = r + p end
            a, b, p = (a - ra) / 2, (b - rb) / 2, p * 2
        end
        return r
    end

    function bit.lshift(a, b) return math.floor(a * (2 ^ b)) end

    function bit.rshift(a, b) return math.floor(a / (2 ^ b)) end
end

----------------------------------------------------------------------------------
-- INTEGRATED UTILITY
----------------------------------------------------------------------------------
local utility = {}
utility.ClassLabel = {
    HOWITZER = "howitzer",
    APC = "apc",
    MINELAYER = "minelayer",
    TURRET = "turret",          -- Stationary (Gun Towers)
    TURRET_TANK = "turrettank", -- Mobile
    SCAVENGER = "scavenger",
    TUG = "tug",
    WINGMAN = "wingman",
    WALKER = "walker",
    PERSON = "person",
    SCRAP = "scrap",
    BUILDING = "i76building",
    RECYCLER = "recycler",
    FACTORY = "factory",
    ARMORY = "armory",
    CONSTRUCTOR = "constructionrig",
    BARRACKS = "barracks",
    POWERPLANT = "powerplant",
    SUPPLY_DEPOT = "supplydepot",
    REPAIR_DEPOT = "repairdepot",
    BUILDING_RADAR_SAFE = "i76building2", -- Prop buildings that don't ping on radar
    SPECIAL_ITEM = "specialitem",         -- Dummy special weapon for scripting
    POWERUP_GENERIC = "powerup",          -- Generic powerup (no pickup/reject sounds)
    DROPOFF = "dropoff",                  -- Inert powerup useful for scripting
    SIGN = "i76sign",                     -- Small building/prop type (pylons)
    CAMERA_POD = "camerapod",
    SPRAYBOMB = "spraybomb",              -- Deployed splinter mortar
    SCRAP_SILO = "scrapsilo"
}

-- Clean strings of null padding (Engine Bug Fix)
function utility.CleanString(s)
    if not s then return "" end
    local s2 = string.gsub(s, "%z", "")
    return s2
end

---@diagnostic disable-next-line: undefined-global
local exu = exu

-- Gets the mass of the given object (most ships default to 1750 KG).
-- File-local on purpose: aiCore must never shadow an engine/EXU global.
local function GetMass(h)
    if exu and exu.GetMass then
        return exu.GetMass(h)
    end
    return 1750
end

-- Sets the mass of the given object. This affects collisions and knockback.
local function SetMass(h, m)
    if exu and exu.SetMass then
        exu.SetMass(h, m)
    end
end

-- Evaluate whether a given target can be sniped
local function CanSnipeUncached(h)
    if not IsValid(h) then return false end
    local cls = string.lower(utility.CleanString(GetClassLabel(h)))
    local isTurret = string.find(cls, "turret", 1, true) ~= nil
    local isTurretTank = string.find(cls, "turrettank", 1, true) ~= nil
    local isStationaryTurret = isTurret and not isTurretTank
    local isDeployedTurretTank = isTurretTank and IsDeployed(h)
    if IsCraft(h) and
        not string.find(cls, "walker") and
        not string.find(cls, "recycler") and
        not string.find(cls, "factory") and
        not string.find(cls, "armory") and
        not string.find(cls, "constructionrig") and
        not isStationaryTurret and
        not isDeployedTurretTank and
        not string.find(string.lower(GetOdf(h)), "hvsat") and
        not string.find(cls, "sav") then
        return true
    end
    return false
end

-- Cached per target for one second: every pilot of every team asks about the same craft each tick.
local canSnipeCache = { stamp = nil, map = {} }
function utility.CanSnipe(h)
    if not IsValid(h) then return false end
    local stamp = math.floor(GetTime())
    if canSnipeCache.stamp ~= stamp then
        canSnipeCache.stamp, canSnipeCache.map = stamp, {}
    end
    local cached = canSnipeCache.map[h]
    if cached == nil then
        cached = CanSnipeUncached(h)
        canSnipeCache.map[h] = cached
    end
    return cached
end

-- Stock pilot identity is based on the stock pilot ODF family and its
-- weaponName1 = "handgun" definition. Soldiers use gtminig/gtminis instead.
function utility.IsPilotPerson(h)
    if not IsValid(h) or not IsPerson(h) then return false end

    local odf = string.lower(utility.CleanString(GetOdf(h)))
    if string.find(odf, "spilo", 1, true) then
        return true
    end

    for slot = 0, 1 do
        local weapon = string.lower(utility.CleanString(GetWeaponClass(h, slot)))
        if string.find(weapon, "handgun", 1, true)
            or string.find(weapon, "gsnipe", 1, true) then
            return true
        end
    end

    return false
end

local function FireWeaponMask(h, mask)
    SetWeaponMask(h, mask)
end

-- ScriptUtils command priority values:
-- 0 = commandable, 1 = uncommandable
local COMMAND_PRIORITY_COMMANDABLE = 0
local COMMAND_PRIORITY_UNCOMMANDABLE = 1

local function GetCommandableAttackPriority()
    return COMMAND_PRIORITY_COMMANDABLE
end

local function GetUncommandablePriority()
    return COMMAND_PRIORITY_UNCOMMANDABLE
end

local function NormalizeScriptPriority(h, priority)
    if not IsValid(h) then return priority end
    if aiCore.IsHumanTeam(GetTeamNum(h)) then
        return COMMAND_PRIORITY_COMMANDABLE
    end
    if priority == nil then
        return COMMAND_PRIORITY_UNCOMMANDABLE
    end
    -- Next to a native AIP (Config.nativePlan) a squad must own its units. The engine takes a unit out of
    -- the AIP's planning while its current order has a priority above 0 and gives it back at 0
    -- (AISchedule_Simulate, 0x006A3490); without that the AIP sends squad members off again.
    local team = aiCore.ActiveTeams and aiCore.ActiveTeams[GetTeamNum(h)]
    if team and team.squadUnits and team.squadUnits[h] then
        return COMMAND_PRIORITY_UNCOMMANDABLE
    end
    return priority
end

local function GetDefaultWeaponMask(h)
    local w0 = utility and utility.CleanString(GetWeaponClass(h, 0)) or ""
    local w1 = utility and utility.CleanString(GetWeaponClass(h, 1)) or ""
    local w2 = utility and utility.CleanString(GetWeaponClass(h, 2)) or ""
    local w3 = utility and utility.CleanString(GetWeaponClass(h, 3)) or ""

    if w0 ~= "" and w0 == w3 then return 15 end
    if w0 ~= "" and w0 == w2 then return 7 end
    if w0 ~= "" and w0 == w1 then return 3 end
    if w1 ~= "" and w1 == w2 then return 6 end

    -- Fallback to the first non-empty hardpoint.
    for i = 0, 4 do
        local w = utility and utility.CleanString(GetWeaponClass(h, i)) or ""
        if w ~= "" then
            return 2 ^ i
        end
    end
    return 1
end

local WeaponRangeCache = {}
local MissileWeaponProfileCache = {}
local WeaponHardpointCache = {}

local function GetWeaponHardpointCode(h, slot)
    if not IsValid(h) or type(slot) ~= "number" then return nil end

    local odfName = string.lower(utility.CleanString(GetOdf(h)))
    if odfName == "" then return nil end

    local cache = WeaponHardpointCache[odfName]
    if not cache then
        cache = {}
        if OpenODF and GetODFString then
            local odf = OpenODF(odfName)
            if odf then
                for i = 0, 4 do
                    local value, found = GetODFString(odf, "GameObjectClass", "weaponHard" .. tostring(i + 1), "")
                    local cleaned = utility.CleanString(value)
                    if (type(found) == "boolean" and found and cleaned ~= "") or (type(found) ~= "boolean" and cleaned ~= "") then
                        cache[i] = string.lower(cleaned)
                    end
                end
            end
        end
        WeaponHardpointCache[odfName] = cache
    end

    return cache[slot]
end

local function IsMaskBitSet(mask, slot)
    local div = 2 ^ slot
    return (math.floor(mask / div) % 2) >= 1
end

local function GetCurrentWeaponMaskValue(h)
    if not IsValid(h) then return 0 end

    if type(GetWeaponMask) == "function" then
        local ok, value = pcall(GetWeaponMask, h)
        if ok and type(value) == "number" then
            return math.max(0, math.floor(value + 0.5))
        end
    end

    local fallback = GetDefaultWeaponMask(h)
    if fallback and fallback > 0 then
        return fallback
    end
    return 0
end

local function HasOdfNumber(value, found)
    if type(found) == "boolean" then
        return found and type(value) == "number" and value > 0
    end
    return type(value) == "number" and value > 0
end

local function HasOdfString(value, found)
    local cleaned = utility.CleanString(value)
    if type(found) == "boolean" then
        return found and cleaned ~= ""
    end
    return cleaned ~= ""
end

local function IsIndependenceLocked(h)
    if not IsValid(h) then return false end
    if type(GetIndependence) ~= "function" then return false end
    local ok, value = pcall(GetIndependence, h)
    if ok and type(value) == "number" then
        return value <= 0
    end
    return false
end

local function RemoveMaskBits(mask, removeMask)
    local result = 0
    for slot = 0, 4 do
        local bit = 2 ^ slot
        if IsMaskBitSet(mask, slot) and not IsMaskBitSet(removeMask or 0, slot) then
            result = result + bit
        end
    end
    return result
end

local function MergeMaskBits(maskA, maskB)
    local result = maskA or 0
    for slot = 0, 4 do
        local bit = 2 ^ slot
        if IsMaskBitSet(maskB or 0, slot) and not IsMaskBitSet(result, slot) then
            result = result + bit
        end
    end
    return result
end

local function ProbeLifeSpanFromOdf(odf)
    if not odf or not GetODFFloat then return nil end

    local value, found = GetODFFloat(odf, "OrdnanceClass", "lifeSpan", 0.0)
    if HasOdfNumber(value, found) then
        return value
    end

    value, found = GetODFFloat(odf, nil, "lifeSpan", 0.0)
    if HasOdfNumber(value, found) then
        return value
    end

    return nil
end

local function ProbeDamageFromOdf(odf)
    if not odf or not GetODFFloat then return nil end

    local genericDamage, genericFound = GetODFFloat(odf, "OrdnanceClass", "damage", 0.0)
    if not HasOdfNumber(genericDamage, genericFound) then
        genericDamage, genericFound = GetODFFloat(odf, nil, "damage", 0.0)
    end

    local typedDamage = 0.0
    local typedLabels = {
        "damageBallistic",
        "damageConcussion",
        "damageFlame",
        "damageImpact",
        "damageArea",
        "damageEM",
        "damageThermal",
        "damageExplosive",
        "damageShields",
    }

    for _, label in ipairs(typedLabels) do
        local value, found = GetODFFloat(odf, "OrdnanceClass", label, 0.0)
        if not HasOdfNumber(value, found) then
            value, found = GetODFFloat(odf, nil, label, 0.0)
        end
        if HasOdfNumber(value, found) then
            typedDamage = typedDamage + value
        end
    end

    if typedDamage > 0.0 then
        return typedDamage
    end
    if HasOdfNumber(genericDamage, genericFound) then
        return genericDamage
    end

    local stagedDamage = 0.0
    for i = 1, 8 do
        local label = "damage" .. i
        local value, found = GetODFFloat(odf, "OrdnanceClass", label, 0.0)
        if not HasOdfNumber(value, found) then
            value, found = GetODFFloat(odf, nil, label, 0.0)
        end
        if HasOdfNumber(value, found) then
            stagedDamage = stagedDamage + value
        end
    end

    if stagedDamage > 0.0 then
        return stagedDamage
    end
    return nil
end

local function ProbeSalvoCountFromOdf(odf)
    if not odf or not GetODFFloat then return 1.0 end

    local sections = { "WeaponClass", "LauncherClass", "RocketClass", "MissileClass", nil }
    local labels = { "salvoCount", "shotCount", "burstCount" }
    local best = 1.0

    for _, section in ipairs(sections) do
        for _, label in ipairs(labels) do
            local value, found = GetODFFloat(odf, section, label, 0.0)
            if HasOdfNumber(value, found) and value > best then
                best = value
            end
        end
    end

    return math.max(1.0, best)
end

local function ProbeRangeFromOdf(odf)
    if not odf or not GetODFFloat then return nil end

    local probes = {
        { "WeaponClass", "maxRange" },
        { "WeaponClass", "engageRange" },
        { "WeaponClass", "maxDist" },
        { "WeaponClass", "engageDist" },
        { "WeaponClass", "shotRange" },
        { "WeaponClass", "range" },
        { "OrdnanceClass", "maxRange" },
        { "OrdnanceClass", "engageRange" },
        { "OrdnanceClass", "maxDist" },
        { "OrdnanceClass", "engageDist" },
        { "OrdnanceClass", "shotRange" },
        { "OrdnanceClass", "range" },
        { "CannonClass", "maxRange" },
        { "CannonClass", "maxDist" },
        { "CannonClass", "shotRange" },
        { "CannonClass", "range" },
        { "GunClass", "maxRange" },
        { "GunClass", "maxDist" },
        { "GunClass", "shotRange" },
        { "GunClass", "range" },
        { "RocketClass", "maxRange" },
        { "RocketClass", "maxDist" },
        { "RocketClass", "shotRange" },
        { "RocketClass", "range" },
        { "MissileClass", "maxRange" },
        { "MissileClass", "maxDist" },
        { "MissileClass", "shotRange" },
        { "MissileClass", "range" },
        { "MortarClass", "maxRange" },
        { "MortarClass", "maxDist" },
        { "MortarClass", "shotRange" },
        { "MortarClass", "range" },
        { nil, "maxRange" },
        { nil, "engageRange" },
        { nil, "maxDist" },
        { nil, "engageDist" },
        { nil, "shotRange" },
        { nil, "range" }
    }

    local best = nil
    for _, probe in ipairs(probes) do
        local value, found = GetODFFloat(odf, probe[1], probe[2], 0.0)
        if HasOdfNumber(value, found) and (not best or value > best) then
            best = value
        end
    end
    return best
end

local function ProbeTravelRangeFromOdf(odf)
    if not odf or not GetODFFloat then return nil end

    local lifeSpan, lifeFound = GetODFFloat(odf, "OrdnanceClass", "lifeSpan", 0.0)
    if not HasOdfNumber(lifeSpan, lifeFound) then
        lifeSpan, lifeFound = GetODFFloat(odf, nil, "lifeSpan", 0.0)
    end

    local shotSpeed, speedFound = GetODFFloat(odf, "OrdnanceClass", "shotSpeed", 0.0)
    if not HasOdfNumber(shotSpeed, speedFound) then
        shotSpeed, speedFound = GetODFFloat(odf, nil, "shotSpeed", 0.0)
    end

    if HasOdfNumber(lifeSpan, lifeFound) and HasOdfNumber(shotSpeed, speedFound) then
        if lifeSpan >= 120.0 then
            return nil
        end
        return lifeSpan * shotSpeed
    end

    return nil
end

local function GetOdfClassLabel(odf)
    if not odf or not GetODFString then return nil end

    local value, found = GetODFString(odf, "OrdnanceClass", "classLabel", "")
    local cleaned = utility.CleanString(value)
    if HasOdfString(cleaned, found) then
        return string.lower(cleaned)
    end

    value, found = GetODFString(odf, "WeaponClass", "classLabel", "")
    cleaned = utility.CleanString(value)
    if HasOdfString(cleaned, found) then
        return string.lower(cleaned)
    end

    value, found = GetODFString(odf, nil, "classLabel", "")
    cleaned = utility.CleanString(value)
    if HasOdfString(cleaned, found) then
        return string.lower(cleaned)
    end

    return nil
end

local function ProbeBallisticRangeFromOdf(odf)
    if not odf or not GetODFFloat then return nil end

    local classLabel = GetOdfClassLabel(odf)
    local ballisticClasses = {
        grenade = true,
        bouncebomb = true,
        spraybomb = true,
    }
    if not ballisticClasses[classLabel] then
        return nil
    end

    local shotSpeed, speedFound = GetODFFloat(odf, "OrdnanceClass", "shotSpeed", 0.0)
    if not HasOdfNumber(shotSpeed, speedFound) then
        shotSpeed, speedFound = GetODFFloat(odf, nil, "shotSpeed", 0.0)
    end
    if not HasOdfNumber(shotSpeed, speedFound) then
        return nil
    end

    local coeff = 4.9
    if exu and exu.GetCoeffBallistic then
        local ok, value = pcall(exu.GetCoeffBallistic)
        if ok and type(value) == "number" and value > 0.0 then
            coeff = value
        end
    end
    if coeff <= 0.0 then
        return nil
    end

    return (shotSpeed * shotSpeed) / (2.0 * coeff)
end

local function ResolveOrdnanceName(odf)
    if not odf or not GetODFString then return nil end
    local sections = { "WeaponClass", "OrdnanceClass", "CannonClass", "GunClass", "RocketClass", "MissileClass", "MortarClass", nil }
    local labels = { "ordName", "ordnanceName", "shotClass", "projectileClass" }

    for _, section in ipairs(sections) do
        for _, label in ipairs(labels) do
            local value, found = GetODFString(odf, section, label, "")
            local cleaned = utility.CleanString(value)
            if HasOdfString(cleaned, found) then
                return cleaned
            end
        end
    end
    return nil
end

local function GetMissileWeaponProfile(odfName)
    local cleanedName = string.lower(utility.CleanString(odfName))
    if cleanedName == "" then return nil end

    local cached = MissileWeaponProfileCache[cleanedName]
    if cached ~= nil then
        return cached or nil
    end

    local profile = nil
    if OpenODF then
        local baseOdf = OpenODF(cleanedName)
        if baseOdf then
            local ordName = ResolveOrdnanceName(baseOdf)
            local ordOdf = nil
            if ordName and ordName ~= "" then
                ordOdf = OpenODF(ordName)
            else
                ordName = cleanedName
                ordOdf = baseOdf
            end

            if ordOdf then
                local damage = ProbeDamageFromOdf(ordOdf)
                local lifeSpan = ProbeLifeSpanFromOdf(ordOdf)
                local salvoCount = ProbeSalvoCountFromOdf(baseOdf)
                if damage and damage > 0.0 then
                    profile = {
                        weaponOdf = cleanedName,
                        ordName = string.lower(utility.CleanString(ordName)),
                        damage = damage * salvoCount,
                        damagePerProjectile = damage,
                        lifeSpan = lifeSpan or 10.0,
                        salvoCount = salvoCount,
                    }
                end
            end
        end
    end

    MissileWeaponProfileCache[cleanedName] = profile or false
    return profile
end

local function GetUnitCurrentHealthPoints(h)
    if not IsValid(h) then return nil end

    local maxHealth = GetMaxHealth(h)
    local curHealth = GetCurHealth(h)
    if type(curHealth) == "number" and curHealth > 0.0 then
        return curHealth
    end

    if type(maxHealth) == "number" and maxHealth > 0.0 then
        local normalized = GetHealth(h)
        if type(normalized) == "number" and normalized > 0.0 and normalized <= 2.0 then
            return maxHealth * normalized
        end
        return maxHealth
    end

    return nil
end

local function GetWeaponRangeMeters(weaponOdfName)
    if not weaponOdfName or weaponOdfName == "" then return nil end
    local key = string.lower(weaponOdfName)
    local cached = WeaponRangeCache[key]
    if cached ~= nil then
        -- false is the cached "no range could be probed" result.
        return cached or nil
    end

    local range = nil
    if OpenODF then
        local weaponOdf = OpenODF(weaponOdfName)
        if weaponOdf then
            range = ProbeRangeFromOdf(weaponOdf)
            if not range then
                local ordName = ResolveOrdnanceName(weaponOdf)
                if ordName then
                    local ordOdf = OpenODF(ordName)
                    if ordOdf then
                        range = ProbeRangeFromOdf(ordOdf)
                        if not range then
                            range = ProbeBallisticRangeFromOdf(ordOdf)
                        end
                        if not range then
                            range = ProbeTravelRangeFromOdf(ordOdf)
                        end
                    end
                end
            end
        end
    end

    WeaponRangeCache[key] = range or false
    return range
end

local function GetCurrentWeaponRangeMeters(h)
    if not IsValid(h) then return nil end

    local mask = GetCurrentWeaponMaskValue(h)
    if mask <= 0 then
        mask = GetDefaultWeaponMask(h)
    end

    local bestRange = nil
    for slot = 0, 4 do
        if IsMaskBitSet(mask, slot) then
            local weapon = utility.CleanString(GetWeaponClass(h, slot))
            if weapon ~= "" then
                local range = GetWeaponRangeMeters(weapon)
                if range and range > 0 and (not bestRange or range > bestRange) then
                    bestRange = range
                end
            end
        end
    end

    if bestRange then
        return bestRange
    end

    for slot = 0, 4 do
        local weapon = utility.CleanString(GetWeaponClass(h, slot))
        if weapon ~= "" then
            local range = GetWeaponRangeMeters(weapon)
            if range and range > 0 and (not bestRange or range > bestRange) then
                bestRange = range
            end
        end
    end

    return bestRange
end

-- Math / Vector Utils

-- Only define when the engine does not already provide it (never shadow an engine global).
if rawget(_G, "Normalize") == nil then
    function Normalize(v)
        local len = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
        if len == 0 then return SetVector(0, 0, 0) end
        return SetVector(v.x / len, v.y / len, v.z / len)
    end
end

local function DotProduct(a, b)
    return (a.x * b.x) + (a.y * b.y) + (a.z * b.z)
end

-- Engine positions are VECTOR_3D userdata and transforms are MAT_3D userdata (handles are
-- lightuserdata), so `type(v) == "table"` would silently discard them. Probe fields instead.
local function SafeField(v, key)
    local kind = type(v)
    if kind ~= "table" and kind ~= "userdata" then return nil end
    local ok, value = pcall(function() return v[key] end)
    if ok then return value end
    return nil
end

local function IsMatrixLike(v)
    return SafeField(v, "posit_x") ~= nil
end

local function IsVectorLike(v)
    return SafeField(v, "x") ~= nil
end

local function MatrixToPosition(m)
    if not m then return nil end
    return SetVector(m.posit_x, m.posit_y, m.posit_z)
end

-- Horizontal distance between two vector-likes (tables or userdata); huge when either is missing.
local function FlatDistance(a, b)
    local ax, az, bx, bz = SafeField(a, "x"), SafeField(a, "z"), SafeField(b, "x"), SafeField(b, "z")
    if not ax or not az or not bx or not bz then return 999999 end
    local dx, dz = ax - bx, az - bz
    return math.sqrt(dx * dx + dz * dz)
end

-- Position of a build-plan path: path name, matrix (table or userdata) or vector.
local function ResolveJobPosition(path)
    if type(path) == "string" then return aiCore.GetPathPosition(path) end
    if IsMatrixLike(path) then return MatrixToPosition(path) end
    return path
end

local function DeepCopyValue(value)
    if type(value) ~= "table" then
        return value
    end

    local copy = {}
    for k, v in pairs(value) do
        copy[k] = DeepCopyValue(v)
    end
    return copy
end

local function UniqueInsert(list, value)
    if not list then return false end
    for _, existing in ipairs(list) do
        if existing == value then
            return false
        end
    end
    table.insert(list, value)
    return true
end

aiCore = {}
-- What a deployed Armory can actually build, by role. The ODFs loaded depend on the mission:
-- stock maps (skirmish) use stock armories (aprepa/sprepa...), CR missions CR's (napsrepa,
-- ssprepa...). Pick the producer's own buildItem by its role suffix; fall back to the faction table.
local ArmoryItemSuffix = { repair = "repa", ammo = "ammo", camera = "camr", wrecker = "wrck" }
local ProducerItemCache = {}
function aiCore.GetArmoryItem(armory, role, fallback)
    local suffix = ArmoryItemSuffix[role]
    if not suffix or not IsValid(armory) or not OpenODF or not GetODFString then return fallback end
    local odfName = string.lower(utility.CleanString(GetOdf(armory) or ""))
    if odfName == "" then return fallback end
    local items = ProducerItemCache[odfName]
    if not items then
        items = {}
        local odf = OpenODF(odfName)
        if odf then
            for i = 1, 16 do
                local value = utility.CleanString(GetODFString(odf, "ProducerClass", "buildItem" .. i, "") or "")
                if value ~= "" then items[#items + 1] = string.lower(value) end
            end
        end
        ProducerItemCache[odfName] = items
    end
    for _, item in ipairs(items) do
        if string.sub(item, -#suffix) == suffix then return item end
    end
    return fallback
end

function aiCore.GetDistance(h1, h2)
    if not IsValid(h1) or not IsValid(h2) then return 999999 end
    return GetDistance(h1, h2)
end

function aiCore.SafeGetTeamSlot(slot, teamNum)
    if not GetTeamSlot then return nil end
    local ok, h = pcall(GetTeamSlot, slot, teamNum)
    if ok and IsValid(h) then
        return h
    end
    return nil
end

----------------------------------------------------------------------------------
-- HUMAN PLAYER REGISTRY
-- aiCore is host-only AI. It must never manage human teams or human-piloted craft.
-- Human teams: team 1, plus the co-op teams CRCoop reports as human (2-4) in a
-- network game. Missions may override with aiCore.SetHumanTeam(team, bool).
----------------------------------------------------------------------------------
aiCore.HumanTeamOverrides = aiCore.HumanTeamOverrides or {}

local function GetCoopLib()
    local coop = rawget(_G, "CRCoop") or package.loaded["CRCoop"]
    if type(coop) == "table" then return coop end
    return nil
end

function aiCore.SetHumanTeam(teamNum, isHuman)
    if type(teamNum) ~= "number" then return end
    if isHuman == nil then
        aiCore.HumanTeamOverrides[teamNum] = nil
    else
        aiCore.HumanTeamOverrides[teamNum] = isHuman and true or false
    end
end

function aiCore.IsHumanTeam(teamNum)
    if type(teamNum) ~= "number" then return false end
    local override = aiCore.HumanTeamOverrides[teamNum]
    if override ~= nil then return override end
    if teamNum == 1 then return true end
    local coop = GetCoopLib()
    if coop and coop.IsNetworkGame and coop.IsNetworkGame() then
        local any, found = false, false
        if coop.ForEachHumanTeam then
            coop.ForEachHumanTeam(function(t)
                any = true
                if t == teamNum then found = true end
            end)
        end
        if any then return found end
        return (coop.IsHumanTeam and coop.IsHumanTeam(teamNum)) and true or false
    end
    return false
end

-- True for any craft/person a human is (or can be) piloting, on any team.
function aiCore.IsHumanCraft(h)
    if h == nil then return false end
    if h == GetPlayerHandle() then return true end
    local isPlayer = rawget(_G, "IsPlayer")
    if type(isPlayer) == "function" and IsValid(h) then
        local ok, result = pcall(isPlayer, h)
        if ok and result then return true end
    end
    local coop = GetCoopLib()
    if coop and coop.IsHumanCraft then
        local ok, result = pcall(coop.IsHumanCraft, h)
        if ok and result then return true end
    end
    return false
end

-- All live human player handles (host view). Cached per game-time tick.
function aiCore.GetHumanPlayers()
    local now = GetTime()
    local cache = aiCore._humanPlayerCache
    if cache and cache.time == now then return cache.list end

    local list, seen = {}, {}
    local function add(h)
        if h ~= nil and IsValid(h) and not seen[h] then
            seen[h] = true
            list[#list + 1] = h
        end
    end
    add(GetPlayerHandle())
    local coop = GetCoopLib()
    if coop and coop.ForEachPlayerHandle then
        pcall(coop.ForEachPlayerHandle, function(h) add(h) end)
    end
    aiCore._humanPlayerCache = { time = now, list = list }
    return list
end

-- Nearest human player to a handle or position; returns handle, distance.
function aiCore.GetNearestHumanPlayer(ref)
    local best, bestDist = nil, nil
    for _, p in ipairs(aiCore.GetHumanPlayers()) do
        local d = GetDistance(p, ref)
        if d and (not bestDist or d < bestDist) then best, bestDist = p, d end
    end
    return best, bestDist
end

-- Live human player handles that belong to a given team.
function aiCore.GetTeamHumanPlayers(teamNum)
    local list = {}
    for _, p in ipairs(aiCore.GetHumanPlayers()) do
        if GetTeamNum(p) == teamNum then list[#list + 1] = p end
    end
    return list
end

-- Config switches that hand a team's base/tactics to the AI. Human teams start with
-- all of them off; an explicit SetConfig afterwards is a deliberate opt-in.
aiCore.HumanTeamDefaults = {
    manageBase = false,
    autoBuild = false,
    manageConstructor = false,
    manageFactories = false,
    manageTacticalOrders = false,
    manageSpecialCombat = false,
    managePilotSpecials = false,
    sniperSteal = false,
}

function aiCore.ApplyHumanTeamDefaults(team)
    if not team or not team.Config then return false end
    for key, value in pairs(aiCore.HumanTeamDefaults) do
        team.Config[key] = value
    end
    team.humanTeam = true
    return true
end

-- Polyfill for GetTerrainHeight, only when the host does not provide one.
if rawget(_G, "GetTerrainHeight") == nil then
    function GetTerrainHeight(x, z)
        local h, n = GetTerrainHeightAndNormal(SetVector(x, 0, z))
        return h
    end
end

aiCore.OdfMetaCache = aiCore.OdfMetaCache or {}

function aiCore.GetOdfMeta(odfName)
    local cleanOdf = string.lower(utility.CleanString(odfName or ""))
    if cleanOdf == "" then
        return nil
    end

    local cached = aiCore.OdfMetaCache[cleanOdf]
    if cached then
        return cached
    end

    local meta = {
        odf = cleanOdf,
        classLabel = "",
        unitName = "",
        aiName = "",
        aiName2 = "",
        pilotCost = 0,
        collisionRadius = 0.0,
        weaponNames = {},
        personRole = nil
    }

    local odf = OpenODF(cleanOdf)
    if odf then
        meta.classLabel = string.lower(utility.CleanString(GetODFString(odf, "GameObjectClass", "classLabel", "")))
        meta.unitName = string.lower(utility.CleanString(GetODFString(odf, "GameObjectClass", "unitName", "")))
        meta.aiName = string.lower(utility.CleanString(GetODFString(odf, "GameObjectClass", "aiName", "")))
        meta.aiName2 = string.lower(utility.CleanString(GetODFString(odf, "GameObjectClass", "aiName2", "")))
        local pilotCost = GetODFInt(odf, "GameObjectClass", "pilotCost", 0)
        meta.pilotCost = tonumber(pilotCost) or 0
        local collisionRadius = GetODFFloat(odf, "GameObjectClass", "collisionRadius", 0.0)
        meta.collisionRadius = math.max(0.0, tonumber(collisionRadius) or 0.0)

        for i = 1, 5 do
            local weaponName = string.lower(utility.CleanString(GetODFString(odf, "GameObjectClass", "weaponName" .. i, "")))
            if weaponName ~= "" then
                table.insert(meta.weaponNames, weaponName)
            end
        end

        if meta.classLabel == utility.ClassLabel.PERSON then
            local hasSniper = false
            local hasSoldierWeapon = false
            for _, weaponName in ipairs(meta.weaponNames) do
                if string.find(weaponName, "snipe") then
                    hasSniper = true
                end
                if string.find(weaponName, "minig")
                    or string.find(weaponName, "stab")
                    or string.find(weaponName, "mortar")
                    or string.find(weaponName, "rkt")
                    or string.find(weaponName, "bomb") then
                    hasSoldierWeapon = true
                end
            end

            if meta.pilotCost <= 0 or hasSoldierWeapon then
                meta.personRole = "soldier"
            elseif hasSniper or string.find(meta.unitName, "player") then
                meta.personRole = "sniper"
            else
                meta.personRole = "pilot"
            end
        end
    end

    aiCore.OdfMetaCache[cleanOdf] = meta
    return meta
end

utility.ClassId = {
    NONE = 0,

    HELICOPTER = 1,
    STRUCTURE1 = 2, -- Wooden Structures
    POWERUP = 3,
    PERSON = 4,
    SIGN = 5,
    VEHICLE = 6,
    SCRAP = 7,
    BRIDGE = 8,      -- A structure which can contain the floor
    FLOOR = 9,       -- The floor in a bridge
    STRUCTURE2 = 10, -- Metal Structures
    SCROUNGE = 11,
    SPINNER = 15,

    HEADLIGHT_MASK = 38,

    EYEPOINT = 40,
    COM = 42,

    WEAPON = 50,
    ORDNANCE = 51,
    EXPLOSION = 52,
    CHUNK = 53,
    SORT_OBJECT = 54,
    NONCOLLIDABLE = 55,

    VEHICLE_GEOMETRY = 60,
    STRUCTURE_GEOMETRY = 61,
    WEAPON_GEOMETRY = 63,
    ORDNANCE_GEOMETRY = 64,
    TURRET_GEOMETRY = 65,
    ROTOR_GEOMETRY = 66,
    NACELLE_GEOMETRY = 67,
    FIN_GEOMETRY = 68,
    COCKPIT_GEOMETRY = 69,

    WEAPON_HARDPOINT = 70,
    CANNON_HARDPOINT = 71,
    ROCKET_HARDPOINT = 72,
    MORTAR_HARDPOINT = 73,
    SPECIAL_HARDPOINT = 74,

    FLAME_EMITTER = 75,
    SMOKE_EMITTER = 76,
    DUST_EMITTER = 77,

    PARKING_LOT = 81,

    [0] = "NONE",
    [1] = "HELICOPTER",
    [2] = "STRUCTURE1", -- Wooden Structures
    [3] = "POWERUP",
    [4] = "PERSON",
    [5] = "SIGN",
    [6] = "VEHICLE",
    [7] = "SCRAP",
    [8] = "BRIDGE",      -- A structure which can contain the floor
    [9] = "FLOOR",       -- The floor in a bridge
    [10] = "STRUCTURE2", -- Metal Structures
    [11] = "SCROUNGE",
    [15] = "SPINNER",
    [38] = "HEADLIGHT_MASK",
    [40] = "EYEPOINT",
    [42] = "COM",
    [50] = "WEAPON",
    [51] = "ORDNANCE",
    [52] = "EXPLOSION",
    [53] = "CHUNK",
    [54] = "SORT_OBJECT",
    [55] = "NONCOLLIDABLE",
    [60] = "VEHICLE_GEOMETRY",
    [61] = "STRUCTURE_GEOMETRY",
    [63] = "WEAPON_GEOMETRY",
    [64] = "ORDNANCE_GEOMETRY",
    [65] = "TURRET_GEOMETRY",
    [66] = "ROTOR_GEOMETRY",
    [67] = "NACELLE_GEOMETRY",
    [68] = "FIN_GEOMETRY",
    [69] = "COCKPIT_GEOMETRY",
    [70] = "WEAPON_HARDPOINT",
    [71] = "CANNON_HARDPOINT",
    [72] = "ROCKET_HARDPOINT",
    [73] = "MORTAR_HARDPOINT",
    [74] = "SPECIAL_HARDPOINT",
    [75] = "FLAME_EMITTER",
    [76] = "SMOKE_EMITTER",
    [77] = "DUST_EMITTER",
    [81] = "PARKING_LOT",
}
utility.ClassSig = {
    RECYCLER = "RCYC",
    FACTORY = "FACT",
    ARMORY = "ARMR",
    CONSTRUCTOR = "CNST",
    SUPPLY_DEPOT = "SDEP",
    REPAIR_DEPOT = "RDEP"
}
utility.AiCommand = {
    NONE = 0,
    SELECT = 1,
    STOP = 2,
    GO = 3,
    ATTACK = 4,
    FOLLOW = 5,
    FORMATION = 6,
    PICKUP = 7,
    DROPOFF = 8,
    NO_DROPOFF = 9,
    GET_REPAIR = 10,
    GET_RELOAD = 11,
    GET_WEAPON = 12,
    GET_CAMERA = 13,
    GET_BOMB = 14,
    DEFEND = 15,
    GO_TO_GEYSER = 16,
    RESCUE = 17,
    RECYCLE = 18,
    SCAVENGE = 19,
    HUNT = 20,
    BUILD = 21,
    PATROL = 22,
    STAGE = 23,
    SEND = 24,
    GET_IN = 25,
    LAY_MINES = 26,
    CLOAK = 27,   -- {VERSION 2.1+}
    DECLOAK = 28, -- {VERSION 2.1+}
    [0] = "NONE",
    [1] = "SELECT",
    [2] = "STOP",
    [3] = "GO",
    [4] = "ATTACK",
    [5] = "FOLLOW",
    [6] = "FORMATION",
    [7] = "PICKUP",
    [8] = "DROPOFF",
    [9] = "NO_DROPOFF",
    [10] = "GET_REPAIR",
    [11] = "GET_RELOAD",
    [12] = "GET_WEAPON",
    [13] = "GET_CAMERA",
    [14] = "GET_BOMB",
    [15] = "DEFEND",
    [16] = "GO_TO_GEYSER",
    [17] = "RESCUE",
    [18] = "RECYCLE",
    [19] = "SCAVENGE",
    [20] = "HUNT",
    [21] = "BUILD",
    [22] = "PATROL",
    [23] = "STAGE",
    [24] = "SEND",
    [25] = "GET_IN",
    [26] = "LAY_MINES",
    [27] = "CLOAK",   -- {VERSION 2.1+}
    [28] = "DECLOAK", -- {VERSION 2.1+}
    -- Missing Constants
    DEPLOY = 29,
    UNDEPLOY = 30,
    [29] = "DEPLOY",
    [30] = "UNDEPLOY"
}

----------------------------------------------------------------------------------
-- GLOBAL ALIASES & RECENT INFRASTRUCTURE
----------------------------------------------------------------------------------

-- Global Aliases (Restore access for code below)
AiCommand = utility.AiCommand

-- Lightweight command arbitration/throttling shared by managers.
aiCore.CommandState = aiCore.CommandState or {}
aiCore.UnstickState = aiCore.UnstickState or {}
aiCore.CommandConfig = aiCore.CommandConfig or {
    minInterval = 0.6
}

local function IsProtectedCommand(cmd)
    return cmd == AiCommand.GET_REPAIR
        or cmd == AiCommand.GET_RELOAD
        or cmd == AiCommand.RESCUE
        or cmd == AiCommand.BUILD
        or cmd == AiCommand.RECYCLE
        or cmd == AiCommand.PICKUP
        or cmd == AiCommand.DROPOFF
        or cmd == AiCommand.GET_IN
end

-- For an order a unit had before and gets again. Beside a native AIP a unit in no squad gets it at
-- priority 0, or it would never go back to the AIP.
function aiCore.ResumePriority(h)
    local team = aiCore.ActiveTeams and aiCore.ActiveTeams[GetTeamNum(h)]
    if team and team.Config and team.Config.nativePlan and not (team.squadUnits and team.squadUnits[h]) then
        return COMMAND_PRIORITY_COMMANDABLE
    end
    return COMMAND_PRIORITY_UNCOMMANDABLE
end

function aiCore.CanIssueCommand(h, newCmd, opts)
    if not IsValid(h) or not IsAlive(h) then return false end
    opts = opts or {}
    -- aiCore never commands a human-piloted craft, on any team.
    if not opts.allowHuman and aiCore.IsHumanCraft(h) then return false end
    local now = GetTime()
    local state = aiCore.CommandState[h]
    if not state then
        state = { time = -999.0, cmd = AiCommand.NONE, target = nil }
        aiCore.CommandState[h] = state
    end

    local minInterval = opts.minInterval or aiCore.CommandConfig.minInterval or 0.6
    if not opts.ignoreThrottle and (now - state.time) < minInterval then
        return false
    end

    local cur = GetCurrentCommand(h)
    if not opts.overrideProtected and cur ~= newCmd and IsProtectedCommand(cur) then
        return false
    end

    return true
end

function aiCore.RecordCommand(h, cmd, target, where, priority)
    aiCore.CommandState[h] = aiCore.CommandState[h] or {}
    local state = aiCore.CommandState[h]
    state.time = GetTime()
    state.cmd = cmd
    state.target = target
    -- The engine has no "get command position" call; keep the last one aiCore issued so
    -- stuck detection can tell how far a GO order still has to travel.
    state.where = where
    state.priority = priority
end

function aiCore.TryAttack(h, target, priority, opts)
    opts = opts or {}
    if not IsValid(h) or not IsValid(target) then return false end
    if not aiCore.CanIssueCommand(h, AiCommand.ATTACK, opts) then return false end
    if not opts.forceIssue and GetCurrentCommand(h) == AiCommand.ATTACK and GetCurrentWho(h) == target then return false end
    priority = NormalizeScriptPriority(h, priority)
    Attack(h, target, priority)
    aiCore.RecordCommand(h, AiCommand.ATTACK, target, nil, priority)
    return true
end

function aiCore.TryPickup(h, target, priority, opts)
    if not IsValid(h) or not IsValid(target) then return false end
    if not aiCore.CanIssueCommand(h, AiCommand.PICKUP, opts) then return false end
    if GetCurrentCommand(h) == AiCommand.PICKUP and GetCurrentWho(h) == target then return false end
    priority = NormalizeScriptPriority(h, priority)
    Pickup(h, target, priority)
    aiCore.RecordCommand(h, AiCommand.PICKUP, target)
    return true
end

function aiCore.TrySetCommand(h, command, priority, who, where, when, param, opts)
    if not IsValid(h) then return false end
    if not aiCore.CanIssueCommand(h, command, opts) then return false end
    priority = NormalizeScriptPriority(h, priority)
    SetCommand(h, command, priority, who, where, when, param)
    aiCore.RecordCommand(h, command, who, where, priority)
    return true
end

function aiCore.TrySetTurbo(h, enabled)
    if not IsValid(h) or not exu then return false end
    local setTurbo = exu.SetUnitTurbo
    if not setTurbo then return false end
    local teamNum = GetTeamNum(h)
    if aiCore.IsHumanTeam(teamNum) then
        enabled = true
    else
        -- Same source as the other difficulty scaling (DiffUtils copies exu.GetDifficulty into
        -- Team.Config.difficulty, but unconfigured teams kept the constructor default of 1).
        local team = aiCore.ActiveTeams and aiCore.ActiveTeams[teamNum]
        if team and team.commander == h then
            enabled = true -- it stands in for a player, who always has it
        elseif aiCore.GetDifficultyLevel() < 4 then
            enabled = false
        end
    end
    local ok = pcall(setTurbo, h, enabled and true or false)
    return ok
end

-- Fallback native-tactics config for teams without an aiCore.Team object —
-- most importantly the player's own team, so friendly wingmen get the same
-- combat behavior. Missions can edit this table directly or through
-- aiCore.SetNativeTacticsConfig(nil, overrides).
aiCore.DefaultNativeConfig = aiCore.DefaultNativeConfig or {
    nativeTactics = true,
    difficulty = 2,
    nativeStandoffFraction = 0.85,
    nativeStandoffMinWeaponRange = 90.0,
    nativeTargetScoring = true,
    nativeFocusFire = true,
    nativeTargetDistanceWeight = 1.0,
    nativeTargetFocusBonus = 125.0,
    nativeTargetStickinessBonus = 45.0,
    nativeTargetAttackerBonus = 90.0,
    nativeTargetThreatBonus = 35.0,
    nativeTargetFinishBonus = 40.0,
    nativeScoutBuildingPenalty = 45.0,
    -- Penalty (0 disables) when a friendly/allied craft stands in the lane to the candidate.
    nativeTargetBlockedPenalty = 120.0,
    -- Per-unit combat helpers run by Team:Update / WeaponManager (see UpdateAttackClose,
    -- UpdateRangeGating, UpdateUnstick). Missing keys (old saves) count as enabled.
    attackClose = true,
    rangeGatedWeapons = true,
    unstickUnits = true,
    nativeTargetClassBonuses = {
        howitzer = 90.0,
        constructionrig = 70.0,
        scavenger = 55.0,
        bomber = 45.0,
        turrettank = 40.0,
        turret = 35.0,
        repair = 30.0,
        supply = 25.0,
        mine = 110.0,
        minelayer = 0.0, -- else "mine" above also matches it (longest match wins)
    },
    nativeUnitProfiles = {
        scout = {
            standoff = false,
            kiteEnterFraction = 0.70,
            kiteDesiredFraction = 0.82,
            kiteExitFraction = 0.94,
            kitePreserveLos = true,
            kiteStrafe = 0.55,
            kiteSwitchPeriod = 3.5,
            lowHealthThreshold = 0.35,
            kiteLowHealthScale = 1.04,
        },
        bomber = {
            engageRange = 300.0,
            standoff = false,
            kiteDesiredRange = 240.0,
            kiteEnterRange = 220.0,
            kiteExitRange = 260.0,
            kitePreserveLos = true,
        },
        -- Gun tanks: no standoff (it made gun craft retreat instead of shoot);
        -- light lateral kiting only when something is already close.
        -- Keyed "rockettank" (the engine's RocketTankFriend/Enemy AI, shared by avtank,
        -- avltnk, svtank, ...) so the longest-substring fallback cannot also match
        -- turret tanks (class "turrettank").
        rockettank = {
            standoff = false,
            kiteEnterFraction = 0.30,
            kiteDesiredFraction = 0.40,
            kiteExitFraction = 0.50,
            kitePreserveLos = true,
            kiteStrafe = 0.40,
            kiteSwitchPeriod = 3.0,
            retargetPeriod = 2.0,
        },
        -- Walkers (GechFriend/GechEnemy): no standoff, no kiting.
        walker = {
            standoff = false,
            retargetPeriod = 2.0,
        },
    },
}

local function ResolveNativeConfig(team)
    if team and team.Config then return team.Config end
    return aiCore.DefaultNativeConfig
end

-- Exact engine AI-name tokens define semantic roles independently of ODF,
-- class-label, or display-name conventions. Both tokens may be present on one
-- ODF because the engine selects the friend/enemy process at runtime.
local NativeAiRoleByName = {
    scoutfriend = "scout",
    scoutenemy = "scout",
    bomberfriend = "bomber",
    bomberenemy = "bomber",
    rockettankfriend = "rockettank",
    rockettankenemy = "rockettank",
    gechfriend = "walker",
    gechenemy = "walker",
}

function aiCore.GetNativeAiRole(meta)
    if not meta then return nil end
    return NativeAiRoleByName[meta.aiName] or NativeAiRoleByName[meta.aiName2]
end

-- Profile resolution: exact matcher overrides first (ODF, class, aiName,
-- aiName2, unitName), then the exact semantic AI role, then the legacy
-- longest-substring fallback for custom mission profiles.
function aiCore.FindNativeUnitProfile(config, matchers, aiRole)
    local profiles = config and config.nativeUnitProfiles
    if type(profiles) ~= "table" then return nil end

    for _, m in ipairs(matchers) do
        if m and m ~= "" and profiles[m] then return profiles[m] end
    end

    if aiRole and profiles[aiRole] then
        return profiles[aiRole]
    end

    local bestKey, best = nil, nil
    for key, profile in pairs(profiles) do
        local k = string.lower(tostring(key))
        for _, m in ipairs(matchers) do
            if m and m ~= "" and string.find(m, k, 1, true) then
                if not bestKey or #k > #bestKey then
                    bestKey, best = k, profile
                end
                break
            end
        end
    end
    return best
end

-- Push per-unit native AI tuning (fire range + standoff band + retarget
-- cadence) for combat craft. Rides the OpenShim CalcRange/retarget hooks via
-- exu.SetAiUnitTuning; policies are recomputed (not saved), so call again for
-- every unit after Load(). team may be nil: DefaultNativeConfig then applies.
function aiCore.ApplyNativeTactics(h, team)
    if not aiNative or not aiNative.IsAvailable() then return end
    if not IsValid(h) or not IsCraft(h) then return end

    local config = ResolveNativeConfig(team)
    if not config or not config.nativeTactics then return end

    local cls = string.lower(utility.CleanString(GetClassLabel(h)))
    -- Producers and utility craft keep engine defaults.
    if string.find(cls, "recycler")
        or string.find(cls, "factory")
        or string.find(cls, "armory")
        or string.find(cls, "constructionrig")
        or string.find(cls, "scavenger")
        or string.find(cls, "tug")
        or string.find(cls, "apc")
        or string.find(cls, "minelayer") then
        return
    end

    local odf = string.lower(utility.CleanString(GetOdf(h) or ""))
    local meta = aiCore.GetOdfMeta(odf)
    local aiRole = aiCore.GetNativeAiRole(meta)
    local profile = aiCore.FindNativeUnitProfile(config, {
        odf, cls,
        (meta and meta.aiName) or "",
        (meta and meta.aiName2) or "",
        (meta and meta.unitName) or "",
    }, aiRole) or {}
    if profile.skip then return end

    local policy = {}

    -- Explicit fire-range floor (fixes weapons the engine underestimates,
    -- e.g. dispenser bombs are hardcoded to 50 m by native CalcRange).
    local engageRange = tonumber(profile.engageRange)
    if engageRange and engageRange > 0 then
        policy.engageRange = engageRange
    end

    local fireRange = engageRange or GetCurrentWeaponRangeMeters(h)

    -- Firing-state kiting keeps fire permission separate from movement:
    -- enter/exit form a hysteresis latch and desired is the reverse-force
    -- equilibrium. OpenShim suppresses retreat frames that would lose terrain LOS.
    local kiteDesired = tonumber(profile.kiteDesiredRange)
    local kiteEnter = tonumber(profile.kiteEnterRange)
    local kiteExit = tonumber(profile.kiteExitRange)
    if fireRange and fireRange > 0 then
        kiteDesired = kiteDesired or (fireRange * (tonumber(profile.kiteDesiredFraction) or 0.0))
        kiteEnter = kiteEnter or (fireRange * (tonumber(profile.kiteEnterFraction) or 0.0))
        kiteExit = kiteExit or (fireRange * (tonumber(profile.kiteExitFraction) or 0.0))
    end
    local lowHealthThreshold = tonumber(profile.lowHealthThreshold)
    if lowHealthThreshold and lowHealthThreshold > 0.0 then
        local maxHealth = GetMaxHealth(h) or 0.0
        local healthFraction = maxHealth > 0.0
            and math.max(0.0, math.min(1.0, (GetCurHealth(h) or maxHealth) / maxHealth)) or 1.0
        local lowHealth = healthFraction <= lowHealthThreshold
        policy.healthBand = lowHealth and "low" or "normal"
        policy.healthThreshold = lowHealthThreshold
        if lowHealth and kiteDesired and kiteEnter and kiteExit then
            local scale = tonumber(profile.kiteLowHealthScale) or 1.0
            kiteEnter = kiteEnter * scale
            kiteDesired = kiteDesired * scale
            kiteExit = kiteExit * scale
            if fireRange and fireRange > 0 then
                kiteExit = math.min(kiteExit, fireRange * 0.98)
                kiteDesired = math.min(kiteDesired, kiteExit * 0.92)
                kiteEnter = math.min(kiteEnter, kiteDesired * 0.88)
            end
        end
    end
    if kiteDesired and kiteEnter and kiteExit
        and kiteEnter > 0 and kiteDesired > kiteEnter and kiteExit > kiteDesired then
        policy.kiteDesiredRange = kiteDesired
        policy.kiteEnterRange = kiteEnter
        policy.kiteExitRange = kiteExit
        policy.kitePreserveLos = profile.kitePreserveLos ~= false
        local kiteStrafe = tonumber(profile.kiteStrafe)
        local kiteSwitchPeriod = tonumber(profile.kiteSwitchPeriod)
        if kiteStrafe and kiteStrafe > 0 then
            policy.kiteStrafe = math.min(kiteStrafe, 1.0)
            policy.kiteSwitchPeriod = (kiteSwitchPeriod and kiteSwitchPeriod > 0)
                and kiteSwitchPeriod or 3.5
        end
    end

    -- Standoff band: hold at a fraction of the effective fire range instead
    -- of driving to point-blank. Natively, units hold fire and back off
    -- inside this distance (UnitTask closeSq), so it is opt-in per profile
    -- and no stock profile uses it; applied to every gun craft it left them
    -- retreating instead of shooting in close fights.
    local standoffFraction = tonumber(profile.standoffFraction)
    if profile.standoff ~= false and (profile.standoff == true or standoffFraction)
        and fireRange
        and fireRange >= (config.nativeStandoffMinWeaponRange or 90.0) then
        policy.weaponRangeMin = fireRange * (standoffFraction
            or config.nativeStandoffFraction or 0.85)
    end

    -- Forced target re-acquisition period, only when a profile asks for one.
    -- OpenShim sets the next scan to now + period, so a long period makes a
    -- unit slower to pick targets than stock; keep authored values short.
    local retarget = tonumber(profile.retargetPeriod)
    if retarget and retarget > 0 then
        policy.retargetPeriod = retarget
    end

    if policy.engageRange or policy.weaponRangeMin or policy.retargetPeriod
        or policy.kiteDesiredRange then
        local applied = aiNative.ApplyUnitPolicy(h, policy)
        if policy.engageRange and (aiCore.Debug or aiNative.Debug) then
            print(string.format(
                "aiCore: native tactics odf=%s team=%d applied=%s engage=%.1f standoff=%.1f kite=%.1f/%.1f/%.1f",
                odf, GetTeamNum(h), tostring(applied), policy.engageRange,
                policy.weaponRangeMin or 0.0, policy.kiteEnterRange or 0.0,
                policy.kiteDesiredRange or 0.0, policy.kiteExitRange or 0.0))
        end
        return applied
    end
    return nil -- no policy for this unit (callers only retry a push that returned false)
end

-- Merge per-mission native-tactics overrides into a team's config, or into
-- the global default config when teamNum is nil (player + unmanaged teams).
-- Scalar fields overwrite; nativeUnitProfiles entries merge by key.
-- A numbered team that does not exist yet must never fall through to the global default
-- (that would rewrite the player's/unmanaged teams' tuning): the override is parked and
-- replayed when aiCore.AddTeam creates the team.
aiCore.PendingNativeOps = aiCore.PendingNativeOps or {}

local function ParkNativeOp(teamNum, op)
    local list = aiCore.PendingNativeOps[teamNum]
    if not list then
        list = {}
        aiCore.PendingNativeOps[teamNum] = list
    end
    list[#list + 1] = op
end

function aiCore.ReplayPendingNativeOps(teamNum)
    local list = aiCore.PendingNativeOps[teamNum]
    if not list then return end
    aiCore.PendingNativeOps[teamNum] = nil
    for _, op in ipairs(list) do
        if op.kind == "config" then
            aiCore.SetNativeTacticsConfig(teamNum, op.overrides)
        else
            aiCore.SetNativeUnitProfile(teamNum, op.key, op.profile)
        end
    end
end

function aiCore.SetNativeTacticsConfig(teamNum, overrides)
    if type(overrides) ~= "table" then return false end
    local team = teamNum and aiCore.ActiveTeams[teamNum] or nil
    if teamNum and not team then
        ParkNativeOp(teamNum, { kind = "config", overrides = overrides })
        return false
    end
    local config = ResolveNativeConfig(team)

    for k, v in pairs(overrides) do
        if k == "nativeUnitProfiles" and type(v) == "table" then
            config.nativeUnitProfiles = config.nativeUnitProfiles or {}
            for key, profile in pairs(v) do
                config.nativeUnitProfiles[key] = profile
            end
        else
            config[k] = v
        end
    end

    aiCore.ReapplyNativeTactics()
    return true
end

-- Set or replace one per-class profile (pass nil profile to remove it).
-- teamNum nil = the global default config.
function aiCore.SetNativeUnitProfile(teamNum, key, profile)
    if not key then return false end
    local team = teamNum and aiCore.ActiveTeams[teamNum] or nil
    if teamNum and not team then
        ParkNativeOp(teamNum, { kind = "profile", key = key, profile = profile })
        return false
    end
    local config = ResolveNativeConfig(team)
    config.nativeUnitProfiles = config.nativeUnitProfiles or {}
    config.nativeUnitProfiles[string.lower(tostring(key))] = profile
    aiCore.ReapplyNativeTactics()
    return true
end

-- Per-candidate scoring runs many times per scan, so squad targets (per unit, ~0.25 s) and
-- class bonuses (per config + candidate odf, ~5 s or until the native config is reapplied)
-- are cached. Entries are rebuilt wholesale on a timer, which also bounds their size.
local kNativeSquadCacheTtl = 0.25
local kNativeCacheResetInterval = 5.0
local nativeScoreCache = {
    squad = {},
    bonus = {},
    unitRole = {},
    candOdf = {},
    isBuilding = {},
    resetAt = 0.0,
}

local function ResetNativeScoreCache(now)
    nativeScoreCache.squad = {}
    nativeScoreCache.bonus = {}
    nativeScoreCache.unitRole = {}
    nativeScoreCache.candOdf = {}
    nativeScoreCache.isBuilding = {}
    nativeScoreCache.resetAt = now + kNativeCacheResetInterval
end

local function EnsureNativeScoreCacheFresh(now)
    -- now < resetAt - interval covers a clock that went backwards (restart / load).
    if now >= nativeScoreCache.resetAt or now < nativeScoreCache.resetAt - kNativeCacheResetInterval then
        ResetNativeScoreCache(now)
    end
end

local function GetNativeSquadTargetUncached(team, unit)
    if not team or not team.squads then return nil end
    for _, squad in ipairs(team.squads) do
        local isMember = squad.leader == unit
        if not isMember and squad.members then
            for _, member in ipairs(squad.members) do
                if member == unit then
                    isMember = true
                    break
                end
            end
        end
        if isMember and IsValid(squad.currentTarget) and IsAlive(squad.currentTarget) then
            return squad.currentTarget
        end
    end
    return nil
end

local function GetNativeSquadTarget(team, unit, now)
    now = now or GetTime()
    EnsureNativeScoreCacheFresh(now)
    local entry = nativeScoreCache.squad[unit]
    if entry and now >= entry.at and now - entry.at < kNativeSquadCacheTtl then return entry.target end
    local target = GetNativeSquadTargetUncached(team, unit)
    nativeScoreCache.squad[unit] = { at = now, target = target }
    return target
end

local function GetNativeClassBonusUncached(config, candidate)
    local bonuses = config and config.nativeTargetClassBonuses
    if type(bonuses) ~= "table" then return 0.0 end
    local cls = string.lower(utility.CleanString(GetClassLabel(candidate)))
    local odf = string.lower(utility.CleanString(GetOdf(candidate) or ""))
    local role = aiCore.GetNativeAiRole(aiCore.GetOdfMeta(odf))
    local bestLength, bestBonus = 0, 0.0
    for key, value in pairs(bonuses) do
        local matcher = string.lower(tostring(key))
        local bonus = tonumber(value)
        if bonus and #matcher > bestLength
            and (matcher == role
                or string.find(cls, matcher, 1, true)
                or string.find(odf, matcher, 1, true)) then
            bestLength, bestBonus = #matcher, bonus
        end
    end
    return bestBonus
end

local function GetCachedCandOdf(h)
    local odf = nativeScoreCache.candOdf[h]
    if odf == nil then
        odf = string.lower(utility.CleanString(GetOdf(h) or ""))
        nativeScoreCache.candOdf[h] = odf
    end
    return odf
end

local function GetCachedUnitRole(h)
    local role = nativeScoreCache.unitRole[h]
    if role == nil then
        local odf = GetCachedCandOdf(h)
        role = aiCore.GetNativeAiRole(aiCore.GetOdfMeta(odf)) or false
        nativeScoreCache.unitRole[h] = role
    end
    return role or nil
end

local function GetCachedIsBuilding(h)
    local b = nativeScoreCache.isBuilding[h]
    if b == nil then
        b = IsBuilding(h) and true or false
        nativeScoreCache.isBuilding[h] = b
    end
    return b
end

local function GetNativeClassBonus(config, candidate, cachedOdf)
    if type(config) ~= "table" then return 0.0 end
    local odf = cachedOdf or GetCachedCandOdf(candidate)
    local perConfig = nativeScoreCache.bonus[config]
    if not perConfig then
        perConfig = {}
        nativeScoreCache.bonus[config] = perConfig
    end
    local bonus = perConfig[odf]
    if bonus == nil then
        bonus = GetNativeClassBonusUncached(config, candidate)
        perConfig[odf] = bonus
    end
    return bonus
end

-- Line-of-fire cache: friendly/allied craft handles + positions per team, rebuilt at most
-- every kLaneCacheInterval seconds from the object cache (no AllCraft scan per candidate).
local kLaneCacheInterval = 0.5
aiCore.LaneCache = aiCore.LaneCache or {}

local function GetLaneCache(teamNum)
    local now = GetTime()
    local cache = aiCore.LaneCache[teamNum]
    -- now < cache.at covers a clock that went backwards (restart / load).
    if cache and now >= cache.at and now - cache.at < kLaneCacheInterval then return cache end
    cache = cache or {}
    cache.at = now
    cache.builds = (cache.builds or 0) + 1
    local list, n = {}, 0
    for otherTeam, craft in pairs(aiCore.ObjectCache.teamCraft) do
        if otherTeam == teamNum or IsTeamAllied(teamNum, otherTeam) then
            for _, h in ipairs(craft) do
                if IsValid(h) and IsAlive(h) then
                    local p = GetPosition(h)
                    n = n + 1
                    list[n] = { h = h, x = p.x, y = p.y, z = p.z }
                end
            end
        end
    end
    cache.list = list
    aiCore.LaneCache[teamNum] = cache
    return cache
end

-- True when a friendly/allied craft sits between unit and candidate: nearer to the unit than
-- the candidate, farther than 5 m, within ~8.5 degrees of the firing line (cosine > 0.989)
-- AND within 12 m of the line (the angle alone makes the cone huge at long range).
-- Positions may be up to kLaneCacheInterval old.
-- Uses squared identities (0.989^2 = 0.978121, 12^2 = 144) to avoid math.sqrt in the inner loop.
local kFireLaneCos2 = 0.989 * 0.989
local kFireLanePerp2 = 12.0 * 12.0

function aiCore.IsFireLaneBlocked(unit, candidate, teamNum)
    local up, cp = GetPosition(unit), GetPosition(candidate)
    local ux, uy, uz = up.x, up.y, up.z
    local tx, ty, tz = cp.x - ux, cp.y - uy, cp.z - uz
    local tl2 = tx * tx + ty * ty + tz * tz
    if tl2 <= 25.0 then return false end
    local list = GetLaneCache(teamNum or GetTeamNum(unit)).list
    local invTl2 = 1.0 / tl2
    for i = 1, #list do
        local e = list[i]
        if e.h ~= unit and e.h ~= candidate then
            local ax, ay, az = e.x - ux, e.y - uy, e.z - uz
            local al2 = ax * ax + ay * ay + az * az
            if al2 > 25.0 and al2 < tl2 then
                local dot = ax * tx + ay * ty + az * tz
                if dot > 0.0 then
                    local dot2 = dot * dot
                    if dot2 > kFireLaneCos2 * al2 * tl2 and (al2 - dot2 * invTl2) < kFireLanePerp2 then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- Candidate scoring runs inside the stock ChooseAttackTarget search. The
-- engine still decides eligibility, visibility, category precedence, range,
-- and final task assignment; Lua only adjusts the distance-like comparison
-- value for candidates that already passed those native gates.
function aiCore.InstallNativeTargetScoring()
    if aiCore._nativeTargetScoringInstalled then return true end
    if not aiNative or not aiNative.SetTargetScoreHandler then return false end

    local function score_candidate(unit, candidate, baseDistance, stockLane)
        if not IsValid(unit) or not IsValid(candidate) then return nil end
        local teamNum = GetTeamNum(unit)
        local team = aiCore.ActiveTeams[teamNum]
        local config = ResolveNativeConfig(team)
        if not config or config.nativeTargetScoring == false then return nil end
        local now = GetTime()
        EnsureNativeScoreCacheFresh(now)
        local unitRole = GetCachedUnitRole(unit)

        local score = (tonumber(baseDistance) or 0.0)
            * (tonumber(config.nativeTargetDistanceWeight) or 1.0)

        -- Preserve a target long enough to finish an engagement without
        -- preventing a materially closer or more dangerous target from winning.
        if GetTarget(unit) == candidate then
            score = score - (tonumber(config.nativeTargetStickinessBonus) or 45.0)
        end
        if GetWhoShotMe(unit) == candidate then
            score = score - (tonumber(config.nativeTargetAttackerBonus) or 90.0)
        end
        if GetTarget(candidate) == unit then
            score = score - (tonumber(config.nativeTargetThreatBonus) or 35.0)
        end

        -- Focus fire is now a preference inside native scoring, not a forced
        -- post-selection replacement.
        if config.nativeFocusFire then
            local squadTarget = GetNativeSquadTarget(team, unit, now)
            if squadTarget == candidate then
                score = score - (tonumber(config.nativeTargetFocusBonus) or 125.0)
            end
        end

        local maxHealth = GetMaxHealth(candidate) or 0.0
        if maxHealth > 0.0 then
            local healthFraction = math.max(0.0,
                math.min(1.0, (GetCurHealth(candidate) or maxHealth) / maxHealth))
            score = score - ((1.0 - healthFraction)
                * (tonumber(config.nativeTargetFinishBonus) or 40.0))
        end

        score = score - GetNativeClassBonus(config, candidate)
        if unitRole == "scout" and GetCachedIsBuilding(candidate) then
            -- Scouts still may attack a building when it is the native search's
            -- best available lane, but prefer mobile threats and mine clearing.
            score = score + (tonumber(config.nativeScoutBuildingPenalty) or 45.0)
        end

        -- Prefer targets with a clear lane (a friendly in the way eats the shots).
        -- BZP rejected such targets outright; here it is only a score penalty.
        local blockedPenalty = tonumber(config.nativeTargetBlockedPenalty)
        if blockedPenalty == nil then blockedPenalty = 120.0 end
        if blockedPenalty > 0.0 and aiCore.IsFireLaneBlocked(unit, candidate, teamNum) then
            score = score + blockedPenalty
        end
        return math.max(0.0, score)
    end

    -- A Lua error must not propagate into the engine hook: nil keeps the stock score.
    local installed = aiNative.SetTargetScoreHandler(function(unit, candidate, baseDistance, stockLane)
        local ok, result = pcall(score_candidate, unit, candidate, baseDistance, stockLane)
        if not ok then
            if not aiCore._nativeScoreErrorLogged then
                aiCore._nativeScoreErrorLogged = true
                print("aiCore: native target score error: " .. tostring(result))
            end
            return nil
        end
        return result
    end)

    aiCore._nativeTargetScoringInstalled = installed and true or false
    return aiCore._nativeTargetScoringInstalled
end

function aiCore.ReapplyNativeTactics()
    if not aiNative then return end
    aiNative.ClearAll()
    aiCore._nativeSyncChecked = {}
    aiCore._nativeSyncFails = {}
    ResetNativeScoreCache(GetTime())
    for h in AllCraft() do
        -- team may be nil: player/unmanaged teams use DefaultNativeConfig.
        aiCore.ApplyNativeTactics(h, aiCore.ActiveTeams[GetTeamNum(h)])
    end
end

-- Mission scripts do not consistently forward every craft through
-- aiCore.AddObject. In particular, several stock-style missions deliberately
-- keep scripted enemy waves out of aiCore so their commands are not hijacked.
-- Native tuning is command-neutral, so discover missing craft independently
-- and push a policy once without registering them with any AI manager.
function aiCore.SyncNativeTactics()
    if not aiNative or not aiNative.IsAvailable() then return end

    local now = GetTime()
    if now < (aiCore._nextNativeTacticsSync or 0.0) then return end
    aiCore._nextNativeTacticsSync = now + 1.0

    -- Craft that already got an (empty/skipped) policy attempt are not re-probed every
    -- second; only a low-health band change re-evaluates them. checked[h] is the time after
    -- which a probe may repeat: math.huge for a settled unit, now + 10 s for a failed push.
    local checked = aiCore._nativeSyncChecked
    if not checked then
        checked = {}
        aiCore._nativeSyncChecked = checked
    end
    for h in pairs(checked) do
        if not IsValid(h) then checked[h] = nil end
    end
    local fails = aiCore._nativeSyncFails
    if not fails then
        fails = {}
        aiCore._nativeSyncFails = fails
    end
    for h in pairs(fails) do
        if not IsValid(h) then fails[h] = nil end
    end

    for h in AllCraft() do
        local existing = aiNative.GetUnitPolicy(h)
        local healthBandChanged = false
        if existing and existing.healthThreshold and existing.healthThreshold > 0.0 then
            local maxHealth = GetMaxHealth(h) or 0.0
            local healthFraction = maxHealth > 0.0
                and math.max(0.0, math.min(1.0, (GetCurHealth(h) or maxHealth) / maxHealth)) or 1.0
            local band = healthFraction <= existing.healthThreshold and "low" or "normal"
            healthBandChanged = band ~= existing.healthBand
        end
        if healthBandChanged or (not existing and (not checked[h] or now >= checked[h])) then
            local result = aiCore.ApplyNativeTactics(h, aiCore.ActiveTeams[GetTeamNum(h)])
            -- A failed push retries every 10 s, at most 3 times per unit.
            if result == false then
                fails[h] = (fails[h] or 0) + 1
                checked[h] = (fails[h] < 3) and (now + 10.0) or math.huge
            else
                fails[h] = nil
                checked[h] = math.huge
            end
        end
    end
end

-- True when a tracked guided missile is in flight toward h. Without the EXU ordnance
-- hooks nothing is tracked, so callers fall back to the attacker's loadout.
function aiCore.HasIncomingMissile(h)
    for _, threat in pairs(aiCore.TrackedOrdnanceThreats or {}) do
        if threat.target == h then return true end
    end
    return false
end

-- Loadout-based missile check for hit reactions. With the ordnance hooks installed it
-- also needs a missile actually in flight at the victim: a missile-armed attacker
-- hitting with its cannon must not trigger decoys or RED Field.
function aiCore.IsMissileAttack(victim, attacker)
    if not aiCore.IsMissileThreat(attacker) then return false end
    if aiCore._ordnanceHooksInstalled then return aiCore.HasIncomingMissile(victim) end
    return true
end

function aiCore.IsMissileThreat(attacker)
    if not IsValid(attacker) then return false end
    for i = 0, 4 do
        local w = string.lower(utility.CleanString(GetWeaponClass(attacker, i)))
        if w ~= "" then
            if string.find(w, "heat") or string.find(w, "image") or string.find(w, "hornet") or string.find(w, "shad")
                or string.find(w, "comet") or string.find(w, "radar") or string.find(w, "missile") then
                return true
            end
        end
    end
    return false
end

function aiCore.GetMissileThreatTypeFromHandle(attacker)
    if not IsValid(attacker) then return nil end
    for i = 0, 4 do
        local w = utility.CleanString(GetWeaponClass(attacker, i))
        if w ~= "" then
            local threatType = aiCore.GetMissileThreatType(w)
            if threatType then
                return threatType
            end
        end
    end
    return nil
end

aiCore.MissileThreatTypeCache = aiCore.MissileThreatTypeCache or {}

function aiCore.GetMissileThreatType(odf)
    if not odf or odf == "" then return nil end
    local cache = aiCore.MissileThreatTypeCache
    local cached = cache[odf]
    if cached ~= nil then return cached or nil end

    local s = string.lower(utility.CleanString(odf))
    if s == "" then
        cache[odf] = false
        return nil
    end

    -- Negative results are cached too (false): rapid-fire guns would otherwise reopen the
    -- ODF several times a second for every bullet.
    cached = cache[s]
    if cached ~= nil then
        cache[odf] = cached
        return cached or nil
    end
    local result = aiCore.ComputeMissileThreatType(s)
    local stored = result or false
    cache[s] = stored
    cache[odf] = stored
    return result
end

function aiCore.ComputeMissileThreatType(s)

    if string.find(s, "comet") or string.find(s, "radar") or string.find(s, "radarmsl") then
        return "radar"
    end
    if string.find(s, "hornet") or string.find(s, "heat") or string.find(s, "heatmsl") then
        return "heat"
    end
    if string.find(s, "shad") or string.find(s, "image") or string.find(s, "imagemsl") then
        return "image"
    end
    if string.find(s, "msl") or string.find(s, "missile") then
        return "tracking"
    end

    local odfHandle = OpenODF(s)
    if odfHandle then
        local weaponClass = string.lower(utility.CleanString(GetODFString(odfHandle, "WeaponClass", "classLabel", "")))
        local ordName = string.lower(utility.CleanString(GetODFString(odfHandle, "WeaponClass", "ordName", "")))
        local radarObject = string.lower(utility.CleanString(GetODFString(odfHandle, "RadarLauncherClass", "objectClass", "")))

        if weaponClass == "radarlauncher" or radarObject == "radarmsl" or string.find(ordName, "radar") then
            return "radar"
        end
        if weaponClass == "thermallauncher" or string.find(ordName, "heat") then
            return "heat"
        end
        if weaponClass == "imagelauncher" or string.find(ordName, "image") then
            return "image"
        end
        if string.find(ordName, "msl") or string.find(ordName, "missile") then
            return "tracking"
        end
    end

    return nil
end

function aiCore.GetDecoyOdfForUnit(h)
    if OpenODF("apdecoy") then return "apdecoy" end
    return nil
end

aiCore.DecoyState = aiCore.DecoyState or {}
function aiCore.TryDeployDecoy(h, cooldown)
    if not IsValid(h) or not IsAlive(h) or not IsCraft(h) then return false end
    if aiCore.IsHumanCraft(h) then return false end
    local owner = aiCore.ActiveTeams and aiCore.ActiveTeams[GetTeamNum(h)]
    if owner and owner.Config and owner.Config.humanRules then return false end
    local now = GetTime()
    local state = aiCore.DecoyState[h] or { nextTime = 0.0 }
    aiCore.DecoyState[h] = state
    cooldown = cooldown or 8.0
    if now < (state.nextTime or 0.0) then return false end
    if now < (state.nextRollTime or 0.0) then return false end

    local odf = aiCore.GetDecoyOdfForUnit(h)
    -- AI teams roll against the difficulty chance, once per threat window; allies keep always-drop.
    if odf and not aiCore.IsHumanTeam(GetTeamNum(h)) and math.random(100) > aiCore.GetDecoyChance() then
        state.nextRollTime = now + 3.0
        return false
    end
    if odf then
        local pos = GetPosition(h)
        if pos then
            local decoy = BuildObject(odf, GetTeamNum(h), pos)
            if IsValid(decoy) then
                state.nextTime = now + cooldown
                return true
            end
        end
    end

    return false
end

function aiCore.IsTrackingMissileOdf(odf)
    return aiCore.GetMissileThreatType(odf) ~= nil
end

aiCore.CountermeasureState = aiCore.CountermeasureState or {}
aiCore.TrackedOrdnanceThreats = aiCore.TrackedOrdnanceThreats or {}
aiCore.TrackedMissileAllocations = aiCore.TrackedMissileAllocations or {}

function aiCore.GetCountermeasureMask(h, threatType)
    if not IsValid(h) then return 0 end
    if threatType == "radar" then
        return aiCore.GetWeaponMask(h, { "redfld" })
    end
    if threatType == "heat" or threatType == "image" then
        return aiCore.GetWeaponMask(h, { "phantom" })
    end
    return 0
end

function aiCore.TryUseMissileCountermeasure(h, threatType, distance)
    if not IsValid(h) or not IsAlive(h) then return false end
    if aiCore.IsHumanCraft(h) then return false end

    local now = GetTime()
    local state = aiCore.CountermeasureState[h] or {
        nextFieldTime = 0.0,
        nextDecoyTime = 0.0
    }
    aiCore.CountermeasureState[h] = state

    local dedicatedMask = aiCore.GetCountermeasureMask(h, threatType)
    if dedicatedMask > 0 and now >= (state.nextFieldTime or 0.0) then
        FireWeaponMask(h, dedicatedMask)
        state.nextFieldTime = now + 3.5
        return true
    end

    local decoyThreshold = (threatType == "radar") and 150.0 or 120.0
    if distance <= decoyThreshold and now >= (state.nextDecoyTime or 0.0) then
        if aiCore.TryDeployDecoy(h, 5.0) then
            state.nextDecoyTime = now + 1.0
            return true
        end
    end

    return false
end

function aiCore.SelectLikelyMissileTarget(shooter, transform)
    if not IsValid(shooter) or not transform then return nil end

    local directTarget = GetCurrentWho(shooter)
    if IsValid(directTarget) and IsAlive(directTarget) and IsCraft(directTarget) and not IsAlly(shooter, directTarget) then
        return directTarget
    end

    local ordPos = MatrixToPosition(transform) or GetPosition(shooter)
    if not ordPos then return nil end

    local front = Normalize(SetVector(transform.front_x, transform.front_y, transform.front_z))
    local bestTarget = nil
    local bestScore = 999999

    for candidate in ObjectsInRange(650.0, ordPos) do
        if IsValid(candidate) and IsAlive(candidate) and IsCraft(candidate) and not IsAlly(shooter, candidate) then
            local toTarget = GetPosition(candidate) - ordPos
            local forwardDist = DotProduct(front, toTarget)
            if forwardDist > 0 then
                local lateralVec = toTarget - (front * forwardDist)
                local lateralDist = Length(lateralVec)
                if lateralDist < 140.0 then
                    local score = lateralDist + (forwardDist * 0.12)
                    if score < bestScore then
                        bestScore = score
                        bestTarget = candidate
                    end
                end
            end
        end
    end

    return bestTarget
end

function aiCore.RegisterTrackedOrdnanceThreat(odf, shooter, transform, ordnanceHandle)
    if not exu or not exu.GetOrdnanceAttribute then return false end
    if not ordnanceHandle or not IsValid(shooter) then return false end

    local threatType = aiCore.GetMissileThreatType(odf)
    if not threatType then return false end

    local target = aiCore.SelectLikelyMissileTarget(shooter, transform)
    if not IsValid(target) then return false end

    aiCore.TrackedOrdnanceThreats[ordnanceHandle] = {
        odf = string.lower(utility.CleanString(odf)),
        shooter = shooter,
        target = target,
        threatType = threatType,
        createdAt = GetTime(),
        expiresAt = GetTime() + 12.0,
        lastDistance = 999999.0
    }
    return true
end

function aiCore.RegisterTrackedMissileAllocation(odf, shooter, transform, ordnanceHandle)
    if not ordnanceHandle or not IsValid(shooter) or not IsAlive(shooter) then return false end

    local target = aiCore.SelectLikelyMissileTarget(shooter, transform)
    if not IsValid(target) or not IsAlive(target) or IsAlly(shooter, target) then
        return false
    end

    local profile = GetMissileWeaponProfile(odf)
    if not profile or not profile.damage or profile.damage <= 0.0 then
        return false
    end

    local now = GetTime()
    aiCore.TrackedMissileAllocations[ordnanceHandle] = {
        ordnanceHandle = ordnanceHandle,
        odf = string.lower(utility.CleanString(profile.ordName or odf)),
        shooter = shooter,
        teamNum = GetTeamNum(shooter),
        target = target,
        damage = profile.damage,
        createdAt = now,
        expiresAt = now + math.max(1.0, profile.lifeSpan or 10.0) + 0.35,
    }
    return true
end

function aiCore.UpdateTrackedMissileAllocations()
    local now = GetTime()
    for ordnanceHandle, entry in pairs(aiCore.TrackedMissileAllocations) do
        local shooter = entry.shooter
        local target = entry.target
        if now > (entry.expiresAt or 0.0)
            or not IsValid(target)
            or not IsAlive(target)
            or not IsValid(shooter)
            or not IsAlive(shooter)
            or IsAlly(shooter, target) then
            aiCore.TrackedMissileAllocations[ordnanceHandle] = nil
        end
    end
end

function aiCore.GetPendingMissileDamage(teamNum, target)
    if not IsValid(target) then return 0.0 end

    local total = 0.0
    for _, entry in pairs(aiCore.TrackedMissileAllocations) do
        if entry.teamNum == teamNum and entry.target == target then
            total = total + (entry.damage or 0.0)
        end
    end
    return total
end

function aiCore.GetPendingMissileCountForShooter(shooter, target)
    if not IsValid(shooter) or not IsValid(target) then return 0 end

    local count = 0
    for _, entry in pairs(aiCore.TrackedMissileAllocations) do
        if entry.shooter == shooter and entry.target == target then
            count = count + 1
        end
    end
    return count
end

function aiCore.FindMissileRetargetCandidate(shooter, currentTarget, teamNum, searchRadius, killBuffer)
    if not IsValid(shooter) or not IsAlive(shooter) then return nil end

    searchRadius = tonumber(searchRadius) or 200.0
    killBuffer = tonumber(killBuffer) or 1.1

    local bestTarget = nil
    local bestScore = nil
    for candidate in ObjectsInRange(searchRadius, shooter) do
        if IsValid(candidate)
            and IsAlive(candidate)
            and candidate ~= currentTarget
            and not IsAlly(shooter, candidate)
            and (IsCraft(candidate) or IsBuilding(candidate)) then
            local targetHealth = GetUnitCurrentHealthPoints(candidate)
            if targetHealth and targetHealth > 0.0 then
                local pendingDamage = aiCore.GetPendingMissileDamage(teamNum, candidate)
                local deficit = (targetHealth * killBuffer) - pendingDamage
                if deficit > 0.0 then
                    local dist = GetDistance(shooter, candidate)
                    local score = dist + math.min(deficit, 1200.0) * 0.05
                    if not bestScore or score < bestScore then
                        bestScore = score
                        bestTarget = candidate
                    end
                end
            end
        end
    end

    return bestTarget
end

function aiCore.UpdateTrackedOrdnanceThreats()
    if not exu or not exu.GetOrdnanceAttribute then return end

    local now = GetTime()
    local transformAttr = (exu.ORDNANCE and exu.ORDNANCE.TRANSFORM) or 1
    for ordnanceHandle, threat in pairs(aiCore.TrackedOrdnanceThreats) do
        local target = threat.target
        if not IsValid(target) or not IsAlive(target) or now > (threat.expiresAt or 0.0) then
            aiCore.TrackedOrdnanceThreats[ordnanceHandle] = nil
        else
            local ok, transform = pcall(exu.GetOrdnanceAttribute, ordnanceHandle, transformAttr)
            local ordPos = ok and transform and MatrixToPosition(transform) or nil
            if not ordPos then
                if now > ((threat.createdAt or now) + 1.5) then
                    aiCore.TrackedOrdnanceThreats[ordnanceHandle] = nil
                end
            else
                local distance = Length(GetPosition(target) - ordPos)
                local closing = distance < ((threat.lastDistance or distance) - 2.0)
                threat.lastDistance = distance

                local responseDistance = (threat.threatType == "radar") and 220.0 or 180.0
                if closing and distance <= responseDistance then
                    if aiCore.TryUseMissileCountermeasure(target, threat.threatType, distance) then
                        aiCore.TrackedOrdnanceThreats[ordnanceHandle] = nil
                    end
                end
            end
        end
    end
end

aiCore.ExuCallbackMux = aiCore.ExuCallbackMux or {
    installed = false,
    callbacks = {}
}

local function EnsureMuxSlot(name)
    local mux = aiCore.ExuCallbackMux
    local slot = mux.callbacks[name]
    if not slot then
        slot = {
            handlers = {},
            wrapper = nil,
            external = nil
        }
        mux.callbacks[name] = slot
    end
    return slot
end

-- Registers the multiplexer on exu once. Later callers (RegisterExuCallback) only add handlers:
-- modules that chain onto exu.BulletInit/BulletHit afterwards keep working because the chain
-- still ends at this wrapper. EnsureExuCallbackMultiplexer is the explicit re-arm.
function aiCore.InstallExuCallbackMultiplexer()
    if not exu then return false end
    if aiCore.ExuCallbackMux.installed then return true end

    local callbackNames = { "BulletInit", "BulletHit", "AddScrap" }
    for _, name in ipairs(callbackNames) do
        local slot = EnsureMuxSlot(name)
        if not slot.wrapper then
            slot.external = exu[name]
            slot.wrapper = function(...)
                local current = aiCore.ExuCallbackMux.callbacks[name]
                if not current then return end

                -- Re-entry guard: a third party that chained onto this wrapper (captured it as
                -- its "previous" callback) and was then adopted as `external` would otherwise
                -- call us back forever. The inner call is a no-op; the outer one runs everything.
                if current.running then return end
                current.running = true

                if type(current.external) == "function" and current.external ~= current.wrapper then
                    local ok, err = pcall(current.external, ...)
                    if not ok and aiCore.Debug then
                        print("aiCore exu mux external callback error (" .. name .. "): " .. tostring(err))
                    end
                end

                for _, fn in ipairs(current.handlers) do
                    local ok, err = pcall(fn, ...)
                    if not ok and aiCore.Debug then
                        print("aiCore exu mux handler error (" .. name .. "): " .. tostring(err))
                    end
                end
                current.running = false
            end
        end

        if exu[name] ~= slot.wrapper then
            if type(exu[name]) == "function" and exu[name] ~= slot.wrapper then
                slot.external = exu[name]
            end
            exu[name] = slot.wrapper
        end
    end

    aiCore.ExuCallbackMux.installed = true
    return true
end

function aiCore.EnsureExuCallbackMultiplexer()
    if not exu then return false end
    if not aiCore.ExuCallbackMux.installed then
        return aiCore.InstallExuCallbackMultiplexer()
    end

    for name, slot in pairs(aiCore.ExuCallbackMux.callbacks) do
        if slot.wrapper and exu[name] ~= slot.wrapper then
            if type(exu[name]) == "function" and exu[name] ~= slot.wrapper then
                slot.external = exu[name]
            end
            exu[name] = slot.wrapper
        end
    end
    return true
end

function aiCore.RegisterExuCallback(name, fn)
    if type(fn) ~= "function" then return false end
    if not aiCore.InstallExuCallbackMultiplexer() then return false end

    local slot = EnsureMuxSlot(name)
    for _, existing in ipairs(slot.handlers) do
        if existing == fn then return true end
    end
    table.insert(slot.handlers, fn)
    return true
end

function aiCore.SetupOrdnanceHooks()
    if aiCore._ordnanceHooksInstalled then return end
    local initInstalled = aiCore.RegisterExuCallback("BulletInit", function(odf, shooter, transform, ordnanceHandle)
        if not aiCore.IsTrackingMissileOdf(odf) then return end
        aiCore.RegisterTrackedOrdnanceThreat(odf, shooter, transform, ordnanceHandle)
        aiCore.RegisterTrackedMissileAllocation(odf, shooter, transform, ordnanceHandle)
    end)

    local hitInstalled = aiCore.RegisterExuCallback("BulletHit", function(odf, shooter, hitObject, transform, ordnanceHandle)
        if ordnanceHandle and aiCore.TrackedOrdnanceThreats then
            aiCore.TrackedOrdnanceThreats[ordnanceHandle] = nil
        end
        if ordnanceHandle and aiCore.TrackedMissileAllocations then
            aiCore.TrackedMissileAllocations[ordnanceHandle] = nil
        end
    end)

    aiCore._ordnanceHooksInstalled = (initInstalled or hitInstalled) and true or false
end

-- Path Utilities (no longer a global: the generic name collided with mission locals/globals)
local paths = {}
aiCore.paths = paths
function paths.GetPosition(p, pt)
    if type(p) ~= "string" then
        if IsValid(p) then return GetPosition(p) end -- Native GetPosition for handles
        return p                                     -- Already a vector or other data
    end
    pt = pt or 0
    local count = paths.GetPathPointCount(p)
    if count > pt then return GetPosition(p, pt) end
    return nil
end

function paths.GetPathPointCount(p)
    if type(p) ~= "string" then return 0 end
    return GetPathPointCount(p) or 0
end

function aiCore.GetPathPosition(name)
    return paths.GetPosition(name, 0)
end

local function ResolveReferencePosition(ref)
    if ref == nil then return nil end
    if type(ref) == "string" then
        return paths.GetPosition(ref, 0)
    end
    if type(ref) == "lightuserdata" and IsValid(ref) then
        return GetPosition(ref)
    end
    if type(ref) == "userdata" then
        local okValid, isValidRef = pcall(IsValid, ref)
        if okValid and isValidRef then
            local okPos, pos = pcall(GetPosition, ref)
            if okPos and pos ~= nil then
                return pos
            end
        end
        local ok, x, y, z = pcall(function()
            return ref.posit_x, ref.posit_y, ref.posit_z
        end)
        if ok and x ~= nil and y ~= nil and z ~= nil then
            return SetVector(x, y, z)
        end
    elseif type(ref) == "table" and IsMatrixLike(ref) then
        return MatrixToPosition(ref)
    end
    return ref
end

local function DistanceBetweenRefs(a, b)
    local aPos = ResolveReferencePosition(a)
    local bPos = ResolveReferencePosition(b)
    if not aPos or not bPos then return 999999 end
    local ok, distance = pcall(function()
        return Length(aPos - bPos)
    end)
    if ok and distance ~= nil then
        return distance
    end

    local okA, validA = pcall(IsValid, a)
    local okB, validB = pcall(IsValid, b)
    if okA and validA and okB and validB then
        local okDist, handleDistance = pcall(GetDistance, a, b)
        if okDist and handleDistance ~= nil then
            return handleDistance
        end
    end

    return 999999
end

local function RemoveFromList(list, value)
    if not list then return false end
    for i = #list, 1, -1 do
        if list[i] == value then
            table.remove(list, i)
            return true
        end
    end
    return false
end

local function IsSpecializedPoolClass(classLabel)
    if not classLabel or classLabel == "" then return false end
    return string.find(classLabel, utility.ClassLabel.MINELAYER) ~= nil
        or string.find(classLabel, utility.ClassLabel.HOWITZER) ~= nil
        or string.find(classLabel, utility.ClassLabel.TURRET) ~= nil
        or string.find(classLabel, utility.ClassLabel.TURRET_TANK) ~= nil
        or string.find(classLabel, utility.ClassLabel.APC) ~= nil
        or string.find(classLabel, utility.ClassLabel.TUG) ~= nil
        or string.find(classLabel, utility.ClassLabel.WALKER) ~= nil
end

local function PruneSpecializedPoolUnits(list)
    if not list then return end
    for i = #list, 1, -1 do
        local h = list[i]
        local cls = string.lower(utility.CleanString(GetClassLabel(h)))
        if not IsValid(h) or IsSpecializedPoolClass(cls) then
            table.remove(list, i)
        end
    end
end

local function Clamp(value, minimum, maximum)
    if value < minimum then return minimum end
    if value > maximum then return maximum end
    return value
end

local function GetStrategicRefKey(ref)
    if ref == nil then return nil end
    if type(ref) == "string" then
        return "path:" .. ref
    end
    if IsValid(ref) then
        return ref
    end

    local pos = ResolveReferencePosition(ref)
    if pos then
        return string.format("pos:%d:%d", math.floor(pos.x + 0.5), math.floor(pos.z + 0.5))
    end

    return tostring(ref)
end

function aiCore.EstimateCombatStrength(h)
    if not IsValid(h) or not IsAlive(h) then return 0.0 end

    local classLabel = string.lower(utility.CleanString(GetClassLabel(h)))
    local maxHealth = math.max(GetMaxHealth(h) or 0.0, 1.0)
    local healthRatio = Clamp((GetCurHealth(h) or maxHealth) / maxHealth, 0.15, 1.5)

    if IsBuilding(h) then
        local base = 1.5
        if string.find(classLabel, utility.ClassLabel.RECYCLER)
            or string.find(classLabel, utility.ClassLabel.FACTORY)
            or string.find(classLabel, utility.ClassLabel.ARMORY)
            or string.find(classLabel, utility.ClassLabel.CONSTRUCTOR) then
            base = 4.5
        elseif string.find(classLabel, utility.ClassLabel.REPAIR_DEPOT)
            or string.find(classLabel, utility.ClassLabel.SUPPLY_DEPOT)
            or string.find(classLabel, utility.ClassLabel.HOWITZER)
            or string.find(classLabel, utility.ClassLabel.TURRET) then
            base = 3.5
        elseif string.find(classLabel, utility.ClassLabel.POWERPLANT)
            or string.find(classLabel, utility.ClassLabel.BARRACKS) then
            base = 2.5
        end
        return base * healthRatio
    end

    if not IsCraft(h) then
        return 0.5 * healthRatio
    end

    local weaponScore = 0.0
    for i = 0, 4 do
        local w = string.lower(utility.CleanString(GetWeaponClass(h, i)))
        if w ~= "" then
            weaponScore = weaponScore + 0.45
            if string.find(w, "msl") or string.find(w, "missile") then
                weaponScore = weaponScore + 0.2
            elseif string.find(w, "mortar") or string.find(w, "howitzer") then
                weaponScore = weaponScore + 0.35
            elseif string.find(w, "thump") then
                weaponScore = weaponScore + 0.6
            end
        end
    end

    local classBonus = 0.8
    if string.find(classLabel, utility.ClassLabel.WALKER) then
        classBonus = 3.0
    elseif string.find(classLabel, utility.ClassLabel.HOWITZER) then
        classBonus = 2.7
    elseif string.find(classLabel, "tank") or string.find(classLabel, "rocket") or string.find(classLabel, "bomber") then
        classBonus = 2.0
    elseif string.find(classLabel, utility.ClassLabel.APC) or string.find(classLabel, utility.ClassLabel.MINELAYER) then
        classBonus = 1.4
    elseif string.find(classLabel, utility.ClassLabel.SCAVENGER) or string.find(classLabel, utility.ClassLabel.TUG) then
        classBonus = 0.7
    elseif string.find(classLabel, utility.ClassLabel.PERSON) then
        classBonus = 0.4
    end

    return (classBonus + weaponScore) * healthRatio
end

aiCore.EmptyList = aiCore.EmptyList or {}
-- Object cache. Incremental: AddObject/CreateObject feed TrackWorldObject, DeleteObject feeds
-- UntrackWorldObject, and each tracked handle sits in exactly the category lists it belongs to.
-- The only full (re)build is on Load (and the explicit ResetObjectCacheTracking + Track passes
-- missions do). Between those, a cheap revalidation pass compares each entry with the engine
-- (alive / team / independence lock) and moves only the entries that changed.
aiCore.ObjectCache = aiCore.ObjectCache or {
    lastCraftUpdate = -999.0,
    craftUpdateInterval = 1.0,
    lastObjectUpdate = -999.0,
    objectUpdateInterval = 8.0,
    revalidateAll = false,
    handles = {},
    handleSet = {},
    info = {},
    teamCraft = {},
    teamBuildings = {},
    teamTargets = {},
    targetDirty = {},
    pilotPersons = {},
    scrapObjects = {},
    geyserObjects = {},
    allBuildings = {}
}

-- Ask the next RefreshObjectCache to revalidate every entry.
function aiCore.InvalidateObjectCache()
    aiCore.ObjectCache.revalidateAll = true
end

local function RemoveFromCacheList(list, h)
    if not list then return end
    for index = #list, 1, -1 do
        if list[index] == h then
            table.remove(list, index)
            return
        end
    end
end

-- Newest first: the previous full rebuild walked the handle list from the end, so the most
-- recently tracked object came first in every list.
local function AddToCacheList(map, key, h)
    local list = map[key]
    if not list then
        list = {}
        map[key] = list
    end
    table.insert(list, 1, h)
end

-- What a live handle currently is, from the engine's point of view.
-- Returns kind ("craft" | "person" | "building" | "scrap" | "geyser" | "none" | "dead"), team, fast
-- (craft/person entries are revalidated more often than buildings and props).
local function ClassifyCacheEntry(h)
    local fast = IsCraft(h) or IsPerson(h)
    if not IsAlive(h) then return "dead", nil, fast end
    if IsCraft(h) then
        if IsIndependenceLocked(h) then return "none", nil, true end
        local team = GetTeamNum(h)
        if team and team >= 0 then return "craft", team, true end
        return "none", nil, true
    elseif IsBuilding(h) then
        -- The engine calls loose scrap a building too.
        if string.lower(utility.CleanString(GetClassLabel(h))) == utility.ClassLabel.SCRAP then
            return "scrap", nil, false
        end
        local team = GetTeamNum(h)
        return "building", (team and team >= 0) and team or nil, false, aiCore.IsGeyserObject(h)
    elseif IsPerson(h) then
        if IsIndependenceLocked(h) then return "none", nil, true end
        return "person", nil, true
    end
    local cls = string.lower(utility.CleanString(GetClassLabel(h)))
    if cls == utility.ClassLabel.SCRAP then return "scrap", nil, false end
    if aiCore.IsGeyserObject(h) then return "geyser", nil, false end
    return "none", nil, false
end

local function DetachCacheEntry(cache, h, entry)
    if not entry then return end
    local kind = entry.kind
    if kind == "craft" then
        RemoveFromCacheList(cache.teamCraft[entry.team], h)
        cache.targetDirty[entry.team] = true
    elseif kind == "building" then
        RemoveFromCacheList(cache.allBuildings, h)
        if entry.team then
            RemoveFromCacheList(cache.teamBuildings[entry.team], h)
            cache.targetDirty[entry.team] = true
        end
        if entry.geyser then RemoveFromCacheList(cache.geyserObjects, h) end
    elseif kind == "person" then
        RemoveFromCacheList(cache.pilotPersons, h)
    elseif kind == "scrap" then
        RemoveFromCacheList(cache.scrapObjects, h)
    elseif kind == "geyser" then
        RemoveFromCacheList(cache.geyserObjects, h)
    end
end

local function AttachCacheEntry(cache, h, entry)
    local kind = entry.kind
    if kind == "craft" then
        AddToCacheList(cache.teamCraft, entry.team, h)
        cache.targetDirty[entry.team] = true
    elseif kind == "building" then
        table.insert(cache.allBuildings, 1, h)
        if entry.team then
            AddToCacheList(cache.teamBuildings, entry.team, h)
            cache.targetDirty[entry.team] = true
        end
        if entry.geyser then table.insert(cache.geyserObjects, 1, h) end
    elseif kind == "person" then
        table.insert(cache.pilotPersons, 1, h)
    elseif kind == "scrap" then
        table.insert(cache.scrapObjects, 1, h)
    elseif kind == "geyser" then
        table.insert(cache.geyserObjects, 1, h)
    end
end

-- Bring one handle's cache membership in line with the engine. Returns false if the handle is
-- gone (callers drop it).
local function SyncCacheEntry(cache, h)
    if not IsValid(h) then return false end
    local kind, team, fast, geyser = ClassifyCacheEntry(h)
    local old = cache.info[h]
    if old and old.kind == kind and old.team == team and (old.geyser or false) == (geyser or false) then
        return true
    end
    DetachCacheEntry(cache, h, old)
    local entry = { kind = kind, team = team, fast = fast, geyser = geyser or false }
    cache.info[h] = entry
    AttachCacheEntry(cache, h, entry)
    return true
end

function aiCore.ResetObjectCacheTracking()
    local cache = aiCore.ObjectCache
    cache.handles = {}
    -- At mission start and after Load the engine lists the map's loose scrap only some ticks
    -- later and reports it to nobody: look again on the first few slow passes.
    cache.rescans = 3
    cache.handleSet = {}
    cache.info = {}
    cache.teamCraft = {}
    cache.teamBuildings = {}
    cache.teamTargets = {}
    cache.targetDirty = {}
    cache.pilotPersons = {}
    cache.scrapObjects = {}
    cache.geyserObjects = {}
    cache.allBuildings = {}
    cache.lastCraftUpdate = GetTime()
    cache.lastObjectUpdate = GetTime()
    cache.revalidateAll = false
end

function aiCore.TrackWorldObject(h)
    local cache = aiCore.ObjectCache
    if not h or not IsValid(h) or cache.handleSet[h] then
        return false
    end
    cache.handleSet[h] = true
    cache.handles[#cache.handles + 1] = h
    SyncCacheEntry(cache, h)
    return true
end

function aiCore.UntrackWorldObject(h)
    local cache = aiCore.ObjectCache
    if not h or not cache.handleSet[h] then return end
    cache.handleSet[h] = nil
    for index = #cache.handles, 1, -1 do
        if cache.handles[index] == h then
            table.remove(cache.handles, index)
            break
        end
    end
    DetachCacheEntry(cache, h, cache.info[h])
    cache.info[h] = nil
end

-- Revalidate tracked entries against the engine. force (or an explicit InvalidateObjectCache)
-- checks every entry; otherwise craft/persons are checked every craftUpdateInterval and
-- buildings/props every objectUpdateInterval. Only changed entries are touched.
function aiCore.RefreshObjectCache(force)
    local cache = aiCore.ObjectCache
    local now = GetTime()
    local all = force or cache.revalidateAll
    local doFast = all or now >= ((cache.lastCraftUpdate or -999.0) + (cache.craftUpdateInterval or 1.0))
    local doSlow = all or now >= ((cache.lastObjectUpdate or -999.0) + (cache.objectUpdateInterval or 8.0))
    if not doFast and not doSlow then return end

    if (cache.rescans or 0) > 0 and now >= ((cache.lastObjectUpdate or -999.0) + (cache.objectUpdateInterval or 8.0)) then
        cache.rescans = cache.rescans - 1
        for h in AllObjects() do aiCore.TrackWorldObject(h) end
    end

    for index = #cache.handles, 1, -1 do
        local h = cache.handles[index]
        local entry = cache.info[h]
        if all or (entry and entry.fast and doFast) or ((not entry or not entry.fast) and doSlow) then
            if not SyncCacheEntry(cache, h) then
                cache.handleSet[h] = nil
                table.remove(cache.handles, index)
                DetachCacheEntry(cache, h, entry)
                cache.info[h] = nil
            end
        end
    end

    if doFast then cache.lastCraftUpdate = now end
    if doSlow then cache.lastObjectUpdate = now end
    cache.revalidateAll = false
end

-- Fog of war (player rules only). While a team with humanRules updates it is the viewer, and the
-- lists of its enemies below hold only what it knows (Team:Look). aiCore.AsViewer runs a function so.
local viewer = nil

function aiCore.AsViewer(team, fn, ...)
    local before = viewer
    viewer = team and team.Config and team.Config.humanRules and team or nil
    local ok, result = pcall(fn, ...)
    viewer = before
    if not ok then error(result, 0) end
    return result
end

local function KnownList(teamNum, kind)
    if not viewer or not viewer.known or teamNum == viewer.teamNum or IsTeamAllied(teamNum, viewer.teamNum) then
        return nil
    end
    local known = viewer.known[teamNum]
    return known and known[kind] or aiCore.EmptyList
end

function aiCore.GetCachedBuildings(teamNum)
    if teamNum == nil then
        return aiCore.ObjectCache.allBuildings or aiCore.EmptyList
    end
    local seen = KnownList(teamNum, "buildings")
    if seen then return seen end
    local list = aiCore.ObjectCache.teamBuildings[teamNum]
    if list then return list end
    return aiCore.EmptyList
end

function aiCore.GetCachedGeyserObjects()
    local list = aiCore.ObjectCache.geyserObjects
    if list then return list end
    return aiCore.EmptyList
end

function aiCore.GetCachedScrapObjects()
    local list = aiCore.ObjectCache.scrapObjects
    if list then return list end
    return aiCore.EmptyList
end

function aiCore.GetCachedPilotPersons()
    local list = aiCore.ObjectCache.pilotPersons
    if list then return list end
    return aiCore.EmptyList
end

function aiCore.GetCachedTeamCraft(teamNum)
    local seen = KnownList(teamNum, "craft")
    if seen then return seen end
    local list = aiCore.ObjectCache.teamCraft[teamNum]
    if list then return list end
    return aiCore.EmptyList
end

-- Craft then buildings of a team, rebuilt lazily when either membership changed.
function aiCore.GetCachedTeamTargets(teamNum)
    local seen = KnownList(teamNum, "targets")
    if seen then return seen end
    local cache = aiCore.ObjectCache
    if cache.targetDirty[teamNum] or (cache.teamTargets[teamNum] == nil
        and (cache.teamCraft[teamNum] or cache.teamBuildings[teamNum])) then
        local merged = {}
        for _, h in ipairs(cache.teamCraft[teamNum] or aiCore.EmptyList) do merged[#merged + 1] = h end
        for _, h in ipairs(cache.teamBuildings[teamNum] or aiCore.EmptyList) do merged[#merged + 1] = h end
        cache.teamTargets[teamNum] = merged
        cache.targetDirty[teamNum] = nil
    end
    local list = cache.teamTargets[teamNum]
    if list then return list end
    return aiCore.EmptyList
end

-- Find an occupied, snipable enemy craft without calling ObjectsInRange.
-- The object cache is refreshed at most once per second, so this remains a
-- bounded list walk even when several pilot teams are active.
-- `excluded` is an optional handle -> expiry-time table of targets this shooter must skip.
function aiCore.FindNearestSniperTarget(shooter, maxRange, preferredTeam, excluded)
    if not IsValid(shooter) or not IsAlive(shooter) or not IsPerson(shooter) then
        return nil
    end

    local shooterTeam = GetTeamNum(shooter)
    local range = maxRange or 200.0
    local best = nil
    local bestDistance = range
    local checkedTeam = {}
    local now = GetTime()

    local function CheckTeam(teamNum)
        if teamNum == nil or checkedTeam[teamNum] or teamNum == shooterTeam then return end
        checkedTeam[teamNum] = true

        for _, candidate in ipairs(aiCore.GetCachedTeamCraft(teamNum)) do
            if IsValid(candidate) and IsAlive(candidate) and candidate ~= shooter
                and not IsAlly(shooter, candidate)
                and not (excluded and (excluded[candidate] or 0.0) > now)
                and utility.CanSnipe(candidate)
                and IsAliveAndPilot(candidate)
                and not IsCloaked(candidate) then
                local distance = GetDistance(shooter, candidate)
                if distance < bestDistance then
                    best = candidate
                    bestDistance = distance
                end
            end
        end
    end

    CheckTeam(preferredTeam)
    if best then return best end

    -- A mission can have more than one hostile team. The preferred team is
    -- normally enough; this fallback preserves the old nearest-enemy behavior
    -- when the primary team has no eligible craft.
    for teamNum = 1, 15 do
        CheckTeam(teamNum)
    end

    return best
end

-- For the commander on foot: an enemy player in range first, then the dearest crewed enemy craft.
function aiCore.FindBestSniperTarget(shooter, range, excluded)
    local team, now = GetTeamNum(shooter), GetTime()
    local best, bestValue, bestDistance = nil, -1, 0
    for enemy = 1, 15 do
        if enemy ~= team and not IsTeamAllied(team, enemy) then
            for _, h in ipairs(aiCore.GetCachedTeamCraft(enemy)) do
                if IsValid(h) and IsAlive(h) and not (excluded and (excluded[h] or 0.0) > now)
                    and utility.CanSnipe(h) and IsAliveAndPilot(h) and not IsCloaked(h) then
                    local distance = GetDistance(shooter, h)
                    if distance < range then
                        local value = aiCore.IsHumanCraft(h) and 1000
                            or producer.GetOdfCosts(GetOdf(h))
                        if value > bestValue or (value == bestValue and distance < bestDistance) then
                            best, bestValue, bestDistance = h, value, distance
                        end
                    end
                end
            end
        end
    end
    return best
end

-- Integrated Producer Logic
producer = {
    Queue = {}, -- table<TeamNum, list<Job>>
    Orders = {} -- table<Handle, Job>
}
-- Also reachable as aiCore.producer. The bare global stays as a compatibility alias: the
-- Tools/RuntimeTests suites read it directly.
aiCore.producer = producer

function producer.IsSameJob(a, b)
    if a == b then return true end
    if not a or not b then return false end
    local aData = a.data or aiCore.EmptyList
    local bData = b.data or aiCore.EmptyList
    return string.lower(utility.CleanString(a.odf or "")) == string.lower(utility.CleanString(b.odf or ""))
        and aData.priority == bData.priority
        and aData.producer == bData.producer
        and aData.type == bData.type
end

-- True when a deployed producer that could take a job of this kind exists (it may be busy).
function producer.HasLiveProducerFor(team, requiredProducer, isBuildingJob, recyclerOnly)
    local function live(h) return IsValid(h) and IsAlive(h) and (IsDeployed == nil or IsDeployed(h)) end
    if requiredProducer == "recycler" then return live(GetRecyclerHandle(team)) end
    if requiredProducer == "factory" then return live(GetFactoryHandle(team)) end
    if requiredProducer == "armory" then return live(GetArmoryHandle(team)) end
    if requiredProducer == "constructionrig" or isBuildingJob then
        local con = GetConstructorHandle(team)
        return IsValid(con) and IsAlive(con)
    end
    if requiredProducer then return true end
    return live(GetRecyclerHandle(team)) or (not recyclerOnly and live(GetFactoryHandle(team)))
end

-- True when a queued job or an issued order still exists for (team, odf, priority).
function producer.HasPendingJobFor(team, odf, priority)
    local key = string.lower(utility.CleanString(odf or ""))
    for _, queued in ipairs(producer.Queue[team] or aiCore.EmptyList) do
        if string.lower(utility.CleanString(queued.odf or "")) == key
            and queued.data and queued.data.priority == priority then
            return true
        end
    end
    for proc, active in pairs(producer.Orders or aiCore.EmptyList) do
        local job = (type(active) == "table" and active.job) or active
        if job and producer.GetOrderTeam(proc, active) == team
            and string.lower(utility.CleanString(job.odf or "")) == key
            and job.data and job.data.priority == priority then
            return true
        end
    end
    return false
end

-- Number of live team objects with this odf near a producer (used to notice a finished
-- build the mission never forwarded to aiCore.AddObject).
function producer.CountNearbyOdf(builder, odf, team)
    if not IsValid(builder) then return 0 end
    local count = 0
    for obj in ObjectsInRange(150, builder) do
        if IsValid(obj) and obj ~= builder and GetTeamNum(obj) == team and IsOdf(obj, odf) then
            count = count + 1
        end
    end
    return count
end

function producer.HasQueuedJob(team, job)
    for _, queued in ipairs(producer.Queue[team] or aiCore.EmptyList) do
        if producer.IsSameJob(queued, job) then return true end
    end
    return false
end

function producer.RequeueJob(team, job, teamObj, reason)
    if team == nil or not job then return false end
    producer.Queue[team] = producer.Queue[team] or {}
    if producer.HasQueuedJob(team, job) then return false end
    table.insert(producer.Queue[team], job)
    producer.SortQueue(team, teamObj)
    if aiCore.Debug then
        print("aiCore: Team " .. tostring(team) .. " recovered production job "
            .. tostring(job.odf) .. " (" .. tostring(reason or "retry") .. ")")
    end
    return true
end

function producer.GetOrderTeam(builder, active)
    if type(active) == "table" and active.team ~= nil then return active.team end
    if IsValid(builder) then return GetTeamNum(builder) end
    return nil
end

function producer.ClearTeam(team)
    producer.Queue[team] = {}
    for builder, active in pairs(producer.Orders or aiCore.EmptyList) do
        if producer.GetOrderTeam(builder, active) == team then
            producer.Orders[builder] = nil
        end
    end
end

function producer.GetQueueOwner(teamNum, teamObj)
    if teamObj and teamObj.teamNum == teamNum then return teamObj end
    if aiCore and aiCore.ActiveTeams then
        return aiCore.ActiveTeams[teamNum]
    end
    return nil
end

-- Wanted scavengers, clamped to the difficulty cap (Config.unitCaps.scavenger) so a team
-- never waits for scavengers CheckBuildList will not queue. withCount adds scavengerCount.
function aiCore.WantedScavengers(teamObj, withCount)
    local config = teamObj and teamObj.Config
    if not config then return 0 end
    local wanted = config.minScavengers or 0
    if withCount then wanted = math.max(wanted, config.scavengerCount or 0) end
    local cap = config.unitCaps and config.unitCaps.scavenger
    if cap then wanted = math.min(wanted, cap) end
    return wanted
end

-- True while a team holds fewer live scavengers than it wants (Config.minScavengers, else the
-- difficulty's Config.scavengerCount).
local function BelowMinScavengers(teamObj)
    local minScavengers = aiCore.WantedScavengers(teamObj, true)
    if teamObj.ScavengersBeforeConstructor then
        minScavengers = math.min(minScavengers, teamObj:ScavengersBeforeConstructor() or minScavengers)
    end
    if minScavengers <= 0 then return false end
    local count = 0
    for _, s in ipairs(teamObj.scavengers or aiCore.EmptyList) do
        if IsValid(s) and IsAlive(s) then count = count + 1 end
    end
    return count < minScavengers
end

function producer.GetJobSortScore(job, teamObj)
    local basePriority = (job and job.data and job.data.priority) or 999999
    -- Economy first, as the native AIPs do: below the wanted count, scavengers outrank every job
    -- (other work only drains the scrap they would bring in).
    local units = teamObj and aiCore.Units and aiCore.Units[teamObj.faction]
    if units and units.scavenger and job and job.odf == units.scavenger and BelowMinScavengers(teamObj) then
        return -1000000 -- below any account-weighted score (GetEffectiveBuildPriority)
    end
    if teamObj and teamObj.GetEffectiveBuildPriority then
        return teamObj:GetEffectiveBuildPriority((job.data and job.data.account) or nil, basePriority, job.data)
    end
    return basePriority
end

function producer.SortQueue(teamNum, teamObj)
    local queue = producer.Queue[teamNum]
    if not queue then return end
    local owner = producer.GetQueueOwner(teamNum, teamObj)
    table.sort(queue, function(a, b)
        local ap = producer.GetJobSortScore(a, owner)
        local bp = producer.GetJobSortScore(b, owner)
        if ap == bp then
            local apr = (a.data and a.data.priority) or 999999
            local bpr = (b.data and b.data.priority) or 999999
            return apr < bpr
        end
        return ap < bp
    end)
end

function producer.QueueJob(odf, team, location, builder, data)
    if not producer.Queue[team] then producer.Queue[team] = {} end
    table.insert(producer.Queue[team], {
        odf = odf,
        location = location,
        builder = builder, -- TeamSlotInteger (Optional)
        data = data
    })
    producer.SortQueue(team)
end

-- Native GameObjectClass prototypes whose default pilotCost is 1 when omitted from the ODF.
-- Producers (recycler/factory/armory/constructionrig), SAVs, gun towers (turret), buildings,
-- mines and powerups default to 0.
local DEFAULT_PILOT_COST_CLASSES = {
    apc = true,
    craft = true,
    hover = true,
    howitzer = true,
    minelayer = true,
    person = true,
    scavenger = true,
    tug = true,
    turrettank = true,
    walker = true,
    wingman = true,
}

-- ODF costs never change at runtime: read each ODF once instead of twice per job every pass.
producer.CostCache = producer.CostCache or {}
function producer.GetOdfCosts(odf)
    local key = string.lower(tostring(odf))
    local cached = producer.CostCache[key]
    if cached then return cached.scrap, cached.pilot end
    local h = OpenODF(odf)
    if not h then return 0, 0 end
    local cls = string.lower(utility.CleanString(GetODFString(h, "GameObjectClass", "classLabel", "") or ""))
    local defaultPilot = DEFAULT_PILOT_COST_CLASSES[cls] and 1 or 0
    cached = {
        scrap = GetODFInt(h, "GameObjectClass", "scrapCost", 0) or 0,
        pilot = GetODFInt(h, "GameObjectClass", "pilotCost", defaultPilot) or defaultPilot
    }
    producer.CostCache[key] = cached
    return cached.scrap, cached.pilot
end

function producer.ProcessQueues(teamObj)
    if teamObj.Config and not teamObj.Config.manageFactories then return end
    local team = teamObj.teamNum
    local queue = producer.Queue[team]
    if not queue then
        queue = {}
        producer.Queue[team] = queue
    end
    if teamObj.UpdateBuildAccountState then
        teamObj:UpdateBuildAccountState()
    end

    -- Recover from stuck/failed build orders so one bad command cannot block a producer forever.
    for proc, active in pairs(producer.Orders) do
        local job = active
        local issuedAt = 0
        if type(active) == "table" and active.job then
            job = active.job
            issuedAt = active.issuedAt or 0
        end

        local orderTeam = producer.GetOrderTeam(proc, active)
        local builderChangedTeam = IsValid(proc) and orderTeam ~= nil and GetTeamNum(proc) ~= orderTeam

        if (not IsValid(proc) or builderChangedTeam) and orderTeam == team then
            producer.RequeueJob(team, job, teamObj, builderChangedTeam and "builder_changed_team" or "builder_lost")
            producer.Orders[proc] = nil
        elseif IsValid(proc) and orderTeam == team and job
            and (GetTime() - issuedAt) > ((job.data and job.data.type == "building") and 20.0
                or aiCore.Constants.PRODUCER_ORDER_STALL) and not IsBusy(proc) then
            if type(active) == "table" and active.baseCount ~= nil
                and producer.CountNearbyOdf(proc, job.odf, team) > active.baseCount then
                -- The unit was built but nothing forwarded it to aiCore.AddObject. Requeueing
                -- would build it twice, so treat the order as complete.
                producer.Orders[proc] = nil
            elseif teamObj:IsSingletonProducerOdf(job.odf) and teamObj:HasLiveObjectOfOdf(job.odf) then
                local manager = job.data and job.data.producer == "factory"
                    and teamObj.factoryMgr or teamObj.recyclerMgr
                local priority = job.data and job.data.priority
                for i, item in ipairs((manager and manager.queue) or aiCore.EmptyList) do
                    if item.odf == job.odf and item.priority == priority then
                        table.remove(manager.queue, i)
                        break
                    end
                end
            else
                producer.RequeueJob(team, job, teamObj, "stuck_order")
            end
            producer.Orders[proc] = nil
        end
    end

    if teamObj.BuildEmergencyDefender and teamObj:BuildEmergencyDefender() then return end
    if teamObj.BuildSpecialOrder and teamObj:BuildSpecialOrder() then return end
    if #queue == 0 then return end

    producer.SortQueue(team, teamObj)

    -- Identify available producers
    local producers = {}
    -- A Recycler builds only once deployed; an order given while it drives is dropped by the game.
    if teamObj.recyclerMgr and IsValid(teamObj.recyclerMgr.handle) and not IsBusy(teamObj.recyclerMgr.handle)
        and IsDeployed(teamObj.recyclerMgr.handle) then
        table.insert(producers, teamObj.recyclerMgr.handle)
    end
    if teamObj.factoryMgr and IsValid(teamObj.factoryMgr.handle) and not IsBusy(teamObj.factoryMgr.handle) and IsDeployed(teamObj.factoryMgr.handle) then
        table.insert(producers, teamObj.factoryMgr.handle)
    end
    if teamObj.constructorMgr and IsValid(teamObj.constructorMgr.handle) and not IsBusy(teamObj.constructorMgr.handle) then
        table.insert(producers, teamObj.constructorMgr.handle)
    end

    if #producers == 0 then return end

    local scrap = GetScrap(team)
    local maxScrap = GetMaxScrap(team)
    local pilotCharge = GetPilot(team)

    local removals = {}

    -- Scrap reserved for work that outranks the job being considered: the constructor's pending
    -- building and the highest-priority unit we cannot afford yet. Lower-priority jobs only
    -- spend what is left above the reserve, so cheap spam cannot starve them forever.
    local reserve = 0
    local reservedUnaffordable = false
    local activeBuild = teamObj.constructorMgr and teamObj.constructorMgr.activeJob or nil
    local cHandle = teamObj.constructorMgr and teamObj.constructorMgr.handle
    if activeBuild and IsValid(cHandle) and not (teamObj.IsReplacingFactory and teamObj:IsReplacingFactory())
        and not ((activeBuild.buildAttempts or 0) > 0 and IsBusy(cHandle)) then
        -- Reserve only once the constructor is at the site (about to build), not while it
        -- travels or the job is deferred. The game takes the scrap when the work starts, not
        -- with the order: a unit bought in between left the constructor waiting for minutes.
        local sitePos = ResolveJobPosition(activeBuild.path)
        -- A silo is cheap and pays for itself, so its scrap is kept during the drive as well.
        local silo = aiCore.Units[teamObj.faction] and aiCore.Units[teamObj.faction].silo
        if sitePos and type(sitePos) ~= "string"
            and ((silo and activeBuild.odf == silo)
                or GetDistance(cHandle, sitePos) <= aiCore.Constants.BUILDING_DETECTION_RANGE) then
            reserve = reserve + (producer.GetOdfCosts(activeBuild.odf))
        end
    end

    for i, job in ipairs(queue) do
        local isBuildingJob = (job.data and job.data.type == "building")
        local ruleAllowed = true
        if not isBuildingJob and teamObj.CanIssueUnitByRules then
            ruleAllowed = teamObj:CanIssueUnitByRules(job)
        end
        local cost, pilotCost = producer.GetOdfCosts(job.odf)
        local factionUnits = aiCore.Units and aiCore.Units[teamObj.faction] or nil
        local constructorOdf = factionUnits and factionUnits.constructor or nil
        local scavengerOdf = factionUnits and factionUnits.scavenger or nil
        local constructorReady = teamObj.constructorMgr and IsValid(teamObj.constructorMgr.handle)
        local recyclerOnlyUnit = factionUnits and (job.odf == factionUnits.scout or job.odf == factionUnits.turret)
        local requiredProducer = job.data and job.data.producer or nil
        local scavengerCount = 0
        if teamObj.scavengers then
            for _, s in ipairs(teamObj.scavengers) do
                if IsValid(s) and IsAlive(s) then
                    scavengerCount = scavengerCount + 1
                end
            end
        end
        local minScavengers = aiCore.WantedScavengers(teamObj, false)
        local shouldDeferForScavengers = minScavengers > 0 and requiredProducer == "recycler" and scavengerOdf and
            scavengerCount < minScavengers and recyclerOnlyUnit and job.odf ~= scavengerOdf
        local shouldDeferForConstructor = teamObj.Config and teamObj.Config.requireConstructorFirst and
            not constructorReady and requiredProducer == "recycler" and constructorOdf and
            job.odf ~= constructorOdf and job.odf ~= scavengerOdf
        -- Player rules: a scout or turret bought early took the scrap the Factory was waiting for.
        -- A base under attack is not affected: BuildEmergencyDefender does not use this queue.
        local shouldDeferForFactory = teamObj.Config and teamObj.Config.humanRules and recyclerOnlyUnit
            and teamObj.Config.manageFactories and factionUnits.factory
            and not (teamObj.factoryMgr and IsValid(teamObj.factoryMgr.handle))

        if ruleAllowed and not shouldDeferForFactory and not shouldDeferForConstructor and not shouldDeferForScavengers
            and cost <= maxScrap and pilotCost <= pilotCharge then
            if cost <= scrap - reserve then
                local foundProducer = nil
                for _, h in ipairs(producers) do
                    local procSig = utility.CleanString(GetClassLabel(h))

                    local canBuild = false
                    if requiredProducer and procSig ~= requiredProducer then
                        canBuild = false
                    elseif isBuildingJob and procSig == "constructionrig" then
                        canBuild = true
                    elseif not isBuildingJob and procSig == "recycler" then
                        canBuild = true
                    elseif not isBuildingJob and procSig == "factory" and not recyclerOnlyUnit then
                        canBuild = true
                    end

                    if canBuild and not producer.Orders[h] then
                        foundProducer = h
                        break
                    end
                end

                if foundProducer then
                    if job.location then
                        local pos = job.location
                        if type(pos) == "string" then pos = paths.GetPosition(pos, 0) end
                        aiCore.TrySetCommand(foundProducer, AiCommand.BUILD, 1, nil, pos, 0, job.odf,
                            { minInterval = 0.4, ignoreThrottle = true, overrideProtected = true })
                    else
                        Build(foundProducer, job.odf)
                    end
                    if teamObj.RecordBuildAccountSpend then
                        teamObj:RecordBuildAccountSpend((job.data and job.data.account) or nil, cost + (pilotCost * 4))
                    end
                    scrap = scrap - cost
                    pilotCharge = pilotCharge - pilotCost
                    producer.Orders[foundProducer] = { job = job, issuedAt = GetTime(), team = team,
                        baseCount = producer.CountNearbyOdf(foundProducer, job.odf, team) }
                    table.insert(removals, i)
                    for idx, h in ipairs(producers) do
                        if h == foundProducer then
                            table.remove(producers, idx); break
                        end
                    end
                end
            elseif not reservedUnaffordable and producer.HasLiveProducerFor(teamObj.teamNum, requiredProducer,
                    isBuildingJob, recyclerOnlyUnit) then
                -- Highest-priority job we cannot afford: once it has waited a while, hold its cost
                -- back from later jobs. (Immediately reserving would stall all cheap work behind a
                -- head item that is merely a few seconds of income away.) A job whose producer is
                -- dead or still undeployed reserves nothing: cheaper work goes ahead meanwhile.
                reservedUnaffordable = true
                job.unaffordableSince = job.unaffordableSince or GetTime()
                if GetTime() - job.unaffordableSince >= aiCore.Constants.UNAFFORDABLE_RESERVE_DELAY then
                    reserve = reserve + cost
                end
            end
        end
        if #producers == 0 then break end
    end

    for i = #removals, 1, -1 do
        table.remove(queue, removals[i])
    end
end

function producer.ProcessCreated(h)
    if not IsValid(h) then return false end
    local odf = string.lower(utility.CleanString(GetOdf(h)))
    for proc, active in pairs(producer.Orders) do
        local job = active
        if type(active) == "table" and active.job then
            job = active.job
        end

        local orderTeam = producer.GetOrderTeam(proc, active)
        if IsValid(proc) and orderTeam ~= nil and GetTeamNum(h) == orderTeam
            and job and string.lower(utility.CleanString(job.odf)) == odf then
            local dist = GetDistance(h, proc)
            if dist < 150 then
                producer.Orders[proc] = nil
                return true
            end
        end
    end
    return false
end

----------------------------------------------------------------------------------
-- INTEGRATED BZN PARSER & MISSION DATA
----------------------------------------------------------------------------------
local bzn = {}
local BinaryFieldType = { DATA_VOID = 0, DATA_ID = 1, DATA_CHAR = 2, DATA_BOOL = 3, DATA_SHORT = 4, DATA_LONG = 5, DATA_FLOAT = 6, DATA_VEC2D = 7, DATA_VEC3D = 8, DATA_MAT3DOLD = 9, DATA_PTR = 10 }

local function parseFloatLE(str, offset)
    local b1, b2, b3, b4 = string.byte(str, offset + 1, offset + 4)
    if not b4 then return 0 end
    local sign = bit.band(b4, 0x80) == 0x80 and 1 or 0
    local exponent = bit.lshift(bit.band(b4, 0x7F), 1) + bit.rshift(bit.band(b3, 0x80), 7)
    local mantissa = bit.lshift(bit.band(b3, 0x7F), 16) + bit.lshift(b2, 8) + b1
    if exponent == 0 then return 0 end
    if exponent == 255 then return mantissa == 0 and (sign == 1 and -math.huge or math.huge) or 0 / 0 end
    return ((-1) ^ sign) * (1 + mantissa / 2 ^ 23) * 2 ^ (exponent - 127)
end

local nullToken = {
    type = 0,
    data = "",
    GetString = function() return "" end,
    GetInt32 = function() return 0 end,
    GetBoolean = function() return false end,
    GetVector2D = function() return SetVector(0, 0, 0) end
}

local Tokenizer = {}
Tokenizer.__index = Tokenizer
function Tokenizer.new(data)
    return setmetatable({ data = data, pos = 1, version = 1000, type_size = 2, size_size = 2 }, Tokenizer)
end

function Tokenizer:ReadToken()
    if self.pos > #self.data then return nullToken end
    local type = string.byte(self.data, self.pos)
    self.pos = self.pos + self.type_size
    local size = string.byte(self.data, self.pos) + bit.lshift(string.byte(self.data, self.pos + 1), 8)
    self.pos = self.pos + self.size_size
    local value = self.data:sub(self.pos, self.pos + size - 1)
    self.pos = self.pos + size
    return {
        type = type,
        data = value,
        GetString = function(s) return s.data:gsub("%z.*", "") end,
        GetInt32 = function(s)
            local b1, b2, b3, b4 = string.byte(s.data, 1, 4); return (b1 or 0) + (b2 or 0) * 256 + (b3 or 0) * 65536 +
                (b4 or 0) * 16777216
        end,
        GetBoolean = function(s) return (string.byte(s.data, 1) or 0) ~= 0 end,
        GetVector2D = function(s, i)
            local off = (i or 0) * 8; return SetVector(parseFloatLE(s.data, off), 0, parseFloatLE(s.data, off + 4))
        end
    }
end

function bzn.Open(name)
    local filedata = UseItem(name)
    if not filedata then return nil end
    local reader = Tokenizer.new(filedata)
    local res = { AiPaths = {} }
    local tok = reader:ReadToken() -- version
    if not tok then return nil end
    res.version = tok:GetInt32(); reader.version = res.version
    if res.version > 1022 then
        reader:ReadToken(); tok = reader:ReadToken(); if tok then res.msn_filename = tok:GetString() end
    end
    reader:ReadToken()                                 -- seq_count
    if res.version >= 1016 then reader:ReadToken() end -- missionSave
    if res.version ~= 1001 then
        tok = reader:ReadToken(); if tok then res.TerrainName = tok:GetString() end
    end
    return res
end

local mission = {
    MapBaseType = { Deathmatch = "D", KingOfTheHill = "K", Strategy = "S", Single = "*" },
    ModTypes = { Multiplayer = "multiplayer", InstantAction = "instant_action", Campaign = "campaign", Mod = "mod" },
    Bzn = nil
}
function mission.TryLoadBZN()
    if not mission.Bzn then mission.Bzn = bzn.Open(GetMissionFilename()) end
end

-- Paths moved up


-- aiCore Logic
aiCore.Debug = false

function producer.ExportState()
    local orders = {}
    for builder, active in pairs(producer.Orders or aiCore.EmptyList) do
        local job = (type(active) == "table" and active.job) or active
        local team = producer.GetOrderTeam(builder, active)
        if job and team ~= nil then
            table.insert(orders, {
                builder = builder,
                team = team,
                job = DeepCopyValue(job),
                issuedAt = (type(active) == "table" and active.issuedAt) or 0,
                baseCount = (type(active) == "table" and active.baseCount) or nil
            })
        end
    end
    return {
        version = 1,
        queue = DeepCopyValue(producer.Queue),
        orders = orders
    }
end

function producer.ImportState(state)
    producer.Queue = {}
    producer.Orders = {}
    if not state then return end

    if not state.version then
        -- Saves made before issued orders were serialized contain only the queue.
        producer.Queue = state
        return
    end

    producer.Queue = state.queue or {}
    for _, saved in ipairs(state.orders or aiCore.EmptyList) do
        local builder = saved.builder
        local team = saved.team
        local job = saved.job
        if job and team ~= nil and IsValid(builder) and GetTeamNum(builder) == team then
            producer.Orders[builder] = {
                job = job,
                issuedAt = saved.issuedAt or GetTime(),
                team = team,
                baseCount = saved.baseCount
            }
        elseif job and team ~= nil then
            producer.RequeueJob(team, job, aiCore.ActiveTeams and aiCore.ActiveTeams[team], "load_recovery")
        end
    end
end

-- Helper to strip circular references before serializing
function aiCore.StripCircular(data, seen)
    if type(data) ~= "table" then return data end
    seen = seen or {}
    -- `seen` holds only the tables on the CURRENT path: a back-edge is a true cycle and is
    -- dropped, but a table merely referenced twice (a DAG, e.g. a path shared by a plan and
    -- its queued job) must survive in both places.
    if seen[data] then return nil end
    seen[data] = true

    local res = {}
    for k, v in pairs(data) do
        -- Skip keys known to contain circular references
        -- teamObj points from manager to team; team points to managers
        -- The scrap fields hold a handle per piece and are rebuilt every few seconds.
        if k ~= "teamObj" and k ~= "scrapFields" and k ~= "scrapHotspots"
            and k ~= "knownScrap" and k ~= "seenScrap" and k ~= "known" then
            res[k] = aiCore.StripCircular(v, seen)
        end
    end
    seen[data] = nil
    return res
end

-- Not saved on purpose: DefaultNativeConfig and PendingNativeOps (missions re-apply them on
-- load) and all per-unit native policies (rebuilt after load by FinishPostLoad).
function aiCore.Save()
    local lockedUnits = {}
    for _, list in ipairs({ aiCore.PendingAdds, aiCore.LockedUnits }) do
        for h in pairs(list) do
            if IsValid(h) then lockedUnits[#lockedUnits + 1] = h end
        end
    end
    local data = {
        lockedUnits = lockedUnits,
        teams = aiCore.ActiveTeams,
        globalDepot = aiCore.GlobalDepotManagers,
        globalOffense = aiCore.GlobalOffenseManagers,
        humanTeamOverrides = aiCore.HumanTeamOverrides,
        producer = producer and producer.ExportState() or {}
    }
    return aiCore.StripCircular(data)
end

function aiCore.NilToString(s)
    if s == nil then return "" end
    return tostring(s)
end

function aiCore.HasWeapon(h, slot, weapon)
    local w = utility.CleanString(GetWeaponClass(h, slot))
    if w == "" then return false end
    if weapon == nil then return true end
    if type(weapon) == "table" then
        for _, v in ipairs(weapon) do
            if string.find(string.lower(w), string.lower(v)) then return true end
        end
        return false
    end
    return string.find(string.lower(w), string.lower(weapon)) ~= nil
end

function aiCore.GetWeaponMask(h, search)
    if not IsValid(h) then return 0 end
    if search == nil then
        for i = 0, 4 do
            if aiCore.HasWeapon(h, i) then return 2 ^ i end
        end
        return 0
    end

    if type(search) == "string" then search = { search } end
    for _, s in ipairs(search) do
        for i = 0, 4 do
            if aiCore.HasWeapon(h, i, s) then
                return 2 ^ i
            end
        end
    end
    return 0
end

function aiCore.GetOdfWeaponMask(h)
    local odf = OpenODF(GetOdf(h))
    if not odf then return nil end
    local maskStr = GetODFString(odf, "GameObjectClass", "weaponMask", "")
    if maskStr == "" then return nil end

    -- ODF mask is binary string, e.g. "00001". Last char is slot 1 (mask 1).
    local mask = 0
    local len = #maskStr
    for i = 1, len do
        local char = maskStr:sub(len - i + 1, len - i + 1)
        if char == "1" then
            mask = mask + 2 ^ (i - 1)
        end
    end
    return (mask > 0) and mask or nil
end

-- Automatically adjusts the mass of a craft based on its classification.
function aiCore.ApplyDynamicMass(h)
    if not IsValid(h) or not IsCraft(h) then return end

    local cls = string.lower(utility.CleanString(GetClassLabel(h)))
    local mass = 1750 -- Baseline for vehicle mass is 1750 KG

    -- Special handling: Use ODF unitName for generic 'wingman' classes
    if string.find(cls, "wingman") then
        local odf = OpenODF(GetOdf(h))
        if odf then
            local unitName = string.lower(GetODFString(odf, "GameObjectClass", "unitName", ""))

            if string.find(unitName, "scout") or string.find(unitName, "fighter") then
                mass = 1200
            elseif string.find(unitName, "light tank") then
                mass = 1500
            elseif string.find(unitName, "tank") then -- Catch-all for "Tank", "Assault Tank", etc.
                mass = 1750
            elseif string.find(unitName, "rocket") or string.find(unitName, "missile") then
                mass = 1850
            elseif string.find(unitName, "bomber") then
                mass = 2000
            elseif string.find(unitName, "walker") then
                mass = 4000
            elseif string.find(unitName, "apc") then
                mass = 3000
            end
        end
    elseif string.find(cls, "walker") then
        mass = 4000
    elseif string.find(cls, "apc") then
        mass = 3000
    elseif string.find(cls, "howitzer") or string.find(cls, "artillery") then
        mass = 2200
    end

    if aiCore.Debug then
        print("aiCore: Dynamic Mass Applied -> " .. utility.CleanString(GetOdf(h)) .. " (" .. mass .. " KG)")
    end

    SetMass(h, mass)
end

function aiCore.Load(data)
    if not data then return end

    if data.teams then
        for _, h in ipairs(type(data.lockedUnits) == "table" and data.lockedUnits or aiCore.EmptyList) do
            aiCore.LockedUnits[h] = 0.0
        end
        aiCore.ActiveTeams = data.teams
        aiCore.GlobalDepotManagers = data.globalDepot or {}
        aiCore.GlobalOffenseManagers = data.globalOffense or {}
        -- Older saves have no overrides: keep whatever the mission set up this session.
        if type(data.humanTeamOverrides) == "table" then
            aiCore.HumanTeamOverrides = data.humanTeamOverrides
        end
        if producer then producer.ImportState(data.producer) end
    else
        aiCore.ActiveTeams = data
        aiCore.GlobalDepotManagers = {}
        aiCore.GlobalOffenseManagers = {}
        if producer then producer.ImportState(nil) end
    end

    -- Restore Metatables
    for _, team in pairs(aiCore.ActiveTeams) do
        setmetatable(team, aiCore.Team)
        -- Older saves (and shared class tables) lack per-team tables; give each team its own.
        aiCore.Team.EnsureInstanceTables(team)
        team.naturalProducerObjects = team.naturalProducerObjects or {}
        if team.recyclerMgr then
            setmetatable(team.recyclerMgr, aiCore.FactoryManager); team.recyclerMgr.teamObj = team
        end
        if team.factoryMgr then
            setmetatable(team.factoryMgr, aiCore.FactoryManager); team.factoryMgr.teamObj = team
        end
        if team.constructorMgr then
            setmetatable(team.constructorMgr, aiCore.ConstructorManager); team.constructorMgr.teamObj = team
        end

        -- Restore Phase 1 Managers
        if team.weaponMgr then
            setmetatable(team.weaponMgr, aiCore.WeaponManager); team.weaponMgr.teamObj = team
        end
        if team.cloakMgr then
            setmetatable(team.cloakMgr, aiCore.CloakingManager); team.cloakMgr.teamObj = team
        end
        if team.howitzerMgr then
            setmetatable(team.howitzerMgr, aiCore.HowitzerManager); team.howitzerMgr.teamObj = team
        end
        if team.minelayerMgr then
            setmetatable(team.minelayerMgr, aiCore.MinelayerManager); team.minelayerMgr.teamObj = team
        end

        -- Restore Phase 2 Managers
        if team.apcMgr then
            setmetatable(team.apcMgr, aiCore.APCManager); team.apcMgr.teamObj = team
        end
        if team.turretMgr then
            setmetatable(team.turretMgr, aiCore.TurretManager); team.turretMgr.teamObj = team
        end
        if team.guardMgr then
            setmetatable(team.guardMgr, aiCore.GuardManager); team.guardMgr.teamObj = team
        end
        if team.wingmanMgr then
            setmetatable(team.wingmanMgr, aiCore.WingmanManager); team.wingmanMgr.teamObj = team
        end
        if team.depotMgr then
            setmetatable(team.depotMgr, aiCore.DepotManager); team.depotMgr.teamObj = team
        end

        -- Older saves lack the nested native profiles added later; fill them in without
        -- touching any profile the save already has.
        if type(team.Config) == "table" then
            local defaults = aiCore.DefaultNativeConfig.nativeUnitProfiles
            if type(team.Config.nativeUnitProfiles) ~= "table" then team.Config.nativeUnitProfiles = {} end
            for _, key in ipairs({ "rockettank", "walker" }) do
                if team.Config.nativeUnitProfiles[key] == nil and defaults[key] ~= nil then
                    team.Config.nativeUnitProfiles[key] = DeepCopyValue(defaults[key])
                end
            end
            local bonuses = team.Config.nativeTargetClassBonuses
            if type(bonuses) == "table" and bonuses.minelayer == nil then
                bonuses.minelayer = aiCore.DefaultNativeConfig.nativeTargetClassBonuses.minelayer
            end
        end

        -- Restore Squad Metatables
        if team.squads then
            for _, squad in ipairs(team.squads) do
                setmetatable(squad, aiCore.Squad)
                -- StripCircular removed the back-reference when saving.
                squad.teamObj = team
            end
        end
    end

    -- Restore Global Manager Metatables
    for _, mgr in pairs(aiCore.GlobalDepotManagers) do
        setmetatable(mgr, aiCore.DepotManager)
    end
    for _, mgr in pairs(aiCore.GlobalOffenseManagers) do
        setmetatable(mgr, aiCore.OffenseRetaliationManager)
    end

    -- The rebuild below reads live engine state (GetIndependence, mass, tactics), but
    -- Load() runs before the engine has attached each unit's AI process (PostLoadAll):
    -- GetIndependence on a unit in that state is a native crash that pcall cannot catch.
    -- So it waits for the first aiCore.Update() after the load.
    aiCore._postLoadPending = true
end

-- Combat-helper timers are absolute GetTime() values that mean nothing after a load: reset
-- the throttles, undo any in-flight attack-close and drop transient stuck/gate/lane state.
function aiCore.ResetCombatStateAfterLoad()
    aiCore.UnstickState = {}
    aiCore.LaneCache = {}
    for _, team in pairs(aiCore.ActiveTeams or aiCore.EmptyList) do
        team.attackCloseAt, team.unstickAt = 0.0, 0.0
        -- Pilot weapon swaps, claims and pursuit timers are absolute-time/handle state: start clean.
        -- pilotOrigWeapon is kept: handles persist across a load and it is pruned per tick.
        team.pilotStealTarget, team.pilotPursuit = {}, {}
        team.pilotBlacklist, team.sniperRolled, team.sniperEquipTime = {}, {}, {}
        team.bannedPlanningSites = nil
        team.factoryRecycling, team.nextFactoryRecycle, team.factoryRebuildUntil = nil, nil, nil
        team.armyBuildingCount, team.armyBuildingSince = nil, nil
        team.scrapHotspotTimer = 0.0
        if team.constructorMgr then team.constructorMgr.pickJobAt = nil end
        local states = team.attackCloseState
        if states then
            for u, st in pairs(states) do
                local target = st.target
                if IsValid(u) and IsAlive(u) and target ~= nil and IsValid(target) and IsAlive(target)
                    and GetCurrentCommand(u) == AiCommand.FORMATION and GetCurrentWho(u) == target then
                    aiCore.TryAttack(u, target, GetCommandableAttackPriority(),
                        { forceIssue = true, ignoreThrottle = true })
                end
            end
            team.attackCloseState = {}
        end
        local wm = team.weaponMgr
        if wm then
            wm.rangeGateAt = 0.0
            if wm.rangeGateState then
                for u, st in pairs(wm.rangeGateState) do
                    if IsValid(u) and GetCurrentWeaponMaskValue(u) == st.applied then SetWeaponMask(u, st.base) end
                end
            end
            wm.rangeGateState = {}
            -- Absolute timestamps on the special-weapon users and retaliation do not survive a load.
            wm.retaliationUpdateAt = 0.0
            for u, st in pairs(wm.retaliationState or aiCore.EmptyList) do
                if IsValid(u) and st.prior and st.prior > 0 then SetWeaponMask(u, st.prior) end
            end
            wm.retaliationState = {}
            for _, key in ipairs({ "thumperUsers", "fieldUsers", "mineUsers" }) do
                for _, user in ipairs(wm[key] or aiCore.EmptyList) do
                    if user.active and IsValid(user.handle)
                        and GetCurrentWeaponMaskValue(user.handle) == user.mask then
                        team:ResetWeaponMask(user.handle)
                    end
                    user.active, user.holdUntil, user.nextRollAt = false, nil, nil
                end
            end
        end
    end
end

function aiCore.FinishPostLoad()
    aiCore.ResetCombatStateAfterLoad()
    -- The object cache is not saved: rebuild it from the live world so the GetCached*
    -- getters work (this is the only full rebuild; afterwards it is incremental).
    aiCore.ResetObjectCacheTracking()
    for h in AllObjects() do
        if not ((IsCraft(h) or IsPerson(h)) and IsIndependenceLocked(h)) then
            aiCore.TrackWorldObject(h)
        end
    end
    aiCore.RefreshObjectCache(true)

    -- A deployed producer reads as undeployed just after a load. Ordering it to a geyser then
    -- packs it up and drives it to another one (its own counts as taken), so wait first.
    for _, team in pairs(aiCore.ActiveTeams or aiCore.EmptyList) do
        for _, getHandle in ipairs({ GetRecyclerHandle, GetFactoryHandle, GetArmoryHandle }) do
            local producerHandle = getHandle(team.teamNum)
            if IsValid(producerHandle) then team:MarkProducerDeployGrace(producerHandle) end
        end
    end

    -- RE-APPLY DYNAMIC MASS (Persistence Workaround)
    -- This ensures that mass is restored after a save-load cycle.
    for h in AllCraft() do
        aiCore.ApplyDynamicMass(h)
    end

    -- RE-APPLY NATIVE TACTICS: the shim's per-unit override map is keyed by
    -- object pointers from the previous session, so it must be rebuilt.
    aiCore.ReapplyNativeTactics()
end

----------------------------------------------------------------------------------
-- CONFIGURATION & CONSTANTS
----------------------------------------------------------------------------------

aiCore.Factions = { NSDF = 1, CCA = 2, CRA = 3, BDOG = 4 }
aiCore.FactionNames = { [1] = "NSDF", [2] = "CCA", [3] = "CRA", [4] = "BDOG" }

-- Every faction's Constructor builds only its solar plant, so a base plan can
-- use nothing else, whatever the world.
function aiCore.DetectWorldPower()
    return "sPower"
end

-- Directional Building Support (from aiBuildOS)
-- Table of directional vectors for oriented building placement
aiCore.VecFacing = {
    N = SetVector(0, 0, 1),
    NE = SetVector(0.70, 0, 0.70),
    E = SetVector(1, 0, 0),
    SE = SetVector(0.70, 0, -0.70),
    S = SetVector(0, 0, -1),
    SW = SetVector(-0.70, 0, -0.70),
    W = SetVector(-1, 0, 0),
    NW = SetVector(-0.70, 0, 0.70)
}

-- Convert position + facing vector/string into directional matrix for BuildAt
function aiCore.BuildDirectionalMatrix(position, facing)
    if type(facing) == "string" then
        facing = aiCore.VecFacing[facing] or aiCore.VecFacing.N
    end
    return BuildDirectionalMatrix(position, facing)
end

-- Unit ODF Tables (Consolidated)
aiCore.Units = {}

aiCore.Units[aiCore.Factions.NSDF] = {
    -- Buildings
    recycler = "avrecy",
    factory = "avmuf",
    armory = "avslf",
    constructor = "avcnst",
    sPower = "abspow",
    lPower = "ablpow",
    wPower = "abwpow",
    gunTower = "abtowe",
    gunTower2 = "abtowe",
    silo = "absilo",
    supply = "absupp",
    hangar = "abhang",
    barracks = "abbarr",
    commTower = "abcomm",
    hq = "abhqcp",
    -- Units
    scavenger = "avscav",
    turret = "avturr",
    scout = "avfigh",
    tank = "avtank",
    lighttank = "avltnk",
    tug = "avhaul",
    howitzer = "avartl",
    minelayer = "avmine",
    rockettank = "avrckt",
    apc = "avapc",
    bomber = "avhraz",
    walker = "avwalk",
    unique = "avltmp",
    repair = "napsrepa", -- CR's Armory items; GetArmoryItem prefers the deployed Armory's own list
    ammo = "napsammo",
    camera = "napcamr",
    pilot = "aspilo",
    soldier = "assold",
    mine = "proxmine",
    wrecker = "apwrck",
    mortar = "gmortar",
    artillery = "ghartill"
}

aiCore.Units[aiCore.Factions.CCA] = {
    recycler = "svrecy",
    factory = "svmuf",
    armory = "svslf",
    constructor = "svcnst",
    sPower = "sbspow",
    lPower = "sblpow",
    wPower = "sbwpow",
    gunTower = "sbtowe",
    gunTower2 = "sbtowe",
    silo = "sbsilo",
    supply = "sbsupp",
    hangar = "sbhang",
    barracks = "sbbarr",
    commTower = "sbcomm",
    hq = "sbhqcp",
    scavenger = "svscav",
    turret = "svturr",
    scout = "svfigh",
    tank = "svtank",
    lighttank = "svltnk",
    tug = "svhaul",
    howitzer = "svartl",
    minelayer = "svmine",
    rockettank = "svrckt",
    apc = "svapc",
    bomber = "svhraz",
    walker = "svwalk",
    unique = "svsav",
    repair = "ssprepa", -- CR's Armory items; GetArmoryItem prefers the deployed Armory's own list
    ammo = "sspammo",
    camera = "sspcamr",
    pilot = "sspilo",
    soldier = "sssold",
    mine = "proxmine",
    wrecker = "apwrck",
    mortar = "gmortar",
    artillery = "ghartill"
}

aiCore.Units[aiCore.Factions.CRA] = {
    recycler = "cvrecy",
    factory = "cvmuf",
    armory = "cvslf",
    constructor = "cvcnst",
    sPower = "cbspow",
    lPower = "cblpow",
    wPower = "cbwpow",
    gunTower = "cbtowe",
    gunTower2 = "cblasr",
    silo = "cbsilo",
    supply = "cbmbld",
    hangar = "cbhang",
    barracks = "cbbarr",
    commTower = "cbcomm",
    hq = "cbhqcp",
    scavenger = "cvscav",
    turret = "cvturr",
    scout = "cvfigh",
    tank = "cvtnk",
    lighttank = "cvltnk",
    tug = "cvhaul",
    howitzer = "cvartl",
    minelayer = "cvmine",
    rockettank = "cvrckt",
    apc = "cvapc",
    bomber = "cvhraz",
    walker = "cvwalk",
    unique = "cvhtnk",
    repair = "csprepa", -- CR's Armory items; GetArmoryItem prefers the deployed Armory's own list
    ammo = "cspammo",
    camera = "cspcamr",
    pilot = "cspilo",
    soldier = "cssold",
    mine = "proxmine",
    wrecker = "apwrck",
    mortar = "gmortar",
    artillery = "ghartill"
}

aiCore.Units[aiCore.Factions.BDOG] = {
    recycler = "bvrecy",
    factory = "bvmuf",
    armory = "bvslf",
    constructor = "bvcnst",
    sPower = "bbspow",
    lPower = "bblpow",
    wPower = "bbwpow",
    gunTower = "bbtowe",
    gunTower2 = "bbtowe",
    silo = "bbsilo",
    supply = "bbmbld",
    hangar = "bbhang",
    barracks = "bbbarr",
    commTower = "bbcomm",
    hq = "bbhqcp",
    scavenger = "bvscav",
    turret = "bvturr",
    scout = "bvfigh",
    tank = "bvtank",
    lighttank = "bvltnk",
    tug = "bvhaul",
    howitzer = "bvartl",
    minelayer = "bvmine",
    rockettank = "bvrckt",
    apc = "bvapc",
    bomber = "bvhraz",
    walker = "bvwalk",
    unique = "bvrdev",
    repair = "baprepa", -- CR's Armory items; GetArmoryItem prefers the deployed Armory's own list
    ammo = "bapammo",
    camera = "bapcamr",
    pilot = "bspilo",
    soldier = "bssold",
    mine = "proxmine",
    wrecker = "apwrck",
    mortar = "gmortar",
    artillery = "ghartill"
}

-- Tactical AIP Strategies (from aiSpecial)
-- These lists define unit composition priorities for different strategies
aiCore.Strategies = {
    Balanced = {
        Recycler = { "turret", "turret", "turret", "turret", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "howitzer", "unique", "unique", "rockettank", "rockettank", "bomber", "bomber", "bomber", "apc", "apc", "minelayer", "lighttank", "lighttank", "lighttank", "scout", "scout", "scout", "tank", "tank", "tank", "tank", "tank", "tank" }
    },
    APC_Heavy = {
        Recycler = { "scout", "scout", "turret", "turret", "turret", "turret", "turret", "turret", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "walker", "lighttank", "scout", "scout", "scout", "tank", "tank", "tank", "apc", "apc", "apc", "apc", "apc", "apc", "apc", "apc", "apc", "apc" }
    },
    Minelayer_Heavy = {
        Recycler = { "turret", "turret", "turret", "turret", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "minelayer", "minelayer", "minelayer", "minelayer", "minelayer", "tank", "tank", "tank", "lighttank", "lighttank", "lighttank", "scout", "scout" }
    },
    Tank_Heavy = {
        Recycler = { "scout", "turret", "turret", "turret", "turret", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "rockettank", "unique", "lighttank", "tank", "tank", "tank", "tank", "tank", "tank", "tank", "tank", "tank" }
    },
    Light_Force = {
        Recycler = { "scout", "scout", "scout", "scout", "scout", "turret", "turret", "turret", "turret", "scout", "scout", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "rockettank", "rockettank", "rockettank", "rockettank", "scout", "scout", "scout", "scout", "scout", "lighttank", "minelayer", "lighttank", "lighttank", "lighttank", "lighttank", "lighttank", "tank" }
    },
    Howitzer_Heavy = {
        Recycler = { "scout", "turret", "turret", "turret", "turret", "scout", "scout", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "rockettank", "rockettank", "rockettank", "lighttank", "lighttank", "lighttank", "scout", "scout", "scout", "tank", "minelayer", "tank", "tank", "howitzer", "howitzer", "howitzer", "howitzer", "howitzer", "howitzer" }
    },
    Bomber_Heavy = {
        Recycler = { "scout", "turret", "turret", "turret", "turret", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "unique", "apc", "lighttank", "scout", "scout", "scout", "tank", "tank", "tank", "tank", "bomber", "bomber", "bomber", "bomber", "bomber", "bomber", "bomber", "bomber" }
    },
    Rocket_Heavy = {
        Recycler = { "scout", "scout", "turret", "turret", "turret", "turret", "turret", "turret", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "apc", "apc", "tank", "tank", "lighttank", "lighttank", "lighttank", "lighttank", "lighttank", "scout", "scout", "bomber", "bomber", "bomber", "bomber", "rockettank", "rockettank", "rockettank", "rockettank", "rockettank", "rockettank", "rockettank", "rockettank" }
    },
    Anti_APC_Spam = {
        Recycler = { "turret", "turret", "turret", "turret", "scout", "scout", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "minelayer", "minelayer", "minelayer", "minelayer", "apc", "apc", "apc", "apc", "bomber", "bomber", "bomber", "bomber", "tank", "tank", "tank" }
    },
    Siege_Counter = {
        Recycler = { "scout", "scout", "turret", "turret", "turret", "turret", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "howitzer", "howitzer", "howitzer", "apc", "apc", "apc", "bomber", "bomber", "bomber", "tank", "tank", "tank", "lighttank", "lighttank" }
    },
    Howitzer_Counter = {
        Recycler = { "scout", "scout", "scout", "scout", "turret", "turret", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger", "scavenger" },
        Factory = { "scout", "scout", "scout", "scout", "tank", "tank", "tank", "tank", "bomber", "bomber", "bomber", "bomber", "lighttank", "lighttank" }
    }
}

----------------------------------------------------------------------------------
-- WEAPON MANAGER (from aiSpecial)
-- Manages advanced weapon systems: thumpers, field projectors, mortars, double weapons
----------------------------------------------------------------------------------

aiCore.WeaponManager = {}
aiCore.WeaponManager.__index = aiCore.WeaponManager

function aiCore.WeaponManager.new(teamNum)
    local self = setmetatable({}, aiCore.WeaponManager)
    self.teamNum = teamNum
    self.lastUpdate = GetTime()

    -- Thumper users (pulse weapon)
    self.thumperUsers = {}
    self.thumperActive = {}
    self.thumperPeriod = 15.0
    self.thumperDuration = 0.5
    self.thumperRate = 30
    self.thumperWeapons = { "gquake", "gthumper", "quake", "thump" }

    -- Field projector users
    self.fieldUsers = {}
    self.fieldActive = {}
    self.fieldPeriod = 40.0
    self.fieldDuration = 10.0
    self.fieldRate = 10
    self.fieldWeapons = { "gphantom", "gredfld", "gsitecam" }

    -- Mortar users
    self.mortarUsers = {}
    self.mortarActive = {}
    -- gmdmgun (MDM Mortar) is deliberately absent. It is the only stock
    -- weapon with classLabel "detonator": it lays an armed bouncing bomb
    -- and waits for a second trigger that nothing in the AI ever pulls, so
    -- selecting it means firing inert ordnance. It also sits in avtank
    -- slot 4, which registered every standard tank as a mortar user.
    self.mortarWeapons = { "gmortar", "gsplint" }

    -- Mine layers (weapon-based, not vehicle minelayers)
    self.mineUsers = {}
    self.mineActive = {}
    self.minePeriod = 25.0
    self.mineDuration = 0.5
    self.mineRate = 20
    -- gnavdrop is deliberately absent: it lays real nav beacons (apcamr), so AI
    -- fighters carrying it spammed navs across the map in every close fight.
    self.mineWeapons = { "gproxmin", "gmitsmin", "gmcurmin", "gflare" }

    -- Double weapon users
    self.doubleUsers = {}
    self.doubleRate = 20
    self.doubleMaskCheckAt = {}
    -- A double/single roll is held this long (plus up to doubleMaskJitter) before re-rolling,
    -- so a unit commits to a weapon mode instead of flipping between them every second.
    self.doubleMaskInterval = 30.0
    self.doubleMaskJitter = 15.0

    -- Missile users with non-missile fallback
    self.missileUsers = {}
    self.missileClampState = {}
    self.missileUpdateAt = 0.0
    self.missileUpdatePeriod = 0.2
    self.missileKillBuffer = 1.1
    self.missileRetargetRadius = 200.0

    -- Retaliation sweeps can touch every combat unit, so keep them off the per-frame path.
    self.retaliationUpdateAt = 0.0
    self.retaliationUpdatePeriod = 0.25

    -- Timers
    self.thumperTimer = 0.0
    self.fieldTimer = 0.0
    self.mineTimer = 0.0

    return self
end

function aiCore.WeaponManager:AddObject(h)
    if not IsValid(h) or GetTeamNum(h) ~= self.teamNum then return end

    -- Check for thumper weapons
    local thumperMask = aiCore.GetWeaponMask(h, self.thumperWeapons)
    if thumperMask > 0 then
        table.insert(self.thumperUsers, { handle = h, mask = thumperMask })
        if aiCore.Debug then print("Team " .. self.teamNum .. " added thumper user: " .. GetOdf(h)) end
    end

    -- Check for field weapons
    for _, weapon in ipairs(self.fieldWeapons) do
        local mask = aiCore.GetWeaponMask(h, weapon)
        if mask > 0 then
            table.insert(self.fieldUsers, { handle = h, mask = mask })
            if aiCore.Debug then print("Team " .. self.teamNum .. " added field user: " .. GetOdf(h)) end
            break
        end
    end

    -- Check for mortar weapons
    for _, weapon in ipairs(self.mortarWeapons) do
        local mask = aiCore.GetWeaponMask(h, weapon)
        if mask > 0 then
            table.insert(self.mortarUsers, { handle = h, mask = mask, usingMortar = false })
            if aiCore.Debug then print("Team " .. self.teamNum .. " added mortar user: " .. GetOdf(h)) end
            break
        end
    end

    -- Check for mine weapons
    for _, weapon in ipairs(self.mineWeapons) do
        local mask = aiCore.GetWeaponMask(h, weapon)
        if mask > 0 then
            table.insert(self.mineUsers, { handle = h, mask = mask })
            if aiCore.Debug then print("Team " .. self.teamNum .. " added mine user: " .. GetOdf(h)) end
            break
        end
    end

    -- Check for double weapons (hardpoints >= 2)
    local weaponCount = 0
    for i = 0, 4 do
        if utility.CleanString(GetWeaponClass(h, i)) ~= "" then
            weaponCount = weaponCount + 1
        end
    end
    if weaponCount >= 2 then
        table.insert(self.doubleUsers, h)
        if aiCore.Debug then print("Team " .. self.teamNum .. " added double weapon user: " .. GetOdf(h)) end
    end

    local missileSlots = {}
    local missileMask = 0
    local supportMask = 0
    local unresolvedMissile = false
    local maxMissileDamage = 0.0
    for i = 0, 4 do
        local weapon = string.lower(utility.CleanString(GetWeaponClass(h, i)))
        if weapon ~= "" then
            local bit = 2 ^ i
            local hardpoint = GetWeaponHardpointCode(h, i) or ""
            local isSpecialSlot = string.sub(hardpoint, 1, 2) == "gs"
            if aiCore.GetMissileThreatType(weapon) then
                local profile = GetMissileWeaponProfile(weapon)
                if profile and profile.damage and profile.damage > 0.0 then
                    if profile.damage > maxMissileDamage then
                        maxMissileDamage = profile.damage
                    end
                    table.insert(missileSlots, {
                        slot = i,
                        mask = bit,
                        weapon = weapon,
                        damage = profile.damage,
                    })
                    missileMask = missileMask + bit
                else
                    unresolvedMissile = true
                end
            elseif not isSpecialSlot then
                supportMask = supportMask + bit
            end
        end
    end

    if not unresolvedMissile and #missileSlots > 0 then
        table.sort(missileSlots, function(a, b)
            if a.damage == b.damage then
                return a.slot < b.slot
            end
            return a.damage < b.damage
        end)

        table.insert(self.missileUsers, {
            handle = h,
            missileSlots = missileSlots,
            missileMask = missileMask,
            supportMask = supportMask,
            missileOnly = supportMask <= 0,
            missileMaxDamage = maxMissileDamage,
        })
        if aiCore.Debug then
            print("Team " .. self.teamNum .. " added missile efficiency user: " .. GetOdf(h))
        end
    end
end

function aiCore.WeaponManager:Update()
    -- First call used to see the whole game time as dt; clamp covers load/clock jumps too.
    local now = GetTime()
    local dt = now - (self.lastUpdate or now)
    self.lastUpdate = now
    if dt < 0 then dt = 0 elseif dt > 5.0 then dt = 5.0 end

    -- Owners below must never see (and keep as "base") a range-gated mask.
    self:ReleaseOwnedRangeGates()

    -- Update thumper users
    self:UpdateThumpers(dt)

    -- Update field users
    self:UpdateFields(dt)

    -- Update mortar users
    self:UpdateMortars(dt)

    -- Update mine users
    self:UpdateMines(dt)

    -- Update double weapon users
    self:UpdateDoubleWeapons(dt)

    -- Clamp missile launchers after the normal mask selection pass.
    self:UpdateMissileEfficiency(dt)

    -- Targeted Retaliation (New)
    self:UpdateRetaliation(dt)

    -- Range-gated masks run last so every other mask owner has already had its say.
    aiCore.SafeStep("RangeGating", self.UpdateRangeGating, self)
end

local function IsWalkerHandle(h)
    return string.find(string.lower(utility.CleanString(GetClassLabel(h))), utility.ClassLabel.WALKER) ~= nil
end

-- Weapon ODF name in the slot a single-bit mask selects ("" if none).
local function WeaponNameForMask(h, mask)
    for slot = 0, 4 do
        if 2 ^ slot == mask then return utility.CleanString(GetWeaponClass(h, slot)) end
    end
    return ""
end

-- A seismic weapon's reach: its ODF range when known. The thumper ordnance ODFs are not in this
-- repo (stock Redux data), so fall back to a constant when the range cannot be read.
aiCore.WeaponManager.kThumperReach = 60.0
aiCore.WeaponManager.kThumperHold = 3.0   -- stays on this long after the last walker in reach
aiCore.WeaponManager.kFieldReach = 200.0  -- RED Field/Phantom/site camera only with an enemy in a fight's reach
aiCore.WeaponManager.kMineReach = 40.0    -- laying mines is only worth it with an enemy this close
aiCore.WeaponManager.kMineLayGap = 3.0    -- retaliation lays at most one mine per unit per this long

function aiCore.WeaponManager:GetThumperReach(h, mask)
    local range = GetWeaponRangeMeters(WeaponNameForMask(h, mask))
    if range and range > 0 then return range end
    return self.kThumperReach
end

-- How long after the last hit from an attacker the retaliation weapon stays selected.
local kRetaliationHold = 5.5

-- Closest range at which an arcing mortar shot is worth taking.
local kMortarMinRange = 20.0

function aiCore.WeaponManager:UpdateRetaliation(dt)
    if not self.teamObj or not self.teamObj.combatUnits then return end
    local now = GetTime()
    if now < (self.retaliationUpdateAt or 0.0) then return end
    self.retaliationUpdateAt = now + (self.retaliationUpdatePeriod or 0.25)

    self.retaliationState = self.retaliationState or {}

    -- Retaliation masks are temporary: remember the unit's mask before the first switch and
    -- put it back once nobody has shot at the unit for kRetaliationHold seconds.
    local function SelectRetaliationMask(u, mask)
        local st = self.retaliationState[u]
        if not st then
            local prior = GetCurrentWeaponMaskValue(u)
            -- A range-gated mask is not the unit's real mask: hand back its base instead.
            local gate = self.rangeGateState and self.rangeGateState[u]
            if gate and gate.applied == prior then
                prior = gate.base
                self.rangeGateState[u] = nil
            end
            if prior <= 0 then prior = GetDefaultWeaponMask(u) end
            st = { prior = prior }
            self.retaliationState[u] = st
        end
        st.at = now
        if GetCurrentWeaponMaskValue(u) ~= mask then SetWeaponMask(u, mask) end
        return st
    end

    -- Weapon in reach of the shooter? Unknown ranges pass; minRange keeps arcing shots off
    -- targets in the shooter's face.
    local function InReach(u, mask, dist, minRange)
        if minRange and dist < minRange then return false end
        local range = GetWeaponRangeMeters(WeaponNameForMask(u, mask))
        return not (range and range > 0 and dist > range)
    end

    -- Check for attackers and switch weapons reactively
    for _, u in ipairs(self.teamObj.combatUnits) do
        -- Never touch a human-piloted craft's weapons.
        if IsValid(u) and IsAlive(u) and not aiCore.IsHumanCraft(u) then
            local attacker = GetWhoShotMe(u)
            if IsValid(attacker) and IsAlive(attacker) and (now - GetLastEnemyShot(u)) < 5.0 then
                local cls = string.lower(utility.CleanString(GetClassLabel(attacker)))

                if aiCore.IsMissileAttack(u, attacker) then
                    local threatType = aiCore.GetMissileThreatTypeFromHandle(attacker) or "tracking"
                    aiCore.TryUseMissileCountermeasure(u, threatType, GetDistance(u, attacker))
                end

                -- Person -> Mortar
                if cls == utility.ClassLabel.PERSON then
                    local dist = GetDistance(u, attacker)
                    local pick, minePick = 0, 0
                    local popgunMask = aiCore.GetWeaponMask(u, { "popgun" })
                    if popgunMask > 0 and InReach(u, popgunMask, dist) then
                        pick = popgunMask
                    else
                        -- mdmgun is deliberately absent: it is the inert "detonator" weapon (see mortarWeapons).
                        for _, name in ipairs({ "mortar", "splint", "acidcl", "thrower", "arblst", "rktbomb" }) do
                            local mask = aiCore.GetWeaponMask(u, { name })
                            local arcing = name == "mortar" or name == "splint"
                            if mask > 0 and InReach(u, mask, dist, arcing and kMortarMinRange or nil) then
                                pick = mask
                                break
                            end
                        end
                    end
                    if pick <= 0 and dist <= self.kMineReach then
                        minePick = aiCore.GetWeaponMask(u, { "proxmin", "mitsmin", "mcurmin" })
                    end
                    if pick > 0 then
                        SelectRetaliationMask(u, pick)
                        if aiCore.Debug then
                            print("WeaponManager: Retaliating against Person with " .. WeaponNameForMask(u, pick) ..
                                " (" .. GetOdf(u) .. ")")
                        end
                    elseif minePick > 0 then
                        -- Mines drop at the unit's own spot: only with the shooter close, and the mine
                        -- mask is held for one tick per kMineLayGap (the engine lays while it is on).
                        local st = self.retaliationState[u]
                        if not st or now >= (st.mineAt or 0.0) then
                            st = SelectRetaliationMask(u, minePick)
                            st.mineAt = now + self.kMineLayGap
                            st.mineOffAt = now + (self.retaliationUpdatePeriod or 0.25)
                        elseif now >= (st.mineOffAt or 0.0) and GetCurrentWeaponMaskValue(u) == minePick then
                            SetWeaponMask(u, st.prior)
                        end
                        st.at = now
                        if aiCore.Debug then
                            print("WeaponManager: Retaliating against Person with mine fallback (" .. GetOdf(u) .. ")")
                        end
                    end

                    -- Walker -> Thumper
                elseif cls == utility.ClassLabel.WALKER then
                    local thumperMask = aiCore.GetWeaponMask(u, self.thumperWeapons)
                    if thumperMask > 0 and GetDistance(u, attacker) <= self:GetThumperReach(u, thumperMask) then
                        SelectRetaliationMask(u, thumperMask)
                        if aiCore.Debug then
                            print("WeaponManager: Disorienting Walker with Thumper (" ..
                                GetOdf(u) .. ")")
                        end
                    end
                end
            end
        end
    end

    -- Retaliation over: restore the mask each unit had before it switched.
    for u, st in pairs(self.retaliationState) do
        if not IsValid(u) or not IsAlive(u) or aiCore.IsHumanCraft(u) then
            self.retaliationState[u] = nil
        elseif now - (st.at or 0.0) > kRetaliationHold then
            if st.prior and st.prior > 0 then
                SetWeaponMask(u, st.prior)
            end
            self.retaliationState[u] = nil
        end
    end
end

----------------------------------------------------------------------------------
-- Range-gated weapon masks. The engine fires every enabled weapon once any of them is
-- in range, so a unit mixing short guns with long rockets wastes the guns' ammo and
-- spread at long range (BZP masked bomber guns off until the target was in their range).
-- While a unit attacks a target at distance D we enable only the slots (of its current
-- base mask) whose weapon range reaches D, and put the base mask back otherwise.
----------------------------------------------------------------------------------

aiCore.RangeGateInfo = aiCore.RangeGateInfo or {}

-- Per-slot weapon ranges for the unit's current loadout, cached by weapon names. Returns nil
-- unless at least two gateable slots exist and their ranges differ by >= 1.5x. Special (gs*)
-- slots and slots with unknown range are never gated.
function aiCore.GetRangeGateInfo(h)
    local names, key = {}, ""
    for slot = 0, 4 do
        names[slot] = utility.CleanString(GetWeaponClass(h, slot))
        key = key .. string.lower(names[slot]) .. "|"
    end
    local cache = aiCore.RangeGateInfo
    local info = cache[key]
    if info == nil then
        info = false
        local slots, lo, hi, count = {}, nil, nil, 0
        for slot = 0, 4 do
            if names[slot] ~= "" and string.sub(GetWeaponHardpointCode(h, slot) or "", 1, 2) ~= "gs" then
                local range = GetWeaponRangeMeters(names[slot])
                if range and range > 0 then
                    slots[slot] = range
                    count = count + 1
                    lo = (lo and lo < range) and lo or range
                    hi = (hi and hi > range) and hi or range
                end
            end
        end
        if count >= 2 and hi / lo >= 1.5 then info = { slots = slots } end
        cache[key] = info
    end
    return info or nil
end

-- Units whose mask is cycled by another owner (active thumper/field/mortar users, missile
-- users, retaliation). Range gating backs off from them.
local function CollectMaskOwners(self)
    local owners = {}
    -- Missile users clamp their mask continuously; the rest only own it while actively switched on.
    for _, user in ipairs(self.missileUsers or aiCore.EmptyList) do owners[user.handle] = true end
    for _, key in ipairs({ "thumperUsers", "fieldUsers", "mineUsers" }) do
        for _, user in ipairs(self[key] or aiCore.EmptyList) do
            if user.active then owners[user.handle] = true end
        end
    end
    for _, user in ipairs(self.mortarUsers or aiCore.EmptyList) do
        if user.usingMortar then owners[user.handle] = true end
    end
    for u in pairs(self.retaliationState or aiCore.EmptyList) do owners[u] = true end
    return owners
end

-- Put the base mask back, but only if the mask is still the one we set.
local function ReleaseRangeGate(states, u, st)
    if IsValid(u) and GetCurrentWeaponMaskValue(u) == st.applied then
        SetWeaponMask(u, st.base)
    end
    states[u] = nil
end

-- Runs at the start of every WeaponManager:Update (unthrottled) so owners that take over a
-- gated unit read its real mask.
function aiCore.WeaponManager:ReleaseOwnedRangeGates()
    local states = self.rangeGateState
    if not states or next(states) == nil then return end
    local owners = CollectMaskOwners(self)
    for u, st in pairs(states) do
        if owners[u] then ReleaseRangeGate(states, u, st) end
    end
end

-- A slot already enabled by the gate stays enabled until the target is this much past its range.
local kRangeGateHysteresis = 1.1

function aiCore.WeaponManager:UpdateRangeGating()
    local team = self.teamObj
    if not team then return end
    local now = GetTime()
    if now < (self.rangeGateAt or 0.0) then return end
    self.rangeGateAt = now + 0.5

    local states = self.rangeGateState
    if not states then
        states = {}
        self.rangeGateState = states
    end
    local enabled = team.Config.rangeGatedWeapons ~= false and not aiCore.IsHumanTeam(self.teamNum)

    local function Release(u, st) ReleaseRangeGate(states, u, st) end

    for u, st in pairs(states) do
        if not IsValid(u) or not IsAlive(u) then
            states[u] = nil
        elseif not enabled then
            Release(u, st)
        end
    end
    if not enabled then return end

    -- Units owned by another mask cycle are left alone; a gate still on them is released.
    local owners = CollectMaskOwners(self)
    local seen = {}

    for _, u in ipairs(team:CollectCombatCraft()) do
        if IsValid(u) and IsAlive(u) and IsCraft(u) and not aiCore.IsHumanCraft(u) then
            seen[u] = true
            local st = states[u]
            if owners[u] then
                if st then Release(u, st) end
            else
                local target = nil
                if GetCurrentCommand(u) == AiCommand.ATTACK then
                    local who = GetCurrentWho(u)
                    if IsValid(who) and IsAlive(who) and not IsAlly(u, who) then target = who end
                end
                local info = target and aiCore.GetRangeGateInfo(u) or nil
                if not info then
                    if st then Release(u, st) end
                else
                    local cur = GetCurrentWeaponMaskValue(u)
                    if st and cur ~= st.applied then
                        -- Someone else changed the mask: their value is the new base.
                        states[u] = nil
                        st = nil
                    end
                    local base = st and st.base or cur
                    if base <= 0 then base = GetDefaultWeaponMask(u) end
                    local dist = GetDistance(u, target)
                    local want = 0
                    for slot = 0, 4 do
                        if IsMaskBitSet(base, slot) then
                            local range = info.slots[slot]
                            if range == nil or range >= dist
                                or (st and IsMaskBitSet(st.applied, slot) and range * kRangeGateHysteresis >= dist) then
                                want = want + 2 ^ slot
                            end
                        end
                    end
                    if want > 0 and want ~= base then
                        if not st or st.applied ~= want then
                            SetWeaponMask(u, want)
                            states[u] = { base = base, applied = want }
                        end
                    elseif st then
                        Release(u, st)
                    end
                end
            end
        end
    end

    -- A gated unit that left the collected set (or became human-piloted) gets its mask back.
    for u, st in pairs(states) do
        if not seen[u] then Release(u, st) end
    end
end

-- Thumper users are a state machine, like UpdateMortars: the mask is only written when the
-- unit switches ON and put back once when it switches OFF (and only if it is still ours), so
-- the double-weapon pick, the range gate and retaliation keep working in between.
-- An active user is a mask owner (see CollectMaskOwners).
-- Switch a special-weapon user off: its mask goes back to the default selection, but only if
-- it is still the mask we set (anyone else's choice stays).
-- aiCore's FireWeaponMask is just SetWeaponMask: "firing" a special weapon means selecting it,
-- and the engine AI fires it while it attacks. So the mask write is the whole ON switch.
local function SwitchSpecialOff(self, user)
    user.active = false
    if self.teamObj and IsValid(user.handle) and GetCurrentWeaponMaskValue(user.handle) == user.mask then
        self.teamObj:ResetWeaponMask(user.handle)
    end
end

function aiCore.WeaponManager:UpdateThumpers(dt)
    local thumperRate = self.thumperRate
    if self.teamObj and self.teamObj.Config and self.teamObj.Config.thumperChance ~= nil then
        thumperRate = self.teamObj.Config.thumperChance
    end
    local now = GetTime()
    for i = #self.thumperUsers, 1, -1 do
        local user = self.thumperUsers[i]
        local h = user.handle
        if not IsValid(h) then
            table.remove(self.thumperUsers, i)
        elseif aiCore.IsHumanCraft(h) then
            -- The player picks their own weapon: never touch the mask of a human-piloted craft.
            user.active = false
        else
            local reach = self:GetThumperReach(h, user.mask)
            local nearest = GetNearestEnemy(h)
            local nearestValid = IsValid(nearest) and IsAlive(nearest)

            local walkerNear = false
            local target = GetCurrentWho(h)
            if IsValid(target) and IsAlive(target) and not IsAlly(h, target)
                and IsWalkerHandle(target) and GetDistance(h, target) <= reach then
                walkerNear = true
            elseif nearestValid and IsWalkerHandle(nearest) and GetDistance(h, nearest) <= reach then
                walkerNear = true
            end

            if walkerNear then
                user.holdUntil = now + self.kThumperHold
            elseif not user.active and now >= (user.nextRollAt or 0.0)
                and nearestValid and IsCraft(nearest) and GetDistance(h, nearest) <= reach then
                -- Ground craft in reach: one roll per period, not one per frame.
                user.nextRollAt = now + self.thumperPeriod
                if math.random(100) < thumperRate then
                    user.holdUntil = now + self.thumperDuration
                end
            end

            local want = now < (user.holdUntil or 0.0)
            if want and not user.active then
                user.active = true
                SetWeaponMask(h, user.mask)
            elseif not want and user.active then
                SwitchSpecialOff(self, user)
            end
        end
    end
end

-- Field projectors and mine layers: the same ON/OFF state machine, switched on by a roll once per
-- period (not once per frame) for a fixed duration. Mines also need a live enemy close by.
local function UpdateTimedUsers(self, users, rate, period, duration, enemyReach)
    local now = GetTime()
    for i = #users, 1, -1 do
        local user = users[i]
        local h = user.handle
        if not IsValid(h) then
            table.remove(users, i)
        elseif aiCore.IsHumanCraft(h) then
            user.active = false
        elseif user.active then
            if now >= (user.holdUntil or 0.0) then SwitchSpecialOff(self, user) end
        elseif now >= (user.nextRollAt or 0.0) then
            local near = true
            if enemyReach then
                local nearest = GetNearestEnemy(h)
                near = IsValid(nearest) and IsAlive(nearest) and GetDistance(h, nearest) <= enemyReach
            end
            if near then
                user.nextRollAt = now + period
                if math.random(100) < rate then
                    user.active = true
                    user.holdUntil = now + duration
                    SetWeaponMask(h, user.mask)
                end
            else
                -- No enemy close: do not scan GetNearestEnemy every frame.
                user.nextRollAt = now + 1.0
            end
        end
    end
end

function aiCore.WeaponManager:UpdateFields(dt)
    local fieldRate = self.fieldRate
    if self.teamObj and self.teamObj.Config and self.teamObj.Config.fieldChance ~= nil then
        fieldRate = self.teamObj.Config.fieldChance
    end
    UpdateTimedUsers(self, self.fieldUsers, fieldRate, self.fieldPeriod, self.fieldDuration, self.kFieldReach)
end

function aiCore.WeaponManager:UpdateMortars(dt)
    for i = #self.mortarUsers, 1, -1 do
        local user = self.mortarUsers[i]
        if not IsValid(user.handle) then
            table.remove(self.mortarUsers, i)
        elseif aiCore.IsHumanCraft(user.handle) then
            -- The player picks their own weapon. If the AI had this craft
            -- on the mortar when they boarded it, hand the ODF/default
            -- selection back instead of leaving them stuck on the mortar
            -- for the rest of the mission.
            if user.usingMortar then
                user.usingMortar = false
                if self.teamObj then
                    self.teamObj:ResetWeaponMask(user.handle)
                end
            end
        else
            -- Mortars are a contextual tool, not a timed/random default.
            -- Everything that is not infantry stays on the ODF/default
            -- weapon.
            local target = GetCurrentWho(user.handle)
            local useMortar = false
            if IsValid(target) and IsAlive(target) and not IsAlly(user.handle, target) then
                -- Infantry only. Every mortar ordnance is pure concussion
                -- damage with zero ballistic or impact, which is the
                -- anti-personnel type; against armour or a 7000-health
                -- building a 500-damage arcing lob on a 2-3s delay is
                -- strictly worse than closing with the default weapon.
                -- The floor keeps the arc from lobbing over a target that
                -- is already in the shooter's face; tune it here.
                useMortar = IsPerson(target)
                    and GetDistance(user.handle, target) >= kMortarMinRange
            end

            if useMortar ~= user.usingMortar then
                user.usingMortar = useMortar
                if useMortar then
                    SetWeaponMask(user.handle, user.mask)
                elseif self.teamObj then
                    self.teamObj:ResetWeaponMask(user.handle)
                end
            end
        end
    end
end

function aiCore.WeaponManager:UpdateMines(dt)
    UpdateTimedUsers(self, self.mineUsers, self.mineRate, self.minePeriod, self.mineDuration, self.kMineReach)
end

function aiCore.WeaponManager:UpdateDoubleWeapons(dt)
    -- Cycle through double weapon users and apply masks
    local now = GetTime()
    local doubleRate = self.doubleRate
    if self.teamObj and self.teamObj.Config and self.teamObj.Config.doubleWeaponChance ~= nil then
        doubleRate = self.teamObj.Config.doubleWeaponChance
    end
    for i = #self.doubleUsers, 1, -1 do
        local h = self.doubleUsers[i]
        if not IsValid(h) then
            table.remove(self.doubleUsers, i)
            self.doubleMaskCheckAt[h] = nil
            if self.teamObj and self.teamObj.doubleMasked then self.teamObj.doubleMasked[h] = nil end
        else
            if self.teamObj and not aiCore.IsHumanCraft(h) and now >= (self.doubleMaskCheckAt[h] or 0.0) then
                self.doubleMaskCheckAt[h] = now + (self.doubleMaskInterval or 30.0) + math.random() * (self.doubleMaskJitter or 15.0)
                self.teamObj:SetDoubleWeaponMask(h, doubleRate)
            end
        end
    end
end

----------------------------------------------------------------------------------
-- CLOAKING MANAGER (from aiSpecial)
-- Auto-cloak and coward mode for cloak-capable units
----------------------------------------------------------------------------------

aiCore.CloakingManager = {}
aiCore.CloakingManager.__index = aiCore.CloakingManager

-- Legacy fallback list for mods/ODFs that do not expose CraftClass.cloakAllowed.
aiCore.CloakCapableODFs = {
    "cvfigh", "cvtnk", "cvhraz", "cvhtnk", "cvltnk", "cvrckt", "cvwalk"
}

function aiCore.CloakingManager.new(teamNum)
    local self = setmetatable({}, aiCore.CloakingManager)
    self.teamNum = teamNum
    self.cloakers = {}
    self.cowardMode = true          -- Cloak when damaged
    self.autoCloakEnabled = true    -- Auto-cloak when not in combat
    self.cloakHealthThreshold = 0.5 -- Cloak below 50% health
    self.pulseTimer = 0.0
    self.pulsePeriod = 3.0
    return self
end

function aiCore.CloakingManager:AddObject(h)
    if not IsValid(h) or GetTeamNum(h) ~= self.teamNum then return end

    for _, existing in ipairs(self.cloakers) do
        if existing == h then return end
    end

    local odfName = string.lower(utility.CleanString(GetOdf(h)))
    local canCloak = false
    local odf = OpenODF(odfName)
    if odf then
        canCloak = GetODFBool(odf, "CraftClass", "cloakAllowed", false)
        if not canCloak then
            local rawFlag = string.lower(utility.CleanString(GetODFString(odf, "CraftClass", "cloakAllowed", "false")))
            canCloak = (rawFlag == "true" or rawFlag == "1" or rawFlag == "yes")
        end
    end

    if not canCloak then
        for _, cloakOdf in ipairs(aiCore.CloakCapableODFs) do
            if odfName == cloakOdf then
                canCloak = true
                break
            end
        end
    end

    if canCloak then
        table.insert(self.cloakers, h)
        if aiCore.Debug then print("Team " .. self.teamNum .. " added cloaker: " .. GetOdf(h)) end
    end
end

-- dt is the time since this manager last ran. Team:Update time-slices managers over
-- several frames, so a single frame's GetTimeStep() would run the timers several times slow.
function aiCore.CloakingManager:Update(dt)
    if not self.autoCloakEnabled then return end

    self.pulseTimer = self.pulseTimer + (dt or GetTimeStep())
    if self.pulseTimer < self.pulsePeriod then return end
    self.pulseTimer = 0.0

    for i = #self.cloakers, 1, -1 do
        local h = self.cloakers[i]
        if not IsValid(h) then
            table.remove(self.cloakers, i)
        elseif not aiCore.IsHumanCraft(h) then
            -- Human-piloted craft are never cloaked/decloaked by the AI.
            local maxHealth = GetMaxHealth(h) or 0.0
            local health = maxHealth > 0.0 and (GetCurHealth(h) / maxHealth) or 1.0
            local cmd = GetCurrentCommand(h)
            local inCombat = (cmd == AiCommand.ATTACK)
            local isCloaked = IsCloaked(h)
            local isCowering = self.cowardMode and health < self.cloakHealthThreshold

            -- Coward mode: cloak when damaged
            if isCowering and not isCloaked then
                SetCloaked(h)
                isCloaked = true -- keep the local state in step so the rules below see it
                if aiCore.Debug then print("Team " .. self.teamNum .. " cloaking damaged unit: " .. GetOdf(h)) end
            end

            -- Auto-cloak when not in combat
            if not inCombat and not isCloaked and health > self.cloakHealthThreshold then
                SetCloaked(h)
                isCloaked = true
            end

            -- Uncloak when in combat (let AI handle it), except a damaged coward that just hid
            if inCombat and isCloaked and not isCowering then
                SetDecloaked(h)
            end
        end
    end
end

----------------------------------------------------------------------------------
-- HOWITZER MANAGER (from aiSpecial)
-- Squadron-based artillery coordination
----------------------------------------------------------------------------------

aiCore.HowitzerManager = {}
aiCore.HowitzerManager.__index = aiCore.HowitzerManager

-- A point `distance` from targetPos along the line toward fromPos, rotated by angleDeg, snapped
-- to terrain height. Plain component math so it never depends on vector operators.
local function HowitzerStandoffPoint(targetPos, fromPos, distance, angleDeg)
    local dx, dz = fromPos.x - targetPos.x, fromPos.z - targetPos.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.001 then
        dx, dz, len = 1.0, 0.0, 1.0
    end
    dx, dz = dx / len, dz / len
    local a = math.rad(angleDeg or 0.0)
    local c, s = math.cos(a), math.sin(a)
    local x = targetPos.x + (dx * c - dz * s) * distance
    local z = targetPos.z + (dx * s + dz * c) * distance
    return SetVector(x, GetTerrainHeight(x, z), z)
end

-- Longest weapon range the howitzer carries (its shell), 250 m when no ODF range is readable.
local function HowitzerWeaponRange(h)
    local best = nil
    for slot = 0, 4 do
        local weapon = utility.CleanString(GetWeaponClass(h, slot))
        if weapon ~= "" then
            local range = GetWeaponRangeMeters(weapon)
            if range and range > 0 and (not best or range > best) then best = range end
        end
    end
    return best or 250.0
end

-- Class labels that are not worth an artillery fire mission (props, walls, lights, pylons).
local function IsTrivialHowitzerTarget(cls)
    return cls == utility.ClassLabel.BUILDING_RADAR_SAFE or cls == utility.ClassLabel.SIGN
        or cls == utility.ClassLabel.CAMERA_POD or cls == utility.ClassLabel.SPRAYBOMB
        or string.find(cls, "wall", 1, true) ~= nil or string.find(cls, "light", 1, true) ~= nil
        or string.find(cls, "lamp", 1, true) ~= nil or string.find(cls, "beacon", 1, true) ~= nil
end

function aiCore.HowitzerManager.new(teamNum)
    local self = setmetatable({}, aiCore.HowitzerManager)
    self.teamNum = teamNum
    self.howitzers = {}
    self.squads = {} -- Organized squads
    self.squadState = {} -- leader handle -> { target, standoff, standoffFor, attacking = {h=true}, goFor = {h=target} }
    self.squadSize = 3
    self.orderPeriod = 30.0
    self.orderTimer = 0.0
    self.reevalAt = 0.0
    self.playerAttackRange = 480.0
    self.playerStandoffRange = 450.0
    self.playerOrderState = {}
    return self
end

function aiCore.HowitzerManager:AddObject(h)
    if not IsValid(h) or GetTeamNum(h) ~= self.teamNum then return end

    local cls = aiCore.NilToString(GetClassLabel(h))
    if string.find(cls, utility.ClassLabel.HOWITZER) or string.find(cls, "artillery") then
        if not UniqueInsert(self.howitzers, h) then return end
        if aiCore.Debug then print("Team " .. self.teamNum .. " added howitzer: " .. GetOdf(h)) end
    end
end

function aiCore.HowitzerManager:Update(dt)
    -- Remove invalid howitzers
    for i = #self.howitzers, 1, -1 do
        if not IsValid(self.howitzers[i]) then
            self.playerOrderState[self.howitzers[i]] = nil
            table.remove(self.howitzers, i)
        end
    end

    if aiCore.IsHumanTeam(self.teamNum) then
        self:UpdatePlayerHowitzerOrders()
    end

    -- Organize into squads. Fewer than squadSize howitzers still form one (short) squad, and
    -- losses must not leave stale membership behind, so squads are rebuilt whenever any exist.
    if #self.howitzers > 0 then
        self:OrganizeSquads()
    elseif next(self.squads) ~= nil then
        self.squads = {}
        self.squadState = {}
    end

    if #self.squads == 0 then return end

    -- Periodic cycle: the full re-evaluation. In between, a squad whose target died or that has an
    -- idle howitzer is re-evaluated at once instead of waiting out the cycle.
    self.orderTimer = self.orderTimer + (dt or GetTimeStep())
    local now = GetTime()
    if self.orderTimer >= self.orderPeriod then
        self.orderTimer = 0.0
        self.reevalAt = now + 2.0
        self:UpdateSquadOrders(false)
    elseif now >= self.reevalAt and self:SquadsNeedOrders() then
        self.reevalAt = now + 2.0
        self:UpdateSquadOrders(true)
    end
end

function aiCore.HowitzerManager:UpdatePlayerHowitzerOrders()
    for _, h in ipairs(self.howitzers) do
        if IsValid(h) and IsAlive(h) and not aiCore.IsHumanCraft(h) then
            local range = GetCurrentWeaponRangeMeters(h) or self.playerAttackRange or 480.0
            local standoff = math.max(80.0, math.min(self.playerStandoffRange or 450.0, range - 30.0))
            local state = self.playerOrderState[h] or {}
            local cmd = GetCurrentCommand(h)
            local currentTarget = GetCurrentWho(h)

            if cmd == AiCommand.ATTACK and IsValid(currentTarget) and IsAlive(currentTarget) and not IsAlly(h, currentTarget) then
                -- A fresh attack order from the player: the stand-off GO may be issued once for it.
                state.target = currentTarget
                state.goTarget = nil
            elseif cmd == AiCommand.NONE then
                local movePos = state.movePos
                if not movePos or GetDistance(h, movePos) > 60.0 then
                    state.target = nil
                    state.movePos = nil
                    state.goTarget = nil
                end
            elseif cmd ~= AiCommand.GO then
                state.target = nil
                state.movePos = nil
                state.goTarget = nil
            end

            local target = state.target
            if IsValid(target) and IsAlive(target) and not IsAlly(h, target) then
                local dist = GetDistance(h, target)
                if dist > range then
                    if state.goTarget ~= target then
                        local movePos = HowitzerStandoffPoint(GetPosition(target), GetPosition(h), standoff, 0.0)
                        state.target = target
                        state.movePos = movePos
                        self.playerOrderState[h] = state

                        -- Once per target: a GO the player gives afterwards is never overridden.
                        if aiCore.TrySetCommand(h, AiCommand.GO, GetCommandableAttackPriority(), nil, movePos, nil, nil,
                                { minInterval = 0.35 }) then
                            state.goTarget = target
                        end
                    elseif cmd == AiCommand.NONE then
                        -- Arrived at the stand-off point and still out of range: give the order up.
                        state.target, state.movePos, state.goTarget = nil, nil, nil
                        self.playerOrderState[h] = state
                    else
                        self.playerOrderState[h] = state
                    end
                else
                    if cmd ~= AiCommand.ATTACK or currentTarget ~= target then
                        aiCore.TryAttack(h, target, GetCommandableAttackPriority(),
                            { minInterval = 0.35, overrideProtected = true })
                    end
                    state.target = nil
                    state.movePos = nil
                    state.goTarget = nil
                    self.playerOrderState[h] = state
                end
            else
                self.playerOrderState[h] = nil
            end
        else
            self.playerOrderState[h] = nil
        end
    end
end

function aiCore.HowitzerManager:OrganizeSquads()
    self.squads = {}
    local squadIndex = 1
    local currentSquad = {}

    for i, h in ipairs(self.howitzers) do
        table.insert(currentSquad, h)
        if #currentSquad >= self.squadSize then
            self.squads[squadIndex] = currentSquad
            squadIndex = squadIndex + 1
            currentSquad = {}
        end
    end

    -- Add remaining howitzers as final squad
    if #currentSquad > 0 then
        self.squads[squadIndex] = currentSquad
    end

    -- Squad state is keyed by the leader (first member); drop state of squads that no longer exist.
    local leaders = {}
    for _, squad in ipairs(self.squads) do leaders[squad[1]] = true end
    for leader, state in pairs(self.squadState) do
        if not leaders[leader] then
            self.squadState[leader] = nil
        else
            for h in pairs(state.attacking) do
                if not IsValid(h) then state.attacking[h] = nil end
            end
            for h in pairs(state.goFor) do
                if not IsValid(h) then state.goFor[h] = nil end
            end
        end
    end
end

-- True when any squad has no live target or has an idle (order-less) howitzer.
function aiCore.HowitzerManager:SquadsNeedOrders()
    if aiCore.IsHumanTeam(self.teamNum) then return false end
    for _, squad in ipairs(self.squads) do
        local state = self.squadState[squad[1]]
        local target = state and state.target
        if not (IsValid(target) and IsAlive(target)) then return true end
        for _, h in ipairs(squad) do
            if IsValid(h) and not aiCore.IsHumanCraft(h) and GetCurrentCommand(h) == AiCommand.NONE then
                return true
            end
        end
    end
    return false
end

-- Targets in priority order: sustainment, defences, core production, then other buildings.
function aiCore.HowitzerManager:BuildTargetList(enemyTeam)
    local targets = {}
    local seenTargets = {}
    local function AddTarget(h)
        if IsValid(h) and IsAlive(h) and not seenTargets[h]
            and not (self.teamObj and self.teamObj.Knows and not self.teamObj:Knows(h))
            and not IsTeamAllied(self.teamNum, GetTeamNum(h)) then
            seenTargets[h] = true
            table.insert(targets, h)
        end
    end

    -- Tier 1: Sustainment and field support.
    for _, obj in ipairs(aiCore.GetCachedTeamTargets(enemyTeam)) do
        if IsValid(obj) and IsAlive(obj) then
            local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
            if cls == utility.ClassLabel.REPAIR_DEPOT or cls == utility.ClassLabel.SUPPLY_DEPOT
                or cls == utility.ClassLabel.CONSTRUCTOR or cls == utility.ClassLabel.SCRAP_SILO
                or string.find(cls, utility.ClassLabel.HOWITZER) then
                AddTarget(obj)
            end
        end
    end

    AddTarget(GetConstructorHandle(enemyTeam))

    -- Tier 2: Defensive network and other high-value battlefield assets.
    for _, obj in ipairs(aiCore.GetCachedTeamTargets(enemyTeam)) do
        if IsValid(obj) and IsAlive(obj) then
            local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
            if string.find(cls, "turret") or string.find(cls, "turrettank") or string.find(cls, utility.ClassLabel.HOWITZER)
                or cls == utility.ClassLabel.POWERPLANT or cls == utility.ClassLabel.BARRACKS
                or string.find(cls, "commtower") or string.find(cls, "proximity") then
                AddTarget(obj)
            end
        end
    end

    -- Tier 3: Core production and command buildings, then other non-trivial buildings.
    AddTarget(GetRecyclerHandle(enemyTeam))
    AddTarget(GetFactoryHandle(enemyTeam))
    AddTarget(GetArmoryHandle(enemyTeam))

    for _, obj in ipairs(aiCore.GetCachedTeamTargets(enemyTeam)) do
        if IsValid(obj) and IsAlive(obj) and IsBuilding(obj) then
            local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
            if not IsTrivialHowitzerTarget(cls) then
                AddTarget(obj)
            end
        end
    end

    return targets
end

-- Sends a badly damaged howitzer to a repair depot (same GET_REPAIR order the retreat code uses).
-- Returns true while the howitzer is repairing and must not receive fire-mission orders.
function aiCore.HowitzerManager:TryHowitzerRepair(h)
    local health = GetHealth(h)
    local cmd = GetCurrentCommand(h)
    if cmd == AiCommand.GET_REPAIR then
        return health < 0.95
    end
    if health >= 0.35 then return false end

    local depotMgr = self.teamObj and self.teamObj.depotMgr
    if not depotMgr or not depotMgr.depots then return false end
    local depot, best = nil, math.huge
    for d, data in pairs(depotMgr.depots) do
        if IsValid(d) and IsAlive(d) and GetTeamNum(d) == self.teamNum and data.type == "repair" then
            local dist = GetDistance(h, d)
            if dist < best then depot, best = d, dist end
        end
    end
    if not depot then return false end
    return aiCore.TrySetCommand(h, AiCommand.GET_REPAIR, GetUncommandablePriority(), depot, nil, nil, nil,
        { minInterval = 0.7, overrideProtected = true }) and true or false
end

-- Lowest-threat stand-off point among a few angles around the direct approach line.
function aiCore.HowitzerManager:ChooseStandoff(target, squad, range, enemyTeam)
    local targetPos, fromPos = GetPosition(target), GetPosition(squad[1])
    local distance = range * 0.8
    local threatFn = self.teamObj and self.teamObj.GetRelaxedThreatAtPosition
    local best, bestThreat = nil, math.huge
    for _, angle in ipairs({ 0.0, -15.0, 15.0, -30.0, 30.0 }) do
        local point = HowitzerStandoffPoint(targetPos, fromPos, distance, angle)
        if type(threatFn) ~= "function" then return point end
        local threat = threatFn(self.teamObj, point, enemyTeam)
        if type(threat) ~= "number" then threat = 0.0 end
        if threat < bestThreat then best, bestThreat = point, threat end
    end
    return best or HowitzerStandoffPoint(targetPos, fromPos, distance, 0.0)
end

-- forced = immediate re-evaluation of idle/targetless squads (skips the difficulty roll).
function aiCore.HowitzerManager:UpdateSquadOrders(forced)
    local Cmd = utility.AiCommand

    -- Difficulty profiles expose howitzerChance as the chance that an AI
    -- squad re-evaluates a fire mission. Keep player howitzers fully manual: human teams
    -- never get AI squad fire missions (UpdatePlayerHowitzerOrders is their only assist).
    if aiCore.IsHumanTeam(self.teamNum) then return end
    if #self.squads == 0 then return end
    if not forced and self.teamObj and self.teamObj.Config
        and self.teamObj.Config.howitzerChance ~= nil
        and math.random(100) > self.teamObj.Config.howitzerChance then
        return
    end

    local enemyTeam = -1
    if self.teamObj and self.teamObj.GetPrimaryEnemyTeam then
        enemyTeam = self.teamObj:GetPrimaryEnemyTeam()
    end
    if enemyTeam < 0 then return end

    local targets = nil -- built lazily: only a squad that needs a new target pays for it
    for _, squad in ipairs(self.squads) do
        local leader = squad[1]
        local state = self.squadState[leader]
        if not state then
            state = { attacking = {}, goFor = {} }
            self.squadState[leader] = state
        end

        -- The squad keeps its target until it dies or becomes invalid.
        local target = state.target
        if not (IsValid(target) and IsAlive(target) and not IsTeamAllied(self.teamNum, GetTeamNum(target))) then
            target = nil
            state.target, state.standoff, state.standoffFor = nil, nil, nil
            state.attacking, state.goFor = {}, {}
            targets = targets or self:BuildTargetList(enemyTeam)
            local taken = {}
            for otherLeader, otherState in pairs(self.squadState) do
                if otherLeader ~= leader and otherState.target then taken[otherState.target] = true end
            end
            for _, candidate in ipairs(targets) do
                if not taken[candidate] then
                    target = candidate
                    break
                end
            end
            target = target or targets[1]
            state.target = target
        end

        if target then
            local range = HowitzerWeaponRange(leader)
            if state.standoffFor ~= target then
                state.standoff = self:ChooseStandoff(target, squad, range, enemyTeam)
                state.standoffFor = target
            end

            for memberIdx, h in ipairs(squad) do
                if IsValid(h) and IsAlive(h) and not aiCore.IsHumanCraft(h) and not self:TryHowitzerRepair(h) then
                    local hRange = HowitzerWeaponRange(h)
                    local dist = GetDistance(h, target)
                    -- Hysteresis: begin attacking inside 0.9 x range, keep going until past full range.
                    local attacking
                    if state.attacking[h] then
                        attacking = dist <= hRange
                    else
                        attacking = dist <= hRange * 0.9
                    end
                    state.attacking[h] = attacking or nil

                    if attacking then
                        state.goFor[h] = nil
                        if GetCurrentCommand(h) ~= Cmd.ATTACK or GetCurrentWho(h) ~= target then
                            aiCore.TryAttack(h, target, GetCommandableAttackPriority(), { minInterval = 0.8 })
                        end
                    elseif state.standoff and (GetCurrentCommand(h) ~= Cmd.GO or state.goFor[h] ~= target) then
                        -- A GO order also undeploys the howitzer, so no explicit UNDEPLOY is needed.
                        -- Spread members laterally (~15 m apart) so they do not stack on one point.
                        local goPos = state.standoff
                        local tp = GetPosition(target)
                        local sdx, sdz = goPos.x - tp.x, goPos.z - tp.z
                        local slen = math.sqrt(sdx * sdx + sdz * sdz)
                        if slen > 0.001 and #squad > 1 then
                            local lateral = ((memberIdx - 1) - (#squad - 1) * 0.5) * 15.0
                            local gx = goPos.x + (-sdz / slen) * lateral
                            local gz = goPos.z + (sdx / slen) * lateral
                            goPos = SetVector(gx, GetTerrainHeight(gx, gz), gz)
                        end
                        if aiCore.TrySetCommand(h, Cmd.GO, GetUncommandablePriority(), nil, goPos, nil, nil,
                                { minInterval = 0.9 }) then
                            state.goFor[h] = target
                        end
                    end
                end
            end
        end
    end

    -- Nothing left to shoot at: do not rebuild the list every two seconds.
    if targets and #targets == 0 then self.reevalAt = GetTime() + 10.0 end
end

----------------------------------------------------------------------------------
-- MINELAYER MANAGER (from aiSpecial)
-- Automated minefield deployment and reloading
----------------------------------------------------------------------------------

aiCore.MinelayerManager = {}
aiCore.MinelayerManager.__index = aiCore.MinelayerManager

function aiCore.MinelayerManager.new(teamNum)
    local self = setmetatable({}, aiCore.MinelayerManager)
    self.teamNum = teamNum
    self.minelayers = {}
    self.minefields = {}   -- Configured minefield positions
    self.currentField = {} -- Track which field each minelayer is working on
    self.outbound = {}     -- Traveling to field
    self.laying = {}       -- Laying mines
    self.reloading = {}    -- Returning to supply
    self.mineOrderTime = {}
    self.reloadRetryAt = {} -- Failed depot searches/orders are retried (no reload dead end)
    return self
end

function aiCore.MinelayerManager:AddObject(h)
    if not IsValid(h) or GetTeamNum(h) ~= self.teamNum then return end

    local cls = string.lower(GetClassLabel(h) or "")
    if string.find(cls, "minelayer") then
        table.insert(self.minelayers, h)
        self.currentField[h] = 0
        self.outbound[h] = false
        self.laying[h] = false
        self.reloading[h] = false
        self.mineOrderTime[h] = 0.0
        if aiCore.Debug then print("Team " .. self.teamNum .. " added minelayer: " .. GetOdf(h)) end
    end
end

function aiCore.MinelayerManager:SetMinefields(positions)
    self.minefields = positions
    self.fieldBase = nil -- a script's own fields stay where it put them
end

-- True when the team's Recycler stands deployed well away from the position a base layout was
-- planned around. Without that position (a script's own layout, an older save) it is never true.
function aiCore.BaseHasMoved(teamNum, plannedAt)
    if not plannedAt then return false end
    local recycler = GetRecyclerHandle(teamNum)
    return IsValid(recycler) and IsDeployed(recycler)
        and GetDistance(recycler, plannedAt) > aiCore.Constants.BASE_MOVED_DISTANCE
end

-- Dynamically calculate minefield positions (like pilotMode), again once the base has moved
function aiCore.MinelayerManager:CalculateMinefields()
    if #self.minefields > 0 and not aiCore.BaseHasMoved(self.teamNum, self.fieldBase) then return end

    local recycler = GetRecyclerHandle(self.teamNum)
    if not IsValid(recycler) then return end

    local recPos = GetPosition(recycler)
    self.minefields = {}
    self.fieldBase = recPos
    local enemyBase = nil

    -- Find enemy recycler as reference point
    for i = 1, 15 do
        if i ~= self.teamNum and not IsTeamAllied(i, self.teamNum) then
            local enemyRec = GetRecyclerHandle(i)
            if IsValid(enemyRec) then
                enemyBase = paths.GetPosition(enemyRec)
                break
            end
        end
    end

    if enemyBase then
        -- Strategic minefields: between base and enemy, and flanking positions
        local toEnemy = Normalize(enemyBase - recPos)
        local perpendicular = SetVector(-toEnemy.z, 0, toEnemy.x)
        local midDist = Length(recPos - enemyBase) * 0.4

        -- Field 1: Forward defensive position
        self.minefields[1] = recPos + toEnemy * midDist

        -- Field 2 & 3: Flanking positions
        self.minefields[2] = recPos + toEnemy * midDist + perpendicular * 150
        self.minefields[3] = recPos + toEnemy * midDist - perpendicular * 150
    else
        -- No enemy found: defensive perimeter around base
        local angles = { 0, 120, 240 } -- 3 fields, evenly spaced
        for i, angle in ipairs(angles) do
            local rad = math.rad(angle)
            self.minefields[i] = SetVector(
                recPos.x + math.cos(rad) * 200,
                recPos.y,
                recPos.z + math.sin(rad) * 200
            )
        end
    end

    if aiCore.Debug then
        print("Team " .. self.teamNum .. " calculated " .. #self.minefields .. " dynamic minefield positions")
    end
end

function aiCore.MinelayerManager:Update()
    self:CalculateMinefields()

    if #self.minefields == 0 then return end -- Still no fields (no recycler yet)

    for i = #self.minelayers, 1, -1 do
        local h = self.minelayers[i]
        if not IsValid(h) then
            table.remove(self.minelayers, i)
            self.currentField[h] = nil
            self.outbound[h] = nil
            self.laying[h] = nil
            self.reloading[h] = nil
            self.mineOrderTime[h] = nil
            if self.reloadRetryAt then self.reloadRetryAt[h] = nil end
        elseif not aiCore.IsHumanCraft(h) then
            self:UpdateMinelayer(h)
        end
    end
end

-- Find the nearest friendly supply depot and send the minelayer to it. Returns true when
-- the order was actually issued. On failure the attempt is rescheduled so the unit never
-- sits in the reloading state forever.
function aiCore.MinelayerManager:SendToReload(h)
    local supply = nil
    local bestDist = 1000 -- Max search range
    local myPos = GetPosition(h)
    for obj in ObjectsInRange(1000, myPos) do
        if IsValid(obj) and GetTeamNum(obj) == GetTeamNum(h) then
            local objClass = string.lower(utility.CleanString(GetClassLabel(obj)))
            local objSig = string.upper(utility.CleanString(GetClassSig(obj)))
            if objClass == utility.ClassLabel.SUPPLY_DEPOT or objSig == utility.ClassSig.SUPPLY_DEPOT then
                local dist = GetDistance(h, obj)
                if dist < bestDist then
                    bestDist = dist
                    supply = obj
                end
            end
        end
    end

    local sent = false
    if supply and IsValid(supply) then
        sent = aiCore.TrySetCommand(h, AiCommand.GO, GetUncommandablePriority(), supply, nil, nil, nil,
            { minInterval = 1.0 }) and true or false
        if sent and aiCore.Debug then print("Minelayer returning to reload") end
    end

    self.reloadRetryAt = self.reloadRetryAt or {}
    self.reloadRetryAt[h] = (not sent) and (GetTime() + 5.0) or nil
    return sent
end

function aiCore.MinelayerManager:UpdateMinelayer(h)
    local ammo = GetCurAmmo(h)
    local maxAmmo = GetMaxAmmo(h)

    -- Need to reload?
    if ammo < (maxAmmo * 0.2) and not self.reloading[h] then
        self.reloading[h] = true
        self.laying[h] = false
        self.outbound[h] = false
        self.mineOrderTime[h] = 0.0
        self:SendToReload(h)
        return
    end

    -- Reload trip not started (no depot yet / order throttled): retry until it is.
    if self.reloading[h] and ammo < maxAmmo and self.reloadRetryAt and self.reloadRetryAt[h]
        and GetTime() >= self.reloadRetryAt[h] then
        self:SendToReload(h)
        return
    end

    -- Done reloading?
    if self.reloading[h] and ammo >= maxAmmo then
        self.reloading[h] = false
    end

    -- If idle or done reloading, assign to minefield
    if not self.outbound[h] and not self.laying[h] and not self.reloading[h] then
        -- Cycle to next field
        local fieldNum = (self.currentField[h] % #self.minefields) + 1
        self.currentField[h] = fieldNum
        self.outbound[h] = true

        local fieldPos = self.minefields[fieldNum]
        aiCore.TrySetCommand(h, AiCommand.GO, GetUncommandablePriority(), nil, fieldPos, nil, nil,
            { minInterval = 1.0 })
        if aiCore.Debug then print("Minelayer heading to field " .. fieldNum) end
    end

    -- Arrived at field?
    if self.outbound[h] then
        local fieldPos = self.minefields[self.currentField[h]]
        if GetDistance(h, fieldPos) < 80 then
            self.outbound[h] = false
            self.laying[h] = true
            local minePos = GetPositionNear(fieldPos, 20, 70) or fieldPos
            if Mine then
                Mine(h, minePos, 1)
            else
                aiCore.TrySetCommand(h, AiCommand.GO, GetCommandableAttackPriority(), nil, minePos, nil, nil,
                    { minInterval = 0.8 })
            end
            self.mineOrderTime[h] = GetTime() + 7.0
            if aiCore.Debug then print("Minelayer laying mines") end
        elseif not self.reloading[h] and GetCurrentCommand(h) ~= AiCommand.GO then
            -- The order was refused, replaced or dropped (no route): without a new one it stood
            -- still for good. Try the next field, this one may be out of reach.
            local nextField = (self.currentField[h] % #self.minefields) + 1
            if aiCore.TrySetCommand(h, AiCommand.GO, GetUncommandablePriority(), nil, self.minefields[nextField],
                    nil, nil, { minInterval = 5.0 }) then
                self.currentField[h] = nextField
            end
        end
    end

    -- Laying mines with explicit Mine() orders for denser/controlled fields.
    if self.laying[h] and ammo > (maxAmmo * 0.2) then
        if GetTime() >= (self.mineOrderTime[h] or 0.0) then
            local fieldPos = self.minefields[self.currentField[h]]
            local minePos = GetPositionNear(fieldPos, 20, 80) or fieldPos
            if Mine then
                Mine(h, minePos, 1)
            else
                aiCore.TrySetCommand(h, AiCommand.GO, GetCommandableAttackPriority(), nil, minePos, nil, nil,
                    { minInterval = 0.8 })
            end
            self.mineOrderTime[h] = GetTime() + 7.0
        end
    end
end

----------------------------------------------------------------------------------
-- APC MANAGER (from aiSpecial)
-- Autonomous pilot pickup and transport system
----------------------------------------------------------------------------------

aiCore.APCManager = {}
aiCore.APCManager.__index = aiCore.APCManager

function aiCore.APCManager.new(teamNum)
    local self = setmetatable({}, aiCore.APCManager)
    self.teamNum = teamNum
    self.apcs = {}
    self.attackRange = 120 -- Distance to enemy before switching from GO to ATTACK
    self.updatePeriod = 5.0
    self.updateTimer = 0.0
    return self
end

function aiCore.APCManager:AddObject(h)
    if not IsValid(h) or GetTeamNum(h) ~= self.teamNum then return end

    local cls = string.lower(GetClassLabel(h) or "")
    if string.find(cls, "apc") or string.find(cls, "transport") then
        table.insert(self.apcs, h)
        if aiCore.Debug then print("Team " .. self.teamNum .. " added APC: " .. GetOdf(h)) end
    end
end

function aiCore.APCManager:Update(dt)
    self.updateTimer = self.updateTimer + (dt or GetTimeStep())
    if self.updateTimer < self.updatePeriod then return end
    self.updateTimer = 0.0
    if #self.apcs == 0 then return end -- skip the AllCraft sweep

    local attackTargets = {}
    for target in AllCraft() do
        if self:IsAttackableEnemyUnit(nil, target) then
            attackTargets[#attackTargets + 1] = target
        end
    end

    for i = #self.apcs, 1, -1 do
        local apc = self.apcs[i]
        if not IsValid(apc) then
            table.remove(self.apcs, i)
        elseif not aiCore.IsHumanCraft(apc) then
            self:UpdateAPC(apc, attackTargets)
        end
    end
end

function aiCore.APCManager:IsAttackableEnemyUnit(apc, target)
    if not IsValid(target) or not IsAlive(target) then return false end
    if IsValid(apc) and IsAlly(apc, target) then return false end
    if IsBuilding(target) then return false end
    if self.teamObj and self.teamObj.Config.humanRules and not self.teamObj:Knows(target) then return false end

    local cls = string.lower(utility.CleanString(GetClassLabel(target)))
    if cls == utility.ClassLabel.CAMERA_POD
        or cls == utility.ClassLabel.SPECIAL_ITEM
        or cls == utility.ClassLabel.POWERUP_GENERIC
        or cls == utility.ClassLabel.DROPOFF
        or cls == utility.ClassLabel.SIGN
        or cls == "wpnpower"
        or cls == "ammopack"
        or cls == "repairkit" then
        return false
    end

    return IsCraft(target)
end

function aiCore.APCManager:GetNearestAttackableEnemy(apc, candidates)
    local best = nil
    local bestDist = 999999

    local attacker = GetWhoShotMe(apc)
    if self:IsAttackableEnemyUnit(apc, attacker) then
        return attacker, DistanceBetweenRefs(apc, attacker)
    end

    for i = 1, #(candidates or aiCore.EmptyList) do
        local target = candidates[i]
        if self:IsAttackableEnemyUnit(apc, target) then
            local dist = DistanceBetweenRefs(apc, target)
            if dist < bestDist then
                best = target
                bestDist = dist
            end
        end
    end

    return best, bestDist
end

function aiCore.APCManager:UpdateAPC(apc, attackTargets)
    local currentCmd = GetCurrentCommand(apc)

    if IsBusy(apc) and currentCmd ~= AiCommand.GET_RELOAD and currentCmd ~= AiCommand.GET_REPAIR then
        return
    end

    local enemyTarget, enemyDist = self:GetNearestAttackableEnemy(apc, attackTargets)

    -- Find safe position
    local pos = GetPosition(apc)
    ---@diagnostic disable-next-line: param-type-mismatch
    local h = GetTerrainHeightAndNormal(pos)
    ---@diagnostic disable-next-line: undefined-global
    local waterH = 0.0 -- GetWaterLevel() -- BZ1 doesn't have this function
    if h < waterH then
        -- In water, fall back to the recycler instead of relying on an unavailable path API.
        local recycler = GetRecyclerHandle(self.teamNum)
        if IsValid(recycler) then
            aiCore.TrySetCommand(apc, AiCommand.GO, GetUncommandablePriority(), recycler, nil, nil, nil,
                { minInterval = 1.0 })
        else
            local landPos = GetPositionNear(pos, 60, 140)
            if landPos then
                landPos.y = GetTerrainHeight(landPos.x, landPos.z)
                aiCore.TrySetCommand(apc, AiCommand.GO, GetUncommandablePriority(), nil, landPos, nil, nil,
                    { minInterval = 1.0 })
            end
        end
    end

    if enemyTarget and IsValid(enemyTarget) then
        if enemyDist <= (self.attackRange or 120.0) then
            if aiCore.TryAttack(apc, enemyTarget, GetUncommandablePriority(), { minInterval = 0.7 }) and aiCore.Debug then
                print("APC attacking enemy unit " .. tostring(GetOdf(enemyTarget)))
            end
        elseif currentCmd ~= AiCommand.GO or GetCurrentWho(apc) ~= enemyTarget then
            aiCore.TrySetCommand(apc, AiCommand.GO, GetUncommandablePriority(), enemyTarget, nil, nil, nil,
                { minInterval = 0.9 })
        end
    end
end

----------------------------------------------------------------------------------
-- TURRET MANAGER (from aiSpecial)
-- Auto-deployment of turret tanks near base perimeter
----------------------------------------------------------------------------------

aiCore.TurretManager = {}
aiCore.TurretManager.__index = aiCore.TurretManager

function aiCore.TurretManager.new(teamNum)
    local self = setmetatable({}, aiCore.TurretManager)
    self.teamNum = teamNum
    self.turrets = {}
    self.deployPositions = {} -- Calculated deployment positions
    self.deployRadius = 150   -- Distance from recycler
    self.updatePeriod = 8.0
    self.updateTimer = 0.0
    return self
end

function aiCore.TurretManager:AddObject(h)
    if not IsValid(h) or GetTeamNum(h) ~= self.teamNum then return end

    local odf = string.lower(GetOdf(h))
    -- Turret tanks: units with "turr" in name (turretanks can deploy into stationary turrets)
    if string.find(odf, "turr") then
        table.insert(self.turrets, h)
        if aiCore.Debug then print("Team " .. self.teamNum .. " added turret: " .. GetOdf(h)) end
    end
end

function aiCore.TurretManager:CalculateDeployPositions()
    local recycler = GetRecyclerHandle(self.teamNum)
    if not IsValid(recycler) then return end

    local recPos = GetPosition(recycler)
    self.deployPositions = {}
    self.deployBase = recPos

    -- Create perimeter positions
    local angles = { 0, 60, 120, 180, 240, 300 } -- 6 positions
    for i, angle in ipairs(angles) do
        local rad = math.rad(angle)
        local pos = SetVector(
            recPos.x + math.cos(rad) * self.deployRadius,
            recPos.y,
            recPos.z + math.sin(rad) * self.deployRadius
        )
        table.insert(self.deployPositions, pos)
    end
end

function aiCore.TurretManager:Update(dt)
    -- Skip if production management is disabled for this team
    if self.teamObj and self.teamObj.Config and not self.teamObj.Config.manageFactories then return end

    -- Turrets already deployed stay; the others follow the base.
    if #self.deployPositions == 0 or aiCore.BaseHasMoved(self.teamNum, self.deployBase) then
        self:CalculateDeployPositions()
    end

    self.updateTimer = self.updateTimer + (dt or GetTimeStep())
    if self.updateTimer < self.updatePeriod then return end
    self.updateTimer = 0.0

    for i = #self.turrets, 1, -1 do
        local turret = self.turrets[i]
        if not IsValid(turret) or not IsAlive(turret) or GetTeamNum(turret) ~= self.teamNum then
            table.remove(self.turrets, i)
        elseif not IsDeployed(turret) and not IsBusy(turret) and not aiCore.IsHumanCraft(turret) then
            self:DeployTurret(turret, i)
        end
    end
end

function aiCore.TurretManager:DeployTurret(turret, index)
    if #self.deployPositions == 0 then return end

    -- Assign to position based on index
    local posIndex = ((index - 1) % #self.deployPositions) + 1
    local targetPos = self.teamObj and self.teamObj:GetTurretPost(turret) or self.deployPositions[posIndex]

    -- Move to position and deploy
    if Length(GetPosition(turret) - targetPos) > 20 then
        aiCore.TrySetCommand(turret, AiCommand.GO, GetUncommandablePriority(), nil, targetPos, nil, nil,
            { minInterval = 1.0 })
    else
        Deploy(turret)
        if aiCore.Debug then print("Turret deployed at position " .. posIndex) end
    end
end

----------------------------------------------------------------------------------
-- GUARD MANAGER (from aiSpecial)
-- Manages guard squads for recyclers and constructors
----------------------------------------------------------------------------------

aiCore.GuardManager = {}
aiCore.GuardManager.__index = aiCore.GuardManager

function aiCore.GuardManager.new(teamNum)
    local self = setmetatable({}, aiCore.GuardManager)
    self.teamNum = teamNum
    self.recyclerGuards = {}
    self.constructorGuards = {}
    self.guardsPerTarget = 3
    self.updatePeriod = 10.0
    self.updateTimer = 0.0
    return self
end

function aiCore.GuardManager:AssignGuard(unit, target)
    if not IsValid(unit) or not IsValid(target) then return false end

    aiCore.TrySetCommand(unit, AiCommand.FOLLOW, GetUncommandablePriority(), target, nil, nil, nil,
        { minInterval = 0.8 })
    if aiCore.Debug then print("Team " .. self.teamNum .. " guard assigned to " .. GetOdf(target)) end
    return true
end

----------------------------------------------------------------------------------
-- OFFENSE RETALIATION MANAGER
-- For teams not registered with aiCore.AddTeam: wingman/walker retaliation logic
----------------------------------------------------------------------------------
-- One retaliation tick for one unit, shared by the global manager and Team:UpdateOffensiveRetaliation.
-- Human teams only answer fire while idle; AI teams also need to have lost health.
function aiCore.StepOffensiveRetaliation(u, teamNum, state, now, retaliationCooldown, cmdPriority)
    local curAmmo = GetCurAmmo(u)
    local curHealth = GetCurHealth(u)
    local cmd = GetCurrentCommand(u)
    local currentTarget = GetCurrentWho(u)
    local attacker = GetWhoShotMe(u)
    local justShot = (now - GetLastEnemyShot(u)) < 5.0
    local takingDamage = curHealth < (state.lastHealth - 0.01)
    local canRetaliate = aiCore.CanRetaliateToAttacker(u, teamNum, cmd, currentTarget, attacker)

    if justShot and takingDamage and IsValid(attacker) and aiCore.IsMissileAttack(u, attacker) then
        aiCore.TryDeployDecoy(u, 8.0)
    end

    local shouldRetaliate
    if aiCore.IsHumanTeam(teamNum) then
        shouldRetaliate = canRetaliate and justShot and aiCore.IsIdleRetaliationCommand(cmd)
    else
        shouldRetaliate = canRetaliate and justShot and takingDamage
    end

    if now >= (state.nextRetaliateTime or 0.0) and shouldRetaliate then
        if aiCore.TryAttack(u, attacker, cmdPriority, { minInterval = 0.4 }) then
            state.nextRetaliateTime = now + retaliationCooldown
        end
    end

    state.lastAmmo = curAmmo
    state.lastHealth = curHealth
end

aiCore.OffenseRetaliationManager = {}
aiCore.OffenseRetaliationManager.__index = aiCore.OffenseRetaliationManager

function aiCore.OffenseRetaliationManager.new(teamNum)
    local self = setmetatable({}, aiCore.OffenseRetaliationManager)
    self.teamNum = teamNum
    self.units = {} -- {handle = {lastAmmo=f, lastHealth=f, nextRetaliateTime=f}}
    self.updatePeriod = 0.5
    self.updateTimer = 0.0
    return self
end

function aiCore.OffenseRetaliationManager:AddObject(h)
    if not IsValid(h) or GetTeamNum(h) ~= self.teamNum then return end
    if self.units[h] then return end

    local cls = string.lower(utility.CleanString(GetClassLabel(h)))
    if string.find(cls, "wingman") or string.find(cls, "walker") then
        self.units[h] = {
            lastAmmo = GetCurAmmo(h),
            lastHealth = GetCurHealth(h),
            nextRetaliateTime = 0.0
        }
    end
end

function aiCore.OffenseRetaliationManager:RemoveObject(h)
    self.units[h] = nil
end

function aiCore.OffenseRetaliationManager:Update()
    self.updateTimer = self.updateTimer + GetTimeStep()
    if self.updateTimer < self.updatePeriod then return end
    self.updateTimer = 0.0

    local now = GetTime()
    local retaliationCooldown = aiCore.GetRetaliationCooldown()
    local cmdPriority = GetCommandableAttackPriority()
    for u, state in pairs(self.units) do
        -- A craft that changed team (stolen/captured) leaves this manager.
        if not IsValid(u) or not IsAlive(u) or GetTeamNum(u) ~= self.teamNum then
            self.units[u] = nil
        else
            aiCore.StepOffensiveRetaliation(u, self.teamNum, state, now, retaliationCooldown, cmdPriority)
        end
    end
end

----------------------------------------------------------------------------------
-- DEPOT MANAGER
-- AOE Repair/Supply: service all allied units in range simultaneously
----------------------------------------------------------------------------------

aiCore.DepotManager = {}
aiCore.DepotManager.__index = aiCore.DepotManager

function aiCore.DepotManager.new(teamNum)
    local self = setmetatable({}, aiCore.DepotManager)
    self.teamNum = teamNum
    self.depots = {} -- {handle = {range=f, amount=f, type="repair"|"supply"}}
    self.updatePeriod = 1.0
    self.updateTimer = 0.0
    return self
end

function aiCore.DepotManager:AddObject(h)
    if not IsValid(h) or not IsAlive(h) or GetTeamNum(h) ~= self.teamNum then return end
    if self.depots[h] then return end

    local odfName = string.lower(utility.CleanString(GetOdf(h)))
    local cls = string.lower(utility.CleanString(GetClassLabel(h)))

    local isRepair = (cls == utility.ClassLabel.REPAIR_DEPOT or string.match(odfName, "hang"))
    local isSupply = (cls == utility.ClassLabel.SUPPLY_DEPOT or string.match(odfName, "supp"))

    if isRepair or isSupply then
        local odf = OpenODF(odfName)
        local range, amount
        if isRepair then
            range = GetODFFloat(odf, "RepairDepotClass", "repairRange", 50.0)
            amount = GetODFFloat(odf, "RepairDepotClass", "repairAmount", 50.0)
        else
            range = GetODFFloat(odf, "SupplyDepotClass", "supplyRange", 50.0)
            amount = GetODFFloat(odf, "SupplyDepotClass", "supplyAmount", 50.0)
        end

        self.depots[h] = {
            range = range,
            amount = amount,
            type = isRepair and "repair" or "supply"
        }
        if aiCore.Debug then
            print("DepotManager (Team " ..
                self.teamNum .. ") registered: " .. GetOdf(h) .. " (Range: " .. range .. ", Amount: " .. amount .. ")")
        end
    end
end

function aiCore.DepotManager:RemoveObject(h)
    self.depots[h] = nil
end

function aiCore.DepotManager:Update()
    self.updateTimer = self.updateTimer + GetTimeStep()
    if self.updateTimer < self.updatePeriod then return end
    self.updateTimer = 0.0
    -- No registered depots: nothing to scan (this runs for every team 0-15).
    if next(self.depots) == nil then return end
    if self.teamObj and self.teamObj.Config and self.teamObj.Config.humanRules then return end

    for h, data in pairs(self.depots) do
        if not IsValid(h) or not IsAlive(h) or GetTeamNum(h) ~= self.teamNum then
            self.depots[h] = nil
        else
            -- Find all objects in range
            for near in ObjectsInRange(data.range, h) do
                if IsAlive(near) and (GetTeamNum(near) == self.teamNum or IsAlly(near, h)) then
                    -- Only buff craft, not buildings
                    if not IsBuilding(near) then
                        local nOdf = utility.CleanString(GetOdf(near)) -- Not strictly needed for logic but good for consistency
                        if data.type == "repair" then
                            if GetCurHealth(near) < GetMaxHealth(near) then
                                AddHealth(near, data.amount)
                                if aiCore.Debug and aiCore.IsHumanCraft(near) then print("Depot AOE: Healing Player") end
                            end
                        else
                            if GetCurAmmo(near) < GetMaxAmmo(near) then
                                AddAmmo(near, data.amount)
                                if aiCore.Debug and aiCore.IsHumanCraft(near) then print("Depot AOE: Supplying Player") end
                            end
                        end
                    end
                end
            end
        end
    end
end

function aiCore.GuardManager:Update(dt)
    -- Skip if production or auto-management is disabled
    if self.teamObj and self.teamObj.Config and not self.teamObj.Config.manageFactories then return end
    if self.teamObj and self.teamObj.Config and not self.teamObj.Config.autoManage then return end

    self.updateTimer = self.updateTimer + (dt or GetTimeStep())
    if self.updateTimer < self.updatePeriod then return end
    self.updateTimer = 0.0

    -- Clean up invalid guards, and those a squad or raid has taken since
    local onDuty = self:GetUnitsOnDuty()
    for i = #self.recyclerGuards, 1, -1 do
        if not IsValid(self.recyclerGuards[i]) or not IsAlive(self.recyclerGuards[i])
            or GetTeamNum(self.recyclerGuards[i]) ~= self.teamNum or onDuty[self.recyclerGuards[i]] then
            table.remove(self.recyclerGuards, i)
        end
    end

    for i = #self.constructorGuards, 1, -1 do
        if not IsValid(self.constructorGuards[i]) or not IsAlive(self.constructorGuards[i])
            or GetTeamNum(self.constructorGuards[i]) ~= self.teamNum or onDuty[self.constructorGuards[i]] then
            table.remove(self.constructorGuards, i)
        end
    end

    -- Assign guards to recycler if needed
    local recycler = GetRecyclerHandle(self.teamNum)
    if IsValid(recycler) and IsAlive(recycler) and GetTeamNum(recycler) == self.teamNum
        and #self.recyclerGuards < self.guardsPerTarget then
        self:FindAndAssignGuards(recycler, self.recyclerGuards, self.guardsPerTarget - #self.recyclerGuards)
    end

    -- Assign guards to constructor if needed (simplified - just one constructor)
    local constructor = GetConstructorHandle(self.teamNum)
    self:UpdateCommander(constructor)
    if self:UpdateConstructorEscort(constructor) then return end
    if IsValid(constructor) and IsAlive(constructor) and GetTeamNum(constructor) == self.teamNum
        and #self.constructorGuards < self.guardsPerTarget then
        self:FindAndAssignGuards(constructor, self.constructorGuards, self.guardsPerTarget - #self.constructorGuards)
    end
end

-- The commander tank stays with the constructor, or with the Recycler while there is none.
function aiCore.GuardManager:UpdateCommander(constructor)
    local team = self.teamObj
    if not team or not team.Config or not team.Config.humanRules then return end
    local commander = team:GetCommander()
    if not commander then return end
    local charge = IsValid(constructor) and IsAlive(constructor) and constructor or GetRecyclerHandle(self.teamNum)
    if not IsValid(charge) then return end
    if team.commanderState and team.commanderState.mode then return end -- away for repairs or ammo
    local cmd = GetCurrentCommand(commander)
    if cmd == AiCommand.NONE or (cmd == AiCommand.FOLLOW and GetCurrentWho(commander) ~= charge) then
        self:AssignGuard(commander, charge)
    end
end

-- Player rules: a constructor away from the base never drives alone. It takes one unit along, two
-- once the first squad has marched, even when there is nobody to spare. They are kept out of the
-- pool until the rig is home, so that no squad calls them off. True while the rig is away.
function aiCore.GuardManager:UpdateConstructorEscort(constructor)
    local team = self.teamObj
    if not team or not team.Config or not team.Config.humanRules then return false end
    if not IsValid(constructor) or not IsAlive(constructor) or not team:IsConstructorAway() then
        if self.escorting then
            self.escorting = nil
            for _, unit in ipairs(self.constructorGuards) do
                if IsValid(unit) and IsAlive(unit) then
                    Stop(unit, 0)
                    UniqueInsert(team.pool, unit)
                end
            end
            self.constructorGuards = {}
        end
        return false
    end
    self.escorting = true
    local wanted = (team.firstSquadReady and 2 or 1) - (team:GetCommander() and 1 or 0)
    if #self.constructorGuards < wanted then
        self:FindAndAssignGuards(constructor, self.constructorGuards, wanted - #self.constructorGuards, true)
    end
    for _, unit in ipairs(self.constructorGuards) do
        RemoveFromList(team.pool, unit)
        -- A fight or a repair stop ends the order: go on when it is over.
        if GetCurrentCommand(unit) == AiCommand.NONE then self:AssignGuard(unit, constructor) end
    end
    return true
end

-- Units in a squad or on a raid.
function aiCore.GuardManager:GetUnitsOnDuty()
    local onDuty = {}
    local team = self.teamObj or aiCore.EmptyList
    if team.commander then onDuty[team.commander] = true end
    for _, squad in ipairs(team.squads or aiCore.EmptyList) do
        if squad.leader then onDuty[squad.leader] = true end
        for _, m in ipairs(squad.members or aiCore.EmptyList) do onDuty[m] = true end
    end
    for _, raider in ipairs(team.activeRaiders or aiCore.EmptyList) do onDuty[raider.unit] = true end
    for _, h in ipairs(team.marchState and team.marchState.escort or aiCore.EmptyList) do onDuty[h] = true end
    return onDuty
end

function aiCore.GuardManager:FindAndAssignGuards(target, guardList, needed, always)
    local assigned = 0

    -- Look for idle combat units (Optimized to use team list)
    local sourceList = {}
    -- If we have a team object with a combat list, use it
    if self.teamObj and self.teamObj.combatUnits then
        sourceList = self.teamObj.combatUnits
    else
        sourceList = aiCore.GetCachedTeamCraft(self.teamNum)
    end

    -- Units with a task of their own are not free, and an army too small for a squad has no guards
    -- to give: they would all stand at the base for good.
    local taken = self:GetUnitsOnDuty()
    local team = self.teamObj
    if team and not always then
        local spare = #(team.pool or aiCore.EmptyList) - #self.recyclerGuards - #self.constructorGuards
            - ((team.Config and team.Config.tacticalMinSquadUnits) or 3)
        needed = math.min(needed, spare)
    end
    for _, guard in ipairs(self.recyclerGuards) do taken[guard] = true end
    for _, guard in ipairs(self.constructorGuards) do taken[guard] = true end

    for _, obj in pairs(sourceList) do
        if assigned >= needed then break end

        if IsValid(obj) and not taken[obj] and GetTeamNum(obj) == self.teamNum
            and not aiCore.IsHumanCraft(obj) then
            local cls = aiCore.NilToString(GetClassLabel(obj))
            -- Wingmen or turrets make good guards
            if (string.find(cls, utility.ClassLabel.WINGMAN)
                    or (not always and string.find(cls, utility.ClassLabel.TURRET))) -- too slow to escort
                and not IsBuilding(obj) and not IsDeployed(obj) then
                if self:AssignGuard(obj, target) then
                    table.insert(guardList, obj)
                    assigned = assigned + 1
                end
            end
        end
    end
end

----------------------------------------------------------------------------------
-- AIP COMPATIBILITY SYSTEM
-- Maps legacy .aip filenames to modern Strategy system
----------------------------------------------------------------------------------

aiCore.AIPMappings = {
    -- NSDF Campaign
    ["misn02.aip"] = "Balanced",
    ["misn02b.aip"] = "Tank_Heavy", -- Missing from original
    ["misn03.aip"] = "Balanced",    -- Missing from original
    ["misn05.aip"] = "Balanced",
    ["misn07.aip"] = "Howitzer_Heavy",
    ["misn08.aip"] = "APC_Heavy",
    ["misn08a.aip"] = "Bomber_Heavy",
    ["misn08b.aip"] = "Tank_Heavy",
    ["misn09.aip"] = "Balanced",
    ["misn09a.aip"] = "Rocket_Heavy",
    ["misn09b.aip"] = "Howitzer_Heavy",
    ["misn10.aip"] = "Tank_Heavy",
    ["misn10a.aip"] = "APC_Heavy",
    ["misn10b.aip"] = "Bomber_Heavy", -- Missing from original
    ["misn13.aip"] = "Balanced",
    ["misn13a.aip"] = "Rocket_Heavy",
    ["misn13b.aip"] = "Howitzer_Heavy", -- Missing from original
    ["misn13c.aip"] = "Howitzer_Heavy",
    ["misn14.aip"] = "Tank_Heavy",
    ["misn15.aip"] = "Balanced", -- Missing from original
    ["misn16.aip"] = "Balanced",
    ["misn17.aip"] = "Howitzer_Heavy",

    -- Black Dog Campaign
    ["bdmisn07.aip"] = "Balanced", -- Fixed filename (was bdmisn7.aip)
    ["bdmisn14.aip"] = "Tank_Heavy",

    -- CCA Campaign
    ["chmisn06.aip"] = "Balanced",

    -- Mission Select (NSDF)
    ["misns4.aip"] = "Balanced",
    ["misns5.aip"] = "Tank_Heavy",
    ["misns6.aip"] = "Howitzer_Heavy",
    ["misns7.aip"] = "Balanced",      -- Missing from original
    ["misns7a.aip"] = "Tank_Heavy",   -- Missing from original
    ["misns7b.aip"] = "APC_Heavy",    -- Missing from original
    ["misns7c.aip"] = "Rocket_Heavy", -- Missing from original
    ["misns8.aip"] = "Balanced",
    ["misns8a.aip"] = "APC_Heavy",
    ["misns8b.aip"] = "Rocket_Heavy",
    ["misns8c.aip"] = "Tank_Heavy",
    ["misns8d.aip"] = "Bomber_Heavy",
    ["misns8e.aip"] = "Light_Force", -- Missing from original
    ["misns8f.aip"] = "Howitzer_Heavy",
    ["misns8g.aip"] = "Light_Force",

    -- Special/Training
    ["bowl.aip"] = "Balanced",   -- Missing from original
    ["demo01.aip"] = "Balanced", -- Missing from original
    ["inst01.aip"] = "Balanced", -- Missing from original
    ["tran03.aip"] = "Balanced", -- Missing from original
}

-- Maps a legacy .aip filename to an aiCore Lua strategy for a Lua-brain team.
-- This is NOT the engine's SetAIP and must never be exported as a global: the
-- native SetAIP assigns the engine AIP brain and has to stay reachable.
function aiCore.SetStrategyFromAip(aipFile, teamNum)
    teamNum = teamNum or 2 -- Default to team 2 (enemy)
    aipFile = aipFile or ""

    if not aiCore.ActiveTeams or not aiCore.ActiveTeams[teamNum] then
        if aiCore.Debug then
            print("SetStrategyFromAip: Team " .. teamNum .. " not initialized yet, deferring AIP: " .. aipFile)
        end
        return false
    end

    -- Look up strategy mapping (fallback to Balanced)
    local strategyName = aiCore.AIPMappings[aipFile] or "Balanced"

    -- Apply strategy to team
    local team = aiCore.ActiveTeams[teamNum]
    team.baseStrategy = strategyName
    team:SetStrategy(strategyName)

    if aiCore.Debug then
        print("SetStrategyFromAip: Team " .. teamNum .. " using '" .. strategyName .. "' (from " .. aipFile .. ")")
    end

    return true
end

----------------------------------------------------------------------------------
-- UTILITY FUNCTIONS
----------------------------------------------------------------------------------


-- Checks if a game object is currently managed by an AI team.
-- OPTIMIZATION: Uses a set-based lookup (O(1)) instead of searching multiple lists.
function aiCore.IsTracked(h, teamNum)
    local team = aiCore.ActiveTeams[teamNum]
    if not team then return false end

    -- Primary lookup using the high-performance trackedSet
    if team.trackedSet and team.trackedSet[h] then
        return true
    end

    -- Fallback for managers and build lists if they aren't in the set for some reason
    if team.recyclerMgr and team.recyclerMgr.handle == h then return true end
    if team.factoryMgr and team.factoryMgr.handle == h then return true end
    if team.constructorMgr and team.constructorMgr.handle == h then return true end

    return false
end

function aiCore.Bootstrap()
    if aiCore.Debug then print("aiCore: Bootstrapping world state...") end
    aiCore.ResetObjectCacheTracking()
    local count = 0
    local registered = 0

    for h in AllObjects() do
        count = count + 1
        aiCore.TrackWorldObject(h)
        local skip = false
        if IsCraft(h) then
            if IsIndependenceLocked(h) or aiCore.IsHumanCraft(h) then
                -- Independence-locked scripted craft and every human-piloted craft stay out of AI management.
                -- Not put on LockedUnits either: missions 2B, 4 and 5 lock their scripted enemies only for
                -- this scan, and watching them would hand all of them to the AI two seconds later. A script
                -- that wants a unit managed after it releases it calls aiCore.AddObject.
                skip = true
            else
                aiCore.ApplyDynamicMass(h)
            end
        end

        if not skip then
            local team = GetTeamNum(h)
            if aiCore.ActiveTeams[team] then
                if not aiCore.IsTracked(h, team) then
                    aiCore.AddObject(h)
                    registered = registered + 1
                end
            else
                aiCore.AddObject(h)
                registered = registered + 1
            end
        end
    end

    if aiCore.Debug then
        print("aiCore: Bootstrap complete. Processed " ..
            count .. " objects, registered " .. registered .. " new units.")
    end
    aiCore.RefreshObjectCache(true)
end

----------------------------------------------------------------------------------
-- UTILITY FUNCTIONS (RESTORED)
----------------------------------------------------------------------------------

function aiCore.RemoveDead(tbl)
    if not tbl then return end
    for i = #tbl, 1, -1 do
        if not IsAlive(tbl[i]) then
            table.remove(tbl, i)
        end
    end
end

function aiCore.Lift(h, height)
    if not IsValid(h) then return end
    local pos = GetPosition(h)
    pos.y = pos.y + height
    SetPosition(h, pos)
end

function aiCore.GuessPilotOdf(barracksHandle)
    local teamNum = GetTeamNum(barracksHandle)
    local team = aiCore.ActiveTeams[teamNum]
    if team and team.faction and aiCore.Units[team.faction] then
        return aiCore.Units[team.faction].pilot
    end

    -- Fallback: Prefix guessing
    local fac = GetOdf(barracksHandle)
    local prefix = string.sub(fac, 1, 1)
    local guessed = prefix .. "spilo"
    if OpenODF(guessed) then
        return guessed
    end
    return "aspilo"
end

-- Vector Helpers
function aiCore.GetFlankPosition(target, dist, angleDeg)
    if not target or not IsValid(target) then return nil end
    local tPos = GetPosition(target)
    local rad = math.rad(angleDeg)
    return SetVector(tPos.x + math.cos(rad) * dist, tPos.y, tPos.z + math.sin(rad) * dist)
end

-- CLASSES
----------------------------------------------------------------------------------

-- Constants for magic numbers
aiCore.Constants = {
    CONSTRUCTOR_IDLE_DISTANCE = 100,   -- Distance to recycler before returning when idle
    CONSTRUCTOR_TRAVEL_THRESHOLD = 60, -- Distance before traveling to build site
    BUILDING_DETECTION_RANGE = 60,     -- Range to check for existing buildings (completion == adoption radius)
    BUILD_THREAT_RADIUS = 150,         -- Defer a build job whose site has an enemy this close
    BUILD_REMOTE_DISTANCE = 350,       -- Sites farther than this from the base wait for nearer base plans
    BASE_MOVED_DISTANCE = 100.0,       -- Minefields and turret posts are planned again when the Recycler deploys this far off
    BASE_EMERGENCY_RADIUS = 250.0,     -- Player rules: enemy fighters this close to the Recycler
    BASE_EMERGENCY_MAX = 3,            -- ...are answered with new units before anything else, up to this many
    ARMY_HOLD_LIMIT = 480.0,           -- Player rules: longest wait of other spending for the first squad
    SILO_SCAVENGER_CALL = 300.0,       -- Player rules: scavengers set out when the rig is this near a new silo
    SCRAP_SIGHT = 200.0,               -- Player rules: own craft notice wreckage this close
    SILO_TURRET_DISTANCE = 250.0,      -- Player rules: a silo this far from the Recycler gets a turret
    SIGHT_RANGE = 200.0,               -- Player rules: how far a unit without a radar range sees
    SIGHT_MEMORY = 20.0,               -- Player rules: s an enemy craft is remembered once out of sight
    SILO_REGION = 450.0,               -- Player rules: one silo serves the fields within this distance
    ARMY_PER_EXTRA = 4,                -- Player rules: combat units needed for each turret after the first, APC, ...
    ARMY_BUILDING_PAUSE = 180.0,       -- Player rules: longest wait of the next base building for the army
    RECYCLE_FACTORY_PILOTS = 1,        -- Player rules: recycle the Factory for new pilots at this many left
    RECYCLE_FACTORY_PAUSE = 180.0,     -- Shortest time between two of these
    RECYCLE_FACTORY_TIMEOUT = 60.0,    -- Give up when the Factory is still there after this long
    UNAFFORDABLE_RESERVE_DELAY = 20.0, -- Seconds a head unit job may be unaffordable before its scrap is reserved
    PRODUCER_ORDER_STALL = 5.0,        -- Seconds a unit Build order may leave its producer idle before it is retried (buildings: 20)
    CAMERA_LIMIT = 3,                  -- Live spy cameras per team (aiSpecial navLimit)
    SQUAD_IDLE_DISBAND = 20.0,         -- Seconds a squad may sit with nothing to fight before it rejoins the pool
    SQUAD_STUCK_RANGE = 600.0,         -- Leader this far from its target ...
    SQUAD_STUCK_MOVE = 40.0,           -- ... that has not covered this distance ...
    SQUAD_STUCK_SECONDS = 60.0,        -- ... for this long: no way there, disband
    REBUILD_COOLDOWN = 25.0,           -- Seconds before a destroyed planned building is queued again
    CONSTRUCTOR_BUILD_GRACE = 5.0,     -- Seconds a fresh BuildAt may sit as BUILD-but-not-busy
    CONSTRUCTOR_STUCK_SECONDS = 20.0,  -- Travelling without closing this much distance fails the job
    CONSTRUCTOR_NO_ROUTE_SECONDS = 10.0, -- Same, while the engine keeps dropping the drive order
    NO_ROUTE_MOVE_DISTANCE = 160.0,    -- Site this near to where the route ended: move the plan there
    CONSTRUCTOR_STUCK_DISTANCE = 5.0,
    CONSTRUCTOR_MOVE_DISTANCE = 30.0,  -- Still driving: a road may lead away from the site for a while
    MAX_FIELD_SCAVENGERS = 5,
    EARLY_SILO_DISTANCE = 1000.0,
    FACTORY_FIRST_MAX = 240.0,
    CONSTRUCTOR_DEPLOY_SECONDS = 45.0, -- A paid BuildAt that has not deployed by then is stuck
    CONSTRUCTOR_WAIT_DISTANCE = 45.0,  -- Wait for scrap this far from the site, outside its footprint
    CONSTRUCTOR_COMPLETION_INTERVAL = 0.5, -- Throttle for the job-completion scan
    BUILDING_SPACING = 50,             -- Spacing between buildings
    STRATEGY_ROTATION_INTERVAL = 120,  -- Seconds between strategy re-evaluations (not forced changes)
    STRATEGY_MIN_DWELL = 360,          -- A plan holds at least this long unless a confirmed counter is needed
    STRATEGY_MODE_MIN_DWELL = 90,      -- A tactical mode (not defend) may replace a plan only after this long
    SHADOW_QUEUE_STALE_SECONDS = 240.0, -- Unit shadow-queue entries older than this (and unbacked) are dropped
    PILOT_RESOURCE_INTERVAL = 20,      -- Seconds between pilot checks
    RESCUE_CHECK_INTERVAL = 10         -- Seconds between rescue checks
}

function aiCore.GetDifficultyLevel()
    local d = (exu and exu.GetDifficulty and tonumber(exu.GetDifficulty())) or 2
    if d < 0 then d = 0 end
    if d > 4 then d = 4 end
    return d
end

function aiCore.GetRetaliationCooldown()
    local d = aiCore.GetDifficultyLevel()
    if d <= 0 then return 2.2 end
    if d == 1 then return 1.8 end
    if d == 2 then return 1.5 end
    if d == 3 then return 1.2 end
    return 1.0
end

-- Percent chance an AI unit drops a decoy when it tries to (rolled in TryDeployDecoy).
function aiCore.GetDecoyChance()
    local d = aiCore.GetDifficultyLevel()
    if d <= 0 then return 10 end
    if d == 1 then return 20 end
    if d == 2 then return 35 end
    if d == 3 then return 50 end
    return 65
end

function aiCore.GetOrbitalReinforceChance()
    local d = aiCore.GetDifficultyLevel()
    if d <= 0 then return 15 end
    if d == 1 then return 22 end
    if d == 2 then return 30 end
    if d == 3 then return 38 end
    return 45
end

function aiCore.GetPlayerRushFormationChance()
    local d = aiCore.GetDifficultyLevel()
    if d == 3 then return 14 end -- Hard
    if d >= 4 then return 24 end -- Very Hard+
    return 0
end

function aiCore.IsIdleRetaliationCommand(cmd)
    return cmd == AiCommand.NONE or cmd == AiCommand.STOP
end

function aiCore.CanRetaliateToAttacker(unit, teamNum, cmd, currentTarget, attacker)
    if not IsValid(attacker) or not IsAlive(attacker) then return false end
    if attacker == currentTarget then return false end
    if IsAlly(unit, attacker) then return false end
    if aiCore.IsHumanTeam(teamNum) and not aiCore.IsIdleRetaliationCommand(cmd) then
        return false
    end
    return true
end

function aiCore.UpdatePlayerRushAggression()
    local chance = aiCore.GetPlayerRushFormationChance()
    if chance <= 0 then return end

    local now = GetTime()
    aiCore.PlayerRushState = aiCore.PlayerRushState or {
        nextCheck = 0.0,
        cleanupTime = 0.0,
        shooterCooldown = {}
    }

    local state = aiCore.PlayerRushState
    -- Cleanup runs before the early returns below so entries expire even when no one shoots.
    if now >= (state.cleanupTime or 0.0) then
        state.cleanupTime = now + 30.0
        for h, t in pairs(state.shooterCooldown) do
            if (not IsValid(h)) or now > (t + 30.0) then
                state.shooterCooldown[h] = nil
            end
        end
    end

    if now < (state.nextCheck or 0.0) then return end
    state.nextCheck = now + 0.25

    local player, shooter = nil, nil
    for _, candidate in ipairs(aiCore.GetHumanPlayers()) do
        if IsAlive(candidate) then
            local s = GetWhoShotMe(candidate)
            if IsValid(s) and IsAlive(s) and IsCraft(s) then
                local pt, st = GetTeamNum(candidate), GetTeamNum(s)
                if st ~= pt and not IsTeamAllied(st, pt) and GetDistance(candidate, s) <= 900 then
                    player, shooter = candidate, s
                    break
                end
            end
        end
    end
    if not player then return end

    local nextAllowed = state.shooterCooldown[shooter] or 0.0
    if now < nextAllowed then return end

    local didRush = false
    if math.random(100) <= chance then
        didRush = aiCore.TrySetCommand(shooter, AiCommand.FORMATION, GetCommandableAttackPriority(), player, nil, nil, nil,
            { minInterval = 0.6, overrideProtected = true })
    end

    if didRush then
        state.shooterCooldown[shooter] = now + 8.0
        if aiCore.Debug then
            print("Aggro Rush: " .. utility.CleanString(GetOdf(shooter)) .. " formation-rushing player.")
        end
    else
        state.shooterCooldown[shooter] = now + 2.5
    end
end

-- Enemy of at least one human player's team (co-op aware).
function aiCore.IsEnemyOfPlayerTeam(teamNum)
    local players = aiCore.GetHumanPlayers()
    if #players == 0 then
        return teamNum ~= 1
    end
    for _, player in ipairs(players) do
        local playerTeam = GetTeamNum(player)
        if teamNum ~= playerTeam and not IsTeamAllied(teamNum, playerTeam) then
            return true
        end
    end
    return false
end

-- Recycler of a human player's team: the one nearest `ref` when given, else the first player.
function aiCore.GetPlayerRecyclerHandle(ref)
    local player = nil
    if ref ~= nil and IsValid(ref) then
        player = aiCore.GetNearestHumanPlayer(ref)
    end
    player = player or aiCore.GetHumanPlayers()[1]
    if not IsValid(player) then return nil end
    return GetRecyclerHandle(GetTeamNum(player))
end

function aiCore.IsGeyserObject(h)
    if not IsValid(h) then return false end
    local cls = string.lower(utility.CleanString(GetClassLabel(h)))
    if cls ~= "" and string.find(cls, "geyser") then return true end
    local label = string.lower(utility.CleanString(GetLabel(h)))
    if label ~= "" and string.find(label, "geyser") then return true end
    local odf = string.lower(utility.CleanString(GetOdf(h)))
    if odf ~= "" and string.find(odf, "geyser") then return true end
    return false
end

function aiCore.IsGeyserOpen(geyser)
    if not IsValid(geyser) then return false end
    local radius = 11.0
    for obj in ObjectsInRange(radius, geyser) do
        if IsValid(obj) and IsAlive(obj) and obj ~= geyser then
            -- A geyser is blocked if any building or deployed craft is on top of it.
            if IsBuilding(obj) or (IsCraft(obj) and IsDeployed(obj)) then
                -- Double check it's not a small pickup or scrap
                local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
                if cls ~= utility.ClassLabel.SCRAP and cls ~= utility.ClassLabel.POWERUP_GENERIC then
                    return false
                end
            end
        end
    end
    return true
end

-- Finds the nearest geyser that is not currently blocked by a building or deployed craft.
-- OPTIMIZATION: Uses a cached list of geysers to avoid full world object scans.
function aiCore.FindClosestOpenGeyser(reference)
    if not IsValid(reference) then return nil end
    local best = nil
    local bestDist = 999999.0

    -- Use cached geysers instead of scanning all objects
    for _, obj in ipairs(aiCore.GetCachedGeyserObjects()) do
        if IsValid(obj) and aiCore.IsGeyserOpen(obj) then
            local d = DistanceBetweenRefs(reference, obj)
            if d < bestDist then
                best = obj
                bestDist = d
            end
        end
    end

    return best, bestDist
end

function aiCore.GetSniperRoleChancePercent(teamObj)
    local base = math.floor(((teamObj and teamObj.Config and teamObj.Config.pilotZeal) or 0.4) * 100)
    if aiCore.IsEnemyOfPlayerTeam(teamObj and teamObj.teamNum or -1) then
        base = base + (aiCore.GetDifficultyLevel() * 12)
    end
    if base < 5 then base = 5 end
    if base > 95 then base = 95 end
    return base
end

function aiCore.GetSniperAttackChancePercent(teamObj)
    local base = math.floor((teamObj and teamObj.Config and teamObj.Config.sniperTraining) or 75)
    if aiCore.IsEnemyOfPlayerTeam(teamObj and teamObj.teamNum or -1) then
        base = base + (aiCore.GetDifficultyLevel() * 6)
    end
    if base < 10 then base = 10 end
    if base > 98 then base = 98 end
    return base
end

-- Generic Build Queue Item
---@class aiCore.BuildItem
---@field odf string
---@field priority number
---@field path any
aiCore.BuildItem = {
    odf = "",
    priority = 0,
    path = nil -- for constructor builds
}
aiCore.BuildItem.__index = aiCore.BuildItem

-- Factory Manager (Handles Factory & Recycler Unit Production)
---@class aiCore.FactoryManager
---@field team number
---@field handle any
---@field queue aiCore.BuildItem[]
---@field isRecycler boolean
---@field teamObj aiCore.Team
---@field pulseTimer number
---@field pulsePeriod number
---@field lastDeployCommandTime number
aiCore.FactoryManager = {
    handle = nil,
    team = 0,
    queue = {},
    pulseTimer = 0.0,
    pulsePeriod = 3.0,
    isRecycler = false
}
aiCore.FactoryManager.__index = aiCore.FactoryManager

function aiCore.FactoryManager:new(team, isRecycler)
    local fm = setmetatable({}, self)
    fm.team = team
    -- We need a reference to the team object to check config, but it might not be fully initialized yet.
    -- We will bind it later or look it up.
    -- fm.teamObj will be assigned in aiCore.Team:new
    fm.isRecycler = isRecycler
    fm.queue = {}
    fm.lastDeployCommandTime = 0
    return fm
end

function aiCore.FactoryManager:update()
    if not IsValid(self.handle) then
        if self.isRecycler then
            self.handle = GetRecyclerHandle(self.team)
        else
            self.handle = GetFactoryHandle(self.team)
        end
        return
    end

    -- Deployment is still managed here if needed
    if self.teamObj and self.teamObj.Config and not self.teamObj.Config.manageFactories then return end

    if self.teamObj and self.teamObj.factoryRecycling
        and self.teamObj.factoryRecycling.handle == self.handle then return end

    if not IsDeployed(self.handle) then
        local currentTime = GetTime()
        if self.teamObj and self.teamObj.ShouldDeferProducerDeploy and self.teamObj:ShouldDeferProducerDeploy(self.handle, currentTime) then
            return
        end

        local cmd = GetCurrentCommand(self.handle)
        local allowRelocation = not (self.teamObj and self.teamObj.Config and self.teamObj.Config.allowProducerRelocation == false)
        local deployCommand = allowRelocation and AiCommand.GO_TO_GEYSER or AiCommand.DEPLOY
        -- Only issue Deploy command if not already deploying or undeploying
        -- AND not moving/defending (to prevent loops if unit is scripted to move while undeployed)
        if cmd ~= AiCommand.DEPLOY and cmd ~= AiCommand.UNDEPLOY and
            cmd ~= AiCommand.GO and cmd ~= AiCommand.GO_TO_GEYSER and
            cmd ~= AiCommand.DEFEND and cmd ~= AiCommand.FOLLOW then
            if currentTime >= (self.lastDeployCommandTime or 0) + 10 then
                if aiCore.TrySetCommand(self.handle, deployCommand, GetUncommandablePriority(), nil, nil, nil, nil,
                        { minInterval = 1.0, overrideProtected = true }) then
                    if self.teamObj and self.teamObj.MarkProducerDeployGrace then
                        self.teamObj:MarkProducerDeployGrace(self.handle, currentTime, deployCommand)
                    end
                    self.lastDeployCommandTime = currentTime
                end
            end
        end
        return -- Wait for deployment
    end

    -- Building is now handled by integrated producer via jobs queued in CheckBuildList
end

function aiCore.FactoryManager:addUnit(odf, priority)
    priority = priority or 999999
    local producerType = self.isRecycler and "recycler" or "factory"
    local account = "offense"
    local category = nil
    if self.teamObj and self.teamObj.GetBuildAccountForUnit then
        account = self.teamObj:GetBuildAccountForUnit(nil, odf, producerType)
    end
    if self.teamObj and self.teamObj.CanQueueUnitByRules then
        local allowed = self.teamObj:CanQueueUnitByRules(category, odf)
        if not allowed then
            return
        end
    end

    local now = GetTime()
    for index = #self.queue, 1, -1 do
        local item = self.queue[index]
        if item.odf == odf and item.priority == priority then
            -- A shadow entry whose unit never appeared would block this slot forever:
            -- drop it once it is stale and no producer job/order still backs it.
            local stale = (now - (item.queuedAt or now)) > aiCore.Constants.SHADOW_QUEUE_STALE_SECONDS
            if stale and not producer.HasPendingJobFor(self.team, odf, priority) then
                table.remove(self.queue, index)
            else
                return
            end
        end
    end

    table.insert(self.queue, { odf = odf, priority = priority, account = account, category = category,
        queuedAt = now })
    table.sort(self.queue, function(a, b)
        local ap = a.priority or 999999
        local bp = b.priority or 999999
        if self.teamObj and self.teamObj.GetEffectiveBuildPriority then
            ap = self.teamObj:GetEffectiveBuildPriority(a.account, ap, a)
            bp = self.teamObj:GetEffectiveBuildPriority(b.account, bp, b)
        end
        if ap == bp then return (a.priority or 999999) < (b.priority or 999999) end
        return ap < bp
    end)

    local existingQueue = producer.Queue[self.team]
    if existingQueue then
        for _, job in ipairs(existingQueue) do
            if job.odf == odf and job.data and job.data.priority == priority and job.data.producer == producerType then
                return
            end
        end
    end

    producer.QueueJob(odf, self.team, nil, nil, {
        source = "FactoryManager:addUnit",
        priority = priority,
        type = "unit",
        producer = producerType,
        account = account,
        category = category
    })
end

-- Constructor Manager
---@class aiCore.ConstructorManager
---@field team number
---@field handle any
---@field queue aiCore.BuildItem[]
---@field sentToRecycler boolean
---@field teamObj aiCore.Team
---@field pulseTimer number
---@field pulsePeriod number
---@field activeJob aiCore.BuildItem|nil
---@field jobState string|nil
aiCore.ConstructorManager = {
    handle = nil,
    team = 0,
    queue = {},
    pulseTimer = 0.0,
    pulsePeriod = 8.0,
    sentToRecycler = false,
    activeJob = nil,
    jobState = nil -- "moving" or "building"
}
aiCore.ConstructorManager.__index = aiCore.ConstructorManager

function aiCore.ConstructorManager:new(team)
    local cm = setmetatable({}, self)
    cm.team = team
    -- cm.teamObj will be assigned in aiCore.Team:new
    cm.queue = {}
    return cm
end

-- A job is deferred (not failed) while its site is dangerous or a nearer base plan should go first.
function aiCore.ConstructorManager:ShouldDeferJob(job, now)
    if job.deferUntil and now < job.deferUntil then return true end
    local team = self.teamObj
    if not team or not team.GetBuildJobDeferReason then return false end
    local reason = team:GetBuildJobDeferReason(job)
    if reason then
        job.deferUntil = now + 2.0
        job.blockedReason = reason
        return true
    end
    return false
end

function aiCore.ConstructorManager:RequeueActiveJob(reason)
    local job = self.activeJob
    if not job then return end
    local delay = (self.teamObj and self.teamObj.Config.buildingPlacementRetryDelay) or 4.0
    job.retryAt = GetTime() + math.max(1.0, delay)
    job.blockedReason = reason
    local alreadyQueued = false
    for _, queued in ipairs(self.queue) do
        if queued == job or (queued.priority == job.priority and queued.odf == job.odf) then
            alreadyQueued = true
            queued.retryAt = math.max(queued.retryAt or 0, job.retryAt)
            queued.blockedReason = reason
            break
        end
    end
    if not alreadyQueued then table.insert(self.queue, job) end
    self.activeJob = nil
    self.jobState = nil
    self.sentToRecycler = false
    if aiCore.Debug then
        print("aiCore: constructor deferred " .. tostring(job.odf) .. " (" .. tostring(reason) .. ")")
    end
end

-- Give up on (or retry) a job that timed out or was rejected too often. Fewer than
-- constructorJobMaxFailures failures re-queue it with the normal retry delay (so other queued
-- jobs can run); the final failure drops the job and parks its plan for a cool-down.
function aiCore.ConstructorManager:FailActiveJob(reason)
    local job = self.activeJob
    if not job then return end
    local cfg = (self.teamObj and self.teamObj.Config) or aiCore.EmptyList
    job.failures = (job.failures or 0) + 1
    if reason == "constructor_stuck" then self.resendTravel = true end
    job.buildAttempts = 0
    job.progressAt = nil
    job.undeployedSince = nil
    job.bestSiteDist, job.bestSiteDistAt = nil, nil
    job.placementValidUntil = nil
    if job.failures >= (cfg.constructorJobMaxFailures or 3) then
        local item = self.teamObj and self.teamObj.buildingList and self.teamObj.buildingList[job.priority]
        if item and item.odf == job.odf then
            item.blockedUntil = GetTime() + (cfg.constructorJobGiveUpCooldown or 120.0)
            -- The site itself is what failed: the next attempt must relocate instead of retrying it.
            item.siteBanned = true
        end
        self.activeJob = nil
        self.jobState = nil
        self.sentToRecycler = false
        print("aiCore: constructor gave up on " .. tostring(job.odf) .. " (" .. tostring(reason) .. ")")
    else
        self:RequeueActiveJob(reason)
    end
end

function aiCore.ConstructorManager:update()
    if not IsValid(self.handle) then
        if self.activeJob then self:RequeueActiveJob("constructor_unavailable") end
        self.handle = GetConstructorHandle(self.team)
        if IsValid(self.handle) then
            -- self.pulseTimer = self.pulsePeriod + math.random((0*self.pulsePeriod), self.pulsePeriod) + GetTime()
        end
        self.sentToRecycler = false
        return
    end

    if self.teamObj and self.teamObj.Config and not self.teamObj.Config.manageConstructor then return end

    -- Check if the active job has been completed
    local siteRadius = aiCore.Constants.BUILDING_DETECTION_RANGE
    -- The rig falls idle in the very update its building appears. Look at once then: the placement
    -- check further down would find the new building in the way and move the plan next to it.
    local justIdle = self.activeJob and self.activeJob.wasBusy and not IsBusy(self.handle)
    if self.activeJob and (justIdle or GetTime() >= (self.activeJob.completionCheckAt or 0.0)) then
        self.activeJob.wasBusy = nil
        self.activeJob.completionCheckAt = GetTime() + aiCore.Constants.CONSTRUCTOR_COMPLETION_INTERVAL
        local posVec = ResolveJobPosition(self.activeJob.path)
        local building_exists = false
        if posVec then -- Check if pos is valid
            for obj in ObjectsInRange(siteRadius, posVec) do
                if IsOdf(obj, self.activeJob.odf) and GetTeamNum(obj) == self.team
                    and not (self.teamObj and self.teamObj.IsObjectClaimedByOtherPlan
                        and self.teamObj:IsObjectClaimedByOtherPlan(obj, self.activeJob.priority, self.activeJob.odf, posVec)) then
                    building_exists = true
                    break
                end
            end
        end
        if building_exists then
            if aiCore.Debug then print("Constructor job " .. self.activeJob.odf .. " verified complete.") end
            local team = self.teamObj
            if team and team.Config and team.Config.humanRules
                and self.activeJob.odf == (aiCore.Units[team.faction] or aiCore.EmptyList).silo then
                -- Plan the next silo before the drive home, while the rig is still out there.
                team.scrapHotspotTimer = 0.0
                self.pickJobAt = GetTime() + 4.0
            end
            self.activeJob = nil
            self.jobState = nil
        end
    end

    -- If no active job, try to get one from the queue
    if not self.activeJob and #self.queue > 0 and GetTime() >= (self.pickJobAt or 0.0) then
        table.sort(self.queue, function(one, two)
            local ap = one.priority or 999999
            local bp = two.priority or 999999
            if self.teamObj and self.teamObj.GetEffectiveBuildPriority then
                ap = self.teamObj:GetEffectiveBuildPriority(one.account, ap, one)
                bp = self.teamObj:GetEffectiveBuildPriority(two.account, bp, two)
            end
            if ap == bp then
                return (one.priority or 999999) < (two.priority or 999999)
            end
            return ap < bp
        end)
        local now = GetTime()
        local field = self.teamObj and self.teamObj.PickFieldJob
            and self.teamObj:PickFieldJob(self.queue, self.handle, now)
        for index, queuedJob in ipairs(self.queue) do
            if index == (field or index) and (not queuedJob.retryAt or queuedJob.retryAt <= now)
                and not self:ShouldDeferJob(queuedJob, now) then
                self.activeJob = table.remove(self.queue, index)
                self.activeJob.retryAt = nil
                self.activeJob.deferUntil = nil
                self.activeJob.bestSiteDist, self.activeJob.bestSiteDistAt = nil, nil
                self.activeJob.placementValidUntil = nil
                self.activeJob.buildIssuedAt = nil
                self.activeJob.progressAt = now
                self.sentToRecycler = false
                if aiCore.Debug then print("Constructor starts job: " .. self.activeJob.odf) end
                break
            end
        end
    end

    -- Manage the active job
    if self.activeJob then
        local constructor = self.handle

        -- Timeout / retry cap: a job the engine keeps rejecting (wrong odf, blocked site) must
        -- not hold the constructor forever and starve everything queued behind it.
        do
            local job = self.activeJob
            local now = GetTime()
            local cfg = (self.teamObj and self.teamObj.Config) or aiCore.EmptyList
            job.progressAt = job.progressAt or now
            local jobPos = ResolveJobPosition(job.path)
            local siteDist = jobPos and GetDistance(constructor, jobPos) or nil
            local travelling = siteDist ~= nil and siteDist > aiCore.Constants.CONSTRUCTOR_TRAVEL_THRESHOLD
            -- Busy at the site means it is building. Busy while travelling proves nothing (a
            -- wedged unit stays "busy"), so travel is judged by the distance actually closed.
            if IsBusy(constructor) and not travelling then
                job.progressAt = now
                -- Paid for but never deployed: the engine's drive to the site has no time limit.
                if IsDeployed(constructor) or not job.buildIssuedAt then
                    job.undeployedSince = nil
                else
                    job.undeployedSince = job.undeployedSince or now
                    if now - job.undeployedSince > aiCore.Constants.CONSTRUCTOR_DEPLOY_SECONDS then
                        self:FailActiveJob("constructor_stuck")
                        return
                    end
                end
            end
            if travelling then
                if CanBuild(constructor) then
                    -- A detour closes no distance, but a rig that covers ground is not wedged. One
                    -- that drives in circles still runs into constructorJobTimeout.
                    if not job.bestSiteDist or not job.movedFrom
                        or GetDistance(constructor, job.movedFrom) > aiCore.Constants.CONSTRUCTOR_MOVE_DISTANCE then
                        job.movedFrom = GetPosition(constructor)
                        job.bestSiteDistAt = now
                    end
                    if not job.bestSiteDist
                        or siteDist < job.bestSiteDist - aiCore.Constants.CONSTRUCTOR_STUCK_DISTANCE then
                        job.bestSiteDist = siteDist
                        job.bestSiteDistAt = now
                        job.progressAt = now
                    elseif GetCurrentCommand(constructor) == AiCommand.NONE
                        and (now - (job.bestSiteDistAt or now)) > aiCore.Constants.CONSTRUCTOR_NO_ROUTE_SECONDS then
                        -- The engine drops the order once the rig stands as near as it can get:
                        -- the site has no route. Look for a spot around the rig instead.
                        local item = self.teamObj and self.teamObj.buildingList
                            and self.teamObj.buildingList[job.priority]
                        if item and item.odf == job.odf and siteDist <= aiCore.Constants.NO_ROUTE_MOVE_DISTANCE then
                            item.siteBanned = true
                            item.reachedPos = GetPosition(constructor)
                        end
                        self:FailActiveJob("no_route")
                        return
                    elseif (now - (job.bestSiteDistAt or now)) > aiCore.Constants.CONSTRUCTOR_STUCK_SECONDS then
                        self:FailActiveJob("constructor_stuck")
                        return
                    end
                end
            else
                job.bestSiteDist, job.bestSiteDistAt = nil, nil
            end
            if (job.buildAttempts or 0) >= (cfg.constructorJobMaxAttempts or 6)
                or (now - job.progressAt) > (cfg.constructorJobTimeout or 120.0) then
                self:FailActiveJob((job.buildAttempts or 0) >= (cfg.constructorJobMaxAttempts or 6)
                    and "build_rejected" or "build_timeout")
                return
            end
        end

        -- If constructor is busy OR cannot build (e.g. deploying), do nothing and let it finish.
        if not CanBuild(constructor) or IsBusy(constructor) then
            self.activeJob.wasBusy = true
            -- After a stuck job the rig can stay "busy" with that BUILD for the rest of the game.
            -- Stop cancels it and the engine refunds it in full; the next pass orders it again.
            if self.resendTravel and IsBusy(constructor) and not IsDeployed(constructor)
                and GetCurrentCommand(constructor) == AiCommand.BUILD then
                Stop(constructor, 0)
                self.resendTravel = nil -- one cancel per stuck job, never the next job's build
                print("aiCore: constructor of team " .. tostring(self.team) .. " was stuck on a build order, cancelled it")
            end
            return
        end

        -- If we are here, the constructor is IDLE and ABLE to take a command.
        local pos = self.activeJob.path
        local posVec = ResolveJobPosition(pos)
        local buildPos = pos
        if type(pos) == "string" then buildPos = posVec end

        if not posVec then
            self:RequeueActiveJob("invalid_path")
            return
        end


        if self.teamObj then
            local rulesOk, rulesReason = self.teamObj:CanIssueBuildingByRules(self.activeJob)
            if not rulesOk then
                self:RequeueActiveJob(rulesReason)
                return
            end

            -- Re-validate only once per retry interval (the scan is expensive and the
            -- constructor updates every frame); a relocation or failure resets the window.
            local nowTime = GetTime()
            local planned = self.teamObj.buildingList and self.teamObj.buildingList[self.activeJob.priority]
            if planned and planned.odf ~= self.activeJob.odf then planned = nil end
            local forceRelocate = planned and planned.siteBanned
            if forceRelocate or nowTime >= (self.activeJob.placementValidUntil or 0.0) then
                local placementOptions = {
                    ignorePriority = self.activeJob.priority,
                    ignoreObject = constructor,
                    includePlannedPower = false,
                    searchFrom = planned and planned.reachedPos or nil
                }
                local placementOk, placementReason = self.teamObj:ValidateBuildingPlacement(
                    self.activeJob.odf, buildPos, placementOptions)
                if ((not placementOk and placementReason ~= "power") or forceRelocate)
                    and self.teamObj.FindAlternateBuildingPlacement then
                    local relocated = self.teamObj:FindAlternateBuildingPlacement(
                        self.activeJob.odf, buildPos, placementOptions)
                    if planned then planned.siteBanned, planned.reachedPos = nil, nil end
                    if relocated then
                        self.activeJob.path = relocated
                        self.activeJob.placementValidUntil = nil
                        self.activeJob.bestSiteDist, self.activeJob.bestSiteDistAt = nil, nil
                        if planned then planned.path = relocated end
                        if aiCore.Debug then
                            local newPos = ResolveJobPosition(relocated) or posVec
                            print("aiCore: relocated " .. tostring(self.activeJob.odf)
                                .. " after placement check " .. tostring(placementReason)
                                .. string.format(" (%.0f,%.0f) -> (%.0f,%.0f)", posVec.x, posVec.z, newPos.x, newPos.z))
                        end
                        return
                    end
                end
                if not placementOk then
                    if placementReason == "power" then
                        self:RequeueActiveJob(placementReason) -- waiting for power is not a failure
                    else
                        self:FailActiveJob(placementReason)    -- counts toward the give-up limit
                    end
                    return
                end
                local retryDelay = (self.teamObj.Config and self.teamObj.Config.buildingPlacementRetryDelay) or 4.0
                self.activeJob.placementValidUntil = nowTime + math.max(1.0, retryDelay)
            end
        end

        local cmd = GetCurrentCommand(constructor)
        -- A BUILD we issued moments ago is still being taken up. An older one on an idle
        -- (not busy) constructor is stale: the engine leaves it behind after a build ends or
        -- is refused, and waiting on it would block every later job forever.
        if cmd == AiCommand.BUILD and self.activeJob.buildIssuedAt
            and GetTime() - self.activeJob.buildIssuedAt < aiCore.Constants.CONSTRUCTOR_BUILD_GRACE then
            return
        end
        local travelling = cmd == AiCommand.GO or cmd == AiCommand.GO_TO_GEYSER
        -- A GO still running may be for an abandoned or moved site: that rig would never turn
        -- around (it pushed against a cliff for the rest of the game), so order it again.
        if travelling then
            local last = aiCore.CommandState[constructor]
            local where = last and last.cmd == AiCommand.GO and last.where or nil
            if self.resendTravel
                or (where and (math.abs(where.x - posVec.x) > 1.0 or math.abs(where.z - posVec.z) > 1.0))
                or (last and last.cmd == AiCommand.GO and not where and IsValid(last.target)) then
                travelling = false
            end
        end

        if not travelling and GetDistance(constructor, posVec) > siteRadius then
            -- Move to site
            -- overrideProtected: a stale BUILD (protected) must not veto the move; we only get
            -- here when the constructor is not busy.
            if aiCore.TrySetCommand(constructor, AiCommand.GO, GetUncommandablePriority(), nil, posVec, nil, nil,
                { minInterval = 1.0, overrideProtected = true }) then
                self.resendTravel = nil
                if aiCore.Debug then print("Constructor GOTO " .. self.activeJob.odf .. " site.") end
            end
        elseif GetDistance(constructor, posVec) <= siteRadius then
            -- At site, try to build
            -- Pre-build checks
            local scrapCost = producer.GetOdfCosts(self.activeJob.odf)
            if GetScrap(self.team) >= scrapCost then
                -- Check for existing building
                local existingBuilding = nil
                for obj in ObjectsInRange(siteRadius, posVec) do
                    if IsOdf(obj, self.activeJob.odf) and GetTeamNum(obj) == self.team
                        and not (self.teamObj and self.teamObj.IsObjectClaimedByOtherPlan
                            and self.teamObj:IsObjectClaimedByOtherPlan(obj, self.activeJob.priority, self.activeJob.odf, posVec)) then
                        existingBuilding = obj
                        break
                    end
                end

                if existingBuilding then
                    if aiCore.Debug then print("Constructor job " .. self.activeJob.odf .. " cancelled (already exists).") end
                    -- Associate and remove from queue is complex, just aborting job is safer for aiCore
                    self.activeJob = nil
                    self.jobState = nil
                    return
                else
                    -- Only build if pulse timer conditions are met
                    if GetTime() <= self.pulseTimer then
                        -- Keep waiting
                    else
                        -- Issue BuildAt command
                        if aiCore.Debug then
                            print(string.format("Constructor issuing BuildAt for %s at (%.0f,%.0f), try %d, scrap %d, cost %d",
                                self.activeJob.odf, posVec.x, posVec.z, (self.activeJob.buildAttempts or 0) + 1,
                                GetScrap(self.team), scrapCost))
                        end
                        BuildAt(constructor, self.activeJob.odf, buildPos)
                        self.resendTravel = nil
                        self.activeJob.buildIssuedAt = GetTime()
                        self.activeJob.buildAttempts = (self.activeJob.buildAttempts or 0) + 1
                        if not self.activeJob.spendRecorded then
                            self.activeJob.spendRecorded = true -- once per job, not per retry
                            if self.teamObj and self.teamObj.RecordBuildAccountSpend then
                                self.teamObj:RecordBuildAccountSpend(self.activeJob.account, scrapCost)
                            end
                        end
                        self.pulseTimer = self.pulsePeriod + math.random((0 * self.pulsePeriod), self.pulsePeriod) +
                            GetTime()
                    end
                end
            else
                -- Waiting for scrap is not a stall: keep the job's timeout from running.
                self.activeJob.progressAt = GetTime()
                -- Waiting on the site itself makes the build start with backing out of its own
                -- footprint, where the rig can get lost.
                if travelling and GetDistance(constructor, posVec) <= aiCore.Constants.CONSTRUCTOR_WAIT_DISTANCE then
                    Stop(constructor, 0)
                end
            end
        end
    else
        -- No active job and queue is empty: idle at recycler
        local recycler = GetRecyclerHandle(self.team)
        if IsValid(recycler) and not self.sentToRecycler then
            if GetDistance(self.handle, recycler) > aiCore.Constants.CONSTRUCTOR_IDLE_DISTANCE then
                aiCore.TrySetCommand(self.handle, AiCommand.GO, GetUncommandablePriority(), recycler, nil, nil, nil,
                    { minInterval = 1.0 })
                self.sentToRecycler = true
            end
        end
    end
end

-- Squad Class (Formations & Flanking)
aiCore.Squad = {
    leader = nil,
    members = {},
    state = "idling", -- idling, moving_to_flank, attacking
    targetPos = nil,
    formation = "V",
    maxSize = 3,
    flankStartTime = 0.0,
    flankTimeout = 22.0,
    attackStyle = "independent", -- independent | formation_rush
    formationLead = nil,
    teamObj = nil,
    goalMode = nil,
    goalKey = nil,
    goalAnchor = nil,
    goalTarget = nil,
    goalPos = nil,
    goalRadius = 220.0,
    estimatedStrength = 0.0,
    currentTarget = nil
}
aiCore.Squad.__index = aiCore.Squad

function aiCore.Squad:new(leader)
    local s = setmetatable({}, self)
    s.leader = leader
    s.members = {}
    s.maxSize = 3 + math.random(0, 1)
    s.flankStartTime = 0.0
    s.flankTimeout = 22.0
    s.attackStyle = "independent"
    s.formationLead = nil
    s.teamObj = nil
    s.goalMode = nil
    s.goalKey = nil
    s.goalAnchor = nil
    s.goalTarget = nil
    s.goalPos = nil
    s.goalRadius = 220.0
    s.estimatedStrength = 0.0
    s.currentTarget = nil
    return s
end

function aiCore.Squad:SetAttackStyle(style)
    if style == "formation_rush" then
        self.attackStyle = "formation_rush"
    else
        self.attackStyle = "independent"
    end
    self.formationLead = nil
end

function aiCore.Squad:GetActiveUnits()
    local units = {}
    if IsValid(self.leader) then table.insert(units, self.leader) end
    for _, m in ipairs(self.members) do
        if IsValid(m) then table.insert(units, m) end
    end
    return units
end

function aiCore.Squad:ChooseFormationLead()
    local units = self:GetActiveUnits()
    if #units == 0 then return nil end
    return units[math.random(1, #units)]
end

function aiCore.Squad:IsAttackLaneCrowded(target)
    if not self.teamObj or not IsValid(self.leader) or not IsValid(target) then return false end

    local leaderPos = GetPosition(self.leader)
    local targetPos = GetPosition(target)
    local toTarget = targetPos - leaderPos
    local dist = Length(toTarget)
    if dist <= 1.0 then return false end

    local dir = Normalize(toTarget)
    local dotThreshold = self.teamObj.Config.tacticalFormationOcclusionDot or 0.92
    local crowdRadius = self.teamObj.Config.tacticalFormationOcclusionRadius or 35.0

    for _, ally in ipairs(self.teamObj.combatUnits or aiCore.EmptyList) do
        if IsValid(ally) and ally ~= self.leader and GetTeamNum(ally) == self.teamObj.teamNum then
            local allyPos = GetPosition(ally)
            local toAlly = allyPos - leaderPos
            local allyDist = Length(toAlly)
            if allyDist > 10.0 and allyDist < dist then
                local dirDot = DotProduct(dir, Normalize(toAlly))
                local lateral = Length(toAlly - (dir * allyDist))
                if dirDot >= dotThreshold and lateral <= crowdRadius then
                    return true
                end
            end
        end
    end

    return false
end

function aiCore.Squad:IssueAttackOrders(target)
    if not IsValid(target) then return end
    self.currentTarget = target
    -- Player rules or squadMarch: aiMarch moves the squad, in follow and round the flank.
    if aiCore.SquadMarch and self.teamObj and aiCore.SquadMarch(self, self.teamObj, target) then return end

    if self.attackStyle == "formation_rush" or (IsCraft(target) and self:IsAttackLaneCrowded(target)) then
        if not IsValid(self.formationLead) then
            self.formationLead = self:ChooseFormationLead()
        end
        local lead = self.formationLead
        if not IsValid(lead) then return end

        aiCore.TryAttack(lead, target, GetCommandableAttackPriority(), { minInterval = 0.65, overrideProtected = true })
        for _, unit in ipairs(self:GetActiveUnits()) do
            if unit ~= lead then
                aiCore.TrySetCommand(unit, AiCommand.FORMATION, GetCommandableAttackPriority(), lead, nil, nil, nil,
                    { minInterval = 0.65, overrideProtected = true })
            end
        end
        return
    end

    aiCore.TryAttack(self.leader, target, GetCommandableAttackPriority(), { minInterval = 0.7 })
    for _, m in ipairs(self.members) do
        if IsValid(m) then
            aiCore.TryAttack(m, target, GetCommandableAttackPriority(), { minInterval = 0.7 })
        end
    end
end

function aiCore.Squad:AddMember(h)
    table.insert(self.members, h)
    -- Order follow
    if IsValid(self.leader) then
        aiCore.TrySetCommand(h, AiCommand.FOLLOW, GetUncommandablePriority(), self.leader, nil, nil, nil,
            { minInterval = 0.8 })
    end
end

function aiCore.Squad:SetStrategicGoal(goal, teamObj)
    self.teamObj = teamObj
    self.goalMode = goal and goal.mode or nil
    self.goalKey = goal and goal.key or nil
    self.goalAnchor = goal and goal.anchor or nil
    self.goalTarget = goal and goal.target or nil
    self.goalPos = goal and goal.position or nil
    self.goalRadius = goal and goal.radius or 220.0
    self.currentTarget = nil
end

function aiCore.Squad:ResolveStrategicTarget()
    -- Fog of war: a target nobody has seen for a while is lost, not followed.
    local team = self.teamObj
    if team and team.Config.humanRules then
        if self.currentTarget and not team:Knows(self.currentTarget) then self.currentTarget = nil end
        if self.goalTarget and not team:Knows(self.goalTarget) then self.goalTarget = nil end
    end
    if IsValid(self.currentTarget) and IsAlive(self.currentTarget) and self.teamObj then
        local retain = self.teamObj:GetEconomicTargetValue(self.currentTarget, self.goalPos or ResolveReferencePosition(self.goalAnchor))
        if retain > 0.0 then
            return self.currentTarget
        end
    end
    if IsValid(self.goalTarget) and IsAlive(self.goalTarget) then
        return self.goalTarget
    end
    if self.teamObj and self.teamObj.ResolveStrategicGoalTarget then
        -- Only around the goal: a new target across the map would keep the squad out for good.
        self.goalTarget = self.teamObj:ResolveStrategicGoalTarget(self, (self.goalRadius or 220.0) * 2.0)
        if IsValid(self.goalTarget) then
            self.currentTarget = self.goalTarget
            return self.goalTarget
        end
    end
    return nil
end

function aiCore.Squad:IssueDefendOrders()
    local anchor = self.goalAnchor
    local defendPos = ResolveReferencePosition(anchor) or self.goalPos

    if IsValid(anchor) then
        aiCore.TrySetCommand(self.leader, AiCommand.DEFEND, GetCommandableAttackPriority(), anchor, nil, nil, nil,
            { minInterval = 0.8 })
        for _, m in ipairs(self.members) do
            if IsValid(m) then
                aiCore.TrySetCommand(m, AiCommand.DEFEND, GetCommandableAttackPriority(), anchor, nil, nil, nil,
                    { minInterval = 0.8 })
            end
        end
        return
    end

    if defendPos then
        aiCore.TrySetCommand(self.leader, AiCommand.GO, GetUncommandablePriority(), nil, defendPos, nil, nil,
            { minInterval = 0.8 })
        for _, m in ipairs(self.members) do
            if IsValid(m) then
                aiCore.TrySetCommand(m, AiCommand.GO, GetUncommandablePriority(), nil, defendPos, nil, nil,
                    { minInterval = 0.8 })
            end
        end
    end
end

-- IsBusy is for producers: a tank that drives or fights is not "busy", so squads broke up 20 s
-- into every attack.
local function LeaderHasNoOrder(leader)
    local cmd = GetCurrentCommand(leader)
    return cmd == AiCommand.NONE or cmd == AiCommand.STOP
end

-- Members still on the FOLLOW from joining (it throttles the attack order given right after it), or
-- without an order, stayed behind while the leader attacked alone.
function aiCore.Squad:HasStragglers()
    for _, m in ipairs(self.members) do
        if IsValid(m) and IsAlive(m) then
            local cmd = GetCurrentCommand(m)
            if cmd == AiCommand.NONE or cmd == AiCommand.STOP or cmd == AiCommand.FOLLOW then return true end
            -- Beside a native AIP: a member that was in repair when the squad left has the AIP's order.
            local last = self.teamObj and self.teamObj.Config.nativePlan and aiCore.CommandState[m]
            if last and last.cmd ~= cmd and not IsProtectedCommand(cmd) then return true end
        end
    end
    return false
end

-- True when the leader has an order but has not come any closer from afar for a long time.
function aiCore.Squad:IsLeaderStuck(target)
    local now = GetTime()
    if GetDistance(self.leader, target) < aiCore.Constants.SQUAD_STUCK_RANGE or not self.stuckFrom
        or GetDistance(self.leader, self.stuckFrom) > aiCore.Constants.SQUAD_STUCK_MOVE then
        self.stuckFrom, self.stuckSince = GetPosition(self.leader), now
        return false
    end
    return now - self.stuckSince >= aiCore.Constants.SQUAD_STUCK_SECONDS
end

-- The nearest enemy, if the team knows of it (fog of war).
function aiCore.Squad:KnownNearestEnemy()
    local enemy = GetNearestEnemy(self.leader)
    local team = aiCore.ActiveTeams and aiCore.ActiveTeams[GetTeamNum(self.leader)]
    if team and IsValid(enemy) and not team:Knows(enemy) then return nil end
    return enemy
end

function aiCore.Squad:Update()
    if not IsValid(self.leader) then
        -- Promote new leader if possible
        if #self.members > 0 then
            local oldLeader = self.leader
            self.leader = table.remove(self.members, 1)
            if oldLeader and self.formationLead == oldLeader then
                self.formationLead = nil
            end
            -- Re-order followers
            for _, m in ipairs(self.members) do
                if IsValid(m) then
                    aiCore.TrySetCommand(m, AiCommand.FOLLOW, GetUncommandablePriority(), self.leader, nil, nil, nil,
                        { minInterval = 0.8 })
                end
            end
        else
            return false -- Dead squad
        end
    end

    -- State Machine
    if self.state == "moving_to_flank" then
        if self.targetPos then
            if self.flankStartTime == 0.0 then self.flankStartTime = GetTime() end

            local allArrived = IsValid(self.leader) and GetDistance(self.leader, self.targetPos) < 120
            for _, m in ipairs(self.members) do
                if IsValid(m) and GetDistance(m, self.targetPos) >= 120 then
                    allArrived = false
                    break
                end
            end
            local timedOut = (GetTime() - self.flankStartTime) >= self.flankTimeout

            if allArrived or timedOut then
                self.state = "attacking"
                local enemy = self:ResolveStrategicTarget()
                if not IsValid(enemy) then
                    enemy = self:KnownNearestEnemy()
                end
                if IsValid(enemy) then
                    self:IssueAttackOrders(enemy)
                end
            else
                -- Keep squad co-located at flank rally point.
                if IsValid(self.leader) and not string.match(aiCore.NilToString(AiCommand[GetCurrentCommand(self.leader)]), "GO") then
                    aiCore.TrySetCommand(self.leader, AiCommand.GO, GetUncommandablePriority(), nil, self.targetPos, nil,
                        nil, { minInterval = 0.8 })
                end
                for _, m in ipairs(self.members) do
                    if IsValid(m) and not string.match(aiCore.NilToString(AiCommand[GetCurrentCommand(m)]), "GO") then
                        aiCore.TrySetCommand(m, AiCommand.GO, GetUncommandablePriority(), nil, self.targetPos, nil, nil,
                            { minInterval = 0.8 })
                    end
                end
            end
        else
            -- Failed flank point generation: fall back to immediate attack.
            self.state = "attacking"
        end
    elseif self.state == "attacking" then
        local enemy = self:ResolveStrategicTarget()
        if IsValid(enemy) and (LeaderHasNoOrder(self.leader) or GetCurrentWho(self.leader) ~= enemy
                or self:HasStragglers()) then
            self:IssueAttackOrders(enemy)
        elseif self.goalMode == "defend" and LeaderHasNoOrder(self.leader) then
            self:IssueDefendOrders()
        end

        if not IsValid(enemy) or LeaderHasNoOrder(self.leader) then
            if not IsValid(enemy) and self.goalMode ~= "defend" then
                -- Attack squads may pick up a nearby enemy around their goal, not one across the map.
                local near = self:KnownNearestEnemy()
                local center = self.goalPos or ResolveReferencePosition(self.goalAnchor)
                local reach = (self.goalRadius or 220.0) * 2.0
                if IsValid(near) and (not center or GetDistance(near, center) <= reach) then
                    enemy = near
                end
            end
            if IsValid(enemy) then
                self:IssueAttackOrders(enemy)
            elseif self.goalMode == "defend" then
                self:IssueDefendOrders()
            end
        end
    end

    -- Disband: a lone survivor is no squad, and a squad with nothing to fight near its goal
    -- for a while is done. UpdateSquads returns the living units to the pool.
    if self.state == "attacking" then
        local living = 0
        for _, m in ipairs(self.members) do if IsValid(m) and IsAlive(m) then living = living + 1 end end
        if living > 0 then self.hadMembers = true end
        if living == 0 and self.hadMembers then return "disband" end
        local target = self:ResolveStrategicTarget()
        if IsValid(target) and self:IsLeaderStuck(target) then return "disband" end
        if IsValid(target) and not LeaderHasNoOrder(self.leader) then
            self.idleSince = nil
        else
            self.idleSince = self.idleSince or GetTime()
            if GetTime() - self.idleSince >= aiCore.Constants.SQUAD_IDLE_DISBAND then return "disband" end
        end
    end
    return true
end

----------------------------------------------------------------------------------
-- WINGMAN MANAGER (from autorepair.lua)
-- Auto-repair and rearm system for wingmen
----------------------------------------------------------------------------------

aiCore.WingmanManager = {}
aiCore.WingmanManager.__index = aiCore.WingmanManager

function aiCore.WingmanManager.new(teamNum)
    local self = setmetatable({}, aiCore.WingmanManager)
    self.teamNum = teamNum
    self.wingmen = {} -- Track wingmen with their state

    -- Depot/Pod tables (shared across team)
    self.repairDepots = {}
    self.supplyDepots = {}
    self.repairPods = {}
    self.ammoPods = {}

    -- Config (based on autorepair.lua)
    self.checkPeriod = 0.25
    self.updateTimer = 0.0
    self.podChance = 1.0
    self.podSearchRadius = 275.0
    self.depotSearchRadius = 650.0
    self.followThreshold = 110
    self.enemySearchRadius = 200
    self.commandDelay = 10
    self.followVelocity = 3
    self.followVelocityThreshold = 250

    return self
end

function aiCore.WingmanManager:AddObject(h)
    if not IsValid(h) or GetTeamNum(h) ~= self.teamNum then return end
    local team = aiCore.ActiveTeams and aiCore.ActiveTeams[self.teamNum]
    if team and team.commander == h then return end -- aiCommander sends it to repairs itself

    local cls = string.lower(utility.CleanString(GetClassLabel(h) or ""))

    -- Wingmen (never a human-piloted craft)
    if cls == "wingman" then
        if aiCore.IsHumanCraft(h) then return end
        self.wingmen[h] = {
            unit = h,
            lastCommandTime = 0,
            previousCommand = nil,
            previousTarget = nil,
            restorePriority = aiCore.IsHumanTeam(GetTeamNum(h)) and GetCommandableAttackPriority() or GetUncommandablePriority()
        }
        if aiCore.Debug then
            print("Team " .. self.teamNum .. " added wingman: " .. GetOdf(h))
        end
        -- Depots and Pods
    elseif cls == "repairdepot" then
        self.repairDepots[h] = true
    elseif cls == "supplydepot" then
        self.supplyDepots[h] = true
    elseif cls == "repairkit" then
        self.repairPods[h] = true
    elseif cls == "ammopack" then
        self.ammoPods[h] = true
    end
end

function aiCore.WingmanManager:RemoveObject(h)
    self.wingmen[h] = nil
    self.repairDepots[h] = nil
    self.supplyDepots[h] = nil
    self.repairPods[h] = nil
    self.ammoPods[h] = nil
end

function aiCore.WingmanManager:Update()
    self.updateTimer = self.updateTimer + GetTimeStep()
    if self.updateTimer < self.checkPeriod then return end
    self.updateTimer = 0.0

    for h, entry in pairs(self.wingmen) do
        if not IsValid(h) or not IsAlive(h) or GetTeamNum(h) ~= self.teamNum then
            self.wingmen[h] = nil
        elseif not aiCore.IsHumanCraft(h) then
            -- A player hopping in briefly must not unregister the wingman: skip this tick.
            self:UpdateWingman(entry)
        end
    end
end

function aiCore.WingmanManager:UpdateWingman(entry)
    local unit = entry.unit
    local health = GetHealth(unit)
    local ammo = GetAmmo(unit)
    local currentCommand = GetCurrentCommand(unit)

    -- Determine thresholds based on combat status
    local healthThreshold, ammoThreshold
    if self:IsInBattle(unit) then
        healthThreshold = 0.05 -- Only critical repairs in combat
        ammoThreshold = 0.025
    else
        healthThreshold = 0.75 -- More relaxed when safe
        ammoThreshold = 0.75
    end

    -- Calculate search radius based on follow state
    local searchRadii = self:GetSearchRadii(unit, currentCommand)

    -- Check if unit can act independently
    if self:CanSeekSupplies(unit, currentCommand, health, ammo) then
        local commandIssued = false

        -- Priority 1: Health (repair depot)
        if health <= healthThreshold then
            local depot = self:FindNearestRepairDepot(unit, searchRadii.depot)
            if depot and GetTime() >= entry.lastCommandTime + self.commandDelay then
                -- Commit state only if the command was actually issued (it can be throttled).
                local prevCmd, prevTarget = GetCurrentCommand(unit), GetCurrentWho(unit)
                if aiCore.TrySetCommand(unit, AiCommand.GET_REPAIR, GetUncommandablePriority(), depot, nil, nil, nil,
                        { minInterval = 0.6, overrideProtected = true }) then
                    self:SavePreviousCommand(entry, prevCmd, prevTarget)
                    entry.lastCommandTime = GetTime()
                    commandIssued = true
                end
            end
        end

        -- Priority 2: Ammo (supply depot)
        if not commandIssued and ammo <= ammoThreshold then
            local depot = self:FindNearestSupplyDepot(unit, searchRadii.depot)
            if depot and GetTime() >= entry.lastCommandTime + self.commandDelay then
                local prevCmd, prevTarget = GetCurrentCommand(unit), GetCurrentWho(unit)
                if aiCore.TrySetCommand(unit, AiCommand.GET_RELOAD, GetUncommandablePriority(), depot, nil, nil, nil,
                        { minInterval = 0.6, overrideProtected = true }) then
                    self:SavePreviousCommand(entry, prevCmd, prevTarget)
                    entry.lastCommandTime = GetTime()
                    commandIssued = true
                end
            end
        end

        -- Fallback: Repair pods
        if not commandIssued and health <= healthThreshold then
            local pod = self:FindNearestRepairPod(unit, searchRadii.pod)
            if pod and GetTime() >= entry.lastCommandTime + self.commandDelay then
                if math.random() <= self.podChance then
                    local prevCmd, prevTarget = GetCurrentCommand(unit), GetCurrentWho(unit)
                    if aiCore.TrySetCommand(unit, AiCommand.GO, GetUncommandablePriority(), pod, nil, nil, nil,
                            { minInterval = 0.7 }) then
                        self:SavePreviousCommand(entry, prevCmd, prevTarget)
                        entry.lastCommandTime = GetTime()
                        commandIssued = true
                    end
                end
            end
        end

        -- Fallback: Ammo pods
        if not commandIssued and ammo <= ammoThreshold then
            local pod = self:FindNearestAmmoPod(unit, searchRadii.pod)
            if pod and GetTime() >= entry.lastCommandTime + self.commandDelay then
                if math.random() <= self.podChance then
                    local prevCmd, prevTarget = GetCurrentCommand(unit), GetCurrentWho(unit)
                    if aiCore.TrySetCommand(unit, AiCommand.GO, GetUncommandablePriority(), pod, nil, nil, nil,
                            { minInterval = 0.7 }) then
                        self:SavePreviousCommand(entry, prevCmd, prevTarget)
                        entry.lastCommandTime = GetTime()
                    end
                end
            end
        end
    end

    -- Restore command when done
    if self:ShouldRestoreCommand(unit, currentCommand, health, ammo, entry) then
        self:RestorePreviousCommand(entry)
    end
end

-- Helper: Is unit in battle?
function aiCore.WingmanManager:IsInBattle(unit)
    local enemy = GetNearestEnemy(unit)
    if enemy and GetDistance(enemy, unit) <= self.enemySearchRadius and IsCraft(enemy) then
        return true
    end
    local cmd = GetCurrentCommand(unit)
    if cmd == AiCommand.ATTACK or cmd == AiCommand.HUNT then
        return true
    end
    return false
end

-- Helper: Calculate pod/depot search radii based on follow state
function aiCore.WingmanManager:GetSearchRadii(unit, currentCommand)
    local podSearchRadius = self.podSearchRadius
    local depotSearchRadius = math.max(self.depotSearchRadius or self.podSearchRadius, self.podSearchRadius)

    if currentCommand == AiCommand.FOLLOW or currentCommand == AiCommand.DEFEND or currentCommand == AiCommand.FORMATION then
        local target = GetCurrentWho(unit)
        if IsValid(target) then
            local vel = GetVelocity(target) or { x = 0, y = 0, z = 0 }
            local velMag = math.sqrt(vel.x ^ 2 + vel.y ^ 2 + vel.z ^ 2)

            if velMag < self.followVelocity then
                podSearchRadius = math.min(self.podSearchRadius, self.followVelocityThreshold)
            else
                local movingFollowRadius = math.min(self.podSearchRadius, self.followThreshold * 0.8)
                podSearchRadius = movingFollowRadius
                depotSearchRadius = math.min(depotSearchRadius, movingFollowRadius)
            end
        end
    end

    return {
        pod = podSearchRadius,
        depot = depotSearchRadius,
    }
end

-- Helper: Can unit seek supplies?
function aiCore.WingmanManager:CanSeekSupplies(unit, cmd, health, ammo)
    return cmd == AiCommand.NONE
        or cmd == AiCommand.FOLLOW
        or cmd == AiCommand.DEFEND
        or cmd == AiCommand.FORMATION
        or cmd == AiCommand.ATTACK
        or cmd == AiCommand.HUNT
        or cmd == AiCommand.PATROL
        or (cmd == AiCommand.GET_REPAIR and health >= 0.95)
        or (cmd == AiCommand.GET_RELOAD and ammo >= 0.95)
end

-- Helper: Should restore previous command?
function aiCore.WingmanManager:ShouldRestoreCommand(unit, cmd, health, ammo, entry)
    return (cmd == AiCommand.NONE
            or (cmd == AiCommand.GET_REPAIR and health >= 0.95)
            or (cmd == AiCommand.GET_RELOAD and ammo >= 0.95))
        and entry.previousCommand ~= nil
        and (entry.previousTarget == nil or IsValid(entry.previousTarget))
end

-- Helper: Save command
function aiCore.WingmanManager:SavePreviousCommand(entry, cmd, target)
    if cmd == nil then cmd = GetCurrentCommand(entry.unit) end
    if target == nil then target = GetCurrentWho(entry.unit) end
    -- FORMATION on an enemy is attack-close's temporary drive-in order: save the real ATTACK.
    if cmd == AiCommand.FORMATION and IsValid(target)
        and not IsTeamAllied(GetTeamNum(entry.unit), GetTeamNum(target)) then
        cmd = AiCommand.ATTACK
    end
    entry.previousCommand = cmd
    entry.previousTarget = target
    entry.restorePriority = aiCore.IsHumanTeam(GetTeamNum(entry.unit)) and GetCommandableAttackPriority()
        or aiCore.ResumePriority(entry.unit)
end

-- Helper: Restore command
function aiCore.WingmanManager:RestorePreviousCommand(entry)
    if entry.previousCommand then
        aiCore.TrySetCommand(entry.unit, entry.previousCommand, entry.restorePriority, entry.previousTarget, nil,
            nil, nil, { minInterval = 0.5, overrideProtected = true })
        entry.previousCommand = nil
        entry.previousTarget = nil
        entry.restorePriority = nil
    end
end

-- Find nearest repair depot
function aiCore.WingmanManager:FindNearestRepairDepot(unit, searchRadius)
    local nearest = nil
    local closestDist = searchRadius

    for depot, _ in pairs(self.repairDepots) do
        if IsValid(depot) and (GetTeamNum(unit) == GetTeamNum(depot) or IsAlly(unit, depot)) then
            local dist = GetDistance(unit, depot)
            if dist < closestDist then
                closestDist = dist
                nearest = depot
            end
        end
    end

    return nearest
end

-- Find nearest supply depot
function aiCore.WingmanManager:FindNearestSupplyDepot(unit, searchRadius)
    local nearest = nil
    local closestDist = searchRadius

    for depot, _ in pairs(self.supplyDepots) do
        if IsValid(depot) and (GetTeamNum(unit) == GetTeamNum(depot) or IsAlly(unit, depot)) then
            local dist = GetDistance(unit, depot)
            if dist < closestDist then
                closestDist = dist
                nearest = depot
            end
        end
    end

    return nearest
end

-- Find nearest repair pod
function aiCore.WingmanManager:FindNearestRepairPod(unit, searchRadius)
    local nearest = nil
    local closestDist = searchRadius

    for pod, _ in pairs(self.repairPods) do
        if IsValid(pod) then
            local dist = GetDistance(unit, pod)
            local podHeight, _ = GetTerrainHeightAndNormal(pod)
            local podAboveGround = GetPosition(pod).y - podHeight

            if dist < closestDist and podAboveGround <= 5.0 then
                closestDist = dist
                nearest = pod
            end
        end
    end

    return nearest
end

-- Find nearest ammo pod
function aiCore.WingmanManager:FindNearestAmmoPod(unit, searchRadius)
    local nearest = nil
    local closestDist = searchRadius

    for pod, _ in pairs(self.ammoPods) do
        if IsValid(pod) then
            local dist = GetDistance(unit, pod)
            local podHeight, _ = GetTerrainHeightAndNormal(pod)
            local podAboveGround = GetPosition(pod).y - podHeight

            if dist < closestDist and podAboveGround <= 5.0 then
                closestDist = dist
                nearest = pod
            end
        end
    end

    return nearest
end

----------------------------------------------------------------------------------
-- GUARD MANAGER (from aiSpecial)
----------------------------------------------------------------------------------

----------------------------------------------------------------------------------
-- TEAM CLASS (The Brain)
----------------------------------------------------------------------------------
---@class aiCore.Team
---@field teamNum number
---@field faction number
---@field recyclerMgr aiCore.FactoryManager|nil
---@field factoryMgr aiCore.FactoryManager|nil
---@field constructorMgr aiCore.ConstructorManager|nil
---@field weaponMgr any
---@field cloakMgr any
---@field howitzerMgr any
---@field minelayerMgr any
---@field apcMgr any
---@field turretMgr any
---@field guardMgr any
---@field wingmanMgr any
---@field depotMgr any
---@field recyclerBuildList table
---@field factoryBuildList table
---@field buildingList table
---@field strategy string
---@field strategyLocked boolean
---@field Config any
---@field combatUnits any
---@field scavengers any
---@field howitzers any
---@field apcs any
---@field minelayers any
---@field pilots any
---@field cloakers any
---@field mortars any
---@field thumpers any
---@field fields any
---@field turrets any
---@field doubleUsers any
---@field soldiers any
---@field tugHandles any
---@field pool any
---@field squads any
---@field guards any
---@field activeTugJobs any
---@field cargoJobs any
---@field assistedUnits any
---@field basePositions any
---@field enemyTargets any
---@field stealthState any
---@field offensiveRetaliation any
---@field offensiveRetaliationTimer number
---@field wreckerTimer number
---@field upgradeTimer number
---@field strategyTimer number
---@field weaponTimer number
---@field resourceBoostTimer number
---@field resourceBoostLevel number?
---@field techTimer number
---@field pilotResTimer number
---@field rescueTimer number
---@field paratrooperTimer number
---@field tugTimer number
---@field stickTimer number
---@field currentRescueVehicle any
---@field rescueAttemptExpiry number
aiCore.Team = {
    teamNum = 0,
    faction = 0,
    recyclerMgr = nil,
    factoryMgr = nil,
    constructorMgr = nil,

    -- Managers (Explicitly defined to satisfy linter)
    weaponMgr = nil,
    cloakMgr = nil,
    howitzerMgr = nil,
    minelayerMgr = nil,
    apcMgr = nil,
    turretMgr = nil,
    guardMgr = nil,
    wingmanMgr = nil,
    depotMgr = nil,

    -- Tactical Lists
    combatUnits = {},
    scavengers = {},
    howitzers = {},
    apcs = {},
    minelayers = {},
    pilots = {},   -- technicians/snipers
    cloakers = {}, -- CRA cloaked units
    thumpers = {}, -- Advanced Weapons
    mortars = {},
    fields = {},
    turrets = {}, -- Tracking for upgrades
    doubleUsers = {},
    soldiers = {},
    tugHandles = {},
    pool = {},
    squads = {},
    guards = {},

    -- Jobs / State
    activeTugJobs = {},
    cargoJobs = {},
    assistedUnits = {}, -- For StickToPlayer
    basePositions = {}, -- For AutoBuild
    enemyTargets = {},  -- prioritized list of enemy buildings
    offensiveRetaliation = {},
    offensiveRetaliationTimer = 0.0,
    strategicGoals = {},
    strategicGoalCache = {},
    strategicGoalTimer = 0.0,
    baseCenter = nil,
    baseCenterUpdateAt = 0.0,
    lastLaunchedGoalKey = nil,
    strategicMode = "balanced",
    strategicModeReason = "default",
    strategicModeTimer = 0.0,
    strategicModeStrategy = nil,
    scrapHotspots = {},
    scrapMemory = {},
    scrapHotspotTimer = 0.0,
    scrapTrackedUnits = {},
    scrapClaims = {},
    scrapOutpostTimer = 0.0,
    producerDeployState = {},
    buildAccountWeights = {},
    buildAccountSpend = {},
    buildAccountTimer = 0.0,
    buildAccountUpdatedAt = 0.0,
    baseStrategy = "Balanced",

    -- Production Lists (Desired State)
    recyclerBuildList = {}, -- {priority = {odf="", handle=nil}}
    factoryBuildList = {},
    buildingList = {},      -- {priority = {odf="", handle=nil, path=""}}

    -- Tactics
    strategy = "Balanced",
    strategyLocked = false,
    Config = nil,

    -- Tactical State
    wreckerTimer = 0,
    upgradeTimer = 0,
    strategyTimer = 0, -- For rotation
    weaponTimer = 0,   -- For mask cycling

    -- pilotMode State
    roleTimer = 0,
    rescueTimer = 0,
    currentRescueVehicle = nil,
    rescueAttemptExpiry = 0.0,
    tugTimer = 0,
    stickTimer = 0,

    -- Stealth Management (Legacy Misn12)
    stealthState = {
        discovered = false,
        warnings = 0,
        playerInVehicle = true,
        lastCheckPos = nil
    }
}
aiCore.Team.__index = aiCore.Team

---@return aiCore.Team
function aiCore.Team:new(teamNum, faction)
    ---@type aiCore.Team
    local t = setmetatable({}, self)
    t.teamNum = teamNum

    -- Configuration (Defaults)
    t.Config = {
        difficulty = 1,
        autoBuild = true,

        -- Advanced Settings
        thumperChance = 10,
        fieldChance = 10,
        doubleWeaponChance = 20,
        howitzerChance = 50,

        -- AI Behavior Settings
        sniperSteal = true,
        pilotZeal = 0.4,
        sniperTraining = 75,
        sniperStealth = 0.5,
        sniperTimeout = 8.0,
        pilotEmergencyBarracksThreshold = 3,
        pilotEmergencyBarracksPriority = 3,
        pilotEmergencyCheckInterval = 6.0,
        flankFormationRushChance = 40, -- Chance a flank squad attacks in formation-rush mode
        flankAttackChance = 55, -- Chance a squad attempts a staged flank instead of direct attack
        resourceBoost = false,

        -- Timers
        upgradeInterval = 240,
        wreckerInterval = 600,
        techInterval = 60,
        techMax = 4,

        -- Native tactics (per-unit fire range/standoff/retarget via exu+OpenShim).
        -- engageRange floors the AI fire-range decision (unit stops its attack
        -- run and opens fire at this distance); weaponRangeMin floors the native
        -- "too close" band (units hold fire, back off and kite inside it) and
        -- applies only to profiles that set standoff = true or standoffFraction.
        nativeTactics = true,
        nativeStandoffFraction = 0.85,
        nativeStandoffMinWeaponRange = 90.0,
        -- Native combat profiles. Exact ODF/class/AI-name keys override first;
        -- ScoutFriend/ScoutEnemy and BomberFriend/BomberEnemy resolve exactly
        -- to shared semantic roles; longest-substring matching is a fallback.
        -- Fields: engageRange (m), standoffFraction (0..1 of fire range),
        --         standoff (true = opt in to the close-band retreat at
        --         nativeStandoffFraction; false = never), standoffFraction,
        --         kiteDesired/Enter/ExitRange (m) or matching Fraction fields,
        --         kitePreserveLos, kiteStrafe, kiteSwitchPeriod,
        --         lowHealthThreshold, kiteLowHealthScale,
        --         retargetPeriod (s), skip.
        -- Missions may replace/extend via aiCore.SetNativeUnitProfile().
        nativeUnitProfiles = {
            -- Dispenser-type weapons (bombs) get a hardcoded 50 m range from
            -- the engine's CalcRange; force a real standoff drop distance.
            bomber = {
                engageRange = 300.0,
                standoff = false,
                kiteDesiredRange = 240.0,
                kiteEnterRange = 220.0,
                kiteExitRange = 260.0,
                kitePreserveLos = true,
            },
            scout = {
                standoff = false,
                kiteEnterFraction = 0.70,
                kiteDesiredFraction = 0.82,
                kiteExitFraction = 0.94,
                kitePreserveLos = true,
                kiteStrafe = 0.55,
                kiteSwitchPeriod = 3.5,
                lowHealthThreshold = 0.35,
                kiteLowHealthScale = 1.04,
            },
            -- Gun tanks: no standoff (it made gun craft retreat instead of shoot);
            -- light lateral kiting only when something is already close.
            -- Keyed "rockettank" (the engine's RocketTankFriend/Enemy AI, shared by avtank,
            -- avltnk, svtank, ...) so the longest-substring fallback cannot also match
            -- turret tanks (class "turrettank").
            rockettank = {
                standoff = false,
                kiteEnterFraction = 0.30,
                kiteDesiredFraction = 0.40,
                kiteExitFraction = 0.50,
                kitePreserveLos = true,
                kiteStrafe = 0.40,
                kiteSwitchPeriod = 3.0,
                retargetPeriod = 2.0,
            },
            -- Walkers (GechFriend/GechEnemy): no standoff, no kiting.
            walker = {
                standoff = false,
                retargetPeriod = 2.0,
            },
        },
        -- Candidate scoring inside the native ChooseAttackTarget search. Focus
        -- fire is a score bonus rather than a forced ATTACK replacement.
        nativeFocusFire = true,
        nativeTargetScoring = true,
        nativeTargetDistanceWeight = 1.0,
        nativeTargetFocusBonus = 125.0,
        nativeTargetStickinessBonus = 45.0,
        nativeTargetAttackerBonus = 90.0,
        nativeTargetThreatBonus = 35.0,
        nativeTargetFinishBonus = 40.0,
        nativeScoutBuildingPenalty = 45.0,
        -- Penalty (0 disables) when a friendly/allied craft stands in the lane to the candidate.
        nativeTargetBlockedPenalty = 120.0,
        -- Per-unit combat helpers (see Team:UpdateAttackClose, WeaponManager:UpdateRangeGating,
        -- Team:UpdateUnstick). Set false to disable each.
        attackClose = true,
        rangeGatedWeapons = true,
        unstickUnits = true,
        nativeTargetClassBonuses = {
            howitzer = 90.0,
            constructionrig = 70.0,
            scavenger = 55.0,
            bomber = 45.0,
            turrettank = 40.0,
            turret = 35.0,
            repair = 30.0,
            supply = 25.0,
            mine = 110.0,
            minelayer = 0.0, -- else "mine" above also matches it (longest match wins)
        },

        -- Toggles
        -- Strategy Simulator: the team plays by the player's rules. No free scrap, pilots,
        -- technicians, mines, decoys, paratroopers or healing, and scavengers use utility slots.
        humanRules = false,
        -- The army comes before the rest of the spending: the first squad before the base, extras
        -- (turrets, APCs, minelayers, howitzers) and gun towers in step with the army, and no HQ.
        -- Implied by humanRules. Missions keep false: it changes what their AI builds.
        armyFirst = false,
        -- Squads travel together (FOLLOW), attack once close and flank by aiMarch, which the caller
        -- must load and update. Implied by humanRules.
        squadMarch = false,
        -- Attacks go for the Recycler, then the Factory, before anything else they are strong enough for.
        killProducers = false,
        -- Extra force an attack needs right after the last one left (0.5 = half again), so squads do
        -- not trickle out one by one. It fades to nothing over attackMarginFade seconds.
        attackForceMargin = 0.0,
        attackMarginFade = 180.0,
        -- false: only units that exist or are being built fill the offense, defense and utility slots.
        -- Missions keep true: false makes their AI stronger than they were balanced for (issue #925).
        waitingOrdersTakeSlots = true,
        passiveRegen = false,
        autoManage = false,
        -- A native AIP commands this team too: it keeps every unit that is in no aiCore squad.
        nativePlan = false,
        manageBase = true,
        manageTacticalOrders = true,
        manageSpecialCombat = true,
        managePilotSpecials = true,
        autoRepairWingmen = false,
        offensiveRetaliation = true,
        autoRescue = false,
        autoTugs = false,
        allowProducerRelocation = true,
        stickToPlayer = false,
        dynamicMinefields = false,
        -- Off by default (missions keep their tuned bases); CRSkirmish full mode turns them on.
        dynamicDefense = false,          -- towers/power where threats reach the base (UpdateDynamicDefense)
        forwardOutposts = false,         -- fortified points toward the enemy base (UpdateForwardOutposts)

        -- Minefield positions
        minefields = {}, -- List of positions for minelayers

        -- Automation Sub-config
        scavengerCount = 4,
        rescueAttemptTimeout = 20.0,
        pilotTopoff = 4,
        tacticalRecomputeInterval = 8.0,
        tacticalThreatPriority = 150.0,
        tacticalDistancePriority = 3.0,
        tacticalDefendBuildingsPriority = 30.0,
        tacticalAttackEnemyBasePriority = 75.0,
        tacticalPersistencePriority = 30.0,
        tacticalScriptedPriority = 50.0,
        tacticalMinMatchingForceRatio = 1.0,
        tacticalMaxMatchingForceRatio = 2.25,
        tacticalBuildingDefenseForceMin = 1.0,
        tacticalBuildingDefenseForceMax = 2.0,
        tacticalThreatRadius = 220.0,
        tacticalGoalRadius = 260.0,
        tacticalRelaxationCycles = 2,
        tacticalRelaxationStep = 180.0,
        tacticalRelaxationCoefficient = 0.45,
        tacticalMinSquadUnits = 3,
        tacticalMaxSquadUnits = 5,
        tacticalDefenseBias = 15.0,
        strategicFsmInterval = 18.0,
        strategicPressureThreshold = 4.0,
        strategicSiegeTime = 900.0,
        strategicRecoverScrapRatio = 0.22,
        strategicAttackRatio = 1.15,
        strategicRecoverRatio = 0.72,
        buildAccountBias = 2.2,
        buildAccountSpendDecay = 0.09,
        buildAccountSpendScale = 18.0,
        scrapAwareness = true,
        scrapHotspotInterval = 12.0,
        scrapHotspotRadius = 110.0,
        scrapHotspotMinValue = 8.0,
        scrapHotspotMemoryDuration = 120.0,
        scrapHotspotBattleWeight = 1.4,
        scrapHotspotSiloValue = 14.0,
        scrapHotspotSiloDropoffDistance = 260.0,
        scrapHotspotExtraScavengerValue = 16.0,
        scrapHotspotExtraScavengerStep = 10.0,
        scrapHotspotMaxExtraScavengers = 3,
        scrapDenyRadius = 160.0,
        scrapHotspotOutpostValue = 24.0,
        scrapHotspotOutpostDropoffDistance = 330.0,
        scrapHotspotOutpostEnemyProducerRadius = 600.0,
        scrapHotspotOutpostContestedThreat = 2.5,
        scrapHotspotOutpostTowerCount = 2,
        scrapHotspotOutpostSupportRadius = 120.0,
        scrapHotspotOutpostCooldown = 10.0,
        tacticalEconomicPriority = 70.0,
        tacticalHotspotDenialPriority = 55.0,
        tacticalSiegePriority = 35.0,
        tacticalSiegeAvoidance = 18.0,
        tacticalSiegeForceFactor = 0.8,
        tacticalFormationOcclusionRadius = 35.0,
        tacticalFormationOcclusionDot = 0.92,
        strategicSiegeRiskThreshold = 5.5,
        baseCenterRefreshInterval = 4.0,
        basePlanMoveThreshold = 20.0,
        basePlanRecenterRadius = 360.0,
        producerDeployGrace = 18.0,

        -- Reinforcements
        orbitalReinforce = false,

        -- Legacy Features
        regenRate = 0.0,

        -- Factory Management
        manageFactories = true, -- Default to true for AI teams
        manageConstructor = true,
        requireConstructorFirst = false,
        minScavengers = 0,
        unitCaps = {},
        -- Producer-only equivalent of the player's ten Offense/Defense/Utility
        -- command slots. Set to false (or <= 0) to disable; mission BuildObject
        -- spawns never pass through this gate.
        naturalProducerUnitClamp = 10,
        slotCaps = {
            offense = 10,
            defense = 10,
            utility = 10,
            recycler = 1,
            factory = 1,
            armory = 1,
            constructor = 1
        },
        buildingCaps = {
            power = 10,
            comm = 5,
            repair = 5,
            supply = 5,
            silo = 5,
            barracks = 5,
            guntower = 10
        },
        -- The stock AI's AIBuild_CanBuildHere is a no-op. These settings make
        -- constructor jobs use the same practical tests as a player placement:
        -- footprint flatness/slope, blocked floors, object overlap and power.
        enforcePlayerBuildingRules = true,
        buildingPlacementPadding = 10.0,
        buildingPlacementMinRadius = 14.0,
        buildingPlacementSampleStep = 10.0,
        buildingPlacementMaxSlopeDegrees = 15.0,
        buildingPlacementMaxHeightStdDev = 1.0,
        buildingPlacementMaxHeightDelta = 3.0,
        buildingPlacementMaxFloorSeparation = 1.5,
        buildingPlacementRetryDelay = 4.0,
        buildingPlacementRelocationRadius = 100.0,

        -- Wreckers & Paratroopers
        enableWreckers = false,
        enableArmorySuicide = true, -- 1 in 10 enemy Armories drives to the player's base and sets off 3 wreckers
        enableParatroopers = false,
        paratrooperChance = 0,
        paratrooperInterval = 600,
        paratrooperFirstDelay = 300, -- no drop in the opening minutes, before the enemy has a base

        -- Construction Defaults
        siloMinDistance = 250.0,
        siloMaxDistance = 450.0
    }

    -- Tactical Lists
    t.scavengers = {}
    t.howitzers = {}
    t.apcs = {}
    t.minelayers = {}
    t.cloakers = {}
    t.mortars = {}
    t.thumpers = {}
    t.fields = {}
    t.turrets = {}
    t.doubleUsers = {}
    t.soldiers = {}
    t.tugHandles = {}
    t.pool = {}
    t.squads = {}
    t.combatUnits = {}
    aiCore.Team.EnsureInstanceTables(t)
    -- Provenance for player-style caps. Direct mission BuildObject spawns are
    -- deliberately absent, even if the engine assigns them a command slot.
    t.naturalProducerObjects = {}
    t.guards = {}
    t.offensiveRetaliation = {}
    t.offensiveRetaliationTimer = 0.0
    t.strategicGoals = {}
    t.strategicGoalCache = {}
    t.strategicGoalTimer = 0.0
    t.baseCenter = nil
    t.baseCenterUpdateAt = 0.0
    t.lastLaunchedGoalKey = nil
    t.strategicMode = "balanced"
    t.strategicModeReason = "default"
    t.strategicModeTimer = 0.0
    t.strategicModeStrategy = nil
    t.scrapHotspots = {}
    t.scrapMemory = {}
    t.scrapHotspotTimer = 0.0
    t.scrapTrackedUnits = {}
    t.scrapClaims = {}
    t.scrapOutpostTimer = 0.0
    t.armorySuicideStates = {}
    t.producerDeployState = {}
    t.buildAccountWeights = { offense = 1.0, defense = 1.0, rebuild = 1.0, economy = 1.0 }
    t.buildAccountSpend = { offense = 0.0, defense = 0.0, rebuild = 0.0, economy = 0.0 }
    t.buildAccountTimer = 0.0
    t.buildAccountUpdatedAt = GetTime()
    t.baseStrategy = "Balanced"

    -- Tactical State
    t.wreckerTimer = GetTime() + (t.Config.wreckerInterval or 600)
    t.upgradeTimer = GetTime() + (t.Config.upgradeInterval or 240)
    t.strategyTimer = GetTime() + aiCore.Constants.STRATEGY_ROTATION_INTERVAL
    t.strategySince = GetTime()
    t.weaponTimer = GetTime() + 1.0
    t.resourceBoostTimer = GetTime() + 10.0
    t.techTimer = 0
    t.pilotResTimer = 0
    t.rescueTimer = 0
    t.currentRescueVehicle = nil
    t.rescueAttemptExpiry = 0.0
    t.paratrooperTimer = 0
    t.trackedSet = {}
    -- Explicitly mission-scripted units can opt into aiSpecial combat behavior
    -- without becoming part of the normal production/tactical ownership lists.
    t.specialTrackedSet = {}

    t.stealthState = {
        discovered = false,
        warnings = 0,
        playerInVehicle = true,
        lastCheckPos = nil
    }

    if not faction then
        -- Simple detection based on recycler ODF
        local rec = GetRecyclerHandle(teamNum)
        if IsValid(rec) then
            local odf = GetOdf(rec)
            local char = string.sub(odf, 1, 1)
            if char == "a" then
                faction = 1
            elseif char == "s" then
                faction = 2
            elseif char == "c" then
                faction = 3
            elseif char == "b" then
                faction = 4
            end
        end
    end
    t.faction = faction or 1 -- Default to NSDF if unknown

    t.recyclerMgr = aiCore.FactoryManager:new(teamNum, true)
    t.recyclerMgr.teamObj = t    -- Bind reference
    t.factoryMgr = aiCore.FactoryManager:new(teamNum, false)
    t.factoryMgr.teamObj = t     -- Bind reference
    t.constructorMgr = aiCore.ConstructorManager:new(teamNum)
    t.constructorMgr.teamObj = t -- Bind reference

    -- Initialize Managers
    t.weaponMgr = aiCore.WeaponManager.new(teamNum)
    t.weaponMgr.teamObj = t -- Bind reference
    t.cloakMgr = aiCore.CloakingManager.new(teamNum)
    t.cloakMgr.teamObj = t
    t.howitzerMgr = aiCore.HowitzerManager.new(teamNum)
    t.howitzerMgr.teamObj = t
    t.minelayerMgr = aiCore.MinelayerManager.new(teamNum)
    t.minelayerMgr.teamObj = t
    t.apcMgr = aiCore.APCManager.new(teamNum)
    t.apcMgr.teamObj = t
    t.turretMgr = aiCore.TurretManager.new(teamNum)
    t.turretMgr.teamObj = t
    t.guardMgr = aiCore.GuardManager.new(teamNum)
    t.guardMgr.teamObj = t
    t.wingmanMgr = aiCore.WingmanManager.new(teamNum)
    t.wingmanMgr.teamObj = t
    t.depotMgr = aiCore.DepotManager.new(teamNum)
    t.depotMgr.teamObj = t

    -- Initialize Integrated Producer Queue
    if not producer.Queue[teamNum] then producer.Queue[teamNum] = {} end

    t.recyclerBuildList = {}
    t.factoryBuildList = {}
    t.buildingList = {}

    t.lastFactoryDeployTime = 0

    -- aiCore must not manage human teams: start with every base/tactics manager off.
    if aiCore.IsHumanTeam(teamNum) then
        aiCore.ApplyHumanTeamDefaults(t)
    end
    return t
end

-- Per-team tables that used to be shared class-level tables (every team wrote into the
-- same pilots/basePositions/... lists). Idempotent so Load can repair old saves.
local TeamInstanceTables = { "pilots", "basePositions", "activeTugJobs", "cargoJobs", "assistedUnits", "enemyTargets",
    "scrapClaims" }
function aiCore.Team.EnsureInstanceTables(t)
    for _, key in ipairs(TeamInstanceTables) do
        if rawget(t, key) == nil then rawset(t, key, {}) end
    end
end

local function CopyVector(pos)
    if not pos then return nil end
    return SetVector(pos.x, pos.y, pos.z)
end

local function AddWeightedPosition(accum, pos, weight)
    if not pos or not weight or weight <= 0.0 then return end
    accum.x = accum.x + (pos.x * weight)
    accum.y = accum.y + (pos.y * weight)
    accum.z = accum.z + (pos.z * weight)
    accum.weight = accum.weight + weight
end

function aiCore.Team:GetProducerDeployGrace()
    return math.max(6.0, (self.Config and self.Config.producerDeployGrace) or 18.0)
end

function aiCore.Team:MarkProducerDeployGrace(h, now, command)
    if not IsValid(h) then return end
    self.producerDeployState = self.producerDeployState or {}
    self.producerDeployState[h] = self.producerDeployState[h] or {}
    local state = self.producerDeployState[h]
    state.holdUntil = (now or GetTime()) + self:GetProducerDeployGrace()
    state.command = command or GetCurrentCommand(h)
end

function aiCore.Team:ShouldDeferProducerDeploy(h, now)
    if not IsValid(h) then return false end

    self.producerDeployState = self.producerDeployState or {}
    local state = self.producerDeployState[h]
    if not state then
        state = { holdUntil = 0.0, command = AiCommand.NONE }
        self.producerDeployState[h] = state
    end

    if IsDeployed(h) then
        self.producerDeployState[h] = nil
        return false
    end

    local currentTime = now or GetTime()
    local cmd = GetCurrentCommand(h)
    -- GO too: a script's Goto(producer, geyser) deploys it on arrival, and a second order while it
    -- unfolds sends it off to another geyser.
    if cmd == AiCommand.GO or cmd == AiCommand.GO_TO_GEYSER or cmd == AiCommand.DEPLOY or cmd == AiCommand.UNDEPLOY then
        state.holdUntil = math.max(state.holdUntil or 0.0, currentTime + self:GetProducerDeployGrace())
        state.command = cmd
        state.unfoldHeld = nil
    elseif not state.unfoldHeld and (state.command == AiCommand.GO or state.command == AiCommand.GO_TO_GEYSER) then
        -- It has arrived and unfolds. On a slow computer that takes far longer than the grace,
        -- because the clock runs on while the game does not keep up.
        for _, geyser in ipairs(aiCore.GetCachedGeyserObjects()) do
            if IsValid(geyser) and GetDistance(h, geyser) <= 25.0 then
                state.unfoldHeld = true
                state.holdUntil = math.max(state.holdUntil or 0.0, currentTime + 60.0)
                break
            end
        end
    end

    if currentTime < (state.holdUntil or 0.0) then
        return true
    end

    return false
end

function aiCore.Team:RefreshPlannedBaseStructures(previousCenter, newCenter)
    if not previousCenter or not newCenter then return end

    local delta = newCenter - previousCenter
    local moveDist = Length(delta)
    if moveDist < (self.Config.basePlanMoveThreshold or 20.0) then return end

    local localRadius = self.Config.basePlanRecenterRadius or 360.0

    local function ShiftPath(path)
        if type(path) == "string" or not path then return path end

        local isMatrixLike = IsMatrixLike(path)
        local pathPos = isMatrixLike and MatrixToPosition(path) or path
        if not pathPos then return path end
        if DistanceBetweenRefs(pathPos, previousCenter) > localRadius then return path end

        local shifted = SetVector(pathPos.x + delta.x, pathPos.y + delta.y, pathPos.z + delta.z)
        shifted.y = GetTerrainHeight(shifted.x, shifted.z)

        if isMatrixLike then
            local facing = Normalize(shifted - newCenter)
            if Length(facing) <= 0.01 then
                facing = aiCore.VecFacing.N
            end
            return aiCore.BuildDirectionalMatrix(shifted, facing)
        end

        return shifted
    end

    for _, item in pairs(self.buildingList or aiCore.EmptyList) do
        if item and not IsValid(item.handle) then
            item.path = ShiftPath(item.path)
        end
    end

    for _, qItem in ipairs(self.constructorMgr and self.constructorMgr.queue or aiCore.EmptyList) do
        if qItem and not IsValid(qItem.handle) then
            qItem.path = ShiftPath(qItem.path)
        end
    end
end

function aiCore.WeaponManager:UpdateMissileEfficiency(dt)
    local now = GetTime()
    if now < (self.missileUpdateAt or 0.0) then return end
    self.missileUpdateAt = now + (self.missileUpdatePeriod or 0.2)

    for i = #self.missileUsers, 1, -1 do
        local user = self.missileUsers[i]
        local h = user.handle
        if not IsValid(h) or not IsAlive(h) then
            self.missileClampState[h] = nil
            table.remove(self.missileUsers, i)
        else
            local state = self.missileClampState[h]
            local currentMask = GetCurrentWeaponMaskValue(h)
            if currentMask <= 0 then
                currentMask = GetDefaultWeaponMask(h)
            end

            local baseMask = currentMask
            if state and state.active and state.lastMask == currentMask and state.baseMask and state.baseMask > 0 then
                baseMask = state.baseMask
            end

            local target = GetCurrentWho(h)
            local validTarget = IsValid(target) and IsAlive(target) and not IsAlly(h, target)
            if not validTarget then
                if state and state.active and state.baseMask and state.baseMask > 0 then
                    SetWeaponMask(h, state.baseMask)
                end
                self.missileClampState[h] = nil
            else
                local targetHealth = GetUnitCurrentHealthPoints(target)
                if not targetHealth or targetHealth <= 0.0 then
                    if state and state.active and state.baseMask and state.baseMask > 0 then
                        SetWeaponMask(h, state.baseMask)
                    end
                    self.missileClampState[h] = nil
                else
                    local pendingDamage = aiCore.GetPendingMissileDamage(self.teamNum, target)
                    local neededDamage = (targetHealth * (self.missileKillBuffer or 1.1)) - pendingDamage
                    local selfPendingCount = aiCore.GetPendingMissileCountForShooter(h, target)

                    if user.missileMaxDamage and user.missileMaxDamage > 0.0 then
                        local lowHealthThreshold = user.missileMaxDamage * (self.missileKillBuffer or 1.1)
                        if targetHealth <= lowHealthThreshold and selfPendingCount >= 1 then
                            neededDamage = -1.0
                        end
                    end

                    local supportMask = RemoveMaskBits(baseMask, user.missileMask)
                    if supportMask <= 0 then
                        supportMask = user.supportMask or 0
                    end

                    if neededDamage <= 0.0 and user.missileOnly then
                        local alternateTarget = aiCore.FindMissileRetargetCandidate(h, target, self.teamNum,
                            self.missileRetargetRadius or 200.0, self.missileKillBuffer or 1.1)
                        if IsValid(alternateTarget) then
                            aiCore.TryAttack(h, alternateTarget, GetCommandableAttackPriority(),
                                { minInterval = 0.35, overrideProtected = true })
                            target = alternateTarget
                            targetHealth = GetUnitCurrentHealthPoints(target)
                            pendingDamage = aiCore.GetPendingMissileDamage(self.teamNum, target)
                            neededDamage = (targetHealth and targetHealth > 0.0)
                                and ((targetHealth * (self.missileKillBuffer or 1.1)) - pendingDamage)
                                or 0.0
                        end
                    end

                    local desiredMissileMask = 0
                    if neededDamage > 0.0 then
                        for _, slotInfo in ipairs(user.missileSlots) do
                            desiredMissileMask = MergeMaskBits(desiredMissileMask, slotInfo.mask)
                            neededDamage = neededDamage - (slotInfo.damage or 0.0)
                            if neededDamage <= 0.0 then
                                break
                            end
                        end
                    end

                    if supportMask <= 0 then
                        if desiredMissileMask <= 0 then
                            if state and state.active and state.baseMask and currentMask == state.lastMask then
                                SetWeaponMask(h, state.baseMask)
                            end
                            self.missileClampState[h] = nil
                        else
                            local desiredMask = desiredMissileMask
                            if desiredMask ~= baseMask then
                                SetWeaponMask(h, desiredMask)
                                self.missileClampState[h] = {
                                    active = true,
                                    baseMask = baseMask,
                                    lastMask = desiredMask,
                                }
                            else
                                if state and state.active and state.baseMask and currentMask == state.lastMask then
                                    SetWeaponMask(h, state.baseMask)
                                end
                                self.missileClampState[h] = nil
                            end
                        end
                    else
                        local desiredMask = MergeMaskBits(supportMask, desiredMissileMask)
                        if desiredMask ~= baseMask then
                            SetWeaponMask(h, desiredMask)
                            self.missileClampState[h] = {
                                active = true,
                                baseMask = baseMask,
                                lastMask = desiredMask,
                            }
                        else
                            if state and state.active and state.baseMask and currentMask == state.lastMask then
                                SetWeaponMask(h, state.baseMask)
                            end
                            self.missileClampState[h] = nil
                        end
                    end
                end
            end
        end
    end
end

function aiCore.Team:UpdateBaseCenter(force)
    local now = GetTime()
    if not force and now < (self.baseCenterUpdateAt or 0.0) then
        return self.baseCenter
    end

    self.baseCenterUpdateAt = now + (self.Config.baseCenterRefreshInterval or 4.0)

    local accum = { x = 0.0, y = 0.0, z = 0.0, weight = 0.0 }
    local recycler = GetRecyclerHandle(self.teamNum)
    local factory = GetFactoryHandle(self.teamNum)
    local armory = GetArmoryHandle(self.teamNum)
    local constructor = GetConstructorHandle(self.teamNum)

    local function AddRef(ref, weight)
        if IsValid(ref) and IsAlive(ref) then
            AddWeightedPosition(accum, GetPosition(ref), weight)
        end
    end

    AddRef(recycler, IsValid(recycler) and (IsDeployed(recycler) and 6.0 or 5.0) or 0.0)
    AddRef(factory, IsValid(factory) and (IsDeployed(factory) and 4.5 or 3.0) or 0.0)
    AddRef(armory, 2.0)

    -- Remote silos/outposts must not drag the centre: only buildings near the recycler count
    -- (or near the current centre while there is no recycler).
    local anchorPos = nil
    if IsValid(recycler) then anchorPos = GetPosition(recycler) else anchorPos = self.baseCenter end
    local maxCenterDist = self.Config.baseCenterBuildingRadius or 250.0

    for _, obj in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
        if IsValid(obj) and IsAlive(obj) and IsBuilding(obj)
            and (not anchorPos or GetDistance(obj, anchorPos) <= maxCenterDist) then
            local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
            local weight = 1.0
            if cls == utility.ClassLabel.POWERPLANT or cls == utility.ClassLabel.SCRAP_SILO then
                weight = 0.75
            elseif cls == utility.ClassLabel.SUPPLY_DEPOT or cls == utility.ClassLabel.REPAIR_DEPOT then
                weight = 0.9
            end
            AddRef(obj, weight)
        end
    end

    if accum.weight <= 0.0 then
        AddRef(constructor, 1.5)
    end

    if accum.weight <= 0.0 then
        return self.baseCenter
    end

    local center = SetVector(accum.x / accum.weight, accum.y / accum.weight, accum.z / accum.weight)
    center.y = GetTerrainHeight(center.x, center.z)

    local previousCenter = self.baseCenter and CopyVector(self.baseCenter) or nil
    self.baseCenter = center
    self.basePositions = self.basePositions or {}
    self.basePositions.center = CopyVector(center)
    if IsValid(recycler) then self.basePositions.recycler = CopyVector(GetPosition(recycler)) end
    if IsValid(factory) then self.basePositions.factory = CopyVector(GetPosition(factory)) end
    if previousCenter then
        self:RefreshPlannedBaseStructures(previousCenter, center)
    end

    return self.baseCenter
end

function aiCore.Team:GetBaseCenter(force)
    return self:UpdateBaseCenter(force)
end

function aiCore.Team:GetBaseReference(force)
    local recycler = GetRecyclerHandle(self.teamNum)
    if IsValid(recycler) then return recycler end

    local factory = GetFactoryHandle(self.teamNum)
    if IsValid(factory) then return factory end

    return self:GetBaseCenter(force)
end

function aiCore.Team:UpdateOffensiveRetaliation()
    if self.Config.offensiveRetaliation == false then return end

    self.offensiveRetaliationTimer = (self.offensiveRetaliationTimer or 0.0) + GetTimeStep()
    if self.offensiveRetaliationTimer < 0.5 then return end
    self.offensiveRetaliationTimer = 0.0

    local now = GetTime()
    local retaliationCooldown = aiCore.GetRetaliationCooldown()
    local cmdPriority = GetCommandableAttackPriority()
    for _, u in ipairs(self.combatUnits) do
        if IsValid(u) and IsAlive(u) and u ~= self.commander then -- aiCommander picks its fights
            local cls = string.lower(utility.CleanString(GetClassLabel(u)))
            if string.find(cls, "wingman") or string.find(cls, "walker") then
                local state = self.offensiveRetaliation[u]
                if not state then
                    state = {
                        lastAmmo = GetCurAmmo(u),
                        lastHealth = GetCurHealth(u),
                        nextRetaliateTime = 0.0
                    }
                    self.offensiveRetaliation[u] = state
                end

                aiCore.StepOffensiveRetaliation(u, self.teamNum, state, now, retaliationCooldown, cmdPriority)
            end
        end
    end

    for h, _ in pairs(self.offensiveRetaliation) do
        if not IsValid(h) or not IsAlive(h) then
            self.offensiveRetaliation[h] = nil
        end
    end
end

function aiCore.Team:SetStrategy(stratName)
    if self.strategyLocked then self._strategyReason = nil; return end

    local appliedName = stratName
    local strat = aiCore.Strategies[stratName]
    if not strat then
        strat = aiCore.Strategies.Balanced
        appliedName = "Balanced"
    end
    local previous = self.strategy
    self.strategy = appliedName
    if previous ~= appliedName then
        self.strategySince = GetTime()
        -- One line per switch in the game log (BZLogger.txt), so players can see what the AI
        -- chose and why without turning on aiCore.Debug.
        print(string.format("aiCore: team %d strategy %s -> %s (%s)", self.teamNum or -1,
            tostring(previous or "none"), appliedName, self._strategyReason or "set by mission"))
    end
    self._strategyReason = nil
    if not self._applyingFsmStrategy then
        self.baseStrategy = appliedName
    end

    -- Reset Lists
    self.recyclerBuildList = {}
    self.factoryBuildList = {}
    self.recyclerMgr.queue = {}
    self.factoryMgr.queue = {}

    -- Populate Build Lists. The built-in aiCore.Strategies tables come from aiSpecial, where
    -- aiRecProd/aiFacProd built the END of each array first (ByPriorityDesc): scavengers before
    -- scouts and turrets, line tanks before howitzers. Producer queues here build the LOWEST
    -- priority first, so number those arrays from the back. Custom strategies and maintain
    -- lists (SetCustomStrategy / SetMaintainList) are written front-first and keep i.
    local fromBack = string.sub(appliedName, 1, 10) ~= "__custom__"
    local function ListPriority(i, count)
        if fromBack then return count - i + 1 end
        return i
    end

    -- Recycler List
    for i = #strat.Recycler, 1, -1 do
        local unitType = strat.Recycler[i]
        local odf = aiCore.Units[self.faction][unitType]
        if odf then
            self:AddUnitToBuildList(self.recyclerBuildList, odf, ListPriority(i, #strat.Recycler), unitType, "recycler")
        end
    end

    -- Types only a Recycler builds (stock ODF buildItems); a Factory entry would never complete.
    local recyclerOnlyTypes = {
        scout = true,
        turret = true,
        scavenger = true,
        constructor = true,
        factory = true,
        armory = true
    }

    -- Factory List
    for i = #strat.Factory, 1, -1 do
        local unitType = strat.Factory[i]
        local odf = aiCore.Units[self.faction][unitType]
        if odf then
            if recyclerOnlyTypes[unitType] then
                -- Keep recycler-only units off the factory list, even if templates include them.
                local priority = ListPriority(i, #strat.Factory) + #strat.Recycler
                while self.recyclerBuildList[priority] do
                    priority = priority + 1
                end
                self:AddUnitToBuildList(self.recyclerBuildList, odf, priority, unitType, "recycler")
            else
                self:AddUnitToBuildList(self.factoryBuildList, odf, ListPriority(i, #strat.Factory), unitType, "factory")
            end
        end
    end

    self:LinkLiveUnitsToBuildLists()
    self:AdoptPendingProducerJobs()

    self.strategyHistory = self.strategyHistory or {}
    if #self.strategyHistory == 0 or self.strategyHistory[#self.strategyHistory] ~= appliedName then
        table.insert(self.strategyHistory, appliedName)
        if #self.strategyHistory > 6 then
            table.remove(self.strategyHistory, 1)
        end
    end

    if aiCore.Debug then print("Team " .. self.teamNum .. " strategy set to " .. appliedName) end
end

-- SetStrategy wipes the shadow queues and slot handles. Jobs already waiting in (or issued
-- from) the integrated producer must be re-attached to the matching new slot, otherwise
-- CheckBuildList sees every slot unfilled and queues the whole composition a second time.
-- Pending jobs the new composition does not want are dropped; issued orders cannot be undone.
-- Fresh build lists start empty; give each slot a live unit of its ODF (one AllCraft pass,
-- as aiRecProd/aiFacProd RecoverMissingUnits did), so a strategy change does not queue the
-- whole composition again on top of the army that already exists.
function aiCore.Team:LinkLiveUnitsToBuildLists()
    local lists = { self.recyclerBuildList, self.factoryBuildList }
    local free = {}
    for _, list in ipairs(lists) do
        local priorities = {}
        for p in pairs(list) do priorities[#priorities + 1] = p end
        table.sort(priorities)
        for _, p in ipairs(priorities) do
            if not IsValid(list[p].handle) then free[#free + 1] = list[p] end
        end
    end
    if #free == 0 then return end
    for h in AllCraft() do
        if IsValid(h) and IsAlive(h) and GetTeamNum(h) == self.teamNum then
            for i, item in ipairs(free) do
                if IsOdf(h, item.odf) then
                    item.handle = h
                    table.remove(free, i)
                    break
                end
            end
            if #free == 0 then return end
        end
    end
end

function aiCore.Team:AdoptPendingProducerJobs()
    local teamNum = self.teamNum
    local used = {}
    local function slotFor(list, odf)
        local priorities = {}
        for p in pairs(list) do priorities[#priorities + 1] = p end
        table.sort(priorities)
        for _, p in ipairs(priorities) do
            local key = tostring(list) .. ":" .. tostring(p)
            if not used[key] and list[p].odf == odf and not IsValid(list[p].handle) then
                used[key] = true
                return p
            end
        end
        return nil
    end
    local function adopt(job)
        local data = job and job.data
        if not data or data.source ~= "aiCore" or data.type ~= "unit" then return nil end
        local isRecycler = data.producer == "recycler"
        local list = isRecycler and self.recyclerBuildList or self.factoryBuildList
        local mgr = isRecycler and self.recyclerMgr or self.factoryMgr
        local p = slotFor(list, job.odf)
        if not p then return false end
        local item = list[p]
        data.priority = p
        data.account = item.account
        table.insert(mgr.queue, { odf = item.odf, priority = p, account = item.account,
            category = item.category, producer = item.producer, queuedAt = GetTime() })
        return true
    end

    -- Issued orders first: they cannot be cancelled, so they claim their slot.
    for proc, active in pairs(producer.Orders or aiCore.EmptyList) do
        if producer.GetOrderTeam(proc, active) == teamNum then
            adopt((type(active) == "table" and active.job) or active)
        end
    end
    local queue = producer.Queue[teamNum]
    if queue then
        for i = #queue, 1, -1 do
            if adopt(queue[i]) == false then table.remove(queue, i) end
        end
        producer.SortQueue(teamNum, self)
    end
end

function aiCore.Team:SetCustomStrategy(stratData, locked)
    self.strategyLocked = false -- Temporarily unlock to apply
    aiCore.Strategies["__custom__" .. self.teamNum] = stratData
    self:SetStrategy("__custom__" .. self.teamNum)
    if locked ~= nil then self.strategyLocked = locked end
end

function aiCore.Team:SetMaintainList(recyclerUnits, factoryUnits, locked)
    local strat = { Recycler = {}, Factory = {} }

    -- Priority is the order of unit types in these arrays, so iterate in a stable (sorted)
    -- order; pairs() order would reshuffle build priorities per run and per save/load.
    local function appendSorted(units, out)
        if not units then return end
        local names = {}
        for unitType in pairs(units) do names[#names + 1] = unitType end
        table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
        for _, unitType in ipairs(names) do
            for i = 1, units[unitType] do table.insert(out, unitType) end
        end
    end
    appendSorted(recyclerUnits, strat.Recycler)
    appendSorted(factoryUnits, strat.Factory)

    self:SetCustomStrategy(strat, locked)
end

function aiCore.Team:AddUnitToBuildList(list, odf, priority, category, producerType)
    list[priority] = {
        odf = odf,
        priority = priority,
        handle = nil,
        category = category,
        producer = producerType,
        account = self:GetBuildAccountForUnit(category, odf, producerType)
    }
end

function aiCore.Team:AddBuilding(odf, path, priority)
    local placementOptions = { includePlannedPower = true }
    local placementOk, placementReason = self:ValidateBuildingPlacement(odf, path, placementOptions)
    if not placementOk and placementReason ~= "power" then
        local relocated = self:FindAlternateBuildingPlacement(odf, path, placementOptions)
        if relocated then
            path = relocated
            placementOk = true
            placementReason = nil
        end
    end
    if not placementOk then
        if aiCore.Debug then
            print("aiCore: Team " .. self.teamNum .. " rejected building " .. tostring(odf)
                .. " (" .. tostring(placementReason) .. ")")
        end
        return false, placementReason
    end

    if priority == nil then
        -- Default to the lowest priority (built after everything already planned) so explicit
        -- scripted priorities remain dominant. Lower numbers are built first.
        local hasPriority = false
        local highestPriority = 1
        for p, _ in pairs(self.buildingList) do
            if type(p) == "number" then
                if not hasPriority or p > highestPriority then
                    highestPriority = p
                end
                hasPriority = true
            end
        end
        priority = hasPriority and (highestPriority + 1) or 1
    else
        while self.buildingList[priority] do
            priority = priority + 1
        end
    end

    self.buildingList[priority] = {
        odf = odf,
        priority = priority,
        path = path,
        handle = nil,
        account = self:GetBuildAccountForBuilding(odf)
    }
    return true, nil
end

-- Enhanced terrain validation (from pilotMode.lua)
-- Checks multiple points around a position to ensure area is flat enough
function aiCore.IsAreaFlat(centerPos, radius, checkPoints, flatThreshold, flatPercentage)
    -- Defaults for building placement
    radius = radius or 10
    checkPoints = checkPoints or 8
    flatThreshold = flatThreshold or 0.966  -- cos(15°) - strict for buildings
    flatPercentage = flatPercentage or 0.75 -- 75% of points must be flat

    -- Check center point first
    local centerHeight, centerNormal = GetTerrainHeightAndNormal(centerPos)
    if centerNormal.y < flatThreshold then
        return false, 0.0
    end

    -- Check points in a circle around center
    local flatPoints = 1 -- Center is flat
    local totalPoints = 1 + checkPoints

    for i = 0, checkPoints - 1 do
        local angle = (i / checkPoints) * 2 * math.pi
        local x = centerPos.x + radius * math.cos(angle)
        local z = centerPos.z + radius * math.sin(angle)
        local testPos = SetVector(x, centerPos.y, z)

        local height, normal = GetTerrainHeightAndNormal(testPos)

        if normal.y >= flatThreshold then
            flatPoints = flatPoints + 1
        end
    end

    local actualFlatPercentage = flatPoints / totalPoints
    local isFlat = actualFlatPercentage >= flatPercentage

    return isFlat, actualFlatPercentage
end

local function ResolveBuildingPosition(reference)
    if reference == nil then return nil end
    if type(reference) == "string" then
        return paths.GetPosition(reference, 0)
    end
    if IsMatrixLike(reference) then
        return MatrixToPosition(reference)
    end
    if IsVectorLike(reference) then
        return reference
    end
    if IsValid(reference) then
        return GetPosition(reference)
    end
    return nil
end

local function BuildRelocatedReference(reference, position)
    if IsMatrixLike(reference) then
        local facing = SetVector(SafeField(reference, "front_x") or 0.0, 0.0, SafeField(reference, "front_z") or 1.0)
        if math.abs(facing.x) + math.abs(facing.z) < 0.001 then
            facing = aiCore.VecFacing.N
        end
        return aiCore.BuildDirectionalMatrix(position, Normalize(facing))
    end
    return position
end

function aiCore.Team:GetBuildingPlacementRadius(odf)
    local meta = aiCore.GetOdfMeta(odf)
    local collisionRadius = (meta and meta.collisionRadius) or 0.0
    local padding = (self.Config and self.Config.buildingPlacementPadding) or 10.0
    local minimum = (self.Config and self.Config.buildingPlacementMinRadius) or 14.0
    return math.max(minimum, collisionRadius + padding)
end

function aiCore.Team:IsFriendlyTeam(otherTeam)
    if otherTeam == self.teamNum then return true end
    if IsTeamAllied then
        local ok, allied = pcall(IsTeamAllied, self.teamNum, otherTeam)
        if ok and allied then return true end
    end
    return false
end

function aiCore.Team:BuildingRequiresPower(odf)
    local meta = aiCore.GetOdfMeta(odf)
    local cls = meta and meta.classLabel or ""
    return cls == "commtower"
        or cls == utility.ClassLabel.TURRET
        or string.find(cls, "shield", 1, true) ~= nil
end

function aiCore.Team:HasBuildingPower(position, includePlanned)
    if not position then return false end

    for teamNum = 0, 15 do
        if self:IsFriendlyTeam(teamNum) then
            for _, obj in ipairs(aiCore.GetCachedTeamTargets(teamNum)) do
                if IsValid(obj) and IsAlive(obj)
                    and string.lower(utility.CleanString(GetClassLabel(obj))) == utility.ClassLabel.POWERPLANT then
                    local range = self:GetPowerRange(GetOdf(obj))
                    if DistanceBetweenRefs(position, obj) < range then
                        return true
                    end
                end
            end
        end
    end

    if includePlanned then
        for _, building in pairs(self.buildingList or aiCore.EmptyList) do
            local meta = aiCore.GetOdfMeta(building.odf)
            if meta and meta.classLabel == utility.ClassLabel.POWERPLANT then
                local plannedPos = ResolveBuildingPosition(building.path)
                if plannedPos and DistanceBetweenRefs(position, plannedPos) < self:GetPowerRange(building.odf) then
                    return true
                end
            end
        end
    end

    return false
end

function aiCore.Team:IsBuildingPlacementBlocker(obj, ignoredObject)
    if not IsValid(obj) or obj == ignoredObject then return false end
    local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
    return IsBuilding(obj)
        or cls == utility.ClassLabel.SCRAP
        or cls == utility.ClassLabel.SIGN
        or cls == utility.ClassLabel.POWERUP_GENERIC
        or cls == utility.ClassLabel.DROPOFF
        or cls == utility.ClassLabel.TURRET
        or cls == utility.ClassLabel.TURRET_TANK
end

function aiCore.Team:ValidateBuildingTerrain(odf, position)
    if not position then return false, "missing-position" end

    local radius = self:GetBuildingPlacementRadius(odf)
    local step = math.max(2.0, self.Config.buildingPlacementSampleStep or 10.0)
    local maxSlope = math.max(0.0, self.Config.buildingPlacementMaxSlopeDegrees or 15.0)
    local normalThreshold = math.cos(math.rad(maxSlope))
    local maxFloorSeparation = self.Config.buildingPlacementMaxFloorSeparation or 1.5
    local heights = {}
    local minHeight = math.huge
    local maxHeight = -math.huge
    local sum = 0.0
    local sumSquares = 0.0

    local offsets = { 0.0 }
    local distance = step
    while distance < radius do
        table.insert(offsets, distance)
        table.insert(offsets, -distance)
        distance = distance + step
    end
    table.insert(offsets, radius)
    table.insert(offsets, -radius)

    for _, xOffset in ipairs(offsets) do
        for _, zOffset in ipairs(offsets) do
            local sample = SetVector(position.x + xOffset, position.y, position.z + zOffset)
            local ok, height, normal = pcall(GetTerrainHeightAndNormal, sample)
            if not ok or type(height) ~= "number" or not normal then
                return false, "blocked-terrain"
            end
            if (normal.y or 0.0) < normalThreshold then
                return false, "terrain-slope"
            end

            if GetFloorHeightAndNormal and maxFloorSeparation >= 0.0 then
                local floorOk, floorHeight = pcall(GetFloorHeightAndNormal, sample)
                if floorOk and type(floorHeight) == "number"
                    and math.abs(floorHeight - height) > maxFloorSeparation then
                    return false, "blocked-floor"
                end
            end

            table.insert(heights, height)
            sum = sum + height
            sumSquares = sumSquares + (height * height)
            minHeight = math.min(minHeight, height)
            maxHeight = math.max(maxHeight, height)
        end
    end

    local count = #heights
    if count == 0 then return false, "blocked-terrain" end
    local variance = math.max(0.0, (sumSquares / count) - ((sum / count) ^ 2))
    local stdDev = math.sqrt(variance)
    if stdDev > (self.Config.buildingPlacementMaxHeightStdDev or 1.0)
        or (maxHeight - minHeight) > (self.Config.buildingPlacementMaxHeightDelta or 3.0) then
        return false, "terrain-flatness"
    end

    return true, nil
end

function aiCore.Team:ValidateBuildingPlacement(odf, reference, options)
    if self.Config and self.Config.enforcePlayerBuildingRules == false then return true, nil end
    options = options or {}
    local position = ResolveBuildingPosition(reference)
    if not position then return false, "missing-position" end

    local terrainOk, terrainReason = self:ValidateBuildingTerrain(odf, position)
    if not terrainOk then return false, terrainReason end

    local footprint = self:GetBuildingPlacementRadius(odf)
    for priority, building in pairs(self.buildingList or aiCore.EmptyList) do
        if priority ~= options.ignorePriority and not IsValid(building.handle) then
            local otherPos = ResolveBuildingPosition(building.path)
            if otherPos then
                local separation = footprint + self:GetBuildingPlacementRadius(building.odf)
                if DistanceBetweenRefs(position, otherPos) < separation then
                    return false, "planned-obstruction"
                end
            end
        end
    end

    for obj in ObjectsInRange(footprint + 30.0, position) do
        if self:IsBuildingPlacementBlocker(obj, options.ignoreObject) then
            local otherMeta = aiCore.GetOdfMeta(GetOdf(obj))
            local otherRadius = math.max(4.0, (otherMeta and otherMeta.collisionRadius) or 0.0)
            if GetDistance(obj, position) < footprint + otherRadius then
                return false, "object-obstruction"
            end
        end
    end

    if self:BuildingRequiresPower(odf) and not self:HasBuildingPower(position, options.includePlannedPower) then
        return false, "power"
    end

    return true, nil
end

function aiCore.Team:FindAlternateBuildingPlacement(odf, reference, options)
    options = options or {}
    local origin = options.searchFrom or ResolveBuildingPosition(reference)
    if not origin then return nil end

    local maxRadius = self.Config.buildingPlacementRelocationRadius or 100.0
    local step = math.max(12.0, self:GetBuildingPlacementRadius(odf))
    for distance = step, maxRadius, step do
        for angle = 0, 330, 30 do
            local radians = math.rad(angle)
            local x = origin.x + math.cos(radians) * distance
            local z = origin.z + math.sin(radians) * distance
            local candidate = SetVector(x, GetTerrainHeight(x, z), z)
            local candidateReference = BuildRelocatedReference(reference, candidate)
            local ok = self:ValidateBuildingPlacement(odf, candidateReference, options)
            if ok then return candidateReference end
        end
    end

    return nil
end

-- Find optimal location for silo near scrap (enhanced from pilotMode)
function aiCore.Team:FindOptimalSiloLocation(minDist, maxDist)
    minDist = minDist or self.Config.siloMinDistance or 250.0
    maxDist = maxDist or self.Config.siloMaxDistance or 450.0
    maxDist = math.max(maxDist, 500.0) -- Ensure broad search around base.
    if minDist > maxDist then
        local t = minDist
        minDist = maxDist
        maxDist = t
    end

    local recycler = GetRecyclerHandle(self.teamNum)
    local recPos = self:GetBaseCenter(true) or (IsValid(recycler) and GetPosition(recycler) or nil)
    if not recPos then return nil end
    local bestPos = nil
    local bestScrapDensity = 0
    local scrapScanRadius = 120
    local candidates = {}

    -- Primary candidates: positions near scrap clusters within a broad radius.
    local scrapCount = 0
    for obj in ObjectsInRange(maxDist, recPos) do
        if string.lower(utility.CleanString(GetClassLabel(obj))) == "scrap" then
            scrapCount = scrapCount + 1
            if scrapCount % 2 == 0 then
                local sPos = GetPosition(obj)
                table.insert(candidates, GetPositionNear(sPos, 25, 70))
            end
        end
    end

    -- Fallback ring samples to avoid dead-ends on sparse maps.
    for angle = 0, 345, 15 do
        local dist = minDist + math.random() * (maxDist - minDist)
        local rad = math.rad(angle)
        table.insert(candidates, SetVector(
            recPos.x + math.cos(rad) * dist,
            recPos.y,
            recPos.z + math.sin(rad) * dist
        ))
    end

    for _, testPos in ipairs(candidates) do
        local distToRec = DistanceBetweenRefs(testPos, recPos)
        if distToRec >= minDist and distToRec <= maxDist then
            testPos.y = GetTerrainHeight(testPos.x, testPos.z)
            local isFlat = aiCore.IsAreaFlat(testPos, 20, 6, 0.940, 0.70)
            if isFlat then
                local totalScrapValue = 0
                for obj in ObjectsInRange(scrapScanRadius, testPos) do
                    if string.lower(utility.CleanString(GetClassLabel(obj))) == "scrap" then
                        local d = GetDistance(obj, testPos)
                        local weight = 1.0 - (d / scrapScanRadius)
                        if d < 30.0 then weight = weight + 0.35 end -- Favor dense clusters.
                        totalScrapValue = totalScrapValue + weight
                    end
                end

                if totalScrapValue > bestScrapDensity then
                    bestScrapDensity = totalScrapValue
                    bestPos = testPos
                end
            end
        end
    end

    if aiCore.Debug and bestPos then
        print("Team " .. self.teamNum .. " found silo location with scrap density: " .. bestScrapDensity)
    end

    return bestPos
end

-- Check if building position has proper spacing from existing buildings
function aiCore.Team:CheckBuildingSpacing(odf, position, minSpacing)
    minSpacing = minSpacing or 85 -- Safer default for larger structures

    -- 1. Check against existing buildings in buildingList
    for _, building in pairs(self.buildingList) do
        if building.path and DistanceBetweenRefs(position, building.path) < minSpacing then
            return false, "Too close to planned building"
        end
        if IsValid(building.handle) and DistanceBetweenRefs(position, building.handle) < minSpacing then
            return false, "Too close to existing building"
        end
    end

    -- 2. Check against all buildings in range
    for obj in ObjectsInRange(minSpacing, position) do
        if IsBuilding(obj) and GetTeamNum(obj) == self.teamNum then
            -- Same type strict spacing
            if IsOdf(obj, odf) then
                return false, "Same type too close"
            end
            -- General crowding
            if GetDistance(obj, position) < (minSpacing * 0.8) then
                return false, "Area too crowded"
            end
        end
    end

    return true, "OK"
end

-- Get power range from ODF
function aiCore.Team:GetPowerRange(odf)
    local h = OpenODF(odf)
    if not h then return 200.0 end -- Default
    local range, found = GetODFFloat(h, "PowerPlantClass", "powerRange", 200.0)
    if found then return range end
    -- Several campaign ODFs use the older powerRadius spelling.
    range, found = GetODFFloat(h, "PowerPlantClass", "powerRadius", 200.0)
    return found and range or 200.0
end

-- Find a flat location for a base building
function aiCore.Team:FindFlatBaseLocation(odf, minDist, maxDist, spacing)
    local recycler = GetRecyclerHandle(self.teamNum)
    local recPos = self:GetBaseCenter(true) or (IsValid(recycler) and GetPosition(recycler) or nil)
    if not recPos then return nil end

    -- Relaxed loop: try to find a spot, increasing distance if needed
    local currentMax = maxDist
    local attempts = 0
    while attempts < 3 do
        for angle = 0, 360, 20 do
            local dist = minDist + math.random() * (currentMax - minDist)
            local rad = math.rad(angle)
            local testPos = SetVector(
                recPos.x + math.cos(rad) * dist,
                recPos.y,
                recPos.z + math.sin(rad) * dist
            )
            testPos.y = GetTerrainHeight(testPos.x, testPos.z)

            -- Check flatness and spacing
            local isFlat, _ = aiCore.IsAreaFlat(testPos, 15, 8, 0.95, 0.75)
            if isFlat then
                local ok, _ = self:CheckBuildingSpacing(odf, testPos, spacing)
                if ok then
                    return testPos
                end
            end
        end
        -- If not found, expand search
        minDist = currentMax
        currentMax = currentMax + 100
        attempts = attempts + 1
    end

    return nil
end

-- Base Planning Functions

function aiCore.Team:PlanPowerPlant(priority)
    local powerKey = aiCore.DetectWorldPower()
    local powerOdf = aiCore.Units[self.faction][powerKey] or aiCore.Units[self.faction].sPower
    local pos = self:FindFlatBaseLocation(powerOdf, 80, 150, 60)
    if pos then
        return self:AddBuilding(powerOdf, pos, priority)
    end
    return false
end

function aiCore.Team:PlanHangar(priority)
    local odf = aiCore.Units[self.faction].hangar
    local pos = self:FindFlatBaseLocation(odf, 130, 260, 120)
    if pos then
        return self:AddBuilding(odf, pos, priority)
    end
    return false
end

function aiCore.Team:PlanSupplyDepot(priority)
    local odf = aiCore.Units[self.faction].supply
    local pos = self:FindFlatBaseLocation(odf, 120, 240, 110)
    if pos then
        return self:AddBuilding(odf, pos, priority)
    end
    return false
end

function aiCore.Team:PlanCommTower(priority)
    local odf = aiCore.Units[self.faction].commTower
    local powerOdf = aiCore.Units[self.faction][aiCore.DetectWorldPower()] or aiCore.Units[self.faction].sPower
    local range = self:GetPowerRange(powerOdf)

    -- 1. Find existing power
    -- Nearest power plant to the base centre, not whichever the cache lists first.
    local powerPlant = nil
    local bestPowerDist = math.huge
    local baseCenter = self:GetBaseCenter()
    for _, obj in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
        if IsValid(obj) and IsAlive(obj)
            and (string.lower(utility.CleanString(GetClassLabel(obj))) == "powerplant" or IsOdf(obj, powerOdf)) then
            local d = baseCenter and DistanceBetweenRefs(obj, baseCenter) or 0.0
            if not powerPlant or d < bestPowerDist then
                powerPlant = obj
                bestPowerDist = d
            end
        end
    end

    if not powerPlant then
        -- Check if a power plant is already in the build list
        local powerPlanned = false
        for _, b in pairs(self.buildingList) do
            if b.odf == powerOdf then
                powerPlanned = true; break
            end
        end

        if not powerPlanned then
            if aiCore.Debug then print("Team " .. self.teamNum .. ": No power for Comm Tower. Planning power.") end
            self:PlanPowerPlant(priority - 1)
        end
        return false -- Wait for power to be built or planned
    end

    -- 2. Find spot near powerPlant
    local centerPos = GetPosition(powerPlant)
    local recycler = GetRecyclerHandle(self.teamNum)
    local recPos = IsValid(recycler) and GetPosition(recycler) or centerPos

    for angle = 0, 360, 30 do
        local rad = math.rad(angle)
        local dist = 30 + math.random() * (range - 60)
        local testPos = SetVector(
            centerPos.x + math.cos(rad) * dist,
            centerPos.y,
            centerPos.z + math.sin(rad) * dist
        )
        testPos.y = GetTerrainHeight(testPos.x, testPos.z)

        local isFlat, _ = aiCore.IsAreaFlat(testPos, 12, 8, 0.95, 0.75)
        if isFlat then
            local ok, _ = self:CheckBuildingSpacing(odf, testPos, 70)
            if ok then
                return self:AddBuilding(odf, testPos, priority)
            end
        end
    end
    return false
end

function aiCore.Team:PlanBarracks(priority)
    local odf = aiCore.Units[self.faction].barracks
    local pos = self:FindFlatBaseLocation(odf, 80, 150, 60)
    if pos then
        return self:AddBuilding(odf, pos, priority)
    end
    return false
end

function aiCore.Team:PlanHQ(priority)
    local odf = aiCore.Units[self.faction].hq
    local pos = self:FindFlatBaseLocation(odf, 150, 250, 100)
    if pos then
        return self:AddBuilding(odf, pos, priority)
    end
    return false
end

function aiCore.Team:HasBuilding(typeKey)
    local odf = aiCore.Units[self.faction][typeKey]
    if not odf then return false end

    -- Check planned
    for _, b in pairs(self.buildingList) do
        if b.odf == odf then return true end
    end

    -- Check existing
    for _, obj in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
        if IsOdf(obj, odf) then
            return true
        end
    end

    return false
end

local NOT_A_FIGHTER = { scavenger = true, constructionrig = true, tug = true, recycler = true, factory = true,
    armory = true, minelayer = true, apc = true }
local function IsFighter(h)
    return IsValid(h) and IsAlive(h) and IsCraft(h) and IsAliveAndPilot(h)
        and not NOT_A_FIGHTER[string.lower(utility.CleanString(GetClassLabel(h) or ""))]
end

-- Player rules: how many fighters the team is short of while enemy fighters are at its Recycler.
-- 0 when nobody is there or its own units and turrets match them.
function aiCore.Team:MissingDefenders()
    if not self.Config.humanRules then return 0 end
    local now = GetTime()
    if self.missingDefendersAt and now >= self.missingDefendersAt and now < self.missingDefendersAt + 1.0 then
        return self.missingDefenders
    end
    self.missingDefendersAt, self.missingDefenders = now, 0
    local recycler = GetRecyclerHandle(self.teamNum)
    if not IsValid(recycler) then return 0 end
    local foes, own = 0, 0
    for enemy = 1, 15 do
        if not self:IsFriendlyTeam(enemy) then
            for _, h in ipairs(aiCore.GetCachedTeamCraft(enemy)) do
                if IsFighter(h) and GetDistance(h, recycler) < aiCore.Constants.BASE_EMERGENCY_RADIUS then
                    foes = foes + 1
                end
            end
        end
    end
    if foes > 0 then
        for _, h in ipairs(aiCore.GetCachedTeamCraft(self.teamNum)) do
            if IsFighter(h) then own = own + 1 end
        end
        self.missingDefenders = math.max(0, math.min(foes, aiCore.Constants.BASE_EMERGENCY_MAX) - own)
    end
    if (self.missingDefenders > 0) ~= (self.baseEmergency == true) then
        self.baseEmergency = self.missingDefenders > 0
        print(string.format("aiCore: Team %d base emergency %s (%d enemies, %d fighters)", self.teamNum,
            self.baseEmergency and "on" or "over", foes, own))
    end
    return self.missingDefenders
end

-- Orders a unit past the queue. kind marks the order: "emergency" or "special".
function producer.OrderNow(team, builder, name, odf, kind)
    Build(builder, odf)
    producer.Orders[builder] = { issuedAt = GetTime(), team = team.teamNum,
        baseCount = producer.CountNearbyOdf(builder, odf, team.teamNum),
        job = { odf = odf, data = { producer = name, type = "unit", priority = 0, [kind] = true } } }
end

-- A silo away from the base is the first thing a player goes for: each gets one turret.
function aiCore.Team:SiloWithoutTurret()
    local recycler = GetRecyclerHandle(self.teamNum)
    local siloOdf = (aiCore.Units[self.faction] or aiCore.EmptyList).silo
    if not siloOdf or not IsValid(recycler) then return nil end
    self.siloTurrets = self.siloTurrets or {}
    for _, h in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
        if IsValid(h) and IsAlive(h) and IsOdf(h, siloOdf)
            and GetDistance(h, recycler) > aiCore.Constants.SILO_TURRET_DISTANCE then
            local turret = self.siloTurrets[h]
            if not (turret and IsValid(turret) and IsAlive(turret)) then return h end
        end
    end
    return nil
end

-- Where this turret belongs: at the silo it guards, on the enemy's side; nil sends it to the base ring.
function aiCore.Team:GetTurretPost(turret)
    if not self.Config.humanRules then return nil end
    local silo
    for s, t in pairs(self.siloTurrets or aiCore.EmptyList) do
        if t == turret and IsValid(s) and IsAlive(s) then silo = s end
    end
    if not silo then
        silo = self:SiloWithoutTurret()
        if not silo then return nil end
        self.siloTurrets[silo] = turret
        print("aiCore: Team " .. self.teamNum .. " turret goes to guard a silo")
    end
    local pos, enemy = GetPosition(silo), GetRecyclerHandle(self:GetPrimaryEnemyTeam())
    if not IsValid(enemy) then return pos end
    local e = GetPosition(enemy)
    local dx, dz = e.x - pos.x, e.z - pos.z
    local d = math.max(1.0, math.sqrt(dx * dx + dz * dz))
    local x, z = pos.x + dx / d * 45.0, pos.z + dz / d * 45.0
    return SetVector(x, GetTerrainHeight(x, z), z)
end

-- Player rules: units a plan needs that the strategy's lists do not hold: a turret for a silo, APCs
-- for a rush (self.wantedApcs, aiRush.lua). True while other production waits for the scrap.
function aiCore.Team:BuildSpecialOrder()
    if not self.Config.humanRules or self:IsReplacingFactory() then return false end
    if not IsValid(GetConstructorHandle(self.teamNum)) or GetPilot(self.teamNum) < 1 then return false end
    local scavengers = 0
    for _, h in ipairs(self.scavengers or aiCore.EmptyList) do
        if IsValid(h) and IsAlive(h) then scavengers = scavengers + 1 end
    end
    if scavengers < 3 then return false end
    local units = aiCore.Units[self.faction] or aiCore.EmptyList
    local army = self:CountArmy()
    local apcs = 0
    for _, h in ipairs(aiCore.GetCachedTeamCraft(self.teamNum)) do
        if units.apc and IsValid(h) and IsAlive(h) and IsOdf(h, units.apc) then apcs = apcs + 1 end
    end
    for _, want in ipairs({
        { army >= 2 and self:SiloWithoutTurret() ~= nil and not self:HasSpareTurret(), "recycler", units.turret },
        { army >= 4 and apcs < (self.wantedApcs or 0), "factory", units.apc },
    }) do
        local manager = want[2] == "factory" and self.factoryMgr or self.recyclerMgr
        local builder, odf = manager and manager.handle, want[3]
        if want[1] and odf and IsValid(builder) and IsDeployed(builder) and not IsBusy(builder)
            and not producer.Orders[builder] and self:CanIssueUnitByRules({ odf = odf, data = { special = true } }) then
            local cost = producer.GetOdfCosts(odf)
            if cost > GetScrap(self.teamNum) then return cost <= GetMaxScrap(self.teamNum) end
            producer.OrderNow(self, builder, want[2], odf, "special")
            print("aiCore: Team " .. self.teamNum .. " special order " .. odf)
            return true
        end
    end
    return false
end

-- A turret on its way that guards no silo yet will take the post itself.
function aiCore.Team:HasSpareTurret()
    local units, busy = aiCore.Units[self.faction] or aiCore.EmptyList, {}
    for _, t in pairs(self.siloTurrets or aiCore.EmptyList) do busy[t] = true end
    for _, h in ipairs(aiCore.GetCachedTeamCraft(self.teamNum)) do
        if units.turret and IsValid(h) and IsAlive(h) and IsOdf(h, units.turret)
            and not busy[h] and not IsDeployed(h) then
            return true
        end
    end
    return false
end

-- True while a commander on foot waits at home for a tank, and scrap income is safe enough to buy it.
function aiCore.Team:CommanderNeedsTank()
    if not self.Config.humanRules or GetTime() >= (self.commanderTankWantedUntil or 0.0) then return false end
    if not IsValid(GetConstructorHandle(self.teamNum)) then return false end
    local scavengers = 0
    for _, h in ipairs(self.scavengers or aiCore.EmptyList) do
        if IsValid(h) and IsAlive(h) then scavengers = scavengers + 1 end
    end
    return scavengers >= 3
end

-- Orders a tank, or a scout when that is quicker, for a base under attack without defenders, and
-- a tank for a commander without one. True while all other production must wait for it.
function aiCore.Team:BuildEmergencyDefender()
    local missing = self:MissingDefenders()
    local forCommander = missing <= 0 and self:CommanderNeedsTank()
    if forCommander then missing = 1 end
    if missing <= 0 or GetPilot(self.teamNum) < 1 then return false end
    local units = aiCore.Units[self.faction] or aiCore.EmptyList
    local possible, counted = false, {}
    for _, choice in ipairs({ { "factory", units.tank }, { "factory", units.lighttank }, { "recycler", units.scout } }) do
        local manager = choice[1] == "factory" and self.factoryMgr or self.recyclerMgr
        local builder, odf = manager and manager.handle, choice[2]
        if odf and IsValid(builder) and IsDeployed(builder) and not (forCommander and choice[1] == "recycler") then
            possible = true
            local order = producer.Orders[builder]
            if order then
                if not counted[builder] and order.job and order.job.data and order.job.data.emergency then
                    counted[builder] = true -- the Factory is asked twice
                    missing = missing - 1
                end
                if missing <= 0 then return true end
            elseif not IsBusy(builder) and producer.GetOdfCosts(odf) <= GetScrap(self.teamNum) then
                producer.OrderNow(self, builder, choice[1], odf, "emergency")
                print("aiCore: Team " .. self.teamNum .. " emergency build " .. odf)
                return true
            end
        end
    end
    if not possible then return false end
    -- Saving up needs an income: without a scavenger one may still be bought.
    for _, h in ipairs(self.scavengers or aiCore.EmptyList) do
        if IsValid(h) and IsAlive(h) then return true end
    end
    return false
end

function aiCore.Team:PutsArmyFirst()
    return self.Config.humanRules or self.Config.armyFirst or false
end

-- Army first only: true until the first squad has marched. Having enough units is not enough:
-- the target may ask for more. After ARMY_HOLD_LIMIT the rest goes ahead anyway.
function aiCore.Team:HoldsExtrasForArmy()
    if not self:PutsArmyFirst() or self.firstSquadReady then return false end
    self.armyHoldSince = self.armyHoldSince or GetTime()
    if #(self.squads or aiCore.EmptyList) == 0
        and GetTime() - self.armyHoldSince < aiCore.Constants.ARMY_HOLD_LIMIT then
        return true
    end
    self.firstSquadReady = true
    return false
end

-- Units that wait while HoldsExtrasForArmy: they never join a squad. One turret is allowed.
function aiCore.Team:IsArmyExtra(odf)
    local units = aiCore.Units[self.faction]
    if not units or not odf then return false end
    if odf == units.turret then
        for _, h in ipairs(aiCore.GetCachedTeamCraft(self.teamNum)) do
            if IsValid(h) and IsAlive(h) and IsOdf(h, odf) then return true end
        end
        return false
    end
    return odf == units.apc or odf == units.minelayer or odf == units.howitzer
end

-- Living combat units (tanks, scouts, bombers, walkers), in a squad or not, and living extras
-- (turrets, APCs, minelayers, howitzers).
-- The one tank the team starts with, as a player does. Squads, raids and rescues leave it alone.
function aiCore.Team:SetCommander(h)
    self.commander = h
    RemoveFromList(self.pool, h)
    if self.wingmanMgr then self.wingmanMgr.wingmen[h] = nil end
    aiCore.TrySetTurbo(h, true)
end

function aiCore.Team:GetCommander()
    local h = self.commander
    if h and IsValid(h) and IsAliveAndPilot(h) and GetTeamNum(h) == self.teamNum then return h end
    return nil
end

function aiCore.Team:CountArmy()
    local units = aiCore.Units[self.faction] or aiCore.EmptyList
    local combat, extras = {}, {}
    for _, key in ipairs({ "scout", "tank", "lighttank", "rockettank", "bomber", "walker", "unique" }) do
        if units[key] then combat[string.lower(units[key])] = true end
    end
    for _, key in ipairs({ "turret", "apc", "minelayer", "howitzer" }) do
        if units[key] then extras[string.lower(units[key])] = true end
    end
    local army, extra = 0, 0
    for _, h in ipairs(aiCore.GetCachedTeamCraft(self.teamNum)) do
        if IsValid(h) and IsAlive(h) and h ~= self.commander then
            local odf = string.lower(utility.CleanString(GetOdf(h) or ""))
            if combat[odf] then army = army + 1 elseif extras[odf] then extra = extra + 1 end
        end
    end
    return army, extra
end

-- Army first: turrets and other extras grow with the army instead of taking its scrap.
function aiCore.Team:IsExtraOverBudget(odf)
    if not self:PutsArmyFirst() then return false end
    local units = aiCore.Units[self.faction]
    if not units or not odf then return false end
    if odf ~= units.turret and odf ~= units.apc and odf ~= units.minelayer and odf ~= units.howitzer then
        return false
    end
    local army, extra = self:CountArmy()
    return extra >= 1 + math.floor(army / aiCore.Constants.ARMY_PER_EXTRA)
end

-- Army first: gun towers and the Comm Tower take turns with new combat units (four for the first,
-- two more for each one after it). After ARMY_BUILDING_PAUSE the next goes ahead anyway.
function aiCore.Team:BaseWaitsForArmy()
    if not self:PutsArmyFirst() then return false end
    -- Standing ones only: a planned one must not raise the bar for itself.
    local units = aiCore.Units[self.faction] or aiCore.EmptyList
    local built = 0
    for _, obj in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
        if IsValid(obj) and IsAlive(obj) then
            for _, key in ipairs({ "commTower", "gunTower" }) do
                if units[key] and IsOdf(obj, units[key]) then built = built + 1 break end
            end
        end
    end
    if self.armyBuildingCount ~= built then
        self.armyBuildingCount, self.armyBuildingSince = built, GetTime()
    end
    return self:CountArmy() < 4 + 2 * built
        and GetTime() - self.armyBuildingSince < aiCore.Constants.ARMY_BUILDING_PAUSE
end

-- The buildings that BaseWaitsForArmy is about. The others keep the constructor busy meanwhile:
-- silos, the barracks, and the supply depot and hangar that the army repairs and rearms at.
function aiCore.Team:IsBaseExtra(odf)
    local units = aiCore.Units[self.faction]
    if not units or not odf then return false end
    for _, key in ipairs({ "commTower", "gunTower", "gunTower2", "sPower", "lPower", "wPower" }) do
        if units[key] == odf then return true end
    end
    return false
end

-- Player rules: out of pilots, and the Factory could go now if the scrap for a new one were there.
function aiCore.Team:WantsFactoryRecycled(factory, now)
    if GetPilot(self.teamNum) > aiCore.Constants.RECYCLE_FACTORY_PILOTS then return false end
    if now < (self.nextFactoryRecycle or 0.0) then return false end
    if not IsValid(factory) or not IsDeployed(factory) or IsBusy(factory) or producer.Orders[factory] then
        return false
    end
    local recycler = GetRecyclerHandle(self.teamNum)
    if not IsValid(recycler) or not IsDeployed(recycler) then return false end
    local odf = OpenODF(GetOdf(factory))
    if not odf or (GetODFInt(odf, "ProducerClass", "pilotHold", 0) or 0) < 2 then return false end
    return not self:IsBuildSiteThreatened(GetPosition(factory), aiCore.Constants.BUILD_THREAT_RADIUS)
end

-- True from the moment a Factory is packed up for recycling until the new one is built.
function aiCore.Team:IsReplacingFactory()
    return self.factoryRecycling ~= nil or GetTime() < (self.factoryRebuildUntil or 0.0)
end

-- Player rules: a Factory brings pilots with it, so a team that has run out packs it up, recycles
-- it and builds another, as players do. UpdateBaseMaintenance orders the new one. True while the
-- old one is on its way out.
function aiCore.Team:UpdateFactoryRecycling(factory, now)
    if not self.Config.humanRules then return false end
    local run = self.factoryRecycling
    if run then
        if run.handle ~= factory or not IsValid(factory) or not IsAlive(factory)
            or now - run.startedAt > aiCore.Constants.RECYCLE_FACTORY_TIMEOUT then
            self.factoryRecycling = nil
            return false
        end
        if IsDeployed(factory) then
            -- Deploy is a toggle: once more only after the packing had time to run.
            if now - run.packedAt > 12.0 then
                run.packedAt = now
                Deploy(factory)
            end
        elseif now - run.packedAt >= 4.0 and GetCurrentCommand(factory) ~= AiCommand.RECYCLE then
            SetCommand(factory, AiCommand.RECYCLE, 1)
        end
        return true
    end

    if IsValid(factory) then self.factoryRebuildUntil = nil end -- the new one is here
    if not self:WantsFactoryRecycled(factory, now) then return false end
    local odf = OpenODF(GetOdf(factory))
    -- The new one must be affordable at once.
    local cost = producer.GetOdfCosts(aiCore.Units[self.faction].factory)
    local refund = GetODFInt(odf, "GameObjectClass", "scrapValue", 0) or 0
    -- What the constructor is about to put up is paid from the same scrap.
    local building = self.constructorMgr and self.constructorMgr.activeJob
    if building and not IsBusy(self.constructorMgr.handle) then
        cost = cost + (producer.GetOdfCosts(building.odf) or 0)
    end
    if GetScrap(self.teamNum) + refund < cost then return false end

    self.nextFactoryRecycle = now + aiCore.Constants.RECYCLE_FACTORY_PAUSE
    self.factoryRecycling = { handle = factory, startedAt = now, packedAt = now }
    -- The refund must still be there when the replacement is ordered. Capped, like factory_first.
    self.factoryRebuildUntil = now + aiCore.Constants.FACTORY_FIRST_MAX
    if aiCore.Debug then print("Team " .. self.teamNum .. " recycles its Factory for new pilots.") end
    Deploy(factory)
    return true
end

function aiCore.Team:ExpandBase()
    if not self.Config.autoBuild then return end

    -- Level 1: Core Infrastructure
    if not self:HasBuilding("barracks") then
        if self:PlanBarracks(10) then return end
    end

    -- Army first: the rest costs three tanks' worth of scrap, so the first squad comes before it.
    if self:HoldsExtrasForArmy() then return end

    if not self:HasBuilding("supply") then -- ODF key is 'supply' in aiCore.Units
        if self:PlanSupplyDepot(12) then return end
    end

    -- An army that repairs and rearms at home is worth more than the Comm Tower.
    if self:PutsArmyFirst() and not self:HasBuilding("hangar") then
        if self:PlanHangar(14) then return end
    end

    if not self:HasBuilding("commTower") then -- ODF key is 'commTower'
        if self:PlanCommTower(15) then return end
    end

    -- Level 2: Advanced Infrastructure
    if not self:HasBuilding("hangar") then
        if self:PlanHangar(20) then return end
    end

    -- The HQ costs as much as six tanks and gives a skirmish team nothing.
    if not self:PutsArmyFirst() and not self:HasBuilding("hq") then
        if self:PlanHQ(30) then return end
    end
end

-- ANALYZE ENEMY COMPOSITION
function aiCore.Team:AnalyzeEnemy()
    local counts = { scout = 0, tank = 0, missile = 0, bomber = 0, heavy = 0, defense = 0, siege = 0, apc = 0 }

    local enemyTeam = self:GetPrimaryEnemyTeam()
    if enemyTeam < 0 then
        enemyTeam = (self.teamNum == 1) and 2 or 1
    end

    for _, h in ipairs(aiCore.GetCachedTeamCraft(enemyTeam)) do
        if IsValid(h) and IsAlive(h) then
            local odfName = GetOdf(h)
            local odf = OpenODF(odfName)
            if odf then
                local unitName = string.lower(utility.CleanString(GetODFString(odf, "GameObjectClass", "unitName", "")))
                local classLabel = string.lower(utility.CleanString(GetODFString(odf, "GameObjectClass", "classLabel", "")))

                if classLabel == "wingman" then
                    if string.find(unitName, "scout") or string.find(unitName, "fighter") then
                        counts.scout = counts.scout + 1
                    elseif string.find(unitName, "rocket") or string.find(unitName, "missile") then
                        counts.missile = counts.missile + 1
                    elseif string.find(unitName, "bomber") then
                        counts.bomber = counts.bomber + 1
                    elseif string.find(unitName, "tank") or string.find(unitName, "light tank") then
                        counts.tank = counts.tank + 1
                    else
                        counts.tank = counts.tank + 1
                    end
                elseif classLabel == "walker" then
                    counts.heavy = counts.heavy + 1
                elseif classLabel == "apc" then
                    counts.apc = counts.apc + 1
                elseif classLabel == "howitzer" or classLabel == "artillery" then
                    counts.siege = counts.siege + 1
                elseif classLabel == "turrettank" or classLabel == "minelayer" then
                    counts.defense = counts.defense + 1
                end
            end
        end
    end

    -- Count static defenses
    for _, h in ipairs(aiCore.GetCachedBuildings(enemyTeam)) do
        if IsValid(h) and IsAlive(h) then
            local odfName = GetOdf(h)
            local odf = OpenODF(odfName)
            if odf then
                local classLabel = string.lower(utility.CleanString(GetODFString(odf, "GameObjectClass", "classLabel", "")))
                if classLabel == "turret" or string.find(classLabel, "tower") or classLabel == "gun tower" then
                    counts.defense = counts.defense + 1
                end
            end
        end
    end

    return counts
end

function aiCore.Team:GetPrimaryEnemyTeam()
    local humanTeams = {}
    for _, p in ipairs(aiCore.GetHumanPlayers()) do humanTeams[GetTeamNum(p)] = true end
    local bestTeam = -1
    local bestScore = -1

    for team = 1, 15 do
        if team ~= self.teamNum and not IsTeamAllied(team, self.teamNum) then
            local score = 0
            -- Who the opponents are is no secret: counted without the fog of war.
            score = score + #(aiCore.ObjectCache.teamCraft[team] or aiCore.EmptyList)
            score = score + (#(aiCore.ObjectCache.teamBuildings[team] or aiCore.EmptyList) * 0.5)

            -- Bias toward the player team in campaign/single-player.
            if humanTeams[team] then
                score = score + 3
            end

            if score > bestScore then
                bestScore = score
                bestTeam = team
            end
        end
    end

    return bestTeam
end

-- DETERMINE COUNTER STRATEGY
function aiCore.Team:GetCounterStrategy()
    local counts = self:AnalyzeEnemy()

    -- Priority 1: Fast Units or Walkers -> Rocket Heavy (Sensitive to lock-on)
    if counts.scout >= 4 or counts.heavy >= 2 then
        return "Rocket_Heavy"
    end

    -- Priority 2: APC Spam -> Minelayer, APC, or Bomber
    if counts.apc >= 3 then
        return "Anti_APC_Spam"
    end

    -- Priority 3: Siege (Static defenses) -> Howitzer, APC, or Bomber
    if counts.defense >= 3 then
        return "Siege_Counter"
    end

    -- Priority 4: Howitzer Spam -> Scout, Tank, Bomber heavy pushback
    if counts.siege >= 2 then
        return "Howitzer_Counter"
    end

    -- Priority 5: Tanks -> Tank Heavy (Trade blows equally)
    if counts.tank >= 4 then
        return "Tank_Heavy"
    end

    return nil
end

-- ECONOMY RAIDER LOGIC
function aiCore.Team:UpdateRaiders()
    -- Only run occasionally
    if not self.raiderTimer then self.raiderTimer = 0 end
    if GetTime() < self.raiderTimer then return end
    self.raiderTimer = GetTime() + 15.0

    -- Raiders return to the pool once the raid is over (target gone or the order replaced).
    self.activeRaiders = self.activeRaiders or {}
    for i = #self.activeRaiders, 1, -1 do
        local r = self.activeRaiders[i]
        local u = r.unit
        if not IsValid(u) or not IsAlive(u) or GetTeamNum(u) ~= self.teamNum then
            table.remove(self.activeRaiders, i)
        elseif r.scoutUntil and GetTime() < r.scoutUntil and GetDistance(u, r.scoutPos) > 80.0 then
            -- still on its way to look
        elseif not (IsValid(r.target) and IsAlive(r.target) and GetCurrentCommand(u) == AiCommand.ATTACK) then
            UniqueInsert(self.pool, u)
            table.remove(self.activeRaiders, i)
        end
    end

    local enemyTeam = self:GetPrimaryEnemyTeam()
    if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end

    local denyTargets = {}
    for _, hotspot in ipairs(self.scrapHotspots or aiCore.EmptyList) do
        if IsValid(hotspot.denyTarget) then
            table.insert(denyTargets, hotspot.denyTarget)
        end
    end

    if #denyTargets == 0 then
        for h in AllCraft() do
            if IsValid(h) and IsAlive(h) and GetTeamNum(h) == enemyTeam and self:Knows(h)
                and string.find(string.lower(GetClassLabel(h)), "scavenger") then
                table.insert(denyTargets, h)
            end
        end
    end

    -- Player rules: every unit counts until the first squad has marched.
    if self:HoldsExtrasForArmy() then return end

    -- One raider per squad's worth of units, so raids do not eat up the army.
    local minSquad = math.max(1, self.Config.tacticalMinSquadUnits or 3)
    local maxRaiders = 1 + math.floor(#self.pool / minSquad)
    -- Player rules: with no enemy scavenger in sight, one scout goes and looks.
    if #denyTargets == 0 and self.Config.humanRules and #self.activeRaiders < maxRaiders then
        local scoutOdf = aiCore.Units[self.faction] and aiCore.Units[self.faction].scout
        for i, u in ipairs(self.pool) do
            if scoutOdf and IsValid(u) and IsAlive(u) and IsOdf(u, scoutOdf) then
                local pos = self:PickScoutPoint()
                if pos and aiCore.TrySetCommand(u, AiCommand.GO, GetCommandableAttackPriority(), nil, pos, nil, nil,
                        { minInterval = 0.75 }) then
                    table.remove(self.pool, i)
                    self.activeRaiders[#self.activeRaiders + 1] =
                        { unit = u, scoutPos = pos, scoutUntil = GetTime() + 90.0 }
                end
                break
            end
        end
    end
    if #denyTargets > 0 and #self.pool > 0 and #self.activeRaiders < maxRaiders then
        -- Scouts first; another unit only if the pool still makes a squad without it. Idle units
        -- are mostly on DEFEND or patrol (AssignRole), not without an order.
        local scoutOdf = aiCore.Units[self.faction] and aiCore.Units[self.faction].scout
        local raiderIndex = nil
        for i, u in ipairs(self.pool) do
            local cmd = IsValid(u) and GetCurrentCommand(u) or nil
            if cmd == AiCommand.NONE or cmd == AiCommand.DEFEND or cmd == AiCommand.GO or cmd == AiCommand.PATROL then
                if scoutOdf and IsOdf(u, scoutOdf) then
                    raiderIndex = i
                    break
                elseif not raiderIndex and #self.pool > minSquad then
                    raiderIndex = i
                end
            end
        end
        local raider = raiderIndex and table.remove(self.pool, raiderIndex) or nil

        if raider and IsValid(raider) then
            local target = denyTargets[math.random(#denyTargets)]
            local sent = false
            if GetCurrentCommand(raider) ~= AiCommand.ATTACK or GetCurrentWho(raider) ~= target then
                sent = aiCore.TryAttack(raider, target, GetCommandableAttackPriority(), { minInterval = 0.75 })
                if sent and aiCore.Debug then
                    print("Team " .. self.teamNum .. " dispatching raider against scrap denial target.")
                end
            end
            if sent then
                self.activeRaiders[#self.activeRaiders + 1] = { unit = raider, target = target }
            else
                UniqueInsert(self.pool, raider) -- the order failed: the unit stays available
            end
        end
    end
end

local RetreatRestorableCommands = {
    [AiCommand.ATTACK] = true, [AiCommand.FOLLOW] = true, [AiCommand.DEFEND] = true,
}

function aiCore.Team:UpdateRetreat()
    -- Check combat units for low health
    if not self.retreatTimer then self.retreatTimer = 0 end
    if GetTime() < self.retreatTimer then return end
    self.retreatTimer = GetTime() + 2.0

    -- Collect friendly repair depots (the nearest one is picked per unit below).
    local depots = {}
    if self.depotMgr then
        for h, data in pairs(self.depotMgr.depots) do
            if IsValid(h) and IsAlive(h) and GetTeamNum(h) == self.teamNum and data.type == "repair" then
                depots[#depots + 1] = h
            end
        end
    end

    self.retreatState = self.retreatState or {}
    local state = self.retreatState
    local wm = self.wingmanMgr
    local wingmanHandled = wm and self.Config.autoRepairWingmen
    for _, u in ipairs(self.combatUnits) do
        if IsValid(u) and IsAlive(u) and not IsBuilding(u) and u ~= self.commander then
            local cls = string.lower(utility.CleanString(GetClassLabel(u)))
            -- Artillery, minelayers and turrets do not drive to a depot; WingmanManager owns
            -- the craft it registered (it saves/restores their command itself).
            if not (string.find(cls, "howitzer", 1, true) or string.find(cls, "minelayer", 1, true)
                    or string.find(cls, "turret", 1, true)
                    or (wingmanHandled and wm.wingmen[u])) then
                local health = GetHealth(u)
                local cmd = GetCurrentCommand(u)
                local entry = state[u]
                -- Resume the interrupted order once repaired (or the trip ended). Never while
                -- still critical: the retreat check below would re-send it and lose the order.
                if entry and wm and health >= 0.25 and wm:ShouldRestoreCommand(u, cmd, health, 1.0, entry) then
                    wm:RestorePreviousCommand(entry)
                    state[u] = nil
                    cmd = GetCurrentCommand(u)
                elseif entry and cmd ~= AiCommand.GET_REPAIR and cmd ~= AiCommand.NONE then
                    state[u] = nil -- something else took over; never fight it
                end
                -- Retreat if critical and not already getting help
                if health < 0.25 and cmd ~= AiCommand.GET_REPAIR and cmd ~= AiCommand.GET_RELOAD and #depots > 0 then
                    local depot, best = nil, math.huge
                    for _, d in ipairs(depots) do
                        local dist = GetDistance(u, d)
                        if dist < best then depot, best = d, dist end
                    end
                    local prevCmd, prevTarget = cmd, GetCurrentWho(u)
                    if depot and aiCore.TrySetCommand(u, AiCommand.GET_REPAIR, 1, depot, nil, nil, nil,
                            { minInterval = 0.7, overrideProtected = true }) then
                        -- Only target-based orders survive a save/restore (GO/PATROL lose their path).
                        if wm and RetreatRestorableCommands[prevCmd] and IsValid(prevTarget) then
                            local e = { unit = u }
                            wm:SavePreviousCommand(e, prevCmd, prevTarget)
                            state[u] = e
                        end
                    end
                end
            end
        end
    end
    for h in pairs(state) do
        if not IsValid(h) or not IsAlive(h) then state[h] = nil end
    end
end

-- Main update loop for an AI Team.
function aiCore.Team:Update()
    local now = GetTime()
    local manageBase = self.Config.manageBase ~= false
    local manageTacticalOrders = self.Config.manageTacticalOrders ~= false
    local manageSpecialCombat = self.Config.manageSpecialCombat ~= false

    if manageBase then
        self:UpdateBaseCenter()
        self:UpdateStrategicFSM()
    end

    if manageBase and now >= (self.buildMaintenanceAt or 0.0) then
        self.buildMaintenanceAt = now + 0.35

        -- Replenish Queues from Build Lists
        self:CheckBuildList(self.recyclerBuildList, self.recyclerMgr)
        self:CheckBuildList(self.factoryBuildList, self.factoryMgr)
        self:CheckConstruction()
    end

    -- Manager Updates
    if manageBase then
        self.recyclerMgr:update()
        self.factoryMgr:update()
        self.constructorMgr:update()
    end

    if manageBase and now >= (self.producerProcessAt or 0.0) then
        self.producerProcessAt = now + 0.25
        -- MODIFIED: Process Integrated Production Queues
        producer.ProcessQueues(self)
    end

    -- Strategy rotation
    if manageBase then
        self:UpdateStrategyRotation()
        self:UpdateScrapAwareness()
        if self.Config.autoManage then self:UpdateRaiders() end
    end

    -- Time-Slicing Optimization:
    -- Instead of running every manager every frame, we stagger them across 4 frames.
    -- This significantly smooths out frame-time spikes in missions with multiple AI teams.
    self._stagger = (self._stagger or 0) + 1
    local phase = self._stagger % 4

    -- Each time-sliced manager runs every 4th frame, so it is handed the real time elapsed
    -- since its own previous run (not one frame's step) to keep its timers on wall time.
    self._sliceLast = self._sliceLast or {}
    local function SliceDt(key)
        local last = self._sliceLast[key]
        self._sliceLast[key] = now
        if not last then return GetTimeStep() end
        return math.min(math.max(now - last, 0.0), 5.0)
    end

    if phase == 0 then
        -- Weapon targeting and usage (High Priority)
        if manageSpecialCombat and self.weaponMgr then self.weaponMgr:Update() end
    elseif phase == 1 then
        -- CRA Stealth and artillery coordination
        if manageSpecialCombat and self.cloakMgr then self.cloakMgr:Update(SliceDt("cloak")) end
        if manageTacticalOrders and self.howitzerMgr then self.howitzerMgr:Update(SliceDt("howitzer")) end
    elseif phase == 2 then
        -- Area denial and transport logic
        if manageTacticalOrders and self.minelayerMgr then self.minelayerMgr:Update() end
        if manageTacticalOrders and self.apcMgr then self.apcMgr:Update(SliceDt("apc")) end
    elseif phase == 3 then
        -- Defensive posture management
        if self.Config.autoManage then
            if self.turretMgr then self.turretMgr:Update(SliceDt("turret")) end
            if self.guardMgr then self.guardMgr:Update(SliceDt("guard")) end
        end
    end

    -- Per-unit combat helpers (each throttles itself; phases spread the cost). Isolated so a
    -- failure cannot abort the rest of the team update.
    if manageSpecialCombat then
        if phase == 2 then
            aiCore.SafeStep("AttackClose", self.UpdateAttackClose, self)
        elseif phase == 3 then
            aiCore.SafeStep("Unstick", self.UpdateUnstick, self)
        end
    end

    if self.wingmanMgr and self.Config.autoRepairWingmen then self.wingmanMgr:Update() end
    -- DepotManager (area service of every unit in range) is intentional on every team,
    -- including human teams whose tactical management is off.
    if (manageTacticalOrders or aiCore.IsHumanTeam(self.teamNum)) and self.depotMgr then self.depotMgr:Update() end

    -- pilotMode Automations
    if self.Config.autoManage then self:UpdateUnitRoles() end
    if self.Config.autoManage then self:UpdateSquads() end
    if self.Config.autoRescue then self:UpdateRescue() end
    if self.Config.autoTugs then self:UpdateTugs() end
    if manageTacticalOrders and aiCore.IsHumanTeam(self.teamNum) then self:UpdateStickToPlayer() end
    if manageBase and self.Config.autoBuild then self:UpdateAutoBase() end
    if self.Config.autoManage then self:UpdateRetreat() end
    -- Human teams have manageTacticalOrders off but still answer fire (their wingmen).
    if manageTacticalOrders or aiCore.IsHumanTeam(self.teamNum) then self:UpdateOffensiveRetaliation() end

    -- Legacy Proximity/Maintenance
    if manageTacticalOrders and self.Config.dynamicMinefields then self:UpdateDynamicMinefields() end
    if self.Config.passiveRegen then self:UpdateRegen() end

    if manageBase then self:UpdateBaseMaintenance() end
    self:UpdatePilotResources()
    self:UpdatePilots()
    if manageBase then self:UpdateResourceBoosting() end
    if manageBase then self:UpdateUpgrades() end
    if manageTacticalOrders then self:UpdateWrecker() end
    if manageTacticalOrders then self:UpdateArmorySuicide() end
    if manageBase then self:UpdateParatroopers() end
    if manageTacticalOrders then self:UpdateSoldiers() end

    -- Tracked Set Cleanup (O(1) lookup maintenance)
    if now >= (self.trackedCleanupAt or 0.0) then
        self.trackedCleanupAt = now + 10.0
        for handle, _ in pairs(self.trackedSet) do
            if not IsAlive(handle) or GetTeamNum(handle) ~= self.teamNum then
                self.trackedSet[handle] = nil
            end
        end
        self:PruneForeignUnits()
    end

    -- Periodically update scavenger micro
    if now >= (self.scavMicroAt or 0.0) then
        self.scavMicroAt = now + 0.5
        if manageBase then
            self:UpdateScavengerFieldMicro()
            if self.Config.scrapAwareness ~= false and now >= (self.scavScoutAt or 0.0) then
                self.scavScoutAt = now + 2.0
                self:SendParkedScavengers()
                self:SendScavengersToNewSilo()
            end
        end
    end
end

-- Craft whose team changed (stolen by a pilot, captured, handed to a human) must leave every
-- per-team list, squad and weapon-manager list, or this team keeps commanding them.
function aiCore.Team:PruneForeignUnits()
    local teamNum = self.teamNum
    local function foreign(h)
        return IsValid(h) and GetTeamNum(h) ~= teamNum
    end
    local function prune(list)
        if type(list) ~= "table" then return end
        for i = #list, 1, -1 do
            if foreign(list[i]) then table.remove(list, i) end
        end
    end
    local function pruneUsers(list)
        if type(list) ~= "table" then return end
        for i = #list, 1, -1 do
            local entry = list[i]
            local h = type(entry) == "table" and entry.handle or entry
            if foreign(h) then table.remove(list, i) end
        end
    end
    for _, key in ipairs({ "combatUnits", "pool", "cloakers", "howitzers", "apcs", "minelayers",
        "turrets", "scavengers", "mortars", "thumpers", "fields", "soldiers", "pilots", "tugHandles" }) do
        prune(self[key])
    end
    for _, squad in ipairs(self.squads or aiCore.EmptyList) do
        if foreign(squad.leader) then squad.leader = nil end
        prune(squad.members)
    end
    local wm = self.weaponMgr
    if wm then
        for _, key in ipairs({ "thumperUsers", "fieldUsers", "mortarUsers", "mineUsers", "missileUsers", "doubleUsers" }) do
            pruneUsers(wm[key])
        end
    end
    if self.cloakMgr then prune(self.cloakMgr.cloakers) end
    -- Manager-owned lists (GuardManager already drops foreign guards itself).
    if self.howitzerMgr then
        prune(self.howitzerMgr.howitzers)
    end
    if self.apcMgr then prune(self.apcMgr.apcs) end
    if self.minelayerMgr then prune(self.minelayerMgr.minelayers) end
    if self.wingmanMgr then
        for h in pairs(self.wingmanMgr.wingmen) do
            if foreign(h) then self.wingmanMgr.wingmen[h] = nil end
        end
    end
    for h in pairs(self.offensiveRetaliation or aiCore.EmptyList) do
        if foreign(h) then self.offensiveRetaliation[h] = nil end
    end
end

-- Live combat craft this team's per-unit helpers may act on: combatUnits and pool plus
-- special (mission-scripted) objects, so combat-only teams are covered. Not filtered.
function aiCore.Team:CollectCombatCraft()
    local out, seen = {}, {}
    local function add(h)
        if not seen[h] then
            seen[h] = true
            out[#out + 1] = h
        end
    end
    for _, h in ipairs(self.combatUnits or aiCore.EmptyList) do add(h) end
    for _, h in ipairs(self.pool or aiCore.EmptyList) do add(h) end
    for h in pairs(self.specialTrackedSet or aiCore.EmptyList) do add(h) end
    return out
end

-- Attack-close: an AI unit attacking an elevated or human-piloted target from just inside
-- weapon range tends to sit under a hill at max range. Switch it to FORMATION on the
-- target (BZP's trick) so it drives in, then put ATTACK back once close, after
-- kAttackCloseMaxTime, or when the target dies. State lives on the team: {target, started}
-- while active, {cooldownUntil} afterwards. If anything else changed the command, our state
-- is dropped without issuing anything (never fight mission scripts).
local kAttackCloseStartRange = 125.0
local kAttackCloseDoneRange = 40.0
local kAttackCloseMaxTime = 6.0
local kAttackCloseCooldown = 8.0

local AttackCloseExcludedRoles = { bomber = true, scout = true, rockettank = true, walker = true }

-- Gun craft only: not bombers, rocket tanks, walkers, APCs or other support/artillery classes.
function aiCore.CanAttackClose(u)
    local cls = string.lower(utility.CleanString(GetClassLabel(u)))
    if not string.find(cls, "wingman", 1, true) then return false end
    local odf = string.lower(utility.CleanString(GetOdf(u) or ""))
    if string.find(odf, "rckt", 1, true) or string.find(cls, "rckt", 1, true) then return false end
    -- Kiting/standoff roles would fight the drive-in: bombers, scouts, gun tanks, walkers.
    return not AttackCloseExcludedRoles[aiCore.GetNativeAiRole(aiCore.GetOdfMeta(odf))]
end

function aiCore.Team:UpdateAttackClose()
    local now = GetTime()
    if now < (self.attackCloseAt or 0.0) then return end
    self.attackCloseAt = now + 0.5
    if aiCore.IsHumanTeam(self.teamNum) then return end
    local states = self.attackCloseState
    if not states then
        states = {}
        self.attackCloseState = states
    end

    for u, st in pairs(states) do
        local target = st.target
        if not IsValid(u) then
            states[u] = nil
        elseif target ~= nil then
            if not IsAlive(u) or aiCore.IsHumanCraft(u) or GetCurrentCommand(u) ~= AiCommand.FORMATION
                or GetCurrentWho(u) ~= target or not IsValid(target) or not IsAlive(target) then
                st.target, st.cooldownUntil = nil, now + kAttackCloseCooldown
            elseif GetDistance(u, target) < kAttackCloseDoneRange or now - st.started >= kAttackCloseMaxTime then
                -- A throttled revert retries on the next tick; give up if it never clears.
                if aiCore.TryAttack(u, target, GetCommandableAttackPriority(), { minInterval = 0.4 })
                    or now - st.started > 3 * kAttackCloseMaxTime then
                    st.target, st.cooldownUntil = nil, now + kAttackCloseCooldown
                end
            end
        elseif now >= (st.cooldownUntil or 0.0) then
            states[u] = nil
        end
    end

    if self.Config.attackClose == false or aiCore.GetDifficultyLevel() <= 0 then return end

    -- Mission-scripted objects keep their own orders (they stay in range gating only).
    local special = self.specialTrackedSet or aiCore.EmptyList
    for _, u in ipairs(self:CollectCombatCraft()) do
        if not states[u] and not special[u] and u ~= self.commander and IsValid(u) and IsAlive(u) and IsCraft(u) and not IsDeployed(u)
            and not aiCore.IsHumanCraft(u) and GetCurrentCommand(u) == AiCommand.ATTACK then
            local target = GetCurrentWho(u)
            if IsValid(target) and IsAlive(target) and IsCraft(target) and not IsAlly(u, target)
                and aiCore.CanAttackClose(u) then
                local dist = GetDistance(u, target)
                if dist < kAttackCloseStartRange and dist > kAttackCloseDoneRange
                    and (aiCore.IsHumanCraft(target) or GetPosition(target).y - GetPosition(u).y > 5.0)
                    and GetTarget(target) ~= u
                    and aiCore.TrySetCommand(u, AiCommand.FORMATION, GetCommandableAttackPriority(),
                        target, nil, nil, nil) then
                    states[u] = { target = target, started = now }
                end
            end
        end
    end
end

-- Stuck detection. A unit is "stuck" while it crawls (< 5 m/s), is still far from where its
-- command wants it (35 m; 150 m for FOLLOW/FORMATION/ATTACK/DEFEND, and for ATTACK only
-- beyond its weapon range) and a building or deployed craft is within 50 m. After 3 s we
-- re-issue the same command; stuck again within 20 s we nudge the unit 1.5 m away from
-- the nearest blocker (BZP SBPAi stuck timer), then back off for 15 s.
local kUnstickInterval = 1.0
local kUnstickSeconds = 3.0
local kUnstickSpeed = 5.0
local kUnstickBlockerRadius = 50.0
local kUnstickNudgeWindow = 20.0
local kUnstickNudgeDistance = 1.5
local kUnstickCooldown = 15.0
local kUnstickMaxNudges = 3

local UnstickSkipCommands = nil
local function IsUnstickSkipCommand(cmd)
    if not UnstickSkipCommands then
        UnstickSkipCommands = {}
        for _, name in ipairs({ "NONE", "SELECT", "STOP", "SCAVENGE", "BUILD", "RECYCLE", "PICKUP",
            "DROPOFF", "GET_IN", "LAY_MINES", "CLOAK", "DECLOAK", "GO_TO_GEYSER" }) do
            if AiCommand[name] ~= nil then UnstickSkipCommands[AiCommand[name]] = true end
        end
    end
    return UnstickSkipCommands[cmd] == true
end

-- Where the unit's current command wants it, and how far away counts as "still travelling".
function aiCore.GetUnstickGoal(u, cmd)
    local far = 35.0
    if cmd == AiCommand.FOLLOW or cmd == AiCommand.FORMATION or cmd == AiCommand.ATTACK
        or cmd == AiCommand.DEFEND then
        far = 150.0
    end
    local who = GetCurrentWho(u)
    if IsValid(who) then
        if cmd == AiCommand.ATTACK then
            local range = GetCurrentWeaponRangeMeters(u)
            if range and range + 20.0 > far then far = range + 20.0 end
        end
        return GetPosition(who), far
    end
    -- No "get command position" in the engine API: use the last GO-style order aiCore issued.
    local cs = aiCore.CommandState[u]
    if cs and cs.cmd == cmd and cs.where ~= nil then
        local ok, x, y, z = pcall(function() return cs.where.x, cs.where.y, cs.where.z end)
        if ok and type(x) == "number" and type(z) == "number" then
            return { x = x, y = y or 0.0, z = z }, far
        end
    end
    return nil, far
end

-- Nearest building or deployed craft within radius of u (handle, distance), or nil.
function aiCore.FindNearbyBlocker(u, radius)
    local best, bestDist = nil, radius
    for o in ObjectsInRange(radius, u) do
        if o ~= u and IsValid(o) and (IsBuilding(o) or (IsCraft(o) and IsDeployed(o))) then
            local d = GetDistance(u, o)
            if d <= bestDist then best, bestDist = o, d end
        end
    end
    return best, bestDist
end

-- Moves a unit that cannot get off an obstacle a short step away from it.
function aiCore.StepAwayFromBlocker(u)
    local p = GetPosition(u)
    local blocker = aiCore.FindNearbyBlocker(u, kUnstickBlockerRadius)
    local dx, dz = 0.0, 0.0
    if blocker then
        local bp = GetPosition(blocker)
        dx, dz = p.x - bp.x, p.z - bp.z
    end
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.01 then
        dx, dz, len = 1.0, 0.0, 1.0
    end
    local nx, nz = p.x + dx / len * kUnstickNudgeDistance, p.z + dz / len * kUnstickNudgeDistance
    -- Keep the unit's height above the terrain it stands on (it may be airborne or on a bridge).
    local above = math.max(0.0, p.y - (GetTerrainHeightAndNormal(p)))
    local ground = GetTerrainHeightAndNormal(SetVector(nx, 0.0, nz))
    SetPosition(u, SetVector(nx, ground + above, nz))
    SetVelocity(u, SetVector(0.0, 0.0, 0.0))
end

-- First attempt re-issues the current command; a repeat within kUnstickNudgeWindow nudges.
function aiCore.Unstick(u, cmd, st, now)
    local odf = string.lower(utility.CleanString(GetOdf(u) or ""))
    if st.reissuedAt and now - st.reissuedAt <= kUnstickNudgeWindow then
        if rawget(_G, "IsLocal") and not IsLocal(u) then return end
        aiCore.StepAwayFromBlocker(u)
        st.nudges = (st.nudges or 0) + 1
        st.stuck, st.reissuedAt, st.cooldownUntil = 0.0, nil, now + kUnstickCooldown
        print("aiCore: unstick odf=" .. odf .. " action=nudge")
        return
    end

    local who = GetCurrentWho(u)
    local ok
    local cs = aiCore.CommandState[u]
    -- Keep the priority the order was issued with when aiCore recorded it.
    local recorded = (cs and cs.cmd == cmd) and cs.priority or nil
    if IsValid(who) and cmd == AiCommand.ATTACK then
        ok = aiCore.TryAttack(u, who, recorded or GetCommandableAttackPriority(), { forceIssue = true })
    else
        local where = (not IsValid(who) and cs and cs.cmd == cmd) and cs.where or nil
        ok = aiCore.TrySetCommand(u, cmd, recorded or aiCore.ResumePriority(u), IsValid(who) and who or nil, where)
    end
    -- A throttled re-issue keeps the timer at its threshold and retries next tick.
    if ok then
        st.stuck, st.reissuedAt = 0.0, now
        print("aiCore: unstick odf=" .. odf .. " action=reissue")
    end
end

function aiCore.Team:UpdateUnstick()
    local now = GetTime()
    if now < (self.unstickAt or 0.0) then return end
    self.unstickAt = now + kUnstickInterval
    if aiCore.IsHumanTeam(self.teamNum) or self.Config.unstickUnits == false then return end
    local states = aiCore.UnstickState
    local special = self.specialTrackedSet or aiCore.EmptyList

    for _, u in ipairs(self:CollectCombatCraft()) do
        local cmd = IsValid(u) and IsAlive(u) and IsCraft(u) and not special[u] and GetCurrentCommand(u) or nil
        local cls = cmd and string.lower(utility.CleanString(GetClassLabel(u))) or ""
        if not cmd or IsBuilding(u) or IsDeployed(u) or aiCore.IsHumanCraft(u) or IsUnstickSkipCommand(cmd)
            or string.find(cls, "turret", 1, true) or string.find(cls, "howitzer", 1, true)
            or string.find(cls, "recycler", 1, true) or string.find(cls, "factory", 1, true)
            or string.find(cls, "armory", 1, true) or string.find(cls, "constructionrig", 1, true)
            or string.find(cls, "scavenger", 1, true) then
            states[u] = nil
        else
            local st = states[u]
            if st then
                -- A new command/target/goal wipes the nudge budget of the old one.
                local cs = aiCore.CommandState[u]
                local who, where = GetCurrentWho(u), cs and cs.where or nil
                if st.cmd ~= cmd or st.who ~= who or st.where ~= where then
                    st.cmd, st.who, st.where = cmd, who, where
                    st.stuck, st.reissuedAt, st.cooldownUntil, st.nudges = 0.0, nil, nil, 0
                end
            end
            local dt = st and math.min(math.max(now - st.lastAt, 0.0), 2.0) or kUnstickInterval
            if st and ((st.nudges or 0) >= kUnstickMaxNudges or now < (st.cooldownUntil or 0.0)) then
                st.lastAt = now
            else
                local stuckNow = false
                local v = GetVelocity(u)
                if math.sqrt(v.x * v.x + v.z * v.z) < kUnstickSpeed then
                    local goal, far = aiCore.GetUnstickGoal(u, cmd)
                    if goal then
                        local p = GetPosition(u)
                        local dx, dy, dz = goal.x - p.x, (goal.y or p.y) - p.y, goal.z - p.z
                        if math.sqrt(dx * dx + dy * dy + dz * dz) > far
                            and aiCore.FindNearbyBlocker(u, kUnstickBlockerRadius) then
                            stuckNow = true
                        end
                    end
                end
                if stuckNow and not st then
                    local cs = aiCore.CommandState[u]
                    st = { stuck = 0.0, nudges = 0, cmd = cmd, who = GetCurrentWho(u), where = cs and cs.where or nil }
                    states[u] = st
                end
                if st then
                    st.lastAt = now
                    if st.reissuedAt and now - st.reissuedAt > kUnstickNudgeWindow then st.reissuedAt = nil end
                    if stuckNow then
                        st.stuck = st.stuck + dt
                    else
                        st.stuck = math.max(0.0, st.stuck - dt)
                    end
                    if st.stuck >= kUnstickSeconds then
                        aiCore.Unstick(u, cmd, st, now)
                    elseif st.stuck <= 0.0 and not st.reissuedAt and (st.nudges or 0) == 0 then
                        states[u] = nil
                    end
                end
            end
        end
    end
end

-- Wingmen that follow or defend a player and get stuck on the way are pushed toward that player,
-- then stepped off what blocks them. It never teleports them, and it leaves alone a wingman that is
-- merely slow, fighting, held by a script, or so far away that it is not on its way.
-- A mission switches it off with aiCore.WingmanHelp = false.
aiCore.WingmanHelpTuning = {
    lookSeconds = 1.0,
    stuckLooks = 4,     -- looks in a row without moving before the first push
    stuckMove = 2.0,    -- metres between two looks that count as moving
    near = 150.0,       -- metres to the player: closer it is already there...
    far = 600.0,        -- ...and farther it is not on its way
    tries = 6,          -- then it is left alone until it has moved retryMove metres
    retryMove = 20.0,
}
aiCore.WingmanHelp = true
aiCore.WingmanHelpState = {}

function aiCore.HelpStuckWingmen()
    local now, tune = GetTime(), aiCore.WingmanHelpTuning
    -- math.abs: a clock that went back must not switch the help off.
    if not aiCore.WingmanHelp or math.abs(now - (aiCore._wingmanLookedAt or -1000.0)) < tune.lookSeconds then return end
    aiCore._wingmanLookedAt = now
    local coop = GetCoopLib()
    local isLocal = coop and coop.IsNetworkGame and coop.IsNetworkGame() and rawget(_G, "IsLocal") or nil
    local old, states = aiCore.WingmanHelpState, {}
    aiCore.WingmanHelpState = states

    for _, player in ipairs(aiCore.GetHumanPlayers()) do
        local teamNum = GetTeamNum(player)
        local team = aiCore.ActiveTeams[teamNum]
        -- Pilot Mode's own, stronger assist (UpdateStickToPlayer) runs instead where it is on.
        local assisted = team and team.Config and team.Config.manageTacticalOrders and aiCore.IsHumanTeam(teamNum)
        for _, u in ipairs((assisted or IsPerson(player)) and aiCore.EmptyList or aiCore.GetCachedTeamCraft(teamNum)) do
            local cmd = u ~= player and IsValid(u) and GetCurrentWho(u) == player and GetCurrentCommand(u) or nil
            if (cmd == AiCommand.FOLLOW or cmd == AiCommand.FORMATION or cmd == AiCommand.DEFEND)
                and utility.CleanString(GetClassLabel(u)):lower() == "wingman" and IsAliveAndPilot(u)
                and not aiCore.IsHumanCraft(u) and not IsIndependenceLocked(u) and not (isLocal and not isLocal(u)) then
                local p, goal, dist = GetPosition(u), GetPosition(player), GetDistance(u, player)
                local st = old[u] or { looks = 0, tries = 0, x = p.x, z = p.z, triedX = p.x, triedZ = p.z }
                states[u] = st
                local moved = math.sqrt((p.x - st.x) ^ 2 + (p.z - st.z) ^ 2)
                st.x, st.z = p.x, p.z
                if math.sqrt((p.x - st.triedX) ^ 2 + (p.z - st.triedZ) ^ 2) > tune.retryMove then
                    st.tries, st.triedX, st.triedZ = 0, p.x, p.z
                end
                local enemy = GetNearestEnemy(u)
                if dist < tune.near or dist > tune.far or moved > tune.stuckMove
                    or (IsValid(enemy) and GetDistance(u, enemy) < 130.0) then
                    st.looks = 0
                else
                    st.looks = st.looks + 1
                    if st.looks >= tune.stuckLooks and st.tries < tune.tries then
                        st.looks, st.tries = st.looks - 2, st.tries + 1
                        if st.tries % 3 == 0 and aiCore.FindNearbyBlocker(u, kUnstickBlockerRadius) then
                            aiCore.StepAwayFromBlocker(u)
                        else
                            local dx, dz = goal.x - p.x, goal.z - p.z
                            local len = math.max(1.0, math.sqrt(dx * dx + dz * dz))
                            SetVelocity(u, SetVector(dx / len * 12.0, 4.0, dz / len * 12.0))
                        end
                        if st.tries == 1 then
                            print("aiCore: helping a stuck wingman, odf=" .. utility.CleanString(GetOdf(u)))
                        end
                    end
                end
            end
        end
    end
end

function aiCore.Team:UpdateStickToPlayer()
    if not aiCore.IsHumanTeam(self.teamNum) then return end

    local assistStep = 0.15
    local now = GetTime()
    self.stickAssistState = self.stickAssistState or {}
    if not self.stickToPlayerTimer then self.stickToPlayerTimer = 0.0 end
    if now < self.stickToPlayerTimer then return end
    self.stickToPlayerTimer = now + assistStep

    local player = aiCore.GetTeamHumanPlayers(self.teamNum)[1]
    if not IsValid(player) or IsPerson(player) then
        self.stickAssistState = {}
        return
    end

    local pPos = GetPosition(player)
    local pVel = GetVelocity(player)
    local pFront = GetFront(player)
    if not pFront then pFront = Normalize(pVel) end
    pFront = Normalize(SetVector(pFront.x, 0, pFront.z))
    if pFront.x == 0 and pFront.y == 0 and pFront.z == 0 then
        pFront = SetVector(0, 0, 1)
    end

    local nextState = {}
    aiCore.RemoveDead(self.combatUnits)
    for _, u in ipairs(self.combatUnits) do
        if IsValid(u) and IsCraft(u) then
            local cmd = GetCurrentCommand(u)
            local target = GetCurrentWho(u)
            local cls = string.lower(utility.CleanString(GetClassLabel(u)))
            local isWingman = (cls == "wingman")
            local isPlayerAnchorOrder = target == player and
                (cmd == AiCommand.FOLLOW or cmd == AiCommand.FORMATION or cmd == AiCommand.DEFEND)
            local state = self.stickAssistState[u] or {
                lastDist = 999999.0,
                stuckTime = 0.0,
                nextSnapTime = 0.0,
                noMoveTime = 0.0,
                lastPos = nil,
                lastPlayerY = nil
            }
            nextState[u] = state

            -- Wingmen always get this QoL assist on player anchor orders.
            -- Other units keep the old behavior, gated behind stickToPlayer.
            if isPlayerAnchorOrder and (isWingman or self.Config.stickToPlayer) then
                local uPos = GetPosition(u)
                local dist = GetDistance(u, player)
                local assistRange = isWingman and 300.0 or 150.0
                local movement = math.huge
                if state.lastPos then
                    movement = Length(uPos - state.lastPos)
                end
                local progress = (state.lastDist or dist) - dist
                local verticalGap = pPos.y - uPos.y
                local playerVerticalDelta = state.lastPlayerY and (pPos.y - state.lastPlayerY) or 0.0
                local moveThreshold = isWingman and 3.5 or 1.8
                local farAway = dist > assistRange

                if farAway and movement < moveThreshold then
                    state.noMoveTime = (state.noMoveTime or 0.0) + assistStep
                else
                    state.noMoveTime = 0.0
                end

                local stuckAssist = farAway and (state.noMoveTime or 0.0) > (isWingman and 1.2 or 1.6)
                local elevationAssist = isWingman and
                    math.abs(verticalGap) > 18.0 and
                    dist > 80.0 and
                    (math.abs(playerVerticalDelta) > 5.0 or math.abs(progress) < 3.0)

                if stuckAssist or elevationAssist then
                    local shouldAssist = true

                    -- Don't interfere while the unit is actively fighting nearby threats.
                    local enemy = GetNearestEnemy(u)
                    if IsValid(enemy) and GetDistance(u, enemy) < 130 then
                        shouldAssist = false
                    end

                    if shouldAssist then
                        -- Pull toward a trailing anchor instead of the player's exact center.
                        local backOff = math.min(isWingman and 72.0 or 55.0, (isWingman and 26.0 or 32.0) + dist * 0.06)
                        local anchorPos = pPos - (pFront * backOff)
                        local anchorGround = GetTerrainHeight(anchorPos.x, anchorPos.z)
                        anchorPos.y = math.max(anchorGround + 1.0, math.min(pPos.y, anchorGround + 7.0))

                        local dir = Normalize(anchorPos - uPos)
                        local vel = GetVelocity(u)
                        local lookNear = uPos + (dir * 10.0)
                        local lookFar = uPos + (dir * 22.0)
                        local climbNear = math.max(0.0, GetTerrainHeight(lookNear.x, lookNear.z) - uPos.y)
                        local climbFar = math.max(0.0, GetTerrainHeight(lookFar.x, lookFar.z) - uPos.y)
                        local playerClimb = pPos.y - uPos.y
                        dir.y = Clamp(dir.y + (climbNear * 0.10) + (climbFar * 0.06) + (playerClimb * 0.02), -0.08, 0.18)
                        dir = Normalize(dir)

                        local desiredVel
                        local blend
                        if stuckAssist then
                            local catchupSpeed = math.min(isWingman and 44.0 or 24.0,
                                (isWingman and 13.0 or 8.0) + math.max(0.0, dist - assistRange) * (isWingman and 0.11 or 0.08))
                            local verticalVel = Clamp((anchorPos.y - uPos.y) * 0.14, -2.5, 4.0)
                            desiredVel = (pVel * (isWingman and 0.92 or 0.80)) +
                                (dir * catchupSpeed) +
                                SetVector(0, verticalVel, 0)
                            blend = isWingman and 0.62 or 0.38
                            if dist > 500 then
                                blend = blend + 0.10
                            end
                        else
                            local horizontalDir = Normalize(SetVector(dir.x, 0, dir.z))
                            local terrainPush = horizontalDir * (isWingman and 7.5 or 4.0)
                            local verticalVel = Clamp(verticalGap * 0.22, -4.0, 5.5)
                            desiredVel = (vel * 0.55) + (pVel * (isWingman and 0.45 or 0.30)) +
                                terrainPush +
                                SetVector(0, verticalVel, 0)
                            blend = isWingman and 0.26 or 0.18
                        end

                        SetVelocity(u, (vel * (1.0 - blend)) + (desiredVel * blend))

                        if stuckAssist and progress < 1.0 then
                            state.stuckTime = (state.stuckTime or 0.0) + assistStep
                        else
                            state.stuckTime = 0.0
                        end

                        if now >= (state.nextSnapTime or 0.0) and
                            (dist > 520.0 or (state.stuckTime > 1.2 and dist > 180.0)) then
                            local snapPos = anchorPos - (dir * (isWingman and 10.0 or 16.0))
                            snapPos.y = GetTerrainHeight(snapPos.x, snapPos.z) + 2.0
                            SetPosition(u, snapPos)
                            SetVelocity(u, desiredVel)
                            state.stuckTime = 0.0
                            state.noMoveTime = 0.0
                            state.nextSnapTime = now + 2.5
                        end

                        if aiCore.Debug and math.random() < 0.01 then
                            print("StickToPlayer Assist: " .. GetOdf(u) .. " dist=" .. math.floor(dist) ..
                                " stuck=" .. tostring(stuckAssist) .. " elev=" .. tostring(elevationAssist))
                        end
                    end
                else
                    state.stuckTime = 0.0
                    state.noMoveTime = 0.0
                end
                state.lastDist = dist
                state.lastPos = SetVector(uPos.x, uPos.y, uPos.z)
                state.lastPlayerY = pPos.y
            else
                state.stuckTime = 0.0
                state.noMoveTime = 0.0
                state.lastPos = nil
                state.lastPlayerY = nil
            end
        end
    end
    self.stickAssistState = nextState
end

-- resourceBoostLevel (0..4) is set by CRSkirmish; nil follows the game difficulty.
function aiCore.Team:UpdateResourceBoosting()
    if not self.Config.resourceBoost or self.Config.humanRules then return end

    if GetTime() > (self.resourceBoostTimer or 0) then
        local m = DiffUtils.Get(self.resourceBoostLevel)
        -- Randomize next interval around 120s, scaled by timer difficulty
        local interval = 120.0 * m.timer + math.random(-20, 40)
        self.resourceBoostTimer = GetTime() + interval

        local scrapBoost = math.floor(20 * m.enemy)
        local pilotBoost = math.floor(5 * m.enemy)

        AddScrap(self.teamNum, scrapBoost)
        AddPilot(self.teamNum, pilotBoost)

        if aiCore.Debug then
            print("Team " ..
                self.teamNum ..
                " resource boost: +" .. scrapBoost ..
                " scrap, +" .. pilotBoost .. " pilots (Next in " .. math.floor(interval) .. "s)")
        end
    end
end

function aiCore.Team:IsSingletonProducerOdf(odf)
    local units = aiCore.Units[self.faction] or aiCore.EmptyList
    local target = string.lower(utility.CleanString(odf or ""))
    if target == "" then return false end

    for _, key in ipairs({ "recycler", "factory", "armory", "constructor" }) do
        if target == string.lower(utility.CleanString(units[key] or "")) then
            return true
        end
    end
    return false
end

-- Core producer accessors can omit a live mobile/undeployed producer. Check the
-- world directly so recovery decisions do not mistake that state for destruction.
function aiCore.Team:HasLiveObjectOfOdf(odf)
    local target = string.lower(utility.CleanString(odf or ""))
    if target == "" then return false end

    -- Cheap paths first: craft from the engine, then the tracked buildings. The cache can lag
    -- (deploy/undeploy, team change), so only the full-world sweep may answer "missing".
    local function matches(h)
        return IsValid(h) and IsAlive(h) and GetTeamNum(h) == self.teamNum
            and string.lower(utility.CleanString(GetOdf(h) or "")) == target
    end
    for h in AllCraft() do
        if matches(h) then return true end
    end
    for _, h in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
        if matches(h) then return true end
    end
    for h in AllObjects() do
        if matches(h) then return true end
    end
    return false
end

function aiCore.Team:UpdateBaseMaintenance()
    local now = GetTime()
    if now < (self.baseMaintenanceAt or 0.0) then return end
    self.baseMaintenanceAt = now + 1.0

    -- Ensure critical units exist (Constructor, Factory, Armory)
    -- Only runs if we have a Recycler
    local recycler = GetRecyclerHandle(self.teamNum)
    if not IsValid(recycler) then
        self.factoryRecycling, self.factoryRebuildUntil = nil, nil -- nowhere to recycle: the Factory stays
        return
    end
    if not self.Config.autoBuild then return end
    self.recyclerMgr.handle = recycler

    local function NormalizeOdfKey(odf)
        if type(odf) ~= "string" then return "" end
        return string.lower(utility.CleanString(odf))
    end

    local queuedOdFs = {}
    local function MarkQueued(list)
        for i = 1, #(list or aiCore.EmptyList) do
            local item = list[i]
            local odfKey = NormalizeOdfKey(item and (item.odf or item))
            if odfKey ~= "" then
                queuedOdFs[odfKey] = true
            end
        end
    end
    MarkQueued(self.recyclerMgr.queue)
    if self.constructorMgr then
        MarkQueued(self.constructorMgr.queue)
    end
    for _, item in pairs(self.buildingList or aiCore.EmptyList) do
        local odfKey = NormalizeOdfKey(item and (item.odf or item))
        if odfKey ~= "" then
            queuedOdFs[odfKey] = true
        end
    end

    local function QueueProducerIfMissing(handle, odf, priority)
        local odfKey = NormalizeOdfKey(odf)
        if IsValid(handle) or odfKey == "" or queuedOdFs[odfKey] then
            return false
        end
        if self:HasLiveObjectOfOdf(odf) then
            return false
        end
        self.recyclerMgr:addUnit(odf, priority)
        return true
    end

    local function DeployProducerIfReady(handle, command)
        if not IsValid(handle) or IsDeployed(handle) or IsBusy(handle) then
            return false
        end
        if GetCurrentCommand(handle) == command then
            return false
        end
        return aiCore.TrySetCommand(handle, command, GetUncommandablePriority(), nil, nil, nil, nil,
            { minInterval = 1.0, overrideProtected = true })
    end

    -- 1. Constructor
    local constructor = GetConstructorHandle(self.teamNum)
    self.constructorMgr.handle = constructor
    if self.Config.manageConstructor and not IsValid(constructor) then
        local odf = aiCore.Units[self.faction].constructor
        if odf and QueueProducerIfMissing(constructor, odf, 0) then
            if aiCore.Debug then print("Team " .. self.teamNum .. " ordering replacement Constructor.") end
        end
    end

    if not self.Config.manageFactories then return end

    -- 2. Factory
    local factory = GetFactoryHandle(self.teamNum)
    self.factoryMgr.handle = factory
    if self:UpdateFactoryRecycling(factory, now) then
        -- On its way out: no deploy order, and nothing is built with the scrap for the new one.
    elseif IsValid(factory) then
        local allowRelocation = self.Config.allowProducerRelocation ~= false
        local deployCommand = allowRelocation and AiCommand.GO_TO_GEYSER or AiCommand.DEPLOY
        local deferDeploy = self:ShouldDeferProducerDeploy(factory, now)
        if not deferDeploy and now >= (self.lastFactoryDeployTime or 0) + 10 then
            if DeployProducerIfReady(factory, deployCommand) then
                self:MarkProducerDeployGrace(factory, now, deployCommand)
                self.lastFactoryDeployTime = now
            end
        end
    else
        local odf = aiCore.Units[self.faction].factory
        if odf and QueueProducerIfMissing(factory, odf, 0) then
            if aiCore.Debug then print("Team " .. self.teamNum .. " ordering replacement Factory.") end
        end
    end

    -- 3. Armory
    local armory = GetArmoryHandle(self.teamNum)
    if IsValid(armory) then
        -- An Armory needs its own geyser, as the Factory does: DEPLOY in place at the
        -- Recycler's geyser fails and was reissued every 10 s forever.
        local allowRelocation = self.Config.allowProducerRelocation ~= false
        local deployCommand = allowRelocation and AiCommand.GO_TO_GEYSER or AiCommand.DEPLOY
        local deferDeploy = self:ShouldDeferProducerDeploy(armory, now)
        if not deferDeploy and now >= (self.lastArmoryDeployTime or 0) + 10 then
            if DeployProducerIfReady(armory, deployCommand) then
                self:MarkProducerDeployGrace(armory, now, deployCommand)
                self.lastArmoryDeployTime = now
            end
        end
    else
        local odf = aiCore.Units[self.faction].armory
        -- Only once the Factory stands: the cheaper Armory took the scrap the Factory waited for.
        -- Under player rules it also waits for the first squad: nobody uses it before that.
        if odf and IsValid(factory) and not self:HoldsExtrasForArmy() and QueueProducerIfMissing(armory, odf, 0.5) then
            if aiCore.Debug then print("Team " .. self.teamNum .. " ordering replacement Armory.") end
        end
    end
end

-- Configuration / Dynamic Difficulty Hooks

local BackfilledConfigKeys = {
    humanRules = true,
    armyFirst = true,
    squadMarch = true,
    killProducers = true,
    attackForceMargin = true,
    attackMarginFade = true,
    waitingOrdersTakeSlots = true,
    naturalProducerUnitClamp = true,
    enforcePlayerBuildingRules = true,
    buildingPlacementPadding = true,
    buildingPlacementMinRadius = true,
    buildingPlacementSampleStep = true,
    buildingPlacementMaxSlopeDegrees = true,
    buildingPlacementMaxHeightStdDev = true,
    buildingPlacementMaxHeightDelta = true,
    buildingPlacementMaxFloorSeparation = true,
    buildingPlacementRetryDelay = true,
    buildingPlacementRelocationRadius = true,
    nativeTargetBlockedPenalty = true,
    attackClose = true,
    rangeGatedWeapons = true,
    unstickUnits = true,
    -- Optional: the code that reads these has its own default when they are absent.
    baseCenterBuildingRadius = true,
    constructorJobGiveUpCooldown = true,
    constructorJobMaxAttempts = true,
    constructorJobMaxFailures = true,
    constructorJobTimeout = true,
    doubleRate = true,
    dynamicDefenseDecay = true,
    dynamicDefenseEnemyBias = true,
    dynamicDefenseInterval = true,
    dynamicDefenseMinScore = true,
    dynamicDefenseRadius = true,
    dynamicDefenseTowersPerSector = true,
    forwardOutpostCount = true,
    forwardOutpostDelay = true,
    forwardOutpostEnemyProducerRadius = true,
    forwardOutpostFraction = true,
    forwardOutpostInterval = true,
    forwardOutpostMinBaseDistance = true,
    forwardOutpostSpread = true,
    forwardOutpostSupply = true,
    forwardOutpostSupportRadius = true,
    forwardOutpostTowerCount = true,
    popgunRate = true,
    sniperRange = true
}

local refusedConfigKeys = {} -- each is reported once

-- Setter for Difficulty Tweaking
function aiCore.Team:SetConfig(key, value)
    if self.Config[key] ~= nil or BackfilledConfigKeys[key] then
        self.Config[key] = value
        if aiCore.Debug then print("Team " .. self.teamNum .. " config " .. key .. " set to " .. tostring(value)) end
    elseif not refusedConfigKeys[key] then
        refusedConfigKeys[key] = true
        print("aiCore: SetConfig does not know the key '" .. tostring(key) .. "', ignored")
    end
end

function aiCore.Team:SetMinefields(fields)
    -- fields can be a table of path names {"path1", "path2"}
    self.Config.minefields = fields
end

function aiCore.GetTeamCombatStrength(teamNum)
    local total = 0.0
    for _, obj in ipairs(aiCore.GetCachedTeamCraft(teamNum)) do
        if IsValid(obj) and IsAlive(obj) then
            total = total + aiCore.EstimateCombatStrength(obj)
        end
    end
    return total
end

function aiCore.Team:GetBuildAccountForUnit(category, odf, producerType)
    local normalized = string.lower(utility.CleanString(category or ""))
    local cleanOdf = string.lower(utility.CleanString(odf or ""))
    local units = aiCore.Units[self.faction] or {}

    if normalized == "scavenger" or normalized == "tug"
        or (units.scavenger and cleanOdf == string.lower(units.scavenger))
        or (units.tug and cleanOdf == string.lower(units.tug)) then
        return "economy"
    end
    if normalized == "constructor"
        or (units.constructor and cleanOdf == string.lower(units.constructor))
        or (units.factory and cleanOdf == string.lower(units.factory))
        or (units.armory and cleanOdf == string.lower(units.armory))
        or (units.recycler and cleanOdf == string.lower(units.recycler)) then
        return "rebuild"
    end
    if normalized == "tower" or normalized == "turret" or normalized == "minelayer" then
        return "defense"
    end
    if normalized == "scout" and producerType == "recycler" then
        return "defense"
    end
    if normalized == "howitzer" or normalized == "siege" then
        return "offense"
    end
    if normalized == "apc" or normalized == "bomber" or normalized == "tank" or normalized == "lighttank"
        or normalized == "rockettank" or normalized == "unique" or normalized == "heavy" or normalized == "walker" then
        return "offense"
    end
    return "offense"
end

function aiCore.Team:GetBuildAccountForBuilding(odf)
    local cleanOdf = string.lower(utility.CleanString(odf or ""))
    local units = aiCore.Units[self.faction] or {}
    local meta = aiCore.GetOdfMeta(cleanOdf)
    local classLabel = meta and meta.classLabel or ""

    if cleanOdf == string.lower(units.recycler or "")
        or cleanOdf == string.lower(units.factory or "")
        or cleanOdf == string.lower(units.armory or "")
        or cleanOdf == string.lower(units.constructor or "") then
        return "rebuild"
    end
    if cleanOdf == string.lower(units.silo or "")
        or cleanOdf == string.lower(units.supply or "")
        or cleanOdf == string.lower(units.power or "")
        or cleanOdf == string.lower(units.sPower or "")
        or cleanOdf == string.lower(units.barracks or "")
        or cleanOdf == string.lower(units.commTower or "")
        or cleanOdf == string.lower(units.hangar or "")
        or cleanOdf == string.lower(units.hq or "") then
        return "economy"
    end
    if cleanOdf == string.lower(units.repair or "")
        or cleanOdf == string.lower(units.howitzer or "")
        or cleanOdf == string.lower(units.turret or "")
        or cleanOdf == string.lower(units.gunTower or "") then
        return "defense"
    end

    if classLabel == utility.ClassLabel.RECYCLER
        or classLabel == utility.ClassLabel.FACTORY
        or classLabel == utility.ClassLabel.ARMORY
        or classLabel == utility.ClassLabel.CONSTRUCTOR then
        return "rebuild"
    end
    if classLabel == utility.ClassLabel.SCRAP_SILO
        or classLabel == utility.ClassLabel.SUPPLY_DEPOT
        or classLabel == utility.ClassLabel.POWERPLANT
        or classLabel == utility.ClassLabel.BARRACKS
        or classLabel == "commtower" then
        return "economy"
    end
    if classLabel == utility.ClassLabel.REPAIR_DEPOT
        or classLabel == utility.ClassLabel.HOWITZER
        or classLabel == utility.ClassLabel.TURRET
        or classLabel == utility.ClassLabel.TURRET_TANK then
        return "defense"
    end

    return "economy"
end

function aiCore.Team:GetRuleUnitRoleBucket(category, odf)
    local normalized = string.lower(utility.CleanString(category or ""))
    local cleanOdf = string.lower(utility.CleanString(odf or ""))
    local units = aiCore.Units[self.faction] or {}
    local meta = aiCore.GetOdfMeta(cleanOdf)
    local classLabel = meta and meta.classLabel or ""

    if normalized == "" then
        if units.scavenger and cleanOdf == string.lower(units.scavenger) then normalized = "scavenger" end
        if units.tug and cleanOdf == string.lower(units.tug) then normalized = "tug" end
        if units.apc and cleanOdf == string.lower(units.apc) then normalized = "apc" end
        if units.minelayer and cleanOdf == string.lower(units.minelayer) then normalized = "minelayer" end
        if units.howitzer and cleanOdf == string.lower(units.howitzer) then normalized = "howitzer" end
        if units.turret and cleanOdf == string.lower(units.turret) then normalized = "turret" end
        if units.gunTower and cleanOdf == string.lower(units.gunTower) then normalized = "tower" end
        if units.constructor and cleanOdf == string.lower(units.constructor) then normalized = "constructor" end
        if units.recycler and cleanOdf == string.lower(units.recycler) then normalized = "recycler" end
        if units.factory and cleanOdf == string.lower(units.factory) then normalized = "factory" end
        if units.armory and cleanOdf == string.lower(units.armory) then normalized = "armory" end
    end

    if normalized == "" then
        if classLabel == utility.ClassLabel.PERSON then
            normalized = meta and meta.personRole or "pilot"
        elseif classLabel == utility.ClassLabel.SCAVENGER then
            normalized = "scavenger"
        elseif classLabel == utility.ClassLabel.TUG then
            normalized = "tug"
        elseif classLabel == utility.ClassLabel.APC then
            normalized = "apc"
        elseif classLabel == utility.ClassLabel.MINELAYER then
            normalized = "minelayer"
        elseif classLabel == utility.ClassLabel.HOWITZER then
            normalized = "howitzer"
        elseif classLabel == utility.ClassLabel.TURRET or classLabel == utility.ClassLabel.TURRET_TANK then
            normalized = "turret"
        elseif classLabel == utility.ClassLabel.CONSTRUCTOR then
            normalized = "constructor"
        elseif classLabel == utility.ClassLabel.RECYCLER then
            normalized = "recycler"
        elseif classLabel == utility.ClassLabel.FACTORY then
            normalized = "factory"
        elseif classLabel == utility.ClassLabel.ARMORY then
            normalized = "armory"
        end
    end

    if normalized == "recycler" or normalized == "factory" or normalized == "armory" or normalized == "constructor" then
        return normalized
    end
    if normalized == "pilot" or normalized == "sniper" or normalized == "soldier" then
        return nil
    end
    if normalized == "scavenger" then
        if self.Config.humanRules then return "utility" end -- a player's scavengers use utility slots
        return "economy" -- own bucket, no clamp: unitCaps.scavenger bounds it, and utility units must not starve it
    end
    if normalized == "tug" or normalized == "apc" or normalized == "minelayer" then
        return "utility"
    end
    if normalized == "howitzer" or normalized == "siege" or normalized == "turret" or normalized == "tower" then
        return "defense"
    end
    if normalized ~= "" then
        return "offense"
    end
    return (cleanOdf ~= "") and "offense" or nil
end

function aiCore.Team:GetRuleUnitRoleBucketForHandle(h)
    if not IsValid(h) or not IsAlive(h) or not IsCraft(h) then return nil end

    local cls = string.lower(utility.CleanString(GetClassLabel(h)))
    if cls == utility.ClassLabel.RECYCLER then return "recycler" end
    if cls == utility.ClassLabel.FACTORY then return "factory" end
    if cls == utility.ClassLabel.ARMORY then return "armory" end
    if cls == utility.ClassLabel.CONSTRUCTOR then return "constructor" end
    if string.find(cls, utility.ClassLabel.SCAVENGER) then
        return self.Config.humanRules and "utility" or "economy"
    end
    if string.find(cls, utility.ClassLabel.TUG)
        or string.find(cls, utility.ClassLabel.APC) or string.find(cls, utility.ClassLabel.MINELAYER) then
        return "utility"
    end
    if string.find(cls, utility.ClassLabel.HOWITZER) or string.find(cls, utility.ClassLabel.TURRET)
        or string.find(cls, utility.ClassLabel.TURRET_TANK) then
        return "defense"
    end
    if string.find(cls, utility.ClassLabel.PERSON) then
        return nil
    end
    return "offense"
end

local PlayerTeamSlotRanges = {
    -- Prefer the stock Lua TeamSlot constants at runtime. The numeric bounds
    -- are validated fallbacks for editor/test contexts where TeamSlot is absent
    -- (scriptutils.lua contains declaration placeholders, not runtime values).
    offense = { "MIN_OFFENSE", "MAX_OFFENSE", 5, 14 },
    defense = { "MIN_DEFENSE", "MAX_DEFENSE", 15, 24 },
    utility = { "MIN_UTILITY", "MAX_UTILITY", 25, 34 },
    power = { "MIN_POWER", "MAX_POWER", 45, 54 },
    comm = { "MIN_COMM", "MAX_COMM", 55, 59 },
    repair = { "MIN_REPAIR", "MAX_REPAIR", 60, 64 },
    supply = { "MIN_SUPPLY", "MAX_SUPPLY", 65, 69 },
    silo = { "MIN_SILO", "MAX_SILO", 70, 74 },
    barracks = { "MIN_BARRACKS", "MAX_BARRACKS", 75, 79 },
    guntower = { "MIN_GUNTOWER", "MAX_GUNTOWER", 80, 89 }
}

function aiCore.Team:GetNativeTeamSlotRange(key)
    local range = key and PlayerTeamSlotRanges[key] or nil
    if not range then return nil, nil end
    local fallbackMinimum, fallbackMaximum = range[3], range[4]
    local slots = rawget(_G, "TeamSlot")
    if slots then
        local minimum = tonumber(slots[range[1]])
        local maximum = tonumber(slots[range[2]])
        -- Reject the sequential values in declaration-only scriptutils stubs.
        if minimum and maximum and maximum >= minimum
            and (maximum - minimum) == (fallbackMaximum - fallbackMinimum) then
            return minimum, maximum
        end
    end
    return fallbackMinimum, fallbackMaximum
end

function aiCore.Team:GetNativeTeamSlotCount(key, naturalOnly)
    local minimum, maximum = self:GetNativeTeamSlotRange(key)
    if not minimum then return nil, nil end
    local capacity = maximum - minimum + 1
    if not GetTeamSlot then return nil, capacity end
    local count = 0
    local naturalObjects = self.naturalProducerObjects or aiCore.EmptyList
    for slot = minimum, maximum do
        local h = aiCore.SafeGetTeamSlot(slot, self.teamNum)
        if h and (not naturalOnly or naturalObjects[h]) then
            count = count + 1
        end
    end
    return count, capacity
end

function aiCore.Team:GetRuleSlotCap(bucket)
    if bucket == "offense" or bucket == "defense" or bucket == "utility" then
        local clamp = self.Config.naturalProducerUnitClamp
        if clamp == false then return nil end
        if clamp == nil then clamp = 10 end -- Compatibility with saves made before this option existed.
        if type(clamp) == "table" then clamp = clamp[bucket] end
        clamp = tonumber(clamp)
        if not clamp or clamp <= 0 then return nil end
        return math.floor(clamp)
    end
    local caps = self.Config.slotCaps or aiCore.EmptyList
    return caps[bucket]
end

function aiCore.Team:GetRuleUnitRoleCount(bucket, excludeJob)
    if not bucket then return 0 end

    local count = 0
    if bucket == "recycler" then
        count = IsValid(GetRecyclerHandle(self.teamNum)) and 1 or 0
    elseif bucket == "factory" then
        count = IsValid(GetFactoryHandle(self.teamNum)) and 1 or 0
    elseif bucket == "armory" then
        count = IsValid(GetArmoryHandle(self.teamNum)) and 1 or 0
    elseif bucket == "constructor" then
        count = IsValid(GetConstructorHandle(self.teamNum)) and 1 or 0
    else
        -- Only aiCore producer output consumes the optional clamp. Scripted
        -- BuildObject waves may occupy stock slots but remain exempt here.
        local nativeCount, capacity = self:GetNativeTeamSlotCount(bucket, true)
        local cap = self:GetRuleSlotCap(bucket)
        -- Units past the tenth have no slot: with a higher cap the slots alone would never reach it.
        if nativeCount ~= nil and not (cap and capacity and cap > capacity) then
            count = nativeCount
        else
            for obj in pairs(self.naturalProducerObjects or aiCore.EmptyList) do
                if IsValid(obj) and IsAlive(obj) and self:GetRuleUnitRoleBucketForHandle(obj) == bucket then
                    count = count + 1
                end
            end
        end
    end

    -- Player rules and skirmish's Advanced mode: as for a player, only units that exist or are being built take a slot. The queue
    -- is a wish list: ten scouts waiting at the Recycler kept every tank off the Factory's list.
    local waitingCounts = not self.Config.humanRules and self.Config.waitingOrdersTakeSlots ~= false
    local reservedJobs = {}
    for _, job in ipairs((producer.Queue and producer.Queue[self.teamNum]) or aiCore.EmptyList) do
        reservedJobs[job] = waitingCounts
        if waitingCounts and job ~= excludeJob and (not job.data or job.data.type ~= "building")
            and self:GetRuleUnitRoleBucket(job.data and job.data.category, job.odf) == bucket then
            count = count + 1
        end
    end

    for proc, active in pairs(producer.Orders or aiCore.EmptyList) do
        local job = (type(active) == "table" and active.job) or active
        if producer.GetOrderTeam(proc, active) == self.teamNum and job
            and not reservedJobs[job] and job ~= excludeJob
            and (not job.data or job.data.type ~= "building")
            and self:GetRuleUnitRoleBucket(job.data and job.data.category, job.odf) == bucket then
            count = count + 1
        end
    end

    return count
end

function aiCore.Team:GetRuleBuildingKey(odf, obj)
    local units = aiCore.Units[self.faction] or {}
    local cleanOdf = string.lower(utility.CleanString(odf or ""))
    local cls = obj and string.lower(utility.CleanString(GetClassLabel(obj))) or ""
    local meta = aiCore.GetOdfMeta(cleanOdf)
    local metaClass = meta and meta.classLabel or ""

    if cls == "" then
        cls = metaClass
    end

    if cls == utility.ClassLabel.RECYCLER or cleanOdf == string.lower(units.recycler or "") then return "recycler" end
    if cls == utility.ClassLabel.FACTORY or cleanOdf == string.lower(units.factory or "") then return "factory" end
    if cls == utility.ClassLabel.ARMORY or cleanOdf == string.lower(units.armory or "") then return "armory" end
    if cls == utility.ClassLabel.CONSTRUCTOR or cleanOdf == string.lower(units.constructor or "") then return "constructor" end
    if cls == utility.ClassLabel.POWERPLANT or cleanOdf == string.lower(units.power or "") or cleanOdf == string.lower(units.sPower or "") then return "power" end
    if cls == utility.ClassLabel.REPAIR_DEPOT or cleanOdf == string.lower(units.hangar or "") then return "repair" end
    if cls == utility.ClassLabel.SUPPLY_DEPOT or cleanOdf == string.lower(units.supply or "") then return "supply" end
    if cls == utility.ClassLabel.SCRAP_SILO or cleanOdf == string.lower(units.silo or "") then return "silo" end
    if cls == utility.ClassLabel.BARRACKS or cleanOdf == string.lower(units.barracks or "") then return "barracks" end
    if cls == "commtower" or cleanOdf == string.lower(units.commTower or "") then return "comm" end
    if cls == utility.ClassLabel.TURRET or cleanOdf == string.lower(units.gunTower or "") or cleanOdf == string.lower(units.gunTower2 or "") then return "guntower" end
    return nil
end

function aiCore.Team:GetRuleBuildingCap(key)
    if not key then return nil end
    if key == "recycler" or key == "factory" or key == "armory" or key == "constructor" then
        local configured = (self.Config.slotCaps or aiCore.EmptyList)[key]
        if configured == false then return nil end
        configured = tonumber(configured == nil and 1 or configured)
        return (configured and configured > 0) and math.floor(configured) or nil
    end
    local configured = (self.Config.buildingCaps or aiCore.EmptyList)[key]
    if configured == false then return nil end
    configured = tonumber(configured)
    local _, nativeCapacity = self:GetNativeTeamSlotCount(key)
    if not configured then return nativeCapacity end
    if configured <= 0 then return nil end
    configured = math.floor(configured)
    return nativeCapacity and math.min(configured, nativeCapacity) or configured
end

function aiCore.Team:GetRuleBuildingCount(key, excludeJob)
    if not key then return 0 end

    local nativeCount = self:GetNativeTeamSlotCount(key, true)
    local count = nativeCount or 0
    if nativeCount == nil then
        for obj in pairs(self.naturalProducerObjects or aiCore.EmptyList) do
            if IsValid(obj) and IsAlive(obj) and IsBuilding(obj) and self:GetRuleBuildingKey(GetOdf(obj), obj) == key then
                count = count + 1
            end
        end
    end

    if key == "recycler" then
        if IsValid(GetRecyclerHandle(self.teamNum)) then count = math.max(count, 1) end
    elseif key == "factory" then
        if IsValid(GetFactoryHandle(self.teamNum)) then count = math.max(count, 1) end
    elseif key == "armory" then
        if IsValid(GetArmoryHandle(self.teamNum)) then count = math.max(count, 1) end
    elseif key == "constructor" then
        if IsValid(GetConstructorHandle(self.teamNum)) then count = math.max(count, 1) end
    end

    for _, qItem in ipairs(self.constructorMgr.queue or aiCore.EmptyList) do
        if qItem ~= excludeJob and self:GetRuleBuildingKey(qItem.odf) == key then
            count = count + 1
        end
    end
    if self.constructorMgr.activeJob and self.constructorMgr.activeJob ~= excludeJob
        and self:GetRuleBuildingKey(self.constructorMgr.activeJob.odf) == key then
        count = count + 1
    end

    return count
end

function aiCore.Team:CanQueueUnitByRules(category, odf)
    local bucket = self:GetRuleUnitRoleBucket(category, odf)
    local cap = self:GetRuleSlotCap(bucket)
    if bucket and cap and self:GetRuleUnitRoleCount(bucket) >= cap then
        return false, string.format("%s cap %d reached", bucket, cap)
    end
    return true, nil
end

-- Player rules: Config.unitCaps checked again when a unit is about to be built. A unit that has just
-- rolled out is neither an order nor in the team's lists yet, so one order too many could be queued.
function aiCore.Team:IsAtUnitCap(odf)
    local caps = self.Config.humanRules and self.Config.unitCaps
    if not caps then return false end
    local units = aiCore.Units[self.faction] or aiCore.EmptyList
    for category, cap in pairs(caps) do
        if odf and units[category] == odf then
            local count = 0
            for h in AllCraft() do
                if IsValid(h) and IsAlive(h) and GetTeamNum(h) == self.teamNum and IsOdf(h, odf) then count = count + 1 end
            end
            for proc, active in pairs(producer.Orders or aiCore.EmptyList) do
                local order = (type(active) == "table" and active.job) or active
                if producer.GetOrderTeam(proc, active) == self.teamNum and order and order.odf == odf then
                    count = count + 1
                end
            end
            return count >= cap
        end
    end
    return false
end

function aiCore.Team:CanIssueUnitByRules(job)
    if not job then return true, nil end
    local special = job.data and job.data.special
    if not special and self:IsArmyExtra(job.odf) and self:HoldsExtrasForArmy() then
        return false, "first squad comes first"
    end
    if self:IsReplacingFactory() then
        local units = aiCore.Units[self.faction] or aiCore.EmptyList
        if job.odf ~= units.factory and job.odf ~= units.scavenger and job.odf ~= units.constructor then
            return false, "new Factory comes first"
        end
    end
    if not special and self:IsExtraOverBudget(job.odf) then return false, "army comes first" end
    if self:IsAtUnitCap(job.odf) then return false, "unit cap reached" end
    local bucket = self:GetRuleUnitRoleBucket(job.data and job.data.category, job.odf)
    local cap = self:GetRuleSlotCap(bucket)
    if bucket and cap and self:GetRuleUnitRoleCount(bucket, job) >= cap then
        return false, string.format("%s producer clamp %d reached", bucket, cap)
    end
    return true, nil
end

function aiCore.Team:CanQueueBuildingByRules(odf)
    local key = self:GetRuleBuildingKey(odf)
    local cap = self:GetRuleBuildingCap(key)
    if key and cap and self:GetRuleBuildingCount(key) >= cap then
        return false, string.format("%s cap %d reached", key, cap)
    end
    return true, nil
end

function aiCore.Team:CanIssueBuildingByRules(job)
    if not job then return true, nil end
    local key = self:GetRuleBuildingKey(job.odf)
    local cap = self:GetRuleBuildingCap(key)
    if key and cap and self:GetRuleBuildingCount(key, job) >= cap then
        return false, string.format("%s cap %d reached", key, cap)
    end
    return true, nil
end

function aiCore.Team:GetInfrastructureDeficit()
    local deficit = 0.0
    if not IsValid(GetRecyclerHandle(self.teamNum)) then deficit = deficit + 4.0 end
    if not IsValid(GetFactoryHandle(self.teamNum)) then deficit = deficit + 2.0 end
    if not IsValid(GetArmoryHandle(self.teamNum)) then deficit = deficit + 1.5 end
    if not IsValid(GetConstructorHandle(self.teamNum)) then deficit = deficit + 2.0 end
    return deficit
end

function aiCore.Team:GetStrategicPressureSummary()
    local defendPressure = 0.0
    local attackPressure = 0.0
    local bestDefend = 0.0
    local bestAttack = 0.0

    for _, goal in ipairs(self:RecomputeStrategicGoals(false)) do
        local value = (goal.threat or 0.0) + ((goal.scriptedValue or 0.0) * 0.5)
        if goal.mode == "defend" then
            defendPressure = defendPressure + value
            if value > bestDefend then bestDefend = value end
        else
            attackPressure = attackPressure + value + ((goal.enemyBuildings or 0.0) * 0.35)
            if value > bestAttack then bestAttack = value end
        end
    end

    return {
        defend = defendPressure,
        attack = attackPressure,
        peakDefend = bestDefend,
        peakAttack = bestAttack
    }
end

function aiCore.Team:ChooseModeStrategy(mode)
    local counter = self:GetCounterStrategy()
    local baseStrategy = self.baseStrategy or self.strategy or "Balanced"
    local scrapRatio = GetScrap(self.teamNum) / math.max(GetMaxScrap(self.teamNum), 1)

    if mode == "recover" then
        if counter == "Tank_Heavy" or counter == "Rocket_Heavy" then
            return counter
        end
        return "Balanced"
    end
    if mode == "defend" then
        return counter or "Tank_Heavy"
    end
    if mode == "harass" then
        if counter == "Rocket_Heavy" or counter == "APC_Heavy" then
            return counter
        end
        return "Light_Force"
    end
    if mode == "siege" then
        if scrapRatio > 0.55 then
            return "Howitzer_Heavy"
        end
        return "Bomber_Heavy"
    end
    if mode == "pressure" then
        return counter or baseStrategy
    end
    return counter or baseStrategy
end

function aiCore.Team:EvaluateStrategicMode()
    local enemyTeam = self:GetPrimaryEnemyTeam()
    if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end

    local ownStrength = aiCore.GetTeamCombatStrength(self.teamNum)
    local enemyStrength = aiCore.GetTeamCombatStrength(enemyTeam)
    local unitRatio = ownStrength / math.max(enemyStrength, 1.0)
    local scrapRatio = GetScrap(self.teamNum) / math.max(GetMaxScrap(self.teamNum), 1)
    local pressure = self:GetStrategicPressureSummary()
    local deficit = self:GetInfrastructureDeficit()
    local missionTime = GetTime()
    local hotspotScore = (self.scrapHotspots and self.scrapHotspots[1] and self.scrapHotspots[1].score) or 0.0
    local pressureThreshold = self.Config.strategicPressureThreshold or 4.0
    local bestSiege = 0.0

    for _, goal in ipairs(self:RecomputeStrategicGoals(false)) do
        if goal.mode == "attack" and (goal.siegeRisk or 0.0) > bestSiege then
            bestSiege = goal.siegeRisk or 0.0
        end
    end

    if deficit >= 3.5 or (scrapRatio <= (self.Config.strategicRecoverScrapRatio or 0.22) and unitRatio < 1.0)
        or unitRatio <= (self.Config.strategicRecoverRatio or 0.72) then
        return "recover",
            string.format("recover deficit=%.1f scrap=%.2f ratio=%.2f", deficit, scrapRatio, unitRatio)
    end

    if pressure.peakDefend >= pressureThreshold or pressure.defend >= (pressureThreshold * 1.5) then
        return "defend",
            string.format("defend pressure=%.2f ratio=%.2f", pressure.peakDefend, unitRatio)
    end

    if (missionTime >= (self.Config.strategicSiegeTime or 900.0) or bestSiege >= (self.Config.strategicSiegeRiskThreshold or 5.5))
        and unitRatio >= 0.95
        and pressure.attack >= (pressureThreshold * 0.8) then
        return "siege",
            string.format("siege t=%.0f attack=%.2f ratio=%.2f risk=%.2f", missionTime, pressure.attack, unitRatio, bestSiege)
    end

    if hotspotScore >= (self.Config.scrapHotspotMinValue or 8.0) and unitRatio >= 0.9 then
        return "harass",
            string.format("harass hotspot=%.2f ratio=%.2f", hotspotScore, unitRatio)
    end

    if unitRatio >= (self.Config.strategicAttackRatio or 1.15) and scrapRatio >= 0.30 then
        return "pressure",
            string.format("pressure ratio=%.2f scrap=%.2f", unitRatio, scrapRatio)
    end

    return "balanced",
        string.format("balanced ratio=%.2f scrap=%.2f defend=%.2f", unitRatio, scrapRatio, pressure.defend)
end

function aiCore.Team:UpdateBuildAccountState()
    self.buildAccountWeights = self.buildAccountWeights or { offense = 1.0, defense = 1.0, rebuild = 1.0, economy = 1.0 }
    self.buildAccountSpend = self.buildAccountSpend or { offense = 0.0, defense = 0.0, rebuild = 0.0, economy = 0.0 }

    local now = GetTime()
    local last = self.buildAccountUpdatedAt or now
    local delta = math.max(0.0, now - last)
    self.buildAccountUpdatedAt = now

    if delta > 0 then
        local decay = self.Config.buildAccountSpendDecay or 0.09
        local factor = math.exp(-decay * delta)
        for account, spent in pairs(self.buildAccountSpend) do
            self.buildAccountSpend[account] = math.max(0.0, (spent or 0.0) * factor)
        end
    end

    if now < (self.buildAccountTimer or 0.0) then
        return
    end
    self.buildAccountTimer = now + math.max(2.0, (self.Config.strategicFsmInterval or 18.0) * 0.25)

    local weights = { offense = 1.0, defense = 1.0, rebuild = 1.0, economy = 1.0 }
    local mode = self.strategicMode or "balanced"

    if mode == "recover" then
        weights.rebuild = 3.0
        weights.economy = 2.2
        weights.defense = 1.8
        weights.offense = 0.7
    elseif mode == "defend" then
        weights.defense = 2.8
        weights.rebuild = 1.8
        weights.economy = 1.2
        weights.offense = 0.9
    elseif mode == "harass" then
        weights.offense = 1.9
        weights.economy = 1.5
        weights.defense = 1.1
    elseif mode == "pressure" then
        weights.offense = 2.4
        weights.defense = 1.1
        weights.economy = 1.0
        weights.rebuild = 0.9
    elseif mode == "siege" then
        weights.offense = 2.6
        weights.defense = 1.0
        weights.economy = 0.9
        weights.rebuild = 0.9
    end

    local deficit = self:GetInfrastructureDeficit()
    if deficit > 0 then
        weights.rebuild = weights.rebuild + deficit
    end

    local pressure = self:GetStrategicPressureSummary()
    if pressure.defend > 0 then
        weights.defense = weights.defense + math.min(2.5, pressure.defend * 0.12)
    end

    local scrapRatio = GetScrap(self.teamNum) / math.max(GetMaxScrap(self.teamNum), 1)
    if scrapRatio < 0.25 then
        weights.economy = weights.economy + 0.7
        weights.offense = math.max(0.5, weights.offense - 0.25)
    end

    if self.Config.scrapAwareness and self.scrapHotspots and #self.scrapHotspots > 0 then
        weights.economy = weights.economy + 0.4
    end

    for account, value in pairs(weights) do
        self.buildAccountWeights[account] = math.max(0.25, value)
    end
end

function aiCore.Team:GetEffectiveBuildPriority(account, basePriority, data)
    self:UpdateBuildAccountState()

    local acct = account or (data and data.account) or "offense"
    local priority = tonumber(basePriority) or 999999
    local weight = (self.buildAccountWeights and self.buildAccountWeights[acct]) or 1.0
    local spent = (self.buildAccountSpend and self.buildAccountSpend[acct]) or 0.0
    local spendScale = self.Config.buildAccountSpendScale or 18.0
    local spendPenalty = spent / math.max(spendScale, 1.0)
    local weightBias = self.Config.buildAccountBias or 2.2

    return priority - ((weight - 1.0) * weightBias) + spendPenalty
end

function aiCore.Team:RecordBuildAccountSpend(account, amount)
    local acct = account or "offense"
    self.buildAccountSpend = self.buildAccountSpend or {}
    self.buildAccountSpend[acct] = (self.buildAccountSpend[acct] or 0.0) + math.max(0.0, amount or 0.0)
end

-- Strategic modes whose entry may switch the build plan (see UpdateStrategicFSM).
aiCore.TacticalStrategyModes = { defend = true, recover = true, siege = true, harass = true }

function aiCore.Team:UpdateStrategicFSM()
    if self.strategyLocked then
        self.strategicMode = self.strategicMode or "balanced"
        self:UpdateBuildAccountState()
        return
    end

    local now = GetTime()
    if now < (self.strategicModeTimer or 0.0) then
        return
    end
    self.strategicModeTimer = now + (self.Config.strategicFsmInterval or 18.0)

    local mode, reason = self:EvaluateStrategicMode()
    local modeChanged = (mode or "balanced") ~= self.strategicMode
    if mode ~= self.strategicMode then
        self.buildAccountTimer = 0.0
    end
    self.strategicMode = mode or "balanced"
    self.strategicModeReason = reason or "n/a"
    self.strategicModeStrategy = self:ChooseModeStrategy(self.strategicMode)
    self:UpdateBuildAccountState()

    -- Only on a mode change: in between, UpdateStrategyRotation picks counters within the mode
    -- and this tick used to undo them (and rebuild the lists) every 18 s.
    -- Only tactical modes push their own plan on entry (defend at once, the others once the
    -- current plan has run STRATEGY_MODE_MIN_DWELL). Balanced and pressure leave the plan to
    -- UpdateStrategyRotation: they used to reset it to the base plan on every mode flip.
    local tacticalMode = aiCore.TacticalStrategyModes[self.strategicMode] == true
    local settled = self.strategicMode == "defend" or
        GetTime() - (self.strategySince or 0) >= aiCore.Constants.STRATEGY_MODE_MIN_DWELL
    -- Entering a tactical mode marks its plan pending; it is applied once settled (it may be
    -- too soon after the last switch on the entry tick) and dropped when the mode ends.
    if modeChanged then self._modePlanPending = tacticalMode end
    if not tacticalMode or self.strategicModeStrategy == self.strategy then self._modePlanPending = nil end
    if self._modePlanPending and settled and self.strategicModeStrategy then
        self._modePlanPending = nil
        self._strategyReason = "mode " .. tostring(self.strategicMode) .. ": " .. tostring(self.strategicModeReason)
        self._applyingFsmStrategy = true
        self:SetStrategy(self.strategicModeStrategy)
        self._applyingFsmStrategy = nil
    end
end

function aiCore.Team:AddStrategicGoal(ref, priority, minForce, maxForce, mode, radius)
    self.strategicGoals = self.strategicGoals or {}
    table.insert(self.strategicGoals, {
        ref = ref,
        priority = priority or 0.0,
        minForce = minForce,
        maxForce = maxForce,
        mode = mode or "attack",
        radius = radius or self.Config.tacticalGoalRadius or 260.0
    })
    self.strategicGoalTimer = 0.0
end

-- One tick's view of a team's craft and buildings: position, class and threat flags read once.
-- The position scans below run for every building against every target; asking the engine again
-- for each pair cost 45-65 ms a recompute in a grown skirmish. A row list is reused only within
-- the same GetTime() and while GetCachedTeamTargets returns the same list.
local targetSnapshots = {}
local function GetTargetSnapshot(teamNum)
    local list = aiCore.GetCachedTeamTargets(teamNum)
    local now = GetTime()
    local snap = targetSnapshots[teamNum]
    if snap and snap.at == now and snap.list == list then return snap.rows end

    local rows = {}
    for _, obj in ipairs(list) do
        if IsValid(obj) and IsAlive(obj) then
            local pos = GetPosition(obj)
            if pos then
                local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
                local craft, building = IsCraft(obj), IsBuilding(obj)
                local risk = 0.0
                if cls == utility.ClassLabel.TURRET or string.find(cls, utility.ClassLabel.TURRET_TANK) then
                    risk = 1.5
                elseif string.find(cls, utility.ClassLabel.HOWITZER) then
                    risk = 2.0
                elseif cls == utility.ClassLabel.POWERPLANT then
                    risk = 0.85
                elseif string.find(cls, utility.ClassLabel.WALKER) then
                    risk = 1.75
                elseif craft and (string.find(cls, utility.ClassLabel.RECYCLER) or string.find(cls, utility.ClassLabel.FACTORY)) and IsDeployed(obj) then
                    risk = 1.1
                end
                rows[#rows + 1] = {
                    obj = obj,
                    x = pos.x, y = pos.y, z = pos.z,
                    building = building,
                    projectsThreat = craft or (building and (string.find(cls, utility.ClassLabel.HOWITZER)
                        or string.find(cls, utility.ClassLabel.TURRET)
                        or string.find(cls, utility.ClassLabel.TURRET_TANK)) ~= nil),
                    siegeRisk = risk
                }
            end
        end
    end
    targetSnapshots[teamNum] = { at = now, list = list, rows = rows }
    return rows
end

-- The scan centre as plain numbers, or nil when ref has no position (ResolveReferencePosition
-- hands a dead object's handle straight back, and indexing that would throw).
local function GetScanPosition(ref)
    local pos = ResolveReferencePosition(ref)
    if not pos then return nil end
    local ok, x, y, z = pcall(function() return pos.x, pos.y, pos.z end)
    if ok and x and y and z then return { x = x, y = y, z = z } end
    return nil
end

local function RowDistance(row, pos)
    local dx, dy, dz = row.x - pos.x, row.y - pos.y, row.z - pos.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Only rows in range need a strength, so it is filled on first use.
local function RowStrength(row)
    local strength = row.strength
    if not strength then
        strength = aiCore.EstimateCombatStrength(row.obj)
        row.strength = strength
    end
    return strength
end

function aiCore.Team:GetEnemyThreatAtPosition(pos, enemyTeam, radius)
    pos = GetScanPosition(pos)
    if not pos then return 0.0, nil, 999999 end

    local bestThreat = nil
    local bestDist = 999999
    local total = 0.0
    radius = radius or self.Config.tacticalThreatRadius or 220.0

    for _, row in ipairs(GetTargetSnapshot(enemyTeam)) do
        if row.projectsThreat then
            local d = RowDistance(row, pos)
            if d <= radius then
                total = total + RowStrength(row)
                if d < bestDist then
                    bestThreat = row.obj
                    bestDist = d
                end
            end
        end
    end

    return total, bestThreat, bestDist
end

function aiCore.Team:GetRelaxedThreatAtPosition(pos, enemyTeam, radius)
    local baseRadius = radius or self.Config.tacticalThreatRadius or 220.0
    local total, bestThreat, bestDist = self:GetEnemyThreatAtPosition(pos, enemyTeam, baseRadius)
    local cycles = math.max(0, math.floor(self.Config.tacticalRelaxationCycles or 0))
    local coeff = self.Config.tacticalRelaxationCoefficient or 0.0
    local step = self.Config.tacticalRelaxationStep or baseRadius

    pos = GetScanPosition(pos)
    if not pos or cycles <= 0 or coeff <= 0.0 then
        return total, bestThreat, bestDist
    end

    local maxRadius = baseRadius + (step * cycles)
    for _, row in ipairs(GetTargetSnapshot(enemyTeam)) do
        if row.projectsThreat then
            local d = RowDistance(row, pos)
            if d > baseRadius and d <= maxRadius then
                local ring = math.ceil((d - baseRadius) / math.max(step, 1.0))
                local bleed = coeff ^ math.max(ring, 1)
                total = total + (RowStrength(row) * bleed)
                if bestThreat == nil or not IsValid(bestThreat) or d < bestDist then
                    bestThreat = row.obj
                    bestDist = d
                end
            end
        end
    end

    return total, bestThreat, bestDist
end

function aiCore.Team:CountBuildingsNearPosition(teamNum, pos, radius)
    pos = GetScanPosition(pos)
    if not pos then return 0 end
    local count = 0
    for _, row in ipairs(GetTargetSnapshot(teamNum)) do
        if row.building and RowDistance(row, pos) <= radius then
            count = count + 1
        end
    end
    return count
end

function aiCore.Team:GetBuildingGoalWeight(obj)
    if not IsValid(obj) then return 0 end
    local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
    if string.find(cls, utility.ClassLabel.RECYCLER)
        or string.find(cls, utility.ClassLabel.FACTORY)
        or string.find(cls, utility.ClassLabel.ARMORY)
        or string.find(cls, utility.ClassLabel.CONSTRUCTOR) then
        return 3
    end
    if string.find(cls, utility.ClassLabel.REPAIR_DEPOT)
        or string.find(cls, utility.ClassLabel.SUPPLY_DEPOT)
        or string.find(cls, utility.ClassLabel.HOWITZER)
        or string.find(cls, utility.ClassLabel.TURRET)
        or string.find(cls, utility.ClassLabel.TURRET_TANK) then
        return 2
    end
    if string.find(cls, utility.ClassLabel.POWERPLANT)
        or string.find(cls, utility.ClassLabel.BARRACKS) then
        return 1.5
    end
    return 1
end

function aiCore.Team:GetEconomicTargetValue(obj, hotspotPos)
    if not IsValid(obj) or not IsAlive(obj) then return 0.0 end

    local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
    local value = 0.0

    if string.find(cls, utility.ClassLabel.CONSTRUCTOR) then
        value = 5.5
    elseif cls == utility.ClassLabel.REPAIR_DEPOT or cls == utility.ClassLabel.SUPPLY_DEPOT then
        value = 5.0
    elseif cls == utility.ClassLabel.SCRAP_SILO or string.find(cls, "silo") then
        value = 4.5
    elseif cls == utility.ClassLabel.POWERPLANT then
        value = 3.75
    elseif cls == utility.ClassLabel.BARRACKS then
        value = 2.5
    elseif string.find(cls, utility.ClassLabel.RECYCLER)
        or string.find(cls, utility.ClassLabel.FACTORY)
        or string.find(cls, utility.ClassLabel.ARMORY) then
        value = 3.25
        if self.Config.killProducers then
            if string.find(cls, utility.ClassLabel.RECYCLER) then
                value = 9.0
            elseif string.find(cls, utility.ClassLabel.FACTORY) then
                value = 7.5
            end
        end
    end

    if hotspotPos and value > 0.0 and DistanceBetweenRefs(obj, hotspotPos) <= (self.Config.scrapDenyRadius or 160.0) then
        value = value + 1.75
    end

    return value
end

function aiCore.Team:GetHotspotDenialValue(pos)
    if not pos or not self.scrapHotspots then return 0.0 end

    local best = 0.0
    local radius = self.Config.scrapDenyRadius or 160.0
    for _, hotspot in ipairs(self.scrapHotspots) do
        local d = DistanceBetweenRefs(hotspot.position, pos)
        if d <= radius then
            local value = (hotspot.totalValue or 0.0) + ((hotspot.denyScore or 0.0) * 0.5)
            value = value * (1.0 - (d / math.max(radius, 1.0)))
            if value > best then
                best = value
            end
        end
    end

    return best
end

function aiCore.Team:GetSiegeRiskAtPosition(pos, enemyTeam, radius)
    pos = GetScanPosition(pos)
    if not pos then return 0.0 end

    local risk = 0.0
    radius = radius or (self.Config.tacticalThreatRadius or 220.0)

    for _, row in ipairs(GetTargetSnapshot(enemyTeam)) do
        if row.siegeRisk > 0.0 and RowDistance(row, pos) <= radius then
            risk = risk + row.siegeRisk
        end
    end

    return risk
end

-- 1.0 plus what is left of attackForceMargin since the last attack left (or the first look).
function aiCore.Team:GetAttackMargin()
    local margin = self.Config.attackForceMargin or 0.0
    if margin <= 0.0 then return 1.0 end
    -- A full army cannot grow: waiting would gain nothing.
    local cap = self:GetRuleSlotCap("offense")
    if cap and self:GetRuleUnitRoleCount("offense") >= cap then return 1.0 end
    local now = GetTime()
    if not self.attackWaitFrom or self.attackWaitFrom > now then self.attackWaitFrom = now end
    local waited = (now - self.attackWaitFrom) / math.max(self.Config.attackMarginFade or 180.0, 1.0)
    return 1.0 + margin * math.max(0.0, 1.0 - waited)
end

-- The next attack needs the margin again. Teams without one keep their goal schedule.
function aiCore.Team:NoteAttackLaunched()
    if (self.Config.attackForceMargin or 0.0) <= 0.0 then return end
    self.attackWaitFrom = GetTime()
    self.strategicGoalTimer = 0.0
end

function aiCore.Team:FinalizeStrategicGoal(goal)
    local minRatio = self.Config.tacticalMinMatchingForceRatio or 1.0
    local maxRatio = self.Config.tacticalMaxMatchingForceRatio or 2.25
    local buildingMin = self.Config.tacticalBuildingDefenseForceMin or 1.0
    local buildingMax = self.Config.tacticalBuildingDefenseForceMax or 2.0
    local buildingWeight = (goal.friendlyBuildings or 0) + (goal.enemyBuildings or 0)

    local minForce = (goal.threat or 0.0) * minRatio + (buildingWeight * buildingMin)
    local maxForce = (goal.threat or 0.0) * maxRatio + (buildingWeight * buildingMax)

    if goal.mode == "attack" then
        minForce = math.max(minForce, 2.0)
        local siegeForce = (goal.siegeRisk or 0.0) * (self.Config.tacticalSiegeForceFactor or 0.8)
        minForce = (minForce + siegeForce) * self:GetAttackMargin()
        maxForce = maxForce + (siegeForce * 1.35)
    elseif goal.mode == "defend" then
        minForce = math.max(minForce, 1.5)
    end

    if goal.minForce then
        minForce = math.max(minForce, goal.minForce)
    end
    if goal.maxForce then
        maxForce = math.max(maxForce, goal.maxForce)
    end

    goal.requiredMinForce = minForce
    goal.requiredMaxForce = math.max(maxForce, minForce)
    return goal
end

-- Recycler, Factory and Armory are craft to the engine, not buildings, and the best goals of all.
local function IsStrategicGoalObject(obj)
    local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
    if cls == "weaponmine" then return false end -- a building to the engine, but no goal
    if IsBuilding(obj) then return true end
    return cls == utility.ClassLabel.RECYCLER or cls == utility.ClassLabel.FACTORY or cls == utility.ClassLabel.ARMORY
end

function aiCore.Team:RecomputeStrategicGoals(force)
    local now = GetTime()
    if not force and now < (self.strategicGoalTimer or 0.0) and self.strategicGoalCache then
        return self.strategicGoalCache
    end

    local goals = {}
    local enemyTeam = self:GetPrimaryEnemyTeam()
    if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end
    local goalRadius = self.Config.tacticalGoalRadius or 260.0

    for _, obj in ipairs(aiCore.GetCachedTeamTargets(enemyTeam)) do
        if IsValid(obj) and IsAlive(obj) and IsStrategicGoalObject(obj) then
            local pos = GetPosition(obj)
            local threat = 0.0
            local siegeRisk = 0.0
            if pos then
                threat = self:GetRelaxedThreatAtPosition(pos, enemyTeam, self.Config.tacticalThreatRadius or 220.0)
                siegeRisk = self:GetSiegeRiskAtPosition(pos, enemyTeam, (self.Config.tacticalThreatRadius or 220.0) * 1.1)
            end
            local hotspotDenial = self:GetHotspotDenialValue(pos)
            local economicValue = self:GetEconomicTargetValue(obj, pos)
            table.insert(goals, self:FinalizeStrategicGoal({
                key = obj,
                mode = "attack",
                target = obj,
                anchor = obj,
                position = pos,
                radius = goalRadius,
                threat = threat,
                friendlyBuildings = 0,
                enemyBuildings = self:GetBuildingGoalWeight(obj),
                scriptedValue = economicValue + hotspotDenial,
                economicValue = economicValue,
                hotspotDenial = hotspotDenial,
                siegeRisk = siegeRisk
            }))
        end
    end

    for _, obj in ipairs(aiCore.GetCachedTeamTargets(self.teamNum)) do
        if IsValid(obj) and IsAlive(obj) and IsStrategicGoalObject(obj) then
            local pos = GetPosition(obj)
            local threat, attacker = self:GetRelaxedThreatAtPosition(pos, enemyTeam, self.Config.tacticalThreatRadius or 220.0)
            local healthRatio = Clamp((GetCurHealth(obj) or GetMaxHealth(obj) or 1.0) / math.max(GetMaxHealth(obj) or 1.0, 1.0), 0.0,
                1.0)
            local pressure = (1.0 - healthRatio) * 4.0
            -- Old damage raises a threat, it is none by itself: it held the army at home.
            if threat > 0.0 then
                table.insert(goals, self:FinalizeStrategicGoal({
                    key = "defend:" .. tostring(obj),
                    mode = "defend",
                    target = attacker,
                    anchor = obj,
                    position = pos,
                    radius = goalRadius,
                    threat = threat + pressure,
                    friendlyBuildings = self:GetBuildingGoalWeight(obj),
                    enemyBuildings = 0,
                    scriptedValue = pressure
                }))
            end
        end
    end

    for _, goal in ipairs(self.strategicGoals or aiCore.EmptyList) do
        local pos = ResolveReferencePosition(goal.ref)
        if pos then
            local threat, attacker = self:GetRelaxedThreatAtPosition(pos, enemyTeam, goal.radius or goalRadius)
            local enemyBuildings = self:CountBuildingsNearPosition(enemyTeam, pos, goal.radius or goalRadius)
            local friendlyBuildings = self:CountBuildingsNearPosition(self.teamNum, pos, goal.radius or goalRadius)
            local target = attacker
            local siegeRisk = self:GetSiegeRiskAtPosition(pos, enemyTeam, goal.radius or goalRadius)
            local hotspotDenial = self:GetHotspotDenialValue(pos)
            local economicValue = IsValid(goal.ref) and self:GetEconomicTargetValue(goal.ref, pos) or 0.0

            if goal.mode ~= "defend" and IsValid(goal.ref) then
                target = goal.ref
            end

            table.insert(goals, self:FinalizeStrategicGoal({
                key = GetStrategicRefKey(goal.ref),
                mode = goal.mode or "attack",
                target = target,
                anchor = goal.ref,
                position = pos,
                radius = goal.radius or goalRadius,
                threat = threat,
                friendlyBuildings = friendlyBuildings,
                enemyBuildings = enemyBuildings,
                scriptedValue = (goal.priority or 0.0) + hotspotDenial + economicValue,
                economicValue = economicValue,
                hotspotDenial = hotspotDenial,
                siegeRisk = siegeRisk,
                minForce = goal.minForce,
                maxForce = goal.maxForce
            }))
        end
    end

    self.strategicGoalCache = goals
    self.strategicGoalTimer = now + (self.Config.tacticalRecomputeInterval or 8.0)
    return goals
end

function aiCore.Team:ScoreStrategicGoal(goal, originRef, previousGoalKey)
    local goalPos = goal.position or ResolveReferencePosition(goal.anchor or goal.target)
    if not goalPos then return -999999 end

    local distance = DistanceBetweenRefs(originRef, goalPos)
    local score = 0.0
    score = score + ((self.Config.tacticalThreatPriority or 150.0) * (goal.threat or 0.0))
    score = score - ((self.Config.tacticalDistancePriority or 3.0) * (distance / 50.0))
    score = score + ((self.Config.tacticalDefendBuildingsPriority or 30.0) * (goal.friendlyBuildings or 0.0))
    score = score + ((self.Config.tacticalAttackEnemyBasePriority or 75.0) * (goal.enemyBuildings or 0.0))
    score = score + ((self.Config.tacticalScriptedPriority or 50.0) * (goal.scriptedValue or 0.0))
    score = score + ((self.Config.tacticalEconomicPriority or 70.0) * (goal.economicValue or 0.0))
    score = score + ((self.Config.tacticalHotspotDenialPriority or 55.0) * (goal.hotspotDenial or 0.0))

    if previousGoalKey ~= nil and previousGoalKey == goal.key then
        score = score + (self.Config.tacticalPersistencePriority or 30.0)
    end
    if self.lastLaunchedGoalKey ~= nil and self.lastLaunchedGoalKey == goal.key then
        score = score + ((self.Config.tacticalPersistencePriority or 30.0) * 0.5)
    end
    if goal.mode == "defend" then
        score = score + (self.Config.tacticalDefenseBias or 15.0)
    elseif (goal.siegeRisk or 0.0) > 0.0 then
        if self.strategicMode == "siege" then
            score = score + ((self.Config.tacticalSiegePriority or 35.0) * (goal.siegeRisk or 0.0))
        else
            score = score - ((self.Config.tacticalSiegeAvoidance or 18.0) * (goal.siegeRisk or 0.0))
        end
    end

    return score
end

function aiCore.Team:SelectStrategicGoal(originRef, availableStrength, opts)
    opts = opts or {}
    local bestGoal = nil
    local bestScore = -999999

    for _, goal in ipairs(self:RecomputeStrategicGoals(opts.forceRecompute)) do
        local includeGoal = true
        if opts.attackOnly and goal.mode ~= "attack" then includeGoal = false end
        if opts.defenseOnly and goal.mode ~= "defend" then includeGoal = false end
        -- Beside a native AIP a launch that must fail costs the units the AIP's orders.
        if self.Config.nativePlan and goal.mode == "attack" and goal.target ~= nil
            and not (IsValid(goal.target) and IsAlive(goal.target)) then includeGoal = false end

        if includeGoal then
            local requiredMin = goal.requiredMinForce or 0.0
            local enoughForce = opts.allowUnderstrength or availableStrength == nil or availableStrength >= requiredMin
            if enoughForce then
                local score = self:ScoreStrategicGoal(goal, originRef, opts.previousGoalKey)
                if score > bestScore then
                    bestGoal = goal
                    bestScore = score
                end
            end
        end
    end

    return bestGoal, bestScore
end

function aiCore.Team:GetPoolStrength()
    local total = 0.0
    for _, u in ipairs(self.pool) do
        local cls = string.lower(utility.CleanString(GetClassLabel(u)))
        if IsValid(u) and IsAlive(u) and not IsSpecializedPoolClass(cls) then
            total = total + aiCore.EstimateCombatStrength(u)
        end
    end
    return total
end

function aiCore.Team:BuildSquadFromPoolForGoal(goal)
    local ranked = {}
    for _, u in ipairs(self.pool) do
        local cls = string.lower(utility.CleanString(GetClassLabel(u)))
        if IsValid(u) and IsAlive(u) and not IsSpecializedPoolClass(cls) then
            table.insert(ranked, { unit = u, strength = aiCore.EstimateCombatStrength(u) })
        end
    end

    table.sort(ranked, function(a, b) return a.strength > b.strength end)

    local minUnits = self.Config.tacticalMinSquadUnits or 3
    local maxUnits = self.Config.tacticalMaxSquadUnits or 5
    local neededForce = goal and goal.requiredMinForce or 0.0
    local chosen = {}
    local totalStrength = 0.0

    for _, entry in ipairs(ranked) do
        table.insert(chosen, entry.unit)
        totalStrength = totalStrength + entry.strength
        -- The goal was picked with the whole pool in mind, so a big one gets a big squad.
        if #chosen >= minUnits and totalStrength >= neededForce then break end
        if #chosen >= maxUnits and neededForce <= 0.0 then break end
    end

    if #chosen < minUnits then
        return nil, nil, 0.0
    end
    if goal and totalStrength + 0.01 < (goal.requiredMinForce or 0.0) then
        return nil, nil, totalStrength
    end

    for _, unit in ipairs(chosen) do
        RemoveFromList(self.pool, unit)
        if self.Config.nativePlan then
            self.squadUnits = self.squadUnits or {}
            self.squadUnits[unit] = true
        end
    end

    local leader = table.remove(chosen, 1)
    if not IsValid(leader) then
        for _, unit in ipairs(chosen) do
            UniqueInsert(self.pool, unit)
        end
        return nil, nil, 0.0
    end

    local squad = aiCore.Squad:new(leader)
    squad.teamObj = self
    squad.estimatedStrength = totalStrength
    for _, member in ipairs(chosen) do
        if IsValid(member) then
            squad:AddMember(member)
        end
    end

    return squad, leader, totalStrength
end

local function IsMine(obj)
    return string.lower(utility.CleanString(GetClassLabel(obj))) == "weaponmine"
end

function aiCore.Team:ResolveStrategicGoalTarget(goalState, reach)
    local mode = goalState.goalMode or goalState.mode or "attack"
    local anchor = goalState.goalAnchor or goalState.anchor
    local pos = goalState.goalPos or goalState.position or ResolveReferencePosition(anchor)
    local radius = goalState.goalRadius or goalState.radius or self.Config.tacticalGoalRadius or 260.0
    if not pos then return nil end
    if mode == "defend" then reach = radius end

    local enemyTeam = self:GetPrimaryEnemyTeam()
    if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end

    local best = nil
    local bestScore = 999999
    for _, obj in ipairs(aiCore.GetCachedTeamTargets(enemyTeam)) do
        if IsValid(obj) and IsAlive(obj) and (IsCraft(obj) or IsBuilding(obj)) and not IsMine(obj) then
            local d = DistanceBetweenRefs(obj, pos)
            if not reach or d <= reach then
                local score = d
                if IsBuilding(obj) then score = score - 20.0 end
                if mode ~= "defend" then
                    score = score - ((self:GetEconomicTargetValue(obj, pos) or 0.0) * 55.0)
                    score = score - (self:GetHotspotDenialValue(GetPosition(obj)) * 40.0)
                end
                if mode == "defend" and not IsCraft(obj) then score = score + 40.0 end
                if score < bestScore then
                    best = obj
                    bestScore = score
                end
            end
        end
    end

    return best
end

aiCore.OdfScrapValue = {} -- odf name -> scrap value (a field holds many pieces of a few odfs)
function aiCore.Team:GetObjectScrapValue(obj)
    if not IsValid(obj) then return 0.0 end
    local name = GetOdf(obj)
    if aiCore.OdfScrapValue[name] then return aiCore.OdfScrapValue[name] end
    local odf = OpenODF(name)
    if not odf then return 1.0 end
    local value = GetODFInt(odf, "GameObjectClass", "scrapValue", 0)
    if value <= 0 then
        value = GetODFInt(odf, "GameObjectClass", "scrapCost", 0)
    end
    aiCore.OdfScrapValue[name] = math.max(1.0, value)
    return aiCore.OdfScrapValue[name]
end

function aiCore.Team:AddScrapMemory(pos, value, sourceTag)
    if not pos or value <= 0 then return end
    self.scrapMemory = self.scrapMemory or {}
    table.insert(self.scrapMemory, {
        position = SetVector(pos.x, pos.y, pos.z),
        value = value,
        source = sourceTag or "battle",
        expiresAt = GetTime() + (self.Config.scrapHotspotMemoryDuration or 120.0)
    })
end

function aiCore.Team:TrackCombatLossesForScrap()
    self.scrapTrackedUnits = self.scrapTrackedUnits or {}

    for h, state in pairs(self.scrapTrackedUnits) do
        if not IsValid(h) or not IsAlive(h) then
            if state.position and (state.strength or 0.0) >= 1.5 then
                self:AddScrapMemory(state.position, state.strength, "loss")
            end
            self.scrapTrackedUnits[h] = nil
        end
    end

    for _, u in ipairs(self.combatUnits or aiCore.EmptyList) do
        if IsValid(u) and IsAlive(u) then
            self.scrapTrackedUnits[u] = self.scrapTrackedUnits[u] or {}
            local state = self.scrapTrackedUnits[u]
            local pos = GetPosition(u)
            if pos then
                state.position = SetVector(pos.x, pos.y, pos.z)
                state.time = GetTime()
                state.strength = aiCore.EstimateCombatStrength(u)
            end
        end
    end
end

function aiCore.Team:GetNearestFriendlyScrapDropoff(pos)
    local best = nil
    local bestDist = 999999

    local recycler = GetRecyclerHandle(self.teamNum)
    if IsValid(recycler) then
        best = recycler
        bestDist = DistanceBetweenRefs(recycler, pos)
    end

    for _, obj in ipairs(aiCore.GetCachedTeamTargets(self.teamNum)) do
        if IsValid(obj) and IsAlive(obj) and IsBuilding(obj) then
            local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
            if cls == utility.ClassLabel.SCRAP_SILO then
                local d = DistanceBetweenRefs(obj, pos)
                if d < bestDist then
                    best = obj
                    bestDist = d
                end
            end
        end
    end

    return best, bestDist
end

function aiCore.Team:HasPlannedSiloNear(pos, radius)
    local siloOdf = aiCore.Units[self.faction].silo
    if not siloOdf then return false end
    radius = radius or 120.0

    for _, building in pairs(self.buildingList) do
        if building.odf == siloOdf and DistanceBetweenRefs(building.path, pos) <= radius then
            return true
        end
    end
    for _, obj in ipairs(aiCore.GetCachedTeamTargets(self.teamNum)) do
        if IsValid(obj) and IsAlive(obj) and IsBuilding(obj) then
            local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
            if (cls == utility.ClassLabel.SCRAP_SILO or IsOdf(obj, siloOdf)) and DistanceBetweenRefs(obj, pos) <= radius then
                return true
            end
        end
    end
    return false
end

function aiCore.Team:CountExistingOrPlannedBuildingsNear(pos, radius, matcher)
    if not pos or not matcher then return 0 end

    local count = 0
    for _, building in pairs(self.buildingList) do
        -- A plan whose building exists is counted by the live-object loop below.
        local built = IsValid(building.handle) and IsAlive(building.handle)
        if not built and DistanceBetweenRefs(building.path, pos) <= radius and matcher(building.odf, nil, true) then
            count = count + 1
        end
    end

    for _, obj in ipairs(aiCore.GetCachedTeamTargets(self.teamNum)) do
        if IsValid(obj) and IsAlive(obj) and IsBuilding(obj) and DistanceBetweenRefs(obj, pos) <= radius then
            if matcher(GetOdf(obj), obj, false) then
                count = count + 1
            end
        end
    end

    return count
end

-- Enemy team for building/outpost helpers. When GetPrimaryEnemyTeam finds none, fall back to a
-- team on the other side of the human/AI divide that is not allied; -1 when there is no enemy
-- (never a hard-coded team 1/2 guess, which can name an ally).
function aiCore.Team:GetBuildingEnemyTeam()
    local enemyTeam = self:GetPrimaryEnemyTeam()
    if enemyTeam >= 0 then return enemyTeam end
    local selfHuman = aiCore.IsHumanTeam(self.teamNum)
    for team = 1, 15 do
        if team ~= self.teamNum and not self:IsFriendlyTeam(team) and aiCore.IsHumanTeam(team) ~= selfHuman then
            return team
        end
    end
    return -1
end

function aiCore.Team:GetNearestEnemyProducerDistance(pos)
    local enemyTeam = self:GetBuildingEnemyTeam()
    if enemyTeam < 0 then return 999999 end

    local best = 999999
    local recycler = GetRecyclerHandle(enemyTeam)
    if IsValid(recycler) then
        best = math.min(best, DistanceBetweenRefs(recycler, pos))
    end

    local factory = GetFactoryHandle(enemyTeam)
    if IsValid(factory) then
        best = math.min(best, DistanceBetweenRefs(factory, pos))
    end

    if best >= 999999 then
        local enemyAi = aiCore.ActiveTeams and aiCore.ActiveTeams[enemyTeam] or nil
        local enemyCenter = enemyAi and enemyAi:GetBaseCenter(true) or nil
        if enemyCenter then
            best = math.min(best, DistanceBetweenRefs(enemyCenter, pos))
        end
    end

    return best
end

-- Sites AddBuilding refused are remembered so the planners move on to another candidate
-- instead of proposing (and failing on) the same spot every pass.
function aiCore.Team:BanPlanningSite(pos)
    local resolved = ResolveBuildingPosition(pos)
    if not resolved then return end
    self.bannedPlanningSites = self.bannedPlanningSites or {}
    table.insert(self.bannedPlanningSites, { x = resolved.x, z = resolved.z, expiresAt = GetTime() + 120.0 })
end

function aiCore.Team:IsPlanningSiteBanned(pos, radius)
    local resolved = ResolveBuildingPosition(pos)
    if not resolved or not self.bannedPlanningSites then return false end
    local now = GetTime()
    local sites = self.bannedPlanningSites
    for i = #sites, 1, -1 do
        if sites[i].expiresAt and sites[i].expiresAt <= now then table.remove(sites, i) end
    end
    for _, site in ipairs(sites) do
        if FlatDistance(site, resolved) <= (radius or 15.0) then return true end
    end
    return false
end

function aiCore.Team:FindOutpostStructureLocation(anchorPos, focusPos, odf, minDist, maxDist)
    if not anchorPos or not odf then return nil end

    minDist = minDist or 28.0
    maxDist = maxDist or 80.0
    local facingBase = focusPos or anchorPos

    for dist = minDist, maxDist, 12.0 do
        for angle = 0, 315, 45 do
            local rad = math.rad(angle)
            local testPos = SetVector(
                anchorPos.x + math.cos(rad) * dist,
                anchorPos.y,
                anchorPos.z + math.sin(rad) * dist
            )
            testPos.y = GetTerrainHeight(testPos.x, testPos.z)
            if aiCore.IsAreaFlat(testPos, 12, 6, 0.92, 0.65) and self:CheckBuildingSpacing(odf, testPos, 45)
                and not self:IsPlanningSiteBanned(testPos) then
                return aiCore.BuildDirectionalMatrix(testPos, Normalize(facingBase - testPos))
            end
        end
    end

    return nil
end

-- Dynamic defense (Config.dynamicDefense, off by default): towers and their power
-- go where threats actually reach the base, not only on a fixed ring. Every
-- dynamicDefenseInterval s, the enemy strength seen in each of 8 sectors around
-- the base is added to a decaying per-sector memory; the sector facing the enemy
-- base gets a standing bias so it is fortified first. The hottest sector that is
-- still short of towers gets a power plant (if it has no power) and then a tower.
local DEFENSE_SECTORS = 8

local function IsTowerObject(odf, obj, towerOdf)
    if obj then
        local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
        if cls == utility.ClassLabel.TURRET or string.find(cls, utility.ClassLabel.TURRET_TANK) then
            return true
        end
    end
    return odf == towerOdf
end

local function EnemyBasePosition(teamNum)
    if not teamNum or teamNum < 0 then return nil end
    local ref = GetRecyclerHandle(teamNum)
    if not IsValid(ref) then ref = GetFactoryHandle(teamNum) end
    if IsValid(ref) then return GetPosition(ref) end
    return nil
end

-- Queues power (when the spot has none) or a tower at `spot`, facing `facing`.
-- Returns true when it queued something.
function aiCore.Team:PlanDefensePoint(spot, facing, towerOdf, powerOdf, minDist, maxDist)
    if powerOdf and not self:HasBuildingPower(spot, true) and self:CanQueueBuildingByRules(powerOdf) then
        local powerPos = self:FindOutpostStructureLocation(spot, facing, powerOdf, minDist, maxDist)
        if powerPos then
            if not self:AddBuilding(powerOdf, powerPos) then self:BanPlanningSite(powerPos) end
            return true
        end
        return false
    end
    if not self:CanQueueBuildingByRules(towerOdf) then return false end
    local towerPos = self:FindOutpostStructureLocation(spot, facing, towerOdf, minDist, maxDist)
    if towerPos then
        if not self:AddBuilding(towerOdf, towerPos) then self:BanPlanningSite(towerPos) end
        return true
    end
    return false
end

function aiCore.Team:UpdateDynamicDefense()
    local now = GetTime()
    if now < (self.dynamicDefenseAt or 0.0) then return end
    self.dynamicDefenseAt = now + (self.Config.dynamicDefenseInterval or 30.0)

    local center = self:GetBaseCenter(false)
    if not center then return end
    local units = aiCore.Units[self.faction] or {}
    local towerOdf = units.gunTower
    if not towerOdf then return end
    local powerOdf = units[aiCore.DetectWorldPower()] or units.sPower

    local enemyTeam = self:GetPrimaryEnemyTeam()
    local enemyPos = EnemyBasePosition(enemyTeam)
    local enemyAngle = enemyPos and math.atan2(enemyPos.z - center.z, enemyPos.x - center.x) or nil

    local ring = self.Config.dynamicDefenseRadius or 150.0
    local decay = self.Config.dynamicDefenseDecay or 0.85
    local perSector = self.Config.dynamicDefenseTowersPerSector or 2
    local memory = self.defenseThreatMemory or {}
    self.defenseThreatMemory = memory

    local bestPos, bestScore = nil, 0.0
    for i = 1, DEFENSE_SECTORS do
        local angle = (i - 1) * (2 * math.pi / DEFENSE_SECTORS)
        local pos = SetVector(center.x + math.cos(angle) * ring, 0, center.z + math.sin(angle) * ring)
        pos.y = GetTerrainHeight(pos.x, pos.z)

        local threat = 0.0
        if enemyTeam and enemyTeam >= 0 then
            threat = self:GetEnemyThreatAtPosition(pos, enemyTeam, ring * 0.8) or 0.0
        end
        memory[i] = (memory[i] or 0.0) * decay + threat

        local score = memory[i]
        if enemyAngle then
            local diff = math.abs(math.atan2(math.sin(angle - enemyAngle), math.cos(angle - enemyAngle)))
            if diff <= math.pi / DEFENSE_SECTORS then
                score = score + (self.Config.dynamicDefenseEnemyBias or 1.0)
            end
        end

        local towers = self:CountExistingOrPlannedBuildingsNear(pos, ring * 0.6,
            function(odf, obj) return IsTowerObject(odf, obj, towerOdf) end)
        if towers < perSector then
            score = score / (1.0 + towers)
            if score > bestScore then bestPos, bestScore = pos, score end
        end
    end

    if not bestPos or bestScore < (self.Config.dynamicDefenseMinScore or 0.5) then return end
    -- Towers face outward, power sits on the base side.
    local outward = SetVector(2 * bestPos.x - center.x, bestPos.y, 2 * bestPos.z - center.z)
    self:PlanDefensePoint(bestPos, outward, towerOdf, powerOdf, 12.0, 60.0)
end

-- Forward outposts (Config.forwardOutposts, off by default): a fortified point
-- (power, towers, supply) on the line toward the enemy base, at
-- forwardOutpostFraction of the distance, clear of the enemy's producers. Up to
-- forwardOutpostCount of them; a destroyed one is rebuilt on a later pass.
-- Player rules: a constructor that has just put up a silo far from home builds the planned barracks,
-- supply depot and hangar right there, where the army fights, instead of driving home and back for
-- each. Returns the queue index of such a job, its site moved to the rig.
function aiCore.Team:PickFieldJob(queue, rig, now)
    if not self.Config.humanRules or self:HoldsExtrasForArmy() then return nil end
    local center = self:GetBaseCenter()
    local units = aiCore.Units[self.faction]
    if not center or not units or FlatDistance(GetPosition(rig), center) <= aiCore.Constants.BUILD_REMOTE_DISTANCE then
        return nil
    end
    local silo = nil
    for _, h in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
        if IsValid(h) and IsAlive(h) and IsOdf(h, units.silo) and GetDistance(h, rig) < 150.0 then silo = h break end
    end
    if not silo then return nil end
    local anchor = GetPosition(silo)
    for _, key in ipairs({ "barracks", "supply", "hangar" }) do
        for index, job in ipairs(queue) do
            if job.odf == units[key] and (key ~= "barracks" or GetPilot(self.teamNum) < 3)
                and (not job.retryAt or job.retryAt <= now)
                and GetScrap(self.teamNum) >= (producer.GetOdfCosts(job.odf) or 0) then
                local pos = self:FindOutpostStructureLocation(anchor, center, job.odf, 30.0, 100.0)
                local old = { job.path, job.deferUntil, job.fieldJob }
                if pos then
                    job.path, job.deferUntil, job.fieldJob = pos, nil, true
                    if not self:GetBuildJobDeferReason(job) then
                        local planned = self.buildingList[job.priority]
                        if planned and planned.odf == job.odf then planned.path = pos end
                        print("aiCore: Team " .. self.teamNum .. " builds " .. job.odf .. " beside its silo")
                        return index
                    end
                    job.path, job.deferUntil, job.fieldJob = old[1], old[2], old[3]
                end
            end
        end
    end
    return nil
end

function aiCore.Team:UpdateForwardOutposts()
    local now = GetTime()
    if now < (self.forwardOutpostAt or 0.0) then return end
    self.forwardOutpostAt = now + (self.Config.forwardOutpostInterval or 45.0)
    if now < (self.Config.forwardOutpostDelay or 240.0) then return end

    if self:HoldsExtrasForArmy() then return end

    local center = self:GetBaseCenter(false)
    local enemyPos = EnemyBasePosition(self:GetPrimaryEnemyTeam())
    if not center or not enemyPos then return end
    local dx, dz = enemyPos.x - center.x, enemyPos.z - center.z
    local dist = math.sqrt(dx * dx + dz * dz)
    if dist < (self.Config.forwardOutpostMinBaseDistance or 700.0) then return end

    local units = aiCore.Units[self.faction] or {}
    local towerOdf, supplyOdf = units.gunTower, units.supply
    local powerOdf = units[aiCore.DetectWorldPower()] or units.sPower
    if not towerOdf or not powerOdf then return end

    self.forwardOutpostAnchors = self.forwardOutpostAnchors or {}
    local anchors = self.forwardOutpostAnchors
    local wanted = math.max(0, math.floor(self.Config.forwardOutpostCount or 1))
    local support = self.Config.forwardOutpostSupportRadius or 110.0
    local towersWanted = math.max(1, math.floor(self.Config.forwardOutpostTowerCount or 2))
    local enemyClear = self.Config.forwardOutpostEnemyProducerRadius or 450.0

    -- Pick anchors: along the line, then fanned to the sides for a second one.
    if #anchors < wanted then
        local base = self.Config.forwardOutpostFraction or 0.4
        local tries = { { base, 0 }, { base - 0.08, 1 }, { base - 0.08, -1 }, { base + 0.08, 0 } }
        for _, t in ipairs(tries) do
            if #anchors >= wanted then break end
            local s = t[2] * (self.Config.forwardOutpostSpread or 180.0)
            local px = center.x + dx * t[1] - (dz / dist) * s
            local pz = center.z + dz * t[1] + (dx / dist) * s
            local p = SetVector(px, GetTerrainHeight(px, pz), pz)
            local taken = false
            for _, a in ipairs(anchors) do
                local ax, az = a.x - p.x, a.z - p.z
                if ax * ax + az * az < (support * 2) ^ 2 then taken = true break end
            end
            if not taken and not self:IsPlanningSiteBanned(p)
                and self:GetNearestEnemyProducerDistance(p) >= enemyClear then
                anchors[#anchors + 1] = p
            end
        end
    end

    -- One structure per pass, the first anchor still short of something.
    for _, anchor in ipairs(anchors) do
        if not self:HasBuildingPower(anchor, true) then
            if self:PlanDefensePoint(anchor, enemyPos, towerOdf, powerOdf, 12.0, 70.0) then return end
        else
            local towers = self:CountExistingOrPlannedBuildingsNear(anchor, support,
                function(odf, obj) return IsTowerObject(odf, obj, towerOdf) end)
            if towers < towersWanted then
                if self:PlanDefensePoint(anchor, enemyPos, towerOdf, nil, 20.0, 80.0) then return end
            elseif supplyOdf and self.Config.forwardOutpostSupply ~= false then
                local supplies = self:CountExistingOrPlannedBuildingsNear(anchor, support,
                    function(odf, obj)
                        local cls = obj and string.lower(utility.CleanString(GetClassLabel(obj))) or ""
                        return (obj and cls == utility.ClassLabel.SUPPLY_DEPOT) or odf == supplyOdf
                    end)
                if supplies == 0 and self:CanQueueBuildingByRules(supplyOdf) then
                    local pos = self:FindOutpostStructureLocation(anchor, center, supplyOdf, 30.0, 90.0)
                    if pos then
                        if not self:AddBuilding(supplyOdf, pos) then self:BanPlanningSite(pos) end
                        return
                    end
                end
            end
        end
    end
end

function aiCore.Team:FindSiloLocationNearHotspot(centerPos)
    if not centerPos then return nil end
    local distances = { 25.0, 40.0, 55.0, 70.0 }

    for _, dist in ipairs(distances) do
        for angle = 0, 315, 45 do
            local rad = math.rad(angle)
            local testPos = SetVector(
                centerPos.x + math.cos(rad) * dist,
                centerPos.y,
                centerPos.z + math.sin(rad) * dist
            )
            testPos.y = GetTerrainHeight(testPos.x, testPos.z)
            local isFlat = aiCore.IsAreaFlat(testPos, 14, 6, 0.94, 0.68)
            if isFlat then
                local ok = self:CheckBuildingSpacing(aiCore.Units[self.faction].silo, testPos, 65)
                if ok and not self:IsPlanningSiteBanned(testPos) then
                    return testPos
                end
            end
        end
    end

    return nil
end

function aiCore.Team:GetEnemyScrapDenyTarget(centerPos, radius)
    local enemyTeam = self:GetBuildingEnemyTeam()
    if enemyTeam < 0 then return nil, -999999 end

    local best = nil
    local bestScore = -999999
    radius = radius or (self.Config.scrapDenyRadius or 160.0)

    for _, obj in ipairs(aiCore.GetCachedTeamTargets(enemyTeam)) do
        if IsValid(obj) and IsAlive(obj) and DistanceBetweenRefs(obj, centerPos) <= radius then
            local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
            local score = -DistanceBetweenRefs(obj, centerPos)
            if string.find(cls, utility.ClassLabel.SCAVENGER) then
                score = score + 12.0
            elseif string.find(cls, utility.ClassLabel.CONSTRUCTOR) then
                score = score + 10.0
            elseif cls == utility.ClassLabel.SCRAP_SILO or string.find(cls, "silo") then
                score = score + 9.0
            elseif IsBuilding(obj) then
                score = score + 2.0
            end
            if score > bestScore then
                best = obj
                bestScore = score
            end
        end
    end

    return best, bestScore
end

-- Loose scrap this team may plan with. Under player rules only what lay on the map at the start
-- (fields any player knows); scrap dropped later has to be seen by its own units first.
function aiCore.Team:GetKnownScrap()
    if not self.Config.humanRules then return aiCore.GetCachedScrapObjects() end
    if not self.startScrapFinal then
        self.startScrapFinal = (aiCore.ObjectCache.rescans or 0) == 0
        self.startScrap = {}
        for _, obj in ipairs(aiCore.GetCachedScrapObjects()) do table.insert(self.startScrap, obj) end
        return self.startScrap
    end
    return self.knownScrap or self.startScrap
end

-- Player rules: wreckage counts once one of the team's own craft has been near it. The list is
-- rebuilt from handles, so it need not be saved: what is still in sight is found again.
-- How far a unit sees: its radar range, 200 m when the ODF has none.
local sightRanges = {}
local function SightRange(h)
    local name = string.lower(utility.CleanString(GetOdf(h)))
    local range = sightRanges[name]
    if not range then
        local odf = OpenODF(name .. ".odf") or OpenODF(name)
        range = odf and tonumber((GetODFFloat(odf, "CraftClass", "rangeScan", 0.0))) or 0.0
        if range <= 0.0 then range = aiCore.Constants.SIGHT_RANGE end
        sightRanges[name] = range
    end
    return range
end

-- Fog of war (player rules only): notes the enemies this team's units and buildings see now.
-- Craft are remembered for SIGHT_MEMORY seconds, buildings until they are gone. An enemy
-- Recycler is always known: a player knows where the others start.
function aiCore.Team:Look()
    if not self.Config.humanRules then return end
    local now = GetTime()
    if self.known and now < (self.lookAt or 0.0) then return end
    self.lookAt = now + 1.0
    local cache, eyes = aiCore.ObjectCache, {}
    for _, list in ipairs({ cache.teamCraft[self.teamNum] or aiCore.EmptyList,
        cache.teamBuildings[self.teamNum] or aiCore.EmptyList }) do
        for _, h in ipairs(list) do
            if IsValid(h) and IsAlive(h) then
                local p, r = GetPosition(h), SightRange(h)
                if p then eyes[#eyes + 1] = { p.x, p.z, r * r } end
            end
        end
    end
    local before, sightings, known = self.sightings or {}, {}, {}
    for enemy = 1, 15 do
        if enemy ~= self.teamNum and not IsTeamAllied(enemy, self.teamNum) then
            local lists = { craft = {}, buildings = {}, targets = {} }
            for _, kind in ipairs({ "craft", "buildings" }) do
                for _, h in ipairs(cache[kind == "craft" and "teamCraft" or "teamBuildings"][enemy] or aiCore.EmptyList) do
                    local p = IsValid(h) and IsAlive(h) and GetPosition(h) or nil
                    if p then
                        local note = before[h]
                        for _, eye in ipairs(eyes) do
                            local dx, dz = p.x - eye[1], p.z - eye[2]
                            if dx * dx + dz * dz <= eye[3] and not (kind == "craft" and IsCloaked(h)) then
                                note = { x = p.x, y = p.y, z = p.z, at = now }
                                break
                            end
                        end
                        if not note and h == GetRecyclerHandle(enemy) then
                            note = { x = p.x, y = p.y, z = p.z, at = now }
                        end
                        if note and (kind == "buildings" or h == GetRecyclerHandle(enemy)
                                or now - note.at <= aiCore.Constants.SIGHT_MEMORY) then
                            sightings[h] = note
                            lists[kind][#lists[kind] + 1] = h
                            lists.targets[#lists.targets + 1] = h
                        end
                    end
                end
            end
            known[enemy] = lists
        end
    end
    self.sightings, self.known = sightings, known
end

-- True when the team knows of this object. Without player rules it knows everything.
function aiCore.Team:Knows(h)
    if not self.Config.humanRules then return IsValid(h) end
    return h ~= nil and IsValid(h) and (self.sightings or aiCore.EmptyList)[h] ~= nil
end

-- Where the team last saw an object, and how many seconds ago; nil when it does not know it.
function aiCore.Team:LastSeen(h)
    if not h or not IsValid(h) then return nil end
    if not self.Config.humanRules then return GetPosition(h), 0.0 end
    local note = (self.sightings or aiCore.EmptyList)[h]
    if not note then return nil end
    return SetVector(note.x, note.y, note.z), GetTime() - note.at
end

-- The enemy player's own craft: its handle, where it was last seen and how many seconds ago.
function aiCore.Team:EnemyPlayer()
    for _, p in ipairs(aiCore.GetHumanPlayers()) do
        if IsValid(p) and IsAlive(p) and GetTeamNum(p) ~= self.teamNum
            and not IsTeamAllied(GetTeamNum(p), self.teamNum) then
            local pos, age = self:LastSeen(p)
            if pos then return p, pos, age end
        end
    end
    return nil
end

-- Where to send a scout: the scrap field nobody has looked at for longest, or the way to the enemy.
function aiCore.Team:PickScoutPoint()
    self.scoutedAt = self.scoutedAt or {}
    local points = {}
    for _, hotspot in ipairs(self.scrapHotspots or aiCore.EmptyList) do
        if hotspot.position then points[#points + 1] = hotspot.position end
    end
    local enemy = GetRecyclerHandle(self:GetPrimaryEnemyTeam())
    if IsValid(enemy) then points[#points + 1] = GetPosition(enemy) end
    local best, bestAt, bestKey
    for _, p in ipairs(points) do
        local key = string.format("%d:%d", math.floor(p.x / 100), math.floor(p.z / 100))
        local at = self.scoutedAt[key] or -1
        if not best or at < bestAt then best, bestAt, bestKey = p, at, key end
    end
    if bestKey then self.scoutedAt[bestKey] = GetTime() end
    return best
end

function aiCore.Team:LookForScrap()
    if not self.Config.humanRules or not self.startScrapFinal then return end
    local seen = self.seenScrap or {}
    local start = {}
    for _, obj in ipairs(self.startScrap) do start[obj] = true end
    local craft = aiCore.GetCachedTeamCraft(self.teamNum)
    local known, stillSeen = {}, {}
    for _, obj in ipairs(aiCore.GetCachedScrapObjects()) do
        if IsValid(obj) then
            local ok = start[obj] or seen[obj]
            if not ok then
                for _, h in ipairs(craft) do
                    if IsValid(h) and IsAlive(h) and GetDistance(h, obj) <= aiCore.Constants.SCRAP_SIGHT then
                        ok = true
                        break
                    end
                end
            end
            if ok then
                known[#known + 1] = obj
                if not start[obj] then stillSeen[obj] = true end
            end
        end
    end
    self.seenScrap, self.knownScrap = stillSeen, known
end

function aiCore.Team:RefreshScrapHotspots()
    self:LookForScrap()
    self.scrapHotspots = {}
    self.scrapMemory = self.scrapMemory or {}

    local now = GetTime()
    local survivors = {}
    for _, memory in ipairs(self.scrapMemory) do
        if now < (memory.expiresAt or 0.0) then
            table.insert(survivors, memory)
        end
    end
    self.scrapMemory = survivors

    local clusterRadius = self.Config.scrapHotspotRadius or 110.0
    local minValue = self.Config.scrapHotspotMinValue or 8.0
    local clusters = {}

    for _, obj in ipairs(self:GetKnownScrap()) do
        if IsValid(obj) then
            local pos = GetPosition(obj)
            local value = self:GetObjectScrapValue(obj)
            local chosen = nil
            for _, cluster in ipairs(clusters) do
                if DistanceBetweenRefs(cluster.position, pos) <= clusterRadius then
                    chosen = cluster
                    break
                end
            end

            if not chosen then
                chosen = {
                    position = SetVector(pos.x, pos.y, pos.z),
                    scrapValue = 0.0,
                    scrapCount = 0,
                    targetScrap = obj,
                    targetScrapValue = value,
                    scrapHandles = {}
                }
                table.insert(clusters, chosen)
            end

            chosen.scrapHandles[#chosen.scrapHandles + 1] = obj
            chosen.scrapValue = chosen.scrapValue + value
            chosen.scrapCount = chosen.scrapCount + 1
            if chosen.targetScrap == nil or not IsValid(chosen.targetScrap) or value > (chosen.targetScrapValue or 0.0) then
                chosen.targetScrap = obj
                chosen.targetScrapValue = value
            end

            local weight = value / math.max(chosen.scrapValue, 1.0)
            chosen.position = chosen.position + ((pos - chosen.position) * weight)
            chosen.position.y = GetTerrainHeight(chosen.position.x, chosen.position.z)
        end
    end

    self.scrapFields = clusters -- every field, also those too small to plan around
    for _, cluster in ipairs(clusters) do
        local battleValue = 0.0
        for _, memory in ipairs(self.scrapMemory) do
            if DistanceBetweenRefs(memory.position, cluster.position) <= (clusterRadius * 1.35) then
                battleValue = battleValue + (memory.value or 0.0)
            end
        end

        local enemyTeam = self:GetPrimaryEnemyTeam()
        if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end
        local _, dropoffDist = self:GetNearestFriendlyScrapDropoff(cluster.position)
        local denyTarget, denyScore = self:GetEnemyScrapDenyTarget(cluster.position)
        local enemyThreat = self:GetRelaxedThreatAtPosition(cluster.position, enemyTeam, self.Config.tacticalThreatRadius or 220.0)
        cluster.battleValue = battleValue
        cluster.dropoffDist = dropoffDist or 999999
        cluster.totalValue = cluster.scrapValue + (battleValue * (self.Config.scrapHotspotBattleWeight or 1.4))
        cluster.denyTarget = denyTarget
        cluster.denyScore = math.max(0.0, denyScore or 0.0)
        cluster.enemyThreat = enemyThreat or 0.0
        cluster.contested = IsValid(denyTarget) or (cluster.enemyThreat >= (self.Config.scrapHotspotOutpostContestedThreat or 2.5))
        cluster.score = cluster.totalValue - ((cluster.dropoffDist or 0.0) / 80.0)
        if IsValid(denyTarget) then
            cluster.score = cluster.score + 4.0
        end
        cluster.score = cluster.score + (cluster.denyScore * 0.35) + (cluster.enemyThreat * 0.5)

        if cluster.totalValue >= minValue then
            table.insert(self.scrapHotspots, cluster)
        end
    end

    table.sort(self.scrapHotspots, function(a, b) return (a.score or 0.0) > (b.score or 0.0) end)
end

-- The engine's scavengers find work by themselves, but only among scrap their team has seen: with
-- the fields around the base empty they park for good. As a player would, drive a parked one to
-- the nearest known piece with Goto; it collects there and comes home by itself. (A SCAVENGE
-- order ignores its target.) Fields held by the enemy are left alone.
function aiCore.Team:SendParkedScavengers()
    if not self.scavengers or #self.scavengers == 0 then return end
    if aiCore.IsHumanTeam(self.teamNum) then return end -- a player may have parked it on purpose
    local now = GetTime()
    self.scrapClaims = self.scrapClaims or {}
    local since = self.scavParkedSince or {}
    local parked = {}
    local full = GetScrap(self.teamNum) >= GetMaxScrap(self.teamNum)

    for _, scav in ipairs(self.scavengers) do
        if not full and IsValid(scav) and IsAlive(scav) and not IsSelected(scav)
            and GetCurrentCommand(scav) == AiCommand.NONE then
            local v = GetVelocity(scav)
            if v.x * v.x + v.z * v.z < 2.25 then parked[scav] = since[scav] or now end
        end
        if parked[scav] and now - parked[scav] >= 8.0 then
            local best, bestDist = nil, math.huge
            for _, field in ipairs(self.scrapFields or aiCore.EmptyList) do
                if not field.contested then
                    for _, piece in ipairs(field.scrapHandles) do
                        if IsValid(piece) and now >= (self.scrapClaims[piece] or 0.0) then
                            local d = GetDistance(scav, piece)
                            if d < bestDist then best, bestDist = piece, d end
                        end
                    end
                end
            end
            if best and aiCore.CanIssueCommand(scav, AiCommand.GO) then
                self.scrapClaims[best] = now + 90.0
                Goto(scav, best, 0)
                aiCore.RecordCommand(scav, AiCommand.GO, best)
                parked[scav] = nil
            end
        end
    end
    self.scavParkedSince = parked
end

-- True while the constructor is far from the base or has a job there.
function aiCore.Team:IsConstructorAway()
    local rig = self.constructorMgr and self.constructorMgr.handle
    local center = self:GetBaseCenter()
    if not IsValid(rig) or not center then return false end
    if FlatDistance(GetPosition(rig), center) > aiCore.Constants.BUILD_REMOTE_DISTANCE then return true end
    local job = self.constructorMgr.activeJob
    local pos = job and ResolveJobPosition(job.path)
    return pos ~= nil and type(pos) ~= "string"
        and FlatDistance(pos, center) > aiCore.Constants.BUILD_REMOTE_DISTANCE
end

-- Player rules: scavengers go along with the constructor that builds a silo at a scrap field, so
-- they fill up there while it goes up. Two stay with the scrap at home. Once per silo.
function aiCore.Team:SendScavengersToNewSilo()
    if not self.Config.humanRules or aiCore.IsHumanTeam(self.teamNum) then return end
    local mgr = self.constructorMgr
    local job = mgr and mgr.activeJob
    if not job or job.scavengersSent or job.odf ~= aiCore.Units[self.faction].silo then return end
    local site = ResolveJobPosition(job.path)
    if not site or type(site) == "string" or not IsValid(mgr.handle) then return end
    if FlatDistance(GetPosition(mgr.handle), site) > aiCore.Constants.SILO_SCAVENGER_CALL then return end

    local now = GetTime()
    self.scrapClaims = self.scrapClaims or {}
    local pieces = {}
    for _, piece in ipairs(self:GetKnownScrap()) do
        if IsValid(piece) and now >= (self.scrapClaims[piece] or 0.0) then
            local d = FlatDistance(GetPosition(piece), site)
            if d <= 200.0 then pieces[#pieces + 1] = { piece = piece, dist = d } end
        end
    end
    table.sort(pieces, function(a, b) return a.dist < b.dist end)
    local scavs = {}
    for _, scav in ipairs(self.scavengers or aiCore.EmptyList) do
        if IsValid(scav) and IsAlive(scav) then
            scavs[#scavs + 1] = { scav = scav, dist = FlatDistance(GetPosition(scav), site) }
        end
    end
    table.sort(scavs, function(a, b) return a.dist < b.dist end)
    job.scavengersSent = true
    for i = 1, math.min(#pieces, #scavs - 2) do
        local scav, piece = scavs[i].scav, pieces[i].piece
        self.scrapClaims[piece] = now + 90.0
        Goto(scav, piece, 0)
        aiCore.RecordCommand(scav, AiCommand.GO, piece)
    end
end

function aiCore.Team:PlanHotspotOutpost()
    if not self.Config.autoBuild or not self.Config.manageConstructor then return end
    if not IsValid(self.constructorMgr.handle) or IsBusy(self.constructorMgr.handle) then return end
    if GetTime() < (self.scrapOutpostTimer or 0.0) then return end

    local units = aiCore.Units[self.faction] or {}
    local siloOdf = units.silo
    local powerOdf = units.power or units.sPower
    local repairOdf = units.hangar
    local supplyOdf = units.supply
    local towerOdf = units.gunTower
    local supportRadius = self.Config.scrapHotspotOutpostSupportRadius or 120.0

    for _, hotspot in ipairs(self.scrapHotspots or aiCore.EmptyList) do
        local producerDist = self:GetNearestEnemyProducerDistance(hotspot.position)
        local richEnough = (hotspot.totalValue or 0.0) >= (self.Config.scrapHotspotOutpostValue or 24.0)
        local remoteEnough = (hotspot.dropoffDist or 0.0) >= (self.Config.scrapHotspotOutpostDropoffDistance or 330.0)
        local safeEnough = producerDist >= (self.Config.scrapHotspotOutpostEnemyProducerRadius or 600.0)

        if richEnough and remoteEnough and safeEnough then
            local anchor = hotspot.outpostAnchor
            if not anchor then
                anchor = self:FindSiloLocationNearHotspot(hotspot.position)
                hotspot.outpostAnchor = anchor
            end

            if anchor then
                local needSilo = not self:HasPlannedSiloNear(anchor, supportRadius)
                if needSilo and siloOdf then
                    -- The silo's income pays for the rest of the outpost, so it goes ahead of it.
                    local added = self:AddBuilding(siloOdf,
                        aiCore.BuildDirectionalMatrix(anchor, Normalize(hotspot.position - anchor)), 11)
                    if not added then
                        -- Rejected: drop the cached anchor and ban it so the next pass picks another.
                        self:BanPlanningSite(anchor)
                        hotspot.outpostAnchor = nil
                    end
                    self.scrapOutpostTimer = GetTime() + (self.Config.scrapHotspotOutpostCooldown or 10.0)
                    return
                end
                if self:HoldsExtrasForArmy() then return end

                if powerOdf then
                    local powerCount = self:CountExistingOrPlannedBuildingsNear(anchor, supportRadius,
                        function(odf, obj)
                            local cls = obj and string.lower(utility.CleanString(GetClassLabel(obj))) or ""
                            return (obj and cls == utility.ClassLabel.POWERPLANT) or odf == powerOdf
                        end)
                    if powerCount == 0 then
                        local powerPos = self:FindOutpostStructureLocation(anchor, hotspot.position, powerOdf, 30.0, 70.0)
                        if powerPos then
                            if not self:AddBuilding(powerOdf, powerPos) then self:BanPlanningSite(powerPos) end
                            self.scrapOutpostTimer = GetTime() + (self.Config.scrapHotspotOutpostCooldown or 10.0)
                            return
                        end
                    end
                end

                if hotspot.contested and repairOdf then
                    local repairCount = self:CountExistingOrPlannedBuildingsNear(anchor, supportRadius,
                        function(odf, obj)
                            local cls = obj and string.lower(utility.CleanString(GetClassLabel(obj))) or ""
                            return (obj and cls == utility.ClassLabel.REPAIR_DEPOT) or odf == repairOdf
                        end)
                    if repairCount == 0 then
                        local repairPos = self:FindOutpostStructureLocation(anchor, hotspot.position, repairOdf, 34.0, 78.0)
                        if repairPos then
                            if not self:AddBuilding(repairOdf, repairPos) then self:BanPlanningSite(repairPos) end
                            self.scrapOutpostTimer = GetTime() + (self.Config.scrapHotspotOutpostCooldown or 10.0)
                            return
                        end
                    end
                end

                if supplyOdf and ((hotspot.totalValue or 0.0) >= ((self.Config.scrapHotspotOutpostValue or 24.0) + 8.0) or hotspot.contested) then
                    local supplyCount = self:CountExistingOrPlannedBuildingsNear(anchor, supportRadius,
                        function(odf, obj)
                            local cls = obj and string.lower(utility.CleanString(GetClassLabel(obj))) or ""
                            return (obj and cls == utility.ClassLabel.SUPPLY_DEPOT) or odf == supplyOdf
                        end)
                    if supplyCount == 0 then
                        local supplyPos = self:FindOutpostStructureLocation(anchor, hotspot.position, supplyOdf, 40.0, 84.0)
                        if supplyPos then
                            if not self:AddBuilding(supplyOdf, supplyPos) then self:BanPlanningSite(supplyPos) end
                            self.scrapOutpostTimer = GetTime() + (self.Config.scrapHotspotOutpostCooldown or 10.0)
                            return
                        end
                    end
                end

                if towerOdf then
                    local desiredTowers = math.max(1, math.floor(self.Config.scrapHotspotOutpostTowerCount or 2))
                    local towerCount = self:CountExistingOrPlannedBuildingsNear(anchor, supportRadius,
                        function(odf, obj)
                            local cls = obj and string.lower(utility.CleanString(GetClassLabel(obj))) or ""
                            return (obj and (cls == utility.ClassLabel.TURRET or string.find(cls, utility.ClassLabel.TURRET_TANK))) or odf == towerOdf
                        end)
                    if towerCount < desiredTowers then
                        local towerPos = self:FindOutpostStructureLocation(anchor, hotspot.position, towerOdf, 44.0, 92.0)
                        if towerPos then
                            if not self:AddBuilding(towerOdf, towerPos) then self:BanPlanningSite(towerPos) end
                            self.scrapOutpostTimer = GetTime() + (self.Config.scrapHotspotOutpostCooldown or 10.0)
                            return
                        end
                    end
                end
            end
        end
    end
end

-- Player rules: fields can be small and many, so a further silo goes where it saves the scavengers
-- the most driving over all fields around it. Returns the fields worth one, the best first.
function aiCore.Team:GetRegionalSiloFields()
    local out = {}
    for _, field in ipairs(self.scrapFields or aiCore.EmptyList) do
        local dropoff = field.dropoffDist or 999999
        if not field.contested and dropoff >= (self.Config.scrapHotspotSiloDropoffDistance or 260.0)
            and dropoff < self:GetNearestEnemyProducerDistance(field.position)
            and not self:HasPlannedSiloNear(field.position, 130.0) then
            local value, saved = 0.0, 0.0
            for _, other in ipairs(self.scrapFields) do
                local dist = DistanceBetweenRefs(field.position, other.position)
                local gain = (other.dropoffDist or 999999) - dist
                if not other.contested and dist <= aiCore.Constants.SILO_REGION and gain > 0 then
                    value = value + (other.totalValue or 0.0)
                    saved = saved + (other.totalValue or 0.0) * gain
                end
            end
            if value >= (self.Config.scrapHotspotSiloValue or 14.0) then
                out[#out + 1] = { position = field.position, saved = saved }
            end
        end
    end
    table.sort(out, function(a, b) return a.saved > b.saved end)
    return out
end

-- True for a field worth a first silo: rich, far from every dropoff, on our side, not held or planned.
function aiCore.Team:IsSiloField(field)
    local dropoffDist = field.dropoffDist or 999999
    return not field.contested and (field.totalValue or 0.0) >= (self.Config.scrapHotspotSiloValue or 14.0)
        and dropoffDist >= (self.Config.scrapHotspotSiloDropoffDistance or 260.0)
        and dropoffDist < self:GetNearestEnemyProducerDistance(field.position) -- not the enemy's own field
        and not self:HasPlannedSiloNear(field.position, 130.0)
end

-- Player rules: with the good scrap far from the base, the slow constructor sets out early, so the
-- silo stands when the scavengers get there. Returns how many scavengers come before it (one, or
-- two with scrap to collect near the base), or nil when the usual order is right.
function aiCore.Team:ScavengersBeforeConstructor()
    if not self.Config.humanRules or not self.Config.manageConstructor or not self.Config.autoBuild
        or IsValid(GetConstructorHandle(self.teamNum)) then
        return nil
    end
    local far = false
    for _, field in ipairs(self.scrapHotspots or aiCore.EmptyList) do
        if self:IsSiloField(field) then far = true break end
    end
    if not far then return nil end
    for _, field in ipairs(self.scrapHotspots) do
        if (field.dropoffDist or 999999) < (self.Config.scrapHotspotSiloDropoffDistance or 260.0) then return 2 end
    end
    return 1
end

function aiCore.Team:PlanHotspotSilo()
    if not self.Config.autoBuild or not self.Config.manageConstructor then return end
    if not IsValid(self.constructorMgr.handle) then return end
    if IsBusy(self.constructorMgr.handle) then return end

    -- One silo trip at a time. The first comes early unless it is a long drive, the others
    -- after the base.
    local siloOdf = aiCore.Units[self.faction].silo
    local first = true
    for _, building in pairs(self.buildingList) do
        if building.odf == siloOdf then
            -- A plan that waits out a cooldown or an enemy at its site must not hold up the others.
            if not IsValid(building.handle) and GetTime() >= (building.blockedUntil or 0.0)
                and GetTime() >= (building.rebuildAfter or 0.0)
                and not self:IsPlanSiteThreatened(building) then
                return
            end
            first = false
        end
    end

    if self.Config.humanRules and not first then
        for _, field in ipairs(self:GetRegionalSiloFields()) do
            local siloPos = self:FindSiloLocationNearHotspot(field.position)
            if siloPos then
                if self:AddBuilding(siloOdf, siloPos, 9) then -- ahead of the barracks (10)
                    if aiCore.Debug then print("Team " .. self.teamNum .. " planning another silo.") end
                    return
                end
                self:BanPlanningSite(siloPos)
            end
        end
        return
    end

    local fields = {}
    for _, hotspot in ipairs(self.scrapHotspots or aiCore.EmptyList) do fields[#fields + 1] = hotspot end
    table.sort(fields, function(a, b) return (a.dropoffDist or 999999) < (b.dropoffDist or 999999) end)
    for _, hotspot in ipairs(fields) do
        local dropoffDist = hotspot.dropoffDist or 999999
        if self:IsSiloField(hotspot) then
            local siloPos = self:FindSiloLocationNearHotspot(hotspot.position)
            local early = first and dropoffDist <= aiCore.Constants.EARLY_SILO_DISTANCE
            if siloPos then
                if self:AddBuilding(siloOdf, siloPos, early and 11 or nil) then
                    if aiCore.Debug then
                        print("Team " .. self.teamNum .. " planning silo near scrap field.")
                    end
                    return
                end
                -- Rejected: ban the candidate and try the next hotspot (this one finds another next pass).
                self:BanPlanningSite(siloPos)
            end
        end
    end
end

function aiCore.Team:GetDesiredScavengerCountFromHotspots()
    local baseDesired = math.max(self.Config.scavengerCount or 0, self.Config.minScavengers or 0)
    if not self.scrapHotspots or #self.scrapHotspots == 0 then
        return baseDesired, 0
    end

    local threshold = self.Config.scrapHotspotExtraScavengerValue or 16.0
    local step = math.max(1.0, self.Config.scrapHotspotExtraScavengerStep or 10.0)
    local maxExtra = math.max(0, math.floor(self.Config.scrapHotspotMaxExtraScavengers or 3))
    local extraWanted = 0

    for _, hotspot in ipairs(self.scrapHotspots) do
        local totalValue = hotspot.totalValue or 0.0
        if totalValue >= threshold then
            extraWanted = extraWanted + (1 + math.floor((totalValue - threshold) / step))
            if extraWanted >= maxExtra then
                extraWanted = maxExtra
                break
            end
        end
    end

    -- More than five haulers drive a team's scrap into units it does not need.
    extraWanted = math.min(extraWanted, math.max(0, aiCore.Constants.MAX_FIELD_SCAVENGERS - baseDesired))
    return baseDesired + extraWanted, extraWanted
end

function aiCore.Team:UpdateScavengerProductionFromHotspots()
    if not self.Config.autoBuild or not self.Config.manageFactories then return end

    local scavengerOdf = aiCore.Units[self.faction] and aiCore.Units[self.faction].scavenger or nil
    if not scavengerOdf then return end

    local desiredCount, extraWanted = self:GetDesiredScavengerCountFromHotspots()
    if extraWanted <= 0 then return end

    local currentCount = self:GetUnitCountByCategory("scavenger")
    local missing = desiredCount - currentCount
    if missing <= 0 then return end

    local caps = self.Config.unitCaps
    if caps and caps.scavenger then
        missing = math.min(missing, math.max(0, caps.scavenger - currentCount))
        if missing <= 0 then return end
    end

    for i = 1, missing do
        self.recyclerMgr:addUnit(scavengerOdf, 1.10 + (i * 0.05))
    end

    if aiCore.Debug then
        print("Team " ..
            self.teamNum ..
            " ordering " .. missing .. " extra scavenger(s) for rich scrap hotspot(s).")
    end
end

-- Handles low-level behaviors for scavengers, such as turbo usage and re-tasking.
-- OPTIMIZATION: Now runs periodically on its own staggered timer.
function aiCore.Team:UpdateScavengerFieldMicro()
    if not self.scavengers then return end

    for _, scav in ipairs(self.scavengers) do
        if IsValid(scav) and IsAlive(scav) and not IsSelected(scav) then
            local cmd = GetCurrentCommand(scav)
            local target = GetCurrentWho(scav)
            local shouldTurbo = true

            if cmd == AiCommand.SCAVENGE then
                local nearDropoff = false
                local dropoff = GetNearestBuilding(scav)
                if IsValid(dropoff) then
                    local cls = string.lower(utility.CleanString(GetClassLabel(dropoff)))
                    nearDropoff = (cls == utility.ClassLabel.SCRAP_SILO or cls == utility.ClassLabel.RECYCLER) and GetDistance(scav, dropoff) <= 55.0
                end

                local nearScrap = IsValid(target) and string.lower(utility.CleanString(GetClassLabel(target))) == utility.ClassLabel.SCRAP and GetDistance(scav, target) <= 45.0
                shouldTurbo = not (nearDropoff or nearScrap)

            end

            aiCore.TrySetTurbo(scav, shouldTurbo)
        end
    end
end

function aiCore.Team:UpdateScrapAwareness()
    if self.Config.scrapAwareness == false then return end

    if GetTime() >= (self.scrapLossTrackAt or 0.0) then
        self.scrapLossTrackAt = GetTime() + 0.5
        self:TrackCombatLossesForScrap()
    end

    local mgr = self.constructorMgr
    if self.Config.humanRules and mgr and IsValid(mgr.handle) and mgr.handle ~= self.siloPlanRig then
        -- A new constructor gets its silo at once, before it picks up work around the base.
        self.siloPlanRig = mgr.handle
        self.scrapHotspotTimer = 0.0
        mgr.pickJobAt = GetTime() + 4.0
    end

    if GetTime() < (self.scrapHotspotTimer or 0.0) then return end
    self.scrapHotspotTimer = GetTime() + (self.Config.scrapHotspotInterval or 12.0)
    if self.Config.humanRules and mgr and GetTime() < (mgr.pickJobAt or 0.0) then
        -- The constructor is waiting for a silo plan. The first look can come too early: it is
        -- still busy, or the silo it finished is not linked to its plan yet.
        self.scrapHotspotTimer = GetTime() + 1.0
    end

    self:RefreshScrapHotspots()
    self:UpdateScavengerProductionFromHotspots()
    self:PlanHotspotOutpost()
    self:PlanHotspotSilo()
end

-- Building Spacing Helper (from aiBuildOS)

function aiCore.Team:UpdateRegen()
    if self.Config.humanRules then return end
    -- Consolidated Regen: Recycler/Factory (High Rate) + Combat Units (Low Rate)
    -- regenRate is health per second (the old per-frame 0.05 factor assumed ~20 Hz).
    local now = GetTime()
    local elapsed = now - (self.regenLastAt or now)
    self.regenLastAt = now
    if elapsed < 0 then elapsed = 0 elseif elapsed > 1.0 then elapsed = 1.0 end
    local regenAmount = (self.Config.regenRate or 0.0) * elapsed
    if regenAmount > 0 then
        for _, core in ipairs({ self.recyclerMgr.handle, self.factoryMgr.handle }) do
            if IsValid(core) and GetCurHealth(core) < GetMaxHealth(core) then
                AddHealth(core, regenAmount)
            end
        end
    end

    if self.Config.passiveRegen then
        if not self.regenTimer or GetTime() > self.regenTimer then
            self.regenTimer = GetTime() + 1.0
            aiCore.RemoveDead(self.combatUnits)
            for _, u in ipairs(self.combatUnits) do
                if IsAlive(u) and GetCurHealth(u) < GetMaxHealth(u) then
                    AddHealth(u, 5) -- Small flat regen for all combat units
                end
            end
        end
    end
end

function aiCore.Team:UpdateDynamicMinefields()
    -- Ported from Misn07: Spawn mines near enemies in designated zones
    if self.Config.humanRules or #self.Config.minefields == 0 then return end
    if GetTime() < (self.dynamicMinefieldAt or 0.0) then return end
    self.dynamicMinefieldAt = GetTime() + 0.75

    local mineOdf = (aiCore.Units[self.faction] or {}).mine or "proxmine"

    for _, zone in ipairs(self.Config.minefields) do
        -- zone can be a path name or {x,y,z}
        local pos = zone
        if type(zone) == "string" then pos = GetPosition(zone) end

        local enemy = GetNearestEnemy(zone) -- Uses position if string
        if IsValid(enemy) and GetDistance(enemy, pos) < 150 then
            -- Spawn a mine if not too many nearby
            local mines = 0
            for obj in ObjectsInRange(40, pos) do
                if IsOdf(obj, mineOdf) then
                    mines = mines + 1
                end
            end

            if mines < 3 then
                BuildObject(mineOdf, self.teamNum, pos)
            end
        end
    end
end

----------------------------------------------------------------------------------
-- TACTICAL LOGIC EXTENSIONS
----------------------------------------------------------------------------------

-- DEPRECATED: Combined into MinelayerManager:Update

-- DEPRECATED: Combined into WeaponManager:Update

function aiCore.Team:ResetWeaponMask(h)
    if not IsValid(h) then return end
    if aiCore.IsHumanCraft(h) then return end

    -- Priority 1: ODF weaponMask line
    local odfMask = aiCore.GetOdfWeaponMask(h)
    if odfMask then
        SetWeaponMask(h, odfMask)
        return
    end

    -- Priority 2: Refined Smart Detection logic from aiSpecial.lua
    local w0 = utility.CleanString(GetWeaponClass(h, 0))
    local w1 = utility.CleanString(GetWeaponClass(h, 1))
    local w2 = utility.CleanString(GetWeaponClass(h, 2))
    local w3 = utility.CleanString(GetWeaponClass(h, 3))

    if w0 ~= "" and w3 ~= "" and w0 == w3 then
        SetWeaponMask(h, 15) -- Link 4 (Mammoth)
    elseif w0 ~= "" and w2 ~= "" and w0 == w2 then
        SetWeaponMask(h, 7)  -- Link 3 (Kodiak)
    elseif w0 ~= "" and w1 ~= "" and w0 == w1 then
        SetWeaponMask(h, 3)  -- Link 2 (Fighter)
    elseif w1 ~= "" and w2 ~= "" and w1 == w2 then
        SetWeaponMask(h, 6)  -- Link 2 (Bomber)
    else
        -- Priority 3: First non-empty slot
        local defaultMask = aiCore.GetWeaponMask(h)
        if defaultMask > 0 then
            SetWeaponMask(h, defaultMask)
        else
            SetWeaponMask(h, 1) -- Absolute fallback
        end
    end
end

function aiCore.Team:SetDoubleWeaponMask(h, rate, popgunrate)
    if not IsValid(h) then return end
    if aiCore.IsHumanCraft(h) then return end

    local newMask = 1
    local w0 = utility.CleanString(GetWeaponClass(h, 0))
    local w1 = utility.CleanString(GetWeaponClass(h, 1))
    local w2 = utility.CleanString(GetWeaponClass(h, 2))
    local w3 = utility.CleanString(GetWeaponClass(h, 3))

    if aiCore.HasWeapon(h, 0) and aiCore.HasWeapon(h, 1) and w0 ~= w1 then
        newMask = 1 + 2
    elseif aiCore.HasWeapon(h, 0) and aiCore.HasWeapon(h, 2) and not aiCore.HasWeapon(h, 3) and w0 ~= w2 then
        newMask = 1 + 4
    elseif not aiCore.HasWeapon(h, 0) and aiCore.HasWeapon(h, 1) and aiCore.HasWeapon(h, 2) and w1 == w2 then
        newMask = 2 + 4
    elseif aiCore.HasWeapon(h, 0) and aiCore.HasWeapon(h, 1) and aiCore.HasWeapon(h, 2) and aiCore.HasWeapon(h, 3) and w0 == w1 and w1 == w2 and w2 == w3 then
        newMask = 1 + 2 + 4 + 8
    elseif aiCore.HasWeapon(h, 0) and aiCore.HasWeapon(h, 1) and aiCore.HasWeapon(h, 2) and w0 == w1 and w1 == w2 then
        newMask = 1 + 2 + 4
    elseif aiCore.HasWeapon(h, 0) and aiCore.HasWeapon(h, 1) and w0 == w1 then
        newMask = 1 + 2
    end

    -- Popgun logic
    popgunrate = popgunrate or (self.Config.popgunRate or 50)
    if math.random(100) <= popgunrate then
        local popMask = aiCore.GetWeaponMask(h, "gpopgun")
        for _, bit in ipairs({ 1, 2, 4, 8, 16 }) do -- merge: a bit set in both must not carry
            if math.floor(popMask / bit) % 2 == 1 and math.floor(newMask / bit) % 2 == 0 then
                newMask = newMask + bit
            end
        end
    end

    rate = rate or (self.Config.doubleRate or 50)
    self.doubleMasked = self.doubleMasked or {}
    if math.random(100) <= rate and newMask > 1 then
        SetWeaponMask(h, newMask)
        self.doubleMasked[h] = true
    elseif self.doubleMasked[h] then
        -- A failed roll must not leave the unit latched on the double mask from an earlier
        -- success, or the difficulty-scaled chance is defeated within seconds.
        local single = aiCore.GetWeaponMask(h)
        if single <= 0 then single = 1 end
        SetWeaponMask(h, single)
        self.doubleMasked[h] = nil
    end
end

function aiCore.Team:UpdateParatroopers()
    if self.Config.humanRules or not self.Config.enableParatroopers or (self.Config.paratrooperChance or 0) <= 0 then return end

    -- Unarmed (0): the first roll waits paratrooperFirstDelay, so a drop can't
    -- land on an undeployed Recycler at the start of a match.
    if (self.paratrooperTimer or 0) <= 0 then
        self.paratrooperTimer = GetTime() + (self.Config.paratrooperFirstDelay or 300)
        return
    end

    if GetTime() > self.paratrooperTimer then
        self.paratrooperTimer = GetTime() + (self.Config.paratrooperInterval or 600)

        -- Roll for drop
        if math.random(100) > self.Config.paratrooperChance then return end

        -- Find critical target
        local target = self:FindCriticalTarget()
        ---@cast target any
        if not IsValid(target) then return end

        local pos = GetPosition(target)
        pos.y = pos.y + 400.0 -- 400M in the sky

        local count = math.random(3, 8)
        local soldierOdf = (aiCore.Units[self.faction] or {}).soldier or "aspilo" -- Fallback

        if aiCore.Debug then
            print("Team " ..
                self.teamNum .. " launching paratrooper drop (" .. count .. ") on " .. GetOdf(target))
        end

        for i = 1, count do
            local spawnPos = GetPositionNear(target, 5, 20) or GetPosition(target)
            if spawnPos then
                spawnPos.y = spawnPos.y + 400.0
                local s = BuildObject(soldierOdf, self.teamNum, spawnPos)
                if IsValid(s) then
                    ---@cast s handle
                    table.insert(self.soldiers, s)
                    aiCore.TryAttack(s, target, GetUncommandablePriority(), { minInterval = 0.4, ignoreThrottle = true })
                    -- Give them a little drift/random velocity so they don't fall in a perfect line
                    --SetVelocity(s, SetVector(math.random(-5, 5), -2, math.random(-5, 5))) no they just fall lmao

                    -- MODIFED: Paratroopers technically "created" in sky - if they were powerups we'd swap team,
                    -- but soldiers are fine. However, we'll ensure they are on AI team.
                end
            end
        end
    end
end

-- DEPRECATED: Combined into HowitzerManager:Update

function aiCore.Team:UpdateWrecker()
    if not self.Config.enableWreckers then return end

    if not self.wreckerTimer then self.wreckerTimer = GetTime() + (self.Config.wreckerInterval or 600) end
    if GetTime() > self.wreckerTimer then
        self.wreckerTimer = GetTime() + (self.Config.wreckerInterval or 600)
        local armory = GetArmoryHandle(self.teamNum)
        if IsValid(armory) and CanBuild(armory) then
            ---@type any
            local enemyTeam = self:GetPrimaryEnemyTeam()
            if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end
            local target = GetRecyclerHandle(enemyTeam)
            if not IsValid(target) then target = self:FindCriticalTarget() end

            if IsValid(target) then
                ---@cast target handle
                -- BUG FIX: Record target for Team 1 workaround in AddObject
                self.lastArmoryTarget = target
                local wreckerOdf = aiCore.GetArmoryItem(armory, "wrecker", aiCore.Units[self.faction].wrecker or "apwrck")
                BuildAt(armory, wreckerOdf, target, 1)
            end
        end
    end
end

function aiCore.Team:StartArmorySuicide(armory)
    if self.Config.enableArmorySuicide == false then return false end
    if not IsValid(armory) or not IsAlive(armory) then return false end
    if not aiCore.IsEnemyOfPlayerTeam(self.teamNum) then return false end
    self.armorySuicideStates = self.armorySuicideStates or {}
    if self.armorySuicideStates[armory] then return true end

    local playerRecycler = aiCore.GetPlayerRecyclerHandle(armory)
    if not IsValid(playerRecycler) then return false end

    local geyser = aiCore.FindClosestOpenGeyser(playerRecycler)
    if not IsValid(geyser) then return false end

    self.armorySuicideStates[armory] = {
        geyser = geyser,
        stage = "moving",
        nextOrderTime = 0.0,
        built = 0,
        granted = false
    }

    aiCore.TrySetCommand(armory, AiCommand.GO_TO_GEYSER, GetUncommandablePriority(), geyser, nil, nil, nil,
        { minInterval = 1.0, overrideProtected = true })
    return true
end

-- Manages the "Armory Suicide" special behavior for enemy AI teams.
-- When an AI armory is triggered to suicide, it moves toward the player base
-- and deploys several wreckers in a staggered fashion.
function aiCore.Team:UpdateArmorySuicide()
    if not self.armorySuicideStates then return end
    local now = GetTime()

    for armory, state in pairs(self.armorySuicideStates) do
        if not IsValid(armory) or not IsAlive(armory) then
            self.armorySuicideStates[armory] = nil
        else
            local geyser = state.geyser
            if not IsValid(geyser) then
                local playerRecycler = aiCore.GetPlayerRecyclerHandle(armory)
                if IsValid(playerRecycler) then
                    geyser = aiCore.FindClosestOpenGeyser(playerRecycler)
                    state.geyser = geyser
                end
            end

            if not IsValid(geyser) then
                self.armorySuicideStates[armory] = nil
            else
                if state.stage == "moving" then
                    if IsDeployed(armory) and DistanceBetweenRefs(armory, geyser) <= 35.0 then
                        state.stage = "detonate"
                    elseif now >= (state.nextOrderTime or 0.0) then
                        aiCore.TrySetCommand(armory, AiCommand.GO_TO_GEYSER, GetUncommandablePriority(), geyser, nil, nil, nil,
                            { minInterval = 1.0, overrideProtected = true })
                        state.nextOrderTime = now + 6.0
                    end
                end

                if state.stage == "detonate" then
                    if not state.granted then
                        if not self.Config.humanRules then AddScrap(self.teamNum, 60) end
                        state.granted = true
                        state.nextBuildAt = 0.0
                    end

                    if state.built < 3 and CanBuild(armory) and now >= (state.nextBuildAt or 0.0) then
                        local wreckerOdf = aiCore.GetArmoryItem(armory, "wrecker", "apwrck")
                        self.lastArmoryTarget = armory
                        BuildAt(armory, wreckerOdf, armory, 1)
                        state.built = state.built + 1
                        state.nextBuildAt = now + 1.2 -- Staggered wrecker deployment
                    end

                    if state.built >= 3 then
                        self.armorySuicideStates[armory] = nil
                    end
                end
            end
        end
    end
end

function aiCore.Team:ChooseFallbackStrategy()
    local options = { "Balanced", "Tank_Heavy", "Howitzer_Heavy", "Bomber_Heavy", "Light_Force", "APC_Heavy",
        "Minelayer_Heavy" }
    -- The last three used to appear only when a mission set them; they now join the rotation
    -- at a lower weight for variety.
    local weights = {
        Balanced = 1.0,
        Tank_Heavy = 1.0,
        Howitzer_Heavy = 1.0,
        Bomber_Heavy = 1.0,
        Light_Force = 0.6,
        APC_Heavy = 0.4,
        Minelayer_Heavy = 0.4
    }

    local scrap = GetScrap(self.teamNum)
    local maxScrap = math.max(GetMaxScrap(self.teamNum), 1)
    local pilots = GetPilot(self.teamNum)
    local maxPilots = math.max(GetMaxPilot(self.teamNum), 1)
    local scrapRatio = scrap / maxScrap
    local pilotRatio = pilots / maxPilots
    local missionTime = GetTime()

    if scrapRatio < 0.25 then
        weights.Balanced = weights.Balanced + 2.0
        weights.Tank_Heavy = weights.Tank_Heavy + 1.0
        weights.Light_Force = weights.Light_Force + 0.6
        weights.APC_Heavy = math.max(0.1, weights.APC_Heavy - 0.2)
        weights.Howitzer_Heavy = math.max(0.2, weights.Howitzer_Heavy - 0.6)
        weights.Bomber_Heavy = math.max(0.2, weights.Bomber_Heavy - 0.5)
    elseif scrapRatio > 0.7 then
        weights.Howitzer_Heavy = weights.Howitzer_Heavy + 1.2
        weights.Bomber_Heavy = weights.Bomber_Heavy + 1.0
    end

    if pilotRatio < 0.3 then
        weights.Balanced = weights.Balanced + 1.0
        weights.Tank_Heavy = weights.Tank_Heavy + 0.7
        weights.Bomber_Heavy = math.max(0.2, weights.Bomber_Heavy - 0.4)
    end

    if missionTime < 600 then
        weights.Balanced = weights.Balanced + 1.5
        weights.Tank_Heavy = weights.Tank_Heavy + 0.8
        weights.Howitzer_Heavy = math.max(0.2, weights.Howitzer_Heavy - 0.4)
    elseif missionTime > 1500 then
        weights.Howitzer_Heavy = weights.Howitzer_Heavy + 1.2
        weights.Bomber_Heavy = weights.Bomber_Heavy + 1.2
    end

    -- Keeping the current plan stays a real option (no forced change every evaluation); the
    -- two plans before it are damped so the rotation does not bounce back and forth.
    local history = self.strategyHistory or {}
    for i = #history, math.max(1, #history - 2), -1 do
        local recent = history[i]
        if weights[recent] and recent ~= self.strategy then
            weights[recent] = math.max(0.1, weights[recent] * 0.35)
        end
    end

    local total = 0.0
    for _, name in ipairs(options) do
        total = total + (weights[name] or 0)
    end
    if total <= 0 then return "Balanced" end

    local roll = math.random() * total
    local cumulative = 0.0
    for _, name in ipairs(options) do
        cumulative = cumulative + (weights[name] or 0)
        if roll <= cumulative then
            return name
        end
    end

    return "Balanced"
end

function aiCore.Team:UpdateStrategyRotation()
    if self.strategyLocked then return end
    if not self.strategyTimer then self.strategyTimer = GetTime() + aiCore.Constants.STRATEGY_ROTATION_INTERVAL end
    if GetTime() > self.strategyTimer then
        self.strategyTimer = GetTime() + aiCore.Constants.STRATEGY_ROTATION_INTERVAL

        local desired = self:ChooseModeStrategy(self.strategicMode or "balanced")
        -- A counter must be called for on two evaluations in a row (2-4 min), so a brief burst
        -- of enemy APCs or scouts does not flip the plan; once adopted it persists while the
        -- trigger holds.
        local seen = self:GetCounterStrategy()
        local counter = (seen and seen == self.lastCounterSeen) and seen or nil
        self.lastCounterSeen = seen
        -- Otherwise a plan holds for STRATEGY_MIN_DWELL before the rotation may change it.
        local held = GetTime() - (self.strategySince or 0) < aiCore.Constants.STRATEGY_MIN_DWELL
        if held and not (counter and counter ~= self.strategy) then return end

        if aiCore.TacticalStrategyModes[self.strategicMode] then
            desired = counter or desired
        else
            local custom = self.baseStrategy and string.sub(self.baseStrategy, 1, 10) == "__custom__"
            desired = counter or (custom and self.baseStrategy) or self:ChooseFallbackStrategy()
        end

        if desired then
            self.strategicModeStrategy = desired
            if desired ~= self.strategy then
                if counter and desired == counter then
                    self._strategyReason = "countering enemy force, mode " .. tostring(self.strategicMode or "balanced")
                elseif self.baseStrategy == desired then
                    self._strategyReason = "back to mission strategy"
                else
                    self._strategyReason = string.format("rotation, scrap %d/%d, %d min", GetScrap(self.teamNum),
                        GetMaxScrap(self.teamNum), math.floor(GetTime() / 60))
                end
                self._applyingFsmStrategy = true
                self:SetStrategy(desired)
                self._applyingFsmStrategy = nil
            end
        end
    end
end

-- Player rules: scrap piles up because nobody is left to crew anything. Each barracks holds five more pilots.
function aiCore.Team:WantsMoreBarracks()
    if not self.Config.humanRules or GetScrap(self.teamNum) < GetMaxScrap(self.teamNum) * 0.6 then return false end
    local odf, count = aiCore.Units[self.faction].barracks, 0
    for _, b in pairs(self.buildingList) do
        if b.odf == odf then
            if not IsValid(b.handle) then return false end -- one is on its way
        end
    end
    for _, obj in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
        if IsOdf(obj, odf) then count = count + 1 end
    end
    return count < 3
end

function aiCore.Team:UpdateAutoBase()
    if not self.Config.autoBuild then return end
    local constructor = self.constructorMgr.handle

    if self.Config.autoManage then
        if not self.pilotEmergencyCheckAt or GetTime() > self.pilotEmergencyCheckAt then
            self.pilotEmergencyCheckAt = GetTime() + (self.Config.pilotEmergencyCheckInterval or 6.0)
            local pilots = GetPilot(self.teamNum)
            if pilots >= 0 and pilots < (self.Config.pilotEmergencyBarracksThreshold or 3) then
                if not self:HasBuilding("barracks") or self:WantsMoreBarracks() then
                    self:PlanBarracks(self.Config.pilotEmergencyBarracksPriority or 3)
                end
            end
        end
    end

    if not IsValid(constructor) or IsBusy(constructor) then return end

    -- Periodic Base Expansion Check
    if not self.expandTimer or GetTime() > self.expandTimer then
        self.expandTimer = GetTime() + 30.0 -- Check every 30 seconds
        self:ExpandBase()
    end
    if self.Config.dynamicDefense then self:UpdateDynamicDefense() end
    if self.Config.forwardOutposts then self:UpdateForwardOutposts() end

    -- Rebuild Factory if lost
    -- The factory (MUF) is a recycler-built VEHICLE, never a constructor building: ask the
    -- recycler for it. A constructor job for it would be rejected and stall the constructor.
    local factory = GetFactoryHandle(self.teamNum)
    if not IsAlive(factory) and self.basePositions.factory and self.Config.manageFactories
        and GetTime() >= (self.factoryRebuildCheckAt or 0.0) then
        self.factoryRebuildCheckAt = GetTime() + 5.0
        local factoryOdf = aiCore.Units[self.faction].factory
        if factoryOdf and self.recyclerMgr then
            local found = false
            for _, q in ipairs(self.recyclerMgr.queue) do
                if q.odf == factoryOdf then
                    found = true
                    break
                end
            end
            if not found and not self:HasLiveObjectOfOdf(factoryOdf) then
                self.recyclerMgr:addUnit(factoryOdf, 0)
            end
        end
    end
end

function aiCore.Team:UpdatePilotResources()
    -- Pilots built at a Recycler spend 1 pilot from the team pool and immediately enter
    -- PersonProcess retreat into that same Recycler, deleting themselves and refunding +1 pilot.
    -- Keep the method and pilotTopoff config key for compatibility, but only prune dead entries.
    if not self.Config.autoBuild or not self.Config.manageFactories then return end
    if GetTime() > (self.pilotResTimer or 0) then
        self.pilotResTimer = GetTime() + aiCore.Constants.PILOT_RESOURCE_INTERVAL
        aiCore.RemoveDead(self.pilots)
    end
end

function aiCore.Team:UpdateSoldiers()
    if GetTime() < (self.soldierUpdateAt or 0.0) then return end
    self.soldierUpdateAt = GetTime() + 0.4

    aiCore.RemoveDead(self.soldiers)
    for _, s in ipairs(self.soldiers) do
        if IsAlive(s) then
            local enemy = GetNearestEnemy(s)
            if IsValid(enemy) and GetDistance(s, enemy) < 100 then
                if GetCurrentCommand(s) ~= AiCommand.ATTACK or GetCurrentWho(s) ~= enemy then
                    aiCore.TryAttack(s, enemy, GetCommandableAttackPriority(), { minInterval = 0.6 })
                end
            end
        end
    end
end

function aiCore.Team:UpdateUnitRoles()
    if self.Config.nativePlan then return end -- the AIP gives idle units their work
    local now = GetTime()
    if now < (self.roleTimer or 0) then return end
    self.roleTimer = now + 5.0

    local squadUnits = {}
    for _, sq in ipairs(self.squads or aiCore.EmptyList) do
        if sq then
            if IsValid(sq.leader) then squadUnits[sq.leader] = true end
            for _, m in ipairs(sq.members or aiCore.EmptyList) do
                if IsValid(m) then squadUnits[m] = true end
            end
        end
    end

    local enemyTeam = self:GetPrimaryEnemyTeam()
    if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end

    local recycler = GetRecyclerHandle(self.teamNum)
    local baseRef = self:GetBaseReference()
    local player = (self.Config.stickToPlayer and aiCore.IsHumanTeam(self.teamNum))
        and aiCore.GetTeamHumanPlayers(self.teamNum)[1] or nil

    local recyclerThreat = nil
    local recyclerThreatDist = 999999
    if IsValid(recycler) then
        for _, h in ipairs(aiCore.GetCachedTeamCraft(enemyTeam)) do
            if IsValid(h) and IsAlive(h) then
                local d = GetDistance(recycler, h)
                if d < recyclerThreatDist then
                    recyclerThreat = h
                    recyclerThreatDist = d
                end
            end
        end
    end

    local recyclerUnderAttack = IsValid(recyclerThreat) and recyclerThreatDist < 250
    local threatenedFront = recyclerThreat
    local threatenedAnchor = recycler
    if not IsValid(threatenedFront) and IsValid(recycler) then
        local bestDist = 999999
        for _, obj in ipairs(aiCore.GetCachedTeamTargets(enemyTeam)) do
            if IsValid(obj) and IsAlive(obj) and (IsCraft(obj) or IsBuilding(obj)) then
                local d = GetDistance(recycler, obj)
                if d < bestDist then
                    threatenedFront = obj
                    bestDist = d
                end
            end
        end
    end

    local strategicDefenseGoal = self:SelectStrategicGoal(recycler or baseRef or self.recyclerMgr.handle, math.huge,
        { defenseOnly = true, allowUnderstrength = true })
    if strategicDefenseGoal then
        threatenedFront = strategicDefenseGoal.target or threatenedFront
        threatenedAnchor = strategicDefenseGoal.anchor or threatenedAnchor
        recyclerUnderAttack = recyclerUnderAttack or ((strategicDefenseGoal.threat or 0.0) > 0.0)
    end
    -- Idle units answer only a threat close to what they guard. A far target used to pull
    -- every idle unit off alone (one at a time, as each was built), so the pool never reached
    -- the 3+ units UpdateSquads needs for an attack or flank squad.
    local localRadius = (self.Config.tacticalThreatRadius or 220.0) * 2.0
    local frontIsLocal = IsValid(threatenedFront) and (strategicDefenseGoal ~= nil or
        (IsValid(threatenedAnchor) and GetDistance(threatenedAnchor, threatenedFront) <= localRadius))

    local walkerHotspot = nil
    for _, hotspot in ipairs(self.scrapHotspots or aiCore.EmptyList) do
        if hotspot and (hotspot.contested or IsValid(hotspot.denyTarget)) then
            walkerHotspot = hotspot
            break
        end
    end

    local walkerAttackGoal = nil
    local walkerAttackTarget = nil
    if not recyclerUnderAttack then
        walkerAttackGoal = self:SelectStrategicGoal(recycler or baseRef or self.recyclerMgr.handle, math.huge,
            { attackOnly = true, allowUnderstrength = true })
        walkerAttackTarget = walkerAttackGoal and (walkerAttackGoal.target or self:ResolveStrategicGoalTarget(walkerAttackGoal)) or nil
    end
    local walkerFlankAngle = ((self.teamNum * 97) + 45) % 360

    local function AssignRole(u)
        if not IsValid(u) or not IsAlive(u) or IsBuilding(u) then return end
        local classLabel = string.lower(utility.CleanString(GetClassLabel(u)))
        local isWalker = string.find(classLabel, utility.ClassLabel.WALKER) ~= nil
        if isWalker then
            local cmd = GetCurrentCommand(u)
            local idle = (cmd == AiCommand.NONE or cmd == AiCommand.GO or cmd == AiCommand.PATROL)
            if recyclerUnderAttack and IsValid(recycler) then
                aiCore.TrySetCommand(u, AiCommand.DEFEND, 1, recycler, nil, nil, nil, { minInterval = 1.1 })
                return
            end

            if walkerHotspot then
                if IsValid(walkerHotspot.denyTarget) then
                    aiCore.TryAttack(u, walkerHotspot.denyTarget, GetCommandableAttackPriority(), { minInterval = 1.1 })
                    return
                elseif idle and walkerHotspot.position then
                    aiCore.TrySetCommand(u, AiCommand.GO, 0, nil, walkerHotspot.position, nil, nil, { minInterval = 1.4 })
                    return
                end
            end

            if IsValid(walkerAttackTarget) then
                if GetDistance(u, walkerAttackTarget) > 260 then
                    local flankPos = self:GetValidFlankPosition(walkerAttackTarget, walkerFlankAngle)
                    if flankPos then
                        aiCore.TrySetCommand(u, AiCommand.GO, GetUncommandablePriority(), nil, flankPos, nil, nil,
                            { minInterval = 1.3 })
                        return
                    end
                end
                aiCore.TryAttack(u, walkerAttackTarget, GetCommandableAttackPriority(), { minInterval = 1.1 })
                return
            end

            if IsValid(threatenedAnchor) then
                aiCore.TrySetCommand(u, AiCommand.DEFEND, 1, threatenedAnchor, nil, nil, nil, { minInterval = 1.1 })
                return
            end

            if idle and IsValid(recycler) then
                local patrolPos = GetPositionNear(GetPosition(recycler), 80, 220)
                if patrolPos then
                    aiCore.TrySetCommand(u, AiCommand.GO, 0, nil, patrolPos, nil, nil, { minInterval = 1.5 })
                end
            end
            return
        end

        if IsSpecializedPoolClass(classLabel) then return end
        local cmd = GetCurrentCommand(u)
        local idle = (cmd == AiCommand.NONE or cmd == AiCommand.GO or cmd == AiCommand.PATROL)

        if self.Config.stickToPlayer and aiCore.IsHumanTeam(self.teamNum) and IsValid(player) and idle and GetDistance(u, player) > 220 then
            aiCore.TrySetCommand(u, AiCommand.FOLLOW, 1, player, nil, nil, nil, { minInterval = 1.0 })
            return
        end

        if recyclerUnderAttack and IsValid(recycler) and (idle or GetDistance(u, recycler) < 450) then
            aiCore.TrySetCommand(u, AiCommand.DEFEND, 1, recycler, nil, nil, nil, { minInterval = 0.8 })
            return
        end

        if idle and frontIsLocal then
            aiCore.TryAttack(u, threatenedFront, GetCommandableAttackPriority(), { minInterval = 0.8 })
            return
        end

        if idle and IsValid(threatenedAnchor) then
            aiCore.TrySetCommand(u, AiCommand.DEFEND, 1, threatenedAnchor, nil, nil, nil, { minInterval = 0.9 })
            return
        end

        if idle and IsValid(recycler) then
            local patrolPos = GetPositionNear(GetPosition(recycler), 40, 170)
            if patrolPos then
                aiCore.TrySetCommand(u, AiCommand.GO, 0, nil, patrolPos, nil, nil, { minInterval = 1.2 })
            end
        end
    end

    local processed = {}
    if self.guardMgr and self.guardMgr.escorting then
        for _, u in ipairs(self.guardMgr.constructorGuards) do processed[u] = true end
    end
    for _, u in ipairs(self.combatUnits) do
        if not processed[u] and not squadUnits[u] and u ~= self.commander then
            processed[u] = true
            AssignRole(u)
        end
    end
    for _, u in ipairs(self.pool) do
        if not processed[u] and not squadUnits[u] then
            processed[u] = true
            AssignRole(u)
        end
    end
end

function aiCore.Team:UpdateRescue()
    if not aiCore.IsHumanTeam(self.teamNum) or not self.Config.autoRescue then return end
    -- Serve every human player of this team who is on foot (co-op guests included).
    self.rescueByPlayer = self.rescueByPlayer or {}
    for _, player in ipairs(aiCore.GetTeamHumanPlayers(self.teamNum)) do
        if IsPerson(player) then
            self:UpdateRescueFor(player)
        else
            self.rescueByPlayer[player] = nil
        end
    end
    for p in pairs(self.rescueByPlayer) do
        if not IsValid(p) then self.rescueByPlayer[p] = nil end
    end
end

function aiCore.Team:UpdateRescueFor(player)
    local now = GetTime()
    local state = self.rescueByPlayer[player]
    if not state then
        state = { timer = 0.0, expiry = 0.0 }
        self.rescueByPlayer[player] = state
    end

    local activeRescue = state.vehicle
    if IsValid(activeRescue) and IsAlive(activeRescue) then
        local activeCmd = GetCurrentCommand(activeRescue)
        local activeTarget = GetCurrentWho(activeRescue)
        if activeCmd == AiCommand.RESCUE and activeTarget == player and now < (state.expiry or 0.0) then
            return
        end
    else
        state.vehicle = nil
        state.expiry = 0.0
    end

    if now < (state.timer or 0.0) then return end
    state.timer = now + aiCore.Constants.RESCUE_CHECK_INTERVAL

    local bestVehicle = nil
    local bestScore = math.huge
    local seen = {}

    local function ConsiderRescueVehicle(veh)
        if not IsValid(veh) or not IsAlive(veh) or seen[veh] then return end
        seen[veh] = true
        if veh == player or IsPerson(veh) or IsBuilding(veh) or IsDeployed(veh) then return end

        local cls = string.lower(utility.CleanString(GetClassLabel(veh)))
        if string.find(cls, utility.ClassLabel.SCAVENGER) ~= nil
            or string.find(cls, utility.ClassLabel.CONSTRUCTOR) ~= nil
            or string.find(cls, utility.ClassLabel.TUG) ~= nil
            or IsSpecializedPoolClass(cls) then
            return
        end

        local dist = GetDistance(veh, player)
        local cmd = GetCurrentCommand(veh)
        local score = dist
        if cmd == AiCommand.NONE or cmd == AiCommand.STOP then
            score = score - 60.0
        elseif cmd == AiCommand.FOLLOW or cmd == AiCommand.DEFEND or cmd == AiCommand.FORMATION then
            score = score - 25.0
        end

        if score < bestScore then
            bestScore = score
            bestVehicle = veh
        end
    end

    PruneSpecializedPoolUnits(self.pool)
    for _, veh in ipairs(self.pool or aiCore.EmptyList) do
        ConsiderRescueVehicle(veh)
    end
    for _, veh in ipairs(self.combatUnits or aiCore.EmptyList) do
        ConsiderRescueVehicle(veh)
    end

    if IsValid(bestVehicle) then
        local didSend = aiCore.TrySetCommand(bestVehicle, AiCommand.RESCUE, GetCommandableAttackPriority(), player, nil, nil, nil,
            { minInterval = 0.5, overrideProtected = true })
        if didSend then
            state.vehicle = bestVehicle
            state.expiry = now + (self.Config.rescueAttemptTimeout or 20.0)
            self.currentRescueVehicle = bestVehicle
            self.rescueAttemptExpiry = state.expiry
        end
    end
end

function aiCore.Team:UpdateTugs()
end

-- Gives the pilot back the slot-0 weapon saved when the sniper rifle was equipped
-- (aprifle/bprifle/cprifle/sprifle...); "handgun" only when nothing was saved. Returns the weapon.
function aiCore.Team:RestorePilotSidearm(p)
    local weapon = self.pilotOrigWeapon and self.pilotOrigWeapon[p] or "handgun"
    GiveWeapon(p, weapon, 0)
    return weapon
end

function aiCore.Team:UpdatePilots()
    local now = GetTime()
    if now < (self.pilotUpdateAt or 0.0) then return end
    self.pilotUpdateAt = now + 0.35

    -- Consolidated Pilot Management: technician spawning + sniper logic + craft stealing
    aiCore.RemoveDead(self.pilots)
    local sniperRoleChance = aiCore.GetSniperRoleChancePercent(self)
    local sniperAttackChance = aiCore.GetSniperAttackChancePercent(self)
    local sniperRange = self.Config.sniperRange or 200
    local sniperEnemyTeam = self:GetPrimaryEnemyTeam()
    -- A pilot that got into the craft it went for: that craft is one of the team's units now.
    -- The commander's own is aiCommander's business.
    if self.Config.humanRules then
        for p, craft in pairs(self.pilotStealTarget or aiCore.EmptyList) do
            if not IsValid(p) and p ~= self.commanderPilot and craft ~= (self.commanderState or aiCore.EmptyList).craft
                and IsValid(craft) and GetTeamNum(craft) == self.teamNum and IsAliveAndPilot(craft) then
                aiCore.AddObject(craft)
            end
        end
    end
    -- Clean stale per-pilot entries (and create the tables on first use).
    for _, key in ipairs({ "pilotActionTimer", "sniperEquipTime", "sniperState", "sniperAttackTarget",
        "sniperRetryAt", "pilotStealScanAt", "pilotPatrolTimer", "pilotOrigWeapon", "pilotStealTarget",
        "pilotPursuit", "pilotBlacklist", "sniperRolled", "sniperAim" }) do
        local tbl = self[key]
        if not tbl then
            tbl = {}
            self[key] = tbl
        end
        for h in pairs(tbl) do
            if not IsValid(h) then tbl[h] = nil end
        end
    end

    -- 1. Technician spawning/orbital support is normal base management. Keep
    -- it out of manual/scripted missions while retaining individual pilot
    -- combat behavior below.
    local allowPilotSupport = self.Config.autoManage and self.Config.manageBase ~= false
    local barracks = {}
    if allowPilotSupport and now >= (self.barracksRefreshAt or 0.0) then
        self.barracksRefreshAt = now + 3.0
        local recycler = self.recyclerMgr.handle
        if IsValid(recycler) then
            for _, obj in ipairs(aiCore.GetCachedBuildings(self.teamNum)) do
                if IsValid(obj) and IsAlive(obj) and GetDistance(obj, recycler) <= 300 then
                    local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
                    if string.find(cls, utility.ClassLabel.BARRACKS) or string.find(cls, "training") then
                        barracks[#barracks + 1] = obj
                    end
                end
            end
        end
        self.cachedBarracks = barracks
    elseif allowPilotSupport then
        local cachedBarracks = self.cachedBarracks or aiCore.EmptyList
        for i = 1, #cachedBarracks do
            local barracksHandle = cachedBarracks[i]
            if IsValid(barracksHandle) and IsAlive(barracksHandle) then
                barracks[#barracks + 1] = barracksHandle
            end
        end
        self.cachedBarracks = barracks
    end

    if allowPilotSupport and #barracks > 0 and not self.Config.humanRules then
        local dispensingBarracks = barracks[math.random(#barracks)]

        -- A. Technician Spawning (from Barracks)
        if #self.pilots < (self.Config.techMax or 4) then
            if not self.techTimer then self.techTimer = now + (self.Config.techInterval or 60) end
            if now > self.techTimer then
                if IsValid(dispensingBarracks) and IsAlive(dispensingBarracks) then
                    local pilotOdf = aiCore.GuessPilotOdf(dispensingBarracks)
                    local pos = GetPosition(dispensingBarracks)
                    pos.z = pos.z + 15
                    local pilot = BuildObject(pilotOdf, self.teamNum, pos)
                    if IsValid(pilot) then
                        table.insert(self.pilots, pilot)
                        aiCore.TrySetCommand(pilot, AiCommand.GO, GetUncommandablePriority(), nil, GetPositionNear(pos, 50, 150),
                            nil, nil, { minInterval = 0.5, ignoreThrottle = true })

                        -- Initial role assignment
                        if math.random(100) <= sniperRoleChance then
                            self.sniperState[pilot] = true
                        end
                    end
                end
                self.techTimer = now + (self.Config.techInterval or 60) + math.random(10)
            end
        else
            -- At the cap: a stale timer would fire instantly the moment a pilot dies.
            self.techTimer = nil
        end

        -- B. Orbital Reinforcements (from aiSpecial.lua)
        if self.Config.orbitalReinforce then
            local currentPilots = GetPilot(self.teamNum)
            local maxPilots = GetMaxPilot(self.teamNum)

            if currentPilots < (maxPilots / 3) then
                if not self.orbitalTimer or now > self.orbitalTimer then
                    local diff = aiCore.GetDifficultyLevel()
                    local intervalScale = 1.0
                    if diff <= 1 then
                        intervalScale = 1.2
                    elseif diff >= 3 then
                        intervalScale = 0.85
                    end
                    self.orbitalTimer = now + ((self.Config.techInterval or 60) * intervalScale)

                    if math.random(100) <= aiCore.GetOrbitalReinforceChance() then
                        local maxReinforcements = 3
                        local needed = maxPilots - currentPilots
                        local reinforcingPilots = math.random(0, math.min(needed, maxReinforcements))

                        local dropPoint = GetPositionNear(GetPosition(dispensingBarracks), 20, 150)
                        for j = 1, reinforcingPilots do
                            local droppedPilot = BuildObject(aiCore.GuessPilotOdf(dispensingBarracks), self.teamNum,
                                dropPoint)
                            if IsValid(droppedPilot) then
                                aiCore.TrySetCommand(droppedPilot, AiCommand.FOLLOW, GetUncommandablePriority(),
                                    dispensingBarracks, nil, nil, nil, { minInterval = 0.6, ignoreThrottle = true })
                                table.insert(self.pilots, droppedPilot)
                                aiCore.Lift(droppedPilot, 200) -- Arrival from orbit
                                if aiCore.Debug then print("Team " .. self.teamNum .. " orbital reinforcement deployed.") end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 2. Individual Pilot Logic
    if self.Config.managePilotSpecials ~= false and #self.pilots > 0 then
    local SNIPE_MIN, SNIPE_MAX = 5.0, 10.0 -- s in position with the rifle before going back to other things
    local PURSUIT_TIMEOUT = 20.0   -- seconds without closing distance before a target is given up
    local BLACKLIST_TIME = 60.0
    local MAX_PILOTS_PER_TICK = 8

    -- Hostile human players, shared by every pilot this tick.
    local humanTargets = {}
    for _, hp in ipairs(aiCore.GetHumanPlayers()) do
        local ht = GetTeamNum(hp)
        if ht ~= self.teamNum and not IsTeamAllied(self.teamNum, ht) and utility.CanSnipe(hp) then
            humanTargets[#humanTargets + 1] = hp
        end
    end

    -- Craft already chosen as a steal target; two pilots never take the same one.
    local claimed = {}
    for other, tgt in pairs(self.pilotStealTarget) do
        if IsValid(other) and IsValid(tgt) then claimed[tgt] = other end
    end

    local function IsOccupiedSniperTarget(target)
        if not (IsValid(target) and utility.CanSnipe(target) and IsAliveAndPilot(target)) then return false end
        local targetTeam = GetTeamNum(target)
        return targetTeam ~= self.teamNum and not IsTeamAllied(self.teamNum, targetTeam)
    end

    local function IsBlacklisted(p, target)
        local bl = self.pilotBlacklist[p]
        return bl ~= nil and (bl[target] or 0.0) > now
    end

    -- The game says a craft without a pilot is not alive and has independence 0, which is also how a mission
    -- locks one. Only the Strategy Simulator, which has no story craft, may take those.
    local takesEmptied = self.Config.humanRules
    local function IsUsableHull(c)
        return IsCraft(c) and (IsAlive(c) or (takesEmptied and (GetHealth(c) or 0) > 0))
    end

    -- An empty craft a pilot may take: never an ally's (only neutral/own team), never locked,
    -- and it must carry a weapon.
    local function CanStealCraft(c)
        if not IsUsableHull(c) or (IsIndependenceLocked(c) and not takesEmptied) then return false end
        local craftTeam = GetTeamNum(c)
        if craftTeam ~= 0 and craftTeam ~= self.teamNum and IsTeamAllied(self.teamNum, craftTeam) then
            return false
        end
        for slot = 0, 4 do
            if utility.CleanString(GetWeaponClass(c, slot)) ~= "" then return true end
        end
        return false
    end

    local function GiveUp(p, target)
        local bl = self.pilotBlacklist[p] or {}
        self.pilotBlacklist[p] = bl
        for h, untilTime in pairs(bl) do
            if untilTime <= now then bl[h] = nil end
        end
        bl[target] = now + BLACKLIST_TIME
    end

    -- True once a pilot has failed to close on its target for PURSUIT_TIMEOUT; the target is then
    -- blacklisted for this pilot. `arrived` counts as progress (a sniper already in position).
    local function PursuitStalled(p, target, dist, arrived, kind)
        kind = kind or "snipe"
        local byKind = self.pilotPursuit[p]
        if not byKind then
            byKind = {}
            self.pilotPursuit[p] = byKind
        end
        local st = byKind[kind]
        if not st or st.target ~= target then
            byKind[kind] = { target = target, best = dist, at = now }
            return false
        end
        if arrived or dist < st.best - 5.0 then
            st.best, st.at = math.min(st.best, dist), now
            return false
        end
        if now - st.at < PURSUIT_TIMEOUT then return false end
        GiveUp(p, target)
        byKind[kind] = nil
        return true
    end

    -- Time-slice large pilot groups: a rotating window of pilots per tick.
    local total = #self.pilots
    local handled = math.min(total, MAX_PILOTS_PER_TICK)
    local cursor = (self.pilotCursor or 0) % total
    self.pilotCursor = (cursor + handled) % total
    for n = 1, handled do
        local p = self.pilots[((cursor + n - 1) % total) + 1]
        if IsAlive(p) and IsPerson(p) then
            if not aiCore.IsHumanCraft(p) and not IsOdf(p, "aspiloh") then
                local weapon0 = utility.CleanString(GetWeaponClass(p, 0))
                local cmd = GetCurrentCommand(p)
                local enemy = GetNearestEnemy(p)
                local dist = IsValid(enemy) and GetDistance(p, enemy) or 9999
                for _, hp in ipairs(humanTargets) do
                    local playerDist = GetDistance(p, hp)
                    if playerDist <= (sniperRange + 120) and (not IsValid(enemy) or playerDist < dist) then
                        enemy = hp
                        dist = playerDist
                    end
                end
                local ammo = GetAmmo(p)
                local actionReady = now >= (self.pilotActionTimer[p] or 0)
                local isSniper = self.sniperState[p]
                if isSniper == nil then
                    isSniper = math.random(100) <= sniperRoleChance
                    self.sniperState[p] = isSniper
                end
                local isCommander = p == self.commanderPilot -- always snipes
                if isCommander then isSniper, self.sniperState[p] = true, true end

                local pos = GetPosition(p)
                local grounded = false
                if pos then
                    grounded = (pos.y - GetTerrainHeight(pos.x, pos.z)) < 5.0
                end
                local attackTarget = nil
                if cmd == utility.AiCommand.ATTACK then
                    local who = GetCurrentWho(p)
                    if IsValid(who) then
                        attackTarget = who
                    end
                end
                local currentTarget = GetTarget(p)
                local sniperCandidate = nil
                if IsOccupiedSniperTarget(currentTarget) and not IsBlacklisted(p, currentTarget) then
                    sniperCandidate = currentTarget
                elseif IsOccupiedSniperTarget(attackTarget) and not IsBlacklisted(p, attackTarget) then
                    sniperCandidate = attackTarget
                elseif IsOccupiedSniperTarget(enemy) and dist < sniperRange and not IsBlacklisted(p, enemy) then
                    sniperCandidate = enemy
                end
                if isCommander and not IsOccupiedSniperTarget(attackTarget) then
                    sniperCandidate = aiCore.FindBestSniperTarget(p, sniperRange, self.pilotBlacklist[p])
                end
                if not sniperCandidate and isSniper then
                    sniperCandidate = aiCore.FindNearestSniperTarget(p, sniperRange, sniperEnemyTeam,
                        self.pilotBlacklist[p])
                end
                local sniperTarget = self.sniperAttackTarget[p]
                if not IsOccupiedSniperTarget(sniperTarget) then
                    if IsValid(sniperTarget) then
                        self.sniperRetryAt[p] = now + (self.Config.sniperTimeout or 8.0)
                    end
                    self.sniperAttackTarget[p] = nil
                    sniperTarget = nil
                end
                -- An emptied craft to drive off in is worth more to the commander than the next shot.
                if not IsValid(sniperTarget) and isSniper and actionReady and grounded and ammo >= 0.3 and
                    not (isCommander and IsValid(self.pilotStealTarget[p])) and
                    now >= (self.sniperRetryAt[p] or 0.0) and
                    IsValid(sniperCandidate) and GetDistance(p, sniperCandidate) < sniperRange and not IsCloaked(sniperCandidate) then
                    -- Roll the attack chance once per candidate, not on every tick.
                    local rolled = self.sniperRolled[p]
                    if not rolled or rolled.target ~= sniperCandidate or now - (rolled.at or 0) >= 10.0 then
                        rolled = { target = sniperCandidate, at = now, pass = isCommander or math.random(100) <= sniperAttackChance }
                        self.sniperRolled[p] = rolled
                    end
                    if rolled.pass then
                        self.sniperAttackTarget[p], self.sniperAim[p] = sniperCandidate, nil
                        sniperTarget = sniperCandidate
                    end
                end
                local targetDist = IsValid(sniperTarget) and GetDistance(p, sniperTarget) or 9999
                local aim = self.sniperAim[p]
                if IsValid(sniperTarget) and (not aim or aim.target ~= sniperTarget) then
                    aim = { target = sniperTarget, ammo = ammo, at = now,
                        window = SNIPE_MIN + (SNIPE_MAX - SNIPE_MIN) * math.random() }
                    self.sniperAim[p] = aim
                end
                local inPosition = targetDist <= sniperRange * 0.6
                if aim and not inPosition then aim.at = now end
                local done = IsValid(sniperTarget) and inPosition and now - aim.at >= aim.window
                if done and ammo >= aim.ammo then GiveUp(p, sniperTarget) end -- not one shot: something is in the way
                if done or (IsValid(sniperTarget)
                        and PursuitStalled(p, sniperTarget, targetDist, inPosition, "snipe")) then
                    self.sniperAttackTarget[p], self.sniperAim[p] = nil, nil
                    self.sniperRetryAt[p] = now + (self.Config.sniperTimeout or 8.0)
                    if cmd == utility.AiCommand.ATTACK then
                        Stop(p)
                    end
                    sniperTarget = nil
                    targetDist = 9999
                end
                local targetCloaked = IsValid(sniperTarget) and IsCloaked(sniperTarget)
                local canStartSniperAttack = isSniper and IsOccupiedSniperTarget(sniperTarget) and grounded and
                    not targetCloaked and targetDist < sniperRange and ammo >= 0.3
                local canMaintainSniperCombat = canStartSniperAttack

                -- Sniper behavior: first commit to a specific snipe target, then arm the rifle once attacking it.
                -- Any slot-0 weapon other than the rifle is the pilot's sidearm (aprifle, bprifle, handgun...).
                local isPilotSniper = weapon0 ~= "" and string.find(weapon0, "gsnipe", 1, true)
                local isPilotSidearm = weapon0 ~= "" and not isPilotSniper
                if isPilotSidearm then
                    self.sniperEquipTime[p] = nil
                    if canStartSniperAttack then
                        if currentTarget ~= sniperTarget then
                            SetTarget(p, sniperTarget)
                        end
                        if actionReady and (cmd ~= utility.AiCommand.ATTACK or GetCurrentWho(p) ~= sniperTarget) then
                            aiCore.TryAttack(p, sniperTarget, GetCommandableAttackPriority(), { minInterval = 0.5 })
                            self.pilotActionTimer[p] = now + 0.6
                        elseif actionReady then
                            self.pilotOrigWeapon[p] = weapon0
                            GiveWeapon(p, "gsnipe", 0)
                            self.sniperEquipTime[p] = now
                            self.pilotActionTimer[p] = now + 0.4
                            if aiCore.Debug then print("Pilot " .. tostring(p) .. " equipping sniper rifle.") end
                        end
                    end
                elseif isPilotSniper then
                    local target = GetTarget(p)
                    local stealthRoll = self.Config.sniperStealth or 50
                    if stealthRoll <= 1.0 then stealthRoll = stealthRoll * 100 end
                    local emptyCraftTarget = IsValid(target) and IsCraft(target) and not IsAliveAndPilot(target)

                    -- Legacy handoff: if the marked target is now empty craft, commandeer it.
                    if emptyCraftTarget then
                        self.sniperAttackTarget[p] = nil
                        weapon0 = self:RestorePilotSidearm(p)
                        self.sniperEquipTime[p] = nil
                        if actionReady and cmd ~= utility.AiCommand.GET_IN then
                            GetIn(p, target)
                            self.pilotActionTimer[p] = now + 1.2
                        end
                    elseif ammo <= 0.3 then
                        self.sniperAttackTarget[p] = nil
                        weapon0 = self:RestorePilotSidearm(p)
                        self.sniperEquipTime[p] = nil
                        if math.random(100) <= stealthRoll then
                            Stop(p)
                        end
                    elseif not canMaintainSniperCombat then
                        self.sniperAttackTarget[p] = nil
                        self.sniperRetryAt[p] = now + (self.Config.sniperTimeout or 8.0)
                        weapon0 = self:RestorePilotSidearm(p)
                        self.sniperEquipTime[p] = nil
                        if cmd == utility.AiCommand.ATTACK then
                            Stop(p)
                        end
                    end
                end

                -- Craft Stealing: the nearest live, armed, unlocked, unclaimed empty vehicle.
                local focusingSniperCombat = isSniper and IsValid(sniperTarget) and targetDist < (sniperRange + 40) and grounded and not targetCloaked
                if self.Config.sniperSteal and not focusingSniperCombat then
                    local target = self.pilotStealTarget[p]
                    local function StealTargetValid(c)
                        return IsValid(c) and IsUsableHull(c) and not IsAliveAndPilot(c)
                            and not IsBlacklisted(p, c) and (claimed[c] == nil or claimed[c] == p)
                    end
                    if not StealTargetValid(target) then
                        if target ~= nil then
                            if claimed[target] == p then claimed[target] = nil end
                            self.pilotStealTarget[p] = nil
                            target = nil
                        end
                        if now >= (self.pilotStealScanAt[p] or 0.0) then
                            self.pilotStealScanAt[p] = now + 1.25
                            local best, bestDist = nil, 150.0
                            for obj in ObjectsInRange(150, p) do
                                if IsCraft(obj) and claimed[obj] == nil then
                                    -- Cheap distance test first; the costlier checks only run on a nearer craft.
                                    local d = GetDistance(p, obj)
                                    if d <= bestDist and not IsAliveAndPilot(obj) and not IsBlacklisted(p, obj)
                                        and CanStealCraft(obj) then
                                        best, bestDist = obj, d
                                    end
                                end
                            end
                            if best then
                                self.pilotStealTarget[p] = best
                                claimed[best] = p
                                target = best
                            end
                        end
                    end

                    if target ~= nil then
                        -- A pilot cannot move with a sniper rifle equipped.
                        if weapon0 ~= "" and string.find(weapon0, "gsnipe") then
                            self.sniperAttackTarget[p] = nil
                            weapon0 = self:RestorePilotSidearm(p)
                            self.sniperEquipTime[p] = nil
                            if actionReady then
                                self.pilotActionTimer[p] = now + 0.6
                            end
                        elseif GetDistance(p, target) < 10 then -- Narrowed for GetIn
                            if actionReady then
                                GetIn(p, target)
                                self.pilotActionTimer[p] = now + 1.5
                                if aiCore.Debug then print("Team " .. self.teamNum .. " pilot stealing craft: " .. GetOdf(target)) end
                            end
                        elseif PursuitStalled(p, target, GetDistance(p, target), false, "steal") then
                            -- Could not get closer for too long: give this craft up for a while.
                            if claimed[target] == p then claimed[target] = nil end
                            self.pilotStealTarget[p] = nil
                        else
                            -- Not overrideProtected: a mission script's own order for the pilot wins.
                            if actionReady and (GetCurrentCommand(p) ~= utility.AiCommand.GO or GetCurrentWho(p) ~= target) then
                                aiCore.TrySetCommand(p, utility.AiCommand.GO, GetCommandableAttackPriority(), target, nil, nil, nil,
                                    { minInterval = 0.8 })
                                self.pilotActionTimer[p] = now + 1.0
                            end
                        end
                    end
                end

                -- Idle Patrol / Wander (Refined: Stay near base)
                -- Not while it aims at somebody, runs to an empty craft, or executes another order.
                if self.Config.autoManage and GetCurrentCommand(p) == utility.AiCommand.NONE
                    and not IsValid(self.sniperAttackTarget[p])
                    and not IsValid(self.pilotStealTarget[p]) then
                    if now > (self.pilotPatrolTimer[p] or 0) then
                        self.pilotPatrolTimer[p] = now + 15.0 + math.random(10)

                        local base = self.recyclerMgr.handle
                        if IsValid(base) then
                            local center = GetPosition(base)
                            local roamPos = GetPositionNear(center, 40, isCommander and 70 or 150)
                            aiCore.TrySetCommand(p, utility.AiCommand.GO, GetUncommandablePriority(), nil, roamPos, nil, nil,
                                { minInterval = 1.0 })
                        end
                    end
                end
            end
        end
    end
    end
end

----------------------------------------------------------------------------------
-- TACTICAL LOGIC EXTENSIONS
----------------------------------------------------------------------------------

function aiCore.Team:GetValidFlankPosition(target, angle)
    local distances = { 600, 450, 320 }
    for _, dist in ipairs(distances) do
        local flankPos = aiCore.GetFlankPosition(target, dist, angle)
        if flankPos then
            flankPos.y = GetTerrainHeight(flankPos.x, flankPos.z)
            local isFlat = aiCore.IsAreaFlat(flankPos, 16, 8, 0.90, 0.60)
            if isFlat then
                return flankPos
            end
        end
    end
    return nil
end

function aiCore.Team:UpdateSquads()
    local function RollFlankAttackStyle()
        local chance = self.Config.flankFormationRushChance
        if chance == nil then chance = 40 end
        if chance < 0 then chance = 0 end
        if chance > 100 then chance = 100 end

        -- Apply this aggression variant primarily to enemies of the player.
        if not aiCore.IsEnemyOfPlayerTeam(self.teamNum) then
            chance = math.min(chance, 15)
        end
        return (math.random(100) <= chance) and "formation_rush" or "independent"
    end

    local function RollFlankEngagement()
        if self.Config.humanRules or self.Config.squadMarch then return false end -- aiMarch flanks
        local chance = self.Config.flankAttackChance
        if chance == nil then chance = 55 end
        if chance < 0 then chance = 0 end
        if chance > 100 then chance = 100 end

        -- Prefer fewer staged flanks for non-player enemies.
        if not aiCore.IsEnemyOfPlayerTeam(self.teamNum) then
            chance = math.min(chance, 25)
        end
        return (math.random(100) <= chance)
    end

    local function IssueGoalOrders(squad, leader, goal, angle)
        if not squad or not goal then return false end

        squad:SetStrategicGoal(goal, self)

        if goal.mode == "attack" then
            local target = squad:ResolveStrategicTarget()
            if not IsValid(target) then return false end

            if RollFlankEngagement() then
                local flankPos = self:GetValidFlankPosition(target, angle)
                squad.flankStartTime = GetTime()
                if flankPos then
                    squad.targetPos = flankPos
                    squad.state = "moving_to_flank"
                    aiCore.TrySetCommand(leader, AiCommand.GO, GetUncommandablePriority(), nil, flankPos, nil, nil,
                        { minInterval = 0.7, ignoreThrottle = true })
                    for _, m in ipairs(squad.members) do
                        if IsValid(m) then
                            aiCore.TrySetCommand(m, AiCommand.GO, GetUncommandablePriority(), nil, flankPos, nil, nil,
                                { minInterval = 0.7, ignoreThrottle = true })
                        end
                    end
                else
                    squad.state = "attacking"
                    squad:IssueAttackOrders(target)
                end
            else
                squad.state = "attacking"
                squad:IssueAttackOrders(target)
            end
            self.lastLaunchedGoalKey = goal.key
            self:NoteAttackLaunched()
            return true
        end

        squad.state = "attacking"
        local target = squad:ResolveStrategicTarget()
        if IsValid(target) then
            squad:IssueAttackOrders(target)
        else
            squad:IssueDefendOrders()
        end
        self.lastLaunchedGoalKey = goal.key
        return true
    end

    -- 1. Manage Pool (Form Squads)
    aiCore.RemoveDead(self.pool)
    PruneSpecializedPoolUnits(self.pool)
    local poolStrength = self:GetPoolStrength()
    if poolStrength > 0.0 and GetTime() >= (self.squadRetryAt or 0.0) then
        local launchOrigin = IsValid(self.recyclerMgr.handle) and self.recyclerMgr.handle or self.pool[1]
        local goal = self:SelectStrategicGoal(launchOrigin, poolStrength, { previousGoalKey = self.lastLaunchedGoalKey })
        if goal then
            local newSquad, leader = self:BuildSquadFromPoolForGoal(goal)
            if leader and IsValid(leader) then
                newSquad:SetAttackStyle((goal.mode == "attack") and RollFlankAttackStyle() or "independent")
                local baseAngle = math.random(0, 359)
                if IssueGoalOrders(newSquad, leader, goal, baseAngle) then
                    table.insert(self.squads, newSquad)
                    if aiCore.Debug then
                        print("Team " .. self.teamNum .. " formed squad for " .. tostring(goal.mode) .. " goal.")
                    end
                else
                    if self.Config.nativePlan then self.squadRetryAt = GetTime() + 5.0 end
                    UniqueInsert(self.pool, leader)
                    for _, member in ipairs(newSquad.members) do
                        if IsValid(member) then
                            UniqueInsert(self.pool, member)
                        end
                    end
                end

                local remainingStrength = self:GetPoolStrength()
                if goal.mode == "attack" and remainingStrength > 0.0 and math.random(100) <= 35 then
                    local pincerGoal = self:SelectStrategicGoal(launchOrigin, remainingStrength,
                        { previousGoalKey = goal.key })
                    if pincerGoal and pincerGoal.key == goal.key then
                        local pincerSquad, pincerLeader = self:BuildSquadFromPoolForGoal(pincerGoal)
                        if pincerLeader and IsValid(pincerLeader) then
                            pincerSquad:SetAttackStyle(RollFlankAttackStyle())
                            local oppositeAngle = (baseAngle + 180) % 360
                            if IssueGoalOrders(pincerSquad, pincerLeader, pincerGoal, oppositeAngle) then
                                table.insert(self.squads, pincerSquad)
                                if aiCore.Debug then
                                    print("Team " .. self.teamNum .. " launched pincer flank.")
                                end
                            else
                                UniqueInsert(self.pool, pincerLeader)
                                for _, member in ipairs(pincerSquad.members) do
                                    if IsValid(member) then
                                        UniqueInsert(self.pool, member)
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 2. Update Squads
    for i = #self.squads, 1, -1 do
        local sq = self.squads[i]
        local result = sq:Update()
        if result == "disband" then
            for _, u in ipairs({ sq.leader, unpack(sq.members) }) do
                if IsValid(u) and IsAlive(u) and GetTeamNum(u) == self.teamNum then UniqueInsert(self.pool, u) end
            end
            table.remove(self.squads, i)
        elseif not result or (#sq.members == 0 and not IsValid(sq.leader)) then
            table.remove(self.squads, i)
        end
    end
    if self.squadUnits then self:ReleaseSquadUnits() end
end

-- Hands every unit that is in no squad any more back to the native AIP, once a repair is over.
function aiCore.Team:ReleaseSquadUnits()
    local held = {}
    for _, sq in ipairs(self.squads) do
        for _, u in ipairs(sq:GetActiveUnits()) do held[u] = true end
    end
    local released = self.squadUnits
    for u in pairs(released) do
        local cmd = IsValid(u) and IsAlive(u) and GetCurrentCommand(u)
        if cmd == AiCommand.GET_REPAIR or cmd == AiCommand.GET_RELOAD then held[u] = true end
    end
    self.squadUnits = next(held) ~= nil and held or nil
    for u in pairs(released) do
        if not held[u] and IsValid(u) and IsAlive(u) and GetTeamNum(u) == self.teamNum
            and GetCurrentCommand(u) ~= AiCommand.NONE then
            aiCore.TrySetCommand(u, AiCommand.STOP, GetCommandableAttackPriority(), nil, nil, nil, nil,
                { ignoreThrottle = true, overrideProtected = true })
        end
    end
end

function aiCore.Team:UpdateUpgrades()
    -- Logic from aiSpecial: Upgrade turrets and launch powerups
    if not self.upgradeTimer then self.upgradeTimer = GetTime() + (self.Config.upgradeInterval or 240) end

    if GetTime() > self.upgradeTimer then
        self.upgradeTimer = GetTime() + (self.Config.upgradeInterval or 240)

        -- Launch Powerups from Armory
        local armory = GetArmoryHandle(self.teamNum)
        if IsValid(armory) and CanBuild(armory) then
            -- Find targets (Turrets without ammo, damaged buildings)
            local target = nil
            local units = aiCore.Units[self.faction] or aiCore.EmptyList
            local powerup = aiCore.GetArmoryItem(armory, "ammo", units.ammo or "apammo")

            -- 1. Heal/Resupply Turrets
            for obj in ObjectsInRange(500, armory) do -- Range check optimization
                if GetTeamNum(obj) == self.teamNum then
                    local isBuilding = IsBuilding(obj)
                    if not isBuilding and GetHealth(obj) < 0.5 then -- a building cannot take a pod
                        target = obj
                        powerup = aiCore.GetArmoryItem(armory, "repair", units.repair or "aprepa")
                        break
                    elseif not isBuilding and (GetMaxAmmo(obj) or 0) > 0 and GetAmmo(obj) < 0.3 then
                        target = obj
                        powerup = aiCore.GetArmoryItem(armory, "ammo", units.ammo or "apammo")
                        break
                    end
                end
            end

            ---@cast target any
            if IsValid(target) then
                -- BUG FIX: Record target for Team 1 workaround in AddObject
                self.lastArmoryTarget = target
                if IsValid(armory) then
                    ---@cast armory any
                    ---@cast powerup any
                    BuildAt(armory, powerup, target, 1)
                end
                if aiCore.Debug then print("Team " .. self.teamNum .. " launching " .. powerup) end
            elseif aiCore.GetArmoryItem(armory, "camera", units.camera) and math.random(1, 3) == 1 then
                -- Spy camera, as aiSpecial's nav launch: one chance in three per interval while the
                -- Armory has nothing to resupply, at most CAMERA_LIMIT live cameras per team.
                local live = {}
                for _, c in ipairs(self.liveCameras or aiCore.EmptyList) do
                    if IsValid(c) then live[#live + 1] = c end
                end
                self.liveCameras = live
                if #live < aiCore.Constants.CAMERA_LIMIT then
                    local enemyTeam = self:GetPrimaryEnemyTeam()
                    if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end
                    local spyTarget = self:FindCriticalTarget()
                    if not IsValid(spyTarget) then spyTarget = GetRecyclerHandle(enemyTeam) end
                    if IsValid(spyTarget) then
                        self.lastArmoryTarget = spyTarget
                        local cameraOdf = aiCore.GetArmoryItem(armory, "camera", units.camera)
                        BuildAt(armory, cameraOdf, spyTarget, 1)
                        if aiCore.Debug then print("Team " .. self.teamNum .. " launching camera " .. cameraOdf) end
                    end
                end
            end
        end
    end
end

function aiCore.Team:GetUnitCountByCategory(category)
    local count = 0
    local naturalObjects = self.naturalProducerObjects or aiCore.EmptyList
    -- A player's limits count every unit; otherwise scripted waves are exempt.
    local everyUnit = self.Config.humanRules
    -- Treat 'heavy' as 'walker' and 'siege' as 'howitzer' for ODF lookup
    local effectiveCategory = category
    if category == "heavy" then
        effectiveCategory = "walker"
    elseif category == "siege" then
        effectiveCategory = "howitzer"
    end
    local odfToMatch = aiCore.Units[self.faction][effectiveCategory]
    local seen = {}
    local function CountUnit(unit)
        if (everyUnit or naturalObjects[unit]) and odfToMatch and IsValid(unit) and IsAlive(unit)
            and not seen[unit] and IsOdf(unit, odfToMatch) then
            seen[unit] = true
            count = count + 1
        end
    end
    local function CountNaturalList(list)
        for _, unit in ipairs(list or aiCore.EmptyList) do
            if (everyUnit or naturalObjects[unit]) and IsValid(unit) and IsAlive(unit) and not seen[unit] then
                seen[unit] = true
                count = count + 1
            end
        end
    end

    -- 1. Check Tactical Lists (Active Units)
    if category == "scout" or category == "tank" or category == "lighttank" or category == "rockettank" or
        category == "bomber" or category == "unique" or category == "heavy" or category == "walker" then
        for _, u in ipairs(self.combatUnits) do
            CountUnit(u)
        end
        for _, u in ipairs(self.pool) do
            CountUnit(u)
        end
    elseif category == "siege" or category == "howitzer" then
        CountNaturalList(self.howitzers)
    elseif category == "scavenger" then
        CountNaturalList(self.scavengers)
    elseif category == "apc" then
        CountNaturalList(self.apcs)
    elseif category == "minelayer" then
        CountNaturalList(self.minelayers)
    elseif category == "tower" or category == "turret" then
        CountNaturalList(self.turrets)
    elseif category == "tug" then
        CountNaturalList(self.tugHandles)
    end

    -- 2. Check Integrated Producer (Units in progress)
    if odfToMatch and producer.Queue[self.teamNum] then
        for _, job in ipairs(producer.Queue[self.teamNum]) do
            if job.odf == odfToMatch then
                count = count + 1
            end
        end
    end
    for proc, active in pairs(producer.Orders or aiCore.EmptyList) do
        local job = (type(active) == "table" and active.job) or active
        if producer.GetOrderTeam(proc, active) == self.teamNum and job
            and string.lower(utility.CleanString(job.odf)) == string.lower(utility.CleanString(odfToMatch or "")) then
            count = count + 1
        end
    end

    return count
end

function aiCore.Team:CheckBuildList(list, mgr)
    local priorities = {}
    for p in pairs(list) do table.insert(priorities, p) end
    table.sort(priorities, function(a, b) return a < b end)

    for _, p in ipairs(priorities) do
        local item = list[p]
        if not IsValid(item.handle) then
            -- Link-up logic for existing objects
            local anchor = mgr.handle or GetRecyclerHandle(self.teamNum)
            local nearby = IsValid(anchor) and GetNearestObject(anchor) or nil
            if IsValid(anchor) and IsValid(nearby) and IsOdf(nearby, item.odf) and GetDistance(nearby, anchor) < 150 and GetTeamNum(nearby) == self.teamNum then
                local taken = false
                for _, other in pairs(list) do
                    if other.handle == nearby then
                        taken = true
                        break
                    end
                end
                if not taken then
                    item.handle = nearby
                end
            end

            if not IsValid(item.handle) then
                local inQueue = false
                -- Check aiCore shadow queue
                -- Producers (constructor, factory, armory) are also replaced by
                -- UpdateBaseMaintenance under another priority: one queued is enough.
                local singleProducer = item.category == "constructor" or item.category == "factory"
                    or item.category == "armory"
                local now = GetTime()
                for qi = #mgr.queue, 1, -1 do
                    local qItem = mgr.queue[qi]
                    if qItem.priority == p or (singleProducer and qItem.odf == item.odf) then
                        -- An entry whose unit never linked back (the order closed another way, or the
                        -- unit appeared away from the manager) would hold this slot forever: drop it
                        -- once stale and no producer job still backs it, as addUnit does.
                        qItem.queuedAt = qItem.queuedAt or now -- entries from older saves age from now
                        local stale = (now - qItem.queuedAt) > aiCore.Constants.SHADOW_QUEUE_STALE_SECONDS
                        if stale and not producer.HasPendingJobFor(self.teamNum, qItem.odf, qItem.priority) then
                            table.remove(mgr.queue, qi)
                        else
                            inQueue = true
                            break
                        end
                    end
                end

                if not inQueue then
                    -- DIFFICULTY CAP CHECK
                    local cap_reached = false
                    local allowed, ruleReason = self:CanQueueUnitByRules(item.category, item.odf)
                    if not allowed then
                        cap_reached = true
                        if aiCore.Debug then
                            print("aiCore: Team " .. self.teamNum .. " skipping " .. item.odf .. " (" .. tostring(ruleReason) .. ")")
                        end
                    end
                    local caps = self.Config.unitCaps
                    if not cap_reached and caps and item.category then
                        local cap = caps[item.category]
                        if cap then
                            local currentCount = self:GetUnitCountByCategory(item.category)
                            if currentCount >= cap then
                                cap_reached = true
                                if aiCore.Debug then
                                    print("aiCore: Team " ..
                                        self.teamNum ..
                                        " skipping " ..
                                        item.odf .. " (Cap reached: " .. currentCount .. "/" .. cap .. ")")
                                end
                            end
                        end
                    end

                    if not cap_reached then
                        -- Record in shadow queue to prevent double-ordering
                        table.insert(mgr.queue, {
                            odf = item.odf,
                            priority = p,
                            account = item.account,
                            category = item.category,
                            producer = item.producer,
                            queuedAt = GetTime()
                        })
                        table.sort(mgr.queue, function(a, b)
                            local ap = a.priority or 999999
                            local bp = b.priority or 999999
                            if self.GetEffectiveBuildPriority then
                                ap = self:GetEffectiveBuildPriority(a.account, ap, a)
                                bp = self:GetEffectiveBuildPriority(b.account, bp, b)
                            end
                            if ap == bp then return (a.priority or 999999) < (b.priority or 999999) end
                            return ap < bp
                        end)

                        -- Hand off to integrated producer
                        producer.QueueJob(item.odf, self.teamNum, nil, nil,
                            {
                                source = "aiCore",
                                priority = p,
                                type = "unit",
                                producer = (mgr.isRecycler and "recycler" or "factory"),
                                account = item.account,
                                category = item.category
                            })

                        if aiCore.Debug then print("aiCore: Team " .. self.teamNum .. " queued " .. item.odf .. " (unit)") end
                    end
                end
            end
        end
    end
end

local function ResolvePlanPosition(path)
    if type(path) == "string" then return paths.GetPosition(path, 0) end
    if IsMatrixLike(path) then return MatrixToPosition(path) end
    return path
end

-- True when a hostile craft, person or turret is within `radius` of `pos`.
function aiCore.Team:IsBuildSiteThreatened(pos, radius)
    if not pos then return false end
    radius = radius or aiCore.Constants.BUILD_THREAT_RADIUS
    for obj in ObjectsInRange(radius, pos) do
        if IsValid(obj) and IsAlive(obj) then
            local team = GetTeamNum(obj)
            if team ~= 0 and not self:IsFriendlyTeam(team) and self:Knows(obj) then
                local cls = string.lower(utility.CleanString(GetClassLabel(obj)))
                if IsCraft(obj) or IsPerson(obj) or cls == utility.ClassLabel.TURRET then
                    return true
                end
            end
        end
    end
    return false
end

function aiCore.Team:IsPlanSiteThreatened(plan)
    return self:IsBuildSiteThreatened(ResolvePlanPosition(plan.path), aiCore.Constants.BUILD_THREAT_RADIUS)
end

-- True while an unbuilt, not-cooling-down plan other than `exceptPriority` lies within `radius`
-- of `center`.
function aiCore.Team:HasUnbuiltBasePlanNear(center, radius, exceptPriority)
    local now = GetTime()
    for p, item in pairs(self.buildingList or aiCore.EmptyList) do
        if p ~= exceptPriority and not IsValid(item.handle)
            and not (item.blockedUntil and now < item.blockedUntil)
            and not (item.rebuildAfter and now < item.rebuildAfter)
            and (not self.CanQueueBuildingByRules or self:CanQueueBuildingByRules(item.odf)) then
            local pos = ResolvePlanPosition(item.path)
            if pos and type(pos) ~= "string" and FlatDistance(pos, center) <= radius then return true end
        end
    end
    return false
end

-- Why the constructor should skip `job` for now, or nil. Threatened sites wait for the enemy to
-- leave; remote sites (silo/outposts) wait until the nearby base plans are done.
function aiCore.Team:GetBuildJobDeferReason(job)
    local pos = ResolvePlanPosition(job.path)
    if not pos or type(pos) == "string" then return nil end
    if self:IsBuildSiteThreatened(pos, aiCore.Constants.BUILD_THREAT_RADIUS) then return "site_threat" end
    if self:MissingDefenders() > 0 then return "base_emergency" end
    -- Never affordable with today's storage: the rig would wait at the site for ever.
    if (producer.GetOdfCosts(job.odf) or 0) > GetMaxScrap(self.teamNum) then return "over_max_scrap" end
    -- Player rules leave no scrap to spare: the Factory comes before the base, and the rig puts
    -- up a silo meanwhile. Capped, so a Factory that cannot be bought does not stop the base.
    local factoryGone = self.factoryRecycling ~= nil or not IsValid(GetFactoryHandle(self.teamNum))
    if not factoryGone then job.factoryDeferredAt = nil end -- a recycled Factory starts a new wait
    if self.Config.humanRules and self.Config.manageFactories and factoryGone then
        if job.odf == aiCore.Units[self.faction].silo then return nil end
        job.factoryDeferredAt = job.factoryDeferredAt or GetTime()
        if GetTime() - job.factoryDeferredAt <= aiCore.Constants.FACTORY_FIRST_MAX then return "factory_first" end
    end
    -- Without pilots nothing can be crewed: the scrap goes to a new Factory first. The barracks
    -- bring pilots as well, and silos pay for themselves.
    local own = aiCore.Units[self.faction]
    if self.Config.humanRules and self.Config.manageFactories and job.odf ~= own.silo and job.odf ~= own.barracks
        and self:WantsFactoryRecycled(GetFactoryHandle(self.teamNum), GetTime()) then
        return "pilots_first"
    end
    -- Gun towers and their power come from other plans than ExpandBase, so they are held here.
    if self:PutsArmyFirst() and self:IsBaseExtra(job.odf)
        and (self:HoldsExtrasForArmy() or self:BaseWaitsForArmy()) then
        return "army_first"
    end
    -- Player rules: scrap is the income, so the constructor goes on from one silo to the next
    -- instead of driving home for the base first.
    if self.Config.humanRules and (job.odf == own.silo or job.fieldJob) then return nil end
    local center = self:GetBaseCenter()
    if center and FlatDistance(pos, center) > aiCore.Constants.BUILD_REMOTE_DISTANCE
        and self:HasUnbuiltBasePlanNear(center, aiCore.Constants.BUILD_REMOTE_DISTANCE, job.priority) then
        -- Cap the remote-site deferral so a stuck base plan cannot starve the site forever.
        local now = GetTime()
        job.firstDeferredAt = job.firstDeferredAt or now
        if now - job.firstDeferredAt <= (aiCore.Constants.BUILD_REMOTE_DEFER_MAX or 90.0) then
            return "base_plans_first"
        end
    end
    return nil
end

-- True if `obj` belongs to a different same-odf building plan than `priority`: either that
-- plan already holds it as its handle, or that plan's site is nearer to it than this one's.
function aiCore.Team:IsObjectClaimedByOtherPlan(obj, priority, odf, myPos)
    local key = string.lower(utility.CleanString(odf or ""))
    local myDist = myPos and GetDistance(obj, myPos) or nil
    for p, item in pairs(self.buildingList) do
        if p ~= priority and item and string.lower(utility.CleanString(item.odf or "")) == key then
            if item.handle == obj then return true end
            if myDist then
                local otherPos = ResolvePlanPosition(item.path)
                if otherPos and GetDistance(obj, otherPos) < myDist - 0.01 then return true end
            end
        end
    end
    return false
end

function aiCore.Team:CheckConstruction()
    local priorities = {}
    for p in pairs(self.buildingList) do table.insert(priorities, p) end
    table.sort(priorities, function(a, b) return a < b end)

    for _, p in ipairs(priorities) do
        local item = self.buildingList[p]
        -- A building we owned is gone: wait out a short cooldown before rebuilding it so the
        -- constructor does not walk straight back into the force that just destroyed it.
        if item.handle ~= nil and (not IsValid(item.handle) or not IsAlive(item.handle)) then
            item.handle = nil
            item.rebuildAfter = GetTime() + aiCore.Constants.REBUILD_COOLDOWN
        end
        if not IsValid(item.handle) then
            local pos = ResolvePlanPosition(item.path)

            local found = nil
            if pos then
                for obj in ObjectsInRange(aiCore.Constants.BUILDING_DETECTION_RANGE, pos) do
                    -- Never adopt a building another same-type plan already owns/is nearest to,
                    -- or neighbouring towers alias to one building and the rest never get built.
                    if IsOdf(obj, item.odf) and GetTeamNum(obj) == self.teamNum
                        and not self:IsObjectClaimedByOtherPlan(obj, p, item.odf, pos) then
                        found = obj
                        break
                    end
                end
            end

            if found then
                item.handle = found
                item.rebuildAfter = nil
            else
                local activeJob = self.constructorMgr.activeJob
                local inQueue = activeJob ~= nil and activeJob.priority == p
                for _, qItem in ipairs(self.constructorMgr.queue) do
                    if qItem.priority == p then
                        inQueue = true
                        break
                    end
                end
                if item.blockedUntil and GetTime() < item.blockedUntil then
                    inQueue = true -- constructor gave up on this plan; cool-down before retrying
                end
                if item.rebuildAfter and GetTime() < item.rebuildAfter then
                    inQueue = true -- destroyed recently; cool-down before rebuilding
                end
                if not inQueue then
                    local allowed, ruleReason = self:CanQueueBuildingByRules(item.odf)
                    if allowed then
                        table.insert(self.constructorMgr.queue, {
                            odf = item.odf,
                            path = item.path,
                            priority = p,
                            account = item.account
                        })
                        table.sort(self.constructorMgr.queue, function(a, b)
                            local ap = a.priority or 999999
                            local bp = b.priority or 999999
                            if self.GetEffectiveBuildPriority then
                                ap = self:GetEffectiveBuildPriority(a.account, ap, a)
                                bp = self:GetEffectiveBuildPriority(b.account, bp, b)
                            end
                            if ap == bp then return (a.priority or 999999) < (b.priority or 999999) end
                            return ap < bp
                        end)

                        if aiCore.Debug then
                            print("aiCore: Team " .. self.teamNum .. " queued building for constructor: " .. item.odf)
                        end
                    elseif aiCore.Debug then
                        print("aiCore: Team " .. self.teamNum .. " skipping building " .. item.odf .. " (" .. tostring(ruleReason) .. ")")
                    end
                end
            end
        end
    end
end

local function IsSupportRoleClass(cls)
    return string.find(cls, utility.ClassLabel.SCAVENGER) ~= nil
        or string.find(cls, utility.ClassLabel.TUG) ~= nil
        or string.find(cls, "haul") ~= nil
        or string.find(cls, utility.ClassLabel.CONSTRUCTOR) ~= nil
        or string.find(cls, utility.ClassLabel.RECYCLER) ~= nil
        or string.find(cls, utility.ClassLabel.FACTORY) ~= nil
        or string.find(cls, utility.ClassLabel.ARMORY) ~= nil
end

function aiCore.Team:AddObject(h)
    -- A human-piloted craft or person (player on foot) is never registered with AI management.
    if aiCore.IsHumanCraft(h) and (IsCraft(h) or IsPerson(h)) then return end
    -- A script may intentionally opt this handle into only aiSpecial behavior.
    if self.specialTrackedSet and self.specialTrackedSet[h] then return end

    -- Duplicate check
    if aiCore.IsTracked(h, self.teamNum) then
        -- Save/load or an older runtime may have tracked a pilot as a soldier
        -- before the resolved weapon identity was known. Repair that list
        -- membership without re-running every manager registration path.
        if IsPerson(h) and utility.IsPilotPerson(h) then
            if self.soldiers then RemoveFromList(self.soldiers, h) end
            if self.pilots then UniqueInsert(self.pilots, h) end
        end
        return
    end

    -- Independence-locked objects can become manageable later. Do not mark one
    -- tracked before this guard or the unlock transition will be lost forever.
    if (IsCraft(h) or IsPerson(h)) and IsIndependenceLocked(h) then return end
    self.trackedSet[h] = true

    local odf = string.lower(utility.CleanString(GetOdf(h)))
    local cls = string.lower(utility.CleanString(GetClassLabel(h)))
    local isApc = string.find(cls, utility.ClassLabel.APC) ~= nil
    local isSpecializedPoolUnit = IsSpecializedPoolClass(cls)
    local units = aiCore.Units[self.faction] or {}
    local isArmory = (cls == utility.ClassLabel.ARMORY) or
        (units.armory and odf == string.lower(utility.CleanString(units.armory)))

    -- BUG FIX: Day Wrecker / Powerup Workaround (Team 1 + GO command)
    -- As seen in aiSpecial.CreateWrecker: projectiles need Team 1 to receive GO commands properly in BZR
    if cls == "wpnpower" and self.weaponItems and self.weaponItems[odf] ~= nil then
        self.weaponItems[odf] = h -- even when it comes too late: the next tank fetches it
    end
    if cls == "wpnpower" and self.gadgetItemOdf == odf then
        self.gadgetItem, self.gadgetItemOdf = h, nil -- a special weapon a tank picks up itself (aiGadgets)
    elseif cls == "wpnpower" and self.commanderItemOdf == odf then
        self.commanderItem, self.commanderItemOdf = h, nil -- a gun the commander tank picks up itself
    elseif cls == "wpnpower" and self.weaponItems and self.weaponItems[odf] == h then
        -- lies there until somebody wants it
    elseif (cls == "daywrecker" or cls == "ammopack" or cls == "repairkit" or cls == "wpnpower" or cls == "camerapod") then
        if cls == "camerapod" then
            self.liveCameras = self.liveCameras or {}
            UniqueInsert(self.liveCameras, h)
        end
        if self.teamNum ~= 1 then -- If it belongs to an AI team
            SetTeamNum(h, 1)      -- Swap to player team
            if IsValid(self.lastArmoryTarget) then
                aiCore.TrySetCommand(h, AiCommand.GO, 1, self.lastArmoryTarget, nil, nil, nil,
                    { minInterval = 0.6, ignoreThrottle = true, overrideProtected = true })
                if aiCore.Debug then
                    print("AI Powerup Workaround Applied: " ..
                        odf .. " -> Team 1 (Target: " .. utility.CleanString(GetOdf(self.lastArmoryTarget)) .. ")")
                end
            end
        end
    end

    -- MODIFIED: Integrated Producer Tracking
    local producedNaturally = producer.ProcessCreated(h)
    if producedNaturally then
        if aiCore.Debug then print("aiCore: Integrated Producer -> Built " .. odf) end
    end

    if isArmory and aiCore.IsEnemyOfPlayerTeam(self.teamNum) then
        if math.random(100) <= 10 then
            self:StartArmorySuicide(h)
        end
    end

    -- Link to build lists
    local linked = false
    local function link(list, mgr)
        if not IsValid(mgr.handle) or GetDistance(h, mgr.handle) >= 150 then return end

        local matchedIndex = nil
        local matchedPriority = nil
        for i, q in ipairs(mgr.queue) do
            if q.odf == odf then
                matchedIndex = i
                matchedPriority = q.priority
                break
            end
        end

        if matchedIndex then
            -- addUnit entries (pilot top-off, producer replacement) use priorities with no
            -- build-list slot; they must still be consumed or they block that slot forever.
            if matchedPriority and list[matchedPriority] then
                list[matchedPriority].handle = h
            end
            table.remove(mgr.queue, matchedIndex)
            linked = true
        end
    end

    link(self.recyclerBuildList, self.recyclerMgr)
    link(self.factoryBuildList, self.factoryMgr)

    -- Constructor linking checks path distance. Towers are planned closer together than that, so
    -- a building goes to its nearest plan: given to a neighbour, its own job is paid for again.
    for i, qItem in ipairs(self.constructorMgr.queue) do
        if qItem.odf == odf and GetDistance(h, qItem.path) < aiCore.Constants.BUILDING_DETECTION_RANGE
            and not self:IsObjectClaimedByOtherPlan(h, qItem.priority, odf, ResolvePlanPosition(qItem.path)) then
            if self.buildingList[qItem.priority] then
                self.buildingList[qItem.priority].handle = h
            end
            table.remove(self.constructorMgr.queue, i)
            linked = true
            break
        end
    end
    local activeConstruction = self.constructorMgr and self.constructorMgr.activeJob or nil
    if activeConstruction and activeConstruction.path
        and string.lower(utility.CleanString(activeConstruction.odf)) == odf
        and GetDistance(h, activeConstruction.path) < aiCore.Constants.BUILDING_DETECTION_RANGE then
        producedNaturally = true
    end
    if producedNaturally or linked then
        self.naturalProducerObjects = self.naturalProducerObjects or {}
        self.naturalProducerObjects[h] = true
    end
    -- Our own production joins the combat pool even when its build-list slot is gone (a strategy
    -- change dropped the slot while the order was in progress, so nothing linked it).
    -- A native AIP orders its units itself: aiCore sees them only here.
    local poolable = linked or producedNaturally or self.Config.nativePlan

    -- Direct Manager Handle Assignments
    if cls == utility.ClassLabel.CONSTRUCTOR then
        if self.constructorMgr then
            self.constructorMgr.handle = h
        end
    end

    if cls == utility.ClassLabel.SCAVENGER then
        if not self.scavengers then self.scavengers = {} end
        UniqueInsert(self.scavengers, h)
    end

    -- Add to tactical lists
    if string.find(cls, utility.ClassLabel.HOWITZER) then
        UniqueInsert(self.howitzers, h)
    elseif isApc then
        UniqueInsert(self.apcs, h)
    elseif string.find(cls, utility.ClassLabel.MINELAYER) then
        UniqueInsert(self.minelayers, h)
    elseif (string.match(odf, "^cv") or string.match(odf, "^mv") or string.match(odf, "^dv"))
        and not IsSupportRoleClass(cls) and not isSpecializedPoolUnit then
        -- Combat cloakers only: CRA scavengers/tugs/constructors also start with "cv" but
        -- must never enter the combat pool (squads would be filled with scavengers).
        UniqueInsert(self.cloakers, h)
        if poolable then UniqueInsert(self.pool, h) end
    elseif string.find(cls, utility.ClassLabel.TURRET) or string.find(cls, "tower") or string.match(odf, "turr") then
        UniqueInsert(self.turrets, h)
    elseif string.find(cls, utility.ClassLabel.TUG) or string.find(cls, "haul") then
        UniqueInsert(self.tugHandles, h)
    elseif IsPerson(h) and odf == string.lower((aiCore.Units[self.faction] or {}).soldier or "") then
        UniqueInsert(self.soldiers, h)
    end

    -- Advanced Weapon Users (from aiSpecial patterns)
    if aiCore.GetWeaponMask(h, { "mortar", "splint", "acidcl", "mdmgun" }) > 0 then UniqueInsert(self.mortars, h) end
    if aiCore.GetWeaponMask(h, { "gquake", "gthumper", "quake", "thump" }) > 0 then UniqueInsert(self.thumpers, h) end
    if aiCore.GetWeaponMask(h, { "phantom", "redfld", "sitecam" }) > 0 then UniqueInsert(self.fields, h) end

    -- Double Weapon Tracking (Wingmen/Walkers)
    if string.find(cls, utility.ClassLabel.WINGMAN) or string.find(cls, utility.ClassLabel.WALKER) then
        UniqueInsert(self.doubleUsers, h)
        if poolable and not string.find(cls, utility.ClassLabel.WALKER) then
            UniqueInsert(self.pool, h)
            if IsValid(self.recyclerMgr.handle) and not aiCore.IsHumanTeam(self.teamNum) then -- Don't force player units to base
                aiCore.TrySetCommand(h, AiCommand.GO, GetUncommandablePriority(), self.recyclerMgr.handle, nil, nil, nil,
                    { minInterval = 0.8, ignoreThrottle = true })
            end
        end
    end

    -- Soldier Tracking (Person class, excluding pilots/snipers)
    if string.find(cls, utility.ClassLabel.PERSON) then
        if not utility.IsPilotPerson(h) then
            UniqueInsert(self.soldiers, h)
        else
            UniqueInsert(self.pilots, h)
        end
    end

    local isCombatCraft = IsCraft(h) and not IsBuilding(h) and
        not string.find(cls, utility.ClassLabel.SCAVENGER) and
        not string.find(cls, utility.ClassLabel.RECYCLER) and
        not string.find(cls, utility.ClassLabel.FACTORY) and
        not string.find(cls, utility.ClassLabel.ARMORY) and
        not string.find(cls, utility.ClassLabel.CONSTRUCTOR) and
        not string.find(cls, utility.ClassLabel.TUG) and
        not isApc and
        not string.find(cls, utility.ClassLabel.PERSON)
    if isCombatCraft then
        UniqueInsert(self.combatUnits, h)
    end

    if linked and IsCraft(h) then
        local isSupport = string.find(cls, utility.ClassLabel.SCAVENGER) or
            string.find(cls, utility.ClassLabel.RECYCLER) or
            string.find(cls, utility.ClassLabel.FACTORY) or
            string.find(cls, utility.ClassLabel.ARMORY) or
            string.find(cls, utility.ClassLabel.CONSTRUCTOR) or
            isSpecializedPoolUnit

        if not isSupport and h ~= self.commander then
            local inPool = false
            for _, pooled in ipairs(self.pool) do
                if pooled == h then
                    inPool = true; break
                end
            end
            if not inPool then
                UniqueInsert(self.pool, h)
            end
        end
    end

    if isApc then
        RemoveFromList(self.combatUnits, h)
    end
    if isSpecializedPoolUnit then
        RemoveFromList(self.pool, h)
    end

    -- Route to Phase 1 Managers
    if self.weaponMgr then self.weaponMgr:AddObject(h) end
    if self.cloakMgr then self.cloakMgr:AddObject(h) end
    if self.howitzerMgr then self.howitzerMgr:AddObject(h) end
    if self.minelayerMgr then self.minelayerMgr:AddObject(h) end

    -- Route to Phase 2 Managers
    if self.apcMgr then self.apcMgr:AddObject(h) end
    if self.turretMgr then self.turretMgr:AddObject(h) end
    if self.wingmanMgr then self.wingmanMgr:AddObject(h) end
    if self.depotMgr then self.depotMgr:AddObject(h) end
end

---@return any
function aiCore.Team:FindCriticalTarget()
    local origin = self:GetBaseReference() or self.factoryMgr.handle
    local strategicGoal = self:SelectStrategicGoal(origin, math.huge, { attackOnly = true, allowUnderstrength = true })
    if strategicGoal then
        local target = strategicGoal.target
        if IsValid(target) and IsAlive(target) then
            return target
        end
        target = self:ResolveStrategicGoalTarget(strategicGoal)
        if IsValid(target) and IsAlive(target) then
            return target
        end
    end

    local enemyTeam = self:GetPrimaryEnemyTeam()
    if enemyTeam < 0 then enemyTeam = (self.teamNum == 1) and 2 or 1 end
    local recycler = GetRecyclerHandle(enemyTeam)
    if IsAlive(recycler) then return recycler end

    local factory = GetFactoryHandle(enemyTeam)
    if IsAlive(factory) and self:Knows(factory) then return factory end

    local armory = GetArmoryHandle(enemyTeam)
    if IsAlive(armory) and self:Knows(armory) then return armory end

    local best = nil
    local bestScore = -999999
    for _, obj in ipairs(aiCore.GetCachedTeamTargets(enemyTeam)) do
        if IsValid(obj) and IsBuilding(obj) and IsAlive(obj) then
            local score = self:GetEconomicTargetValue(obj, GetPosition(obj))
            score = score + self:GetHotspotDenialValue(GetPosition(obj))
            if score > bestScore then
                best = obj
                bestScore = score
            end
        end
    end

    return best
end

function aiCore.Team:PlanDefensivePerimeter(powerCount, towersPerPower)
    -- Default to 4 powers and 4 towers (1 per power) if not specified
    powerCount = powerCount or 4
    towersPerPower = towersPerPower or 1

    local recycler = GetRecyclerHandle(self.teamNum)
    local recyclerPos = self:GetBaseCenter(true) or (IsValid(recycler) and GetPosition(recycler) or nil)
    if not recyclerPos then return end

    -- Smart Power Selection
    local powerKey = aiCore.DetectWorldPower()
    local powerOdf = aiCore.Units[self.faction][powerKey]
    -- Fallback if specific power ODF missing for faction
    if not powerOdf then powerOdf = aiCore.Units[self.faction].sPower end

    local towerOdf = aiCore.Units[self.faction].gunTower

    local foundPowers = 0
    local startPriority = 10 -- Start building after core infrastructure

    -- Use math.pi / 4 (45 degrees) for 8 points, or more if powerCount is high
    local step = (powerCount > 8) and (2 * math.pi / powerCount) or (math.pi / 4)
    local angleCount = math.max(1, math.floor((2 * math.pi) / step + 0.5))

    -- Start with the side facing the nearest human/enemy base (fallback: angle 0, as before).
    local startAngle = 0.0
    local enemyTeam = self:GetBuildingEnemyTeam()
    if enemyTeam >= 0 then
        local enemyRef = GetRecyclerHandle(enemyTeam)
        if not IsValid(enemyRef) then enemyRef = GetFactoryHandle(enemyTeam) end
        if IsValid(enemyRef) then
            local ep = GetPosition(enemyRef)
            local ex, ez = SafeField(ep, "x"), SafeField(ep, "z")
            if ex and ez and (math.abs(ex - recyclerPos.x) + math.abs(ez - recyclerPos.z)) > 1.0 then
                startAngle = math.atan2(ez - recyclerPos.z, ex - recyclerPos.x)
            end
        end
    end

    local rings = { 100.0, 120.0, 140.0 }
    for i = 0, angleCount - 1 do
        if foundPowers >= powerCount then break end
        local angle = startAngle + i * step

        for _, dist in ipairs(rings) do
            local x = recyclerPos.x + dist * math.cos(angle)
            local z = recyclerPos.z + dist * math.sin(angle)
            local pPos = SetVector(x, GetTerrainHeight(x, z), z)

            if aiCore.IsAreaFlat(pPos, 12, 8, 0.96, 0.7) and self:CheckBuildingSpacing(powerOdf, pPos, 60) then
                -- Found spot for power: it only counts once the planner actually accepted it.
                local pMat = BuildDirectionalMatrix(pPos, Normalize(pPos - recyclerPos))
                -- Interleaved Priority: One Power then its Towers
                -- Power gets 10, 20, 30... Towers get 11, 12, 21, 22...
                local pPrio = startPriority + ((foundPowers + 1) * 10)
                if self:AddBuilding(powerOdf, pMat, pPrio) then
                    foundPowers = foundPowers + 1

                    -- Find spots for towers nearby
                    local foundTowers = 0
                    for k = 0, 5 do
                        if foundTowers >= towersPerPower then break end
                        local tAngle = angle - 0.5 + k * 0.2

                        local tX = pPos.x + 40.0 * math.cos(tAngle)
                        local tZ = pPos.z + 40.0 * math.sin(tAngle)
                        local tPos = SetVector(tX, GetTerrainHeight(tX, tZ), tZ)

                        if aiCore.IsAreaFlat(tPos, 8, 4, 0.92, 0.5) and self:CheckBuildingSpacing(towerOdf, tPos, 35) then
                            local tMat = BuildDirectionalMatrix(tPos, Normalize(tPos - recyclerPos))
                            if self:AddBuilding(towerOdf, tMat, pPrio + foundTowers + 1) then
                                foundTowers = foundTowers + 1
                            end
                        end
                    end
                    break -- one power per angle
                end
            end
        end
    end
end

----------------------------------------------------------------------------------
-- MAIN INTERFACE
----------------------------------------------------------------------------------

aiCore.ActiveTeams = {}
aiCore.GlobalDepotManagers = {}   -- team -> DepotManager
aiCore.GlobalOffenseManagers = {} -- team -> OffenseRetaliationManager

function aiCore.AddTeam(teamNum, faction)
    local t = aiCore.Team:new(teamNum, faction)
    if DiffUtils and DiffUtils.ApplyAiCoreDifficulty then
        DiffUtils.ApplyAiCoreDifficulty(t, aiCore.IsHumanTeam(teamNum) and "player" or nil, teamNum)
    end
    aiCore.ActiveTeams[teamNum] = t
    -- Native-tactics overrides that were set before this team existed.
    aiCore.ReplayPendingNativeOps(teamNum)
    return t
end

-- Co-op guests (teams 2-4) get a Team object too, so wingman autorepair and the other
-- opt-in support serve their units. aiCore is host-only, so the host services everyone.
-- Human teams never get base/tactics management (see ApplyHumanTeamDefaults).
function aiCore.EnsureHumanTeams()
    local coop = GetCoopLib()
    if not (coop and coop.IsNetworkGame and coop.IsNetworkGame() and coop.ForEachHumanTeam) then return end
    local base = aiCore.ActiveTeams[1]
    coop.ForEachHumanTeam(function(teamNum)
        if teamNum ~= 1 and not aiCore.ActiveTeams[teamNum] and aiCore.IsHumanTeam(teamNum) then
            local team = aiCore.AddTeam(teamNum, base and base.faction or nil)
            if base and base.Config and team.Config then
                team.Config.autoRepairWingmen = base.Config.autoRepairWingmen
            end
            for h in AllCraft() do
                if GetTeamNum(h) == teamNum and not aiCore.IsHumanCraft(h) then
                    aiCore.AddObject(h)
                end
            end
        end
    end)
end

function aiCore.ResetTeam(teamNum, faction, configTemplate)
    local previous = aiCore.ActiveTeams[teamNum]
    local nextFaction = faction or (previous and previous.faction) or 1
    local t = aiCore.Team:new(teamNum, nextFaction)
    local sourceConfig = configTemplate or (previous and previous.Config) or nil

    if sourceConfig then
        t.Config = DeepCopyValue(sourceConfig)
    end

    if previous then
        t.strategy = previous.strategy
        t.baseStrategy = previous.baseStrategy
        t.strategyLocked = previous.strategyLocked
        t.combatOnly = previous.combatOnly
    end

    if producer then producer.ClearTeam(teamNum) end

    aiCore.ActiveTeams[teamNum] = t
    return t
end

function aiCore.SyncPilotPersonTracking()
    for _, h in ipairs(aiCore.GetCachedPilotPersons()) do
        if IsValid(h) and IsAlive(h) and IsPerson(h) and not aiCore.IsHumanCraft(h) and not IsOdf(h, "aspiloh") then
            local teamNum = GetTeamNum(h)
            local team = aiCore.ActiveTeams[teamNum]
            if team and not aiCore.IsTracked(h, teamNum) and
                not (team.specialTrackedSet and team.specialTrackedSet[h]) then
                if utility.IsPilotPerson(h) then
                    team:AddObject(h)
                    if aiCore.Debug then
                        print("aiCore: late-registered pilot/person " .. tostring(GetOdf(h)) .. " for team " .. tostring(teamNum))
                    end
                end
            end
        end
    end
end

-- Run one update step under pcall. A runtime error in one manager/team must not stop every
-- other team or the global managers; each distinct message is logged once.
aiCore.UpdateErrors = aiCore.UpdateErrors or {}
-- Drop per-unit combat-helper state (stuck detection) of handles that no longer exist. The
-- attack-close and range-gate tables live on their team/weapon manager and prune themselves.
function aiCore.PruneCombatState()
    for _, state in ipairs({ aiCore.UnstickState, aiCore.CommandState, aiCore.CountermeasureState,
                             aiCore.DecoyState }) do
        for h in pairs(state) do
            if not IsValid(h) then state[h] = nil end
        end
    end
    for _, team in pairs(aiCore.ActiveTeams or aiCore.EmptyList) do
        for _, state in ipairs({ team.producerDeployState or aiCore.EmptyList,
                                 team.scrapClaims or aiCore.EmptyList }) do
            for h in pairs(state) do
                if not IsValid(h) then state[h] = nil end
            end
        end
    end
    if aiNative and aiNative.PruneInvalid then aiNative.PruneInvalid() end
end

function aiCore.SafeStep(label, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        local key = tostring(label) .. ": " .. tostring(err)
        if not aiCore.UpdateErrors[key] then
            aiCore.UpdateErrors[key] = true
            print("aiCore: error in " .. key)
        end
    end
    return ok
end

local TEAM_UPDATE_LABELS = {}
local GLOBAL_DEPOT_LABELS = {}
local GLOBAL_OFFENSE_LABELS = {}
for t = 0, 15 do
    TEAM_UPDATE_LABELS[t] = "Team " .. tostring(t) .. " Update"
    GLOBAL_DEPOT_LABELS[t] = "GlobalDepot " .. tostring(t)
    GLOBAL_OFFENSE_LABELS[t] = "GlobalOffense " .. tostring(t)
end

-- A weapon the team ordered from its Armory earlier and nobody has picked up yet.
function aiCore.Team:LeftoverWeapon(odf, tank)
    local item = self.weaponItems and self.weaponItems[odf]
    if item and IsValid(item) and GetDistance(tank, item) < 800.0 then return item end
    return nil
end

-- The Armory throws an item to where the tank stood when it was ordered. Driving at one still in the
-- air sends the tank away from that spot: true once the item lies still. `store` keeps the last look.
function aiCore.ItemLanded(store, item)
    local p, last = GetPosition(item), store.itemPos
    store.itemPos = p
    return last ~= nil and FlatDistance(p, last) < 3.0
end

function aiCore.Team:OrderWeapon(armory, odf, tank)
    self.weaponItems = self.weaponItems or {}
    self.weaponItems[odf] = self.weaponItems[odf] or false
    BuildAt(armory, odf, tank, 1)
end

function aiCore.UpdateAsViewer(team)
    if team.Look then team:Look() end
    aiCore.AsViewer(team, team.Update, team)
end

function aiCore.Update()
    local Step = aiCore.SafeStep
    if aiCore._postLoadPending then
        aiCore._postLoadPending = false
        Step("FinishPostLoad", aiCore.FinishPostLoad)
    end
    if not aiCore._ordnanceHooksInstalled then
        Step("SetupOrdnanceHooks", aiCore.SetupOrdnanceHooks)
    end
    Step("SyncNativeTactics", aiCore.SyncNativeTactics)

    -- The EXU callback multiplexer is registered once (RegisterExuCallback / SetupOrdnanceHooks);
    -- later modules chain onto it, so it is not re-armed on a timer any more.
    local now = GetTime()
    if now >= (aiCore._humanTeamCheckTimer or 0.0) then
        aiCore._humanTeamCheckTimer = now + 2.0
        Step("EnsureHumanTeams", aiCore.EnsureHumanTeams)
    end

    if next(aiCore.PendingAdds) ~= nil or next(aiCore.LockedUnits) ~= nil then Step("ProcessPendingAdds", aiCore.ProcessPendingAdds) end
    Step("RefreshObjectCache", aiCore.RefreshObjectCache, false)
    if next(aiCore.TrackedOrdnanceThreats) ~= nil then
        Step("UpdateTrackedOrdnanceThreats", aiCore.UpdateTrackedOrdnanceThreats)
    end
    if next(aiCore.TrackedMissileAllocations) ~= nil then
        Step("UpdateTrackedMissileAllocations", aiCore.UpdateTrackedMissileAllocations)
    end
    Step("UpdatePlayerRushAggression", aiCore.UpdatePlayerRushAggression)
    Step("HelpStuckWingmen", aiCore.HelpStuckWingmen)

    if now >= (aiCore._commandStateCleanupTimer or 0.0) then
        aiCore._commandStateCleanupTimer = now + 60.0
        aiCore.PruneCombatState()
    end
    if next(aiCore.EjectedPilots) ~= nil then Step("RegisterEjectedPilots", aiCore.RegisterEjectedPilots) end

    if now >= (aiCore._pilotSyncTimer or 0.0) then
        aiCore._pilotSyncTimer = now + 5.0
        Step("SyncPilotPersonTracking", aiCore.SyncPilotPersonTracking)
    end

    if aiNative then
        if not aiCore._nativeTargetScoringInstalled then
            Step("InstallNativeTargetScoring", aiCore.InstallNativeTargetScoring)
        end
    end

    -- Update AI Teams (each isolated so one failing team keeps the others running)
    for teamNum, team in pairs(aiCore.ActiveTeams) do
        Step(TEAM_UPDATE_LABELS[teamNum] or ("Team " .. tostring(teamNum) .. " Update"), aiCore.UpdateAsViewer, team)
    end

    -- Update global depot/offense managers for non-active teams that actually have tracked objects.
    -- Managers are created on demand in aiCore.AddObject(h).
    for team = 0, 15 do
        if not aiCore.ActiveTeams[team] then
            local depMgr = aiCore.GlobalDepotManagers[team]
            if depMgr and next(depMgr.depots) ~= nil then
                Step(GLOBAL_DEPOT_LABELS[team], depMgr.Update, depMgr)
            end
            local offMgr = aiCore.GlobalOffenseManagers[team]
            if offMgr and next(offMgr.units) ~= nil then
                Step(GLOBAL_OFFENSE_LABELS[team], offMgr.Update, offMgr)
            end
        end
    end

    local exuLib = rawget(_G, "exu")
    if exuLib and exuLib.UpdateCommandReplacements then
        Step("UpdateCommandReplacements", exuLib.UpdateCommandReplacements)
    end
end

-- The engine reports a new unit before it sets the unit's independence: GetIndependence then
-- returns whatever was in memory, and a value <= 0 looks like a script's lock. Look again on the
-- next updates; a unit still locked after PENDING_ADD_SECONDS was locked on purpose, and from then
-- on a look every LOCKED_LOOK_SECONDS is enough to pick it up when the script releases it.
local PENDING_ADD_SECONDS = 1.0
local LOCKED_LOOK_SECONDS = 2.0
aiCore.PendingAdds = aiCore.PendingAdds or {} -- unit -> when it counts as locked on purpose
aiCore.LockedUnits = aiCore.LockedUnits or {} -- unit -> time of the next look

function aiCore.ProcessPendingAdds()
    local now, ready = GetTime(), nil
    local function Released(list, h)
        list[h] = nil
        ready = ready or {}
        ready[#ready + 1] = h
    end
    for h, giveUpAt in pairs(aiCore.PendingAdds) do
        if not IsValid(h) then
            aiCore.PendingAdds[h] = nil
        elseif not IsIndependenceLocked(h) then
            Released(aiCore.PendingAdds, h)
        elseif now >= giveUpAt then
            aiCore.PendingAdds[h] = nil
            aiCore.LockedUnits[h] = now + LOCKED_LOOK_SECONDS
        end
    end
    for h, lookAt in pairs(aiCore.LockedUnits) do
        if now >= lookAt then
            if not IsValid(h) then
                aiCore.LockedUnits[h] = nil
            elseif not IsIndependenceLocked(h) then
                Released(aiCore.LockedUnits, h)
            else
                aiCore.LockedUnits[h] = now + LOCKED_LOOK_SECONDS
            end
        end
    end
    -- Separate pass: AddObject may add entries.
    for _, h in ipairs(ready or aiCore.EmptyList) do aiCore.AddObject(h) end
end

function aiCore.AddObject(h)
    if not IsValid(h) then return end
    if (IsCraft(h) or IsPerson(h)) and IsIndependenceLocked(h) then
        if not aiCore.LockedUnits[h] then
            aiCore.PendingAdds[h] = aiCore.PendingAdds[h] or (GetTime() + PENDING_ADD_SECONDS)
        end
        return
    end
    aiCore.TrackWorldObject(h)

    -- Apply Dynamic Mass to all crafts registered
    if IsCraft(h) then
        aiCore.ApplyDynamicMass(h)
    end

    local teamNum = GetTeamNum(h)

    -- AI Team Logic
    local team = aiCore.ActiveTeams[teamNum]
    if team then
        team:AddObject(h)
        aiCore.ApplyNativeTactics(h, team)
    end

    -- Global/Player Logic (Ensure Team 1 turrets are tracked)
    if not team then
        -- Player/unmanaged teams still get native combat tuning
        -- (DefaultNativeConfig), so friendly wingmen fight smart too.
        aiCore.ApplyNativeTactics(h, nil)
        if not aiCore.GlobalDepotManagers[teamNum] then
            aiCore.GlobalDepotManagers[teamNum] = aiCore.DepotManager.new(teamNum)
        end
        if not aiCore.GlobalOffenseManagers[teamNum] then
            aiCore.GlobalOffenseManagers[teamNum] = aiCore.OffenseRetaliationManager.new(teamNum)
        end

        -- Safely call manager methods
        local depMgr = aiCore.GlobalDepotManagers[teamNum]
        local offMgr = aiCore.GlobalOffenseManagers[teamNum]

        if depMgr and depMgr.AddObject then depMgr:AddObject(h) end
        if offMgr and offMgr.AddObject then offMgr:AddObject(h) end
    end
end

-- Register only the reusable aiSpecial layer for a mission-scripted unit.
-- This deliberately avoids Team:AddObject so production, base planning,
-- squad assignment, and other ownership-sensitive systems cannot retask it.
function aiCore.AddSpecialObject(h)
    if not IsValid(h) or not (IsCraft(h) or IsPerson(h)) then return false end
    if aiCore.IsHumanCraft(h) then return false end

    local teamNum = GetTeamNum(h)
    local team = aiCore.ActiveTeams[teamNum]
    if not team then return false end

    team.specialTrackedSet = team.specialTrackedSet or {}
    if team.specialTrackedSet[h] then return false end
    team.specialTrackedSet[h] = true

    aiCore.TrackWorldObject(h)
    if IsCraft(h) then
        aiCore.ApplyDynamicMass(h)
    end
    aiCore.ApplyNativeTactics(h, team)

    if team.weaponMgr and team.Config.manageSpecialCombat ~= false then
        team.weaponMgr:AddObject(h)
    end
    if team.cloakMgr and team.Config.manageSpecialCombat ~= false then
        team.cloakMgr:AddObject(h)
    end
    if IsPerson(h) and utility.IsPilotPerson(h) and not aiCore.IsHumanCraft(h) then
        UniqueInsert(team.pilots, h)
    end

    return true
end

-- The game reports a pilot that ejects only through CreateObject, never AddObject. A mission's CreateObject passes
-- every object here; on Hard and Very Hard an enemy pilot then gets the pilot behaviour (sniping, stealing an empty
-- craft). It is not ready at that moment (independence 0), so it is registered on one of the next updates; one that
-- stays locked is a script's. register defaults to the combat layer only (AddSpecialObject).
aiCore.EjectedPilots = {}
function aiCore.WatchEjectedPilot(h, teamNum, register)
    if not IsValid(h) or not IsPerson(h) or GetTeamNum(h) ~= teamNum or aiCore.GetDifficultyLevel() < 3 then return end
    aiCore.EjectedPilots[h] = { giveUpAt = GetTime() + 1.0, register = register or aiCore.AddSpecialObject }
end

function aiCore.RegisterEjectedPilots()
    local now, ready = GetTime(), nil
    for h, entry in pairs(aiCore.EjectedPilots) do
        if not IsValid(h) or not IsAlive(h) or now > entry.giveUpAt
            or aiCore.PendingAdds[h] or aiCore.IsTracked(h, GetTeamNum(h)) then
            -- Too late, or AddObject had it too: a pilot the team built is registered in full there.
            aiCore.EjectedPilots[h] = nil
        elseif not IsIndependenceLocked(h) and not aiCore.IsHumanCraft(h) then
            aiCore.EjectedPilots[h] = nil
            ready = ready or {}
            ready[h] = entry.register
        end
    end
    for h, register in pairs(ready or aiCore.EmptyList) do register(h) end
end

-- Combat-only mode: a mission scripts an enemy team's orders, waves and production itself, but wants
-- aiCore's per-unit combat layer (weaponMgr/cloakMgr special combat, pilot behaviour) on its units.
-- EnableCombatOnly creates (or reuses) the team with every strategic manager off; AddCombatObject then
-- registers units through AddSpecialObject only. Never call aiCore.Bootstrap() for such a team.
-- The marking is a field on the Team object, so it survives aiCore.Save/Load.
local COMBAT_ONLY_OFF = { "manageFactories", "manageBase", "manageTacticalOrders", "autoManage", "autoBuild", "enableParatroopers" }

function aiCore.EnableCombatOnly(teamNum, factionKey)
    local team = aiCore.ActiveTeams[teamNum] or aiCore.AddTeam(teamNum, factionKey)
    for _, key in ipairs(COMBAT_ONLY_OFF) do team:SetConfig(key, false) end
    team:SetConfig("manageSpecialCombat", true)
    team.combatOnly = true
    return team
end

function aiCore.IsCombatOnlyTeam(teamNum)
    local team = aiCore.ActiveTeams[teamNum]
    return team ~= nil and team.combatOnly == true
end

-- Host/authority side only: skips remote objects (IsLocal) and human-occupied craft.
function aiCore.AddCombatObject(h)
    if not IsValid(h) or not aiCore.IsCombatOnlyTeam(GetTeamNum(h)) then return false end
    local isLocal = rawget(_G, "IsLocal")
    local coop = GetCoopLib()
    local network = coop and coop.IsNetworkGame and coop.IsNetworkGame()
    -- IsLocal is false for every unit in single player, so only gate it in network games.
    if network and type(isLocal) == "function" and not isLocal(h) then return false end
    if aiCore.IsHumanCraft(h) then return false end
    aiCore.TrackWorldObject(h)
    return aiCore.AddSpecialObject(h)
end

-- Registers every existing object of a combat-only team. Unlike Bootstrap it leaves the cache
-- tracking of other teams alone (no ResetObjectCacheTracking).
function aiCore.BootstrapCombatOnly(teamNum)
    if not aiCore.IsCombatOnlyTeam(teamNum) then return end
    -- Cache every team's objects so target lookups (GetCachedTeamTargets) see the human team.
    for h in AllObjects() do
        if IsValid(h) then aiCore.TrackWorldObject(h) end
    end
    for h in AllObjects() do
        if IsValid(h) and GetTeamNum(h) == teamNum then
            aiCore.AddCombatObject(h)
        end
    end
    aiCore.RefreshObjectCache(true)
end

-- Per-frame tick for missions that use combat-only teams. Runs only the combat layer plus native
-- tactics discovery/target scoring: no human-team registration, rush aggression, pilot tracking, or
-- global managers.
-- Pilot specials (sniping, craft stealing) stay on, so pilot persons can be retasked by them.
function aiCore.UpdateCombatOnly()
    local Step = aiCore.SafeStep
    if aiCore._postLoadPending then
        aiCore._postLoadPending = false
        Step("FinishPostLoad", aiCore.FinishPostLoad)
    end
    if not aiCore._ordnanceHooksInstalled then
        Step("SetupOrdnanceHooks", aiCore.SetupOrdnanceHooks)
    end
    Step("SyncNativeTactics", aiCore.SyncNativeTactics)
    if next(aiCore.PendingAdds) ~= nil or next(aiCore.LockedUnits) ~= nil then Step("ProcessPendingAdds", aiCore.ProcessPendingAdds) end
    Step("RefreshObjectCache", aiCore.RefreshObjectCache, false)
    Step("HelpStuckWingmen", aiCore.HelpStuckWingmen)
    if next(aiCore.TrackedOrdnanceThreats) ~= nil then
        Step("UpdateTrackedOrdnanceThreats", aiCore.UpdateTrackedOrdnanceThreats)
    end
    if next(aiCore.TrackedMissileAllocations) ~= nil then
        Step("UpdateTrackedMissileAllocations", aiCore.UpdateTrackedMissileAllocations)
    end

    local now = GetTime()
    if now >= (aiCore._commandStateCleanupTimer or 0.0) then
        aiCore._commandStateCleanupTimer = now + 60.0
        aiCore.PruneCombatState()
    end
    if next(aiCore.EjectedPilots) ~= nil then Step("RegisterEjectedPilots", aiCore.RegisterEjectedPilots) end

    if aiNative and not aiCore._nativeTargetScoringInstalled then
        Step("InstallNativeTargetScoring", aiCore.InstallNativeTargetScoring)
    end

    for teamNum, team in pairs(aiCore.ActiveTeams) do
        if team.combatOnly == true then
            Step(TEAM_UPDATE_LABELS[teamNum] or ("Team " .. tostring(teamNum) .. " Update"), aiCore.UpdateAsViewer, team)
        end
    end

    local exuLib = rawget(_G, "exu")
    if exuLib and exuLib.UpdateCommandReplacements then
        Step("UpdateCommandReplacements", exuLib.UpdateCommandReplacements)
    end
end

function aiCore.DeleteObject(h)
    aiCore.UntrackWorldObject(h)
    for _, team in pairs(aiCore.ActiveTeams or aiCore.EmptyList) do
        if team.naturalProducerObjects then
            team.naturalProducerObjects[h] = nil
        end
        -- Pods/depots/wingmen otherwise stay keyed in the wingman manager forever.
        if team.wingmanMgr and team.wingmanMgr.RemoveObject then
            team.wingmanMgr:RemoveObject(h)
        end
        if team.attackCloseState then team.attackCloseState[h] = nil end
        if team.weaponMgr and team.weaponMgr.rangeGateState then team.weaponMgr.rangeGateState[h] = nil end
    end
    aiCore.UnstickState[h] = nil
    aiCore.DecoyState[h] = nil
    if aiNative then
        aiNative.ClearUnit(h)
    end
end

----------------------------------------------------------------------------------
-- GLOBAL API WRAPPERS
----------------------------------------------------------------------------------

aiCore.AiCommand = AiCommand
return aiCore
