--- @class AnalyzerDebuggerModule
--- @field buffer integer?
--- @field win integer?
local M = {}

local win_config = {
  split = "right",
  win = -1,
  width = 80,
}

function M.create_buffer()
  if M.buffer and vim.api.nvim_buf_is_valid(M.buffer) then
    return M.buffer
  end
  M.buffer = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = M.buffer })
  return M.buffer
end

function M.create_buffer_window()
  local buffer = M.create_buffer()
  if M.win and vim.api.nvim_win_is_valid(M.win) then
    return buffer
  end
  M.win = vim.api.nvim_open_win(buffer, false, win_config)
  return buffer
end

return M
