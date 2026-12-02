// Package api has tests in an external test package (XTestGoFiles).
package api

import "example-app/store"

func Sum() int { return store.Total() }
