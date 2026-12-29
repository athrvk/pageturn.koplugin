-- The next page is drawn while the reader reads, and is never an old one
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local W, H = require("device").screen:getWidth(), require("device").screen:getHeight()
    local Event, UIManager = require("ui/event"), require("ui/uimanager")
    local pt = ui.pageturn
    T.slow_screen(60); pt:stop(); pt:start()
    local pages, drawn = pt.pages, 0
    local draw = pages.draw
    pages.draw = function(...) drawn = drawn + 1; return draw(...) end
    -- Swipes, and compares the next page used for it with one drawn at that moment
    local function swipe()
        local touch, wrong, at_touch = pages.touch, nil, nil
        pages.touch = function(...)
            local before = drawn; touch(...); at_touch = drawn - before
            local fresh = pages.other and pages.ink(draw(pages, pages:neighbour(1)))
            wrong = fresh and T.differ(pages.other, fresh, W, 0, H); if fresh then fresh:free() end
        end
        local from = ui.rolling.current_page
        T.drag{ { W * .85, H * .6 }, { W * .5, H * .6, 120 } }; pages.touch = nil; T.sleep(.05)
        return wrong == 0, at_touch, function() T.sleep(1.2); return ui.rolling.current_page - from end
    end
    local function check(name, want)
        local right, at_touch, turned = swipe(); turned = turned()
        T.check(name, right and at_touch == want and turned == 1, tostring(right) .. ", drawn at the drag: " .. tostring(at_touch) .. ", turned " .. turned)
    end
    ui.rolling:onGotoPage(20); T.repaint(ui); T.sleep(1.2)
    check("after reading a moment, the next page is ready", 0)
    T.sleep(1); check("and again after a turn", 0)
    ui.rolling:onGotoPage(30); T.repaint(ui); check("a touch before it is ready draws it then", 1)
    T.sleep(1); ui.rolling:onGotoPage(50); UIManager:forceRePaint(); T.sleep(1.2); check("after a jump: the page after that one", 0)
    T.sleep(1); ui:handleEvent(Event:new("SetFontSize", 30)); T.sleep(1.5); check("after a change of text size: laid out the new way", 0)
    T.sleep(1); local touch_only = ui.document:getCurrentPage()
    T.touch(0, 1, W * .5, H * .6); T.touch(0, 1, W * .5, H * .5); T.touch(0, -1, W * .5, H * .5); T.sleep(6)
    ui.rolling:onGotoPage(touch_only); T.repaint(ui); T.sleep(1.2); check("after a touch that turned nothing", 0)
    T.sleep(1); pt:_interrupt(); pt:onSuspend(); ui.rolling:onGotoPage(ui.document:getPageCount()); T.repaint(ui); T.sleep(1.2)
    T.check("at the end of the book there is none, and no harm done", pages.other == nil and not pt.failed)
    pt:stop(); T.repaint(ui); T.sleep(1.2); T.check("switched off: nothing is drawn or kept", pages.other == nil and pages.now == nil)
end)
