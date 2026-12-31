-- The shadow of a fold follows the front light, when that is switched on: in steps, with one small refresh after the last change
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Device, UIManager, BB = require("device"), require("ui/uimanager"), require("ffi/blitbuffer")
    local Screen, power, pt = Device.screen, Device:getPowerDevice(), ui.pageturn
    local W, H, night = Screen:getWidth(), Screen:getHeight(), Screen.night_mode
    Device.hasFrontlight = function() return true end
    T.slow_screen(20); pt:stop(); pt:start()
    local light = pt.fold.light
    G_reader_settings:saveSetting("pageturn_fold_light", true)
    for _, c in ipairs{ { "Kindle", 0, 24, { 0, 0, 8, 0, 9, 1, 16, 1, 17, 2, 24, 2 } }, { "Kobo", 0, 100, { 1, 0, 34, 1, 67, 2 } }, { "reMarkable", 0, 2047, { 600, 0, 1000, 1, 2047, 2 } }, { "no light", 0, 0, { 0, 0 } } } do
        local fake, was, ok = { fl_min = c[2], fl_max = c[3], frontlightIntensity = function(o) return o.now end }, Device.getPowerDevice, true
        Device.getPowerDevice = function() return fake end
        for i = 1, #c[4], 2 do fake.now = c[4][i]; ok = ok and light() == c[4][i + 1] end
        Device.getPowerDevice = was
        T.check("steps of the light: " .. c[1], ok)
    end
    local function set(v) if v == 0 then power:turnOffFrontlight() else power:setIntensity(v) end end
    local function sum(bb) local n = 0; for y = 0, H * .4, 3 do for x = W * .4, W - 1, 3 do n = n + bb:getPixel(math.floor(x), math.floor(y)):getColor8().a end end return n end
    local function moving() pt.pages:touch(); local s = sum(pt.pages.now); pt.pages:drop(); return s end -- what a finger gets
    set(20); ui.rolling:onGotoPage(20); pt.fold:keep{ x = .3 * W, y = .2 * W }; T.repaint(ui); T.sleep(.2)
    local low, still = T.copy(Screen.bb, W, H), moving(); Screen:shot(os.getenv("SHOTS") .. "/low.png")
    local refreshes, all, own = 0, true, UIManager.setDirty
    UIManager.setDirty = function(o, w, mode, region, ...)
        if w == ui.dialog and mode == "ui" then refreshes = refreshes + 1; all = all and region == pt.fold.region end
        return own(o, w, mode, region, ...)
    end
    local function after(fn) refreshes = 0; fn(); T.sleep(1.4); return refreshes end
    T.check("a little brighter: nothing happens", after(function() set(25); set(30) end) == 0, refreshes)
    T.check("a sweep of the slider: one refresh, of the fold only", after(function() for v = 35, 95, 5 do set(v) end end) == 1 and all, refreshes)
    local high = T.copy(Screen.bb, W, H); Screen:shot(os.getenv("SHOTS") .. "/high.png")
    T.check("a bright light makes a deeper shadow", night and sum(high) > sum(low) or not night and sum(high) < sum(low), sum(low) .. " " .. sum(high))
    T.check("a page that moves keeps the plain one", moving() == still)
    T.check("off and on again: nothing happens", after(function() set(0); set(95) end) == 0, refreshes)
    T.check("asleep: nothing happens", after(function() Device.screen_saver_mode = true; set(0) end) == 0, refreshes); Device.screen_saver_mode = false
    T.check("switched off: as it was", after(function() set(95); G_reader_settings:saveSetting("pageturn_fold_light", false); pt:onFrontlightStateChanged() end) == 1 and T.differ(Screen.bb, low, W, 0, H * .5) == 0, refreshes)
    ui.rolling:onGotoPage(30); T.repaint(ui); G_reader_settings:saveSetting("pageturn_fold_light", true)
    T.check("a page without a fold: nothing happens", after(function() set(20); set(95) end) == 0, refreshes)
    UIManager.setDirty = own; T.check("no errors", not pt.failed)
end)
