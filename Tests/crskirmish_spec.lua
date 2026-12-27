-- Run from repository root: lua5.1 Tests/crskirmish_spec.lua
-- CRSkirmish with a mocked aiCore and world: AI team/faction detection,
-- "units" mode production switches, and the Save/Load round trip.
local fails = 0
local function check(cond, label)
  if not cond then fails = fails + 1 end
  print((cond and "PASS " or "FAIL ") .. label)
end

local calls, config = {}, {}
local fakeTeam = { SetConfig = function(_, k, v) config[k] = v end }
package.loaded.aiCore = {
    SafeStep = function(_, fn, ...) return fn(...) end,
    AsViewer = function(_, fn, ...) return fn(...) end,
  Factions = { NSDF = 1, CCA = 2, CRA = 3, BDOG = 4 },
  IsHumanCraft = function(h) return h.human end,
  AddTeam = function(team, faction) calls.addTeam = { team, faction }; return fakeTeam end,
  Bootstrap = function() calls.bootstrap = (calls.bootstrap or 0) + 1 end,
  Update = function() calls.update = (calls.update or 0) + 1 end,
  AddObject = function() calls.add = (calls.add or 0) + 1 end,
  DeleteObject = function() end,
  Save = function() return "AI" end,
  Load = function(d) calls.load = d end,
}

local applied = {}
package.loaded.DiffUtils = {
  ApplyAiCoreDifficulty = function(_, role, team, level) applied[team] = { role, level } end,
}

package.loaded.aiGadgets = { Update = function() end }
package.loaded.aiRush = { Update = function() end }
package.loaded.aiMarch = { Update = function() end }
package.loaded.aiCommander = { Update = function() end, BeforeSave = function() end }

local world, now = {}, 0
function AllCraft() local i = 0; return function() i = i + 1; return world[i] end end
function GetTeamNum(h) return h.team end
function GetClassLabel(h) return h.class end
function GetOdf(h) return h.odf end
function GetTime() return now end
function IsNetGame() return false end

local S = dofile("Scripts/CRSkirmish.lua")
check(S.Install() == true and type(Update) == "function", "Install defines callbacks offline")

world = { { team = 1, class = "recycler", odf = "avrecy.odf" } }
Update()
check(calls.addTeam == nil and calls.update == nil, "no AI recycler yet: waits")

world[2] = { team = 2, class = "recycler", odf = "CVRECY.odf" }
now = 0.5; Update()
check(calls.addTeam == nil, "rescans at most once per second")
now = 1.0; Update()
check(calls.addTeam and calls.addTeam[1] == 2 and calls.addTeam[2] == 3, "team 2 detected as CRA")
check(calls.bootstrap == 1 and calls.update == 1, "bootstrap once, then update")
check(config.autoBuild == false and config.manageBase == false and config.manageFactories == false
  and config.manageConstructor == false, "units mode turns production off")

check(config.autoManage == true and config.nativePlan == true, "units mode runs squads beside the native plan")

local state, ai = Save()
check(state.teams[2] and state.teams[2].faction == 3 and state.ready == true and ai == "AI",
  "save carries team and aiCore data")
Load(state, ai)
check(calls.load == "AI", "load restores aiCore")
calls.addTeam = nil
world[3] = { team = 3, class = "recycler", odf = "bvrecy.odf" }
now = 100; Update()
check(calls.addTeam == nil, "no new teams picked up after a load")
-- a save from the single-team version
Load({ aiTeam = 2, faction = 2, ready = true, mode = "units" }, "AI")
local st = Save()
check(st.teams[2] and st.teams[2].faction == 2, "old single-team save loads")

