-- Run from the repository root: lua5.1 Tools/MissionTests/Test-Misn09Vectors.lua
-- The engine returns positions as VECTOR_3D userdata, not tables. Prescott's platoon must still appear behind
-- the convoy on its route. Runs the spawn-point functions of Scripts/misn09cr.lua with both kinds of vector.
local file = assert(io.open("Scripts/misn09cr.lua", "rb"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()
local first = assert(source:find("-- The engine hands back VECTOR_3D userdata", 1, true))
local distance = assert(source:find("local function PlanarDistance", 1, true))
local last = assert(source:find("local function SpawnPrescott", 1, true))
local reader = source:sub(first, assert(source:find("-- Every living unit of the convoy", 1, true)) - 1)
local chunk = "local CONVOY_ROUTE, PRESCOTT_BEHIND_M = 'soviet_path', 250\nlocal M = { cut_off_geyser = 'geyser' }\n"
    .. "local function LivingConvoyUnits() return { 'unit' } end\n" .. reader .. source:sub(distance, last - 1)
    .. "\nStoreConvoyRear()\nreturn PrescottSpawnPoint()"

local store = setmetatable({}, { __mode = "k" })
local function Userdata(x, y, z)
    local u = newproxy(true)
    store[u] = { x = x, y = y, z = z }
    getmetatable(u).__index = function(t, k) return store[t][k] end
    return u
end
local function Table(x, y, z) return { x = x, y = y, z = z } end

for name, Vector in pairs({ userdata = Userdata, table = Table }) do
    SetVector = Vector
    GetPathPointCount = function() return 11 end -- the route runs towards -z
    GetPosition = function(what, point)
        if what == "soviet_path" then return Vector(1000, 0, 3000 - point * 200) end
        if what == "geyser" then return Vector(1000, 0, 1000) end
        return Vector(1000, 0, 1400)
    end
    GetFront = function() return Vector(0, 0, -1) end
    local x, z, dx, dz = assert(loadstring(chunk))()
    assert(math.abs(x - 1000) < 1 and math.abs(z - 1650) < 1, name .. ": 250 m behind the rear unit, got " .. x .. ", " .. z)
    assert(math.abs(dx) < 0.01 and math.abs(dz + 1) < 0.01, name .. ": facing along the route")
end
print("misn09 vectors: the platoon appears behind the convoy with engine vectors")
