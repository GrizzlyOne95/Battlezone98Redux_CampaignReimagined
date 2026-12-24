-- CRKeyNames.lua
-- The player's own key names, for on-screen training text. Reads input.map and
-- gamekey.map and falls back to the stock keys.
--
--   local CRKeyNames = require("CRKeyNames")
--   local keys = CRKeyNames.keys      -- keys.fire, keys.command, ...
--   CRKeyNames.Load()                 -- call from Start and after a load

local bzfile = nil
do
    local ok, mod = pcall(require, "bzfile")
    if ok and type(mod) == "table" then
        bzfile = mod
    end
end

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

local function Load()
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

return { keys = keys, Load = Load }
