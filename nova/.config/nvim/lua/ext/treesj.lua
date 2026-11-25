-- One key (<leader>j) toggles the bracketed list under the cursor between one line and one
-- item per line: call arguments, parameters, lists, dicts, tables, JSON objects.
-- Ported from https://github.com/Wansmer/treesj @ 9f349ba (MIT). Dropped: per-language presets
-- (we use one rule: first and last child are the brackets, named children in between are the
-- items), recursive split/join, cursor hold, options.
-- shortcut: needs a treesitter parser for the language (installed: python, lua, json, go). Joining squashes
-- newlines inside an item, which breaks multi-line strings; skip lists that hold comments. Upgrade by
-- porting the preset for the language you need from treesj/lua/treesj/langs/.
local M = {}

-- node types worth toggling, per treesitter language
local CONTAINERS = {
	python = { argument_list = 1, parameters = 1, list = 1, dictionary = 1, tuple = 1, set = 1 },
	lua = { arguments = 1, parameters = 1, table_constructor = 1 },
	json = { object = 1, array = 1 },
	go = { argument_list = 1, parameter_list = 1, literal_value = 1 },
}
local TRAILING_COMMA = { python = true, lua = true, go = true, json = false }
local PAIRS = { ["("] = ")", ["["] = "]", ["{"] = "}" }

-- items of `node` when it is a bracketed list, else nil
local function parse(node)
	local first, last = node:child(0), node:child(node:child_count() - 1)
	if not first or first == last or PAIRS[first:type()] ~= last:type() then
		return nil
	end
	local items = {}
	for i = 1, node:child_count() - 2 do
		local c = node:child(i)
		if c:type():find("comment") then
			return nil
		elseif c:named() then
			items[#items + 1] = vim.treesitter.get_node_text(c, 0)
		end
	end
	return items, first:type(), last:type()
end

function M.toggle()
	local ok, parser = pcall(vim.treesitter.get_parser, 0)
	if not ok or not parser then
		return vim.notify("treesj: no treesitter parser for this buffer", vim.log.levels.WARN)
	end
	local lang = parser:lang()
	local types = CONTAINERS[lang]
	if not types then
		return vim.notify("treesj: no rules for " .. lang, vim.log.levels.WARN)
	end
	parser:parse()

	local node = vim.treesitter.get_node()
	local items, open, close
	while node do
		if types[node:type()] then
			items, open, close = parse(node)
			if items then
				break
			end
		end
		node = node:parent()
	end
	if not items or #items == 0 then
		return vim.notify("treesj: nothing to toggle here", vim.log.levels.INFO)
	end

	local sr, sc, er, ec = node:range()
	local out
	if er > sr then -- join
		local flat = vim.tbl_map(function(t)
			return (t:gsub("%s*\n%s*", " "))
		end, items)
		local sep = (lang == "python" and node:type() == "tuple" and #flat == 1) and "," or ""
		local pad = (lang == "lua" and open == "{") and " " or ""
		out = { open .. pad .. table.concat(flat, ", ") .. sep .. pad .. close }
	else -- split
		local base = vim.api.nvim_buf_get_lines(0, sr, sr + 1, false)[1]:match("^%s*")
		local unit = vim.bo.expandtab and (" "):rep(vim.fn.shiftwidth()) or "\t"
		out = { open }
		for i, item in ipairs(items) do
			local comma = (i < #items or TRAILING_COMMA[lang]) and "," or ""
			out[#out + 1] = base .. unit .. item .. comma
		end
		out[#out + 1] = base .. close
	end
	vim.api.nvim_buf_set_text(0, sr, sc, er, ec, out)
end

vim.keymap.set("n", "<leader>j", M.toggle, { desc = "Split / join list" })

return M
