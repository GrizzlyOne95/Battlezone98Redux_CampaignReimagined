-- misn01cr.lua
-- Rebuilt NSDF Combat Training (misn01) for Campaign Reimagined
-- Single-player training mission covering all original BZ1 training beats,
-- previously unused stock voice lines (misn0114-0120), and beginner-friendly
-- step-by-step drills for brand-new players.

SetLabel = SetLabel or SettLabel

local RequireFix = require("crreqfix")
RequireFix.Initialize({"campaignReimagined", "3686673790"})

local exu = require("exu")
local bzfile = nil
do
    local ok, mod = pcall(require, "bzfile")
    if ok and type(mod) == "table" then
        bzfile = mod
    end
end
local DiffUtils = require("DiffUtils")
local Subtitles = require("ScriptSubtitles")

-- ============================================================================
-- Constants & Stage Enumeration
-- ============================================================================

local STAGE = {
    LOOK_AROUND        = 1,
    ENTER_CRAFT        = 2,
    DRIVE_COURSE       = 3,
    QUARRY_DROP        = 4,
    QUARRY_CLIMB       = 5,
    TARGET_AND_WEAPONS = 6,
    PODS_AND_TARGET2   = 7,
    EJECT_AND_REENTER  = 8,
    RADAR_AND_MAP      = 9,
    BADGER_TURRET      = 10,
    WINGMAN_ORDERS     = 11,
    SCAV_AND_RECYCLER  = 12,
    COMPLETE           = 13,
}

local TOTAL_STAGES = 12
local OBJECTIVE_REFRESH_SEC = 20.0
local FAST_COURSE_TIME_SEC = 240.0

-- ============================================================================
-- Runtime Key Binding Reader (input.map + gamekey.map with stock defaults)
-- ============================================================================

local DEFAULT_KEYS = {
    forward     = "W",
    reverse     = "S",
    strafeLeft  = "A",
    strafeRight = "D",
    jump        = "E",
    hop         = "H",
    eject       = "Ctrl+B",
    fire        = "Left Click",
    cycleWeapon = "Right Click",
    linkWeapons = "L",
    target      = "T",
    command     = "Spacebar",
    radar       = "Caps Lock",
    objectives  = "O",
}

local KEY_DISPLAY_NAMES = {
    leftbtn       = "Left Click",
    rightbtn      = "Right Click",
    middlebtn     = "Middle Click",
    space         = "Spacebar",
    caps          = "Caps Lock",
    capslock      = "Caps Lock",
    leftcontrol   = "Ctrl",
    rightcontrol  = "Ctrl",
    control       = "Ctrl",
    leftshift     = "Shift",
    rightshift    = "Shift",
    leftalt       = "Alt",
    rightalt      = "Alt",
    bsp           = "Backspace",
    enter         = "Enter",
    keypadenter   = "Num Enter",
    leftarrow     = "Left Arrow",
    rightarrow    = "Right Arrow",
    uparrow       = "Up Arrow",
    downarrow     = "Down Arrow",
    greydelete    = "Delete",
    zero          = "0",
    one           = "1",
    two           = "2",
    three         = "3",
    four          = "4",
    five          = "5",
    six           = "6",
    seven         = "7",
    eight         = "8",
    nine          = "9",
}

local keys = {}
for k, v in pairs(DEFAULT_KEYS) do
    keys[k] = v
end

local function FormatKeyToken(token)
    if not token or token == "" then return nil end
    local trimmed = token:match("^%s*(.-)%s*$")
    if trimmed == "" then return nil end
    local lower = trimmed:lower()
    if KEY_DISPLAY_NAMES[lower] then
        return KEY_DISPLAY_NAMES[lower]
    end
    if #trimmed == 1 then
        return trimmed:upper()
    end
    return trimmed
end

local function ReadConfigText(filename)
    -- Prefer bzfile.Open first: input.map / gamekey.map live in the game root,
    -- not the asset pack, so calling UseItem first logs noisy "Couldn't find file".
    if bzfile and type(bzfile.Open) == "function" then
        local ok, fh = pcall(bzfile.Open, filename, "r")
        if ok and fh then
            local readOk, content = pcall(function()
                local data = nil
                -- Dump is bzfile's whole-file read. It has no ReadAll, and Read
                -- takes a byte count, not "*a".
                if type(fh.Dump) == "function" then
                    data = fh:Dump()
                end
                if type(fh.Close) == "function" then
                    fh:Close()
                end
                return data
            end)
            if readOk and type(content) == "string" and #content > 0 then
                return content
            end
        end
    end
    if type(UseItem) == "function" then
        local ok, content = pcall(UseItem, filename)
        if ok and type(content) == "string" and #content > 0 then
            return content
        end
    end
    return nil
end

