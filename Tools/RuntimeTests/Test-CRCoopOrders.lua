-- Lua 5.1: guest orders on host units (F4-F7), the host's policy rows and
-- HOSTINFO (scrap/pilots), using the real communication service on two
-- independent peers. Native SetCommand behaviour is qualified live.
local toolsDir = (arg and arg[0] or ""):match([=[^(.*)[/\][^/\]*$]=]) or "."
package.path = toolsDir .. "/../../Scripts/?.lua;" .. package.path
local Comms = require("CRCoopComms")
local now, peers, messages, queue, checks = 0, {}, {}, {}, 0
local function check(value, label) assert(value, label); checks = checks + 1 end
local function obj(t) t.valid = true; return t end
local O = {
    host = obj({ team = 1, owner = 10, class = "wingman", craft = true, name = "Host" }),
    guest = obj({ team = 2, owner = 20, class = "wingman", craft = true, name = "Guest" }),
    tank = obj({ team = 1, owner = 10, class = "wingman", craft = true, name = "Tank 1", pos = 0 }),
    scav = obj({ team = 1, owner = 10, class = "scavenger", craft = true, name = "Scav" }),
    apc = obj({ team = 1, owner = 10, class = "apc", craft = true, name = "APC", pos = 0 }),
    recycler = obj({ team = 1, owner = 10, class = "recycler", craft = true, name = "Recycler" }),
    armory = obj({ team = 1, owner = 10, class = "armory", craft = false, name = "Armory" }),
    friendTank = obj({ team = 3, owner = 30, class = "wingman", craft = true, name = "F Tank" }),
    enemy = obj({ team = 6, owner = 10, class = "wingman", craft = true, name = "Enemy", pos = 1000 }),
}
local registry = { [10] = { name = "Host", team = 1, handle = O.host },
    [20] = { name = "Guest", team = 2, handle = O.guest } }
