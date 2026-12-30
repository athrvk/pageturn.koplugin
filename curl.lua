-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Draws a page wrapped round a tilted cylinder, in pure black and white.
-- First it works out where each piece of paper starts and ends in every row, then it draws one kind of
-- thing at a time. The passes are kept short and free of branches on purpose: LuaJIT has little room for
-- compiled code on a Kindle, and one big branchy loop made it throw that code away again and again.
--   u = distance from the cylinder's axis; u < 0 flat, 0..r bent, > r next page.
local ffi = require("ffi")
local bit = require("bit")
local band, rshift = bit.band, bit.rshift
local floor, ceil, sqrt, asin, sin, pi = math.floor, math.ceil, math.sqrt, math.asin, math.sin, math.pi
local min, max, abs = math.min, math.max, math.abs
local copy, fill = ffi.copy, ffi.fill

local BANDS = 6 -- the changed area is reported as this many separate boxes
-- Dots are 2x2 pixels on an 8x8 grid: { row cell (0-3), first column, darkness needed }. Shadows are light: 2 levels are enough.
local DOTS = { { 0, 0, 0 }, { 2, 4, 1 } }

local Curl = {}
Curl.__index = Curl

-- a, b, out: uint8_t* of w*h bytes (0 = ink, 255 = paper). a/b are swapped with setPages().
-- detail (can be set between turns): "zero" is plain paper, "low" adds its outline, "medium" the shadows, anything else the text on its back
function Curl.new(w, h, out)
    local o = setmetatable({ w = w, h = h, out = out, detail = "high" }, Curl)
    o.xl, o.xr = ffi.new("int[?]", h), ffi.new("int[?]", h) -- span drawn by the last step
    for _, k in ipairs{ "Fi", "Hi", "Li", "Yi", "LX", "LY" } do o[k] = ffi.new("double[?]", 2 * w + 4) end
    -- per row: a = old page ends, t = bent text starts/ends, o = outline starts, i/j = paper inside it, n = bend ends
    for _, k in ipairs{ "ra", "t0", "t1", "t2", "ro", "ri", "rj", "rm", "rn" } do o[k] = ffi.new("int[?]", h) end
    o.shadow = floor(w * 0.04)
    o.line = max(2, floor(w * 0.003))
    return o
end

-- at_end = false: page a lies flat; true: page b is fully uncovered
function Curl:setPages(a, b, at_end)
    self.a, self.b = a, b
    local e = at_end and 0 or self.w
    for y = 0, self.h - 1 do self.xl[y], self.xr[y] = e, e end
    copy(self.out, at_end and b or a, self.w * self.h)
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
        if abs(k) < 0.01 or min(c, c - h * ny) >= 0 then break end -- never tear it off the spine
        k = k * 0.75
    end
    return nx, ny, c
end

