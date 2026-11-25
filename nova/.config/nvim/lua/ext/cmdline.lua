-- Centres the command line in a floating window (searches stay at the bottom).
-- Ported from https://github.com/rachartier/tiny-cmdline.nvim @ ac9c655 (MIT). Dropped: window
-- title, blink.cmp adapter, wildmenu repositioning, options. Hooks Neovim 0.12's experimental
-- ui2 (`vim._core.ui2`): if this breaks after an upgrade, diff against upstream first.
-- Enabling ui2 also moves all messages to its own UI (not just the cmdline).
local WIDTH = { pct = 60, min = 40, max = 80 }
local NATIVE = { ["/"] = true, ["?"] = true } -- cmdline types left at the bottom
local WINHL = "Normal:TinyCmdlineNormal,FloatBorder:TinyCmdlineBorder"

-- Messages go to the timed msg window: with the default 'cmd' target, a multi-line message
-- (e.g. :w after an undo) expands into the pager and steals focus until you press q.
-- Errors and warnings stay in the cmdline, which keeps them until the next message.
require("vim._core.ui2").enable({
	msg = { target = "msg", targets = { emsg = "cmd", wmsg = "cmd", echoerr = "cmd", lua_error = "cmd", rpc_error = "cmd" } },
})
vim.o.cmdheight = 0
vim.api.nvim_set_hl(0, "TinyCmdlineNormal", { link = "MsgArea", default = true })
-- Border cells keep the theme's line colour but no background: FloatBorder's own bg paints a
-- dark frame around the box on a transparent terminal.
local function border_hl()
	local fg = vim.api.nvim_get_hl(0, { name = "FloatBorder", link = false }).fg
	vim.api.nvim_set_hl(0, "TinyCmdlineBorder", { fg = fg, bg = "NONE" })
end
border_hl()
vim.api.nvim_create_autocmd("ColorScheme", { group = vim.api.nvim_create_augroup("ext_cmdline_hl", { clear = true }), callback = border_hl })

local saved ---@type table|nil ui2's own window state, put back when the cmdline closes
local wrapped, orig_show, orig_hide = false, nil, nil

local function styled()
	local t = vim.fn.getcmdtype()
	return t ~= "" and not NATIVE[t]
end

local function cmd_win()
	local win = require("vim._core.ui2").wins and require("vim._core.ui2").wins.cmd
	return win and vim.api.nvim_win_is_valid(win) and win or nil
end

local function set_hl(win, value)
	vim._with({ win = win, noautocmd = true }, function()
		vim.api.nvim_set_option_value("winhighlight", value, { scope = "local" })
	end)
end

local function no_cmdheight()
	vim._with({ noautocmd = true, o = { splitkeep = "screen" } }, function()
		vim.o.cmdheight = 0
	end)
end

local function restore()
	local s = saved
	if not s then
		return
	end
	if cmd_win() ~= s.win then -- ui2 replaced the window: the new one is already clean
		saved = nil
		return
	end
	if pcall(vim.api.nvim_win_set_config, s.win, s.cfg) and pcall(set_hl, s.win, s.hl) then
		saved = nil
	end
end

local function reposition()
	if not styled() then
		return
	end
	local win = cmd_win()
	if not win then
		return
	end
	if not saved or saved.win ~= win then
		local c = vim.api.nvim_win_get_config(win)
		saved = {
			win = win,
			hl = vim.wo[win].winhighlight,
			cfg = { relative = c.relative, anchor = c.anchor, col = c.col, row = c.row, width = c.width, border = c.border },
		}
	end
	set_hl(win, (saved.hl ~= "" and saved.hl .. "," or "") .. WINHL)
	local height = math.max(1, vim.api.nvim_win_get_height(win))
	local width = math.min(math.max(WIDTH.min, math.min(WIDTH.max, math.floor(vim.o.columns * WIDTH.pct / 100))), vim.o.columns - 2)
	pcall(vim.api.nvim_win_set_config, win, {
		relative = "editor",
		row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
		col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
		width = width,
		border = "rounded",
	})
end

local function wrap()
	if wrapped then
		return
	end
	local ok, cmdline = pcall(require, "vim._core.ui2.cmdline")
	if not ok then
		return
	end
	orig_show, orig_hide = cmdline.cmdline_show, cmdline.cmdline_hide
	cmdline.cmdline_show = function(...)
		if not styled() then
			restore()
			return orig_show(...)
		end
		local r = orig_show(...)
		no_cmdheight()
		reposition()
		return r
	end
	cmdline.cmdline_hide = function(...)
		local r = orig_hide(...)
		if cmdline.level == 0 then -- nested cmdlines keep the centred window until all close
			restore()
			vim.schedule(no_cmdheight)
		end
		return r
	end
	wrapped = true
end

local grp = vim.api.nvim_create_augroup("ext_cmdline", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
	group = grp,
	pattern = "cmd",
	callback = function()
		vim.schedule(function()
			wrap()
			reposition()
		end)
	end,
})
vim.api.nvim_create_autocmd({ "VimResized", "TabEnter" }, { group = grp, callback = vim.schedule_wrap(reposition) })
vim.schedule(function()
	wrap()
	reposition()
end)
