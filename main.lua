-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[
Page turn like paper: the page lifts, rolls and follows the finger.

KOReader keeps deciding which touch means what. This plugin only steps in where ReaderRolling or ReaderPaging would turn a page: it wraps
the functions KOReader's own touch zones call, on this book's objects only, and puts them back when it stops.
Drags and swipes, and page-turn buttons for those who ask for it: a tap turns the page KOReader's way, with its own page turn animation if
that is switched on.
]]
local Device = require("device")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local time = require("ui/time")
local _ = require("gettext")
local T = require("ffi/util").template

local here = debug.getinfo(1, "S").source:match("^@(.*/)")
local Pacer, Pages, Turn = dofile(here .. "pacer.lua"), dofile(here .. "pages.lua"), dofile(here .. "turn.lua")
local Paged = dofile(here .. "paged.lua")

local DETAILS = { high = _("high"), medium = _("medium"), low = _("low"), zero = _("zero") } -- how much of the moving page is drawn
local CLEANUPS = { normal = _("normal"), firm = _("firm"), blink = _("blink") }
local PREPARE_S = 0.7 -- this long after KOReader drew the book, the next page is drawn ahead
local HURRY_MS = 1000 -- buttons pressed faster than this: the reader is leafing through the book, so pages turn at once
local SLOW_MS, SLOW_MAX = 300, 3 -- getting ready took this long, this many times in a row: too slow for this device

local function ms(t) return time.to_us(t) / 1000 end
local function now_ms() return ms(time.now()) end

local PageTurn = WidgetContainer:extend{ name = "pageturn", is_doc_only = true }

function PageTurn:init()
    self.ui.menu:registerToMainMenu(self)
end

function PageTurn:onReaderReady()
    if G_reader_settings:nilOrTrue("pageturn_enabled") then self:start() end
end

---------------------------------------------------------------- the switch
-- Switched off or deleted in KOReader's Plugin management? KOReader keeps loading it for every book until it restarts.
local stopped = false
local function switchedOff()
    return stopped or (G_reader_settings:readSetting("plugins_disabled") or {}).pageturn == true
end

-- Plugin management calls this when a book is open
function PageTurn:stopPlugin()
    stopped = true
    self:stop()
    self:_leaveMenu(self.ui.menu.tab_item_table)
end

-- Takes our switches out of KOReader's menu, which is made only once per book
function PageTurn:_leaveMenu(items)
    for i = #(items or {}), 1, -1 do -- a tab is a list itself, a line may have one
        if items[i] == self.menu_item or items[i] == self.buttons_item or items[i] == self.detail_item or items[i] == self.cleanup_item then table.remove(items, i) else self:_leaveMenu(items[i].sub_item_table or items[i]) end
    end
end

-- Can this device and this kind of book do it at all?
function PageTurn:usable()
    return not switchedOff() and (self.ui.rolling or self.ui.paging) ~= nil and Screen.mech_wait_update_complete ~= nil and (not self.pacer or self.pacer:usable())
end

function PageTurn:menuText()
    return self:usable() and _("Page turn like paper") or _("Page turn like paper (not on this device)")
end

function PageTurn:addToMainMenu(menu_items)
    if not (self.ui.rolling or self.ui.paging) or switchedOff() then return end
    self.menu_item = {
        text_func = function() return self:menuText() end,
        sorting_hint = "page_turns",
        enabled_func = function() return self:usable() end,
        checked_func = function() return G_reader_settings:nilOrTrue("pageturn_enabled") end,
        callback = function()
            G_reader_settings:flipNilOrTrue("pageturn_enabled")
            if G_reader_settings:nilOrTrue("pageturn_enabled") then self:start() else self:stop() end
        end,
    }
    menu_items.pageturn = self.menu_item -- the menu sorts by these names
    local function on() return self:usable() and G_reader_settings:nilOrTrue("pageturn_enabled") end
    self.buttons_item = Device:hasKeys() and {
        text = _("Page turn like paper with buttons"),
        help_text = _("The page also moves when you press a page-turn button. Press quickly, or hold the button, and pages turn at once as before."),
        sorting_hint = "page_turns",
        enabled_func = on,
        checked_func = function() return G_reader_settings:isTrue("pageturn_buttons") end,
        callback = function() G_reader_settings:flipNilOrFalse("pageturn_buttons") end,
    } or nil
    menu_items.pageturn_buttons = self.buttons_item
    local function detail() -- anything unknown counts as high
        local d = G_reader_settings:readSetting("pageturn_detail")
        return DETAILS[d] and d or "high"
    end
    local function choice(key, current, value, text)
        return {
            text = text, radio = true,
            checked_func = function() return current() == value end,
            callback = function() G_reader_settings:saveSetting(key, value) end,
        }
    end
    local function level(d, text) return choice("pageturn_detail", detail, d, text) end
    local function clean(c, text) return choice("pageturn_cleanup", Turn.cleanUp, c, text) end
    self.detail_item = {
        text_func = function() return T(_("Page turn detail: %1"), DETAILS[detail()]) end,
        help_text = _("How much is drawn on the moving page. Less can leave less grey on older screens."),
        sorting_hint = "page_turns",
        enabled_func = on,
        sub_item_table = {
            level("high", _("High: shadows and text on the back")),
            level("medium", _("Medium: shadows only")),
            level("low", _("Low: only the page's edge")),
            level("zero", _("Zero: no edge either")),
        },
    }
    menu_items.pageturn_detail = self.detail_item
    self.cleanup_item = {
        text_func = function() return T(_("Page turn clean-up: %1"), CLEANUPS[Turn.cleanUp()]) end,
        help_text = _("For screens where old letters stay visible after a page turn."),
        sorting_hint = "page_turns",
        enabled_func = on,
        sub_item_table = {
            clean("normal", _("Normal")),
            clean("firm", _("Firm: the page moves in slower, stronger steps")),
            clean("blink", _("Blink: a full refresh after every turn")),
        },
    }
    menu_items.pageturn_detail_cleanup = self.cleanup_item
