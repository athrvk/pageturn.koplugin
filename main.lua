-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[
Page turn like paper: the page lifts, rolls and follows the finger.

KOReader keeps deciding which touch means what. This plugin only steps in where ReaderRolling or ReaderPaging would turn a page: it wraps
the functions KOReader's own touch zones call, on this book's objects only, and puts them back when it stops.
A corner that is pulled and held still stays folded: that is KOReader's bookmark for the page (fold.lua).
Drags and swipes, and page-turn buttons for those who ask for it: a tap turns the page KOReader's way, with its own page turn animation if
that is switched on.
]]
local Device = require("device")
local Screen = Device.screen
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local time = require("ui/time")
local T = require("ffi/util").template

local here = debug.getinfo(1, "S").source:match("^@(.*/)")
local _ = dofile(here .. "texts.lua")
local Pacer, Pages, Turn = dofile(here .. "pacer.lua"), dofile(here .. "pages.lua"), dofile(here .. "turn.lua")
local Paged, Fold = dofile(here .. "paged.lua"), dofile(here .. "fold.lua")

local DETAILS = { high = _("high"), medium = _("medium"), low = _("low"), zero = _("zero") } -- how much of the moving page is drawn
local CLEANUPS = { normal = _("normal"), firm = _("firm"), blink = _("blink") }
local HOLDS = { off = _("off"), short = _("short hold"), default = _("normal hold"), long = _("long hold") }
local HOLD_MS = { short = 300, default = 500, long = 800 } -- holding a pulled corner still for this long folds it
local QUICK_MS, MENU_MS = 200, 500 -- a pull that took less was a flick; one down from the top edge that took less was meant for the menu
local PREPARE_S = 0.7 -- this long after KOReader drew the book, the next page is drawn ahead
local HURRY_MS = 1000 -- buttons pressed faster than this: the reader is leafing through the book, so pages turn at once
local SLOW_MS, SLOW_MAX = 300, 3 -- getting ready took this long, this many times in a row: too slow for this device

local HINT_AFTER = 5 -- pages turned by hand in one sitting before the hint about folding comes, once ever

local pocketbook = Pacer.findPocketbook(Device) -- its own way to wait for the screen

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

-- Takes our line out of KOReader's menu, which is made only once per book
function PageTurn:_leaveMenu(items)
    for i = #(items or {}), 1, -1 do -- a tab is a list itself, a line may have one
        if items[i] == self.menu_item then table.remove(items, i) else self:_leaveMenu(items[i].sub_item_table or items[i]) end
    end
end

-- Can this device and this kind of book do it at all?
function PageTurn:usable()
    return not switchedOff() and (self.ui.rolling or self.ui.paging) ~= nil and (pocketbook or Screen.mech_wait_update_complete) ~= nil and (not self.pacer or self.pacer:usable())
end

function PageTurn:menuText()
    return self:usable() and _("Page turn like paper") or _("Page turn like paper (not on this device)")
end

