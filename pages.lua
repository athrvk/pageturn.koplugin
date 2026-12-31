-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Pictures of book pages, including pages KOReader is not showing. For books with flowing text; paged.lua does PDFs and comics.
local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local bit = require("bit")
local ffi = require("ffi")
local logger = require("logger")
local band, lshift, rshift = bit.band, bit.lshift, bit.rshift

local INK = 150 -- darker than this turns black, the rest white

local Pages = { ahead = 1 } -- the page to have ready while the reader reads: the next one
Pages.__index = Pages

function Pages.new(ui)
    return setmetatable({ ui = ui }, Pages)
end

-- Is the book shown page by page, one or two at a time?
function Pages:ready() return self.ui.view.view_mode == "page" and self:columns() <= 2 end
function Pages:columns() return self.ui.document:getVisiblePageCount() end

-- KOReader is laying the book out: everything takes longer then
function Pages:busy() return self.ui.rolling.rendering_state ~= nil end

function Pages.newPicture(kind)
    local w, h = Screen:getWidth(), Screen:getHeight()
    if kind and kind ~= Blitbuffer.TYPE_BB8 then return Blitbuffer.new(w, h, kind) end
    return Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8, nil, w, w)
end

-- Is the whole page on the screen, with its corners?
function Pages:whole() return true end

-- Makes a picture pure black and white, four pixels at a time
function Pages.ink(bb)
    local n, add = bb.w * bb.h, (128 - (INK - 128)) * 0x01010101
    local p = ffi.cast("int32_t*", bb.data) -- signed, like the results of bit operations
    for i = 0, rshift(n, 2) - 1 do
        local v = p[i]
        local m = band(v, band(v, 0x7f7f7f7f) + add, 0x80808080) -- the top bit of each pixel that is INK or lighter
        p[i] = lshift(m, 1) - rshift(m, 7)
    end
    local q = ffi.cast("uint8_t*", bb.data)
    for i = band(n, -4), n - 1 do q[i] = q[i] >= INK and 255 or 0 end
    return bb
end

---------------------------------------------------------------- the two pages of a turn, in black and white
-- Changes when a picture of the next page may be out of date. Everything else that changes a page makes KOReader repaint the
-- book, and then drop() is called.
function Pages:_stamp()
    local doc = self.ui.document
    return doc:getCurrentPage() .. "/" .. doc:getPartialRerenderingsCount()
end

-- Draws the next page while the reader reads, so that it is there when a finger comes
function Pages:prepare()
    if self.now or self.other then return end
    self:drop()
    self:get(self.ahead)
    self.stamp = self:_stamp()
end

