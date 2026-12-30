-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Sends one screen update at a time. E-ink needs about 0.1 s per update; sent faster, they queue up in the driver and
-- parts of the page run seconds behind the finger.
local QUICK_MS, QUICK_MAX = 10, 3 -- this many waits in a row this short: the device does not really wait
local FRESH_MS = 20               -- a wait only proves something when it starts this soon after the update

local Pacer = {}
Pacer.__index = Pacer

-- now_ms: a function giving the time in ms
function Pacer.new(screen, now_ms)
    return setmetatable({ screen = screen, now = now_ms, quick = 0, can_wait = screen.mech_wait_update_complete ~= nil }, Pacer)
end

-- False on devices that cannot tell when the screen has finished
function Pacer:usable() return self.can_wait and self.quick < QUICK_MAX end

-- Waits until the last update is on the screen
function Pacer:settle()
    if not self.sent_at then return end
    local start = self.now()
    self.screen:refreshWaitForLast()
    if start - self.sent_at <= FRESH_MS then
        self.quick = self.now() - start < QUICK_MS and self.quick + 1 or 0
    end
    self.sent_at = nil
end

function Pacer:_send(refresh, bb, x, y, w, h)
    self:settle()
    self.screen.bb:blitFrom(bb, x, y, x, y, w, h)
    self.screen[refresh](self.screen, x, y, w, h)
    self.sent_at = self.now()
end

-- Shows a whole black and white page. A2 leaves smudges on grey, so this has to come before the first step.
function Pacer:ink(bb) self:_send("refreshFast", bb, 0, 0, bb.w, bb.h) end

-- Shows one step: the part of bb that changed. firm: slower, but each picture leaves less behind
function Pacer:step(bb, box)
    if box.w > 0 and box.h > 0 then self:_send(self.firm and "refreshFast" or "refreshA2", bb, box.x, box.y, box.w, box.h) end
end

return Pacer
