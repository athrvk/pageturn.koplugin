-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Draws a page wrapped round a tilted cylinder, in pure black and white.
-- First it works out where each piece of paper starts and ends in every row, then it draws one kind of
-- thing at a time. The passes are kept short and free of branches on purpose: LuaJIT has little room for
-- compiled code on a Kindle, and one big branchy loop made it throw that code away again and again.
--   u = distance from the cylinder's axis; u < 0 flat, 0..r bent, > r next page.
-- The sheet lies at x = 0 .. w. With two pages side by side it is the right one, hinged at x = 0 in the middle of the screen, and
-- what lies left of it has x < 0. Where the page moves to the right instead, the picture is the same one mirrored (going back with two
-- pages, or a book read from right to left): x = 0 is then the last pixel of the sheet, and only the code that touches pixels knows (s = -1).
local ffi = require("ffi")
local bit = require("bit")
local band, rshift, arshift, tobit = bit.band, bit.rshift, bit.arshift, bit.tobit
local floor, ceil, sqrt, asin, sin, pi = math.floor, math.ceil, math.sqrt, math.asin, math.sin, math.pi
local min, max, abs = math.min, math.max, math.abs
local copy, fill = ffi.copy, ffi.fill

local BANDS = 6 -- the changed area is reported as this many separate boxes
-- Dots are 2x2 pixels on an 8x8 grid: { row cell (0-3), first column, darkness needed }. Shadows are light: 2 levels are enough.
local DOTS = { { 0, 0, 0 }, { 2, 4, 1 } }
-- The crease between two pages comes and goes in this many steps of darkness
local CREASES = 3
local GRID = { { 0, 8, 2, 10 }, { 12, 4, 14, 6 }, { 3, 11, 1, 9 }, { 15, 7, 13, 5 } }

local Curl = {}
Curl.__index = Curl

-- a, b, out: uint8_t* of w*h bytes (0 = ink, 255 = paper). a/b are swapped with setPages().
-- detail (can be set between turns): "zero" is plain paper, "low" adds its outline, "medium" the shadows, anything else the text on its back
-- two: the screen shows two pages side by side; w is then still the width of the whole screen, and has to be even
function Curl.new(w, h, out, two)
    local left = two and w / 2 or 0
    local o = setmetatable({ W = w, h = h, out0 = out, two = two, left = left, detail = "high", creased = 0 }, Curl)
    w = w - left
    o.w = w
    o.xl, o.xr = ffi.new("int[?]", h), ffi.new("int[?]", h) -- span drawn by the last step
    for _, k in ipairs{ "Fi", "Hi", "Li", "Yi", "LX", "LY", "BX", "BY" } do o[k] = ffi.new("double[?]", 2 * w + 4) end
    -- per row: a = old page ends, t = bent text starts/ends, o = outline starts, i/j = paper inside it, n = bend ends,
    -- e = the paper ends, s = its shadow ends
    for _, k in ipairs{ "ra", "t0", "t1", "t2", "ro", "ri", "rj", "rm", "rn", "rf", "re", "rs" } do o[k] = ffi.new("int[?]", h) end
    o.shadow = floor(w * (two and 0.06 or 0.04))
    o.line = max(2, floor(o.W * 0.003))
    if two then
        o:_makeCreases(max(4, floor(o.W * 0.011)))
    end
    return o
end

-- For each step of darkness 4 rows of paper: 0 where there is a dot, 255 elsewhere
function Curl:_makeCreases(half)
    self.half, self.creases = half, {}
    for n = 1, CREASES do
        local m = ffi.new("uint8_t[?]", 4 * 2 * half)
        for y = 0, 3 do
            for x = 0, 2 * half - 1 do
                local d = abs(x + 0.5 - half) / half
                m[y * 2 * half + x] = GRID[y + 1][x % 4 + 1] < 6.5 * n / CREASES * (1 - d) ^ 1.2 and 0 or 255
            end
        end
        self.creases[n] = m
    end
