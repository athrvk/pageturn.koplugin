-- Switched off in KOReader's Plugin management: it stops at once, and stays off for the next book, without waiting for a restart
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, Loader = require("device").screen, require("pluginloader")
    local pt, W, H = ui.pageturn, Screen:getWidth(), Screen:getHeight()
    T.slow_screen(20); Loader.show_info = false -- no question about restarting
    local ours, lift = 0, nil
    local function turns() -- does a drag still lift our page?
        ui.rolling:onGotoPage(20); T.repaint(ui); ours = 0
        if pt.turn then
            lift = lift or pt.turn.start
            pt.turn.start = function(...) ours = ours + 1; return lift(...) end
        end
        T.drag{ { W * .9, H * .5 }, { W * .4, H * .5, 200 } }; T.sleep(1.4)
        return ours > 0, ui.rolling.current_page
    end
    local function item(name) -- our line in Plugin management
        for _, group in ipairs(Loader:genPluginManagerSubItem()) do
            for _, i in ipairs(group.sub_item_table) do if i.text == name then return i end end
        end
    end
    if not ui.menu.tab_item_table then ui.menu:setUpdateItemTable() end -- the real menu, made once per book
    local function lines(items) -- how many of our switches stand in it, and how many lines there are besides
        local ours_n, others = 0, 0
        for _, i in ipairs(items) do
            local own = i == pt.menu_item or i == pt.buttons_item or i == pt.detail_item or i == pt.cleanup_item or i == pt.hold_item
            if own then ours_n = ours_n + 1 else others = others + 1 end
            if not own and i.text ~= "Plugin management" then local a, b = lines(i.sub_item_table or i); ours_n, others = ours_n + a, others + b end
        end
        return ours_n, others
    end
    local in_menu, others = lines(ui.menu.tab_item_table)
    local menu = { pageturn = pt.menu_item }
    pt:start(); local on, page = turns(); T.check("on: the page lifts", on and page == 21, page)
    local plugin = item("Page turn like paper")
    local loaded = Loader.loaded_plugins.pageturn
    Loader.loaded_plugins.pageturn = nil -- as in the file browser, where no book is open
    plugin.callback(); pt:stop(); pt:onReaderReady(); on = turns()
    T.check("switched off in the file browser: off in the next book", not on)
    plugin.callback(); pt:onReaderReady(); on = turns(); T.check("and on again", on)
    Loader.loaded_plugins.pageturn = loaded
    plugin.callback()
    on, page = turns(); T.check("switched off with a book open: KOReader turns the page", not on and page == 21, page)
    local left, others_left = lines(ui.menu.tab_item_table); local next_book = {}; pt:addToMainMenu(next_book)
    T.check("our switches leave the menu at once, and nothing else does", in_menu == 5 and left == 0 and others == others_left, in_menu .. " > " .. left .. ", others " .. others .. " > " .. others_left)
    T.check("and are not in the next book's", next(next_book) == nil)
    T.check("our own switch can't bring it back", not menu.pageturn.enabled_func())
    pt:onReaderReady(); on = turns(); T.check("still off in the next book", not on)
    G_reader_settings:delSetting("plugins_disabled")
    pt:onReaderReady(); on = turns(); T.check("deleted: off until KOReader restarts", not on)
end)
