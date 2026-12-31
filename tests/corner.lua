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
    local m = Corner.new(w, h, first[2], first[3], 0, { hold = o.hold or 500, mm = MM, tip = o.tip, stuck = o.stuck })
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
    for _, c in ipairs{ -- what the finger does, what is expected, how the page was folded; hold time; no page after this one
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
        { "folded: a quick swipe turns", { { .75, .1 }, { .3, .12, 150 } }, "turn", old },
        { "folded: touched and left as it is", { { .75, .1 }, { .72, .12, 300 } }, "back", old },
    } do
        local how, keep, jump, bad, px = pull(w, h, path(w, h, c[2]), { tip = c[4], hold = c[5], stuck = c[6] })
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
os.exit(fails == 0 and 0 or 1)
