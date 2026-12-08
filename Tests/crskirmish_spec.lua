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

local state, ai = Save()
check(state.aiTeam == 2 and state.ready == true and ai == "AI", "save carries team and aiCore data")
Load(state, ai)
check(calls.load == "AI", "load restores aiCore")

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

-- "aip": aiCore stays off
calls.update = 0
local A = dofile("Scripts/CRSkirmish.lua")
A.Install("aip")
now = 20; Update()
check(calls.update == 0, "aip: aiCore never updates")

IsNetGame = function() return true end
check(dofile("Scripts/CRSkirmish.lua").Install() == false, "network game: not installed")

os.exit(fails == 0 and 0 or 1)
