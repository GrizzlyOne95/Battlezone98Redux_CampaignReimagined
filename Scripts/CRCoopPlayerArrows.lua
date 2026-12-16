-- Co-op player arrows: one arrow per human teammate, spinning above the vehicle or pilot so players
-- can find each other at any distance. One textured panel each; the spin is the panel's width
-- following |cos|, so it needs no rotation support from the overlay API.
-- Hidden while the teammate is off screen or behind the camera. Display only, never saved; Destroy
-- removes every overlay element. Every EXU call is pcall-guarded. PDA row: PLAYER ARROWS.
local M = {}
local P = "CR/PlayerArrows/"
local MAX_ARROWS, LIFT, REFRESH = 4, 6, 0.5
M.TURN = 2.4 -- seconds per full turn
M.THIN = 0.25 -- width left when the arrow is edge-on
local PIXELS = 1 -- exu.OVERLAY_METRICS.PIXELS

-- Share of the full width shown at time t.
function M.Width(t) return math.max(M.THIN, math.abs(math.cos(t * 2 * math.pi / M.TURN))) end

function M.Create(d)
    local arrows, built, hidden, nextRefresh, retryAt = {}, false, false, 0, 0
    local ids, count, pt, vis = {}, 0, { x = 0, y = 0, z = 0 }, {}
    local w, h, size, gap = 1280, 720, 28, 14
    local function call(fn, ...)
        local exu = d.exu
        if type(exu) ~= "table" or type(exu[fn]) ~= "function" then return false end
        local ok, result = pcall(exu[fn], ...)
        return ok and result ~= false
    end
    local function destroy()
        call("HideOverlay", P .. "Overlay")
        for i = MAX_ARROWS, 1, -1 do
            call("RemoveOverlayElementChild", P .. "Root", P .. i)
            call("DestroyOverlayElement", P .. i)
        end
        call("RemoveOverlay2D", P .. "Overlay", P .. "Root")
        call("DestroyOverlayElement", P .. "Root")
        call("DestroyOverlay", P .. "Overlay")
    end
    local function build()
        local exu = d.exu
        if type(exu) ~= "table" or exu.isStub then return false end
        destroy() -- elements left by an earlier Lua state (load) would make Create fail
        if type(exu.GetGameResolution) == "function" then
            local ok, rw, rh = pcall(exu.GetGameResolution)
            if ok and type(rw) == "number" and type(rh) == "number" and rw > 0 and rh > 0 then w, h = rw, rh end
        end
        size = math.max(20, math.floor(h * 0.05))
        gap = math.max(3, math.floor(h * 0.006)) * 2 + 8 -- clears the partner bars below
        local px = (exu.OVERLAY_METRICS and exu.OVERLAY_METRICS.PIXELS) or PIXELS
        local ok = call("CreateOverlay", P .. "Overlay")
            and call("CreateOverlayElement", "Panel", P .. "Root")
            and call("AddOverlay2D", P .. "Overlay", P .. "Root")
            and call("SetOverlayZOrder", P .. "Overlay", 503)
            and call("SetOverlayMetricsMode", P .. "Root", px)
        if ok then
            call("SetOverlayPosition", P .. "Root", 0, 0)
            call("SetOverlayDimensions", P .. "Root", w, h)
            for i = 1, MAX_ARROWS do
                ok = call("CreateOverlayElement", "Panel", P .. i)
                    and call("AddOverlayElementChild", P .. "Root", P .. i)
                    and call("SetOverlayMetricsMode", P .. i, px)
                    and call("SetOverlayMaterial", P .. i, "CRCoopArrow")
                if not ok then break end
                call("HideOverlayElement", P .. i)
                vis[i] = false
            end
        end
        if not ok then destroy(); return false end
        call("ShowOverlayElement", P .. "Root")
        call("ShowOverlay", P .. "Overlay")
        built = true
        return true
    end
    function arrows.Destroy()
        destroy()
        built, hidden, nextRefresh, count = false, false, 0, 0
    end
    -- Teammates as CRCoopPartnerBars lists them, refreshed twice a second.
    local function refresh(now)
        nextRefresh = now + REFRESH
        count = 0
        local c = d.comms()
        if not c or not c.IsActive() then return end
        if c.PlayerArrowsOn and not c.PlayerArrowsOn() then return end
        local me = d.coop.GetLocalPlayerId()
        for pid, p in pairs(d.coop.GetPlayers()) do
            if count < MAX_ARROWS and pid ~= me and d.coop.IsHumanTeam(p.team) and not p.lateJoin then
                count = count + 1
                ids[count] = pid
            end
        end
    end
    local function show(i, flag)
        if vis[i] == flag then return end
        vis[i] = flag
        call(flag and "ShowOverlayElement" or "HideOverlayElement", P .. i)
    end
    local function project(handle)
        local pos = d.position(handle)
        if pos == nil then return nil end -- engine vectors are userdata, not tables
        pt.x, pt.y, pt.z = pos.x, pos.y + LIFT, pos.z
        local ok, x, y, depth = pcall(d.exu.WorldToScreen, pt)
        if not ok or type(x) ~= "number" or type(y) ~= "number" or type(depth) ~= "number" then return nil end
        if depth <= 0 or x < 0 or x > w or y < 0 or y > h then return nil end
        return x, y
    end
    -- suppressed: pause menu, Escape or a cinematic is up; hide until it clears.
    function arrows.Update(suppressed)
        if suppressed then
            if built and not hidden then call("HideOverlay", P .. "Overlay"); hidden = true end
            return
        end
        if hidden then call("ShowOverlay", P .. "Overlay"); hidden = false end
        local now = d.time()
        if now >= nextRefresh then
            refresh(now)
            if count == 0 and built then arrows.Destroy(); return end
        end
        if count == 0 then return end
        if not built then
            -- A failed build (name clash, missing API) retries every 2 s, not every frame.
            if now < retryAt then return end
            if not build() then retryAt = now + 2; return end
        end
        -- Stock markers (PDA MARKERS / HOST MARKER) draw a name label there: go above it.
        local c = d.comms()
        local labels = c and (c.MarkersOn and c.MarkersOn() or c.HostMarkerOn and c.HostMarkerOn())
        local lift = gap + (labels and math.floor(h * 0.055) or 0)
        local players = d.coop.GetPlayers()
        local width = math.max(2, math.floor(size * M.Width(now) + 0.5))
        for i = 1, MAX_ARROWS do
            local p = i <= count and players[ids[i]] or nil
            local x, y
            if p and p.handle and d.valid(p.handle) then x, y = project(p.handle) end
            if x then
                call("SetOverlayDimensions", P .. i, width, size)
                call("SetOverlayPosition", P .. i, math.floor(x - width / 2 + 0.5), math.floor(y - lift - size + 0.5))
            end
            show(i, x ~= nil)
        end
    end
    function arrows.IsShown() return built end
    return arrows
end
return M
