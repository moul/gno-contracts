package events

import (
	"strconv"
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
	carol = testutils.TestAddress("carol")
	dave  = testutils.TestAddress("dave")
	erin  = testutils.TestAddress("erin")
	frank = testutils.TestAddress("frank")
	gina  = testutils.TestAddress("gina")
)

func reset() {
	g = mustGraph()
	events = nil
}

// testing.SetRealm lasts for the calling frame only, so the tests set it
// before every call; an Example has no realm at all, so it fills the realm's
// state directly.

// At "devcon": alice, carol, erin, frank. Globally alice is tied to bob and
// gina; bob to carol, dave and frank; gina to erin; frank keeps alice away.
// alice's intros are carol (through bob) and erin (through gina): not dave,
// who is not there, not frank, who keeps her away, not bob or gina, who are
// not there either.
func TestIntros(cur realm, t *testing.T) {
	reset()
	pairs := [][2]address{{alice, bob}, {alice, gina}, {bob, carol}, {bob, dave}, {bob, frank}, {gina, erin}}
	for _, p := range pairs {
		testing.SetRealm(testing.NewUserRealm(p[0]))
		gen1.Set(cross(cur), "", p[1], 80)
		testing.SetRealm(testing.NewUserRealm(p[1]))
		gen1.Set(cross(cur), "", p[0], 70)
	}
	testing.SetRealm(testing.NewUserRealm(frank))
	gen1.Set(cross(cur), "", alice, -20)

	testing.SetRealm(testing.NewUserRealm(alice))
	Create(cross(cur), "devcon", "DevCon")
	for _, a := range []address{carol, erin, frank} {
		testing.SetRealm(testing.NewUserRealm(a))
		Attend(cross(cur), "devcon")
	}

	got := Intros("devcon", alice)
	uassert.Equal(t, 2, len(got))
	seen := map[address]bool{}
	for _, in := range got {
		seen[in.Addr] = true
		uassert.Equal(t, 1, in.Via)
	}
	uassert.True(t, seen[carol] && seen[erin], "carol through bob, erin through gina")
	uassert.Equal(t, 0, len(Intros("devcon", bob)), "bob does not attend")

	// Rated here, out of the intros; the rating lives in the event's scope.
	testing.SetRealm(testing.NewUserRealm(alice))
	Met(cross(cur), "devcon", carol, 90)
	got = Intros("devcon", alice)
	uassert.Equal(t, 1, len(got))
	uassert.Equal(t, erin, got[0].Addr)
	e, ok := Reader().Edge(Scope("devcon"), alice, carol)
	uassert.True(t, ok)
	uassert.Equal(t, 90, e.Weight)
	_, ok = gen1.Reader().Edge(Scope("devcon"), alice, carol)
	uassert.False(t, ok, "nothing reaches generation 1")

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "must attend", func() { Met(cross(cur), "devcon", bob, 50) })
}

// The live end-to-end run on onyx-1 (2026-12-10, PR 432), replayed over
// generation 1 and this realm: A = t1 t2 t3 (mutual 70 to 90), B = t4 t5
// (mutual 90), a weak bridge t3 t4 (20 and 25), t6 one-sided toward t2 and
// vetoing t1, all global. The veto and the one-sided edge were never
// exercised live. Not a filetest: this realm is private, and a filetest can
// neither import a private realm nor see its package.
func TestLiveOnyx(cur realm, t *testing.T) {
	reset()
	ts := make([]address, 7)
	for i := 1; i <= 6; i++ {
		ts[i] = testutils.TestAddress("t" + strconv.Itoa(i))
	}
	for _, e := range [][3]int{
		{1, 2, 90}, {2, 1, 85}, {1, 3, 80}, {3, 1, 75}, {2, 3, 70}, {3, 2, 80},
		{4, 5, 90}, {5, 4, 90},
		{3, 4, 20}, {4, 3, 25},
		{6, 2, 60},  // one-sided
		{6, 1, -50}, // veto
	} {
		testing.SetRealm(testing.NewUserRealm(ts[e[0]]))
		gen1.Set(cross(cur), "", ts[e[1]], e[2])
	}

	testing.SetRealm(testing.NewUserRealm(ts[1]))
	Create(cross(cur), "onyx", "Onyx live run")
	testing.SetRealm(testing.NewUserRealm(ts[1]))
	uassert.AbortsContains(t, cur, "already attending", func() { Attend(cross(cur), "onyx") }, "the organizer attends from Create")
	for i := 2; i <= 6; i++ {
		testing.SetRealm(testing.NewUserRealm(ts[i]))
		Attend(cross(cur), "onyx")
	}
	uassert.Equal(t, 6, len(Attendees("onyx")))

	names := func(list []Intro) string {
		var out []string
		for _, in := range list {
			for i := 1; i <= 6; i++ {
				if ts[i] == in.Addr {
					out = append(out, "t"+strconv.Itoa(i)+"="+strconv.Itoa(in.Score))
				}
			}
		}
		return strings.Join(out, " ")
	}
	// t1 reaches its own ties through each other, and t4 over the bridge.
	uassert.Equal(t, "t3=59 t2=52 t4=15", names(Intros("onyx", ts[1])))
	uassert.Equal(t, "t3=18", names(Intros("onyx", ts[5])))
	uassert.Equal(t, "", names(Intros("onyx", ts[6])), "one-sided and a veto open no path")

	// t2 answers t6: now t1 and t6 are two hops apart, and the veto still
	// keeps them out of each other's intros.
	testing.SetRealm(testing.NewUserRealm(ts[2]))
	gen1.Set(cross(cur), "", ts[6], 60)
	for _, in := range Intros("onyx", ts[1]) {
		uassert.NotEqual(t, ts[6], in.Addr, "t6 keeps t1 away")
	}
	for _, in := range Intros("onyx", ts[6]) {
		uassert.NotEqual(t, ts[1], in.Addr, "t6 vetoed t1")
	}
	uassert.Equal(t, "t3=42", names(Intros("onyx", ts[6])))

	// Met lands in the event's scope only, and leaves the intros.
	testing.SetRealm(testing.NewUserRealm(ts[1]))
	Met(cross(cur), "onyx", ts[4], 40)
	uassert.Equal(t, "t3=59 t2=52", names(Intros("onyx", ts[1])))
	_, ok := gen1.Reader().Edge(Scope("onyx"), ts[1], ts[4])
	uassert.False(t, ok)
}

