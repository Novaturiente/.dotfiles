-- novacode in a right-hand pane. Starts in the read-only "mentor" mode
-- (settings.json modes.mentor): it explains and guides, you write the code.
--   <leader>nn toggle pane (<A-n> inside it) · <leader>ns (visual) send selection · <leader>nf send file:line
--   :NovaMode off|mentor  switch the session's mode
local M = {}

local cfg = {
	cmd = { "novacode", "/mode mentor" }, -- the PROMPT arg runs the slash command at start
	width = 0.4, -- fraction of the screen
	keys = { toggle = "<leader>nn", send = "<leader>ns", file = "<leader>nf" },
}

local buf, chan

local function win()
	for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		if buf and vim.api.nvim_win_get_buf(w) == buf then
			return w
		end
	end
end

local function alive()
	return buf and vim.api.nvim_buf_is_valid(buf) and chan and vim.fn.jobwait({ chan }, 0)[1] == -1
end

function M.open()
	if win() then
		return vim.api.nvim_set_current_win(win())
	end
	local back = vim.api.nvim_get_current_win()
	vim.cmd("botright vsplit")
	vim.api.nvim_win_set_width(0, math.floor(vim.o.columns * cfg.width))
	if alive() then
		vim.api.nvim_win_set_buf(0, buf)
	else
		vim.cmd("terminal " .. table.concat(vim.tbl_map(vim.fn.shellescape, cfg.cmd), " "))
		buf, chan = vim.api.nvim_get_current_buf(), vim.bo.channel
		vim.bo[buf].bufhidden = "hide"
		vim.wo.number, vim.wo.relativenumber, vim.wo.signcolumn = false, false, "no"
	end
	vim.cmd("startinsert")
	return back
end

function M.toggle()
	local w = win()
	if w then
		vim.api.nvim_win_close(w, false)
	else
		M.open()
	end
end

-- Paste text into the chat input as a bracketed paste so newlines don't submit it.
local function send(text)
	M.open()
	vim.fn.chansend(chan, "\27[200~" .. text .. "\27[201~")
end

local function ref(l1, l2)
	local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":.")
	return l1 == l2 and ("%s:%d"):format(name, l1) or ("%s:%d-%d"):format(name, l1, l2)
end

function M.send_selection()
	local l1, l2 = vim.fn.line("v"), vim.fn.line(".")
	if l1 > l2 then
		l1, l2 = l2, l1
	end
	local lines = vim.api.nvim_buf_get_lines(0, l1 - 1, l2, false)
	vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
	send(("%s\n```\n%s\n```\n"):format(ref(l1, l2), table.concat(lines, "\n")))
end

function M.send_file()
	send(ref(vim.fn.line("."), vim.fn.line(".")) .. " ")
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", cfg, opts or {})
	vim.keymap.set("n", cfg.keys.toggle, M.toggle, { desc = "Nova: toggle pane" })
	-- <leader> is a space, which the chat needs, so the terminal gets a different key.
	vim.keymap.set("t", "<A-n>", function()
		vim.cmd("stopinsert")
		M.toggle()
	end, { desc = "Nova: toggle pane" })
	vim.keymap.set("x", cfg.keys.send, M.send_selection, { desc = "Nova: send selection" })
	vim.keymap.set("n", cfg.keys.file, M.send_file, { desc = "Nova: send file:line" })
	vim.keymap.set("t", "<C-\\><C-\\>", "<C-\\><C-n>") -- leave terminal-insert
	vim.api.nvim_create_user_command("NovaMode", function(a)
		M.open()
		vim.fn.chansend(chan, "/mode " .. a.args .. "\r")
	end, { nargs = 1, complete = function() return { "mentor", "off" } end })
end

return M
