package graph

import (
	"strconv"
	"strings"
	"testing"

	"gno.land/p/moul/affinity/v0"
	"gno.land/p/moul/lineage/v0"
	"gno.land/p/nt/testutils/v0"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
	carol = testutils.TestAddress("carol")
	dave  = testutils.TestAddress("dave")
	erin  = testutils.TestAddress("erin")
	frank = testutils.TestAddress("frank")
)

func who(i int) address { return testutils.TestAddress("p" + strconv.Itoa(i)) }

func newRoot(t *testing.T) *Graph {
	t.Helper()
	g, err := NewRoot("", Options{})
	if err != nil {
		t.Fatal(err.Error())
	}
	return g
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err.Error())
	}
}

// set is Set for a test that only cares that it worked.
func set(t *testing.T, g *Graph, scope string, from, to address, w int, h int64) Change {
	t.Helper()
	ch, err := g.Set(scope, from, to, w, h)
	must(t, err)
	return ch
}

// errOf keeps the error of a Set.
func errOf(_ Change, err error) error { return err }

// both sets a mutual pair in one line.
func both(t *testing.T, g *Graph, scope string, a, b address, ab, ba int) {
	t.Helper()
	set(t, g, scope, a, b, ab, 1)
	set(t, g, scope, b, a, ba, 1)
}

func TestSetValidation(t *testing.T) {
	g, _ := NewRoot("example:", Options{})
	cases := []struct {
		name   string
		scope  string
		from   address
		to     address
		weight int
		ok     bool
	}{
		{"own scope", "example:", alice, bob, 50, true},
		{"sub scope", "example:x", alice, bob, 50, true},
		{"outside the prefix", "", alice, bob, 50, false},
		{"bad charset", "example:X", alice, bob, 50, false},
		{"weight too high", "example:", alice, bob, 101, false},
		{"weight too low", "example:", alice, bob, -101, false},
		{"self edge", "example:", alice, alice, 50, false},
		{"invalid address", "example:", alice, address("nope"), 50, false},
	}
	for _, c := range cases {
		_, err := g.Set(c.scope, c.from, c.to, c.weight, 1)
		if (err == nil) != c.ok {
			t.Errorf("%s: err = %v, want ok=%v", c.name, err, c.ok)
		}
	}
}

func TestMutualAndVeto(t *testing.T) {
	g := newRoot(t)
	set(t, g, "", alice, bob, 80, 10)
	if g.Mutual("", alice, bob) != 0 {
		t.Errorf("a one-sided edge is worth nothing")
	}
	set(t, g, "", bob, alice, 30, 11)
	if got := g.Mutual("", alice, bob); got != 30 {
		t.Errorf("Mutual = %d, want min(80,30)=30", got)
	}
	if m := g.Mutuals("", alice, 0); len(m) != 1 || m[0].Addr != bob || m[0].Score != 30 {
		t.Errorf("the mutual index must follow the edges, got %v", m)
	}
	set(t, g, "", bob, alice, -5, 12)
	if g.Mutual("", alice, bob) != 0 || len(g.Mutuals("", alice, 0)) != 0 {
		t.Errorf("a negative weight vetoes the pair")
	}
	set(t, g, "", bob, alice, 0, 13)
	if _, ok := g.Edge("", bob, alice); ok {
		t.Errorf("weight 0 removes the edge")
	}
	if e, _ := g.Edge("", alice, bob); e.Weight != 80 || e.Height != 10 || e.Scope != "" {
		t.Errorf("Edge = %v", e)
	}
}

