-- SPDX-License-Identifier: AGPL-3.0-or-later
-- How the page answers a finger that pulls its outer top corner. Like motion.lua, which it builds on: only numbers.
-- A fold and a page turn are the same movement: a small pull bends the corner, a big one takes the page along. So nothing ever switches
-- from one shape to another. Holding still presses the bend flat (set); moving on loosens it again.
-- A fold is told by where the corner has gone: tip = { x = this far towards the hinge, y = this far down }.
local here = debug.getinfo(1, "S").source:match("^@(.*/)")
local Motion = dofile(here .. "motion.lua")
local max, min, abs, exp, sqrt, pi = math.max, math.min, math.abs, math.exp, math.sqrt, math.pi

local STILL, LOOSE = 2, 3     -- mm: a finger that wanders less than this is still; further than this from where it was set, it has moved on
local SMALL, GONE = 5, 8      -- mm: a new fold has to be this long along both edges; an old one pulled back to less than this is flat
local INWARD = 4              -- mm: a new fold goes at least this far in; straight down from the top edge is KOReader's menu
local SLOW_MS = 200           -- unfolding takes at least this long: anything quicker was meant as a swipe
local LANDING_MS = 800        -- time for the whole way, as in motion.lua
local FLAT_R = 2              -- radius of a pressed bend, in pixels

local function clamp(v, lo, hi) return max(lo, min(hi, v)) end
local function smooth(v) v = clamp(v, 0, 1); return v * v * (3 - 2 * v) end

local Corner = setmetatable({}, { __index = Motion })
Corner.__index = Corner

-- o: hold = ms to hold still, or nil: never sets; mm = pixels in a mm; tip = the fold the page has now, or nil; stuck = there is no page to turn to;
-- own = the finger has grabbed a big fold and opens it: then it only moves the fold, and never turns the page
function Corner.new(w, h, x, y, t, o)
    local m = setmetatable(Motion.new(w, h, 1, x, y, t), Corner)
    m.hold, m.mm, m.old, m.stuck, m.own = o.hold, o.mm, o.tip, o.stuck, o.own
    m.x, m.y, m.y0, m.quick = x, y, y, 0
    m.near0 = m:_near(m.old and m.old.x or 0)
    m:_shape()
    m.r = m.want_r
    return m
end

-- 0 for a pull as small as a fold, 1 when the corner has caught up with the finger
function Corner:_near(back) return smooth((back / self.w - 0.3) / 0.5) end

-- The page leans until it is nearly over, or too much of it would change at once
function Corner:_lean(px)
    local w = self.w
    return 0.6 * smooth((w - px) / (0.35 * w)) * clamp((px + w) / (1.2 * w), 0, 1)
end

-- Where the corner is for this place of the finger: px = its distance from the hinge, k = how steeply it was pulled down
function Corner:_shape()
    local w, old = self.w, self.old
    local back = max(1, self.x0 - self.x + (old and old.x or 0))
    local down = self.y - self.y0 + (old and old.y or 0)
    local caught = max(0, self:_near(back) - self.near0) / (1 - min(0.99, self.near0))
    self.px = clamp(w - back - (w - self.x0 - (old and old.x or 0)) * caught, -w, w)
    self.k = max(clamp(down / back, -0.36, 5), self:_lean(self.px))
    self.want_r = max(FLAT_R, min((0.09 + 0.17 * self.quick * caught) * w, 0.15 * sqrt(back * back + down * down)))
end

function Corner:tip() return { x = self.w - self.px, y = (self.w - self.px) * self.k } end

function Corner:move(x, y, t, now)
    Motion.move(self, x, y, t, now)
    self.x, self.y = x, y
    local from = self.still
    if not from or sqrt((x - from.x) ^ 2 + (y - from.y) ^ 2) > STILL * self.mm then self.still = { x = x, y = y, t = t, now = now } end
    local set = self.set
    if set and sqrt((x - set.x) ^ 2 + (y - set.y) ^ 2) > LOOSE * self.mm then self.set, self.pressed = nil, nil end
    if self.set then self.x, self.y = set.x, set.y end
    self:_shape()
end

-- How far down the finger was pulled for each step inwards, as an angle
function Corner:slant() return math.deg(math.atan2(self.y - self.y0, self.x0 - self.x)) end

-- Can it stay like this? Not if the pull went straight sideways or down, nor if the bend would be too long or too short.
function Corner:_canSet()
    local a = self:slant()
    return self.hold and a >= 5 and a <= 85 and self:tip().x >= INWARD * self.mm and self:_fits(self:tip())
end

-- Would the bend be neither too long nor too short?
function Corner:_fits(tip)
    local top, side = Corner.legs(tip)
    return top <= 0.9 * self.w and side <= 0.6 * self.h and min(top, side) >= SMALL * self.mm
end

-- How long a fold is along the top edge and down the side
function Corner.legs(tip)
    local l = tip.x * tip.x + tip.y * tip.y
    return l / max(2e-6, 2 * tip.x), l / max(2e-6, 2 * tip.y)
end

function Corner:_set()
    if not self.set and self:_canSet() then self.set = { x = self.x, y = self.y } end
    return self.set
