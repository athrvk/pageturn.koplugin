-- Page-turn buttons, pressed where the device's driver would. KOReader without the plugin says where the presses have to lead:
-- however they come, none may be lost and none may turn a page later.
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, UIManager, Event, Device = require("device").screen, require("ui/uimanager"), require("ui/event"), require("device")
    local W, H, pt = Screen:getWidth(), Screen:getHeight(), ui.pageturn
    local reader, paper, updates, G = ui.rolling or ui.paging, 0, 0, G_reader_settings
    ui.handleEvent = function(self, ev, ...)
        if ev.handler == "onPageUpdate" then updates = updates + 1 end
        return getmetatable(ui).__index.handleEvent(self, ev, ...)
    end
    T.slow_screen(20)
    -- KOReader skips repeats that come less than this after the last, so how many count is chance: here they all do
    Device.key_repeat = { [require("ffi").C.REP_PERIOD] = 0 }
    local function run(act, with)
        T.sleep(1.1); pt:stop(); reader:onGotoPage(20); T.repaint(ui)
        if with then
            pt:start()
            local press = pt.turn.press
            pt.turn.press = function(...) local up = press(...); if up then paper = paper + 1 end return up end
        end
        paper, updates = 0, 0
        act(); T.sleep(.05)
        for _ = 1, 300 do if not (pt.turn and pt.turn.active) then break end T.sleep(.01) end
        UIManager:forceRePaint(); local shown = T.copy(Screen.bb, W, H); T.repaint(ui)
        local d = T.differ(shown, Screen.bb, W, 0, H - 40); shown:free()
        return reader.current_page, updates, d
    end
    -- name, what is done, how many turns are like paper
    local function case(name, act, sheets)
        local want, events = run(act)
        local page, got, wrong = run(act, true)
        T.check(name, page == want and got == events and paper == sheets and wrong == 0,
            ("page %d, KOReader's %d, events %d of %d, paper %d, wrong %d"):format(page, want, got, events, paper, wrong))
    end
    local function press(key, n, pause) return function() for i = 1, n or 1 do if i > 1 then T.sleep(pause) end T.key(key) end end end
    local flick = { { W * .85, H * .6 }, { W * .55, H * .6, 90 } }
    case("on at first", press("RPgFwd"), 1)
    G:saveSetting("pageturn_buttons", false); case("switched off: the button is KOReader's", press("RPgFwd"), 0)
    G:saveSetting("pageturn_buttons", true)
    for _, key in ipairs{ "RPgFwd", "LPgFwd", "RPgBack", "LPgBack" } do case(key .. " turns like paper", press(key), 1) end
    case("two calm presses", press("RPgFwd", 2, 1.2), 2)
    case("five quick presses: one like paper, the others at once", press("RPgFwd", 5, .1), 1)
    case("forward, and back before it has landed", function() T.key("RPgFwd"); T.sleep(.1); T.key("RPgBack") end, 1)
    case("held down: the first like paper, the others at once", function() T.key("RPgFwd", 1000) end, 1)
    Device:invertButtons(); case("buttons swapped in KOReader", press("RPgFwd"), 1); Device:invertButtons()
    ui.view.inverse_reading_order = true; case("read from right to left: the same buttons", press("RPgFwd"), 1); ui.view.inverse_reading_order = false
    case("automatic turning is no button", function() ui:handleEvent(Event:new("GotoViewRel", 1)) end, 0)
    case("nor is a tap", function() T.tap(W * .8, H * .6) end, 0)
    case("the menu is open", function() ui.menu:onShowMenu(); T.sleep(.2); T.key("RPgFwd"); T.closeAll(ui) end, 0)
    for _, on in ipairs{ true, false } do
        G:saveSetting("pageturn_buttons", on)
        local with = on and "" or " (switched off)"
        case("a button while a flicked page lands: both count" .. with, function() T.drag(flick); T.sleep(.1); T.key("RPgFwd") end, 0)
        case("a finger holds the page: only the button counts" .. with, function()
            if not pt.turn then return T.key("RPgFwd") end -- KOReader alone would count the swipe as well
            T.drag({ { W * .9, H * .6 }, { W * .5, H * .6, 300 } }, true); T.key("RPgFwd"); T.sleep(.1); T.touch(0, -1, W * .5, H * .6)
        end, 0)
    end
    G:saveSetting("pageturn_buttons", true)
    -- a page turner that comes when the menu is already there
    local keys, menu = Device.hasKeys, {}; Device.hasKeys = function() return false end; G:delSetting("pageturn_buttons_seen"); pt:addToMainMenu(menu)
    local lines = menu.pageturn.sub_item_table; local before = #lines; T.sleep(1.1); T.key("RPgFwd"); T.sleep(1.2)
    T.check("no buttons, no switch for them; the first press brings it", before == 4 and #lines == 5 and lines[2] == pt.buttons_item, before .. " > " .. #lines); Device.hasKeys = keys
    local last = ui.document:getPageCount(); reader:onGotoPage(last); T.repaint(ui); T.sleep(1.1)
    local ends = 0; ui.handleEvent = function(self, ev, ...) if ev.handler == "onEndOfBook" then ends = ends + 1; return true end return getmetatable(ui).__index.handleEvent(self, ev, ...) end
    T.key("RPgFwd"); T.sleep(.1); T.check("the end of the book is KOReader's", ends == 1 and reader.current_page == last and not pt.turn.active)
    -- the first picture answers the press
    reader:onGotoPage(20); T.repaint(ui); T.sleep(1.2)
    local first, n, step = nil, 0, pt.pacer._send
    pt.pacer._send = function(self, how, bb, ...) n = n + 1; if n == 1 then first = T.differ(bb, pt.pages.now, W, 0, H) elseif n == 2 then T.shot("button") end return step(self, how, bb, ...) end
    T.key("RPgFwd"); T.sleep(1.2); T.check("the page is up in the first picture", first and first > 20000, first); T.note("pictures in a turn:", n)
end)
