package graph

import (
	"strconv"
	"testing"

	"gno.land/p/moul/lineage/v0"
)

// storedTotals reads every cluster total and the scope total as stored.
func storedTotals(g *Graph, scope string) (map[address]int64, int64) {
	v := g.read()
	got := map[address]int64{}
	s, e := prefixRange(tTotal + scope + "/")
	v.kv.Iterate(s, e, func(k, raw string) bool {
		n, _ := strconv.ParseInt(raw, 10, 64)
		got[lastSegment(k)] = n
		return false
	})
	var m2 int64
	if raw, ok := v.kv.Get(scopeKey(scope)); ok {
		m2, _ = strconv.ParseInt(raw, 10, 64)
	}
	return got, m2
}

// checkTotals asserts the modularity move's invariant: each cluster's
// stored total is the sum of its members' stored strengths, and the scope
// total the sum of all of them.
func checkTotals(t *testing.T, g *Graph, scope, when string) {
	t.Helper()
	want := map[address]int64{}
	var m2 int64
	s, e := prefixRange(tPerson + scope + "/")
	g.read().kv.Iterate(s, e, func(k, raw string) bool {
		p := decodePerson(raw)
		l := p.label
		if l == "" {
			l = lastSegment(k)
		}
		want[l] += p.st
		m2 += p.st
		return false
	})
	got, gotM2 := storedTotals(g, scope)
	if gotM2 != m2 {
		t.Errorf("%s: scope total %d, members sum to %d", when, gotM2, m2)
	}
	for l, w := range want {
		if got[l] != w {
			t.Errorf("%s: cluster %s total %d, members sum to %d", when, l, got[l], w)
		}
	}
	for l, n := range got {
		if want[l] != n {
			t.Errorf("%s: cluster %s total %d, members sum to %d", when, l, n, want[l])
		}
	}
}

// Out and Mutuals with limit 0 return every edge only while MaxList covers
// MaxOut; realms that look for vetoes in Out (examples/teams) rely on it.
func TestListsCoverEveryEdge(t *testing.T) {
	if MaxList < MaxOut {
		t.Fatalf("MaxList %d < MaxOut %d: a full Out would drop the weakest edges, vetoes first", MaxList, MaxOut)
	}
}

func TestTotalsStayTheSumOfTheirMembers(t *testing.T) {
	g := newRoot(t)
	both(t, g, "", alice, bob, 80, 70)
	both(t, g, "", bob, carol, 60, 90)
	both(t, g, "", carol, alice, 50, 50)
	both(t, g, "", dave, erin, 90, 90)
	checkTotals(t, g, "", "after two groups")

	set(t, g, "", erin, dave, -10, 2)
	checkTotals(t, g, "", "after a veto")
	_, err := g.Remove("", bob, carol, 3)
	must(t, err)
	checkTotals(t, g, "", "after a remove")
	_, err = g.Propose("", alice, bob, 4)
	must(t, err)
	must(t, g.Unmatch("", bob, alice))
	checkTotals(t, g, "", "after a match and an unmatch")
	commit(t, g, "", frank, alice, 70, pairAB, 5)
	_, err = g.Reveal("", alice, frank, DirKey(pairAB, frank, alice), 70, 80, 5)
	must(t, err)
	checkTotals(t, g, "", "after a reveal")
	for _, a := range []address{alice, bob, carol, dave, erin, frank} {
		_, err := g.Refresh("", a, 2*HalfLife)
		must(t, err)
	}
	checkTotals(t, g, "", "after everybody refreshed two half-lives later")

	must(t, g.Pause("gno.land/r/heir"))
	heir, err := NewChild("", g.View(), Options{Heir: true})
	must(t, err)
	rows, err := g.Migrate("gno.land/r/heir", 7)
	must(t, err)
	_, err = heir.Absorb(rows)
	must(t, err)
	both(t, heir, "", erin, frank, 60, 60)
	set(t, heir, "", alice, frank, 0, 2*HalfLife)
	checkTotals(t, heir, "", "on an heir halfway through a migration")
	for {
		rows, err := g.Migrate("gno.land/r/heir", lineage.MaxMigrate)
		must(t, err)
		if len(rows) == 0 {
			break
		}
		_, err = heir.Absorb(rows)
		must(t, err)
	}
	checkTotals(t, heir, "", "on the heir once migrated")
}