end

-- Another finger pressed the bend
function Corner:pinch() return self:_set() ~= nil end

function Corner:_quick(t)
    local first, last = self.trail[1], self.trail[#self.trail]
    local speed = sqrt((last[2] - first[2]) ^ 2 + (last[3] - first[3]) ^ 2) / max(1, t - first[1]) / (self.w / 360)
    return t - self.t0 < SLOW_MS or speed > Motion.FLICK
end

-- The finger let go of a fold it had grabbed. Any stroke back towards the page's corner opens it: a quick one all the way, a slow one as far
-- as it went, or all the way if little is left.
function Corner:_releaseOwn(t)
    local old, tip, out, up = self.old, self:tip(), self.x - self.x0, self.y0 - self.y
    local far, was = sqrt(out * out + up * up), sqrt(old.x * old.x + old.y * old.y)
    if far <= LOOSE * self.mm or out * old.x + up * old.y < 0.5 * far * was then return self:cancel() end
    if not self:_quick(t) and sqrt(tip.x * tip.x + tip.y * tip.y) > max(GONE * self.mm, was / 3) and self:_fits(tip) then self.keep = tip end
    return "fold"
end

-- Was a small fold pulled back out, up and away from the hinge, on purpose? Never by a quick stroke: thumbs turn pages there, and that would
-- lose a bookmark unnoticed.
function Corner:_pulledOut(t)
    local out, up = self.x - self.x0, self.y0 - self.y
    return self.old and not self:_quick(t) and up > 0.36 * out and out > 0.09 * up
        and sqrt(out * out + up * up) > LOOSE * self.mm
end

-- The finger left at t. "fold": it stays like this (self.keep is the tip, or nil for flat); "turn"; "back": to what it was.
function Corner:release(t)
    if self.hold and self.still and t - self.still.t >= self.hold then self:_set() end
    if self.set then
        self.keep = self:tip()
        return "fold"
    end
    if self.own then return self:_releaseOwn(t) end
    local how, slant = Motion.release(self, t), self:slant()
    local tip = self:tip()
    if self:_pulledOut(t) then
        local gone = tip.x * tip.x + tip.y * tip.y < (GONE * self.mm) ^ 2 or min(self.legs(tip)) < SMALL * self.mm
        if gone or self:_fits(tip) then
            self.keep = not gone and tip or nil
            return "fold"
        end
        return self:cancel()
    end
    if how == "turn" then
        local top, side = self.legs(tip)
        local folded = slant > 25 and top <= 0.9 * self.w and side <= 0.6 * self.h -- it was a fold that never set
        if self.stuck or slant > 60 or folded and not self.flicked then how = self:cancel() end
    end
    self.from = { px = self.px, k = self.k, r = self.r }
    return how
end

function Corner:cancel()
    self.from = { px = self.px, k = self.k, r = self.r }
    self.set, self.pressed = nil, nil
    return Motion.cancel(self)
end

function Corner:_land(dt)
    local w, from = self.w, self.from
    local turn = self.to < 0
    local to = turn and -w or w - (self.old and self.old.x or 0)
    local go = 2 * w / LANDING_MS * dt
    self.px = to < self.px and max(to, self.px - go) or min(to, self.px + go)
    local left = from.px == to and 0 or (self.px - to) / (from.px - to)
    if turn then
        self.k = max(from.k * left, self:_lean(self.px))
        self.r = 0.09 * w + (from.r - 0.09 * w) * left
    else
        self.k = self.old and self.old.y / self.old.x + (from.k - self.old.y / self.old.x) * left or from.k
        self.r = max(FLAT_R, from.r * left)
    end
    return self.px == to
end

-- The steepest pull that leaves the page in its hinge
function Corner:_held(k, r)
    local w = self.w
    local q = pi * r / 2
    local nx = (q + sqrt(q * q + 2 * w * (w - self.px))) / (2 * w)
    return nx >= 1 and 0 or min(k, 0.999 * sqrt(1 / (nx * nx) - 1))
end

function Corner:tick(now)
    local dt = clamp(now - (self.last or now), 1, 250)
    self.last = now
    local done = false
    if self.to then
        done = self:_land(dt)
    else
        if self.hold and self.still and now - self.still.now >= self.hold then self:_set() end
        if self.set then -- one picture on the way, then flat
            self.r = not self.pressed and self.r > 0.03 * self.w and self.r / 3 or FLAT_R
            self.pressed = true
        else
            if self.seen and now - self.seen > 150 then self.speed = self.speed * 0.5 end
            self.quick = self.quick + (clamp((self.speed - 0.25) / 0.9, 0, 1) - self.quick) * (1 - exp(-dt / 230))
            self:_shape()
            self.r = self.want_r
        end
    end
    local k, s = self:_held(self.k, self.r), self.shown
    local moved = not s or abs(s.px - self.px) >= 1 or abs(s.r - self.r) >= self.w / 700 or abs(s.k - k) * (self.w - self.px) >= 1
    if moved then self.shown = { px = self.px, r = self.r, k = k } end
    return { px = self.px, gy = 0, r = self.r, tan = -k }, moved, done
end

return Corner
