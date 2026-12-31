-- Shared by the emulator tests: dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui) ... end)
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local T = { fails = 0 }
local function out(...) io.stdout:write(table.concat({ ... }, " "), "\n"); io.stdout:flush() end
function T.note(...) out("NOTE", ...) end
function T.check(name, ok, extra)
    if not ok then T.fails = T.fails + 1 end
    out(ok and "PASS" or "FAIL", name, extra ~= nil and "[" .. tostring(extra) .. "]" or "")
end
function T.repaint(ui) UIManager:setDirty(ui.dialog, "partial"); UIManager:forceRePaint() end
function T.copy(bb, w, h)
    local Blitbuffer = require("ffi/blitbuffer")
    local c = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8, nil, w, w)
    c:blitFrom(bb, 0, 0, 0, 0, w, h)
    return c
end
-- Pixels that differ between two pictures in rows y1 .. y2-1
function T.differ(a, b, w, y1, y2)
    a, b = T.copy(a, w, y2), T.copy(b, w, y2)
    local p, q, n = ffi.cast("uint8_t*", a.data), ffi.cast("uint8_t*", b.data), 0
    for i = y1 * w, y2 * w - 1 do if p[i] ~= q[i] then n = n + 1 end end
    a:free(); b:free()
    return n
end
-- Waits by yielding to KOReader's own loop, so tests can be written top to bottom
function T.sleep(s) UIManager:scheduleIn(s, function() T.resume() end); coroutine.yield() end
-- A finger, fed in where the touch screen's driver would, with its own times: like on a Kindle, positions queue up while the
-- screen is busy, and KOReader's own input loop, gestures and zones do the rest
local Device = require("device")
local time = require("ui/time")
local C = ffi.C
local queue, trail = {}, {}
local function put(at, slot, id, x, y)
    queue[#queue + 1] = { at = at, slot = slot, id = id, x = math.floor(x), y = math.floor(y) }
    table.sort(queue, function(a, b) return a.at < b.at end)
end
local real_wait = Device.input.input.waitForEvent
Device.input.input.waitForEvent = function(sec, usec)
    local now = time.now()
    local limit = sec and sec * 1000000 + usec
    if queue[1] then
        local due = math.max(0, time.to_us(queue[1].at - now))
        if not limit or due <= limit then
            if due > 0 then real_wait(0, due) end
            local evs, till = {}, time.now()
            while queue[1] and queue[1].at <= till do
                local q = table.remove(queue, 1)
                local s, us = time.split_s_us(q.at)
                if q.key then evs[#evs + 1] = { type = C.EV_KEY, code = q.key, value = q.value, time = { sec = s, usec = us } } else for _, e in ipairs{ { C.EV_ABS, C.ABS_MT_SLOT, q.slot }, { C.EV_ABS, C.ABS_MT_TRACKING_ID, q.id }, { C.EV_ABS, C.ABS_MT_POSITION_X, q.x },
                    { C.EV_ABS, C.ABS_MT_POSITION_Y, q.y }, { C.EV_SYN, C.SYN_REPORT, 0 } } do
                    evs[#evs + 1] = { type = e[1], code = e[2], value = e[3], time = { sec = s, usec = us } }
                end end
            end
            if evs[1] then return true, evs end
            return false, C.ETIME
        end
    end
    return real_wait(sec, usec)
end
-- PDFs and comics open in continuous view: one whole page at a time, please
function T.page_view(ui)
    local Event = require("ui/event")
    ui:handleEvent(Event:new("SetScrollMode", false)); ui:handleEvent(Event:new("SetZoomMode", "page")); T.closeAll(ui)
end
function T.touch(slot, id, x, y) put(time.now(), slot, id, x, y) end
-- A button by KOReader's name for it, held for ms: like on a Kobo it repeats every 80 ms after 400
function T.key(name, ms)
    local code
    for k, v in pairs(Device.input.event_map) do if v == name then code = k end end
    local at = time.now()
    for t = 0, ms or 50, 80 do if t == 0 or t >= 400 then queue[#queue + 1] = { at = at + time.ms(t), key = code, value = t == 0 and 1 or 2 } end end
    queue[#queue + 1] = { at = at + time.ms(ms or 50), key = code, value = 0 }
    table.sort(queue, function(a, b) return a.at < b.at end)
    T.sleep(((ms or 50) + 5) / 1000)
end
function T.tap(x, y) put(time.now(), 0, 1, x, y); put(time.now() + time.ms(40), 0, -1, x, y); T.sleep(.045) end
-- Drags through a list of points { x, y, ms from the one before }, 80 positions a second
function T.drag(points, keep)
    local at = time.now()
    trail = {}
    put(at, 0, 1, points[1][1], points[1][2])
    for i = 2, #points do
        local a, b = points[i - 1], points[i]
        for t = 12.5, b[3], 12.5 do
            local k = t / b[3]
            local x = a[1] + (b[1] - a[1]) * k
            put(at + time.ms(t), 0, 1, x, a[2] + (b[2] - a[2]) * k)
            trail[#trail + 1] = { at + time.ms(t), x }
        end
        at = at + time.ms(b[3])
    end
    if not keep then put(at + time.ms(1), 0, -1, points[#points][1], points[#points][2]) end
    while time.now() < at + time.ms(2) do T.sleep(.01) end
end
-- Where the finger of the last drag is right now
function T.finger()
    local x
    for _, p in ipairs(trail) do if p[1] <= time.now() then x = p[2] end end
    return x
end
-- The emulator's screen is instant: pretend that it takes this long
function T.slow_screen(ms)
    pcall(ffi.cdef, "int usleep(unsigned int);")
    local Screen = Device.screen
    Screen.mech_wait_update_complete = function() end
    Screen.refreshWaitForLast = function() ffi.C.usleep(ms * 1000) end
end
function T.busy(ms) pcall(ffi.cdef, "int usleep(unsigned int);"); ffi.C.usleep(ms * 1000) end
function T.closeAll(ui)
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i] and UIManager._window_stack[i].widget
        if w and w ~= ui and w ~= ui.dialog then UIManager:close(w) end
    end
end
function T.shot(name) require("device").screen:shot(os.getenv("SHOTS") .. "/" .. name .. ".png") end
return function(body)
    local co = coroutine.create(function()
        T.sleep(2.5)
        local ui = require("apps/reader/readerui").instance
        for i = #UIManager._window_stack, 1, -1 do -- close start-up pop-ups
            local w = UIManager._window_stack[i].widget
            if w ~= ui and w ~= ui.dialog then UIManager:close(w) end
        end
        T.sleep(.2)
        if os.getenv("COLUMNS") == "2" then -- two pages side by side
            T.check("two columns", ui.document:getVisiblePageCount() == 2)
        end
        body(T, ui)
        out("DONE fails:", T.fails)
        os.exit(T.fails == 0 and 0 or 1)
    end)
    function T.resume()
        local ok, err = coroutine.resume(co)
        if not ok then out("FAIL stopped:", tostring(err), debug.traceback(co)); os.exit(1) end
    end
    UIManager:nextTick(T.resume)
end
