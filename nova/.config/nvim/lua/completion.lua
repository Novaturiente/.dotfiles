-- Default inline completion: Supermaven. The custom lua/ai plugin stays off until :AIToggle.
vim.pack.add({ { src = "https://github.com/supermaven-inc/supermaven-nvim", name = "supermaven-nvim" } }, { confirm = false })

require("supermaven-nvim").setup({
	disable_keymaps = true, -- <Tab> is owned by lua/ext/tabout.lua; word/clear are mapped below
	-- no completions (and no tokens) in prose or UI buffers
	ignore_filetypes = { markdown = true, text = true, gitcommit = true, help = true },
	color = { suggestion_color = require("theme").palette.overlay0, cterm = 244 },
})

local preview = require("supermaven-nvim.completion_preview")
vim.keymap.set("i", "<C-Right>", preview.on_accept_suggestion_word, { desc = "Accept suggestion word" })
vim.keymap.set("i", "<C-]>", preview.on_dispose_inlay, { desc = "Dismiss suggestion" })
