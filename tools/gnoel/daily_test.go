package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeChain answers vm/qeval like a Gno RPC serving r/moul/advent.
type fakeChain struct {
	mu        sync.Mutex
	doors     []door
	attempts  map[int][]publicAttempt
	migration string     // what v3's Migration() answers
	v1        *fakeChain // answers for an advent/v1 path, when set
	status    []int      // HTTP status per request, then 200
	hits      int
}

func (c *fakeChain) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.hits++
	if len(c.status) > 0 {
		code := c.status[0]
		c.status = c.status[1:]
		if code != http.StatusOK {
			w.Header().Set("Retry-After", "7")
			w.WriteHeader(code)
			return
		}
	}
	var req struct{ Params struct{ Data string } }
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	raw, _ := base64.StdEncoding.DecodeString(req.Params.Data)
	_, versioned, _ := strings.Cut(string(raw), "/advent/")
	version, expr, _ := strings.Cut(versioned, ".")
	if version == "v1" && c.v1 != nil {
		c = c.v1
	}
	var out strings.Builder
	switch {
	case expr == "Migration()":
		out.WriteString(c.migration)
	case expr == "Calendar()":
		for _, d := range c.doors {
			fmt.Fprintf(&out, "%d\t%d\t%d\t0\t%d\t%s\t%s\t%s\n", d.day, d.submitted, d.reviewed, d.reviewFrom, d.publicKey,
				base64.StdEncoding.EncodeToString([]byte(d.title)), base64.StdEncoding.EncodeToString([]byte(d.clue)))
		}
	case strings.HasPrefix(expr, "Attempts("):
		var day, start int
		fmt.Sscanf(expr, "Attempts(%d,%d)", &day, &start)
		for _, a := range c.attempts[day] {
			if a.id >= start {
				fmt.Fprintf(&out, "%d\t%s\t%s\t%s\t%d\t%s\n", a.id, a.player, a.commitment, a.sealedSalt, a.status, a.origin)
			}
		}
	default:
		json.NewEncoder(w).Encode(map[string]any{"result": map[string]any{"response": map[string]any{
			"ResponseBase": map[string]any{"Error": map[string]string{"x": "y"}, "Log": "unknown expression " + expr}}}})
		return
	}
	json.NewEncoder(w).Encode(map[string]any{"result": map[string]any{"response": map[string]any{
		"ResponseBase": map[string]any{"Data": []byte(fmt.Sprintf("(%q string)", out.String())), "Error": nil}}}})
}

type txCall struct {
	fn     string
	args   []string
	remote string
}

// fakeGnokey records what would have been signed and signs nothing.
func fakeGnokey(t *testing.T) *[]txCall {
	t.Helper()
	var calls []txCall
	prevRun, prevClock, prevSleep := runGnokey, clock, sleep
	t.Cleanup(func() { runGnokey, clock, sleep = prevRun, prevClock, prevSleep })
	sleep = func(time.Duration) {}
	runGnokey = func(args []string) error {
		var c txCall
		for i := 0; i+1 < len(args); i++ {
			switch args[i] {
			case "-func":
				c.fn = args[i+1]
			case "-args":
				c.args = append(c.args, args[i+1])
			case "-remote":
				c.remote = args[i+1]
			}
		}
		calls = append(calls, c)
		return nil
	}
	return &calls
}

// testPlan copies testdata/plan, gives it a fresh door key and points it at
// the fake chain.
func testPlan(t *testing.T, rpc ...string) (*plan, *rsa.PrivateKey, string) {
	t.Helper()
	dir := t.TempDir()
	if err := os.CopyFS(dir, os.DirFS("testdata/plan")); err != nil {
		t.Fatal(err)
	}
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	pemKey := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)})
	if err := os.WriteFile(filepath.Join(dir, "gnoel.pem"), pemKey, 0o600); err != nil {
		t.Fatal(err)
	}
	p, err := loadPlan(dir)
	if err != nil {
		t.Fatal(err)
	}
	p.rpc = rpc
	spki, _ := x509.MarshalPKIXPublicKey(&key.PublicKey)
	return p, key, hex.EncodeToString(spki)
}

