-- Shows "[3/12]" at the end of the line of the current search match.
-- Ported from https://github.com/kevinhwang91/nvim-hlslens @ be2d7b2 (BSD-3). Dropped: lens on
-- every visible match, floating-window mode, nvim-ufo and quickfix support, options.
local ns = vim.api.nvim_create_namespace("ext_hlslens")
local pos, lens_buf

vim.api.nvim_set_hl(0, "HlSearchLens", { link = "DiagnosticInfo", default = true })

local function clear()
	if lens_buf and vim.api.nvim_buf_is_valid(lens_buf) then
		vim.api.nvim_buf_clear_namespace(lens_buf, ns, 0, -1)
	end
	pos, lens_buf = nil, nil
end

local function show()
	clear()
	if vim.v.hlsearch == 0 then
		return
	end
	local ok, c = pcall(vim.fn.searchcount, { maxcount = 0, timeout = 100 })
	if not ok or c.total == 0 then
		return
	end
	local text = c.incomplete == 0 and ("[%d/%d]"):format(c.current, c.total) or ("[?/>%d]"):format(c.total)
	pos, lens_buf = vim.api.nvim_win_get_cursor(0), vim.api.nvim_get_current_buf()
	vim.api.nvim_buf_set_extmark(lens_buf, ns, pos[1] - 1, 0, {
		virt_text = { { " " .. text, "HlSearchLens" } },
		virt_text_pos = "eol",
	})
end

-- run the real key, then draw the lens (a mapping needs this: `normal!` skips hlsearch refresh)
for _, key in ipairs({ "n", "N", "*", "#", "g*", "g#" }) do
	vim.keymap.set("n", key, function()
		local ok, err = pcall(vim.cmd.normal, { vim.v.count1 .. key, bang = true })
		if not ok then
			return vim.notify((err:gsub("^Vim%(normal%):", "")), vim.log.levels.ERROR)
		end
		vim.o.hlsearch = true
		show()
	end, { desc = "Search with match count" })
end

local grp = vim.api.nvim_create_augroup("ext_hlslens", { clear = true })
vim.api.nvim_create_autocmd("CmdlineLeave", {
	group = grp,
	pattern = { "/", "\\?" },
	callback = function()
		if not vim.v.event.abort then
			vim.schedule(show)
		end
	end,
})
vim.api.nvim_create_autocmd({ "CursorMoved", "InsertEnter", "BufLeave" }, {
	group = grp,
	callback = function()
		local cur = vim.api.nvim_win_get_cursor(0)
		if not pos or cur[1] ~= pos[1] or cur[2] ~= pos[2] or vim.v.hlsearch == 0 then
			clear()
		end
	end,
})
