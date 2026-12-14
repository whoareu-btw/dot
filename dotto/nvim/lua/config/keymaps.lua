local M = {}

-- Focus a normal code editor window (skipping NvimTree, terminal, or floats)
function M.focus_editor()
  if vim.bo.buftype == "" then return end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(w)].buftype == "" then
      vim.api.nvim_set_current_win(w)
      return
    end
  end
end

-- Prompt to save if a buffer has unsaved changes; returns false if cancelled
local function ask_save(buf)
  if not vim.bo[buf].modified then
    return true
  end
  local name = vim.fn.bufname(buf)
  if name == "" then name = "[No Name]" end
  local choice = vim.fn.confirm(("Save changes to %s?"):format(name), "&Yes\n&No\n&Cancel", 1)
  if choice == 1 then
    return pcall(vim.api.nvim_buf_call, buf, function()
      vim.cmd("write")
    end)
  end
  return choice == 2
end

-- ============================================================================
-- 1. Completion Menu Navigation (Insert Mode, Native PUM)
-- ============================================================================
local function pum(when_open, when_closed)
  return function()
    return vim.fn.pumvisible() == 1 and when_open or when_closed
  end
end

vim.keymap.set("i", "<Tab>", pum("<C-n>", "<Tab>"), { expr = true, silent = true })
vim.keymap.set("i", "<S-Tab>", pum("<C-p>", "<S-Tab>"), { expr = true, silent = true })
vim.keymap.set("i", "<Esc>", pum("<C-e>", "<Esc>"), { expr = true, silent = true })

vim.keymap.set("i", "<CR>", function()
  if vim.fn.pumvisible() == 1 and vim.fn.complete_info({ "selected" }).selected ~= -1 then
    return "<C-y>"
  end
  return "<CR>"
end, { expr = true, silent = true })

-- ============================================================================
-- 2. Save / Save As (<A-w> / <A-W>)
-- ============================================================================
local function save_as()
  if vim.bo.buftype ~= "" then
    vim.notify("This window is not a file", vim.log.levels.WARN)
    return
  end

  local current = vim.api.nvim_buf_get_name(0)
  local default = current ~= "" and vim.fn.fnamemodify(current, ":p") or (vim.fn.getcwd() .. "/")

  vim.ui.input({ prompt = "Save as: ", default = default, completion = "file" }, function(input)
    if not input or input == "" then return end

    local path = vim.fn.fnamemodify(vim.fn.expand(input), ":p")
    if vim.fn.isdirectory(path) == 1 then
      vim.notify("That is a folder, add a file name", vim.log.levels.WARN)
      return
    end

    if path ~= current and vim.fn.filereadable(path) == 1 then
      if vim.fn.confirm(("Overwrite %s?"):format(path), "&Yes\n&No", 2) ~= 1 then
        return
      end
    end

    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    local ok, err = pcall(vim.cmd, "saveas! " .. vim.fn.fnameescape(path))
    if not ok then
      vim.notify(tostring(err), vim.log.levels.ERROR)
    end
  end)
end

local function save()
  if vim.bo.buftype ~= "" then
    vim.notify("This window is not a file", vim.log.levels.WARN)
    return
  end

  if vim.api.nvim_buf_get_name(0) == "" then
    save_as()
    return
  end

  local ok, err = pcall(vim.cmd, "write")
  if not ok then
    vim.notify(tostring(err), vim.log.levels.ERROR)
  end
end

vim.keymap.set({ "n", "i" }, "<A-w>", save, { desc = "Save file" })
vim.keymap.set({ "n", "i" }, "<A-W>", save_as, { desc = "Save file as" })

-- ============================================================================
-- 3. Buffers & Tabs (<A-n>, <A-q>, <A-Q>, <A-1..9>)
-- ============================================================================
vim.keymap.set({ "n", "i" }, "<A-n>", function()
  vim.cmd.stopinsert()
  M.focus_editor()
  vim.cmd("enew")
end, { desc = "New file (new tab)" })

