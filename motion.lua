-- SPDX-License-Identifier: AGPL-3.0-or-later
-- How the page answers the finger. No drawing and no KOReader here, only numbers.
-- px is where the free edge of the page is: w = lying flat on the right, -w = turned over to the left.
local max, min, abs, exp = math.max, math.min, math.abs, math.exp

local FINISH_MS = 800     -- letting go: time for the whole way
local PRESS_MS = 600      -- the same when a button was pressed: nobody is holding the page
local FLICK = 0.2         -- finger speed that counts as a flick, in 1/360 of the page width per ms
local LATELY_MS = 100     -- measured over this time before letting go, or over the whole drag: fingers slow down at the end

local function clamp(v, lo, hi) return max(lo, min(hi, v)) end

local Motion = { FLICK = FLICK }
Motion.__index = Motion

-- dir: 1 = next page, -1 = previous page. x, y, t: where and when the finger touched the screen.
-- Times of touches (t) and of the clock (now) are both in ms, but may count from different moments.
function Motion.new(w, h, dir, x, y, t)
    return setmetatable({
        w = w, h = h, fwd = dir > 0, x0 = x, t0 = t, trail = { { t, x, y } }, gy = clamp(y, 0, h), py = y, lx = x, lt = t,
        px = dir > 0 and w or -w, r = 0.09 * w, tan = 0, v = 0, speed = 0, dirty = true,
    }, Motion)
end

-- A turn without a finger: a button was pressed. The page is up in the very first picture, and goes over by itself.
function Motion.press(w, h, dir)
    local m = Motion.new(w, h, dir, dir > 0 and w or 0, 0.85 * h, 0)
    m.whole_ms, m.speed, m.r, m.tan = PRESS_MS, 2, 0.26 * w, 0.1
    m.px = dir > 0 and 0.75 * w or -0.5 * w
    m:_finish(dir > 0)
    return m
end

-- The finger is at x, y since t; we heard of it at now
function Motion:move(x, y, t, now)
    local w, u, dt = self.w, self.w / 360, t - self.lt
    if dt >= 8 then
        self.v = (x - self.lx) / dt / u
        self.speed = self.speed + (abs(self.v) - self.speed) * 0.35
        self.lx, self.lt = x, t
    end
    local trail = self.trail
    trail[#trail + 1] = { t, x, y }
    while trail[2] and trail[2][1] <= t - LATELY_MS do table.remove(trail, 1) end
    local go = max(0, self.fwd and self.x0 - x or x - self.x0)
    -- the page edge catches up with the finger, then stays there
    -- With two pages it may have started beyond the middle, up to twice as far away: then that takes longer
    local px = self.fwd and x + (w - self.x0) * max(0, 1 - go / (80 * u * max(1, 1 - 2 * self.x0 / w))) or x - (w + self.x0) * max(0, 1 - go / (120 * u))
    self.px, self.py, self.seen, self.dirty = clamp(px, -w, w), y, now, true
end

function Motion:_finish(left)
    self.to, self.py = left and -self.w or self.w, self.gy
    return left == self.fwd and "turn" or "back"
end

-- The finger left the screen at t. Says how it will end: "turn" or "back".
function Motion:release(t)
    local first, x = self.trail[1], self.trail[#self.trail][2]
    local lately = (x - first[2]) / max(1, t - first[1])
    local v, left = lately, (x - self.x0) / max(1, t - self.t0)
    if abs(left) > abs(v) and left * v >= 0 then v = left end
    v = v / (self.w / 360)
    self.flicked = abs(v) > FLICK
    if self.flicked then left = v < 0 else left = self.px < self.w * (self.fwd and 0.6 or 0.3) end
    return self:_finish(left)
end

function Motion:cancel() return self:_finish(not self.fwd) end

-- Gives the shape of the page now, whether it changed, and whether it has arrived
function Motion:tick(now)
    local w, dt = self.w, clamp(now - (self.last or now), 1, 250)
    self.last = now
    if self.to then
        local go = 2 * w / (self.whole_ms or FINISH_MS) * dt
        self.px = self.to < self.px and max(self.to, self.px - go) or min(self.to, self.px + go)
        self.dirty = true
    elseif self.seen and now - self.seen > 150 then
        self.speed = self.speed * 0.5 -- the finger has paused
    end
    local want_r = w * (0.09 + 0.17 * clamp((self.speed - 0.25) / 0.9, 0, 1))                            -- fast = wide
    local corner = 0.5 * ((self.gy / self.h - 0.5) * 2) ^ 3
    local drift = 0.9 * (self.gy - self.py) / (w - self.px + w / 4)
    local straight = clamp((self.px + w) / (1.2 * w), 0, 1) * clamp((w - self.px) / (w / 6), 0, 1)       -- no tilt at the ends
    local want_t = clamp(corner + drift, -0.7, 0.7) * straight
    if abs(want_r - self.r) > w / 700 or abs(want_t - self.tan) > 0.005 then self.dirty = true end
    self.r = self.r + (want_r - self.r) * (1 - exp(-dt / 230))
    self.tan = self.tan + (want_t - self.tan) * (1 - exp(-dt / 170))
    local moved = self.dirty
    self.dirty = false
    return { px = self.px, gy = self.gy, r = self.r, tan = self.tan }, moved, self.px == self.to
end

return Motion
