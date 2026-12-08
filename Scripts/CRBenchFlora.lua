-- crbench scenery: fixed tables from Tools/MissionBuild/Build-CrbenchFlora.py (CRBenchSites.lua), built once.
--   * Solid trees: BuildObject once each (team 0 plants, the c17frst ODFs of misn17). No streaming, no per-frame work.
--   * Undergrowth and water: EXU StaticGeometry batches, the same meshes and materials as CRJungle17, created once.
-- Nothing here reads the clock or the frame rate, so every run places exactly the same things.
local Flora = {}

local WIND_MATERIALS = {"CR17/GroundWindCold", "CR17/FlowerWind", "CR17/FlowerTallWind", "CR17/CutoutCaster/FlowerTallWind",
    "CR17/ForestBranch1Wind", "CR17/ForestBranch2Wind", "CR17/CutoutCaster/ForestBranch1Wind",
    "CR17/CutoutCaster/ForestBranch2Wind"}

local function Valid(h) return h ~= nil and h ~= 0 and IsValid(h) end

-- Solid trees are drawn through StaticGeometry: 420 tree entities cost 1.7 ms a frame as separate
-- batches, 0.76 ms as 4 batches with their objects kept for collision (GOG A/B). A tree that dies
-- is dropped from its batch, so no mesh is left standing where it fell.
local TREE_OPTIONS = {regionDimensions = {x = 1024, y = 256, z = 1024}, renderingDistance = 1000,
    castShadows = false, visible = true}
local trees = {}       -- index -> {odf, position, yaw, handle, gone}
local treeBatches = {} -- odf -> geometry name
local treeExu, treeTick = nil, 0

-- Returns the handles of the solid trees (the caller exempts them from KillStuff).
function Flora.BuildTrees(sites)
    local handles = {}
    trees, treeBatches, treeExu = {}, {}, nil
    for _, t in ipairs(sites.trees) do
        local h = BuildObject(t.odf, 0, SetVector(t.position[1], t.position[2], t.position[3]))
        if Valid(h) then
            handles[#handles + 1] = h
            trees[#trees + 1] = {odf = t.odf, position = t.position, yaw = t.yaw or 0, handle = h}
        end
    end
    return handles
end

local function BuildTreeBatch(exu, odf)
    local name = "CRBench/Trees/" .. odf
    if treeBatches[odf] then pcall(exu.DestroyStaticGeometry, name) end
    local instances = {}
    for _, t in ipairs(trees) do
        if t.odf == odf and not t.gone then
            local p = t.position
            instances[#instances + 1] = {position = {x = p[1], y = p[2], z = p[3]}, yaw = t.yaw, scale = 1}
        end
    end
    treeBatches[odf] = name
    if #instances == 0 then return true end
    local options = {}
    for k, v in pairs(TREE_OPTIONS) do options[k] = v end
    return exu.CreateStaticGeometry(name, odf .. ".mesh", nil, instances, options) ~= nil
end

-- Hides the tree entities and draws them as one batch per ODF. False keeps the entities visible.
local function BuildTreeBatches(exu, origin)
    if #trees == 0 or type(exu.SetEntityVisible) ~= "function" then return true end
    TREE_OPTIONS.origin = origin
    local odfs, seen = {}, {}
    for _, t in ipairs(trees) do if not seen[t.odf] then seen[t.odf] = true; odfs[#odfs + 1] = t.odf end end
    for _, odf in ipairs(odfs) do
        if not BuildTreeBatch(exu, odf) then return false end
    end
    for _, t in ipairs(trees) do pcall(exu.SetEntityVisible, t.handle, false) end
    treeExu = exu
    return true
end

-- Called every frame; every 30th call drops dead trees from their batch.
function Flora.UpdateTrees()
    if not treeExu then return end
    treeTick = treeTick + 1
    if treeTick % 30 ~= 0 then return end
    local changed = {}
    for _, t in ipairs(trees) do
        if not t.gone and not (Valid(t.handle) and IsAlive(t.handle)) then t.gone = true; changed[t.odf] = true end
    end
    for odf in pairs(changed) do BuildTreeBatch(treeExu, odf) end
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
    if not BuildTreeBatches(exu, origin) then return false end
    -- Canopies and ground cover sway with CRWeather's wind, as in misn17.
    local ok, foliage = pcall(require, "CRFoliageWind")
    if ok and type(foliage) == "table" and type(foliage.Register) == "function" then
        for _, m in ipairs(WIND_MATERIALS) do pcall(foliage.Register, m, {slot = "emissive"}) end
    end
    return true
end

return Flora
