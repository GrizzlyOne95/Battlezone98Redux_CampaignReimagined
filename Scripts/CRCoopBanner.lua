-- Co-op banner: one large centred title with a smaller line under it, upper middle of
-- the screen, for events a player must not miss (LAST LIFE, a unit handed to you, a ride
-- on its way). An Ogre overlay built from EXU calls, like CRCoopTeamStrip, instead of
-- BZP's MakeExplosion sprites. Display only, local, never saved. A notice of lower
-- priority does not replace a higher one still showing. The text fades over its last
-- FADE seconds. Every EXU call is pcall-guarded: without the overlay API it shows nothing.
local M = {}
local FADE = 0.6
local PIXELS = 1 -- exu.OVERLAY_METRICS.PIXELS
-- kind -> title colour and priority (higher wins while both would show).
M.KINDS = {
    info = { color = { 0.75, 0.92, 1.0 }, priority = 1 },
    good = { color = { 0.55, 1.0, 0.55 }, priority = 2 },
    warn = { color = { 1.0, 0.8, 0.3 }, priority = 3 },
    danger = { color = { 1.0, 0.3, 0.22 }, priority = 4 },
}
local SUB = { 0.9, 0.9, 0.9 }

-- d.prefix, d.top (fraction of screen height) and d.titleScale (fraction of
-- the default title size) let a second instance draw a smaller line elsewhere.
function M.Create(d)
    local P = d.prefix or "CR/CoopBanner/"
    local banner, built, current, hidden = {}, false, nil, false
    local function call(fn, ...)
        local exu = d.exu
        if type(exu) ~= "table" or type(exu[fn]) ~= "function" then return false end
        local ok, result = pcall(exu[fn], ...)
        return ok and result ~= false
    end
    local function destroy()
        call("HideOverlay", P .. "Overlay")
        for _, t in ipairs({ "Title", "Sub" }) do
            call("RemoveOverlayElementChild", P .. "Root", P .. t)
            call("DestroyOverlayElement", P .. t)
        end
        call("RemoveOverlay2D", P .. "Overlay", P .. "Root")
        call("DestroyOverlayElement", P .. "Root")
        call("DestroyOverlay", P .. "Overlay")
        built = false
    end
    -- Built at the current resolution on every notice (notices are rare).
    local function build()
        local exu = d.exu
        if type(exu) ~= "table" or exu.isStub then return false end
        destroy()
        local w, h = 1280, 720
        if type(exu.GetGameResolution) == "function" then
            local ok, rw, rh = pcall(exu.GetGameResolution)
            if ok and type(rw) == "number" and type(rh) == "number" and rw > 0 and rh > 0 then w, h = rw, rh end
        end
        local big = math.max(12, math.min(72, h * 0.05 * (d.titleScale or 1)))
        local small = math.max(12, math.min(32, h * 0.024))
        local px = (exu.OVERLAY_METRICS and exu.OVERLAY_METRICS.PIXELS) or PIXELS
        local width = w * 0.6
        local ok = call("CreateOverlay", P .. "Overlay")
            and call("CreateOverlayElement", "Panel", P .. "Root")
            and call("AddOverlay2D", P .. "Overlay", P .. "Root")
            and call("SetOverlayZOrder", P .. "Overlay", 505)
            and call("SetOverlayMetricsMode", P .. "Root", px)
        if ok then
            call("SetOverlayPosition", P .. "Root", (w - width) / 2, h * (d.top or 0.2))
            call("SetOverlayDimensions", P .. "Root", width, big * 1.3 + small * 1.4)
            for _, row in ipairs({ { "Title", 0, big }, { "Sub", big * 1.3, small } }) do
                local t = P .. row[1]
                ok = call("CreateOverlayElement", "TextArea", t)
                    and call("AddOverlayElementChild", P .. "Root", t)
                    and call("SetOverlayMetricsMode", t, px)
                    and call("SetOverlayTextFont", t, "CRBZoneOverlayFont")
                if not ok then break end
                -- D3D11 cannot draw the image font's fixed-function material (see SXOverlay).
                call("SetOverlayMaterial", t, "CR_OverlayFont")
                call("SetOverlayParameter", t, "alignment", "center")
                -- Centred text is positioned by its centre line.
                call("SetOverlayPosition", t, width / 2, row[2])
                call("SetOverlayDimensions", t, width, row[3] * 1.3)
                call("SetOverlayTextCharHeight", t, row[3])
                -- Text areas start hidden; the root's Show does not show children.
                call("ShowOverlayElement", t)
            end
        end
        if not ok then destroy(); return false end
        call("ShowOverlayElement", P .. "Root")
        call("ShowOverlay", P .. "Overlay")
        built = true
        return true
    end
    local function paint(alpha)
        local c = current
        local col = (M.KINDS[c.kind] or M.KINDS.info).color
        call("SetOverlayTextColor", P .. "Title", col[1], col[2], col[3], alpha)
        call("SetOverlayTextColor", P .. "Sub", SUB[1], SUB[2], SUB[3], alpha * 0.9)
    end
    -- Show a notice. Returns false when a higher-priority one is still up.
    function banner.Show(title, sub, kind, seconds)
        local now = d.time()
        local k = M.KINDS[kind] and kind or "info"
        if current and now < current.untilTime and M.KINDS[current.kind].priority > M.KINDS[k].priority then
            return false
        end
        current = { title = tostring(title or ""), sub = tostring(sub or ""), kind = k,
            untilTime = now + (seconds or 3) }
        if not build() then current = nil; return false end
        call("SetOverlayCaption", P .. "Title", current.title)
        call("SetOverlayCaption", P .. "Sub", current.sub)
        paint(1)
        if hidden then call("HideOverlay", P .. "Overlay") end
        return true
    end
    -- suppressed: pause menu, Escape or a cinematic is up; hide until it clears.
    function banner.Update(suppressed)
        if not built or not current then return end
        if suppressed then
            if not hidden then call("HideOverlay", P .. "Overlay"); hidden = true end
            return
        end
        if hidden then call("ShowOverlay", P .. "Overlay"); hidden = false end
        local left = current.untilTime - d.time()
        if left <= 0 then
            banner.Destroy()
        elseif left < FADE then
            paint(left / FADE)
        end
    end
    function banner.Destroy()
        destroy()
        current, hidden = nil, false
    end
    function banner.Current() return current end
    return banner
end
return M
