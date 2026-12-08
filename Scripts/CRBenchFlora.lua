-- crbench scenery: fixed tables from Tools/MissionBuild/Build-CrbenchFlora.py (CRBenchSites.lua), built once.
--   * Solid trees: BuildObject once each (team 0 plants, the c17frst ODFs of misn17). No streaming, no per-frame work.
--   * Undergrowth and water: EXU StaticGeometry batches, the same meshes and materials as CRJungle17, created once.
-- Nothing here reads the clock or the frame rate, so every run places exactly the same things.
local Flora = {}

local WIND_MATERIALS = {"CR17/GroundWindCold", "CR17/FlowerWind", "CR17/FlowerTallWind", "CR17/CutoutCaster/FlowerTallWind",
    "CR17/ForestBranch1Wind", "CR17/ForestBranch2Wind", "CR17/CutoutCaster/ForestBranch1Wind",
    "CR17/CutoutCaster/ForestBranch2Wind"}

local function Valid(h) return h ~= nil and h ~= 0 and IsValid(h) end

-- Returns the handles of the solid trees (the caller exempts them from KillStuff).
function Flora.BuildTrees(sites)
    local handles = {}
    for _, t in ipairs(sites.trees) do
        local h = BuildObject(t.odf, 0, SetVector(t.position[1], t.position[2], t.position[3]))
        if Valid(h) then handles[#handles + 1] = h end
    end
    return handles
end

-- One-shot ground cover and water. Returns true once built (false: EXU not ready, try again later).
function Flora.BuildStatic(sites, exu)
    if type(exu) ~= "table" or type(exu.CreateStaticGeometry) ~= "function" then return false end
    local p = sites.water.position
    local origin = {x = p[1], y = 0, z = p[3]}
    for _, kind in ipairs({"streams", "pools", "cascade"}) do
        local w = sites.water[kind]
        local info = exu.CreateStaticGeometry("CRBench/" .. kind, w.mesh, nil,
            {{position = {x = p[1], y = p[2], z = p[3]}, scale = 1}},
            {origin = origin, regionDimensions = {x = 128, y = 256, z = 128},
             renderingDistance = kind == "pools" and 360 or 300, castShadows = false, visible = true})
        if not info then return false end
    end
    -- One StaticGeometry per mesh with 1024 m regions: the cost is per batch, not per triangle
    -- (GOG A/B, undergrowth alone: 64 m regions +20.7 ms/frame, 192 m +2.3, 1024 m +0.6).
    local groups, order = {}, {}
    for _, layer in ipairs(sites.layers) do
        local key = layer.mesh .. "|" .. (layer.distance or 260)
        local g = groups[key]
        if not g then
            g = {mesh = layer.mesh, distance = layer.distance or 260, instances = {}}
            groups[key] = g; order[#order + 1] = key
        end
        for _, q in ipairs(layer.instances) do
            g.instances[#g.instances + 1] = {position = {x = q[1], y = q[2], z = q[3]}, yaw = q[4], scale = q[5]}
        end
    end
    for i, key in ipairs(order) do
        local g = groups[key]
        local material = g.mesh:find("^cr17_mire_") and "CR17/GroundWindCold" or nil
        local info = exu.CreateStaticGeometry("CRBench/Ground/" .. i, g.mesh, material, g.instances,
            {origin = origin, regionDimensions = {x = 1024, y = 256, z = 1024},
             renderingDistance = g.distance, castShadows = false, visible = true})
        if not info then return false end
    end
    -- Canopies and ground cover sway with CRWeather's wind, as in misn17.
    local ok, foliage = pcall(require, "CRFoliageWind")
    if ok and type(foliage) == "table" and type(foliage.Register) == "function" then
        for _, m in ipairs(WIND_MATERIALS) do pcall(foliage.Register, m, {slot = "emissive"}) end
    end
    return true
end

return Flora
