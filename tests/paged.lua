-- BOOK=t.cbz or t.pdf. PDFs and comics: like paper where KOReader would turn a page that fits the width, and only with a page it has drawn
-- already. KOReader without the plugin says where each turn has to lead, down to the part of the page.
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, UIManager, Event, DocCache = require("device").screen, require("ui/uimanager"), require("ui/event"), require("document/doccache")
    local W, H, pt, view, doc = Screen:getWidth(), Screen:getHeight(), ui.pageturn, ui.view, ui.document
    local pdf, conf, footer = os.getenv("BOOK") == "t.pdf", doc.configurable, view.footer:getHeight()
    local paper, updates, ends, last = 0, 0, 0, doc:getPageCount()
    ui.handleEvent = function(self, ev, ...)
        if ev.handler == "onPageUpdate" then updates = updates + 1 elseif ev.handler == "onEndOfBook" then ends = ends + 1; return true end
        return getmetatable(ui).__index.handleEvent(self, ev, ...)
    end
    T.check("without a screen that can wait: off", pt and not pt.turn and not pt:usable())
    T.slow_screen(20)
    local function drag(way) T.drag{ { W * (.5 - .4 * way), H * .6 }, { W * (.5 + .1 * way), H * .6, 300 } } end
    local function on() drag(-1) end
    local function back() drag(1) end
    local function zoom(mode) return function() ui:handleEvent(Event:new("SetZoomMode", mode)) end end
    local function set(name, value) conf[name] = value; ui:handleEvent(Event:new("ReZoom")) end
    -- from: a page, or two that are gone through. before: what is done there first
    local function run(act, from, before, with)
        pt:stop(); if with then pt:start() end
        for _, page in ipairs(from) do ui.paging:onGotoPage(page); T.repaint(ui); T.sleep(with and .9 or .05) end
        if before then before(); UIManager:forceRePaint(); T.sleep(with and .9 or .05) end
        local pic, wrong = nil, 0
        if with then
            local start = pt.turn.start
            pt.turn.start = function(turn, ...)
                local up = start(turn, ...)
                if up then
                    paper = paper + 1; pic = pt.pages:draw(pt.pages:neighbour(turn.dir))
                    local shown = pt.pages.ink(T.copy(pic, W, H)); wrong = T.differ(shown, pt.pages.other, W, 0, H); shown:free() -- not an old one
                end
                return up
            end
        end
        paper, updates, ends = 0, 0, 0
        act(); T.sleep(.05)
        for _ = 1, 300 do if not (pt.turn and pt.turn.active) then break end T.sleep(.01) end
        T.repaint(ui)
        if pic then wrong = wrong + T.differ(pic, Screen.bb, W, 0, H - footer); pic:free() end
        T.closeAll(ui)
        return table.concat({ ui.paging.current_page, tostring(view.visible_area), "events", updates, ends }, " "), wrong
    end
    local function case(name, sheets, act, from, before)
        local want = run(act, from, before)
        local got, wrong = run(act, from, before, true)
        T.check(name, got == want and paper == sheets and wrong == 0 and not pt.failed, got .. ", KOReader's " .. want .. ", paper " .. paper .. ", wrong " .. wrong)
    end
    local function down() ui.paging:onGotoViewRel(1) end
    local function up() ui.paging:onGotoViewRel(-1) end

    G_reader_settings:saveSetting("pageturn_hold", "off") -- a fold shows more than KOReader's mark; fold.lua looks at those
    T.page_view(ui)
    case("whole page, on", 1, on, { 3 })
    case("back to a page seen before", 1, back, { 2, 3 })
    case("a page KOReader has not drawn: its own turn", 0, back, { 4 }, function() DocCache:clear(); T.repaint(ui); T.sleep(.1) end)
    case("nothing drawn ahead: its own turn", 0, function() if pt.turn then pt.pages:drop() end DocCache:clear(); on() end, { 4 })
    case("someone who goes back gets each page like paper", 2, function() back(); T.sleep(1.5); back() end, { last, last - 1 }, function() DocCache:clear(); T.repaint(ui) end)
    case("two quick ones lose none", 2, function() on(); T.sleep(.05); on() end, { 3 })
    ui.paging:onGotoPage(4); ui.bookmark:toggleBookmark(4); case("to a page with a bookmark", 1, on, { 3 })
    view.inverse_reading_order = true; case("read from right to left", 1, back, { 3 }); view.inverse_reading_order = false
    G_reader_settings:saveSetting("pageturn_buttons", true)
    local lift = 0
    case("a button", 0, function() if pt.turn then local p = pt.turn.press; pt.turn.press = function(...) local r = p(...); lift = r and lift + 1 or lift; return r end end T.key("RPgFwd") end, { 3 })
    T.check("a button lifts it", lift == 1)
    case("the end is KOReader's", 0, on, { last })
    case("nothing before the first page", 0, back, { 1 })
    zoom("pagewidth")()
    case("full width, more of the page below: KOReader moves on it", 0, on, { 3 })
    case("full width, at the bottom", 1, on, { 3 }, down)
    case("full width, back from the top: to the bottom of the page before", 1, back, { 2, 3 })
    case("full width, back at the bottom: KOReader moves up", 0, back, { 3 }, down)
    if not pdf then
        zoom("page")(); case("to a page of another shape", 1, on, { 5 }); case("and from there", 1, on, { 6 }); case("a tall one", 1, on, { 8 })
        zoom("pagewidth")(); case("full width, to a wide page", 1, on, { 5 }, down); case("and back", 1, back, { 5, 6 })
    else
        zoom("contentwidth")(); set("trim_page", 1); case("cropped by itself", 1, on, { 3 }, down); case("and back", 1, back, { 2, 3 }); set("trim_page", 3)
        zoom("page")(); set("contrast", 2); ui:handleEvent(Event:new("GammaUpdate", 2, true)); case("other contrast", 1, on, { 3 }); ui:handleEvent(Event:new("GammaUpdate", 1, true))
        local sel = doc:getTextFromPositions({ page = 4, x = 80, y = 100, zoom = 1, rotation = 0 }, { page = 4, x = 300, y = 130, zoom = 1, rotation = 0 })
        ui.annotation:addItem{ page = 4, pos0 = sel.pos0, pos1 = sel.pos1, pboxes = sel.pboxes, text = sel.text, drawer = "lighten", datetime = "2026-12-29 10:00:00" }
        view:resetHighlightBoxesCache(); case("to a page with a highlight", 1, on, { 3 })
        ui.paging:onGotoPage(4); T.repaint(ui); T.check("the highlight is really there", #view.highlight.visible_boxes > 0)
        conf.text_wrap = 1; ui:handleEvent(Event:new("ReflowUpdated")); case("text laid out anew: KOReader's own", 0, on, { 3 })
        conf.text_wrap = 0; ui:handleEvent(Event:new("ReflowUpdated"))
    end
    zoom("page")()
    ui:handleEvent(Event:new("SetZoomMode", "columns")); case("zoomed in: KOReader's own", 0, on, { 3 }); zoom("page")()
    ui:handleEvent(Event:new("SetScrollMode", true)); T.closeAll(ui); case("continuous: KOReader's own", 0, on, { 5, 3 }); ui:handleEvent(Event:new("SetScrollMode", false))
    -- a slow drag, to look at
    pt:stop(); pt:start(); ui.paging:onGotoPage(3); T.repaint(ui); T.sleep(1)
    T.drag({ { W * .92, H * .5 }, { W * .5, H * .5, 900 } }, true); T.sleep(.2); T.shot("held"); T.touch(0, -1, W * .5, H * .5); T.sleep(1.2)
    -- the book is closed and opened again, whatever the page is doing: then the next drag leads to page
    local RUI = require("apps/reader/readerui")
    for _, c in ipairs{ { "at rest", function() end, 4 }, { "a finger holds the page", function() T.drag({ { W * .9, H * .6 }, { W * .5, H * .6, 300 } }, true) end, 4 },
        { "a page is landing", function() on(); T.sleep(.05) end, 5 } } do
        local old = RUI.instance
        old.paging:onGotoPage(3); T.repaint(old); T.sleep(1); c[2]()
        local ok, err = pcall(old.reloadDocument, old, nil, true); T.touch(0, -1, W * .5, H * .6)
        for _ = 1, 50 do if RUI.instance and RUI.instance ~= old and RUI.instance.pageturn.turn then break end T.sleep(.1) end
        local new = RUI.instance; T.sleep(1); T.closeAll(new)
        local lift, up = new.pageturn.turn.start, false
        new.pageturn.turn.start = function(...) up = lift(...); return up end
        on(); T.sleep(1.2)
        T.check("closed and opened again: " .. c[1], ok and new ~= old and up and new.paging.current_page == c[3] and not old.pageturn.turn, tostring(err) .. " " .. new.paging.current_page)
    end
end)
