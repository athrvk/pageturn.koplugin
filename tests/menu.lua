-- We have one line in KOReader's own Page turns menu, the last one there (Plugin management lists every plugin), with all our settings in it
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    require("device").canDoSwipeAnimation = function() return os.getenv("ANIM") ~= "no" end
    require("device").hasFrontlight = function() return true end
    local function text(item) return item.text or item.text_func and item.text_func() or "" end
    local hits = {}
    local function find(items, path)
        for i, item in ipairs(items) do
            if text(item):find("Page turn like paper", 1, true) then hits[#hits + 1] = { path = path, at = i, items = items } end
            if item.sub_item_table and text(item) ~= "Plugin management" then find(item.sub_item_table, path .. " > " .. text(item)) end
        end
    end
    if not ui.menu.tab_item_table then ui.menu:setUpdateItemTable() end -- can be made only once
    for _, tab in ipairs(ui.menu.tab_item_table) do find(tab, "") end
    for _, h in ipairs(hits) do
        local rows = {}
        for i, item in ipairs(h.items) do rows[i] = text(item) end
        T.note(h.path, "at", h.at, "of", #h.items, ":", table.concat(rows, " | "))
    end
    T.check("one line, the last in Page turns", #hits == 1 and hits[1].path == " > Taps and gestures > Page turns" and hits[1].at == #hits[1].items, #hits)
    local line, own, names = hits[1].items[hits[1].at], {}, {}
    for _, item in ipairs(line.sub_item_table) do own[text(item):match("^[^:]*")] = item; names[#names + 1] = text(item) .. (item.separator and " ---" or "") end
    T.check("its settings, in two groups and the switch", table.concat(names, " | ") == "Turn pages like paper | Also with page-turn buttons --- | Detail on the moving page: high | Old letters still visible? Clean-up: normal --- | Fold a corner to bookmark: normal hold | Darker fold shadow in brighter light", table.concat(names, " | "))
    -- the detail: high at first, and a change counts from the next turn on
    local pt, Screen = ui.pageturn, require("device").screen
    local main, detail = own["Turn pages like paper"], own["Detail on the moving page"]
    local W, H = Screen:getWidth(), Screen:getHeight()
    T.slow_screen(20); pt:stop(); pt:start()
    local function ticked() local s = ""; for _, i in ipairs(detail.sub_item_table) do s = s .. (i.checked_func() and "x" or "-") end return s end
    local function drawn() -- black on the back of a half turned page
        ui.rolling:onGotoPage(20); T.repaint(ui); T.drag({ { W * .9, H * .5 }, { W * .5, H * .5, 500 } }, true); T.sleep(.2)
        local c, n = pt.turn.curl, 0
        for y = 0, H - 1 do for x = c.ri[y], c.rj[y] - 1 do if c.out[y * W + x] == 0 then n = n + 1 end end end
        T.touch(0, -1, W * .5, H * .5); T.sleep(1.3)
        return n
    end
    local high = drawn(); T.check("high at first", ticked() == "x---" and text(detail) == "Detail on the moving page: high", text(detail))
    detail.sub_item_table[2].callback(); local medium = drawn(); T.check("medium draws less", ticked() == "-x--" and medium > 0 and medium < high, medium .. " < " .. high)
    detail.sub_item_table[3].callback(); local low = drawn(); T.check("low draws nothing there", ticked() == "--x-" and low == 0, low)
    detail.sub_item_table[4].callback(); T.check("zero can be chosen", ticked() == "---x" and text(detail) == "Detail on the moving page: zero", text(detail))
    G_reader_settings:saveSetting("pageturn_detail", "?"); local odd = drawn(); T.check("anything unknown is high", ticked() == "x---" and odd > medium, medium .. " < " .. odd .. ", high was " .. high)
    main.callback(); T.check("greyed out while the main one is off", not detail.enabled_func() and not line.checked_func() and line.enabled_func()); main.callback()
    T.check("and back", detail.enabled_func())
end)
