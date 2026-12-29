-- CHAPTERS=160. Some seconds after a change of layout KOReader loads the book again, even while a finger holds a page up
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, Event = require("device").screen, require("ui/event")
    local W, H = Screen:getWidth(), Screen:getHeight()
    T.slow_screen(20); ui.pageturn:stop(); ui.pageturn:start()
    local pt, doc = ui.pageturn, ui.document
    ui.rolling:onGotoPage(100); T.repaint(ui); T.sleep(.2)
    ui:handleEvent(Event:new("SetFontSize", 30)); T.sleep(1)
    local RUI, at = require("apps/reader/readerui"), doc:getXPointer()
    T.drag({ { W * .85, H * .6 }, { W * .7, H * .6, 150 } }, true); T.sleep(.3)
    local lifted = pt.turn:dragging()
    for _ = 1, 200 do if RUI.instance and RUI.instance ~= ui and RUI.instance.rolling and RUI.instance.pageturn.turn then break end T.sleep(.1) end
    local new = RUI.instance
    T.sleep(1); T.touch(0, -1, W * .7, H * .6); T.sleep(1)
    local same = new ~= ui and new.document:getPageFromXPointer(at) == new.document:getCurrentPage()
    T.check("loaded again under a held page: same page, nothing broken", lifted and same and not new.pageturn.failed, tostring(lifted) .. " " .. tostring(new ~= ui) .. " " .. tostring(same))
    if new == ui then return end
    local go, animated = new.pageturn.turn.start, false
    new.pageturn.turn.start = function(...) animated = go(...); return animated end
    T.drag{ { W * .85, H * .6 }, { W * .4, H * .6, 100 } }; T.sleep(1.5)
    T.check("and the next swipe moves like paper", animated and new.document:getCurrentPage() == new.document:getPageFromXPointer(at) + 1)
end)
