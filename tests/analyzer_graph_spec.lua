local Graph = require("gotest.analyzer.graph")

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/fixtures"

-- Regenerate in tests/fixtures/gomod with:
--   go list -test -json=ImportPath,Name,Dir,ForTest,Deps,Module ./... | sed "s|$PWD|/work/example-app|g" > ../go_list_test.json
--- @return string
local function read_fixture()
  return table.concat(vim.fn.readfile(fixtures .. "/go_list_test.json"), "\n")
end

--- @param packages Package[]
local function import_paths(packages)
  return vim.tbl_map(function(pkg)
    return pkg.import_path
  end, packages)
end

describe("Graph.parse_go_list", function()
  it("parses a sequence of JSON objects", function()
    local text = [[{
  "ImportPath": "example.com/a",
  "Module": { "Path": "example.com" }
}
{
  "ImportPath": "example.com/b"
}]]

    local records = Graph.parse_go_list(text)

    assert.are.same({
      { ImportPath = "example.com/a", Module = { Path = "example.com" } },
      { ImportPath = "example.com/b" },
    }, records)
  end)

  it("returns no records for empty output", function()
    assert.are.same({}, Graph.parse_go_list(""))
  end)

  it("raises an error on incomplete output", function()
    assert.has_error(function()
      Graph.parse_go_list([[{
  "ImportPath": "example.com/a",]])
    end)
  end)

  it("parses the recorded go list output", function()
    assert.are.equal(9, #Graph.parse_go_list(read_fixture()))
  end)
end)

describe("Graph", function()
  --- @type Graph
  local graph

  before_each(function()
    graph = Graph.from_go_list(read_fixture())
  end)

  describe("package_for_dir", function()
    it("finds a package with tests in the same package", function()
      local calc = assert(graph:package_for_dir("/work/example-app/calc"))

      assert.are.equal("example-app/calc", calc.import_path)
      assert.are.equal("./calc", calc:relative_path())
      assert.is_true(calc:has_tests())
      assert.are.same({ "example-app/api", "example-app/calc" }, import_paths(calc:affected_tests()))
    end)

    it("finds a package with tests in an external test package", function()
      local api = assert(graph:package_for_dir("/work/example-app/api"))

      assert.are.equal("example-app/api", api.import_path)
      assert.are.equal("./api", api:relative_path())
      assert.is_true(api:has_tests())
      assert.are.same({ "example-app/api" }, import_paths(api:affected_tests()))
    end)

    it("finds a package without tests, imported by a package with tests", function()
      local store = assert(graph:package_for_dir("/work/example-app/store"))

      assert.are.equal("example-app/store", store.import_path)
      assert.are.equal("./store", store:relative_path())
      assert.is_false(store:has_tests())
      assert.are.same({ "example-app/api" }, import_paths(store:affected_tests()))
    end)

    it("finds a package only imported by test code", function()
      local testutil = assert(graph:package_for_dir("/work/example-app/internal/testutil"))

      assert.are.equal("example-app/internal/testutil", testutil.import_path)
      assert.are.equal("./internal/testutil", testutil:relative_path())
      assert.is_false(testutil:has_tests())
      assert.are.same({ "example-app/api" }, import_paths(testutil:affected_tests()))
    end)

    it("finds a package without tests that is not imported", function()
      local app = assert(graph:package_for_dir("/work/example-app/cmd/app"))

      assert.are.equal("example-app/cmd/app", app.import_path)
      assert.are.equal("./cmd/app", app:relative_path())
      assert.is_false(app:has_tests())
      assert.are.same({}, import_paths(app:affected_tests()))
    end)

    it("returns nil for a directory outside the module", function()
      assert.is_nil(graph:package_for_dir("/work/other"))
    end)
  end)

  describe("package_for_file", function()
    it("finds the package of the file's directory", function()
      local calc = assert(graph:package_for_dir("/work/example-app/calc"))

      assert.are.equal(calc, graph:package_for_file("/work/example-app/calc/calc_test.go"))
    end)

    it("returns nil for a file outside the module", function()
      assert.is_nil(graph:package_for_file("/work/other/main.go"))
    end)
  end)

  describe("visit_record", function()
    it("gives the same result regardless of record order", function()
      local reversed = Graph.from_records(vim.fn.reverse(Graph.parse_go_list(read_fixture())))

      for _, dir in ipairs({
        "/work/example-app/api",
        "/work/example-app/calc",
        "/work/example-app/cmd/app",
        "/work/example-app/internal/testutil",
        "/work/example-app/store",
      }) do
        local expected = assert(graph:package_for_dir(dir))
        local actual = assert(reversed:package_for_dir(dir))
        assert.are.equal(expected.import_path, actual.import_path)
        assert.are.same(import_paths(expected:affected_tests()), import_paths(actual:affected_tests()))
      end
    end)

    it("replaces a package's test dependencies when visited again", function()
      graph:visit_record({
        ImportPath = "example-app/api.test",
        Name = "main",
        Dir = "/work/example-app/api",
        Deps = { "example-app/api", "example-app/store", "example-app/calc", "testing" },
      })

      local testutil = assert(graph:package_for_dir("/work/example-app/internal/testutil"))
      local store = assert(graph:package_for_dir("/work/example-app/store"))

      assert.are.same({}, import_paths(testutil:affected_tests()))
      assert.are.same({ "example-app/api" }, import_paths(store:affected_tests()))
    end)

    it("adds a package that wasn't known", function()
      graph:visit_record({
        ImportPath = "example-app/report",
        Name = "report",
        Dir = "/work/example-app/report",
        Deps = { "example-app/calc" },
      })
      graph:visit_record({
        ImportPath = "example-app/report.test",
        Name = "main",
        Dir = "/work/example-app/report",
        Deps = { "example-app/report [example-app/report.test]", "example-app/calc", "testing" },
      })

      local report = assert(graph:package_for_dir("/work/example-app/report"))
      local calc = assert(graph:package_for_dir("/work/example-app/calc"))

      assert.is_true(report:has_tests())
      assert.are.same({ "example-app/api", "example-app/calc", "example-app/report" }, import_paths(calc:affected_tests()))
    end)

    it("moves a package that was visited with a new directory", function()
      graph:visit_record({
        ImportPath = "example-app/store",
        Name = "store",
        Dir = "/work/example-app/internal/store",
        Deps = { "example-app/calc" },
      })

      assert.is_nil(graph:package_for_dir("/work/example-app/store"))
      assert.are.equal("example-app/store", graph:package_for_dir("/work/example-app/internal/store").import_path)
    end)
  end)

  describe("relative_path", function()
    it("is '.' for the module's root package", function()
      graph:visit_record({
        ImportPath = "example-app",
        Name = "app",
        Dir = "/work/example-app",
        Module = { Path = "example-app", Dir = "/work/example-app" },
      })

      assert.are.equal(".", graph:package_for_dir("/work/example-app"):relative_path())
    end)

    it("is nil when the module is unknown", function()
      graph:visit_record({ ImportPath = "example-app/calc", Name = "calc", Dir = "/work/example-app/calc" })

      assert.is_nil(graph:package_for_dir("/work/example-app/calc"):relative_path())
    end)
  end)
end)