end

function PageTurn:start()
    if self.turn or not self:usable() then return end
    self.failed, self.ours, self.asked, self.slow = false, false, false, 0
    self.pacer = Pacer.new(Screen, now_ms)
    self.pages = (self.ui.rolling and Pages or Paged).new(self.ui)
    self.turn = Turn.new(self.ui, self.pages, self.pacer, now_ms)
    self.turn.on_error = function(err) self:_fail(err) end
    self.turn.finger_down = function() return Device.input.gesture_detector.contact_count ~= 0 end
    self.prepare_cb = function() if self.turn then self:_safe(self._prepare) end end
    self.turn.on_repaint = function()
        UIManager:unschedule(self.prepare_cb)
        UIManager:scheduleIn(PREPARE_S, self.prepare_cb)
    end
    self.turn.on_repaint()
    self:_hook()
end

function PageTurn:stop()
    if not self.turn then return end
    self:_unhook()
    UIManager:unschedule(self.prepare_cb)
    self.turn:free()
    self.turn, self.pages = nil, nil
end

function PageTurn:_fail(err)
    logger.warn("PageTurn: off until the book is opened again:", err)
    self.failed = true
end

-- Runs one of our own functions; an error turns the plugin off and never reaches KOReader
function PageTurn:_safe(fn, ...)
    if self.failed then return end
    local ok, res = pcall(fn, self, ...)
    if ok then return res end
    self:_fail(res)
end

