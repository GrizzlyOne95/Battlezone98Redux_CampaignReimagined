-- Co-op relay for the OpenShim MRU class (OpenShim Docs/MRU_CLASS.md
-- "Multiplayer"). OpenShim runs MRU gameplay in a network game only when the
-- mission script opts in, on every machine. Each machine services its own
-- craft near any MRU; only the MRU's owner deploys it, so its deploy state is
-- relayed here: changes as they happen, plus a periodic snapshot that covers
-- lost messages and late joiners. Without EXU/OpenShim this does nothing.
local M = {}
M.MESSAGE = "M"
M.SNAPSHOT_INTERVAL = 5.0
M.OPT_IN_ATTEMPTS = 5
M.RETRY_INTERVAL = 0.5
M.RETRY_LIMIT = 10
M.POLL_LIMIT = 16

-- d: exu() -> EXU table or nil, network() -> bool, time() -> seconds,
-- send(to, kind, ...).
function M.Create(d)
    local service = {}
    local optedIn, attempts, nextAttempt, nextSnapshot = false, 0, 0.0, 0.0
    local pending = {} -- handle -> { deployed, tries, at }

    local function call(name, ...)
        local x = d.exu()
        local fn = x and x[name]
        if type(fn) ~= "function" then return nil end
        local ok, a, b = pcall(fn, ...)
        if not ok then return nil end
        return a, b
    end

    local function apply(h, deployed, entry)
        local r = call("SetMruDeployed", h, deployed)
        if r == -1 then
            entry = entry or { tries = 0 }
            entry.deployed, entry.tries = deployed, entry.tries + 1
            if entry.tries <= M.RETRY_LIMIT then
                entry.at = d.time() + M.RETRY_INTERVAL
                pending[h] = entry
                return
            end
        end
        pending[h] = nil
    end

    function service.Reset()
        optedIn, attempts, nextAttempt, nextSnapshot = false, 0, 0.0, 0.0
        pending = {}
    end

    function service.IsOptedIn() return optedIn end

    -- A new player gets every machine's snapshot on the next update.
    function service.PlayerJoined() nextSnapshot = 0.0 end

    function service.Update()
        if not d.network() then return end
        local now = d.time()
        if not optedIn then
            if now < nextAttempt then return end
            -- Quick retries while EXU/OpenShim settle, then a slow one for
            -- the rest of the mission (a refused call is a cheap no-op).
            attempts = attempts + 1
            nextAttempt = now + (attempts < M.OPT_IN_ATTEMPTS and 1.0 or M.SNAPSHOT_INTERVAL)
            optedIn = call("SetMruNetworkEnabled", true) == true
            if not optedIn then return end
            nextSnapshot = 0.0
            -- Relayed states that arrived before the opt-in.
            for h, entry in pairs(pending) do entry.at = now end
        end

        for _ = 1, M.POLL_LIMIT do
            local h, deployed = call("PollMruDeployChange")
            if h == nil then break end
            d.send(0, M.MESSAGE, h, deployed == true)
        end

        if now >= nextSnapshot then
            nextSnapshot = now + M.SNAPSHOT_INTERVAL
            local states = call("GetMruDeployStates")
            if type(states) == "table" then
                for _, s in ipairs(states) do
                    if s.handle ~= nil then d.send(0, M.MESSAGE, s.handle, s.deployed == true) end
                end
            end
        end

        local due = {}
        for h, entry in pairs(pending) do
            if now >= entry.at then due[#due + 1] = h end
        end
        for _, h in ipairs(due) do
            local entry = pending[h]
            apply(h, entry.deployed, entry)
        end
    end

    function service.Receive(from, kind, h, deployed)
        if kind ~= M.MESSAGE then return false end
        if h == nil then return true end
        deployed = deployed == true
        if optedIn then
            apply(h, deployed, nil)
        else
            -- Keep the latest state until this machine has opted in.
            pending[h] = { deployed = deployed, tries = 0, at = math.huge }
        end
        return true
    end

    return service
end

return M
