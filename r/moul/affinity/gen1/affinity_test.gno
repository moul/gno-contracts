package gen1

import (
	"strconv"
	"strings"
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/moul/affinity/page/v0"
	"gno.land/p/nt/ownable/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	alice    = testutils.TestAddress("alice")
	bob      = testutils.TestAddress("bob")
	carol    = testutils.TestAddress("carol")
	stranger = testutils.TestAddress("stranger")

	testHeir  = "gno.land/r/moul/affinity/heirtest"
	extPath   = "gno.land/r/moul/affinity/exttest"
	otherPath = "gno.land/r/moul/affinity/other"
)

// admin stands in for the deployer. Under gno test, init runs with no
// transaction around it, so OriginCaller is empty there; on chain it is the
// MsgAddPackage signer. reset installs admin the way init installs the signer.
var admin = testutils.TestAddress("admin")

// reset puts the realm back to its deploy state. Realm globals live for the
// whole test binary and examples run after every Test.
func reset() {
	g = mustGraph()
	extension = ""
	heirReader, hasHeir = graph.View{}, false
	owner = ownable.NewWithAddress(admin)
}

func TestSetIsAlwaysTheCaller(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Set(cross(cur), "", bob, 80)
	testing.SetRealm(testing.NewUserRealm(bob))
	Set(cross(cur), "", alice, 60)

	r := Reader()
	uassert.Equal(t, 60, r.Mutual("", alice, bob))
	e, ok := r.Edge("", alice, bob)
	uassert.True(t, ok)
	uassert.Equal(t, 80, e.Weight)

	testing.SetRealm(testing.NewUserRealm(alice))
	Propose(cross(cur), "", bob)
	uassert.Equal(t, 1, len(r.Matches("", bob, 0)))

	testing.SetRealm(testing.NewUserRealm(bob))
	Remove(cross(cur), "", alice)
	uassert.Equal(t, 0, len(r.Matches("", alice, 0)), "removing the edge dissolves the match")
}

func TestOwnerPowersAreTheOwners(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(stranger))
	uassert.AbortsContains(t, cur, "unauthorized", func() { Pause(cross(cur), testHeir) })
	testing.SetRealm(testing.NewUserRealm(stranger))
	uassert.AbortsContains(t, cur, "unauthorized", func() { Freeze(cross(cur)) })
	testing.SetRealm(testing.NewUserRealm(stranger))
	uassert.AbortsContains(t, cur, "unauthorized", func() { AllowExtension(cross(cur), extPath) })
	uassert.Equal(t, "live", State())
}

// Only the named heir of a paused graph registers a reader, and only the
// View of its own heir graph over this one; only once; and the owner can no
// longer name another heir.
func TestHeirReader(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Set(cross(cur), "", bob, 80)
	heir, err := graph.NewChild("", Reader(), graph.Options{Heir: true})
	uassert.NoError(t, err)
	other, _ := graph.NewRoot("", graph.Options{})
	notHeir, _ := graph.NewChild("x:", Reader(), graph.Options{})

	testing.SetRealm(testing.NewCodeRealm(testHeir))
	uassert.AbortsContains(t, cur, "unauthorized", func() { SetHeirReader(cross(cur), heir.View()) })

	testing.SetRealm(testing.NewUserRealm(Owner()))
	Pause(cross(cur), testHeir)
	testing.SetRealm(testing.NewCodeRealm(otherPath))
	uassert.AbortsContains(t, cur, "unauthorized", func() { SetHeirReader(cross(cur), heir.View()) })
	for _, v := range []graph.View{other.View(), notHeir.View(), Reader()} {
		testing.SetRealm(testing.NewCodeRealm(testHeir))
		uassert.AbortsContains(t, cur, "not an heir", func() { SetHeirReader(cross(cur), v) })
	}
	_, ok := HeirReader()
	uassert.False(t, ok)

	testing.SetRealm(testing.NewCodeRealm(testHeir))
	SetHeirReader(cross(cur), heir.View())
	r, ok := HeirReader()
	uassert.True(t, ok)
	e, _ := r.Edge("", alice, bob)
	uassert.Equal(t, 80, e.Weight)
	testing.SetRealm(testing.NewCodeRealm(testHeir))
	uassert.AbortsContains(t, cur, "registered already", func() { SetHeirReader(cross(cur), heir.View()) })
	testing.SetRealm(testing.NewUserRealm(Owner()))
	uassert.AbortsContains(t, cur, "already acted", func() { Pause(cross(cur), otherPath) })
}

