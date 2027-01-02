-- SPDX-License-Identifier: AGPL-3.0-or-later
-- The plugin's texts in the reader's language: KOReader's own translations don't know them. l10n/<language>.po has them, named like
-- KOReader's languages (pt_BR), or by the first part alone for all kinds of a language (nl for nl_NL). What is missing stays English.
local gettext = require("gettext")
local here = debug.getinfo(1, "S").source:match("^@(.*/)")

-- Our files have plain msgid and msgstr entries; the strings may go over several lines
local function read(name)
    local file = io.open(here .. "l10n/" .. name .. ".po")
    if not file then return end
    local texts, id, into = {}, "", nil
    local function add(s)
        s = s:gsub("\\(.)", function(c) return c == "n" and "\n" or c end)
        if into == "msgid" then id = id .. s else texts[id] = (texts[id] or "") .. s end
    end
    for line in file:lines() do
        local key, s = line:match('^(%a+)%s+"(.*)"%s*$')
        if key then
            into = key
            if key == "msgid" then id = "" end
            add(s)
        elseif line:match('^"') then add(line:match('^"(.*)"%s*$') or "") end
    end
    file:close()
    return texts
end

local lang = gettext.current_lang or "C"
local texts = lang ~= "C" and (read(lang) or read(lang:match("^%a+"))) or {}

return function(text)
    local t = texts[text]
    return t and t ~= "" and t or gettext(text)
end
