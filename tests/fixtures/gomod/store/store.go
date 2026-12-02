// Package store has no tests, but is imported by api, making calc a
// transitive dependency of api.
package store

import "example-app/calc"

func Total() int { return calc.Add(1, 2) }
