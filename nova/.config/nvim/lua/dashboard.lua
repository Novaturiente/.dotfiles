-- Start screen + fuzzy file picker (fd | fzf in a floating terminal).
local M = {}

-- Run a shell pipeline ending in fzf; on_done(lines) gets fzf's output lines (may be empty).
local function pick(pipeline, on_done)
	local out = vim.fn.tempname()
	local buf = vim.api.nvim_create_buf(false, true)
	local w, h = math.floor(vim.o.columns * 0.8), math.floor(vim.o.lines * 0.6)
	local win = vim.api.nvim_open_win(buf, true, {
		relative = "editor",
		width = w,
		height = h,
		col = math.floor((vim.o.columns - w) / 2),
		row = math.floor((vim.o.lines - h) / 2),
		border = "rounded",
	})
	vim.fn.jobstart({ "sh", "-c", ("%s > %s"):format(pipeline, vim.fn.shellescape(out)) }, {
		term = true,
		on_exit = function()
			vim.schedule(function()
				if vim.api.nvim_win_is_valid(win) then
					vim.api.nvim_win_close(win, true)
				end
				local lines = vim.fn.filereadable(out) == 1 and vim.fn.readfile(out) or {}
				os.remove(out)
				on_done(lines)
			end)
		end,
	})
	vim.cmd("startinsert")
end

-- Caches, the sshfs mount and other shared noise live in ~/.ignore (read by fd and rg, so every
-- finder agrees). Only this picker's extras are here. --one-file-system skips any other mount.
local SKIP = { ".git", "target", "build", "dist", "smali*", "*smali", "*jadx*", "*_backup*", "*-backup*" }
local FD = "--hidden --one-file-system --exclude "
	.. table.concat(vim.tbl_map(vim.fn.shellescape, SKIP), " --exclude ")

function M.scratch()
	vim.cmd("enew")
	vim.bo.buftype, vim.bo.bufhidden, vim.bo.swapfile = "nofile", "wipe", false
end

-- Files opened this session (newest first), then the ones from earlier sessions (:oldfiles).
local RECENT_MAX = 50
local function recent()
	local bufs = vim.fn.getbufinfo({ buflisted = 1 })
	table.sort(bufs, function(a, b)
		return a.lastused > b.lastused
	end)
	local names = vim.tbl_map(function(b)
		return b.name
	end, bufs)
	vim.list_extend(names, vim.v.oldfiles)
	local cur, out, seen = vim.api.nvim_buf_get_name(0), {}, {}
	for _, f in ipairs(names) do
		local p = f ~= "" and vim.fn.fnamemodify(f, ":p") or ""
		if p ~= "" and p ~= cur and not seen[p] and vim.fn.filereadable(p) == 1 then
			seen[p] = true
			out[#out + 1] = vim.fn.fnamemodify(p, ":~:.") -- relative to cwd when below it, as fd prints
			if #out == RECENT_MAX then
				break
			end
		end
	end
	return out
end

-- Fuzzy-find a file: recent files first (so an empty query is a recent-files list), then every
-- file under the cwd. Enter on a match opens it; Enter with no match creates the typed name,
-- in a folder you then pick ("." = current folder).
function M.open()
	local list = vim.fn.tempname()
	vim.fn.writefile(recent(), list)
	-- awk drops the duplicates fd repeats; --tiebreak=index keeps recent files above equal matches
	local cmd = ("{ cat %s; fd --type f %s; } | awk '!seen[$0]++' | fzf --print-query --tiebreak=index --prompt='file> '"):format(
		vim.fn.shellescape(list),
		FD
	)
	pick(cmd, function(lines)
		os.remove(list)
		local query, match = lines[1], lines[2]
		if match and match ~= "" then
			return vim.cmd.edit(vim.fn.fnameescape(vim.fn.fnamemodify(match, ":p")))
		end
		if not query or query == "" then
			return
		end
		pick("(echo .; fd --type d " .. FD .. ") | fzf --prompt='" .. query .. " in> '", function(dir)
			if dir[1] and dir[1] ~= "" then
				vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(dir[1], query)))
			end
		end)
	end)
end

local LOGO = {
	-- star: logos/export/star/icon.svg rendered 40x40 px, two pixel rows per text line
	"                   ██",
	"                   ██",
	"                  ████",
	"                 ██████",
	"               ▄████████▄",
	"             ▄███▀████████▄",
	"          ▄▄████▄   ▀███████▄▄",
	"    ▄▄▄▄██████████▄▄  ▀█████████▄▄▄▄",
	"    ▀▀▀▀██████████▀▀  ▄█████████▀▀▀▀",
	"          ▀▀████▀   ▄███████▀▀",
	"             ▀███▄████████▀",
	"               ▀████████▀",
	"                 ██████",
	"                  ████",
	"                   ██",
	"                   ██",
	"",
}