vim.keymap.set("n", "<A-q>", function()
  local buf = vim.api.nvim_get_current_buf()
  if vim.bo[buf].buftype ~= "" then
    vim.cmd("close")
    return
  end

  local name = vim.fn.fnamemodify(vim.fn.bufname(buf), ":t")
  if name == "" then name = "[No Name]" end

  if vim.fn.confirm(("Close %s?"):format(name), "&Yes\n&No", 1) ~= 1 then return end
  if not ask_save(buf) then return end

  local others = vim.tbl_filter(function(b)
    return b.bufnr ~= buf
  end, vim.fn.getbufinfo({ buflisted = 1 }))

  vim.cmd(#others > 0 and "bnext" or "enew")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end, { desc = "Close file (asks first)" })

vim.keymap.set("n", "<A-Q>", function()
  local bufs = vim.fn.getbufinfo({ buflisted = 1 })
  if #bufs == 0 then return end

  local msg = #bufs == 1 and "Close 1 file?" or ("Close all %d files?"):format(#bufs)
  if vim.fn.confirm(msg, "&Yes\n&No", 1) ~= 1 then return end

  for _, b in ipairs(bufs) do
    if not ask_save(b.bufnr) then return end
  end

  M.focus_editor()
  vim.cmd("enew")
  local empty = vim.api.nvim_get_current_buf()
  for _, b in ipairs(bufs) do
    if b.bufnr ~= empty then
      pcall(vim.api.nvim_buf_delete, b.bufnr, { force = true })
    end
  end
end, { desc = "Close all files (asks first)" })

for i = 1, 9 do
  vim.keymap.set("n", "<A-" .. i .. ">", function()
    M.focus_editor()
    pcall(vim.cmd, "BufferLineGoToBuffer " .. i)
  end, { desc = "Go to file " .. i })
end

-- ============================================================================
-- 4. Quit Commands (:q / :wq close all windows & terminals cleanly)
-- ============================================================================
local function stop_terminals()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "terminal" then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
end

vim.api.nvim_create_user_command("Q", function(opts)
  if not opts.bang then
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "" then
        if not ask_save(buf) then return end
      end
    end
  end
  stop_terminals()
  vim.cmd("qall!")
end, { bang = true, desc = "Quit Neovim and close every window" })

vim.api.nvim_create_user_command("Wq", function()
  local ok, err = pcall(vim.cmd, "wall")
  if not ok then
    vim.notify(tostring(err), vim.log.levels.ERROR)
    return
  end
  stop_terminals()
  vim.cmd("qall!")
end, { desc = "Save everything and quit" })

vim.cmd([[cnoreabbrev <expr> q  (getcmdtype() == ':' && getcmdline() == 'q')  ? 'Q'  : 'q']])
vim.cmd([[cnoreabbrev <expr> wq (getcmdtype() == ':' && getcmdline() == 'wq') ? 'Wq' : 'wq']])

-- ============================================================================
-- 5. Change Word (<A-c> / <A-C>)
-- ============================================================================
vim.keymap.set("n", "<A-c>", "viw<C-g>", { desc = "Change word" })

vim.keymap.set("n", "<A-C>", function()
  local word = vim.fn.expand("<cword>")
  if word == "" then
    vim.notify("No word under the cursor", vim.log.levels.WARN)
    return
  end

  local win = vim.api.nvim_get_current_win()
  local pattern = "\\V\\<" .. vim.fn.escape(word, [[/\]]) .. "\\>"
  local match_id = vim.fn.matchadd("Search", pattern)
  vim.cmd("redraw")

  vim.ui.input({ prompt = ('Change "%s" everywhere to: '):format(word), default = word }, function(new)
    pcall(vim.fn.matchdelete, match_id, win)
    if not new or new == "" or new == word then return end

    local view = vim.fn.winsaveview()
    vim.cmd(("%%s/%s/%s/ge"):format(pattern, vim.fn.escape(new, [[/\&~]])))
    vim.fn.winrestview(view)
  end)
end, { desc = "Change word everywhere in file" })

-- ============================================================================
-- 6. Line Diagnostics Float (<A-e> & <Esc>)
-- ============================================================================
local err_win = nil

local function close_err()
  if err_win and vim.api.nvim_win_is_valid(err_win) then
    vim.api.nvim_win_close(err_win, true)
    err_win = nil
    return true
  end
  err_win = nil
  return false
end

vim.keymap.set("n", "<A-e>", function()
  if close_err() then return end
  local _, win = vim.diagnostic.open_float({
    scope = "line",
    border = "rounded",
    source = true,
    focus = false,
  })
  if win then
    err_win = win
  else
    vim.notify("No errors on this line", vim.log.levels.INFO)
  end
end, { desc = "Show / close errors on this line" })

vim.keymap.set("n", "<Esc>", function()
  if err_win and vim.api.nvim_win_is_valid(err_win) then
    vim.schedule(close_err)
    return ""
  end
  return "<Esc>"
end, { expr = true, silent = true })

-- ============================================================================
-- 7. Dynamic Keybind Cheat Sheet (<A-/>)
-- ============================================================================
local kb_win = nil

local function format_alt(lhs)
  local k = lhs:match("^<M%-(.+)>$")
  if not k then return lhs end
  local shifted = k:match("^S%-(.+)$")
  if shifted then
    return "Alt+Shift+" .. shifted:lower()
  end
  if k:match("^%u$") then
    return "Alt+Shift+" .. k:lower()
  end
  return "Alt+" .. k
end

local function toggle_keybinds()
  if kb_win and vim.api.nvim_win_is_valid(kb_win) then
    vim.api.nvim_win_close(kb_win, true)
    kb_win = nil
    return
  end
  vim.cmd.stopinsert()

  local seen, items, has_nums = {}, {}, false
  for _, mode in ipairs({ "n", "i", "t", "v" }) do
    for _, km in ipairs(vim.api.nvim_get_keymap(mode)) do
      local lhs = km.lhs
      if km.desc and km.desc ~= "" and lhs:lower():match("^<m%-") and not seen[lhs] then
        seen[lhs] = true
        if lhs:match("^<M%-%d>$") then
          has_nums = true
        else
          items[#items + 1] = { key = format_alt(lhs), desc = km.desc }
        end
      end
    end
  end

  table.sort(items, function(a, b)
    return a.key:lower() < b.key:lower()
  end)
  if has_nums then
    items[#items + 1] = { key = "Alt+1 .. Alt+9", desc = "Go to tab number 1-9" }
  end

  local pad = 0
  for _, it in ipairs(items) do
    pad = math.max(pad, #it.key)
  end

  local lines = { "" }
  for _, it in ipairs(items) do
    lines[#lines + 1] = ("  %-" .. pad .. "s   %s"):format(it.key, it.desc)
  end

  vim.list_extend(lines, {
    "",
    "  Typing (completion menu)",
    "  Tab / Shift+Tab   next / previous suggestion",
    "  Enter             accept highlighted suggestion",
    "  Esc               close the suggestion menu",
    "",
    "  Alt+o menu:  o file   p folder   h up   H hidden   Esc back   q close",
    "",
  })

  local width = 0
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  width = math.min(width + 2, vim.o.columns - 4)
  local height = math.min(#lines, vim.o.lines - 6)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  kb_win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " Keybinds ",
    title_pos = "center",
    footer = " q / Esc close ",
    footer_pos = "center",
  })

  for _, key in ipairs({ "q", "<Esc>", "<A-/>" }) do
    vim.keymap.set("n", key, toggle_keybinds, { buffer = buf, nowait = true })
  end
end

vim.keymap.set({ "n", "i", "t" }, "<A-/>", toggle_keybinds, { desc = "Show keybinds" })

return M
