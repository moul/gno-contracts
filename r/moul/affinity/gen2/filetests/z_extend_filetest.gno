// PKGPATH: gno.land/r/moul/main
package main

import (
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	iface "gno.land/r/moul/affinity/examples/iface/v0"
	reader "gno.land/r/moul/affinity/examples/reader/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
	gen2 "gno.land/r/moul/affinity/gen2/v0"
)

// EXTEND: v1 is live and stays live. The owner registers v2; a user writes
// through v2; the edge is in v1, visible to a realm that only imports v1,
// and v2 adds the fields v1 lacks.
func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")
	carol := testutils.TestAddress("carol")

	println("owner set:", gen1.Owner() != "")
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.AllowExtension(cross(cur), "gno.land/r/moul/affinity/gen2/v0")

	testing.SetOriginCaller(alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	gen2.Set(cross(cur), "", bob, 80, "climbing,go")
	testing.SetOriginCaller(bob)
	testing.SetRealm(testing.NewUserRealm(bob))
	gen2.Set(cross(cur), "", alice, 70, "go")
	testing.SetOriginCaller(bob)
	testing.SetRealm(testing.NewUserRealm(bob))
	gen2.Set(cross(cur), "", carol, 90, "")
	testing.SetOriginCaller(carol)
	testing.SetRealm(testing.NewUserRealm(carol))
	gen2.Set(cross(cur), "", bob, 90, "")
	testing.SetOriginCaller(alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	gen2.SetProfile(cross(cur), "climbing,go", "hello")

	println("v1 mutual(alice,bob):", gen1.Reader().Mutual("", alice, bob))
	println("v1 state:", gen1.State(), "| v2 rows:", gen2.Rows())
	println("v2 tags:", strings.Join(gen2.Reader().Tags("", alice, bob), ","))

	// A realm that imports only v1 sees edges written through v2.
	print(reader.Render(alice.String()))

	// A realm that imports only the ABI takes either generation.
	people := []address{alice, bob, carol}
	print(iface.RenderTeams(gen1.Reader(), "", people, 2))
	print(iface.RenderTeams(gen2.Reader(), "", people, 2))
}

// Output:
// owner set: true
// v1 mutual(alice,bob): 70
// v1 state: live | v2 rows: 3
// v2 tags: climbing,go
// # People `g1v9kxjc…40gh` may like
// | who | score | mutual friends |
// | --- | --- | --- |
// | `g1vdshym…sz94` | 63 | 1 |
//
// ## Their own declarations
// | for | weight | mutual |
// | --- | --- | --- |
// | `g1vfhkyh…vdhu` | 80 | 70 |
//
// | team | members | cohesion |
// | --- | --- | --- |
// | 1 | `g1v9kxjc…40gh` | 0 |
// | 2 | `g1vdshym…sz94`, `g1vfhkyh…vdhu` | 90 |
// | team | members | cohesion |
// | --- | --- | --- |
// | 1 | `g1v9kxjc…40gh` (climbing, go) | 0 |
// | 2 | `g1vdshym…sz94`, `g1vfhkyh…vdhu` | 90 |
