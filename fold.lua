-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[
Pages that stay folded. A fold is KOReader's own bookmark for a page, drawn as a folded corner in place of KOReader's small mark. We only
remember how each one was folded, in the settings of the book; bookmarks nobody folded by hand get a small neat fold.
Places on the page are measured from its outer top corner: X towards the hinge, y down. tip = where that corner lies now (see corner.lua).
]]
local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local Device = require("device")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local bit = require("bit")
local band, floor, ceil, min, max, sqrt = bit.band, math.floor, math.ceil, math.min, math.max, math.sqrt

pcall(ffi.cdef, "int memcmp(const void *, const void *, size_t);")

local KEY = "pageturn_folds"
local NEAT = 1.1       -- a neat fold is this much longer than KOReader's mark
local AGAIN_S = 1      -- the next page of a PDF was not drawn yet: look again after this long,
local AGAIN_MAX = 3    -- this many times
local LIGHT_S = 1      -- the front light changed: a fold on the screen follows when it has been left alone for this long
-- The shadow with the front light off or low, in the middle and high: beside the fold, behind it, and how sharp its edge is
local LIGHTS = { [0] = { 0.42, 0.5, 1 }, { 0.5, 0.58, 1.4 }, { 0.58, 0.66, 2 } }

-- 16 greys are all an e-ink screen has. Mixing two of them hides the steps between them.
local MIX = ffi.new("double[16]")
for i, v in ipairs{ 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 } do MIX[i - 1] = (v + 0.5) / 16 end

local Fold = {}
Fold.__index = Fold

function Fold.new(ui, pages, turn)
    local self = setmetatable({ ui = ui, pages = pages, turn = turn, shapes = {}, gone = {}, tries = 0 }, Fold)
    for place, s in pairs(ui.doc_settings:readSetting(KEY) or {}) do
        if type(s) == "table" and tonumber(s.x) and tonumber(s.y) and s.x > 0 and s.y > 0 then self.shapes[place] = { x = s.x, y = s.y } end
    end
    self.again = function() UIManager:setDirty(ui.dialog, "ui", self.region) end
    self.relight = function()
        if not self:_outdated() or Device.screen_saver_mode or turn.active then return end -- a turn paints the page when it ends
        if turn.finger_down and turn.finger_down() then return UIManager:scheduleIn(LIGHT_S, self.relight) end
        self.again()
    end
    self:_hook()
    return self
end

