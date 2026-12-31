dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local pt = ui.pageturn
    -- something else, such as the Kindle's own top bar, writes into the screen's memory without showing it
    do
        local Screen, BB = require("device").screen, require("ffi/blitbuffer")
        local W, H = Screen:getWidth(), Screen:getHeight()
        T.slow_screen(60); pt:stop(); pt:start(); ui.rolling:onGotoPage(20); T.repaint(ui)
        local drawn = 0
        ui.view:registerViewModule("other", { paintTo = function(_, bb) drawn = drawn + 1; bb:paintRect(W / 2, 3, 40, 6, BB.COLOR_BLACK) end }); T.repaint(ui)
        local before = T.copy(Screen.bb, W, H); pt.pages.ink(before)
        Screen.bb:paintRect(0, 0, 200, 30, BB.COLOR_BLACK)
        local touch, wrong = pt.pages.touch, nil
        pt.pages.touch = function(...) touch(...); wrong = T.differ(pt.pages.now, before, W, 0, H) end
        T.drag{ { W * .85, H * .6 }, { W * .5, H * .6, 120 } }; T.sleep(1.3); pt.pages.touch = nil
        T.check("the picture of this page is what KOReader drew, with other plugins' marks and without the foreign bar", wrong == 0 and drawn > 1, wrong)
        ui.rolling:onGotoPage(20); T.repaint(ui); Screen.bb:paintRect(0, 0, 200, 30, BB.COLOR_BLACK)
        T.drag({ { W * .9, H * .6 }, { W * .6, H * .6, 500 } }, true); T.sleep(.1)
        T.check("nor does the bar show on a lifted page", pt.turn.active and Screen.bb:getPixel(2, 2):getColor8().a == 255)
        T.touch(0, -1, W * .6, H * .6); T.sleep(1.2); ui.view.view_modules.other = nil
    end
    -- cleaning up: every step leaves a faint trace, and only a full refresh takes many of them away
    local Screen, UIManager = require("device").screen, require("ui/uimanager")
    T.slow_screen(60); pt:stop(); pt:start()
    local full, every = 0, UIManager.FULL_REFRESH_COUNT
    local real = Screen.refreshFullImp -- on the PC every other kind ends up here too, so those are sent past the counter
    for _, kind in ipairs{ "Partial", "FlashPartial", "UI", "FlashUI", "Fast", "A2" } do Screen["refresh" .. kind .. "Imp"] = real end
    Screen.refreshFullImp = function(...) full = full + 1; return real(...) end
    local function flashes(points, often)
        UIManager.FULL_REFRESH_COUNT = often
        ui.rolling:onGotoPage(20); T.repaint(ui); UIManager.refresh_count = 0; full = 0
        T.drag(points); T.sleep(1.6)
        return full, ui.rolling.current_page
    end
    local W, H = Screen:getWidth(), Screen:getHeight()
    local slow, back, quick = { { W * .9, H * .5 }, { W * .2, H * .5, 2500 } }, { { W * .9, H * .5 }, { W * .4, H * .5, 1300 }, { W * .85, H * .5, 1300 } }, { { W * .9, H * .5 }, { W * .5, H * .5, 150 } }
    local n, page = flashes(slow, 100); T.check("a slow turn ends with one full refresh", n == 1 and page == 21, n, page)
    n, page = flashes(back, 100); T.check("so does a slow drag that falls back", n == 1 and page == 20, n, page)
    n, page = flashes(quick, 100); T.check("a quick turn does not", n == 0 and page == 21, n, page)
    n, page = flashes(slow, 0); T.check("nor does any when the reader has full refreshes switched off", n == 0 and page == 21, n, page)
    -- KOReader's plain refresh redraws every pixel on some devices and only the changed ones on others. There the page would keep
    -- the pale black of the moving pictures, so the turn has to end with the kind that redraws all of it.
    local whole, plain = 0, Screen.refreshFlashPartialImp
    Screen.refreshFlashPartialImp = function(...) whole = whole + 1; return plain(...) end
    local night = Screen.night_mode
    local none = { }
    require("ffi/mxcfb_kindle_h") -- names for the numbers below
    for _, c in ipairs{ -- the device's waveforms: partial, reagl, night is reagl; full refreshes; flashing avoided; drag; redraws by day, by night; full refreshes by day
        { "Kindle Paperwhite 11", 4, 4, true, 100, false, quick, 0, 0 },
        { "older Kindle", 4, 4, false, 100, false, quick, 0, 1 },
        { "Kobo Aura 2", 257, none, false, 100, false, quick, 1, 1 },
        { "Kobo Aura 2, page falls back", 257, none, false, 100, false, { { W * .9, H * .5 }, { W * .8, H * .5, 300 }, { W * .88, H * .5, 300 } }, 1, 1 },
        { "Kobo Aura 2, full refreshes off", 257, none, false, 0, false, quick, 0, 0 },
        { "Kobo Aura 2, flashing avoided", 257, none, false, 100, true, quick, 0, 0 },
        { "Kobo Aura 2, slow turn has its full refresh", 257, none, false, 100, false, slow, 0, 0 },
        -- 6 is GL16, which leaves white alone even when it redraws everything: only a full refresh takes the grey away
        { "Kindle Paperwhite 1", 6, none, false, 100, false, quick, 0, 1, 1 },
        { "Kindle Paperwhite 1, full refreshes off", 6, none, false, 0, false, quick, 0, 0 },
        { "Kindle Paperwhite 1, flashing avoided", 6, none, false, 100, true, quick, 0, 0 },
    } do
        Screen.waveform_partial, Screen.waveform_reagl, Screen.night_is_reagl = c[2], c[3] ~= none and c[3] or nil, c[4]
        G_reader_settings:saveSetting("avoid_flashing_ui", c[6])
        whole = 0; local fulls = flashes(c[7], c[5])
        T.check("redraws of the whole page: " .. c[1], whole == (night and c[9] or c[8]), whole)
        if c[2] == 6 then T.check("full refreshes: " .. c[1], fulls == (night and 0 or c[10] or 0), fulls) end
    end
    G_reader_settings:delSetting("avoid_flashing_ui")
    -- the clean-up the reader chose, or the one that suits the device: what the screen is sent after the last moving picture
    local Device = require("device")
    local sent, a2 = {}, 0
    for _, kind in ipairs{ "Partial", "Full", "UI", "A2" } do
        local name = "refresh" .. kind .. "Imp"; local own = Screen[name]
        Screen[name] = function(...)
            if kind == "A2" then a2, sent = a2 + 1, {} else sent[#sent + 1] = kind end
            return own(...)
        end
    end
    Screen.waveform_partial, Screen.waveform_reagl, Screen.night_is_reagl = 4, 4, true
    local short = { { W * .9, H * .5 }, { W * .8, H * .5, 300 }, { W * .88, H * .5, 300 } }
    local function yes() return true end
    local function no() return false end
    for _, c in ipairs{ -- a Kobo, colour screen; clean-up; drag; full refresh rate; flashing avoided; firm; what is sent by day, by night
        { no, no, nil, quick, 100, false, false, "Partial", "Partial" },
        { no, yes, nil, quick, 100, false, false, "Partial", "Partial" }, -- a Colorsoft
        { yes, no, nil, quick, 100, false, false, "Partial", "Partial" },
        { yes, yes, nil, quick, 100, false, true, "Partial", "Full" }, -- a Libra Colour
        { yes, yes, "strong", short, 100, false, true, "Partial", "Full" }, -- a choice only the test version had
        { yes, yes, "firm", quick, 0, false, true, "Partial", "Partial" },
        { yes, yes, "firm", quick, 100, true, true, "UI", "UI" }, -- KOReader joins its partial and ours, and tones that down
        { yes, yes, "normal", quick, 100, false, false, "Partial", "Partial" },
        { no, no, "firm", quick, 100, false, true, "Partial", "Partial" },
        { no, no, "blink", quick, 0, true, false, "Full", "Full" },
        { no, no, "blink", short, 0, false, false, "Full", "Full" },
    } do
        Device.isKobo, Device.hasColorScreen = c[1], c[2]
        G_reader_settings:saveSetting("pageturn_cleanup", c[3]); G_reader_settings:saveSetting("avoid_flashing_ui", c[6]); UIManager.FULL_REFRESH_COUNT = c[5]
        ui.rolling:onGotoPage(20); T.repaint(ui); UIManager.refresh_count = 0; sent, a2 = {}, 0
        T.drag(c[4]); T.sleep(1.6)
        local got = table.concat(sent, " ")
        T.check(("clean-up: Kobo %s, colour %s, %s, every %d, no flashing %s"):format(c[1](), c[2](), tostring(c[3]), c[5], c[6]),
            got == (night and c[9] or c[8]) and (a2 == 0) == c[7] and not pt.failed, got, a2)
    end
    Device.isKobo, Device.hasColorScreen = nil, nil
    G_reader_settings:delSetting("pageturn_cleanup"); G_reader_settings:delSetting("avoid_flashing_ui")
    UIManager.FULL_REFRESH_COUNT = every
end)
