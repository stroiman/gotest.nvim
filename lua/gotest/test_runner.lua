local analyzer = require("gotest.analyzer")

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

--- @param instance TestRun
function TestRunner:run(file, instance)
  -- print("BUF" .. buffer)
  --- @type string[]
  local errors = {}
  local dependees = analyzer.get_file_dependees(file)

  self:killCurrent()
  vim.api.nvim_exec_autocmds("User", {
    pattern = "GoTestStart",
    data = { type = "start" },
  })
  local std_out_buffer = ""
  local std_err_buffer = ""
  local cmd = { "go", "test", "-test.short", "-json", "-vet=off" } -- , "./..." }
  for _, v in ipairs(dependees) do
    cmd[#cmd + 1] = v
  end
  self.currentProcess = vim.system(cmd, {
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