-- NOVA in a 5x5 pixel font, each pixel 2 columns wide so it looks square.
local GLYPHS = {
	N = { "X...X", "XX..X", "X.X.X", "X..XX", "X...X" },
	O = { ".XXX.", "X...X", "X...X", "X...X", ".XXX." },
	V = { "X...X", "X...X", "X...X", ".X.X.", "..X.." },
	A = { ".XXX.", "X...X", "XXXXX", "X...X", "X...X" },
}
for row = 1, 5 do
	local parts = {}
	for ch in ("NOVA"):gmatch(".") do
		parts[#parts + 1] = GLYPHS[ch][row]:gsub("X", "██"):gsub("%.", "  ")
	end
	LOGO[#LOGO + 1] = table.concat(parts, "  ")
end

local ITEMS = {
	{ "f", "Find / create file", M.open },
	{ "s", "Scratch file", M.scratch },
	{ "q", "Quit", "<cmd>quit<cr>" },
}

local function show()
	local buf = vim.api.nvim_get_current_buf()
	local ns = vim.api.nvim_create_namespace("dashboard")
	local lines, marks = {}, {} -- marks: { row, col, end_col, group }
	local width = vim.o.columns
	-- one centred line made of {text, highlight group} pieces
	local function add(segs, group)
		if type(segs) == "string" then
			segs = { { segs, group } }
		end
		local total = 0
		for _, s in ipairs(segs) do
			total = total + vim.fn.strdisplaywidth(s[1])
		end
		local pad = math.max(0, math.floor((width - total) / 2))
		local line, col = (" "):rep(pad), pad
		for _, s in ipairs(segs) do
			line = line .. s[1]
			if s[2] then
				marks[#marks + 1] = { #lines, col, col + #s[1], s[2] }
			end
			col = col + #s[1]
		end
		lines[#lines + 1] = line
	end

	-- pad to one width so each art block keeps its shape when centred
	local art_w = 0
	for _, l in ipairs(LOGO) do
		art_w = math.max(art_w, vim.fn.strdisplaywidth(l))
	end
	local height = #LOGO + 3 + 1 + 2
	for _ = 1, math.max(0, math.floor((vim.o.lines - height) / 2)) do
		lines[#lines + 1] = ""
	end
	for _, l in ipairs(LOGO) do
		add(l .. (" "):rep(art_w - vim.fn.strdisplaywidth(l)), "DashboardLogo")
	end
	add("")
	add("")
	add("")
	local menu = {}
	for i, it in ipairs(ITEMS) do
		if i > 1 then
			menu[#menu + 1] = { "     " }
		end
		vim.list_extend(menu, { { it[1], "DashboardKey" }, { "  " }, { it[2], "DashboardLabel" } })
	end
	add(menu)
	add("")
	add("")
	add(vim.fn.fnamemodify(vim.fn.getcwd(), ":~"), "DashboardFooter")

	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	for _, m in ipairs(marks) do
		vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
	end
	vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = "nofile", "wipe", false
	vim.bo[buf].modifiable = false
	vim.wo.number, vim.wo.relativenumber, vim.wo.cursorline, vim.wo.signcolumn = false, false, false, "no"
	for _, it in ipairs(ITEMS) do
		vim.keymap.set("n", it[1], it[3], { buffer = buf, nowait = true })
	end
end

function M.setup()
	-- Linked, not coloured: the generated theme decides the actual colours.
	vim.api.nvim_set_hl(0, "DashboardLogo", { link = "Function", default = true })
	vim.api.nvim_set_hl(0, "DashboardKey", { link = "Keyword", default = true })
	vim.api.nvim_set_hl(0, "DashboardLabel", { link = "Normal", default = true })
	vim.api.nvim_set_hl(0, "DashboardFooter", { link = "Comment", default = true })
	vim.keymap.set("n", "<leader>ff", M.open, { desc = "Find or create file" })
	vim.keymap.set("n", "<leader>fs", M.scratch, { desc = "Scratch file" })
	vim.api.nvim_create_autocmd("VimEnter", {
		once = true,
		callback = function()
			if vim.fn.argc() == 0 and vim.api.nvim_buf_get_name(0) == "" and vim.api.nvim_buf_line_count(0) == 1 then
				show()
			end
		end,
	})
end

return M
