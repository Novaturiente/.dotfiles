-- After <leader> (or a part of a leader mapping) and a short pause, list what can come next.
-- `:WhichKey [keys]` / <leader>? shows the list for a prefix on demand.
-- Ported from https://github.com/folke/which-key.nvim @ 3aab214 (Apache-2.0). Dropped: other
-- prefixes (g, z, ...), registers/marks, icons, plugin presets, hydra mode, options.
-- Like upstream, a trigger mapping on <leader> starts it; ours then looks up the mapping itself.
-- shortcut: counts, registers and operator-pending <leader> are not forwarded, and a mapping that is
-- also the prefix of a longer one waits for the next key instead of timing out.
local M = {}
local DELAY = 300 -- ms of waiting before the list opens

-- names for prefixes that have no mapping of their own, e.g. <leader>f -> "file"
M.groups = { ["<leader>f"] = "file", ["<leader>n"] = "nova", ["<leader>a"] = "ai" }

-- colours follow upstream's groups, linked to the theme's own
for name, link in pairs({
	WhichKey = "Function",
	WhichKeyGroup = "Keyword",
	WhichKeyDesc = "Normal",
	WhichKeySeparator = "Comment",
	WhichKeyNormal = "MsgArea", -- same as the centred command line
}) do
	vim.api.nvim_set_hl(0, name, { link = link, default = true })
end
-- Border and title keep the theme's colour but no background (FloatBorder/FloatTitle bg paint a
-- dark frame around the box on a transparent terminal).
local function frame_hl()
	local function fg(name)
		return vim.api.nvim_get_hl(0, { name = name, link = false }).fg
	end
	vim.api.nvim_set_hl(0, "WhichKeyBorder", { fg = fg("FloatBorder"), bg = "NONE" })
	vim.api.nvim_set_hl(0, "WhichKeyTitle", { fg = fg("Title"), bg = "NONE", bold = true })
end
frame_hl()
vim.api.nvim_create_autocmd("ColorScheme", { group = vim.api.nvim_create_augroup("ext_whichkey_hl", { clear = true }), callback = frame_hl })

local ns = vim.api.nvim_create_namespace("ext_whichkey")
local timer = assert(vim.uv.new_timer())
local seq = "" -- raw keys typed since <leader>
local win

local function hide()
	timer:stop()
	if win and vim.api.nvim_win_is_valid(win) then
		vim.api.nvim_win_close(win, true)
	end
	win = nil
end

-- all normal+visual mappings (global and of this buffer), keyed by raw lhs
local function collect()
	local all = {}
	for _, mode in ipairs({ "n", "x" }) do
		for _, list in ipairs({ vim.api.nvim_get_keymap(mode), vim.api.nvim_buf_get_keymap(0, mode) }) do
			for _, m in ipairs(list) do
				all[vim.keycode(m.lhs)] = m.desc or (m.rhs and m.rhs ~= "" and m.rhs) or "(lua)"
			end
		end
	end
	return all
end

-- first key after `prefix` in `raw`, as a printable name
local function next_key(raw)
	local t = vim.fn.keytrans(raw)
	return t:match("^<[^>]+>") or vim.fn.strcharpart(t, 0, 1)
end

