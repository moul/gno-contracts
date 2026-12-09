package page

import (
	"strings"
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/nt/testutils/v0"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
)

func pair() *graph.Graph {
	g, _ := graph.NewRoot("", graph.Options{})
	g.Set("", alice, bob, 80, 1)
	g.Set("", bob, alice, 70, 2)
	return g
}

func ExampleDeclared() {
	print(Declared(pair().View(), Options{Base: "/r/x"}, alice))
	// Output:
	// ## Declared
	// | for | weight | mutual | since block |
	// | --- | --- | --- | --- |
	// | [g1vfhkyh…vdhu](/r/x:g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu) | 80 | 70 | 1 |
}

func TestEverySectionChecksTheScope(t *testing.T) {
	r := pair().View()
	o := Options{Base: "/r/x", Scope: "[x](javascript:y)"}
	sections := map[string]string{
		"Address":       Address(r, o, alice),
		"Header":        Header(r, o, alice),
		"People":        People(r, o, alice),
		"Suggested":     Suggested(r, o, alice),
		"Matches":       Matches(r, o, alice),
		"Declared":      Declared(r, o, alice),
		"DeclaredAbout": DeclaredAbout(r, o, alice, ""),
	}
	for _, name := range []string{"Address", "Header", "People", "Suggested", "Matches", "Declared", "DeclaredAbout"} {
		got := sections[name]
		if !strings.HasPrefix(got, "# Bad scope") {
			t.Errorf("%s with a bad scope = %q", name, got)
		}
	}
}

func TestAddressLinksCarryTheScope(t *testing.T) {
	g, _ := graph.NewRoot("", graph.Options{})
	g.Set("dao:", alice, bob, 80, 1)
	g.Set("dao:", bob, alice, 70, 2)
	got := Address(g.View(), Options{Base: "/r/x", Actions: "gno.land/r/x", Scope: "dao:"}, alice)
	for _, want := range []string{
		"scope `dao:`",
		"(/r/x:" + bob.String() + "?scope=dao:)",
		"func=Propose&scope=dao%3A&to=" + alice.String(),
		"## Declared about them",
	} {
		if !strings.Contains(got, want) {
			t.Errorf("page lacks %q:\n%s", want, got)
		}
	}
}