---------------------------------------------------------------- KOReader's functions around page turns
function PageTurn:_hook()
    local reader = self.ui.rolling or self.ui.paging
    self.wrapped = {}
    -- fn(ges, original) runs instead of reader[name]
    local function wrap(name, fn)
        local own, original = rawget(reader, name), reader[name]
        local new = function(r, ...)
            if not self.turn then return original(r, ...) end
            return fn(function(...) return original(r, ...) end, ...)
        end
        reader[name] = new
        self.wrapped[#self.wrapped + 1] = { name = name, own = own, new = new }
    end
    wrap("onPan", function(original, arg, ges)
        if self.ours or self:_safe(self._startDrag, ges) then return true end
        return original(arg, ges)
    end)
    for _, name in ipairs{ "onPanRelease", "onSwipe" } do
        wrap(name, function(original, arg, ges)
            if not self.ours or not ges then return original(arg, ges) end
            self.ours = false
            self:_safe(function() self.turn:release(ms(ges.time)) end)
            return true
        end)
    end
    wrap("onHandledAsSwipe", function(original, ...) -- a menu or gesture took this one
        self.turn:cancel()
        return original(...)
    end)
    wrap("onGotoViewRel", function(original, diff, key, ...)
        -- only for a real button or key: KOReader then gives it along. Taps, automatic turns and gestures don't, a search gives true.
        if type(key) == "table" and key.key and self:_safe(self._press, diff) then return true end
        return original(diff, key, ...)
    end)
    wrap("onKeyRepeat", function(original, ...)
        self.held = true
        local done = original(...)
        self.held = false
        return done
    end)
end

function PageTurn:_unhook()
    local reader = self.ui.rolling or self.ui.paging
    for _, w in ipairs(self.wrapped) do
        -- if another plugin wrapped it after us, ours stays inside theirs and just passes everything on
        if rawget(reader, w.name) == w.new then reader[w.name] = w.own end
    end
end

---------------------------------------------------------------- touch
-- Is the book shown in a way we can turn, with nothing else going on?
function PageTurn:_ready()
    local ui = self.ui
    return not self.failed and self.pacer:usable() and self.pages:ready()
        and not ui.highlight.select_mode and not ui.highlight.hold_pos
        and not (ui.keyselection and ui.keyselection:isActive())
        and UIManager:getTopmostVisibleWidget() == ui
end

function PageTurn:_prepare()
    if self.turn.active or self.turn.finger_down() or not self:_ready() then return end
    self.pages:prepare()
end

-- KOReader shows every gesture to plugins before its touch zones get it. We only watch, and keep just two,
-- both only while a page is lifted: the quick way out and back, and a tap by another finger.
function PageTurn:onGesture(ges)
    if ges.ges == "touch" and not (self.turn and self.turn:dragging()) then self.ours, self.asked = false, false end
    if self.turn then return self:_safe(self._watch, ges) end
end

function PageTurn:_watch(ges)
    local turn = self.turn
    if ges.ges == "touch" then
        if turn:dragging() then return end -- a second finger
        self.touched_at = ms(ges.time)
        turn:clear() -- the page before may still be landing: finish it, this touch is for the next one
    elseif ges.ges == "pan" then
        turn:move(ges.pos.x, ges.pos.y, ms(ges.time))
    elseif ges.ges == "multiswipe" and turn:dragging() then
        local way = ges.multiswipe_directions
        if way == "west east" or way == "east west" then -- out and back: the page follows, KOReader would jump
            turn:release(ms(ges.time))
            return true
        end
        turn:cancel()
    elseif ges.ges == "tap" and turn:dragging() then -- another finger or the palm: KOReader would turn a page
        turn:cancel()
        return true
    end
end

-- Has both pages drawn. False when this device has now been too slow at it too often.
function PageTurn:_getReady(dir)
    local t = now_ms()
    self.pages:touch(dir)
    local took = now_ms() - t
    if self.pages:busy() then return true end -- says nothing about the device
    self.slow = took > SLOW_MS and self.slow + 1 or 0
    if self.slow < SLOW_MAX then return true end
    self.pages:drop()
    self:_fail("getting ready takes " .. math.floor(took) .. " ms")
end

-- The first pan of a touch decides whether it is a page turn
function PageTurn:_startDrag(ges)
    if self.asked then return false end
    self.asked = true
    local G = G_reader_settings
    if ges.from_mousewheel or ges.mousewheel_direction or not ges.start_pos or not self.touched_at
        or math.abs(ges.relative.x) <= math.abs(ges.relative.y)
        or G:isTrue("page_turns_disable_swipe") or G:isTrue("swipe_to_go_back")
        or G:isTrue("swipe_to_follow_nearest_link") or G:isTrue("swipe_to_jump_to_latest_bookmark")
        or not self:_ready() then
        return false
    end
    self.turn:clear()
    local start, dir = ges.start_pos, (ges.relative.x < 0) ~= self.turn:rightToLeft() and 1 or -1
    if not self:_getReady(dir) then return false end
    self.ours = self.turn:start(dir, start.x, start.y, self.touched_at)
    if not self.ours then self.pages:rest() end
    if self.ours then
        self.turn:move(ges.pos.x, ges.pos.y, ms(ges.time))
        -- While KOReader waits for a long press it runs nothing else unless the finger moves, and the page would hang.
        -- This is no long press any more.
        local input = Device.input
        for slot in pairs(input.gesture_detector.active_contacts or {}) do input:clearTimeout(slot, "hold") end
    end
    return self.ours
end

---------------------------------------------------------------- buttons
-- A button was pressed. True: we turn the page. Otherwise KOReader does, at once.
function PageTurn:_press(diff)
    local turn, now = self.turn, now_ms()
    local hurry = self.held or turn.active or now - (self.pressed_at or -HURRY_MS) < HURRY_MS
    self.pressed_at = now
    turn:stop() -- a page that was still landing has turned
    return not hurry and G_reader_settings:isTrue("pageturn_buttons") and (diff == 1 or diff == -1)
        and self:_ready() and self:_getReady(diff) and turn:press(diff)
end

---------------------------------------------------------------- things that end a turn early
function PageTurn:_interrupt()
    if self.turn then self.turn:stop() end
end
function PageTurn:onSuspend()
    self:_interrupt()
    if self.turn then UIManager:unschedule(self.prepare_cb) end
end
PageTurn.onSetDimensions = PageTurn._interrupt

function PageTurn:onPageUpdate() -- something else went to another page
    if self.turn and self.turn.active then
        self.turn.result = "back"
        self.turn:stop()
    end
end

PageTurn.onCloseDocument = PageTurn.stop
PageTurn.onCloseWidget = PageTurn.stop

return PageTurn
