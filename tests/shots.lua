-- Pictures to look at: a drag, a corner drag, a drag right, and the menu
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local W, H = require("device").screen:getWidth(), require("device").screen:getHeight()
    T.slow_screen(60); ui.pageturn:stop(); ui.pageturn:start()
    local function held(name, points) ui.rolling:onGotoPage(20); T.repaint(ui); T.drag(points, true); T.sleep(.2); T.shot(name); T.touch(0, -1, points[#points][1], points[#points][2]); T.sleep(1.3) end
    held("1-roll", { { W * .92, H * .5 }, { W * .5, H * .5, 900 } })
    held("2-corner", { { W * .93, H * .94 }, { W * .45, H * .75, 900 } })
    held("3-back", { { W * .05, H * .5 }, { W * .6, H * .5, 900 } })
    ui.menu:onShowMenu(); T.sleep(.4)
    local items = {}; ui.pageturn:addToMainMenu(items)
    T.check("menu text", items.pageturn.text_func() == "Page turn like paper" and items.pageturn.checked_func() and items.pageturn.enabled_func())
    items.pageturn.callback(); T.check("menu switches off", ui.pageturn.turn == nil and not items.pageturn.checked_func())
    items.pageturn.callback(); T.check("menu switches on", ui.pageturn.turn ~= nil)
end)