func TestOutAndIn(t *testing.T) {
	g := newRoot(t)
	set(t, g, "", alice, bob, 10, 1)
	set(t, g, "", alice, carol, 90, 1)
	set(t, g, "", alice, dave, -20, 1)
	set(t, g, "", alice, erin, 90, 1)
	var got []string
	for _, e := range g.Out("", alice, 0) {
		got = append(got, strconv.Itoa(e.Weight))
	}
	if strings.Join(got, ",") != "90,90,10,-20" {
		t.Errorf("Out order = %v", got)
	}
	if out := g.Out("", alice, 2); len(out) != 2 {
		t.Errorf("Out limit, got %d", len(out))
	}
	set(t, g, "", bob, carol, 5, 1)
	if in := g.In("", carol, "", 0); len(in) != 2 {
		t.Errorf("In(carol) = %v", in)
	}
	// Paging: every in-edge is reachable past MaxList, one page at a time.
	for i := 0; i < MaxList+5; i++ {
		set(t, g, "", who(i), erin, 1+i%90, 1)
	}
	seen, after := 0, address("")
	for {
		page := g.In("", erin, after, 0)
		if len(page) == 0 {
			break
		}
		for _, e := range page {
			if e.From <= after {
				t.Fatalf("In must resume strictly after %s, got %s", after, e.From)
			}
		}
		seen += len(page)
		after = page[len(page)-1].From
	}
	if seen != MaxList+6 { // alice's edge to erin, plus MaxList+5
		t.Errorf("paged In saw %d in-edges, want %d", seen, MaxList+6)
	}
}

func TestValidAddress(t *testing.T) {
	lower := alice.String()
	cases := []struct {
		a  address
		ok bool
	}{
		{alice, true},
		{address(strings.ToUpper(lower)), false}, // the same key, a second spelling
		{address(lower[:10] + "Q" + lower[11:]), false},
		{address(lower[:len(lower)-1]), false},
		{"", false},
	}
	for _, c := range cases {
		if ValidAddress(c.a) != c.ok {
			t.Errorf("ValidAddress(%q) = %v", c.a, !c.ok)
		}
	}
}

func TestPrefixEndsWithColon(t *testing.T) {
	if _, err := NewRoot("dao", Options{}); err == nil {
		t.Errorf(`prefix "dao" would also own "daoist", and must be refused`)
	}
	parent := newRoot(t)
	if _, err := NewChild("e", parent.View(), Options{}); err == nil {
		t.Errorf(`prefix "e" would hide "example:", and must be refused`)
	}
	if _, err := NewRoot("dao:", Options{}); err != nil {
		t.Errorf("dao: is a prefix: %s", err.Error())
	}
}

// Set reports what a realm needs to emit: a dissolved match, moved labels.
func TestSetReportsChanges(t *testing.T) {
	g := newRoot(t)
	set(t, g, "", alice, bob, 60, 1)
	ch := set(t, g, "", bob, alice, 60, 1)
	if len(ch.Unmatched) != 0 || len(ch.Relabeled) == 0 {
		t.Errorf("a new mutual tie relabels somebody and dissolves nothing: %v", ch)
	}
	out, err := g.Propose("", alice, bob, 1)
	must(t, err)
	if out.Score != 60 {
		t.Errorf("Outcome.Score = %d", out.Score)
	}
	ch = set(t, g, "", alice, bob, -10, 2)
	if len(ch.Unmatched) != 1 || ch.Unmatched[0] != (Unmatch{A: alice, B: bob}) {
		t.Errorf("a veto dissolves the match, and Set must say which: %v", ch.Unmatched)
	}
	if ch := set(t, g, "", carol, dave, 0, 3); ch.Changed {
		t.Errorf("removing an edge that never existed changes nothing")
	}
}

func TestOutDegreeCap(t *testing.T) {
	g := newRoot(t)
	for i := 0; i < MaxOut; i++ {
		set(t, g, "", alice, who(i), 1, 1)
	}
	if errOf(g.Set("", alice, who(MaxOut), 1, 1)) == nil {
		t.Errorf("edge %d must be refused", MaxOut+1)
	}
	if err := errOf(g.Set("", alice, who(0), 50, 2)); err != nil {
		t.Errorf("updating an existing edge at the cap must work: %s", err.Error())
	}
}

