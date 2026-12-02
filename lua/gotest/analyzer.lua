local augroup = require("gotest.autogroup")
local debugger = require("gotest.analyzer_debugger")

local cache = {
  dirs = {},
  packages = {},
  modules = {},
}

function getTableKeys(tab)
  local keyset = {}
  for k, _ in pairs(tab) do
    keyset[#keyset + 1] = k
  end
  return keyset
end

--- @class Module
--- @field name string
--- @field dir string
--- @field main boolean

local M = {}

--- Get the directory for the file in a buffer
--- @param buffer integer: Buffer handle
--- @return string
local function get_buf_dir(buffer)
  local name = vim.api.nvim_buf_get_name(buffer)
  return vim.fn.fnamemodify(name, ":p:h")
end

local ensure_key = function(tbl, key)
  if not tbl[key] then
    tbl[key] = {}
  end
  return tbl[key]
end

local function startswith(text, prefix)
  return string.sub(text, 1, #prefix) == prefix
end

--- Process the dependencies of a single package
--- @parm module Module
local process_module_package = function(module, package)
  local dir = module.dir
  if package == "" then
    return
  end
  local pkg = ensure_key(cache.packages, package)
  vim.fn.jobstart({ "go", "list", "-json", package }, {
    cwd = dir,
    stdout_buffered = true,
    --- @param data string[]
    on_stdout = function(_, data)
      if not data then
        return
      end
      local json = table.concat(data, "\n")

      local parsed = vim.json.decode(json)
      local dirObj = ensure_key(cache.dirs, parsed.Dir)
      dirObj.package = package

      pkg.module = parsed.Module.Path
      if parsed.XTestGoFiles then
        pkg.has_tests = true
      end
      pkg.import_path = package:gsub("^" .. module.name, ".")
      -- pkg.deps = parsed.Deps
      -- if parsed.XTestImports then
      --   for _, imp in ipairs(parsed.XTestImports) do
      --     table.insert(pkg.deps, imp)
      --   end
      -- end
      if parsed.Deps then
        for _, dep in ipairs(parsed.Deps) do
          if dep == module.name or startswith(dep, module.name .. "/") then
            local depPkg = ensure_key(cache.packages, dep)
            local dependees = ensure_key(depPkg, "dependees")
            dependees[package] = true
          end
        end
      end
    end,
    on_exit = function(k) end,
  })
end

--- Process dependency information about all packages in a module dir
--- @param module Module: The root dir of a module
local process_module_packages = function(module)
  local dir = module.dir
  vim.fn.jobstart({ "go", "list", "./..." }, {
    cwd = dir,
    stdout_buffered = true,
    on_stdout = function(_, data)
      if data then
        for _, package in ipairs(data) do
          process_module_package(module, package)
        end
      end
    end,
  })
end

--- Given a directory, find the module that it belongs to, and process
--- dependency information in all its packages.
local init_module = function(dir)
  vim.fn.jobstart({ "go", "list", "-m", "-json" }, {
    cwd = dir,
    stdout_buffered = true,
    on_stdout = function(_, data)
      if data then
        local parsed = vim.json.decode(table.concat(data, "\n"))
        local module_name = parsed.Path
        --- @type Module
        local module = ensure_key(cache.modules, module_name)
        module.name = module_name
        module.dir = parsed.Dir
        module.main = parsed.Main
        process_module_packages(module)
      end
    end,
  })
end

--- Processes the current buffer for it's package dependencies
--- @param buffer integer: Buffer handle
local function process_buf_dependencies(buffer)
  local dir = get_buf_dir(buffer)
  if not cache.dirs[dir] then
    init_module(dir)
    return
  end
  vim.fn.jobstart({ "go", "list", "-json" }, {
    cwd = dir,
    stdout_buffered = true,
    --- @param lines string[]
    on_stdout = function(_, lines)
      if not lines then
        return
      end
      local data = table.concat(lines, "\n")
      local parsed = vim.json.decode(data)
      local package = parsed.ImportPath
      ensure_key(cache.dirs, dir).package = package
      local pkg = ensure_key(cache.packages, package)
      pkg.dir = dir
      -- pkg.deps = parsed.Deps
    end,
    on_exit = function(k) end,
  })
  vim.fn.jobstart({ "go", "list", "-test", "-json" }, {
    cwd = dir,
    stdout_buffered = true,

    --- @param lines string[]
    on_stdout = function(_, lines)
      if not lines then
        return
      end
      local data = table.concat(lines, "\n")
    end,
    on_exit = function(k) end,
  })
end

M.setup = function()
  vim.api.nvim_create_autocmd({ "BufReadPre" }, {
    group = augroup,
    pattern = "*.go",
    callback = function(event)
      local buf = event.buf
      process_buf_dependencies(buf)
    end,
  })
end

--- @param path string
function M.get_dir_dependees(path)
  if not cache.dirs or not cache.packages then
    return { "./..." }
  end
  local dir = cache.dirs[path]
  if not dir then
    return { "./..." }
  end
  local pkg = cache.packages[dir.package]
  if not pkg then
    return { "./..." }
  end

  local deps = {}
  for k, _ in pairs(pkg.dependees) do
    local dependee = cache.packages[k]
    if dependee.has_tests then
      deps[#deps + 1] = dependee.import_path
    end
  end
  return deps
  -- return getTableKeys(pkg.dependees)
end

function M.print_curr_deps()
  local dir = get_buf_dir(vim.api.nvim_get_current_buf())
  local deps = M.get_dir_dependees(dir)

  local buf = debugger.create_buffer_window()
  vim.api.nvim_buf_set_lines(buf, -1, -1, false, deps)
end

--- @param file string
function M.get_file_dependees(file)
  local dir = vim.fn.fnamemodify(file, ":p:h")
  return M.get_dir_dependees(dir)
end

M.unload = function() end

M.debug = function()
  local buf = debugger.create_buffer_window()
  local json = vim.json.encode(cache, { indent = "\t" })
  local lines = vim.split(json, "\n")
  vim.api.nvim_buf_set_lines(buf, -1, -1, false, lines)
end

return M