-- { {key, label}, ... } for what can follow prefix; empty when nothing does
local function entries(prefix)
	local by_key, order = {}, {}
	for lhs, desc in pairs(collect()) do
		if #lhs > #prefix and lhs:sub(1, #prefix) == prefix then
			local key = next_key(lhs:sub(#prefix + 1))
			local full = prefix .. vim.keycode(key)
			local e = by_key[key]
			if not e then
				e = { key = key, n = 0 }
				by_key[key], order[#order + 1] = e, e
			end
			e.n = e.n + 1
			if lhs == full then
				e.label = desc
			end
		end
	end
	table.sort(order, function(a, b)
		return a.key:lower() < b.key:lower()
	end)
	local out = {}
	for _, e in ipairs(order) do
		local full = prefix .. vim.keycode(e.key)
		local label = e.label or ("+" .. (M.groups[(vim.fn.keytrans(full):gsub("<Space>", "<leader>"))] or (e.n .. " keymaps")))
		out[#out + 1] = { key = e.key, label = label, group = e.label == nil }
	end
	return out
end

local function show(prefix)
	local list = entries(prefix)
	if #list == 0 then
		return
	end
	-- Layout like upstream's default: a full-width strip along the bottom, columns filled top to
	-- bottom, each column as wide as its own longest entry, 3 spaces between columns.
	local GAP, PAD, SEP = 3, 1, " \u{279c} "
	local sepw = vim.fn.strdisplaywidth(SEP)
	local maxw = 0
	for _, e in ipairs(list) do
		maxw = math.max(maxw, vim.fn.strdisplaywidth(e.key) + sepw + vim.fn.strdisplaywidth(e.label))
	end
	local avail = math.min(vim.o.columns - 4, 100) -- inside the centred box, like the command line
	local fit = math.max(1, math.floor((avail - 2 * PAD + GAP) / (maxw + GAP)))
	-- at least 3 rows once there are 3 entries, so a short list is a column, not one long line
	local ncols = math.max(1, math.min(fit, math.ceil(#list / 3)))
	local nrows = math.ceil(#list / ncols)

	local cols = {}
	for c = 1, ncols do
		cols[c] = { keyw = 0, textw = 0 }
		for r = 1, nrows do
			local e = list[(c - 1) * nrows + r]
			cols[c][r] = e
			if e then
				cols[c].keyw = math.max(cols[c].keyw, vim.fn.strdisplaywidth(e.key))
				cols[c].textw = math.max(cols[c].textw, vim.fn.strdisplaywidth(e.label))
			end
		end
	end

	local lines, marks = {}, {}
	for r = 1, nrows do
		local line = (" "):rep(PAD)
		for c = 1, ncols do
			local e, col = cols[c][r], cols[c]
			local cell_start = vim.fn.strdisplaywidth(line)
			if e then
				-- keys right-aligned so the arrows line up
				line = line .. (" "):rep(col.keyw - vim.fn.strdisplaywidth(e.key))
				marks[#marks + 1] = { r - 1, #line, #line + #e.key, "WhichKey" }
				line = line .. e.key
				marks[#marks + 1] = { r - 1, #line, #line + #SEP, "WhichKeySeparator" }
				line = line .. SEP
				marks[#marks + 1] = { r - 1, #line, #line + #e.label, e.group and "WhichKeyGroup" or "WhichKeyDesc" }
				line = line .. e.label
			end
			if c < ncols then -- pad this column out to its width, then the gap
				line = line .. (" "):rep(cell_start + col.keyw + sepw + col.textw + GAP - vim.fn.strdisplaywidth(line))
			end
		end
		lines[#lines + 1] = line
	end

	hide()
	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	for _, m in ipairs(marks) do
		vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = math.min(m[3], #lines[m[1] + 1]), hl_group = m[4] })
	end
	local width = 0
	for _, l in ipairs(lines) do
		width = math.max(width, vim.fn.strdisplaywidth(l))
	end
	width = math.min(math.max(width + PAD, 40), vim.o.columns - 2)
	win = vim.api.nvim_open_win(buf, false, {
		relative = "editor",
		row = math.max(0, math.floor((vim.o.lines - nrows - 2) / 2)),
		col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
		width = width,
		height = nrows,
		border = "rounded",
		title = " " .. vim.fn.keytrans(prefix):gsub("<Space>", "<leader>") .. " ",
		title_pos = "left",
		focusable = false,
		style = "minimal",
		noautocmd = true,
		zindex = 250,
	})
	vim.api.nvim_set_option_value("winhighlight", "NormalFloat:WhichKeyNormal,FloatBorder:WhichKeyBorder,FloatTitle:WhichKeyTitle", { win = win })
	vim.cmd.redraw()
end

local leader = vim.keycode("<leader>")
-- Neovim runs scheduled callbacks only after a pending mapping resolves, so a watcher can't
-- open the list while it waits. Upstream's answer is a trigger mapping; ours is <leader> itself:
-- read keys with vim.wait (which keeps the event loop running), show the list after DELAY,
-- then run the mapping the typed keys name.
local function run(keys, mode)
	local m = vim.fn.maparg(keys, mode, false, true)
	if m.callback then
		return m.callback()
	end
	local rhs = m.rhs and vim.keycode(m.rhs:gsub("<SID>", "<SNR>" .. (m.sid or 0) .. "_"))
	if rhs and rhs ~= "" then
		vim.api.nvim_feedkeys(rhs, m.noremap == 1 and "n" or "m", false)
	else
		vim.api.nvim_feedkeys(keys, "n", false) -- unmapped: do what the keys normally do
	end
end

local function trigger(mode)
	local keys = leader
	while true do
		if #entries(keys) == 0 then -- nothing longer can follow
			hide()
			return run(keys, mode)
		end
		local got = vim.wait(DELAY, function()
			return vim.fn.getchar(1) ~= 0
		end, 10)
		if not got then
			show(keys)
			vim.wait(math.huge, function()
				return vim.fn.getchar(1) ~= 0
			end, 20)
		end
		local ok, c = pcall(vim.fn.getcharstr)
		if not ok or c == vim.keycode("<Esc>") or c == vim.keycode("<C-c>") then
			return hide()
		end
		keys = keys .. c
	end
end

-- <nowait> only takes effect on buffer-local mappings (a global one still waits 'timeoutlen'
-- for a longer match), so the trigger is set per buffer.
local function attach(buf)
	if vim.bo[buf].buftype == "terminal" then
		return
	end
	for _, mode in ipairs({ "n", "x" }) do
		vim.keymap.set(mode, "<leader>", function()
			local ok, err = pcall(trigger, mode)
			hide() -- never leave the list behind, even when a mapping errors
			if not ok then
				vim.notify("whichkey: " .. tostring(err), vim.log.levels.ERROR)
			end
		end, { buffer = buf, desc = "Leader keys", nowait = true })
	end
end
vim.api.nvim_create_autocmd({ "BufEnter", "TermClose" }, {
	group = vim.api.nvim_create_augroup("ext_whichkey", { clear = true }),
	callback = function(a)
		attach(a.buf)
	end,
})
attach(vim.api.nvim_get_current_buf())

vim.api.nvim_create_user_command("WhichKey", function(a)
	show(a.args ~= "" and vim.keycode(a.args) or leader)
	pcall(vim.fn.getcharstr)
	hide()
end, { nargs = "?", desc = "List keys that can follow a prefix" })
vim.keymap.set("n", "<leader>?", "<cmd>WhichKey<cr>", { desc = "Show leader keys" })

return M
