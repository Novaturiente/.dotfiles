-- Small in-house versions of plugins whose useful part is tiny. Each file keeps only
-- the behaviour we use. If one breaks (usually after a Neovim upgrade), compare it
-- with the upstream source below: the `@ sha` is the commit we last looked at.
--
--   cmdline.lua   https://github.com/rachartier/tiny-cmdline.nvim  @ ac9c655 (MIT)
--   modicator.lua https://github.com/mawkler/modicator.nvim        @ 7f867b4 (MIT)
--   treesj.lua    https://github.com/Wansmer/treesj                @ 9f349ba (MIT)
--   whichkey.lua  https://github.com/folke/which-key.nvim          @ 3aab214 (Apache-2.0)
--   hlslens.lua   https://github.com/kevinhwang91/nvim-hlslens     @ be2d7b2 (BSD-3)
--   tabout.lua    https://github.com/abecodes/tabout.nvim          @ 9a34994 (Unlicense)
for _, name in ipairs({ "cmdline", "modicator", "treesj", "whichkey", "hlslens", "tabout" }) do
	local ok, err = pcall(require, "ext." .. name)
	if not ok then
		vim.notify(("ext.%s failed: %s"):format(name, err), vim.log.levels.ERROR)
	end
end
