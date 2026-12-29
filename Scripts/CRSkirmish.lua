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
--   "units" (default, "Dynamic" on the Skirmish screen): the native AIP builds.
--                      aiCore groups the units into squads that attack and
--                      defend, and adds special weapons and the combat layer.
--                      The AIP keeps the units that are in no squad.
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
local Commander = require("aiCommander")
local March = require("aiMarch")
local Gadgets = require("aiGadgets")
local Rush = require("aiRush")
Commander.WantsThumper = Gadgets.WantsThumper
local okExu, exu = pcall(require, "exu")
if not okExu or type(exu) ~= "table" then exu = nil end
local okDiff, DiffUtils = pcall(require, "DiffUtils")
if not okDiff then DiffUtils = nil end

local CRSkirmish = {}

CRSkirmish.Mode = "units"
-- OpenShim looks for "strategy = true" in this file before it offers the mode.
local MODES = { aip = true, units = true, full = true, strategy = true }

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

-- The AI teams OpenShim spawns, resolved as skirmish.cpp LoadConfig does:
-- AiTeam (2..15, default 2); Ai2Team (default 3, never AiTeam) only when
-- Ai2 is "ally" or "enemy". text may be nil (defaults).
function CRSkirmish.TeamsFromIni(text)
    local function int(key)
        local v = tonumber(CRSkirmish.IniValue(text, "Skirmish", key) or "")
        return v and math.floor(v) or nil
    end
    local aiTeam = int("AiTeam")
    if not aiTeam or aiTeam < 2 or aiTeam > 15 then aiTeam = 2 end
    local ai2 = string.lower(CRSkirmish.IniValue(text, "Skirmish", "Ai2") or "")
    local ai2Team = nil
    if ai2 == "ally" or ai2 == "enemy" then
        ai2Team = int("Ai2Team")
        if not ai2Team or ai2Team < 2 or ai2Team > 15 or ai2Team == aiTeam then
            ai2Team = (aiTeam == 3) and 4 or 3
        end
    end
    return aiTeam, ai2Team
end

-- team -> difficulty 0..4 from AiDifficulty / Ai2Difficulty for those teams.
-- A team without a valid difficulty key is left out (game difficulty).
function CRSkirmish.DifficultiesFromIni(text)
    local out = {}
    local aiTeam, ai2Team = CRSkirmish.TeamsFromIni(text)
    local function add(team, diffKey)
        local d = tonumber(CRSkirmish.IniValue(text, "Skirmish", diffKey) or "")
        if team and d and d >= 0 and d <= 4 then out[team] = math.floor(d) end
    end
    add(aiTeam, "AiDifficulty")
    add(ai2Team, "Ai2Difficulty")
    return out
end

-- [Skirmish] AiWreckers: 0 = the AI never builds Day Wreckers. Absent = on.
function CRSkirmish.WreckersFromIni(text)
    local v = tonumber(CRSkirmish.IniValue(text, "Skirmish", "AiWreckers") or "")
    return v == nil or v ~= 0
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
    waitingOrdersTakeSlots = false, -- a long list of queued scouts must not keep tanks from being built
    armyFirst = true,               -- tanks before the HQ, mines and a third gun tower
    squadMarch = true,              -- squads arrive together instead of one by one
    killProducers = true,           -- attacks go for the Recycler and Factory first
    attackForceMargin = 0.5,        -- wait for a clear advantage after each attack
    forwardOutposts = true,         -- fortified point toward the enemy base
}
-- "strategy" (Strategy Simulator): FULL_CONFIG, then the player's own rules. The ten slots per
-- group replace the difficulty's per-type caps; a player keeps four or five scavengers.
local STRATEGY_CONFIG = {
    humanRules = true,
    enableParatroopers = false,
    enableArmorySuicide = false,    -- it needs 60 free scrap
    unitCaps = { scavenger = 5 },
    scavengerCount = 5,
    scrapHotspotMaxExtraScavengers = 0,
}
local STRATEGY_MIN_SCAVENGERS = 4
-- Advanced only: combat units allowed at once, as this many more than the difficulty's tank cap and
-- never under a player's ten (Medium 14, Hard 18, Very Hard 22). The native plans have no such limit.
local FULL_ARMY_OVER_TANKS = 6
local FULL_STRATEGY = "Balanced"  -- aiCore rotates strategies from here every 180 s
local PERIMETER_POWERS, PERIMETER_TOWERS = 2, 2