func TestSuggest(t *testing.T) {
	g := newRoot(t)
	both(t, g, "", alice, bob, 80, 80)
	both(t, g, "", bob, carol, 50, 50)
	both(t, g, "", bob, dave, 90, 90)
	both(t, g, "", bob, erin, 70, 70)
	both(t, g, "", alice, frank, 100, 100)
	both(t, g, "", frank, carol, 60, 60)
	set(t, g, "", alice, dave, 10, 1)  // alice already knows dave
	set(t, g, "", erin, alice, -10, 1) // erin keeps alice away

	got := g.Suggest("", alice, 10)
	// carol: via bob 80*50/100=40, via frank 100*60/100=60 -> 100, two paths
	if len(got) != 1 || got[0].Addr != carol || got[0].Score != 100 || got[0].Via != 2 {
		t.Fatalf("Suggest = %v", got)
	}
	if len(g.Suggest("", alice, 0)) != 1 {
		t.Errorf("n=0 means the cap, as every other limit does")
	}
	// A one-sided crush never surfaces anybody.
	set(t, g, "", carol, alice, 0, 1)
	g2 := newRoot(t)
	set(t, g2, "", alice, bob, 100, 1)
	set(t, g2, "", bob, carol, 100, 1)
	set(t, g2, "", carol, bob, 100, 1)
	if len(g2.Suggest("", alice, 5)) != 0 {
		t.Errorf("without reciprocity there is no discovery")
	}
}

func TestClusters(t *testing.T) {
	g := newRoot(t)
	if g.Cluster("", alice) != alice {
		t.Errorf("a newcomer is their own cluster")
	}
	// Two triangles, linked by nothing.
	both(t, g, "", alice, bob, 90, 90)
	both(t, g, "", bob, carol, 90, 90)
	both(t, g, "", carol, alice, 90, 90)
	both(t, g, "", dave, erin, 90, 90)
	both(t, g, "", erin, frank, 90, 90)
	both(t, g, "", frank, dave, 90, 90)
	for _, a := range []address{alice, bob, carol, dave, erin, frank} {
		_, err := g.Refresh("", a, 1)
		must(t, err)
	}
	l1, l2 := g.Cluster("", alice), g.Cluster("", dave)
	if g.Cluster("", bob) != l1 || g.Cluster("", carol) != l1 {
		t.Errorf("one triangle, one label: %s %s %s", l1, g.Cluster("", bob), g.Cluster("", carol))
	}
	if g.Cluster("", erin) != l2 || g.Cluster("", frank) != l2 {
		t.Errorf("the other triangle, one label: %s %s %s", l2, g.Cluster("", erin), g.Cluster("", frank))
	}
	if l1 == l2 {
		t.Errorf("unconnected groups must not share a label")
	}
	// Vetoing every tie makes you your own cluster again.
	set(t, g, "", alice, bob, -1, 2)
	set(t, g, "", alice, carol, -1, 2)
	if g.Cluster("", alice) != alice {
		t.Errorf("no mutual tie, no cluster: got %s", g.Cluster("", alice))
	}
}

func TestMatching(t *testing.T) {
	g := newRoot(t)
	if _, err := g.Propose("", alice, bob, 1); err == nil {
		t.Errorf("no mutual affinity, no proposal")
	}
	both(t, g, "", alice, bob, 60, 60)
	if _, err := g.Propose("", alice, bob, 1); err != nil {
		t.Fatal(err.Error())
	}
	if _, err := g.Propose("", bob, alice, 1); err == nil {
		t.Errorf("a pair matches once")
	}
	if m := g.Matches("", bob, 0); len(m) != 1 || m[0].Addr != alice || m[0].Score != 60 {
		t.Errorf("Matches(bob) = %v", m)
	}

	// Fill bob's slots with weaker matches (bob already has alice at 60).
	for i := 0; i < MatchSlots-1; i++ {
		both(t, g, "", bob, who(i), 10+i, 10+i)
		if _, err := g.Propose("", who(i), bob, 1); err != nil {
			t.Fatalf("filling slot %d: %s", i, err.Error())
		}
	}
	if len(g.Matches("", bob, 0)) != MatchSlots {
		t.Fatalf("bob should be full")
	}
	// A weaker proposal is refused and changes nothing.
	both(t, g, "", bob, carol, 5, 5)
	if _, err := g.Propose("", carol, bob, 1); err == nil {
		t.Errorf("a proposal weaker than every match must be refused")
	}
	// A stronger one bumps the weakest (person 0 at 10).
	both(t, g, "", bob, dave, 99, 99)
	out, err := g.Propose("", dave, bob, 1)
	if err != nil {
		t.Fatal(err.Error())
	}
	if len(out.Bumped) != 1 || out.Bumped[0] != (Unmatch{A: who(0), B: bob}) {
		t.Errorf("Bumped = %v, want person 0 losing bob", out.Bumped)
	}
	if m := g.Matches("", bob, 3); len(m) != 3 || m[0].Addr != dave {
		t.Errorf("Matches with a limit keeps the strongest: %v", m)
	}
	if len(g.Matches("", who(0), 0)) != 0 {
		t.Errorf("the bumped side is unlinked too")
	}
	if m := g.Matches("", bob, 0); m[0].Addr != dave || len(m) != MatchSlots {
		t.Errorf("strongest first, still k slots: %v", m)
	}

	// A veto dissolves the match at both ends.
	set(t, g, "", alice, bob, -50, 2)
	if indexOf(g.Matches("", bob, 0), alice) >= 0 || len(g.Matches("", alice, 0)) != 0 {
		t.Errorf("a vetoed pair must be unmatched")
	}
	// A rescore keeps the match and updates both ends.
	set(t, g, "", dave, bob, 70, 3)
	if m := g.Matches("", dave, 0); len(m) != 1 || m[0].Score != 70 {
		t.Errorf("rescored match = %v", m)
	}
	// Unmatch, from either side.
	must(t, g.Unmatch("", bob, dave))
	if len(g.Matches("", dave, 0)) != 0 {
		t.Errorf("Unmatch must reach both ends")
	}
	if g.Unmatch("", bob, dave) == nil {
		t.Errorf("unmatching a non-match must fail")
	}
}

