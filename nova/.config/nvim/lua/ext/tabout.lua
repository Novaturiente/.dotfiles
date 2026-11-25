-- <Tab> in insert mode:
--   Supermaven suggestion showing -> accept it (single Tab)
--   closer ahead of the cursor    -> jump past it; right after accepting, that is the "double Tab"
--   otherwise                     -> a normal Tab
-- Ported from https://github.com/abecodes/tabout.nvim @ 9a34994 (Unlicense). Dropped: treesitter
-- node search (we look at the next character instead), Shift-Tab, multi-jump, options.
-- shortcut: only the character right after the cursor counts, so `foo(a,  )` needs a space delete; upgrade to
-- tabout.nvim's node walk if that bites.
local CLOSERS = { [")"] = true, ["]"] = true, ["}"] = true, ['"'] = true, ["'"] = true, ["`"] = true, [">"] = true }
local DOUBLE_MS = 400 -- a second Tab within this long after accepting a suggestion jumps out
local accepted_at = 0

local function feed(keys)
	vim.api.nvim_feedkeys(vim.keycode(keys), "n", false)
end

local function suggestion()
	local ok, preview = pcall(require, "supermaven-nvim.completion_preview")
	return ok and preview.has_suggestion() and preview or nil
end

local function tab()
	if vim.fn.pumvisible() == 1 then
		return feed("<C-n>")
	end
	local preview = suggestion()
	if preview and vim.uv.now() - accepted_at > DOUBLE_MS then
		accepted_at = vim.uv.now()
		return preview.on_accept_suggestion()
	end
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	if CLOSERS[vim.api.nvim_get_current_line():sub(col + 1, col + 1)] then
		vim.api.nvim_win_set_cursor(0, { row, col + 1 })
	else
		feed("<Tab>")
	end
end

vim.keymap.set("i", "<Tab>", tab, { desc = "Accept suggestion / tab out" })
