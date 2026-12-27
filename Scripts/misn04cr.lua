-- Misn04 Mission Script (Converted from Misn04Mission.cpp)

-- Compatibility for 1.5
SetLabel = SetLabel or SetLabel

-- EXU Initialization
local RequireFix = require("crreqfix")
RequireFix.Initialize({"campaignReimagined", "3686673790"})
local exu = require("exu")
-- MultST native Init runs before Start. Keep Montana as the only recycler.
if type(IsNetGame) == "function" and IsNetGame() then
    assert(exu.DisableStartingRecycler and exu.GetMyNetID,
        "misn04 co-op requires the bundled EXU multiplayer hooks")
    exu.DisableStartingRecycler()
end
local aiCore = require("aiCore")
local DiffUtils = require("DiffUtils")
local subtit = require("ScriptSubtitles")
local PersistentConfig = require("PersistentConfig")
local Environment = require("Environment")
local CRMarsWeather = require("CRMarsWeather")
local PlayerPilotMode = require("PlayerPilotMode")
local CRCoop = require("CRCoop")
local CRCombatAI = require("CRCombatAI")
local CRWire = require("CRWire")
-- The dropship opening (offline and co-op). A missing module falls back to the stock start.
local okDropIn, DropIn = pcall(require, "CRDropIn")
if not okDropIn then
    print("[misn04] stock opening: CRDropIn unavailable: " .. tostring(DropIn))
    DropIn = nil
end
local CRHoldOrder = require("CRHoldOrder")
local LEADER_TEAM = 1
local ENEMY_TEAM = 5
local stockWeatherWindPush = CRMarsWeather.AllowWindPush


local M
local ApplyDifficultyObjectives

-- Mission presentation transport. Only the campaign leader runs the mission
-- below; HUD/audio/removal/end calls are explicitly delivered to every peer.
-- E/A are an ordered, acknowledged event stream (eight small packets in flight,
-- retried every 0.2s). C is a replaceable camera snapshot. No tables go on wire.
-- These types do not collide with CRCoop's H/Q/K/P protocol. Join-in-progress
-- still requires a restart: native world reconstruction is not available here.
local unpackArgs = unpack or table.unpack
local native = {
    ClearObjectives = ClearObjectives, AddObjective = AddObjective,
    UpdateObjective = UpdateObjective, SetObjectiveOn = SetObjectiveOn,
    SetObjectiveOff = SetObjectiveOff, SetObjectiveName = SetObjectiveName,
    SetUserTarget = SetUserTarget, RemoveObject = RemoveObject,
    SucceedMission = SucceedMission, FailMission = FailMission,
    CameraReady = CameraReady, CameraPath = CameraPath,
    CameraFinish = CameraFinish, CameraCancelled = CameraCancelled,
    CameraObject = CameraObject,
    Play = subtit.Play, Queue = subtit.Queue, Stop = subtit.Stop,
}
local events, acknowledgements = {}, {}
local receivedEvent = 0
local pendingSeq, pendingSince
local nextEventSend, nextCameraSend = 0, 0
local cameraFrame, cameraGeneration, cameraSerial = nil, 0, 0
local remoteCameraSerial, localCameraGeneration = 0, 0
local cameraSkipped, localCameraActive = false, false
local remoteCamera

local function FromLeader(from)
    local player = CRCoop.GetPlayers()[from]
    return player and player.team == LEADER_TEAM
end

-- The dropship opening's plan (CRDropIn): numbers only, applied on every peer. Listed here, not
-- read from the module, so a guest's stream never stalls on an op it does not know even when
-- the module failed to load (it then acknowledges and drops them).
local DROP_OPS = { DropShip = true, DropCrew = true, DropGo = true }

local function ApplyPresentation(op, ...)
    if DROP_OPS[op] then
        if DropIn then
            M.dropin = M.dropin or {}
            DropIn.Apply(M.dropin, op, ...)
        end
    elseif op == "Resources" then
        local team, scrap, pilots = ...
        -- Each human owns their team resources. Do not mutate a remote team.
        if CRCoop.GetLocalTeam() == team then
            SetScrap(team, scrap)
            SetPilot(team, pilots)
        end
    elseif op == "Difficulty" then
        M.difficulty = ...
        ApplyDifficultyObjectives()
        if exu.SetDifficulty then exu.SetDifficulty(M.difficulty) end
    elseif op == "WeatherTarget" then
        if CRMarsWeather.SetTargetLevel then CRMarsWeather.SetTargetLevel(...) end
    elseif op == "WeatherForce" then
        if CRMarsWeather.ForceLevel then CRMarsWeather.ForceLevel(...) end
    elseif op == "WeatherLevel" then
        -- Guests follow the host's actual rung; their random ladder is disabled.
        if not CRCoop.IsAuthority() and CRMarsWeather.ForceLevel then
            CRMarsWeather.ForceLevel((...), 86400)
        end
    elseif op == "Label" then
        local handle, label = ...
        if type(SetLabel) == "function" and IsValid(handle) and type(label) == "string" then
            pcall(SetLabel, handle, label)
        end
    elseif op == "SucceedMission" or op == "FailMission" then
        local when, description = ...
        if localCameraActive then native.CameraFinish() end
        cameraFrame = nil
        localCameraActive = false
        M.coopResult = true
        native[op](math.max(GetTime() + 0.5, when), description)
    else
        return native[op](...)
    end
end

-- Ops whose first argument is a game object. Objects travel by identity, never by a bare
-- handle the engine may not carry: "@handle@label" (a guest resolves the label first, then
-- the replicated handle), or "!" when the leader reports the object gone. Label is the
-- event that makes a leader-side SetLabel on a spawned object true on every guest.
local HANDLE_OPS = { SetObjectiveOn = true, SetObjectiveOff = true, SetObjectiveName = true,
    SetUserTarget = true, RemoveObject = true, Label = true }
local WAIT_OPS = { SetObjectiveOn = true, SetObjectiveName = true, SetUserTarget = true, Label = true }
local GONE = "!"
-- Guests WAIT for the real object. This is only a never-hang guard: when it fires the
-- guest logs "[coop] unresolved ..." and counts it in M.coopUnresolved (the harness probe
-- reads that and expects zero).
local RESOLVE_TIMEOUT = 15
local labelSerial, announced = 0, {}
-- Targets a guest already gave up on (logged once): later events for them skip at once.
local gaveUp = {}

local function HandleText(handle)
    return type(handle) == "number" and string.format("%d", handle) or tostring(handle)
end

local function KnownLabel(handle)
    local ok, label = pcall(GetLabel, handle)
    if ok and type(label) == "string" and label ~= "" and #label <= 126 then
        local found, resolved = pcall(GetHandle, label)
        if found and resolved == handle then return label end
    end
end

-- Leader: tell every guest "this replicated handle carries this label" once.
local function AnnounceLabel(handle, label)
    if announced[handle] == label then return end
    announced[handle] = label
    events[#events + 1] = { op = "Label", args = { "@" .. HandleText(handle) .. "@" .. label, label },
        n = 2, ttl = RESOLVE_TIMEOUT, handle = handle }
end

-- Leader: the label for a target, assigning a deterministic unique one to an unlabelled
-- spawned object.
local function EnsureLabel(handle)
    local label = KnownLabel(handle)
    if not label and type(SetLabel) == "function" then
        labelSerial = labelSerial + 1
        pcall(SetLabel, handle, "crco_" .. labelSerial)
        label = KnownLabel(handle)
    end
    if label then AnnounceLabel(handle, label) end
    return label
end

local function WireHandle(handle)
    if handle == nil then return nil end
    if not IsValid(handle) then return GONE end
    local label = EnsureLabel(handle)
    if label then return "@" .. HandleText(handle) .. "@" .. label end
    return handle
end

-- Retransmissions re-check the leader's view: a marker/label target that has since died
-- is reported gone so a guest that never got it does not wait for it.
local function EventArgs(event)
    if event.handle ~= nil and WAIT_OPS[event.op] and not IsValid(event.handle) then
        local args = { unpackArgs(event.args, 1, event.n) }
        args[1] = GONE
        return args
    end
    return event.args
end

local function Present(op, ...)
    if CRCoop.IsNetworkGame() then
        if not CRCoop.IsAuthority() then return end
        local wire, handle = { ... }, nil
        if HANDLE_OPS[op] and wire[1] ~= nil then handle = wire[1]; wire[1] = WireHandle(handle) end
        events[#events + 1] = { op = op, args = wire, n = select("#", ...), ttl = RESOLVE_TIMEOUT,
            handle = handle }
    end
    return ApplyPresentation(op, ...)
end

-- Camera frames are tagged: "P" path (path, height, speed, target), "O" object (subject,
-- x, y, z, target: the dropship opening).
local function WireCameraFrame(frame)
    if frame[1] == "O" then
        return { "O", WireHandle(frame[2]), frame[3], frame[4], frame[5], WireHandle(frame[6]) }
    end
    return { frame[1], frame[2], frame[3], frame[4], WireHandle(frame[5]) }
end

-- A leader-side SetLabel on a spawned object is replicated to every guest, so the label
-- path (and GetHandle(label)) works there too.
local nativeSetLabel = SetLabel
local function SetLabel(handle, label)
    local result = nativeSetLabel and nativeSetLabel(handle, label)
    if CRCoop.IsNetworkGame() and CRCoop.IsAuthority() and type(label) == "string" and IsValid(handle) then
        AnnounceLabel(handle, label)
    end
    return result
end

-- Lexical wrappers affect this mission only; shared modules retain stock APIs.
local function ClearObjectives(...) return Present("ClearObjectives", ...) end
local function AddObjective(...) return Present("AddObjective", ...) end
local function UpdateObjective(...) return Present("UpdateObjective", ...) end
local function SetObjectiveOn(...) return Present("SetObjectiveOn", ...) end
local function SetObjectiveOff(...) return Present("SetObjectiveOff", ...) end
local function SetObjectiveName(...) return Present("SetObjectiveName", ...) end
local function SetUserTarget(...) return Present("SetUserTarget", ...) end
local function RemoveObject(...) return Present("RemoveObject", ...) end
-- Preserve the real subtitle module for Update/Initialize and return values.
subtit = setmetatable({
    Play = function(...) return Present("Play", ...) end,
    Queue = function(...) return Present("Queue", ...) end,
    Stop = function(...) return Present("Stop", ...) end,
}, { __index = subtit })

local function EndMission(op, when, description)
    if M.coopResult or M.coopPendingResult then return end
    if CRCoop.IsNetworkGame() then
        -- Flush preceding narrative/cleanup before publishing the result. Keep
        -- five seconds for result retries before native AiMission shuts down.
        M.coopPendingResult = { op, when, description }
    else
        M.coopResult = true
        native[op](when, description)
    end
end
local function SucceedMission(...) return EndMission("SucceedMission", ...) end
local function FailMission(...) return EndMission("FailMission", ...) end

local function CameraReady()
    cameraGeneration = cameraGeneration + 1
    cameraSkipped = false
    if CRCoop.IsNetworkGame() and localCameraActive then native.CameraFinish() end
    localCameraActive = true
    return native.CameraReady()
end
local function CameraPath(path, height, speed, target)
    cameraFrame = { "P", path, height, speed, target }
    -- A loaded save resumes a shot (its flag is saved) but not the native camera stack,
    -- which reads as cancelled: re-arm it offline so the shot plays and its end pops once.
    if not cameraSkipped and not localCameraActive and not CRCoop.IsNetworkGame() then
        localCameraActive = true
        native.CameraReady()
    end
    if CRCoop.IsNetworkGame() and native.CameraCancelled() then
        cameraSkipped = true
        if localCameraActive then native.CameraFinish() end
        localCameraActive = false
    end
    if not cameraSkipped then
        local done = native.CameraPath(path, height, speed, target)
        if not CRCoop.IsNetworkGame() then return done end
    end
    return false
end
local function CameraObject(subject, x, y, z, target)
    cameraFrame = { "O", subject, x, y, z, target }
    -- A loaded save resumes a shot (its flag is saved) but not the native camera stack,
    -- which reads as cancelled: re-arm it offline so the shot plays and its end pops once.
    if not cameraSkipped and not localCameraActive and not CRCoop.IsNetworkGame() then
        localCameraActive = true
        native.CameraReady()
    end
    if CRCoop.IsNetworkGame() and native.CameraCancelled() then
        -- A player's skip drops only their own view (CameraCancelled below stays false).
        cameraSkipped = true
        if localCameraActive then native.CameraFinish() end
        localCameraActive = false
    end
    if not cameraSkipped then return native.CameraObject(subject, x, y, z, target) end
    return false
end
local function CameraCancelled()
    -- A player's skip releases only their own camera; never skips shared
    -- destruction, transport orders, or the success gate for everyone else.
    if CRCoop.IsNetworkGame() then return false end
    return native.CameraCancelled()
end
local function CameraFinish()
    cameraFrame = nil
    cameraSkipped = false
    local wasActive = localCameraActive
    localCameraActive = false
    if not CRCoop.IsNetworkGame() or wasActive then return native.CameraFinish() end
end

-- Camera frames carry their subject/target as "@handle@label" (or "!" when the leader
-- reports it gone). A guest holds the film's start until the REAL objects resolve. Only a
-- gone flag, or the never-hang guard (loudly logged and counted), lets it play with
-- whatever remains valid.
local cameraWaitSince, cameraGaveUp, cameraLast

-- handle (or nil), gone
local function ResolveCameraHandle(sent)
    if sent == nil or sent == GONE then return nil, true end
    if type(sent) ~= "string" or sent:sub(1, 1) ~= "@" then return sent, false end
    local sentHandle, sentLabel = sent:match("^@([^@]*)@(.*)$")
    local resolved = sentLabel and GetHandle(sentLabel)
    if not IsValid(resolved) and sentHandle and sentHandle ~= "" then
        local candidate = tonumber(sentHandle) or sentHandle
        if IsValid(candidate) then resolved = candidate end
    end
    return resolved, (not IsValid(resolved)) and sentLabel ~= nil and gaveUp[sentLabel] == true
end

local function NativeCameraPath(path, height, speed, target)
    if target == nil then return pcall(native.CameraPath, path, height, speed, nil) end
    return native.CameraPath(path, height, speed, target)
end

-- ready, subject, target. sentSubject == nil means the kind carries none (path cameras).
local function ResolveCameraHandles(sentSubject, sentTarget)
    local needSubject = sentSubject ~= nil
    local subject, subjectGone = ResolveCameraHandle(sentSubject)
    local target, targetGone = ResolveCameraHandle(sentTarget)
    if (not needSubject or IsValid(subject)) and IsValid(target) then
        cameraWaitSince, cameraLast = nil, { subject, target }
        return true, subject, target
    end
    local settled = (not needSubject or IsValid(subject) or subjectGone) and (IsValid(target) or targetGone)
    if not settled then
        -- Keep the last frame only while its objects still exist (a swapped dropship hull is gone).
        if localCameraActive and cameraLast and (cameraLast[1] == nil or IsValid(cameraLast[1]))
            and IsValid(cameraLast[2]) then
            return true, cameraLast[1], cameraLast[2]
        end
        if localCameraActive or not cameraGaveUp then
            local now = GetTime()
            if not cameraWaitSince or now < cameraWaitSince then cameraWaitSince = now end
            if now - cameraWaitSince < RESOLVE_TIMEOUT then return false end
            if not cameraGaveUp then
                cameraGaveUp = true
                for _, sent in ipairs({ sentSubject or false, sentTarget or false }) do
                    local label = type(sent) == "string" and sent:match("^@[^@]*@(.*)$")
                    if label then gaveUp[label] = true end
                end
                M.coopUnresolved = (M.coopUnresolved or 0) + 1
                print("[coop] unresolved camera " .. tostring(sentSubject) .. " " .. tostring(sentTarget))
            end
        end
    end
    -- Settled (gone flag) or guard fired: play with whatever remains valid.
    if not IsValid(target) then target = IsValid(subject) and subject or nil end
    if needSubject and not IsValid(subject) then subject = target end
    if needSubject and subject == nil then return false end
    return true, subject, target
end

local function UpdateRemoteCamera()
    if not remoteCamera then return end
    local cam = remoteCamera
    if cam.kind == "" or M.coopResult then
        if localCameraActive then native.CameraFinish() end
        localCameraActive = false
        return
    end
    if cam.generation ~= localCameraGeneration then
        localCameraGeneration = cam.generation
        cameraSkipped = false
        cameraWaitSince, cameraGaveUp, cameraLast = nil, false, nil
    end
    if cameraSkipped then return end
    local ready, subject, target = ResolveCameraHandles(cam.kind == "O" and cam.subject or nil, cam.target)
    if not ready then return end
    if DropIn and DropIn.StandIn then target = DropIn.StandIn(target) end   -- a guest's own copy of a flying dropship
    if not localCameraActive then
        native.CameraReady()
        localCameraActive = true
    elseif native.CameraCancelled() then
        cameraSkipped = true
        localCameraActive = false
        native.CameraFinish()
        return
    end
    -- Use the resolved objects only: a nil target never falls back to the wire text.
    if cam.kind == "O" then
        native.CameraObject(subject, cam.x, cam.y, cam.z, target)
    else
        NativeCameraPath(cam.path, cam.height, cam.speed, target)
    end
end

