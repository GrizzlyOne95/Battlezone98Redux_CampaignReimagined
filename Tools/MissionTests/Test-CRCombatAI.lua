-- Unit test for Scripts/CRCombatAI.lua with stubbed aiCore/CRCoop/natives.
--   lua5.1 Tools/MissionTests/Test-CRCombatAI.lua
local checks = 0
local function check(v, why) assert(v, why); checks = checks + 1 end

local net, authority = false, true
local objs, special, enabled, boot, ticks, tracked = {}, {}, {}, {}, 0, {}
local env = setmetatable({}, { __index = _G })
env.IsValid = function(h) return objs[h] ~= nil end
env.IsAlive = function(h) return objs[h] ~= nil and objs[h].alive end
env.GetTeamNum = function(h) return objs[h].team end
env.IsLocal = function(h) return objs[h].localOwner ~= false end
env.AllObjects = function()
    local list = {}
    for h in pairs(objs) do list[#list + 1] = h end
    table.sort(list)
    local i = 0
    return function() i = i + 1; return list[i] end
end
local function obj(name, team, extra)
    objs[name] = { alive = true, team = team }
    for k, v in pairs(extra or {}) do objs[name][k] = v end
    return name
end
local coop = {
    IsAuthority = function() return authority end,
    IsNetworkGame = function() return net end,
    IsHumanCraft = function(h) return objs[h].human == true end,
}
local watched = {}
local ai = {
    Factions = { CCA = "CCA" },
    AddSpecialObject = function(h) special[#special + 1] = h; return true end,
    AddObject = function() error("aiCore.AddObject must never be used") end,
    EnableCombatOnly = function(team, faction) enabled[#enabled + 1] = { team, faction } end,
    BootstrapCombatOnly = function(team) boot[#boot + 1] = team end,
    UpdateCombatOnly = function() ticks = ticks + 1 end,
    TrackWorldObject = function(h) tracked[#tracked + 1] = h end,
    WatchEjectedPilot = function(h, team, register) watched[#watched + 1] = { h, team }; register(h) end,
    AddCombatObject = function(h) special[#special + 1] = h; return true end,
    Save = function() return { saved = true } end,
    Load = function(data) env.loadedData = data end,
}
env.require = function(name) return assert(({ aiCore = ai, CRCoop = coop })[name], name) end
local C = setfenv(assert(loadfile("Scripts/CRCombatAI.lua")), env)()

local function reset() special = {}; ai.AddSpecialObject = function(h) special[#special + 1] = h; return true end end

-- Defaults ON; the switch turns it off.
check(C.IsEnabled() == true, "defaults ON")
local e1, e2, human, remote, dead = obj("e1", 5), obj("e2", 5), obj("hum", 5, { human = true }),
    obj("rem", 5, { localOwner = false }), obj("dead", 5, { alive = false })
local p1, fury, hidden, other = obj("p1", 1), obj("fury", 6), obj("hid", 7), obj("p2", 2)
check(C.Register(e1, 5) and special[1] == "e1", "enemy team 5 registers via AddSpecialObject")
reset()
check(not C.Register(human, 5), "human craft is skipped")
check(not C.Register(dead, 5), "dead unit is skipped")
check(not C.Register(p1, 5), "unit of another team is skipped")
net = true
check(not C.Register(remote, 5) and C.Register(e2, 5), "remote objects are skipped in a network game, local ones are not")
authority = false
check(not C.Register(e1, 5), "guests never register")
authority = true; net = false; reset()

-- Forbidden teams are refused even when the unit matches.
for _, team in ipairs({ 1, 3, 4, 6, 7 }) do check(not C.TeamAllowed(team), "team " .. team .. " forbidden") end
check(not C.Register(fury, 6) and not C.Register(hidden, 7) and not C.Register(p1, 1), "Fury/hidden/human teams never register")
check(C.TeamAllowed(2) and C.Register(other, 2), "team 2 allowed in single player (misn17/18)")
net = true
check(not C.TeamAllowed(2) and not C.Register(other, 2), "team 2 refused in a network game")
net = false

-- RegisterTeam registers only the enemy team.
reset()
C.RegisterTeam(5)
local got = {}
for _, h in ipairs(special) do got[h] = true end
check(got.e1 and got.e2 and not got.hum and not got.p1 and not got.fury and not got.hid, "RegisterTeam covers team 5 only")

-- Combat-only driver: CCA team set up explicitly on first Update, never on a forbidden team.
C.Update(6); check(#enabled == 0 and ticks == 0, "forbidden team never enables the layer")
C.OnAddObject("e1", 5); check(#tracked == 0, "OnAddObject waits for the first Update")
C.Update(5)
check(#enabled == 1 and enabled[1][1] == 5 and enabled[1][2] == "CCA" and boot[1] == 5 and ticks == 1, "first Update enables CCA combat-only and ticks")
C.Update(5); check(#enabled == 1 and ticks == 2, "layer is enabled once")
reset(); C.OnAddObject("e1", 5); C.OnAddObject("p1", 5)
check(#tracked == 2 and #special == 1 and special[1] == "e1", "AddObject hook tracks everything, combat-registers the enemy only")
check(C.Save().saved == true, "Save returns aiCore state once ready")
C.Load(nil); check(not C.IsReady() and C.Save() == nil, "load without state waits for the first Update")
C.Load({ x = 1 }); check(C.IsReady() and env.loadedData.x == 1, "load with state restores aiCore")
authority = false; net = true
C.Load(nil); local t0 = ticks; C.Update(5); check(ticks == t0, "guest never ticks")

-- Switch off.
authority = true; net = false
C.SetEnabled(false); reset()
check(not C.Register(e1, 5) and #special == 0, "disabled layer registers nothing")
C.SetEnabled(true)

-- PDA "Enemy AI" (BZR #1317): Classic (2) turns the layer off, read live from PersistentConfig.Settings.
local pda = { Settings = { EnemyAI = 1 } }
env.package = { loaded = { PersistentConfig = pda } }
check(C.IsEnabled() and not C.ClassicChosen(), "Enhanced (1) keeps the layer on")
pda.Settings.EnemyAI = 2; reset()
check(C.ClassicChosen() and not C.IsEnabled(), "Classic (2) turns the layer off")
check(not C.Register(e1, 5) and #special == 0, "Classic registers nothing")
C.RegisterTeam(5); check(#special == 0, "Classic RegisterTeam registers nothing")
local tc = ticks; C.Update(5); check(ticks == tc, "Classic never ticks the layer")
local tr = #tracked; C.OnAddObject("e2", 5); check(#tracked == tr, "Classic ignores new objects")
C.OnCreateObject("e2", 5); check(#watched == 0, "Classic ignores ejected pilots")
pda.Settings.EnemyAI = "2"; check(not C.IsEnabled(), "a string 2 from the cfg is Classic too")
pda.Settings.EnemyAI = 1; reset()
C.OnCreateObject("e1", 5); check(#watched == 1 and special[1] == "e1", "an ejected pilot is watched and joins the layer")
C.OnCreateObject("e1", 6); check(#watched == 1, "a forbidden team is not watched")
-- Every mission with an aiCore enemy layer passes ejected pilots on.
for _, name in ipairs({ "misn2bcr", "misn03cr", "misn04cr", "misn05cr", "misn06cr", "misn07cr", "misn08cr", "misn09cr", "misn10cr",
    "misn11cr", "misn12cr", "misn13cr", "misn14cr", "misn17cr", "misn18cr", "misns5cr", "misns6cr" }) do
    local file = assert(io.open("Scripts/" .. name .. ".lua", "rb"))
    local text = file:read("*a"); file:close()
    check(text:find("\n%s*function CreateObject%(h%)") ~= nil, name .. " has the CreateObject hook")
end
reset()
check(C.Register(e1, 5) and special[1] == "e1", "back to Enhanced registers again")
C.Update(5); check(ticks == tc + 1, "back to Enhanced ticks again")
pda.Settings = nil; check(C.IsEnabled(), "a PDA without settings is Enhanced")
env.package = nil; check(C.IsEnabled(), "no package table (no PDA) is Enhanced")

print("CRCombatAI: " .. checks .. " checks passed")
