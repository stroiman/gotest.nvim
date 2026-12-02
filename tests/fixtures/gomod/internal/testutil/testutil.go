// Package testutil is only imported by tests.
package testutil

import "testing"

func Equal(t *testing.T, want, got int) {
	t.Helper()
	if want != got {
		t.Errorf("want %d, got %d", want, got)
	}
}
