package graph

import (
	"strings"
	"testing"

	"gno.land/p/moul/lineage/v0"
)

func TestParseWords(t *testing.T) {
	cases := []struct {
		in   string
		want string
		ok   bool
	}{
		{"", "", true},
		{"go, gno ,,climbing", "go|gno|climbing", true},
		{"Go", "", false},
		{"a b", "", false},
		{"[x](y)", "", false},
		{strings.Repeat("a", MaxTagLen+1), "", false},
		{"a,b,c,d,e,f", "", false}, // MaxTags is 5
	}
	for _, c := range cases {
		got, err := ParseWords(c.in, MaxTags, MaxTagLen)
		if (err == nil) != c.ok {
			t.Errorf("ParseWords(%q) err = %v, want ok=%v", c.in, err, c.ok)
			continue
		}
		if c.ok && strings.Join(got, "|") != c.want {
			t.Errorf("ParseWords(%q) = %v, want %s", c.in, got, c.want)
		}
	}
}

func TestEncodeProfile(t *testing.T) {
	if _, err := EncodeProfile("go", strings.Repeat("x", MaxBio+1)); err == nil {
		t.Errorf("a bio over MaxBio must be refused")
	}
	raw, err := EncodeProfile("go,gno", "line one\nline two")
	if err != nil {
		t.Fatal(err.Error())
	}
	p := decodeProfile(raw)
	if strings.Join(p.Interests, ",") != "go,gno" || p.Bio != "line one\nline two" {
		t.Errorf("round trip = %v", p)
	}
}

// The successor's extension rides beside the base, joined on the edge key.
func TestRichJoinsBaseAndExtension(t *testing.T) {
	base := newRoot(t)
	both(t, base, "", alice, bob, 80, 70)
	set(t, base, "", alice, carol, 30, 1)

	ext := lineage.New()
	must(t, ext.Set(EdgeKey("", alice, bob), EncodeTags(1, 80, []string{"climbing", "go"})))
	must(t, ext.Set(EdgeKey("", alice, dave), EncodeTags(1, 10, []string{"dangling"}))) // its edge does not exist
	raw, _ := EncodeProfile("go", "hi")
	must(t, ext.Set(ProfileKey(alice), raw))

	r := Enrich(base.View(), ext.View())
	if got := strings.Join(r.Tags("", alice, bob), ","); got != "climbing,go" {
		t.Errorf("Tags = %q", got)
	}
	if p, ok := r.Profile(alice); !ok || p.Bio != "hi" {
		t.Errorf("Profile = %v %v", p, ok)
	}
	if r.Mutual("", alice, bob) != 70 {
		t.Errorf("Rich is a Reader too")
	}
	var got []string
	for _, e := range r.OutTagged("", alice, 0) {
		got = append(got, e.To.String()[:6]+":"+strings.Join(e.Tags, "+"))
	}
	if len(got) != 2 {
		t.Errorf("OutTagged must list the base edges only, got %v", got)
	}
	// The base keeps receiving writes; the join sees them at once.
	set(t, base, "", alice, dave, 10, 2)
	if len(r.OutTagged("", alice, 0)) != 3 {
		t.Errorf("a base write must show through the join")
	}
	// A tag written for another declaration never attaches to this one
	// (round-2 review: the old row reattached to a re-created edge).
	if tags := r.Tags("", alice, dave); tags != nil {
		t.Errorf("stale tags reattached: %v", tags)
	}
	set(t, base, "", alice, bob, 0, 3)
	set(t, base, "", alice, bob, 80, 4)
	if tags := r.Tags("", alice, bob); tags != nil {
		t.Errorf("an edge removed and declared again starts without tags, got %v", tags)
	}
	// Same block (round-3 review): a veto re-declared at the tags' own height
	// does not wear them either.
	must(t, ext.Set(EdgeKey("", alice, bob), EncodeTags(5, 80, []string{"friend"})))
	set(t, base, "", alice, bob, 80, 5)
	if got := strings.Join(r.Tags("", alice, bob), ","); got != "friend" {
		t.Errorf("tags for this very edge show: %q", got)
	}
	set(t, base, "", alice, bob, 0, 5)
	set(t, base, "", alice, bob, -100, 5)
	if tags := r.Tags("", alice, bob); tags != nil {
		t.Errorf("a veto in the same block must not wear the old tags, got %v", tags)
	}
}

// counting is an extension map that counts every row it hands out.
type counting struct {
	lineage.Reader
	rows *int
}

func (c counting) Get(k string) (string, bool) {
	*c.rows++
	return c.Reader.Get(k)
}

func (c counting) Iterate(start, end string, cb func(k, v string) bool) bool {
	return c.Reader.Iterate(start, end, func(k, v string) bool {
		*c.rows++
		return cb(k, v)
	})
}

// Round-3 review: OutTagged walked the extension under from's prefix, where
// tag rows of edges removed through the base directly pile up unbounded.
// Now it reads Out, then one extension row per edge it returns.
func TestOutTaggedIgnoresStaleTagRows(t *testing.T) {
	base := newRoot(t)
	set(t, base, "", alice, bob, 80, 1)
	set(t, base, "", alice, carol, 30, 1)
	ext := lineage.New()
	must(t, ext.Set(EdgeKey("", alice, bob), EncodeTags(1, 80, []string{"go"})))
	for i := 0; i < 3*MaxOut; i++ { // stale: no base edge behind any of them
		must(t, ext.Set(EdgeKey("", alice, who(i)), EncodeTags(1, 10, []string{"gone"})))
	}
	rows := 0
	r := Enrich(base.View(), counting{Reader: ext.View(), rows: &rows})
	got := r.OutTagged("", alice, 0)
	if len(got) != 2 || got[0].To != bob || strings.Join(got[0].Tags, ",") != "go" || got[1].Tags != nil {
		t.Errorf("OutTagged = %v", got)
	}
	if rows > 2 {
		t.Errorf("OutTagged read %d extension rows for 2 edges: it must not walk stale ones", rows)
	}
	rows = 0
	if got := r.OutTagged("", alice, 1); len(got) != 1 || rows != 1 {
		t.Errorf("a limit of 1 reads one extension row, read %d", rows)
	}
}
