-- Debug-only "start a mission at phase N" for testers (BZR #1321). Docs/DEBUG_START_PHASE.md.
-- A tester writes <game>\campaignReimagined_debug.cfg (next to campaignReimagined_settings.cfg) with one line:
--   StartPhase=<mission>:<n>        e.g. StartPhase=misns6:2
-- Nothing ships that file (Tools/Validate-CampaignRepository.py refuses one in the repository or the shipping lock),
-- so a player's install never jumps. Without the file, or in a network game, this module does nothing.
-- Each mission lists its phases in its CRCCARuntime config (debugPhases); the runtime reads the request at a fresh
-- Start (never on Load) and applies the phase once, single player only, right after the body's first frame.
local CRDebugStart = {}
CRDebugStart.FILE = "campaignReimagined_debug.cfg"

local function bzfileModule()
    local ok, module = pcall(require, "bzfile")
    if ok and type(module) == "table" then return module end
    return nil
end

function CRDebugStart.Path(bzfile)
    local dir = "."
    if bzfile and type(bzfile.GetWorkingDirectory) == "function" then
        local ok, value = pcall(bzfile.GetWorkingDirectory)
        if ok and type(value) == "string" and value ~= "" then dir = value:gsub("[\\/]+$", "") end
    end
    return dir .. "\\" .. CRDebugStart.FILE
end

-- "StartPhase = misns6:2" -> "misns6", 2. Comments (; or #) and other keys are ignored.
function CRDebugStart.Parse(line)
    local text = tostring(line or ""):gsub("%s*[;#].*$", "")
    local mission, phase = text:match("^%s*[Ss]tart[Pp]hase%s*=%s*([%w_]+)%s*:%s*(%d+)%s*$")
    if not mission then return nil end
    return string.lower(mission), tonumber(phase)
end

-- Reads the cfg through bzfile; returns the mission id and phase of the last StartPhase line, or nil.
function CRDebugStart.Read(bzfile)
    bzfile = bzfile or bzfileModule()
    if not bzfile or type(bzfile.Open) ~= "function" then return nil end
    local okOpen, f = pcall(bzfile.Open, CRDebugStart.Path(bzfile), "r")
    if not okOpen or not f then return nil end
    local mission, phase
    local ok = pcall(function()
        local line = f:Readln()
        while line do
            local m, n = CRDebugStart.Parse(line)
            if m then mission, phase = m, n end
            line = f:Readln()
        end
    end)
    pcall(function() f:Close() end)
    if not ok then return nil end
    return mission, phase
end

-- The phase this mission should jump to, or nil. network: true in a network game (never jumps).
function CRDebugStart.Requested(missionId, phases, network, bzfile)
    if network or type(phases) ~= "table" then return nil end
    local mission, phase = CRDebugStart.Read(bzfile)
    if mission ~= string.lower(tostring(missionId)) or not phase then return nil end
    if not phases[phase] then
        print("[CRDebugStart] " .. tostring(missionId) .. " has no phase " .. tostring(phase))
        return nil
    end
    return phase
end

-- Runs phases[n].apply(M, R, CRDebugStart) once; returns true when it ran without error.
function CRDebugStart.Apply(missionId, phases, n, M, R)
    local entry = phases and phases[n]
    if type(entry) ~= "table" or type(entry.apply) ~= "function" then return false end
    local ok, err = pcall(entry.apply, M, R, CRDebugStart)
    print("[CRDebugStart] " .. tostring(missionId) .. " phase " .. tostring(n) .. " (" .. tostring(entry.name)
        .. "): " .. (ok and "applied" or ("failed: " .. tostring(err))))
    if ok and type(DisplayMessage) == "function" then
        pcall(DisplayMessage, "[DEBUG] Started at phase " .. tostring(n) .. ": " .. tostring(entry.name))
    end
    return ok
end

-- Moves a handle to (x, z) on the ground (stock API; engine vectors are userdata, so build the final one).
function CRDebugStart.Teleport(h, x, z)
    if not h or not IsValid(h) then return false end
    local ground = type(GetTerrainHeightAndNormal) == "function" and GetTerrainHeightAndNormal(SetVector(x, 0, z))
    SetPosition(h, SetVector(x, (type(ground) == "number" and ground or 0) + 2, z))
    if type(SetVelocity) == "function" then SetVelocity(h, SetVector(0, 0, 0)) end
    return true
end

return CRDebugStart
