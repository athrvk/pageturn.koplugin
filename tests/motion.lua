-- How the page answers the finger. Plain LuaJIT: unit.sh motion
local Motion = dofile(arg[1] .. "/motion.lua")
local fails = 0
local function check(name, ok, extra) if not ok then fails = fails + 1 end print((ok and "PASS " or "FAIL ") .. name .. (extra and " [" .. tostring(extra) .. "]" or "")) end
for _, size in ipairs{ { 1236, 1648 }, { 1072, 1448 }, { 1648, 1236 } } do
    local w, h = size[1], size[2]
    local ok_range = true
    local function tick(m, t) local p, moved, done = m:tick(t); if p.px < -w or p.px > w then ok_range = false end return p, moved, done end
    -- finger from x0 to x1 (in page widths) in ms, optionally back to x2 in the same time again. Gives end, largest r, tilt
    local function drag(x0, x1, ms, x2, dir, y0, y1)
        y0, y1 = (y0 or .5) * h, (y1 or y0 or .5) * h
        local m, r, tan = Motion.new(w, h, dir or 1, x0 * w, y0, 0), 0, 0
        for t = 12, ms, 12 do
            m:move((x0 + (x1 - x0) * t / ms) * w, y0 + (y1 - y0) * t / ms, t, t)
            if t % 36 == 0 then local p = tick(m, t); r, tan = math.max(r, p.r), p.tan end
        end
        if x2 then for t = 12, ms, 12 do m:move((x1 + (x2 - x1) * t / ms) * w, y1, ms + t, ms + t); tick(m, ms + t) end end
        local e = x2 and 2 * ms or ms
        local what, t = m:release(e), e
        local p, _, done
        repeat t = t + 5; p, _, done = tick(m, t); r = math.max(r, p.r) until done or t > e + 3000
        return what, r, tan, t - e, p.px
    end
    for _, c in ipairs{
        { "slow drag past the middle turns", { .92, .42, 900 }, "turn", -w },
        { "short drag falls back", { .92, .80, 400 }, "back", w },
        { "flick turns", { .85, .60, 60 }, "turn", -w },
        { "dragged out and back falls back", { .92, .50, 300, .90 }, "back", w },
        { "drag right brings the page back", { .05, .70, 700, nil, -1 }, "turn", w },
        { "short drag right falls back", { .05, .15, 400, nil, -1 }, "back", -w } } do
        local what, _, _, _, px = drag(unpack(c[2], 1, 5))
        check(c[1], what == c[3] and px == c[4], what .. " " .. px)
    end
    -- two pages side by side: 0 is the middle, and a finger may start on the page the sheet will land on
    check("a small pull from the other page falls back", (drag(-.5, -.58, 600)) == "back")
    check("a real pull from there turns", (drag(-.5, -.75, 500)) == "turn")
    -- ordinary short swipes, in pixels of a 300 dpi page 1236 wide; real fingers slow down before they lift
    for _, c in ipairs{ { 200, 150, false, "turn" }, { 150, 200, false, "turn" }, { 250, 200, true, "turn" }, { 120, 100, false, "turn" }, { 350, 250, true, "turn" },
        { 150, 700, false, "back" }, { 250, 1200, true, "back" } } do
        for _, dir in ipairs{ 1, -1 } do
            local m = Motion.new(w, h, dir, dir > 0 and .8 * w or .2 * w, h / 2, 0)
            for t = 12.5, c[2], 12.5 do
                local k = t / c[2]; if c[3] then k = 1 - (1 - k) ^ 2 end
                m:move((dir > 0 and .8 or .2) * w - dir * c[1] / 1236 * w * k, h / 2, t, t)
            end
            local got = m:release(c[2] + 2)
            check(("swipe of %d px in %d ms%s, %s"):format(c[1], c[2], c[3] and ", slowing down" or "", dir > 0 and "left" or "right"), got == c[4], got)
        end
    end
    local _, slow = drag(.92, .30, 2000); local _, fast = drag(.95, .05, 260)
    check("slow is tight, fast is wide", slow < .11 * w and fast > .18 * w, ("%.3f %.3f"):format(slow / w, fast / w))
    local _, _, low = drag(.92, .5, 700, nil, 1, .95); local _, _, mid = drag(.92, .5, 700, nil, 1, .5); local _, _, up = drag(.92, .5, 700, nil, 1, .5, .2)
    check("a corner and an upward drag tilt the page, the middle does not", low > .1 and up > .1 and math.abs(mid) < .01, ("%.2f %.2f %.2f"):format(low, up, mid))
    local m = Motion.new(w, h, 1, .9 * w, h / 2, 0); m:move(.8 * w, h / 2, 10, 10); m:cancel()
    local t, done, p = 10, false, nil; repeat t = t + 5; p, _, done = tick(m, t) until done or t > 3000
    check("cancelled: falls back", p.px == w)
    m = Motion.new(w, h, 1, .92 * w, h / 2, 0); m:move(.87 * w, h / 2, 60, 60); p = tick(m, 60)
    check("already lifted in the first picture", p.px < .97 * w and p.r > 0, p.px / w)
    -- the same flick, but its positions arrive in one burst after a slow screen update
    m = Motion.new(w, h, 1, .9 * w, h / 2, 0); for k = 1, 6 do m:move((.9 - .04 * k) * w, h / 2, k * 12, 200) end
    check("a flick that arrives in a burst is still a flick", m:release(75) == "turn")
    local _, _, _, ms = drag(.98, .88, 25)
    check("a full flick takes about 0.8 s", math.abs(ms - 780) <= 50, ms)
    check("page never leaves -w..w", ok_range)
end
os.exit(fails == 0 and 0 or 1)
