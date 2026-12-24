local opt = vim.opt

-- UI
opt.number = true
opt.relativenumber = true
opt.signcolumn = "yes"
opt.cursorline = true
opt.termguicolors = true
opt.showmode = false -- lualine already shows it
opt.scrolloff = 999 -- keep cursor vertically centered via native smooth scroll (see keymaps.lua)
opt.sidescrolloff = 8
opt.wrap = false
opt.splitright = true
opt.splitbelow = true
opt.laststatus = 3 -- one global statusline

-- Indentation
opt.expandtab = true
opt.tabstop = 4
opt.shiftwidth = 4
opt.softtabstop = 4
opt.smartindent = true

-- Search
opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = true
opt.incsearch = true

-- Files / undo
opt.undofile = true
opt.swapfile = false
opt.backup = false
opt.confirm = true
opt.autoread = true

-- Pick up files changed by something else — Claude, git, a shell in a split —
-- without being asked. Neovim only looks on a few occasions by itself. Buffers
-- with unsaved changes are never overwritten; those still get a warning.
vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "CursorHold", "TermLeave" }, {
  desc = "Reload files changed on disk",
  group = vim.api.nvim_create_augroup("auto-reload", { clear = true }),
  callback = function()
    if vim.bo.buftype == "" and vim.fn.getcmdwintype() == "" and vim.fn.mode() ~= "c" then
      vim.cmd("silent! checktime")
    end
  end,
})

-- The Claude CLI installs to ~/.local/bin, which a login shell has on PATH but
-- a Neovim started by tmux, cron or a desktop launcher may not
local user_bin = vim.fn.expand("~/.local/bin")
if vim.fn.has("win32") == 0 and vim.fn.isdirectory(user_bin) == 1
  and not (":" .. vim.env.PATH .. ":"):find(":" .. user_bin .. ":", 1, true) then
  vim.env.PATH = vim.env.PATH .. ":" .. user_bin
end

-- Performance (matters on a Pi)
opt.updatetime = 250
opt.timeoutlen = 400
opt.lazyredraw = false -- keep false: breaks some plugin redraws
opt.synmaxcol = 300

-- Behaviour
opt.mouse = "a"
opt.clipboard = "unnamedplus" -- shares with the system clipboard

-- Over SSH there is no X/Wayland display, so xclip/wl-copy can't reach a
-- clipboard. Fall back to OSC52 escape sequences, which make the *terminal* do
-- the copying — that lands text in the clipboard of whatever machine you're
-- sitting at. Don't key this on SSH_TTY: it's often empty (e.g. inside a tmux
-- session started before you connected). Windows and macOS have no DISPLAY
-- but their native clipboards work, so leave them alone.
local is_linux_like = vim.fn.has("win32") == 0 and vim.fn.has("mac") == 0
if is_linux_like and not vim.env.DISPLAY and not vim.env.WAYLAND_DISPLAY then
  local osc52 = require("vim.ui.clipboard.osc52")
  vim.g.clipboard = {
    name = "OSC52",
    copy = { ["+"] = osc52.copy("+"), ["*"] = osc52.copy("*") },
    -- Most terminals refuse OSC52 reads, so paste from Neovim's own registers
    paste = { ["+"] = function() return vim.split(vim.fn.getreg('"'), "\n") end,
              ["*"] = function() return vim.split(vim.fn.getreg('"'), "\n") end },
  }
end
opt.completeopt = "menu,menuone,noselect"
opt.inccommand = "split" -- live preview of :%s///
opt.list = true
opt.listchars = { tab = "» ", trail = "·", nbsp = "␣" }

-- Highlight yanked text briefly
vim.api.nvim_create_autocmd("TextYankPost", {
  desc = "Highlight on yank",
  group = vim.api.nvim_create_augroup("highlight-yank", { clear = true }),
  callback = function()
    vim.hl.on_yank()
  end,
})
