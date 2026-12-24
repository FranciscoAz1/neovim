return {
  -- Colorscheme
  {
    "folke/tokyonight.nvim",
    lazy = false,
    priority = 1000,
    opts = { style = "night", styles = { comments = { italic = false } } },
    config = function(_, opts)
      require("tokyonight").setup(opts)
      vim.cmd.colorscheme("tokyonight")
    end,
  },

  -- Messages, prompts and menus. snacks.nvim is already here for the dashboard
  -- (lua/plugins/dashboard.lua); lazy.nvim merges the two specs.
  {
    "folke/snacks.nvim",
    keys = {
      {
        "<leader>xn",
        function()
          Snacks.notifier.show_history()
        end,
        desc = "Past notifications",
      },
    },
    opts = {
      notifier = { enabled = true, timeout = 4000 },
      input = { enabled = true }, -- rename and other one-line prompts, in a box
      picker = { enabled = true, ui_select = true }, -- code actions and other menus; Telescope still finds files
      bigfile = { enabled = true }, -- no LSP or highlighting on files over 1.5 MB, such as logs
      quickfile = { enabled = true }, -- show `nvim some/file` before the plugins load
    },
  },

  -- Icons (needs a Nerd Font in your terminal)
  {
    "nvim-tree/nvim-web-devicons",
    enabled = vim.g.have_nerd_font,
    lazy = true,
  },

  -- Statusline
  {
    "nvim-lualine/lualine.nvim",
    event = "VeryLazy",
    opts = {
      options = {
        theme = "tokyonight",
        icons_enabled = vim.g.have_nerd_font,
        component_separators = "|",
        section_separators = "",
        globalstatus = true,
      },
      sections = {
        -- Over SSH, say which machine this is: with a few of them open,
        -- every terminal looks the same
        lualine_a = {
          "mode",
          {
            function()
              return vim.fn.hostname():match("^[^.]+") or ""
            end,
            cond = function()
              return (vim.env.SSH_CONNECTION or vim.env.SSH_TTY or "") ~= ""
            end,
          },
        },
        lualine_c = { { "filename", path = 1 } },
        lualine_x = {
          {
            function()
              return "rec @" .. vim.fn.reg_recording()
            end,
            cond = function()
              return vim.fn.reg_recording() ~= ""
            end,
          },
          "lsp_status",
          "filetype",
        },
      },
    },
  },

  -- Buffer tabs across the top, like VS Code
  {
    "akinsho/bufferline.nvim",
    event = "VeryLazy",
    opts = {
      options = {
        diagnostics = "nvim_lsp",
        show_buffer_icons = vim.g.have_nerd_font,
        separator_style = "slant",
        -- No sidebar offset needed: oil opens in a normal window or a float
      },
    },
  },

  -- Keybinding discovery: press <leader> and wait
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    opts = {
      preset = "helix",
      spec = {
        { "<leader>a", group = "ai (claude)", mode = { "n", "x" } },
        { "<leader>v", group = "machine (vm)" },
        { "<leader>f", group = "find" },
        { "<leader>g", group = "git" },
        { "<leader>c", group = "code" },
        { "<leader>b", group = "buffer" },
        { "<leader>x", group = "diagnostics" },
        { "<leader>w", group = "window" },
        { "<leader>t", group = "terminal" },
        { "<leader>h", group = "harpoon" },
        { "<leader>z", group = "zen" },
      },
    },
  },

  -- Indentation guides
  {
    "lukas-reineke/indent-blankline.nvim",
    main = "ibl",
    event = { "BufReadPost", "BufNewFile" },
    opts = {
      indent = { char = "│" },
      scope = { enabled = false }, -- scope needs treesitter queries every redraw; skip on a Pi
    },
  },
}
