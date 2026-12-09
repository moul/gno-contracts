// PKGPATH: gno.land/r/moul/main
package main

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// Frozen means nobody, the owner included.
func main(cur realm) {
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.Freeze(cross(cur))
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.Set(cross(cur), "", testutils.TestAddress("bob"), 50)
}

// Error:
// lineage: frozen, nobody writes
