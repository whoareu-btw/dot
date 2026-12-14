return {
  {
    "neovim/nvim-lspconfig",
    lazy = false,
    config = function()
      vim.lsp.config("lua_ls", {
        settings = {
          Lua = {
            runtime = { version = "LuaJIT" },
            diagnostics = { globals = { "vim" } },
            workspace = {
              library = { vim.env.VIMRUNTIME },
              checkThirdParty = false,
            },
            telemetry = { enable = false },
          },
        },
      })

      vim.lsp.config("solargraph", {
        settings = {
          solargraph = {
            diagnostics = true,
            completion = true,
          },
        },
      })

      vim.lsp.enable({
        "nixd",
        "clangd",
        "rust_analyzer",
        "jdtls",
        "gopls",
        "bashls",
        "pyright",
        "solargraph",
      })

      -- Prevent duplicate closing '>' on C/C++ #include <...>
      vim.api.nvim_create_autocmd("TextChangedI", {
        pattern = { "*.c", "*.h", "*.cpp", "*.hpp", "*.cc" },
        callback = function()
          local line = vim.api.nvim_get_current_line()
          local _, e = line:find("^%s*#%s*include%s*<[^>]*>")
          if e and line:sub(e + 1, e + 1) == ">" then
            local row = vim.api.nvim_win_get_cursor(0)[1] - 1
            vim.api.nvim_buf_set_text(0, row, e, row, e + 1, { "" })
          end
        end,
      })
    end,
  },
}
