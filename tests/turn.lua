-- Whole turns: SEED picks the mix. The clock runs 4 times too fast, and the screen gets a pretend wait.
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local ffi, UIManager, Screen, Device = require("ffi"), require("ui/uimanager"), require("device").screen, require("device")
    local time, P = require("ui/time"), os.getenv("PLUGIN")
    local seed = tonumber(os.getenv("SEED") or 1); math.randomseed(seed)
    local wait = 12000
    local function now() return time.to_us(time.now()) / 1000 * 4 end
    pcall(ffi.cdef, "int usleep(unsigned int);")
    Screen.mech_wait_update_complete = function() end
    Screen.refreshWaitForLast = function() ffi.C.usleep(wait) end
    local W, H = Screen:getWidth(), Screen:getHeight()
    local sent, anim = {}, nil
    for _, f in ipairs{ "refreshFast", "refreshA2" } do
        local real = Screen[f]
        Screen[f] = function(self, x, y, w, h, ...) sent[#sent + 1] = { f, x, y, w, h }; return real(self, x, y, w, h, ...) end
    end
    Screen.setSwipeAnimations = function(_, on) anim = on end
    Device.canDoSwipeAnimation = function() return true end
    G_reader_settings:saveSetting("swipe_animations", true)
    local pages = dofile(P .. "/pages.lua").new(ui)
    local turn = dofile(P .. "/turn.lua").new(ui, pages, dofile(P .. "/pacer.lua").new(Screen, now), now)
    local updates, ends = 0, 0
    ui.handleEvent = function(self, ev, ...)
        if ev.handler == "onPageUpdate" then updates = updates + 1 elseif ev.handler == "onEndOfBook" then ends = ends + 1; return true end
        return getmetatable(ui).__index.handleEvent(self, ev, ...)
    end
    local function settled() for _ = 1, 400 do if not turn.active then break end T.sleep(.005) end UIManager:forceRePaint(); return not turn.active end
    local function same_as_koreader()
        local shown = T.copy(Screen.bb, W, H); T.repaint(ui)
        local d = T.differ(shown, Screen.bb, W, 0, H); shown:free(); return d
    end
    local function drag(dir, x0, x1, ms, y0, y1)
        local t0 = now()
        pages:touch()
        if not turn:start(dir, x0 * W, y0 * H, t0) then return false end
        while now() - t0 < ms do
            local k = (now() - t0) / ms
            turn:move((x0 + (x1 - x0) * k) * W, (y0 + (y1 - y0) * k) * H, now()); T.sleep(.004)
        end
        return turn:release(now())
    end

    local function flick(dir)
        local x, t = (dir > 0 and .85 or .15) * W, now()
        if not turn:start(dir, x, H / 2, t) then return false end
        turn:move(x - dir * .3 * W, H / 2, t + 80)
        return turn:release(t + 82) == "turn"
    end

    if seed == 1 then -- one check per rule
        ui.rolling:onGotoPage(5); T.repaint(ui)
        pages:touch(); local flat, frame = T.copy(pages.now, W, H), nil
        sent = {}
        turn:start(1, W * .92, H / 2, now()); turn:move(W * .84, H / 2, now() + 60)
        repeat T.sleep(.005) until #sent > 0; frame = T.copy(Screen.bb, W, H)
        T.check("the first update is the whole page, already lifted", sent[1][1] == "refreshFast" and sent[1][4] == W and sent[1][5] == H and T.differ(flat, frame, W, 0, H) > 1000)
        turn:move(W * .6, H / 2, now()); T.sleep(.05)
        sent = {}; T.repaint(ui)
        T.check("KOReader repaints during a drag: the lifted page stays", T.differ(turn.frame, Screen.bb, W, 0, H) == 0)
        turn:move(W * .5, H / 2, now()); T.sleep(.05)
        T.check("and the next update is a whole one", sent[1] and sent[1][1] == "refreshFast")
        turn:cancel(); T.check("cancelled: ends", settled()); T.check("cancelled: same page, whole", ui.rolling.current_page == 5 and same_as_koreader() == 0)
        -- a touch while the page is landing
        updates = 0; pages:touch(); flick(1); T.sleep(.03)
        T.check("still landing", turn.active)
        turn:stop(); UIManager:forceRePaint(); pages:touch()
        local seen = T.copy(pages.now, W, H); T.repaint(ui); local real = T.copy(Screen.bb, W, H); pages.ink(real)
        T.check("touched while landing: that turn is done, the next starts from the real page", ui.rolling.current_page == 6 and T.differ(seen, real, W, 0, H) == 0)
        flick(1); settled()
        T.check("and both turns count", ui.rolling.current_page == 7 and updates == 2, updates)
        T.check("KOReader's own animation is off after our turn", anim == false)
        -- KOReader's own full refresh every N pages
        local N, before = UIManager.FULL_REFRESH_COUNT, UIManager.refresh_count
        wait = 40000; for _ = 1, 8 do pages:touch(); flick(1); settled() end; wait = 12000
        T.check("each turn counts once towards KOReader's full refresh", UIManager.refresh_count == (before + 8) % N, UIManager.refresh_count)
        -- both ends
        ui.rolling:onGotoPage(1); T.repaint(ui); pages:touch()
        T.check("nothing lifts before the first page", not turn:start(-1, 100, 100, now()) and not flick(-1) and not turn.active)
        ui.rolling:onGotoPage(ui.document:getPageCount()); T.repaint(ui); pages:touch()
        T.check("nothing lifts after the last page", not turn:start(1, 100, 100, now()) and not flick(1) and not turn.active)
        ui.rolling.rendering_state = {}; ui.rolling:onGotoPage(9)
        pages:touch(); T.check("nothing lifts while the book is laid out again", not flick(1)); ui.rolling.rendering_state = nil
        -- an error half way
        ui.rolling:onGotoPage(9); T.repaint(ui); updates = 0
        local failed; turn.on_error = function(err) failed = err end
        pages:touch(); flick(1); T.sleep(.02); turn.curl.paper = function() error("made up") end
        settled(); turn.curl.paper = nil
        T.check("an error in a step: the page still turns, once", failed and ui.rolling.current_page == 10 and updates == 1, updates)
        T.check("and a whole page is shown", same_as_koreader() == 0)
    end

    -- a mix of everything
    ui.rolling:onGotoPage(seed == 2 and 2 or 8 * seed); T.repaint(ui)
    local page, count, last, bad, finished, stuck = ui.rolling.current_page, ui.document:getPageCount(), "", 0, 0, 0
    updates = 0
    for _ = 1, 50 do
        local what, dir = math.random(6), math.random() < .6 and 1 or -1
        local y0, y1, turned = math.random(), math.random(), nil
        if what <= 2 then turned = drag(dir, dir > 0 and .92 or .06, dir > 0 and .35 or .75, math.random(150, 700), y0, y1) == "turn"
        elseif what == 3 then turned = drag(dir, dir > 0 and .92 or .06, dir > 0 and .80 or .16, 500, y0, y1) == "turn"
        elseif what == 4 then turned = drag(dir, dir > 0 and .85 or .2, dir > 0 and .6 or .45, 60, y0, y1) == "turn"
        else pages:touch(); turned = flick(dir) end
        if math.random() < .3 then T.sleep(.02); turn:stop() end
        if not settled() then stuck = stuck + 1 end
        if turned then page = page + dir; finished = finished + 1 end
        if page < 1 or page > count or ui.rolling.current_page ~= page then bad = bad + 1; page = ui.rolling.current_page; last = last .. " " .. what .. ":" .. dir end
        if same_as_koreader() ~= 0 then bad = bad + 1; last = last .. " picture" .. what end
    end
    T.check("50 mixed turns: right page and right picture every time", bad == 0, bad .. last)
    T.check("every turn came to an end", stuck == 0)
    T.check("one page event per finished turn, none for falling back", updates == finished, updates .. " of " .. finished)
    T.check("no picture is kept between turns", pages.now == nil)
end)
