-- Text visible in the other windows of the current tab (e.g. a docs split).
local M = {}
local CHAT_CHARS = 3000

---@param max_chars integer total budget across all windows
---@return {name: string, text: string}[]
function M.collect(max_chars)
	local out, left = {}, max_chars
	local cur = vim.api.nvim_get_current_win()
	local cur_buf = vim.api.nvim_get_current_buf()
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		local buf = vim.api.nvim_win_get_buf(win)
		local cfg = vim.api.nvim_win_get_config(win)
		if left > 0 and win ~= cur and buf ~= cur_buf and cfg.relative == "" then
			local range = vim.api.nvim_win_call(win, function()
				return { vim.fn.line("w0"), vim.fn.line("w$") }
			end)
			local first, last = range[1], range[2]
			local text = table.concat(vim.api.nvim_buf_get_lines(buf, first - 1, last, false), "\n")
			local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t")
			if vim.bo[buf].buftype == "terminal" then
				-- the mentor chat: its newest advice is at the bottom, so keep the tail
				text = vim.trim(text):gsub("\n%s*\n+", "\n")
				-- cut by characters: a byte cut can split a multibyte char, and novacode rejects invalid UTF-8
				text = vim.fn.strcharpart(text, math.max(0, vim.fn.strchars(text) - math.min(left, CHAT_CHARS)))
				name = "mentor chat: advice the user is following, latest at the end"
			else
				text = vim.fn.strcharpart(text, 0, left)
			end
			if text:match("%S") then
				out[#out + 1] = { name = name ~= "" and name or "[scratch]", text = text }
				left = left - #text
			end
		end
	end
	return out
end

return M
