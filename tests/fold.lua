-- Folded corners: which touches fold and unfold, how that goes with KOReader's bookmarks, and what is drawn. Also with COLUMNS=2, NIGHT=true, RTL=1
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local UIManager, Screen, Event = require("ui/uimanager"), require("device").screen, require("ui/event")
    T.slow_screen(20)
    local W, H, pt, reader, view = Screen:getWidth(), Screen:getHeight(), ui.pageturn, ui.rolling or ui.paging, ui.view
    if ui.paging then T.page_view(ui) end
    if os.getenv("RTL") then view.inverse_reading_order = true end
    local rtl = os.getenv("RTL") ~= nil
    pt:stop(); pt:start()
    local two = os.getenv("COLUMNS") == "2"
    local sheet, step = two and W / 2 or W, two and ui.document:getVisiblePageNumberCount() or 1
    -- X counts from the outer edge, in parts of the page that is folded
    local function at(X, y, t) return { rtl and X * sheet or W - 1 - X * sheet, y * H, t } end
    local function rest() T.sleep(.1); for _ = 1, 300 do if not pt.turn.active then break end T.sleep(.01) end UIManager:forceRePaint() end
    local function marked() return ui.bookmark:isPageBookmarked() end
    local function top() return UIManager:getTopmostVisibleWidget() end
    local function page() return ui.rolling and reader.current_page or view.state.page end
    local function clean(p) -- on a page without a bookmark
        T.closeAll(ui); reader:onGotoPage(p - 1); T.repaint(ui); reader:onGotoPage(p); T.repaint(ui)
        if marked() then ui.bookmark:onToggleBookmark(); T.repaint(ui) end
        pt.fold.shapes, pt.fold.gone = {}, {}
    end
    local function drawn() return pt.fold.region and pt.fold:tip() or nil end
    local pull, still = { at(.05, .05), at(.3, .2, 500) }, at(.3, .2, 700)
    local held = { pull[1], pull[2], still }
    local function folded() clean(20); T.drag(held); rest() end
    local start = 20
    clean(20); start = page()

    for _, c in ipairs{ -- touches on a flat page; pages moved, folded
        { "pull, hold, let go: folds", held, 0, true },
        { "from the top edge, first straight down", { at(.45, .01), at(.47, .07, 200), at(.6, .15, 300), at(.6, .15, 700) }, 0, true },
        { "from the outer edge", { at(.01, .25), at(.2, .35, 400), at(.2, .35, 700) }, 0, true },
        { "let go too early: flat", { pull[1], pull[2], at(.3, .2, 200) }, 0, false },
        { "hold, then on over the page: turns", { pull[1], pull[2], still, at(.9, .3, 500) }, step, false },
        { "hold, then back: flat", { pull[1], pull[2], still, at(.05, .05, 500) }, 0, false },
        { "a quick swipe from there turns", { at(.05, .2), at(.5, .22, 150) }, step, false },
        { "sideways with a pause: never folds", { at(.05, .25), at(.3, .25, 400), at(.3, .25, 700) }, 0, false },
        { "the same pull lower down: no fold", { at(.05, .5), at(.3, .65, 500), at(.3, .65, 700) }, 0, false },
    } do
        clean(20); T.drag(c[2]); rest()
        T.check(c[1], page() - start == c[3] and marked() == c[4] and (drawn() ~= nil) == c[4] and top() == ui and not pt.failed, ("moved %d, marked %s"):format(page() - start, tostring(marked())))
        reader:onGotoPage(20); T.repaint(ui); T.closeAll(ui)
    end
    clean(20); T.drag{ at(.3, .02), at(.3, .3, 150) }; T.sleep(.3)
    T.check("a quick swipe down from the top opens the menu", top() ~= ui and not marked()); T.closeAll(ui)
    clean(20); T.drag{ at(.4, .02), at(.44, .3, 200) }; T.sleep(.3)
    T.check("also when it goes inwards a little", top() ~= ui and not marked()); T.closeAll(ui)
    -- KOReader's own corner tap
    local corner = at(.03, .02)
    folded(); local tip = pt.fold:tip()
    T.shot("folded")
    T.tap(corner[1], corner[2]); T.sleep(.3); T.check("a tap on the corner unfolds", not marked() and top() == ui); T.shot("unfolded")
    if not rtl then
        T.tap(corner[1], corner[2]); T.sleep(.3); local again = pt.fold:tip()
        T.check("another one folds it as it was", marked() and again and math.abs(again.x - tip.x) < 1 and math.abs(again.y - tip.y) < 1)
    end
    folded(); T.drag{ at(.25, .12), at(.12, .05, 700) }; rest(); local less = pt.fold:tip()
    T.check("pulled out a little: smaller, still marked", marked() and less and less.x < tip.x and less.y < tip.y, less and less.x)
    folded(); local kept = "nothing"; local keep = pt.fold.keep; pt.fold.keep = function(f, t) kept = t and ("%d %d"):format(t.x, t.y) or "flat"; keep(f, t) end
    T.drag{ at(.25, .12), at(.01, .005, 700) }; rest(); T.check("pulled out: flat", not marked() and page() == start, kept .. " page " .. page())
    folded(); T.drag{ at(.15, .1), at(.6, .12, 150) }; rest(); T.check("a swipe from the fold over the page turns it", page() == start + step)
    for _, c in ipairs{ { "up and out", at(.2, .1), at(.03, .02, 120) }, { "sideways", at(.2, .08), at(.02, .08, 150) }, { "up", at(.1, .12), at(.09, .01, 150) } } do
        folded(); T.drag{ c[2], c[3] }; rest(); T.check("a quick swipe opens the fold: " .. c[1], not marked() and page() == start and top() == ui)
    end
    folded(); T.drag{ at(.1, .6), at(.6, .6, 150) }; rest(); T.check("a swipe beside the fold turns the page", page() == start + step)
    T.drag{ at(.9, .6), at(.4, .6, 300) }; rest(); T.check("going back, it is folded", page() == start and drawn() ~= nil, page()); T.shot("back")
    folded(); T.drag{ at(.2, .1), at(.2, .1, 900) }; T.sleep(.3)
    T.check("a long press on the fold does nothing", top() == ui and not ui.highlight.hold_pos and marked()); T.closeAll(ui)
    local mark = ui.annotation.annotations[ui.bookmark:getDogearBookmarkIndex(ui.bookmark:getCurrentPageNumber())]
    T.check("the fold is an ordinary bookmark", mark and mark.drawer == nil and mark.datetime ~= nil)
    -- a second finger
    folded(); clean(20)
    T.drag({ pull[1], pull[2] }, true); T.touch(1, 2, at(.8, .8)[1], .8 * H); T.sleep(.1); T.touch(1, -1, at(.8, .8)[1], .8 * H); T.sleep(.2)
    T.touch(0, -1, pull[2][1], pull[2][2]); rest(); T.check("the palm lands: flat", not marked() and page() == start)
    clean(20); local on = at(.28, .12)
    T.drag({ pull[1], pull[2] }, true); T.sleep(.05); T.touch(1, 2, on[1], on[2]); T.sleep(.08); T.touch(1, -1, on[1], on[2]); T.sleep(.15)
    T.touch(0, -1, pull[2][1], pull[2][2]); rest(); T.check("a second finger on the bend folds at once", marked() and page() == start and top() == ui); T.sleep(.3)
    clean(20); T.drag(held); rest(); T.check("and the next fold works as before", marked())
    -- interrupted
    clean(20); T.drag({ pull[1], pull[2], still }, true); pt:onSuspend(); T.touch(0, -1, still[1], still[2]); rest()
    T.check("sleep while it is held: nothing saved", not marked() and not pt.turn.active)
    -- bookmarks made and removed elsewhere
    clean(20); ui.bookmark:onToggleBookmark(); T.sleep(.2); local neat = pt.fold:tip()
    T.check("a bookmark made otherwise: a small neat fold", drawn() and neat.x == neat.y and neat.x < .06 * W, neat and neat.x); T.shot("neat")
    ui.bookmark:removeItem(ui.annotation.annotations[ui.bookmark:getDogearBookmarkIndex(ui.bookmark:getCurrentPageNumber())]); T.repaint(ui)
    T.check("deleted: flat", not pt.fold:tip())
    -- saved with the book, and only for bookmarks that are there
    folded(); tip = pt.fold:tip(); pt.fold.shapes.gone = { x = .1, y = .1 }; pt:onSaveSettings()
    local kept, n = ui.doc_settings:readSetting("pageturn_folds"), 0
    for _ in pairs(kept or {}) do n = n + 1 end
    pt:stop(); T.repaint(ui); T.check("switched off: KOReader's own mark", marked() and rawget(view.dogear, "paintTo") == nil); T.shot("off")
    pt:start(); T.repaint(ui); local same = pt.fold:tip()
    T.check("on again: folded as it was", n == 1 and drawn() and math.abs(same.x - tip.x) < 1, n)
    G_reader_settings:saveSetting("pageturn_hold", "off"); pt:_foldOrNot()
    T.check("Hold to fold off: no folds", pt.fold == nil and pt.turn ~= nil)
    G_reader_settings:delSetting("pageturn_hold"); pt:_foldOrNot()
    -- a finished fold costs nothing the second time
    T.repaint(ui); local asked = 0; local real = pt.pages.behind
    pt.pages.behind = function(...) asked = asked + 1; return real(...) end; T.repaint(ui); pt.pages.behind = nil
    T.check("drawn once, then kept", asked == 0 and drawn() ~= nil, asked)
    -- the last page
    local last = ui.document:getPageCount(); reader:onGotoPage(last); T.repaint(ui); T.drag(held); rest()
    T.check("the last page folds too", marked() and drawn() ~= nil and not pt.failed); T.shot("last")
    if ui.rolling then
        reader:onGotoPage(20); T.repaint(ui); ui:handleEvent(Event:new("SetViewMode", "scroll")); T.sleep(.3)
        T.check("scrolling: KOReader's own mark", pt.fold.region == nil and not pt.failed)
    end
end)
