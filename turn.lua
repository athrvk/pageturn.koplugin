-- SPDX-License-Identifier: AGPL-3.0-or-later
-- One page turn from start to end: the finger moves the page, the page lands, KOReader takes over.
local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local ffi = require("ffi")

local here = debug.getinfo(1, "S").source:match("^@(.*/)")
local Curl, Motion, Corner = dofile(here .. "curl.lua"), dofile(here .. "motion.lua"), dofile(here .. "corner.lua")

local READ_S = 0.005 -- between waiting for the screen and drawing: KOReader reads the finger here
local REST_S = 0.03  -- how often to look again while the finger rests
local MANY = 12      -- pictures: each leaves a faint trace, and after this many only a full refresh takes them away

local Turn = {}
Turn.__index = Turn

-- now_ms: a function giving the time in ms.
-- Can be set from outside: on_repaint() after KOReader drew the book, on_error(err), finger_down() -> boolean,
-- folded() -> how the page on the screen is folded, on_fold(tip): the corner was left folded like this, or flat (nil)
function Turn.new(ui, pages, pacer, now_ms)
    local self = setmetatable({ ui = ui, pages = pages, pacer = pacer, now = now_ms, active = false }, Turn)
    self.frame_cb = function() self:_try(self._frame) end
    self.settle_cb = function() self:_try(self._settle) end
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
        if self.on_repaint then self.on_repaint() end
    end
end

function Turn:_begin(dir, motion)
    local pages = self.pages
    if not pages.now then pages:touch(dir) end
    local other = pages.now and (pages:get(dir) or motion.stuck and pages:nothing())
    if not other then return false end
    local w, h, two, mirror = pages.now.w, pages.now.h, self.two, self.side < 0
    if two and w % 2 ~= 0 then return false end
    if not self.frame or self.frame.w ~= w or self.frame.h ~= h or self.curl.two ~= two then
        self:_freeFrame()
        self.frame = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8, nil, w, w)
        self.curl = Curl.new(w, h, pointer(self.frame), two)
    end
    local a, b = pages.now, other
    if dir < 0 and not two then a, b = b, a end
    local detail = G_reader_settings:readSetting("pageturn_detail")
    if pages.plain_back and detail ~= "low" and detail ~= "zero" then detail = "medium" end
    self.curl.detail = detail
    -- The sheet that moves is this page, or going back the one before. A corner that is being pulled is drawn by the pull itself.
    local tip
    if dir < 0 then tip = pages.other_tip elseif self.folded and not motion.mm then tip = self.folded() end
    self.curl:setPages(pointer(a), pointer(b), dir < 0 and not two, mirror, tip)
    self.dir, self.motion, self.result = dir, motion, nil
    self.steps = 0
    self.pacer.firm = self.cleanUp() == "firm"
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

-- Do pages go from right to left? KOReader's own rule for taps and swipes: its switch for the book, and the direction of its language.
function Turn:rightToLeft() return self.ui.view.inverse_reading_order ~= BD.mirroredUILayout() end

-- Lifts the page; motion(w, h, way) says how it moves. False: this page can't be turned like paper.
function Turn:_lift(dir, motion)
    self:clear()
    return self:_try(function()
        local w, h = Screen:getWidth(), Screen:getHeight()
        self.two = self.pages:columns() == 2
        -- Read from right to left, everything happens in a mirror.
        -- Two pages side by side: the sheet is half as wide, and going back is going on in a mirror
        self.side = self:rightToLeft() and -1 or 1
        if self.two then self.side = self.side * dir end
        return self:_begin(dir, self.two and motion(w / 2, h, 1) or motion(w, h, dir))
    end) or false
end

-- A finger lifts it. x, y, t: where and when it touched the screen.
function Turn:start(dir, x, y, t)
    return self:_lift(dir, function(w, h, way) return Motion.new(w, h, way, self:_x(x), y, t) end)
end

-- A finger pulls the outer top corner. o: see corner.lua
function Turn:pull(x, y, t, o)
    return self:_lift(1, function(w, h) return Corner.new(w, h, self:_x(x), y, t, o) end)
end

-- A button was pressed: nobody holds the page, and it goes over by itself
function Turn:press(dir)
    local lifted = self:_lift(dir, Motion.press)
    if lifted then self.result = "turn" end
    return lifted
end

-- How far a finger is from the hinge of the sheet
function Turn:_x(x)
    local w = Screen:getWidth()
    if self.two then return (x - w / 2) * self.side end
    return self.side > 0 and x or w - x
end

function Turn:dragging() return self.active and not self.result end

function Turn:move(x, y, t)
    if self:dragging() then self.motion:move(self:_x(x), y, t, self.now()) end
end
-- The finger let go at t. Gives "turn" or "back", or "fold" for a corner that stays as it is.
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
    if self:dragging() and self.finger_down and not self.finger_down() then -- KOReader gave no end
        self.result = self.motion.set and self.motion:release(0) or self.motion:cancel()
    end
    if self.result == "fold" then return self:stop() end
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
    if self.result == "fold" and self.on_fold then self.on_fold(self.motion.keep) end
    if self.result == "turn" then self:_turnPage() end -- KOReader adds its own "partial"; the stronger of the two wins
    if not self.first or self.result == "fold" then UIManager:setDirty(self.ui.dialog, self._cleanMode()) end
    if self.steps >= MANY and UIManager.FULL_REFRESH_COUNT > 0 then -- 0: the reader wants no full refreshes
        UIManager:setDirty(self.ui.dialog, "full")
    end
    if not self.first and self._blinks() then UIManager:setDirty(self.ui.dialog, "full") end
end

-- Kobos with a colour screen keep old letters after the quick A2 pictures (seen on a Libra Colour)
local function keepsLetters() return Device:isKobo() and Device:hasColorScreen() end

-- "normal", "firm" (slower, stronger pictures) or "blink" (a full refresh after every turn): what the reader chose, or what suits the device
function Turn.cleanUp()
    local chosen = G_reader_settings:readSetting("pageturn_cleanup")
    if chosen == "normal" or chosen == "firm" or chosen == "blink" then return chosen end
    return keepsLetters() and "firm" or "normal"
end

function Turn._blinks()
    local how = Turn.cleanUp()
    if how == "blink" then return true end
    -- on those Kobos firm is not enough at night
    return how == "firm" and Screen.night_mode and keepsLetters() and UIManager.FULL_REFRESH_COUNT > 0 and not G_reader_settings:isTrue("avoid_flashing_ui")
end

function Turn:_turnPage()
    if self.turned then return end
    self.turned = true
    (self.ui.rolling or self.ui.paging):onGotoViewRel(self.dir)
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
        if self.result == "turn" or not self.result and not self.motion.mm then self:_turnPage() end -- a corner has mm
        UIManager:setDirty(self.ui.dialog, self._cleanMode())
    end
end

function Turn:_freeFrame()
    if self.frame then self.frame:free() end
    self.frame, self.curl = nil, nil
end

function Turn:free()
    self:stop()
    self.pages:drop()
    self:_freeFrame()
    self.ui.view.view_modules["pageturn"] = nil
end

return Turn