func TestBumpCap(t *testing.T) {
	g := newRoot(t)
	// victim is matched to MaxBumps+1 hubs, each full of weak matches; a
	// stronger newcomer at every hub displaces the victim each time.
	victim := testutils.TestAddress("victim")
	bumps := 0
	for h := 0; h <= MaxBumps; h++ {
		hub := testutils.TestAddress("hub" + strconv.Itoa(h))
		both(t, g, "", hub, victim, 1, 1)
		if _, err := g.Propose("", victim, hub, 100); err != nil {
			t.Fatal(err.Error())
		}
		for i := 0; i < MatchSlots-1; i++ {
			p := testutils.TestAddress("h" + strconv.Itoa(h) + "p" + strconv.Itoa(i))
			both(t, g, "", hub, p, 50, 50)
			if _, err := g.Propose("", p, hub, 100); err != nil {
				t.Fatal(err.Error())
			}
		}
		strong := testutils.TestAddress("h" + strconv.Itoa(h) + "strong")
		both(t, g, "", hub, strong, 90, 90)
		_, err := g.Propose("", strong, hub, 100)
		if h < MaxBumps {
			if err != nil {
				t.Fatalf("bump %d: %s", h, err.Error())
			}
			bumps++
		} else if err == nil || !strings.Contains(err.Error(), "protected until block") {
			t.Errorf("bump %d must hit the cap, got %v", h, err)
		}
	}
	if bumps != MaxBumps {
		t.Errorf("bumps = %d", bumps)
	}
	// The window rolls over.
	hub := testutils.TestAddress("hub" + strconv.Itoa(MaxBumps))
	strong := testutils.TestAddress("h" + strconv.Itoa(MaxBumps) + "strong")
	if _, err := g.Propose("", strong, hub, 100+BumpWindow); err != nil {
		t.Errorf("after the window the bump goes through: %s", err.Error())
	}
}

func TestChildGraph(t *testing.T) {
	parent := newRoot(t)
	both(t, parent, "", alice, bob, 80, 80)

	child, err := NewChild("example:", parent.View(), Options{})
	if err != nil {
		t.Fatal(err.Error())
	}
	if child.Mode() != lineage.Follow {
		t.Errorf("a live parent attaches as Follow, got %s", child.Mode())
	}
	if child.Mutual("", alice, bob) != 80 {
		t.Errorf("the child inherits the parent's edges at once")
	}
	if errOf(child.Set("", alice, carol, 50, 1)) == nil {
		t.Errorf("the child cannot write the parent's scope")
	}
	both(t, child, "example:", alice, carol, 70, 70)
	if parent.Mutual("example:", alice, carol) != 0 {
		t.Errorf("a child's write never reaches the parent")
	}
	// Follow: the parent's later write is visible in the child.
	both(t, parent, "", bob, carol, 40, 40)
	if child.Mutual("", bob, carol) != 40 {
		t.Errorf("follow must see the parent's later write")
	}
	if got := child.Suggest("", alice, 5); len(got) != 1 || got[0].Addr != carol {
		t.Errorf("suggestions in the inherited scope = %v", got)
	}

	if _, err := NewChild("x:", View{}, Options{}); err == nil {
		t.Errorf("a zero View is no parent")
	}
	if _, err := NewChild("", parent.View(), Options{}); err == nil {
		t.Errorf("a child with prefix \"\" would hide its whole parent, and must be refused")
	}
}