func paris(t *testing.T, s string) time.Time {
	t.Helper()
	at, err := time.Parse(time.RFC3339, s)
	if err != nil {
		t.Fatal(err)
	}
	return at
}

func TestDaily(t *testing.T) {
	const (
		title1 = "The Snow Ledger"
		clue1  = "I am written once and read by everyone, yet nobody can erase me. What am I?"
		title2 = "A Lantern in the Mempool"
		clue2  = "I wait in line with strangers until a proposer picks me. What am I?"
	)
	other, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	otherSPKI, _ := x509.MarshalPKIXPublicKey(&other.PublicKey)
	for _, tt := range []struct {
		name      string
		now       string
		chain     func(key string) []door
		rotate    bool     // rotate_door_key in plan.toml
		wantCalls []string // "Func day"
		wantHuman string   // substring of the needs-a-human line, "" for none
	}{
		{
			name:      "due and accepted publishes",
			now:       "2026-12-01T00:30:00+01:00",
			wantCalls: []string{"Publish 1"},
		},
		{
			name:      "not yet due does nothing",
			now:       "2026-11-30T23:59:00+01:00",
			wantCalls: nil,
		},
		{
			name: "publish_at overrides midnight",
			now:  "2026-12-02T18:00:00+01:00",
			chain: func(key string) []door {
				return []door{{day: 1, publicKey: key, title: title1, clue: clue1}}
			},
			wantCalls: []string{"Publish 2"},
		},
		{
			name: "already published is skipped",
			now:  "2026-12-02T19:00:00+01:00",
			chain: func(key string) []door {
				return []door{{day: 1, publicKey: key, title: title1, clue: clue1}, {day: 2, publicKey: key, title: title2, clue: clue2 + "\n"}}
			},
			wantCalls: nil,
		},
		{
			name: "draft does not publish",
			now:  "2026-12-03T00:15:00+01:00",
			chain: func(key string) []door {
				return []door{{day: 1, publicKey: key, title: title1, clue: clue1}, {day: 2, publicKey: key, title: title2, clue: clue2}}
			},
			wantCalls: nil,
			wantHuman: "day 3 is due since 2026-12-03T00:00:00+01:00 and is draft",
		},
		{
			name: "clue drift triggers edit",
			now:  "2026-12-01T09:00:00+01:00",
			chain: func(key string) []door {
				return []door{{day: 1, publicKey: key, title: title1, clue: "I am writen once"}}
			},
			wantCalls: []string{"UpdateClue 1"},
		},
		{
			name: "title mismatch is only reported",
			now:  "2026-12-01T09:00:00+01:00",
			chain: func(key string) []door {
				return []door{{day: 1, publicKey: key, title: "The Snow Ledgr", clue: clue1}}
			},
			wantCalls: nil,
			wantHuman: "day 1 title on chain",
		},
		{
			name: "a door key that is not the pinned one never publishes",
			now:  "2026-12-02T19:00:00+01:00",
			chain: func(string) []door {
				return []door{{day: 1, publicKey: hex.EncodeToString(otherSPKI), title: title1, clue: clue1}}
			},
			wantCalls: nil,
			wantHuman: "does not match the key pinned on day 1",
		},
		{
			name: "rotate_door_key opens the next door with door_key",
			now:  "2026-12-02T19:00:00+01:00",
			chain: func(string) []door {
				return []door{{day: 1, publicKey: hex.EncodeToString(otherSPKI), title: title1, clue: clue1}}
			},
			rotate:    true,
			wantCalls: []string{"Publish 2"},
		},
	} {
		t.Run(tt.name, func(t *testing.T) {
			calls := fakeGnokey(t)
			chain := &fakeChain{}
			srv := httptest.NewServer(chain)
			defer srv.Close()
			p, _, spki := testPlan(t, srv.URL)
			p.rotateDoorKey = tt.rotate
			if tt.chain != nil {
				chain.doors = tt.chain(spki)
			}
			now := paris(t, tt.now)
			clock = func() time.Time { return now }
			err := daily(p, p.options(true), now, filepath.Join(t.TempDir(), "observed.json"), io.Discard)

			var got []string
			for _, c := range *calls {
				got = append(got, c.fn+" "+c.args[0])
				if c.remote != srv.URL {
					t.Errorf("%s broadcast to %q", c.fn, c.remote)
				}
				switch c.fn {
				case "Publish":
					day, _ := strconv.Atoi(c.args[0])
					d := p.doors[day]
					reviewFrom, _ := strconv.ParseInt(c.args[4], 10, 64)
					if c.args[1] != d.title || c.args[2] != d.clue || c.args[3] != spki || reviewFrom != now.Add(time.Hour).Unix() {
						t.Errorf("Publish args = %q", c.args)
					}
				case "UpdateClue":
					if c.args[1] != clue1 {
						t.Errorf("UpdateClue clue = %q", c.args[1])
					}
				}
			}
			if strings.Join(got, ",") != strings.Join(tt.wantCalls, ",") {
				t.Errorf("calls = %q, want %q", got, tt.wantCalls)
			}
			var human needsHuman
			switch {
			case tt.wantHuman == "" && err != nil:
				t.Errorf("unexpected error: %v", err)
			case tt.wantHuman != "" && (!errors.As(err, &human) || !strings.Contains(err.Error(), tt.wantHuman)):
				t.Errorf("err = %v, want needs a human with %q", err, tt.wantHuman)
			}
		})
	}
}

