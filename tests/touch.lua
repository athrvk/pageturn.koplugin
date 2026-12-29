-- Who gets which touch. PART=1: page turns. PART=2: everything that must go on working as before.
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local UIManager, Screen, Geom, Event = require("ui/uimanager"), require("device").screen, require("ui/geometry"), require("ui/event")
    local time = require("ui/time")
    T.slow_screen(tonumber(os.getenv("WAIT") or 20))
    local W, H, doc = Screen:getWidth(), Screen:getHeight(), ui.document
    local pt = ui.pageturn
    pt:stop(); pt:start() -- it looks at the screen when it starts
    local paper, updates = 0, 0
    for _, f in ipairs{ "start" } do
        local real = pt.turn[f]
        pt.turn[f] = function(...) local ok = real(...); if ok then paper = paper + 1 end return ok end
    end
    ui.handleEvent = function(self, ev, ...)
        if ev.handler == "onPageUpdate" then updates = updates + 1 end
        return getmetatable(ui).__index.handleEvent(self, ev, ...)
    end
    local function rest() T.sleep(.1); for _ = 1, 300 do if not pt.turn.active then break end T.sleep(.01) end UIManager:forceRePaint() end
    local function at(page) T.closeAll(ui); ui.rolling:onGotoPage(page); T.repaint(ui); paper, updates = 0, 0 end
    local function top() return UIManager:getTopmostVisibleWidget() end
    -- does it, then checks how many pages it moved and whether the page moved like paper
    local function case(name, act, move, like_paper, extra)
        at(20); act(); rest()
        local moved, more = ui.rolling.current_page - 20, extra == nil or extra()
        T.check(name, moved == move and (paper > 0) == like_paper and updates == math.abs(move) and more, moved .. " paper " .. paper .. " events " .. updates .. " " .. tostring(more))
        T.closeAll(ui)
    end
    local function set(key, value) G_reader_settings:saveSetting(key, value) end
    local mid = H * .6
    local left = { { W * .9, mid }, { W * .35, mid, 1000 } }
    local flick_left = { { W * .85, mid }, { W * .55, mid, 90 } }

    if os.getenv("PART") == "1" then
        case("slow drag left", function() T.drag(left) end, 1, true)
        case("slow drag right", function() T.drag{ { W * .1, mid }, { W * .75, mid, 1000 } } end, -1, true)
        case("flick left", function() T.drag(flick_left) end, 1, true)
        case("flick right", function() T.drag{ { W * .15, mid }, { W * .45, mid, 90 } } end, -1, true)
        case("short slow drag falls back", function() T.drag{ { W * .9, mid }, { W * .78, mid, 1000 } } end, 0, true)
        case("tap right side", function() T.tap(W * .8, mid) end, 1, false)
        case("tap left side", function() T.tap(W * .08, mid) end, -1, false)
        case("three quick taps lose no page", function() for _ = 1, 3 do T.tap(W * .8, mid); T.sleep(.12) end end, 3, false)
        case("a tap while a flicked page lands: both count", function() T.drag(flick_left); T.sleep(.1); T.tap(W * .8, mid) end, 2, true)
        -- KOReader's own animation: on for taps, off when our page has landed
        local anim, played, drawn, partial, full = false, 0, 0, Screen.refreshPartialImp, Screen.refreshFullImp
        require("device").canDoSwipeAnimation = function() return true end; set("swipe_animations", true)
        Screen.setSwipeAnimations = function(_, on) anim = on end
        -- like the Kindle's screen: the next update plays it, once
        for name, real in pairs{ refreshPartialImp = partial, refreshFullImp = full } do
            Screen[name] = function(...) if anim then played = played + 1 end; anim = false; return real(...) end
        end
        at(20); T.sleep(1.2); local touch = pt.pages.touch; pt.pages.touch = function(...) drawn = drawn + 1; return touch(...) end
        UIManager.refresh_count = 0; played = 0; T.tap(W * .8, mid); T.sleep(.2)
        T.check("a tap gets KOReader's own animation, and we draw nothing for it", played == 1 and drawn == 0 and ui.rolling.current_page == 21, played .. " " .. drawn)
        at(20); UIManager.refresh_count = 0; played = 0; T.drag(flick_left); rest(); T.sleep(.2)
        T.check("a flick does not get it on top of ours", played == 0 and ui.rolling.current_page == 21, played)
        Screen.refreshPartialImp, Screen.refreshFullImp, pt.pages.touch = partial, full, nil; set("swipe_animations", nil)
        case("two quick flicks lose no page", function() T.drag(flick_left); T.sleep(.1); T.drag(flick_left) end, 2, true)
        case("out and back in 0.6 s: the page follows, nothing jumps", function() T.drag{ { W * .9, mid }, { W * .5, mid, 300 }, { W * .92, mid, 300 } } end, 0, true)
        case("a second finger lands: falls back", function()
            T.drag({ { W * .9, mid }, { W * .5, mid, 500 } }, true); T.touch(1, 2, W * .3, H * .3); T.sleep(.1)
            T.touch(1, -1, W * .3, H * .3); T.touch(0, -1, W * .5, mid)
        end, 0, true)
        case("a second finger or the palm taps during a drag: falls back", function()
            T.drag({ { W * .9, mid }, { W * .5, mid, 500 } }, true); T.touch(1, 2, W * .3, H * .3); T.touch(1, -1, W * .3, H * .3); T.sleep(.3)
            T.touch(0, -1, W * .5, mid)
        end, 0, true)
        -- the page is where the finger is, even on a slow screen
        at(20)
        local late, frames, moves = 0, 0, 0
        local real_frame, real_move = pt.turn._frame, pt.turn.move
        pt.turn.frame_cb = function() pt.turn:_try(function(t)
            real_frame(t)
            if t:dragging() then frames = frames + 1; late = math.max(late, math.abs(t.motion.px - T.finger())) end
        end) end
        pt.turn.move = function(...) moves = moves + 1; return real_move(...) end
        T.drag{ { W * .97, mid }, { W * .1, mid, 1500 } }; rest()
        T.check("the page keeps up with the finger", late < W * .04 and frames >= 1000 / (tonumber(os.getenv("WAIT") or 20) + 20) - 1 and moves > 60, ("%.0f px off at worst, %d pictures, %d positions"):format(late, frames, moves))
        T.shot("after")
        return
    end

    set("page_turns_disable_swipe", true); case("swipe turns disabled", function() T.drag(flick_left) end, 0, false); set("page_turns_disable_swipe", nil)
    set("page_turns_disable_tap", true); case("tap turns disabled", function() T.tap(W * .8, mid) end, 0, false); set("page_turns_disable_tap", nil)
    set("swipe_to_jump_to_latest_bookmark", true); case("a swipe setting for links is on: drags are KOReader's", function() T.drag(flick_left) end, 1, false)
    set("swipe_to_jump_to_latest_bookmark", nil)
    case("drag down from the top opens the menu", function() T.drag{ { W * .5, H * .03 }, { W * .5, H * .4, 200 } } end, 0, false, function() return top() ~= ui end)
    case("drag up from the bottom opens the settings", function() T.drag{ { W * .5, H * .97 }, { W * .5, H * .6, 200 } } end, 0, false, function() return top() ~= ui end)
    case("hold and drag selects text", function() T.drag{ { W * .2, H * .3 }, { W * .2, H * .3, 800 }, { W * .7, H * .34, 400 } } end, 0, false,
        function() T.sleep(.3); return ui.highlight.selected_text ~= nil or top() ~= ui end)
    ui.highlight:clear()
    local swiped
    for _, id in ipairs{ "tap_right_bottom_corner", "tap_top_right_corner" } do
        local z = ui._zones[id]
        if z then local real = z.handler; z.handler = function() swiped = id; return true end
            local r = z.gs_range.range
            case("corner tap: " .. id, function() T.tap(r.x + r.w / 2, r.y + r.h / 2) end, 0, false, function() return swiped == id end); z.handler = real
        end
    end
    -- a highlight on page 20
    at(20)
    local sel = doc:getTextFromPositions(Geom:new{ x = W * .6, y = mid }, Geom:new{ x = W * .9, y = mid }, true)
    ui.annotation:addItem{ page = sel.pos0, pos0 = sel.pos0, pos1 = sel.pos1, text = sel.text, drawer = "lighten", datetime = "2026-12-29 10:00:00" }
    ui.view:resetHighlightBoxesCache(); T.repaint(ui)
    local box = ui.view.highlight.visible_boxes[1].rect
    case("tap on a highlight opens it", function() T.tap(box.x + box.w / 2, box.y + box.h / 2) end, 0, false, function() return top() ~= ui end)
    -- a link on the first page of chapter 2
    local link_page
    for p = 1, doc:getPageCount() do ui.rolling:onGotoPage(p); if #(doc:getPageLinks(true) or {}) > 0 then link_page = p break end end
    at(link_page)
    local s = doc:getPageLinks(true)[1]; local seg = s.segments and s.segments[1] or { x0 = s.start_x, y0 = s.start_y, x1 = s.end_x, y1 = s.end_y }
    T.tap((seg.x0 + seg.x1) / 2, (seg.y0 + seg.y1) / 2); rest()
    T.check("tap on a link follows it", ui.rolling.current_page > link_page + 10 and paper == 0, link_page .. " to " .. ui.rolling.current_page)
    -- layouts it leaves alone
    local real = doc.getVisiblePageCount; doc.getVisiblePageCount = function() return 2 end
    at(30); T.tap(W * .8, mid); rest(); T.check("two pages side by side: KOReader's own turn", paper == 0 and ui.rolling.current_page > 30); doc.getVisiblePageCount = real
    ui.view.inverse_reading_order = true
    case("inverse reading order: KOReader's own turn", function() T.drag(flick_left) end, -1, false); ui.view.inverse_reading_order = false
    ui:handleEvent(Event:new("SetViewMode", "scroll")); T.sleep(.3)
    paper = 0; local pos = ui.rolling.current_pos; T.tap(W * .8, mid); T.sleep(.3)
    T.check("scroll mode: KOReader's own", paper == 0 and ui.rolling.current_pos ~= pos)
end)
