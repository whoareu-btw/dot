vim.loader.enable()

vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

-- Core behavior & performance
vim.opt.updatetime = 250
vim.opt.synmaxcol = 300
vim.opt.confirm = true -- Native save prompts on quit/close
vim.opt.background = "dark"
vim.opt.number = true
vim.opt.cursorline = true
vim.opt.statuscolumn = ""
vim.opt.wrap = false
vim.opt.sidescrolloff = 8
vim.opt.pumheight = 5
vim.opt.completeopt = { "menu", "menuone", "noselect", "fuzzy" }
vim.opt.autocomplete = true
vim.opt.complete = "o,.,w,b"

-- Indentation & native indent guides
vim.opt.tabstop = 2
vim.opt.shiftwidth = 2
vim.opt.softtabstop = 2
vim.opt.expandtab = true
vim.opt.smarttab = true
vim.opt.autoindent = true
vim.opt.smartindent = true
vim.opt.backspace = { "indent", "eol", "start" }
vim.opt.list = true
vim.opt.listchars = { tab = "  ", leadmultispace = "│ " }

vim.g.rust_recommended_style = 0
vim.g.python_recommended_style = 0

vim.api.nvim_create_autocmd("FileType", {
  pattern = "asm",
  callback = function()
    vim.bo.tabstop = 4
    vim.bo.shiftwidth = 4
    vim.bo.softtabstop = 4
  end,
})

-- Unified palette (#282C34 / #1B1E24 / #5EBCF6) that survives :colorscheme
local function apply_highlights()
  local hl = vim.api.nvim_set_hl
  hl(0, "Normal", { bg = "#282C34" })
  hl(0, "NormalNC", { bg = "#282C34" })
  hl(0, "CursorLine", { bg = "#21252B" })
  hl(0, "CursorLineNr", { fg = "#5EBCF6", bold = true })
  hl(0, "NormalFloat", { bg = "#282C34" })
  hl(0, "FloatBorder", { fg = "#4B5263", bg = "#282C34" })
  hl(0, "FloatTitle", { fg = "#5EBCF6", bg = "#282C34", bold = true })
  hl(0, "FloatFooter", { fg = "#7F848E", bg = "#282C34" })
  hl(0, "WinSeparator", { fg = "#606060", bg = "NONE" })
  hl(0, "NvimTreeWinSeparator", { fg = "#606060", bg = "NONE" })
  hl(0, "BufferLineOffset", { fg = "#ABB2BF", bg = "#1B1E24" })
end

apply_highlights()
vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("SuiseiHighlight", { clear = true }),
  callback = apply_highlights,
})

-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
  local out = vim.fn.system({
    "git", "clone", "--filter=blob:none", "--branch=stable",
    "https://github.com/folke/lazy.nvim.git", lazypath,
  })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({ { "Failed to clone lazy.nvim:\n" .. out, "ErrorMsg" } }, true, {})
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  spec = { { import = "plugins" } },
  checker = { enabled = false },
  change_detection = { notify = false },
})

require("config.keymaps")
require("config.autopairs")
require("config.terminal")
require("config.picker")