-- teams: team -> { faction, odf, perimeterPending }. Scans keep running for
-- SCAN_WINDOW s after the first team so a second AI is picked up too.
local SCAN_WINDOW = 30.0
local S = {
    teams = {}, ready = false, nextScan = 0, firstAt = nil,
    difficulty = {}, allowed = { [2] = true },
    fogHorizon = nil, nextFogCheck = 0.0, fogClampLogged = false,
}

local function Log(msg) print("[CRSkirmish] " .. msg) end

-- Campaign missions run Environment.lua, which clamps its final fog range to
-- the terrain horizon. Native skirmish maps do not start that system, so keep
-- their map fog from extending past the terrain renderer's VisibilityRange.
local function ReadTerrainFogHorizon()
    if type(GetMapTRNFilename) ~= "function" or type(OpenODF) ~= "function"
        or type(GetODFFloat) ~= "function" then
        return nil
    end

    local okName, name = pcall(GetMapTRNFilename)
    if not okName or type(name) ~= "string" or name == "" then return nil end
    local okTrn, trn = pcall(OpenODF, name)
    if not okTrn or not trn then return nil end

    local okRange, range = pcall(GetODFFloat, trn, "NormalView", "VisibilityRange", 0)
    if okRange then
        range = tonumber(range)
        if range and range > 1.0 then return range end
    end

    -- Match Environment.lua's fallback for maps without VisibilityRange.
    local okFog, fogEnd = pcall(GetODFFloat, trn, "NormalView", "FogEnd", 0)
    if okFog then
        fogEnd = tonumber(fogEnd)
        if fogEnd and fogEnd > 1.0 then return fogEnd end
    end
    return nil
end

local function ClampFogToTerrainHorizon()
    local now = (type(GetTime) == "function" and tonumber(GetTime())) or 0.0
    if now < S.nextFogCheck then return false end
    S.nextFogCheck = now + 1.0

    if not S.fogHorizon then
        S.fogHorizon = ReadTerrainFogHorizon()
    end
    local horizon = S.fogHorizon
    if not horizon or not exu or type(exu.GetFog) ~= "function"
        or type(exu.SetFog) ~= "function" then
        return false
    end

    local okFog, fog = pcall(exu.GetFog)
    if not okFog or type(fog) ~= "table" then return false end
    local r, g, b = tonumber(fog.r), tonumber(fog.g), tonumber(fog.b)
    local start = tonumber(fog.start or fog.fogStart)
    local ending = tonumber(fog.ending or fog.fogEnd or fog["end"])
    if not r or not g or not b or not start or not ending or ending <= horizon then
        return false
    end

    -- Preserve the ramp's shape while making the terrain cutoff fully fogged.
    local clampedStart = math.min(horizon * 0.99, start * horizon / ending)
    local okSet = pcall(exu.SetFog, r, g, b, clampedStart, horizon)
    if not okSet then return false end
    if not S.fogClampLogged then
        Log(string.format("fog end %.1f m exceeds terrain horizon %.1f m; clamped", ending, horizon))
        S.fogClampLogged = true
    end
    return true
end

local function OdfName(h)
    local odf = GetOdf and GetOdf(h)
    if type(odf) ~= "string" then return nil end
    return string.lower(odf)
end

