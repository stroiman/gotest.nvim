# Dependency analyzer: open questions

Possible issues with `lua/gotest/analyzer/graph.lua`, noted for later. They are
not confirmed problems; whether they matter depends on how partial updates of
the graph end up working.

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
- A package moved to another directory keeps its old directory entry.

Possible approaches:

- An explicit method to remove a package before re-visiting its records.
- Including `TestGoFiles` and `XTestGoFiles` in the `go list` fields, so the
  plain package record tells whether the package still has tests.
