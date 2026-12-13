-- Co-op comms: pings, help calls, team status, rescue dispatch, recall and
-- unit hand-off. Every world change runs on the machine that owns the object:
-- a guest moves only its own craft; a rescue is the host's native CMD_RESCUE
-- order (RescueTask drives to the pilot and its AI pilot bails out within
-- 30 m, so the guest boards through the stock hop-in handoff); a hand-off
-- rebuilds the unit on the receiver before the giver removes its original.
-- SetLocal is never used.
local M = {}
local unpackArgs = unpack or table.unpack
local VERSION, CHANNEL = 2, "J"
local PING, REQUEST, CANCEL, RESPONSE, RECEIPT = 1, 2, 3, 4, 5
local STATUS, DISPATCH, RECALL, GIVE, TAKEN, TARGET = 6, 7, 8, 9, 10, 11
-- ORDER: a guest orders one of the host's units (run by the unit's owner).
-- HOSTINFO: the host's policy flags, scrap and pilots, periodic like STATUS.
-- Older peers drop both ops (op > their last), so VERSION stays 2.
local ORDER, HOSTINFO = 12, 13
local LAST_OP = HOSTINFO
M.RESCUE, M.SUPPLY = 1, 2
M.FOLLOW, M.RETURN, M.PICKUP, M.SPECIAL = 1, 2, 3, 4
M.ALLOW_ORDERS, M.ALLOW_PRODUCTION = 1, 2
M.ORDER_COOLDOWN = 3
-- Service pods an armory fires at a guest (stock ODFs).
local POD_REPAIR, POD_AMMO = "aprepa", "apammo"
-- Unit-specific F7 order by class label. Production (armory) is separate.
local SPECIAL = {
    scavenger = { command = "SCAVENGE", verb = "scavenge" },
    wingman = { command = "HUNT", verb = "hunt" },
    walker = { command = "HUNT", verb = "hunt" },
    turrettank = { command = "DROPOFF", verb = "deploy" },
    minelayer = { command = "LAY_MINES", verb = "lay mines" },
    apc = { command = "ATTACK", verb = "attack the nearest enemy", nearest = true },
    howitzer = { command = "ATTACK", verb = "attack the nearest enemy", nearest = true },
}
local NEAREST_RANGE = 300
-- Alerts for what teammates did (BZP's mnu_notify/UnitCmds, CR names).
M.SOUND_NOTIFY, M.SOUND_UNIT = "crnotify.wav", "crunitrx.wav"
M.HELP_COOLDOWN, M.NO_ANSWER_AFTER, M.SUPPLY_TIMEOUT = 20, 15, 45
local STATUS_PERIOD, MARKER_PERIOD = 2, 1
local ARRIVE_RANGE, GIVE_TIMEOUT = 35, 8
-- Production units never change hands.
local PRODUCTION = { recycler = true, factory = true, armory = true, constructionrig = true }
local function finite(n)
    return type(n) == "number" and n == n and math.abs(n) < 10000000
end
local function integer(n)
    return finite(n) and n >= 1 and n <= 2147483647 and n == math.floor(n)
end
local function clean(s)
    return tostring(s or "Player"):gsub("[%c]", " "):sub(1, 32)
end
local function percent(f)
    if not finite(f) then return 0 end
    return math.max(0, math.min(100, math.floor(f * 100 + 0.5)))
end
-- hp and ammo (0-100 each) share one wire number: hp * 1000 + ammo.
local function encode(hp, ammo) return hp * 1000 + ammo end
local function decode(v) return math.floor(v / 1000), v % 1000 end
M.Encode, M.Decode = encode, decode

function M.Create(d)
    local service = {}
    local pings, requests, seen, outbox = {}, {}, {}, {}
    local statuses, dispatches, gives, taken, marked = {}, {}, {}, {}, {}
    -- Shared targets (#18): player id -> { handle, ours } for the marker
    -- this machine switched on for that player's current target.
    local targetMarks = {}
    local polledTarget, pendingTarget, sentTarget = nil, nil, nil
    local targetSentInit, nextTargetSend = false, 0
    local seq, nextPing, nextRequest, revision = 0, 0, 0, 0
    local nextStatus, nextMarkers, lastStatus = 0, 0, nil
    local delivery = {}
    local function deliveryFor(id)
        if not delivery[id] then delivery[id] = { retries = 0, expired = 0, acknowledged = 0 } end
        return delivery[id]
    end
    -- Status markers are opt-in (PDA MARKERS row): they add SetObjectiveName/On
    -- calls on teammates' craft, which missions and their tests treat as their own.
    local enabled, markers = false, false
    -- Guests can keep just the host's craft marked (PDA HOST MARKER row).
    local hostMarker = false
    -- Host policy (host PDA rows), off by default: guests ordering the host's
    -- units (F4-F7), and guests using the host's production (shared scrap and
    -- pilots, selecting the host's producers, armory service pods).
    local allowOrders, allowProduction = false, false
    -- Guests: the host's last HOSTINFO { seq, flags, scrap, maxScrap, pilots, maxPilots }.
    local hostInfo = nil
    local nextHostInfo, nextOrder = 0, 0
    -- Host: when each guest's last order ran (rate limit on the owner's side).
    local orderRanAt = {}
    -- Always-on team status strip (PDA TEAM STRIP row); on by default, display only.
    local teamStrip = true
    -- Hull/ammo bars over teammates (PDA PARTNER BARS row); on by default, display only.
    local partnerBars = true
    local function now() return d.time() end
    local function changed() revision = revision + 1 end
    local function valid(h)
        if h == nil or h == false then return false end
        local ok, result = pcall(d.valid, h)
        return ok and result == true
    end
    local function call(name, ...)
        if type(d[name]) ~= "function" then return nil end
        local ok, a = pcall(d[name], ...)
        if ok then return a end
    end
    local function player(id)
        local p = d.players()[id]
        return p and d.humanTeam(p.team) and not p.lateJoin and p or nil
    end
    local function say(text) if d.message then d.message("[CO-OP] " .. text) end end
    local function notify(text) say(text); changed() end
    local function alert(name) if d.sound then pcall(d.sound, name) end end
    -- Big on-screen notice (CRCoopBanner), for events not to miss.
    local function notice(title, sub, kind) if d.notice then pcall(d.notice, title, sub, kind) end end
    local function position(h)
        if valid(h) then return d.position(h) end
    end
    local function coordinates(v)
        return v and finite(v.x) and finite(v.y) and finite(v.z)
    end
    local function onFoot(id)
        local p = player(id)
        return p ~= nil and valid(p.handle) and d.person(p.handle) == true
    end
    local function critical(id)
        local st = statuses[id]
        return st ~= nil and not onFoot(id) and (st.hp <= 25 or st.ammo <= 10)
    end
    local function packet(op, subject, subjectRevision, h, pos, value)
        seq = seq + 1
        return { VERSION, op, seq, d.localHandle(), subject or 0, subjectRevision or 0,
            h or false, pos and pos.x or 0, pos and pos.y or 0, pos and pos.z or 0, value or 0 }
    end
    local function send(to, p)
        -- false is an on-wire placeholder for an absent handle, never a table.
        d.send(to, CHANNEL, unpackArgs(p, 1, 11))
    end
    -- Guests ordered by id, host excluded: a recall spreads them on a ring.
    local function guestOrdinal(id)
        local ids, players = {}, d.players()
        for other, p in pairs(players) do
            if player(other) and p.team ~= d.leaderTeam() then ids[#ids + 1] = other end
        end
        table.sort(ids)
        for i, other in ipairs(ids) do if other == id then return i end end
        return 1
    end
    -- A unit can change hands only from the machine that owns it.
    function service.CanGive(h)
        local me = player(d.localId())
        if not me or not valid(h) or h == d.localHandle() then return false end
        if call("isLocal", h) ~= true or call("team", h) ~= me.team then return false end
        if call("isCraft", h) ~= true or d.person(h) then return false end
        return not PRODUCTION[tostring(call("classLabel", h) or "")]
    end
    local function takeUnit(from, h, value)
        if taken[h] then return end
        local me = player(d.localId())
        local odf, xf, label = call("odf", h), call("transform", h), call("classLabel", h)
        if not me or not valid(h) or not odf or not xf or PRODUCTION[tostring(label or "")] then
            say("Could not take that unit.")
            return
        end
        -- Preferred: adopt the real unit (exu.AdoptObject: SetLocal plus a
        -- fresh AI here, the engine's own boarding handoff). The giver's
        -- engine drops its AI on our claim, so it removes nothing (TAKEN 1).
        if call("adopt", h, me.team) == true then
            taken[h] = true
            service.Publish(packet(TAKEN, from, nil, h, nil, 1))
            return
        end
        -- Fallback for older EXU: rebuild it here; the giver removes the original.
        local copy = call("spawn", odf, me.team, xf)
        if not valid(copy) then say("Could not take that unit."); return end
        taken[h] = true
        local hp, ammo = decode(value)
        call("setHealth", copy, hp / 100)
        call("setAmmo", copy, ammo / 100)
        service.Publish(packet(TAKEN, from, nil, h, nil, 0))
    end
    local function reach(a, b)
        if not coordinates(a) or not coordinates(b) then return math.huge end
        local dx, dz = a.x - b.x, a.z - b.z
        return math.sqrt(dx * dx + dz * dz)
    end
    local function isPlayerHandle(h)
        for _, p in pairs(d.players()) do if p.handle == h then return true end end
        return false
    end
    -- The host's policy: its own toggles on the host, its last HOSTINFO here.
    local function hostFlags()
        if d.authority and d.authority() then
            return (allowOrders and M.ALLOW_ORDERS or 0) + (allowProduction and M.ALLOW_PRODUCTION or 0)
        end
        return hostInfo and hostInfo.flags or 0
    end
    local function allows(flag) return math.floor(hostFlags() / flag) % 2 == 1 end
    -- Order hints renamed on this machine: handle -> { original, text }.
    local hinted, hintCheckAt = {}, 0
    local function firstLine(s) return (tostring(s or ""):match("^[^\n]*")) end
    local function unitName(h)
        local hint = hinted[h]
        local text = hint and hint.original or call("objectiveName", h)
        text = firstLine(text)
        return text ~= "" and clean(text) or "unit"
    end
    -- What a guest's order does to a host unit, or nil and why not. Run by
    -- the guest (to explain) and again by the owner (authoritative).
    local function orderPlan(h, kind, from)
        local label = tostring(call("classLabel", h) or "")
        if label == "armory" then
            if kind ~= M.SPECIAL then return nil, "Production units only take orders from the host." end
            if not allows(M.ALLOW_PRODUCTION) then return nil, "The host has guest production off." end
            return { pod = true, verb = "send you a service pod", hostVerb = "send them a service pod" }
        end
        if PRODUCTION[label] then return nil, "Production units only take orders from the host." end
        if call("isCraft", h) ~= true then return nil end
        if not allows(M.ALLOW_ORDERS) then return nil, "The host has guest orders off." end
        if kind == M.FOLLOW then
            return { command = "FOLLOW", verb = "follow you", hostVerb = "follow them" }
        elseif kind == M.RETURN then
            return { command = label == "wingman" and "FORMATION" or "FOLLOW", toHost = true,
                verb = "return to the host", hostVerb = "return to you" }
        elseif kind == M.PICKUP then
            if not onFoot(from) then return nil, "Pick-up works only on foot." end
            return { pickup = true, verb = "pick you up", hostVerb = "pick them up" }
        elseif kind == M.SPECIAL then
            local s = SPECIAL[label]
            if not s then return nil, "That unit has no special order (F7)." end
            return { command = s.command, nearest = s.nearest, verb = s.verb, hostVerb = s.verb }
        end
    end
    -- The host's unit a guest can order: on the leader team, not a player.
    local function orderable(h)
        return valid(h) and call("team", h) == d.leaderTeam() and not isPlayerHandle(h)
    end
    -- Host: carry out a guest's order on one of its own units.
    local function runOrder(from, h, kind)
        local who = player(from)
        if not who or not valid(who.handle) then return end
        -- The guest's cooldown is advisory; the owner enforces it too, so a
        -- flood of orders cannot spam commands, chat or armory pods.
        if orderRanAt[from] and now() < orderRanAt[from] + M.ORDER_COOLDOWN - 0.5 then return end
        if call("isLocal", h) ~= true or call("team", h) ~= d.leaderTeam() or isPlayerHandle(h) then return end
        local plan = orderPlan(h, kind, from)
        if not plan then return end
        local name = unitName(h)
        orderRanAt[from] = now()
        if plan.pod then
            local st = statuses[from]
            local pod = st and st.ammo < st.hp and POD_AMMO or POD_REPAIR
            call("command", h, "BUILD", who.handle, position(who.handle), pod)
        elseif plan.pickup then
            if service.Dispatch(h, from) ~= true then return end
        elseif plan.nearest then
            local enemy = call("nearestEnemy", h)
            if not valid(enemy) or reach(position(h), position(enemy)) > NEAREST_RANGE then
                notify(clean(who.name) .. " ordered your " .. name .. " to attack, but no enemy is near it.")
                return
            end
            call("command", h, plan.command, enemy)
        else
            call("command", h, plan.command, plan.toHost and d.localHandle() or
                kind == M.FOLLOW and who.handle or nil)
        end
        alert(M.SOUND_NOTIFY)
        notify(clean(who.name) .. " ordered your " .. name .. " to " .. plan.hostVerb .. ".")
    end
    -- Shared-target highlight (#18): switch the objective marker on for a
    -- teammate's current target on this machine, without renaming it or
    -- touching a marker the mission/a ping already owns. Ours is switched
    -- back off when the target changes or clears.
    local function clearTargetMark(from)
        local mark = targetMarks[from]
        targetMarks[from] = nil
        if mark and mark.ours and valid(mark.handle) then
            call("targetMark", mark.handle, false)
        end
    end
    local function applyTargetMark(from, h)
        if from == d.localId() then return end
        local prev = targetMarks[from]
        if prev and prev.handle ~= h then clearTargetMark(from) end
        if not h then return end
        if targetMarks[from] then return end
        local wasOn = call("objectiveOn", h)
        if wasOn == false then
            call("targetMark", h, true)
            targetMarks[from] = { handle = h, ours = true }
        elseif wasOn == true then
            targetMarks[from] = { handle = h, ours = false }
        end
    end

    local function apply(from, p)
        local op, number, origin, subject, subjectRevision = p[2], p[3], p[4], p[5], p[6]
        local h, value = p[7], p[11]
        local who = player(from)
        local me = d.localId()
        if op == PING then
            local old = pings[from]
            if old and number <= old.seq then return end
            pings[from] = { sender = from, seq = number, handle = value == 1 and h or nil,
                position = { x = p[8], y = p[9], z = p[10] }, expires = now() + 10,
                name = clean(who.name), kind = value == 1 and "object" or "terrain" }
            if from ~= me then alert(M.SOUND_NOTIFY) end
            notify(clean(who.name) .. (value ~= 1 and " marked a spot." or
                from ~= me and h == d.localHandle() and " marked you." or " marked a target."))
        elseif op == REQUEST then
            local old = requests[from]
            if old and number <= old.seq then return end
            local kind = value == M.SUPPLY and M.SUPPLY or M.RESCUE
            requests[from] = { sender = from, seq = number, pilot = origin, kind = kind,
                created = now(), name = clean(who.name), status = "Requested" }
            if from ~= me then alert(M.SOUND_NOTIFY) end
            notify(clean(who.name) .. (kind == M.RESCUE and " is on foot and needs a ride!" or " needs supplies!") ..
                (d.authority and d.authority() and " (CO-OP page)" or ""))
        elseif op == CANCEL then
            local old = requests[from]
            if old and old.seq == subjectRevision then
                requests[from] = nil
                notify(clean(who.name) .. " no longer needs help.")
            end
        elseif op == RESPONSE then
            local request = requests[subject]
            if request and request.seq == subjectRevision and request.pilot == h and
                (not request.responseSeq or number > request.responseSeq) then
                request.responseSeq = number
                request.status = value == 1 and "Help on the way" or "No craft available"
                local what = request.kind == M.SUPPLY and "supplies" or "a ride"
                notify(value == 1 and "Host: " .. what .. " coming for " .. request.name .. "."
                    or "Host: no " .. (request.kind == M.SUPPLY and "supplies" or "ride") ..
                        " for " .. request.name .. " right now.")
            end
        elseif op == STATUS then
            local hp, ammo = decode(value)
            local old = statuses[from]
            if old and number <= old.seq then return end
            if not old or old.hp ~= hp or old.ammo ~= ammo then changed() end
            statuses[from] = { seq = number, hp = hp, ammo = ammo }
        elseif op == DISPATCH then
            local target = player(subject)
            if not target then return end
            local request = requests[subject]
            if request and value == 1 then request.status = "Help on the way" end
            if subject == me then
                if value == 1 then notice("RIDE INBOUND", "Stay put.", "info")
                else notice("RIDE HERE", "Get in!", "good") end
                notify(value == 1 and "The host is sending you a ride. Stay put."
                    or "Your ride is here. Get in!")
            elseif value == 1 then
                notify("Host sent a ride to " .. clean(target.name) .. ".")
            end
        elseif op == RECALL then
            if from ~= me and coordinates({ x = p[8], y = p[9], z = p[10] }) then
                call("recall", { x = p[8], y = p[9], z = p[10] }, guestOrdinal(me))
            end
            notify(from == me and "Pulled everyone to you." or "The host pulled everyone to their position.")
        elseif op == GIVE then
            local target = player(subject)
            if not target then return end
            if subject == me then
                alert(M.SOUND_UNIT)
                notice("UNIT RECEIVED", clean(who.name) .. " gave you a unit.", "good")
                notify(clean(who.name) .. " gave you a unit.")
                takeUnit(from, h, value)
            elseif from ~= me then
                notify(clean(who.name) .. " gave a unit to " .. clean(target.name) .. ".")
            end
        elseif op == TARGET then
            applyTargetMark(from, value == 1 and h or nil)
        elseif op == ORDER then
            -- Only the host (the unit's owner) acts; others ignore it.
            if from ~= me and d.authority and d.authority() then runOrder(from, h, value) end
        elseif op == HOSTINFO then
            local old = hostInfo
            -- A new host handle (respawn, reconnect) restarts its sequence.
            if old and old.actor == origin and number <= old.seq then return end
            local info = { seq = number, actor = origin, flags = subject, scrap = p[8], maxScrap = p[9],
                pilots = p[10], maxPilots = value }
            if not old or old.flags ~= info.flags or old.scrap ~= info.scrap or old.maxScrap ~= info.maxScrap or
                old.pilots ~= info.pilots or old.maxPilots ~= info.maxPilots then changed() end
            hostInfo = info
        elseif op == TAKEN then
            if subject == me and gives[h] then
                gives[h] = nil
                -- 1: adopted in place (our engine already dropped its AI);
                -- 0: rebuilt on the receiver, so remove our original.
                if value ~= 1 then call("remove", h) end
                alert(M.SOUND_UNIT)
                notice("UNIT SENT", "", "good")
                changed()
            end
        end
    end
    function service.Publish(p)
        local id = d.localId()
        if not player(id) then return false, "Still connecting. Try again in a moment." end
        apply(id, p)
        for to in pairs(d.players()) do
            if to ~= id and player(to) then
                send(to, p)
                if p[2] ~= STATUS and p[2] ~= HOSTINFO then
                    outbox[tostring(p[3]) .. ":" .. tostring(to)] = {
                        to = to, packet = p, created = now(), next = now() + 0.6, deadline = now() + 5 }
                end
            end
        end
        return true
    end
    local publish = service.Publish
    -- Put back every name an order hint replaced (if it still shows the hint).
    local function pinged(h)
        for _, ping in pairs(pings) do if ping.handle == h then return true end end
        return false
    end
    -- Still our hint: the full text, or the engine's truncated copy of it.
    local function showsHint(h, hint)
        local name = call("objectiveName", h)
        if type(name) ~= "string" then return false end
        return name == hint.text or (#name > #hint.original and hint.text:sub(1, #name) == name)
    end
    local function clearHints(keep)
        for h, hint in pairs(hinted) do
            if h ~= keep then
                if not valid(h) then
                    hinted[h] = nil
                elseif showsHint(h, hint) then
                    call("objective", h, hint.original)
                    hinted[h] = nil
                elseif not pinged(h) then
                    -- Renamed since by someone else, not a ping that will put
                    -- our hint back when it ends: the name is theirs now.
                    hinted[h] = nil
                end
            end
        end
    end
    function service.Reset(active)
        clearHints(nil)
        hinted = {}
        hostInfo, nextHostInfo, nextOrder = nil, 0, 0
        orderRanAt = {}
        for _, mark in pairs(marked) do
            if mark.spawned and valid(mark.marker) then call("markerRemove", mark.marker) end
        end
        for id in pairs(targetMarks) do clearTargetMark(id) end
        polledTarget, pendingTarget, sentTarget = nil, nil, nil
        targetSentInit, nextTargetSend = false, 0
        pings, requests, seen, outbox = {}, {}, {}, {}
        statuses, dispatches, gives, taken, marked = {}, {}, {}, {}, {}
        seq, nextPing, nextRequest = 0, 0, 0
        nextStatus, nextMarkers, lastStatus = 0, 0, nil
        delivery = {}
        enabled = active == true
        changed()
    end
    function service.IsActive() return enabled and d.network() end
    function service.GetRevision() return revision end
    function service.GetPings() return pings end
    function service.GetRequests() return requests end
    function service.GetStatus(id) return statuses[id] end
    -- CR application-level receipts/retries, not native reliable queues or
    -- packet loss. Return copies so diagnostics cannot change delivery state.
    function service.GetNetworkDiagnostics()
        local result = { pending = 0, retries = 0, expired = 0, acknowledged = 0, peers = {} }
        for id in pairs(d.players()) do
            if id ~= d.localId() and player(id) then
                local r = delivery[id] or {}
                result.peers[id] = { pending = 0, oldestPendingAge = 0,
                    retries = r.retries or 0, expired = r.expired or 0, acknowledged = r.acknowledged or 0,
                    receiveAge = r.lastReceived and math.max(0, now() - r.lastReceived) or nil }
            end
        end
        for _, job in pairs(outbox) do
            local row = result.peers[job.to]
            if row then
                row.pending = row.pending + 1
                row.oldestPendingAge = math.max(row.oldestPendingAge, now() - job.created)
            end
        end
        for _, row in pairs(result.peers) do
            for _, key in ipairs({ "pending", "retries", "expired", "acknowledged" }) do
                result[key] = result[key] + row[key]
            end
        end
        return result
    end
    function service.IsOnFoot(id) return onFoot(id) end
    function service.IsCritical(id) return critical(id) end
    function service.GetDispatches() return dispatches end
    function service.MarkersOn() return markers end
    function service.SetMarkers(on) markers = on == true; nextMarkers = 0; changed() end
    function service.TeamStripOn() return teamStrip end
    function service.SetTeamStrip(on) teamStrip = on == true; changed() end
    function service.PartnerBarsOn() return partnerBars end
    function service.SetPartnerBars(on) partnerBars = on == true; changed() end
    -- Host policy rows. A guest sees the host's choice (from HOSTINFO).
    function service.GuestOrdersOn() return allows(M.ALLOW_ORDERS) end
    function service.GuestProductionOn() return allows(M.ALLOW_PRODUCTION) end
    local function setPolicy(apply)
        if not (d.authority and d.authority()) then return false, "Only the host can change that." end
        apply(); nextHostInfo = 0; changed()
        return true
    end
    function service.SetGuestOrders(on) return setPolicy(function() allowOrders = on == true end) end
    function service.SetGuestProduction(on) return setPolicy(function() allowProduction = on == true end) end
    -- Guests: the host's last scrap/pilot report, or nil.
    function service.GetHostInfo() return hostInfo end
    -- Guest: F4 follow me, F5 return to the host, F6 pick me up, F7 the
    -- unit's own job (armory: a service pod), on the targeted host unit.
    -- nil means "not an order": the key keeps only its stock meaning.
    function service.Order(kind)
        if not service.IsActive() or (d.authority and d.authority()) then return nil end
        if kind ~= M.FOLLOW and kind ~= M.RETURN and kind ~= M.PICKUP and kind ~= M.SPECIAL then return nil end
        local h = call("userTarget")
        if not orderable(h) then return nil end
        if not d.ready() then return false, "Still connecting. Try again in a moment." end
        local plan, why = orderPlan(h, kind, d.localId())
        if not plan then
            if why then return false, why end
            return nil
        end
        if now() < nextOrder then return false, "Wait a moment before ordering again." end
        nextOrder = now() + M.ORDER_COOLDOWN
        local ok, reason = publish(packet(ORDER, nil, nil, h, nil, kind))
        if ok then say("Ordered " .. unitName(h) .. " to " .. plan.verb .. ".") end
        return ok, reason
    end
    function service.HostMarkerOn() return hostMarker end
    function service.SetHostMarker(on) hostMarker = on == true; nextMarkers = 0; changed() end
    -- Short status word for the PDA team list and the HUD markers.
    function service.Describe(id)
        local request = requests[id]
        if request then
            if request.status == "Help on the way" then
                return request.kind == M.SUPPLY and "supplies coming" or "ride coming"
            end
            return request.kind == M.SUPPLY and "NEEDS SUPPLIES" or "NEEDS A RIDE"
        end
        if onFoot(id) then return "on foot" end
        local st = statuses[id]
        if not st then return "" end
        return string.format("H%d A%d%s", st.hp, st.ammo, critical(id) and " !" or "")
    end
    function service.SendPing(kind, h, pos)
        if not service.IsActive() or not d.ready() then return false, "Still connecting. Try again in a moment." end
        if now() < nextPing then return false, "Wait a moment before marking again." end
        if kind == "object" then
            if not valid(h) then return false, "That target is gone." end
            pos = position(h)
        elseif kind ~= "terrain" then return false, "Aim at something first." end
        if not coordinates(pos) then return false, "Aim at the ground or a target." end
        nextPing = now() + 1.5
        return publish(packet(PING, nil, nil, kind == "object" and h or nil, pos, kind == "object" and 1 or 2))
    end
    -- On foot: ask for a ride. In a vehicle: ask for supplies.
    function service.CallForHelp()
        if not service.IsActive() or not d.ready() then return false, "Still connecting. Try again in a moment." end
        if d.authority() then return false, "You are the host." end
        local id, h = d.localId(), d.localHandle()
        if not valid(h) then return false, "You have no craft right now." end
        if requests[id] then return false, "Your call for help is still open." end
        local wait = math.ceil(nextRequest - now())
        if wait > 0 then return false, "Wait " .. wait .. "s before calling again." end
        nextRequest = now() + M.HELP_COOLDOWN
        return publish(packet(REQUEST, nil, nil, nil, nil, d.person(h) and M.RESCUE or M.SUPPLY))
    end
    function service.RequestRescue()
        if not service.IsActive() or not d.ready() then return false, "Still connecting. Try again in a moment." end
        local id, h = d.localId(), d.localHandle()
        if not valid(h) or not d.person(h) then return false, "You can only call for a ride while on foot." end
        if requests[id] then return false, "Your call for help is still open." end
        if now() < nextRequest then return false, "Wait a moment before calling again." end
        nextRequest = now() + 2
        return publish(packet(REQUEST, nil, nil, nil, nil, M.RESCUE))
    end
    function service.CancelRescue()
        local request = requests[d.localId()]
        if not service.IsActive() or not request then return false, "You have no open call for help." end
        return publish(packet(CANCEL, nil, request.seq))
    end
    function service.Respond(subject, response)
        local request = requests[subject]
        if not service.IsActive() or not d.authority() then return false, "Only the host can answer." end
        if not request then return false, "They no longer need help." end
        if response ~= 1 and response ~= 2 then return false, "Unknown response." end
        return publish(packet(RESPONSE, subject, request.seq, request.pilot, nil, response))
    end
    function service.TargetPing(subject)
        local ping = pings[subject]
        if not service.IsActive() or not ping or ping.kind ~= "object" or not valid(ping.handle) then
            return false, "That mark is gone."
        end
        d.target(ping.handle)
        return true
    end
    -- Host: order one of its own craft to pick up a guest on foot with the
    -- stock rescue command. The engine does the rest: drive, bail out, board.
    function service.Dispatch(craft, subject)
        if not service.IsActive() or not d.authority() then return false, "Only the host can send a ride." end
        if not service.CanGive(craft) then return false, "Select one of your own vehicles first." end
        if not onFoot(subject) then return false, "That player is not on foot." end
        for other, job in pairs(dispatches) do
            if job.craft == craft then dispatches[other] = nil end
        end
        local ok = pcall(d.rescue, craft, player(subject).handle)
        if not ok then return false, "That vehicle cannot do a pickup." end
        dispatches[subject] = { craft = craft }
        return publish(packet(DISPATCH, subject, nil, craft, nil, 1))
    end
    function service.Recall()
        if not service.IsActive() or not d.authority() then return false, "Only the host can do that." end
        local pos = position(d.localHandle())
        if not coordinates(pos) then return false, "You have no craft right now." end
        return publish(packet(RECALL, nil, nil, nil, pos))
    end
    function service.Give(h, subject)
        if not service.IsActive() or not d.ready() then return false, "Still connecting. Try again in a moment." end
        if subject == d.localId() or not player(subject) then return false, "Pick a teammate." end
        if not service.CanGive(h) then return false, "You can only give your own units (not production units)." end
        if gives[h] then return false, "That unit is already being handed over." end
        gives[h] = { to = subject, deadline = now() + GIVE_TIMEOUT }
        local value = encode(percent(call("health", h)), percent(call("ammo", h)))
        return publish(packet(GIVE, subject, nil, h, nil, value))
    end
    function service.Receive(from, channel, ...)
        if channel ~= CHANNEL then return false end
        if not service.IsActive() then return true end
        local p = { ... }
        local who, op = player(from), p[2]
        if not who or from == d.localId() or p[1] ~= VERSION or not integer(p[3]) or
            not valid(p[4]) or who.handle ~= p[4] then return true end
        -- Envelope from a known peer: evidence of CR traffic even when an
        -- operation is a duplicate or cannot yet be applied.
        deliveryFor(from).lastReceived = now()
        if op == RECEIPT then
            local key = tostring(p[3]) .. ":" .. tostring(from)
            local job = outbox[key]
            if job and p[11] == job.packet[2] then
                outbox[key] = nil
                local row = deliveryFor(from)
                row.acknowledged = row.acknowledged + 1
            end
            return true
        end
        if op == STATUS then
            -- Periodic and unacknowledged: a lost one is replaced by the next.
            if finite(p[11]) and p[11] >= 0 and p[11] < 1000000 then apply(from, p) end
            return true
        end
        local leader = who.team == d.leaderTeam()
        if op == HOSTINFO then
            -- Periodic and unacknowledged, like STATUS; only the leader sends it.
            local flags = p[5]
            if leader and finite(flags) and flags >= 0 and flags <= 3 and flags == math.floor(flags) then
                for i = 8, 11 do
                    if not finite(p[i]) or p[i] < 0 then return true end
                end
                apply(from, p)
            end
            return true
        end
        if not integer(op) or op > LAST_OP then return true end
        if op == PING then
            if (p[11] ~= 1 and p[11] ~= 2) or not finite(p[8]) or not finite(p[9]) or not finite(p[10]) then return true end
            if p[11] == 1 and not valid(p[7]) then return true end
        elseif op == REQUEST then
            local person = d.person(p[4])
            if p[11] == M.SUPPLY then
                if person then return true end
            elseif not person then return true end
        elseif op == CANCEL then
            if not integer(p[6]) then return true end
        elseif op == RESPONSE then
            if not leader or not integer(p[5]) or not integer(p[6]) or
                not player(p[5]) or not valid(p[7]) or (p[11] ~= 1 and p[11] ~= 2) then return true end
            local request = requests[p[5]]
            local cancelled = seen[p[5]] and seen[p[5]].cancelledThrough or 0
            -- A response can overtake its request. Withhold the receipt so the
            -- sender retries after the missing request arrives.
            if not request and cancelled < p[6] then return true end
            if request and request.seq < p[6] then return true end
        elseif op == DISPATCH then
            if not leader or not integer(p[5]) or (p[11] ~= 1 and p[11] ~= 2) then return true end
        elseif op == RECALL then
            if not leader or not finite(p[8]) or not finite(p[9]) or not finite(p[10]) then return true end
        elseif op == GIVE then
            if not integer(p[5]) or not valid(p[7]) or not finite(p[11]) or p[11] < 0 then return true end
        elseif op == TAKEN then
            if not integer(p[5]) or p[7] == false or (p[11] ~= 0 and p[11] ~= 1) then return true end
        elseif op == TARGET then
            if (p[11] ~= 0 and p[11] ~= 1) or (p[11] == 1 and not valid(p[7])) then return true end
        elseif op == ORDER then
            if not integer(p[11]) or p[11] > M.SPECIAL or not valid(p[7]) then return true end
        end
        local receipt = { VERSION, RECEIPT, p[3], d.localHandle(), 0, 0, false, 0, 0, 0, op }
        send(from, receipt)
        if not seen[from] or seen[from].actor ~= p[4] then
            seen[from] = { actor = p[4], highWater = {} }
        end
        -- Each op has its own high-water mark; hand-offs and dispatches are
        -- tracked per unit or per player so one cannot shadow another.
        local key = tostring(op)
        if op == RESPONSE or op == DISPATCH then key = key .. ":" .. tostring(p[5])
        elseif op == GIVE or op == TAKEN then key = key .. ":" .. tostring(p[7]) end
        if p[3] <= (seen[from].highWater[key] or 0) then return true end
        seen[from].highWater[key] = p[3]
        -- A newer cancellation must not let a delayed request resurrect the
        -- same request revision.
        if op == CANCEL then
            seen[from].cancelledThrough = math.max(seen[from].cancelledThrough or 0, p[6])
        elseif op == REQUEST and p[3] <= (seen[from].cancelledThrough or 0) then return true end
        apply(from, p)
        return true
    end
    local function distance(a, b)
        if not coordinates(a) or not coordinates(b) then return math.huge end
        local dx, dz = a.x - b.x, a.z - b.z
        return math.sqrt(dx * dx + dz * dz)
    end
    -- A teammate's marker is a spawned local-only crping object following
    -- the craft, named with the status text. Marking the craft itself
    -- blinked on/off every period (coop test 2026-12-12, #17): the craft's
    -- objective flag is cleared again between periods (owner sync and/or
    -- a rename), so re-applying on the craft cannot stick. The spawned
    -- marker is never synced, so its flag and name stay. Without EXU
    -- (markerSpawn nil) the marker falls back to the craft itself.
    local function clearMark(id, mark)
        if mark.spawned then
            if valid(mark.marker) then call("markerRemove", mark.marker) end
        elseif valid(mark.handle) then
            call("objective", mark.handle, nil, clean(mark.plain))
        end
        marked[id] = nil
    end
    local function updateMarkers(time)
        if time < nextMarkers then return end
        nextMarkers = time + MARKER_PERIOD
        local me = d.localId()
        for id, p in pairs(d.players()) do
            local h = player(id) and id ~= me and valid(p.handle) and p.handle or nil
            local mark = marked[id]
            if mark and mark.handle ~= h then
                clearMark(id, mark)
                mark = nil
            end
            if h and (markers or hostMarker and p.team == d.leaderTeam()) then
                local word = service.Describe(id)
                local label = clean(p.name) .. (word ~= "" and "  " .. word or "")
                if not mark then
                    local mh = nil
                    local pos = position(h)
                    if pos and coordinates(pos) then mh = call("markerSpawn", pos) end
                    if mh ~= nil then
                        call("objective", mh, label, clean(p.name), true)
                        marked[id] = { handle = h, marker = mh, spawned = true,
                                       label = label, plain = clean(p.name) }
                    else
                        call("objective", h, label, clean(p.name), true)
                        marked[id] = { handle = h, label = label, plain = clean(p.name) }
                    end
                elseif mark.spawned then
                    if mark.label ~= label then
                        call("objective", mark.marker, label, clean(p.name), true)
                        mark.label = label
                    end
                else
                    -- Craft fallback only (no EXU marker spawn): re-apply
                    -- exactly when found off; a pure rename passes
                    -- switchOn=false (rename only, marker stays as-is).
                    local off = call("objectiveOn", h) == false
                    if off or mark.label ~= label then
                        call("objective", h, label, clean(p.name), off)
                        mark.label = label
                    end
                end
            elseif h and mark then
                clearMark(id, mark)
            end
        end
    end
    -- Spawned markers follow their craft every frame.
    local function followMarkers()
        for _, mark in pairs(marked) do
            if mark.spawned and valid(mark.handle) and valid(mark.marker) then
                local pos = position(mark.handle)
                if coordinates(pos) then call("markerMove", mark.marker, pos) end
            end
        end
    end
    function service.Update()
        if not service.IsActive() then return end
        local time = now()
        local me = d.localId()
        for id, ping in pairs(pings) do
            if not player(id) or time >= ping.expires or (ping.handle and not valid(ping.handle)) then
                pings[id] = nil; changed()
            elseif ping.handle then
                local pos = position(ping.handle)
                if coordinates(pos) then ping.position = { x = pos.x, y = pos.y, z = pos.z } end
            end
        end
        for id, request in pairs(requests) do
            local who = player(id)
            local gone = not who or who.handle ~= request.pilot or not valid(request.pilot)
            if not gone and request.kind == M.SUPPLY then
                gone = d.person(request.pilot) or
                    (time - request.created >= M.SUPPLY_TIMEOUT and not critical(id))
                if gone and id == me then say("Your supply call timed out.") end
            elseif not gone then
                gone = not d.person(request.pilot)
            end
            if gone then
                requests[id] = nil; changed()
            elseif id == me and request.status == "Requested" and not request.warned and
                time - request.created >= M.NO_ANSWER_AFTER then
                request.warned = true
                notify("No answer from the host yet. Your call is still open.")
            end
        end
        -- Own status, broadcast every couple of seconds (and kept locally).
        local own = player(me) and d.localHandle()
        if time >= nextStatus and valid(own) then
            nextStatus = time + STATUS_PERIOD
            local value = encode(percent(call("health", own)), percent(call("ammo", own)))
            if value ~= lastStatus or not statuses[me] then
                lastStatus = value
                publish(packet(STATUS, nil, nil, nil, nil, value))
            else
                -- Unchanged: still resend so late peers learn it, without
                -- touching our own record.
                local p = packet(STATUS, nil, nil, nil, nil, value)
                for to in pairs(d.players()) do
                    if to ~= me and player(to) then send(to, p) end
                end
            end
        end
        -- Host: policy flags plus scrap and pilots for the guests' PDA.
        if d.authority and d.authority() and time >= nextHostInfo and player(me) then
            nextHostInfo = time + STATUS_PERIOD
            local r = call("resources", d.leaderTeam()) or {}
            local function count(n) return finite(n) and n >= 0 and math.floor(n) or 0 end
            local p = packet(HOSTINFO, hostFlags(), nil, nil,
                { x = count(r.scrap), y = count(r.maxScrap), z = count(r.pilots) }, count(r.maxPilots))
            publish(p)
        end
        -- Guests: list the orders on the targeted host unit in its name, as
        -- the target box shows it (local rename, put back afterwards).
        if not (d.authority and d.authority()) and time >= hintCheckAt then
            hintCheckAt = time + 0.25
            local t = call("userTarget")
            if t == 0 then t = nil end
            local text
            if orderable(t) and not pinged(t) then
                local rows = {}
                local function row(kind, key)
                    local plan = orderPlan(t, kind, me)
                    if plan then rows[#rows + 1] = key .. ": " .. plan.verb end
                end
                row(M.FOLLOW, "F4"); row(M.RETURN, "F5"); row(M.PICKUP, "F6"); row(M.SPECIAL, "F7")
                if rows[1] then
                    local hint = hinted[t]
                    -- Keep the whole original name (missions may set several
                    -- lines); the hint shows only its first line.
                    local original = hint and hint.original or tostring(call("objectiveName", t) or "")
                    text = firstLine(original) .. "\n\n\n" .. table.concat(rows, "\n")
                    if not hint or hint.text ~= text then
                        if not hint or showsHint(t, hint) then
                            call("objective", t, text)
                            hinted[t] = { original = original, text = text }
                        end
                    end
                end
            end
            clearHints(text and t or nil)
        end
        for subject, job in pairs(dispatches) do
            local target = player(subject)
            -- The guest boarding (no longer on foot) or the craft dying ends it.
            if not target or not valid(job.craft) or not onFoot(subject) then
                dispatches[subject] = nil; changed()
            elseif not job.arrived and
                distance(position(job.craft), position(target.handle)) <= ARRIVE_RANGE then
                job.arrived = true
                publish(packet(DISPATCH, subject, nil, job.craft, nil, 2))
            end
        end
        for h, job in pairs(gives) do
            if time >= job.deadline then
                gives[h] = nil
                notify("Hand-off failed. You keep the unit.")
            end
        end
        for id in pairs(seen) do
            if not player(id) then seen[id] = nil end
        end
        for id in pairs(statuses) do
            if not player(id) then statuses[id] = nil end
        end
        for key, job in pairs(outbox) do
            if not player(job.to) then outbox[key] = nil
            elseif time >= job.deadline then
                local row = deliveryFor(job.to)
                row.expired = row.expired + 1
                outbox[key] = nil
            elseif time >= job.next then
                local row = deliveryFor(job.to)
                row.retries = row.retries + 1
                send(job.to, job.packet); job.next = time + 0.6
            end
        end
        for id in pairs(delivery) do if not player(id) then delivery[id] = nil end end
        updateMarkers(time)
        followMarkers()
        -- Shared target (#18): broadcast only on change, coalesced to at
        -- most one packet per 0.25 s so aim flicker cannot spam the wire.
        -- Gated on the markers toggle, like teammate status markers.
        if markers or hostMarker then
            local t = call("userTarget")
            if t == 0 then t = nil end
            if t ~= polledTarget then
                polledTarget = t
                pendingTarget = t
            end
            if (not targetSentInit or pendingTarget ~= sentTarget) and time >= nextTargetSend then
                local ok = publish(packet(TARGET, nil, nil, pendingTarget or false, nil,
                                          pendingTarget and 1 or 0)) ~= false
                if ok then
                    sentTarget = pendingTarget
                    targetSentInit = true
                    nextTargetSend = time + 0.25
                end
            end
        end
        for id, mark in pairs(targetMarks) do
            if not player(id) then
                clearTargetMark(id)
            elseif mark.handle and not valid(mark.handle) then
                targetMarks[id] = nil
            end
        end
    end
    return service
end
return M
