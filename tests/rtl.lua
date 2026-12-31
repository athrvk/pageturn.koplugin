-- Books read from right to left: every way KOReader has to ask for it, one page or two (COLUMNS=2).
-- KOReader without the plugin says where a swipe has to lead. The page that comes in shows on the side the finger comes from.
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, UIManager, BD = require("device").screen, require("ui/uimanager"), require("ui/bidi")
    local W, H, pt = Screen:getWidth(), Screen:getHeight(), ui.pageturn
    local function swipe(way, keep) T.drag({ { W * (.5 - .4 * way), H * .6 }, { W * (.5 + .1 * way), H * .6, 300 } }, keep) end
    local function at(page) ui.rolling:onGotoPage(page); T.repaint(ui) end
    for _, case in ipairs{ { "neither", false, false }, { "the book's switch", true, false }, { "the language", false, true }, { "both", true, true } } do
        ui.view.inverse_reading_order, BD._mirrored_ui_layout = case[2], case[3]
        local rtl = case[2] ~= case[3]
        for _, way in ipairs{ -1, 1 } do
            pt:stop(); at(21); swipe(way); T.sleep(.1); local want = ui.rolling.current_page
            T.slow_screen(20); pt:start(); at(21); swipe(way, true); T.sleep(.1)
            local turn, strip, wrong = pt.turn, math.floor(W * .05), 0
            local lifted, now, other = turn.active, pt.pages.now, pt.pages.other
            if lifted then
                for y = 0, H - 41 do for x = 0, strip do
                    local from, to = way > 0 and x or W - 1 - x, way > 0 and W - 1 - x or x
                    if turn.frame:getPixel(from, y).a ~= other:getPixel(from, y).a or turn.frame:getPixel(to, y).a ~= now:getPixel(to, y).a then wrong = wrong + 1 end
                end end
            end
            if rtl and way > 0 then T.shot("rtl-" .. (os.getenv("COLUMNS") or 1)) end
            T.touch(0, -1, W * (.5 + .1 * way), H * .6); T.sleep(.1)
            for _ = 1, 300 do if not turn.active then break end T.sleep(.01) end
            local onward = (way < 0) ~= rtl
            T.check(case[1] .. ", finger to the " .. (way < 0 and "left" or "right"), lifted and wrong == 0 and ui.rolling.current_page == want and (want > 21) == onward,
                tostring(lifted) .. ", wrong " .. wrong .. ", page " .. ui.rolling.current_page .. ", KOReader's " .. want)
        end
    end
end)