// A child owns its scopes outright. Both scenarios below were real defects
// (round-1 review): with the parent's rows readable under the child's
// prefix, a parent write changed an edge under derived rows the child had
// computed and kept masking.
func TestChildOwnsItsScopes(t *testing.T) {
	parent := newRoot(t) // prefix "": any parent user can write "example:"
	child, err := NewChild("example:", parent.View(), Options{})
	must(t, err)

	// A veto written in the parent must not leave a match standing in the child.
	set(t, parent, "example:", bob, alice, 50, 1)
	set(t, child, "example:", alice, bob, 50, 1)
	if child.Mutual("example:", alice, bob) != 0 {
		t.Errorf("the parent's edge in the child's scope must be invisible to the child")
	}
	set(t, child, "example:", bob, alice, 50, 1)
	_, err = child.Propose("example:", alice, bob, 1)
	must(t, err)
	set(t, parent, "example:", bob, alice, -100, 2)
	if child.Mutual("example:", alice, bob) != 50 || len(child.Matches("example:", alice, 0)) != 1 {
		t.Errorf("the child's match stands on the child's own edges")
	}

	// A parent match in the child's scope never leaks into the child's lists.
	both(t, parent, "example:", carol, dave, 60, 60)
	_, err = parent.Propose("example:", carol, dave, 1)
	must(t, err)
	both(t, child, "example:", carol, erin, 70, 70)
	_, err = child.Propose("example:", carol, erin, 1)
	must(t, err)
	if m := child.Matches("example:", carol, 0); len(m) != 1 || m[0].Addr != erin {
		t.Errorf("child's carol holds only the child's match, got %v", m)
	}
	must(t, parent.Unmatch("example:", dave, carol))
	both(t, child, "example:", dave, carol, 40, 40)
	_, err = child.Propose("example:", dave, carol, 1)
	must(t, err)
	if m := child.Matches("example:", carol, 0); len(m) != 2 || indexOf(m, dave) < 0 || indexOf(m, erin) < 0 {
		t.Errorf("no duplicate, no ghost: %v", m)
	}
	// Scopes outside the prefix still read through, live.
	both(t, parent, "", alice, frank, 30, 30)
	if child.Mutual("", alice, frank) != 30 {
		t.Errorf("the global scope follows the parent")
	}
}

// An heir of a paused parent reads everything, its own scopes included.
func TestSuccessorInherits(t *testing.T) {
	parent := newRoot(t)
	both(t, parent, "", alice, bob, 80, 80)
	_, err := parent.Propose("", alice, bob, 1)
	must(t, err)
	must(t, parent.Pause("gno.land/r/heir"))
	heir, err := NewChild("", parent.View(), Options{Heir: true})
	must(t, err)
	if heir.Mutual("", alice, bob) != 80 || len(heir.Matches("", bob, 0)) != 1 {
		t.Errorf("a successor inherits rows and derived rows alike")
	}
	both(t, heir, "", alice, carol, 60, 60)
	if heir.Cluster("", carol) != heir.Cluster("", alice) {
		t.Errorf("the heir keeps labelling on top of what it inherited")
	}
}

