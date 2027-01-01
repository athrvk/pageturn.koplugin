-- One screen update at a time, checked against a made-up screen. Plain LuaJIT: luajit pacer.lua <plugin folder>
local Pacer = dofile(arg[1] .. "/pacer.lua")
local fails, clock = 0, 0
local function check(name, ok, extra) if not ok then fails = fails + 1 end print((ok and "PASS " or "FAIL ") .. name .. (extra and " [" .. tostring(extra) .. "]" or "")) end
local PAGE, BOX = { w = 100, h = 200 }, { x = 10, y = 20, w = 30, h = 40 }
-- wait_ms: how long each wait takes
local function screen(wait_ms)
    local s = { calls = {}, mech_wait_update_complete = function() end, bb = {} }
    local function log(name) return function(_, x, y, w, h) s.calls[#s.calls + 1] = name; s.last = { x, y, w, h } end end
    s.refreshA2, s.refreshFast = log("a2"), log("fast")
    s.refreshWaitForLast = function() s.calls[#s.calls + 1] = "wait"; clock = clock + wait_ms end
    s.bb.blitFrom = function(_, src, dx, dy, sx, sy, w, h) s.calls[#s.calls + 1] = "blit"; s.blit = { dx, dy, sx, sy, w, h } end
    return s
end
local function now() return clock end
local function run(wait_ms, steps, gap)
    local s = screen(wait_ms); local p = Pacer.new(s, now)
    p:ink(PAGE)
    for _ = 1, steps do clock = clock + (gap or 5); p:step(PAGE, BOX) end
    p:settle()
    return p, s
end
local p, s = run(120, 2)
check("each update waits for the one before", table.concat(s.calls, " ") == "blit fast wait blit a2 wait blit a2 wait", table.concat(s.calls, " "))
check("only the changed box is copied and sent", table.concat(s.blit, ",") == "10,20,10,20,30,40" and table.concat(s.last, ",") == "10,20,30,40")
s = screen(120); p = Pacer.new(s, now); p:step(PAGE, { x = 0, y = 0, w = 0, h = 0 })
check("an empty box sends nothing", #s.calls == 0)
s = screen(120); s.mech_wait_update_complete = nil
check("no way to wait: not usable", not Pacer.new(s, now):usable())
for _, c in ipairs{ { "waits that return at once: not usable", 2, 3, 5, false }, { "slow waits: usable", 120, 20, 5, true },
    { "two short waits prove nothing", 2, 1, 5, true }, { "short waits after a long pause prove nothing", 2, 9, 200, true } } do
    check(c[1], run(c[2], c[3], c[4]):usable() == c[5])
end
-- PocketBook: its own wait instead of KOReader's, which does nothing there
for _, c in ipairs{ { "PocketBook: its wait is used", 180, 180 }, { "PocketBook: a wait that returns at once still gives the screen time", 0, 100 } } do
    local slept = 0
    s = screen(0); s.mech_wait_update_complete = nil
    p = Pacer.new(s, now, { wait = function() clock = clock + c[2] end, sleep = function(t) slept = slept + t; clock = clock + t end })
    local from = clock; for _ = 1, 5 do p:step(PAGE, BOX) end; p:settle()
    local n, middle = p:report()
    check(c[1], p:usable() and clock - from == 5 * c[3] and n == 5 and middle == c[2] and not table.concat(s.calls, " "):find("wait"), clock - from)
end
os.exit(fails == 0 and 0 or 1)
