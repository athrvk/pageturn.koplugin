-- SPDX-License-Identifier: AGPL-3.0-or-later
-- One page turn from start to end: the finger moves the page, the page lands, KOReader takes over.
local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local ffi = require("ffi")

local here = debug.getinfo(1, "S").source:match("^@(.*/)")
local Curl, Motion = dofile(here .. "curl.lua"), dofile(here .. "motion.lua")

local READ_S = 0.005 -- between waiting for the screen and drawing: KOReader reads the finger here
local REST_S = 0.03  -- how often to look again while the finger rests
local MANY = 12      -- pictures: each leaves a faint trace, and after this many only a full refresh takes them away

-- How a turn is cleaned up can be chosen (pageturn_cleanup). For these two the whole page turns this much darker for a moment:
-- the screen leaves white alone that it thinks is white already, so what is left of old letters there needs a real change.
local WIPE = { soft = 0.07, strong = 0.33 }

local Turn = {}
Turn.__index = Turn

-- now_ms: a function giving the time in ms.
-- Can be set from outside: on_repaint() after KOReader drew the book, on_error(err), finger_down() -> boolean
function Turn.new(ui, pages, pacer, now_ms)
    local self = setmetatable({ ui = ui, pages = pages, pacer = pacer, now = now_ms, active = false }, Turn)
    self.frame_cb = function() self:_try(self._frame) end
    self.settle_cb = function() self:_try(self._settle) end
    self.wiped_cb = function()
        self.wipe = nil
        if self.active then return end -- the next turn cleans up
        UIManager.refresh_counted = true -- the same page once more: not another one for KOReader's full refresh rate
        UIManager:setDirty(self.ui.dialog, "partial")
    end
    -- KOReader calls this at the end of every repaint of the book
    self.painter = { paintTo = function(_, bb) self:_repainted(bb) end }
    ui.view:registerViewModule("pageturn", self.painter)
    return self
end

local function pointer(bb) return ffi.cast("uint8_t*", bb.data) end

function Turn:_repainted(bb)
    if self.pages.painting then return end
    if self.active and self.frame and not self.first then
        bb:blitFrom(self.frame, 0, 0, 0, 0, self.frame.w, self.frame.h) -- keep the lifted page
        self.whole = true
    elseif not self.active then
        self.pages:drop() -- the book may look different now
        if self.wipe then
            bb:darkenRect(0, 0, bb:getWidth(), bb:getHeight(), self.wipe)
            UIManager:unschedule(self.wiped_cb)
            UIManager:nextTick(self.wiped_cb)
        end
        if self.on_repaint then self.on_repaint() end
    end
end

function Turn:_begin(dir, motion)
    local pages = self.pages
    if not pages.now then pages:touch() end
    local other = pages.now and pages:get(dir)
    if not other then return false end
    local w, h, fold = pages.now.w, pages.now.h, self.fold
    if fold and w % 2 ~= 0 then return false end
    if not self.frame or self.frame.w ~= w or self.frame.h ~= h or self.curl.two ~= (fold and true) then
        self:_freeFrame()
        self.frame = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8, nil, w, w)
        self.curl = Curl.new(w, h, pointer(self.frame), fold and true)
    end
    local a, b = pages.now, other
    if dir < 0 and not fold then a, b = b, a end
    self.curl.detail = G_reader_settings:readSetting("pageturn_detail")
    self.curl:setPages(pointer(a), pointer(b), dir < 0 and not fold, fold and dir < 0)
    self.dir, self.motion, self.result = dir, motion, nil
    self.steps = 0
    self.pacer.firm = G_reader_settings:readSetting("pageturn_cleanup") == "firm"
    self.active, self.first, self.whole, self.turned = true, true, true, false
    UIManager:nextTick(self.frame_cb)
    return true
end

-- Ends a turn that is still going on, so that the screen shows the real page again
function Turn:clear()
    if not self.active then return end
    self:stop()
    UIManager:forceRePaint()
end

-- A finger lifts the page. x, y, t: where and when it touched the screen. False: this page can't be turned like paper.
function Turn:start(dir, x, y, t)
    self:clear()
    return self:_try(function()
        local w, h = Screen:getWidth(), Screen:getHeight()
        -- Two pages side by side: the sheet is half as wide, and going back is going on in a mirror
        self.fold = self.ui.document:getVisiblePageCount() == 2 and dir
        return self:_begin(dir, self.fold and Motion.new(w / 2, h, 1, self:_x(x), y, t) or Motion.new(w, h, dir, x, y, t))
    end) or false
end

-- How far a finger is from the hinge of the sheet
function Turn:_x(x)
    if not self.fold then return x end
    return (x - Screen:getWidth() / 2) * self.fold
end

function Turn:dragging() return self.active and not self.result end

function Turn:move(x, y, t)
    if self:dragging() then self.motion:move(self:_x(x), y, t, self.now()) end
end
-- The finger let go at t. Gives "turn" or "back".
function Turn:release(t)
    if self:dragging() then self.result = self.motion:release(t) end
    return self.result
end
function Turn:cancel()
    if self:dragging() then self.result = self.motion:cancel() end
end

