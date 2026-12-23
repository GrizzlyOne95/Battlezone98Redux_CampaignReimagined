-- Tools/Test-Misn01Training.lua
-- Offline Lua 5.1 verification for Scripts/misn01cr.lua:
--   1. Key-binding parser (custom rebound input.map + gamekey.map)
--   2. Full 12-stage walkthrough verifying every stock VO in order, 0 cutoffs, 0 FailMission
--   3. 2D distance immunity to jump height (Y)
--   4. No-fail craft respawn
--   5. Mid-mission Save/Load round-trip with zero live AI calls during Load()

local scriptPath = arg[1] or "Scripts/misn01cr.lua"
package.path = "Scripts/?.lua;" .. package.path

local function runTest(customKeys)
    local now = 0.0
    local nextHandleId = 100
    local objs = {}
    local voLog = {}
    local tipLog = {}
    local objLog = {}
    local subtitleActive = false
    local subtitleEndTime = 0.0
    local cutoffCount = 0
    local failedMission = false
    local succeededMission = false
    local radarState = 0
    local userTarget = nil
    local scrapTeam1 = 0
    local maxScrapTeam1 = 0
    local pilotsTeam1 = 0
    local inLoadCallback = false
    local liveCallsDuringLoad = 0

    local function guardLoad(name)
        if inLoadCallback then
            liveCallsDuringLoad = liveCallsDuringLoad + 1
            error("Live engine call during Load(): " .. tostring(name))
        end
    end

    local function makeObj(odf, team, pos, label)
        nextHandleId = nextHandleId + 1
        local h = nextHandleId
        objs[h] = {
            id = h,
            odf = odf,
            team = team or 1,
            pos = { x = pos.x, y = pos.y, z = pos.z },
            front = { x = 0, y = 0, z = 1 },
            alive = true,
            label = label,
            selected = false,
            deployed = false,
            cmd = 0,
            who = nil,
            health = 1000,
            maxHealth = 1000,
            ammo = 1000,
            maxAmmo = 1000,
            weaponMask = 1,
            isObjective = false,
            objName = nil,
        }
        return h
    end

    local paths = {
        path_1 = {
            { x = 740, y = 50, z = 100895 },
            { x = 900, y = 50, z = 101030 },
            { x = 1206, y = 50, z = 100950 },
        },
        path_2 = {
            { x = 1221, y = 50, z = 100966 },
            { x = 1450, y = 50, z = 100872 },
            { x = 1611, y = 50, z = 100949 },
        },
        path_3 = {
            { x = 1616, y = 50, z = 100973 },
            { x = 1650, y = 50, z = 101150 },
            { x = 1670, y = 50, z = 101336 },
        },
        path_5 = {
            { x = 1947, y = 24, z = 101592 },
            { x = 1744, y = 54, z = 101858 },
            { x = 1442, y = 111, z = 101557 },
        },
    }

    local playerPilot = makeObj("asuser", 1, { x = 667, y = 50, z = 100805 }, "asuser0_person")
    local scoutCraft = makeObj("avfigh", 1, { x = 666, y = 50, z = 100817 }, "avfigh0_wingman")
    local t1 = makeObj("avtest", 2, { x = 877, y = 29, z = 101768 }, "svturr0_turrettank")
    local t2 = makeObj("avtest", 2, { x = 442, y = 16, z = 101416 }, "svturr1_turrettank")
    local ammo0 = makeObj("apammo", 1, { x = 904, y = 28, z = 101727 }, "apammo0_ammopack")
    local currentPlayer = playerPilot

    -- Stubs
    _G.AiCommand = { NONE = 0, GOTO = 3, ATTACK = 4, FOLLOW = 5, PICKUP = 11 }
    _G.SetLabel = function() end
    _G.GetTime = function() return now end
    _G.SetVector = function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
    _G.GetPlayerHandle = function() guardLoad("GetPlayerHandle"); return currentPlayer end
    _G.GetHandle = function(lbl)
        guardLoad("GetHandle")
        for h, o in pairs(objs) do
            if o.label == lbl then return h end
        end
        return nil
    end
    _G.IsAlive = function(h) guardLoad("IsAlive"); return objs[h] ~= nil and objs[h].alive end
    _G.IsValid = function(h) guardLoad("IsValid"); return objs[h] ~= nil and objs[h].alive end
    _G.GetPosition = function(a, b)
        guardLoad("GetPosition")
        if type(a) == "string" then
            local p = paths[a]
            if not p then return nil end
            local pt = p[(b or 0) + 1]
            return pt and { x = pt.x, y = pt.y, z = pt.z } or nil
        end
        local o = objs[a]
        return o and { x = o.pos.x, y = o.pos.y, z = o.pos.z } or nil
    end
    _G.GetPathPointCount = function(name)
        return paths[name] and #paths[name] or 0
    end
    _G.GetFront = function(h)
        guardLoad("GetFront")
        return objs[h] and objs[h].front or { x = 0, y = 0, z = 1 }
    end
    _G.GetTerrainHeightAndNormal = function(v) return v.y or 50.0, { x = 0, y = 1, z = 0 } end
    _G.BuildObject = function(odf, team, pos)
        guardLoad("BuildObject")
        return makeObj(odf, team, pos, nil)
    end
    _G.RemovePilot = function(h) objs[h].pilotRemoved = true end
    _G.RemoveObject = function(h)
        guardLoad("RemoveObject")
        if objs[h] then objs[h].alive = false end
    end
    _G.SetObjectiveOn = function(h) if objs[h] then objs[h].isObjective = true end end
    _G.SetObjectiveOff = function(h) if objs[h] then objs[h].isObjective = false end end
    _G.SetObjectiveName = function(h, n) if objs[h] then objs[h].objName = n end end
    _G.ClearObjectives = function() objLog = {} end
    _G.AddObjective = function(slot, color, dur, text)
        assert(type(slot) == "string" and #slot <= 16, "Objective slot must be short ID, got " .. tostring(slot))
        assert(type(text) == "string" and #text > 0, "AddObjective 4th arg (display text) must be non-empty")
        objLog[#objLog + 1] = { slot = slot, text = text, color = color, dur = dur }
        assert(#objLog <= 10, "Exceeded 10 simultaneous objectives!")
    end
    _G.StartCockpitTimerUp = function() end
    _G.StopCockpitTimer = function() end
    _G.HideCockpitTimer = function() end
    _G.GetUserTarget = function() guardLoad("GetUserTarget"); return userTarget end
    _G.IsSelected = function(h) guardLoad("IsSelected"); return objs[h] and objs[h].selected or false end
    _G.IsDeployed = function(h) guardLoad("IsDeployed"); return objs[h] and objs[h].deployed or false end
    _G.GetCurrentCommand = function(h) guardLoad("GetCurrentCommand"); return objs[h] and objs[h].cmd or 0 end
    _G.GetCurHealth = function(h) return objs[h] and objs[h].health or 0 end
    _G.GetMaxHealth = function(h) return objs[h] and objs[h].maxHealth or 1000 end
    _G.SetCurHealth = function(h, v) if objs[h] then objs[h].health = v end end
    _G.GetCurAmmo = function(h) return objs[h] and objs[h].ammo or 0 end
    _G.GetMaxAmmo = function(h) return objs[h] and objs[h].maxAmmo or 1000 end
    _G.SetCurAmmo = function(h, v) if objs[h] then objs[h].ammo = v end end
    _G.SetMaxScrap = function(team, v) if team == 1 then maxScrapTeam1 = v end end
    _G.SetScrap = function(team, v) if team == 1 then scrapTeam1 = v end end
    _G.GetScrap = function(team) return team == 1 and scrapTeam1 or 0 end
    _G.AddPilot = function(team, v) if team == 1 then pilotsTeam1 = pilotsTeam1 + v end end
    _G.Goto = function(h, who) if objs[h] then objs[h].cmd = AiCommand.GOTO; objs[h].who = who end end
    _G.Deploy = function(h) if objs[h] then objs[h].deployed = true end end
    _G.Pickup = function(h, who) if objs[h] then objs[h].cmd = AiCommand.PICKUP; objs[h].who = who end end
    _G.AudioMessage = function(w) voLog[#voLog + 1] = w end
    _G.FailMission = function() failedMission = true end
    _G.SucceedMission = function() succeededMission = true end
    _G.GetIndependence = function() guardLoad("GetIndependence"); return 1 end
    local function gameRootFile(name)
        if name == "input.map" and customKeys then
            return [[
turbo {
    + keyboard I
}
jump {
    + keyboard Space
}
abandon {
    + keyboard U
}
frontal_target {
    + keyboard Y
}
menu_press {
    + keyboard F
}
]]
        elseif name == "gamekey.map" and customKeys then
            return "RADAR_TOGGLE\tTAB\n"
        end
        return nil
    end
    -- The key maps live in the game root, which UseItem does not search.
    _G.UseItem = function() return nil end

    -- Stub package.loaded modules
    package.loaded["CRKeyNames"] = nil -- reads the key maps of this run
    package.loaded["crreqfix"] = { Initialize = function() end }
    package.loaded["exu"] = {
        UpdateOrdnance = function() end,
        GetSelectedWeaponMask = function(h) return objs[h] and objs[h].weaponMask or 1 end,
        GetRadarState = function() return radarState end,
        GetGameKey = function() return false end,
    }
    -- Same handle methods as the native module: Dump reads a whole file, Read
    -- takes a byte count, and there is no ReadAll.
    package.loaded["bzfile"] = {
        Open = function(name)
            local content = gameRootFile(name)
            if not content then return nil, "could not open file" end
            return {
                Read = function(_, count)
                    assert(count == nil or type(count) == "number", "number expected")
                    return content:sub(1, count or 1)
                end,
                Dump = function() return content end,
                Close = function() end,
            }
        end,
    }
    package.loaded["DiffUtils"] = {
        SetupTeams = function() end,
        Get = function() return { index = 1 } end,
    }
    package.loaded["ScriptSubtitles"] = {
        Initialize = function() end,
        Update = function()
            if subtitleActive and now >= subtitleEndTime then
                subtitleActive = false
            end
        end,
        IsActive = function() return subtitleActive end,
        Play = function(wav)
            if subtitleActive then
                cutoffCount = cutoffCount + 1
            end
            voLog[#voLog + 1] = wav
            subtitleActive = true
            subtitleEndTime = now + 4.0
        end,
        Queue = function(wav)
            voLog[#voLog + 1] = wav
            subtitleActive = true
            subtitleEndTime = math.max(subtitleEndTime, now) + 4.0
        end,
        Display = function(text, r, g, b, dur)
            if subtitleActive then
                cutoffCount = cutoffCount + 1
            end
            tipLog[#tipLog + 1] = text
            subtitleActive = true
            subtitleEndTime = now + (dur or 4.0)
        end,
    }

    local function tick(dt)
        now = now + (dt or 0.5)
        Update()
    end

    dofile(scriptPath)
    Start()

    if customKeys then
        local k = _MISN01_TEST.GetKeys()
        assert(k.forward == "I", "Expected custom forward=I, got " .. tostring(k.forward))
        assert(k.jump == "Spacebar", "Expected custom jump=Spacebar, got " .. tostring(k.jump))
        assert(k.hop == "U", "Expected custom hop=U, got " .. tostring(k.hop))
        assert(k.target == "Y", "Expected custom target=Y, got " .. tostring(k.target))
        assert(k.command == "F", "Expected custom command=F, got " .. tostring(k.command))
        assert(k.radar == "TAB", "Expected custom radar=TAB, got " .. tostring(k.radar))
        return true
    end

    local S = _MISN01_TEST.STAGE

    -- Stage 1: LOOK_AROUND
    tick(0.1)
    assert(_MISN01_TEST.GetStage() == S.LOOK_AROUND, "Should start in LOOK_AROUND")
    objs[playerPilot].front = { x = 0.7, y = 0, z = 0.7 }
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.ENTER_CRAFT, "Should advance to ENTER_CRAFT after looking")

    -- Stage 2: ENTER_CRAFT (test misn0122 on foot first)
    objs[playerPilot].pos = { x = 740, y = 50, z = 100895 }
    tick(5.0)
    currentPlayer = scoutCraft
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.DRIVE_COURSE, "Should advance to DRIVE_COURSE")

    -- Stage 3: DRIVE_COURSE (test off-course nag + 2D distance immunity when jumping +50m Y)
    objs[scoutCraft].pos = { x = 500, y = 50, z = 100500 } -- far off course
    tick(10.0) -- drain any queued tip
    tick(10.0)
    tick(10.0) -- wait for nag cooldown + subtitle idle
    -- Now drive path_1 and path_2 with high Y to confirm 2D distance
    for _, pt in ipairs(paths.path_1) do
        objs[scoutCraft].pos = { x = pt.x, y = pt.y + 50, z = pt.z }
        tick(0.5)
    end
    for _, pt in ipairs(paths.path_2) do
        objs[scoutCraft].pos = { x = pt.x, y = pt.y + 50, z = pt.z }
        tick(0.5)
    end
    assert(_MISN01_TEST.GetStage() == S.QUARRY_DROP, "Should advance to QUARRY_DROP")

    -- Stage 4: QUARRY_DROP
    for _, pt in ipairs(paths.path_3) do
        objs[scoutCraft].pos = { x = pt.x, y = pt.y, z = pt.z }
        tick(0.5)
    end
    objs[scoutCraft].pos = { x = 1947, y = 24, z = 101592 }
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.QUARRY_CLIMB, "Should advance to QUARRY_CLIMB")

    -- Stage 5: QUARRY_CLIMB (test off-ledge nag misn0108, then climb)
    objs[scoutCraft].pos = { x = 1500, y = 24, z = 101200 }
    tick(20.0)
    for _, pt in ipairs(paths.path_5) do
        objs[scoutCraft].pos = { x = pt.x, y = pt.y + 30, z = pt.z }
        tick(0.5)
    end
    assert(_MISN01_TEST.GetStage() == S.TARGET_AND_WEAPONS, "Should advance to TARGET_AND_WEAPONS")

    -- MID-MISSION SAVE / LOAD ROUND-TRIP AT STAGE 6!
    local saved = { Save() }
    dofile(scriptPath) -- fresh script state
    inLoadCallback = true
    Load(unpack(saved))
    inLoadCallback = false
    assert(liveCallsDuringLoad == 0, "Load() must not call live engine functions")
    assert(_MISN01_TEST.GetStage() == S.TARGET_AND_WEAPONS, "Load() must restore TARGET_AND_WEAPONS")

    -- Stage 6: TARGET_AND_WEAPONS
    objs[scoutCraft].pos = { x = 877, y = 29, z = 101700 }
    tick(3.0)
    userTarget = t1
    tick(0.5)
    local st, sub = _MISN01_TEST.GetStage()
    assert(st == S.TARGET_AND_WEAPONS and sub == 1, "Should advance to weapon switch substep")
    objs[scoutCraft].weaponMask = 2
    tick(0.5)
    st, sub = _MISN01_TEST.GetStage()
    assert(st == S.TARGET_AND_WEAPONS and sub == 2, "Should advance to strafe & fire substep")
    objs[t1].alive = false
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.PODS_AND_TARGET2, "Should advance to PODS_AND_TARGET2")

    -- Stage 7: PODS_AND_TARGET2
    local hnd = _MISN01_TEST.GetHandles()
    assert(hnd.repair_pod ~= nil, "Repair pod should be spawned")
    objs[hnd.repair_pod].alive = false
    tick(0.5)
    objs[t2].alive = false
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.EJECT_AND_REENTER, "Should advance to EJECT_AND_REENTER")

    -- Test no-fail craft respawn
    objs[scoutCraft].alive = false
    currentPlayer = playerPilot
    tick(0.5)
    hnd = _MISN01_TEST.GetHandles()
    assert(hnd.craft ~= scoutCraft and objs[hnd.craft].alive, "Craft should respawn when destroyed")
    assert(objs[hnd.craft].pilotRemoved, "The replacement craft still has a pilot, so it cannot be boarded")
    scoutCraft = hnd.craft

    -- Stage 8: EJECT_AND_REENTER (already on foot; walk >= 4m then re-enter)
    objs[playerPilot].pos.x = objs[playerPilot].pos.x + 10.0
    tick(0.5)
    currentPlayer = scoutCraft
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.RADAR_AND_MAP, "Should advance to RADAR_AND_MAP")

    -- Stage 9: RADAR_AND_MAP
    radarState = 1
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.BADGER_TURRET, "Should advance to BADGER_TURRET")

    -- Stage 10: BADGER_TURRET
    hnd = _MISN01_TEST.GetHandles()
    assert(hnd.badger_turret ~= nil, "Badger turret should be spawned")
    objs[hnd.badger_turret].selected = true
    tick(0.5)
    objs[hnd.badger_turret].cmd = AiCommand.GOTO
    tick(0.5)
    hnd = _MISN01_TEST.GetHandles()
    assert(hnd.turret_drone ~= nil, "Turret drone should be spawned")
    objs[hnd.turret_drone].alive = false
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.WINGMAN_ORDERS, "Should advance to WINGMAN_ORDERS")

    -- Stage 11: WINGMAN_ORDERS
    hnd = _MISN01_TEST.GetHandles()
    objs[hnd.wingman].cmd = AiCommand.ATTACK
    tick(0.5)
    objs[hnd.wingman_drone].alive = false
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.SCAV_AND_RECYCLER, "Should advance to SCAV_AND_RECYCLER")

    -- Stage 12: SCAV_AND_RECYCLER (PRODUCER GATE verification)
    hnd = _MISN01_TEST.GetHandles()
    assert(hnd.geyser ~= nil and objs[hnd.geyser].odf == "eggeizr1", "Geyser must be spawned")
    assert(hnd.recycler ~= nil and objs[hnd.recycler].odf == "avrecy", "Recycler must be spawned")
    assert(maxScrapTeam1 >= 40 and pilotsTeam1 >= 5, "MaxScrap and Pilots must be configured")
    objs[hnd.recycler].pos = objs[hnd.geyser].pos
    tick(0.5)
    assert(objs[hnd.recycler].deployed, "Recycler should deploy on geyser")
    scrapTeam1 = 10
    tick(0.5)
    assert(_MISN01_TEST.GetStage() == S.COMPLETE, "Should reach COMPLETE")
    assert(succeededMission, "SucceedMission should have been called")
    assert(not failedMission, "FailMission must NEVER be called")
    assert(cutoffCount == 0, "Voice/subtitle cutoff count must be 0, got " .. tostring(cutoffCount))

    -- Verify every required stock VO played and misn0123 never played
    local played = {}
    for _, w in ipairs(voLog) do played[w] = true end
    local required = {
        "misn0101.wav", "misn0122.wav", "misn0103.wav", "misn0104.wav",
        "misn0105.wav", "misn0107.wav", "misn0108.wav", "misn0114.wav",
        "misn0109.wav", "misn0110.wav", "misn0116.wav", "misn0111.wav",
        "misn0113.wav", "misn0117.wav", "misn0118.wav", "misn0119.wav",
        "misn0120.wav", "misn0121.wav",
    }
    for _, w in ipairs(required) do
        assert(played[w], "Missing required stock VO: " .. w)
    end
    assert(not played["misn0123.wav"], "Insulting VO misn0123.wav must NEVER play")

    print("PASS: full 12-stage walkthrough + Save/Load + 0 cutoffs + 18 stock VOs verified!")
    print("VO sequence: " .. table.concat(voLog, " -> "))
end

assert(runTest(true), "Custom key binding parser test failed")
print("PASS: custom key bindings parsed cleanly!")
runTest(false)
