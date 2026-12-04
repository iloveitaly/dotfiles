-- ~/.config/rex/plugins/nvim_buffer.lua
-- Rex plugin to open the current terminal buffer in Neovim in a popup
-- Reference: https://gist.github.com/catsby/0fd3d65ae905ee645a5e7de89b17b5df

local M = {}

function M.setup(opts)
  opts = opts or {}
  local key = opts.key or "ctrl+h>v"
  local bounds = opts.bounds or { 0.05, 0.05, 0.9, 0.9 }
  local bg_color = opts.bg_color or "#282c34"
  local default_unwrap = (opts.unwrap == true)

  rex.action({
    name = "open_buffer_in_nvim",
    title = "Open Buffer in Neovim Popup",
    description = "Open the current terminal pane's scrollback buffer in Neovim in a popup layer",
    category = "Workflows",
    keywords = "nvim neovim buffer scrollback popup editor",
    args = {
      unwrap = "boolean?",
    },
    run = function(ctx, args)
      if not ctx.block_id then
        error("open_buffer_in_nvim: no active pane", 0)
      end
      if not ctx.session_id then
        error("open_buffer_in_nvim: no active session", 0)
      end

      local unwrap = (args and args.unwrap ~= nil) and args.unwrap or default_unwrap
      local unwrap_flag = unwrap and "--unwrap" or ""

      -- Pass each command as its own `-c` flag: `:lua`, `:nnoremap`, `:vnoremap`,
      -- and `:autocmd` all consume `|` as part of their own body rather than as an Ex separator.
      local vim_cmds = {
        "lua if vim.fn.has('mac') == 0 and vim.ui and vim.ui.clipboard and vim.ui.clipboard.osc52 then vim.g.clipboard = { name = 'OSC 52', copy = { ['+'] = vim.ui.clipboard.osc52.copy('+'), ['*'] = vim.ui.clipboard.osc52.copy('*') }, paste = { ['+'] = function() return {} end, ['*'] = function() return {} end } } end",
        "set clipboard=unnamedplus",
        "setlocal buftype=nofile bufhidden=wipe nomodifiable readonly signcolumn=no nonumber norelativenumber",
        "nnoremap <silent><buffer> q <Cmd>qa!<CR>",
        "vnoremap <silent><buffer> <CR> y",
        "execute 'normal! Gzb'",
        "autocmd TextYankPost <buffer> call timer_start(30, {-> execute('qa!')})",
      }

      local nvim_c_args = {}
      for _, cmd in ipairs(vim_cmds) do
        table.insert(nvim_c_args, string.format('-c "%s"', cmd))
      end

      local shell_script = string.format(
        [=[
tmp=$(mktemp -t rex-buffer.XXXXXX) || exit 1
trap 'rm -f "$tmp"' EXIT INT TERM
rex capture -s "$1" -b "$2" --trim %s > "$tmp" || exit 1
nvim -n -i NONE %s "$tmp"
rex focus -s "$1" "$2" >/dev/null 2>&1
]=],
        unwrap_flag,
        table.concat(nvim_c_args, " ")
      )

      local layer, err = rex.session.new_layer({
        bounds = bounds,
        focus = true,
        layout = rex.layout.block({
          flavor = "com.superlogical.terminal.shell",
          label = "nvim-buffer",
          options = {
            shell = "none",
            theme = {
              background = bg_color,
            },
            command = {
              "zsh",
              "-l",
              "-c",
              shell_script,
              "rex-buffer-nvim",
              ctx.session_id,
              ctx.block_id,
            },
          },
        }),
      })

      if not layer then
        error("open_buffer_in_nvim: failed to create floating layer: " .. tostring(err), 0)
      end

      return layer
    end,
  })

  if key and key ~= false then
    rex.bind(key, "open_buffer_in_nvim")
  end
end

return M
