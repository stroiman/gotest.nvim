local Analyzer = require("gotest.analyzer.service")

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/fixtures"

--- @return string
local function read_fixture()
  return table.concat(vim.fn.readfile(fixtures .. "/go_list_test.json"), "\n") .. "\n"
end

--- The recorded go list output, without the record for one import path.
--- @param import_path string
--- @return string
local function fixture_without(import_path)
  --- @type string[]
  local objects = {}
  for object in read_fixture():gmatch("{\n.-\n}\n") do
    if not object:find('"ImportPath": "' .. import_path .. '"', 1, true) then
      table.insert(objects, object)
    end
  end
  return table.concat(objects)
end

--- @class ListPackagesCall
--- @field module_dir string
--- @field on_done fun(err: string?, output: string?)

describe("Analyzer", function()
  --- @type Analyzer
  local analyzer
  --- @type ListPackagesCall[]
  local calls
  --- @type string[]
  local errors

  --- Completes the go list call with the given index.
  --- @param index integer
  --- @param err string?
  --- @param output string?
  local function complete(index, err, output)
    calls[index].on_done(err, output)
  end

  before_each(function()
    calls = {}
    errors = {}
    analyzer = Analyzer.new({
      find_module = function(dir)
        for _, module_dir in ipairs({ "/work/example-app", "/work/other-app" }) do
          if dir == module_dir or vim.startswith(dir, module_dir .. "/") then
            return module_dir
          end
        end
      end,
      list_packages = function(module_dir, on_done)
        table.insert(calls, { module_dir = module_dir, on_done = on_done })
      end,
    }, {
      on_error = function(err)
        table.insert(errors, err)
      end,
    })
  end)

  describe("load", function()
    it("lists the packages of the file's module", function()
      analyzer:load("/work/example-app/calc/calc.go")

      assert.are.equal(1, #calls)
      assert.are.equal("/work/example-app", calls[1].module_dir)
    end)

    it("doesn't list a module that is being, or has been, analysed", function()
      analyzer:load("/work/example-app/calc/calc.go")
      analyzer:load("/work/example-app/api/api.go")
      complete(1, nil, read_fixture())
      analyzer:load("/work/example-app/store/store.go")

      assert.are.equal(1, #calls)
    end)

    it("lists a module again if analysing it failed", function()
      analyzer:load("/work/example-app/calc/calc.go")
      complete(1, "go: command not found")
      analyzer:load("/work/example-app/calc/calc.go")

      assert.are.same({ "go: command not found" }, errors)
      assert.are.equal(2, #calls)
    end)

    it("does nothing for a file outside a module", function()
      analyzer:load("/work/notes/main.go")

      assert.are.equal(0, #calls)
    end)
  end)

  describe("affected_tests", function()
    it("is nil until the module has been analysed", function()
      analyzer:load("/work/example-app/calc/calc.go")

      assert.is_nil(analyzer:affected_tests("/work/example-app/calc/calc.go"))
    end)

    it("finds the affected packages, relative to the module", function()
      analyzer:load("/work/example-app/calc/calc.go")
      complete(1, nil, read_fixture())

      assert.are.same(
        { { module_dir = "/work/example-app", packages = { "./api", "./calc" } } },
        analyzer:affected_tests("/work/example-app/calc/calc.go")
      )
    end)

    it("is empty when no tests are affected", function()
      analyzer:load("/work/example-app/cmd/app/main.go")
      complete(1, nil, read_fixture())

      assert.are.same({}, analyzer:affected_tests("/work/example-app/cmd/app/main.go"))
    end)

    it("includes the package of a test file, even if not known to have tests", function()
      analyzer:load("/work/example-app/store/store.go")
      complete(1, nil, read_fixture())

      assert.are.same(
        { { module_dir = "/work/example-app", packages = { "./api", "./store" } } },
        analyzer:affected_tests("/work/example-app/store/store_test.go")
      )
    end)

    it("is nil for a package that isn't known", function()
      analyzer:load("/work/example-app/calc/calc.go")
      complete(1, nil, read_fixture())

      assert.is_nil(analyzer:affected_tests("/work/example-app/report/report.go"))
    end)

    it("is nil for a file outside a module", function()
      assert.is_nil(analyzer:affected_tests("/work/notes/main.go"))
    end)

    it("is nil if go list output can't be parsed", function()
      analyzer:load("/work/example-app/calc/calc.go")
      complete(1, nil, "{")

      assert.are.equal(1, #errors)
      assert.is_nil(analyzer:affected_tests("/work/example-app/calc/calc.go"))
    end)
  end)

  describe("reload", function()
    it("uses the previous analysis until the new one is done", function()
      analyzer:load("/work/example-app/calc/calc.go")
      complete(1, nil, read_fixture())

      analyzer:reload("/work/example-app/calc/calc.go")
      local before = analyzer:affected_tests("/work/example-app/calc/calc.go")
      complete(2, nil, fixture_without("example-app/api.test"))
      local after = analyzer:affected_tests("/work/example-app/calc/calc.go")

      assert.are.same({ { module_dir = "/work/example-app", packages = { "./api", "./calc" } } }, before)
      assert.are.same({ { module_dir = "/work/example-app", packages = { "./calc" } } }, after)
    end)

    it("keeps the previous analysis if the new one fails", function()
      analyzer:load("/work/example-app/calc/calc.go")
      complete(1, nil, read_fixture())

      analyzer:reload("/work/example-app/calc/calc.go")
      complete(2, "go: build constraints exclude all Go files")

      assert.are.same(
        { { module_dir = "/work/example-app", packages = { "./api", "./calc" } } },
        analyzer:affected_tests("/work/example-app/calc/calc.go")
      )
    end)
  end)

  describe("reload_all", function()
    it("lists all known modules again", function()
      analyzer:load("/work/example-app/calc/calc.go")
      analyzer:load("/work/other-app/main.go")
      complete(1, nil, read_fixture())
      complete(2, nil, "")

      analyzer:reload_all()

      local reloaded = { calls[3].module_dir, calls[4].module_dir }
      table.sort(reloaded)
      assert.are.same({ "/work/example-app", "/work/other-app" }, reloaded)
    end)
  end)
end)
