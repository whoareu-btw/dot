return {
  {
    "nvim-tree/nvim-tree.lua",
    lazy = false,
    dependencies = { "nvim-tree/nvim-web-devicons" },
    init = function()
      vim.g.loaded_netrw = 1
      vim.g.loaded_netrwPlugin = 1

      vim.api.nvim_create_autocmd("VimEnter", {
        callback = function()
          if vim.bo.buftype ~= "" then return end
          local win = vim.api.nvim_get_current_win()
          require("nvim-tree.api").tree.open()
          if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_set_current_win(win)
          end
        end,
      })
    end,
    keys = {
      { "<A-b>", "<cmd>NvimTreeToggle<cr>", desc = "Toggle file tree" },
    },
    opts = {
      view = { width = 20 },
      filters = {
        dotfiles = false,
        custom = {
          "^\\.cache$", "^\\.config$", "^\\.local$", "^\\.cargo$", "^\\.eclipse",
          "\\.efi$", "\\.EFI$", "\\.obj", "\\.fd",
        },
      },
    },
  },
  {
    "akinsho/bufferline.nvim",
    version = "*",
    lazy = false,
    dependencies = { "nvim-tree/nvim-web-devicons" },
    opts = {
      options = {
        mode = "buffers",
        numbers = "none",
        show_buffer_icons = true,
        show_buffer_close_icons = true,
        show_close_icon = false,
        diagnostics = false,
        separator_style = "thin",
        offsets = {
          {
            filetype = "NvimTree",
            text = function()
              return "≡ " .. vim.fn.fnamemodify(vim.fn.getcwd(), ":t")
            end,
            highlight = "BufferLineOffset",
            text_align = "left",
            separator = true,
          },
        },
      },
      highlights = {
        fill = { bg = "#1B1E24" },
        background = { fg = "#7F848E", bg = "#1B1E24" },
        buffer_visible = { fg = "#ABB2BF", bg = "#21252B" },
        buffer_selected = { fg = "#FFFFFF", bg = "#282C34", bold = true, italic = false },
        indicator_selected = { fg = "#5EBCF6", bg = "#282C34" },
        offset_separator = { fg = "#14161A", bg = "#1B1E24" },
        separator = { fg = "#14161A", bg = "#1B1E24" },
        separator_visible = { fg = "#14161A", bg = "#21252B" },
        separator_selected = { fg = "#14161A", bg = "#282C34" },
        close_button = { fg = "#7F848E", bg = "#1B1E24" },
        close_button_visible = { fg = "#ABB2BF", bg = "#21252B" },
        close_button_selected = { fg = "#E06C75", bg = "#282C34" },
        modified = { fg = "#E5C07B", bg = "#1B1E24" },
        modified_visible = { fg = "#E5C07B", bg = "#21252B" },
        modified_selected = { fg = "#E5C07B", bg = "#282C34" },
        duplicate = { fg = "#5C6370", bg = "#1B1E24", italic = true },
        duplicate_visible = { fg = "#5C6370", bg = "#21252B", italic = true },
        duplicate_selected = { fg = "#ABB2BF", bg = "#282C34", italic = true },
      },
    },
  },
  {
    "nvim-lualine/lualine.nvim",
    event = "VeryLazy",
    dependencies = { "nvim-tree/nvim-web-devicons" },
    opts = function()
      local mode_colors = {
        n = "#5EBCF6", i = "#98C379", v = "#C678DD", V = "#C678DD",
        ["\22"] = "#C678DD", R = "#E06C75", c = "#E5C07B", t = "#98C379",
      }
      local base = { a = { fg = "#4B5263", bg = "#1B1E24" }, b = { fg = "#4B5263", bg = "#1B1E24" }, c = { fg = "#4B5263", bg = "#1B1E24" } }
      local sections = {
        lualine_a = {},
        lualine_b = {},
        lualine_c = {
          { "mode", fmt = string.lower, color = function() return { fg = mode_colors[vim.fn.mode()] or "#5EBCF6", gui = "bold" } end },
          { "branch", color = { fg = "#7F848E" } },
          "diff",
          "diagnostics",
          { "filename", color = { fg = "#ABB2BF" } },
        },
        lualine_x = {
          {
            function()
              local names = vim.tbl_map(function(c) return c.name end, vim.lsp.get_clients({ bufnr = 0 }))
              return table.concat(names, ", ")
            end,
            icon = vim.fn.nr2char(0xf013),
            color = { fg = "#7F848E" },
          },
          { "filetype", color = { fg = "#ABB2BF" } },
          { "progress", color = { fg = "#7F848E" } },
          { "location", color = { fg = "#5EBCF6", gui = "bold" } },
        },
        lualine_y = {},
        lualine_z = {},
      }

      return {
        options = {
          theme = { normal = base, insert = base, visual = base, replace = base, command = base, terminal = base, inactive = base },
          section_separators = { left = "", right = "" },
          component_separators = { left = "/", right = "/" },
          refresh = { statusline = 500, tabline = 1000, winbar = 1000 },
        },
        sections = sections,
        inactive_sections = vim.deepcopy(sections),
        extensions = { "nvim-tree" },
      }
    end,
  },
}
