-- lua/go_sql/utils.lua
local M = {}

--- Finds the Treesitter node under the cursor and checks if it's a raw string literal.
--- @return userdata|nil node The Treesitter node if found, otherwise nil.
function M.get_sql_node_at_cursor()
  local bufnr = vim.api.nvim_get_current_buf()
  local parser = vim.treesitter.get_parser(bufnr, "go")
  if not parser then return nil end

  local node = vim.treesitter.get_node({ bufnr = bufnr, lang = "go" }) -- Get node at cursor
  if not node then return nil end

  -- In Go, backtick strings are 'raw_string_literal'
  if vim.treesitter.get_node_type(node) == "raw_string_literal" then
    return node
  end

  return nil
end

--- Extracts and cleans the SQL text from a Treesitter node.
--- @param node userdata The Treesitter node for a 'raw_string_literal'.
--- @return string sql The extracted SQL content.
function M.extract_sql(node)
  if not node then return "" end

  local text = vim.treesitter.get_node_text(node, 0)

  -- Remove the backticks from the start and end of the string
  return text:sub(2, -2)
end

return M
