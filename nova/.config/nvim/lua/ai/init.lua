-- Inline AI completion (ghost text) that also reads the other visible windows.
--   <A-y> accept · <A-Right> accept word · <A-]> dismiss (off by default)
--   :AIToggle · :AIProvider [name]
local providers = require("ai.providers")
local context = require("ai.context")

local M = {}
local ns = vim.api.nvim_create_namespace("ai")

local cfg = {
	provider = "deepseek",
	providers = {}, -- extra/override entries, merged over providers.defaults
	debounce = 300, -- ms of typing pause before a request
	max_tokens = 128,
	prefix_chars = 6000,
	suffix_chars = 2000,
	other_chars = 6000, -- budget for text from the other windows
	disabled_ft = { "TelescopePrompt", "snacks_dashboard", "help" },
	keys = { accept = "<A-y>", word = "<A-Right>", dismiss = "<A-]>" }, -- not Tab: Supermaven owns it
}

local enabled = false -- opt in with :AIToggle; Supermaven is the default completion
local timer = assert(vim.uv.new_timer())
local job, shown -- running vim.system handle; current suggestion {text, buf, row, col}

local function clear()
	if job then
		job:kill(15)
		job = nil
	end
	if shown then
		pcall(vim.api.nvim_buf_clear_namespace, shown.buf, ns, 0, -1)
		shown = nil
	end
end

local function show(buf, row, col, text)
	local lines = vim.split(text, "\n", { plain = true })
	vim.api.nvim_buf_set_extmark(buf, ns, row, col, {
		virt_text = { { lines[1], "Comment" } },
		virt_text_pos = "inline",
		virt_lines = #lines > 1 and vim.tbl_map(function(l)
			return { { l, "Comment" } }
		end, vim.list_slice(lines, 2)) or nil,
	})
	shown = { text = text, buf = buf, row = row, col = col }
end

local function clean(text)
	text = text:gsub("^```[%w_-]*\n", ""):gsub("\n```%s*$", "")
	return text
end

local function request()
	local p = vim.tbl_extend("force", providers.defaults, cfg.providers)[cfg.provider]
	if not p then
		return vim.notify("ai: unknown provider " .. cfg.provider, vim.log.levels.ERROR)
	end
	local kind = providers.kinds[p.kind]
	local key = os.getenv(p.key_env or "") or ""
	if not kind.exec and key == "" then
		return vim.notify("ai: $" .. tostring(p.key_env) .. " is not set", vim.log.levels.ERROR)
	end

	local buf = vim.api.nvim_get_current_buf()
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	row = row - 1
	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	local cur = lines[row + 1] or ""
	local before = vim.list_slice(lines, 1, row)
	before[#before + 1] = cur:sub(1, col)
	local after = { cur:sub(col + 1) }
	vim.list_extend(after, lines, row + 2, #lines)

	local req = {
		-- cut by characters, not bytes: a split multibyte char makes novacode reject the prompt
		prefix = (function(s)
			return vim.fn.strcharpart(s, math.max(0, vim.fn.strchars(s) - cfg.prefix_chars))
		end)(table.concat(before, "\n")),
		suffix = vim.fn.strcharpart(table.concat(after, "\n"), 0, cfg.suffix_chars),
		files = context.collect(cfg.other_chars),
		commentstring = vim.bo[buf].commentstring,
		max_tokens = cfg.max_tokens,
	}
	local cmd, stdin, env
	if kind.exec then -- local program (novacode): argv in, plain text out
		cmd, env = kind.exec(p, req)
	else
		local url, headers, body = kind.build(p, key, req)
		-- shortcut: the key shows in curl's argv (visible in ps); fine on a single-user laptop.
		cmd = { "curl", "-sS", "--max-time", "20", "-H", "Content-Type: application/json" }
		for k, v in pairs(headers) do
			vim.list_extend(cmd, { "-H", k .. ": " .. v })
		end
		vim.list_extend(cmd, { "-d", "@-", url })
		stdin = vim.json.encode(body)
	end

	local tick = vim.b[buf].changedtick
	job = vim.system(cmd, { stdin = stdin, text = true, env = env }, function(res)
		vim.schedule(function()
			job = nil
			-- drop the reply if the user moved on while it was in flight
			if vim.api.nvim_get_current_buf() ~= buf or vim.b[buf].changedtick ~= tick then
				return
			end
			if res.code ~= 0 then
				return vim.notify("ai: request failed: " .. (res.stderr or ""), vim.log.levels.WARN)
			end
			local ok, decoded = true, res.stdout
			if not kind.exec then
				ok, decoded = pcall(vim.json.decode, res.stdout)
			end
			local ok2, text = pcall(kind.parse, ok and decoded or {})
			if not (ok and ok2 and type(text) == "string") then
				return vim.notify("ai: bad reply: " .. res.stdout:sub(1, 200), vim.log.levels.WARN)
			end
			text = clean(text)
			if text:match("%S") and vim.fn.mode() == "i" then
				show(buf, row, col, text)
			end
		end)
	end)
end

local function schedule()
	clear()
	timer:stop()
	if not enabled or vim.tbl_contains(cfg.disabled_ft, vim.bo.filetype) or vim.bo.buftype ~= "" then
		return
	end
	timer:start(cfg.debounce, 0, vim.schedule_wrap(request))
end

local function insert(text)
	local buf, row, col = shown.buf, shown.row, shown.col
	local lines = vim.split(text, "\n", { plain = true })
	clear()
	vim.api.nvim_buf_set_text(buf, row, col, row, col, lines)
	local last = row + #lines - 1
	vim.api.nvim_win_set_cursor(0, { last + 1, (#lines == 1 and col or 0) + #lines[#lines] })
end

function M.accept()
	if not shown then
		return false
	end
	insert(shown.text)
	return true
end

function M.accept_word()
	if not shown then
		return false
	end
	local word = shown.text:match("^%s*[%w_]+") or shown.text:match("^%s*%S") or shown.text
	local rest = shown.text:sub(#word + 1)
	local buf, row, col = shown.buf, shown.row, shown.col
	insert(word)
	if rest ~= "" then
		local r, c = unpack(vim.api.nvim_win_get_cursor(0))
		show(buf, r - 1, c, rest)
	end
	return true
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", cfg, opts or {})

	local function map(lhs, fn, fallback)
		vim.keymap.set("i", lhs, function()
			if not fn() then
				vim.api.nvim_feedkeys(vim.keycode(fallback or lhs), "n", false)
			end
		end)
	end
	map(cfg.keys.accept, M.accept)
	map(cfg.keys.word, M.accept_word)
	map(cfg.keys.dismiss, function()
		local was = shown ~= nil
		clear()
		return was
	end)

	local grp = vim.api.nvim_create_augroup("ai", { clear = true })
	vim.api.nvim_create_autocmd("TextChangedI", { group = grp, callback = schedule })
	vim.api.nvim_create_autocmd({ "InsertLeave", "BufLeave" }, { group = grp, callback = clear })

	vim.api.nvim_create_user_command("AIToggle", function()
		enabled = not enabled
		clear()
		vim.notify("ai: " .. (enabled and "on" or "off"))
	end, {})
	vim.api.nvim_create_user_command("AIProvider", function(a)
		if a.args ~= "" then
			cfg.provider = a.args
		end
		vim.notify("ai provider: " .. cfg.provider)
	end, {
		nargs = "?",
		complete = function()
			return vim.tbl_keys(vim.tbl_extend("force", providers.defaults, cfg.providers))
		end,
	})
end

return M
