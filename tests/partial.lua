-- CHAPTERS=160. After a change of layout KOReader lays out one chapter at a time, and page numbers shift as others follow.
-- Turns still move like paper, show the right page and skip none, also from one chapter to the next.
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, Event = require("device").screen, require("ui/event")
    local W, H = Screen:getWidth(), Screen:getHeight()
    local above_footer, below_icon = H - ui.view.footer:getHeight(), 200 -- KOReader shows an icon at the top meanwhile
    T.slow_screen(20); ui.pageturn:stop(); ui.pageturn:start()
    local pt, doc, rolling = ui.pageturn, ui.document, ui.rolling
    local pages, shown = pt.pages, nil
    local start = pt.turn.start
    pt.turn.start = function(...)
        local ok = start(...)
        if ok then shown = T.copy(pages.other, W, H) end
        return ok
    end
    local function chapter() return doc:getXPointer():match("DocFragment%[(%d+)%]") end
    local function walk(name, dir, turns, pause)
        local flat, wrong, skipped, crossed, calm = 0, 0, 0, 0, 0
        for _ = 1, turns do
            local before, was = doc:getXPointer(), chapter()
            shown = nil
            if rolling.rendering_state == nil then calm = calm + 1 end
            T.drag{ { W * (dir > 0 and .85 or .2), H * .6 }, { W * (dir > 0 and .4 or .65), H * .6, 100 } }; T.sleep(pause)
            while pt.turn.active do T.sleep(.02) end
            T.repaint(ui)
            if not shown then flat = flat + 1 else
                local now = pages.ink(T.copy(Screen.bb, W, H))
                if T.differ(shown, now, W, below_icon, above_footer) > 0 then wrong = wrong + 1 end
                now:free(); shown:free()
            end
            if doc:getCurrentPage() - doc:getPageFromXPointer(before) ~= dir then skipped = skipped + 1 end
            if rolling.current_page ~= doc:getCurrentPage() then skipped = skipped + 1 end
            if chapter() ~= was then crossed = crossed + 1 end
        end
        T.check(name, flat == 0 and wrong == 0 and skipped == 0 and crossed > 0 and calm == 0 and not pt.failed, string.format(
            "%d turns, plain %d, wrong picture %d, wrong page %d, new chapters %d, KOReader was done %d", turns, flat, wrong, skipped, crossed, calm))
    end
    T.check("this book is laid out in parts", doc:isPartialRerenderingEnabled())
    for i, way in ipairs{ 1, -1 } do
        rolling:onGotoPage(math.floor(doc:getPageCount() / 2)); T.repaint(ui); T.sleep(.2)
        ui:handleEvent(Event:new("SetFontSize", 28 + 2 * i)); T.sleep(.2)
        walk(way > 0 and "forward" or "back", way, 12, tonumber(os.getenv("PAUSE") or 1))
    end
    -- quick swipes, each before the page of the last one has landed, over the start of a chapter
    for i, way in ipairs{ 1, -1 } do
        rolling:onGotoPage(doc:getPageFromXPointer("/body/DocFragment[" .. 60 + 20 * i .. "]/body/h1")); rolling:onGotoRelativePage(-2 * way); T.repaint(ui); T.sleep(.2)
        ui:handleEvent(Event:new("SetFontSize", 24 + i)); T.sleep(.2)
        local from, layouts = doc:getXPointer(), doc:getPartialRerenderingsCount()
        for _ = 1, 8 do T.drag{ { W * (way > 0 and .85 or .2), H * .6 }, { W * (way > 0 and .4 or .65), H * .6, 80 } } end
        while pt.turn.active do T.sleep(.02) end
        T.repaint(ui)
        local went = doc:getCurrentPage() - doc:getPageFromXPointer(from)
        T.check("8 quick swipes " .. (way > 0 and "forward" or "back") .. " are 8 pages", went == 8 * way and rolling.current_page == doc:getCurrentPage()
            and doc:getPartialRerenderingsCount() > layouts and rolling.rendering_state ~= nil, went)
    end
    -- one column to two or back while the book is open: from then on KOReader draws the current page whatever page it is asked for
    local columns = doc:getVisiblePageCount()
    for _, n in ipairs{ 3 - columns, columns } do
        ui:handleEvent(Event:new("SetVisiblePages", n)); T.sleep(.3); T.repaint(ui)
        shown = nil
        T.drag{ { W * .85, H * .6 }, { W * .4, H * .6, 100 } }; while pt.turn.active do T.sleep(.02) end; T.repaint(ui)
        local now = pages.ink(T.copy(Screen.bb, W, H))
        T.check("switched to " .. n .. " column(s): the page that comes is the one that was shown", doc:getVisiblePageCount() == n and shown and T.differ(shown, now, W, below_icon, above_footer) == 0)
        now:free(); if shown then shown:free() end
    end
    -- laying out a chapter takes long on a slow device: that alone must not switch us off
    local touch = pages.touch
    pages.touch = function(...) T.busy(350); return touch(...) end
    local function drags(n) for _ = 1, n do T.drag{ { W * .85, H * .6 }, { W * .8, H * .6, 400 } }; T.sleep(.1); while pt.turn.active do T.sleep(.02) end end end
    drags(4); T.check("slow while the book is being laid out: goes on", not pt.failed and rolling.rendering_state ~= nil)
    local state = rolling.rendering_state
    rolling.rendering_state = nil; drags(4); T.check("slow at other times: steps aside", pt.failed); rolling.rendering_state = state
    pages.touch = nil
end)
