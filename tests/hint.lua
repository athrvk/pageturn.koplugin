-- The hint about folding a corner: once ever, to someone who turned five pages by hand and never folded one. Run with SEEN=nil
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local UIManager, Screen, G = require("ui/uimanager"), require("device").screen, G_reader_settings
    local W, H, pt = Screen:getWidth(), Screen:getHeight(), ui.pageturn
    T.slow_screen(20)
    local function hint() local w = UIManager:getTopmostVisibleWidget(); return w ~= ui and w.text or nil end
    local function swipe(n) for _ = 1, n do T.drag{ { W * .8, H * .6 }, { W * .3, H * .6, 120 } }; T.sleep(1) end T.sleep(1) end
    local function again(seen) T.closeAll(ui); G:delSetting("pageturn_fold_seen"); if seen then G:saveSetting("pageturn_fold_seen", true) end; pt:stop(); pt:start(); ui.rolling:onGotoPage(20); T.repaint(ui); T.sleep(1) end
    again(); swipe(4); T.check("not after four pages", not hint() and ui.rolling.current_page == 24, ui.rolling.current_page)
    swipe(1); local text = hint()
    T.check("after the fifth", text and text:find(os.getenv("SPEAK") == "de" and "oben rechts" or "top right", 1, true), text); T.shot("hint")
    T.tap(W / 2, H * .8); T.sleep(.3); T.check("a tap closes it and turns nothing", not hint() and ui.rolling.current_page == 25, ui.rolling.current_page)
    swipe(6); T.check("never again", not hint() and ui.rolling.current_page == 31, ui.rolling.current_page)
    for _, ms in ipairs{ 120, 1200 } do -- a swipe, a slow drag
        again(); swipe(5); local up = hint() ~= nil; T.drag{ { W * .8, H * .6 }, { W * .3, H * .6, ms } }; T.sleep(.3)
        T.check("moving the finger closes it too", up and not hint() and ui.rolling.current_page == 25, ui.rolling.current_page)
        swipe(1); T.check("and the next one turns like paper", ui.rolling.current_page == 26 and pt.dragged == 6, ui.rolling.current_page)
    end
    again(); T.drag{ { W * .95, H * .05 }, { W * .7, H * .2, 500 }, { W * .7, H * .2, 700 } }; T.sleep(1)
    T.check("folding one says that the reader knows", G:isTrue("pageturn_fold_seen") and ui.bookmark:isPageBookmarked()); ui.bookmark:onToggleBookmark()
    again(); pt.fold.shapes.x = { x = .2, y = .2 }; swipe(5); T.check("nor when this book has a fold", not hint() and G:isTrue("pageturn_fold_seen")); pt.fold.shapes.x = nil
    again(); G:saveSetting("pageturn_hold", "off"); pt:_foldOrNot(); swipe(6); T.check("not while folding is switched off", not hint()); G:delSetting("pageturn_hold")
    again(); for _ = 1, 6 do T.tap(W * .9, H * .6); T.sleep(.4) end T.sleep(1); T.check("taps don't count", not hint() and G:hasNot("pageturn_fold_seen"))
    again(); ui.view.inverse_reading_order = true; pt.dragged = 5; T.repaint(ui); T.sleep(1.2)
    text = hint(); T.check("read from right to left: the other corner", text and text:find(os.getenv("SPEAK") == "de" and "oben links" or "top left", 1, true), text)
end)
