// PKGPATH: gno.land/r/moul/main
package main

import (
	"strings"
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// What a private commitment costs, pinned beside z_storage_filetest: one
// row, c/<scope>/<from>/<64 hex tag> -> height. `gno test -v` prints the
// storage this filetest adds: 9,175 B for nine on gno master 4c8ca19, and
// 5,045 B for one (the first row also pays the tree's root), so ~516 B per
// commitment, 51,600 ugnot. DESIGN.md quotes it.
func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")
	testing.SetRealm(testing.NewUserRealm(alice))
	for w := 1; w <= 9; w++ {
		gen1.Commit(cross(cur), "", graph.CommitTag("", alice, bob, w, graph.DirKey(strings.Repeat("ab", 32), alice, bob)))
	}
	println("v1 rows:", gen1.Rows())
}

// Output:
// v1 rows: 9
