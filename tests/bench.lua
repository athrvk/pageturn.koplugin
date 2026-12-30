-- unit.sh bench: speed, sameness and memory safety of curl.lua. BENCH_OUT=<dir> also writes three pictures.
local ffi = require("ffi")
require("jit.opt").start("maxmcode=64") -- as little room for compiled code as on a Kindle
local Curl, outdir = dofile(arg[1] .. "/curl.lua"), os.getenv("BENCH_OUT")
ffi.cdef[[typedef struct { long s, us; } tv; int gettimeofday(tv *, void *); int memcmp(const void *, const void *, size_t);]]
local tv, fails = ffi.new("tv"), 0
local function check(name, ok, extra) if not ok then fails = fails + 1 end print((ok and "PASS " or "FAIL ") .. name .. (extra and " [" .. tostring(extra) .. "]" or "")) end
local function ms() ffi.C.gettimeofday(tv, nil); return tonumber(tv.s) * 1000 + tonumber(tv.us) / 1000 end
local G = 4096
local LEVELS = { "high", "medium", "low", "zero" }
for _, size in ipairs{ { 1236, 1648 }, { 1648, 1236 }, { 758, 1024 }, { 1264, 1680 } } do
    local W, H = size[1], size[2]
    local function buf() local raw = ffi.new("uint8_t[?]", W * H + 2 * G); ffi.fill(raw, W * H + 2 * G, 77); return raw, raw + G end
    local function page(seed) -- letter-like marks
        local raw, p = buf(); ffi.fill(p, W * H, 255); math.randomseed(seed)
        for ly = 100, H - 120, 65 do local x = 100
            while x < W - 130 do
                local cw = math.random(14, 30)
                if math.random() > 0.17 then
                    for y = ly, ly + 34 do for k = 0, 4 do p[y * W + x + k] = 0; p[y * W + x + cw - 6 + k] = 0 end end
                    for x2 = x, x + cw - 2 do for k = 0, 3 do p[(ly + 14 + k) * W + x2] = 0 end end
                end
                x = x + cw + 6
            end end
        return raw, p
    end
    local ra, a = page(1); local rb, b = page(2); local ro, out = buf()
    local c = Curl.new(W, H, out)
    local function save(name)
        if not outdir then return end
        local f = io.open(outdir .. "/" .. name .. W .. ".pgm", "wb"); f:write("P5 ", W, " ", H, " 255\n", ffi.string(out, W * H)); f:close()
    end
    local sum, n, worst = 0, 0, 0
    for _, s in ipairs{ { "roll", .09, 0 }, { "lift", .26, 0 }, { "corner", .09, .5 } } do
        for rep = 1, 6 do
            c:setPages(a, b, false)
            for k = 1, 16 do
                local px = W - 2 * W * k / 16
                local t = ms(); c:paper(px, H, s[2] * W, s[3] * math.max(0, math.min(1, (px + W) / (1.2 * W)))); t = ms() - t
                if rep > 2 then sum, n, worst = sum + t, n + 1, math.max(worst, t) end
                if rep == 6 and k == 7 then save(s[1]) end
            end
        end
    end
    check(W .. "x" .. H .. ": a step is quick", sum / n < 3, ("%.2f ms, worst %.2f"):format(sum / n, worst))
    math.randomseed(5)
    local bad, keep = 0, ffi.new("uint8_t[?]", W * H)
    c:setPages(a, b, false)
    for i = 1, 60 do
        local px, gy, r, t = W - 2 * W * math.random(), H * math.random(), W * (.09 + .17 * math.random()), i % 6 == 0 and 0 or 1.4 * math.random() - .7
        local function draw() c:paper(px, gy, r, t) end
        c.detail = LEVELS[i % 4 + 1]
        draw(); ffi.copy(keep, out, W * H); c:setPages(a, b, i % 2 == 0); draw()
        if ffi.C.memcmp(keep, out, W * H) ~= 0 then bad = bad + 1 end
    end
    check(W .. "x" .. H .. ": partial redraw equals full redraw", bad == 0, bad)
    local grey = 0 -- any other value was read from outside the page
    if W == 1264 then c:paper(-638.32, 316.55, 218.70, -0.0216); for k = 0, W * H - 1 do if out[k] ~= 0 and out[k] ~= 255 then grey = grey + 1 end end end
    for i = 1, 150 do
        c.detail = LEVELS[i % 4 + 1]
        c:paper(W - 2 * W * math.random(), H * math.random(), W * (.09 + .17 * math.random()), i % 2 == 0 and .06 * math.random() - .03 or 1.4 * math.random() - .7)
        for k = 0, W * H - 1 do if out[k] ~= 0 and out[k] ~= 255 then grey = grey + 1 end end
    end
    check(W .. "x" .. H .. ": nothing read outside the page", grey == 0, grey)
    local edge = {} -- and in the edge of the page while it rises
    local ink = {} -- how much black each level puts on the back of the page, in the shadow beside it, and in its outline
    for _, level in ipairs(LEVELS) do
        c.detail = level; c:setPages(a, b, false); c:paper(-W * .3, H * .6, W * .12, .2)
        local back, beside, line = 0, 0, 0
        for y = 0, H - 1 do
            for x = c.ri[y], c.rj[y] - 1 do if out[y * W + x] == 0 then back = back + 1 end end
            for x = c.rn[y], W - 1 do if out[y * W + x] ~= b[y * W + x] then beside = beside + 1 end end
            for x = c.ro[y], c.ri[y] - 1 do if out[y * W + x] == 0 then line = line + 1 end end
        end
        ink[level] = { back, beside, line }
        c:paper(W * .97, H * .6, W * .2, 0); edge[level] = 0
        for y = 0, H - 1 do for x = c.t1[y], c.t2[y] - 1 do if out[y * W + x] == 0 then edge[level] = edge[level] + 1 end end end
    end
    c.detail = "high"
    local hi, me, lo = ink.high, ink.medium, ink.low
    local ze = ink.zero
    local seen = table.concat(hi, " ") .. " > " .. table.concat(me, " ") .. " > " .. table.concat(lo, " ") .. " > " .. table.concat(ze, " ")
    check(W .. "x" .. H .. ": medium keeps the shadows but not the text on the back", me[1] > 0 and me[1] < hi[1] and me[2] == hi[2] and me[2] > 0, seen)
    check(W .. "x" .. H .. ": low has neither", lo[1] == 0 and lo[2] == 0, seen)
    check(W .. "x" .. H .. ": low still has the whole outline", lo[3] > 0 and lo[3] == hi[3] and lo[3] == me[3], seen)
    check(W .. "x" .. H .. ": zero is plain paper", ze[1] == 0 and ze[2] == 0 and ze[3] == 0 and edge.zero == 0 and edge.low > 0, seen .. ", rising " .. edge.low .. " > " .. edge.zero)
    local ends = {}
    for _, e in ipairs{ { W, a }, { -W, b } } do c:paper(e[1], H / 2, W * .1, 0); ends[#ends + 1] = ffi.C.memcmp(out, e[2], W * H) == 0 end
    check(W .. "x" .. H .. ": ends exactly on either page", ends[1] and ends[2])
    local over = 0
    for _, raw in ipairs{ ra, rb, ro } do for k = 0, G - 1 do if raw[k] ~= 77 or raw[W * H + G + k] ~= 77 then over = over + 1 end end end
    check(W .. "x" .. H .. ": nothing written outside the page", over == 0, over)
end
os.exit(fails == 0 and 0 or 1)
