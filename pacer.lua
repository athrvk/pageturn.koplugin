-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Sends one screen update at a time. E-ink needs about 0.1 s per update; sent faster, they queue up in the driver and
-- parts of the page run seconds behind the finger.
local QUICK_MS, QUICK_MAX = 10, 3 -- this many waits in a row this short: the device does not really wait
local FRESH_MS = 20               -- a wait only proves something when it starts this soon after the update

local POCKETBOOK_MS = 100           -- no PocketBook shows a picture faster; its wait may return before the picture was even taken

local Pacer = {}
Pacer.__index = Pacer

-- now_ms: a function giving the time in ms. pocketbook: what Pacer.findPocketbook gave
function Pacer.new(screen, now_ms, pocketbook)
    return setmetatable({ screen = screen, now = now_ms, quick = 0, pocketbook = pocketbook, shown = {},
        can_wait = pocketbook ~= nil or screen.mech_wait_update_complete ~= nil }, Pacer)
end

-- On PocketBooks KOReader's own wait does nothing, but the device's library has one. Returns it, and a way to sleep; nil elsewhere.
function Pacer.findPocketbook(device)
    if not device.isPocketBook or not device:isPocketBook() or device.screen.mech_wait_update_complete then return end
    local ok, wait = pcall(function() return require("ffi").load("inkview").WaitForUpdateComplete end)
    if not ok then return end
    -- Some firmwares spoil floating point registers when they update the screen, and compiled code would go on with garbage:
    -- no compiled code may run across an update (koreader-base PR 2634).
    jit.off(Pacer.settle); jit.off(Pacer._send)
    local usleep = require("ffi/util").usleep
    return { wait = function() wait() end, sleep = function(ms) usleep(ms * 1000) end }
end

-- False on devices that cannot tell when the screen has finished
function Pacer:usable() return self.can_wait and self.quick < QUICK_MAX end

-- For the PocketBook test: how many pictures, and how long they took in ms: the middle one and the slowest
function Pacer:report()
    local t = {}
    for i, v in ipairs(self.shown) do t[i] = v end
    table.sort(t)
    return #t, math.floor(t[math.ceil(#t / 2)] or 0), math.floor(t[#t] or 0)
end

-- Waits until the last update is on the screen
function Pacer:settle()
    if not self.sent_at then return end
    local start = self.now()
    if self.pocketbook then
        self.pocketbook.wait()
        local took = self.now() - self.sent_at
        if start - self.sent_at <= FRESH_MS then self.shown[#self.shown + 1] = took end
        if took < POCKETBOOK_MS then self.pocketbook.sleep(POCKETBOOK_MS - took) end
        self.sent_at = nil
        return
    end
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
