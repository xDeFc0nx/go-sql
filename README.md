
# Go SQL Formatter

A Neovim plugin that formats SQL blocks inside Go code using [pg_format](https://github.com/darold/pgFormatter). It detects SQL code wrapped in backticks and automatically formats it, preserving indentation and Go code structure.

## Features

- Formats SQL blocks inside Go files (`backtick`-delimited).  
- Supports single-line and multi-line SQL blocks.  
- Preserves Go code indentation.  
- Skips empty buffers or files without SQL to avoid unnecessary warnings.  
- Provides clear error messages for invalid SQL blocks.  
- Easy integration with [conform.nvim](https://github.com/stevearc/conform.nvim) or any Neovim workflow.

## Installation

Use your favorite plugin manager, for example [packer.nvim](https://github.com/wbthomason/packer.nvim):

```lua
use {
  "xDeFc0nx/go-sql",
  config = function()
    -- Optional: keymap to format current buffer
    vim.api.nvim_set_keymap("n", "<leader>fs", "<cmd>lua require('go_sql.formatter').format_go_sql()<CR>", { noremap = true, silent = true })
  end
}