func TestEventRules(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "event id", func() { Create(cross(cur), "Bad ID", "x") })
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "event id", func() { Create(cross(cur), "a-very-long-event-id-over-25", "x") })
	testing.SetRealm(testing.NewUserRealm(alice))
	Create(cross(cur), "meetup", "Meetup")
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "exists", func() { Create(cross(cur), "meetup", "again") })
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "already attending", func() { Attend(cross(cur), "meetup") })
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "no such event", func() { Attend(cross(cur), "nope") })
	uassert.Equal(t, 1, len(Attendees("meetup")))
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "a title is", func() { Create(cross(cur), "untitled", "") })

	// One live event per organizer, so nobody can take every slot.
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "Close it first", func() { Create(cross(cur), "second", "Second") })

	// The organizer cleans up: removes a stranger, closes the event.
	testing.SetRealm(testing.NewUserRealm(bob))
	Attend(cross(cur), "meetup")
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "only the organizer", func() { Remove(cross(cur), "meetup", alice) })
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "only the organizer", func() { Close(cross(cur), "meetup") })
	testing.SetRealm(testing.NewUserRealm(alice))
	Remove(cross(cur), "meetup", bob)
	uassert.Equal(t, 1, len(Attendees("meetup")))
	testing.SetRealm(testing.NewUserRealm(alice))
	Close(cross(cur), "meetup")
	uassert.Equal(t, 0, len(events))
	testing.SetRealm(testing.NewUserRealm(alice))
	Create(cross(cur), "second", "Second")

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "no registered heir", func() { Reparent(cross(cur)) })
}

func ExampleRender() {
	reset()
	events = append(events, &event{id: "devcon", title: "DevCon <3", organizer: alice, attendees: []address{alice, carol}})
	g.Set(Scope("devcon"), alice, carol, 90, 1)
	g.Set(Scope("devcon"), carol, alice, 60, 1)
	print(Render(""))
	print(Render("devcon"))
	print(Render("devcon/" + alice.String()))
	// Output:
	// # Event matchmaker
	// Attendees of an event get intros among attendees only, from their global ties, and rate whom they met in the event's own scope, `event:<id>:`.
	//
	// [Create an event](/r/moul/affinity/examples/events/v0$help&func=Create&id=&title=)
	//
	// | event | title | attendees | organizer |
	// | --- | --- | --- | --- |
	// | [devcon](/r/moul/affinity/examples/events/v0:devcon) | DevCon \<3 | 2 | `g1v9kxjc…40gh` |
	// # DevCon \<3
	// Scope `event:devcon:`, organized by `g1v9kxjc…40gh`, 2 of 48 attending.
	//
	// [Attend](/r/moul/affinity/examples/events/v0$help&func=Attend&id=devcon) · [I met someone](/r/moul/affinity/examples/events/v0$help&func=Met&id=devcon&to=&weight=50)
	//
	// ## Attendees
	// Open one for their intros.
	//
	// - [g1v9kxjc…40gh](/r/moul/affinity/examples/events/v0:devcon/g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh)
	// - [g1vdshym…sz94](/r/moul/affinity/examples/events/v0:devcon/g1vdshymmvta047h6lta047h6lta047h6l2asz94)
	// ## Pairs made here
	// | met and liked each other | mutual |
	// | --- | --- |
	// | `g1v9kxjc…40gh` and `g1vdshym…sz94` | 60 |
	// # Who to meet at DevCon \<3
	// For `g1v9kxjc…40gh`: attendees your global ties like too, whom you have not rated here yet.
	//
	// No intro yet: your global ties know nobody else here.
}
