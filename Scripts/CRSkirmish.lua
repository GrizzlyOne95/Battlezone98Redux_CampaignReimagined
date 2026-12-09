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
-- Every AI team OpenShim spawns (opponent, and an optional second AI that is an
-- ally or a second enemy) gets its own aiCore team. Per-team difficulty comes
-- from [Skirmish] AiDifficulty / Ai2Difficulty (0..4) for the teams named by
-- AiTeam / Ai2Team (defaults 2 / 3); absent keys follow the game difficulty.
-- OpenShim sets the alliances; aiCore picks enemies by alliance.
--
-- Single player only: Install does nothing in a network game.
local aiCore = require("aiCore")
local okDiff, DiffUtils = pcall(require, "DiffUtils")
if not okDiff then DiffUtils = nil end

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

-- openshim.ini text (<game>\openshim\ first, then the legacy root), or nil.
local function ReadIni()
    local okLib, bzfile = pcall(require, "bzfile")
    local root = (okLib and bzfile and bzfile.GetWorkingDirectory and bzfile.GetWorkingDirectory()) or "."
    for _, rel in ipairs({ "\\openshim\\openshim.ini", "\\openshim.ini" }) do
        local text = ReadFile(root .. rel)
        if text then return text end
    end
    return nil
end

-- [Skirmish] AiMode.
function CRSkirmish.ModeFromIni(text)
    local mode = string.lower(CRSkirmish.IniValue(text, "Skirmish", "AiMode") or "")
    return MODES[mode] and mode or "units"
end

-- team -> difficulty 0..4 from AiTeam/AiDifficulty and Ai2Team/Ai2Difficulty.
-- A team without a valid difficulty key is left out (game difficulty).
function CRSkirmish.DifficultiesFromIni(text)
    local out = {}
    local function add(teamKey, defaultTeam, diffKey)
        local team = tonumber(CRSkirmish.IniValue(text, "Skirmish", teamKey) or "") or defaultTeam
        local d = tonumber(CRSkirmish.IniValue(text, "Skirmish", diffKey) or "")
        if team and team >= 2 and team <= 15 and d and d >= 0 and d <= 4 then
            out[math.floor(team)] = math.floor(d)
        end
    end
    add("AiTeam", 2, "AiDifficulty")
    add("Ai2Team", 3, "Ai2Difficulty")
    return out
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

-- teams: team -> { faction, odf, perimeterPending }. Scans keep running for
-- SCAN_WINDOW s after the first team so a second AI is picked up too.
local SCAN_WINDOW = 30.0
local S = { teams = {}, ready = false, nextScan = 0, firstAt = nil, difficulty = {} }

local function Log(msg) print("[CRSkirmish] " .. msg) end

local function OdfName(h)
    local odf = GetOdf and GetOdf(h)
    if type(odf) ~= "string" then return nil end
    return string.lower(odf)
end

-- Non-human teams (2..15) that own a Recycler and are not yet active, with their
-- faction from the ODF prefix (avrecy/svrecy/cvrecy/bvrecy). OpenShim spawns them
-- during native Init.
local function FindNewAiTeams()
    local found, seen = {}, {}
    for h in AllCraft() do
        local team = GetTeamNum(h)
        if team >= 2 and team <= 15 and not S.teams[team] and not seen[team]
            and GetClassLabel(h) == "recycler" and not aiCore.IsHumanCraft(h) then
            local odf = OdfName(h)
            local faction = odf and FACTION_BY_PREFIX[odf:sub(1, 1)]
            if faction then
                seen[team] = true
                found[#found + 1] = { team = team, faction = faction, odf = odf }
            end
        end
    end
    table.sort(found, function(a, b) return a.team < b.team end)
    return found
end

local function Activate(team, faction, odf)
    local t = aiCore.AddTeam(team, faction)
    local level = S.difficulty[team]
    if level ~= nil and DiffUtils and DiffUtils.ApplyAiCoreDifficulty then
        DiffUtils.ApplyAiCoreDifficulty(t, "enemy", team, level)
    end
    local entry = { faction = faction, odf = odf, perimeterPending = false }
    if CRSkirmish.Mode == "full" then
        t:SetStrategy(FULL_STRATEGY)
        for key, value in pairs(FULL_CONFIG) do t:SetConfig(key, value) end
        -- Power and towers face the enemy base; planned once the Recycler is down.
        entry.perimeterPending = true
    else
        for _, key in ipairs(PRODUCTION_KEYS) do t:SetConfig(key, false) end
    end
    S.teams[team] = entry
    Log(string.format("aiCore team %d faction %d (%s), mode %s, difficulty %s", team, faction, odf or "?",
        CRSkirmish.Mode, level ~= nil and tostring(level) or "game"))
end

function CRSkirmish.Update()
    if CRSkirmish.Mode == "aip" then return end
    local now = GetTime()
    if (not S.ready or now - (S.firstAt or now) < SCAN_WINDOW) and now >= S.nextScan then
        S.nextScan = now + 1.0
        local found = FindNewAiTeams()
        for _, f in ipairs(found) do Activate(f.team, f.faction, f.odf) end
        if #found > 0 then
            aiCore.Bootstrap()
            S.ready = true
            S.firstAt = S.firstAt or now
        end
    end
    if not S.ready then return end
    for team, entry in pairs(S.teams) do
        if entry.perimeterPending then
            local recycler = GetRecyclerHandle(team)
            local t = aiCore.ActiveTeams and aiCore.ActiveTeams[team]
            if t and IsValid(recycler) and IsDeployed(recycler) then
                entry.perimeterPending = false
                t:PlanDefensivePerimeter(PERIMETER_POWERS, PERIMETER_TOWERS)
                Log(string.format("team %d defensive perimeter planned", team))
            end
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
    return { teams = S.teams, ready = S.ready, mode = CRSkirmish.Mode, difficulty = S.difficulty },
        S.ready and aiCore.Save() or nil
end

function CRSkirmish.Load(state, aiData)
    state = type(state) == "table" and state or {}
    S.teams = type(state.teams) == "table" and state.teams or {}
    if state.aiTeam then  -- saves from the single-team version
        S.teams[state.aiTeam] = { faction = state.faction, perimeterPending = state.perimeterPending == true }
    end
    S.difficulty = type(state.difficulty) == "table" and state.difficulty or S.difficulty
    S.nextScan, S.firstAt = 0, nil
    CRSkirmish.Mode = state.mode or CRSkirmish.Mode
    S.ready = state.ready == true and aiData ~= nil
    if S.ready then
        aiCore.Load(aiData)
        S.firstAt = -SCAN_WINDOW  -- no new teams after a load
    else
        S.teams = {}
    end
end

-- Defines the mission callbacks. Called once from a multstNN.lua stub.
-- mode: optional override (tests); otherwise [Skirmish] AiMode.
function CRSkirmish.Install(mode)
    if type(IsNetGame) == "function" and IsNetGame() then
        Log("network game: not installed")
        return false
    end
    local ini = ReadIni()
    CRSkirmish.Mode = (mode and MODES[mode]) and mode or (ini and CRSkirmish.ModeFromIni(ini)) or "units"
    S.difficulty = ini and CRSkirmish.DifficultiesFromIni(ini) or {}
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
