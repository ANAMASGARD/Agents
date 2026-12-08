package api

import (
	"maps"
	"slices"
	"testing"

	"github.com/go-chi/chi/v5"
	"github.com/stretchr/testify/require"

	"github.com/GetStream/Vision-Agents/acceleration/internal/permission"
)

// An operation made client-accessible with no entry is refused to every device, and an entry
// for an operation that is gone, or no longer client-accessible, is a permission nothing checks.
func TestEveryClientAccessibleOperationNamesItsPermissions(t *testing.T) {
	var open []string
	for _, operation := range specifiedOperations((&Server{}).newAPI(chi.NewRouter()).OpenAPI()) {
		if operation.open {
			open = append(open, operation.id)
		}
	}
	require.NotEmpty(t, open)
	require.ElementsMatch(t, open, slices.Collect(maps.Keys(permission.Operations)))
}