local commands, rescues, sounds = {}, {}, {}
for id in pairs(registry) do
    local mine = id
    local names = {}
    local d = {
        time = function() return now end, players = function() return registry end,
        localId = function() return mine end, localHandle = function() return registry[mine].handle end,
        humanTeam = function(t) return t >= 1 and t <= 4 end,
        valid = function(h) return type(h) == "table" and h.valid == true end,
        person = function(h) return h.pilot == true end,
        position = function(h) return { x = h.pos or 0, y = 0, z = 0 } end,
        network = function() return true end, ready = function() return true end,
        authority = function() return mine == 10 end, leaderTeam = function() return 1 end,
        message = function(text) messages[#messages + 1] = { mine, text } end,
        send = function(to, channel, ...)
            local args = { ... }
            check(#args == 11, "packet holes")
            for _, v in ipairs(args) do check(type(v) ~= "string", "no wire strings") end
            queue[#queue + 1] = { from = mine, to = to, channel = channel, args = args }
        end,
        health = function() return 0.9 end, ammo = function() return 0.2 end,
        isLocal = function(h) return h.owner == mine end,
        team = function(h) return h.team end,
        isCraft = function(h) return h.craft == true end,
        classLabel = function(h) return h.class end,
        userTarget = function() return peers[mine].target end,
        objectiveName = function(h) return names[h] or h.name end,
        objective = function(h, label) if label then names[h] = label end end,
        command = function(h, name, who, where, param)
            check(mine == 10, "only the host runs orders")
            commands[#commands + 1] = { h = h, name = name, who = who, where = where, param = param }
        end,
        rescue = function(craft, pilot) rescues[#rescues + 1] = { craft = craft, pilot = pilot } end,
        nearestEnemy = function() return O.enemy end,
        sound = function(name) sounds[#sounds + 1] = { mine, name } end,
        resources = function(team)
            check(team == 1, "host reports the leader team")
            return { scrap = 40, maxScrap = 80, pilots = 5, maxPilots = 10 }
        end,
    }
    peers[mine] = { service = Comms.Create(d), names = names }
    peers[mine].service.Reset(true)
end
local unpack = unpack or table.unpack
local function flush()
    while #queue > 0 do
        local packets = queue; queue = {}
        for _, p in ipairs(packets) do peers[p.to].service.Receive(p.from, p.channel, unpack(p.args)) end
    end
end
local function advance(dt)
    now = now + dt
    for _, p in pairs(peers) do p.service.Update() end
    flush()
end
local function lastMessage(id)
    for i = #messages, 1, -1 do if messages[i][1] == id then return messages[i][2] end end
end
local H, G = peers[10].service, peers[20].service
-- Guest order, delivered at once.
local function order(kind) local a, b = G.Order(kind); flush(); return a, b end

-- Policy defaults and HOSTINFO.
advance(0.1)
check(not H.GuestOrdersOn() and not H.GuestProductionOn(), "host policy off by default")
local info = G.GetHostInfo()
check(info and info.scrap == 40 and info.maxScrap == 80 and info.pilots == 5 and info.maxPilots == 10,
    "guest sees host scrap and pilots")
check(not G.GuestOrdersOn(), "guest sees orders off")
check(H.GetNetworkDiagnostics().pending == 0, "HOSTINFO is not acknowledged")
check(not G.SetGuestOrders(true), "a guest cannot change host policy")

-- Not an order: the key keeps its stock meaning silently.
check(order(1) == nil, "no target is not an order")
peers[20].target = O.enemy
check(order(1) == nil, "enemy target is not an order")
peers[20].target = O.host
check(order(1) == nil, "a player's craft is not an order")
peers[10].target = O.tank
check(H.Order(1) == nil, "the host's F-keys stay stock")

-- Orders off: explained.
peers[20].target = O.tank
local ok, why = order(Comms.FOLLOW)
check(ok == false and why:find("orders off"), "orders off is explained")

-- Host allows orders; guests learn it from the next HOSTINFO.
check(H.SetGuestOrders(true), "host allows orders")
advance(0.1)
check(G.GuestOrdersOn() and not G.GuestProductionOn(), "guest sees orders on")

-- Target hint lists the allowed orders on the guest only.
advance(0.3)
local hint = peers[20].names[O.tank]
check(hint and hint:find("^Tank 1\n") and hint:find("F4: follow you") and hint:find("F5: return to the host")
    and hint:find("F7: hunt") and not hint:find("F6"), "guest hint lists usable orders")
check(peers[10].names[O.tank] == nil, "host's name untouched")

-- F4 follow.
check(order(Comms.FOLLOW) == true, "guest follow order sent")
check(lastMessage(20) == "[CO-OP] Ordered Tank 1 to follow you.", "guest told what was ordered")
local c = commands[#commands]
check(c and c.h == O.tank and c.name == "FOLLOW" and c.who == O.guest, "host runs FOLLOW on the guest")
check(lastMessage(10) == "[CO-OP] Guest ordered your Tank 1 to follow them.", "host told")
check(sounds[#sounds][1] == 10 and sounds[#sounds][2] == Comms.SOUND_NOTIFY, "host hears the order")
ok, why = order(Comms.RETURN)
check(ok == false and why:find("Wait"), "order cooldown")
advance(Comms.ORDER_COOLDOWN)

-- F5 return: wingmen formation on the host, others follow.
check(order(Comms.RETURN), "return order")
c = commands[#commands]
check(c.name == "FORMATION" and c.who == O.host, "wingman returns in formation on the host")
advance(Comms.ORDER_COOLDOWN)
peers[20].target = O.scav
check(order(Comms.RETURN), "scav return")
check(commands[#commands].name == "FOLLOW" and commands[#commands].who == O.host, "others follow the host")
advance(Comms.ORDER_COOLDOWN)

-- F7 special.
check(order(Comms.SPECIAL), "scav special")
c = commands[#commands]
check(c.name == "SCAVENGE" and c.who == nil, "scavenger scavenges")
advance(Comms.ORDER_COOLDOWN)
peers[20].target = O.apc
local before = #commands
check(order(Comms.SPECIAL), "apc special, enemy far")
check(#commands == before and lastMessage(10):find("no enemy is near"), "no enemy in range: nothing")
advance(Comms.ORDER_COOLDOWN)
O.enemy.pos = 200
check(order(Comms.SPECIAL), "apc special, enemy near")
c = commands[#commands]
check(c.name == "ATTACK" and c.who == O.enemy, "apc attacks the nearest enemy")
advance(Comms.ORDER_COOLDOWN)

-- F6 pick me up: only on foot, through the host's rescue dispatch.
peers[20].target = O.tank
ok, why = order(Comms.PICKUP)
check(ok == false and why:find("only on foot"), "pick-up needs the guest on foot")
local pilot = obj({ team = 2, owner = 20, pilot = true, name = "Guest" })
registry[20].handle = pilot
advance(Comms.ORDER_COOLDOWN)
check(order(Comms.PICKUP), "pick-up order")
check(rescues[#rescues].craft == O.tank and rescues[#rescues].pilot == pilot, "host dispatches the rescue")
check(H.GetDispatches()[20] and H.GetDispatches()[20].craft == O.tank, "dispatch tracked")
registry[20].handle = O.guest
advance(Comms.ORDER_COOLDOWN)

-- Production: never F4-F6; armory pods need GUEST PRODUCTION.
peers[20].target = O.recycler
ok, why = order(Comms.FOLLOW)
check(ok == false and why:find("Production"), "producers take orders only from the host")
peers[20].target = O.armory
ok, why = order(Comms.SPECIAL)
check(ok == false and why:find("production off"), "armory needs guest production")
check(H.SetGuestProduction(true), "host allows production")
advance(2.1)
check(G.GuestProductionOn(), "guest sees production on")
advance(Comms.ORDER_COOLDOWN)
check(order(Comms.SPECIAL), "armory pod order")
c = commands[#commands]
check(c.h == O.armory and c.name == "BUILD" and c.who == O.guest and c.param == "apammo",
    "armory fires the pod the guest needs most (ammo 20% < hull 90%)")
advance(Comms.ORDER_COOLDOWN)

-- The host re-checks: its own policy, its own units, its leader team.
H.SetGuestOrders(false)
peers[20].target = O.tank
before = #commands
check(order(Comms.FOLLOW), "guest has not heard the change yet")
check(#commands == before, "host refuses when its policy is off")
H.SetGuestOrders(true); advance(Comms.ORDER_COOLDOWN)
peers[20].target = O.friendTank
check(order(Comms.FOLLOW) == nil, "another guest's unit is not an order")
before = #commands
local forged = { 2, 12, 999, O.guest, 0, 0, O.friendTank, 0, 0, 0, Comms.FOLLOW }
H.Receive(20, "J", unpack(forged)); flush()
check(#commands == before, "forged order on a non-leader unit ignored")

-- HOSTINFO from a guest is ignored.
G.Receive(10, "J", 2, 13, 5000, O.host, 3, 0, false, 1, 1, 1, 1); flush()
check(G.GetHostInfo().scrap == 1, "leader HOSTINFO applied")
H.Receive(20, "J", 2, 13, 5001, O.guest, 3, 0, false, 9, 9, 9, 9)
check(H.GetHostInfo() == nil or H.GetHostInfo().scrap ~= 9, "non-leader HOSTINFO ignored")

-- Untargeting puts the name back.
peers[20].target = O.tank; advance(0.3)
check(peers[20].names[O.tank]:find("F4"), "hint back on")
peers[20].target = nil; advance(0.3)
check(peers[20].names[O.tank] == "Tank 1", "name restored when untargeted")
-- A name changed by someone else is left alone.
peers[20].target = O.tank; advance(0.3)
peers[20].names[O.tank] = "Renamed"
peers[20].target = nil; advance(0.3)
check(peers[20].names[O.tank] == "Renamed", "foreign rename kept")

-- The host rate-limits orders itself: forged rapid orders run once.
advance(Comms.ORDER_COOLDOWN)
before = #commands
for i = 1, 5 do
    H.Receive(20, "J", 2, 12, 9000 + i, O.guest, 0, 0, O.tank, 0, 0, 0, Comms.FOLLOW)
end
flush()
check(#commands == before + 1, "host runs one order per cooldown per guest")
-- An engine-truncated hint is still recognised and restored.
advance(Comms.ORDER_COOLDOWN)
peers[20].names[O.tank] = nil
peers[20].target = O.tank; advance(0.3)
peers[20].names[O.tank] = peers[20].names[O.tank]:sub(1, 20)
peers[20].target = nil; advance(0.3)
check(peers[20].names[O.tank] == "Tank 1", "truncated hint restored")
-- A multi-line mission name comes back whole.
peers[20].names[O.tank] = "Tank 1\nEscort"
peers[20].target = O.tank; advance(0.3)
check(peers[20].names[O.tank]:find("^Tank 1\n\n\nF4"), "hint shows the first line")
peers[20].target = nil; advance(0.3)
check(peers[20].names[O.tank] == "Tank 1\nEscort", "multi-line name restored whole")
-- A new host handle restarts HOSTINFO sequencing.
local newHost = obj({ team = 1, owner = 10, class = "wingman", craft = true, name = "Host" })
registry[10].handle = newHost
G.Receive(10, "J", 2, 13, 1, newHost, 1, 0, false, 77, 80, 5, 10); flush()
check(G.GetHostInfo().scrap == 77, "new host handle accepted with a low sequence")

print("CRCoopOrders: " .. checks .. " checks passed")
