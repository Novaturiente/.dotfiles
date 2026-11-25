vim.loader.enable()
vim.g.mapleader = " "
vim.g.maplocalleader = " "
vim.o.termguicolors = true
vim.o.number = true -- with relativenumber: the current line shows its real number, others the distance
vim.o.relativenumber = true
vim.o.clipboard = "unnamedplus" -- yank/paste use the system clipboard (wl-copy/wl-paste)

require("colorscheme")
require("completion")
require("ai").setup({ provider = "deepseek", debounce = 300 })
require("nova").setup()
require("dashboard").setup()
require("keymaps")
require("ext")
