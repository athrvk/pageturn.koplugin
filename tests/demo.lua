-- Records turns for the pictures in the README: what went to the screen, and when, with the screen of a Kindle (0.13 s a step)
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen, time = require("device").screen, require("ui/time")
    local W, H = Screen:getWidth(), Screen:getHeight()
    T.slow_screen(130); ui.pageturn:stop(); ui.pageturn:start()
    ui.rolling:onGotoPage(tonumber(os.getenv("PAGE") or 6)); T.repaint(ui); T.sleep(1.5)
    local shots = {}
    local function keep() shots[#shots + 1] = { time.now(), T.copy(Screen.bb, W, H) } end
    local pacer = ui.pageturn.pacer
    for _, name in ipairs{ "ink", "step" } do
        local real = pacer[name]
        pacer[name] = function(...) real(...); keep() end
    end
    local function turn(points) keep(); T.drag(points); T.sleep(1.6); keep(); T.sleep(.8) end
    turn{ { W * .93, H * .86 }, { W * .62, H * .70, 900 }, { W * .66, H * .68, 350 }, { W * .22, H * .60, 900 } }
    turn{ { W * .9, H * .55 }, { W * .45, H * .52, 180 } }
    turn{ { W * .08, H * .5 }, { W * .7, H * .5, 900 } }
    keep()
    local f = io.open(os.getenv("SHOTS") .. "/times.txt", "w")
    for i, s in ipairs(shots) do
        s[2]:writePNG(os.getenv("SHOTS") .. string.format("/%03d.png", i))
        f:write(i, " ", string.format("%.0f", time.to_ms(s[1] - shots[1][1])), "\n")
    end
    f:close(); T.check("recorded", #shots > 12, #shots)
end)
