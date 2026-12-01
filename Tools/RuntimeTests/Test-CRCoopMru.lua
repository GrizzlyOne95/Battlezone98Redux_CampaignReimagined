-- Lua 5.1: CRCoopMru opt-in, deploy relay, snapshot and bounded retry,
-- against a fake EXU.
local toolsDir = (arg and arg[0] or ""):match([=[^(.*)[/\][^/\]*$]=]) or "."
package.path = toolsDir .. "/../../Scripts/?.lua;" .. package.path
local Mru = require("CRCoopMru")
local checks = 0
local function check(value, label) assert(value, label); checks = checks + 1 end

local now, network, x, sent = 0, true, nil, {}
local service = Mru.Create({ exu = function() return x end, network = function() return network end,
    time = function() return now end, send = function(...) sent[#sent + 1] = { ... } end })

local function FakeExu()
    local f = { accept = true, optIns = 0, queue = {}, own = {}, results = {}, applied = {} }
    f.SetMruNetworkEnabled = function(on) f.optIns = f.optIns + 1; return f.accept and on end
    f.PollMruDeployChange = function()
        local e = table.remove(f.queue, 1)
        if e then return e[1], e[2] end
        return nil
    end
    f.SetMruDeployed = function(h, d)
        f.applied[#f.applied + 1] = { h, d }
        local r = f.results[h]
        if type(r) == "table" then return table.remove(r, 1) or 1 end
        return r or 1
    end
    f.GetMruDeployStates = function() return f.own end
    return f
end

-- Single player: nothing happens.
network = false; x = FakeExu(); service.Update()
check(x.optIns == 0 and not service.IsOptedIn(), "no opt-in outside a network game")
network = true

-- No EXU: no error, bounded attempts.
x = nil
for i = 1, 10 do now = i; service.Update() end
check(not service.IsOptedIn() and #sent == 0, "missing EXU is harmless")
-- A change queued before the opt-in is sent once opted in.
service.Reset(); x = FakeExu(); x.queue = { { "early", true } }
now = now + 1; service.Update()
check(#sent == 1 and sent[1][3] == "early", "change queued before the opt-in is sent")
sent = {}

-- Refused opt-in stops after OPT_IN_ATTEMPTS.
service.Reset(); x = FakeExu(); x.accept = false
for _ = 1, 20 do now = now + 1; service.Update() end
check(x.optIns > Mru.OPT_IN_ATTEMPTS and x.optIns < 20, "refused opt-in retried quickly, then slowly")
x.accept = true
for _ = 1, 6 do now = now + 1; service.Update() end
check(service.IsOptedIn(), "opt-in recovers once OpenShim accepts")

-- A relayed state before the opt-in is kept and applied once opted in.
service.Reset(); x = FakeExu()
local hostMru, guestMru = { "hostMru" }, { "guestMru" }
check(service.Receive(1, "M", hostMru, true) == true, "M message consumed")
check(#x.applied == 0, "not applied before the opt-in")
x.own = { { handle = guestMru, deployed = false } }
now = now + 1; service.Update()
check(service.IsOptedIn() and x.optIns == 1, "opted in")
check(#x.applied == 1 and x.applied[1][1] == hostMru and x.applied[1][2] == true, "early state applied")
check(#sent == 1 and sent[1][1] == 0 and sent[1][2] == "M" and sent[1][3] == guestMru and sent[1][4] == false,
    "snapshot of own MRUs sent on opt-in")

-- Owner changes are sent as they happen.
sent = {}; x.queue = { { guestMru, true } }
now = now + 0.1; service.Update()
check(#sent == 1 and sent[1][3] == guestMru and sent[1][4] == true, "deploy change relayed")

-- Periodic snapshot, and an immediate one after a join.
sent = {}; now = now + 0.1; service.Update()
check(#sent == 0, "no snapshot before the interval")
service.PlayerJoined(); service.Update()
check(#sent == 1, "snapshot after a player joins")
sent = {}; now = now + Mru.SNAPSHOT_INTERVAL; service.Update()
check(#sent == 1, "periodic snapshot")

-- Unresolved handle: bounded retries.
x.applied = {}; local late = { "late" }; x.results[late] = -1
service.Receive(1, "M", late, true)
for _ = 1, 40 do now = now + Mru.RETRY_INTERVAL; service.Update() end
check(#x.applied == Mru.RETRY_LIMIT + 1, "unresolved handle retried a bounded number of times")

-- A retry that resolves stops retrying; refused (-2) is not retried.
x.applied = {}; local soon = { "soon" }; x.results[soon] = { -1, 1 }
service.Receive(1, "M", soon, false)
for _ = 1, 5 do now = now + Mru.RETRY_INTERVAL; service.Update() end
check(#x.applied == 2 and x.applied[2][2] == false, "retry resolves")
x.applied = {}; local refused = { "refused" }; x.results[refused] = -2
service.Receive(1, "M", refused, true)
for _ = 1, 5 do now = now + Mru.RETRY_INTERVAL; service.Update() end
check(#x.applied == 1, "refused not retried")

-- Other messages are not consumed; a reset clears the opt-in.
check(service.Receive(1, "H", {}) == false, "other kinds pass through")
service.Reset()
check(not service.IsOptedIn(), "reset clears the opt-in")

print(("Test-CRCoopMru: %d checks passed"):format(checks))
