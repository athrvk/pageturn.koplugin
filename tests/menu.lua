-- Our switch stands once in KOReader's own Page turns menu, below everything else there (Plugin management lists every plugin)
dofile(os.getenv("TESTS") .. "/harness.lua")(function(T, ui)
    require("device").canDoSwipeAnimation = function() return os.getenv("ANIM") ~= "no" end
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
    T.check("in Page turns", #hits == 1 and hits[1].path == " > Taps and gestures > Page turns", #hits)
    T.check("last", hits[1] and hits[1].at == #hits[1].items)
end)