function PageTurn:addToMainMenu(menu_items)
    if not (self.ui.rolling or self.ui.paging) or switchedOff() then return end
    local function enabled() return G_reader_settings:nilOrTrue("pageturn_enabled") end
    local function on() return self:usable() and enabled() end
    self.buttons_item = {
        text = _("Also with page-turn buttons"),
        help_text = _("The buttons on your device move the page like paper too. That takes about half a second longer. Press quickly, or keep the button pressed, and pages turn at once."),
        enabled_func = on,
        checked_func = function() return G_reader_settings:nilOrTrue("pageturn_buttons") end,
        callback = function() G_reader_settings:flipNilOrTrue("pageturn_buttons") end,
        separator = true,
    }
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
    local details = {
        text_func = function() return T(_("Detail on the moving page: %1"), DETAILS[detail()]) end,
        help_text = _("Does the moving page leave grey marks on your screen? Then choose less detail."),
        enabled_func = on,
        sub_item_table = {
            level("high", _("High: shadows, and text on the back")),
            level("medium", _("Medium: shadows only")),
            level("low", _("Low: only the edge of the page")),
            level("zero", _("Zero: plain paper, leaves the least grey")),
        },
    }
    local cleanup = {
        text_func = function() return T(_("Old letters still visible? Clean-up: %1"), CLEANUPS[Turn.cleanUp()]) end,
        help_text = _("Do you still see letters of the last page after a turn? Try Firm first, then Blink."),
        enabled_func = on,
        sub_item_table = {
            clean("normal", _("Normal: right for most screens")),
            clean("firm", _("Firm: cleaner, but the page moves less smoothly")),
            clean("blink", _("Blink: cleanest, the screen flashes after every turn")),
        },
    }
    local function hold(h, text)
        local item = choice("pageturn_hold", self.holdTime, h, text)
        local save = item.callback
        item.callback = function() save(); self:_foldOrNot() end
        return item
    end
    local folding = {
        text_func = function() return T(_("Fold a corner to bookmark: %1"), HOLDS[self.holdTime()]) end,
        help_text = _("Pull the top corner of the page inwards and keep your finger still. The corner stays folded, and the page is bookmarked. Tap the corner to unfold it."),
        enabled_func = on,
        sub_item_table = {
            hold("off", _("Off: bookmarks look the usual way")),
            hold("short", _("Short: keep still for 0.3 seconds")),
            hold("default", _("Normal: keep still for 0.5 seconds")),
            hold("long", _("Long: keep still for 0.8 seconds")),
        },
    }
    local light = Device:hasFrontlight() and {
        text = _("Darker fold shadow in brighter light"),
        help_text = _("Turn up the screen light, and the shadow of a folded corner gets darker."),
        enabled_func = function() return on() and self.holdTime() ~= "off" end,
        checked_func = function() return G_reader_settings:isTrue("pageturn_fold_light") end,
        callback = function()
            G_reader_settings:flipNilOrFalse("pageturn_fold_light")
            self:onFrontlightStateChanged()
        end,
    } or nil
    local switch = {
        text = _("Turn pages like paper"),
        help_text = _("Drag a page and it moves with your finger. Taps turn pages the usual way."),
        checked_func = enabled,
        callback = function()
            G_reader_settings:flipNilOrTrue("pageturn_enabled")
            if enabled() then self:start() else self:stop() end
        end,
    }
    local items = { switch }
    switch.separator = true
    cleanup.separator = true
    for _, item in ipairs{ details, cleanup, folding, light } do items[#items + 1] = item end
    self.menu_item = { -- one line in KOReader's menu; its tick shows whether we are on
        text_func = function() return self:menuText() end,
        sorting_hint = "page_turns",
        enabled_func = function() return self:usable() end,
        checked_func = enabled,
        sub_item_table = items,
    }
    menu_items.pageturn = self.menu_item
    if Device:hasKeys() or G_reader_settings:isTrue("pageturn_buttons_seen") then self:_showButtons() end
end

-- The switch for buttons is only there when there are any. A page turner can come later than the menu.
function PageTurn:_showButtons()
    local items = self.menu_item and self.menu_item.sub_item_table
    if not items or items[2] == self.buttons_item then return end
    items[1].separator = nil
    table.insert(items, 2, self.buttons_item)
end

function PageTurn.holdTime() -- anything unknown counts as default
    local h = G_reader_settings:readSetting("pageturn_hold")
    return HOLDS[h] and h or "default"
end

function PageTurn:start()
    if self.turn or not self:usable() then return end
    self.failed, self.ours, self.asked, self.slow, self.dragged = false, false, false, 0, 0
    self.pacer = Pacer.new(Screen, now_ms, pocketbook)
    self.pages = (self.ui.rolling and Pages or Paged).new(self.ui)
    self.turn = Turn.new(self.ui, self.pages, self.pacer, now_ms)
    self.turn.on_error = function(err) self:_fail(err) end
    self.turn.finger_down = function() return Device.input.gesture_detector.contact_count ~= 0 end
    self.prepare_cb = function() if self.turn then self:_safe(self._prepare) end end
    self.turn.on_repaint = function()
        UIManager:unschedule(self.prepare_cb)
        UIManager:scheduleIn(PREPARE_S, self.prepare_cb)
    end
    self.turn.folded = function() return self.fold and self.fold:tip() end
    self.turn.on_fold = function(tip)
        if tip then G_reader_settings:saveSetting("pageturn_fold_seen", true) end
        if self.fold then self.fold:keep(tip) end
    end
    self.turn.on_repaint()
    self:_hook()
    self:_foldOrNot()
end

-- Folded corners in place of KOReader's bookmark marks, or not
function PageTurn:_foldOrNot()
    local want = self.turn ~= nil and self.holdTime() ~= "off"
    if want == (self.fold ~= nil) then return end
    if want then
        self:_safe(function()
            self.fold = Fold.new(self.ui, self.pages, self.turn)
            self.fold.on_error = function(err) self:_fail(err) end
        end)
    else
        local fold = self.fold
        self.fold = nil
        for _, act in ipairs{ "save", "free" } do -- also while KOReader closes the book: an error must not reach it
            local ok, err = pcall(fold[act], fold)
            if not ok then self:_fail(err) end
        end
    end
    if not self.closing then UIManager:setDirty(self.ui.dialog, "partial") end
end

function PageTurn:onSaveSettings()
    if self.fold then self:_safe(function() self.fold:save() end) end
end

function PageTurn:onFrontlightStateChanged()
    if self.fold then self:_safe(function() self.fold:lightChanged() end) end
end

function PageTurn:onAnnotationsModified(items)
    if self.fold then self:_safe(function() self.fold:changed(items[1], items.index_modified) end) end
end

function PageTurn:stop()
    if not self.turn then return end
    self:_unhook()
    UIManager:unschedule(self.prepare_cb)
    self.turn:free()
    self.turn = nil
    self:_foldOrNot()
    self.pages = nil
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
            self:_safe(function()
                if self.turn:release(ms(ges.time)) == "turn" then self.dragged = self.dragged + 1 end
            end)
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
    self:_hint()
end

-- Nobody finds folding by chance. Said once, while the finger is away, to someone who turns pages by hand and never folded one.
function PageTurn:_hint()
    if self.dragged < HINT_AFTER or not self.fold or not self.pages:whole() or G_reader_settings:has("pageturn_fold_seen") then return end
    G_reader_settings:saveSetting("pageturn_fold_seen", true)
    if next(self.fold.shapes) then return end -- folded with an older version
    local hint = InfoMessage:new{ text = self.turn:rightToLeft()
        and _("Tip: you can fold a corner to bookmark the page. Pull the top left corner inwards and keep your finger still for a moment.")
        or _("Tip: you can fold a corner to bookmark the page. Pull the top right corner inwards and keep your finger still for a moment.") }
    -- KOReader closes it with a tap only, and someone who swipes would find the book stuck
    for _, ges in ipairs{ "swipe", "pan_release" } do
        hint.ges_events[ges] = { GestureRange:new{ ges = ges, range = Screen:getSize() }, event = "TapClose" }
    end
    UIManager:show(hint)
end

-- KOReader shows every gesture to plugins before its touch zones get it. We only watch, and keep a few: while a page is lifted, the quick
-- way out and back and a tap by another finger; everything about a corner that is being pulled; and long presses on a fold.
function PageTurn:onGesture(ges)
    if ges.ges == "touch" and not (self.turn and self.turn:dragging()) then self.ours, self.asked, self.pulling, self.pinched, self.deaf = false, false, false, false, false end
    if self.turn then return self:_safe(self._watch, ges) end
end

function PageTurn:_watch(ges)
    local turn = self.turn
    if self.deaf then return true end
    if self.pulling then return self:_pull(ges) end
    if self.fold and ges.pos then
        if ges.ges == "pan" and not self.asked and self:_startPull(ges) then return true end
        if ges.ges == "hold" and self:_ready() and self.fold:covers(ges.pos.x, ges.pos.y) then -- KOReader would select words nobody can see
            self.deaf = true
            return true
        end
        if ges.ges == "tap" and self:_tapUnfolds(ges) then return true end
    end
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
function PageTurn:_getReady(dir, flat)
    local t = now_ms()
    self.pages:touch(dir, flat)
    local took = now_ms() - t
    if self.pages:busy() then return true end -- says nothing about the device
    self.slow = took > SLOW_MS and self.slow + 1 or 0
    if self.slow < SLOW_MAX then return true end
    self.pages:drop()
    self:_fail("getting ready takes " .. math.floor(took) .. " ms")
end

-- Could this pan move a page at all?
function PageTurn:_mayDrag(ges)
    local G = G_reader_settings
    return not ges.from_mousewheel and not ges.mousewheel_direction and ges.start_pos and self.touched_at
        and not G:isTrue("page_turns_disable_swipe") and not G:isTrue("swipe_to_go_back")
        and not G:isTrue("swipe_to_follow_nearest_link") and not G:isTrue("swipe_to_jump_to_latest_bookmark")
        and self:_ready()
end

-- While KOReader waits for a long press it runs nothing else unless the finger moves, and the page would hang.
-- This is no long press any more.
local function noLongPress()
    local input = Device.input
    for slot in pairs(input.gesture_detector.active_contacts or {}) do input:clearTimeout(slot, "hold") end
end

-- The first pan of a touch decides whether it is a page turn
function PageTurn:_startDrag(ges)
    if self.asked then return false end
    self.asked = true
    if math.abs(ges.relative.x) <= math.abs(ges.relative.y) or not self:_mayDrag(ges) then return false end
    self.turn:clear()
    local start, dir = ges.start_pos, (ges.relative.x < 0) ~= self.turn:rightToLeft() and 1 or -1
    if not self:_getReady(dir) then return false end
    self.ours = self.turn:start(dir, start.x, start.y, self.touched_at)
    if not self.ours then self.pages:rest() end
    if self.ours then
        self.turn:move(ges.pos.x, ges.pos.y, ms(ges.time))
        noLongPress()
    end
    return self.ours
end

---------------------------------------------------------------- the corner
local function mm() return (Device.display_dpi or Screen:getDPI()) / 25.4 end

-- Does this first pan open a fold: from anywhere on it back towards the page's corner? Only one that is big enough to grab. KOReader's
-- bookmarks look smaller than that: there a tap unfolds.
function PageTurn:_opens(ges, tip)
    if not tip or tip.x * tip.x + tip.y * tip.y < (10 * mm()) ^ 2 then return false end
    local start, X = ges.start_pos, self.fold:outer(ges.start_pos.x)
    local out, up = X - self.fold:outer(ges.pos.x), start.y - ges.pos.y
    return Fold.hits(tip, X, start.y) and out * tip.x + up * tip.y > 0.5 * math.sqrt((out * out + up * up) * (tip.x * tip.x + tip.y * tip.y))
end

-- Does this first pan pull the page's outer top corner? A new fold starts at the outer half of the top edge or the top third of the outer
-- edge; one that is there can be taken anywhere on it.
function PageTurn:_pulls(ges, tip)
    local W, H, start = Screen:getWidth(), Screen:getHeight(), ges.start_pos
    local X = self.fold:outer(start.x)
    local inward, down = self.fold:outer(ges.pos.x) - X, ges.pos.y - start.y
    local on_fold = tip and Fold.hits(tip, X, start.y, 3 * mm())
    if on_fold and down < 0 and inward <= 0 and -down > 0.36 * -inward then -- back out, but not along the edge: that is KOReader's
        return -inward > 0.09 * -down
    end
    local top = start.y < H / 8 and X < W / (self.pages:columns() == 2 and 4 or 2) -- half of the page that folds
    if not (on_fold or top or X < W / 8 and start.y < H / 3) or inward <= 0 then return false end
    if tip and down < 0.36 * inward then return false end -- sideways: an ordinary turn, and the page keeps its fold
    -- From the top edge people begin almost straight down. On the outer edge that is a swipe along it, for warmth or whatever was chosen.
    return down > -inward and (top or down < 5.7 * inward)
end

function PageTurn:_startPull(ges)
    if not self:_mayDrag(ges) or not self.pages:whole() then return false end
    local tip = self.fold:tip()
    local own = self:_opens(ges, tip)
    if not own and not self:_pulls(ges, tip) then return false end
    self.asked = true
    self.turn:clear()
    if not self:_getReady(1, true) then return false end
    local start = ges.start_pos
    self.pulling = self.turn:pull(start.x, start.y, self.touched_at, {
        hold = HOLD_MS[self.holdTime()], mm = mm(), tip = tip, own = own, stuck = not self.pages:hasNext(),
    })
    if not self.pulling then
        self.pages:rest()
        return false
    end
    self.from_top = start.y < Screen:getHeight() / 8
    self.turn:move(ges.pos.x, ges.pos.y, ms(ges.time))
    noLongPress()
    return true
end

-- Everything that happens until the corner is let go. KOReader gets to see none of it, but for flicks that were meant for it.
function PageTurn:_pull(ges)
    local turn, kind = self.turn, ges.ges
    if self.pinched or not turn:dragging() then return true end -- the end is decided, or comes when all fingers are gone (Turn:_frame)
    local t = ms(ges.time)
    if kind == "pan" then
        turn:move(ges.pos.x, ges.pos.y, t)
    elseif kind == "touch" then -- a second finger: it presses the bend, or it is the palm
        local tip = turn.motion:tip()
        if Fold.hits(tip, self.fold:outer(ges.pos.x), ges.pos.y, 8 * mm()) and turn.motion:pinch() then self.pinched = true else turn:cancel() end
    elseif kind == "swipe" or kind == "pan_release" or kind == "multiswipe" then
        local took, motion = t - self.touched_at, turn.motion
        local how = turn:release(t)
        local slant = motion:slant()
        if how == "back" and kind == "swipe" and (self.from_top and slant > 60 and took < MENU_MS -- the menu
            or not motion.own and (took < QUICK_MS and math.abs(slant) > 30 or motion.flicked)) then                             -- a full refresh; a page back
            turn:clear()
            self.pulling, self.asked = false, true
            return
        end
    else
        turn:cancel()
    end
    return true
end

-- KOReader's corner for bookmarks can be on the other side from the fold. Then a tap on the folded corner unfolds it too.
function PageTurn:_tapUnfolds(ges)
    local fold = self.fold
    if not fold:elsewhere() or fold:outer(ges.pos.x) >= Screen:getWidth() / 8 or ges.pos.y >= Screen:getHeight() / 8
        or not self:_ready() or not fold:tip() then return false end
    self.ui.bookmark:onToggleBookmark()
    return true
end

---------------------------------------------------------------- buttons
-- A button was pressed. True: we turn the page. Otherwise KOReader does, at once.
function PageTurn:_press(diff)
    local turn, now = self.turn, now_ms()
    local hurry = self.held or turn.active or now - (self.pressed_at or -HURRY_MS) < HURRY_MS
    self.pressed_at = now
    turn:stop() -- a page that was still landing has turned
    if G_reader_settings:hasNot("pageturn_buttons_seen") then
        G_reader_settings:saveSetting("pageturn_buttons_seen", true)
        self:_showButtons()
    end
    return not hurry and G_reader_settings:nilOrTrue("pageturn_buttons") and (diff == 1 or diff == -1)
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

function PageTurn:onCloseDocument()
    self.closing = true
    self:stop()
end
PageTurn.onCloseWidget = PageTurn.onCloseDocument

return PageTurn