---------------------------------------------------------------- KOReader's mark
function Fold:_hook()
    local ui, dogear = self.ui, self.ui.view.dogear
    self.wrapped = {}
    local function wrap(object, name, fn)
        if not object or not object[name] then return end
        local own, original = rawget(object, name), object[name]
        local new = function(o, ...)
            if self.stopped then return original(o, ...) end
            return fn(function(...) return original(o, ...) end, ...)
        end
        object[name] = new
        self.wrapped[#self.wrapped + 1] = { object = object, name = name, own = own, new = new }
    end
    wrap(dogear, "paintTo", function(original, bb, x, y)
        if self.pages.flat then return end -- somebody is pulling the corner: the page is needed without its fold
        local ok, done = pcall(self.paintTo, self, bb)
        if not ok then self.on_error(done) end
        if not ok or not done then self.region = nil; return original(bb, x, y) end
    end)
    wrap(dogear, "getRefreshRegion", function(original) return self.region or original() end)
    -- What is under a fold can't be seen, so a tap doesn't open it
    for _, name in ipairs{ "link", "highlight" } do
        wrap(ui[name], "onTap", function(original, arg, ges)
            if ges and ges.pos and self:covers(ges.pos.x, ges.pos.y) then return end
            return original(arg, ges)
        end)
    end
end

function Fold:free()
    self.stopped = true
    UIManager:unschedule(self.again)
    UIManager:unschedule(self.relight)
    for _, w in ipairs(self.wrapped) do
        if rawget(w.object, w.name) == w.new then w.object[w.name] = w.own end
    end
    self:_forget()
end

function Fold:_forget()
    if self.kept then
        self.kept.page:free(); self.kept.out:free()
        if self.kept.behind then self.kept.behind:free() end
    end
    self.kept = nil
end

---------------------------------------------------------------- the front light
-- Which of the LIGHTS it is now. Steps, so that the screen is not refreshed for every little change.
function Fold.light()
    if not G_reader_settings:isTrue("pageturn_fold_light") then return 0 end
    local ok, f = pcall(function()
        local power = Device:getPowerDevice()
        return (power:frontlightIntensity() - power.fl_min) / (power.fl_max - power.fl_min)
    end)
    return ok and (f > 2 / 3 and 2 or f > 1 / 3 and 1) or 0
end

function Fold:_outdated() return self.kept and self.region and self.kept.light ~= Fold.light() and self:tip() ~= nil end

function Fold:lightChanged()
    UIManager:unschedule(self.relight)
    if self:_outdated() then UIManager:scheduleIn(LIGHT_S, self.relight) end
end

---------------------------------------------------------------- which page is folded, and how
function Fold:_sheet() return self.pages:columns() == 2 and Screen:getWidth() / 2 or Screen:getWidth() end

-- KOReader's bookmark of the page at this place in the book, or nil
function Fold:_mark(place)
    local index = self.ui.bookmark:getDogearBookmarkIndex(place)
    return index and self.ui.annotation.annotations[index]
end

function Fold:_tipOf(mark)
    local w, s = self:_sheet(), self.shapes[mark.page]
    if s then return { x = s.x * w, y = s.y * w } end
    local neat = NEAT * self.ui.view.dogear.dogear_size
    return { x = neat, y = neat }
end

-- How the page on the screen is folded, or nil
function Fold:tip()
    local mark = self:_mark(self.ui.bookmark:getCurrentPageNumber())
    if mark and self.ui.view.dogear_visible then return self:_tipOf(mark) end
end

-- Folds the page on the screen like this, or makes it flat (nil)
function Fold:keep(tip)
    local bookmark, place, w = self.ui.bookmark, self.ui.bookmark:getCurrentPageNumber(), self:_sheet()
    local mark = self:_mark(place)
    if (mark == nil) ~= (tip == nil) then
        bookmark:toggleBookmark()
        bookmark:setDogearVisibility(place)
        self.ui.view.footer:maybeUpdateFooter()
        mark = self:_mark(place)
    end
    if tip and mark then self.shapes[mark.page] = { x = tip.x / w, y = tip.y / w } end
end

-- A bookmark came or went, whoever did it. One that comes back to its page gets its name, note and fold back.
function Fold:changed(item, index)
    self:_forget()
    if not item or item.drawer or not index then return end
    if index < 0 then
        self.gone[item.page] = item
        return
    end
    for place, old in pairs(self.gone) do
        if self.ui.paging and place == item.page or self.ui.rolling and self.ui.document:getPageFromXPointer(place) == self.ui.document:getPageFromXPointer(item.page) then
            item.text, item.note = old.text or item.text, old.note or item.note
            self.shapes[item.page] = self.shapes[place]
            self.gone[place] = nil
            return
        end
    end
end

function Fold:save()
    local used, any = {}, false
    for _, item in ipairs(self.ui.annotation.annotations) do
        if not item.drawer and self.shapes[item.page] then used[item.page], any = self.shapes[item.page], true end
    end
    if any then self.ui.doc_settings:saveSetting(KEY, used) else self.ui.doc_settings:delSetting(KEY) end
end

-- Is this spot of the screen under a fold, or beside it where the next page shows? far: how near counts too, and then only the fold itself
function Fold.hits(tip, X, y, far)
    local l = sqrt(tip.x * tip.x + tip.y * tip.y)
    local nx, ny = tip.x / l, tip.y / l
    local d = X * nx + y * ny - l / 2
    if d < 0 and not far then return true end
    far = far or 0
    return d >= -far and min(X - 2 * d * nx, y - 2 * d * ny) >= -far
end
function Fold:outer(x) return self.turn:rightToLeft() and x or Screen:getWidth() - 1 - x end
function Fold:covers(x, y)
    local tip = self:tip()
    return tip ~= nil and Fold.hits(tip, self:outer(x), y)
end

-- KOReader's own corner for bookmarks is on the other side from the fold
function Fold:elsewhere() return self.turn:rightToLeft() ~= BD.mirroredUILayout() end

---------------------------------------------------------------- drawing
-- The pixels of a picture: n bytes each; at(X) is where column X, counted from the outer edge, starts in a row
local function plane(bb, n, right, w)
    return { p = ffi.cast("uint8_t*", bb.data), stride = tonumber(bb.stride), n = n, first = right and (w - 1) * n or 0, step = right and -n or n }
end

-- One pixel, darker by s (0 to 1). At night the screen turns everything round, so there it is made lighter.
local function put(o, i, v, s, night, mix)
    v = night and v + (255 - v) * s or v * (1 - s)
    o[i] = 17 * floor(v / 17 + mix)
end
local function put3(o, i, a, j, s, night)
    for c = 0, 2 do
        local v = a[j + c]
        o[i + c] = night and v + (255 - v) * s or v * (1 - s)
    end
    o[i + 3] = 255
end

-- The next page where the corner was: it lies lower, in the shadow along the bend
local function under_run(o, oi, os, b, bi, bs, n, x1, x2, d, nx, deep, dark, night, m)
    for X = x1, x2 - 1 do
        local t = 1 + (X * nx + d) / deep -- 1 at the bend, 0 where the shadow ends
        local i, j = oi + os * X, bi + bs * X
        if t <= 0 then
            for c = 0, n - 1 do o[i + c] = b[j + c] end
        elseif n == 1 then put(o, i, b[j], dark * t * t, night, MIX[m + band(X, 3)])
        else put3(o, i, b, j, dark * t * t, night) end
    end
end

-- The folded part. g: the picture whose text shows on it (faint: through the paper), or nil. qx, qy: the place on the page that lies at X = 0.
local function flap_run(o, oi, os, n, x1, x2, d, nx, qx, qy, fx, fy, round, line, paper, edge, g, gn, gi, gs, gstride, gw, gh, faint, night, m)
    for X = x1, x2 - 1 do
        local x, y = qx + fx * X, qy + fy * X
        local v, s = paper, 0
        if min(x, y) < line then
            v = edge
        else
            if g then
                local ink = g[max(0, min(gh, floor(y))) * gstride + gi + gs * max(0, min(gw, floor(x)))]
                v = v - (255 - ink) * faint
            end
            s = max(0, 1 - (X * nx + d) / round)
            s = 0.2 * s * s
        end
        local i = oi + os * X
        put(o, i, max(0, v), s, night, MIX[m + band(X, 3)])
        if n > 1 then o[i + 1], o[i + 2], o[i + 3] = o[i], o[i], 255 end
    end
end

-- This page beside the folded part, which stands up a little: no shadow at the bend, the widest at the tip, more below than beside it
local function cast_run(o, oi, os, n, x1, x2, d, nx, qx, qy, fx, fy, dark, sharp, night, m)
    for X = x1, x2 - 1 do
        local away, below, beside = X * nx + d, -(qx + fx * X), -(qy + fy * X)
        local t = 1 - max(below / (3 + 0.2 * away), beside / (3 + 0.08 * away))
        if t > 0 and away >= 0 then
            local i = oi + os * X
            t = dark * min(1, t * sharp)
            if n == 1 then put(o, i, o[i], t, night, MIX[m + band(X, 3)]) else put3(o, i, o, i, t, night) end
        end
    end
end

-- Draws the fold into out, which has a copy of the page in it. light: which of the LIGHTS. page: that page, untouched. next_page: the whole screen after a turn.
local function draw(out, page, next_page, tip, n, right, W, two, through, night, light)
    local beside, behind, sharp = unpack(LIGHTS[light])
    local rw, rh = out.w, out.h
    local o, a, b = plane(out, n, right, rw), plane(page, n, right, rw), plane(next_page, n, right, W)
    local l = sqrt(tip.x * tip.x + tip.y * tip.y)
    local nx, ny = tip.x / l, tip.y / l
    local deep, round, line = max(3, min(0.05 * W, 0.22 * l)), max(4, 0.28 * l), max(1.2, W / 900)
    local paper, edge = night and 205 or 255, night and 90 or 105
    local fx, fy = 1 - 2 * nx * nx, -2 * nx * ny
    -- With two pages the back of this one is the page that will lie on the left; with one, the text of this page shines through
    local g, gw, gh = a, rw - 1, rh - 1
    if two then g, gw, gh = plane(next_page, n, not right, W), W / 2 - 1, next_page.h - 1 end
    local gp = (two or through) and g.p or nil
    for y = 0, rh - 1 do
        local m, oi = band(y, 3) * 4, y * o.stride + o.first
        local d = y * ny - l / 2                     -- distance from the bend at X = 0
        local qx, qy = -2 * d * nx, y - 2 * d * ny
        local bend = max(0, min(rw, ceil(-d / nx)))
        local lo, hi = bend, min(rw, (floor(qy / -fy) + 1)) -- the folded part of this row
        if fx > 1e-6 then lo = max(lo, ceil(-qx / fx)) elseif fx < -1e-6 then hi = min(hi, floor(qx / -fx) + 1) elseif qx < 0 then hi = lo end
        lo = min(rw, lo); hi = max(lo, hi)
        under_run(o.p, oi, o.step, b.p, y * b.stride + b.first, b.step, n, 0, bend, d, nx, deep, behind, night, m)
        cast_run(o.p, oi, o.step, n, bend, lo, d, nx, qx, qy, fx, fy, beside, sharp, night, m)
        flap_run(o.p, oi, o.step, n, lo, hi, d, nx, qx, qy, fx, fy, round, line, paper, edge, gp, n, g.first, g.step, g.stride, gw, gh, two and 1 or 0.1, night, m)
        cast_run(o.p, oi, o.step, n, hi, rw, d, nx, qx, qy, fx, fy, beside, sharp, night, m)
    end
end

-- The page after the one that is being painted, in the colours of the screen. Plain paper where there is none, or not yet.
function Fold:_next(kind)
    local pages, doc = self.pages, self.ui.document
    if not pages:busy() then
        local count, share = doc._drawn_images_count, doc._drawn_images_surface_ratio
        local flat = pages.flat
        pages.flat = true
        local ok, bb = pcall(pages.behind, pages, kind)
        pages.flat = flat
        doc._drawn_images_count, doc._drawn_images_surface_ratio = count, share -- KOReader asks for them next, and means the page it painted
        if ok and bb then return bb, true end
    end
    local bb = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), kind)
    bb:fill(Blitbuffer.COLOR_WHITE)
    return bb, false
