local Job = require("plenary.job")
local M = {}

local function collect_sql_blocks(lines)
  local blocks = {}
  local inside = false
  local block_lines = {}
  local start_row, prefix, indent

  for i, line in ipairs(lines) do
    local first_tick = line:find("`")
    if first_tick then
      if not inside then
        local second_tick = line:find("`", first_tick + 1)
        if second_tick then
          local pre = line:sub(1, first_tick - 1)
          local inner = line:sub(first_tick + 1, second_tick - 1)
          local suf = line:sub(second_tick + 1)
          table.insert(blocks, {
            start_row = i - 1,
            end_row = i - 1,
            indent = pre:match("^(%s*)") or "",
            prefix = pre,
            suffix = suf,
            sql = inner,
          })
        else
          inside = true
          start_row = i - 1
          prefix = line:sub(1, first_tick - 1)
          indent = prefix:match("^(%s*)") or ""
          local after = line:sub(first_tick + 1)
          if after ~= "" then table.insert(block_lines, after) end
        end
      else
        inside = false
        local before_close = line:sub(1, first_tick - 1)
        if before_close ~= "" then table.insert(block_lines, before_close) end
        local suf = line:sub(first_tick + 1)
        table.insert(blocks, {
          start_row = start_row,
          end_row = i - 1,
          indent = indent or "",
          prefix = prefix or "",
          suffix = suf,
          sql = table.concat(block_lines, "\n"),
        })
        block_lines = {}
        start_row = nil
        prefix = nil
        indent = nil
      end
    else
      if inside then
        table.insert(block_lines, line)
      end
    end
  end

  return blocks
end

-- Run pg_format on a SQL string
local function format_sql(sql)
  if sql:match("^%s*$") then
    return sql, nil
  end

  local out, err = {}, {}
  Job:new({
    command = "pg_format",
    args = { "-" },
    writer = sql,
    on_stdout = function(_, line) table.insert(out, line) end,
    on_stderr = function(_, line) table.insert(err, line) end,
  }):sync()

  if #out == 0 then
    return nil, (#err > 0 and table.concat(err, "\n")) or "pg_format returned empty result"
  end
  return table.concat(out, "\n"), nil
end

-- Format all SQL blocks in the current buffer
function M.format_go_sql()
  local bufnr = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local blocks = collect_sql_blocks(lines)

  if #blocks == 0 then
    return
  end

  for _, b in ipairs(blocks) do
    local formatted, err = format_sql(b.sql)
    if not formatted then
      vim.api.nvim_err_writeln(
        string.format("[ERROR] SQL block at lines %d-%d: %s", b.start_row + 1, b.end_row + 1, err)
      )
    else
      local formatted_lines = vim.split(formatted, "\n", true)
      local final_lines = {}

      table.insert(final_lines, b.prefix .. "`")

      local sql_indent = b.indent .. "  "
      for _, l in ipairs(formatted_lines) do
        table.insert(final_lines, sql_indent .. l:gsub("%s*$", ""))
      end

      if b.suffix:match("^%s*%)") then
        table.insert(final_lines, b.indent .. b.suffix)
      else
        table.insert(final_lines, b.indent .. "`" .. b.suffix)
      end

      vim.api.nvim_buf_set_lines(bufnr, b.start_row, b.end_row + 1, false, final_lines)
    end
  end
end

return M
