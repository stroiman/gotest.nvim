# Dependency analyzer: open questions

Open questions about `lua/gotest/analyzer/graph.lua`, noted for later. They are
not confirmed problems; whether they matter depends on how the analyzer ends up
being used.

## Test binaries are identified by name alone

`visit_record` treats any record with `Name == "main"` and an import path ending
in `.test` as the test binary of the package without the suffix. Records can be
visited in any order, so it no longer checks that the package itself is known.

A real `main` package whose import path ends in `.test` would be misread as a
test binary.

## Nothing is ever removed from the graph

`visit_record` only adds or replaces data. Information that disappears from
`go list` output is never removed:

- A package that loses all its tests keeps its old test dependencies, as no
  `<package>.test` record arrives to replace them. Saving its dependencies
  would still run its (now non-existent) tests.
- A deleted package keeps its directory and test dependencies.

Possible approaches:

- An explicit method to remove a package before re-visiting its records.
- Including `TestGoFiles` and `XTestGoFiles` in the `go list` fields, so the
  plain package record tells whether the package still has tests.

## Multiple modules in a workspace

The graph is built from one module, but a workspace can contain several, and a
changed file can affect tests in another module. A list of affected packages is
then not enough to run the tests. Instead, the analyzer could return a list of
`TestInvocation`s, one per `go test` process:

```lua
--- @class TestInvocation
--- @field module_dir string  Working directory for `go test`
--- @field packages string[]  Relative to module_dir, e.g. { ".", "./calc" }
```

Building these is grouping the packages from `Package:affected_tests()` by
`module_dir`, and using `Package:relative_path()` as the arguments.

Not decided yet:

- With a `go.work` file, `go list` and `go test` can reach packages in all
  workspace modules from one directory, so one invocation might cover several
  modules. Modules only linked by `replace` directives do need a working
  directory each. One invocation per module works in both cases.
- `TestRunner` assumes one `go test` process per save: one `currentProcess`,
  and one `GoTestStart`/`GoTestDone` pair. With several invocations, it must
  start, cancel and report on all of them, and decide when the run as a whole
  is done, and whether it passed.

## Overlapping reloads of the same module

The module is reloaded after a save, in parallel with the test run. Two quick
saves can start two `go list` processes for the same module, and if the older
finishes last, its outdated result replaces the newer one. Possible fixes:
cancel the previous `go list` for the module, or number each reload and ignore
results from older ones.

## Partial updates need direct imports

The `Deps` of a test binary are transitive. If package `calc` starts importing a
new package, the `Deps` of every test binary that depends on `calc` change, not
just `calc.test`. Re-listing only the saved package (`go list -test ./calc`)
updates `calc`'s own records, but leaves the other test binaries' `Deps`
outdated.

So for now, a reload lists the whole module. Partial updates would require the
graph to store direct imports (`Imports`, `TestImports`, `XTestImports`) and
compute the transitive dependencies itself.
