-- Options are automatically loaded before lazy.nvim startup.
require("config.remote_clipboard").setup()

-- LazyVim clears `clipboard` when SSH_CONNECTION is set; keep unnamedplus so
-- yanks sync through remote_clipboard over SSH as well as locally.
vim.opt.clipboard = "unnamedplus"
vim.opt.relativenumber = false
vim.g.autoformat = false
