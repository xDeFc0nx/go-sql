local M = {}

function M.setup(opts)
  opts = opts or {}
  vim.api.nvim_create_user_command("GoSQLFormat", function()
    require("go_sql.formatter").format_go_sql()
  end, { desc = "Format SQL inside go stirng literal" })
  vim.api.nvim_create_user_command("GoSQLLint", function()
    require("go_sql.linter").lint_file()
  end, { desc = "Lint SQL inside go string literal" })
end

return M
