-- Driver for Tools/MissionTests/Test-CrossVersionSaves.py (BZR #1312). Runs one mission fixture offline in one peer:
--   save: run <seconds>, then write the mission's Save() to <file> as Lua source
--   load: run <seconds> in a fresh world, Load() the state from <file>, run <seconds> more, Save() again
-- Run from the root of the tree whose scripts and fixture are to be used:
--   lua5.1 <path>/CrossVersionSaveDriver.lua save|load <fixture.lua> <seconds> <file>
assert(_VERSION == "Lua 5.1")
local mode, fixture, seconds, file = arg[1], arg[2], tonumber(arg[3]), arg[4]
assert((mode == "save" or mode == "load") and fixture and seconds and file, "usage: save|load <fixture> <seconds> <file>")

local function number(v)
    if v ~= v then return "0/0" end
    if v == math.huge then return "1/0" end
    if v == -math.huge then return "-1/0" end
    return string.format("%.17g", v)
end
-- Lua source for a saved value. A save holds only data the engine can serialize: anything else is an error with its path.
local function serialize(v, path, seen)
    local t = type(v)
    if t == "nil" then return "nil" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then return number(v) end
    if t == "string" then return string.format("%q", v) end
    if t ~= "table" then error("Save() holds a " .. t .. " at " .. path, 0) end
    if seen[v] then error("Save() holds a table cycle at " .. path, 0) end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        local ta, tb = type(a), type(b)
        if ta ~= tb then return ta < tb end
        if ta == "number" or ta == "string" then return a < b end
        return tostring(a) < tostring(b)
    end)
    local parts = {}
    for _, k in ipairs(keys) do
        local kt = type(k)
        if kt ~= "string" and kt ~= "number" and kt ~= "boolean" then error("Save() holds a " .. kt .. " key at " .. path, 0) end
        local key = kt == "string" and string.format("%q", k) or (kt == "number" and number(k) or tostring(k))
        parts[#parts + 1] = "[" .. key .. "]=" .. serialize(v[k], path .. "." .. tostring(k), seen)
    end
    seen[v] = nil
    return "{" .. table.concat(parts, ",") .. "}"
end
local function pack(...) return {n = select("#", ...), ...} end

local F = dofile(fixture)
F.reset()
local peer = F.makePeer(1, 1, false, {})
F.connect(); F.run(1)
F.run(seconds)
if mode == "save" then
    local saved = pack(peer.env.Save())
    local out = assert(io.open(file, "w"))
    out:write("return ", serialize(saved, "Save()", {}), "\n")
    out:close()
    print("saved " .. fixture .. " after " .. seconds .. " s")
else
    local saved = assert(loadfile(file))()
    peer.env.Load(unpack(saved, 1, saved.n))
    F.run(seconds)
    serialize(pack(peer.env.Save()), "Save()", {}) -- the loaded mission saves again
    print("loaded " .. fixture .. " and ran " .. seconds .. " s")
end