// TestDailyReview runs the script twice, an hour apart, like the timer does:
// the first run only observes the guess, the second reviews it.
func TestDailyReview(t *testing.T) {
	calls := fakeGnokey(t)
	chain := &fakeChain{}
	srv := httptest.NewServer(chain)
	defer srv.Close()
	p, key, spki := testPlan(t, srv.URL)
	opts := p.options(true)
	player := "g1manfred47kzduec920z88wfr64ylksmdcedlf5"
	right, rightSalt, err := seal(opts, 1, player, "Fake Answer One", &key.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	wrong, wrongSalt, err := seal(opts, 1, player, "a wrong guess", &key.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	first := paris(t, "2026-12-01T10:00:00+01:00")
	chain.doors = []door{{day: 1, submitted: 2, reviewFrom: first.Add(-time.Hour).Unix(), publicKey: spki,
		title: "The Snow Ledger", clue: "I am written once and read by everyone, yet nobody can erase me. What am I?"}}
	chain.attempts = map[int][]publicAttempt{1: {
		{id: 1, player: player, commitment: right, sealedSalt: rightSalt, status: 1},
		{id: 2, player: player, commitment: wrong, sealedSalt: wrongSalt, status: 1},
	}}
	state := filepath.Join(t.TempDir(), "observed.json")
	for _, at := range []time.Time{first, first.Add(30 * time.Minute), first.Add(time.Hour)} {
		clock = func() time.Time { return at }
		if err := daily(p, opts, at, state, io.Discard); err != nil {
			t.Fatal(err)
		}
	}
	if len(*calls) != 1 || (*calls)[0].fn != "Review" || (*calls)[0].args[2] != "10" {
		t.Fatalf("calls = %+v, want one Review with verdicts 10", *calls)
	}
}

// TestDailyReviewKeys reviews each door with the plan key that matches the
// key it pins: door 1 still pins the v1 key, kept in old_door_keys, door 2
// pins door_key, and door 3 pins a key the plan does not hold.
func TestDailyReviewKeys(t *testing.T) {
	calls := fakeGnokey(t)
	chain := &fakeChain{}
	srv := httptest.NewServer(chain)
	defer srv.Close()
	p, key, spki := testPlan(t, srv.URL)
	old, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	oldPath := filepath.Join(p.dir, "v1.pem")
	if err := os.WriteFile(oldPath, pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(old)}), 0o600); err != nil {
		t.Fatal(err)
	}
	p.oldDoorKeys = []string{oldPath}
	oldSPKI, _ := x509.MarshalPKIXPublicKey(&old.PublicKey)
	stranger, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	strangerSPKI, _ := x509.MarshalPKIXPublicKey(&stranger.PublicKey)

	opts := p.options(true)
	player := "g1manfred47kzduec920z88wfr64ylksmdcedlf5"
	first := paris(t, "2026-12-03T10:00:00+01:00")
	chain.attempts = map[int][]publicAttempt{}
	for _, d := range []struct {
		day    int
		pinned string
		pub    *rsa.PublicKey
		answer string
	}{
		{1, hex.EncodeToString(oldSPKI), &old.PublicKey, "fake answer one"},
		{2, spki, &key.PublicKey, "fake answer two"},
		{3, hex.EncodeToString(strangerSPKI), &stranger.PublicKey, "anything"},
	} {
		sum, salt, err := seal(opts, d.day, player, d.answer, d.pub)
		if err != nil {
			t.Fatal(err)
		}
		chain.doors = append(chain.doors, door{day: d.day, submitted: 1, reviewFrom: first.Add(-time.Hour).Unix(), publicKey: d.pinned,
			title: p.doors[d.day].title, clue: p.doors[d.day].clue})
		chain.attempts[d.day] = []publicAttempt{{id: 1, player: player, commitment: sum, sealedSalt: salt, status: 1}}
	}
	state := filepath.Join(t.TempDir(), "observed.json")
	var last error
	for _, at := range []time.Time{first, first.Add(time.Hour)} {
		clock = func() time.Time { return at }
		last = daily(p, opts, at, state, io.Discard)
	}
	var human needsHuman
	if !errors.As(last, &human) || !strings.Contains(last.Error(), "day 3 has 1 pending guess(es) and no key in the plan matches") {
		t.Fatalf("err = %v, want a human for day 3", last)
	}
	var got []string
	for _, c := range *calls {
		got = append(got, c.fn+" "+c.args[0]+" "+c.args[2])
	}
	if strings.Join(got, ",") != "Review 1 1,Review 2 1" {
		t.Fatalf("calls = %q, want doors 1 and 2 solved, each with its own key", got)
	}
}