local function UpdatePresentationTransport()
    if not CRCoop.IsNetworkGame() then return end
    -- Read by the harness probe (numbers in M appear in its snapshots): must stay 0.
    if M.coopUnresolved == nil then M.coopUnresolved = 0 end
    if not CRCoop.IsAuthority() then
        UpdateRemoteCamera()
        return
    end
    local now, allDelivered = GetTime(), true
    for id, player in pairs(CRCoop.GetPlayers()) do
        if CRCoop.IsHumanTeam(player.team) and id ~= CRCoop.GetLocalPlayerId() then
            local ack = acknowledgements[id] or 0
            if ack < #events then allDelivered = false end
            if now >= nextEventSend then
                for seq = ack + 1, math.min(ack + 8, #events) do
                    local event = events[seq]
                    Send(id, "E", CRWire.Pack(seq, event.op, event.ttl, unpackArgs(EventArgs(event), 1, event.n)))
                end
            end
        end
    end
    if now >= nextEventSend then nextEventSend = now + 0.2 end
    if M.coopPendingResult and allDelivered then
        local result = M.coopPendingResult
        M.coopPendingResult = nil
        Present(result[1], math.max(now + 5, result[2] or 0), result[3])
    end
    if now >= nextCameraSend then
        nextCameraSend = now + 0.2
        cameraSerial = cameraSerial + 1
        if cameraFrame then
            Send(0, "C", CRWire.Pack(cameraSerial, cameraGeneration, unpackArgs(WireCameraFrame(cameraFrame))))
        else
            Send(0, "C", cameraSerial, cameraGeneration, "", 0, 0)
        end
    end
end

local ReceivePresentationDecoded = nil
-- Presentation packets are CRWire-packed: reassemble chunked strings first.
local function ReceivePresentation(from, kind, ...)
    return ReceivePresentationDecoded(from, kind, CRWire.Unpack(...))
end
function ReceivePresentationDecoded(from, kind, ...)
    if not CRCoop.IsNetworkGame() then return false end
    if kind == "A" then
        local seq = ...
        if CRCoop.IsAuthority() and CRCoop.GetPlayers()[from] and
            type(seq) == "number" and seq >= 0 and seq <= #events and seq == math.floor(seq) then
            acknowledgements[from] = math.max(acknowledgements[from] or 0, seq)
        end
        return true
    end
    if kind ~= "E" and kind ~= "C" then return false end
    if CRCoop.IsAuthority() or not FromLeader(from) then return true end
    if kind == "C" then
        local seq, generation, camKind, a, b, c, d, e = ...
        if type(seq) == "number" and seq > remoteCameraSerial and type(generation) == "number" then
            local cam
            if camKind == "" then
                cam = { generation = generation, kind = "" }
            elseif camKind == "P" and type(a) == "string" and type(b) == "number" and type(c) == "number" then
                cam = { generation = generation, kind = "P", path = a, height = b, speed = c, target = d }
            elseif camKind == "O" and type(b) == "number" and type(c) == "number" and type(d) == "number" then
                cam = { generation = generation, kind = "O", subject = a, x = b, y = c, z = d, target = e }
            end
            if cam then
                remoteCameraSerial = seq
                remoteCamera = cam
            end
        end
        return true
    end
    local seq, op, ttl = ...
    if type(seq) ~= "number" or type(op) ~= "string" or type(ttl) ~= "number" then return true end
    if seq == receivedEvent + 1 and (native[op] or DROP_OPS[op] or op == "Label" or op == "Resources" or op == "Difficulty" or
        op == "WeatherTarget" or op == "WeatherForce" or op == "WeatherLevel") then
        local args = { select(4, ...) }
        local count = select("#", ...) - 3
        local apply, unresolved = true, false
        if HANDLE_OPS[op] then
            local sent, described = args[1], args[1]
            if sent == GONE then
                -- The leader reports the object gone: skip this marker, never wait.
                apply = false
            elseif type(sent) == "string" and sent:sub(1, 1) == "@" then
                local sentHandle, sentLabel = sent:match("^@([^@]*)@(.*)$")
                local resolved = sentLabel and GetHandle(sentLabel)
                if not IsValid(resolved) and sentHandle and sentHandle ~= "" then
                    local candidate = tonumber(sentHandle) or sentHandle
                    if IsValid(candidate) then resolved = candidate end
                end
                args[1], described = resolved, sentLabel or sent
                if not IsValid(args[1]) then apply, unresolved = false, true end
            elseif not IsValid(sent) then
                unresolved = true
            end
            if unresolved and WAIT_OPS[op] and gaveUp[described] then
                apply = false
            elseif unresolved and WAIT_OPS[op] then
                -- The real object may replicate after the Lua packet: withhold the ACK so
                -- the retransmission retries. Only the never-hang guard ends the wait.
                local now = GetTime()
                if pendingSeq ~= seq or now < pendingSince then pendingSeq, pendingSince = seq, now end
                if now - pendingSince < math.min(ttl, 60) then return true end
                gaveUp[described] = true
                M.coopUnresolved = (M.coopUnresolved or 0) + 1
                print("[coop] unresolved " .. tostring(described) .. " (" .. op .. ")")
                apply = false
            end
        end
        pendingSeq = nil
        if apply then ApplyPresentation(op, unpackArgs(args, 1, count)) end
        receivedEvent = seq
    end
    Send(from, "A", receivedEvent)
    return true
end


local function TraceUpdateCall(label, fn, ...)
    if type(fn) ~= "function" then
        return nil
    end

    local args = { ... }
    local ok, result = xpcall(function()
        return fn((table.unpack or unpack)(args))
    end, function(err)
        local text = tostring(err)
        if debug and type(debug.traceback) == "function" then
            return debug.traceback(text, 2)
        end
        return text
    end)

    if not ok then
        print("[lua-trace] " .. label .. " failed: " .. tostring(result))
        error(result, 0)
    end

    return result
end

local function NewMissionState()
    return {
        missionstart = false,
        warn = 0,
        safety = 0,
        retreat = false,
        surveysent = false,
        reconsent = false,
        firstwave = false,
        secondwave = false,
        thirdwave = false,
        fourthwave = false,
        fifthwave = false,
        discrelic = false,
        ccatugsent = false,
        attackccabase = false,
        ccabasedestroyed = false,
        fifthwavedestroyed = false,
        missionend = false,
        wavenumber = 1,
        missionwon = false,
        wave1dead = false,
        wave2dead = false,
        wave3dead = false,
        wave4dead = false,
        wave5dead = false,
        wave1arrive = false,
        wave2arrive = false,
        wave3arrive = false,
        wave4arrive = false,
        wave5arrive = false,
        possiblewin = false,
        loopbreak = false,
        basesecure = false,
        newobjective = false,
        relicsecure = false,
        discoverrelic = false,
        missionfail2 = false,
        aud10 = nil,
        aud11 = nil,
        aud12 = nil,
        aud13 = nil,
        aud14 = nil,
        aud24 = nil,
        endsucceeded = false,
        ccahasrelic = false,
        relicseen = false,
        obset = false,
        wave1 = 0,
        wave2 = 99999.0,
        wave3 = 99999.0,
        wave4 = 99999.0,
        wave5 = 99999.0,
        endcindone = 999999.0,
        startendcin = 999999.0,
        ccatug = 999999999999.0,
        notfound = 999999999999999.0,
        build2 = false,
        build3 = false,
        build4 = false,
        build5 = false,
        halfway = false,
        svrec = nil,
        pu1 = nil,
        pu2 = nil,
        pu3 = nil,
        pu4 = nil,
        pu5 = nil,
        pu6 = nil,
        pu7 = nil,
        pu8 = nil,
        navbeacon = nil,
        cheat1 = nil,
        cheat2 = nil,
        cheat3 = nil,
        cheat4 = nil,
        cheat5 = nil,
        cheat6 = nil,
        cheat7 = nil,
        cheat8 = nil,
        cheat9 = nil,
        cheat10 = nil,
        tug = nil,
        svtug = nil,
        tuge1 = nil,
        tuge2 = nil,
        player = nil,
        surv1 = nil,
        surv2 = nil,
        surv3 = nil,
        surv4 = nil,
        cam1 = nil,
        cam2 = nil,
        cam3 = nil,
        basecam = nil,
        reliccam = nil,
        avrec = nil,
        w1u1 = nil,
        w1u2 = nil,
        w1u3 = nil,
        w1u4 = nil,
        w2u1 = nil,
        w2u2 = nil,
        w2u3 = nil,
        w3u1 = nil,
        w3u2 = nil,
        w3u3 = nil,
        w3u4 = nil,
        w4u1 = nil,
        w4u2 = nil,
        w4u3 = nil,
        w4u4 = nil,
        w4u5 = nil,
        w5u1 = nil,
        w5u2 = nil,
        w5u3 = nil,
        w5u4 = nil,
        w5u5 = nil,
        w5u6 = nil,
        spawn1 = nil,
        spawn2 = nil,
        spawn3 = nil,
        relic = nil,
        calipso = nil,
        turret1 = nil,
        turret2 = nil,
        turret3 = nil,
        turret4 = nil,
        openingTurret1 = nil,
        openingTurret2 = nil,
        openingTurret3 = nil,
        openingTurret4 = nil,
        restoringOpeningDefenders = false,
        scriptedTeam2Handles = {},
        aud1 = nil,
        aud2 = nil,
        aud3 = nil,
        aud4 = nil,
        aud20 = nil,
        aud21 = nil,
        aud22 = nil,
        aud23 = nil,
        doneaud20 = false,
        doneaud21 = false,
        doneaud22 = false,
        doneaud23 = false,
        done = false,
        secureloopbreak = false,
        found = false,
        endcinfinish = false,
        loopbreak2 = false,
        investigate = 999999999.0,
        investigator = 0,
        tur1 = 999999999.0,
        tur2 = 999999999.0,
        tur3 = 999999999.0,
        tur4 = 999999999.0,
        tur1sent = false,
        tur2sent = false,
        tur3sent = false,
        tur4sent = false,
        cin1done = false,
        missionfail = false,
        chewedout = false,
        relicmoved = false,
        height = 500,
        cintime1 = 9999999999.0,
        fetch = 0,
        reconcca = 0,
        relicstartpos = 0,
        cheater = false,
        cin_started = false,
        difficulty = 2,
        tugobjective = false,
        ccatugretry = false,
        loading_done = false,
        weatherSetPiece = false,
        weatherState = nil,
        loadGracePeriod = 0,
        overlayBootTestAt = nil,
        overlayBootTestDone = false,
        overlayDemoReady = false,
        overlayDemoVisible = false,
        overlayDemoToggleLatch = false,
        overlayDemoAutoHideAt = nil,
        overlayDemoStatusNextAt = 0.0,
        overlayDemoTextureMaterial = nil,
        overlayDemoSuppressed = false,
        overlayDemoResumeAfterSuppression = false,
        overlayDemoResumeDuration = 0.0,
        overlayPauseDebugSignature = "",
        overlayPauseDebugDumpLatch = false,
        featureTestAutoAt = nil,
        featureTestCompleted = false,
        featureTestRunCount = 0,
        featureTestRunLatch = false,
        featureTestTriggerLatch = false,
        featureTestCommandHandle = nil,
        featureTestCommandInstalled = false,
        featureTestCommandCallbackCount = 0,
        featureTestMaterialRestore = nil,
        featureTestMaterialRestoreAt = nil,
        featureTestRadarRestore = nil,
        featureTestRadarRestoreAt = nil,
        featureTestEdgePathRestore = nil,
        featureTestEdgePathRestoreAt = nil,
        featureTestEnvironmentPreview = nil,
        featureTestEnvironmentRestore = nil,
        featureTestEnvironmentRestoreAt = nil,
        featureTestAiRestore = nil,
        featureTestAiRestoreAt = nil,
        featureTestNotes = {},
    }
end

local function KeepSavedHandleOrGet(current, label)
    if current and IsValid(current) then
        return current
    end
    return GetHandle(label)
end

local function RefreshMissionHandles()
    -- A valid handle restored by the save is authoritative. Named lookups are
    -- fallbacks for older/incomplete saves or a recreated static map object.
    M.cam1 = KeepSavedHandleOrGet(M.cam1, "apcamr352_camerapod")
    M.cam2 = KeepSavedHandleOrGet(M.cam2, "apcamr350_camerapod")
    M.cam3 = KeepSavedHandleOrGet(M.cam3, "apcamr351_camerapod")
    M.basecam = KeepSavedHandleOrGet(M.basecam, "apcamr-1_camerapod")
    M.svrec = KeepSavedHandleOrGet(M.svrec, "svrecy-1_recycler")
    M.avrec = KeepSavedHandleOrGet(M.avrec, "avrecy-1_recycler")

    if IsValid(M.avrec) then
        SetObjectiveName(M.avrec, "Recycler Montana")
    end
    if IsValid(M.cam1) then SetObjectiveName(M.cam1, "SW Geyser") end
    if IsValid(M.cam2) then SetObjectiveName(M.cam2, "NW Geyser") end
    if IsValid(M.cam3) then SetObjectiveName(M.cam3, "NE Geyser") end
    if IsValid(M.basecam) then SetObjectiveName(M.basecam, "CCA Base") end
end

-- Helper for AI
local function SetupAI(preserveExisting)
    if preserveExisting and aiCore.ActiveTeams and aiCore.ActiveTeams[1] and aiCore.ActiveTeams[ENEMY_TEAM] then
        -- aiCore.Load already restored the live managers, queues, strategy, and
        -- producer ledger. Reapplying the initial setup here would erase that
        -- state before PlayerPilotMode gets a chance to reconcile it.
        return
    end

    DiffUtils.SetupTeams(aiCore.Factions.NSDF, aiCore.Factions.CCA, ENEMY_TEAM)

    -- Configure Player Team (1)
    if aiCore.ActiveTeams and aiCore.ActiveTeams[1] then
        aiCore.ActiveTeams[1]:SetConfig("manageFactories", false)
        aiCore.ActiveTeams[1]:SetConfig("autoRepairWingmen", PersistentConfig.Settings.AutoRepairWingmen)
    end

    -- Configure CCA (Team 5)
    if aiCore and aiCore.ActiveTeams and aiCore.ActiveTeams[ENEMY_TEAM] then
        local cca = aiCore.ActiveTeams[ENEMY_TEAM]
        cca:SetCustomStrategy({
            Recycler = {
                "scavenger", "scavenger", "scavenger", "scavenger",
                "constructor",
            },
            -- aiCore launches its own attack and flank squads only from 3+ pool combat
            -- units strong enough for the threat at the target (UpdateSquads /
            -- BuildSquadFromPoolForGoal). The old list kept 3 combat units then six
            -- turrets, so the CCA never fielded a squad and only the scripted waves came.
            -- Keep six combat units up first, then the turrets.
            Factory = { "tank", "scout", "tank", "lighttank", "scout", "tank", "apc", "turret", "turret", "turret", "turret" }
        }, true)

        -- Fully Automate Base and Units
        cca.Config.autoManage = true
        cca.Config.autoBuild = true
        cca.Config.manageFactories = true
        cca.Config.manageConstructor = true
        cca.Config.resourceBoost = true
        cca.resourceBoostTimer = GetTime() + DiffUtils.ScaleTimer(150.0)
        cca.Config.allowProducerRelocation = false
        cca.Config.minScavengers = 4
        cca.Config.requireConstructorFirst = true

        -- High-level Base Planning
        cca:PlanDefensivePerimeter(2, 2) -- 2 powers, 1 tower each (Interleaved)

        -- ExpandBase will automatically handle Barracks, Supply, Comm, Hangar, and HQ over time.
        -- We just need to plan the optimal Silo location since it's terrain-dependent.
        local siloPos = cca:FindOptimalSiloLocation(500, 900)
        if siloPos then
            cca:AddBuilding(aiCore.Units[cca.faction].silo, siloPos, 5)
        end
    end
end

local function PilotModeCanManageHandle(h)
    if not h or not IsValid(h) then
        return false
    end

    if CRCoop.IsNetworkGame() and (not IsLocal(h) or not CRCoop.HasAllPlayerHandles()) then
        return false
    end
    return not CRCoop.IsHumanCraft(h)
end

local function GetPilotModeObjectiveContext()
    if M.missionfail or M.final_objective then
        return { key = "terminal", objectiveIds = {}, actions = {} }
    end

    if M.discoverrelic and not M.relicsecure then
        return {
            key = "recover-relic",
            objectiveIds = { "misn0401.otf", "misn0403.otf" },
            -- The cargo job below owns the tug/relic transaction. Combat craft
            -- remain free to react through aiSpecial instead of being pulled
            -- away from the scripted CCA set pieces.
            actions = {},
        }
    end

    return {
        key = "secure-base",
        objectiveIds = { "misn0401.otf" },
        actions = {},
    }
end

-- Variables
M = NewMissionState()
local DEFAULT_TPS = 20
local hardDifficultyObjective = { "hard_diff", "yellow", 8.0, "High Difficulty: Enemy presence intensified." }
local easyDifficultyObjective = { "easy_diff", "blue", 8.0, "Low Difficulty: Enemy presence reduced." }

-- Mission 04 deliberately has both an aiCore-managed CCA base and explicit
-- mission-scripted CCA units. BuildObject calls made by this mission are tagged
-- so AddObject/bootstrap can keep the two ownership domains separate.
local EngineBuildObject = BuildObject
local scriptedTeam2BuildInProgress = false
local OPENING_SCRIPTED_TEAM2_LABELS = {
    "svfigh-1_wingman",
    "svfigh282_wingman",
    "svfigh279_wingman",
    "svfigh278_wingman",
    "svturr272_turrettank",
    "svturr273_turrettank",
    "svturr274_turrettank",
    "svturr-1_turrettank",
}
local SCRIPTED_TEAM2_STATE_KEYS = {
    "pu1", "pu2", "pu3", "pu4", "pu5", "pu6", "pu7", "pu8",
    "cheat1", "cheat2", "cheat3", "cheat4", "cheat5", "cheat6", "cheat7", "cheat8", "cheat9", "cheat10",
    "surv1", "surv2", "surv3", "surv4",
    "svtug", "tuge1", "tuge2",
    "turret1", "turret2", "turret3", "turret4",
    "openingTurret1", "openingTurret2", "openingTurret3", "openingTurret4",
    "w1u1", "w1u2", "w1u3", "w1u4",
    "w2u1", "w2u2", "w2u3",
    "w3u1", "w3u2", "w3u3", "w3u4",
    "w4u1", "w4u2", "w4u3", "w4u4", "w4u5",
    "w5u1", "w5u2", "w5u3", "w5u4", "w5u5", "w5u6",
}

local function AddUniqueScriptedTeam2Handle(h)
    if not h or not IsValid(h) or GetTeamNum(h) ~= ENEMY_TEAM then return end
    M.scriptedTeam2Handles = M.scriptedTeam2Handles or {}
    for _, existing in ipairs(M.scriptedTeam2Handles) do
        if existing == h then return end
    end
    M.scriptedTeam2Handles[#M.scriptedTeam2Handles + 1] = h
end

local function RebuildScriptedTeam2Registry()
    local pruned = {}
    for _, h in ipairs(M.scriptedTeam2Handles or {}) do
        if h and IsValid(h) and GetTeamNum(h) == ENEMY_TEAM then
            pruned[#pruned + 1] = h
        end
    end
    M.scriptedTeam2Handles = pruned

    -- Backfill named script handles so saves made before this registry existed
    -- still isolate the known mission-owned force.
    for _, key in ipairs(SCRIPTED_TEAM2_STATE_KEYS) do
        AddUniqueScriptedTeam2Handle(M[key])
    end
    for _, label in ipairs(OPENING_SCRIPTED_TEAM2_LABELS) do
        AddUniqueScriptedTeam2Handle(GetHandle(label))
    end
end

-- Scripted CCA units get only aiCore's per-unit combat layer (Scripts/CRCombatAI.lua).
local function RegisterScriptedCombat(h)
    return CRCombatAI.Register(h, ENEMY_TEAM)
end

local function RegisterScriptedTeam2Combat()
    for _, h in ipairs(M.scriptedTeam2Handles or {}) do
        RegisterScriptedCombat(h)
    end
end

local function BootstrapPreservingScriptedTeam2()
    RebuildScriptedTeam2Registry()
    if CRCoop.IsNetworkGame() then
        local scripted = {}
        for _, h in ipairs(M.scriptedTeam2Handles) do scripted[h] = true end
        aiCore.ResetObjectCacheTracking()
        for h in AllObjects() do
            aiCore.TrackWorldObject(h)
            if IsValid(h) and IsLocal(h) and not CRCoop.IsHumanCraft(h) and not scripted[h] then
                aiCore.AddObject(h)
            end
        end
        aiCore.RefreshObjectCache(true)
        RegisterScriptedTeam2Combat()
        return
    end
    local restoreIndependence = {}

    -- aiCore.Bootstrap scans every craft in the world. Temporarily independence-
    -- lock only mission-owned CCA craft so the autonomous CCA base/economy is
    -- rebuilt normally while scripted patrols, Tugs and waves remain untouched.
    if type(GetIndependence) == "function" and type(SetIndependence) == "function" then
        for _, h in ipairs(M.scriptedTeam2Handles or {}) do
            if h and IsValid(h) and IsAlive(h) then
                local ok, value = pcall(GetIndependence, h)
                if ok then
                    restoreIndependence[h] = value
                    pcall(SetIndependence, h, 0)
                end
            end
        end
    end

    aiCore.Bootstrap()

    if type(SetIndependence) == "function" then
        for h, value in pairs(restoreIndependence) do
            if h and IsValid(h) then
                pcall(SetIndependence, h, value)
            end
        end
    end
    RegisterScriptedTeam2Combat()
end

local function MissionBuildObject(odf, team, spawn)
    if team ~= ENEMY_TEAM then
        return EngineBuildObject(odf, team, spawn)
    end

    local previous = scriptedTeam2BuildInProgress
    scriptedTeam2BuildInProgress = true
    local ok, h = pcall(EngineBuildObject, odf, team, spawn)
    scriptedTeam2BuildInProgress = previous
    if not ok then
        error(h, 0)
    end

    AddUniqueScriptedTeam2Handle(h)
    return h
end

local BuildObject = MissionBuildObject

local OVERLAY_DEMO_IDS = {
    overlay = "misn04_overlay_demo",
    root = "misn04_overlay_demo_root",
    backdrop = "misn04_overlay_demo_backdrop",
    header = "misn04_overlay_demo_header",
    title = "misn04_overlay_demo_title",
    body = "misn04_overlay_demo_body",
    swatchFrame = "misn04_overlay_demo_swatch_frame",
    swatch = "misn04_overlay_demo_swatch",
    strip = "misn04_overlay_demo_strip",
    swatchText = "misn04_overlay_demo_swatch_text",
    footer = "misn04_overlay_demo_footer",
}
local OVERLAY_DEMO_TEXTURE_CANDIDATES = { "HUDcombi", "HUDcomba", "reticle1" }
local OVERLAY_DEMO_SOLID_MATERIAL = "CR_UI"
local FEATURE_TEST_REPLACEMENT_COMMAND = "Hunt"
local FEATURE_TEST_REPLACEMENT_LABEL = "Hold"
local FEATURE_TEST_EDGE_PATH_BASE = {
    { x = 4016, z = 99112 },
    { x = 704, z = 101504 },
}
local FEATURE_TEST_EDGE_PATH_VARIANT = {
    { x = 3904, z = 99328 },
    { x = 816, z = 101288 },
}
local FEATURE_TEST_VO_FILENAME = "avrecyv0.wav"
local FEATURE_TEST_VO_ALTERNATES = { "avrecyv0.wav", "avrecyv1.wav" }
local FEATURE_TEST_AUTO_RUN = false
-- Developer keys: F6 reruns the feature probes, F7 triggers the Hunt callback.
local FEATURE_TEST_HOTKEYS = false

local function RefreshDifficulty()
    if exu and exu.GetDifficulty then
        local d = exu.GetDifficulty()
        if d ~= nil then
            M.difficulty = d
        end
    end
    if M.difficulty == nil then
        M.difficulty = 2
    end
    return M.difficulty
end

ApplyDifficultyObjectives = function()
    if M.difficulty >= 3 then
        AddObjective(hardDifficultyObjective[1], hardDifficultyObjective[2], hardDifficultyObjective[3], hardDifficultyObjective[4])
    elseif M.difficulty <= 1 then
        AddObjective(easyDifficultyObjective[1], easyDifficultyObjective[2], easyDifficultyObjective[3], easyDifficultyObjective[4])
    end
end

local function ApplyQOL()
    if PersistentConfig and PersistentConfig.Initialize then
        PersistentConfig.Initialize()
    end
    if Environment and Environment.Init then
        Environment.Init()
    end

    -- Mars weather. Init is idempotent, so the reload path in Update can call
    -- ApplyQOL again without restarting the storm.
    --
    -- No baseSky descriptor is supplied: retain the native mars.map backdrop
    -- and authored clouds; the optional runtime sky-swap layer stays off. The storm reads
    -- through fog, light and particles, which is where nearly all of it lives
    -- anyway.
    if CRMarsWeather and CRMarsWeather.Init then
        local weatherOptions = { startLevel = 1, targetLevel = 2, windPush = stockWeatherWindPush }
        -- Independent random gusts must not write different global gravity on
        -- each peer. Online storms retain visuals and owner-local sensors.
        if CRCoop.IsNetworkGame() then weatherOptions.windPush = false end
        CRMarsWeather.Init(weatherOptions)
        if CRMarsWeather.SetAutomatic then
            CRMarsWeather.SetAutomatic(not CRCoop.IsNetworkGame() or CRCoop.IsAuthority())
        end

        if M and M.weatherState ~= nil and CRMarsWeather.Load then
            CRMarsWeather.Load(M.weatherState)
            M.weatherState = nil
        end
    end
end

-- Weather beats.
--
-- Recomputed from mission state every frame rather than latched on transitions,
-- so a save taken mid-mission lands on the right weather without having to
-- persist which beats had already fired. The one exception is the set piece,
-- which is a one-shot and carries its own flag in M.
--
-- These only move the *target*: the director still walks the ladder there over
-- a few minutes. Nothing here cuts the weather.
local function UpdateWeatherBeats()
    if not CRCoop.IsAuthority() then return end
    if not (CRMarsWeather and CRMarsWeather.SetTargetLevel) then
        return
    end

    -- Breezy baseline. Mars is never actually still.
    local target = 2

    -- The CCA push builds, and so does the dust.
    if (M.wavenumber or 1) >= 3 then
        target = 3
    end

    -- Hunting the relic in open ground is the mission's most exposed stretch,
    -- so it gets weather that makes navigation cost something.
    if M.discoverrelic and not M.relicsecure and target < 3 then
        target = 3
    end

    if (M.wavenumber or 1) >= 5 then
        target = 4
    end

    -- Once the relic is aboard the tug the storm starts letting up, so the run
    -- home is readable.
    if M.relicsecure or M.missionwon then
        target = 2
    end

    if CRMarsWeather.GetTargetLevel() ~= target then
        Present("WeatherTarget", target)
    end

    -- Set piece: the last CCA wave arrives inside a severe storm. Forced rather
    -- than targeted because this one has to land on cue.
    if M.fifthwave and not M.weatherSetPiece and not M.missionwon then
        M.weatherSetPiece = true
        if CRMarsWeather.ForceLevel then
            Present("WeatherForce", 5, 110.0, 16.0)
        end
    end
    if CRCoop.IsNetworkGame() and CRMarsWeather.GetLevel then
        local level = CRMarsWeather.GetLevel()
        if level ~= M.coopWeatherLevel then
            M.coopWeatherLevel = level
            Present("WeatherLevel", level)
        end
    end
end

local function TurboValue(team)
    if CRCoop.IsHumanTeam(team) then
        return true
    end
    if team ~= 0 and M.difficulty >= 3 then
        return true
    end
end

local function ApplyTurbo(h)
    if CRCoop.IsNetworkGame() and not IsLocal(h) then return end
    if not (exu and exu.SetUnitTurbo and IsCraft(h)) then
        return
    end
    local value = TurboValue(GetTeamNum(h))
    if value ~= nil and value ~= false then
        exu.SetUnitTurbo(h, value)
    else
        exu.SetUnitTurbo(h, false)
    end
end

local function ApplyTurboToAll()
    if not (exu and exu.SetUnitTurbo) then
        return
    end
    for h in AllCraft() do
        ApplyTurbo(h)
    end
end

local function UpdateModules(dt)
    if exu and exu.UpdateOrdnance then
        TraceUpdateCall("misn04.UpdateModules exu.UpdateOrdnance", exu.UpdateOrdnance)
    end
    if exu and exu.UpdateCommandReplacements then
        TraceUpdateCall("misn04.UpdateModules exu.UpdateCommandReplacements", exu.UpdateCommandReplacements)
    end
    if Environment and Environment.Update then
        -- Weather updates before Environment on purpose: CRWeather contributes
        -- fog and sun through Environment's modifier hook, so this frame's blend
        -- has to be settled before Environment resolves and writes them.
        if CRMarsWeather and CRMarsWeather.Update then
            TraceUpdateCall("misn04.UpdateModules CRMarsWeather.Update", CRMarsWeather.Update, dt)
        end
        TraceUpdateCall("misn04.UpdateModules Environment.Update", Environment.Update, dt)
    end
    if subtit and subtit.Update then
        TraceUpdateCall("misn04.UpdateModules subtit.Update", subtit.Update)
    end
    if PersistentConfig then
        if PersistentConfig.UpdateInputs then
            TraceUpdateCall("misn04.UpdateModules PersistentConfig.UpdateInputs", PersistentConfig.UpdateInputs, localCameraActive)
        end
        if PersistentConfig.UpdateHeadlights then
            TraceUpdateCall("misn04.UpdateModules PersistentConfig.UpdateHeadlights", PersistentConfig.UpdateHeadlights)
        end
    end
end

local function OverlayCall(fn, ...)
    if type(fn) ~= "function" then
        return false, "missing"
    end

    local ok, result = pcall(fn, ...)
    if not ok then
        print("misn04: overlay demo call failed: " .. tostring(result))
        return false, result
    end
    if result == false then
        return false, "returned false"
    end
    return true, result
end

local function DestroyOverlayDemo()
    if not exu then
        return
    end

    local ids = OVERLAY_DEMO_IDS
    if exu.DestroyOverlayElement then
        pcall(exu.DestroyOverlayElement, ids.footer)
        pcall(exu.DestroyOverlayElement, ids.swatchText)
        pcall(exu.DestroyOverlayElement, ids.strip)
        pcall(exu.DestroyOverlayElement, ids.swatch)
        pcall(exu.DestroyOverlayElement, ids.swatchFrame)
        pcall(exu.DestroyOverlayElement, ids.body)
        pcall(exu.DestroyOverlayElement, ids.title)
        pcall(exu.DestroyOverlayElement, ids.header)
        pcall(exu.DestroyOverlayElement, ids.backdrop)
        pcall(exu.DestroyOverlayElement, ids.root)
    end
    if exu.DestroyOverlay then
        pcall(exu.DestroyOverlay, ids.overlay)
    end
end

local function GetOverlayDemoTextureMaterial()
    if not (exu and exu.MaterialExists) then
        return nil
    end

    for _, materialName in ipairs(OVERLAY_DEMO_TEXTURE_CANDIDATES) do
        local okDefault, existsDefault = pcall(exu.MaterialExists, materialName)
        if okDefault and existsDefault then
            return materialName
        end

        local okModable, existsModable = pcall(exu.MaterialExists, materialName, "Modable")
        if okModable and existsModable then
            return materialName
        end
    end

    return nil
end

local function SetOverlayDemoVisible(visible, duration)
    if not (M.overlayDemoReady and exu) then
        return false
    end

    local ids = OVERLAY_DEMO_IDS
    if visible then
        OverlayCall(exu.ShowOverlay, ids.overlay)
        M.overlayDemoVisible = true
        M.overlayDemoAutoHideAt = GetTime() + math.max(tonumber(duration) or 20.0, 0.5)
    else
        OverlayCall(exu.HideOverlay, ids.overlay)
        M.overlayDemoVisible = false
        M.overlayDemoAutoHideAt = nil
    end

    return true
end

local function NormalizeWrapInput(text)
    text = tostring(text or "")
    text = text:gsub("\r\n", "\n")
    text = text:gsub("\r", "\n")
    return text
end

local function CountOverlayLines(text)
    local normalized = NormalizeWrapInput(text)
    local count = 0
    for _ in (normalized .. "\n"):gmatch("(.-)\n") do
        count = count + 1
    end
    return math.max(count, 1)
end

local function SplitOverlayToken(token, maxCharsPerLine)
    local parts = {}
    token = tostring(token or "")
    maxCharsPerLine = math.max(tonumber(maxCharsPerLine) or 12, 4)

    while #token > maxCharsPerLine do
        local take = math.max(maxCharsPerLine - 1, 1)
        parts[#parts + 1] = token:sub(1, take) .. "-"
        token = token:sub(take + 1)
    end

    if token ~= "" then
        parts[#parts + 1] = token
    end
    if #parts == 0 then
        parts[1] = ""
    end
    return parts
end

local function WrapOverlayText(text, maxCharsPerLine)
    text = NormalizeWrapInput(text)
    maxCharsPerLine = math.max(tonumber(maxCharsPerLine) or 32, 8)

    local wrappedLines = {}
    for paragraph in (text .. "\n"):gmatch("(.-)\n") do
        if paragraph == "" then
            wrappedLines[#wrappedLines + 1] = ""
        else
            local current = ""
            for word in paragraph:gmatch("%S+") do
                local pieces = SplitOverlayToken(word, maxCharsPerLine)
                for _, piece in ipairs(pieces) do
                    if current == "" then
                        current = piece
                    elseif (#current + 1 + #piece) <= maxCharsPerLine then
                        current = current .. " " .. piece
                    else
                        wrappedLines[#wrappedLines + 1] = current
                        current = piece
                    end
                end
            end
            if current ~= "" then
                wrappedLines[#wrappedLines + 1] = current
            end
        end
    end

    return table.concat(wrappedLines, "\n")
end

local function EstimateOverlayCharsPerLine(widthPixels, charHeightPixels, widthFactor, horizontalPadding)
    widthPixels = math.max(tonumber(widthPixels) or 0, 16)
    charHeightPixels = math.max(tonumber(charHeightPixels) or 0, 1)
    widthFactor = math.max(tonumber(widthFactor) or 1.0, 0.55)
    horizontalPadding = math.max(tonumber(horizontalPadding) or 0, 0)

    local usableWidth = math.max(widthPixels - (horizontalPadding * 2), charHeightPixels * 4)
    return math.max(8, math.floor(usableWidth / (charHeightPixels * widthFactor)))
end

local function WrapOverlayTextToPixels(text, widthPixels, charHeightPixels, widthFactor, horizontalPadding)
    local maxCharsPerLine = EstimateOverlayCharsPerLine(widthPixels, charHeightPixels, widthFactor, horizontalPadding)
    return WrapOverlayText(text, maxCharsPerLine)
end

local function GetOverlayTextBlockHeight(charHeightPixels, lineCount, lineSpacing)
    charHeightPixels = math.max(tonumber(charHeightPixels) or 0, 1)
    lineCount = math.max(tonumber(lineCount) or 0, 1)
    lineSpacing = math.max(tonumber(lineSpacing) or 1.18, 1.0)
    return math.max(charHeightPixels + 4, math.floor(charHeightPixels * lineSpacing * lineCount + 6))
end

local function GetOverlayDemoScreenMetrics()
    local screenW, screenH
    if exu and exu.GetScreenResolution then
        local ok, w, h = pcall(exu.GetScreenResolution)
        if ok then
            screenW = tonumber(w)
            screenH = tonumber(h)
        end
    end
    if (not screenW or not screenH) and exu and exu.GetGameResolution then
        local ok, w, h = pcall(exu.GetGameResolution)
        if ok then
            screenW = tonumber(w)
            screenH = tonumber(h)
        end
    end

    if not screenW or not screenH or screenW <= 0 or screenH <= 0 then
        return nil, nil
    end

    return screenW, screenH
end

local function GetOverlayDemoRootPosition(rootWidth, rootHeight)
    local screenW, screenH = GetOverlayDemoScreenMetrics()
    if not screenW or not screenH then
        return 140, 360
    end

    rootWidth = math.max(tonumber(rootWidth) or 0, 0)
    rootHeight = math.max(tonumber(rootHeight) or 0, 0)

    local x = math.floor(math.max(96, screenW * 0.07))
    local y = math.floor(math.max(260, screenH * 0.36))
    x = math.min(x, math.max(24, screenW - rootWidth - 24))
    y = math.min(y, math.max(24, screenH - rootHeight - 24))
    return x, y
end

local function GetPauseDebugState()
    if not (exu and exu.GetPauseMenuDebugState) then
        return nil
    end

    local ok, state = pcall(exu.GetPauseMenuDebugState)
    if not ok or type(state) ~= "table" then
        return nil
    end

    return state
end

local function GetPauseDebugSignature(state)
    if type(state) ~= "table" then
        return "unavailable"
    end

    return table.concat({
        tostring(state.ok),
        tostring(state.pauseOpen),
        tostring(state.singleplayerPauseOpen),
        tostring(state.multiplayerPauseOpen),
        tostring(state.cursorVisible),
        tostring(state.currentScreenMatchesPauseRoot),
        tostring(state.uiCurrentScreen),
        tostring(state.uiWrapperActive),
        tostring(state.uiCurrentScreenType),
        tostring(state.uiCurrentScreenTypeName),
        tostring(state.multiplayerPauseFlag),
    }, "|")
end

local function LogPauseDebugState(reason, state)
    if type(state) ~= "table" then
        print("misn04: pause debug unavailable (" .. tostring(reason or "unknown") .. ")")
        return
    end

    print(string.format(
        "misn04: pause debug [%s] ok=%s pause=%s sp=%s mp=%s cursor=%s matchRoot=%s screen=0x%08X wrapper=%s type=%s(%s) mpFlag=%s spRoot=0x%08X mpRoot=0x%08X",
        tostring(reason or "state"),
        tostring(state.ok),
        tostring(state.pauseOpen),
        tostring(state.singleplayerPauseOpen),
        tostring(state.multiplayerPauseOpen),
        tostring(state.cursorVisible),
        tostring(state.currentScreenMatchesPauseRoot),
        tonumber(state.uiCurrentScreen) or 0,
        tostring(state.uiWrapperActive),
        tostring(state.uiCurrentScreenType),
        tostring(state.uiCurrentScreenTypeName),
        tostring(state.multiplayerPauseFlag),
        tonumber(state.singleplayerPauseRoot) or 0,
        tonumber(state.multiplayerPauseRoot) or 0
    ))
end

local function UpdatePauseDebugTracing()
    local state = GetPauseDebugState()
    local signature = GetPauseDebugSignature(state)
    if signature ~= (M.overlayPauseDebugSignature or "") then
        M.overlayPauseDebugSignature = signature
        LogPauseDebugState("transition", state)
    end

    if exu and exu.GetGameKey then
        local dumpDown = exu.GetGameKey("F10") and true or false
        if dumpDown and not M.overlayPauseDebugDumpLatch then
            LogPauseDebugState("manual-f10", state)
        end
        M.overlayPauseDebugDumpLatch = dumpDown
    end
end

local function BuildOverlayDemoLayout()
    local textureMaterial = M.overlayDemoTextureMaterial
    local materialName = textureMaterial or "solid fallback"
    local theme = { r = 0.18, g = 0.92, b = 0.18 }
    local pale = { r = 0.86, g = 1.00, b = 0.86 }
    local rootWidth = 628
    local bodyCharHeight = 15
    local swatchCharHeight = 12
    local footerCharHeight = 12
    local titleCharHeight = 20
    local bodyX, bodyY, bodyWidth = 22, 60, 382
    local swatchFrameX, swatchFrameY, swatchFrameWidth = 424, 18, 184
    local swatchInset = 8
    local swatchWidth = swatchFrameWidth - (swatchInset * 2)
    local swatchHeight = 88
    local swatchTextWidth = swatchWidth

    local bodyRaw = table.concat({
        "PAGE   [STATS] TARGET SETTINGS PRESETS QUEUE COMMAND",
        "MODE   OGRE OVERLAY HUD PROTOTYPE",
        "STATE  WRAP + AUTO SIZE + SAFE CLAMP",
        "QUEUE  GAMEPLAY HUD ONLY",
        string.format("CLOCK  %.1fs   DIFF %s", GetTime(), tostring(M.difficulty or "?")),
        "GOAL   PDA + SUBTITLE MIGRATION TARGET",
    }, "\n")
    local swatchRaw
    if textureMaterial then
        swatchRaw = table.concat({
            "SENSOR FEED",
            materialName,
            "UV CROP",
        }, "\n")
    else
        swatchRaw = table.concat({
            "SENSOR FEED",
            "TEXTURE OFFLINE",
            "SOLID",
        }, "\n")
    end
    local footerRaw = "F6 RUN TESTS   |   F7 TRIGGER HUNT REPLACEMENT   |   F9 DEMO   |   F10 UI DUMP"

    local bodyText = WrapOverlayTextToPixels(bodyRaw, bodyWidth, bodyCharHeight, 1.18, 0)
    local swatchText = WrapOverlayTextToPixels(swatchRaw, swatchTextWidth, swatchCharHeight, 1.16, 0)
    local footerText = WrapOverlayTextToPixels(footerRaw, rootWidth - 44, footerCharHeight, 1.12, 0)

    local bodyHeight = math.max(132, GetOverlayTextBlockHeight(bodyCharHeight, CountOverlayLines(bodyText), 1.28))
    local swatchTextHeight = GetOverlayTextBlockHeight(swatchCharHeight, CountOverlayLines(swatchText), 1.22)
    local swatchFrameHeight = swatchInset + swatchHeight + 12 + swatchTextHeight + swatchInset
    local stripY = math.max(bodyY + bodyHeight, swatchFrameY + swatchFrameHeight) + 14
    local footerHeight = GetOverlayTextBlockHeight(footerCharHeight, CountOverlayLines(footerText), 1.20)
    local footerY = stripY + 18
    local rootHeight = footerY + footerHeight + 18
    local rootX, rootY = GetOverlayDemoRootPosition(rootWidth, rootHeight)

    return {
        materialName = materialName,
        textureMaterial = textureMaterial,
        theme = theme,
        pale = pale,
        rootX = rootX,
        rootY = rootY,
        rootWidth = rootWidth,
        rootHeight = rootHeight,
        titleText = "BATTLEZONE PDA",
        titleX = 22,
        titleY = 14,
        titleWidth = rootWidth - 44,
        titleHeight = 24,
        titleCharHeight = titleCharHeight,
        headerX = 12,
        headerY = 12,
        headerWidth = rootWidth - 24,
        headerHeight = 30,
        bodyText = bodyText,
        bodyX = bodyX,
        bodyY = bodyY,
        bodyWidth = bodyWidth,
        bodyHeight = bodyHeight,
        bodyCharHeight = bodyCharHeight,
        swatchFrameX = swatchFrameX,
        swatchFrameY = swatchFrameY,
        swatchFrameWidth = swatchFrameWidth,
        swatchFrameHeight = swatchFrameHeight,
        swatchX = swatchInset,
        swatchY = swatchInset,
        swatchWidth = swatchWidth,
        swatchHeight = swatchHeight,
        swatchText = swatchText,
        swatchTextX = swatchInset,
        swatchTextY = swatchInset + swatchHeight + 10,
        swatchTextWidth = swatchTextWidth,
        swatchTextHeight = swatchTextHeight,
        swatchCharHeight = swatchCharHeight,
        stripX = 20,
        stripY = stripY,
        stripWidth = rootWidth - 40,
        stripHeight = 12,
        footerText = footerText,
        footerX = 22,
        footerY = footerY,
        footerWidth = rootWidth - 44,
        footerHeight = footerHeight,
        footerCharHeight = footerCharHeight,
    }
end

local function RefreshOverlayDemoCaptions()
    if not (M.overlayDemoReady and exu and exu.SetOverlayCaption) then
        return
    end

    local ids = OVERLAY_DEMO_IDS
    local layout = BuildOverlayDemoLayout()

    exu.SetOverlayPosition(ids.root, layout.rootX, layout.rootY)
    exu.SetOverlayDimensions(ids.root, layout.rootWidth, layout.rootHeight)

    exu.SetOverlayDimensions(ids.backdrop, layout.rootWidth - 8, layout.rootHeight - 8)

    exu.SetOverlayPosition(ids.header, layout.headerX, layout.headerY)
    exu.SetOverlayDimensions(ids.header, layout.headerWidth, layout.headerHeight)

    exu.SetOverlayPosition(ids.title, layout.titleX, layout.titleY)
    exu.SetOverlayDimensions(ids.title, layout.titleWidth, layout.titleHeight)
    exu.SetOverlayCaption(ids.title, layout.titleText)

    exu.SetOverlayPosition(ids.body, layout.bodyX, layout.bodyY)
    exu.SetOverlayDimensions(ids.body, layout.bodyWidth, layout.bodyHeight)
    exu.SetOverlayCaption(ids.body, layout.bodyText)

    exu.SetOverlayPosition(ids.swatchFrame, layout.swatchFrameX, layout.swatchFrameY)
    exu.SetOverlayDimensions(ids.swatchFrame, layout.swatchFrameWidth, layout.swatchFrameHeight)

    exu.SetOverlayPosition(ids.swatch, layout.swatchX, layout.swatchY)
    exu.SetOverlayDimensions(ids.swatch, layout.swatchWidth, layout.swatchHeight)

    exu.SetOverlayPosition(ids.swatchText, layout.swatchTextX, layout.swatchTextY)
    exu.SetOverlayDimensions(ids.swatchText, layout.swatchTextWidth, layout.swatchTextHeight)
    exu.SetOverlayCaption(ids.swatchText, layout.swatchText)

    exu.SetOverlayPosition(ids.strip, layout.stripX, layout.stripY)
    exu.SetOverlayDimensions(ids.strip, layout.stripWidth, layout.stripHeight)

    exu.SetOverlayPosition(ids.footer, layout.footerX, layout.footerY)
    exu.SetOverlayDimensions(ids.footer, layout.footerWidth, layout.footerHeight)
    exu.SetOverlayCaption(ids.footer, layout.footerText)
end

local function TryCreateOverlayDemo()
    if M.overlayDemoReady then
        return true
    end

    local requiredApi = {
        "CreateOverlay",
        "CreateOverlayElement",
        "AddOverlay2D",
        "AddOverlayElementChild",
        "SetOverlayMetricsMode",
        "SetOverlayPosition",
        "SetOverlayDimensions",
        "SetOverlayMaterial",
        "SetOverlayColor",
        "SetOverlayCaption",
        "SetOverlayTextCharHeight",
        "SetOverlayTextColor",
        "SetOverlayTextFont",
        "SetOverlayParameter",
        "SetOverlayZOrder",
        "ShowOverlay",
        "HideOverlay",
    }
    local missingApi = {}
    if type(exu) ~= "table" then
        missingApi[#missingApi + 1] = "exu"
    else
        for _, apiName in ipairs(requiredApi) do
            if type(exu[apiName]) ~= "function" then
                missingApi[#missingApi + 1] = apiName
            end
        end
    end

    if #missingApi > 0 then
        print("misn04: overlay demo unavailable; missing EXU API = " .. table.concat(missingApi, ", "))
        return false
    end

    DestroyOverlayDemo()

    local ids = OVERLAY_DEMO_IDS
    local metricsMode = (exu.OVERLAY_METRICS and exu.OVERLAY_METRICS.PIXELS) or 1
    local fontName = (PersistentConfig and PersistentConfig.ExperimentalOverlayFont) or "CRBZoneOverlayFont"
    local textureMaterial = GetOverlayDemoTextureMaterial()
    local ok = true

    local function MustCall(fn, ...)
        if not ok then
            return false
        end

        local success = OverlayCall(fn, ...)
        if not success then
            ok = false
            return false
        end
        return true
    end

    local function OptionalCall(fn, ...)
        if not ok then
            return false
        end

        local success = OverlayCall(fn, ...)
        return success
    end

    MustCall(exu.CreateOverlay, ids.overlay)
    MustCall(exu.CreateOverlayElement, "BorderPanel", ids.root)
    MustCall(exu.CreateOverlayElement, "Panel", ids.backdrop)
    MustCall(exu.CreateOverlayElement, "Panel", ids.header)
    MustCall(exu.CreateOverlayElement, "TextArea", ids.title)
    MustCall(exu.CreateOverlayElement, "TextArea", ids.body)
    MustCall(exu.CreateOverlayElement, "BorderPanel", ids.swatchFrame)
    MustCall(exu.CreateOverlayElement, "Panel", ids.swatch)
    MustCall(exu.CreateOverlayElement, "Panel", ids.strip)
    MustCall(exu.CreateOverlayElement, "TextArea", ids.swatchText)
    MustCall(exu.CreateOverlayElement, "TextArea", ids.footer)

    MustCall(exu.AddOverlay2D, ids.overlay, ids.root)
    MustCall(exu.AddOverlayElementChild, ids.root, ids.backdrop)
    MustCall(exu.AddOverlayElementChild, ids.root, ids.header)
    MustCall(exu.AddOverlayElementChild, ids.root, ids.title)
    MustCall(exu.AddOverlayElementChild, ids.root, ids.body)
    MustCall(exu.AddOverlayElementChild, ids.root, ids.swatchFrame)
    MustCall(exu.AddOverlayElementChild, ids.swatchFrame, ids.swatch)
    MustCall(exu.AddOverlayElementChild, ids.root, ids.strip)
    MustCall(exu.AddOverlayElementChild, ids.swatchFrame, ids.swatchText)
    MustCall(exu.AddOverlayElementChild, ids.root, ids.footer)
    MustCall(exu.SetOverlayZOrder, ids.overlay, 642)

    local elementNames = {
        ids.root, ids.backdrop, ids.header, ids.title, ids.body, ids.swatchFrame,
        ids.swatch, ids.strip, ids.swatchText, ids.footer,
    }
    for _, elementName in ipairs(elementNames) do
        MustCall(exu.SetOverlayMetricsMode, elementName, metricsMode)
    end

    M.overlayDemoTextureMaterial = textureMaterial
    local layout = BuildOverlayDemoLayout()

    MustCall(exu.SetOverlayPosition, ids.root, layout.rootX, layout.rootY)
    MustCall(exu.SetOverlayDimensions, ids.root, layout.rootWidth, layout.rootHeight)
    MustCall(exu.SetOverlayColor, ids.root, 0.82, 1.00, 0.82, 0.98)
    MustCall(exu.SetOverlayParameter, ids.root, "transparent", true)
    MustCall(exu.SetOverlayParameter, ids.root, "border_material", OVERLAY_DEMO_SOLID_MATERIAL)
    MustCall(exu.SetOverlayParameter, ids.root, "border_size", "2 2 2 2")

    MustCall(exu.SetOverlayPosition, ids.backdrop, 4, 4)
    MustCall(exu.SetOverlayDimensions, ids.backdrop, layout.rootWidth - 8, layout.rootHeight - 8)
    MustCall(exu.SetOverlayColor, ids.backdrop, 0.01, 0.06, 0.02, 0.86)

    MustCall(exu.SetOverlayPosition, ids.header, layout.headerX, layout.headerY)
    MustCall(exu.SetOverlayDimensions, ids.header, layout.headerWidth, layout.headerHeight)
    if textureMaterial then
        MustCall(exu.SetOverlayMaterial, ids.header, textureMaterial)
    end
    MustCall(exu.SetOverlayColor, ids.header, 0.06, 0.24, 0.08, 0.76)
    if textureMaterial then
        MustCall(exu.SetOverlayParameter, ids.header, "uv_coords", "0.02 0.05 0.94 0.22")
    end

    MustCall(exu.SetOverlayPosition, ids.title, layout.titleX, layout.titleY)
    MustCall(exu.SetOverlayDimensions, ids.title, layout.titleWidth, layout.titleHeight)
    MustCall(exu.SetOverlayTextCharHeight, ids.title, layout.titleCharHeight)
    OptionalCall(exu.SetOverlayTextFont, ids.title, fontName)
    MustCall(exu.SetOverlayParameter, ids.title, "alignment", "left")
    MustCall(exu.SetOverlayParameter, ids.title, "colour_top", "0.94 1.0 0.94 1.0")
    MustCall(exu.SetOverlayParameter, ids.title, "colour_bottom", "0.52 1.0 0.52 1.0")

    MustCall(exu.SetOverlayPosition, ids.body, layout.bodyX, layout.bodyY)
    MustCall(exu.SetOverlayDimensions, ids.body, layout.bodyWidth, layout.bodyHeight)
    MustCall(exu.SetOverlayTextCharHeight, ids.body, layout.bodyCharHeight)
    OptionalCall(exu.SetOverlayTextFont, ids.body, fontName)
    MustCall(exu.SetOverlayParameter, ids.body, "alignment", "left")
    MustCall(exu.SetOverlayTextColor, ids.body, 0.88, 1.00, 0.88, 1.0)

    MustCall(exu.SetOverlayPosition, ids.swatchFrame, layout.swatchFrameX, layout.swatchFrameY)
    MustCall(exu.SetOverlayDimensions, ids.swatchFrame, layout.swatchFrameWidth, layout.swatchFrameHeight)
    MustCall(exu.SetOverlayColor, ids.swatchFrame, 0.74, 1.00, 0.74, 0.94)
    MustCall(exu.SetOverlayParameter, ids.swatchFrame, "transparent", true)
    MustCall(exu.SetOverlayParameter, ids.swatchFrame, "border_material", OVERLAY_DEMO_SOLID_MATERIAL)
    MustCall(exu.SetOverlayParameter, ids.swatchFrame, "border_size", "2 2 2 2")

    MustCall(exu.SetOverlayPosition, ids.swatch, layout.swatchX, layout.swatchY)
    MustCall(exu.SetOverlayDimensions, ids.swatch, layout.swatchWidth, layout.swatchHeight)
    if textureMaterial then
        MustCall(exu.SetOverlayMaterial, ids.swatch, textureMaterial)
    end
    MustCall(exu.SetOverlayColor, ids.swatch, 0.18, 0.72, 0.22, 0.82)
    if textureMaterial then
        MustCall(exu.SetOverlayParameter, ids.swatch, "uv_coords", "0.12 0.06 0.88 0.54")
    end

    MustCall(exu.SetOverlayPosition, ids.swatchText, layout.swatchTextX, layout.swatchTextY)
    MustCall(exu.SetOverlayDimensions, ids.swatchText, layout.swatchTextWidth, layout.swatchTextHeight)
    MustCall(exu.SetOverlayTextCharHeight, ids.swatchText, layout.swatchCharHeight)
    OptionalCall(exu.SetOverlayTextFont, ids.swatchText, fontName)
    MustCall(exu.SetOverlayParameter, ids.swatchText, "alignment", "center")
    MustCall(exu.SetOverlayParameter, ids.swatchText, "colour_top", "0.92 1.0 0.92 1.0")
    MustCall(exu.SetOverlayParameter, ids.swatchText, "colour_bottom", "0.50 1.0 0.50 1.0")

    MustCall(exu.SetOverlayPosition, ids.strip, layout.stripX, layout.stripY)
    MustCall(exu.SetOverlayDimensions, ids.strip, layout.stripWidth, layout.stripHeight)
    if textureMaterial then
        MustCall(exu.SetOverlayMaterial, ids.strip, textureMaterial)
    end
    MustCall(exu.SetOverlayColor, ids.strip, 0.24, 0.94, 0.28, 0.52)
    if textureMaterial then
        MustCall(exu.SetOverlayParameter, ids.strip, "tiling", "0 7 1")
        MustCall(exu.SetOverlayParameter, ids.strip, "uv_coords", "0.00 0.00 1.00 0.12")
    end

    MustCall(exu.SetOverlayPosition, ids.footer, layout.footerX, layout.footerY)
    MustCall(exu.SetOverlayDimensions, ids.footer, layout.footerWidth, layout.footerHeight)
    MustCall(exu.SetOverlayTextCharHeight, ids.footer, layout.footerCharHeight)
    OptionalCall(exu.SetOverlayTextFont, ids.footer, fontName)
    MustCall(exu.SetOverlayParameter, ids.footer, "alignment", "left")
    MustCall(exu.SetOverlayParameter, ids.footer, "colour_top", "0.86 1.0 0.86 1.0")
    MustCall(exu.SetOverlayParameter, ids.footer, "colour_bottom", "0.42 0.92 0.42 1.0")

    if not ok then
        DestroyOverlayDemo()
        return false
    end

    M.overlayDemoReady = true
    M.overlayDemoVisible = false
    M.overlayDemoStatusNextAt = 0.0
    RefreshOverlayDemoCaptions()
    SetOverlayDemoVisible(false)
    return true
end

local function UpdateOverlayDemo()
    UpdatePauseDebugTracing()

    local suppressOverlay = false
    if exu and exu.IsPauseMenuOpen then
        local ok, pauseOpen = pcall(exu.IsPauseMenuOpen)
        if ok and pauseOpen then
            suppressOverlay = true
        end
    end
    if not suppressOverlay and exu and exu.GetViewportOverlaysEnabled then
        local ok, overlaysEnabled = pcall(exu.GetViewportOverlaysEnabled)
        if ok and overlaysEnabled == false then
            suppressOverlay = true
        end
    end

    if suppressOverlay then
        if M.overlayDemoVisible then
            M.overlayDemoResumeAfterSuppression = true
            M.overlayDemoResumeDuration = math.max((tonumber(M.overlayDemoAutoHideAt) or GetTime()) - GetTime(), 0.5)
            SetOverlayDemoVisible(false)
        end
        M.overlayDemoSuppressed = true
        return
    end

    if M.overlayDemoSuppressed then
        M.overlayDemoSuppressed = false
        if M.overlayDemoResumeAfterSuppression then
            SetOverlayDemoVisible(true, math.max(tonumber(M.overlayDemoResumeDuration) or 5.0, 0.5))
        end
        M.overlayDemoResumeAfterSuppression = false
        M.overlayDemoResumeDuration = 0.0
    end

    if exu and exu.GetGameKey then
        local toggleDown = exu.GetGameKey("F9") and true or false
        if toggleDown and not M.overlayDemoToggleLatch then
            if TryCreateOverlayDemo() then
                SetOverlayDemoVisible(not M.overlayDemoVisible, 20.0)
            end
        end
        M.overlayDemoToggleLatch = toggleDown
    end

    if M.overlayDemoReady and GetTime() >= (tonumber(M.overlayDemoStatusNextAt) or 0.0) then
        RefreshOverlayDemoCaptions()
        M.overlayDemoStatusNextAt = GetTime() + 0.25
    end

    if M.overlayDemoVisible and tonumber(M.overlayDemoAutoHideAt) and GetTime() >= M.overlayDemoAutoHideAt then
        SetOverlayDemoVisible(false)
    end
end

local function RunOverlayBootTest()
    if M.overlayBootTestDone then
        return
    end

    M.overlayBootTestDone = true
    if M.overlayDemoReady then
        SetOverlayDemoVisible(false)
        DestroyOverlayDemo()
    end
end

local function FeatureLog(message, showHud, duration)
    message = tostring(message or "")
    print("misn04: [feature-test] " .. message)
    if showHud and type(ShowFeedback) == "function" then
        pcall(ShowFeedback, message, 0.70, 1.00, 0.70, duration or 4.0, false)
    end
end

local function FeatureNote(key, value)
    M.featureTestNotes[key] = tostring(value or "")
    FeatureLog(key .. ": " .. tostring(value or ""))
end

local function FeatureExuCall(apiName, ...)
    if not exu or type(exu[apiName]) ~= "function" then
        return false, "missing"
    end

    local ok, result1, result2, result3, result4 = pcall(exu[apiName], ...)
    if not ok then
        return false, result1
    end

    return true, result1, result2, result3, result4
end

local function FeatureDescribeValue(value, depth)
    depth = tonumber(depth) or 0
    if depth > 2 then
        return "{...}"
    end

    local valueType = type(value)
    if valueType == "nil" then
        return "nil"
    end
    if valueType == "boolean" or valueType == "number" then
        return tostring(value)
    end
    if valueType == "string" then
        return value
    end
    if valueType ~= "table" then
        return valueType
    end

    local preferred = { "typeName", "rawTypeName", "state", "curState", "nextState", "x", "y", "z", "r", "g", "b", "a" }
    local parts = {}
    local seen = {}
    for _, key in ipairs(preferred) do
        if value[key] ~= nil then
            parts[#parts + 1] = tostring(key) .. "=" .. FeatureDescribeValue(value[key], depth + 1)
            seen[key] = true
        end
    end

    local count = 0
    for key, entry in pairs(value) do
        if not seen[key] then
            parts[#parts + 1] = tostring(key) .. "=" .. FeatureDescribeValue(entry, depth + 1)
            count = count + 1
            if count >= 4 then
                break
            end
        end
    end

    return "{" .. table.concat(parts, ", ") .. "}"
end

local function FeatureDescribeMask(value)
    local numeric = tonumber(value)
    if numeric == nil then
        return tostring(value)
    end

    if numeric < 0 then
        numeric = numeric + 4294967296
    end
    return string.format("0x%08X", numeric)
end

local function CopyFeatureColor(color)
    if type(color) ~= "table" then
        return nil
    end

    return {
        r = tonumber(color.r) or 0.0,
        g = tonumber(color.g) or 0.0,
        b = tonumber(color.b) or 0.0,
        a = tonumber(color.a) or 1.0,
    }
end

local function CopyFeatureVector(vec)
    if type(vec) ~= "table" then
        return nil
    end

    return {
        x = tonumber(vec.x) or 0.0,
        y = tonumber(vec.y) or 0.0,
        z = tonumber(vec.z) or 0.0,
    }
end

local function CopyFeatureFog(fog)
    if type(fog) ~= "table" then
        return nil
    end

    local copied = {
        r = tonumber(fog.r) or 0.0,
        g = tonumber(fog.g) or 0.0,
        b = tonumber(fog.b) or 0.0,
    }

    copied.start = tonumber(fog.start) or tonumber(fog.fogStart) or 0.0
    copied.ending = tonumber(fog.ending) or tonumber(fog.fogEnd) or copied.start
    return copied
end

local function CopyFeaturePassColors(colors)
    if type(colors) ~= "table" then
        return nil
    end

    return {
        ambient = CopyFeatureColor(colors.ambient),
        diffuse = CopyFeatureColor(colors.diffuse),
        specular = CopyFeatureColor(colors.specular),
        emissive = CopyFeatureColor(colors.emissive or colors.selfIllumination),
    }
end

local function GetFeatureAlliedCraft()
    local preferred = {
        M.pu1, M.pu3, M.pu6, M.pu8, M.tug,
    }

    for _, h in ipairs(preferred) do
        if h and IsValid(h) and IsAlive(h) and IsCraft(h) and not IsBuilding(h) and h ~= GetPlayerHandle() then
            return h
        end
    end

    for h in AllCraft() do
        if h and IsValid(h) and IsAlive(h) and IsCraft(h) and not IsBuilding(h) and GetTeamNum(h) == 1 and h ~= GetPlayerHandle() then
            return h
        end
    end

    return nil
end

local function GetFeatureVisualHandle()
    local player = GetPlayerHandle()
    if player and IsValid(player) and IsAlive(player) and IsCraft(player) then
        return player
    end

    local ally = GetFeatureAlliedCraft()
    if ally and IsValid(ally) then
        return ally
    end

    return M.avrec
end

local function RestoreFeatureMaterialSwap()
    local info = M.featureTestMaterialRestore
    if not info or not info.handle or not IsValid(info.handle) or not exu then
        M.featureTestMaterialRestore = nil
        M.featureTestMaterialRestoreAt = nil
        return
    end

    if info.entityMaterial and exu.SetEntityMaterial then
        pcall(exu.SetEntityMaterial, info.handle, info.entityMaterial, info.resourceGroup)
    end
    if info.subMaterial and info.subIndex ~= nil and exu.SetSubEntityMaterial then
        pcall(exu.SetSubEntityMaterial, info.handle, info.subIndex, info.subMaterial, info.resourceGroup)
    end
    if info.materialName and exu.SetMaterialName then
        if info.subIndex ~= nil then
            pcall(exu.SetMaterialName, info.handle, info.materialName, info.subIndex, info.resourceGroup)
        else
            pcall(exu.SetMaterialName, info.handle, info.materialName, nil, info.resourceGroup)
        end
    end

    M.featureTestMaterialRestore = nil
    M.featureTestMaterialRestoreAt = nil
    FeatureLog("Material hot-swap test restored")
end

local function RestoreFeatureRadar()
    local info = M.featureTestRadarRestore
    if not info or not exu then
        M.featureTestRadarRestore = nil
        M.featureTestRadarRestoreAt = nil
        return
    end

    if info.state ~= nil and exu.SetRadarState then
        pcall(exu.SetRadarState, info.state)
    end
    if info.scale ~= nil and exu.SetRadarSizeScale then
        pcall(exu.SetRadarSizeScale, info.scale)
    end

    M.featureTestRadarRestore = nil
    M.featureTestRadarRestoreAt = nil
    FeatureLog("Radar test restored")
end

local function RestoreFeatureEdgePath()
    local info = M.featureTestEdgePathRestore
    if not info or not exu then
        M.featureTestEdgePathRestore = nil
        M.featureTestEdgePathRestoreAt = nil
        return
    end

    if info.points and exu.SetEdgePathCoords then
        pcall(exu.SetEdgePathCoords, info.points)
    end
    if exu.RefreshEdgePathBounds then
        pcall(exu.RefreshEdgePathBounds)
    end

    M.featureTestEdgePathRestore = nil
    M.featureTestEdgePathRestoreAt = nil
    FeatureLog("Edge-path/minimap bounds test restored")
end

local function ApplyFeatureEnvironmentPreview()
    local preview = M.featureTestEnvironmentPreview
    if not preview or not exu then
        return
    end

    if preview.fog and exu.SetFog then
        pcall(exu.SetFog, preview.fog)
    end
    if preview.gravity and exu.SetGravity then
        pcall(exu.SetGravity, preview.gravity)
    end
    if preview.ambient and exu.SetAmbientLight then
        pcall(exu.SetAmbientLight, preview.ambient)
    end
    if preview.sunAmbient and exu.SetSunAmbient then
        pcall(exu.SetSunAmbient, preview.sunAmbient)
    end
    if preview.sunDiffuse and exu.SetSunDiffuse then
        pcall(exu.SetSunDiffuse, preview.sunDiffuse)
    end
    if preview.sunSpecular and exu.SetSunSpecular then
        pcall(exu.SetSunSpecular, preview.sunSpecular)
    end
    if preview.sunDirection and exu.SetSunDirection then
        pcall(exu.SetSunDirection, preview.sunDirection)
    end
    if preview.timeOfDay ~= nil and exu.SetTimeOfDay then
        pcall(exu.SetTimeOfDay, preview.timeOfDay, true)
    end
    if preview.sunPowerScale ~= nil and exu.SetSunPowerScale then
        pcall(exu.SetSunPowerScale, preview.sunPowerScale)
    end
    if preview.shadowFarDistance ~= nil and exu.SetSunShadowFarDistance then
        pcall(exu.SetSunShadowFarDistance, preview.shadowFarDistance)
    end
    if preview.viewportShadows ~= nil and exu.SetViewportShadowsEnabled then
        pcall(exu.SetViewportShadowsEnabled, preview.viewportShadows)
    end
    if preview.sceneVisibilityMask ~= nil and exu.SetSceneVisibilityMask then
        pcall(exu.SetSceneVisibilityMask, preview.sceneVisibilityMask)
    end
end

local function RestoreFeatureEnvironment()
    local info = M.featureTestEnvironmentRestore
    if not info or not exu then
        M.featureTestEnvironmentPreview = nil
        M.featureTestEnvironmentRestore = nil
        M.featureTestEnvironmentRestoreAt = nil
        return
    end

    M.featureTestEnvironmentPreview = nil

    if info.fog and exu.SetFog then
        pcall(exu.SetFog, info.fog)
    end
    if info.gravity and exu.SetGravity then
        pcall(exu.SetGravity, info.gravity)
    end
    if info.ambient and exu.SetAmbientLight then
        pcall(exu.SetAmbientLight, info.ambient)
    end
    if info.sunAmbient and exu.SetSunAmbient then
        pcall(exu.SetSunAmbient, info.sunAmbient)
    end
    if info.sunDiffuse and exu.SetSunDiffuse then
        pcall(exu.SetSunDiffuse, info.sunDiffuse)
    end
    if info.sunSpecular and exu.SetSunSpecular then
        pcall(exu.SetSunSpecular, info.sunSpecular)
    end
    if info.sunDirection and exu.SetSunDirection then
        pcall(exu.SetSunDirection, info.sunDirection)
    end
    if info.timeOfDay ~= nil and exu.SetTimeOfDay then
        pcall(exu.SetTimeOfDay, info.timeOfDay, true)
    end
    if info.sunPowerScale ~= nil and exu.SetSunPowerScale then
        pcall(exu.SetSunPowerScale, info.sunPowerScale)
    end
    if info.shadowFarDistance ~= nil and exu.SetSunShadowFarDistance then
        pcall(exu.SetSunShadowFarDistance, info.shadowFarDistance)
    end
    if info.viewportShadows ~= nil and exu.SetViewportShadowsEnabled then
        pcall(exu.SetViewportShadowsEnabled, info.viewportShadows)
    end
    if info.sceneVisibilityMask ~= nil and exu.SetSceneVisibilityMask then
        pcall(exu.SetSceneVisibilityMask, info.sceneVisibilityMask)
    end
    if Environment and Environment.Update then
        Environment.Update(0.0)
    end

    M.featureTestEnvironmentRestore = nil
    M.featureTestEnvironmentRestoreAt = nil
    FeatureLog("Environment preview test restored")
end

local function RestoreFeatureAiTask()
    local info = M.featureTestAiRestore
    if not info or not info.handle or not IsValid(info.handle) or not exu or not exu.SetAiTaskState then
        M.featureTestAiRestore = nil
        M.featureTestAiRestoreAt = nil
        return
    end

    pcall(exu.SetAiTaskState, info.handle, info.state)
    M.featureTestAiRestore = nil
    M.featureTestAiRestoreAt = nil
    FeatureLog("AI task-state test restored")
end

local function UpdateFeatureRestores()
    if M.featureTestEnvironmentPreview then
        ApplyFeatureEnvironmentPreview()
    end

    local now = GetTime()
    if M.featureTestMaterialRestoreAt and now >= M.featureTestMaterialRestoreAt then
        RestoreFeatureMaterialSwap()
    end
    if M.featureTestRadarRestoreAt and now >= M.featureTestRadarRestoreAt then
        RestoreFeatureRadar()
    end
    if M.featureTestEdgePathRestoreAt and now >= M.featureTestEdgePathRestoreAt then
        RestoreFeatureEdgePath()
    end
    if M.featureTestEnvironmentRestoreAt and now >= M.featureTestEnvironmentRestoreAt then
        RestoreFeatureEnvironment()
    end
    if M.featureTestAiRestoreAt and now >= M.featureTestAiRestoreAt then
        RestoreFeatureAiTask()
    end
end

local function FeatureCommandReplacementCallback(unit, stockCommand, replacementLabel, origin)
    M.featureTestCommandCallbackCount = (tonumber(M.featureTestCommandCallbackCount) or 0) + 1
    FeatureLog(string.format(
        "Command replacement fired (%s -> %s via %s, count=%d)",
        tostring(stockCommand),
        tostring(replacementLabel),
        tostring(origin),
        M.featureTestCommandCallbackCount
    ), true, 3.5)
    return true
end

local function ProbeFeatureOverlay()
    FeatureNote("overlay", "overlay demo disabled")
end

local function ProbeFeatureCommandReplacement(handle)
    -- Superseded: CRHoldOrder owns the Hunt -> "Hold" replacement (avltnk only).
    -- This generic probe is neutralised so the two do not fight over Hunt.
    if true then
        FeatureNote("command_menu", "generic Hunt probe disabled; CRHoldOrder owns Hunt replacement")
        return false
    end
    if not handle or not IsValid(handle) then
        FeatureNote("command_menu", "waiting for an allied craft to validate Hunt replacement")
        return false
    end

    local required = {
        "ReplaceStockCmd",
        "RemoveStockCmdReplacement",
        "HasStockCmdReplacement",
        "GetStockCmdReplacement",
        "TriggerStockCmdReplacement",
        "UpdateCommandReplacements",
    }
    for _, apiName in ipairs(required) do
        if not exu or type(exu[apiName]) ~= "function" then
            FeatureNote("command_menu", "missing EXU API " .. apiName)
            return false
        end
    end

    if M.featureTestCommandHandle and M.featureTestCommandHandle ~= handle and exu.RemoveStockCmdReplacement then
        pcall(exu.RemoveStockCmdReplacement, M.featureTestCommandHandle, FEATURE_TEST_REPLACEMENT_COMMAND)
    end

    local okReplace, replaceResult = pcall(
        exu.ReplaceStockCmd,
        handle,
        FEATURE_TEST_REPLACEMENT_COMMAND,
        FEATURE_TEST_REPLACEMENT_LABEL,
        FeatureCommandReplacementCallback
    )
    if not okReplace or replaceResult == false then
        FeatureNote("command_menu", "ReplaceStockCmd failed: " .. tostring(replaceResult))
        return false
    end

    M.featureTestCommandHandle = handle
    M.featureTestCommandInstalled = true

    local okHas, hasReplacement = pcall(exu.HasStockCmdReplacement, handle, FEATURE_TEST_REPLACEMENT_COMMAND)
    local okMeta, metadata = pcall(exu.GetStockCmdReplacement, handle, FEATURE_TEST_REPLACEMENT_COMMAND)
    local okTrigger, triggerHandled = pcall(exu.TriggerStockCmdReplacement, handle, FEATURE_TEST_REPLACEMENT_COMMAND)

    FeatureNote(
        "command_menu",
        string.format(
            "registered Hunt replacement on handle=%s has=%s meta=%s manualTrigger=%s callbackCount=%d (F7 re-triggers; select the wingman to verify label swap)",
            tostring(handle),
            tostring(okHas and hasReplacement or false),
            FeatureDescribeValue(okMeta and metadata or nil),
            tostring(okTrigger and triggerHandled or false),
            tonumber(M.featureTestCommandCallbackCount) or 0
        )
    )
    return true
end

local function ProbeFeatureMaterials(handle)
    if not handle or not IsValid(handle) then
        FeatureNote("materials", "waiting for a live craft/building handle")
        return false
    end

    local required = {
        "GetMaterialName",
        "SetEntityMaterial",
        "SetMaterialName",
        "MaterialExists",
        "CloneMaterial",
        "GetMaterialPassColors",
        "SetMaterialPassColors",
    }
    for _, apiName in ipairs(required) do
        if not exu or type(exu[apiName]) ~= "function" then
            FeatureNote("materials", "missing EXU API " .. apiName)
            return false
        end
    end

    local resourceGroup = "General"
    local subCount = 0
    if exu.GetSubEntityCount then
        local okSubCount, value = pcall(exu.GetSubEntityCount, handle)
        if okSubCount then
            subCount = math.max(math.floor(tonumber(value) or 0), 0)
        end
    elseif exu.GetNumSubEntities then
        local okSubCount, value = pcall(exu.GetNumSubEntities, handle)
        if okSubCount then
            subCount = math.max(math.floor(tonumber(value) or 0), 0)
        end
    end

    local subIndex = subCount > 0 and 0 or nil
    local okEntityName, entityMaterial = pcall(exu.GetMaterialName, handle)
    local subMaterial = nil
    if subIndex ~= nil and exu.GetSubEntityMaterial then
        local okSubName, value = pcall(exu.GetSubEntityMaterial, handle, subIndex)
        if okSubName then
            subMaterial = value
        end
    end
    local baseMaterial = subMaterial or entityMaterial
    if type(baseMaterial) ~= "string" or baseMaterial == "" then
        FeatureNote("materials", "could not resolve a base material on handle " .. tostring(handle))
        return false
    end

    local okExists, exists = pcall(exu.MaterialExists, baseMaterial, resourceGroup)
    local cloneName = string.format("campaignReimagined/misn04_feature/%s/%d", tostring(baseMaterial):gsub("[^%w_]+", "_"), math.floor(GetTime() * 1000))
    local okClone, cloned = pcall(exu.CloneMaterial, baseMaterial, cloneName, resourceGroup)
    if (not okClone or cloned == false) and not (okExists and exists) then
        FeatureNote(
            "materials",
            string.format(
                "CloneMaterial failed base=%s entity=%s sub=%s subIndex=%s subCount=%d existsOk=%s exists=%s cloneOk=%s clone=%s",
                tostring(baseMaterial),
                tostring(entityMaterial),
                tostring(subMaterial),
                tostring(subIndex),
                subCount,
                tostring(okExists),
                tostring(exists),
                tostring(okClone),
                tostring(cloned)
            )
        )
        return false
    end

    local okColors, passColors = pcall(exu.GetMaterialPassColors, baseMaterial, 0, 0, resourceGroup)
    local previewColors = CopyFeaturePassColors(okColors and passColors or nil) or {}
    previewColors.diffuse = previewColors.diffuse or { r = 0.60, g = 0.75, b = 0.65, a = 1.0 }
    previewColors.ambient = previewColors.ambient or { r = 0.25, g = 0.35, b = 0.28, a = 1.0 }
    previewColors.specular = previewColors.specular or { r = 0.10, g = 0.16, b = 0.12, a = 1.0 }
    previewColors.emissive = previewColors.emissive or { r = 0.0, g = 0.12, b = 0.03, a = 1.0 }

    previewColors.diffuse.r = math.min((previewColors.diffuse.r or 0.6) + 0.18, 1.0)
    previewColors.diffuse.g = math.min((previewColors.diffuse.g or 0.75) + 0.08, 1.0)
    previewColors.diffuse.b = math.max((previewColors.diffuse.b or 0.65) - 0.15, 0.0)
    previewColors.emissive.g = math.min((previewColors.emissive.g or 0.12) + 0.18, 1.0)

    local okSetColors, setColorsResult = pcall(exu.SetMaterialPassColors, cloneName, previewColors, 0, 0, resourceGroup)
    if not okSetColors or setColorsResult == false then
        FeatureNote(
            "materials",
            string.format(
                "SetMaterialPassColors failed clone=%s getColorsOk=%s passColors=%s setOk=%s setResult=%s",
                tostring(cloneName),
                tostring(okColors),
                FeatureDescribeValue(okColors and passColors or nil),
                tostring(okSetColors),
                tostring(setColorsResult)
            )
        )
        return false
    end

    if exu.SetEntityMaterial then
        pcall(exu.SetEntityMaterial, handle, cloneName, resourceGroup)
    end
    if subIndex ~= nil and exu.SetSubEntityMaterial then
        pcall(exu.SetSubEntityMaterial, handle, subIndex, cloneName, resourceGroup)
    end
    if exu.SetMaterialName then
        if subIndex ~= nil then
            pcall(exu.SetMaterialName, handle, cloneName, subIndex, resourceGroup)
        else
            pcall(exu.SetMaterialName, handle, cloneName, nil, resourceGroup)
        end
    end

    local appliedEntityOk, appliedEntity = pcall(exu.GetMaterialName, handle)
    local appliedSubOk, appliedSub = false, nil
    if subIndex ~= nil and exu.GetSubEntityMaterial then
        appliedSubOk, appliedSub = pcall(exu.GetSubEntityMaterial, handle, subIndex)
    end

    M.featureTestMaterialRestore = {
        handle = handle,
        entityMaterial = okEntityName and entityMaterial or nil,
        subMaterial = subMaterial,
        materialName = baseMaterial,
        subIndex = subIndex,
        resourceGroup = resourceGroup,
    }
    M.featureTestMaterialRestoreAt = GetTime() + 6.0

    FeatureNote(
        "materials",
        string.format(
            "base=%s entity=%s sub=%s exists=%s clone=%s readbackEntity=%s readbackSub=%s subEntities=%d preview live for 6s",
            tostring(baseMaterial),
            tostring(entityMaterial),
            tostring(subMaterial),
            tostring(okExists and exists or false),
            tostring(cloneName),
            tostring(appliedEntityOk and appliedEntity or "n/a"),
            tostring(appliedSubOk and appliedSub or "n/a"),
            subCount
        )
    )
    return true
end

local function ProbeFeatureRadar()
    if not exu or type(exu.GetRadarSizeScale) ~= "function" or type(exu.SetRadarSizeScale) ~= "function" then
        FeatureNote("radar", "missing EXU radar scale APIs")
        return false
    end

    local okScale, scale = pcall(exu.GetRadarSizeScale)
    local okState, state = pcall(exu.GetRadarState)
    local originalScale = tonumber(scale) or 1.0
    local originalState = tonumber(state) or 0
    local previewScale = math.max(0.60, math.min(originalScale * 0.75, 1.60))

    if exu.SetRadarState then
        pcall(exu.SetRadarState, 0)
    end
    pcall(exu.SetRadarSizeScale, previewScale)

    M.featureTestRadarRestore = {
        state = originalState,
        scale = originalScale,
    }
    M.featureTestRadarRestoreAt = GetTime() + 5.0

    FeatureNote("radar", string.format("state=%s scale %.2f -> %.2f for 5s", tostring(originalState), originalScale, previewScale))
    return okScale and okState
end

local function ProbeFeatureEdgePath()
    if not exu or type(exu.SetEdgePathCoords) ~= "function" or type(exu.RefreshEdgePathBounds) ~= "function" then
        FeatureNote("edge_path", "missing EXU edge_path APIs")
        return false
    end

    pcall(exu.SetEdgePathCoords, FEATURE_TEST_EDGE_PATH_VARIANT)
    pcall(exu.RefreshEdgePathBounds)

    M.featureTestEdgePathRestore = {
        points = FEATURE_TEST_EDGE_PATH_BASE,
    }
    M.featureTestEdgePathRestoreAt = GetTime() + 5.0

    FeatureNote("edge_path", "applied temporary runtime edge_path variant for 5s")
    return true
end

local function ProbeFeatureEnvironment()
    if not exu then
        FeatureNote("environment", "EXU not loaded")
        return false
    end

    local okFog, fog = FeatureExuCall("GetFog")
    local okGravity, gravity = FeatureExuCall("GetGravity")
    local okAmbient, ambient = FeatureExuCall("GetAmbientLight")
    local okSunAmbient, sunAmbient = FeatureExuCall("GetSunAmbient")
    local okSunDiffuse, sunDiffuse = FeatureExuCall("GetSunDiffuse")
    local okSunSpecular, sunSpecular = FeatureExuCall("GetSunSpecular")
    local okSunDirection, sunDirection = FeatureExuCall("GetSunDirection")
    local okSunPower, sunPowerScale = FeatureExuCall("GetSunPowerScale")
    local okShadowFar, shadowFarDistance = FeatureExuCall("GetSunShadowFarDistance")
    local okViewportShadows, viewportShadows = FeatureExuCall("GetViewportShadowsEnabled")
    local okVisibilityMask, sceneVisibilityMask = FeatureExuCall("GetSceneVisibilityMask")
    local okSkyBoxNode, hasSkyBoxNode = FeatureExuCall("HasSkyBoxNode")
    local okSkyDomeNode, hasSkyDomeNode = FeatureExuCall("HasSkyDomeNode")
    local okSkyPlaneNode, hasSkyPlaneNode = FeatureExuCall("HasSkyPlaneNode")
    local okSkyBoxParams, skyBoxParams = FeatureExuCall("GetSkyBoxParams")
    local okSkyDomeParams, skyDomeParams = FeatureExuCall("GetSkyDomeParams")
    local okSkyPlaneParams, skyPlaneParams = FeatureExuCall("GetSkyPlaneParams")

    local baseFog = CopyFeatureFog(okFog and fog or nil)
    local previewFog = baseFog and {
        r = math.min(baseFog.r + 0.05, 1.0),
        g = math.min(baseFog.g + 0.03, 1.0),
        b = math.max(baseFog.b - 0.04, 0.0),
        start = math.max(baseFog.start * 0.90, 10.0),
        ending = math.max(baseFog.ending * 0.90, (baseFog.start * 0.90) + 25.0),
    } or nil

    local baseAmbient = CopyFeatureColor(okAmbient and ambient or nil)
    local previewAmbient = baseAmbient and {
        r = math.min(baseAmbient.r + 0.06, 1.0),
        g = math.min(baseAmbient.g + 0.03, 1.0),
        b = math.max(baseAmbient.b - 0.03, 0.0),
        a = baseAmbient.a,
    } or nil

    local baseSunAmbient = CopyFeatureColor(okSunAmbient and sunAmbient or nil)
    local previewSunAmbient = baseSunAmbient and {
        r = math.min(baseSunAmbient.r + 0.08, 1.0),
        g = math.min(baseSunAmbient.g + 0.04, 1.0),
        b = math.max(baseSunAmbient.b - 0.04, 0.0),
    } or nil

    local baseSunDiffuse = CopyFeatureColor(okSunDiffuse and sunDiffuse or nil)
    local previewSunDiffuse = baseSunDiffuse and {
        r = math.min(baseSunDiffuse.r + 0.10, 1.0),
        g = math.min(baseSunDiffuse.g + 0.04, 1.0),
        b = math.max(baseSunDiffuse.b - 0.05, 0.0),
    } or nil

    local baseSunSpecular = CopyFeatureColor(okSunSpecular and sunSpecular or nil)
    local previewSunSpecular = baseSunSpecular and {
        r = math.min(baseSunSpecular.r + 0.05, 1.0),
        g = math.min(baseSunSpecular.g + 0.03, 1.0),
        b = math.max(baseSunSpecular.b - 0.02, 0.0),
    } or nil

    local baseSunDirection = CopyFeatureVector(okSunDirection and sunDirection or nil)
    local previewSunDirection = baseSunDirection and {
        x = baseSunDirection.x,
        y = baseSunDirection.y,
        z = baseSunDirection.z,
    } or nil

    local originalTimeOfDay = Environment and Environment.MapTimeOfDay or 1200
    local previewSunPowerScale = okSunPower and tonumber(sunPowerScale) and (tonumber(sunPowerScale) * 0.85) or nil
    local previewShadowFarDistance = okShadowFar and tonumber(shadowFarDistance) and (tonumber(shadowFarDistance) * 0.85) or nil

    M.featureTestEnvironmentRestore = {
        fog = baseFog,
        gravity = CopyFeatureVector(okGravity and gravity or nil),
        ambient = baseAmbient,
        sunAmbient = baseSunAmbient,
        sunDiffuse = baseSunDiffuse,
        sunSpecular = baseSunSpecular,
        sunDirection = baseSunDirection,
        timeOfDay = originalTimeOfDay,
        sunPowerScale = okSunPower and tonumber(sunPowerScale) or nil,
        shadowFarDistance = okShadowFar and tonumber(shadowFarDistance) or nil,
        viewportShadows = okViewportShadows and viewportShadows or nil,
        sceneVisibilityMask = okVisibilityMask and sceneVisibilityMask or nil,
    }
    M.featureTestEnvironmentPreview = {
        fog = previewFog,
        gravity = CopyFeatureVector(okGravity and gravity or nil),
        ambient = previewAmbient,
        sunAmbient = previewSunAmbient,
        sunDiffuse = previewSunDiffuse,
        sunSpecular = previewSunSpecular,
        sunDirection = previewSunDirection,
        timeOfDay = originalTimeOfDay,
        sunPowerScale = previewSunPowerScale,
        shadowFarDistance = previewShadowFarDistance,
        viewportShadows = okViewportShadows and viewportShadows or nil,
        sceneVisibilityMask = okVisibilityMask and sceneVisibilityMask or nil,
    }
    M.featureTestEnvironmentRestoreAt = GetTime() + 5.0
    ApplyFeatureEnvironmentPreview()

    FeatureNote(
        "environment",
        string.format(
            "fog=%s gravity=%s skyBox=%s skyDome=%s skyPlane=%s viewportShadows=%s visibilityMask=%s sunDir=%s preview live for 5s",
            FeatureDescribeValue(okFog and fog or nil),
            FeatureDescribeValue(okGravity and gravity or nil),
            tostring(okSkyBoxNode and hasSkyBoxNode or okSkyBoxParams and skyBoxParams ~= nil),
            tostring(okSkyDomeNode and hasSkyDomeNode or okSkyDomeParams and skyDomeParams ~= nil),
            tostring(okSkyPlaneNode and hasSkyPlaneNode or okSkyPlaneParams and skyPlaneParams ~= nil),
            tostring(okViewportShadows and viewportShadows or "n/a"),
            tostring(okVisibilityMask and FeatureDescribeMask(sceneVisibilityMask) or "n/a"),
            FeatureDescribeValue(okSunDirection and sunDirection or nil)
        )
    )
    return true
end

local function ProbeFeatureAi(handle)
    if not handle or not IsValid(handle) then
        FeatureNote("ai_task", "waiting for an allied craft to validate AI task helpers")
        return false
    end

    local required = {
        "GetAiProcessState",
        "GetAiTaskState",
        "SetAiTaskState",
        "GetAiRecycleTaskState",
    }
    for _, apiName in ipairs(required) do
        if not exu or type(exu[apiName]) ~= "function" then
            FeatureNote("ai_task", "missing EXU API " .. apiName)
            return false
        end
    end

    local okProcess, processState = pcall(exu.GetAiProcessState, handle)
    local okTask, taskState = pcall(exu.GetAiTaskState, handle)
    local okRecycle, recycleState = pcall(exu.GetAiRecycleTaskState, handle)
    if not okTask or type(taskState) ~= "table" then
        FeatureNote("ai_task", "GetAiTaskState unavailable on handle " .. tostring(handle))
        return false
    end

    local restoreState = {}
    local previewState = {}
    local mutableFields = { "braccel", "strafe", "steer", "omega", "omegaScale", "pitch", "gotoForce" }
    for _, fieldName in ipairs(mutableFields) do
        local value = tonumber(taskState[fieldName])
        if value ~= nil then
            restoreState[fieldName] = value
            previewState[fieldName] = value
        end
    end
    if taskState.gotoDir ~= nil then
        restoreState.gotoDir = taskState.gotoDir
        previewState.gotoDir = taskState.gotoDir
    end
    if taskState.turbo ~= nil then
        restoreState.turbo = taskState.turbo and true or false
        previewState.turbo = not not taskState.turbo
    end

    if previewState.strafe ~= nil then
        previewState.strafe = math.max(-1.0, math.min(1.0, previewState.strafe + 0.20))
    end
    if previewState.steer ~= nil then
        previewState.steer = math.max(-1.0, math.min(1.0, previewState.steer + 0.10))
    end

    local okSet, setResult = pcall(exu.SetAiTaskState, handle, previewState)
    if not okSet or setResult == false then
        FeatureNote(
            "ai_task",
            string.format(
                "SetAiTaskState failed handle=%s task=%s preview=%s okSet=%s setResult=%s",
                tostring(handle),
                FeatureDescribeValue(taskState),
                FeatureDescribeValue(previewState),
                tostring(okSet),
                tostring(setResult)
            )
        )
        return false
    end

    local okVerify, verifiedTaskState = pcall(exu.GetAiTaskState, handle)

    M.featureTestAiRestore = {
        handle = handle,
        state = restoreState,
    }
    M.featureTestAiRestoreAt = GetTime() + 1.5

    FeatureNote(
        "ai_task",
        string.format(
            "process=%s task=%s recycle=%s preview=%s readback=%s applied for 1.5s on handle=%s",
            FeatureDescribeValue(okProcess and processState or nil),
            FeatureDescribeValue(taskState),
            FeatureDescribeValue(okRecycle and recycleState or nil),
            FeatureDescribeValue(previewState),
            FeatureDescribeValue(okVerify and verifiedTaskState or nil),
            tostring(handle)
        )
    )
    return true
end

local function ProbeFeatureVoice()
    if not exu then
        FeatureNote("unit_vo", "EXU not loaded")
        return false
    end

    local required = {
        "GetUnitVoThrottle",
        "SetUnitVoThrottle",
        "GetUnitVoQueueDepthLimit",
        "SetUnitVoQueueDepthLimit",
        "GetUnitVoQueueStaleMs",
        "SetUnitVoQueueStaleMs",
        "GetUnitVoMuted",
        "SetUnitVoMuted",
        "GetUnitVoAlternates",
        "SetUnitVoAlternates",
    }
    for _, apiName in ipairs(required) do
        if type(exu[apiName]) ~= "function" then
            FeatureNote("unit_vo", "missing EXU API " .. apiName)
            return false
        end
    end

    local okThrottle, throttle = pcall(exu.GetUnitVoThrottle)
    local okDepth, depth = pcall(exu.GetUnitVoQueueDepthLimit)
    local okStale, staleMs = pcall(exu.GetUnitVoQueueStaleMs)
    local okMuted, muted = pcall(exu.GetUnitVoMuted)
    local okAlternates, alternates = pcall(exu.GetUnitVoAlternates, FEATURE_TEST_VO_FILENAME)

    local originalThrottle = tonumber(throttle) or 0
    local originalDepth = tonumber(depth) or 0
    local originalStaleMs = tonumber(staleMs) or 0
    local originalMuted = okMuted and not not muted or false

    local okSetThrottle, setThrottleResult = pcall(exu.SetUnitVoThrottle, math.max(originalThrottle, 750))
    local okSetDepth, setDepthResult = pcall(exu.SetUnitVoQueueDepthLimit, math.max(originalDepth, 2))
    local okSetStale, setStaleResult = pcall(exu.SetUnitVoQueueStaleMs, math.max(originalStaleMs, 2000))
    local okSetMuted, setMutedResult = pcall(exu.SetUnitVoMuted, not originalMuted)
    local okReadMuted, mutedAfterSet = pcall(exu.GetUnitVoMuted)
    local okSetAlternates, setAlternatesResult = pcall(exu.SetUnitVoAlternates, FEATURE_TEST_VO_FILENAME, FEATURE_TEST_VO_ALTERNATES)
    local okReadAlternates, alternatesAfterSet = pcall(exu.GetUnitVoAlternates, FEATURE_TEST_VO_FILENAME)

    pcall(exu.SetUnitVoThrottle, originalThrottle)
    pcall(exu.SetUnitVoQueueDepthLimit, originalDepth)
    pcall(exu.SetUnitVoQueueStaleMs, originalStaleMs)
    pcall(exu.SetUnitVoMuted, originalMuted)
    pcall(exu.SetUnitVoAlternates, FEATURE_TEST_VO_FILENAME, okAlternates and alternates or nil)

    FeatureNote(
        "unit_vo",
        string.format(
            "throttle=%d depth=%d staleMs=%d muted=%s originalAlternates=%s setOk=%s/%s/%s/%s/%s readback=%s mutedReadback=%s validated on %s",
            originalThrottle,
            originalDepth,
            originalStaleMs,
            tostring(originalMuted),
            FeatureDescribeValue(okAlternates and alternates or nil),
            tostring(okSetThrottle and setThrottleResult ~= false),
            tostring(okSetDepth and setDepthResult ~= false),
            tostring(okSetStale and setStaleResult ~= false),
            tostring(okSetMuted and setMutedResult ~= false),
            tostring(okSetAlternates and setAlternatesResult ~= false),
            FeatureDescribeValue(okReadAlternates and alternatesAfterSet or nil),
            tostring(okReadMuted and mutedAfterSet),
            FEATURE_TEST_VO_FILENAME
        )
    )
    return okThrottle and okDepth and okStale and okMuted
end

local function ProbeFeatureBuildMenuBridge()
    FeatureNote("build_menu", "OpenShim producer-build-menu bridge is config-driven; no Lua mission call is exposed to test here")
end

local function RunFeatureValidation(force)
    if not exu then
        return false
    end
    if M.featureTestCompleted and not force then
        return true
    end

    local commandHandle = GetFeatureAlliedCraft()
    local visualHandle = GetFeatureVisualHandle()

    FeatureLog("Running EXU feature validation probes (F6 reruns, F7 re-triggers Hunt callback, F9 overlay demo)", true, 5.0)
    ProbeFeatureOverlay()
    ProbeFeatureCommandReplacement(commandHandle)
    ProbeFeatureMaterials(visualHandle)
    ProbeFeatureRadar()
    ProbeFeatureEdgePath()
    ProbeFeatureEnvironment()
    ProbeFeatureAi(commandHandle)
    ProbeFeatureBuildMenuBridge()
    ProbeFeatureVoice()

    M.featureTestCompleted = true
    M.featureTestRunCount = (tonumber(M.featureTestRunCount) or 0) + 1
    FeatureLog("Feature validation pass complete", true, 4.0)
    return true
end

local function UpdateFeatureValidation()
    -- These development probes can retask AI and alter global physics. They
    -- remain available offline; ordinary network gameplay never runs them.
    if CRCoop.IsNetworkGame() then return end
    UpdateFeatureRestores()

    if not exu or type(exu.GetGameKey) ~= "function" then
        return
    end

    if FEATURE_TEST_AUTO_RUN and M.featureTestAutoAt and GetTime() >= M.featureTestAutoAt then
        M.featureTestAutoAt = nil
        RunFeatureValidation(false)
    end

    if not FEATURE_TEST_HOTKEYS then return end

    local rerunDown = exu.GetGameKey("F6") and true or false
    if rerunDown and not M.featureTestRunLatch then
        RunFeatureValidation(true)
    end
    M.featureTestRunLatch = rerunDown

    local triggerDown = exu.GetGameKey("F7") and true or false
    if triggerDown and not M.featureTestTriggerLatch then
        if M.featureTestCommandInstalled and M.featureTestCommandHandle and IsValid(M.featureTestCommandHandle)
            and exu.TriggerStockCmdReplacement then
            local ok, handled = pcall(exu.TriggerStockCmdReplacement, M.featureTestCommandHandle, FEATURE_TEST_REPLACEMENT_COMMAND)
            FeatureLog("Manual Hunt replacement trigger: " .. tostring(ok and handled or false), true, 3.0)
        else
            FeatureLog("Manual Hunt replacement trigger unavailable; rerun F6 after allied wingmen spawn", true, 3.0)
        end
    end
    M.featureTestTriggerLatch = triggerDown
end

-- Helper for Difficulty-Scaled Tug Arrival
local function GetTugDelay()
    local baseDelay = 180.0 -- Medium (Default)
    if M.difficulty >= 4 then
        return 0.0          -- Very Hard: Immediate
    elseif M.difficulty == 3 then
        baseDelay = 60.0    -- Hard
    elseif M.difficulty == 1 then
        baseDelay = 300.0   -- Easy
    elseif M.difficulty == 0 then
        baseDelay = 450.0   -- Very Easy
    end
    return DiffUtils.ScaleTimer(baseDelay)
end

-- Helper for Difficulty-Scaled Tug Retry
local function GetTugRetryDelay()
    local baseDelay = 120.0 -- Medium (Default)
    if M.difficulty >= 4 then
        baseDelay = 45.0    -- Very Hard
    elseif M.difficulty == 3 then
        baseDelay = 75.0    -- Hard
    elseif M.difficulty == 1 then
        baseDelay = 180.0   -- Easy
    elseif M.difficulty == 0 then
        baseDelay = 240.0   -- Very Easy
    end
    return DiffUtils.ScaleTimer(baseDelay)
end

-- The dropship opening (CRDropIn), offline and co-op. The cargo ship lands the Recycler and the
-- Factory behind their stock spots; the personnel ship carries every human craft and the wingman
-- to the stock player spot. The leader plans it once; each peer then holds its own craft.
local function ConfigureDropIn()
    if not DropIn then return end
    DropIn.Configure({
        present = Present, exu = exu, log = print, owner = "mission:misn04-dropship",
        isNetwork = CRCoop.IsNetworkGame, isLeader = CRCoop.IsAuthority,
        myTeam = CRCoop.GetLocalTeam, player = GetPlayerHandle,
        forEachHuman = function(fn) CRCoop.ForEachPlayerHandle(function(h) fn(h) end) end,
        cameraReady = CameraReady, cameraObject = CameraObject,
        cameraFinish = CameraFinish, cameraCancelled = CameraCancelled,
    })
end

local function FlatSpot(h)
    local p = GetPosition(h)
    return { x = p.x, z = p.z }
end

-- Leader: true while the stock opening must wait (ships descending, ramps opening).
local function UpdateDropIn()
    if not M.dropin then
        M.dropin = {}
        local recy, fact = GetHandle("avrecy-1_recycler"), GetHandle("avmuf0_factory")
        -- The stock player spot; co-op crafts start elsewhere and the stock hover is removed later.
        local spot = GetHandle("player-1_hover")
        if not IsValid(spot) then spot = GetPlayerHandle() end
        if not (IsValid(recy) and IsValid(fact) and IsValid(spot)) then
            print("[misn04] stock opening: recycler, factory or player missing")
            M.dropin.phase = "done"
            return false
        end
        local pr, pf, pp = FlatSpot(recy), FlatSpot(fact), FlatSpot(spot)
        local exclude = { [recy] = true, [fact] = true, [spot] = true }
        CRCoop.ForEachPlayerHandle(function(h) exclude[h] = true end)
        local teams = {}
        CRCoop.ForEachHumanTeam(function(team) teams[#teams + 1] = team end)
        table.sort(teams)
        local wing, riders = GetHandle("avfigh0_wingman"), {}
        if IsValid(wing) then
            exclude[wing] = true
            riders[1] = { h = wing, goal = FlatSpot(wing) }
        end
        local begun, started = pcall(TraceUpdateCall, "misn04.UpdateDropIn DropIn.Begin", DropIn.Begin, M.dropin, { exclude = exclude, ships = {
            { anchor = { x = (pr.x + pf.x) / 2, z = (pr.z + pf.z) / 2 }, delay = 0, cargo = {
                { h = recy, goal = pr, along = 0, lat = -8 },
                { h = fact, goal = pf, along = 2, lat = 10 } } },
            { anchor = pp, delay = 2.5, crew = teams, cargo = riders },
        } })
        if not begun then
            -- Whatever was built goes; the stock opening runs.
            pcall(DropIn.Abort, M.dropin)
            M.dropin.phase = "done"
            return false
        end
    end
    return DropIn.Update(M.dropin)
end

function Start()
    DestroyOverlayDemo()
    M = NewMissionState()
    M.TPS = M.TPS or DEFAULT_TPS
    CRCoop.Initialize({
        getLocalPlayerId = function() return exu.GetMyNetID and exu.GetMyNetID() end,
        leaderTeam = LEADER_TEAM, humanTeamMin = 1, humanTeamMax = 4,
        -- Host only: a player died with no co-op lives left.
        onOutOfLives = function() FailMission(GetTime() + 3.0) end,
    })
    CRCoop.ApplyCoopAlliances(ENEMY_TEAM)
    CRHoldOrder.Setup()
    events, acknowledgements, receivedEvent = {}, {}, 0
    pendingSeq, pendingSince = nil, nil
    nextEventSend, nextCameraSend = 0, 0
    cameraFrame, cameraGeneration, cameraSerial = nil, 0, 0
    remoteCamera, remoteCameraSerial, localCameraGeneration = nil, 0, 0
    cameraSkipped, localCameraActive = false, false
    RefreshDifficulty()
    -- The dropship opening (CRDropIn), offline and co-op.
    ConfigureDropIn()
    if DropIn then DropIn.Reset() end
    if CRCoop.IsAuthority() then
        M.relicstartpos = math.random(0, 3)
        if not CRCoop.IsNetworkGame() then
            SetScrap(1, DiffUtils.ScaleRes(40))
            SetPilot(1, 10)
            ApplyDifficultyObjectives()
        end
    end

    -- Restarting the mission in the same process re-enters Start with the
    -- weather module still initialised and still holding particle handles from
    -- the previous run's scene. Stand it down first so ApplyQOL brings up a
    -- clean one; Shutdown is a no-op when it was never initialised.
    if CRMarsWeather and CRMarsWeather.Shutdown then
        CRMarsWeather.Shutdown()
    end

    ApplyQOL()
    if CRCoop.IsAuthority() then
        SetupAI()
        if not CRCoop.IsNetworkGame() then BootstrapPreservingScriptedTeam2() end
        PlayerPilotMode.Initialize({
            profile = {
                autoManage = true,
                autoRescue = true,
                stickToPlayer = true,
                manageFactories = true,
                -- Human teams default to unmanaged; Pilot Mode (single-player only) explicitly opts the
                -- player team back in to base and tactical management.
                manageBase = true,
                manageTacticalOrders = true,
                manageConstructor = true,
                manageSpecialCombat = true,
                autoBuild = true,
                autoTugs = false,
            },
            shouldManageHandle = PilotModeCanManageHandle,
            getObjectiveContext = GetPilotModeObjectiveContext,
        }, M.playerPilotModeState)
    end
    ApplyTurboToAll()
    if Environment and Environment.Update then
        Environment.Update(0.0)
    end
    M.overlayBootTestAt = GetTime() + 1.0
    M.featureTestAutoAt = FEATURE_TEST_AUTO_RUN and (GetTime() + 4.0) or nil
    M.loading_done = true
end

-- Save/Load removed from here, moving logic to bottom functions

function CreatePlayer(id, name, team)
    CRCoop.CreatePlayer(id, name, team)
    CRCoop.ApplyCoopAlliances(ENEMY_TEAM)
end
function AddPlayer(id, name, team)
    CRCoop.AddPlayer(id, name, team)
    CRCoop.ApplyCoopAlliances(ENEMY_TEAM)
end
function DeletePlayer(id, name, team) CRCoop.DeletePlayer(id) end
function Receive(from, kind, ...)
    if ReceivePresentation(from, kind, ...) then return true end
    return CRCoop.Receive(from, kind, ...)
end

-- An ejected CCA pilot reaches no other callback.
function CreateObject(h) CRCombatAI.OnCreateObject(h, ENEMY_TEAM) end

function AddObject(h)
    local team = GetTeamNum(h)
    local nearBase = false

    if PersistentConfig and PersistentConfig.OnObjectCreated then
        PersistentConfig.OnObjectCreated(h)
    end
    if Environment and Environment.OnObjectCreated then
        Environment.OnObjectCreated(h)
    end
    if CRMarsWeather and CRMarsWeather.OnObjectCreated then
        CRMarsWeather.OnObjectCreated(h)
    end
    CRHoldOrder.OnAddObject(h)
    ApplyTurbo(h)

    if not CRCoop.IsAuthority() or (CRCoop.IsNetworkGame() and not IsLocal(h)) then return end

    -- aiCore manages the autonomous CCA base/economy, but explicit Team 5
    -- BuildObject calls from this mission remain under script control.
    if team == ENEMY_TEAM and not M.restoringOpeningDefenders and not scriptedTeam2BuildInProgress then
        -- Only add if near base
        if M.svrec and IsAlive(M.svrec) and GetDistance(h, M.svrec) < 400.0 then
            nearBase = true
        elseif GetDistance(h, "cca_base") < 400.0 then
            nearBase = true
        end

        if nearBase then
            aiCore.AddObject(h)
        else
            RegisterScriptedCombat(h)
        end
    elseif team == ENEMY_TEAM then
        -- Scripted builds and restored defenders: combat layer only.
        RegisterScriptedCombat(h)
    elseif team == 1 and not CRCoop.IsHumanCraft(h) then
        PlayerPilotMode.AddObject(h)
    end

    -- Capture Player Tug for Audio (Corrected to avhaul per C++)
    if team == 1 and IsOdf(h, "avhaul") then
        M.found = true
        M.tug = h
    end
end

function DeleteObject(h)
    -- No specific logic in C++, just standard.
end

local function AudioDone(msg)
    return (not msg) or IsAudioMessageDone(msg)
end

local function StopAudio(msg)
    if not msg then return end
    if CRCoop.IsNetworkGame() then subtit.Stop() else StopAudioMessage(msg) end
end

local function GetRelicVariantIndex()
    local idx = (M.relicstartpos or 0) + 1
    if idx < 1 then idx = 1 end
    if idx > 4 then idx = 4 end
    return idx
end

local function GetRelicStartPath()
    return "relicstart" .. tostring(GetRelicVariantIndex())
end

local function GetRelicPatrolPaths()
    local idx = tostring(GetRelicVariantIndex())
    return "relicpatrolpath" .. idx .. "a", "relicpatrolpath" .. idx .. "b"
end

local function GetRelicCamSpawn()
    return "reliccam" .. tostring(GetRelicVariantIndex())
end

local function GetRelicCinemaPath()
    return "reliccin" .. tostring(GetRelicVariantIndex())
end

local function SpawnNear(spawn, minRadius, maxRadius)
    local center = GetPosition(spawn)
    return GetPositionNear(center, minRadius, maxRadius) or center
end

local STOCK_OPENING_DEFENDERS = {
    pu1 = { label = "svfigh-1_wingman", odf = "svfigh", position = { x = 3883.62, y = 1.5, z = 99776.6 } },
    pu3 = { label = "svfigh282_wingman", odf = "svfigh", position = { x = 3902.4, y = 2.08203, z = 99770.3 } },
    pu6 = { label = "svfigh279_wingman", odf = "svfigh", position = { x = 3655.1, y = 6.03401, z = 99472.9 } },
    pu8 = { label = "svfigh278_wingman", odf = "svfigh", position = { x = 3668.75, y = 7.2247, z = 99464.0 } },
    openingTurret1 = { label = "svturr272_turrettank", odf = "svturr", position = { x = 3718.68, y = 0.5, z = 99830.2 } },
    openingTurret2 = { label = "svturr273_turrettank", odf = "svturr", position = { x = 3586.0, y = 0.5, z = 99818.5 } },
    openingTurret3 = { label = "svturr274_turrettank", odf = "svturr", position = { x = 3622.48, y = 0.5, z = 99765.0 } },
    openingTurret4 = { label = "svturr-1_turrettank", odf = "svturr", position = { x = 3671.84, y = 0.5, z = 99900.1 } },
}

local function RestoreStockOpeningDefenders()
    M.restoringOpeningDefenders = true

    for stateKey, spec in pairs(STOCK_OPENING_DEFENDERS) do
        local h = M[stateKey]
        if not (h and IsValid(h)) then
            h = GetHandle(spec.label)
        end
        if not (h and IsValid(h)) then
            h = BuildObject(spec.odf, ENEMY_TEAM, spec.position)
            if h and IsValid(h) and SetLabel then
                SetLabel(h, spec.label)
            end
        end
        if h and IsValid(h) then
            SetIndependence(h, 1)
            AddUniqueScriptedTeam2Handle(h)
        end
        M[stateKey] = h
    end

    M.restoringOpeningDefenders = false
end

-- Read the replicated cargo relationship without commanding a guest's tug.
-- Keep M.tug as the leader's preferred automated carrier for old saves.
local function GetFriendlyRelicCarrier()
    if not (M.relic and IsAlive(M.relic)) then return nil end
    if type(GetTug) == "function" then
        local h = GetTug(M.relic)
        if h and IsAlive(h) and CRCoop.IsHumanTeam(GetTeamNum(h)) then return h end
    end
    if CRCoop.IsNetworkGame() and type(GetCargo) == "function" then
        for h in AllCraft() do
            if IsAlive(h) and CRCoop.IsHumanTeam(GetTeamNum(h)) and IsOdf(h, "avhaul")
                and GetCargo(h) == M.relic then return h end
        end
    end
    if M.tug and IsAlive(M.tug) and HasCargo(M.tug) then return M.tug end
end

local function RetreatIfAlive(h, path)
    if h and IsAlive(h) then
        Retreat(h, path, GetTeamNum(h) == 1 and 0 or 1)
    end
end

function Update()
    if GetTime() < (M.loadGracePeriod or 0) then
        return
    end
    if not M.loading_done then
        RefreshMissionHandles()
        RefreshDifficulty()
        ApplyDifficultyObjectives()
        ApplyQOL()
        if CRCoop.IsAuthority() then
            PlayerPilotMode.Initialize({
                profile = {
                    autoManage = true,
                    autoRescue = true,
                    stickToPlayer = true,
                    manageFactories = true,
                    -- Human teams default to unmanaged; Pilot Mode (single-player only) explicitly opts the
                    -- player team back in to base and tactical management.
                    manageBase = true,
                    manageTacticalOrders = true,
                    manageConstructor = true,
                    manageSpecialCombat = true,
                    autoBuild = true,
                    autoTugs = false,
                },
                shouldManageHandle = PilotModeCanManageHandle,
                getObjectiveContext = GetPilotModeObjectiveContext,
            }, M.playerPilotModeState)
            SetupAI(true)
            BootstrapPreservingScriptedTeam2()
        end
        ApplyTurboToAll()
        if Environment and Environment.Update then
            Environment.Update(0.0)
        end
        M.loading_done = true
    end
    M.player = GetPlayerHandle()
    CRCoop.Update()
    UpdatePresentationTransport()
    TraceUpdateCall("misn04.Update UpdateModules", UpdateModules, 1.0 / M.TPS)
    TraceUpdateCall("misn04.Update RunOverlayBootTest", RunOverlayBootTest)
    TraceUpdateCall("misn04.Update UpdateFeatureValidation", UpdateFeatureValidation)
    if M.coopResult or M.coopPendingResult then return end
    if CRCoop.IsNetworkGame() then
        if CRCoop.HasLeaderDeparted() then
            M.coopResult = true
            if localCameraActive then native.CameraFinish() end
            localCameraActive = false
            if DropIn and M.dropin then pcall(DropIn.Abort, M.dropin) end -- never leave a peer locked
            native.FailMission(GetTime() + 1.0)
            return
        end
        if CRCoop.HasUnsupportedPlayerTeam() or CRCoop.HasLateJoiners() then
            if not M.coopRestartWarned then
                DisplayMessage("Use distinct teams 1-4 and start together. Late join/rejoin requires a mission restart.")
                M.coopRestartWarned = true
                if DropIn and M.dropin then pcall(DropIn.Abort, M.dropin) end -- Update stops here: unlock now
            end
            return
        end
        if not CRCoop.IsSessionReady() then return end
    end
    if not M.coopMissionStarted then
        CRCoop.MarkMissionStarted()
        M.coopMissionStarted = true
    end
    -- Every peer holds its own craft in the dropship hold until the ramps are down.
    if DropIn and M.dropin and not CRCoop.IsAuthority() then DropIn.Update(M.dropin) end
    if not CRCoop.IsAuthority() then return end
    if CRCoop.IsNetworkGame() and not M.coopBootstrapped then
        BootstrapPreservingScriptedTeam2()
        M.coopBootstrapped = true
    end
    -- The stock opening (and Pilot Mode, which would order the carried recycler) waits while the
    -- dropships descend and open; the landing then keeps running alongside the mission.
    M.cr04dropHold = DropIn ~= nil and UpdateDropIn()
    if M.cr04dropHold then
        TraceUpdateCall("misn04.Update UpdateWeatherBeats", UpdateWeatherBeats)
        return
    end
    PlayerPilotMode.SetCargoJob("misn04_relic", {
        enabled = M.discoverrelic and not M.relicsecure,
        target = M.relic,
        dropoff = M.avrec,
        preferredCarrier = M.tug,
        autoProduceTug = true,
        reissueInterval = 0.75,
        dropoffRadius = 85.0,
        tugBuildRetryDelay = 10.0,
        tugBuildSuccessDelay = 25.0,
    })
    TraceUpdateCall("misn04.Update PlayerPilotMode.Update", PlayerPilotMode.Update)
    TraceUpdateCall("misn04.Update aiCore.Update", aiCore.Update)
    TraceUpdateCall("misn04.Update UpdateWeatherBeats", UpdateWeatherBeats)

    if (not M.missionstart) then
        if CRCoop.IsNetworkGame() then
            Present("Difficulty", RefreshDifficulty())
            CRCoop.ForEachHumanTeam(function(team)
                Present("Resources", team, DiffUtils.ScaleRes(40), 10)
            end)
            local offlinePlayer = GetHandle("player-1_hover")
            if IsValid(offlinePlayer) and not CRCoop.IsHumanCraft(offlinePlayer) then RemoveObject(offlinePlayer) end
        end
        M.wave1 = GetTime() + DiffUtils.ScaleTimer(30.0) + math.random(-5, 10)
        M.fetch = GetTime() + DiffUtils.ScaleTimer(240.0)
        subtit.Play("misn0401.wav")
        RefreshMissionHandles()
        M.relic = BuildObject("obdata", 0, SpawnNear("relicstart1", 0, 10))
        M.pu1 = GetHandle("svfigh-1_wingman")
        -- pu2 commented out in C++
        M.pu3 = GetHandle("svfigh282_wingman")
        -- pu4, pu5 commented out
        M.pu6 = GetHandle("svfigh279_wingman")
        -- pu7 commented out
        M.pu8 = GetHandle("svfigh278_wingman")

        RestoreStockOpeningDefenders()

        if IsAlive(M.pu1) then Patrol(M.pu1, "innerpatrol", 0) end
        if IsAlive(M.pu3) then Patrol(M.pu3, "innerpatrol", 0) end
        if IsAlive(M.pu6) then Patrol(M.pu6, "outerpatrol", 0) end
        if IsAlive(M.pu8) then Patrol(M.pu8, "scouting", 0) end

        AddObjective("misn0401.otf", "white")
        AddObjective("misn0400.otf", "white")

        M.missionstart = true
        M.cheater = false
        M.tur1 = GetTime() + 30.0
        M.tur2 = GetTime() + 45.0
        M.tur3 = GetTime() + 60.0
        M.tur4 = GetTime() + 75.0
        M.investigate = GetTime() + 3.0
    end

    if M.cam1 and IsAlive(M.cam1) then AddHealth(M.cam1, 1000) end
    if M.cam2 and IsAlive(M.cam2) then AddHealth(M.cam2, 1000) end
    if M.cam3 and IsAlive(M.cam3) then AddHealth(M.cam3, 1000) end

    if M.relic and IsAlive(M.relic) and not M.relicmoved then
        SetPosition(M.relic, GetRelicStartPath())
        M.relicmoved = true
    end

    if not M.reconsent and not M.cheater and IsAlive(M.relic) and CRCoop.AnyPlayerSatisfies(function(h) return IsAlive(h) and GetDistance(h, M.relic) < 600.0 end) then
        local pathA, pathB = GetRelicPatrolPaths()
        M.cheat1 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.relic, 5, 40))
        M.cheat2 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.relic, 5, 40))
        M.cheat3 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.relic, 5, 40))
        M.cheat4 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.relic, 5, 40))
        M.cheat5 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.relic, 5, 40))
        M.cheat6 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.relic, 5, 40))

        Patrol(M.cheat1, pathA); SetIndependence(M.cheat1, 1)
        Patrol(M.cheat2, pathA); SetIndependence(M.cheat2, 1)
        Patrol(M.cheat3, pathA); SetIndependence(M.cheat3, 1)
        Patrol(M.cheat4, pathB); SetIndependence(M.cheat4, 1)
        Patrol(M.cheat5, pathB); SetIndependence(M.cheat5, 1)
        Patrol(M.cheat6, pathB); SetIndependence(M.cheat6, 1)

        M.surveysent = true
        M.cheater = true
        M.reconcca = GetTime()
    end

    if M.fetch < GetTime() and not M.surveysent and IsAlive(M.relic) then
        local pathA, pathB = GetRelicPatrolPaths()
        M.surv1 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.relic, 5, 40))
        M.surv2 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.relic, 5, 40))
        Patrol(M.surv1, pathA); SetIndependence(M.surv1, 1)
        Patrol(M.surv2, pathB); SetIndependence(M.surv2, 1)
        M.surveysent = true
        M.reconcca = GetTime() + 60.0
    end

    if not M.tur1sent and M.tur1 < GetTime() and IsAlive(M.svrec) then
        M.turret1 = BuildObject("svturr", ENEMY_TEAM, SpawnNear(M.svrec, 5, 25))
        Goto(M.turret1, "turret1")
        M.tur1sent = true
    end
    if not M.tur2sent and M.tur2 < GetTime() and IsAlive(M.svrec) then
        M.turret2 = BuildObject("svturr", ENEMY_TEAM, SpawnNear(M.svrec, 5, 25))
        Goto(M.turret2, "turret2")
        M.tur2sent = true
    end
    if not M.tur3sent and M.tur3 < GetTime() and IsAlive(M.svrec) then
        M.turret3 = BuildObject("svturr", ENEMY_TEAM, SpawnNear(M.svrec, 5, 25))
        Goto(M.turret3, "turret3")
        M.tur3sent = true
    end
    if not M.tur4sent and M.tur4 < GetTime() and IsAlive(M.svrec) then
        M.turret4 = BuildObject("svturr", ENEMY_TEAM, SpawnNear(M.svrec, 5, 25))
        Goto(M.turret4, "turret4")
        M.tur4sent = true
    end

    if M.reconcca < GetTime() and not M.reconsent and M.surveysent then
        M.aud4 = subtit.Play("misn0406.wav")
        M.reliccam = BuildObject("apcamr", 1, SpawnNear(GetRelicCamSpawn(), 0, 10))
        M.reconsent = true
        M.obset = true
        M.notfound = GetTime() + 90.0
    end

    if M.obset and AudioDone(M.aud4) and IsAlive(M.reliccam) then
        SetObjectiveName(M.reliccam, "Investigate CCA")
        SetObjectiveOn(M.reliccam)
        M.newobjective = true
        M.obset = false
    end

    local relicCarrier = GetFriendlyRelicCarrier()
    if relicCarrier and not M.halfway then
        subtit.Play("misn0419.wav")
        M.halfway = true
        if M.relic and IsAlive(M.relic) then
            SetObjectiveOff(M.relic)
        end
        M.relicCarrier = relicCarrier
        SetObjectiveOn(relicCarrier)
        M.tugobjective = true
        if M.tuge1 and IsAlive(M.tuge1) then Attack(M.tuge1, relicCarrier) end
        if M.tuge2 and IsAlive(M.tuge2) then Attack(M.tuge2, relicCarrier) end
    end

    if M.tugobjective and not M.relicsecure and (not (M.relicCarrier and IsAlive(M.relicCarrier))) then
        if M.relic and IsAlive(M.relic) then
            SetObjectiveOn(M.relic)
        end
        if M.relicCarrier then
            SetObjectiveOff(M.relicCarrier)
        end
        M.tugobjective = false
    end

    if M.reconsent and IsAlive(M.relic) and IsAlive(M.avrec) and GetDistance(M.relic, M.avrec) < 100.0 and not M.relicsecure then
        M.aud23 = subtit.Play("misn0420.wav")
        M.relicsecure = true
        M.newobjective = true
    end

    if M.ccatug < GetTime() and not M.ccatugsent and IsAlive(M.svrec) and IsAlive(M.relic) and not M.relicsecure then
        M.svtug = BuildObject("svhaul", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        M.tuge1 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        M.tuge2 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        Pickup(M.svtug, M.relic)
        Follow(M.tuge1, M.svtug)
        Follow(M.tuge2, M.svtug)
        M.ccatugsent = true
        M.ccatugretry = false
    end

    if M.ccatugsent and not M.ccahasrelic and IsAlive(M.svtug) then
        local playerHasRelic = relicCarrier ~= nil
        if HasCargo(M.svtug) and not playerHasRelic then
            M.ccahasrelic = true
            Goto(M.svtug, "dropoff")
            subtit.Play("misn0427.wav")
            SetObjectiveOn(M.svtug)
            SetObjectiveName(M.svtug, "CCA Tug")
        end
    end

    if M.ccatugsent and not M.ccahasrelic and not M.relicsecure and IsAlive(M.svrec) and IsAlive(M.relic) then
        if not (M.svtug and IsAlive(M.svtug)) and not M.ccatugretry then
            M.ccatug = GetTime() + GetTugRetryDelay()
            M.ccatugsent = false
            M.ccatugretry = true
        end
    end

    if M.ccahasrelic and IsAlive(M.svtug) and GetDistance(M.svtug, M.svrec) < 60.0 and not M.missionfail2 then
        M.aud10 = subtit.Play("misn0431.wav")
        M.aud11 = subtit.Queue("misn0432.wav")
        M.aud12 = subtit.Queue("misn0433.wav")
        M.aud13 = subtit.Queue("misn0434.wav")
        M.missionfail2 = true
        M.coopTheftUntil = GetTime() + 120.0
        CameraReady()
    end

    if M.missionfail2 and not M.done then
        CameraPath("ccareliccam", 3000, 1000, M.svtug)
        if (AudioDone(M.aud10) and AudioDone(M.aud11) and AudioDone(M.aud12) and AudioDone(M.aud13)) or CameraCancelled()
            or (CRCoop.IsNetworkGame() and GetTime() > M.coopTheftUntil) then
            CameraFinish()
            StopAudio(M.aud10)
            StopAudio(M.aud11)
            StopAudio(M.aud12)
            StopAudio(M.aud13)
            FailMission(GetTime(), "misn04l1.des")
            M.done = true
        end
    end

    if not M.discoverrelic and M.reconsent and M.notfound < GetTime() and not M.ccahasrelic and M.warn < 4 then
        subtit.Play("misn0429.wav")
        M.notfound = GetTime() + 85.0
        M.warn = M.warn + 1
    end

    if M.warn == 4 and M.notfound < GetTime() and not M.missionfail then
        -- CR restored VO: misn0436.wav (Collins' "investigate the CCA activity" rebuke before the failure line)
        subtit.Play("misn0436.wav")
        M.aud14 = subtit.Queue("misn0694.wav")
        M.missionfail = true
    end
    if M.missionfail and M.warn == 4 and AudioDone(M.aud14) then
        FailMission(GetTime(), "misn04l4.des")
        M.warn = 0
    end

    if not M.discoverrelic and M.investigate < GetTime() and IsAlive(M.relic) then
        M.investigator = 0
        CRCoop.ForEachHumanTeam(function(team)
            M.investigator = M.investigator + CountUnitsNearObject(M.relic, 400.0, team, nil)
        end)
        if M.reliccam and IsAlive(M.reliccam) then
            M.investigator = M.investigator - 1
        end
    end

    if not M.discoverrelic and M.investigator >= 1 then
        local humanNearRelic = IsAlive(M.relic) and CRCoop.AnyPlayerSatisfies(function(h)
            return IsAlive(h) and GetDistance(h, M.relic) < 400.0
        end)
        if humanNearRelic then
            M.aud2 = subtit.Play("misn0408.wav")
        else
            -- CR restored VO: misn0407.wav (a wingman, not a player, found the relic)
            M.aud2 = subtit.Play("misn0407.wav")
        end
        M.aud3 = subtit.Queue("misn0409.wav")
        M.relicseen = true
        M.newobjective = true
        M.ccatug = GetTime() + GetTugDelay()
        M.discoverrelic = true
        if M.reliccam and IsAlive(M.reliccam) then
            SetObjectiveOff(M.reliccam)
        end
        if M.relic and IsAlive(M.relic) then
            SetObjectiveOn(M.relic)
        end
        CameraReady()
        M.cintime1 = GetTime() + 23.0
    end

    if M.discoverrelic and not M.cin1done then
        if (AudioDone(M.aud2) and AudioDone(M.aud3)) or CameraCancelled()
            or (CRCoop.IsNetworkGame() and GetTime() > M.cintime1) then
            CameraFinish()
            StopAudio(M.aud2)
            StopAudio(M.aud3)
            M.cin1done = true
        end
    end

    if M.discoverrelic and not M.cin1done and M.cintime1 > GetTime() and IsAlive(M.relic) then
        CameraPath(GetRelicCinemaPath(), 500, 400, M.relic)
    end

    if M.newobjective then
        ClearObjectives()
        AddObjective("misn0401.otf", M.basesecure and "green" or "white")

        if M.relicseen then
            AddObjective("misn0403.otf", M.relicsecure and "green" or "white")
        end

        if M.reconsent then
            AddObjective("misn0405.otf", M.discoverrelic and "green" or "white")
        end

        M.newobjective = false
    end

    -- Wave 1
    if M.wavenumber == 1 and M.wave1 < GetTime() then
        M.w1u1 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("wave1", 5, 40))
        M.w1u2 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("wave1", 5, 40))
        Attack(M.w1u1, M.avrec, 1); SetIndependence(M.w1u1, 1)
        Attack(M.w1u2, M.avrec, 1); SetIndependence(M.w1u2, 1)
        if M.difficulty >= 3 then
            M.w1u3 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("wave1", 5, 40))
            Attack(M.w1u3, M.avrec, 1); SetIndependence(M.w1u3, 1)
        end
        if M.difficulty >= 4 then
            M.w1u4 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("wave1", 5, 40))
            Attack(M.w1u4, M.avrec, 1); SetIndependence(M.w1u4, 1)
        end
        M.wavenumber = 2
        M.wave1arrive = false
    end
    if M.wavenumber == 2 and not M.wave1arrive and IsAlive(M.avrec) then
        if (M.w1u1 and IsAlive(M.w1u1) and GetDistance(M.avrec, M.w1u1) < 300) or
            (M.w1u2 and IsAlive(M.w1u2) and GetDistance(M.avrec, M.w1u2) < 300) or
            (M.w1u3 and IsAlive(M.w1u3) and GetDistance(M.avrec, M.w1u3) < 300) or
            (M.w1u4 and IsAlive(M.w1u4) and GetDistance(M.avrec, M.w1u4) < 300) then
            subtit.Play("misn0402.wav")
            M.wave1arrive = true
            M.wave1dead = true
        end
    end
    if M.wavenumber == 2 and not M.build2 and
        not (M.w1u1 and IsAlive(M.w1u1)) and
        not (M.w1u2 and IsAlive(M.w1u2)) and
        not (M.w1u3 and IsAlive(M.w1u3)) and
        not (M.w1u4 and IsAlive(M.w1u4)) then
        M.wave2 = GetTime() + DiffUtils.ScaleTimer(60.0)
        M.build2 = true
        M.wave1dead = true
    end

    -- Wave 2
    if M.wave2 < GetTime() and IsAlive(M.svrec) and not M.secondwave then
        M.w2u1 = BuildObject("svtank", ENEMY_TEAM, SpawnNear("spawn2new", 5, 40))
        M.w2u2 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("spawn2new", 5, 40))
        Goto(M.w2u1, M.avrec, 1); SetIndependence(M.w2u1, 1)
        Goto(M.w2u2, M.avrec, 1); SetIndependence(M.w2u2, 1)
        if M.difficulty >= 3 then -- Hard+: extra fighter
            M.w2u3 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("spawn2new", 5, 40))
            Goto(M.w2u3, M.avrec, 1); SetIndependence(M.w2u3, 1)
        end
        M.wavenumber = 3
        M.wave2arrive = false
        M.wave2 = 99999.0
        M.secondwave = true
    end
    if M.wavenumber == 3 and not M.wave2arrive and IsAlive(M.avrec) then
        if (M.w2u1 and IsAlive(M.w2u1) and GetDistance(M.avrec, M.w2u1) < 300) or
            (M.w2u2 and IsAlive(M.w2u2) and GetDistance(M.avrec, M.w2u2) < 300) or
            (M.w2u3 and IsAlive(M.w2u3) and GetDistance(M.avrec, M.w2u3) < 300) then
            subtit.Play("misn0404.wav")
            M.wave2arrive = true
        end
    end
    if M.wavenumber == 3 and not M.build3 then
        if (not (M.w2u1 and IsAlive(M.w2u1))) and
            (not (M.w2u2 and IsAlive(M.w2u2))) and
            (not (M.w2u3 and IsAlive(M.w2u3))) then
            M.wave3 = GetTime() + DiffUtils.ScaleTimer(74.0)
            M.build3 = true
            M.wave2dead = true
        end
    end

    -- Wave 3
    if M.wave3 < GetTime() and IsAlive(M.svrec) and not M.thirdwave then
        M.w3u1 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        M.w3u2 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        M.w3u3 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        Goto(M.w3u1, M.avrec, 1); SetIndependence(M.w3u1, 1)
        Goto(M.w3u2, M.avrec, 1); SetIndependence(M.w3u2, 1)
        Goto(M.w3u3, M.avrec, 1); SetIndependence(M.w3u3, 1)
        if M.difficulty >= 3 then -- Hard+: extra tank
            M.w3u4 = BuildObject("svtank", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
            Goto(M.w3u4, M.avrec, 1); SetIndependence(M.w3u4, 1)
        end
        M.wavenumber = 4
        M.wave3arrive = false
        M.wave3 = 99999.0
        M.thirdwave = true
    end
    if M.wavenumber == 4 and not M.wave3arrive and IsAlive(M.avrec) then
        if (M.w3u1 and IsAlive(M.w3u1) and GetDistance(M.avrec, M.w3u1) < 300) or
            (M.w3u2 and IsAlive(M.w3u2) and GetDistance(M.avrec, M.w3u2) < 300) or
            (M.w3u3 and IsAlive(M.w3u3) and GetDistance(M.avrec, M.w3u3) < 300) or
            (M.w3u4 and IsAlive(M.w3u4) and GetDistance(M.avrec, M.w3u4) < 300) then
            subtit.Play("misn0410.wav")
            M.wave3arrive = true
        end
    end
    if M.wavenumber == 4 and not M.build4 then
        if (not (M.w3u1 and IsAlive(M.w3u1))) and
            (not (M.w3u2 and IsAlive(M.w3u2))) and
            (not (M.w3u3 and IsAlive(M.w3u3))) and
            (not (M.w3u4 and IsAlive(M.w3u4))) then
            M.wave4 = GetTime() + DiffUtils.ScaleTimer(60.0)
            M.build4 = true
            M.wave3dead = true
        end
    end

    -- Wave 4
    if M.wave4 < GetTime() and IsAlive(M.svrec) and not M.fourthwave then
        M.w4u1 = BuildObject("svtank", ENEMY_TEAM, SpawnNear("spawnotherside", 5, 40))
        M.w4u2 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("spawnotherside", 5, 40))
        M.w4u3 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("spawnotherside", 5, 40))
        Goto(M.w4u1, M.avrec, 1); SetIndependence(M.w4u1, 1)
        Goto(M.w4u2, M.avrec, 1); SetIndependence(M.w4u2, 1)
        Goto(M.w4u3, M.avrec, 1); SetIndependence(M.w4u3, 1)
        if M.difficulty >= 3 then -- Hard+: extra tank
            M.w4u4 = BuildObject("svtank", ENEMY_TEAM, SpawnNear("spawnotherside", 5, 40))
            Goto(M.w4u4, M.avrec, 1); SetIndependence(M.w4u4, 1)
        end
        if M.difficulty >= 4 then -- Very Hard: extra fighter
            M.w4u5 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear("spawnotherside", 5, 40))
            Goto(M.w4u5, M.avrec, 1); SetIndependence(M.w4u5, 1)
        end
        M.wavenumber = 5
        M.wave4arrive = false
        M.wave4 = 99999.0
        M.fourthwave = true
    end
    if M.wavenumber == 5 and not M.wave4arrive and IsAlive(M.avrec) then
        if (M.w4u1 and IsAlive(M.w4u1) and GetDistance(M.avrec, M.w4u1) < 300) or
            (M.w4u2 and IsAlive(M.w4u2) and GetDistance(M.avrec, M.w4u2) < 300) or
            (M.w4u3 and IsAlive(M.w4u3) and GetDistance(M.avrec, M.w4u3) < 300) or
            (M.w4u4 and IsAlive(M.w4u4) and GetDistance(M.avrec, M.w4u4) < 300) or
            (M.w4u5 and IsAlive(M.w4u5) and GetDistance(M.avrec, M.w4u5) < 300) then
            subtit.Play("misn0412.wav")
            M.wave4arrive = true
        end
    end
    if M.wavenumber == 5 and not M.build5 then
        if (not (M.w4u1 and IsAlive(M.w4u1))) and
            (not (M.w4u2 and IsAlive(M.w4u2))) and
            (not (M.w4u3 and IsAlive(M.w4u3))) and
            (not (M.w4u4 and IsAlive(M.w4u4))) and
            (not (M.w4u5 and IsAlive(M.w4u5))) then
            M.wave5 = GetTime() + DiffUtils.ScaleTimer(30.0)
            M.build5 = true
            M.wave4dead = true
        end
    end

    -- Wave 5
    if M.wave5 < GetTime() and IsAlive(M.svrec) and not M.fifthwave then
        M.w5u1 = BuildObject("svtank", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        M.w5u2 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        M.w5u3 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        M.w5u4 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
        Goto(M.w5u1, M.avrec, 1); SetIndependence(M.w5u1, 1)
        Goto(M.w5u2, M.avrec, 1); SetIndependence(M.w5u2, 1)
        Goto(M.w5u3, M.avrec, 1); SetIndependence(M.w5u3, 1)
        Goto(M.w5u4, M.avrec, 1); SetIndependence(M.w5u4, 1)
        if M.difficulty >= 3 then -- Hard+: extra tank
            M.w5u5 = BuildObject("svtank", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
            Goto(M.w5u5, M.avrec, 1); SetIndependence(M.w5u5, 1)
        end
        if M.difficulty >= 4 then -- Very Hard: extra fighter
            M.w5u6 = BuildObject("svfigh", ENEMY_TEAM, SpawnNear(M.svrec, 5, 40))
            Goto(M.w5u6, M.avrec, 1); SetIndependence(M.w5u6, 1)
        end
        M.wavenumber = 6
        M.wave5arrive = false
        M.wave5 = 99999.0
        M.fifthwave = true
    end
    if M.wavenumber == 6 and not M.wave5arrive and IsAlive(M.avrec) then
        if (M.w5u1 and IsAlive(M.w5u1) and GetDistance(M.avrec, M.w5u1) < 300) or
            (M.w5u2 and IsAlive(M.w5u2) and GetDistance(M.avrec, M.w5u2) < 300) or
            (M.w5u3 and IsAlive(M.w5u3) and GetDistance(M.avrec, M.w5u3) < 300) or
            (M.w5u4 and IsAlive(M.w5u4) and GetDistance(M.avrec, M.w5u4) < 300) or
            (M.w5u5 and IsAlive(M.w5u5) and GetDistance(M.avrec, M.w5u5) < 300) or
            (M.w5u6 and IsAlive(M.w5u6) and GetDistance(M.avrec, M.w5u6) < 300) then
            subtit.Play("misn0414.wav")
            M.wave5arrive = true
        end
    end
    if M.wavenumber == 6 and not M.wave5dead then
        if (not (M.w5u1 and IsAlive(M.w5u1))) and
            (not (M.w5u2 and IsAlive(M.w5u2))) and
            (not (M.w5u3 and IsAlive(M.w5u3))) and
            (not (M.w5u4 and IsAlive(M.w5u4))) and
            (not (M.w5u5 and IsAlive(M.w5u5))) and
            (not (M.w5u6 and IsAlive(M.w5u6))) then
            M.wave5dead = true
        end
    end
    if not M.attackccabase and IsAlive(M.svrec) and CRCoop.AnyPlayerSatisfies(function(h) return IsAlive(h) and GetDistance(h, M.svrec) < 300.0 end) then
        subtit.Play("misn0423.wav")
        M.attackccabase = true
    end

    if M.wave1dead and
        not (M.w1u1 and IsAlive(M.w1u1)) and
        not (M.w1u2 and IsAlive(M.w1u2)) and
        not (M.w1u3 and IsAlive(M.w1u3)) and
        not (M.w1u4 and IsAlive(M.w1u4)) then
        subtit.Play("misn0403.wav")
        M.wave1dead = false
    end
    if M.wave2dead then
        subtit.Play("misn0405.wav")
        M.wave2dead = false
    end
    if M.wave3dead then
        subtit.Play("misn0411.wav")
        M.wave3dead = false
    end
    if M.wave4dead then
        subtit.Play("misn0413.wav")
        M.wave4dead = false
    end

    local allWavesDead = not (M.w1u1 and IsAlive(M.w1u1)) and
        not (M.w1u2 and IsAlive(M.w1u2)) and
        not (M.w1u3 and IsAlive(M.w1u3)) and
        not (M.w1u4 and IsAlive(M.w1u4)) and
        not (M.w2u1 and IsAlive(M.w2u1)) and
        not (M.w2u2 and IsAlive(M.w2u2)) and
        not (M.w2u3 and IsAlive(M.w2u3)) and
        not (M.w3u1 and IsAlive(M.w3u1)) and
        not (M.w3u2 and IsAlive(M.w3u2)) and
        not (M.w3u3 and IsAlive(M.w3u3)) and
        not (M.w3u4 and IsAlive(M.w3u4)) and
        not (M.w4u1 and IsAlive(M.w4u1)) and
        not (M.w4u2 and IsAlive(M.w4u2)) and
        not (M.w4u3 and IsAlive(M.w4u3)) and
        not (M.w4u4 and IsAlive(M.w4u4)) and
        not (M.w4u5 and IsAlive(M.w4u5)) and
        not (M.w5u1 and IsAlive(M.w5u1)) and
        not (M.w5u2 and IsAlive(M.w5u2)) and
        not (M.w5u3 and IsAlive(M.w5u3)) and
        not (M.w5u4 and IsAlive(M.w5u4)) and
        not (M.w5u5 and IsAlive(M.w5u5)) and
        not (M.w5u6 and IsAlive(M.w5u6))

    if not M.loopbreak and not M.possiblewin and not M.missionwon and not IsAlive(M.svrec) then
        subtit.Play("misn0417.wav")
        M.possiblewin = true
        M.chewedout = true
        if not allWavesDead then
            subtit.Play("misn0418.wav")
            M.loopbreak = true
        end
    end

    if not M.basesecure and not IsAlive(M.svrec) and allWavesDead then
        M.basesecure = true
        M.newobjective = true
    end

    -- PORT FIX: secure latches survive destruction and pending failure audio.
    -- Do not start a win on the same frame as recycler/relic loss, or override
    -- an already-triggered warning/theft failure. Healthy success follows the
    -- same secure gates, audio completion and the misn0426 end cinematic.
    if M.relicsecure and M.basesecure and not M.missionfail and not M.missionfail2
        and IsAlive(M.avrec) and IsAlive(M.relic) then
        M.missionwon = true
    end

    if M.missionwon and not M.endmission and AudioDone(M.aud20) and AudioDone(M.aud21) and AudioDone(M.aud22) and AudioDone(M.aud23) then
        if not M.cin_started then
            -- endcin spirals ~1.8 km around the mesa (the Face) centred at
            -- (3225, 101199), ground ~149 m. Look at a camera pod on its
            -- summit from 80 m above the path. Height/speed are cm and cm/s:
            -- the old 100/200 sat 1 m off the slope and barely moved.
            -- CR restored VO: misn0426.wav (53 s "we were not the first"
            -- retrospective) narrates the Face orbit. Stock plays misn0435 on
            -- the loading screen, so 0426 lives here. The orbit runs at 34 m/s
            -- so the whole path takes about as long as the line.
            local summit = GetTerrainHeightAndNormal(SetVector(3225, 0, 101199))
            M.endcamTarget = BuildObject("apcamr", 0, SetVector(3225, summit, 101199))
            CameraReady()
            M.cin_started = true
            M.endcinfinish = true
            M.aud26 = subtit.Play("misn0426.wav")
            M.startendcin = GetTime() + 56.0
        end

        -- Two deviations from the idiom every other cutscene in this campaign
        -- uses (misn02b:590, misn03:947, misn03:1287, and misn04's own relic
        -- and failure cinematics), both of which showed up in play:
        --
        --   CameraReady() was called a second time here, inside the condition,
        --   so it ran again on every frame of the cinematic while CameraFinish
        --   below ran once. That imbalance is what surfaced as the engine's
        --   "Fsm error: Camera Stack Underfow" on mission end.
        --
        --   CameraPath() was latched to fire once. It is what advances the
        --   path, so it has to run every frame the camera is up; every other
        --   site calls it from a latched branch rather than latching the call.
        if M.endcinfinish then
            CameraPath("endcin", 8000, 3400, M.endcamTarget or M.avrec)
        end

        if GetTime() > M.startendcin or (M.aud26 and AudioDone(M.aud26) and GetTime() > M.startendcin - 50.0)
            or CameraCancelled() then
            CameraFinish()
            StopAudio(M.aud26)
            M.aud26 = nil
            -- Host-built, so its removal replicates; no presentation event needed.
            if IsValid(M.endcamTarget) then native.RemoveObject(M.endcamTarget) end
            M.endmission = true
            -- CR restored VO: misn0424.wav (Collins' mission-complete line; result waits for it)
            M.aud24 = subtit.Play("misn0424.wav")
        end
    end

    if M.endmission and not M.endsucceeded and AudioDone(M.aud24) then
        M.endsucceeded = true
        SucceedMission(GetTime(), "misn04w1.des")
    end

    if not M.missionwon and not IsAlive(M.avrec) and not M.missionfail then
        subtit.Play("misn0421.wav")
        subtit.Queue("misn0422.wav")
        M.missionfail = true
        FailMission(GetTime() + 20.0, "misn04l3.des")
    end

    local finalWaveCleared = M.wavenumber == 6 and
        not (M.w5u1 and IsAlive(M.w5u1)) and
        not (M.w5u2 and IsAlive(M.w5u2)) and
        not (M.w5u3 and IsAlive(M.w5u3)) and
        not (M.w5u4 and IsAlive(M.w5u4)) and
        not (M.w5u5 and IsAlive(M.w5u5)) and
        not (M.w5u6 and IsAlive(M.w5u6))

    if not M.basesecure and not M.secureloopbreak and finalWaveCleared and IsAlive(M.svrec) then
        if not M.retreat then
            RetreatIfAlive(M.tuge1, "retreatpoint")
            RetreatIfAlive(M.tuge2, "retreatpoint28")
            RetreatIfAlive(M.pu1, "retreatpoint27")
            RetreatIfAlive(M.pu2, "retreatpoint26")
            RetreatIfAlive(M.pu3, "retreatpoint25")
            RetreatIfAlive(M.pu4, "retreatpoint24")
            RetreatIfAlive(M.pu5, "retreatpoint23")
            RetreatIfAlive(M.pu6, "retreatpoint22")
            RetreatIfAlive(M.pu7, "retreatpoint21")
            RetreatIfAlive(M.pu8, "retreatpoint20")
            RetreatIfAlive(M.cheat1, "retreatpoint19")
            RetreatIfAlive(M.cheat2, "retreatpoint18")
            RetreatIfAlive(M.cheat3, "retreatpoint17")
            RetreatIfAlive(M.cheat4, "retreatpoint16")
            RetreatIfAlive(M.cheat5, "retreatpoint15")
            RetreatIfAlive(M.cheat6, "retreatpoint14")
            RetreatIfAlive(M.cheat7, "retreatpoint13")
            RetreatIfAlive(M.cheat8, "retreatpoint12")
            RetreatIfAlive(M.cheat9, "retreatpoint11")
            RetreatIfAlive(M.cheat10, "retreatpoint10")
            RetreatIfAlive(M.surv1, "retreatpoint9")
            RetreatIfAlive(M.surv2, "retreatpoint8")
            RetreatIfAlive(M.surv3, "retreatpoint7")
            RetreatIfAlive(M.surv4, "retreatpoint6")
            RetreatIfAlive(M.turret1, "retreatpoint2")
            RetreatIfAlive(M.turret2, "retreatpoint3")
            RetreatIfAlive(M.turret3, "retreatpoint4")
            RetreatIfAlive(M.turret4, "retreatpoint5")
            M.retreat = true
        end

        M.aud21 = subtit.Play("misn0415.wav")
        M.aud22 = subtit.Queue("misn0416.wav")
        M.basesecure = true
        M.newobjective = true
        M.secureloopbreak = true
    end

    if not IsAlive(M.relic) and not M.missionfail then
        FailMission(GetTime() + 20.0, "misn04l2.des")
        -- CR restored VO: misn0428.wav (Collins on the relic being destroyed; 0431-0434 remain the CCA-theft lines)
        subtit.Play("misn0428.wav")
        M.missionfail = true
    end

    if not M.basesecure and not M.secureloopbreak and finalWaveCleared and not IsAlive(M.svrec) and M.chewedout then
        M.aud20 = subtit.Play("misn0425.wav")
        M.basesecure = true
        M.newobjective = true
        M.secureloopbreak = true
    end
end

function Save()
    -- The director's scalars ride along in the mission table. Ogre state does
    -- not survive a save, so nothing visual is stored: it is rebuilt from these
    -- when ApplyQOL brings the weather back up.
    if CRMarsWeather and CRMarsWeather.Save then
        M.weatherState = CRMarsWeather.Save()
    end
    M.playerPilotModeState = PlayerPilotMode.Save()
    return M, aiCore.Save(), M.playerPilotModeState
end

function Load(missionData, aiData, pilotModeData)
    DestroyOverlayDemo()
    M = missionData or M
    -- A load drops every camera: never pop one that is gone (a leader shot still running reopens).
    cameraFrame, localCameraActive, cameraSkipped = nil, false, false
    ConfigureDropIn()
    if DropIn then DropIn.OnLoad(M.dropin) end
    CRHoldOrder.Load()
    M.playerPilotModeState = pilotModeData or M.playerPilotModeState
    if aiData then
        aiCore.Load(aiData)
    end
    M.scriptedTeam2Handles = M.scriptedTeam2Handles or {}
    M.weatherSetPiece = M.weatherSetPiece or false
    -- M.weatherState is left in place: ApplyQOL consumes it on the next Update,
    -- once CRMarsWeather has been brought back up.
    M.loading_done = false
    M.overlayDemoReady = false
    M.overlayDemoVisible = false
    M.overlayDemoToggleLatch = false
    M.overlayDemoAutoHideAt = nil
    M.overlayDemoStatusNextAt = 0.0
    M.overlayDemoTextureMaterial = nil
    M.overlayDemoSuppressed = false
    M.overlayDemoResumeAfterSuppression = false
    M.overlayDemoResumeDuration = 0.0
    M.overlayPauseDebugSignature = ""
    M.overlayPauseDebugDumpLatch = false
    M.overlayBootTestDone = false
    M.overlayBootTestAt = GetTime() + 1.0
    M.featureTestAutoAt = FEATURE_TEST_AUTO_RUN and (GetTime() + 4.0) or nil
    M.featureTestCompleted = false
    M.featureTestRunLatch = false
    M.featureTestTriggerLatch = false
    M.featureTestCommandHandle = nil
    M.featureTestCommandInstalled = false
    M.featureTestCommandCallbackCount = 0
    M.featureTestMaterialRestore = nil
    M.featureTestMaterialRestoreAt = nil
    M.featureTestRadarRestore = nil
    M.featureTestRadarRestoreAt = nil
    M.featureTestEdgePathRestore = nil
    M.featureTestEdgePathRestoreAt = nil
    M.featureTestEnvironmentPreview = nil
    M.featureTestEnvironmentRestore = nil
    M.featureTestEnvironmentRestoreAt = nil
    M.featureTestAiRestore = nil
    M.featureTestAiRestoreAt = nil
    M.featureTestNotes = {}
    M.loadGracePeriod = GetTime() + 2.0
end

-- Original DLL comments and cut-content ledger. These are historical C++
-- fragments, kept inactive for reconstruction alongside the complete, verbatim
-- References/EarlyMissionSources/Misn04Mission.cpp. QOL behavior above is retained.
--[==[

Misn04Mission.cpp:24
// bools

Misn04Mission.cpp:47
// floats

Misn04Mission.cpp:55
// handles

Misn04Mission.cpp:72
// integers

Misn04Mission.cpp:92
/*
	Here's where you
	set the values
	at the start.  
	*/

Misn04Mission.cpp:275
/*
Here is where you 
put what happens 
every frame.  
	*/

Misn04Mission.cpp:281
// get this every frame in case the user changes vehicles

Misn04Mission.cpp:287
//

Misn04Mission.cpp:292
//

Misn04Mission.cpp:294
//change to 350.0f

Misn04Mission.cpp:304
//pu2 = GetHandle ("svfigh281_wingman");

Misn04Mission.cpp:306
//pu4 = GetHandle ("svfigh280_wingman");

Misn04Mission.cpp:307
//pu5 = GetHandle ("svfigh276_wingman");

Misn04Mission.cpp:309
//pu7 = GetHandle ("svfigh277_wingman");

Misn04Mission.cpp:316
//Patrol (pu2, "innerpatrol");

Misn04Mission.cpp:318
//Patrol (pu4, "innerpatrol");

Misn04Mission.cpp:319
//Patrol (pu5, "outerpatrol");

Misn04Mission.cpp:321
//Patrol (pu7, "scouting");

Misn04Mission.cpp:438
//cheat7 = BuildObject ("svfigh",2,relic);

Misn04Mission.cpp:439
//cheat8 = BuildObject ("svfigh",2,relic);

Misn04Mission.cpp:440
//cheat9 = BuildObject ("svfigh",2,relic);

Misn04Mission.cpp:441
//cheat10 = BuildObject ("svfigh",2,relic);

Misn04Mission.cpp:448
/*if 
		
		(discoverrelic == false)
	{	
		calipso = GetNearestVehicle (relic);
		GetTeamNum (calipso);
			if
				(
					(GetTeamNum (calipso) == 1) && 
					(GetDistance (relic, calipso) <= 500.0f) &&
					(calipso != player)
				)
					{
						AudioMessage ("misn0407.wav");
						discoverrelic = true;
						newobjective = true;
						reconsent = false;
						SetObjectiveOn (relic);
						SetObjectiveName (relic, "OBJECT");
					}
	}*/

Misn04Mission.cpp:477
//surv3 = BuildObject ("svfigh",2,relic);

Misn04Mission.cpp:478
//surv4 = BuildObject ("svfigh",2,relic);

Misn04Mission.cpp:511
//Goto(surv3, relic);

Misn04Mission.cpp:512
//Goto(surv4, relic);

Misn04Mission.cpp:514
//newobjective = true;

Misn04Mission.cpp:768
//change to 240.0f

Misn04Mission.cpp:796
/*if
		(
		(cintime1 < GetTime()) && (cin1done == false)
		)

	{
		CameraFinish();
		cin1done = true;
	}*/

Misn04Mission.cpp:876
/*if
			(
			(discoverrelic == true) && (relicseen == false)
			)
		{
			AddObjective ("misn0402.otf", WHITE);
		}
		if
			(relicseen == true)
		{
			AddObjective ("misn0402.otf", GREEN);
		}*/

Misn04Mission.cpp:943
//w2u3 = BuildObject ("svtank",2,"spawn2new");

Misn04Mission.cpp:946
//Goto(w2u3, avrec,1);

Misn04Mission.cpp:949
//SetIndependence (w2u3, 1);

Misn04Mission.cpp:966
//(!IsAlive (w2u3)) &&

Misn04Mission.cpp:983
//w3u4 = BuildObject ("svfigh",2,svrec);

Misn04Mission.cpp:987
//Goto(w3u4, avrec,1);

Misn04Mission.cpp:991
//SetIndependence (w3u4, 1);

Misn04Mission.cpp:1011
//(!IsAlive (w3u4)) &&

Misn04Mission.cpp:1028
//w4u4 = BuildObject ("svfigh",2,"spawnotherside");

Misn04Mission.cpp:1029
//w4u5 = BuildObject ("svtank",2,"spawnotherside");

Misn04Mission.cpp:1033
//Goto(w4u4, avrec,1);

Misn04Mission.cpp:1034
//Goto(w4u5, avrec,1);

Misn04Mission.cpp:1038
//SetIndependence (w4u4, 1);

Misn04Mission.cpp:1039
//SetIndependence (w4u5, 1);

Misn04Mission.cpp:1060
//(!IsAlive (w4u4)) &&

Misn04Mission.cpp:1061
//(!IsAlive (w4u5)) &&

Misn04Mission.cpp:1080
//w5u5 = BuildObject ("svtank",2,svrec);

Misn04Mission.cpp:1081
//w5u6 = BuildObject ("svfigh",2,svrec);

Misn04Mission.cpp:1086
//Goto(w5u5, avrec,1);

Misn04Mission.cpp:1087
//Goto(w5u6, avrec,1);

Misn04Mission.cpp:1092
//SetIndependence (w5u5, 1);

Misn04Mission.cpp:1093
//SetIndependence (w5u6, 1);

Misn04Mission.cpp:1133
//			|| (GetDistance (avrec, w2u3) < 300.0f)

Misn04Mission.cpp:1153
//			|| (GetDistance (avrec, w3u4)< 300.0f)

Misn04Mission.cpp:1172
//||

Misn04Mission.cpp:1173
//(GetDistance (avrec, w4u4)< 300.0f) 

Misn04Mission.cpp:1174
//			|| (GetDistance (avrec, w4u5)< 300.0f)

Misn04Mission.cpp:1194
//||

Misn04Mission.cpp:1195
//(GetDistance (avrec, w5u5)< 300.0f) ||

Misn04Mission.cpp:1196
//(GetDistance (avrec, w5u6)< 300.0f)

Misn04Mission.cpp:1266
//		(IsAlive (w2u3)) ||

Misn04Mission.cpp:1270
//		(IsAlive (w3u4)) ||

Misn04Mission.cpp:1274
//(IsAlive (w4u4)) ||

Misn04Mission.cpp:1275
//		(IsAlive (w4u5)) ||

Misn04Mission.cpp:1279
//||

Misn04Mission.cpp:1280
//(IsAlive (w5u5)) ||

Misn04Mission.cpp:1281
//(IsAlive (w5u6))

Misn04Mission.cpp:1286
//	possiblewin = false;

Misn04Mission.cpp:1298
//		(!IsAlive (w2u3)) &&

Misn04Mission.cpp:1302
//		(!IsAlive (w3u4)) &&

Misn04Mission.cpp:1306
//(!IsAlive (w4u4)) &&

Misn04Mission.cpp:1307
//		(!IsAlive (w4u5)) &&

Misn04Mission.cpp:1311
//&&

Misn04Mission.cpp:1312
//(!IsAlive (w5u5)) &&

Misn04Mission.cpp:1313
//(!IsAlive (w5u6))

Misn04Mission.cpp:1338
/*(doneaud20 == true) && 
			(doneaud21 == true) &&
			(doneaud22 == true) &&
			(doneaud23 == true)*/

Misn04Mission.cpp:1352
/*if
		(
		(doneaud20 == false) && (IsAudioMessageDone(aud20))
		)
	{
		doneaud20 = true;
	}

	if
		(
		(doneaud21 == false) && (IsAudioMessageDone(aud21))
		)
	{
		doneaud21 = true;
	}

	if
		(
		(doneaud22 == false) && (IsAudioMessageDone(aud22))
		)
	{
		doneaud22 = true;
	}

	if
		(
		(doneaud23 == false) && (IsAudioMessageDone(aud23))
		)
	{
		doneaud23 = true;
	}*/

Misn04Mission.cpp:1405
//&& (!IsAlive (w5u5))

Misn04Mission.cpp:1406
//&& (!IsAlive (w5u6))

Misn04Mission.cpp:1557
/*safety = GetNearestEnemy(player);
		if
			(GetDistance(safety, player) > 400.0f)
		{*/

Misn04Mission.cpp:1566
//}

Misn04Mission.cpp:1600
//&& (!IsAlive (w5u5))

Misn04Mission.cpp:1601
//&& (!IsAlive (w5u6))
]==]
