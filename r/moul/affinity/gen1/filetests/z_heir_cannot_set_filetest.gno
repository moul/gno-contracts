// PKGPATH: gno.land/r/moul/main
package main

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// The heir's powers are free and migrate. Setting a value is not one of them.
func main(cur realm) {
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.Pause(cross(cur), "gno.land/r/moul/main")
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/main"))
	gen1.Set(cross(cur), "", testutils.TestAddress("bob"), 50)
}

// Error:
// lineage: paused, writes are refused (heir: gno.land/r/moul/main)
