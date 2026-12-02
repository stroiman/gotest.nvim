local Graph = require("gotest.analyzer.graph")

--- A single `go test` process: the packages to test in one module.
--- @class TestInvocation
--- @field module_dir string Working directory for `go test`
--- @field packages string[] Relative to module_dir, e.g. { ".", "./calc" }

--- @class AnalyzerDeps
--- @field find_module fun(dir: string): string? Root directory of the module containing dir
--- @field list_packages fun(module_dir: string, on_done: fun(err: string?, output: string?)) Runs `go list -test -json=ImportPath,Name,Dir,ForTest,Deps,Module ./...` in module_dir

--- @class AnalyzerOptions
--- @field on_error? fun(err: string) Called when a module can't be analysed

--- @class AnalyzerModule
--- @field graph? Graph nil until the module has been analysed
--- @field loading boolean

--- @class Analyzer
--- @field private deps AnalyzerDeps
--- @field private opts AnalyzerOptions
--- @field private modules {[string]: AnalyzerModule} Module directory -> module
local Analyzer = {}
Analyzer.__index = Analyzer

--- @param deps AnalyzerDeps
--- @param opts? AnalyzerOptions
--- @return Analyzer
function Analyzer.new(deps, opts)
  return setmetatable({ deps = deps, opts = opts or {}, modules = {} }, Analyzer)
end

--- @param file string
--- @return string?
--- @private
function Analyzer:module_dir(file)
  return self.deps.find_module(vim.fs.dirname(file))
end

--- @param module_dir string
--- @private
function Analyzer:analyse(module_dir)
  local module = self.modules[module_dir]
  if not module then
    module = { loading = false }
    self.modules[module_dir] = module
  end
  module.loading = true
  local function report(err)
    if self.opts.on_error then
      self.opts.on_error(err)
    end
  end
  self.deps.list_packages(module_dir, function(err, output)
    module.loading = false
    if err then
      return report(err)
    end
    local ok, graph = pcall(Graph.from_go_list, output or "")
    if not ok then
      return report(graph)
    end
    module.graph = graph
  end)
end

--- Analyses the module containing the file, unless it is already analysed or
--- being analysed.
--- @param file string
function Analyzer:load(file)
  local module_dir = self:module_dir(file)
  if not module_dir then
    return
  end
  local module = self.modules[module_dir]
  if module and (module.graph or module.loading) then
    return
  end
  self:analyse(module_dir)
end

--- Analyses the module containing the file again. Until done, the previous
--- analysis is used.
--- @param file string
function Analyzer:reload(file)
  local module_dir = self:module_dir(file)
  if module_dir then
    self:analyse(module_dir)
  end
end

--- Analyses all known modules again, e.g., after files changed outside Neovim.
function Analyzer:reload_all()
  for module_dir in pairs(self.modules) do
    self:analyse(module_dir)
  end
end

--- @param packages Package[]
--- @return TestInvocation[]
local function to_invocations(packages)
  --- @type {[string]: TestInvocation}
  local by_module = {}
  for _, pkg in ipairs(packages) do
    local path = pkg:relative_path()
    if path then
      local invocation = by_module[pkg.module_dir]
      if not invocation then
        invocation = { module_dir = pkg.module_dir, packages = {} }
        by_module[pkg.module_dir] = invocation
      end
      table.insert(invocation.packages, path)
    end
  end

  local result = vim.tbl_values(by_module)
  table.sort(result, function(a, b)
    return a.module_dir < b.module_dir
  end)
  for _, invocation in ipairs(result) do
    table.sort(invocation.packages)
  end
  return result
end

--- Finds the tests affected by a change to a file, from the current analysis.
--- A test file always runs the tests of its own package.
--- @param file string
--- @return TestInvocation[]? nil if the file's package isn't known (yet)
function Analyzer:affected_tests(file)
  local module_dir = self:module_dir(file)
  local module = module_dir and self.modules[module_dir]
  local pkg = module and module.graph and module.graph:package_for_file(file)
  if not pkg then
    return nil
  end

  local packages = pkg:affected_tests()
  if file:match("_test%.go$") and not vim.tbl_contains(packages, pkg) then
    table.insert(packages, pkg)
  end
  return to_invocations(packages)
end

return Analyzer