end

-- at_end = false: page a lies flat; true: page b is fully uncovered
-- mirror: the page turns to the right
-- tip: the sheet's outer top corner is folded over, and lies this far in (x) and down (y). Then there is no paper where it was.
function Curl:setPages(a, b, at_end, mirror, tip)
    self.cut = nil
    if tip then
        local l = sqrt(tip.x * tip.x + tip.y * tip.y)
        self.cut = { x = tip.x / l, y = tip.y / l, at = l / 2 - self.w * tip.x / l } -- x * X - y * Y + at: how far a place is beyond the bend
    end
    local e = at_end and -self.left or self.w
    for y = 0, self.h - 1 do self.xl[y], self.xr[y] = e, e end
    copy(self.out0, at_end and b or a, self.W * self.h)
    -- from here on these point at x = 0 of the first row, and x counts in steps of s
    local zero = mirror and self.w - 1 or self.left
    self.s, self.first, self.creased = mirror and -1 or 1, -zero, 0
    self.a, self.b, self.out = a + zero, b + zero, self.out0 + zero
end

-- Where the cylinder has to be for the page edge to sit at px (w = flat, -w = turned)
function Curl:geometry(px, gy, r, tan)
    local w, h, k = self.w, self.h, tan
    local nx, ny, c
    for _ = 1, 24 do
        local n = sqrt(1 + k * k)
        nx, ny = 1 / n, k / n
        local pull, d = (w - px) / nx, nil
        if pull >= pi * r then
            d = (pull + pi * r) / 2
        else
            local lo, hi = 0, pi * r
            for _ = 1, 24 do
                local m = (lo + hi) / 2
                if m - r * sin(m / r) < pull then lo = m else hi = m end
            end
            d = (lo + hi) / 2
        end
        c = w * nx + gy * ny - d
        if abs(k) < 0.01 and not self.two or min(c, c - h * ny) >= 0 then break end -- never tear it off the spine
        k = k * 0.75
    end
    return nx, ny, c
end

-- Where x1 .. x2 - 1 starts in memory
local function start(s, x1, x2) return s > 0 and x1 or 1 - x2 end

-- Restores the plain pages around the new spans (nl..nr), and notes what changed
local function restore(out, a, b, w, s, y1, y2, xl, xr, nl, nr)
    for y = y1, y2 do
        local off, pl, pr = y * w, xl[y], xr[y]
        local o = off + start(s, pl, nl[y])
        copy(out + o, a + o, max(0, nl[y] - pl))
        o = off + start(s, nr[y], pr)
        copy(out + o, b + o, max(0, pr - nr[y]))
    end
    local bl, br, bt, bb = w, 0, y2 + 1, -1
    for y = y1, y2 do
        local lo, hi = min(xl[y], nl[y]), max(xr[y], nr[y])
        if hi > lo then
            bl, br = min(bl, lo), max(br, hi)
            bt, bb = min(bt, y), max(bb, y)
        end
        xl[y], xr[y] = nl[y], nr[y]
    end
    return { bl, bt, br, bb }
end

function Curl:_restore(nl, nr)
    self.box = {}
    for i = 1, BANDS do
        self.box[i] = restore(self.out, self.a, self.b, self.W, self.s, floor((i - 1) * self.h / BANDS), floor(i * self.h / BANDS) - 1,
            self.xl, self.xr, nl, nr)
    end
end