func TestPausedHeirMigratesOnly(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Set(cross(cur), "", bob, 80)
	testing.SetRealm(testing.NewUserRealm(bob))
	Set(cross(cur), "", alice, 70)
	rows := Rows()

	testing.SetRealm(testing.NewUserRealm(Owner()))
	Pause(cross(cur), testHeir)
	uassert.Equal(t, "paused", State())
	uassert.Equal(t, testHeir, Heir())

	// Nobody writes, users included.
	testing.SetRealm(testing.NewUserRealm(carol))
	uassert.AbortsContains(t, cur, "paused", func() { Set(cross(cur), "", alice, 10) })

	// A stranger realm, or a user, cannot act as the heir.
	testing.SetRealm(testing.NewCodeRealm(otherPath))
	uassert.AbortsContains(t, cur, "is not the heir", func() { Migrate(cross(cur), 1) })
	testing.SetRealm(testing.NewUserRealm(stranger))
	uassert.AbortsContains(t, cur, "is not the heir", func() { Migrate(cross(cur), 1) })

	// The heir cannot write either: its only power is migrate.
	testing.SetRealm(testing.NewCodeRealm(testHeir))
	uassert.AbortsContains(t, cur, "paused", func() { Set(cross(cur), "", alice, 10) })

	testing.SetRealm(testing.NewCodeRealm(testHeir))
	got := Migrate(cross(cur), 3)
	uassert.Equal(t, 3, len(got))
	uassert.Equal(t, rows-3, Rows())

	// Once the heir has acted, the owner cannot name another one.
	testing.SetRealm(testing.NewUserRealm(Owner()))
	uassert.AbortsContains(t, cur, "already acted", func() { Pause(cross(cur), otherPath) })
}

// In-edges past one page are reachable from the page itself.
func TestInPages(cur realm, t *testing.T) {
	reset()
	for i := 0; i < page.Rows+3; i++ {
		testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("fan" + strconv.Itoa(i))))
		Set(cross(cur), "", alice, 10)
	}
	pg := Render(alice.String())
	uassert.True(t, strings.Contains(pg, "?in="), "a full page links to the next")
	i := strings.Index(pg, "?in=")
	after := pg[i+4 : i+4+40]
	next := Render(alice.String() + "?in=" + after)
	uassert.True(t, strings.Contains(next, "# Declared about"), next)
	uassert.Equal(t, 3, strings.Count(next, "| 10 |"), next)
}

// Pause is one way (round-4 review: an heir may write the moment it is
// named, and a parent written again after a Resume had its later edges
// shadowed by the heir's older copies). Pausing again only renames the heir,
// while the first has done nothing, and the graph never turns writable.
func TestPauseIsOneWay(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(Owner()))
	Pause(cross(cur), testHeir)
	testing.SetRealm(testing.NewUserRealm(Owner()))
	Pause(cross(cur), otherPath)
	uassert.Equal(t, "paused", State())
	uassert.Equal(t, otherPath, Heir())
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "paused", func() { Set(cross(cur), "", bob, 5) })
	testing.SetRealm(testing.NewCodeRealm(testHeir))
	uassert.AbortsContains(t, cur, "is not the heir", func() { Migrate(cross(cur), 1) })
}