-- Call when a finger starts to drag: draws the page that is on it, and the next one if that is not there yet.
-- Not a copy of the screen: reading its memory is slow, and others write there without showing it (a Kindle's own top bar).
-- flat: without its folded corner, because that is being pulled
function Pages:touch(_, flat)
    self:rest()
    self.now = self.newPicture()
    self.painting, self.flat = true, flat -- for our own part of the repaint, which has nothing to do here
    local ok, err = pcall(self.ui.view.paintTo, self.ui.view, self.now, 0, 0)
    self.painting, self.flat = false, nil
    if not ok then error(err, 0) end
    self.ink(self.now)
    if self.stamp ~= self:_stamp() then self:_dropOther() end
    self:get(self.ahead)
    self.stamp = self:_stamp()
end

-- The page after (1) or before (-1) the current one, or nil if there is none or it can't be drawn now
function Pages:get(dir)
    if self.other_dir ~= dir then
        self:_dropOther()
        self.other_dir = dir
        for _ = 1, 2 do -- the second time when the first one made KOReader lay out that chapter
            local page = self:neighbour(dir)
            local bb, moved = nil, false
            if page then bb, moved = self:draw(page) end
            self.other = bb and self.ink(bb)
            if not moved then break end
        end
    end
    return self.other
end

-- Is there a page after this one?
function Pages:hasNext() return self:neighbour(1) ~= nil end

-- What lies behind the page that is being painted, in the colours of the screen (the caller frees it). Nil: nothing, or not now.
function Pages:behind(kind)
    if self.place and self.now then -- for the folded page a finger is turning to: the finger doesn't wait for this
        if self.other_dir ~= -1 then return end
        local bb = self.newPicture(kind) -- behind the page before lies this one
        bb:blitFrom(self.now, 0, 0, 0, 0, bb:getWidth(), bb:getHeight())
        return bb
    end
    local page = self:neighbour(1)
    return page and (self:draw(page, kind))
end

-- Plain paper, for the last page
function Pages:nothing()
    if not self.empty then
        self.empty = self.newPicture()
        self.empty:fill(Blitbuffer.COLOR_WHITE)
    end
    return self.empty
end

function Pages:_dropOther()
    if self.other then self.other:free() end
    self.other, self.other_dir, self.other_tip = nil, nil, nil
end

-- After a drag that lifts nothing: keeps only the page that is ready ahead
function Pages:rest()
    if self.now then self.now:free() end
    if self.empty then self.empty:free() end
    self.now, self.empty = nil, nil
    if self.other_dir ~= self.ahead or not self.other then self:_dropOther() end
end

function Pages:drop()
    self:rest()
    self:_dropOther()
end

---------------------------------------------------------------- drawing

-- The page after (1) or before (-1) the current one, or nil at either end. Skips hidden parts of the book.
function Pages:neighbour(dir)
    local doc = self.ui.document
    local page = doc:getCurrentPage()
    local step = doc:getVisiblePageCount() > 1 and doc:getVisiblePageNumberCount() or 1 -- 2: both pages on the screen have a number
    if doc:hasHiddenFlows() then
        for _ = 1, step do
            page = dir > 0 and doc:getNextPage(page) or dir < 0 and doc:getPrevPage(page)
            if not page or page <= 0 then return nil end
        end
    else -- like KOReader: getNextPage() goes by an old number of pages after a switch between one and two columns
        page = page + dir * step
    end
    return page > 0 and page <= doc:getPageCount() and page or nil
end

-- What ReaderView:paintTo draws for a page, without the footer and most plugins' marks: those only know the current page.
-- A plugin that can draw for any page says so by having paintPageTo(bb, x, y, page) next to its paintTo.
function Pages:_paint(bb, page)
    local ui, view = self.ui, self.ui.view
    view:drawPageSurround(bb, 0, 0)
    ui.document:drawCurrentViewByPage(bb, view.state.offset.x, view.state.offset.y, view.visible_area, page)
    if view.highlight_visible then
        local boxes = view.highlight.visible_boxes -- taps on highlights use these: they must stay those of the current page
        local ok, err = pcall(view.drawSavedHighlight, view, bb, 0, 0)
        view.highlight.visible_boxes = boxes
        if not ok then error(err, 0) end
    end
    self:_paintMarks(bb, page, ui.document:getXPointer())
end

function Pages:_paintMarks(bb, page, place)
    local view = self.ui.view
    if self.ui.bookmark:isPageBookmarked(place) then
        local outer = self.place
        self.place = place -- a folded corner has to know whose it is
        local ok, err = pcall(view.dogear.paintTo, view.dogear, bb, 0, 0)
        self.place = outer
        if not ok then error(err, 0) end
    end
    for name, module in pairs(view.view_modules) do
        if module.paintPageTo then
            local ok, err = pcall(module.paintPageTo, module, bb, 0, 0, page)
            if not ok then logger.warn("PageTurn:", name, "could not draw on page", page, err) end
        end
    end
end

-- Draws a page into a new picture (the caller frees it). KOReader's own place in the book does not change and no event is
-- sent, but for one case: after a change of layout KOReader lays out a chapter only when one of its pages is drawn, and page
-- numbers shift. Then this gives nil and true, and KOReader has been told, so that it turns from the right page.
function Pages:draw(page, kind)
    local ui, doc = self.ui, self.ui.document
    local here, layouts = doc:getCurrentPage(), doc:getPartialRerenderingsCount()
    local bb = self.newPicture(kind)
    bb:fill(Blitbuffer.COLOR_WHITE)
    -- After a switch between one and two columns KOReader sets this, and then draws the current page whatever page it is asked for
    local no_sync = doc.no_page_sync
    doc.no_page_sync = nil
    local ok, err = pcall(self._paint, self, bb, page)
    doc.no_page_sync = no_sync
    local moved = doc:getPartialRerenderingsCount() ~= layouts
    if moved then
        doc:resetCallCache()
        here = doc:getPageFromXPointer(ui.rolling.xpointer)
    end
    doc:gotoPage(here)
    if moved then ui.rolling:handlePartialRerendering() end
    if ok and not moved then return bb end
    bb:free()
    if not ok then error(err, 0) end
    return nil, moved
end

return Pages
