package api_test

import (
	"testing"

	"example-app/api"
	"example-app/internal/testutil"
)

func TestSum(t *testing.T) { testutil.Equal(t, 3, api.Sum()) }