-- Restores the plain pages around the new spans (nl..nr), and notes what changed
local function restore(out, a, b, w, y1, y2, xl, xr, nl, nr)
    for y = y1, y2 do
        local off, pl, pr = y * w, xl[y], xr[y]
        copy(out + off + pl, a + off + pl, max(0, nl[y] - pl))
        copy(out + off + nr[y], b + off + nr[y], max(0, pr - nr[y]))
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
        self.box[i] = restore(self.out, self.a, self.b, self.w, floor((i - 1) * self.h / BANDS), floor(i * self.h / BANDS) - 1,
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
    return res
end

local function copy_runs(out, src, w, h, from, to)
    for y = 0, h - 1 do
        local o = y * w + from[y]
        copy(out + o, src + o, max(0, to[y] - from[y]))
    end
end
local function fill_runs(out, w, h, from, to, v)
    for y = 0, h - 1 do fill(out + y * w + from[y], max(0, to[y] - from[y]), v) end
end

local function dot_run(row, x, x2)
    for i = x, x2 - 2, 8 do row[i] = 0; row[i + 1] = 0 end
end
-- Dots between from[] and to[], but only right of the line kx + cut and left of kx + stop
local function dot_runs(out, w, h, from, to, k0, dk, cut, stop, cell, first)
    for y0 = cell * 2, h - 2, 8 do
        for y = y0, y0 + 1 do
            local kx = k0 + dk * y
            local s = max(from[y], ceil(kx + cut))
            local e = min(to[y], ceil(kx + stop))
            if e > s then dot_run(out + y * w, first + 8 * ceil((s - first) / 8), e) end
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

local function bent_run(row, a, w, x1, x2, u, nx, LX, LY, kx, y)
    for x = x1, x2 - 1 do
        local i = floor(u)
        row[x] = a[max(0, floor(y + LY[i]) * w + floor(LX[i] + kx))]
        u = u + nx
    end
end
local function bent_runs(out, a, w, h, from, to, nx, LX, LY, k0, dk)
    for y = 0, h - 1 do
        if to[y] > from[y] then
            local kx = k0 + dk * y
            bent_run(out + y * w, a, w, from[y], to[y], max(0, (from[y] - kx) * nx), nx, LX, LY, kx, y)
        end
    end
end

local function ghost_run(row, a, w, x1, x2, X, Y, fx, fy)
    for x = x1, x2 - 2, 4 do
        local v = a[max(0, floor(Y) * w + floor(X))]
        row[x] = v; row[x + 1] = v
        X = X + fx; Y = Y + fy
    end
end

-- Where everything starts and ends, one row at a time. No branches in the loop.
function Curl:_plan(nx, ny, c, r, sh)
    local w, h, line = self.w, self.h, self.line
    local ra, t0, t1, t2, ro, ri, rj, rm, rn = self.ra, self.t0, self.t1, self.t2, self.ro, self.ri, self.rj, self.rm, self.rn
    local Fi, Hi, Li, Yi = self.Fi, self.Hi, self.Li, self.Yi
    local half, lean, any = pi * r, ny * ny / nx, max(1e-6, abs(ny))
    local slope, F0 = lean - nx, nx * half
    local function low(u) return r * asin(min(1, u / r)) end
    -- Turned-over layer: X = F(u) + kx, Y = y + ny*H(u). Lower layer: X = L(u) + kx, Y = y + LY(u).
    local nF = invert(Fi, r, function(u) return nx * low(u) - u * lean end)  -- F(0) - F(u)
    local nH = invert(Hi, r, function(u) return low(u) + u end)              -- H(0) - H(u)
    local nL = invert(Li, r, function(u) return u * lean + nx * low(u) end)
    local nY = invert(Yi, r, function(u) return low(u) - u end)
    for i = 0, ceil(r) do
        local u = min(i, r)
        self.LX[i], self.LY[i] = u * lean + nx * low(u), ny * (low(u) - u)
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
        local uo = max(side, min((v - F0) / slope, look(Fi, nF, F0 - v)))
        local ui = max(sidei, min((vi - F0) / slope, look(Fi, nF, F0 - vi)))
        local x0 = max(0, min(w, ceil(kx)))
        local x1 = max(0, min(w, ceil(kx + r / nx)))
        local xr = max(0, min(w, ceil(kx + r / nx) + sh))
        local xl = max(0, min(xr, x0, floor((F0 + 2 * nx * nx * kx - w) / (2 * nx * nx - 1))))
        local xo = max(xl, min(x1, ceil(kx + uo / nx)))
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
    return k0, dk, F0, slope
end

function Curl:paper(px, gy, r, tan)
    local w, h, zero = self.w, self.h, self.detail == "zero"
    local bare = zero or self.detail == "low"
    local sh, line = bare and 0 or self.shadow, zero and 255 or 0
    if not self.nl then self.nl, self.nr = ffi.new("int[?]", h), ffi.new("int[?]", h) end
    local nl, nr = self.nl, self.nr
    if px >= w - 0.5 then
        for y = 0, h - 1 do nl[y], nr[y] = w, w end
        self:_restore(nl, nr)
        return self:_boxes()
    end
    local nx, ny, c = self:geometry(px, gy, r, tan)
    local a, b, out = self.a, self.b, self.out
    local k0, dk = self:_plan(nx, ny, c, r, sh)
    self:_restore(nl, nr)
    copy_runs(out, a, w, h, nl, self.ra)                                   -- old page, still flat
    copy_runs(out, b, w, h, self.t2, self.ro)                              -- next page, beyond the bent edge
    copy_runs(out, b, w, h, self.rn, nr)                                   -- next page, beside the bend
    fill_runs(out, w, h, self.t1, self.t2, line)                           -- edge of the page while it rises
    bent_runs(out, a, w, h, self.t0, self.t1, nx, self.LX, self.LY, k0, dk)
    fill_runs(out, w, h, self.ro, self.rn, line)                           -- outline of the turned-over page
    fill_runs(out, w, h, self.ri, self.rj, 255)                            -- its paper
    if bare then return self:_boxes() end

    local fx, fy, ri, rj, rm = 1 - 2 * nx * nx, -2 * ny * nx, self.ri, self.rj, self.rm
    for y0 = 2, self.detail == "medium" and 0 or h - 2, 4 do                -- faint text on its back
        for y = y0, y0 + 1 do
            local g, e = band(ri[y] + 3, -4), min(rj[y], rm[y])
            if e > g + 1 then
                local d = pi * r - 2 * (y * ny - c)
                ghost_run(out + y * w, a, w, g, e, g * fx + nx * d, y + g * fy + ny * d, 4 * fx, 4 * fy)
            end
        end
    end
    for _, d in ipairs(DOTS) do
        local cell, first, need = d[1], d[2], d[3]
        local bend = r * sqrt((need + 1) / 5) / nx
        dot_runs(out, w, h, self.t0, self.t1, k0, dk, bend, 1e6, cell, first)
        dot_runs(out, w, h, ri, rj, k0, dk, bend, 1e6, cell, first)
        dot_runs(out, w, h, self.rn, nr, k0, dk, 0, r / nx + sh * (1 - (need + 0.5) / 4.5), cell, first)
    end
    return self:_boxes()
end

return Curl
