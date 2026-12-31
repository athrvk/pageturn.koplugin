-- What a fold looks like, pixel by pixel, and that it lasts: strokes across it, another font, the book closed and opened. Also with COLUMNS=2, NIGHT=true, RTL=1
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, Event, BB = require("device").screen, require("ui/event"), require("ffi/blitbuffer")
    T.slow_screen(20)
    local W, H, pt, rtl, night = Screen:getWidth(), Screen:getHeight(), ui.pageturn, os.getenv("RTL") ~= nil, Screen.night_mode
    ui.view.inverse_reading_order = rtl
    pt:stop(); pt:start()
    local sheet = os.getenv("COLUMNS") == "2" and W / 2 or W
    local function rest() T.sleep(.1); for _ = 1, 300 do if not pt.turn.active then break end T.sleep(.01) end; T.sleep(.05) end
    local function at(X, y, t) return { rtl and X * sheet or W - 1 - X * sheet, y * H, t } end
    local function go(p) ui.rolling:onGotoPage(p); T.repaint(ui) end
    local function screen() local bb = BB.new(W, H, BB.TYPE_BB8, nil, W, W); ui.view:paintTo(bb, 0, 0); return bb end -- 8 bits a pixel, as on a Kindle
    local function pixel(bb, X, y) return bb:getPixel(rtl and X or W - 1 - X, y):getColor8().a end
    local tip = { x = .3 * W, y = .2 * W } -- a bend from 0.217 W along the top edge to 0.325 W down the side
    tip = { x = .3 * sheet, y = .2 * sheet }
    go(21); local next_page = screen(); go(20); local flat = screen(); local shown = T.copy(Screen.bb, W, H)
    pt.fold:keep(tip); T.repaint(ui); local fold = screen()
    local l = math.sqrt(tip.x ^ 2 + tip.y ^ 2); local nx, ny = tip.x / l, tip.y / l
    local beside, behind, flap, light, edge = 0, 0, 0, 0, 0
    for y = 0, math.floor(.6 * H) do for X = 0, sheet - 1, 1 do
        local d = X * nx + y * ny - l / 2 -- from the bend: behind it, or how far on
        local mx, my = X - 2 * d * nx, y - 2 * d * ny -- the place on the page that would lie here
        local now = pixel(fold, X, y)
        if d < -.25 * l then if now ~= pixel(next_page, X, y) then behind = behind + 1 end
        elseif d > 1 and mx > 4 and my > 4 then flap = flap + 1; if now > (night and 100 or 170) then light = light + 1 end
        elseif d > 1 and math.min(mx, my) > .1 and math.min(mx, my) < .9 then if now < 200 then edge = edge + 1 end
        elseif d > 1 and math.min(mx, my) < -.25 * l and now ~= pixel(flat, X, y) then beside = beside + 1 end
    end end
    T.check("the next page shows where the corner was", behind == 0, behind)
    T.check("the folded part is light paper with an edge", light > (sheet < W and .6 or .85) * flap and flap > 1000 and edge > 100, ("%d of %d, edge %d"):format(light, flap, edge))
    T.check("the rest of the page is untouched", beside == 0, beside)
    T.check("8 and 32 bits a pixel look alike", (function() -- but for the mixing of greys
        local a, sum = T.copy(Screen.bb, W, H), 0
        for y = 0, 400, 7 do for X = 0, 400, 7 do sum = sum + math.abs(pixel(a, X, y) - pixel(fold, X, y)) end end
        return sum / 58 ^ 2 < 12
    end)()); fold:writePNG(os.getenv("SHOTS") .. "/eight.png")
    pt.fold:keep(nil); T.repaint(ui); T.check("flat again: as if nothing had been", T.differ(Screen.bb, shown, W, 0, H - 40) == 0)

    local function marks() local n = 0; for _, a in ipairs(ui.annotation.annotations) do if not a.drawer then n = n + 1 end end return n end
    -- strokes over a small fold, which is where thumbs turn pages: none may lose the bookmark or change the fold
    for _, c in ipairs{ { "short, up and out", at(.06, .05), at(.005, .004, 120) }, { "steep", at(.03, .06), at(.015, .005, 100) }, { "quick, down and in", at(.02, .015), at(.12, .1, 120) },
        { "quick, sideways", at(.02, .02), at(.5, .03, 120) }, { "slow, straight up", at(.02, .05), at(.02, .001, 600) }, { "slow, sideways", at(.02, .02), at(.5, .02, 600) } } do
        T.closeAll(ui); go(40); if marks() == 0 then ui.bookmark:onToggleBookmark(); T.repaint(ui) end
        local before = pt.fold:tip(); T.drag{ c[2], c[3] }; rest(); T.closeAll(ui); go(40); local after = pt.fold:tip()
        T.check("stroke over a neat fold: " .. c[1], marks() == 1 and after and after.x == before.x and after.y == before.y)
    end
    go(40); ui.bookmark:onToggleBookmark(); go(20); ui.bookmark:onToggleBookmark(); T.repaint(ui)
    -- its name and note come back with it
    local mark = ui.annotation.annotations[1]; mark.text, mark.note = "my place", "read again"
    ui.bookmark:onToggleBookmark(); T.repaint(ui); local gone = marks() == 0; ui.bookmark:onToggleBookmark(); T.repaint(ui); mark = ui.annotation.annotations[1]
    T.check("unfolded and folded again: same name and note", gone and marks() == 1 and mark.text == "my place" and mark.note == "read again")
    -- two bookmarks that land on one page
    pt.fold:keep(tip); go(21); ui.bookmark:onToggleBookmark(); go(20)
    ui:handleEvent(Event:new("SetFontSize", 14)); T.sleep(1); T.repaint(ui)
    local place = mark.page; ui.rolling:onGotoXPointer(place, place); T.repaint(ui); local moved = pt.fold:tip()
    T.check("smaller letters: the fold is on the page of its bookmark", moved and marks() == 2 and not pt.failed and ui.bookmark:isPageBookmarked())
    ui:handleEvent(Event:new("SetFontSize", 22)); T.sleep(1); ui.rolling:onGotoXPointer(place, place); T.repaint(ui); moved = pt.fold:tip()
    T.check("and as it was", moved and math.abs(moved.x - tip.x) < 1 and math.abs(moved.y - tip.y) < 1, moved and moved.x)
    -- closed and opened
    local RUI = require("apps/reader/readerui"); ui:reloadDocument()
    for _ = 1, 100 do T.sleep(.1); if RUI.instance and RUI.instance ~= ui and RUI.instance.pageturn and RUI.instance.pageturn.fold then break end end
    local new = RUI.instance; T.sleep(.5); new.rolling:onGotoXPointer(place, place); T.repaint(new); moved = new.pageturn.fold and new.pageturn.fold:tip()
    T.check("the book closed and opened: still folded that way", new ~= ui and moved and math.abs(moved.x - tip.x) < 1 and math.abs(moved.y - tip.y) < 1, moved and moved.x)
end)