local function ParseInputMap(content)
    local actions = {}
    if type(content) ~= "string" then return actions end

    local currentAction = nil
    local positives = {}

    for line in (content .. "\n"):gmatch("(.-)\r?\n") do
        local clean = line:gsub("#.*$", "")
        local actionName = clean:match("^%s*([%w_]+)%s*{")
        if actionName then
            currentAction = actionName:lower()
            positives = {}
        elseif currentAction and clean:match("}") then
            if #positives > 0 and not actions[currentAction] then
                actions[currentAction] = table.concat(positives, "+")
            end
            currentAction = nil
            positives = {}
        elseif currentAction then
            local device, keyName = clean:match("^%s*%+%s*(%a+)%s+([%w_]+)")
            if device and keyName then
                local devLower = device:lower()
                if devLower == "keyboard" or devLower == "mouse" then
                    local nice = FormatKeyToken(keyName)
                    if nice then
                        positives[#positives + 1] = nice
                    end
                end
            end
        end
    end
    return actions
end

local function ParseGameKeyMap(content)
    local actions = {}
    if type(content) ~= "string" then return actions end

    for line in (content .. "\n"):gmatch("(.-)\r?\n") do
        local clean = line:gsub("#.*$", "")
        local name, binding = clean:match("^%s*([%w_]+)%s+(%S+)")
        if name and binding then
            local parts = {}
            for tok in binding:gmatch("[^+]+") do
                parts[#parts + 1] = FormatKeyToken(tok) or tok
            end
            if #parts > 0 and not actions[name:upper()] then
                actions[name:upper()] = table.concat(parts, "+")
            end
        end
    end
    return actions
end

local function LoadKeyBindings()
    for k, v in pairs(DEFAULT_KEYS) do
        keys[k] = v
    end

    local inputActions = ParseInputMap(ReadConfigText("input.map"))
    local mapToKey = {
        turbo          = "forward",
        throttle_down  = "reverse",
        strafe_left    = "strafeLeft",
        strafe_right   = "strafeRight",
        jump           = "jump",
        abandon        = "hop",
        eject          = "eject",
        weapon_fire    = "fire",
        weapon_cycle   = "cycleWeapon",
        weapon_link    = "linkWeapons",
        frontal_target = "target",
        menu_press     = "command",
    }
    for actionName, slot in pairs(mapToKey) do
        if inputActions[actionName] then
            keys[slot] = inputActions[actionName]
        end
    end

    local gameKeys = ParseGameKeyMap(ReadConfigText("gamekey.map"))
    if gameKeys["RADAR_TOGGLE"] then
        keys.radar = gameKeys["RADAR_TOGGLE"]
    end
end

-- ============================================================================
-- Mission State (serialized in Save / Load)
-- ============================================================================

local start_done = false
local stage = STAGE.LOOK_AROUND
local substep = 0

-- Course tracking
local course_path = 1          -- 1 = path_1, 2 = path_2
local on_point = 0
local forgiveness = 45.0
local course_start_time = 0.0
local course_elapsed = 0.0
local warned_on_foot = false
local dropped_into_quarry = false

-- Timers & pacing (never cut off voice lines)
local next_nag_time = 0.0
local next_obj_refresh = 0.0
local stage_enter_time = 0.0
local mission_complete_at = 0.0

-- Action-gate baselines (flat scalars so Save/Load is rock-solid)
local start_front_x = 0.0
local start_front_z = 1.0
local initial_weapon_mask = -1
local initial_ammo = -1
local initial_radar_state = -1
local foot_start_x = 0.0
local foot_start_z = 0.0
local pod_baseline_health = -1
local pod_baseline_ammo = -1
local pod_picked_up = false
local initial_scrap = 0
local recy_deployed_at = 0.0

-- Handles
local craft = nil
local target1 = nil
local target2 = nil
local nav_beacon = nil
local ammo_pod = nil
local repair_pod = nil
local badger_turret = nil
local turret_drone = nil
local wingman = nil
local wingman_drone = nil
local geyser = nil
local recycler = nil
local scavenger = nil
local scrap1 = nil
local scrap2 = nil
local scrap3 = nil

-- Transient runtime state (rebuilt safely after Load on first Update)
local needs_post_load_refresh = false
local tip_queue = {}

-- ============================================================================
-- Save / Load (Lua state ONLY during Load; live queries deferred to Update)
-- ============================================================================

function Save()
    return start_done, stage, substep,
           course_path, on_point, forgiveness,
           course_start_time, course_elapsed, warned_on_foot, dropped_into_quarry,
           next_nag_time, next_obj_refresh, stage_enter_time, mission_complete_at,
           start_front_x, start_front_z,
           initial_weapon_mask, initial_ammo, initial_radar_state,
           foot_start_x, foot_start_z,
           pod_baseline_health, pod_baseline_ammo, pod_picked_up,
           initial_scrap, recy_deployed_at,
           craft, target1, target2, nav_beacon,
           ammo_pod, repair_pod, badger_turret, turret_drone,
           wingman, wingman_drone, geyser, recycler, scavenger,
           scrap1, scrap2, scrap3
end

function Load(...)
    local arg = {...}
    if #arg > 0 then
        start_done, stage, substep,
        course_path, on_point, forgiveness,
        course_start_time, course_elapsed, warned_on_foot, dropped_into_quarry,
        next_nag_time, next_obj_refresh, stage_enter_time, mission_complete_at,
        start_front_x, start_front_z,
        initial_weapon_mask, initial_ammo, initial_radar_state,
        foot_start_x, foot_start_z,
        pod_baseline_health, pod_baseline_ammo, pod_picked_up,
        initial_scrap, recy_deployed_at,
        craft, target1, target2, nav_beacon,
        ammo_pod, repair_pod, badger_turret, turret_drone,
        wingman, wingman_drone, geyser, recycler, scavenger,
        scrap1, scrap2, scrap3 = unpack(arg)
    end
    tip_queue = {}
    needs_post_load_refresh = true
end

-- ============================================================================
-- Safe Engine & Math Helpers
-- ============================================================================

local function SafeIsAlive(h)
    return h ~= nil and IsAlive(h)
end

local function SafeIsValid(h)
    if h == nil then return false end
    if type(IsValid) == "function" then
        return IsValid(h)
    end
    return IsAlive(h)
end

local function Dist2D(a, b)
    if not a or not b then return 999999.0 end
    local dx = (a.x or 0.0) - (b.x or 0.0)
    local dz = (a.z or 0.0) - (b.z or 0.0)
    return math.sqrt(dx * dx + dz * dz)
end

local function GetPathCount(pathName)
    if type(GetPathPointCount) == "function" then
        local ok, count = pcall(GetPathPointCount, pathName)
        if ok and type(count) == "number" and count > 0 then
            return count
        end
    end
    -- Safe fallback if GetPathPointCount is absent in a stubbed test
    local count = 0
    for i = 0, 63 do
        local pt = GetPosition(pathName, i)
        if not pt then break end
        count = i + 1
    end
    return count
end

local function GetPathPoint(pathName, index)
    local count = GetPathCount(pathName)
    if count <= 0 then return nil end
    if index < 0 then index = 0 end
    if index >= count then index = count - 1 end
    return GetPosition(pathName, index)
end

local function OffsetPos(basePos, dx, dz)
    local x = basePos.x + dx
    local z = basePos.z + dz
    local y = basePos.y
    if type(GetTerrainHeightAndNormal) == "function" then
        local ok, h = pcall(GetTerrainHeightAndNormal, SetVector(x, 0, z))
        if ok and type(h) == "number" then
            y = h + 1.0
        end
    elseif type(TerrainFindFloor) == "function" then
        local ok, h = pcall(TerrainFindFloor, x, z)
        if ok and type(h) == "number" then
            y = h + 1.0
        end
    end
    return SetVector(x, y, z)
end

local function GetFrontXZ(h)
    if not SafeIsAlive(h) then return 0.0, 1.0 end
    if type(GetFront) == "function" then
        local ok, f = pcall(GetFront, h)
        if ok and f and f.x and f.z then
            local len = math.sqrt(f.x * f.x + f.z * f.z)
            if len > 0.001 then
                return f.x / len, f.z / len
            end
        end
    end
    if type(GetTransform) == "function" then
        local ok, mat = pcall(GetTransform, h)
        if ok and mat and mat.front then
            local f = mat.front
            local len = math.sqrt(f.x * f.x + f.z * f.z)
            if len > 0.001 then
                return f.x / len, f.z / len
            end
        end
    end
    return 0.0, 1.0
end

local function SafeGetWeaponMask(h)
    if not SafeIsAlive(h) then return -1 end
    if exu and type(exu.GetSelectedWeaponMask) == "function" then
        local ok, mask = pcall(exu.GetSelectedWeaponMask, h)
        if ok and type(mask) == "number" then return mask end
    end
    if exu and type(exu.GetWeaponMask) == "function" then
        local ok, mask = pcall(exu.GetWeaponMask, h)
        if ok and type(mask) == "number" then return mask end
    end
    if type(GetWeaponMask) == "function" then
        local ok, mask = pcall(GetWeaponMask, h)
        if ok and type(mask) == "number" then return mask end
    end
    return -1
end

local function SafeGetRadarState()
    if exu and type(exu.GetRadarState) == "function" then
        local ok, st = pcall(exu.GetRadarState)
        if ok and type(st) == "number" then return st end
    end
    return -1
end

-- ============================================================================
-- Voice & Subtitle Queue (never cuts off an active line!)
-- ============================================================================

local function IsSubtitleBusy()
    if Subtitles and type(Subtitles.IsActive) == "function" then
        local ok, active = pcall(Subtitles.IsActive)
        if ok and active then return true end
    end
    return false
end

local function PlayVO(wav)
    if not wav or wav == "" then return end
    if Subtitles then
        if IsSubtitleBusy() and type(Subtitles.Queue) == "function" then
            Subtitles.Queue(wav)
        elseif type(Subtitles.Play) == "function" then
            Subtitles.Play(wav)
        else
            AudioMessage(wav)
        end
    else
        AudioMessage(wav)
    end
end

local function QueueVO(wav)
    if not wav or wav == "" then return end
    if Subtitles and type(Subtitles.Queue) == "function" then
        Subtitles.Queue(wav)
    else
        AudioMessage(wav)
    end
end

local function QueueTip(text, duration)
    if not text or text == "" then return end
    tip_queue[#tip_queue + 1] = { text = text, duration = duration or 7.0 }
end

local function FlushTipQueue()
    if #tip_queue == 0 then return end
    if IsSubtitleBusy() then return end
    local item = table.remove(tip_queue, 1)
    if Subtitles and type(Subtitles.Display) == "function" then
        Subtitles.Display(item.text, 0.85, 0.98, 1.0, item.duration)
    end
end

local function NagVO(wav, cooldown)
    local now = GetTime()
    if now < next_nag_time then return end
    if IsSubtitleBusy() then return end
    next_nag_time = now + (cooldown or 16.0)
    PlayVO(wav)
end

-- ============================================================================
-- Objective Panel & Nav Beacon Helpers (<= 4 lines; never overflows 10-slot cap)
-- ============================================================================

local function ClearNavBeacon()
    if SafeIsValid(nav_beacon) then
        pcall(SetObjectiveOff, nav_beacon)
        RemoveObject(nav_beacon)
    end
    nav_beacon = nil
end

local function PlaceNavBeacon(pos, label)
    if not pos then return end
    ClearNavBeacon()
    -- apcamr is a non-unit nav camera/beacon: NEVER call SetIndependence on it.
    local placedPos = OffsetPos(pos, 0.0, 0.0)
    local h = BuildObject("apcamr", 1, placedPos)
    if h then
        nav_beacon = h
        SetObjectiveOn(h)
        SetObjectiveName(h, label or "Next Marker")
    end
end

local function ShowStepObjectives(title, stepLine, tipLine)
    ClearObjectives()
    AddObjective("misn01_title", "yellow", 30.0, title)
    if stepLine and stepLine ~= "" then
        AddObjective("misn01_step", "white", 30.0, stepLine)
    end
    if tipLine and tipLine ~= "" then
        AddObjective("misn01_tip", "green", 30.0, tipLine)
    end
    next_obj_refresh = GetTime() + OBJECTIVE_REFRESH_SEC
end

local function RefreshCurrentObjectives()
    if stage == STAGE.LOOK_AROUND then
        ShowStepObjectives(
            "TRAINING 1/" .. TOTAL_STAGES .. ": LOOK AROUND",
            "Move the mouse to look around you.",
            "Press " .. keys.objectives .. " anytime to check your objectives."
        )
    elseif stage == STAGE.ENTER_CRAFT then
        ShowStepObjectives(
            "TRAINING 2/" .. TOTAL_STAGES .. ": BOARD YOUR SCOUT",
            "Walk up to the Scout Tank and press " .. keys.hop .. " to get in.",
            "Follow the green beacon marked 'Your Scout Tank'."
        )
    elseif stage == STAGE.DRIVE_COURSE then
        ShowStepObjectives(
            "TRAINING 3/" .. TOTAL_STAGES .. ": PYLON COURSE",
            "Drive with " .. keys.forward .. "/" .. keys.reverse .. " and steer with the mouse.",
            "Follow the beacon through the glowing pylons!"
        )
    elseif stage == STAGE.QUARRY_DROP then
        ShowStepObjectives(
            "TRAINING 4/" .. TOTAL_STAGES .. ": QUARRY JUMP",
            "Drive off the quarry rim and hold " .. keys.jump .. " to cushion your landing.",
            "Head for the marker on the quarry floor."
        )
    elseif stage == STAGE.QUARRY_CLIMB then
        ShowStepObjectives(
            "TRAINING 5/" .. TOTAL_STAGES .. ": LEDGE CLIMB",
            "Hold " .. keys.jump .. " to hop from ledge to ledge out of the quarry.",
            "Follow the marker on each ledge up to the rim."
        )
    elseif stage == STAGE.TARGET_AND_WEAPONS then
        if substep == 0 then
            ShowStepObjectives(
                "TRAINING 6/" .. TOTAL_STAGES .. ": TARGETING",
                "Aim near the first dummy target and press " .. keys.target .. " to lock on.",
                "Drive toward the marker to bring it into range."
            )
        elseif substep == 1 then
            ShowStepObjectives(
                "TRAINING 6/" .. TOTAL_STAGES .. ": WEAPONS",
                "Press " .. keys.cycleWeapon .. " to switch weapons (or " .. keys.linkWeapons .. " to link them).",
                "Watch your active weapon in the lower-right HUD."
            )
        else
            ShowStepObjectives(
                "TRAINING 6/" .. TOTAL_STAGES .. ": STRAFE & FIRE",
                "Strafe with " .. keys.strafeLeft .. "/" .. keys.strafeRight .. " and fire with " .. keys.fire .. " to destroy Target 1.",
                "Watch your ammo and hull bars in the HUD."
            )
        end
    elseif stage == STAGE.PODS_AND_TARGET2 then
        if not pod_picked_up then
            ShowStepObjectives(
                "TRAINING 7/" .. TOTAL_STAGES .. ": AMMO & REPAIR PODS",
                "Drive over the glowing Ammo or Repair pod to resupply.",
                "Pickups keep your ship topped up in battle."
            )
        else
            ShowStepObjectives(
                "TRAINING 7/" .. TOTAL_STAGES .. ": TARGET 2",
                "Head to Combat Target 2 and destroy it with " .. keys.fire .. ".",
                "Press " .. keys.target .. " to keep it locked on your HUD."
            )
        end
    elseif stage == STAGE.EJECT_AND_REENTER then
        if substep == 0 then
            ShowStepObjectives(
                "TRAINING 8/" .. TOTAL_STAGES .. ": ON FOOT",
                "Press " .. keys.hop .. " to hop out of your Scout Tank.",
                "(In an emergency, " .. keys.eject .. " ejects straight up!)"
            )
        elseif substep == 1 then
            ShowStepObjectives(
                "TRAINING 8/" .. TOTAL_STAGES .. ": WALK ON FOOT",
                "Use " .. keys.forward .. "/" .. keys.reverse .. "/" .. keys.strafeLeft .. "/" .. keys.strafeRight .. " to walk a few steps.",
                "Pilots can capture empty enemy ships on foot!"
            )
        else
            ShowStepObjectives(
                "TRAINING 8/" .. TOTAL_STAGES .. ": GET BACK IN",
                "Walk back to your Scout Tank and press " .. keys.hop .. " to board.",
                "Follow the beacon on your Scout Tank."
            )
        end
    elseif stage == STAGE.RADAR_AND_MAP then
        ShowStepObjectives(
            "TRAINING 9/" .. TOTAL_STAGES .. ": RADAR & MAP",
            "Press " .. keys.radar .. " to expand your radar into a full map.",
            "Green blips are friends; red blips are enemies."
        )
    elseif stage == STAGE.BADGER_TURRET then
        if substep == 0 then
            ShowStepObjectives(
                "TRAINING 10/" .. TOTAL_STAGES .. ": SELECT TURRET",
                "Aim at the Badger Turret and press " .. keys.command .. " to select it.",
                "Green diamond shows it is listening to your orders."
            )
        elseif substep == 1 then
            ShowStepObjectives(
                "TRAINING 10/" .. TOTAL_STAGES .. ": DEPLOY TURRET",
                "Point at the ground nearby and press " .. keys.command .. " to send it there.",
                "Once it arrives, the Badger deploys automatically."
            )
        else
            ShowStepObjectives(
                "TRAINING 10/" .. TOTAL_STAGES .. ": TURRET DEFENSE",
                "Watch your deployed Badger Turret destroy the approaching drone!",
                "You can also help finish it off."
            )
        end
    elseif stage == STAGE.WINGMAN_ORDERS then
        if substep == 0 then
            ShowStepObjectives(
                "TRAINING 11/" .. TOTAL_STAGES .. ": COMMAND A WINGMAN",
                "Aim at your Wingman, press " .. keys.command .. " to select, then order Follow/Go-To/Attack.",
                "Point at the dummy target and press " .. keys.command .. " to order an Attack!"
            )
        else
            ShowStepObjectives(
                "TRAINING 11/" .. TOTAL_STAGES .. ": WINGMAN ATTACK",
                "Destroy the practice drone with your Wingman!",
                "Wingmen follow your orders across the whole campaign."
            )
        end
    elseif stage == STAGE.SCAV_AND_RECYCLER then
        ShowStepObjectives(
            "TRAINING 12/" .. TOTAL_STAGES .. ": SCRAP & RECYCLER",
            "Watch or order your Scavenger (" .. keys.command .. ") to scoop scrap for the Recycler.",
            "Scrap fuels your Recycler to build units and defenses."
        )
    elseif stage == STAGE.COMPLETE then
        ShowStepObjectives(
            "TRAINING COMPLETE!",
            "Outstanding work, Commander! You are ready for the campaign.",
            "Mission will conclude in a moment."
        )
    end
end

-- ============================================================================
-- Stage Transitions & Spawners
-- ============================================================================

local function EnterStage(newStage)
    stage = newStage
    substep = 0
    stage_enter_time = GetTime()
    next_nag_time = stage_enter_time + 15.0
    ClearNavBeacon()

    local player = GetPlayerHandle()
    local playerPos = SafeIsAlive(player) and GetPosition(player) or SetVector(666, 50, 100817)

    if newStage == STAGE.LOOK_AROUND then
        start_front_x, start_front_z = GetFrontXZ(player)
        PlayVO("misn0101.wav")
        QueueTip("Move your mouse to look around, Commander. Press " .. keys.objectives .. " anytime to view your objectives.", 6.0)

    elseif newStage == STAGE.ENTER_CRAFT then
        if SafeIsValid(craft) then
            SetObjectiveOn(craft)
            SetObjectiveName(craft, "Your Scout Tank")
        end
        QueueTip("Walk over to your Scout Tank and press " .. keys.hop .. " to climb inside.", 6.0)

    elseif newStage == STAGE.DRIVE_COURSE then
        if SafeIsValid(craft) then
            SetObjectiveOff(craft)
        end
        course_path = 1
        on_point = 0
        course_start_time = GetTime()
        StartCockpitTimerUp(0, 300, 240)
        local p0 = GetPathPoint("path_1", 0)
        if p0 then PlaceNavBeacon(p0, "Course Start") end

    elseif newStage == STAGE.QUARRY_DROP then
        on_point = 0
        dropped_into_quarry = false
        PlayVO("misn0104.wav")
        local p0 = GetPathPoint("path_3", 0)
        if p0 then PlaceNavBeacon(p0, "Quarry Rim") end

    elseif newStage == STAGE.QUARRY_CLIMB then
        on_point = 0
        -- Increase forgiveness on jump ledges, matching C++ (* 1.5)
        forgiveness = math.max(forgiveness, 65.0)
        PlayVO("misn0105.wav")
        QueueVO("misn0107.wav")
        local p0 = GetPathPoint("path_5", 0)
        if p0 then PlaceNavBeacon(p0, "Ledge 1") end

    elseif newStage == STAGE.TARGET_AND_WEAPONS then
        StopCockpitTimer()
        course_elapsed = math.max(0.0, GetTime() - course_start_time)
        if course_elapsed <= FAST_COURSE_TIME_SEC then
            PlayVO("misn0114.wav")
        else
            PlayVO("misn0115.wav")
        end
        QueueVO("misn0109.wav")
        QueueVO("misn0110.wav")
        if SafeIsAlive(target1) then
            SetObjectiveOn(target1)
            SetObjectiveName(target1, "Combat Target 1")
        end
        initial_weapon_mask = SafeGetWeaponMask(craft)
        initial_ammo = SafeIsAlive(craft) and (GetCurAmmo(craft) or 0) or 0

    elseif newStage == STAGE.PODS_AND_TARGET2 then
        pod_picked_up = false
        PlayVO("misn0113.wav")
        -- Ensure an ammo pod and a repair pod are available near Target 1
        local podCenter = SafeIsValid(ammo_pod) and GetPosition(ammo_pod) or OffsetPos(playerPos, 20.0, 15.0)
        if not SafeIsValid(ammo_pod) then
            ammo_pod = BuildObject("apammo", 1, podCenter)
        end
        if not SafeIsValid(repair_pod) then
            repair_pod = BuildObject("aprepa", 1, OffsetPos(podCenter, 10.0, 6.0))
        end
        -- Gently trim hull/ammo slightly if full so the pickup is immediately usable
        if SafeIsValid(craft) then
            local maxH = GetMaxHealth(craft) or 1000
            local curH = GetCurHealth(craft) or maxH
            if curH > maxH * 0.90 then
                SetCurHealth(craft, math.floor(maxH * 0.85))
            end
            local maxA = GetMaxAmmo(craft) or 1000
            local curA = GetCurAmmo(craft) or maxA
            if curA > maxA * 0.90 then
                SetCurAmmo(craft, math.floor(maxA * 0.85))
            end
            pod_baseline_health = GetCurHealth(craft) or 0
            pod_baseline_ammo = GetCurAmmo(craft) or 0
        end
        if SafeIsValid(repair_pod) then
            SetObjectiveOn(repair_pod)
            SetObjectiveName(repair_pod, "Repair Pod")
        elseif SafeIsValid(ammo_pod) then
            SetObjectiveOn(ammo_pod)
            SetObjectiveName(ammo_pod, "Ammo Pod")
        end
        QueueTip("Drive over the glowing Repair or Ammo pod to top up your ship, then head to Combat Target 2.", 7.0)

    elseif newStage == STAGE.EJECT_AND_REENTER then
        if SafeIsAlive(target2) then SetObjectiveOff(target2) end
        QueueTip("Press " .. keys.hop .. " to hop out of your Scout Tank on foot. Walk a few steps, then press " .. keys.hop .. " near it to climb back in.", 8.0)

    elseif newStage == STAGE.RADAR_AND_MAP then
        if SafeIsAlive(craft) then SetObjectiveOff(craft) end
        initial_radar_state = SafeGetRadarState()
        QueueTip("Check your radar in the bottom-left! Press " .. keys.radar .. " to toggle the big tactical map.", 7.0)

    elseif newStage == STAGE.BADGER_TURRET then
        local turretPos = OffsetPos(playerPos, 24.0, 18.0)
        badger_turret = BuildObject("avturr", 1, turretPos)
        if SafeIsAlive(badger_turret) then
            SetObjectiveOn(badger_turret)
            SetObjectiveName(badger_turret, "Badger Turret")
        end
        PlayVO("misn0117.wav")
        QueueVO("misn0118.wav")

    elseif newStage == STAGE.WINGMAN_ORDERS then
        if SafeIsAlive(badger_turret) then SetObjectiveOff(badger_turret) end
        local wingPos = OffsetPos(playerPos, -22.0, 18.0)
        wingman = BuildObject("avfigh", 1, wingPos)
        local dronePos = OffsetPos(playerPos, 0.0, 75.0)
        wingman_drone = BuildObject("avtest", 2, dronePos)
        if SafeIsAlive(wingman) then
            SetObjectiveOn(wingman)
            SetObjectiveName(wingman, "Your Wingman")
        end
        if SafeIsAlive(wingman_drone) then
            SetObjectiveOn(wingman_drone)
            SetObjectiveName(wingman_drone, "Practice Drone")
        end
        QueueTip("Aim at your Wingman and press " .. keys.command .. " to select them. Then aim at the Practice Drone and press " .. keys.command .. " to order an attack!", 9.0)

    elseif newStage == STAGE.SCAV_AND_RECYCLER then
        if SafeIsAlive(wingman) then SetObjectiveOff(wingman) end
        if SafeIsAlive(wingman_drone) then SetObjectiveOff(wingman_drone) end

        -- PRODUCER GATE: spawn geyser first, set max scrap + pilots, deploy Recycler on geyser
        local geyserPos = OffsetPos(playerPos, 55.0, 20.0)
        geyser = BuildObject("eggeizr1", 0, geyserPos)
        SetMaxScrap(1, 40)
        SetScrap(1, 0)
        AddPilot(1, 5)
        initial_scrap = GetScrap(1) or 0
        recy_deployed_at = 0.0

        local recyPos = OffsetPos(geyserPos, -14.0, -8.0)
        recycler = BuildObject("avrecy", 1, recyPos)
        if SafeIsAlive(recycler) and SafeIsValid(geyser) then
            Goto(recycler, geyser, 0)
            SetObjectiveOn(recycler)
            SetObjectiveName(recycler, "NSDF Recycler")
        end

        local scavPos = OffsetPos(geyserPos, -26.0, 16.0)
        scavenger = BuildObject("avscav", 1, scavPos)
        scrap1 = BuildObject("npscr1", 0, OffsetPos(scavPos, 14.0, 8.0))
        scrap2 = BuildObject("npscr1", 0, OffsetPos(scavPos, 18.0, 2.0))
        scrap3 = BuildObject("npscr1", 0, OffsetPos(scavPos, 12.0, 14.0))
        if SafeIsAlive(scavenger) then
            SetObjectiveOn(scavenger)
            SetObjectiveName(scavenger, "Scavenger")
        end
        QueueTip("That is your Recycler and Scavenger! Order the Scavenger (" .. keys.command .. ") onto the scrap pieces—or watch it scoop bio-metal back to the Recycler.", 9.0)

    elseif newStage == STAGE.COMPLETE then
        if SafeIsAlive(recycler) then SetObjectiveOff(recycler) end
        if SafeIsAlive(scavenger) then SetObjectiveOff(scavenger) end
        PlayVO("misn0121.wav")
        mission_complete_at = GetTime() + 6.0
        SucceedMission(mission_complete_at, "misn01w1.des")
    end

    RefreshCurrentObjectives()
end

-- ============================================================================
-- No-Fail Safety Net (never fails the mission; gently replaces lost Scout)
-- ============================================================================

local function EnsurePlayerCraft()
    -- An empty parked Scout Tank has IsValid(craft)==true but IsAlive(craft)==false!
    if SafeIsValid(craft) then return end
    local player = GetPlayerHandle()
    local basePos = SafeIsAlive(player) and GetPosition(player) or SetVector(666, 50, 100817)
    local spawnPos = OffsetPos(basePos, 12.0, 12.0)
    craft = BuildObject("avfigh", 1, spawnPos)
    if SafeIsValid(craft) then
        SetObjectiveOn(craft)
        SetObjectiveName(craft, "Replacement Scout Tank")
        QueueTip("No problem, Commander! A fresh Scout Tank has been dropped right beside you. Press " .. keys.hop .. " to climb in.", 7.0)
    end
end

-- ============================================================================
-- Path Following Helper (2D XZ distance + GetPathPointCount)
-- ============================================================================

local function UpdatePathProgress(playerPos, pathName, nagWav, beaconPrefix)
    local count = GetPathCount(pathName)
    if count <= 0 then return true end
    if on_point >= count - 1 then return true end

    local curPt = GetPathPoint(pathName, on_point)
    local curDist = Dist2D(playerPos, curPt)

    if curDist > forgiveness then
        NagVO(nagWav, 16.0)
    end

    -- Advance across any waypoints we have passed or gotten closer to
    local advanced = false
    while on_point < count - 1 do
        local nextPt = GetPathPoint(pathName, on_point + 1)
        local nextDist = Dist2D(playerPos, nextPt)
        if nextDist < curDist or nextDist < (forgiveness * 0.65) then
            on_point = on_point + 1
            curPt = nextPt
            curDist = nextDist
            advanced = true
        else
            break
        end
    end

    if on_point >= count - 1 then
        return true
    end

    -- Keep beacon a couple points ahead so the player sees where to steer next
    if advanced or not SafeIsValid(nav_beacon) then
        local lookAhead = math.min(on_point + 2, count - 1)
        local markerPt = GetPathPoint(pathName, lookAhead)
        if markerPt then
            PlaceNavBeacon(markerPt, beaconPrefix .. " " .. tostring(lookAhead + 1))
        end
    end
    return false
end

-- ============================================================================
-- Lifecycle Callbacks
-- ============================================================================

function Start()
    Subtitles.Initialize("durations.csv")
    LoadKeyBindings()
    DiffUtils.SetupTeams(1, 2, 0)

    local diff_idx = (DiffUtils.Get and DiffUtils.Get().index) or 1
    forgiveness = math.max(38.0, 62.0 - (diff_idx * 5.0))
end

function Update()
    if needs_post_load_refresh then
        needs_post_load_refresh = false
        Subtitles.Initialize("durations.csv")
        LoadKeyBindings()
        RefreshCurrentObjectives()
    end

    Subtitles.Update()
    if exu and exu.UpdateOrdnance then
        exu.UpdateOrdnance()
    end

    local player = GetPlayerHandle()
    if not SafeIsAlive(player) then
        return
    end
    local playerPos = GetPosition(player)

    if not start_done then
        start_done = true
        craft = GetHandle("avfigh0_wingman")
        target1 = GetHandle("svturr0_turrettank")
        target2 = GetHandle("svturr1_turrettank")
        ammo_pod = GetHandle("apammo0_ammopack")
        EnterStage(STAGE.LOOK_AROUND)
        return
    end

    FlushTipQueue()
    EnsurePlayerCraft()

    if GetTime() >= next_obj_refresh and stage < STAGE.COMPLETE then
        RefreshCurrentObjectives()
    end

    -- ------------------------------------------------------------------------
    -- Stage 1: Look around with the mouse
    -- ------------------------------------------------------------------------
    if stage == STAGE.LOOK_AROUND then
        local fx, fz = GetFrontXZ(player)
        local dot = fx * start_front_x + fz * start_front_z
        -- Advance as soon as the player rotates ~20 deg OR already climbed into the Scout
        if dot < 0.94 or player == craft then
            if player == craft then
                EnterStage(STAGE.DRIVE_COURSE)
            else
                EnterStage(STAGE.ENTER_CRAFT)
            end
        end

    -- ------------------------------------------------------------------------
    -- Stage 2: Board the Scout Tank
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.ENTER_CRAFT then
        if player == craft then
            EnterStage(STAGE.DRIVE_COURSE)
        else
            local p1Start = GetPathPoint("path_1", 0)
            if p1Start and Dist2D(playerPos, p1Start) < forgiveness and not warned_on_foot then
                warned_on_foot = true
                PlayVO("misn0122.wav")
            end
        end

    -- ------------------------------------------------------------------------
    -- Stage 3: Drive the pylon course (path_1 -> path_2)
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.DRIVE_COURSE then
        if player ~= craft then
            if not warned_on_foot then
                warned_on_foot = true
                PlayVO("misn0122.wav")
            else
                NagVO("misn0122.wav", 18.0)
            end
            return
        end

        if course_path == 1 then
            local done1 = UpdatePathProgress(playerPos, "path_1", "misn0103.wav", "Pylon Gate")
            if done1 then
                course_path = 2
                on_point = 0
                local p2Start = GetPathPoint("path_2", 0)
                if p2Start then PlaceNavBeacon(p2Start, "Pylon Gate") end
            end
        else
            local done2 = UpdatePathProgress(playerPos, "path_2", "misn0103.wav", "Pylon Gate")
            if done2 then
                EnterStage(STAGE.QUARRY_DROP)
            end
        end

    -- ------------------------------------------------------------------------
    -- Stage 4: Drive off quarry rim (path_3) & cushion landing with Jump
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.QUARRY_DROP then
        if not dropped_into_quarry then
            local done3 = UpdatePathProgress(playerPos, "path_3", "misn0103.wav", "Quarry Rim")
            if done3 then
                dropped_into_quarry = true
                local p5Start = GetPathPoint("path_5", 0)
                if p5Start then PlaceNavBeacon(p5Start, "Quarry Floor") end
            end
        else
            local p5Start = GetPathPoint("path_5", 0)
            -- Complete as soon as player approaches the quarry floor jump start
            if not p5Start or Dist2D(playerPos, p5Start) < (forgiveness * 1.8) then
                EnterStage(STAGE.QUARRY_CLIMB)
            end
        end

    -- ------------------------------------------------------------------------
    -- Stage 5: Ledge-to-ledge jumps out of the quarry (path_5)
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.QUARRY_CLIMB then
        if player ~= craft then
            NagVO("misn0122.wav", 18.0)
            return
        end
        local done5 = UpdatePathProgress(playerPos, "path_5", "misn0108.wav", "Jump Ledge")
        if done5 then
            EnterStage(STAGE.TARGET_AND_WEAPONS)
        end

    -- ------------------------------------------------------------------------
    -- Stage 6: Targeting (T), Weapons Switching/Linking, Strafing & Target 1
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.TARGET_AND_WEAPONS then
        if not SafeIsAlive(target1) then
            HideCockpitTimer()
            EnterStage(STAGE.PODS_AND_TARGET2)
            return
        end

        local distToT1 = Dist2D(playerPos, GetPosition(target1))
        if substep == 0 then
            if distToT1 < 180.0 and not warned_on_foot then
                -- Reuse local trigger check via substep_hint flag? Keep simple:
                -- hide timer and play misn0116 once close enough to target
                HideCockpitTimer()
            end
            if distToT1 < 160.0 and GetTime() > stage_enter_time + 2.0 and initial_ammo >= 0 then
                HideCockpitTimer()
                PlayVO("misn0116.wav")
                initial_ammo = -2 -- mark misn0116 played
            end
            if GetUserTarget() == target1 then
                HideCockpitTimer()
                substep = 1
                initial_weapon_mask = SafeGetWeaponMask(craft)
                initial_ammo = SafeIsAlive(craft) and (GetCurAmmo(craft) or 0) or 0
                QueueTip("Great lock! Now press " .. keys.cycleWeapon .. " to switch weapons, or " .. keys.linkWeapons .. " to link them together.", 7.0)
                RefreshCurrentObjectives()
            end
        elseif substep == 1 then
            local curMask = SafeGetWeaponMask(craft)
            local curAmmo = SafeIsAlive(craft) and (GetCurAmmo(craft) or 0) or 0
            local maskChanged = (initial_weapon_mask >= 0 and curMask >= 0 and curMask ~= initial_weapon_mask)
            local fired = (initial_ammo > 0 and curAmmo < initial_ammo)
            if maskChanged or fired then
                substep = 2
                PlayVO("misn0111.wav")
                RefreshCurrentObjectives()
            end
        end

    -- ------------------------------------------------------------------------
    -- Stage 7: Ammo & Repair Pods + Target 2
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.PODS_AND_TARGET2 then
        if not pod_picked_up then
            local curH = SafeIsValid(craft) and (GetCurHealth(craft) or 0) or 0
            local curA = SafeIsValid(craft) and (GetCurAmmo(craft) or 0) or 0
            local podGone = (not SafeIsValid(repair_pod)) or (not SafeIsValid(ammo_pod))
            local healed = (pod_baseline_health > 0 and curH > pod_baseline_health + 10)
            local rearmed = (pod_baseline_ammo > 0 and curA > pod_baseline_ammo + 10)
            if podGone or healed or rearmed then
                pod_picked_up = true
                if SafeIsValid(repair_pod) then SetObjectiveOff(repair_pod) end
                if SafeIsValid(ammo_pod) then SetObjectiveOff(ammo_pod) end
                if SafeIsAlive(target2) then
                    SetObjectiveOn(target2)
                    SetObjectiveName(target2, "Combat Target 2")
                end
                QueueTip("Nice pickup! Now head to Combat Target 2 and take it down.", 6.0)
                RefreshCurrentObjectives()
            end
        end

        if not SafeIsAlive(target2) then
            EnterStage(STAGE.EJECT_AND_REENTER)
        end

    -- ------------------------------------------------------------------------
    -- Stage 8: Eject / Hop Out, Move on Foot, Re-enter Vehicle
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.EJECT_AND_REENTER then
        if substep == 0 then
            if player ~= craft then
                substep = 1
                foot_start_x = playerPos.x
                foot_start_z = playerPos.z
                QueueTip("You're on foot! Walk a few steps around with " .. keys.forward .. "/" .. keys.reverse .. "/" .. keys.strafeLeft .. "/" .. keys.strafeRight .. ".", 6.0)
                RefreshCurrentObjectives()
            end
        elseif substep == 1 then
            if player == craft then
                -- Climbed right back in; gently ask to take a few steps on foot first
                substep = 0
                RefreshCurrentObjectives()
            else
                local moved = Dist2D(playerPos, { x = foot_start_x, z = foot_start_z })
                if moved >= 4.0 then
                    substep = 2
                    if SafeIsValid(craft) then
                        SetObjectiveOn(craft)
                        SetObjectiveName(craft, "Your Scout Tank")
                    end
                    QueueTip("Good! Now walk back to your Scout Tank and press " .. keys.hop .. " to climb back inside.", 6.0)
                    RefreshCurrentObjectives()
                end
            end
        elseif substep == 2 then
            if player == craft then
                EnterStage(STAGE.RADAR_AND_MAP)
            end
        end

    -- ------------------------------------------------------------------------
    -- Stage 9: Radar & Map Toggle
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.RADAR_AND_MAP then
        local curRadar = SafeGetRadarState()
        local radarToggled = (initial_radar_state >= 0 and curRadar >= 0 and curRadar ~= initial_radar_state)
        local keyPressed = false
        if exu and type(exu.GetGameKey) == "function" then
            local ok, pressed = pcall(exu.GetGameKey, "CAPS")
            if ok and pressed then keyPressed = true end
        end
        if radarToggled or keyPressed then
            EnterStage(STAGE.BADGER_TURRET)
        end

    -- ------------------------------------------------------------------------
    -- Stage 10: Badger Turret (Smart Reticle, Space Select, Space Deploy, Fire)
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.BADGER_TURRET then
        if not SafeIsAlive(badger_turret) then
            -- Gently respawn if lost
            badger_turret = BuildObject("avturr", 1, OffsetPos(playerPos, 24.0, 18.0))
            if SafeIsAlive(badger_turret) then
                SetObjectiveOn(badger_turret)
                SetObjectiveName(badger_turret, "Badger Turret")
            end
            return
        end

        if substep == 0 then
            if IsSelected(badger_turret) then
                substep = 1
                PlayVO("misn0119.wav")
                RefreshCurrentObjectives()
            end
        elseif substep == 1 then
            local cmd = GetCurrentCommand(badger_turret)
            local ordered = (cmd ~= nil and cmd ~= AiCommand.NONE) or IsDeployed(badger_turret)
            if ordered then
                substep = 2
                local tPos = GetPosition(badger_turret)
                turret_drone = BuildObject("avtest", 2, OffsetPos(tPos, 45.0, 35.0))
                if SafeIsAlive(turret_drone) then
                    SetObjectiveOn(turret_drone)
                    SetObjectiveName(turret_drone, "Approaching Drone")
                end
                PlayVO("misn0120.wav")
                RefreshCurrentObjectives()
            end
        elseif substep == 2 then
            if not SafeIsAlive(turret_drone) then
                EnterStage(STAGE.WINGMAN_ORDERS)
            end
        end

    -- ------------------------------------------------------------------------
    -- Stage 11: Wingman Orders (Follow, Go-To, Attack)
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.WINGMAN_ORDERS then
        if not SafeIsAlive(wingman) then
            wingman = BuildObject("avfigh", 1, OffsetPos(playerPos, -20.0, 15.0))
            if SafeIsAlive(wingman) then
                SetObjectiveOn(wingman)
                SetObjectiveName(wingman, "Your Wingman")
            end
        end

        if substep == 0 then
            local cmd = SafeIsAlive(wingman) and GetCurrentCommand(wingman) or AiCommand.NONE
            if (cmd ~= nil and cmd ~= AiCommand.NONE) or not SafeIsAlive(wingman_drone) then
                substep = 1
                if SafeIsAlive(wingman) and SafeIsAlive(wingman_drone) and cmd ~= AiCommand.ATTACK then
                    -- Let the player's order stand; if they ordered Follow/Go-To, praise them and prompt Attack
                    QueueTip("Great order! Now aim at the Practice Drone and press " .. keys.command .. " to send your Wingman to attack it.", 7.0)
                end
                RefreshCurrentObjectives()
            end
        end

        if not SafeIsAlive(wingman_drone) then
            EnterStage(STAGE.SCAV_AND_RECYCLER)
        end

    -- ------------------------------------------------------------------------
    -- Stage 12: Scavenger, Scrap & Recycler
    -- ------------------------------------------------------------------------
    elseif stage == STAGE.SCAV_AND_RECYCLER then
        -- Ensure Recycler finishes deploying on its geyser
        if SafeIsAlive(recycler) and not IsDeployed(recycler) and SafeIsValid(geyser) then
            if Dist2D(GetPosition(recycler), GetPosition(geyser)) < 12.0 then
                Deploy(recycler)
            end
        elseif SafeIsAlive(recycler) and IsDeployed(recycler) and recy_deployed_at == 0.0 then
            recy_deployed_at = GetTime()
        end

        -- Once Recycler has been deployed for 2s, if Scavenger is still idle and player hasn't ordered it yet,
        -- gently nudge it to demonstrate scavenging if scrap is right beside it
        if recy_deployed_at > 0.0 and GetTime() > recy_deployed_at + 4.0 and SafeIsAlive(scavenger) then
            local cmd = GetCurrentCommand(scavenger)
            if cmd == nil or cmd == AiCommand.NONE then
                local targetScrap = (SafeIsValid(scrap1) and scrap1)
                    or (SafeIsValid(scrap2) and scrap2)
                    or (SafeIsValid(scrap3) and scrap3)
                if targetScrap then
                    Pickup(scavenger, targetScrap, 0)
                end
            end
        end

        local curScrap = GetScrap(1) or 0
        if curScrap > initial_scrap then
            EnterStage(STAGE.COMPLETE)
        end
    end
end

-- Expose read-only test hooks for offline unit verification
_MISN01_TEST = {
    STAGE = STAGE,
    GetStage = function() return stage, substep end,
    GetKeys = function() return keys end,
    GetHandles = function()
        return {
            craft = craft,
            target1 = target1,
            target2 = target2,
            nav_beacon = nav_beacon,
            ammo_pod = ammo_pod,
            repair_pod = repair_pod,
            badger_turret = badger_turret,
            turret_drone = turret_drone,
            wingman = wingman,
            wingman_drone = wingman_drone,
            geyser = geyser,
            recycler = recycler,
            scavenger = scavenger,
        }
    end,
}
