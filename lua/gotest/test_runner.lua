local test_run = require("gotest.test_run")

--- @class TestRunner
--- @field currentProcess vim.SystemObj?
local TestRunner = {}

function TestRunner:new()
  local o = {}
  setmetatable(o, self)
  self.__index = self
  return o
end

function TestRunner:killCurrent()
  local tmp = self.currentProcess
  if tmp then
    self.currentProcess = nil
    tmp:kill(15)
  end
end

--- @param buffer integer
function TestRunner:run(buffer)
  -- print("BUF" .. buffer)
  --- @type string[]
  local errors = {}
  local output = test_run.OutputBuffer:new(buffer)
  local instance = test_run.new_test_run({ output_buf = output })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buffer })
  vim.api.nvim_buf_set_lines(buffer, 0, -1, false, {})

  self:killCurrent()
  vim.api.nvim_exec_autocmds("User", {
    pattern = "GoTestStart",
    data = { type = "start" },
  })
  local std_out_buffer = ""
  local std_err_buffer = ""
  self.currentProcess = vim.system({ "go", "test", "./...", "-test.short", "-json", "-vet=off" }, {
    env = { GOEXPERIMENT = "jsonv2" },
    text = true,
    stdout = function(_, chunk)
      if not chunk then
        return
      end
      local data = vim.split(chunk, "\n")
      data[1] = std_out_buffer .. data[1]
      std_out_buffer = table.remove(data)
      vim.schedule(function()
        for _, line in ipairs(data) do
          instance:process_line(line)
        end
      end)
    end,
    stderr = function(_, chunk)
      if not chunk then
        return
      end
      local data = vim.split(chunk, "\n")
      data[1] = std_err_buffer .. data[1]
      std_err_buffer = table.remove(data)
      for _, line in ipairs(data) do
        table.insert(errors, line)
      end
    end,
  }, function(out)
    self.currentProcess = nil
    local exit_code = out.code
    local success = exit_code == 0
    vim.schedule(function()
      instance:set_success(success)
      vim.api.nvim_exec_autocmds("User", {
        pattern = "GoTestDone",
        data = {
          type = "done",
          exit_code = exit_code,
          success = success,
        },
      })
    end)
  end)
end

return TestRunner
