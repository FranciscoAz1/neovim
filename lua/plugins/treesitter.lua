-- Tree-sitter: syntax highlighting, indentation and structural text objects.
-- Uses the `main` branch, which is the supported one on Neovim 0.11+.
return {
  "nvim-treesitter/nvim-treesitter",
  branch = "main",
  -- What :TSUpdate does, minus its default of 100 compilers at a time
  build = function()
    local machine = require("config.machine")
    local task = require("nvim-treesitter").update(nil, { summary = true, max_jobs = machine.jobs() })
    if not machine.has_ui() then
      task:wait(60 * 60 * 1000) -- headless Neovim would quit under it
    end
  end,
  lazy = false,
  config = function()
    -- Parser sources are single generated C files of 3 MB+; GCC at the default
    -- -O2 can spend 25+ minutes on one of those on Pi-class hardware (the
    -- gitcommit grammar never finished). -O1 builds the same parser in under a
    -- minute with no meaningful runtime difference.
    if not vim.env.CFLAGS then
      vim.env.CFLAGS = "-O1"
    end

    require("nvim-treesitter").setup({})

    -- Building parsers needs the tree-sitter CLI. mason.nvim only adds its bin
    -- dir to PATH once it loads (with LSP, later than this), so add it here too
    -- so a Mason-installed tree-sitter-cli is found at startup.
    local mason_bin = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin")
    if vim.fn.isdirectory(mason_bin) == 1 and not vim.env.PATH:find(mason_bin, 1, true) then
      local sep = vim.fn.has("win32") == 1 and ";" or ":"
      vim.env.PATH = mason_bin .. sep .. vim.env.PATH
    end

    -- The parser list and the install logic live in lua/config/parsers.lua.
    -- Headless runs are left out: they quit long before a build finishes, and
    -- the installer calls lua/config/bootstrap.lua, which waits.
    local parsers = require("config.parsers")
    if require("config.machine").has_ui() then
      parsers.install_missing()
    end

    vim.api.nvim_create_user_command("TSInstallMissing", function()
      parsers.install_missing()
    end, { desc = "Install the configured tree-sitter parsers that are missing" })

    -- Rebuild everything on demand after an update
    vim.api.nvim_create_user_command("TSInstallAll", parsers.reinstall_all, {
      desc = "Reinstall all configured tree-sitter parsers",
    })

    -- On the main branch, highlighting is opt-in per buffer.
    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup("treesitter-start", { clear = true }),
      callback = function(ev)
        if vim.bo[ev.buf].buftype ~= "" then
          return
        end
        -- Skip very large files: parsing them on a Pi is not worth the stall
        local ok, stats = pcall(vim.uv.fs_stat, vim.api.nvim_buf_get_name(ev.buf))
        if ok and stats and stats.size > 512 * 1024 then
          return
        end
        if pcall(vim.treesitter.start, ev.buf) then
          vim.bo[ev.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
        end
      end,
    })
  end,
}
