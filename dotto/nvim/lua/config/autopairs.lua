local pairs_map = {
  ["("] = ")",
  ["["] = "]",
  ["{"] = "}",
  ['"'] = '"',
  ["'"] = "'",
  ["`"] = "`",
}

local expand_pairs = {
  ["("] = ")",
  ["["] = "]",
  ["{"] = "}",
}

local function cursor_context()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  return line:sub(1, col), line:sub(col + 1)
end

local function is_editable()
  return vim.bo.buftype == "" and vim.bo.modifiable
end

local function close_pum()
  return vim.fn.pumvisible() == 1 and "<C-e>" or ""
end

-- Opening brackets and quotes
for open, close in pairs(pairs_map) do
  vim.keymap.set("i", open, function()
    if not is_editable() then
      return open
    end

    local before, after = cursor_context()
    local prev = before:sub(-1)
    local next_char = after:sub(1, 1)

    if prev == "\\" then
      return open
    end

    if open == close then
      if next_char == close then
        return close_pum() .. "<Right>"
      end
      if prev == open or next_char:match("^[%w_]") then
        return open
      end
      if open == "'" and prev:match("[%w_&]") then
        return open
      end
      return close_pum() .. open .. close .. "<Left>"
    end

    if next_char:match("^[%w_]") then
      return open
    end

    return close_pum() .. open .. close .. "<Left>"
  end, { expr = true, silent = true })
end

-- Step over closing brackets when cursor is right before them
for _, close in ipairs({ ")", "]", "}" }) do
  vim.keymap.set("i", close, function()
    if is_editable() then
      local _, after = cursor_context()
      if after:sub(1, 1) == close then
        return close_pum() .. "<Right>"
      end
    end
    return close
  end, { expr = true, silent = true })
end

-- Delete both sides of an empty pair on Backspace
vim.keymap.set("i", "<BS>", function()
  if is_editable() then
    local before, after = cursor_context()
    local prev = before:sub(-1)
    local next_char = after:sub(1, 1)
    if prev ~= "" and pairs_map[prev] == next_char then
      return close_pum() .. "<BS><Del>"
    end
  end
  return "<BS>"
end, { expr = true, silent = true })

-- Completion-aware Enter + bracket block expansion (no mode-switch)
vim.keymap.set("i", "<CR>", function()
  local prefix = ""
  if vim.fn.pumvisible() == 1 then
    if vim.fn.complete_info({ "selected" }).selected ~= -1 then
      return "<C-y>"
    end
    prefix = "<C-e>"
  end

  if is_editable() then
    local before, after = cursor_context()
    local prev = before:sub(-1)
    local next_char = after:sub(1, 1)
    if prev ~= "" and expand_pairs[prev] == next_char then
      vim.schedule(function()
        local row = vim.api.nvim_win_get_cursor(0)[1]
        local indent = vim.api.nvim_get_current_line():match("^%s*") or ""
        local step = string.rep(" ", vim.fn.shiftwidth())
        vim.api.nvim_buf_set_lines(0, row - 1, row, true, {
          before,
          indent .. step,
          indent .. after,
        })
        vim.api.nvim_win_set_cursor(0, { row + 1, #indent + #step })
      end)
      return prefix
    end
  end

  return prefix .. "<CR>"
end, { expr = true, silent = true })