func TestQueryFallback(t *testing.T) {
	for _, tt := range []struct {
		name      string
		status    [][]int // per endpoint
		wantFrom  int     // index of the endpoint that answers, -1 for an error
		wantSleep []time.Duration
	}{
		{"first answers", [][]int{{200}, {200}}, 0, nil},
		{"429 falls back to the next rpc", [][]int{{429}, {200}}, 1, nil},
		{"5xx falls back too", [][]int{{502}, {200}}, 1, nil},
		{"a refused connection falls back", [][]int{nil, {200}}, 1, nil},
		{"every endpoint keeps refusing", [][]int{{429, 429, 429}, {503, 503, 503}}, -1, []time.Duration{7 * time.Second, 7 * time.Second}},
		{"retry after the backoff", [][]int{{429, 200}, {429}}, 0, []time.Duration{7 * time.Second}},
	} {
		t.Run(tt.name, func(t *testing.T) {
			fakeGnokey(t)
			var slept []time.Duration
			sleep = func(d time.Duration) { slept = append(slept, d) }
			var remotes []string
			for _, codes := range tt.status {
				c := &fakeChain{status: codes, doors: []door{{day: 1, publicKey: "k", title: "t", clue: "c"}}}
				srv := httptest.NewServer(c)
				defer srv.Close()
				if codes == nil { // an endpoint that is down: nothing listens
					srv.Close()
				}
				remotes = append(remotes, srv.URL)
			}
			opts := options{realm: defaultRealm, remotes: remotes}
			out, from, err := opts.query("Calendar()")
			if tt.wantFrom < 0 {
				if err == nil {
					t.Fatalf("answer %q from %s, want an error", out, from)
				}
			} else if err != nil || from != remotes[tt.wantFrom] || !strings.HasPrefix(out, "1\t") {
				t.Fatalf("query = %q from %s, %v; want endpoint %d", out, from, err, tt.wantFrom)
			}
			if fmt.Sprint(slept) != fmt.Sprint(tt.wantSleep) {
				t.Errorf("slept %v, want %v", slept, tt.wantSleep)
			}
		})
	}
}

