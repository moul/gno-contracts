// PKGPATH: gno.land/r/moul/main
package main

import (
	"testing"

	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// A realm that is not the named heir cannot migrate anything. The path is
// read off the crossing frame, so there is nothing to lie about.
func main(cur realm) {
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.Pause(cross(cur), "gno.land/r/moul/affinity/gen2/v0")
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/main"))
	gen1.Migrate(cross(cur), 4)
}

// Error:
// lineage: gno.land/r/moul/main is not the heir
