-- luacheck settings. Run from the addon folder: luacheck .
std = "lua51"
max_line_length = 140

-- Reading an undefined global: tools/validate_api.py checks these against the game's real API.
ignore = { "113" }

-- The only globals the addon may set.
globals = {
    "BestowBlessingDB",
    "BestowBlessingCharDB",
    "SLASH_BESTOWBLESSING1",
    "SlashCmdList",
    "_G",
}

-- The tests replace game functions with stand-ins.
files["tests/"] = { ignore = { "111", "112", "113", "121", "122" }, max_line_length = false }
