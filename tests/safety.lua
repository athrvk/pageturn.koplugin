-- Things that go wrong, or get in the way, in the middle of a turn. Also with BOOK=t.pdf
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local UIManager, Screen, Event, InfoMessage = require("ui/uimanager"), require("device").screen, require("ui/event"), require("ui/widget/infomessage")
    local pt, reader = ui.pageturn, ui.rolling or ui.paging
    if ui.paging then T.page_view(ui) end
    T.check("without a screen that can wait: off, and says so", not pt:usable() and pt:menuText():match("not on this device"))
    T.slow_screen(20); pt:stop(); pt:start()
    local W, H, updates = Screen:getWidth(), Screen:getHeight(), 0
    ui.handleEvent = function(self, ev, ...)
        if ev.handler == "onPageUpdate" then updates = updates + 1 end
        return getmetatable(ui).__index.handleEvent(self, ev, ...)
    end
    local function same_as_koreader()
        UIManager:forceRePaint(); local shown = T.copy(Screen.bb, W, H); T.repaint(ui)
        local d = T.differ(shown, Screen.bb, W, 0, H - 40); shown:free(); return d == 0
    end
    local function half_way() T.drag({ { W * .9, H * .6 }, { W * .5, H * .6, 400 } }, true); return pt.turn.active end
    local function let_go() T.touch(0, -1, W * .5, H * .6); T.sleep(.2) end
    local function at(p) T.closeAll(ui); reader:onGotoPage(p); T.repaint(ui); updates = 0 end
    for _, c in ipairs{
        { "suspend", function() ui:handleEvent(Event:new("Suspend")) end },
        { "a new screen size", function() ui:handleEvent(Event:new("SetDimensions", Screen:getSize())) end },
        { "a message on top", function() UIManager:show(InfoMessage:new{ text = "hello" }); T.sleep(.2); T.closeAll(ui) end } } do
        at(20); c[2](); T.sleep(.05); local usual = updates -- KOReader's own events, without a drag
        at(20); local was = half_way(); c[2]()
        local ended = not pt.turn.active
        let_go()
        T.check(c[1] .. " during a drag: whole page, nothing turned", was and ended and reader.current_page == 20 and updates == usual and same_as_koreader(), updates .. " events, usual " .. usual)
    end
    at(20); local was = half_way(); reader:onGotoPage(40); T.sleep(.05); let_go()
    T.check("another plugin jumps during a drag: its page stays", was and reader.current_page == 40 and same_as_koreader(), reader.current_page)
    -- an error while a finger holds the page
    at(20); half_way(); pt.turn.curl.paper = function() error("made up") end
    T.touch(0, 1, W * .4, H * .6); T.sleep(.2); let_go()
    T.check("error in a step: turns once, the plain way", reader.current_page == 21 and updates == 1 and same_as_koreader(), updates)
    pt.turn.curl.paper = nil
    T.tap(W * .8, H * .6); T.sleep(.05)
    T.check("and stays off until the book is opened again", not pt.turn.active and reader.current_page == 22)
    at(20); T.drag{ { W * .85, H * .6 }, { W * .5, H * .6, 150 } }; T.sleep(.1)
    T.check("swipes still turn the plain way", not pt.turn.active and reader.current_page == 21 and updates == 1, reader.current_page)
    -- a device on which getting ready takes far too long
    pt:stop(); pt:start(); at(20); local real = pt.pages.touch
    pt.pages.touch = function(...) require("ffi").C.usleep(400000); return real(...) end
    for _ = 1, 3 do T.drag{ { W * .85, H * .6 }, { W * .5, H * .6, 150 } }; T.sleep(1.2) end
    T.check("getting ready takes far too long, three times: gives up, loses no page", pt.failed and reader.current_page == 23, reader.current_page)
    pt:stop(); pt:start()
    -- a menu or another gesture takes the swipe after the page has lifted
    at(20); half_way(); ui:handleEvent(Event:new("HandledAsSwipe")); T.sleep(1)
    T.check("another gesture takes the swipe: the page falls back", not pt.turn.active and reader.current_page == 20 and updates == 0 and same_as_koreader()); let_go()
    T.check("and its end turns nothing", reader.current_page == 20)
    -- the switch
    pt:stop()
    local clean = true
    for _, f in ipairs{ "onPan", "onPanRelease", "onSwipe", "onHandledAsSwipe", "setupTouchZones" } do clean = clean and rawget(reader, f) == nil end
    T.check("switched off: everything is KOReader's again", clean and ui.view.view_modules.pageturn == nil and pt.turn == nil)
    at(20); T.tap(W * .8, H * .6); T.sleep(.05); T.check("switched off: plain turns", reader.current_page == 21)
    pt:start(); reader:setupTouchZones(); at(20); half_way()
    T.check("switched on: paper", pt.turn.active); let_go(); T.sleep(1)
    -- closing the book half way
    at(20); half_way()
    ui.tearing_down = true
    local ok, err = pcall(ui.onClose, ui, false)
    T.check("closing the book during a turn", ok and pt.turn == nil, err)
end)
