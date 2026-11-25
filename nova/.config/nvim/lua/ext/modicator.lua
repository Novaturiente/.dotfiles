-- Line number colour follows the mode.
-- Ported from https://github.com/mawkler/modicator.nvim @ 7f867b4 (MIT). Dropped: lualine
-- integration, per-mode highlight groups, options. Colours come from existing groups.
local MODE = {
	n = "Normal", i = "Insert", v = "Visual", V = "Visual", ["\22"] = "Visual", s = "Select",
	S = "Select", ["\19"] = "Select", R = "Replace", c = "Command", t = "Terminal", nt = "Normal",
}
-- group whose foreground colours the number in that mode (same picks as upstream)
local FROM = {
	Insert = "Question", Visual = "String", Select = "ErrorMsg", Replace = "WarningMsg",
	Command = "Identifier", Terminal = "Operator",
}

local base -- the theme's own CursorLineNr, saved before we start overwriting it

local function get(name)
	return vim.api.nvim_get_hl(0, { name = name, link = false })
end

local function update()
	local m = vim.api.nvim_get_mode().mode
	local mode = MODE[m] or MODE[m:sub(1, 1)] or "Normal"
	local fg = FROM[mode] and get(FROM[mode]).fg or base.fg
	vim.api.nvim_set_hl(0, "CursorLineNr", { fg = fg, bg = base.bg, bold = base.bold })
end

-- the number column only recolours on the cursor line with cursorline on
vim.o.number = true
vim.o.cursorline = true
vim.o.cursorlineopt = "number"
base = get("CursorLineNr")

local grp = vim.api.nvim_create_augroup("ext_modicator", { clear = true })
vim.api.nvim_create_autocmd("ColorScheme", {
	group = grp,
	callback = function()
		base = get("CursorLineNr")
		update()
	end,
})
vim.api.nvim_create_autocmd({ "ModeChanged", "VimEnter" }, { group = grp, callback = update })
update()
