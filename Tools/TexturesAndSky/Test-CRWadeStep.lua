-- Test-CRWadeStep.lua
--
-- Drives the real CRWadeStep module against a stubbed CRGroundFX and a stubbed
-- BZ Lua runtime. No game, no Ogre.
--
-- Usage, from the repository root:
--
--     lua5.1 Tools/TexturesAndSky/Test-CRWadeStep.lua Scripts
--
-- Covers one event per stride for a pilot on water, none on dry ground, none
-- when jumping or standing, walkers using "wadestomp", the alternating side
-- offset, handles that vanish, the colour applied once per kind, and that an
-- error disables the module after one print. Also checks the shipped
-- templates exist in crwx_precip.particle.payload and that CRGroundFX names
-- them.
--
-- Prints WADE STEP OK on success; prints each failed expectation and exits 1
-- otherwise.

local realPrint = print
local scriptDir = ... or "Scripts"
local root = scriptDir .. "/.."

local failures, assertions = {}, 0
local function check(condition, message)
    assertions = assertions + 1
    if not condition then failures[#failures + 1] = message end
end

local function UD(t)
    local u = newproxy(true)
    getmetatable(u).__index = function(_, k) return t[k] end
    return u
end

local GROUND = 100.0
local world
local function NewWorld(options)
    options = options or {}
    world = { units = {}, events = {}, colours = {}, updates = 0, prints = {}, player = "P" }
    local w = world
    function print(...) w.prints[#w.prints + 1] = table.concat({ ... }, " ") end
    function SetVector(x, y, z) return UD({ x = x, y = y, z = z }) end
    function IsValid(h) return w.units[h] ~= nil end
    function GetPlayerHandle() return w.player end
    function GetPosition(h) local u = w.units[h]; return UD({ x = u.x, y = u.y, z = u.z }) end
    function GetVelocity(h) local u = w.units[h]; return UD({ x = u.vx, y = 0, z = u.vz }) end
    function IsPerson(h) return w.units[h].kind == "person" end
    function GetClassLabel(h) return w.units[h].kind == "walker" and "walker" or "tank" end
    function GetTerrainHeightAndNormal() return GROUND end
    function AllCraft()
        local list = {}
        for h in pairs(w.units) do list[#list + 1] = h end
        table.sort(list)
        local i = 0
        return function() i = i + 1; return list[i] end
    end
    package.loaded["CRGroundFX"] = nil
    package.preload["CRGroundFX"] = function()
        return {
            Event = function(kind, pos, scale)
                if options.boom then error("boom") end
                w.events[#w.events + 1] = { kind = kind, x = pos.x, y = pos.y, z = pos.z, scale = scale }
                return true
            end,
            SetColour = function(kind, r, g, b, a) w.colours[#w.colours + 1] = { kind = kind, r = r, a = a } end,
            Update = function() w.updates = w.updates + 1 end,
        }
    end
    package.loaded["CRWadeStep"] = nil
    package.path = scriptDir .. "/?.lua;" .. package.path
    return require("CRWadeStep")
end

-- Moves a unit east at speed m/s for secs in 1/30 s frames.
local function Walk(Wade, h, speed, secs)
    local u = world.units[h]
    u.vx, u.vz = speed, 0
    local frames = math.floor(secs * 30 + 0.5)
    for _ = 1, frames do
        u.x = u.x + speed / 30
        Wade.Update(1 / 30)
    end
    u.vx = 0
end

local function Unit(kind, x, y)
    return { kind = kind, x = x or 0, y = y or GROUND, z = 0, vx = 0, vz = 0 }
end

local wet = function(x, z, g) return g + 0.35 end
local dry = function() return nil end

-- Pilot on water: one event per 1.3 m, on the surface, alternating sides.
do
    local Wade = NewWorld()
    world.units.P = Unit("person")
    Wade.Init({ water = wet, colour = { 0.9, 0.8, 0.5, 0.7 } })
    Wade.Update(0.2)                      -- first scan registers the mover
    Walk(Wade, "P", 5.0, 2.0)             -- ~10 m
    local n = #world.events
    check(n >= 7 and n <= 8, "pilot: about 10/1.3 steps, got " .. n)
    check(world.events[1] and world.events[1].kind == "wadestep", "pilot uses wadestep")
    check(world.events[1] and math.abs(world.events[1].y - (GROUND + 0.35)) < 1e-6, "event on the liquid surface")
    check(world.events[1] and world.events[2] and world.events[1].z * world.events[2].z < 0, "feet alternate sides")
    check(world.events[1] and math.abs(math.abs(world.events[1].z) - Wade.PilotOffset) < 1e-6, "pilot side offset")
    check(world.events[1] and world.events[1].scale >= 0.7 and world.events[1].scale <= 1.3, "scale in range")
    check(world.updates > 0, "GroundFX.Update called")
    check(#world.colours == 1 and world.colours[1].kind == "wadestep", "colour applied once to the used kind")
end

-- Dry ground: nothing.
do
    local Wade = NewWorld()
    world.units.P = Unit("person")
    Wade.Init({ water = dry })
    Wade.Update(0.2)
    Walk(Wade, "P", 5.0, 2.0)
    check(#world.events == 0, "dry ground fires nothing")
end

-- Standing still, and jumping.
do
    local Wade = NewWorld()
    world.units.P = Unit("person")
    Wade.Init({ water = wet })
    Wade.Update(0.2)
    Walk(Wade, "P", 0.5, 4.0)
    check(#world.events == 0, "below the minimum speed fires nothing")
    world.units.P.y = GROUND + 3
    Walk(Wade, "P", 5.0, 2.0)
    check(#world.events == 0, "airborne pilot fires nothing")
end

-- Walker: wadestomp, wider stride and offset; out of range ignored.
do
    local Wade = NewWorld()
    world.units.P = Unit("person", 0)
    world.units.W = Unit("walker", 10)
    world.units.F = Unit("walker", 500)
    Wade.Init({ water = wet })
    Wade.Update(0.2)
    local u, f = world.units.W, world.units.F
    u.vx, f.vx = 6, 6
    for _ = 1, 90 do
        u.x = u.x + 0.2; f.x = f.x + 0.2
        Wade.Update(1 / 30)
    end
    local n = #world.events
    check(n >= 3 and n <= 5, "walker: about 18/4.5 stomps, got " .. n)
    check(world.events[1] and world.events[1].kind == "wadestomp", "walker uses wadestomp")
    check(world.events[1] and math.abs(math.abs(world.events[1].z) - Wade.WalkerOffset) < 1e-6, "walker side offset")
    local far = false
    for _, e in ipairs(world.events) do if e.x > 400 then far = true end end
    check(not far, "walker beyond range ignored")
    -- vanishing handle
    world.units.W = nil
    Wade.Update(0.2)
    world.units.W = u
    local before = #world.events
    Wade.Update(0.2)
    check(#world.events == before, "re-appearing handle starts fresh (no burst)")
end

-- An error disables the module after one print.
do
    local Wade = NewWorld({ boom = true })
    world.units.P = Unit("person")
    Wade.Init({ water = wet })
    Wade.Update(0.2)
    Walk(Wade, "P", 5.0, 2.0)
    check(Wade.Disabled == true, "error disables")
    check(#world.prints == 1, "one print on disable, got " .. #world.prints)
    Wade.Update(1)
    check(#world.prints == 1, "stays quiet after disable")
end

-- Init without a resolver fails closed.
do
    local Wade = NewWorld()
    Wade.Init({})
    check(Wade.Disabled == true, "no resolver disables")
    Wade.Update(1)
end

-- Templates exist and CRGroundFX names them.
do
    local function slurp(p) local f = assert(io.open(p, "rb")); local s = f:read("*a"); f:close(); return s end
    local payload = slurp(root .. "/Materials/crwx_precip.particle.payload")
    local fx = slurp(scriptDir .. "/CRGroundFX.lua")
    for _, name in ipairs({ "WadeRing", "WadeDrops", "StompRing", "StompSpray" }) do
        check(payload:find("particle_system CRWX/" .. name .. "\r?\n") ~= nil, name .. " template exists")
        check(fx:find("CRWX/" .. name, 1, true) ~= nil, name .. " named in CRGroundFX")
    end
    check(fx:find("wadestep = {", 1, true) and fx:find("wadestomp = {", 1, true), "CRGroundFX kinds exist")
end

if #failures > 0 then
    for _, m in ipairs(failures) do realPrint("FAIL: " .. m) end
    os.exit(1)
end
realPrint("WADE STEP OK (" .. assertions .. " assertions)")
