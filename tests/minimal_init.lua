-- Minimal init for running the test suite in a clean, headless Neovim.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.swapfile = false
-- Checked by the specs, which refuse to run with a full user config.
vim.g.gotest_minimal_init = true

-- Use PLENARY_DIR if set (e.g. on CI), otherwise find plenary as an opt package.
local plenary_dir = os.getenv("PLENARY_DIR")
if plenary_dir then
  vim.opt.rtp:prepend(plenary_dir)
else
  vim.cmd.packadd("plenary")
end
vim.cmd.runtime("plugin/plenary.vim")