-- two AI teams, per-team difficulty from the ini
local added, bootstraps = {}, 0
package.loaded.aiCore.AddTeam = function(team, faction) added[#added + 1] = { team, faction }; return fakeTeam end
package.loaded.aiCore.Bootstrap = function() bootstraps = bootstraps + 1 end
local diffs = S.DifficultiesFromIni("[Skirmish]\nAiDifficulty=4\nAi2=ally\nAi2Team=5\nAi2Difficulty=0\n")
check(diffs[2] == 4 and diffs[5] == 0, "difficulties: AiTeam default 2, Ai2Team from ini")
check(S.DifficultiesFromIni("[Skirmish]\nAi2Difficulty=0\n")[3] == nil, "difficulties: second AI off, no Ai2 level")
local t1, t2 = S.TeamsFromIni("[Skirmish]\nAiTeam=3\nAi2=enemy\n")
check(t1 == 3 and t2 == 4, "teams: Ai2Team falls back to 4 when AiTeam is 3 (as OpenShim)")
local u1, u2 = S.TeamsFromIni(nil)
check(u1 == 2 and u2 == nil, "teams: no ini, team 2 only")
check(next(S.DifficultiesFromIni("[Skirmish]\nAiDifficulty=9\n")) == nil, "difficulties: out of range ignored")
local M = dofile("Scripts/CRSkirmish.lua")
M.Install("units", "[Skirmish]\nAi2=ally\n")
M.Load({ difficulty = { [2] = 4, [3] = 1 } }, nil)
world = { { team = 1, class = "recycler", odf = "avrecy.odf" }, { team = 3, class = "recycler", odf = "cvrecy.odf" },
  { team = 2, class = "recycler", odf = "svrecy.odf" } }
now = 200; Update()
check(#added == 2 and added[1][1] == 2 and added[2][1] == 3 and bootstraps == 1, "both AI teams, one bootstrap")
check(applied[2] and applied[2][2] == 4 and applied[3] and applied[3][2] == 1 and applied[3][1] == "enemy",
  "each team gets its own difficulty")
world[4] = { team = 4, class = "recycler", odf = "svrecy.odf" }
now = 210; Update()
check(#added == 2, "a map's other AI team (not configured) stays out")
-- second AI off: only the first AI team, as before
added = {}
local O = dofile("Scripts/CRSkirmish.lua")
O.Install("units", "[Skirmish]\nAi2=off\n")
now = 300; Update()
check(#added == 1 and added[1][1] == 2, "second AI off: team 2 only")

-- ini parsing
local ini = "[Graphics]\nAiMode = units\n[Skirmish] ; picker\r\nEnabled = 1\nAIMODE = full ; comment\n"
check(S.IniValue(ini, "Skirmish", "AiMode") == "full", "IniValue: section, case, comment, CRLF")
check(S.IniValue(ini, "Skirmish", "Missing") == nil, "IniValue: absent key")

-- "full": whole brain on, strategy set, perimeter once the Recycler is deployed
local fullCfg, strategy, perimeter = {}, nil, nil
local fullTeam = {
  SetConfig = function(_, k, v) fullCfg[k] = v end,
  SetStrategy = function(_, s) strategy = s end,
  PlanDefensivePerimeter = function(_, p, tw) perimeter = { p, tw } end,
}
package.loaded.aiCore.AddTeam = function(team) package.loaded.aiCore.ActiveTeams[team] = fullTeam; return fullTeam end
package.loaded.aiCore.ActiveTeams = {}
local deployed = false
function GetRecyclerHandle() return world[2] end
function IsValid(h) return h ~= nil end
function IsDeployed() return deployed end
local F = dofile("Scripts/CRSkirmish.lua")
F.Install("full")
now = 10; Update()
check(strategy == "Balanced" and fullCfg.autoManage == true and fullCfg.autoBuild == true
  and fullCfg.requireConstructorFirst == true, "full: strategy and whole brain on")
check(perimeter == nil, "full: no perimeter before the Recycler deploys")
deployed = true; Update()
check(perimeter and perimeter[1] == 2 and perimeter[2] == 2, "full: perimeter planned after deploy")
perimeter = nil; Update()
check(perimeter == nil, "full: perimeter planned once")

-- Native skirmish has no Environment.lua update loop, so its map fog must end
-- at or before the terrain visibility horizon.
local fogWrites = {}
-- exu.GetFog names its range start and ending.
local currentFog = { r = 0, g = 0, b = 0, start = 175, ending = 540 }
package.loaded.exu = {
  GetFog = function() return currentFog end,
  SetFog = function(r, g, b, fogStart, fogEnd)
    fogWrites[#fogWrites + 1] = { r, g, b, fogStart, fogEnd }
    currentFog = { r = r, g = g, b = b, start = fogStart, ending = fogEnd }
  end,
}
function GetMapTRNFilename() return "multst01.trn" end
function OpenODF(name) return name end
function GetODFFloat(_, section, key, default)
  if section == "NormalView" and key == "VisibilityRange" then return 250 end
  return default
end
local Fog = dofile("Scripts/CRSkirmish.lua")
Fog.Install("aip")
Start()
check(#fogWrites == 1 and fogWrites[1][5] == 250,
  "fog end 540 m is clamped to the map's 250 m terrain horizon")
check(math.abs(fogWrites[1][4] - (175 * 250 / 540)) < 0.01,
  "fog start scales with the clamped range")
currentFog = { r = 0, g = 0, b = 0, start = 175, ending = 540 }
now = 301.0; Update()
check(#fogWrites == 2 and fogWrites[2][5] == 250,
  "skirmish update reapplies the clamp if a later writer extends fog")

-- AiWreckers: on unless the ini says 0; off wins over difficulty and "full"
check(S.WreckersFromIni(nil) and S.WreckersFromIni("[Skirmish]\nAiWreckers = 1\n")
  and S.WreckersFromIni("[Skirmish]\nAiWreckers =\n"), "wreckers: absent, empty or 1 is on")
check(not S.WreckersFromIni("[Skirmish]\nAiWreckers = 0 ; none\n"), "wreckers: 0 is off")
package.loaded.DiffUtils.ApplyAiCoreDifficulty = function(t) t:SetConfig("enableWreckers", true) end
fakeTeam.SetStrategy = function() end
package.loaded.aiCore.AddTeam = function() return fakeTeam end
world = { { team = 2, class = "recycler", odf = "svrecy.odf" } }
local function wreckerConfig(mode, value)
  for k in pairs(config) do config[k] = nil end
  local W = dofile("Scripts/CRSkirmish.lua")
  W.Install(mode, "[Skirmish]\nAiDifficulty=4\nAiWreckers=" .. value .. "\n")
  now = now + 10; Update()
  return config.enableWreckers, config.enableArmorySuicide
end
for _, mode in ipairs({ "units", "full" }) do
  local wreck, suicide = wreckerConfig(mode, 0)
  check(wreck == false and suicide == false, mode .. ": AiWreckers 0 turns both wrecker attacks off")
  wreck, suicide = wreckerConfig(mode, 1)
  check(wreck == true and suicide == nil, mode .. ": AiWreckers 1 changes nothing")
end

-- aiCore's scrap bonus: CRSkirmish pays it in "units" (base management is off,
-- so aiCore does not); in "full" aiCore pays it itself.
local boosts = 0
local boostTeam = { SetConfig = function() end, SetStrategy = function() end,
  PlanDefensivePerimeter = function() end,
  UpdateResourceBoosting = function() boosts = boosts + 1 end }
package.loaded.aiCore.AddTeam = function(team)
  package.loaded.aiCore.ActiveTeams = { [team] = boostTeam }; return boostTeam end
local function boostsIn(mode)
  boosts, boostTeam.resourceBoostLevel = 0, nil
  dofile("Scripts/CRSkirmish.lua").Install(mode, "[Skirmish]\nAi2=off\nAiDifficulty=2\n")
  now = now + 10; Update()
  return boosts
end
local keepRecycler = GetRecyclerHandle
GetRecyclerHandle = function() return {} end
check(boostsIn("units") == 1, "units: the AI team gets its scrap bonus")
check(boostTeam.resourceBoostLevel == 2, "units: the bonus follows the AI's own difficulty")
check(boostsIn("full") == 0, "full: the scrap bonus is left to aiCore")
check(boostTeam.resourceBoostLevel == 2, "full: the bonus follows the AI's own difficulty")
GetRecyclerHandle = function() return nil end
check(boostsIn("units") == 0, "units: no scrap bonus once the Recycler is gone")
GetRecyclerHandle = keepRecycler

-- "strategy": the whole brain, under the player's rules, even on Very Hard
check(S.ModeFromIni("[Skirmish]\nAiMode = strategy\n") == "strategy", "strategy: read from the ini")
package.loaded.DiffUtils.ApplyAiCoreDifficulty = function(t)
  t:SetConfig("enableParatroopers", true); t:SetConfig("resourceBoost", true)
  t:SetConfig("unitCaps", { tank = 16, scavenger = 9 }); t:SetConfig("scavengerCount", 6)
end
package.loaded.aiCore.AddTeam = function() return fakeTeam end
local function activate(mode)
  for k in pairs(config) do config[k] = nil end
  dofile("Scripts/CRSkirmish.lua").Install(mode, "[Skirmish]\nAiDifficulty=4\n")
  now = now + 10; Update()
end
local commander, built = nil, {}
fakeTeam.SetCommander = function(_, h) commander = h end
package.loaded.aiCore.Units = setmetatable({}, { __index = function() return { tank = "testtank" } end })
IsValid = function(h) return h ~= nil end
IsPerson = function(h) return h.person == true end
GetRecyclerHandle = function(team) return { team = team } end
GetPosition = function() return {} end
GetPositionNear = function(p) return p end
BuildObject = function(odf, team) built[#built + 1] = { odf = odf, team = team }; return built[#built] end
activate("strategy")
check(#built == 1 and built[1].odf == "testtank" and commander == built[1],
  "strategy: the AI starts with one commander tank")
calls.add = 0
CreateObject({ person = true })
check(calls.add == 1, "strategy: an ejected pilot reaches aiCore through CreateObject")
CreateObject({})
check(calls.add == 1, "strategy: CreateObject leaves everything else to AddObject")
check(config.humanRules == true and config.autoBuild == true and config.autoManage == true,
  "strategy: whole brain on, player rules on")
check(config.enableParatroopers == false and config.enableArmorySuicide == false,
  "strategy: no free paratroopers or Armory attack")
check(config.unitCaps.tank == nil and config.unitCaps.scavenger == 5 and config.scavengerCount == 5
  and config.minScavengers == 4, "strategy: four to five scavengers, no other per-type cap")
activate("full")
check(config.humanRules == nil and config.enableParatroopers == true, "full: unchanged by strategy")
check(config.waitingOrdersTakeSlots == false, "full: waiting orders take no slot")
CreateObject({ person = true })
check(#built == 1 and calls.add == 1, "full: no commander tank, no ejected pilots")

-- "aip": aiCore stays off
calls.update = 0
local A = dofile("Scripts/CRSkirmish.lua")
A.Install("aip")
now = 20; Update()
check(calls.update == 0, "aip: aiCore never updates")

IsNetGame = function() return true end
check(dofile("Scripts/CRSkirmish.lua").Install() == false, "network game: not installed")

os.exit(fails == 0 and 0 or 1)
