-- These tests replace global state (vim.system) and write files. Running them
-- with a full user config lets other plugins (formatters, LSP) hit the fake.
assert(
  vim.g.gotest_minimal_init,
  "Run with tests/minimal_init.lua, e.g. `make test`, or "
    .. ":PlenaryBustedDirectory % {minimal_init = 'tests/minimal_init.lua'}"
)

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

-- A minimal recording of `go test -json` for a passing package.
local PASSING_OUTPUT = [[
{"Time":"2026-12-02T10:00:00.000000+01:00","Action":"start","Package":"example.com/calc"}
{"Time":"2026-12-02T10:00:00.100000+01:00","Action":"run","Package":"example.com/calc","Test":"TestAdd"}
{"Time":"2026-12-02T10:00:00.100100+01:00","Action":"output","Package":"example.com/calc","Test":"TestAdd","Output":"=== RUN   TestAdd\n"}
{"Time":"2026-12-02T10:00:00.100200+01:00","Action":"output","Package":"example.com/calc","Test":"TestAdd","Output":"--- PASS: TestAdd (0.00s)\n"}
{"Time":"2026-12-02T10:00:00.100300+01:00","Action":"pass","Package":"example.com/calc","Test":"TestAdd","Elapsed":0}
{"Time":"2026-12-02T10:00:00.100400+01:00","Action":"output","Package":"example.com/calc","Output":"PASS\n"}
{"Time":"2026-12-02T10:00:00.100500+01:00","Action":"output","Package":"example.com/calc","Output":"ok  \texample.com/calc\t0.100s\n"}
{"Time":"2026-12-02T10:00:00.100600+01:00","Action":"pass","Package":"example.com/calc","Elapsed":0.1}
]]

--- Reads a recorded `go test -json` output from the test_data folder.
local function read_recording(name)
  local lines = vim.fn.readfile(root .. "/lua/gotest/test_data/" .. name)
  -- Drop trailing blank lines; real go output never contains empty lines.
  return vim.trim(table.concat(lines, "\n")) .. "\n"
end

--- Replaces vim.system with a fake that records its arguments, and plays back
--- the given stdout/stderr and exit code asynchronously, like the real thing.
--- Output is delivered in small chunks, as a pipe would, so lines get split.
---
--- Only `go test` is faked; any other command raises an error. The returned
--- object deliberately has no `pid`: code that calls `uv.kill(pid)` on a fake
--- pid like -1 would signal every process owned by the user.
--- @param result { stdout?: string, stderr?: string, code: integer }
--- @return { cmd: string[], opts: vim.SystemOpts }[] calls
local function fake_system(result)
  local calls = {}
  local function emit(cb, data)
    if type(cb) ~= "function" then
      return
    end
    data = data or ""
    for i = 1, #data, 64 do
      cb(nil, data:sub(i, i + 63))
    end
    cb(nil, nil) -- EOF
  end
  vim.system = function(cmd, opts, on_exit)
    if cmd[1] ~= "go" or cmd[2] ~= "test" then
      error("Unexpected vim.system call in test: " .. table.concat(cmd, " "))
    end
    table.insert(calls, { cmd = cmd, opts = opts })
    vim.schedule(function()
      emit(opts.stdout, result.stdout)
      emit(opts.stderr, result.stderr)
      on_exit({ code = result.code, signal = 0 })
    end)
    return { kill = function() end, wait = function() end, is_closing = function() return true end }
  end
  return calls
end

describe("autorunner", function()
  local original_system = vim.system
  local gotest, done_event

  before_each(function()
    -- Fresh copy of the plugin for every test, as module state is global.
    for name in pairs(package.loaded) do
      if name == "gotest" or name:match("^gotest%.") then
        package.loaded[name] = nil
      end
    end
    gotest = require("gotest")
    gotest.setup()

    done_event = nil
    vim.api.nvim_create_autocmd("User", {
      pattern = "GoTestDone",
      callback = function(ev)
        done_event = ev.data
      end,
    })
  end)

  after_each(function()
    vim.system = original_system
    gotest.unload()
    vim.cmd("silent! %bwipeout!")
  end)

  --- Saves a .go file, triggering BufWritePost, and waits for the run to end.
  local function save_go_file_and_wait()
    vim.cmd.edit(vim.fn.tempname() .. "_test.go")
    vim.cmd("silent write")
    assert.is_true(
      vim.wait(1000, function()
        return done_event ~= nil
      end),
      "Timed out waiting for GoTestDone"
    )
  end

  local function output_lines()
    return vim.api.nvim_buf_get_lines(require("gotest.autorunner").buffer, 0, -1, false)
  end

  it("runs go test with the expected arguments, and reports a passing run", function()
    local calls = fake_system({ stdout = PASSING_OUTPUT, code = 0 })

    save_go_file_and_wait()

    assert.are.equal(1, #calls)
    assert.are.same({ "go", "test", "./...", "-test.short", "-json", "-vet=off" }, calls[1].cmd)
    assert.are.equal("jsonv2", calls[1].opts.env.GOEXPERIMENT)

    assert.are.same({ type = "done", exit_code = 0, success = true }, done_event)
    assert.are.equal("pass", gotest.status())
    assert.are.same({ "" }, output_lines())
  end)

  it("reports a failing run, and shows the failure output", function()
    fake_system({ stdout = read_recording("test_output"), code = 1 })

    save_go_file_and_wait()

    assert.are.same({ type = "done", exit_code = 1, success = false }, done_event)
    assert.are.equal("fail", gotest.status())

    local lines = output_lines()
    assert.is_true(vim.tbl_contains(lines, "--- FAIL: TestRegister (0.00s)"), vim.inspect(lines))

    local win = require("gotest.output_window").win
    assert.is_true(win ~= nil and vim.api.nvim_win_is_valid(win), "Output window not shown")
    assert.are.equal(require("gotest.autorunner").buffer, vim.api.nvim_win_get_buf(win))
  end)
end)
