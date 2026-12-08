-- CRSkirmish: aiCore for OpenShim's native single-player skirmish (OpenShim #1227).
--
-- OpenShim loads a stock strategy map (multstNN.bzn, MultSTMission) offline, spawns
-- the AI team's Recycler and runs its native AIP. When CR is installed, OpenShim
-- also serves Scripts/multstNN.lua (a stub that calls CRSkirmish.Install) to the
-- mission, so aiCore drives that AI team on top of the AIP. Without CR, nothing
-- here runs and the skirmish stays native-AIP only.
--
-- Modes, from openshim.ini [Skirmish] AiMode (OpenShim reads the same key):
--   "aip":             native AIP only; aiCore stays off.
--   "units" (default): the native AIP builds; aiCore only manages the units
--                      (tactical squads, special weapons, combat layer).
--   "full":            OpenShim sets no AIP; aiCore builds and manages
--                      everything (base, outposts, defenses, production, attacks).
--
-- Single player only: Install does nothing in a network game.
local aiCore = require("aiCore")

local CRSkirmish = {}

CRSkirmish.Mode = "units"
local MODES = { aip = true, units = true, full = true }

local function ReadFile(path)
    if io and type(io.open) == "function" then
        local f = io.open(path, "rb")
        if f then
            local text = f:read("*a")
            f:close()
            return text
        end
    end
    local okLib, bzfile = pcall(require, "bzfile")
    if okLib and bzfile and type(bzfile.Open) == "function" then
        local ok, text = pcall(function()
            local h = bzfile.Open(path, "r")
            if not h then return nil end
            local chunks = {}
            while true do
                local chunk = h:Read(65536)
                if not chunk or chunk == "" then break end
                chunks[#chunks + 1] = chunk
            end
            h:Close()
            return table.concat(chunks)
        end)
        if ok then return text end
    end
    return nil
end

-- One key from an INI text: the first `key = value` inside [section]
-- (case-insensitive, `;` comments stripped). Exposed for the spec.
function CRSkirmish.IniValue(text, section, key)
    if type(text) ~= "string" then return nil end
    local inSection = false
    section, key = string.lower(section), string.lower(key)
    for line in string.gmatch(text .. "\n", "([^\r\n]*)\r?\n") do
        line = string.gsub(line, ";.*$", "")
        local name = string.match(line, "^%s*%[([^%]]+)%]")
        if name then
            inSection = string.lower(name) == section
        elseif inSection then
            local k, v = string.match(line, "^%s*([^=]-)%s*=%s*(.-)%s*$")
            if k and string.lower(k) == key then return v end
        end
    end
    return nil
end

-- [Skirmish] AiMode from openshim.ini (<game>\openshim\ first, then the legacy root).
local function ReadMode()
    local okLib, bzfile = pcall(require, "bzfile")
    local root = (okLib and bzfile and bzfile.GetWorkingDirectory and bzfile.GetWorkingDirectory()) or "."
    for _, rel in ipairs({ "\\openshim\\openshim.ini", "\\openshim.ini" }) do
        local text = ReadFile(root .. rel)
        if text then
            local mode = string.lower(CRSkirmish.IniValue(text, "Skirmish", "AiMode") or "")
            return MODES[mode] and mode or "units"
        end
    end
    return "units"
end

local FACTION_BY_PREFIX = {
    a = aiCore.Factions.NSDF,
    s = aiCore.Factions.CCA,
    c = aiCore.Factions.CRA,
    b = aiCore.Factions.BDOG,
}

-- Off in "units" mode: the native AIP owns production and base building.
local PRODUCTION_KEYS = { "autoBuild", "manageBase", "manageFactories", "manageConstructor" }

-- "full": the whole aiCore brain. Defaults leave squads/attacks (autoManage),
-- paratroopers and wreckers off, so a lone skirmish team turns them on here.
local FULL_CONFIG = {
    autoBuild = true,
    manageBase = true,
    manageFactories = true,
    manageConstructor = true,
    manageTacticalOrders = true,
    autoManage = true,              -- squads, attack waves, unit roles, retreat
    requireConstructorFirst = true, -- as the CR missions: a Constructor before units
    enableParatroopers = true,
    paratrooperChance = 20,
    enableWreckers = true,
    dynamicDefense = true,          -- towers/power where attacks reach the base
    forwardOutposts = true,         -- fortified point toward the enemy base
}
local FULL_STRATEGY = "Balanced"  -- aiCore rotates strategies from here every 180 s
local PERIMETER_POWERS, PERIMETER_TOWERS = 2, 2

local S = { aiTeam = nil, faction = nil, ready = false, nextScan = 0, perimeterPending = false }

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
    if CRSkirmish.Mode == "full" then
        t:SetStrategy(FULL_STRATEGY)
        for key, value in pairs(FULL_CONFIG) do t:SetConfig(key, value) end
        -- Power and towers face the enemy base; planned once the Recycler is down.
        S.perimeterPending = true
    else
        for _, key in ipairs(PRODUCTION_KEYS) do t:SetConfig(key, false) end
    end
    aiCore.Bootstrap()
    S.aiTeam, S.faction, S.ready = team, faction, true
    Log(string.format("aiCore team %d faction %d (%s), mode %s", team, faction, odf or "?", CRSkirmish.Mode))
end

function CRSkirmish.Update()
    if CRSkirmish.Mode == "aip" then return end
    if not S.ready then
        local now = GetTime()
        if now < S.nextScan then return end
        S.nextScan = now + 1.0
        local team, faction, odf = FindAiTeam()
        if not team then return end
        Activate(team, faction, odf)
    end
    if S.perimeterPending then
        local recycler = GetRecyclerHandle(S.aiTeam)
        local t = aiCore.ActiveTeams[S.aiTeam]
        if t and IsValid(recycler) and IsDeployed(recycler) then
            S.perimeterPending = false
            t:PlanDefensivePerimeter(PERIMETER_POWERS, PERIMETER_TOWERS)
            Log("defensive perimeter planned")
        end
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
    return { aiTeam = S.aiTeam, faction = S.faction, ready = S.ready, mode = CRSkirmish.Mode,
             perimeterPending = S.perimeterPending },
        S.ready and aiCore.Save() or nil
end

function CRSkirmish.Load(state, aiData)
    state = type(state) == "table" and state or {}
    S.aiTeam, S.faction, S.nextScan = state.aiTeam, state.faction, 0
    S.perimeterPending = state.perimeterPending == true
    CRSkirmish.Mode = state.mode or CRSkirmish.Mode
    S.ready = state.ready == true and aiData ~= nil
    if S.ready then aiCore.Load(aiData) end
end

-- Defines the mission callbacks. Called once from a multstNN.lua stub.
-- mode: optional override (tests); otherwise [Skirmish] AiMode.
function CRSkirmish.Install(mode)
    if type(IsNetGame) == "function" and IsNetGame() then
        Log("network game: not installed")
        return false
    end
    CRSkirmish.Mode = (mode and MODES[mode]) and mode or ReadMode()
    function Start() end
    function Update() CRSkirmish.Update() end
    function AddObject(h) CRSkirmish.AddObject(h) end
    function DeleteObject(h) CRSkirmish.DeleteObject(h) end
    function Save() return CRSkirmish.Save() end
    function Load(state, aiData) CRSkirmish.Load(state, aiData) end
    Log("installed, AI mode " .. CRSkirmish.Mode)
    return true
end

return CRSkirmish