end

-- Paints the fold of the page that bb is getting. False: not possible here.
-- What was drawn is kept only for the page on the screen. A finger that touches it gets what lies behind from there.
function Fold:paintTo(bb)
    local pages, W, H = self.pages, Screen:getWidth(), Screen:getHeight()
    local place = pages.place or self.ui.bookmark:getCurrentPageNumber()
    local mark, kind = self:_mark(place), bb:getType()
    local n = kind == Blitbuffer.TYPE_BB8 and 1 or kind == Blitbuffer.TYPE_BBRGB32 and 4
    if not mark or not n or not pages:ready() or not pages:whole() or bb:getWidth() ~= W then return false end
    local tip, right, two, night = self:_tipOf(mark), not self.turn:rightToLeft(), pages:columns() == 2, Screen.night_mode and true or false
    if pages.place then pages.other_tip = tip end -- it may be the next to move
    local l2 = tip.x * tip.x + tip.y * tip.y
    local more = 5 + 0.1 * sqrt(l2) -- the shadow
    local rw = min(self:_sheet(), ceil(max(l2 / (2 * tip.x), tip.x) + more))
    local rh = min(H, ceil(max(l2 / (2 * tip.y), tip.y) + more))
    local x0 = right and W - rw or 0
    local page = Blitbuffer.new(rw, rh, kind)
    page:blitFrom(bb, 0, 0, x0, 0, rw, rh)
    local name = table.concat({ tostring(place), tip.x, tip.y, tostring(right), tostring(two), tostring(night), pages:_stamp() }, " ")
    local kept, screen = self.kept, not pages.place and not pages.painting
    local again = kept and kept.name == name
    local light = screen and Fold.light() or 0 -- a moving page is black and white: a deep shadow would be a black bar on it
    if again and (kept.kind ~= kind or kept.light ~= light) and kept.behind and pages.painting then
        local copy = page:copy()
        draw(page, copy, kept.behind, tip, n, right, W, two, not pages.plain_back, night, light)
        bb:blitFrom(page, x0, 0, 0, 0, rw, rh)
        page:free(); copy:free()
        return true
    end
    if not (again and kept.kind == kind and kept.light == light and kept.whole and ffi.C.memcmp(kept.page.data, page.data, page.stride * rh) == 0) then
        local other, whole = self:_next(kind)
        local out = page:copy()
        draw(out, page, other, tip, n, right, W, two, not pages.plain_back, night, light)
        if not screen then
            bb:blitFrom(out, x0, 0, 0, 0, rw, rh)
            other:free(); out:free(); page:free()
            return true
        end
        self:_forget()
        if not again then self.tries = 0 end
        kept = { name = name, kind = kind, page = page, out = out, whole = whole, light = light }
        if n > 1 or light > 0 then -- a finger gets pictures of one byte a pixel, with the plain shadow
            kept.behind = pages.newPicture()
            kept.behind:blitFrom(other, 0, 0, 0, 0, W, H)
        end
        other:free()
        self.kept = kept
        if not whole and pages:hasNext() and self.tries < AGAIN_MAX then
            self.tries = self.tries + 1
            UIManager:unschedule(self.again)
            UIManager:scheduleIn(AGAIN_S, self.again)
        end
    else
        page:free()
    end
    bb:blitFrom(kept.out, x0, 0, 0, 0, rw, rh)
    if screen then self.region = Geom:new{ x = x0, y = 0, w = rw, h = rh } end
    return true
end

return Fold