-- The configured AI teams (S.allowed: AiTeam, and Ai2Team when a second AI is
-- on; a map's other pre-placed AI teams stay out) that own a non-human
-- Recycler and are not yet active, with their
-- faction from the ODF prefix (avrecy/svrecy/cvrecy/bvrecy). OpenShim spawns them
-- during native Init.
local function FindNewAiTeams()
    local found, seen = {}, {}
    for h in AllCraft() do
        local team = GetTeamNum(h)
        if S.allowed[team] and not S.teams[team] and not seen[team]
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

-- A player starts with a tank and a Recycler, so each Strategy Simulator AI does too.
local COMMANDER_DISTANCE_MIN, COMMANDER_DISTANCE_MAX = 25.0, 45.0
local function SpawnCommander(t, team, faction)
    local recycler = GetRecyclerHandle(team)
    local units = aiCore.Units[faction]
    if not IsValid(recycler) or not units or not units.tank then return nil end
    local where = GetPositionNear(GetPosition(recycler), COMMANDER_DISTANCE_MIN, COMMANDER_DISTANCE_MAX)
    local tank = BuildObject(units.tank, team, where)
    if not IsValid(tank) then
        Log(string.format("team %d got no commander tank", team))
        return nil
    end
    t:SetCommander(tank)
    Log(string.format("team %d commander tank %s", team, units.tank))
    return tank
end

local function Activate(team, faction, odf)
    local t = aiCore.AddTeam(team, faction)
    local level = S.difficulty[team]
    if level ~= nil and DiffUtils and DiffUtils.ApplyAiCoreDifficulty then
        DiffUtils.ApplyAiCoreDifficulty(t, "enemy", team, level)
    end
    local entry = { faction = faction, odf = odf, perimeterPending = false }
    if CRSkirmish.Mode == "full" or CRSkirmish.Mode == "strategy" then
        t:SetStrategy(FULL_STRATEGY)
        for key, value in pairs(FULL_CONFIG) do t:SetConfig(key, value) end
        -- Economy first, as the native AIPs do: turrets and scouts wait for the
        -- difficulty's scavenger count (DiffUtils: 2..6).
        t:SetConfig("minScavengers", (t.Config and t.Config.scavengerCount) or 4)
        if CRSkirmish.Mode == "strategy" then
            for key, value in pairs(STRATEGY_CONFIG) do
                if type(value) == "table" then  -- never share a table between two AI teams
                    local copy = {}
                    for k, v in pairs(value) do copy[k] = v end
                    value = copy
                end
                t:SetConfig(key, value)
            end
            t:SetConfig("minScavengers", STRATEGY_MIN_SCAVENGERS)
        else
            local tanks = t.Config and t.Config.unitCaps and t.Config.unitCaps.tank or 0
            t:SetConfig("naturalProducerUnitClamp",
                { offense = math.max(10, tanks + FULL_ARMY_OVER_TANKS), defense = 10, utility = 10 })
        end
        -- Power and towers face the enemy base; planned once the Recycler is down.
        entry.perimeterPending = true
    else
        for _, key in ipairs(PRODUCTION_KEYS) do t:SetConfig(key, false) end
        t:SetConfig("autoManage", true)
        t:SetConfig("nativePlan", true)
    end
    -- Last: the difficulty (Hard and up) and FULL_CONFIG both turn wreckers on.
    if not S.wreckers then
        t:SetConfig("enableWreckers", false)
        t:SetConfig("enableArmorySuicide", false)
    end
    S.teams[team] = entry
    if CRSkirmish.Mode == "strategy" then SpawnCommander(t, team, faction) end
    Log(string.format("aiCore team %d faction %d (%s), mode %s, difficulty %s%s", team, faction, odf or "?",
        CRSkirmish.Mode, level ~= nil and tostring(level) or "game", S.wreckers and "" or ", no wreckers"))
end

function CRSkirmish.Update()
    ClampFogToTerrainHorizon()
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
        local t = aiCore.ActiveTeams and aiCore.ActiveTeams[team]
        -- The scrap bonus follows the AI's own difficulty, not the game's.
        if t then t.resourceBoostLevel = S.difficulty[team] end
        -- aiCore pays its periodic scrap and pilot bonus (Medium and up) only to
        -- teams whose base it manages. "units" turns that off for the AIP, so pay
        -- it here: far from scrap (Duel) the AIP otherwise stops building for minutes.
        if CRSkirmish.Mode == "units" and t and t.UpdateResourceBoosting
            and IsValid(GetRecyclerHandle(team)) then
            t:UpdateResourceBoosting()
        end
        if entry.perimeterPending then
            local recycler = GetRecyclerHandle(team)
            if t and IsValid(recycler) and IsDeployed(recycler) then
                entry.perimeterPending = false
                t:PlanDefensivePerimeter(PERIMETER_POWERS, PERIMETER_TOWERS)
                Log(string.format("team %d defensive perimeter planned", team))
            end
        end
    end
    aiCore.Update()
    if CRSkirmish.Mode == "full" then
        for team in pairs(S.teams) do
            local t = aiCore.ActiveTeams and aiCore.ActiveTeams[team]
            if t then aiCore.SafeStep("Squad march", aiCore.AsViewer, t, March.Update, t) end
        end
    elseif CRSkirmish.Mode == "strategy" then
        for team in pairs(S.teams) do
            local t = aiCore.ActiveTeams and aiCore.ActiveTeams[team]
            -- Each AI acts on what its own side has seen (aiCore's fog of war).
            if t then
                for _, module in ipairs({ Commander, March, Gadgets, Rush }) do
                    aiCore.SafeStep("Strategy module", aiCore.AsViewer, t, module.Update, t)
                end
            end
        end
    end
end

function CRSkirmish.AddObject(h)
    if S.ready then aiCore.AddObject(h) end
end

-- The game calls only CreateObject, not AddObject, for a pilot that ejects. It is not ready yet
-- at that moment (independence 0), so aiCore adds it on a next update.
function CRSkirmish.CreateObject(h)
    if S.ready and CRSkirmish.Mode == "strategy" and IsValid(h) and IsPerson(h) then aiCore.AddObject(h) end
end

function CRSkirmish.DeleteObject(h)
    if S.ready then aiCore.DeleteObject(h) end
end

function CRSkirmish.Save()
    for team in pairs(S.teams) do
        if aiCore.ActiveTeams and aiCore.ActiveTeams[team] then Commander.BeforeSave(aiCore.ActiveTeams[team]) end
    end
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
    for team in pairs(S.teams) do S.allowed[team] = true end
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
-- iniText: optional openshim.ini text (tests); otherwise read from disk.
function CRSkirmish.Install(mode, iniText)
    if type(IsNetGame) == "function" and IsNetGame() then
        Log("network game: not installed")
        return false
    end
    aiCore.WingmanHelp = false -- a campaign help; a skirmish player gets no edge over the AI
    local ini = iniText or ReadIni()
    CRSkirmish.Mode = (mode and MODES[mode]) and mode or (ini and CRSkirmish.ModeFromIni(ini)) or "units"
    S.difficulty = ini and CRSkirmish.DifficultiesFromIni(ini) or {}
    S.wreckers = CRSkirmish.WreckersFromIni(ini)
    Commander.SHOTS_INHERIT = ini ~= nil
        and tonumber(CRSkirmish.IniValue(ini, "SinglePlayer", "OrdnanceVelocityInheritance") or "") == 1
    local aiTeam, ai2Team = CRSkirmish.TeamsFromIni(ini)
    S.allowed = { [aiTeam] = true }
    if ai2Team then S.allowed[ai2Team] = true end
    function Start() ClampFogToTerrainHorizon() end
    function Update() CRSkirmish.Update() end
    function AddObject(h) CRSkirmish.AddObject(h) end
    function CreateObject(h) CRSkirmish.CreateObject(h) end
    function DeleteObject(h) CRSkirmish.DeleteObject(h) end
    function Save() return CRSkirmish.Save() end
    function Load(state, aiData) CRSkirmish.Load(state, aiData) end
    Log("installed, AI mode " .. CRSkirmish.Mode)
    return true
end

return CRSkirmish
