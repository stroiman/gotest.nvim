local Graph = require("gotest.analyzer.graph")

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/fixtures"

-- Regenerate in tests/fixtures/gomod with:
--   go list -test -json=ImportPath,Name,Dir,ForTest,Deps ./... | sed "s|$PWD|/work/example-app|g" > ../go_list_test.json
local function read_fixture()
  return table.concat(vim.fn.readfile(fixtures .. "/go_list_test.json"), "\n")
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
  local graph

  before_each(function()
    graph = Graph.from_go_list(read_fixture())
  end)

  describe("package_for_dir", function()
    it("finds the package in a directory", function()
      assert.are.equal("example-app/calc", graph:package_for_dir("/work/example-app/calc").import_path)
      assert.are.equal("example-app/cmd/app", graph:package_for_dir("/work/example-app/cmd/app").import_path)
    end)

    it("finds the package, not its test variants, in a directory with external tests", function()
      assert.are.equal("example-app/api", graph:package_for_dir("/work/example-app/api").import_path)
    end)

    it("returns nil for a directory outside the module", function()
      assert.is_nil(graph:package_for_dir("/work/other"))
    end)
  end)

  describe("package_for_file", function()
    it("finds the package of a file", function()
      assert.are.equal("example-app/calc", graph:package_for_file("/work/example-app/calc/calc_test.go").import_path)
    end)

    it("returns nil for a file outside the module", function()
      assert.is_nil(graph:package_for_file("/work/other/main.go"))
    end)
  end)

  describe("Package", function()
    describe("has_tests", function()
      it("is true for a package with tests", function()
        assert.is_true(graph:package_for_dir("/work/example-app/calc"):has_tests())
        assert.is_true(graph:package_for_dir("/work/example-app/api"):has_tests())
      end)

      it("is false for a package without tests", function()
        assert.is_false(graph:package_for_dir("/work/example-app/store"):has_tests())
      end)
    end)

    describe("affected_tests", function()
      it("includes the package's own tests, in the same package", function()
        local calc = graph:package_for_dir("/work/example-app/calc")
        assert.are.same({ "example-app/api", "example-app/calc" }, calc:affected_tests())
      end)

      it("includes the package's own tests, in an external test package", function()
        local api = graph:package_for_dir("/work/example-app/api")
        assert.are.same({ "example-app/api" }, api:affected_tests())
      end)

      it("includes tests that depend on the package indirectly", function()
        local calc = graph:package_for_dir("/work/example-app/calc")
        assert.is_true(vim.tbl_contains(calc:affected_tests(), "example-app/api"))
      end)

      it("includes dependees' tests for a package without tests", function()
        local store = graph:package_for_dir("/work/example-app/store")
        assert.are.same({ "example-app/api" }, store:affected_tests())
      end)

      it("includes tests where only the test code imports the package", function()
        local testutil = graph:package_for_dir("/work/example-app/internal/testutil")
        assert.are.same({ "example-app/api" }, testutil:affected_tests())
      end)

      it("is empty for a package that has no tests and is not imported", function()
        local app = graph:package_for_dir("/work/example-app/cmd/app")
        assert.are.same({}, app:affected_tests())
      end)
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
        local expected = graph:package_for_dir(dir)
        local actual = reversed:package_for_dir(dir)
        assert.are.equal(expected.import_path, actual.import_path)
        assert.are.same(expected:affected_tests(), actual:affected_tests())
      end
    end)

    it("replaces a package's test dependencies when visited again", function()
      graph:visit_record({
        ImportPath = "example-app/api.test",
        Name = "main",
        Dir = "/work/example-app/api",
        Deps = { "example-app/api", "example-app/store", "example-app/calc", "testing" },
      })

      assert.are.same({}, graph:package_for_dir("/work/example-app/internal/testutil"):affected_tests())
      assert.are.same({ "example-app/api" }, graph:package_for_dir("/work/example-app/store"):affected_tests())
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

      local report = graph:package_for_dir("/work/example-app/report")
      assert.is_true(report:has_tests())
      assert.are.same(
        { "example-app/api", "example-app/calc", "example-app/report" },
        graph:package_for_dir("/work/example-app/calc"):affected_tests()
      )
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
end)