function Curl:_boxes()
    local res = {}
    for _, q in ipairs(self.box) do
        if q[3] > q[1] and q[4] >= q[2] then
            local last = res[#res]
            -- Join neighbours that cover the same columns: fewer, larger screen updates
            if last and abs(last.x - q[1]) < 16 and abs(last.x + last.w - q[3]) < 16 then
                local x2 = max(last.x + last.w, q[3])
                last.x = min(last.x, q[1]); last.w = x2 - last.x
                last.h = q[4] + 1 - last.y
            else
                res[#res + 1] = { x = q[1], y = q[2], w = q[3] - q[1], h = q[4] + 1 - q[2] }
            end
        end
    end
    if self.new_crease then res[#res + 1] = { x = -self.half, y = 0, w = 2 * self.half, h = self.h } end
    for _, q in ipairs(res) do q.x = self.s > 0 and self.left + q.x or self.w - q.x - q.w end -- to places on the screen
    return res
end

local function copy_runs(out, src, w, h, s, from, to)
    for y = 0, h - 1 do
        local o = y * w + start(s, from[y], to[y])
        copy(out + o, src + o, max(0, to[y] - from[y]))
    end
end
local function fill_runs(out, w, h, s, from, to, v)
    for y = 0, h - 1 do fill(out + y * w + start(s, from[y], to[y]), max(0, to[y] - from[y]), v) end
end

local function dot_run(row, s, x, x2)
    for i = x, x2 - 2, 8 do row[s * i] = 0; row[s * (i + 1)] = 0 end
end
-- Dots between from[] and to[], but only right of the line kx + cut and left of kx + stop
local function dot_runs(out, w, h, s, from, to, k0, dk, cut, stop, cell, first)
    for y0 = cell * 2, h - 2, 8 do
        for y = y0, y0 + 1 do
            local kx = k0 + dk * y
            local x = max(from[y], ceil(kx + cut))
            local e = min(to[y], ceil(kx + stop))
            if e > x then dot_run(out + y * w, s, first + 8 * ceil((x - first) / 8), e) end
        end
    end
end

-- Table inv holds the u for whole steps of a value that rises from 0. Clamped at both ends.
local function look(inv, n, v)
    v = max(0, min(n - 0.001, v))
    local i = floor(v)
    return inv[i] + (inv[i + 1] - inv[i]) * (v - i)
end
-- Fills inv for f(u), rising from f(0) = 0 to f(r); returns its number of steps
local function invert(inv, r, f)
    local n, u, step = max(1, ceil(f(r))), 0, r / 512
    local prev = 0
    inv[0] = 0
    for i = 1, n do
        while u < r and f(u) < i do prev = u; u = min(r, u + step) end
        local lo, hi = f(prev), f(u)
        inv[i] = hi > lo and min(r, prev + (u - prev) * (i - lo) / (hi - lo)) or r
    end
    return n
end

-- lowest: the index of the first pixel of a; edge: its first column, where rounding could go past it
local function bent_run(row, a, w, s, lowest, edge, x1, x2, u, nx, LX, LY, kx, y)
    for x = x1, x2 - 1 do
        local i = floor(u)
        row[s * x] = a[max(lowest, floor(y + LY[i]) * w + s * floor(max(edge, LX[i] + kx)))]
        u = u + nx
    end
end
-- side = 1: the front of the paper; -1: its back, where the picture runs the other way
local function bent_runs(out, a, w, h, s, lowest, edge, from, to, nx, LX, LY, k0, dk, side)
    for y = 0, h - 1 do
        if to[y] > from[y] then
            local kx = k0 + dk * y
            bent_run(out + y * w, a, w, s, lowest, edge, from[y], to[y], max(0, (from[y] - kx) * nx), nx, LX, LY, side * kx, y)
        end
    end
end

-- The back of the sheet where it lies flat. X, Y, fx and fy are whole numbers, 65536 to a pixel: a Kindle rounds slowly.
local function back_run(row, b, w, s, lowest, x1, x2, X, Y, fx, fy)
    for x = x1, x2 - 1 do
        row[s * x] = b[max(lowest, arshift(Y, 16) * w + s * arshift(X, 16))]
        X = tobit(X + fx); Y = tobit(Y + fy)
    end
end

-- Puts a crease (or, without a mask, nothing) on the pages where they lie flat in the middle: left of ra and right of rn.
-- Left of nl and right of nr this step drew nothing, so there the crease of the last step has to go first.
local function crease_runs(out, a, b, w, h, s, half, mask, nl, nr, ra, rn)
    for y = 0, h - 1 do
        local e, f = min(half, nl[y]), max(-half, nr[y])
        local o = y * w + start(s, -half, e)
        copy(out + o, a + o, max(0, e + half))
        o = y * w + start(s, f, half)
        copy(out + o, b + o, max(0, half - f))
    end
    if not mask then return end
    for y = 0, h - 1 do
        local row, m = out + y * w, mask + band(y, 3) * 2 * half + half
        for x = -half, min(half, ra[y]) - 1 do row[s * x] = band(row[s * x], m[x]) end
        for x = max(-half, rn[y]), half - 1 do row[s * x] = band(row[s * x], m[x]) end
    end
end

local function ghost_run(row, a, w, s, lowest, x1, x2, X, Y, fx, fy)
    for x = x1, x2 - 2, 4 do
        local v = a[max(lowest, floor(Y) * w + s * floor(X))]
        row[s * x] = v; row[s * (x + 1)] = v
        X = X + fx; Y = Y + fy
    end
end

---------------------------------------------------------------- a sheet with a folded corner
-- Each of these goes over one row where the sheet was drawn whole, and takes away what is not there: what lies below shows instead.
-- S = how far the place on the sheet is beyond the bend of its corner; at the bend itself the sheet has its edge.
-- The first and the last one return where the paper ends in this row.
local NONE = -1e6
local function gap_front(row, b, s, x1, x2, u, nx, LX, LY, kx, y, cx, cy, at, thick, line)
    local last = NONE
    for x = x1, x2 - 1 do
        local i = floor(u)
        local S = cx * (LX[i] + kx) - cy * (y + LY[i]) + at
        if S > 0 then row[s * x] = b[s * x] else
            last = x + 1
            if S > -thick then row[s * x] = line end
        end
        u = u + nx
    end
    return last
end
-- Below the turned-over part where it lies flat is this same page
local function gap_back(row, a, s, x1, x2, S, step, thick, line)
    for x = x1, x2 - 1 do
        if S > 0 then row[s * x] = a[s * x] elseif S > -thick then row[s * x] = line end
        S = S + step
    end
end
-- Below its bent part is the lower half of the bend, and the next page where that ends or has its own gap
local function gap_bend(row, a, b, W, s, left, w, h, x1, x2, u, nx, BX, BY, LX, LY, kx, y, cx, cy, at, thick, line)
    local last = NONE
    for x = x1, x2 - 1 do
        local i = floor(u)
        local f = u - i -- a steep bend takes many pixels for one step of u
        local S = cx * (kx - BX[i] - f * (BX[i + 1] - BX[i])) - cy * (y + BY[i] + f * (BY[i + 1] - BY[i])) + at
        if S > 0 then
            local X, Y = floor(LX[i] + kx), floor(y + LY[i])
            if X >= -left and X < w and Y >= 0 and Y < h and cx * X - cy * Y + at <= 0 then
                row[s * x] = a[(Y - y) * W + s * X]; last = x + 1
            else row[s * x] = b[s * x] end
        else
            last = x + 1
            if S > -thick then row[s * x] = line end
        end
        u = u + nx
    end
    return last
end

function Curl:_gap(cut, nx, ny, c, r, k0, dk, line)
    local W, w, h, s = self.W, self.w, self.h, self.s
    local cx, cy, at, thick = cut.x, cut.y, cut.at, self.line
    local fx, fy, reach = 1 - 2 * nx * nx, -2 * ny * nx, (w * cut.x + cut.at + thick) / max(1e-6, cut.y) -- no gap further down the sheet
    local step = cx * fx - cy * fy
    for y = 0, h - 1 do
        local o, kx = y * W, k0 + dk * y
        local row, a, b = self.out + o, self.a + o, self.b + o
        local ro, rm, rn, t0 = self.ro[y], self.rm[y], self.rn[y], self.t0[y]
        local last = NONE
        if y - abs(ny) * r <= reach then
            local e = min(self.t2[y], ro)
            if e > t0 then last = gap_front(row, b, s, t0, e, max(0, (t0 - kx) * nx), nx, self.LX, self.LY, kx, y, cx, cy, at, thick, line) end
        end
        local d = pi * r - 2 * (y * ny - c)
        local S = cx * nx * d - cy * (y + ny * d) + at -- at x = 0; rises by step
        local x1, x2 = ro, min(rm, rn)
        if step > 1e-9 then x1 = max(x1, floor((-thick - S) / step)) elseif step < -1e-9 then x2 = min(x2, ceil((-thick - S) / step) + 1) end
        if x2 > x1 then gap_back(row, a, s, x1, x2, S + x1 * step, step, thick, line) end
        x1 = max(ro, rm)
        if rn > x1 and y - 2 * pi * r <= reach then
            local bent = gap_bend(row, a, b, W, s, self.left, w, h, x1, rn, max(0, (x1 - kx) * nx), nx, self.BX, self.BY, self.LX, self.LY, kx, y, cx, cy, at, thick, line)
            self.re[y] = min(self.re[y], max(last, bent))
        elseif y - abs(ny) * r <= reach then self.re[y] = min(self.re[y], last) end
    end
end

-- What is not there: the part of a sheet pulled steeply down that would lie beyond its side, and a folded corner
function Curl:_gaps(...)
    if self.steep then self:_gap(self.side, ...) end
    if self.cut then self:_gap(self.cut, ...) end
end

-- Where everything starts and ends, one row at a time. No branches in the loop.
function Curl:_plan(nx, ny, c, r, sh)
    local w, h, line, left = self.w, self.h, self.line, self.left
    local ra, t0, t1, t2, ro, ri, rj, rm, rn = self.ra, self.t0, self.t1, self.t2, self.ro, self.ri, self.rj, self.rm, self.rn
    local Fi, Hi, Li, Yi = self.Fi, self.Hi, self.Li, self.Yi
    local half, lean, any = pi * r, ny * ny / nx, max(1e-6, abs(ny))
    local slope, F0 = lean - nx, nx * half
    -- Pulled down by about 45 degrees or more, the turned-over part has the sheet's top edge on its left, and its side on the right: that is
    -- cut off afterwards (_gap). All = 1 then.
    local steep = ny < 0 and nx * nx < 0.55
    local all, tilt = steep and 1 or 0, 1 - 2 * nx * nx
    self.steep, self.side = steep, { x = 1, y = 0, at = -w }
    local function low(u) return r * asin(min(1, u / r)) end
    -- Turned-over layer: X = F(u) + kx, Y = y + ny*H(u). Lower layer: X = L(u) + kx, Y = y + LY(u).
    local nF = invert(Fi, r, function(u) return nx * low(u) - u * lean end)  -- F(0) - F(u)
    local nH = invert(Hi, r, function(u) return low(u) + u end)              -- H(0) - H(u)
    local nL = invert(Li, r, function(u) return u * lean + nx * low(u) end)
    local nY = invert(Yi, r, function(u) return low(u) - u end)
    for i = 0, ceil(r) do
        local u = min(i, r)
        self.LX[i], self.LY[i] = u * lean + nx * low(u), ny * (low(u) - u)
        if self.two or self.cut or steep then self.BX[i], self.BY[i] = -(u * lean + nx * (half - low(u))), ny * (half - low(u) - u) end
    end
    local k0, dk = c / nx, -ny / nx
    local up = ny >= 0 and 1 or 0
    for y = 0, h - 1 do
        local kx = k0 + dk * y
        local room = up * (h - y) + (1 - up) * (y + 1)
        local near = up * (line - y) + (1 - up) * (y + 1 - h + line) -- > 0 on the page's own top or bottom edge
        local q, qi, qn = room / any, (room - line) / any, near / any
        local side = min((half - q) / 2, look(Hi, nH, half - q))
        local sidei = min((half - qi) / 2, look(Hi, nH, half - qi))
        local siden = min((half - qn) / 2, look(Hi, nH, half - qn))
        local v, vi = w - kx, w - line - kx
        local uo = max(side, min((v - F0) / slope, look(Fi, nF, F0 - v)) - all * 1e6)
        local ui = max(sidei, min((vi - F0) / slope, look(Fi, nF, F0 - vi)) - all * 1e6)
        local x0 = max(0, min(w, ceil(kx)))
        local x1 = max(0, min(w, ceil(kx + r / nx)))
        local xr = max(0, min(w, ceil(kx + r / nx) + sh))
        local xl, xo
        if steep then
            xo = max(-left, min(x1, ceil(kx + uo / nx)))
            if kx >= w and tilt * xo + nx * (half + 2 * c - 2 * y * ny) >= w then xo = x1 end -- below all of it
            xl = min(xr, x0, xo)
        else
            xl = max(-left, min(xr, x0, floor((F0 + 2 * nx * nx * kx - w) / (2 * nx * nx - 1))))
            xo = max(xl, min(x1, ceil(kx + uo / nx)))
        end
        local xi = max(xo, min(x1, ceil(kx + ui / nx)))
        local e = min(xo, x0)
        local yu = look(Yi, nY, (room - 1) / any)
        local te = max(x0, min(xo, floor(kx + min(look(Li, nL, v), yu) / nx)))
        ra[y], rm[y], rn[y] = e, x0, x1
        t0[y], t2[y] = x0, te
        t1[y] = max(x0, min(te, floor(kx + min(look(Li, nL, vi), yu) / nx)))
        ro[y], ri[y] = xo, xi
        rj[y] = max(xi, min(x1, ceil(kx + min(r - line, siden) / nx)))
        self.nl[y], self.nr[y] = xl, xr
    end
    self:_ends()
    return k0, dk, F0, slope
end

-- Where the paper ends in each row: at the bend, or where it still rises when nothing lies over it.
-- Not in the loop above: one more choice there makes LuaJIT draw everything half as fast.
function Curl:_ends()
    local re, ro, rn, t2 = self.re, self.ro, self.rn, self.t2
    for y = 0, self.h - 1 do
        if ro[y] < rn[y] then re[y] = rn[y] else re[y] = t2[y] end
    end
end

-- Nothing of the sheet is in the air: all of page a, or all of page b
function Curl:_flat(e)
    local nl, nr = self.nl, self.nr
    for y = 0, self.h - 1 do nl[y], nr[y] = e, e end
    self:_restore(nl, nr)
    self:_crease(0)
    return self:_boxes()
end

function Curl:_crease(n)
    self.new_crease = n ~= self.creased
    if n > 0 or self.creased > 0 then
        crease_runs(self.out, self.a, self.b, self.W, self.h, self.s, self.half, self.creases[n], self.nl, self.nr, self.ra, self.rn)
    end
    self.creased = n
end

function Curl:paper(px, gy, r, tan)
    local w, h, zero = self.w, self.h, self.detail == "zero"
    local W, s, two = self.W, self.s, self.two
    local bare = zero or self.detail == "low"
    local sh, line = bare and 0 or self.shadow, zero and 255 or 0
    if not self.nl then self.nl, self.nr = ffi.new("int[?]", h), ffi.new("int[?]", h) end
    local nl, nr = self.nl, self.nr
    if px >= w - 0.5 then return self:_flat(w) end
    if two then
        r = min(r, (w + px) / pi) -- flatter and flatter, so that the sheet stays in the hinge
        if r < 2 then return self:_flat(-w) end
    end
    local nx, ny, c = self:geometry(px, gy, r, tan)
    local a, b, out = self.a, self.b, self.out
    local k0, dk = self:_plan(nx, ny, c, r, sh)
    self:_restore(nl, nr)
    copy_runs(out, a, W, h, s, nl, self.ra)                                -- old page, still flat
    copy_runs(out, b, W, h, s, self.t2, self.ro)                           -- next page, beyond the bent edge
    copy_runs(out, b, W, h, s, self.rn, nr)                                -- next page, beside the bend
    fill_runs(out, W, h, s, self.t1, self.t2, line)                        -- edge of the page while it rises
    bent_runs(out, a, W, h, s, self.first, (two or s > 0) and -1 or 0, self.t0, self.t1, nx, self.LX, self.LY, k0, dk, 1)
    fill_runs(out, W, h, s, self.ro, self.rn, line)                        -- outline of the turned-over page
    fill_runs(out, W, h, s, self.ri, self.rj, 255)                         -- its paper
    if bare then
        self:_gaps(nx, ny, c, r, k0, dk, line)
        self:_crease(0)
        return self:_boxes()
    end

    local fx, fy, ri, rj, rm = 1 - 2 * nx * nx, -2 * ny * nx, self.ri, self.rj, self.rm
    local text = self.detail ~= "medium"
    if two and text then self:_back(nx, ny, c, r, k0, dk, fx, fy) end
    for y0 = 2, text and not two and h - 2 or 0, 4 do                       -- faint text on its back
        for y = y0, y0 + 1 do
            local g, e = band(ri[y] + 3, -4), min(rj[y], rm[y])
            if e > g + 1 then
                local d = pi * r - 2 * (y * ny - c)
                ghost_run(out + y * W, a, W, s, self.first, g, e, g * fx + nx * d, y + g * fy + ny * d, 4 * fx, 4 * fy)
            end
        end
    end
    for _, d in ipairs(DOTS) do
        local cell, first, need = d[1], d[2], d[3]
        local bend = r * sqrt((need + 1) / 5) / nx
        dot_runs(out, W, h, s, self.t0, self.t1, k0, dk, bend, 1e6, cell, first)
        dot_runs(out, W, h, s, ri, rj, k0, dk, bend, 1e6, cell, first)
    end
    self:_gaps(nx, ny, c, r, k0, dk, line)
    for _, d in ipairs(DOTS) do -- the shadow beside the paper, also where a corner is missing
        local re, rs, wide = self.re, self.rs, ceil(sh * (1 - (d[3] + 0.5) / 4.5))
        for y = 0, h - 1 do rs[y] = re[y] == NONE and NONE or min(nr[y], re[y] + wide) end -- none where all of the bend is missing
        dot_runs(out, W, h, s, re, rs, 0, 0, NONE, -NONE, d[1], d[2])
    end
    if two then self:_crease(floor(CREASES * min(1, (w - abs(px)) / (0.35 * w)) + 0.5)) end
    return self:_boxes()
end

-- Two pages: the back of the sheet is the page that will lie on the other side, so it shows all of its text
function Curl:_back(nx, ny, c, r, k0, dk, fx, fy)
    local W, h, s, out, b, first = self.W, self.h, self.s, self.out, self.b, self.first
    local ri, rj, rm, from = self.ri, self.rj, self.rm, self.rf
    local function whole(v) return tobit(floor(v * 65536 + 0.5)) end
    for y = 0, h - 1 do
        local g, e = ri[y], min(rj[y], rm[y])
        if e > g then
            local d = pi * r - 2 * (y * ny - c)
            back_run(out + y * W, b, W, s, first, g, e, whole(-(g * fx + nx * d)), whole(y + g * fy + ny * d), whole(-fx), whole(fy))
        end
        from[y] = max(g, rm[y])
    end
    bent_runs(out, b, W, h, s, first, -self.left, from, rj, nx, self.BX, self.BY, k0, dk, -1)
end

return Curl
