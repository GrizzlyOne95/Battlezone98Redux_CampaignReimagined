-- crwalk.lua
-- Walk-in buildings playground (test map): every building with an interior on
-- level ground, no enemies, no goals. Hop out and walk in.
local RequireFix = require("crreqfix")
RequireFix.Initialize({ "campaignReimagined", "3686673790" })

local BUILDINGS = {
    { "abbarr", "NSDF Barracks" },
    { "abcafe", "NSDF Cafeteria" },
    { "abhqcp", "NSDF Command Tower" },
    { "abmbld", "NSDF Field HQ" },
    { "absupp", "NSDF Supply Depot" },
    { "bbbarr", "Black Dog Barracks" },
    { "bbcafe", "Black Dog Cafeteria" },
    { "bbhqcp", "Black Dog Command Tower" },
    { "bbmbld", "Black Dog Field HQ" },
    { "bbsupp", "Black Dog Supply Depot" },
    { "sbbarr", "CCA Barracks" },
    { "sbcafe", "CCA Cafeteria" },
    { "sbhqcp", "CCA Command Tower" },
    { "sbhang", "CCA Hangar" },
    { "sbsupp", "CCA Supply Depot" },
    { "cbcafe", "CRA Cafeteria" },
    { "cbsupp", "CRA Supply Depot" },
    { "cbhang", "CRA Hangar" },
    { "abcomog", "OG Comm Tower" },
    { "sblpad", "CCA Launch Pad" },
    { "abhang", "NSDF Hangar" },
    { "bbhang", "Black Dog Hangar" },
    { "sbmbld", "CCA Field HQ" },
    { "cbbarr", "CRA Barracks" },
    { "cbmbld", "CRA Field HQ" },
}
local X, Z, PITCH, PER_ROW = 2990, 99990, 120, 5

local function Ground(x, z)
    return (GetTerrainHeightAndNormal(SetVector(x, 0, z)))
end

function Start()
    local px, pz = X + 180, Z + 60
    SetPosition(GetPlayerHandle(), SetVector(px, Ground(px, pz) + 2, pz))
    for i, b in ipairs(BUILDINGS) do
        local x = X + ((i - 1) % PER_ROW) * PITCH
        local z = Z + math.floor((i - 1) / PER_ROW) * PITCH
        local h = BuildObject(b[1], 1, SetMatrix(0, 1, 0, 1, 0, 0, 0, 0, 1, x, Ground(x, z), z))
        print("[PLAYGROUND] " .. b[1] .. " " .. tostring(IsValid(h)))
        local nav = BuildObject("apcamr", 1, SetVector(x + 30, Ground(x + 30, z + 35), z + 35))
        SetName(nav, b[2])
    end
end

function Update() end