func TestFrozenNobodyWrites(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Set(cross(cur), "", bob, 80)
	testing.SetRealm(testing.NewUserRealm(Owner()))
	Freeze(cross(cur))
	uassert.Equal(t, "frozen", State())

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "frozen", func() { Set(cross(cur), "", bob, 10) })
	testing.SetRealm(testing.NewUserRealm(Owner()))
	uassert.AbortsContains(t, cur, "frozen", func() { Set(cross(cur), "", bob, 10) })
	testing.SetRealm(testing.NewUserRealm(Owner()))
	uassert.AbortsContains(t, cur, "only a live map can be paused", func() { Pause(cross(cur), testHeir) })
	testing.SetRealm(testing.NewCodeRealm(testHeir))
	uassert.AbortsContains(t, cur, "only a paused map has an heir", func() { Migrate(cross(cur), 1) })
	uassert.Equal(t, 80, Reader().Out("", alice, 1)[0].Weight, "reads keep working")
}

func TestExtensionWritesForTheSignerOnly(cur realm, t *testing.T) {
	reset()
	testing.SetOriginCaller(carol)
	testing.SetRealm(testing.NewCodeRealm(extPath))
	uassert.AbortsContains(t, cur, "not the registered extension", func() { ExtSet(cross(cur), "", bob, 40) })

	testing.SetRealm(testing.NewUserRealm(Owner()))
	AllowExtension(cross(cur), extPath)
	uassert.Equal(t, extPath, Extension())

	testing.SetOriginCaller(carol)
	testing.SetRealm(testing.NewCodeRealm(extPath))
	ExtSet(cross(cur), "", bob, 40)
	e, ok := Reader().Edge("", carol, bob)
	uassert.True(t, ok, "attributed to the signer")
	uassert.Equal(t, 40, e.Weight)

	// Another realm still cannot, and a user calling directly cannot either.
	testing.SetRealm(testing.NewCodeRealm(otherPath))
	uassert.AbortsContains(t, cur, "not the registered extension", func() { ExtSet(cross(cur), "", bob, 40) })
	testing.SetRealm(testing.NewUserRealm(carol))
	uassert.AbortsContains(t, cur, "not the registered extension", func() { ExtSet(cross(cur), "", bob, 40) })
}

func TestRenderEscapesAndRoutes(cur realm, t *testing.T) {
	reset()
	uassert.True(t, strings.Contains(Render("nope"), "No such address"))
	uassert.True(t, strings.Contains(Render("?scope=Bad"), "Bad scope"))
	// A scope with '-' and '_' shows as typed: no backslash inside a code span
	// (round-1 review: InlineCode over an already escaped string doubled it).
	// An uppercase spelling of an address is not a second identity.
	upper := strings.ToUpper(alice.String())
	uassert.True(t, strings.Contains(Render(upper), "No such address"))
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "lowercase", func() { Set(cross(cur), "", address(upper), 100) })
	page := Render(alice.String() + "?scope=dao:grants_2026-q1")
	uassert.True(t, strings.Contains(page, "`dao:grants_2026-q1`"), page)
	uassert.False(t, strings.Contains(page, `\_`), page)
}

// The home page points a visitor at the registered extension by name, not by
// a full path a phone cannot show (onyx's namespace is an address).
func TestRenderHomeNamesTheExtension(cur realm, t *testing.T) {
	reset()
	extension = "gno.land/r/g1jutn0scfag6kp4cty4z3j35nz4jln9lr926j6z/affinity/gen2/v1"
	home := Render("")
	link := "[affinity/gen2/v1](/r/g1jutn0scfag6kp4cty4z3j35nz4jln9lr926j6z/affinity/gen2/v1)"
	uassert.True(t, strings.Contains(home, "**Want tags and a profile?** Declare in "+link+" instead"), home)
	uassert.True(t, strings.Contains(home, "| live | 0 | "+link+" | none |"), home)
}

