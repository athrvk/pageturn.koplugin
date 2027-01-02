-- SPDX-License-Identifier: AGPL-3.0-or-later
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or ""
local ok, _ = pcall(dofile, here .. "texts.lua") -- a plugin store may read this file alone
if not ok then _ = require("gettext") end
return {
    fullname = _("Page turn like paper"),
    description = _("The page lifts and follows your finger when you turn it."),
    version = "0.6.0",
}
