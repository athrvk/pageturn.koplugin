-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[
Pictures of pages in PDFs and comics. Works like pages.lua, with two differences:
- A page can take KOReader a second to draw. While a finger waits we only use what KOReader has drawn already (it does the next page
  ahead by itself); if a page is not there, KOReader turns it.
- Which part of which page comes next depends on zoom, crop and direction. We let KOReader's own function find out, on a copy.
]]
local Blitbuffer = require("ffi/blitbuffer")
local DocCache = require("document/doccache")
local Geom = require("ui/geometry")
local bit = require("bit")
local ffi = require("ffi")
local band, lshift, rshift = bit.band, bit.lshift, bit.rshift

local here = debug.getinfo(1, "S").source:match("^@(.*/)")
local Pages = dofile(here .. "pages.lua")
local Paged = setmetatable({ plain_back = true }, { __index = Pages }) -- pictures would only make blotches on the back of the page
Paged.__index = Paged

local function nothing() end
-- A stand-in for one of KOReader's objects: what is written to it stays in it
local function copyOf(object, own) return setmetatable(own, { __index = object }) end

function Paged.new(ui)
    return setmetatable({ ui = ui, seen = {} }, Paged)
end

---------------------------------------------------------------- grey as black dots
-- Lighter than LIGHT turns white and darker than DARK black, so that paper stays clean and letters solid; in between it's dots, always in
-- the same places of the page.
local DARK, LIGHT = 56, 232
local GRID = { { 0, 8, 2, 10 }, { 12, 4, 14, 6 }, { 3, 11, 1, 9 }, { 15, 7, 13, 5 } }
local LIMITS = {}
for y = 1, 4 do
    LIMITS[y] = {}
    for x = 1, 4 do LIMITS[y][x] = math.floor((DARK + (LIGHT - DARK) * (GRID[y][x] + 0.5) / 16) / 2) end -- halved: of 7 bits
end
-- The same for four pixels at a time, starting at column x: 128 - limit in each byte
local function four(row, x)
    local v = 0
    for k = 3, 0, -1 do v = v * 256 + 128 - row[(x + k) % 4 + 1] end
    return bit.tobit(v)
end

local function dots_run(p, n, add)
    for i = 0, n - 1 do
        local m = band(band(rshift(p[i], 1), 0x7f7f7f7f) + add, 0x80808080)
        p[i] = lshift(m, 1) - rshift(m, 7)
    end
end
function Paged.ink(bb)
    local w, bytes = bb.w, ffi.cast("uint8_t*", bb.data)
    for y = 0, bb.h - 1 do
        local row, p = LIMITS[y % 4 + 1], bytes + y * w
        local lead = -(y * w) % 4 -- pixels before the first whole group of four
        local n = rshift(w - lead, 2)
        dots_run(ffi.cast("int32_t*", p + lead), n, four(row, lead))
        for x = 0, lead - 1 do p[x] = rshift(p[x], 1) >= row[x % 4 + 1] and 255 or 0 end
        for x = lead + 4 * n, w - 1 do p[x] = rshift(p[x], 1) >= row[x % 4 + 1] and 255 or 0 end
    end
    return bb
end

---------------------------------------------------------------- when
-- One page at a time, as wide as the screen or less, and not laid out anew or cleaned up by KOReader (that takes it too long)
function Paged:ready()
    local view, paging, doc = self.ui.view, self.ui.paging, self.ui.document
    return not view.page_scroll and not paging.page_flipping_mode and not paging.bookmark_flipping_mode
        and doc.configurable.text_wrap ~= 1 and not (doc.koptinterface and doc.koptinterface:is_optimizing_page(doc))
        and view.page_area.w <= view.visible_area.w + 1
end
function Paged:whole()
    local view = self.ui.view
    return view.page_area.h <= view.visible_area.h + 1
end
function Paged:columns() return 1 end
function Paged:busy() return false end

function Paged:_stamp() return self.ui.view.state.page .. "/" .. tostring(self.ui.view.visible_area) end

-- The name under which KOReader keeps its picture of the page in this view
function Paged:_name(view)
    local s = view.state
    return self.ui.document:getFullPageHash(s.page, s.zoom, s.rotation, s.gamma, s.saturation)
end

-- Has KOReader drawn what this view shows, and is it still good?
function Paged:_drawn(view)
    local doc, tile = self.ui.document, DocCache:check(self:_name(view))
    local since = doc:getTileCacheValidity()
    return tile and (not since or tile.created_ts and tile.created_ts >= since)
end

-- Called whenever KOReader has painted a page
function Paged:drop()
    local view = self.ui.view
    if self:ready() then self.seen[view.state.page] = self:_name(view) end
    Pages.drop(self)
end

-- Someone who goes back will go on doing so: then the page before is made ready. KOReader hasn't drawn that one, so we have it drawn here,
-- where nobody is waiting.
function Paged:prepare()
    local page = self.ui.view.state.page
    if page ~= self.page then self.ahead = page + 1 == self.page and -1 or 1 end
    self.page = page
    self.unhurried = self.ahead < 0
    local ok, err = pcall(Pages.prepare, self)
    self.unhurried = false
    if not ok then error(err, 0) end
