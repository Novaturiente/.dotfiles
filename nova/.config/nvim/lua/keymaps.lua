local map = vim.keymap.set

-- jk leaves insert mode. Neovim waits 'timeoutlen' after a lone j to see if k follows.
vim.o.timeoutlen = 300
map("i", "jk", "<Esc>", { desc = "Leave insert mode" })

-- Ctrl+j / Ctrl+k move between lines while typing (they were newline / digraph).
map("i", "<C-j>", "<Down>", { desc = "Line down" })
map("i", "<C-k>", "<Up>", { desc = "Line up" })

-- Ctrl+h / Ctrl+l jump to the end of the previous / next word, leaving the cursor just after it.
-- shortcut: Ctrl+h replaces the old Ctrl+h = backspace (Backspace itself is untouched), upgrade if a
-- terminal of yours sends ^H for the Backspace key.
local function word_end(motion)
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	local function after_end() -- insert position just past the char the motion landed on
		local r, c = unpack(vim.api.nvim_win_get_cursor(0))
		local line = vim.api.nvim_buf_get_lines(0, r - 1, r, false)[1]
		return r, vim.fn.byteidx(line, vim.fn.charidx(line, c) + 1)
	end
	vim.cmd("normal! " .. motion)
	local r, c = after_end()
	if motion == "ge" and r == row and c == col then
		vim.cmd("normal! ge") -- already right after a word end: go to the one before
		r, c = after_end()
	end
	vim.api.nvim_win_set_cursor(0, { r, c })
end
map("i", "<C-h>", function()
	word_end("ge")
end, { desc = "Previous word end" })
map("i", "<C-l>", function()
	word_end("e")
end, { desc = "Next word end" })

-- Ctrl+Shift+h/j/k/l select like Shift+arrows in a GUI editor: they start a selection from
-- Normal or Insert mode and extend it; typing replaces it; a plain arrow key ends it.
-- Needs the terminal to send Ctrl+Shift+letter (kitty/CSI-u keys: Ghostty does, tmux has
-- extended-keys on).
vim.o.keymodel = "startsel,stopsel"
vim.o.selectmode = "key"
for lhs, arrow in pairs({ h = "<S-Left>", j = "<S-Down>", k = "<S-Up>", l = "<S-Right>" }) do
	map({ "n", "i", "x", "s" }, "<C-S-" .. lhs .. ">", arrow, { remap = true, desc = "Select " .. arrow })
end
