package advent

import (
	"strings"
	"testing"
	"time"

	"gno.land/p/moul/addrset/v1"
	"gno.land/p/moul/kit/tally/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

func reset() {
	days = [Days]*challenge{}
	board = tally.NewBoard()
	publishers = addrset.Set{}
	oracles = addrset.Set{}
	seedRoles()
	migrating = false
	carriedDoors = 0
	project = "advent"
}

func TestCalendarAndReviews(cur realm, t *testing.T) {
	reset()
	defer reset()
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")
	checker := testutils.TestAddress("oracle")
	hash, ciphertext := strings.Repeat("a", 64), strings.Repeat("b", 512)
	key := strings.Repeat("a", 588)
	next := time.Now().Unix() + 3600

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsWithMessage(t, cur, "publisher only", func() {
		Publish(cross(cur), 1, "First clue", "Follow the gnome.", key, next)
	})
	uassert.AbortsWithMessage(t, cur, "this door is still locked", func() {
		Submit(cross(cur), 1, hash, ciphertext)
	})

	testing.SetRealm(testing.NewUserRealm(organizer))
	Publish(cross(cur), 1, "The [hidden] seal", "One line\nTwo lines", key, next)
	Publish(cross(cur), 3, "Snow", "Third clue", key, next)
	AddOracle(cross(cur), checker)
	uassert.AbortsWithMessage(t, cur, "invalid or already open door", func() {
		Publish(cross(cur), 1, "New clue", "Follow the gnome.", key, next)
	})
	uassert.True(t, strings.Contains(Render(""), "2 / 24 doors open"), "calendar shows all opened doors")
	uassert.True(t, strings.Contains(Render("door/1"), `The \[hidden\] seal`), "title is escaped")
	uassert.True(t, strings.Contains(Render("door/1"), "> One line\n> Two lines"), "clue keeps line breaks")
	uassert.True(t, strings.Contains(Render("door/2"), "Still snowed in"), "unpublished doors stay closed")

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.Equal(t, 1, Submit(cross(cur), 1, hash, ciphertext))
	uassert.AbortsWithMessage(t, cur, "you already have a pending guess or a solve", func() {
		Submit(cross(cur), 1, hash, ciphertext)
	})
	uassert.AbortsWithMessage(t, cur, "oracle only", func() {
		Review(cross(cur), 1, 1, "1", "")
	})
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.Equal(t, 2, Submit(cross(cur), 1, hash, ciphertext))
	testing.SetRealm(testing.NewUserRealm(checker))
	uassert.AbortsWithMessage(t, cur, "this case is still under seal", func() {
		Review(cross(cur), 1, 1, "01", "")
	})

	doors(1).reviewFrom = time.Now().Unix()
	uassert.AbortsWithMessage(t, cur, "verdict must be 0 or 1", func() {
		Review(cross(cur), 1, 1, "1x", "")
	})
	uassert.Equal(t, "1", Progress(alice.String())[:1])
	Review(cross(cur), 1, 1, "01", doors(1).snapshot(1, 2))
	uassert.AbortsWithMessage(t, cur, "invalid review range", func() {
		Review(cross(cur), 1, 1, "11", "")
	})
	uassert.Equal(t, "2", Progress(alice.String())[:1])
	uassert.Equal(t, "3", Progress(bob.String())[:1])
	uassert.Equal(t, bob.String()+"\t1\n", Leaders())
	uassert.True(t, strings.Contains(Attempts(1, 2), "2\t"+bob.String()+"\t"+hash+"\t"+ciphertext+"\t3"), "sealed guess is publicly readable")
	uassert.True(t, strings.Contains(Render("seal/1/2"), hash), "individual proof shows full commitment")

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.Equal(t, 3, Submit(cross(cur), 1, hash, ciphertext))
	testing.SetRealm(testing.NewUserRealm(checker))
	Review(cross(cur), 1, 3, "1", doors(1).snapshot(3, 1))
	uassert.Equal(t, 2, doors(1).solves)
	uassert.True(t, strings.Contains(Render("scores"), alice.String()), "late solve updates the board")
	uassert.True(t, strings.Contains(Render("door/1"), "2 solves"), "late solve updates the stats")

	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsWithMessage(t, cur, "you already have a pending guess or a solve", func() {
		Submit(cross(cur), 1, hash, ciphertext)
	})
}

func TestUpdateClue(cur realm, t *testing.T) {
	reset()
	defer reset()
	player := testutils.TestAddress("clue-player")
	key := strings.Repeat("a", 588)
	now := time.Now().Unix()
	testing.SetRealm(testing.NewUserRealm(organizer))
	Publish(cross(cur), 1, "The original title", "Original body", key, now+3600)
	uassert.AbortsWithMessage(t, cur, "this door is still locked", func() {
		UpdateClue(cross(cur), 2, "Corrected body")
	})

	testing.SetRealm(testing.NewUserRealm(player))
	Submit(cross(cur), 1, strings.Repeat("a", 64), strings.Repeat("b", 512))
	uassert.AbortsWithMessage(t, cur, "publisher only", func() {
		UpdateClue(cross(cur), 1, "Wrong organizer")
	})

	testing.SetRealm(testing.NewUserRealm(organizer))
	d := doors(1)
	d.reviewFrom = now
	Review(cross(cur), 1, 1, "1", d.snapshot(1, 1))
	before := Attempts(1, 1)
	uassert.AbortsWithMessage(t, cur, "invalid clue", func() {
		UpdateClue(cross(cur), 1, strings.Repeat("a", 2501))
	})
	uassert.Equal(t, "Original body", d.clue)

	UpdateClue(cross(cur), 1, "The corrected body")
	uassert.Equal(t, "The corrected body", d.clue)
	uassert.True(t, strings.Contains(Render("door/1"), "> The corrected body"), "GnoWeb renders the corrected clue")
	uassert.True(t, strings.Contains(Calendar(), "VGhlIGNvcnJlY3RlZCBib2R5"), "the rich app reads the corrected clue")
	uassert.Equal(t, "The original title", d.title)
	uassert.Equal(t, key, d.publicKey)
	uassert.Equal(t, now, d.reviewFrom)
	uassert.Equal(t, before, Attempts(1, 1))
	uassert.Equal(t, player.String()+"\t1\n", Leaders())
}

// The fleet's two keys publish and review from the first block; a key the
// organizer adds can too, and one it removes cannot.
func TestPublisherAndOracleSets(cur realm, t *testing.T) {
	reset()
	defer reset()
	agent := testutils.TestAddress("publisher")
	key := strings.Repeat("a", 588)
	next := time.Now().Unix() + 3600

	uassert.Equal(t, fleetAgent, organizer)
	uassert.Equal(t, "g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv\ng1p7lnpxdq2u7dff8pt3m69h2m53kqy2h8vr94et\n", Publishers())
	uassert.Equal(t, Publishers(), Oracles())

	testing.SetRealm(testing.NewUserRealm(fleetPeer))
	Publish(cross(cur), 1, "Peer’s door", "Opened by the second fleet key", key, next)
	uassert.AbortsWithMessage(t, cur, "organizer only", func() {
		AddPublisher(cross(cur), agent)
	})

	testing.SetRealm(testing.NewUserRealm(agent))
	uassert.AbortsWithMessage(t, cur, "publisher only", func() {
		Publish(cross(cur), 2, "Unlisted", "Not on the list", key, next)
	})
	uassert.AbortsWithMessage(t, cur, "organizer only", func() {
		AddPublisher(cross(cur), agent)
	})

	testing.SetRealm(testing.NewUserRealm(organizer))
	AddPublisher(cross(cur), agent)
	uassert.True(t, strings.Contains(Publishers(), agent.String()))
	uassert.False(t, strings.Contains(Oracles(), agent.String()), "publishing does not grant reviewing")
	uassert.AbortsWithMessage(t, cur, "invalid address", func() {
		AddPublisher(cross(cur), address("g1nope"))
	})

	testing.SetRealm(testing.NewUserRealm(agent))
	Publish(cross(cur), 2, "Agent’s door", "Original body", key, next)
	UpdateClue(cross(cur), 2, "Corrected body")
	uassert.Equal(t, "Corrected body", doors(2).clue)
	doors(2).reviewFrom = time.Now().Unix()
	uassert.AbortsWithMessage(t, cur, "oracle only", func() {
		Review(cross(cur), 2, 1, "1", "")
	})

	testing.SetRealm(testing.NewUserRealm(organizer))
	RemovePublisher(cross(cur), agent)
	RemovePublisher(cross(cur), fleetPeer)
	uassert.AbortsWithMessage(t, cur, "not a publisher", func() {
		RemovePublisher(cross(cur), agent)
	})
	uassert.Equal(t, fleetAgent.String()+"\n", Publishers())
	AddOracle(cross(cur), agent)
	RemoveOracle(cross(cur), fleetPeer)
	uassert.Equal(t, fleetAgent.String()+"\n"+agent.String()+"\n", Oracles())

	testing.SetRealm(testing.NewUserRealm(agent))
	uassert.AbortsWithMessage(t, cur, "publisher only", func() {
		Publish(cross(cur), 3, "Removed", "No longer listed", key, next)
	})
	testing.SetRealm(testing.NewUserRealm(fleetPeer))
	uassert.AbortsWithMessage(t, cur, "publisher only", func() {
		UpdateClue(cross(cur), 1, "Removed too")
	})
}

func ExampleRender_scores() {
	reset()
	print(Render("scores"))
	// Output:
	// [Gnoël calendar](/r/moul/advent/v3)
	//
	// ## 🏆 The Nice List
	//
	// _Nobody has thawed the scoreboard yet._
}