end

function Paged:touch(dir, flat)
    self:rest()
    if self.stamp ~= self:_stamp() then self:_dropOther() end
    local view = self.ui.view
    if not self:_drawn(view) or not self:get(dir) and (dir < 0 or self:hasNext()) then return end
    -- Painting makes KOReader draw the next page right after, if that isn't there: not while a finger is waiting
    local ahead, hint = self.ahead, view.emitHintPageEvent
    self.ahead, self.stamp, view.emitHintPageEvent = dir, self:_stamp(), nothing
    local ok, err = pcall(Pages.touch, self, dir, flat)
    self.ahead, view.emitHintPageEvent = ahead, hint
    if not ok then error(err, 0) end
end

---------------------------------------------------------------- where a turn leads
-- What ReaderView will look like on that page. The sums are those of ReaderZooming:setZoom() and ReaderView:recalculate().
function Paged:_viewOf(page)
    local ui, real = self.ui, self.ui.view
    local view = copyOf(real, { emitHintPageEvent = nothing, state = {} })
    for k, v in pairs(real.state) do view.state[k] = v end
    view.ui = copyOf(ui, { view = view, handleEvent = nothing })
    local s, conf, size, footer = view.state, ui.document.configurable, real.dimen, 0
    s.page = page
    s.zoom = copyOf(ui.zooming, { view = view, ui = view.ui }):getZoom(page) -- also sets view.use_bbox
    if real.footer_visible and not real.footer.settings.reclaim_height then footer = real.footer:getHeight() end
    local all = view:getPageArea(page, s.zoom, s.rotation)
    local seen = Geom:new{ x = all.x, y = all.y, w = size.w, h = size.h - footer }
    if (conf.writing_direction or 0) ~= 0 then seen.x = all.x + all.w - seen.w end
    if conf.zoom_direction and conf.zoom_direction >= 2 and conf.zoom_direction <= 5 then seen.y = all.y + all.h - seen.h end
    seen:offsetWithin(all, 0, 0)
    view.page_area, view.visible_area = all, seen
    s.offset = Geom:new{ x = size.w > seen.w and (size.w - seen.w) / 2 or 0, y = size.h > seen.h and (size.h - seen.h - footer) / 2 or 0 }
    return view
end

-- With automatic crop KOReader has to look at a page before it knows its size, which takes time too. It has done so for the next page,
-- and for those it has shown.
function Paged:_known(page)
    local crop, view = self.ui.document.configurable.trim_page, self.ui.view
    local whole = (self.ui.zooming.zoom_mode or ""):match("^page") -- crop doesn't matter
    return self.unhurried or whole or crop ~= 1 and crop ~= 2 or page > view.state.page and view.hinting
        or self.seen[page] and DocCache:check(self.seen[page]) ~= nil
end

-- The view a turn leads to, or nil where KOReader would not turn the page but move on it, and at either end
function Paged:neighbour(dir)
    local paging, to, unknown = self.ui.paging, nil, false
    local trial = copyOf(paging, {
        ui = copyOf(self.ui, { handleEvent = nothing }),
        view = {
            footer = { onUpdateFooter = nothing },
            PanningUpdate = function(_, x, y) if to then to.visible_area:offsetWithin(to.page_area, x, y) end end,
        },
    })
    function trial._gotoPage(me, page)
        if not self:_known(page) then unknown = true; return end
        to = self:_viewOf(page)
        me.current_page, me.visible_area, me.page_area = page, to.visible_area, to.page_area
    end
    paging.onGotoPageRel(trial, dir)
    return not unknown and to and to.page_area.w <= to.visible_area.w + 1 and to or nil
end

function Paged:hasNext() return self.ui.view.state.page < self.ui.document:getPageCount() end

-- Behind the page before lies this one. Behind the next one lies a page KOReader has not drawn yet.
function Paged:behind(kind)
    local view = self.ui.view
    if not self.place then return Pages.behind(self, kind) end
    if self.place + 1 == view.state.page then return self:draw(copyOf(view, { emitHintPageEvent = nothing }), kind) end
end

---------------------------------------------------------------- drawing
function Paged:draw(view, kind)
    if not self.unhurried and not self:_drawn(view) then return end
    local bb, marks = self.newPicture(kind), self.ui.view.highlight
    bb:fill(Blitbuffer.COLOR_WHITE)
    local boxes = marks.visible_boxes -- taps on highlights use these: they must stay those of the current page
    local ok, err = pcall(function()
        view:drawPageSurround(bb, 0, 0)
        view:drawSinglePage(bb, 0, 0)
        if view.highlight_visible then view:drawSavedHighlight(bb, 0, 0) end
        self:_paintMarks(bb, view.state.page, view.state.page)
    end)
    marks.visible_boxes = boxes
    if ok then return bb end
    bb:free()
    error(err, 0)
end

return Paged