---------------------------------------------------------------- the loop: draw and send, wait for the screen, read the finger
function Turn:_frame()
    if not self.active then return end
    if UIManager:getTopmostVisibleWidget() ~= self.ui then return self:stop() end -- something opened on top of the book
    if self:dragging() and self.finger_down and not self.finger_down() then self:cancel() end -- KOReader gave no end
    local shape, moved, done = self.motion:tick(self.now())
    if not moved and not self.whole then return UIManager:scheduleIn(REST_S, self.frame_cb) end
    local boxes = self.curl:paper(shape.px, shape.gy, shape.r, shape.tan)
    if self.whole then
        self.first, self.whole = false, false
        self.pacer:ink(self.frame)
    else
        self.pacer:step(self.frame, self._around(boxes))
    end
    self.landed, self.steps = done, self.steps + 1
    UIManager:nextTick(self.settle_cb)
end

function Turn:_settle()
    if not self.active then return end
    self.pacer:settle()
    if self.landed then return self:stop() end
    UIManager:scheduleIn(READ_S, self.frame_cb)
end

-- One box around all of them: separate updates would show as strips
function Turn._around(boxes)
    local x1, y1, x2, y2 = math.huge, math.huge, 0, 0
    for _, b in ipairs(boxes) do
        x1, y1, x2, y2 = math.min(x1, b.x), math.min(y1, b.y), math.max(x2, b.x + b.w), math.max(y2, b.y + b.h)
    end
    if x2 <= x1 then return { x = 0, y = 0, w = 0, h = 0 } end
    return { x = x1, y = y1, w = x2 - x1, h = y2 - y1 }
end

---------------------------------------------------------------- the end
-- Where KOReader's plain refresh is a GL16, as on the Paperwhite 1, it leaves white alone even as a flash: only "full" takes the grey away.
local function leaves_white()
    for _, name in ipairs{ "WAVEFORM_MODE_GL16", "WAVEFORM_MODE_GL16_FAST" } do
        local known, mode = pcall(function() return ffi.C[name] end) -- each kind of device has its own numbers, or none
        if known and Screen.waveform_partial == mode then return true end
    end
    return false
end

-- The refresh that ends a turn. The moving pictures leave a pale black and a greyish white, so every pixel has to be redrawn.
-- KOReader's "partial" does that where the driver sends it as a full REAGL update; elsewhere it skips pixels that didn't change.
function Turn._cleanMode()
    if UIManager.FULL_REFRESH_COUNT == 0 then return "partial" end -- the reader wants no flashes
    local redraws_all
    if Screen.night_mode then redraws_all = Screen.night_is_reagl
    else redraws_all = Screen.waveform_reagl ~= nil and Screen.waveform_partial == Screen.waveform_reagl end
    if redraws_all then return "partial" end
    if Screen.night_mode or not leaves_white() then return "flashpartial" end
    return G_reader_settings:isTrue("avoid_flashing_ui") and "partial" or "full" -- KOReader itself never tones down a "full"
end

-- Hands the book back to KOReader at once. A page that was let go counts as it was going to end; a held one falls back.
function Turn:stop()
    if not self.active then return end
    self.active, self.landed = false, nil
    UIManager:unschedule(self.frame_cb)
    UIManager:unschedule(self.settle_cb)
    self.pages:drop()
    self.pacer:settle()
    if self.result == "turn" then self:_turnPage() end -- KOReader adds its own "partial"; the stronger of the two wins
    if not self.first then UIManager:setDirty(self.ui.dialog, self._cleanMode()) end
    if self.steps >= MANY and UIManager.FULL_REFRESH_COUNT > 0 then -- 0: the reader wants no full refreshes
        UIManager:setDirty(self.ui.dialog, "full")
    end
    if not self.first then self:_cleanMore(G_reader_settings:readSetting("pageturn_cleanup")) end
end

function Turn:_cleanMore(how)
    if how == "blink" then return UIManager:setDirty(self.ui.dialog, "full") end
    if not WIPE[how] or Screen.night_mode then return end
    for _, refresh in ipairs(UIManager._refresh_stack or {}) do
        if refresh.mode == "full" then return end -- that cleans everything
    end
    self.wipe = WIPE[how]
end

function Turn:_turnPage()
    if self.turned then return end
    self.turned = true
    self.ui.rolling:onGotoViewRel(self.dir)
    Screen:setSwipeAnimations(false) -- KOReader's own animation would play on top of ours
end

-- After an error the page still turns, the plain way
function Turn:_try(fn)
    local ok, res = pcall(fn, self)
    if ok then return res end
    local was_active = self.active
    self.active, self.landed = false, nil
    UIManager:unschedule(self.frame_cb)
    UIManager:unschedule(self.settle_cb)
    self.pages:drop()
    if self.on_error then self.on_error(res) end
    if was_active then
        if self.result ~= "back" then self:_turnPage() end
        UIManager:setDirty(self.ui.dialog, self._cleanMode())
    end
end

function Turn:_freeFrame()
    if self.frame then self.frame:free() end
    self.frame, self.curl = nil, nil
end

function Turn:free()
    self:stop()
    UIManager:unschedule(self.wiped_cb)
    self.wipe = nil
    self.pages:drop()
    self:_freeFrame()
    self.ui.view.view_modules["pageturn"] = nil
end

return Turn
