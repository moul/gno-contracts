// PKGPATH: gno.land/r/moul/main
package main

import (
	"strings"
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// Private affinity end to end, through the realm: two commitments show
// nothing, and an answer by either side writes both edges, consumes the
// commitment it answers and withdraws the revealer's own in the same call.
// The events say who committed (public: they signed) and never toward whom
// until the reveal.
func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")
	pair := strings.Repeat("ab", 32) // derived off chain from X25519; the realm never sees it

	testing.SetRealm(testing.NewUserRealm(alice))
	gen1.SetPublicKey(cross(cur), strings.Repeat("0a", 32))
	gen1.Commit(cross(cur), "", graph.CommitTag("", alice, bob, 70, graph.DirKey(pair, alice, bob)))
	println("after alice:", gen1.Reader().Mutual("", alice, bob), len(gen1.Reader().Out("", alice, 0)))

	testing.SetRealm(testing.NewUserRealm(bob))
	mine := graph.CommitTag("", bob, alice, 55, graph.DirKey(pair, bob, alice))
	gen1.Commit(cross(cur), "", mine)
	println("after bob:", gen1.Reader().Mutual("", alice, bob))

	gen1.Reveal(cross(cur), "", alice, graph.DirKey(pair, alice, bob), 70, 55, mine)
	println("after reveal:", gen1.Reader().Mutual("", alice, bob),
		len(gen1.Reader().Commitments("", alice)), len(gen1.Reader().Commitments("", bob)))
}

// Output:
// after alice: 0 0
// after bob: 0
// after reveal: 55 0 0

// Events:
// [
//   {
//     "type": "PublicKey",
//     "attrs": [
//       {
//         "key": "addr",
//         "value": "g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh"
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   },
//   {
//     "type": "Committed",
//     "attrs": [
//       {
//         "key": "from",
//         "value": "g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh"
//       },
//       {
//         "key": "scope",
//         "value": ""
//       },
//       {
//         "key": "tag",
//         "value": "a535529a2a771f8642e393f8bd4474bd5531bb05ad52b77d705cf026404b62a6"
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   },
//   {
//     "type": "Committed",
//     "attrs": [
//       {
//         "key": "from",
//         "value": "g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu"
//       },
//       {
//         "key": "scope",
//         "value": ""
//       },
//       {
//         "key": "tag",
//         "value": "0067e0c8667c9bbbabd9b8876f2bf0a97ba45320626f4a1fd8b15ccf2164d026"
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   },
//   {
//     "type": "Revealed",
//     "attrs": [
//       {
//         "key": "a",
//         "value": "g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu"
//       },
//       {
//         "key": "b",
//         "value": "g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh"
//       },
//       {
//         "key": "scope",
//         "value": ""
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   },
//   {
//     "type": "AffinitySet",
//     "attrs": [
//       {
//         "key": "from",
//         "value": "g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh"
//       },
//       {
//         "key": "to",
//         "value": "g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu"
//       },
//       {
//         "key": "scope",
//         "value": ""
//       },
//       {
//         "key": "weight",
//         "value": "70"
//       },
//       {
//         "key": "via",
//         "value": "reveal"
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   },
//   {
//     "type": "AffinitySet",
//     "attrs": [
//       {
//         "key": "from",
//         "value": "g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu"
//       },
//       {
//         "key": "to",
//         "value": "g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh"
//       },
//       {
//         "key": "scope",
//         "value": ""
//       },
//       {
//         "key": "weight",
//         "value": "55"
//       },
//       {
//         "key": "via",
//         "value": "reveal"
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   },
//   {
//     "type": "Relabeled",
//     "attrs": [
//       {
//         "key": "addr",
//         "value": "g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu"
//       },
//       {
//         "key": "scope",
//         "value": ""
//       },
//       {
//         "key": "label",
//         "value": "g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh"
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   },
//   {
//     "type": "Withdrawn",
//     "attrs": [
//       {
//         "key": "from",
//         "value": "g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu"
//       },
//       {
//         "key": "scope",
//         "value": ""
//       },
//       {
//         "key": "tag",
//         "value": "0067e0c8667c9bbbabd9b8876f2bf0a97ba45320626f4a1fd8b15ccf2164d026"
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   }
// ]