func ExampleRender() {
	reset()
	print(Render(""))
	// Output:
	// # Affinity, generation 1
	// Say who you would like to build with: rate anyone from -100 (keep away) to 100. Only what is mutual counts, and the graph turns it into clusters, suggestions and matches. A declaration is public; a private one is further down.
	//
	// ## Take part
	// 1. [Declare an affinity](/r/moul/affinity/gen1/v0$help&func=Set&scope=&to=&weight=50): their address and a weight. An empty scope is the global web; 0 removes it.
	// 2. [Propose a match](/r/moul/affinity/gen1/v0$help&func=Propose&scope=&to=) once it is mutual. It holds until one of you unmatches or rates the other 0 or below, or a stronger match bumps it.
	// 3. Open your page: this one followed by `:<your address>` shows your ties, who you might like and your matches; add `?scope=<scope>` for another scope.
	//
	// Your cluster moves when you write. [Refresh my cluster](/r/moul/affinity/gen1/v0$help&func=Refresh&scope=) catches it up without a write.
	//
	// | state | rows stored | extended by | heir |
	// | --- | --- | --- | --- |
	// | live | 0 | none | none |
	//
	// ## Keep it private
	// A private declaration names nobody: you commit a hash only the person it is for can recognize, and when they answer it with Reveal, both edges appear. Everyone sees that you committed, nobody else can tell toward whom. Compute the hash locally with `graph.CommitTag` after publishing your X25519 key, never through a node.
	//
	// [Publish my key](/r/moul/affinity/gen1/v0$help&func=SetPublicKey&key=) · [Commit](/r/moul/affinity/gen1/v0$help&func=Commit&scope=&tag=) · [Answer a commitment](/r/moul/affinity/gen1/v0$help&func=Reveal&dir=&myTag=&myWeight=&scope=&theirWeight=&to=)
	//
	// ## Read it from your realm
	// ```go
	// r := gen1.Reader() // affinity.Reader, read-only
	// r.Suggest("", addr, 5)   // people addr may like
	// r.Matches("", addr, 0)   // addr's matches
	// ```
	// ## Build on it
	// - **Follow**: `graph.NewChild("yours:", gen1.Reader(), graph.Options{})` reads every other scope live from here and owns yours.
	// - **Extend**: a successor registered by the owner writes base edges here for its users, and adds what this generation lacks.
}

func ExampleRender_address() {
	reset()
	g.Set("", alice, bob, 80, 10)
	g.Set("", bob, alice, 70, 11)
	g.Set("", bob, carol, 90, 12)
	g.Set("", carol, bob, 90, 13)
	print(Render(alice.String()))
	// Output:
	// # Affinity of `g1v9kxjc…40gh`
	// `g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh` · scope `global` · cluster [g1v9kxjc…40gh](/r/moul/affinity/gen1/v0:g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh)
	//
	// [Declare an affinity for them](/r/moul/affinity/gen1/v0$help&func=Set&scope=&to=g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh&weight=50) · [Propose a match](/r/moul/affinity/gen1/v0$help&func=Propose&scope=&to=g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh)
	//
	// ## People
	// | who | mutual affinity | their cluster |
	// | --- | --- | --- |
	// | [g1vfhkyh…vdhu](/r/moul/affinity/gen1/v0:g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu) | 70 | [g1v9kxjc…40gh](/r/moul/affinity/gen1/v0:g1v9kxjcm9ta047h6lta047h6lta047h6lzd40gh) |
	//
	// ## People they may like
	// | who | score | via mutual friends |
	// | --- | --- | --- |
	// | [g1vdshym…sz94](/r/moul/affinity/gen1/v0:g1vdshymmvta047h6lta047h6lta047h6l2asz94) | 63 | 1 |
	//
	// ## Matches
	// *No match yet. Propose to somebody you share a mutual affinity with.*
	//
	// ## Declared
	// | for | weight | mutual | since block |
	// | --- | --- | --- | --- |
	// | [g1vfhkyh…vdhu](/r/moul/affinity/gen1/v0:g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu) | 80 | 70 | 10 |
	//
	// ## Declared about them
	// | by | weight |
	// | --- | --- |
	// | [g1vfhkyh…vdhu](/r/moul/affinity/gen1/v0:g1vfhkyh6lta047h6lta047h6lta047h6l03vdhu) | 70 |
}
