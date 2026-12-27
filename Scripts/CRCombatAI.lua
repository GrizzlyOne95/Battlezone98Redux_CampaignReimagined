-- Shared aiCore combat-only layer for mission-scripted enemy units (CCA faction).
-- Scripted units get aiCore's per-unit combat layer only (special weapons, cloak, pilot sniping); they never
-- enter production, squads or tactical retasking, so the mission keeps every order. Uses
-- aiCore.AddSpecialObject only, never aiCore.AddObject.
--
-- Missions with the full aiCore brain (misn04/05) call Register/RegisterTeam from their own hooks.
-- Missions without it also drive the tick via Update/Save/Load (combat-only team, never aiCore.Bootstrap).
-- Authority only; never registers human craft, remote objects, or any team but the mission's enemy team.
local aiCore = require("aiCore")
local CRCoop = require("CRCoop")

local CRCombatAI = {}

-- Defaults ON. A mission or test may turn the layer off for the whole script.
CRCombatAI.Enabled = true
function CRCombatAI.SetEnabled(on) CRCombatAI.Enabled = on and true or false end
-- PDA "Enemy AI" (PersistentConfig.Settings.EnemyAI, BZR #1317): 2 = Classic turns the layer off, so scripted units
-- keep the stock unit AI. Read live on the machine that runs the layer (the authority; guests never run it).
function CRCombatAI.ClassicChosen()
    local loaded = package and package.loaded
    local pc = loaded and loaded["PersistentConfig"]
    local settings = type(pc) == "table" and pc.Settings
    return type(settings) == "table" and tonumber(settings.EnemyAI) == 2
end
function CRCombatAI.IsEnabled() return CRCombatAI.Enabled == true and not CRCombatAI.ClassicChosen() end

-- Only the CCA enemy team 5 (and team 2 in the single-player-only misn17/18). Human co-op teams 1-4,
-- Fury (6) and team 7 are never registered.
local function TeamAllowed(enemyTeam)
    if enemyTeam == 5 then return true end
    return enemyTeam == 2 and not CRCoop.IsNetworkGame()
end
CRCombatAI.TeamAllowed = TeamAllowed

function CRCombatAI.Register(h, enemyTeam)
    if not CRCombatAI.IsEnabled() or not TeamAllowed(enemyTeam) then return false end
    if not h or not IsValid(h) or not IsAlive(h) or GetTeamNum(h) ~= enemyTeam then return false end
    if not CRCoop.IsAuthority() or CRCoop.IsHumanCraft(h) then return false end
    if CRCoop.IsNetworkGame() and not IsLocal(h) then return false end
    local ok, result = pcall(aiCore.AddSpecialObject, h)
    return ok and result == true
end

-- Registers every living object of the enemy team (bootstrap and post-load pass).
function CRCombatAI.RegisterTeam(enemyTeam)
    if not CRCombatAI.IsEnabled() or not TeamAllowed(enemyTeam) then return end
    for h in AllObjects() do
        if IsValid(h) and GetTeamNum(h) == enemyTeam then CRCombatAI.Register(h, enemyTeam) end
    end
end

-- ---- combat-only driver for missions without the full aiCore brain
local ready = false

local function Authority()
    return CRCombatAI.IsEnabled() and (not CRCoop.IsNetworkGame() or CRCoop.IsAuthority())
end

function CRCombatAI.IsReady() return ready end

-- Per frame. Creates the CCA combat-only team explicitly on first use, then ticks the combat layer.
function CRCombatAI.Update(enemyTeam)
    if not Authority() or not TeamAllowed(enemyTeam) then return end
    -- Co-op: wait for the session like the CCA runtime does (single player is always ready).
    if CRCoop.IsSessionReady and not CRCoop.IsSessionReady() then return end
    if not ready then
        ready = true
        aiCore.EnableCombatOnly(enemyTeam, aiCore.Factions.CCA)
        aiCore.BootstrapCombatOnly(enemyTeam)
    end
    aiCore.UpdateCombatOnly()
end

-- From the mission's AddObject hook, for every new object.
function CRCombatAI.OnAddObject(h, enemyTeam)
    if not ready or not Authority() or not TeamAllowed(enemyTeam) then return end
    aiCore.TrackWorldObject(h) -- keeps the target cache complete for every team
    if GetTeamNum(h) == enemyTeam then aiCore.AddCombatObject(h) end
end

-- From the mission's CreateObject hook: a pilot that ejects reaches no other callback (Hard and Very Hard only).
function CRCombatAI.OnCreateObject(h, enemyTeam)
    if not Authority() or not TeamAllowed(enemyTeam) then return end
    aiCore.WatchEjectedPilot(h, enemyTeam, function(pilot) CRCombatAI.Register(pilot, enemyTeam) end)
end

-- aiCore's state is an extra saved value; a save without it enables the layer on the first Update.
function CRCombatAI.Save()
    if ready then return aiCore.Save() end
    return nil
end

function CRCombatAI.Load(data)
    ready = false
    if data ~= nil and Authority() then
        aiCore.Load(data)
        ready = true
    end
end

return CRCombatAI
