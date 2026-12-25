-- Local material presentation. Event callbacks copy a bounded queue; Update
-- owns renderer work. Shared rain uniforms, owned per-object clones for damage,
-- power, heat and two impact marks. No gameplay/AI/network writes.
local exu = require("exu")
local S = { Enabled = true, Wetness = 0, Clock = 0, MaxEvents = 64,
    MaxRecords = 4096, MaxActive = 64, MaxHeated = 8, PollBudget = 4, MaterialBudget = 16,
    records = {}, order = {}, cursor = 1, materials = {}, materialOrder = {}, materialCursor = 1,
    hits = {}, shots = {}, active = {}, activeSet = {}, activeCursor = 1,
    clones = {}, nextId = 0, timer = 0, bindCursor = 1, started = false, gen = 0,
    -- source material -> {clone name = true} for bound normal clones (see S.LiveClones)
    live = {},
    -- Cockpit glass damage (CRWetGlass) and electrical brownout.
    CrackStages = { { enter = 0.50, leave = 0.55, level = 0.35 }, { enter = 0.25, leave = 0.30, level = 0.80 } },
    BrownoutDrop = 0.05, BrownoutHold = 0.12, BrownoutCooldown = 0.4, MaxCrackSpots = 32,
    crackSpots = {}, crackSpotCount = 0, crackLevel = 0, glassOn = false, bloodOn = false,
    SweepWet = 0, MaxWetStep = 0.03, MaxMaterialBudget = 64, CloneWetBudget = 32,
    sweepLeft = 0, cloneLeft = 0, wetCursor = 1, sweepMoving = false,
    flashCache = {}, flashCacheCount = 0, MaxFlashCache = 1024,
    -- Muzzle heat: each shot adds HeatPerShot. Heat cools in proportion to
    -- itself (HeatCool per second) plus a small HeatFloor, so steady fire
    -- settles at a warm level instead of draining: ~0.27 at 1 shot/s,
    -- ~0.47 at 1.5, full from about 3 shots/s. A lone shot fades away.
    -- Heavy rounds add more per shot: ordnance damage over HeatRefDamage (the
    -- AT-Stabber's 80), clamped to HeatScaleMin..HeatScaleMax, so the slow
    -- 230-damage SP-Stabber heats like the AT-Stabber instead of half as much.
    -- Lighter rounds keep the base heat. Zero-damage ordnance (poppers,
    -- dummies) adds none. No ordnance data (charge guns, dispensers): 1x.
    HeatPerShot = 0.06, HeatMax = 1.0, HeatCool = 0.15, HeatFloor = 0.02, HeatRadius = 0.6,
    HeatRefDamage = 80, HeatScaleMin = 1, HeatScaleMax = 3,
    -- Player muzzle light: each of the local player's own shots flashes one
    -- reused EXU point light just ahead of the muzzle, in cockpit and chase
    -- view (BZ2's plasma cannon pairs its flash with a draw_light, radius
    -- 75 -> 35 over 0.25 s). Our flash mesh is drawn in F1 but sits under the
    -- round's own glow for 2-3 frames; lit cockpit and ground read through
    -- that. Range grows with the heat damage scale; zero-damage rounds skip.
    MuzzleLightName = "cr_player_muzzle_light", MuzzleLightLife = 0.12,
    MuzzleLightRange = 30, MuzzleLightRangePerScale = 15, MuzzleLightAhead = 1.5,
    MuzzleLightColour = { r = 3.0, g = 2.1, b = 1.1 }, MuzzleLightRetry = 5,
    mlightMade = false, mlightOn = false, mlightAt = 0, mlightRetryAt = 0,
    -- The glow wraps the barrel within BarrelRadius, from the flash point back
    -- toward the mount for at most BarrelLength, fading out along the way.
    BarrelRadius = 0.35, BarrelLength = 0.8,
    -- Snow on upward faces by world (CRWorldArt name): cover, linear albedo,
    -- blue tint, ice depth in metres (terrain parallax ice under the snow
    -- line, 0 = off) -- the surfaceSnow uniform. The world's terrain
    -- atlas material takes it too. Cockpit materials never do. Every world's
    -- terrain atlas also takes the swept rain wetness (darkening, puddles in
    -- the shape-mask hollows, ripples), snow world or not.
    -- terrain = cover on the terrain atlas only: full cover there washes every
    -- painted tile to one white, so the ground keeps patches over its own art.
    SnowWorlds = { europa = { 0.4, 0.88, 0.35, 1.0, terrain = 0.15 } }, snow = nil,
    -- Dust by world: linear r, g, b and amount -- the surfaceDust uniform.
    -- Static dust only fills occluded corners and creases (where a material
    -- has an ACT map); rain washes it off. On terrain it only fills the
    -- hollows of the map's baked shape mask (CRTerrainShape), which also
    -- drifts snow into hollows and off ridges and holds rain puddles.
    -- Dust on up-facing surfaces is dynamic and per object (the opt-in
    -- DynamicDust setting, surfaceDustCoat.x): units still near the player
    -- (the DustCount nearest within DustRange, fading out over the last
    -- DustRange-DustFade metres) gain coat over DustGrow seconds standing
    -- under DustStill m/s, and lose it fast (1 s time constant) when they
    -- move. Chosen by a re-scan every DustScan seconds; written values are
    -- quantised to 1/32.
    DustWorlds = { mars = { 0.45, 0.17, 0.07, 0.5 } }, dust = nil,
    DynamicDust = true, DustRange = 150, DustFade = 120, DustCount = 16, DustGrow = 60,
    DustStill = 0.5, DustScan = 0.5, dustTimer = 0, dustLive = false, dustScanId = 0,
    dustNear = {}, dustDists = {},
    -- Thruster wash on shaped snow/dust terrain: craft hovering within
    -- WashHeight (full, none) metres of the ground and WashRange of the camera
    -- blow a WashRadius circle clear (surfaceWash0..N: x, z, radius, strength).
    -- The player also leaves trail marks every WashTrailStep metres that fade
    -- over WashTrailFade seconds, no more often than one per WashTrailFade /
    -- WashSlots seconds so a fast craft's trail fades out instead of popping
    -- off the slot cap. WashScan records are checked per update.
    WashSlots = 6, WashRadius = 8, WashHeight = { 4, 12 }, WashRange = 250, WashScan = 32,
    WashTrailStep = 5, WashTrailFade = 4, washers = {}, washCursor = 1, washTrail = {}, washOut = {}, washClock = 0, washMarkAt = -1e9 }

local function call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
end
local function finite(x) return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge end
local function clamp(x, lo, hi) return math.max(lo, math.min(hi, finite(x) and x or lo)) end
local function valid(h) return h ~= nil and call(IsValid, h) == true end
local function vector(x, y, z) return SetVector(x, y, z) end
local function point(t)
    if t == nil then return nil end
    local x, y, z = t.posit_x or t.x, t.posit_y or t.y, t.posit_z or t.z
    if finite(x) and finite(y) and finite(z) then return { x = x, y = y, z = z } end
end
local function axis(m, name)
    if m == nil then return nil end
    local ok, x, y, z = pcall(function() return m[name .. "_x"], m[name .. "_y"], m[name .. "_z"] end)
    if ok and finite(x) and finite(y) and finite(z) then return { x = x, y = y, z = z } end
end
local function dot(a, b) return a.x*b.x + a.y*b.y + a.z*b.z end
local function cross(a, b) return { x = a.y*b.z - a.z*b.y, y = a.z*b.x - a.x*b.z, z = a.x*b.y - a.y*b.x } end
local function unit(a)
    local length = math.sqrt(dot(a, a))
    if finite(length) and length > 0.0001 then return { x = a.x/length, y = a.y/length, z = a.z/length } end
end
local function hullBasis(h)
    local m = call(GetTransform, h)
    local right, up, front = axis(m, "right"), axis(m, "up"), axis(m, "front")
    if right and up and front then return right, up, front end
end

-- The visible muzzle flash sits at the native mount plus a flash offset: the
-- craft's flashOffset<N> for that slot, else the weapon's own flashOffset. Heat
-- reads the same keys (never writes them) so the glow lands where the flash
-- does, not inside the barrel root. "right up forward" metres, each -20..20;
-- anything else is ignored, exactly like the native parser.
local function parseOffset(value)
    if type(value) ~= "string" then return nil end
    local numbers = {}
    for word in string.gmatch(string.gsub(value, '"', " "), "%S+") do
        local n = tonumber(word)
        if not finite(n) or math.abs(n) > 20 or #numbers >= 3 then return nil end
        numbers[#numbers + 1] = n
    end
    if #numbers == 3 then return { x = numbers[1], y = numbers[2], z = numbers[3] } end
end
local function cachedOffset(key, file, section, label)
    local value = S.flashCache[key]
    if value == nil then
        local odf = call(OpenODF, file)
        value = odf ~= nil and parseOffset((call(GetODFString, odf, section, label, ""))) or false
        if S.flashCacheCount < S.MaxFlashCache then
            S.flashCache[key] = value; S.flashCacheCount = S.flashCacheCount + 1
        end
    end
    return value or nil
end
local function baseCraftOdf(craft)
    local key = "b:" .. string.lower(craft)
    local value = S.flashCache[key]
    if value == nil then
        local odf = call(OpenODF, craft)
        local base = odf ~= nil and call(GetODFString, odf, "GameObjectClass", "baseName", "") or ""
        value = (type(base) == "string" and base ~= "" and string.lower(base) ~= string.lower(craft)) and base or false
        if S.flashCacheCount < S.MaxFlashCache then
            S.flashCache[key] = value; S.flashCacheCount = S.flashCacheCount + 1
        end
    end
    return value or nil
end
local function cockpitFlashOffset(h, slot)
    local craft = call(GetOdf, h)
    if type(craft) == "string" and craft ~= "" then
        local label = "cockpitFlashOffset" .. (slot + 1)
        local offset = cachedOffset("k:" .. string.lower(craft) .. ":" .. slot, craft, "CraftClass", label)
        if offset then return offset end
        local base = baseCraftOdf(craft)
        if base then
            offset = cachedOffset("k:" .. string.lower(base) .. ":" .. slot, base, "CraftClass", label)
            if offset then return offset end
        end
    end
end
local function flashOffset(h, slot)
    local craft = call(GetOdf, h)
    if type(craft) == "string" and craft ~= "" then
        local offset = cachedOffset("c:" .. string.lower(craft) .. ":" .. slot, craft, "CraftClass", "flashOffset" .. (slot + 1))
        if offset then return offset end
    end
    local weapon = call(GetWeaponClass, h, slot)
    if type(weapon) == "string" and weapon ~= "" then
        return cachedOffset("w:" .. string.lower(weapon), weapon, "WeaponClass", "flashOffset")
    end
end
-- The offset is in the weapon frame. The shot direction gives that frame for
-- turrets and pitched barrels too; it is stored in hull axes so the anchor
-- stays on the barrel while the craft moves. No shot direction: hull axes.
local function hullOffset(h, offset, shotFront)
    local right, up, front = hullBasis(h)
    if not right then return nil end
    local f = shotFront and unit(shotFront)
    local r = f and unit(cross(up, f))
    if not r then return { x = offset.x, y = offset.y, z = offset.z } end
    local u = cross(f, r)
    local d = { x = r.x*offset.x + u.x*offset.y + f.x*offset.z,
                y = r.y*offset.x + u.y*offset.y + f.y*offset.z,
                z = r.z*offset.x + u.z*offset.y + f.z*offset.z }
    return { x = dot(d, right), y = dot(d, up), z = dot(d, front) }
end

local function target(r) return r.cockpit and {kind = "cockpit", handle = r.handle} or r.handle end
local function own(name) return type(name) == "string" and string.sub(name, 1, 12) == "exu_surface_" end
local function ready()
    for _, name in ipairs({"GetSubEntityCount", "GetSubEntityMaterial", "SetSubEntityMaterial", "CloneSurfaceMaterial",
        "ReleaseSurfaceMaterial", "SetSurfaceMaterial", "SetMaterialShaderVector", "EntityLocalPoint"}) do
        if type(exu[name]) ~= "function" then return false end
    end
    return true
end

-- Reactive surfaces are an Enhanced feature. DX9 and DX11 Stock/Retro keep
-- their stock materials; the profile is re-read each tick so a live switch
-- releases or rebuilds the owned clones.
local function enhanced()
    local profile = call(exu.GetEffectiveRenderProfile)
    return type(profile) == "string" and string.lower(profile) == "enhanced"
end

local function wetMaterial(name, cockpit)
    if type(name) ~= "string" or name == "" or own(name) or S.materials[name] or #S.materialOrder >= 4096 then return end
    S.materials[name] = {cockpit = cockpit}; S.materialOrder[#S.materialOrder + 1] = name
end

-- Detected once per scene from the TRN's terrain atlas; false = no snow.
local function sceneSnow()
    if S.snow ~= nil then return S.snow end
    local file = call(GetMapTRNFilename)
    local trn = type(file) == "string" and file ~= "" and call(OpenODF, file) or nil
    local ok, art = pcall(require, "CRWorldArt")
    local world = trn and ok and type(art) == "table" and call(art.Detect, trn) or nil
    S.snow = S.SnowWorlds[world] or false
    S.dust = S.DustWorlds[world] or false
    do
        -- The terrain atlas is always registered: it takes the swept rain
        -- wetness (surfaceState.x) in every world, and its baked shape mask
        -- when the map has one. Snow and dust writes stay gated on their worlds.
        local atlas = trn and call(GetODFString, trn, "Atlases", "MaterialName", "") or ""
        if type(atlas) == "string" and atlas ~= "" then
            atlas = string.upper(atlas)
            wetMaterial(atlas)
            local state = S.materials[atlas]
            if state then
                state.terrain = true
                S.cameraMaterial = atlas
                -- The shape table is keyed by map; its atlas must match.
                local okShape, shapes = pcall(require, "CRTerrainShape")
                local map = string.lower(string.match(file, "([^/\\]+)%.[Tt][Rr][Nn]$") or "")
                local shape = okShape and type(shapes) == "table" and shapes[map]
                if type(shape) == "table" and shape[1] == atlas then state.shape = shape end
            end
        end
    end
    return S.snow
end

local function writeSnow(name, snow)
    return call(exu.SetMaterialShaderVector, name, "surfaceSnow", snow[1], snow[2], snow[3], snow[4], -1, -1, "Autodetect")
end
local NoSnow = {0, 0, 0, 0}
local function sceneDust() sceneSnow(); return S.dust end
local NoShape = {"", 0, 0, 0, 0}
local function writeShape(name, shape)
    return call(exu.SetMaterialShaderVector, name, "surfaceTerrain", shape[2], shape[3], shape[4], shape[5], -1, -1, "Autodetect")
end
local function writeDust(name, dust)
    return call(exu.SetMaterialShaderVector, name, "surfaceDust", dust[1], dust[2], dust[3], dust[4], -1, -1, "Autodetect")
end
-- The terrain shader's world position is camera-relative, so the shaped
-- terrain material also takes the camera's world position every update.
local function cameraPosition()
    local m = call(exu.GetCameraTransformMatrix)
    if type(m) ~= "table" and type(m) ~= "userdata" then return nil end
    local ok, x, y, z = pcall(function()
        if m.posit_x ~= nil then return m.posit_x, m.posit_y, m.posit_z end
        local p = m.posit or m.position
        if p ~= nil then return p.x, p.y, p.z end
    end)
    if ok and finite(x) and finite(y) and finite(z) then return x, y, z end
end
local function followCamera()
    -- Shaped terrain, else the plain atlas: rain puddles and ripples need a
    -- world (not camera-relative) position on every map.
    local name = S.shapeMaterial or S.cameraMaterial
    if not name then return end
    local x, y, z = cameraPosition()
    if not x then return end
    local at = S.cameraAt
    if at and math.abs(x-at[1]) + math.abs(y-at[2]) + math.abs(z-at[3]) < 0.02 then return end
    local changed = call(exu.SetMaterialShaderVector, name, "surfaceCamera", x, y, z, 0, -1, -1, "Autodetect")
    if finite(changed) and changed > 0 then S.cameraAt = {x, y, z} end
end

-- Wash strength for a craft: 1 hovering low, 0 at WashHeight[2] and above.
local function washOf(h)
    local v = call(GetPosition, h)
    local p = point(v)
    if not p then return nil end
    local ground = call(GetTerrainHeightAndNormal, v)
    if not finite(ground) then return nil end
    local lo, hi = S.WashHeight[1], S.WashHeight[2]
    local t = clamp((hi - (p.y - ground)) / (hi - lo), 0, 1)
    return p, t * t * (3 - 2 * t)
end
local function writeWash(slot, w)
    local last = S.washOut[slot]
    if last and math.abs(last[1]-w[1]) + math.abs(last[2]-w[2]) + math.abs(last[4]-w[4]) < 0.05 and last[3] == w[3] then return end
    local changed = call(exu.SetMaterialShaderVector, S.shapeMaterial, "surfaceWash" .. (slot-1), w[1], w[2], w[3], w[4], -1, -1, "Autodetect")
    if finite(changed) and changed > 0 then S.washOut[slot] = w end
end
local NoWash = {0, 0, 0, 0}
local function clearWash()
    if S.shapeMaterial then
        for slot = 1, S.WashSlots do
            if S.washOut[slot] and S.washOut[slot][4] > 0 then S.washOut[slot] = nil; writeWash(slot, NoWash) end
        end
    end
    S.washers, S.washCursor, S.washTrail, S.washOut, S.washMarkAt = {}, 1, {}, {}, -1e9
end
local function wash(dt)
    if not S.shapeMaterial or not S.cameraAt or not (S.snow or S.dust) then return end
    -- Keep a list of the registered craft that can hover, a few per update.
    for _ = 1, math.min(S.WashScan, #S.order) do
        if S.washCursor > #S.order then S.washCursor = 1 end
        local h = S.order[S.washCursor]; S.washCursor = S.washCursor + 1
        if S.washers[h] == nil and valid(h) then
            local class = call(GetClassLabel, h)
            S.washers[h] = call(IsCraft, h) == true and class ~= "person" and class ~= "walker"
        end
    end
    local cx, cz, range = S.cameraAt[1], S.cameraAt[3], S.WashRange * S.WashRange
    local spots, player = {}, call(GetPlayerHandle)
    S.washClock = S.washClock + dt
    for h, craft in pairs(S.washers) do
        if not S.records[h] or not valid(h) then S.washers[h] = nil
        elseif craft then
            local p, s = washOf(h)
            local d = p and (p.x-cx)*(p.x-cx) + (p.z-cz)*(p.z-cz)
            if p and s > 0.02 and d < range then
                spots[#spots+1] = {p.x, p.z, S.WashRadius, s, d}
                local last = S.washTrail[#S.washTrail]
                if h == player and S.washClock - S.washMarkAt >= S.WashTrailFade / S.WashSlots and
                    (not last or math.abs(last[1]-p.x) + math.abs(last[2]-p.z) > S.WashTrailStep) then
                    S.washTrail[#S.washTrail+1] = {p.x, p.z, S.WashRadius*0.8, s}
                    S.washMarkAt = S.washClock
                    if #S.washTrail > S.WashSlots then table.remove(S.washTrail, 1) end
                end
            end
        end
    end
    table.sort(spots, function(a, b) return a[5] < b[5] end)
    -- The trail fills the slots the craft leave free, newest first.
    for i = #S.washTrail, 1, -1 do
        local m = S.washTrail[i]
        m[4] = m[4] - dt / S.WashTrailFade
        if m[4] <= 0 then table.remove(S.washTrail, i) else spots[#spots+1] = m end
    end
    for slot = 1, S.WashSlots do
        local w = spots[slot]
        if w then writeWash(slot, {w[1], w[2], w[3], clamp(w[4], 0, 1)})
        elseif S.washOut[slot] and S.washOut[slot][4] > 0 then writeWash(slot, NoWash) end
    end
end

local function write(slot, name, a, b, c, d)
    local old = slot.values[name]
    if old and math.abs(old[1]-a) < 0.001 and math.abs(old[2]-b) < 0.001 and
        math.abs(old[3]-c) < 0.001 and math.abs(old[4]-d) < 0.001 then return end
    local changed = call(exu.SetMaterialShaderVector, slot.assigned, name, a, b, c, d)
    if finite(changed) and changed > 0 then slot.values[name] = {a,b,c,d} end
end

-- Dynamic dust coat; zero is not written to a slot that never had one.
local function writeCoat(slot, r)
    local v = r.dustOut or 0
    if v == 0 and not slot.values.surfaceDustCoat then return end
    write(slot, "surfaceDustCoat", v, 0, 0, 0)
end

-- Scorch is a second pass on the cockpit's own UV-mapped geometry, not a
-- screen-space layer. Keep the alpha smooth between half and 10% hull, then
-- quantize it so we only touch the cloned material when the visible step moves.
local function writeCockpitChar(slot, damage)
    local t = clamp((damage - 0.50) / 0.40, 0, 1)
    t = t * t * (3 - 2 * t)
    local step = math.floor((t * 0.78) * 32 + 0.5)
    if slot.charredStep == step or slot.charredStep == -1 then return end
    if step == 0 and slot.charredStep == nil then slot.charredStep = 0; return end
    local result = call(exu.SetMaterialPassColors, slot.assigned,
        { diffuse = { 1, 1, 1, step / 32 } }, -1, 1)
    if result == true then slot.charredStep = step
    else slot.charredStep = -1 end
end

local function sparkHash(beat, seed, salt)
    local n = (beat * 73 + seed * 193 + salt * 389) % 1000033
    n = (n * 37 + seed * 17 + salt * 31) % 1000033
    return n / 1000033
end

local function setCockpitSpark(slot, value)
    local changed = call(exu.SetMaterialShaderVector, slot.assigned, "surfaceSpark",
        value[1], value[2], value[3], value[4])
    if finite(changed) and changed > 0 then
        slot.values.surfaceSpark = value
        slot.sparkFailures = 0
    else
        slot.sparkFailures = (slot.sparkFailures or 0) + 1
        if slot.sparkFailures >= 3 then slot.sparkUnsupported = true
        else slot.sparkRetry = S.Clock + 0.5 end
    end
end

local function writeCockpitSpark(slot, r)
    if slot.sparkUnsupported or S.Clock < (slot.sparkRetry or 0) then return end
    local damage = r.damage or 0
    local intensity = clamp((damage - 0.56) / 0.34, 0, 1)
    intensity = intensity * intensity * (3 - 2 * intensity)
    local old = slot.values.surfaceSpark
    if intensity <= 0 then
        if old == nil then slot.values.surfaceSpark = { 0, 0, 0, 0 }; return end
        if old[1] <= 0.001 then return end
        setCockpitSpark(slot, { 0, 0, 0, 0 })
        return
    end

    local beatPosition = S.Clock * 2.4
    local beat = math.floor(beatPosition)
    local phase = beatPosition - beat
    local seed = (r.id * 37 + slot.index * 101) % 1000033
    local event = sparkHash(beat, seed, 1) < intensity * 0.32
    local start = sparkHash(beat, seed, 4) * 0.65
    local elapsed = phase - start
    local pulse = event and elapsed > 0 and elapsed < 0.22 and math.sin(math.pi * elapsed / 0.22) or 0
    local value = { intensity * pulse, math.floor(sparkHash(beat, seed, 2) * 12),
        math.floor(sparkHash(beat, seed, 3) * 8), sparkHash(beat, seed, 5) }
    if old and math.abs(old[1]-value[1]) < 0.01 and old[2] == value[2] and
        old[3] == value[3] and math.abs(old[4]-value[4]) < 0.001 then return end
    setCockpitSpark(slot, value)
end

local function release(r)
    for _, slot in ipairs(r.slots or {}) do
        -- Another owner (team colour, model replacement, etc.) wins. Never
        -- restore a stale source over its assignment.
        if valid(r.handle) and call(exu.GetSubEntityMaterial, target(r), slot.index) == slot.assigned then
            call(exu.SetSubEntityMaterial, target(r), slot.index, slot.source)
        end
        for _, name in ipairs({slot.normal, slot.off}) do
            if name then call(exu.ReleaseSurfaceMaterial, name); S.clones[name] = nil end
        end
        local set = S.live[slot.source]
        if set then
            set[slot.normal] = nil
            if next(set) == nil then S.live[slot.source] = nil end
        end
    end
    r.slots, r.count, r.bindIndex = {}, nil, 0
end

-- soft (dust): never evicts a tower, a record with impact marks or one the
-- current dust scan selected, on top of the heated records nothing evicts.
local function activate(r, soft)
    if S.activeSet[r] then return end
    if #S.active >= S.MaxActive then
        local oldest
        for i, old in ipairs(S.active) do
            if not next(old.heat) and not (soft and (old.tower or #old.marks > 0 or old.dustId == S.dustScanId))
                and (not oldest or (old.touched or 0) < (S.active[oldest].touched or 0)) then oldest = i end
        end
        if not oldest then return end
        local old = table.remove(S.active, oldest)
        release(old); old.marks = {}; old.needs = false; S.activeSet[old] = nil
    end
    S.activeSet[r] = true; S.active[#S.active + 1] = r
    r.needs = true
    r.touched = S.Clock
end

local function dustSpeed(h)
    local v = call(GetVelocity, h)
    if v == nil then return 0 end
    -- The game's vectors are userdata, not tables.
    local ok, x, y, z = pcall(function() return v.x or 0, v.y or 0, v.z or 0 end)
    if not ok then return 0 end
    return math.sqrt(x*x + y*y + z*z)
end

local function setCoat(r, v)
    if (r.dustOut or 0) ~= v then
        r.dustOut = v
        for _, slot in ipairs(r.slots) do writeCoat(slot, r) end
    end
    r.dustOn = v > 0
end

-- Every DustScan seconds: pick the DustCount nearest records within DustRange
-- of the player, advance their coat, activate them for clones and fade the
-- rest to 0. With the setting off or no dust world every written coat drops
-- to 0 at once, and the scan stops when nothing is left.
local function dustScan(dt)
    local world = S.DynamicDust and sceneDust()
    if not world and not S.dustLive then return end
    S.dustScanId = S.dustScanId + 1
    local id, near, dists, n = S.dustScanId, S.dustNear, S.dustDists, 0
    local player = world and call(GetPlayerHandle)
    if player and valid(player) then
        for _, h in ipairs(S.order) do
            local r = S.records[h]
            if r and not r.cockpit and not r.dead then
                local d = call(GetDistance, h, player)
                if finite(d) and d <= S.DustRange and (n < S.DustCount or d < dists[n]) then
                    local i = n < S.DustCount and n + 1 or n
                    while i > 1 and dists[i-1] > d do near[i] = near[i-1]; dists[i] = dists[i-1]; i = i - 1 end
                    near[i] = r; dists[i] = d
                    if n < S.DustCount then n = n + 1 end
                end
            end
        end
    end
    for i = 1, n do near[i].dustId = id end
    local live = false
    for i = 1, n do
        local r, d = near[i], dists[i]
        near[i] = nil
        local still = dustSpeed(r.handle) < S.DustStill
        if still then r.coat = math.min(1, (r.coat or 0) + dt / S.DustGrow)
        else
            r.coat = (r.coat or 0) * math.exp(-dt)
            if r.coat < 0.01 then r.coat = 0 end
        end
        local edge = d <= S.DustFade and 1 or clamp((S.DustRange - d) / (S.DustRange - S.DustFade), 0, 1)
        local v = math.floor(r.coat * edge * 32 + 0.5) / 32
        setCoat(r, v)
        -- Keep a clone only while it shows a coat or is growing one.
        r.dustOn = v > 0 or still
        if r.dustOn then live = true; activate(r, true) end
    end
    if S.dustLive then
        for _, h in ipairs(S.order) do
            local r = S.records[h]
            if r and r.dustId ~= id and ((r.dustOut or 0) > 0 or r.dustOn) then
                r.coat = 0
                local v = 0
                if world then v = math.floor((r.dustOut or 0) * math.exp(-dt) * 32) / 32 end
                setCoat(r, v)
                if v > 0 then live = true end
            end
        end
    end
    S.dustLive = live
end

function S.Register(h)
    if not S.Enabled or not ready() or h == nil or S.records[h] then return end
    if #S.order >= S.MaxRecords then return end
    S.nextId = S.nextId + 1
    local r = {handle = h, id = S.nextId, slots = {}, bindIndex = 0, heat = {}, marks = {}, damage = 0}
    S.records[h] = r; S.order[#S.order + 1] = h
end

function S.Unregister(h)
    local r = S.records[h]
    if r then release(r); r.dead = true; S.activeSet[r] = nil end
    S.records[h] = nil
    if S.cockpit and S.cockpit.handle == h then release(S.cockpit); S.cockpit = nil end
end

local function discover(r)
    if S.Clock < (r.discoverAt or 0) then return end
    local count = call(exu.GetSubEntityCount, target(r))
    if not finite(count) or count < 1 or count > 64 then r.discoverAt = S.Clock + 1; return end
    local index = r.discover or 0
    if index >= count then index = 0 end
    for _ = 1, math.min(2, count-index) do
        wetMaterial(call(exu.GetSubEntityMaterial, target(r), index))
        index = index + 1
    end
    r.discover = index
    if index >= count then r.discoverAt = S.Clock + 2 end
    if r.tower == nil then
        local label = not r.cockpit and call(GetClassLabel, r.handle)
        r.tower = label == "turret" or label == "shieldtower" or label == "commtower"
    end
    if r.tower then activate(r) end
end

local function bindOne(r)
    if not r.needs or S.Clock < (r.retry or 0) then return end
    local count = call(exu.GetSubEntityCount, target(r))
    if not finite(count) or count < 1 or count > 64 then r.retry = S.Clock + 1; return end
    if r.count and r.count ~= count then release(r) end
    r.count = count
    local index = r.bindIndex or 0
    if index >= math.min(count, r.cockpit and 16 or 8) then
        if S.Clock < (r.recheckAt or 0) then return end
        r.recheckAt=S.Clock+2;index=0;r.bindIndex=0
    end
    r.unsupported=r.unsupported or {}
    if S.Clock<(r.unsupported[index] or 0) then r.bindIndex=index+1;return end
    local source = call(exu.GetSubEntityMaterial, target(r), index)
    if own(source) then r.bindIndex=index+1;return end
    if type(source) ~= "string" or source == "" then r.retry = S.Clock + 1; return end
    -- CRWetGlass owns CRWX_ materials (the cockpit glass) and finds the glass
    -- submesh by its material name: a clone would hide it from CRWetGlass.
    -- Not anchored: OpenShim's GPU skinning reads back as "OpenShim/GpuSkin/.../CRWX_...".
    if string.find(source, "CRWX_", 1, true) then r.bindIndex=index+1;return end
    -- CRCockpitLive writes the ship's readings to the shared instrument material:
    -- a clone would keep the show values. It asks CockpitDamage for the damage.
    if string.find(source, "CockpitKitLive", 1, true) then r.bindIndex=index+1;return end
    wetMaterial(source, r.cockpit)
    local name = "exu_surface_cr_" .. tostring(r.id) .. "_" .. tostring(index) .. (r.cockpit and "_cockpit" or "")
    if call(exu.CloneSurfaceMaterial, source, name) ~= true then r.retry = S.Clock + 1; return end
    S.clones[name] = true
    -- Only the owned clone's glow pass gets the Enhanced program; the shared
    -- CR_BZBase glow pass keeps CR_Textured_fragment for Stock/Retro.
    call(exu.SetSurfaceFragmentProgram, name, "glow", "CR_TexturedEnhanced_fragment")
    -- Do not replace unsupported stock/particle programs with inert clones.
    local supported = call(exu.SetMaterialShaderVector,name,"surfaceState",0,0,0,0)
    if not finite(supported) or supported < 1 then
        call(exu.ReleaseSurfaceMaterial,name); S.clones[name]=nil; r.bindIndex=index+1;r.unsupported[index]=S.Clock+2; return
    end
    local snow = not r.cockpit and sceneSnow()
    if snow then call(exu.SetMaterialShaderVector, name, "surfaceSnow", snow[1], snow[2], snow[3], snow[4]) end
    local dust = not r.cockpit and sceneDust()
    if dust then call(exu.SetMaterialShaderVector, name, "surfaceDust", dust[1], dust[2], dust[3], dust[4]) end
    if call(exu.SetSurfaceMaterial, target(r), index, name) ~= true then
        call(exu.ReleaseSurfaceMaterial, name); S.clones[name] = nil; r.retry = S.Clock + 1; return
    end
    local slot = {index = index, source = source, normal = name, assigned = name, values = {}}
    r.slots[#r.slots + 1] = slot; r.bindIndex = index + 1
    local set = S.live[source]
    if not set then set = {}; S.live[source] = set end
    set[name] = true
end

-- Clone names currently drawn in place of `source` (normal clones only: the
-- powered-off clone has a black EmissiveMap and its emission is scaled to 0).
-- A clone copies its source once, so a later write to the source alone (such
-- as the RuntimeEnhancements emissive pulse) must be repeated on these.
function S.LiveClones(source)
    local set = S.live[source]
    if not set then return nil end
    local names = {}
    for name in pairs(set) do names[#names + 1] = name end
    return names
end

-- The material an owned clone was copied from, or nil when `name` is not one
-- of this module's live clones. Accepts the powered-off clone ("_off") and a
-- GPU-skinned readback ("OpenShim/GpuSkin/.../<name>"). Other owners of a
-- sub-entity's material (RuntimeEnhancements) use it to see that their
-- material is still drawn, only through a clone, instead of re-applying it:
-- re-applying makes this module release and re-clone, a ~2 s flip-flop.
function S.SourceOf(name)
    if type(name) ~= "string" then return nil end
    name = string.match(name, "([^/]+)$") or name
    if not own(name) then return nil end
    local base = string.match(name, "^(.-)_off$") or name
    for source, set in pairs(S.live) do
        if set[base] then return source end
    end
    return nil
end

local function radiusMark(position, radius)
    return {position.x, position.y, position.z, radius}
end

local function inRange(h)
    local player = call(GetPlayerHandle)
    if not valid(player) then return false end
    local distance = call(GetDistance, h, player)
    return finite(distance) and distance <= 260
end

local function enqueue(queue, h, transform, odf)
    if #queue >= S.MaxEvents then return end
    local p = point(transform)
    if h ~= nil and p then queue[#queue + 1] = {handle = h, position = p, odf = odf, front = axis(transform, "front")} end
end

function S.NotifyHit(odf, _, hit, transform) enqueue(S.hits, hit, transform, odf) end
function S.NotifyShot(odf, shooter, transform)
    enqueue(S.shots, shooter, transform, odf)
    if shooter ~= nil and shooter == call(GetPlayerHandle) then
        local p = point(transform)
        if p then
            S.playerShot = {position = p, front = axis(transform, "front"), right = axis(transform, "right"),
                up = axis(transform, "up"), odf = odf}
        end
    end
end

local glassModule
local glass

local function pilotBloodSpot(position)
    local seed = math.floor(math.abs((position.x * 13.17 + position.y * 7.31 + position.z * 3.77) * 37)) % 1000003
    local x = 0.36 + 0.28 * ((seed * 0.6180339887) % 1)
    local y = 0.34 + 0.22 * ((seed * 0.7548776662) % 1)
    return x, y, seed % 2 == 1
end

local damageLabels = { "damageBallistic", "damageConcussion", "damageFlame", "damageImpact" }
-- Heat multiplier for the weapon in this slot, from its ordnance damage. Cached
-- per weapon in the bounded flash cache; any missing piece gives 1.
-- Ordnance damage over HeatRefDamage, clamped; 0 for zero-damage ordnance,
-- false when the ordnance has no damage data. Cached by ordnance name.
local function ordnanceScale(ord)
    if type(ord) ~= "string" or ord == "" then return false end
    local key = "o:" .. string.lower(ord)
    local value = S.flashCache[key]
    if value == nil then
        value = false
        local oodf = call(OpenODF, ord)
        if oodf ~= nil and GetODFFloat then
            local damage, found = 0, false
            for _, label in ipairs(damageLabels) do
                local v, has = call(GetODFFloat, oodf, "OrdnanceClass", label, 0)
                if has and finite(v) then found = true; if v > 0 then damage = damage + v end end
            end
            if damage > 0 then
                value = math.max(S.HeatScaleMin, math.min(S.HeatScaleMax, damage / S.HeatRefDamage))
            elseif found then value = 0 end
        end
        if S.flashCacheCount < S.MaxFlashCache then
            S.flashCache[key] = value; S.flashCacheCount = S.flashCacheCount + 1
        end
    end
    return value
end

local function heatScale(h, slot)
    local weapon = call(GetWeaponClass, h, slot)
    if type(weapon) ~= "string" or weapon == "" then return 1 end
    local key = "d:" .. string.lower(weapon)
    local ord = S.flashCache[key]
    if ord == nil then
        local wodf = call(OpenODF, weapon)
        ord = wodf ~= nil and call(GetODFString, wodf, "WeaponClass", "ordName", "") or false
        if type(ord) ~= "string" or ord == "" then ord = false end
        if S.flashCacheCount < S.MaxFlashCache then
            S.flashCache[key] = ord; S.flashCacheCount = S.flashCacheCount + 1
        end
    end
    local value = ordnanceScale(ord)
    if value == false then return 1 end
    return value
end

local function drain(queue, shot)
    for _ = 1, math.min(2, #queue) do
        local event = table.remove(queue, 1)
        if valid(event.handle) and inRange(event.handle) then
            local player = call(GetPlayerHandle)
            -- Blood is additive: the pilot still gets its normal hit marks.
            -- Only the local player's own pilot, so MP hits on others never splash.
            if not shot and event.handle == player and call(IsPerson, event.handle) == true
                and call(exu.GetCameraView) == 1 and call(exu.GetSatState) ~= 1 and call(exu.IsPauseMenuOpen) ~= true then
                local g = glass()
                if g and type(g.BloodHit) == "function" then
                    local x, y, flip = pilotBloodSpot(event.position)
                    if call(g.BloodHit, 0.75, x, y, flip) == true then S.bloodOn = true end
                end
            end
            S.Register(event.handle)
            local r = S.records[event.handle]
            if r then
                if shot then
                    -- Match an actual native firing mount, not a guessed mesh
                    -- slot or a whole-hull tint. Deferred until factory commit.
                    local best, bestDistance
                    for slot = 0, 4 do
                        local muzzle = call(exu.GetWeaponMuzzlePosition, event.handle, slot)
                        if muzzle then
                            local dx, dy, dz = muzzle.x-event.position.x, muzzle.y-event.position.y, muzzle.z-event.position.z
                            local d = dx*dx + dy*dy + dz*dz
                            if not bestDistance or d < bestDistance then best, bestDistance = slot, d end
                        end
                    end
                    if best and bestDistance <= 16 then
                        local heated = 0
                        for _, active in ipairs(S.active) do if next(active.heat) then heated=heated+1 end end
                        local heat = r.heat[best] or {energy = 0, display = 0}
                        local mounts=0; for _ in pairs(r.heat) do mounts=mounts+1 end
                        local offset = flashOffset(event.handle, best)
                        local scale = heatScale(event.handle, best)
                        offset = offset and hullOffset(event.handle, offset, event.front) or nil
                        if (next(r.heat) or heated<S.MaxHeated) and (r.heat[best] or mounts<2) then
                            heat.energy = math.min(S.HeatMax, heat.energy + S.HeatPerShot * scale)
                            heat.offset = offset
                            r.heat[best] = heat; activate(r); r.touched=S.Clock
                        end
                        -- The player's own barrel heats in F1 too: the cockpit
                        -- record keeps its own heat so each decays once.
                        local c = S.cockpit
                        if c and c.handle == event.handle then
                            local ch = c.heat[best] or {energy = 0, display = 0}
                            local cm=0; for _ in pairs(c.heat) do cm=cm+1 end
                            if c.heat[best] or cm<2 then
                                local coff = cockpitFlashOffset(event.handle, best)
                                coff = coff and hullOffset(event.handle, coff, event.front) or offset
                                ch.energy = math.min(S.HeatMax, ch.energy + S.HeatPerShot * scale)
                                ch.offset = coff; c.heat[best] = ch
                            end
                        end
                    end
                else
                    local localPoint = call(exu.EntityLocalPoint, event.handle, vector(event.position.x,event.position.y,event.position.z))
                    if localPoint then
                        if #r.marks >= 2 then table.remove(r.marks, 1) end
                        r.marks[#r.marks + 1] = {anchor = radiusMark(localPoint, 0.65), untilTime = S.Clock + 16}
                        activate(r); r.touched=S.Clock; r.lowHealth=call(GetHealth,r.handle)
                    end
                end
            end
        end
    end
end

-- A real hull loss of at least BrownoutDrop in one tick dips the cockpit's
-- emission (surfaceState.w, the same channel that powers a tower off) for a
-- moment: it eases down in about a tenth of a second and back over about a
-- second. Repair, a new craft and the first sample never trigger it.
local cockpitStage
local function brownout(r, health, dt)
    local drop = finite(r.lastHull) and r.lastHull-health or 0
    if drop >= S.BrownoutDrop and S.Clock >= (r.brownReady or 0) then
        r.brownDepth = clamp(0.25+drop*2.5, 0.25, 0.6)
        r.brownUntil, r.brownReady = S.Clock+S.BrownoutHold, S.Clock+S.BrownoutCooldown
    end
    r.lastHull = health
    local want = S.Clock < (r.brownUntil or 0) and r.brownDepth or 0
    local now = r.brown or 0
    r.brown = want+(now-want)*math.exp(-dt*(want > now and 18 or 2.5))
    if r.brown < 0.002 then r.brown = 0 end
end

local function updateRecord(r, dt)
    if not valid(r.handle) then S.Unregister(r.handle); return false end
    local health = call(GetHealth, r.handle)
    if finite(health) then
        health = clamp(health,0,1)
        if finite(r.lowHealth) and health > r.lowHealth + 0.04 then r.marks = {}; r.lowHealth=health end
        r.lowHealth = math.min(r.lowHealth or health, health)
        r.health = health
        local desired = r.cockpit and (1-health) or 0
        r.damage = desired + (r.damage-desired)*math.exp(-dt*5)
        if r.cockpit then
            cockpitStage(r, health)
            brownout(r, health, dt)
        end
    end
    if r.tower then
        -- exu.IsPowered covers gun, shield and comm towers; older EXU builds
        -- only have the gun tower read.
        local powered = call(exu.IsPowered, r.handle)
        if type(powered) ~= "boolean" then powered = call(exu.IsGunTowerPowered, r.handle) end
        if type(powered) == "boolean" then r.powerOff = not powered end
    end
    local anchors, barrels, peak = {}, {}, 0
    r.peak = 0
    local right, up, front
    if next(r.heat) then right, up, front = hullBasis(r.handle) end
    for slot, heat in pairs(r.heat) do
        heat.energy = math.max(0, heat.energy*math.exp(-dt*S.HeatCool)-dt*S.HeatFloor)
        heat.display = heat.energy+(heat.display-heat.energy)*math.exp(-dt*6)
        if heat.display < 0.002 then r.heat[slot] = nil
        else
            local world = call(exu.GetWeaponMuzzlePosition, r.handle, slot)
            local mount = world
            local o = heat.offset
            if world and o and right then
                world = vector(world.x + right.x*o.x + up.x*o.y + front.x*o.z,
                               world.y + right.y*o.x + up.y*o.y + front.y*o.z,
                               world.z + right.z*o.x + up.z*o.y + front.z*o.z)
            end
            -- target(r) is the cockpit model for the F1 record, so the anchor
            -- lands in that model's own space.
            local localPoint = world and call(exu.EntityLocalPoint,target(r),world)
            if localPoint and #anchors < 2 then
                anchors[#anchors+1] = radiusMark(localPoint,S.HeatRadius); peak = math.max(peak,heat.display)
                -- The barrel runs straight back along the hull's forward axis
                -- for the offset's forward part only; else the round tip mask.
                -- Aiming it at the mount would send it across a sideways pod
                -- (svfigh: 7 cm right, 3 cm forward) and light half the muzzle.
                local back = o and o.z > 0.05 and front and mount ~= world
                    and vector(world.x - front.x*o.z, world.y - front.y*o.z, world.z - front.z*o.z)
                local base = back and call(exu.EntityLocalPoint,target(r),back)
                local dx,dy,dz = base and base.x-localPoint.x, base and base.y-localPoint.y, base and base.z-localPoint.z
                local length = base and math.sqrt(dx*dx+dy*dy+dz*dz) or 0
                if length > 0.05 then
                    local k = math.min(1, S.BarrelLength/length)
                    barrels[#anchors] = {localPoint.x+dx*k, localPoint.y+dy*k, localPoint.z+dz*k, S.BarrelRadius}
                end
            end
        end
    end
    r.peak = peak
    for i=#r.marks,1,-1 do if r.marks[i].untilTime <= S.Clock then table.remove(r.marks,i) end end
    local empty = {0,0,0,0}
    local hit0, hit1 = r.marks[1], r.marks[2]
    for _, slot in ipairs(r.slots) do
        local current = call(exu.GetSubEntityMaterial,target(r),slot.index)
        if current ~= slot.assigned then release(r); r.retry = S.Clock + 0.2; return true end
        local wanted = slot.normal
        if r.powerOff then
            if not slot.off then
                local off = slot.normal .. "_off"
                if call(exu.CloneSurfaceMaterial,slot.source,off) == true then
                    S.clones[off] = true; slot.off = off
                    call(exu.SetSurfaceTexture,off,"EmissiveMap","black.png")
                end
            end
            wanted = slot.off or slot.normal
        end
        if slot.assigned ~= wanted and call(exu.SetSurfaceMaterial,target(r),slot.index,wanted) == true then
            slot.assigned = wanted; slot.values = {}; slot.charredStep = nil
            slot.sparkUnsupported = nil; slot.sparkFailures = nil; slot.sparkRetry = nil
        end
        write(slot,"surfaceState", r.cockpit and 0 or S.SweepWet, r.damage, peak, r.cockpit and (r.brown or 0) or (r.powerOff and 1 or 0))
        if r.cockpit then
            writeCockpitChar(slot, r.damage)
            writeCockpitSpark(slot, r)
        end
        -- Critical cockpit lighting shares the 25% enter / 30% clear stage.
        write(slot,"surfaceMode",0,r.cockpit and 1 or 0,r.cockpit and S.Clock or 0,
            r.cockpit and r.stage == 2 and 1 or 0)
        writeCoat(slot, r)
        local a,b = hit0 and hit0.anchor or empty,hit1 and hit1.anchor or empty
        write(slot,"surfaceImpact0",a[1],a[2],a[3],a[4]); write(slot,"surfaceImpact1",b[1],b[2],b[3],b[4])
        write(slot,"surfaceImpactWeights",hit0 and clamp((hit0.untilTime-S.Clock)/4,0,1) or 0,
            hit1 and clamp((hit1.untilTime-S.Clock)/4,0,1) or 0,0,0)
        a,b = anchors[1] or empty,anchors[2] or empty
        write(slot,"surfaceMuzzle0",a[1],a[2],a[3],a[4]); write(slot,"surfaceMuzzle1",b[1],b[2],b[3],b[4])
        a,b = barrels[1] or empty,barrels[2] or empty
        write(slot,"surfaceBarrel0",a[1],a[2],a[3],a[4]); write(slot,"surfaceBarrel1",b[1],b[2],b[3],b[4])
    end
    return true
end

-- Cockpit glass cracks by hull stage, after the ISDF Chronicles cockpit
-- damage preset: a faint star below 50% hull, a strong one below 25%, with
-- hysteresis so damage and repair do not chatter, at a fixed spot per craft.
-- CRWetGlass draws and fades it (on the fitted cockpit glass in F1, else the
-- screen overlay); it only needs Update calls while Busy(). Calls are
-- edge-triggered so a mission's own SetCrack (CRStorm18) is not fought.
glass = function()
    if glassModule == nil then
        local ok, m = pcall(require, "CRWetGlass")
        glassModule = (ok and type(m) == "table" and type(m.SetCrack) == "function" and
            type(m.Update) == "function" and type(m.Busy) == "function") and m or false
    end
    return glassModule or nil
end

local function crackSpot(h)
    local spot = S.crackSpots[h]
    if spot then return spot end
    if S.crackSpotCount >= S.MaxCrackSpots then S.crackSpots, S.crackSpotCount = {}, 0 end
    local text, hash = tostring(h), 0
    for i = 1, #text do hash = (hash*31+text:byte(i)) % 1000003 end
    local x = 0.30+0.40*((hash*0.6180339887) % 1)
    if math.abs(x-0.5) < 0.08 then x = x < 0.5 and 0.42 or 0.58 end -- keep the reticle clear
    spot = { x = x, y = 0.26+0.18*((hash*0.7548776662) % 1) }
    S.crackSpots[h], S.crackSpotCount = spot, S.crackSpotCount+1
    return spot
end

local function setCrack(level, spot)
    if level <= 0 and S.crackLevel <= 0 then return end
    if level == S.crackLevel and (level <= 0 or spot == S.crackAt) then return end
    local g = glass(); if not g then return end
    call(g.SetCrack, level, spot and spot.x, spot and spot.y)
    S.crackLevel, S.crackAt, S.glassOn = level, spot, true
end

-- Every frame, even while disabled or outside Enhanced, until a cleared crack
-- has faded: CRWetGlass only animates while someone calls Update.
local function driveGlass()
    if not S.glassOn and not S.bloodOn then return end
    local g = glass()
    if not g then S.glassOn, S.bloodOn = false, false; return end
    call(g.Update, 0)
    if S.crackLevel <= 0 and call(g.Busy) ~= true then S.glassOn = false end
    if S.bloodOn and (type(g.BloodBusy) ~= "function" or call(g.BloodBusy) ~= true) then S.bloodOn = false end
end

local function clearPilotBlood()
    S.bloodOn = false
    local g = glass()
    if g and type(g.ClearBlood) == "function" then call(g.ClearBlood) end
end

cockpitStage = function(r, hp)
    local st, stage = S.CrackStages, r.stage
    if stage == nil then stage = hp < st[2].enter and 2 or hp < st[1].enter and 1 or 0
    elseif stage < 2 and hp < st[2].enter then stage = 2
    elseif stage < 1 and hp < st[1].enter then stage = 1
    elseif stage == 2 and hp > st[2].leave then stage = hp > st[1].leave and 0 or 1
    elseif stage == 1 and hp > st[1].leave then stage = 0 end
    r.stage = stage
    return stage
end

local function cockpitGlass(r)
    if not r or not finite(r.health) then setCrack(0); return end
    local stage = cockpitStage(r, r.health)
    setCrack(stage > 0 and S.CrackStages[stage].level or 0, crackSpot(r.handle))
end

-- What the cockpit clones show now, for CRCockpitLive's shared instrument material: damage, critical, clock and
-- brownout as in surfaceState and surfaceMode, then the arc of the cabin's own kit atlas. nil outside F1 or Enhanced.
function S.CockpitDamage(h)
    local r = S.cockpit
    if not S.started or not r or r.handle ~= h then return nil end
    local spark
    for _, slot in ipairs(r.slots or {}) do
        if type(slot.source) == "string" and string.find(slot.source, "CockpitKit", 1, true) then spark = slot.values and slot.values.surfaceSpark; break end
    end
    return r.damage or 0, r.stage == 2 and 1 or 0, S.Clock, r.brown or 0, spark
end

local function cockpit()
    local h = call(GetPlayerHandle)
    local visible = valid(h) and call(IsCraft,h) == true and call(exu.GetCameraView) == 1 and call(exu.GetSatState) ~= 1
    if S.cockpit and (not visible or S.cockpit.handle ~= h) then release(S.cockpit); S.cockpit = nil end
    if visible and not S.cockpit then
        S.nextId = S.nextId+1
        S.cockpit = {handle=h,id=S.nextId,cockpit=true,needs=true,slots={},bindIndex=0,marks={},heat={},damage=0}
    end
end

-- exu.BulletHit/BulletInit are single globals and other modules replace or
-- chain them. We wrap whatever is installed now, and Update re-wraps (chaining
-- the current function) if the global stops being our latest wrapper. `busy`
-- makes a wrapper nested inside another of ours pass through, so a callback
-- that replaced the global but still chains an older wrapper notifies once.
local function wrapCallback(field, notify, busy)
    local prev, gen = exu[field], S.gen
    local function wrapper(...)
        if S.gen ~= gen or S[busy] then return call(prev, ...) end
        S[busy] = true
        local a, b = call(prev, ...)
        S[busy] = false
        if S.started and S.Enabled then notify(...) end
        return a, b
    end
    S[field .. "Prev"], S[field .. "Wrapper"] = prev, wrapper
    exu[field] = wrapper
end

local function wrapCallbacks()
    if S.BulletHitWrapper == nil or exu.BulletHit ~= S.BulletHitWrapper then wrapCallback("BulletHit", S.NotifyHit, "hitBusy") end
    if S.BulletInitWrapper == nil or exu.BulletInit ~= S.BulletInitWrapper then wrapCallback("BulletInit", S.NotifyShot, "shotBusy") end
end

local function destroyMuzzleLight()
    if call(exu.HasPointLight, S.MuzzleLightName) == true then call(exu.DestroyPointLight, S.MuzzleLightName) end
    S.mlightMade, S.mlightOn, S.playerShot = false, false, nil
end

-- Cockpit view draws the cockpit model's gun, whose barrel end is not the hull
-- hardpoint plus flashOffset<N>. The craft's cockpitFlashOffset<N> (same frame and
-- format as flashOffset<N>, measured by Tools/Weapons/Measure-CockpitFlashOffsets.py)
-- gives the barrel end; the slot is the native mount nearest the shot, as drain does.
-- nil outside cockpit view or without the key: the caller keeps the shot position.
local function cockpitMuzzle(shot)
    local player = call(GetPlayerHandle)
    local right, up, front = shot.right and unit(shot.right), shot.up and unit(shot.up), shot.front and unit(shot.front)
    if not (right and up and front) or call(exu.GetCameraView) ~= 1 then return nil end
    local craft = call(GetOdf, player)
    if type(craft) ~= "string" or craft == "" then return nil end
    local best, bestDistance
    for slot = 0, 4 do
        local muzzle = call(exu.GetWeaponMuzzlePosition, player, slot)
        if muzzle then
            local dx, dy, dz = muzzle.x-shot.position.x, muzzle.y-shot.position.y, muzzle.z-shot.position.z
            local d = dx*dx + dy*dy + dz*dz
            if not bestDistance or d < bestDistance then best, bestDistance = slot, d end
        end
    end
    if not best or bestDistance > 16 then return nil end
    local o = cockpitFlashOffset(player, best)
    if not o then return nil end
    local p = shot.position
    return { x = p.x + right.x*o.x + up.x*o.y + front.x*o.z, y = p.y + right.y*o.x + up.y*o.y + front.y*o.z,
             z = p.z + right.z*o.x + up.z*o.y + front.z*o.z }
end

-- Every frame: show the light for the newest player shot, fade it over
-- MuzzleLightLife, then hide it. One light, created once and moved after.
local function muzzleLight()
    local shot = S.playerShot; S.playerShot = nil
    if type(exu.CreatePointLight) ~= "function" then shot = nil end
    local scale = shot and ordnanceScale(shot.odf)
    if scale == false then scale = 1 end
    if shot and scale > 0 then
        local p, f, ahead = cockpitMuzzle(shot) or shot.position, shot.front, S.MuzzleLightAhead
        local at = f and vector(p.x + f.x*ahead, p.y + f.y*ahead, p.z + f.z*ahead) or vector(p.x, p.y, p.z)
        local range = S.MuzzleLightRange + S.MuzzleLightRangePerScale * (scale - 1)
        local ok = false
        if S.mlightMade then
            ok = call(exu.SetPointLightPosition, S.MuzzleLightName, at) == true
                and call(exu.SetPointLightRange, S.MuzzleLightName, range) == true
                and call(exu.SetPointLightVisible, S.MuzzleLightName, true) == true
            -- A live light that refused this move (render origin not ready)
            -- is kept; only a light gone from the scene is made again.
            if not ok and call(exu.HasPointLight, S.MuzzleLightName) ~= true then S.mlightMade = false end
        end
        if not S.mlightMade and S.Clock >= S.mlightRetryAt then
            ok = call(exu.CreatePointLight, S.MuzzleLightName, at, S.MuzzleLightColour, range) == true
            S.mlightMade = ok
            if not ok then S.mlightRetryAt = S.Clock + S.MuzzleLightRetry end
        end
        if ok then S.mlightOn, S.mlightAt = true, S.Clock end
    end
    if S.mlightOn then
        local t = (S.Clock - S.mlightAt) / S.MuzzleLightLife
        if t >= 1 then
            call(exu.SetPointLightVisible, S.MuzzleLightName, false); S.mlightOn = false
        else
            call(exu.SetPointLightPowerScale, S.MuzzleLightName, 1 - t)
        end
    end
end

function S.Start()
    if S.started or not ready() then return end
    S.started = true
    wrapCallbacks()
    call(exu.SetReactiveChunksEnabled,true)
end

function S.Update(dt)
    driveGlass()
    if not S.Enabled or not ready() then
        if S.mlightOn then call(exu.SetPointLightVisible, S.MuzzleLightName, false); S.mlightOn = false end
        return
    end
    if not enhanced() then
        if S.started then S.Suspend() end
        return
    end
    S.Start()
    wrapCallbacks()
    dt = clamp(dt,0,0.25); if dt <= 0 then return end
    S.Clock = S.Clock+dt
    muzzleLight()
    followCamera(); wash(dt)
    local weather = package.loaded.CRWeather
    local rain = weather and call(weather.GetSurfaceWetness) or 0
    rain = clamp(rain,0,1)
    local tau = rain > S.Wetness and 2.5 or 10
    S.Wetness = rain+(S.Wetness-rain)*math.exp(-dt/tau)
    S.timer = S.timer+dt
    if S.timer < 0.05 then return end
    local step = S.timer; S.timer = 0
    drain(S.hits,false); drain(S.shots,true)
    cockpit()
    S.dustTimer = S.dustTimer + step
    if S.dustTimer >= S.DustScan then dustScan(S.dustTimer); S.dustTimer = 0 end
    for _=1,math.min(S.PollBudget,#S.order) do
        if S.cursor > #S.order then S.cursor=1 end
        local h=S.order[S.cursor];local r=S.records[h]
        if r and valid(h) then discover(r);S.cursor=S.cursor+1
        else S.Unregister(h);table.remove(S.order,S.cursor) end
    end
    -- Rain sweep. Every shared material and owned clone gets the same swept
    -- value, which advances by at most MaxWetStep per completed sweep, so no
    -- material lags its neighbours or pops; the per-tick budget grows only
    -- while the value is moving.
    if S.sweepLeft <= 0 and S.cloneLeft <= 0 then
        local before = S.SweepWet
        S.SweepWet = S.SweepWet + clamp(S.Wetness-S.SweepWet, -S.MaxWetStep, S.MaxWetStep)
        S.sweepMoving = math.abs(S.SweepWet-before) > 0.0005
        S.sweepLeft, S.cloneLeft = #S.materialOrder, #S.active
    end
    local moving = S.sweepMoving or math.abs(S.Wetness-S.SweepWet) > 0.001
    local snow, dust = sceneSnow(), sceneDust()
    for _=1,math.min(moving and S.MaxMaterialBudget or S.MaterialBudget,#S.materialOrder) do
        if S.materialCursor > #S.materialOrder then S.materialCursor=1 end
        local name=S.materialOrder[S.materialCursor];local state=S.materials[name]
        if S.Clock >= (state.retry or 0) and (not state.wet or math.abs(state.wet-S.SweepWet)>0.001) then
            local changed=call(exu.SetMaterialShaderVector,name,"surfaceState",S.SweepWet,0,0,0,-1,-1,"Autodetect")
            if finite(changed) and changed > 0 then state.wet=S.SweepWet
            else state.retry=S.Clock+2 end
        end
        -- Snow is fixed for the scene: one write per material, own retry,
        -- since terrain takes surfaceSnow but has no surfaceState.
        if snow and not state.cockpit and not state.snow and S.Clock >= (state.snowRetry or 0) then
            local changed=writeSnow(name,state.terrain and snow.terrain and { snow.terrain, snow[2], snow[3], snow[4] } or snow)
            if finite(changed) and changed > 0 then state.snow=true else state.snowRetry=S.Clock+2 end
        end
        if dust and not state.cockpit and (state.shape or not state.terrain) and not state.dust and S.Clock >= (state.dustRetry or 0) then
            local changed=writeDust(name,dust)
            if finite(changed) and changed > 0 then state.dust=true else state.dustRetry=S.Clock+2 end
        end
        if state.shape and not state.shaped and S.Clock >= (state.shapeRetry or 0) then
            local changed=writeShape(name,state.shape)
            if finite(changed) and changed > 0 then
                state.shaped=true;S.shapeMaterial=name;S.cameraAt=nil;followCamera()
            else state.shapeRetry=S.Clock+2 end
        end
        S.materialCursor=S.materialCursor+1;S.sweepLeft=S.sweepLeft-1
    end
    -- Owned clones (towers, hit units) take the swept value here too, not
    -- only when their record's slower round-robin update comes around.
    local cloneWrites = 0
    for _=1,#S.active do
        if S.cloneLeft <= 0 or cloneWrites >= (moving and S.CloneWetBudget or 4) then break end
        if S.wetCursor > #S.active then S.wetCursor=1 end
        local r=S.active[S.wetCursor]
        if not r.dead and S.activeSet[r] then
            for _,slot in ipairs(r.slots) do
                write(slot,"surfaceState",S.SweepWet,r.damage or 0,r.peak or 0,r.powerOff and 1 or 0)
                cloneWrites=cloneWrites+1
            end
        end
        S.wetCursor=S.wetCursor+1;S.cloneLeft=S.cloneLeft-1
    end
    if #S.active == 0 then S.cloneLeft = 0 end
    -- Hot mounts update at 20 Hz (at most eight craft); cold records get
    -- four bounded slices per tick. Only ONE world clone is created per tick.
    if #S.active>0 then
        if S.bindCursor>#S.active then S.bindCursor=1 end
        local r=S.active[S.bindCursor]
        if not r.dead and S.activeSet[r] then bindOne(r) end
        S.bindCursor=S.bindCursor+1
    end
    for _,r in ipairs(S.active) do
        if not r.dead and S.activeSet[r] and next(r.heat) then
            updateRecord(r,S.Clock-(r.lastUpdate or S.Clock-step));r.lastUpdate=S.Clock
        end
    end
    for _=1,math.min(4,#S.active) do
        if S.activeCursor>#S.active then S.activeCursor=1 end
        local r=S.active[S.activeCursor]
        if r.dead or not S.activeSet[r] then table.remove(S.active,S.activeCursor)
        else
            if r.lastUpdate~=S.Clock then updateRecord(r,S.Clock-(r.lastUpdate or S.Clock-step));r.lastUpdate=S.Clock end
            if not r.tower and not next(r.heat) and #r.marks==0 and not r.dustOn then
                release(r);r.needs=false;S.activeSet[r]=nil
            end
            S.activeCursor=S.activeCursor+1
        end
    end
    if S.cockpit then bindOne(S.cockpit);updateRecord(S.cockpit,step) end
    cockpitGlass(S.cockpit)
end

function S.ResetScene()
    for _,r in pairs(S.records) do release(r) end
    if S.cockpit then release(S.cockpit) end
    for name,state in pairs(S.materials) do
        call(exu.SetMaterialShaderVector,name,"surfaceState",0,0,0,0,-1,-1,"Autodetect")
        if state.snow then writeSnow(name,NoSnow) end
        if state.dust then writeDust(name,NoSnow) end
        if state.shaped then writeShape(name,NoShape) end
    end
    S.records,S.order,S.materials,S.materialOrder,S.active,S.activeSet = {},{},{},{},{},{}
    S.hits,S.shots,S.clones,S.live = {},{},{},{}
    destroyMuzzleLight()
    S.cockpit=nil;S.cursor=1;S.materialCursor=1;S.activeCursor=1;S.bindCursor=1;S.Wetness=0;S.timer=0
    clearPilotBlood()
    setCrack(0);S.crackSpots,S.crackSpotCount={},0
    S.dustLive=false;S.dustTimer=0;S.SweepWet=0;S.sweepLeft=0;S.cloneLeft=0;S.wetCursor=1;S.sweepMoving=false
    clearWash();S.snow=nil;S.dust=nil;S.shapeMaterial=nil;S.cameraMaterial=nil;S.cameraAt=nil
end

-- Player setting. Off restores every owned material, releases clones, unhooks
-- the callbacks and stops all work (Register/Update are no-ops while off).
-- Returns true when the state changed.
function S.SetEnabled(enabled)
    enabled = enabled ~= false
    if S.Enabled == enabled then return false end
    S.Enabled = enabled
    if not enabled then S.Shutdown() end
    return true
end

-- Player setting (CR only): per-object dust coat near the player, default off.
function S.SetDynamicDustEnabled(enabled)
    enabled = enabled == true
    if S.DynamicDust == enabled then return false end
    S.DynamicDust = enabled
    return true
end

-- Leaving Enhanced: restore every owned material and unhook, but keep the
-- registered craft so returning to Enhanced resumes without a rebuild.
function S.Suspend()
    for _,r in pairs(S.records) do release(r); r.needs=false; r.marks={}; r.heat={}; r.discover=nil; r.discoverAt=nil end
    if S.cockpit then release(S.cockpit) end
    for name,state in pairs(S.materials) do
        call(exu.SetMaterialShaderVector,name,"surfaceState",0,0,0,0,-1,-1,"Autodetect")
        if state.snow then writeSnow(name,NoSnow) end
        if state.dust then writeDust(name,NoSnow) end
        if state.shaped then writeShape(name,NoShape) end
    end
    S.materials,S.materialOrder,S.active,S.activeSet = {},{},{},{}
    S.hits,S.shots,S.clones,S.live = {},{},{},{}
    S.cockpit=nil;S.materialCursor=1;S.activeCursor=1;S.bindCursor=1;S.Wetness=0;S.timer=0
    destroyMuzzleLight()
    clearPilotBlood()
    clearWash();S.shapeMaterial=nil;S.cameraMaterial=nil;S.cameraAt=nil
    setCrack(0)
    S.SweepWet=0;S.sweepLeft=0;S.cloneLeft=0;S.wetCursor=1;S.sweepMoving=false
    S.snow=nil;S.dust=nil -- detect and register the terrain again on return
    S.Unhook()
end

function S.Unhook()
    -- Restore only if nothing was layered over us; otherwise our stale wrapper
    -- stays in someone's chain and passes through (generation check).
    if exu.BulletHit==S.BulletHitWrapper then exu.BulletHit=S.BulletHitPrev end
    if exu.BulletInit==S.BulletInitWrapper then exu.BulletInit=S.BulletInitPrev end
    S.BulletHitWrapper,S.BulletInitWrapper,S.BulletHitPrev,S.BulletInitPrev=nil,nil,nil,nil
    S.gen=S.gen+1;S.hitBusy,S.shotBusy=false,false
    S.started=false
    call(exu.SetReactiveChunksEnabled,false)
end

function S.Shutdown()
    S.ResetScene()
    S.Unhook()
end

return S
