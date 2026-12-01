package render

import (
	"testing"

	"gno.land/p/nt/uassert/v0"
	reg "gno.land/r/moul/releases/v0"
)

// The guard is only worth anything if self is this version's real path and
// the registry knows it under the project name this realm asks for.
func TestKnowsItIsTheLatest(t *testing.T) {
	uassert.Equal(t, "gno.land/r/moul/demo/render/v1", self)
	st, ok := reg.Status("render", self)
	uassert.True(t, ok, "listed in the registry")
	uassert.Equal(t, "latest", st.String())
	uassert.Equal(t, "", reg.Banner("render", self), "the latest renders no banner")
	uassert.True(t, reg.State("render", self).AllowsWrite())
}
