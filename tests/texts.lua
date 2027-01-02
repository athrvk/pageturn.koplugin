-- Every translation has every text of the plugin, nothing else, and the same %1. Plain LuaJIT: luajit texts.lua <plugin folder>
local fails = 0
local function check(name, ok, extra) if not ok then fails = fails + 1 end print((ok and "PASS " or "FAIL ") .. name .. (extra and " [" .. tostring(extra) .. "]" or "")) end
local lang
package.preload.gettext = function() return setmetatable({ current_lang = lang }, { __call = function(_, s) return "EN " .. s end }) end
local function speak(l) lang = l; package.loaded.gettext = nil; return dofile(arg[1] .. "/texts.lua") end
local function all(file) local f = assert(io.open(file)); local s = f:read("*a"); f:close(); return s end
local used, n = {}, 0
for _, f in ipairs{ "main.lua", "_meta.lua" } do
    for s in all(arg[1] .. "/" .. f):gmatch('_%("(.-)"%)') do if not used[s] then used[s] = true; n = n + 1 end end
end
local files = 0
for file in io.popen('ls "' .. arg[1] .. '"/l10n/*.po'):lines() do
    files = files + 1
    local name, wrong, tr = file:match("([^/]+)%.po$"), {}, nil
    tr = speak(name)
    for s in pairs(used) do
        local t = tr(s)
        if t == "EN " .. s then wrong[#wrong + 1] = "missing: " .. s
        elseif (s:find("%1", 1, true) ~= nil) ~= (t:find("%1", 1, true) ~= nil) then wrong[#wrong + 1] = "%1: " .. s end
    end
    for s in all(file):gmatch('\nmsgid "(.-)"\n') do if s ~= "" and not used[s] then wrong[#wrong + 1] = "not used: " .. s end end
    check(name .. " has all " .. n .. " texts", #wrong == 0, wrong[1])
end
check("there are translations", files > 0 and n > 30, files)
for _, c in ipairs{ { "de", "hoch" }, { "nl_NL", "hoog" }, { "pt_BR", "alto" }, { "pt_PT", "EN high" }, { "C", "EN high" }, { "xx", "EN high" } } do
    check("KOReader in " .. c[1], speak(c[1])("high") == c[2], speak(c[1])("high"))
end
check("unknown texts go to KOReader", speak("de")("Close") == "EN Close")
os.exit(fails == 0 and 0 or 1)
