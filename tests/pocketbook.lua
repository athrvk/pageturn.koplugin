-- A made-up PocketBook: KOReader cannot wait for the screen there, the device's library can. A picture takes PICTURE ms here.
local ffi, Device = require("ffi"), require("device")
local PICTURE, waits, done_at, sent, early = 180, 0, 0, 0, 0
local time = require("ui/time")
local function now() return time.to_us(time.now()) / 1000 end
Device.isPocketBook = function() return debug.getinfo(2, "S").source:find("pageturn.koplugin", 1, true) ~= nil end -- only for us
Device.screen.mech_wait_update_complete = nil
local load = ffi.load
ffi.load = function(name, ...)
    if name ~= "inkview" then return load(name, ...) end
    return { WaitForUpdateComplete = function() waits = waits + 1; require("ffi/util").usleep(math.max(0, done_at - now()) * 1000) end }
end
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    local Screen = Device.screen
    local pt, W, H = ui.pageturn, Screen:getWidth(), Screen:getHeight()
    T.check("on a PocketBook the plugin runs", pt:usable() and pt.turn ~= nil and Screen.mech_wait_update_complete == nil)
    for _, name in ipairs{ "refreshFast", "refreshA2" } do
        local real = Screen[name]; Screen[name] = function(...)
            sent = sent + 1; if now() < done_at - 1 then early = early + 1 end
            done_at = now() + PICTURE; return real(...) end
    end
    ui.rolling:onGotoPage(20); T.repaint(ui); T.sleep(1)
    T.drag{ { W * .9, H * .5 }, { W * .3, H * .5, 900 } }; T.sleep(2)
    T.check("a drag turns the page, one picture after the other", ui.rolling.current_page == 21 and sent > 3 and early == 0 and waits >= sent - 1, sent .. " pictures, " .. early .. " too early, " .. waits .. " waits, page " .. ui.rolling.current_page)
    T.drag{ { W * .1, H * .5 }, { W * .7, H * .5, 300 } }; T.sleep(2)
    T.check("and back", ui.rolling.current_page == 20, ui.rolling.current_page)
    T.key("RPgFwd"); T.sleep(2.5)
    T.check("a button too", ui.rolling.current_page == 21, ui.rolling.current_page)
end)
