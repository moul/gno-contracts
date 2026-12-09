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
	must(t, base.Set("", alice, carol, 30, 1))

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
	must(t, base.Set("", alice, dave, 10, 2))
	if len(r.OutTagged("", alice, 0)) != 3 {
		t.Errorf("a base write must show through the join")
	}
	// A tag written for another declaration never attaches to this one
	// (round-2 review: the old row reattached to a re-created edge).
	if tags := r.Tags("", alice, dave); tags != nil {
		t.Errorf("stale tags reattached: %v", tags)
	}
	must(t, base.Set("", alice, bob, 0, 3))
	must(t, base.Set("", alice, bob, 80, 4))
	if tags := r.Tags("", alice, bob); tags != nil {
		t.Errorf("an edge removed and declared again starts without tags, got %v", tags)
	}
	// Same block (round-3 review): a veto re-declared at the tags' own height
	// does not wear them either.
	must(t, ext.Set(EdgeKey("", alice, bob), EncodeTags(5, 80, []string{"friend"})))
	must(t, base.Set("", alice, bob, 80, 5))
	if got := strings.Join(r.Tags("", alice, bob), ","); got != "friend" {
		t.Errorf("tags for this very edge show: %q", got)
	}
	must(t, base.Set("", alice, bob, 0, 5))
	must(t, base.Set("", alice, bob, -100, 5))
	if tags := r.Tags("", alice, bob); tags != nil {
		t.Errorf("a veto in the same block must not wear the old tags, got %v", tags)
	}
}
