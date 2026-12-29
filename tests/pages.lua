-- Hidden pages: right picture, and KOReader must not notice
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, Geom = require("device").screen, require("ui/geometry")
    local pages = dofile(os.getenv("PLUGIN") .. "/pages.lua").new(ui)
    local doc, W = ui.document, Screen:getWidth()
    local above_footer = Screen:getHeight() - ui.view.footer:getHeight()
    T.note("pages in the book:", doc:getPageCount(), "footer", ui.view.footer:getHeight())
    -- page 8 gets a highlight, page 11 a bookmark
    ui.rolling:onGotoPage(8)
    local sel = doc:getTextFromPositions(Geom:new{ x = W * .2, y = 300 }, Geom:new{ x = W * .7, y = 420 }, true)
    ui.annotation:addItem{ page = sel.pos0, pos0 = sel.pos0, pos1 = sel.pos1, text = sel.text, drawer = "lighten", datetime = "2026-12-29 10:00:00" }
    ui.rolling:onGotoPage(11); ui.bookmark:toggleBookmark(11)
    local image
    for p = 1, doc:getPageCount() do ui.rolling:onGotoPage(p); T.repaint(ui); if (doc:getDrawnImagesStatistics() or 0) > 0 then image = p break end end
    for _, case in ipairs{ { "plain", 5 }, { "highlighted", 8 }, { "bookmarked", 11 }, { "picture", image }, { "first", 1 }, { "last", doc:getPageCount() } } do
        local name, n = case[1], case[2]
        ui.rolling:onGotoPage(n == 1 and 2 or n - 1); T.repaint(ui); T.sleep(.05)
        local before = { ui.rolling.current_page, doc:getCurrentPage(), doc:getXPointer(), ui.rolling.xpointer }
        local boxes, events = ui.view.highlight.visible_boxes, 0
        local screen = T.copy(Screen.bb, W, Screen:getHeight())
        ui.handleEvent = function(self, ...) events = events + 1; return getmetatable(ui).__index.handleEvent(self, ...) end
        local pic = pages:draw(n)
        ui.handleEvent = nil
        local after = { ui.rolling.current_page, doc:getCurrentPage(), doc:getXPointer(), ui.rolling.xpointer }
        T.check(name .. ": no events sent", events == 0, events)
        T.check(name .. ": place kept", table.concat(before, "|") == table.concat(after, "|"))
        T.check(name .. ": highlight taps kept", ui.view.highlight.visible_boxes == boxes)
        T.repaint(ui)
        T.check(name .. ": current page still paints the same", T.differ(screen, Screen.bb, W, 0, above_footer) == 0)
        ui.rolling:onGotoPage(n); T.repaint(ui)
        local d = T.differ(pic, Screen.bb, W, 0, above_footer)
        T.check(name .. ": same as KOReader's page", d == 0, d)
        if name == "highlighted" then T.check("the highlight is really there", #ui.view.highlight.visible_boxes > 0); T.shot("highlight") end
        if name == "bookmarked" then T.check("the bookmark is really there", ui.view.dogear_visible); T.shot("bookmark") end
        pic:free(); screen:free()
    end
    -- other plugins' drawings: only from those that can draw for any page
    do
        local modules, got, black = ui.view.view_modules, nil, require("ffi/blitbuffer").COLOR_BLACK
        ui.rolling:onGotoPage(5); T.repaint(ui)
        modules.any_page = { paintTo = function() end, paintPageTo = function(_, bb, x, y, page) got = table.concat({ x, y, page, doc:getCurrentPage() }, " "); bb:paintRect(0, 0, 9, 9, black) end }
        modules.this_page = { paintTo = function(_, bb) bb:paintRect(20, 0, 9, 9, black) end }
        modules.broken = { paintTo = function() end, paintPageTo = function() error("broken") end }
        local ok, pic = pcall(pages.draw, pages, 6)
        T.check("a plugin that can draw for any page does so on the hidden page", ok and pic:getPixel(4, 4):getColor8().a == 0 and got == "0 0 6 6", got)
        T.check("one that only knows the current page does not", ok and pic:getPixel(24, 4):getColor8().a == 255)
        T.check("one that fails spoils nothing", ok and pic ~= nil and doc:getCurrentPage() == 5, not ok and pic)
        modules.any_page, modules.this_page, modules.broken = nil, nil, nil
    end
    ui.rolling.rendering_state = {}
    T.check("refuses while KOReader is laying the book out again", pages:draw(5) == nil)
    ui.rolling.rendering_state = nil
    -- the book is laid out again in the middle of drawing a hidden page
    ui.rolling:onGotoPage(5); T.repaint(ui)
    local count, real = 0, doc.getPartialRerenderingsCount
    doc.getPartialRerenderingsCount = function() count = count + 1; return count end
    T.check("laid out again while drawing: no picture, place kept", pages:draw(6) == nil and doc:getCurrentPage() == 5)
    doc.getPartialRerenderingsCount = real
    -- black and white copies
    local grey = require("ffi/blitbuffer").new(259, 1, require("ffi/blitbuffer").TYPE_BB8, nil, 259, 259)
    local g, ok = require("ffi").cast("uint8_t*", grey.data), true
    for i = 0, 258 do g[i] = i % 256 end
    pages.ink(grey)
    for i = 0, 258 do ok = ok and g[i] == (i % 256 >= 150 and 255 or 0) end
    T.check("every grey becomes the right one of black and white", ok); grey:free()
    ui.rolling:onGotoPage(1); T.check("nothing before the first page", pages:neighbour(-1) == nil and pages:neighbour(1) == 2)
    ui.rolling:onGotoPage(doc:getPageCount()); T.check("nothing after the last page", pages:neighbour(1) == nil)
    ui.rolling:onToggleHideNonlinear(); T.sleep(.5)
    local jump
    for p = 1, doc:getPageCount() - 1 do if doc:getPageFlow(p) == 0 and doc:getPageFlow(p + 1) ~= 0 then jump = p break end end
    ui.rolling:onGotoPage(jump)
    T.check("skips hidden parts of the book", pages:neighbour(1) == doc:getNextPage(jump) and pages:neighbour(1) > jump + 1, jump .. " to " .. tostring(pages:neighbour(1)))
end)
