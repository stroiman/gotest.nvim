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
      assert.are.equal("example-app/calc", graph:package_for_dir("/work/example-app/calc"))
      assert.are.equal("example-app/cmd/app", graph:package_for_dir("/work/example-app/cmd/app"))
    end)

    it("finds the package, not its test variants, in a directory with external tests", function()
      assert.are.equal("example-app/api", graph:package_for_dir("/work/example-app/api"))
    end)

    it("returns nil for a directory outside the module", function()
      assert.is_nil(graph:package_for_dir("/work/other"))
    end)
  end)

  describe("affected_tests", function()
    it("includes the package's own tests, in the same package", function()
      assert.are.same({ "example-app/api", "example-app/calc" }, graph:affected_tests("example-app/calc"))
    end)

    it("includes the package's own tests, in an external test package", function()
      assert.are.same({ "example-app/api" }, graph:affected_tests("example-app/api"))
    end)

    it("includes tests that depend on the package indirectly", function()
      assert.is_true(vim.tbl_contains(graph:affected_tests("example-app/calc"), "example-app/api"))
    end)

    it("includes dependees' tests for a package without tests", function()
      assert.are.same({ "example-app/api" }, graph:affected_tests("example-app/store"))
    end)

    it("includes tests where only the test code imports the package", function()
      assert.are.same({ "example-app/api" }, graph:affected_tests("example-app/internal/testutil"))
    end)

    it("is empty for a package that has no tests and is not imported", function()
      assert.are.same({}, graph:affected_tests("example-app/cmd/app"))
    end)

    it("is empty for an unknown package", function()
      assert.are.same({}, graph:affected_tests("example-app/unknown"))
    end)
  end)
end)