func TestQueryRealmErrorIsFinal(t *testing.T) {
	first, second := &fakeChain{}, &fakeChain{}
	a, b := httptest.NewServer(first), httptest.NewServer(second)
	defer a.Close()
	defer b.Close()
	opts := options{realm: defaultRealm, remotes: []string{a.URL, b.URL}}
	if _, _, err := opts.query("Nope()"); err == nil || !strings.Contains(err.Error(), "unknown expression") {
		t.Fatalf("err = %v", err)
	}
	if second.hits != 0 {
		t.Fatal("a realm error must not be retried elsewhere")
	}
}

func TestPlanCheck(t *testing.T) {
	chain := &fakeChain{}
	srv := httptest.NewServer(chain)
	defer srv.Close()
	p, _, spki := testPlan(t, srv.URL)
	chain.doors = []door{{day: 1, publicKey: spki, title: "The Snow Ledger", clue: "changed"}}
	var out strings.Builder
	if err := planCheck(p, p.options(false), false, &out); err != nil {
		t.Fatalf("%v\n%s", err, out.String())
	}
	got := out.String()
	for _, want := range []string{"The Snow Ledger", "yes", "clue differs on chain", "draft", "skip"} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %q in\n%s", want, got)
		}
	}
	if strings.Contains(strings.ToLower(got), "fake answer") {
		t.Fatalf("plan-check printed an answer:\n%s", got)
	}
}

func TestPlanProblems(t *testing.T) {
	for _, tt := range []struct {
		name  string
		edit  func(dir string) error
		wantf string
	}{
		{"missing clue", func(dir string) error { return os.Remove(filepath.Join(dir, "days/01/clue.md")) }, "day 1: clue.md"},
		{"missing answers", func(dir string) error {
			return os.WriteFile(filepath.Join(dir, "days/02/answers.txt"), []byte("\n  \n"), 0o600)
		}, "day 2: answers.txt holds no answer"},
		{"duplicate title", func(dir string) error {
			return os.WriteFile(filepath.Join(dir, "days/03/door.toml"), []byte("title = \"The Snow Ledger\"\nstatus = \"draft\"\n"), 0o600)
		}, "title already used by day 1"},
		{"bad status", func(dir string) error {
			return os.WriteFile(filepath.Join(dir, "days/03/door.toml"), []byte("title = \"x\"\nstatus = \"maybe\"\n"), 0o600)
		}, `status "maybe"`},
		{"day 25", func(dir string) error { return os.Mkdir(filepath.Join(dir, "days/25"), 0o700) }, "days/25: not a door folder"},
	} {
		t.Run(tt.name, func(t *testing.T) {
			p, _, _ := testPlan(t, "http://unused")
			if err := tt.edit(p.dir); err != nil {
				t.Fatal(err)
			}
			p, err := loadPlan(p.dir)
			if err != nil {
				t.Fatal(err)
			}
			err = planCheck(p, p.options(false), true, io.Discard)
			if err == nil || !strings.Contains(err.Error(), tt.wantf) {
				t.Fatalf("err = %v, want %q", err, tt.wantf)
			}
		})
	}
}

func TestParseTOML(t *testing.T) {
	for _, tt := range []struct {
		src  string
		want string // fmt of the map, or "error"
	}{
		{"a = \"x\" # c\nb = 'y'\n", "map[a:x b:y]"},
		{"rpc = [\n  \"one\", # first\n  \"two\",\n]\n", "map[rpc:[one two]]"},
		{"n = 2_026\nok = true\n", "map[n:2026 ok:true]"},
		{"[table]\na = 1\n", "error"},
		{"a = \"x\"\na = \"y\"\n", "error"},
		{"a = \"unterminated\n", "error"},
		{"a = \"x\" b\n", "error"},
	} {
		got, err := parseTOML(tt.src)
		s := fmt.Sprint(got)
		if err != nil {
			s = "error"
		}
		if s != tt.want {
			t.Errorf("parseTOML(%q) = %s (%v), want %s", tt.src, s, err, tt.want)
		}
	}
}
