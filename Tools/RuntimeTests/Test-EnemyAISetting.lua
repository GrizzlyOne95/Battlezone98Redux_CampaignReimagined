-- BZR #1317: the PDA "Enemy AI" setting (Scripts/PersistentConfig.lua) and its saved line. Runs the real setter block
-- out of PersistentConfig.lua without bootstrapping engine resources; the rest is checked against the source text.
--   lua5.1 Tools/RuntimeTests/Test-EnemyAISetting.lua
assert(_VERSION == "Lua 5.1")
local checks = 0
local function check(v, why) assert(v, why); checks = checks + 1 end
local f = assert(io.open("Scripts/PersistentConfig.lua", "r")); local source = f:read("*a"); f:close()
local function has(text, why) check(source:find(text, 1, true) ~= nil, why) end

has('    EnemyAI = 1,', "the default is Enhanced")
has('elseif key == "EnemyAI" then\n                    PersistentConfig.Settings.EnemyAI = tonumber(val) or 1', "the cfg line loads")
has('PersistentConfig.Settings.EnemyAI = ClampIndex(PersistentConfig.Settings.EnemyAI, 1, 2, 1)', "a bad value falls back to Enhanced")
has('f:Writeln("EnemyAI=" .. tostring(PersistentConfig.Settings.EnemyAI))', "the setting is saved")
has('label = "Enemy AI",', "the PDA settings page has the row")

local block = assert(source:match("(function PersistentConfig%._GetEnemyAIName%(%).-\nend\n.-function PersistentConfig%._SetEnemyAI%(mode%).-\nend\n)"))
local commits, feedback, coop = 0, {}, nil
local config = { Settings = { EnemyAI = 1 },
    _SettingsActions = { CommitPdaSettingChange = function() commits = commits + 1 end } }
local env = setmetatable({ PersistentConfig = config,
    ShowSettingsFeedback = function(text) feedback[#feedback + 1] = text end,
    package = { loaded = {} } }, { __index = _G })
local chunk = assert(loadstring(block)); setfenv(chunk, env); chunk()

check(config._GetEnemyAIName() == "Enhanced", "Enhanced by default")
check(config._SetEnemyAI(2) and config.Settings.EnemyAI == 2 and commits == 1, "Classic is stored and saved")
check(feedback[1] == "Enemy AI: CLASSIC" and config._GetEnemyAIName() == "Classic", "the player sees Classic")
check(not config._SetEnemyAI(2) and commits == 1, "no change, no save")
check(config._SetEnemyAI(7) and config.Settings.EnemyAI == 1, "anything but 2 is Enhanced")
env.package.loaded.CRCoop = { IsNetworkGame = function() return true end, IsAuthority = function() return false end }
check(config._IsEnemyAIHostOnly() and not config._SetEnemyAI(2) and config.Settings.EnemyAI == 1,
    "a co-op guest cannot change it (the host's setting runs the enemy)")
env.package.loaded.CRCoop.IsAuthority = function() return true end
check(not config._IsEnemyAIHostOnly() and config._SetEnemyAI(2), "the co-op host can")
env.package.loaded.CRCoop.IsNetworkGame = function() return false end
check(not config._IsEnemyAIHostOnly(), "offline is never host-only")
print("EnemyAISetting: " .. checks .. " checks passed")