// Round-2 review, both reproduced before the fix: a child that owns its
// scopes absorbing its parent's rows there, and an heir taking over scopes
// its parent only inherited from a live grandparent.
func TestHeirsTakeOnlyWhatTheirParentOwned(t *testing.T) {
	p := newRoot(t)
	c, err := NewChild("x:", p.View(), Options{})
	must(t, err)
	both(t, p, "x:", alice, bob, 80, 80)
	set(t, c, "x:", alice, carol, 50, 1)
	must(t, p.Pause("gno.land/r/heir"))
	rows, err := p.Migrate("gno.land/r/heir", MaxOut)
	must(t, err)
	if _, err := c.Absorb(rows); err == nil {
		t.Errorf("a child that owns its scopes must refuse Absorb")
	}

	gp := newRoot(t)
	mid, err := NewChild("x:", gp.View(), Options{})
	must(t, err)
	must(t, mid.Pause("gno.land/r/heir"))
	if _, err := NewChild("", mid.View(), Options{Heir: true}); err == nil {
		t.Errorf("an heir of an x: graph must not take over the global scope, still written by the grandparent")
	}
	if _, err := NewChild("x:", mid.View(), Options{Heir: true}); err != nil {
		t.Errorf("an heir of an x: graph takes over x: : %s", err.Error())
	}
}

// Round-3 review, blocker: an heir with a narrower prefix than its parent was
// accepted, the parent's Migrate deleted every row, and Absorb kept only the
// heir's prefix, so the rest was gone. Two locks now: NewChild refuses the
// heir, and Absorb errors on any row outside its prefix, so the realm's
// panic reverts the Migrate that handed it over.
func TestHeirTakesItsParentsPrefixExactly(t *testing.T) {
	root := newRoot(t) // prefix ""
	both(t, root, "", alice, bob, 80, 80)
	both(t, root, "x:", alice, bob, 50, 50)
	if _, err := NewChild("x:", root.View(), Options{Heir: true}); err == nil {
		t.Errorf("an heir narrower than its parent must be refused: Migrate would hand it rows it drops")
	}
	x, err := NewRoot("x:", Options{})
	must(t, err)
	if _, err := NewChild("x:sub:", x.View(), Options{Heir: true}); err == nil {
		t.Errorf("x:sub: is narrower than x:, refused too")
	}
	heir, err := NewChild("x:", x.View(), Options{Heir: true})
	must(t, err)
	cases := []struct {
		name string
		key  string
	}{
		{"global row", "o//" + alice.String() + "/" + bob.String()},
		{"other scope", "u/y:/" + alice.String()},
		{"no scope at all", "junk"},
	}
	for _, c := range cases {
		batch := []lineage.Entry{
			{Key: "o/x:/" + alice.String() + "/" + bob.String(), Value: "1:1"},
			{Key: c.key, Value: "1:1"},
		}
		if n, err := heir.Absorb(batch); err == nil {
			t.Errorf("%s: Absorb must refuse the whole batch, stored %d", c.name, n)
		}
		if heir.LocalSize() != 0 {
			t.Errorf("%s: a refused batch stores nothing, has %d", c.name, heir.LocalSize())
		}
	}
	// The whole round trip still works for an heir with the right prefix.
	root2 := newRoot(t)
	both(t, root2, "", alice, bob, 80, 70)
	must(t, root2.Pause("gno.land/r/heir"))
	heir2, err := NewChild("", root2.View(), Options{Heir: true})
	must(t, err)
	for {
		rows, err := root2.Migrate("gno.land/r/heir", 3)
		must(t, err)
		if len(rows) == 0 {
			break
		}
		_, err = heir2.Absorb(rows)
		must(t, err)
	}
	if root2.LocalSize() != 0 || heir2.Mutual("", alice, bob) != 70 {
		t.Errorf("full migration: parent rows %d, heir mutual %d", root2.LocalSize(), heir2.Mutual("", alice, bob))
	}
}

