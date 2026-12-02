--- Dependency graph of a Go module, built from `go list -test -json ./...`.
---
--- For each package with tests, `go list -test` emits a record for the test
--- binary, `<package>.test`, whose `Deps` include the package itself, test-only
--- imports, and transitive dependencies. Packages recompiled for the test binary
--- have a suffix, e.g. `example-app/calc [example-app/calc.test]`.

--- @class GoListRecord
--- @field ImportPath string
--- @field Name string
--- @field Dir? string
--- @field ForTest? string
--- @field Deps? string[]

--- @class Graph
--- @field private dirs {[string]: string} Directory -> import path
--- @field private test_deps {[string]: {[string]: true}} Package with tests -> its test binary's deps
local Graph = {}
Graph.__index = Graph

local TEST_SUFFIX = ".test"

--- Removes the variant suffix, e.g., "pkg [pkg.test]" -> "pkg"
--- @param import_path string
--- @return string
local function strip_variant(import_path)
  return (import_path:gsub(" %[.*%]$", ""))
end

--- @param record GoListRecord
local function is_variant(record)
  return (record.ForTest or "") ~= "" or record.ImportPath:find(" [", 1, true) ~= nil
end

--- @param text string
--- @param suffix string
local function ends_with(text, suffix)
  return #text >= #suffix and text:sub(-#suffix) == suffix
end

--- @param record GoListRecord
local function is_test_binary(record)
  return record.Name == "main" and ends_with(record.ImportPath, TEST_SUFFIX)
end

--- Parses `go list -json` output: a sequence of JSON objects, not an array.
--- @param text string
--- @return GoListRecord[]
function Graph.parse_go_list(text)
  local records = {}
  local current = {}
  for line in vim.gsplit(text, "\n", { plain = true }) do
    if #current > 0 or line ~= "" then
      table.insert(current, line)
    end
    if line == "}" then
      table.insert(records, vim.json.decode(table.concat(current, "\n")))
      current = {}
    end
  end
  if #current > 0 then
    error("Incomplete output from go list: " .. table.concat(current, "\n"))
  end
  return records
end

--- @return Graph
function Graph.new()
  return setmetatable({ dirs = {}, test_deps = {} }, Graph)
end

--- @param records GoListRecord[] Records from `go list -test -json ./...`
--- @return Graph
function Graph.from_records(records)
  local self = Graph.new()
  for _, record in ipairs(records) do
    self:visit_record(record)
  end
  return self
end

--- Adds a record to the graph, replacing what was known from an earlier
--- record with the same import path. Records can be visited in any order.
--- @param record GoListRecord
function Graph:visit_record(record)
  if is_test_binary(record) then
    local pkg = record.ImportPath:sub(1, -#TEST_SUFFIX - 1)
    local deps = { [pkg] = true }
    for _, dep in ipairs(record.Deps or {}) do
      deps[strip_variant(dep)] = true
    end
    self.test_deps[pkg] = deps
  elseif not is_variant(record) and record.Dir then
    self.dirs[record.Dir] = record.ImportPath
  end
end

--- @param text string Output of `go list -test -json ./...`
--- @return Graph
function Graph.from_go_list(text)
  return Graph.from_records(Graph.parse_go_list(text))
end

--- @param dir string Absolute directory, e.g., of a saved file
--- @return string? import_path nil if the directory isn't a package in the module
function Graph:package_for_dir(dir)
  return self.dirs[dir]
end

--- Finds the packages whose tests depend on a package, directly or
--- indirectly, including the package itself if it has tests.
--- @param import_path string
--- @return string[] import_paths Sorted; empty if no tests are affected
function Graph:affected_tests(import_path)
  local result = {}
  for pkg, deps in pairs(self.test_deps) do
    if deps[import_path] then
      table.insert(result, pkg)
    end
  end
  table.sort(result)
  return result
end

return Graph
