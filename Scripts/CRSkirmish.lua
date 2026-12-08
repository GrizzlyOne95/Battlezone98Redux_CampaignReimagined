-- CRSkirmish: aiCore for OpenShim's native single-player skirmish (OpenShim #1227).
--
-- OpenShim loads a stock strategy map (multstNN.bzn, MultSTMission) offline, spawns
-- the AI team's Recycler and runs its native AIP. When CR is installed, OpenShim
-- also serves Scripts/multstNN.lua (a stub that calls CRSkirmish.Install) to the
-- mission, so aiCore drives that AI team on top of the AIP. Without CR, nothing
-- here runs and the skirmish stays native-AIP only.
--
-- Modes (CRSkirmish.Mode):
--   "units" (default): the native AIP builds; aiCore only manages the units
--                      (tactical squads, special weapons, combat layer).
--   "full":            aiCore builds and manages everything. Needs the native
--                      AIP off ([Skirmish] AiPlan= empty in openshim.ini).
--
-- Single player only: Install does nothing in a network game.
local aiCore = require("aiCore")

local CRSkirmish = {}

CRSkirmish.Mode = "units"

local FACTION_BY_PREFIX = {
    a = aiCore.Factions.NSDF,
    s = aiCore.Factions.CCA,
    c = aiCore.Factions.CRA,
    b = aiCore.Factions.BDOG,
}

-- Off in "units" mode: the native AIP owns production and base building.
local PRODUCTION_KEYS = { "autoBuild", "manageBase", "manageFactories", "manageConstructor" }

local S = { aiTeam = nil, faction = nil, ready = false, nextScan = 0 }

local function Log(msg) print("[CRSkirmish] " .. msg) end

local function OdfName(h)
    local odf = GetOdf and GetOdf(h)
    if type(odf) ~= "string" then return nil end
    return string.lower(odf)
end

-- The first non-human team (2..15) that owns a Recycler, and its faction from the
-- ODF prefix (avrecy/svrecy/cvrecy/bvrecy). OpenShim spawns it during native Init.
local function FindAiTeam()
    for h in AllCraft() do
        local team = GetTeamNum(h)
        if team >= 2 and team <= 15 and GetClassLabel(h) == "recycler" and not aiCore.IsHumanCraft(h) then
            local odf = OdfName(h)
            local faction = odf and FACTION_BY_PREFIX[odf:sub(1, 1)]
            if faction then return team, faction, odf end
        end
    end
    return nil
end

local function Activate(team, faction, odf)
    local t = aiCore.AddTeam(team, faction)
    if CRSkirmish.Mode ~= "full" then
        for _, key in ipairs(PRODUCTION_KEYS) do t:SetConfig(key, false) end
    end
    aiCore.Bootstrap()
    S.aiTeam, S.faction, S.ready = team, faction, true
    Log(string.format("aiCore team %d faction %d (%s), mode %s", team, faction, odf or "?", CRSkirmish.Mode))
end

function CRSkirmish.Update()
    if not S.ready then
        local now = GetTime()
        if now < S.nextScan then return end
        S.nextScan = now + 1.0
        local team, faction, odf = FindAiTeam()
        if not team then return end
        Activate(team, faction, odf)
    end
    aiCore.Update()
end

function CRSkirmish.AddObject(h)
    if S.ready then aiCore.AddObject(h) end
end

function CRSkirmish.DeleteObject(h)
    if S.ready then aiCore.DeleteObject(h) end
end

function CRSkirmish.Save()
    return { aiTeam = S.aiTeam, faction = S.faction, ready = S.ready, mode = CRSkirmish.Mode },
        S.ready and aiCore.Save() or nil
end

function CRSkirmish.Load(state, aiData)
    state = type(state) == "table" and state or {}
    S.aiTeam, S.faction, S.nextScan = state.aiTeam, state.faction, 0
    CRSkirmish.Mode = state.mode or CRSkirmish.Mode
    S.ready = state.ready == true and aiData ~= nil
    if S.ready then aiCore.Load(aiData) end
end

-- Defines the mission callbacks. Called once from a multstNN.lua stub.
function CRSkirmish.Install()
    if type(IsNetGame) == "function" and IsNetGame() then
        Log("network game: not installed")
        return false
    end
    function Start() end
    function Update() CRSkirmish.Update() end
    function AddObject(h) CRSkirmish.AddObject(h) end
    function DeleteObject(h) CRSkirmish.DeleteObject(h) end
    function Save() return CRSkirmish.Save() end
    function Load(state, aiData) CRSkirmish.Load(state, aiData) end
    Log("installed")
    return true
end

return CRSkirmish
