local Job = require("plenary.job")

local DIAG_NAMESPACE = vim.api.nvim_create_namespace("go_sql_linter")
local M = {}

pcall(function()
  vim.fn.sign_define("GoSqlLinterError", { text = "", texthl = "LspDiagnosticsSignError" })
  vim.fn.sign_define("GoSqlLinterWarn", { text = "", texthl = "LspDiagnosticsSignWarning" })
  vim.fn.sign_define("GoSqlLinterInfo", { text = "", texthl = "LspDiagnosticsSignInformation" })
end)

vim.diagnostic.config({
  virtual_text = { prefix = "●", spacing = 2 },
  signs = true,
  underline = true,
  severity_sort = true,
}, DIAG_NAMESPACE)

local function detect_severity_from_code(code, msg)
  local c = (code or ""):upper()
  local m = (msg or ""):lower()

  if c == "PRS" or m:find("syntax") or m:match("unknown") then
    return vim.diagnostic.severity.ERROR
  end
  if m:find("warning") or c:match("^L") or c:match("^CP") then
    return vim.diagnostic.severity.WARN
  end
  if m:find("info") then
    return vim.diagnostic.severity.INFO
  end

  return vim.diagnostic.severity.WARN
end

local function clean_embedded_sql(sql_content)
  local lines = vim.split(sql_content, "\n", true)

  while #lines > 0 and lines[1]:match("^%s*$") do
    table.remove(lines, 1)
  end
  while #lines > 0 and lines[#lines]:match("^%s*$") do
    table.remove(lines, #lines)
  end

  if #lines == 0 then return "" end

  local min_indent = math.huge
  for _, line in ipairs(lines) do
    if not line:match("^%s*$") then
      local indent = line:match("^(%s*)"):len()
      min_indent = math.min(min_indent, indent)
    end
  end

  if min_indent > 0 and min_indent < math.huge then
    for i, line in ipairs(lines) do
      if not line:match("^%s*$") then
        lines[i] = line:sub(min_indent + 1)
      else
        lines[i] = ""
      end
    end
  end

  return table.concat(lines, "\n")
end

local function write_temp_sql(sql_content)
  local cleaned_sql = clean_embedded_sql(sql_content)
  if cleaned_sql == "" then return nil, "Empty SQL content" end

  local tmp = vim.fn.tempname() .. ".sql"
  local ok, err = pcall(function()
    vim.fn.writefile(vim.split(cleaned_sql, "\n", true), tmp, "b")
  end)
  if not ok then return nil, err end
  return tmp
end

local function remove_temp(path)
  if not path then return end
  pcall(os.remove, path)
end

local function parse_sqlfluff_json_output_str(json_str, start_row)
  local ok, decoded = pcall(vim.fn.json_decode, json_str)
  if not ok or not decoded then return nil, "json_decode failed" end

  local files = {}
  if decoded.files then
    files = decoded.files
  elseif type(decoded) == "table" and decoded.violations then
    files = { { filepath = "", violations = decoded.violations } }
  elseif type(decoded) == "table" then
    files = decoded
  end

  local diags = {}
  for _, fileobj in ipairs(files) do
    local violations = fileobj.violations or {}
    for _, v in ipairs(violations) do
      local code = v.code or v.rule_code or v.name or ""
      local msg = v.description or v.description_text or v.message or tostring(v)

      local skip_rules = {
        "LT01",
        "LT02",
        "LT12",
        "LT13",
      }

      local should_skip = false
      for _, skip_rule in ipairs(skip_rules) do
        if code == skip_rule then
          should_skip = true
          break
        end
      end

      if not should_skip then
        local line_no = tonumber(v.line_no) or tonumber(v.line) or 1
        local col = tonumber(v.line_pos) or tonumber(v.pos) or 1
        local sev = detect_severity_from_code(code, msg)
        table.insert(diags, {
          lnum = start_row + (line_no - 1),
          col = math.max((col - 1), 0),
          severity = sev,
          message = string.format("[%s] %s", code, msg),
          source = "sqlfluff",
        })
      end
    end
  end
  return diags, nil
end

function M.lint_file()
  local bufnr = vim.api.nvim_get_current_buf()
  vim.diagnostic.reset(DIAG_NAMESPACE, bufnr)

  local parser
  local ok_parser, result = pcall(vim.treesitter.get_parser, bufnr, "go")
  if ok_parser then parser = result end
  if not parser then
    vim.notify("Go Treesitter parser not ready yet, skipping SQL lint.", vim.log.levels.WARN)
    return
  end

  local parsed_ok, trees = pcall(function() return parser:parse() end)
  if not parsed_ok or not trees or not trees[1] then
    vim.notify("Failed to parse buffer with Treesitter", vim.log.levels.WARN)
    return
  end

  local root = trees[1]:root()
  if not root then
    vim.notify("Failed to get Treesitter root node", vim.log.levels.WARN)
    return
  end

  local ok_utils, utils = pcall(require, "go_sql.utils")
  if not ok_utils or not utils or type(utils.extract_sql) ~= "function" then
    vim.notify("Missing go_sql.utils.extract_sql", vim.log.levels.ERROR)
    return
  end

  local parse_query_func
  if vim.treesitter.query and vim.treesitter.query.parse then
    parse_query_func = vim.treesitter.query.parse
  elseif vim.treesitter.parse_query then
    parse_query_func = vim.treesitter.parse_query
  else
    vim.notify("Incompatible Treesitter API", vim.log.levels.ERROR)
    return
  end

  local ok_query, query = pcall(parse_query_func, "go", "(raw_string_literal) @sql")
  if not ok_query or not query then
    vim.notify("Failed to parse treesitter query for Go", vim.log.levels.ERROR)
    return
  end

  local sql_capture_id
  if query.captures then
    for id, name in ipairs(query.captures) do
      if name == "sql" then
        sql_capture_id = id
        break
      end
    end
  end
  if not sql_capture_id then
    vim.notify("Could not find @sql capture id in query", vim.log.levels.ERROR)
    return
  end

  local blocks_found = 0
  local accumulated_diags = {}

  for capture_id, node in query:iter_captures(root, bufnr, 0, -1) do
    if capture_id == sql_capture_id then
      if not node then goto continue_capture end
      local ok_range, start_row = pcall(function() return node:range() end)
      if not ok_range or not start_row then goto continue_capture end

      local ok_extract, sql_text = pcall(utils.extract_sql, node)
      if not ok_extract or not sql_text or sql_text:match("^%s*$") then goto continue_capture end

      blocks_found = blocks_found + 1

      local tmpfile, err = write_temp_sql(sql_text)
      if not tmpfile then
        vim.notify("Failed to write tmp file: " .. tostring(err), vim.log.levels.ERROR)
        goto continue_capture
      end

      local job_ok, job_or_err = pcall(function()
        return Job:new({
          command = "sqlfluff",
          args = {
            "lint",
            "--dialect", "postgres",
            "--format", "json",
            "--exclude-rules", "LT01,LT02,LT12,LT13",
            tmpfile
          },
          on_exit = vim.schedule_wrap(function(j)
            local ok_out, out_lines = pcall(function() return j:result() end)
            local stdout_text = ""
            if ok_out and out_lines and #out_lines > 0 then
              stdout_text = table.concat(out_lines, "\n")
            end

            if stdout_text and stdout_text:match("%S") then
              local diags, perr = parse_sqlfluff_json_output_str(stdout_text, start_row)
              if diags then
                for _, d in ipairs(diags) do table.insert(accumulated_diags, d) end
                vim.diagnostic.set(DIAG_NAMESPACE, bufnr, accumulated_diags, { append = false })
              end
            end

            remove_temp(tmpfile)
          end),
        })
      end)

      if job_ok and job_or_err then pcall(function() job_or_err:start() end) end
      ::continue_capture::
    end
  end

  if blocks_found > 0 then
    vim.defer_fn(function()
    end, 60)
  else
    vim.notify("No SQL (raw string) blocks found to lint.", vim.log.levels.WARN)
  end
end

return M
