-- A finger pulls the corner of the page. Plain LuaJIT: unit.sh corner
local Corner = dofile(arg[1] .. "/corner.lua")
local here = arg[0]:match("^(.*/)")
local fails = 0
local function check(name, ok, extra) if not ok then fails = fails + 1 end print((ok and "PASS " or "FAIL ") .. name .. (extra and " [" .. tostring(extra) .. "]" or "")) end
local MM = 300 / 25.4
-- Lets a finger go along points { ms, x, y }, with a picture every 100 ms. Like a touch chip, points say nothing while it rests.
-- Gives the end, the fold that stays, and the largest change of the shape between two pictures
local function pull(w, h, points, o)
    o = o or {}
    local first, last = points[1], points[#points]
    local m = Corner.new(w, h, first[2], first[3], 0, { hold = o.hold or 500, mm = MM, tip = o.tip, stuck = o.stuck, own = o.own })
    local i, before, jump, bad = 2, nil, 0, false
    local function look(t)
        local p, _, done = m:tick(t)
        if p.px ~= p.px or p.tan ~= p.tan or p.r ~= p.r or p.px > w or p.px < -w or p.r < 1 then bad = true end
        local at = { p.px, -p.tan * (w - p.px) } -- where the corner is
        if before then jump = math.max(jump, math.abs(at[1] - before[1]) / w, math.abs(at[2] - before[2]) / h) end
        before = at
        return p, done
    end
    for t = 0, last[1], 10 do
        while points[i] and points[i][1] <= t do m:move(points[i][2], points[i][3], points[i][1], t); i = i + 1 end
        if t % 100 == 0 and t > 0 then look(t) end
    end
    while points[i] do m:move(points[i][2], points[i][3], points[i][1], last[1]); i = i + 1 end
    local how, t, p, done = m:release(last[1]), last[1], nil, false
    if how ~= "fold" then repeat t = t + 100; p, done = look(t) until done or t > last[1] + 3000 end
    return how, m.keep, jump, bad, p and p.px
end
-- Points on straight lines through { x, y, ms from the one before } (parts of the page); a pause gives no points
local function path(w, h, list)
    local res, t = { { 0, list[1][1] * w, list[1][2] * h } }, 0
    for i = 2, #list do
        local a, b = list[i - 1], list[i]
        if a[1] ~= b[1] or a[2] ~= b[2] then
            for k = 12, b[3], 12 do res[#res + 1] = { t + k, (a[1] + (b[1] - a[1]) * k / b[3]) * w, (a[2] + (b[2] - a[2]) * k / b[3]) * h } end
            res[#res + 1] = { t + b[3], b[1] * w, b[2] * h }
        end
        t = t + b[3]
    end
    res[#res + 1] = { t, list[#list][1] * w, list[#list][2] * h }
    return res
end

for _, size in ipairs{ { 1236, 1648 }, { 824, 1236 } } do -- a page, and one of two side by side
    local w, h = unpack(size)
    local old = { x = .3 * w, y = .3 * w }
    for _, c in ipairs{ -- what the finger does, what is expected, how the page was folded; hold time; no page after this one; the fold was grabbed
        { "pull in, hold", { { .95, .05 }, { .7, .2, 500 }, { .7, .2, 700 } }, "fold" },
        { "the same, shorter than the hold time", { { .95, .05 }, { .7, .2, 500 }, { .7, .2, 300 } }, "back" },
        { "the same with a short hold time", { { .95, .05 }, { .7, .2, 500 }, { .7, .2, 350 } }, "fold", nil, 300 },
        { "hold, then carry on over the page", { { .95, .05 }, { .7, .2, 500 }, { .7, .2, 700 }, { .1, .3, 500 } }, "turn" },
        { "hold, go on, hold again", { { .95, .05 }, { .8, .1, 400 }, { .8, .1, 700 }, { .6, .25, 400 }, { .6, .25, 700 } }, "fold" },
        { "hold, then back to the start", { { .95, .05 }, { .7, .2, 500 }, { .7, .2, 700 }, { .95, .05, 500 } }, "back" },
        { "straight sideways and hold", { { .95, .2 }, { .7, .2, 500 }, { .7, .2, 700 } }, "back" },
        { "a tiny pull and hold", { { .95, .05 }, { .94, .055, 200 }, { .94, .055, 700 } }, "back" },
        { "too far for a fold, hold", { { .95, .05 }, { .1, .2, 700 }, { .1, .2, 700 } }, "turn" },
        { "a quick swipe", { { .95, .1 }, { .5, .15, 150 } }, "turn" },
        { "a quick swipe on the last page", { { .95, .1 }, { .5, .15, 150 } }, "back", nil, nil, true },
        { "a fold on the last page", { { .95, .05 }, { .7, .2, 500 }, { .7, .2, 700 } }, "fold", nil, nil, true },
        { "folded: pulled in and held is a larger fold", { { .75, .1 }, { .6, .2, 500 }, { .6, .2, 700 } }, "fold", old },
        { "folded: out a little is a smaller fold, without a hold", { { .7, .2 }, { .8, .12, 600 } }, "fold", old },
        { "folded: all the way out is flat", { { .7, .2 }, { .99, .01, 900 } }, "fold", old },
        { "folded: out until a sliver is left is flat", { { .7, .2 }, { .99, .045, 900 } }, "fold", old },
        { "folded: a short quick stroke up and out", { { .95, .05 }, { .99, .01, 120 } }, "back", old },
        { "folded: a quick steep one", { { .9, .15 }, { .91, .02, 100 } }, "back", old },
        { "folded: a long quick one", { { .7, .3 }, { .95, .05, 190 } }, "back", old },
        { "folded: slowly sideways, off the page", { { .7, .1 }, { .99, .09, 900 } }, "back", old },
        { "straight down from the top edge and hold", { { .7, .01 }, { .67, .12, 600 }, { .67, .12, 700 } }, "back" },
        { "grabbed: a quick swipe out is flat", { { .8, .1 }, { .95, .02, 120 } }, "fold", old, nil, nil, true },
        { "grabbed: a quick sideways one too is flat", { { .8, .1 }, { .97, .1, 150 } }, "fold", old, nil, nil, true },
        { "grabbed: slowly nearly out is flat", { { .72, .15 }, { .97, .01, 800 } }, "fold", old, nil, nil, true },
        { "grabbed: out a little is a smaller fold", { { .7, .2 }, { .77, .14, 600 } }, "fold", old, nil, nil, true },
        { "grabbed: in and held is a larger fold", { { .75, .1 }, { .6, .2, 500 }, { .6, .2, 700 } }, "fold", old, nil, nil, true },
        { "grabbed: a quick swipe over the page", { { .75, .1 }, { .3, .12, 150 } }, "back", old, nil, nil, true },
        { "grabbed: a long slow one", { { .75, .1 }, { .1, .2, 900 } }, "back", old, nil, nil, true },
        { "folded: a quick swipe turns", { { .75, .1 }, { .3, .12, 150 } }, "turn", old },
        { "folded: touched and left as it is", { { .75, .1 }, { .72, .12, 300 } }, "back", old },
    } do
        local how, keep, jump, bad, px = pull(w, h, path(w, h, c[2]), { tip = c[4], hold = c[5], stuck = c[6], own = c[7] })
        local ok = how == c[3] and not bad
        if c[1]:find("larger") then ok = ok and keep.x > old.x and keep.y > old.y end
        if c[1]:find("smaller") then ok = ok and keep.x < old.x and keep.y < old.y end
        if c[1]:find("flat") then ok = ok and keep == nil end
        if how ~= "fold" then ok = ok and math.abs(px - (how == "turn" and -w or w - (c[4] and old.x or 0))) < 1 end
        check(c[1], ok, ("%s, moves %d %% at once"):format(how, jump * 100))
    end
    local _, a = pull(w, h, path(w, h, { { .95, .05 }, { .7, .2, 500 }, { .7, .2, 700 } }))
    check("the corner went as far as the finger", math.abs(a.x - .25 * w) < 2 and math.abs(a.y - .15 * h) < 2, ("%d %d"):format(a.x, a.y))
end

-- 14 pulls by one person on a Kindle Paperwhite 11: { ms, x, y }, last one the end
local n, ends = 0, ""
for line in io.lines(here .. "pulls.txt") do
    local kind, points = line:match("^%S+"), {}
    for t, x, y in line:gmatch("(%d+),(%d+),(%d+)") do points[#points + 1] = { tonumber(t), tonumber(x), tonumber(y) } end
    local how, _, jump, bad = pull(1236, 1648, points)
    n = n + 1
    ends = ends .. how:sub(1, 1)
    print(("NOTE %d %s: %s, moves %d %% at once%s"):format(n, kind, how, jump * 100, bad and ", BAD" or ""))
end
check("real pulls: the 8 that were held for half a second fold, page swipes turn", ends == "bbffbffffffttt", ends)

-- A page that is folded has no paper at that corner when it turns. Page a is 100 there, 200 elsewhere; page b is 150
local ffi = require("ffi")
local Curl = dofile(arg[1] .. "/curl.lua")
for _, c in ipairs{ { "one page", false, false }, { "to the right", false, true }, { "two pages", true, false }, { "two pages, back", true, true } } do
    local W, H, tip = c[2] and 1200 or 600, 800, { x = 120, y = 90 }
    local w, zero = 600, c[3] and 599 or (c[2] and 600 or 0)
    local s, l = c[3] and -1 or 1, 150
    local function gap(x, y) return x < w and ((w - x) * tip.x + y * tip.y) / l < l / 2 end -- nearer to the corner than the bend is
    local a, b = ffi.new("uint8_t[?]", W * H, 200), ffi.new("uint8_t[?]", W * H, 150)
    ffi.fill(a, W * H, 200); ffi.fill(b, W * H, 150)
    for y = 0, H - 1 do for x = 0, w - 1 do if gap(x, y) then a[y * W + zero + s * x] = 100 end end end
    local function draw(cut, px, tan, detail, r) -- r: lifted by the bottom corner
        local out = ffi.new("uint8_t[?]", W * H)
        local curl = Curl.new(W, H, out, c[2]); curl.detail = detail or "low"
        curl:setPages(a, b, false, c[3], cut); curl:paper(px, r and H - 100 or 0, r or 40, tan)
        return out, curl
    end
    local risen, stray = 0, 0
    for _, at in ipairs{ { 570, 0 }, { 500, .1 }, { 420, -.2 }, { 300, .3 }, { 60, 0 }, { -200, .1 }, { 250, .3, 60 }, { 350, .25, 60 }, { 420, .4, 90 } } do
        local out, curl = draw(tip, at[1], at[2], nil, at[3])
        local shaded = draw(tip, at[1], at[2], "medium", at[3])
        for y = 2, H - 1 do
            local paper = 0 -- the shadow on the next page is never far from the paper
            for x = curl.t0[y], w - 1 do
                local o = y * W + zero + s * x
                if out[o] ~= 150 then paper = x elseif shaded[o] == 0 and x > paper + curl.shadow + 4 then stray = stray + 1 end
            end
        end
        for y = 0, H - 1 do
            for x = curl.t0[y], curl.t2[y] - 1 do if out[y * W + zero + s * x] == 100 then risen = risen + 1 end end
        end
    end
    check("a folded page turns, " .. c[1] .. ": the shadow follows the paper", stray == 0, stray)
    local whole, cut = draw(nil, 200, 0), draw(tip, 200, 0) -- turned over so far that all of the corner lies flat on its back
    local less, area = 0, (l * l / 2 / tip.x) * (l * l / 2 / tip.y) / 2
    for i = 0, W * H - 1 do if whole[i] == 255 and cut[i] ~= 255 then less = less + 1 end end
    check("a folded page turns, " .. c[1] .. ": nothing is drawn where the corner was", risen == 0, risen)
    check("a folded page turns, " .. c[1] .. ": its back lacks the corner", math.abs(less - area) < .06 * area, ("%d of %d"):format(less, area))
end
-- A corner pulled in any direction, also far more down than in: the part that lies over is as large as the triangle that is missing, and
-- nothing is drawn below it
for _, c in ipairs{ { "one page", 1236, false, false }, { "to the right", 1236, false, true }, { "two pages", 1648, true, false } } do
    local W, H, bad = c[2], 1648, ""
    local w, zero = c[3] and W / 2 or W, c[4] and W - 1 or (c[3] and W / 2 or 0)
    local a, b, out = ffi.new("uint8_t[?]", W * H), ffi.new("uint8_t[?]", W * H), ffi.new("uint8_t[?]", W * H)
    ffi.fill(a, W * H, 200); ffi.fill(b, W * H, 150)
    for _, angle in ipairs{ 10, 30, 43, 45, 47, 60, 75, 79 } do
        local l, t = .28 * w, math.rad(angle)
        local x, y = l * math.cos(t), l * math.sin(t)
        local side = l * l / 2 / y
        local curl = Curl.new(W, H, out, c[3]); curl.detail = "low"
        curl:setPages(a, b, false, c[4]); curl:paper(w - x, 0, 4, -y / x)
        local over, below, area = 0, 0, l * l / 2 / x * math.min(side, H) / 2
        if side > H then area = area * (1 - (1 - H / side) ^ 2) * side / H end
        for i = 0, H - 1 do for j = 0, W - 1 do
            local v = out[i * W + j]
            if v == 255 or v == 0 then over = over + 1; if i > math.max(side, y) + 40 then below = below + 1 end end
        end end
        if math.abs(over - area) > .08 * area + 2500 or below > 0 then bad = bad .. (" %d degrees: %d of %d, %d below"):format(angle, over, area, below) end
    end
    check("a corner pulled in any direction, " .. c[1], bad == "", bad)
end
os.exit(fails == 0 and 0 or 1)
