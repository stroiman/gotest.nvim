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
--- @field Module? GoListModule

--- @class GoListModule
--- @field Path string
--- @field Dir? string

--- @class Package
--- @field import_path string
--- @field dir? string
--- @field module_dir? string Root directory of the package's module
--- @field package test_deps? {[string]: true} Deps of the package's test binary; nil if it has no tests
--- @field package graph Graph
local Package = {}
Package.__index = Package

--- @return boolean
function Package:has_tests()
  return self.test_deps ~= nil
end

--- The package's directory relative to its module root, as passed to
--- `go test` from the module root, e.g. "./calc", or "." for the root package.
--- @return string? nil if the directory or module is unknown
function Package:relative_path()
  local dir, module_dir = self.dir, self.module_dir
  if not dir or not module_dir then
    return nil
  end
  if dir == module_dir then
    return "."
  end
  local prefix = module_dir .. "/"
  if dir:sub(1, #prefix) ~= prefix then
    return nil
  end
  return "./" .. dir:sub(#prefix + 1)
end

--- Finds the packages whose tests depend on this package, directly or
--- indirectly, including this package if it has tests.
--- @return Package[] Sorted by import path; empty if no tests are affected
function Package:affected_tests()
  local result = {}
  for _, pkg in pairs(self.graph.packages) do
    if pkg.test_deps and pkg.test_deps[self.import_path] then
      table.insert(result, pkg)
    end
  end
  table.sort(result, function(a, b)
    return a.import_path < b.import_path
  end)
  return result
end

--- @class Graph
--- @field package packages {[string]: Package} Import path -> package
--- @field private dirs {[string]: Package} Directory -> package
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
  return setmetatable({ packages = {}, dirs = {} }, Graph)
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
    local pkg = self:get_package(record.ImportPath:sub(1, -#TEST_SUFFIX - 1))
    local deps = { [pkg.import_path] = true }
    for _, dep in ipairs(record.Deps or {}) do
      deps[strip_variant(dep)] = true
    end
    pkg.test_deps = deps
  elseif not is_variant(record) then
    local pkg = self:get_package(record.ImportPath)
    if pkg.dir and pkg.dir ~= record.Dir then
      self.dirs[pkg.dir] = nil
    end
    pkg.dir = record.Dir
    pkg.module_dir = record.Module and record.Module.Dir
    if record.Dir then
      self.dirs[record.Dir] = pkg
    end
  end
end

--- @param import_path string
--- @return Package
--- @private
function Graph:get_package(import_path)
  local pkg = self.packages[import_path]
  if not pkg then
    pkg = setmetatable({ import_path = import_path, graph = self }, Package)
    self.packages[import_path] = pkg
  end
  return pkg
end

--- @param text string Output of `go list -test -json ./...`
--- @return Graph
function Graph.from_go_list(text)
  return Graph.from_records(Graph.parse_go_list(text))
end

--- @param dir string Absolute directory
--- @return Package? nil if the directory isn't a package in the module
function Graph:package_for_dir(dir)
  return self.dirs[dir]
end

--- @param file string Absolute path of a file, e.g., a saved file
--- @return Package? nil if the file isn't in a package in the module
function Graph:package_for_file(file)
  return self:package_for_dir(vim.fs.dirname(file))
end

return Graph
