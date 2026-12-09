// PKGPATH: gno.land/r/moul/main
package main

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// An indexer can rebuild edges, matches and labels from the events alone:
// a mutual pair relabels, a match is announced with its score, and a veto
// both writes the edge and announces the dissolved match.
func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")

	testing.SetRealm(testing.NewUserRealm(alice))
	gen1.Set(cross(cur), "", bob, 60)
	testing.SetRealm(testing.NewUserRealm(bob))
	gen1.Set(cross(cur), "", alice, 70)
	gen1.Propose(cross(cur), "", alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	gen1.Set(cross(cur), "", bob, -10)
}

// Events:
// [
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
//         "value": "60"
//       },
//       {
//         "key": "via",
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
//         "value": "70"
//       },
//       {
//         "key": "via",
//         "value": ""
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
//     "type": "Matched",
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
//       },
//       {
//         "key": "score",
//         "value": "60"
//       },
//       {
//         "key": "via",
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
//         "value": "-10"
//       },
//       {
//         "key": "via",
//         "value": ""
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   },
//   {
//     "type": "Unmatched",
//     "attrs": [
//       {
//         "key": "a",
//         "value": "g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh"
//       },
//       {
//         "key": "b",
//         "value": "g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu"
//       },
//       {
//         "key": "scope",
//         "value": ""
//       },
//       {
//         "key": "reason",
//         "value": "dissolved"
//       },
//       {
//         "key": "via",
//         "value": ""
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
//         "value": "g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu"
//       }
//     ],
//     "pkg_path": "gno.land/r/moul/affinity/gen1/v0"
//   }
// ]