// A FOLLOW child moves onto its paused parent's heir and reads what it read
// before the migration started; nothing but that heir is accepted.
func TestReparent(t *testing.T) {
	parent := newRoot(t)
	both(t, parent, "", alice, bob, 80, 70)
	both(t, parent, "", bob, carol, 60, 60)
	both(t, parent, "example:", alice, carol, 90, 90) // hidden from the child, which owns example:
	child, err := NewChild("example:", parent.View(), Options{})
	must(t, err)
	both(t, child, "example:", alice, dave, 40, 40)
	heir, err := NewChild("", parent.View(), Options{Heir: true})
	must(t, err)
	if !heir.View().HeirOf(parent.View()) || child.View().HeirOf(parent.View()) {
		t.Errorf("HeirOf: only the heir is one")
	}

	// Refused: anything that is not an heir built directly over this parent.
	stranger := newRoot(t)
	strangerHeir, err := NewChild("", stranger.View(), Options{Heir: true})
	must(t, err)
	snapRoot, err := NewRoot("", Options{Snapshots: true})
	must(t, err)
	pin, err := snapRoot.Pin()
	must(t, err)
	refused := []struct {
		name string
		next View
	}{
		{"the parent itself", parent.View()},
		{"a non-heir child of the parent", child.View()},
		{"an heir of another graph", strangerHeir.View()},
		{"a pin", pin},
		{"the zero View", View{}},
	}
	for _, c := range refused {
		if child.Reparent(c.next) == nil {
			t.Errorf("%s: Reparent must be refused", c.name)
		}
	}
	if parent.Reparent(heir.View()) == nil {
		t.Errorf("a root has no parent to replace")
	}

	// Pause, migrate part of the parent into the heir: the child, still on
	// the parent, loses rows; reparented, it reads them again.
	must(t, parent.Pause("gno.land/r/heir"))
	rows, err := parent.Migrate("gno.land/r/heir", 6)
	must(t, err)
	_, err = heir.Absorb(rows)
	must(t, err)
	must(t, child.Reparent(heir.View()))
	for {
		rows, err := parent.Migrate("gno.land/r/heir", lineage.MaxMigrate)
		must(t, err)
		if len(rows) == 0 {
			break
		}
		_, err = heir.Absorb(rows)
		must(t, err)
	}
	if child.Mutual("", alice, bob) != 70 || child.Mutual("", bob, carol) != 60 {
		t.Errorf("after reparent and full migration the child reads the global rows: %d %d",
			child.Mutual("", alice, bob), child.Mutual("", bob, carol))
	}
	if child.Mutual("example:", alice, carol) != 0 || child.Mutual("example:", alice, dave) != 40 {
		t.Errorf("the child still owns example: outright")
	}
	// The heir keeps writing; the child follows it live.
	both(t, heir, "", alice, erin, 30, 30)
	if child.Mutual("", alice, erin) != 30 {
		t.Errorf("the child follows the heir live")
	}
	if child.Depth() != 3 {
		t.Errorf("parent, heir, child: depth %d", child.Depth())
	}
	// The parent is empty now: the heir detaches, the child keeps reading it.
	if child.Detach() == nil {
		t.Errorf("a child that owns its scopes never detaches")
	}
	must(t, heir.Detach())
	if heir.Depth() != 1 || child.Mutual("", alice, bob) != 70 || child.Mutual("", alice, erin) != 30 {
		t.Errorf("after Detach: heir depth %d, child reads %d %d", heir.Depth(), child.Mutual("", alice, bob), child.Mutual("", alice, erin))
	}
}

func TestSnapshotView(t *testing.T) {
	if _, err := newRoot(t).Snapshot(); err == nil {
		t.Errorf("a graph built without Options.Snapshots cannot snapshot")
	}
	g, err := NewRoot("", Options{Snapshots: true})
	must(t, err)
	both(t, g, "", alice, bob, 80, 80)
	id, err := g.Snapshot()
	must(t, err)
	snap, err := g.SnapshotView(id)
	must(t, err)
	pin, err := g.Pin()
	must(t, err)
	set(t, g, "", alice, bob, -1, 2)
	if snap.Mutual("", alice, bob) != 80 || pin.Mutual("", alice, bob) != 80 {
		t.Errorf("a snapshot keeps the old graph")
	}
	if g.View().Mutual("", alice, bob) != 0 {
		t.Errorf("the live view moves on")
	}
	child, err := NewChild("mine:", snap, Options{})
	must(t, err)
	if child.Mode() != lineage.Pinned || child.Mutual("", alice, bob) != 80 {
		t.Errorf("a child of a snapshot attaches as Pinned and reads the pin")
	}
}

// View must satisfy the ABI, checked at compile time.
var _ affinity.Reader = View{}
