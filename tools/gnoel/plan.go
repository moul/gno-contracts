package main

import (
	"crypto/x509"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
	_ "time/tzdata" // a headless host may lack /usr/share/zoneinfo.
)

// A plan is the private folder the owner edits and `gnoel daily` follows:
//
//	plan.toml          chain, RPC fallbacks, realm, signer, key paths, timezone
//	days/NN/door.toml  title, status (accepted, draft, skip), optional publish_at
//	days/NN/clue.md    the clue
//	days/NN/answers.txt accepted answers, one per line
//
// It never lives in the repository: answers.txt is the solution.
type plan struct {
	dir        string
	chain      string
	rpc        []string
	realm      string
	signer     string
	gnokeyHome string
	doorKey    string
	// rotateDoorKey lets a new door pin door_key even when the doors before
	// it pin another key: the fleet opens v3's doors with a key of its own.
	rotateDoorKey bool
	// oldDoorKeys are earlier door keys, kept only to review the doors that
	// pin them. Each door is reviewed with whichever key matches its own.
	oldDoorKeys []string
	timezone    *time.Location
	year       int
	gas, fee   string
	// passwordStdin passes -insecure-password-stdin to gnokey so that an
	// unattended run signs with a key that has an empty passphrase instead of
	// blocking on a terminal prompt. gnoel itself never reads a passphrase.
	passwordStdin bool
	doors         map[int]*planDoor
	problems      []string
}

type planDoor struct {
	day       int
	title     string
	status    string
	publishAt time.Time
	clue      string
	answers   []string
	problems  []string
}

const (
	statusAccepted = "accepted"
	statusDraft    = "draft"
	statusSkip     = "skip"
)

func defaultPlanDir() string {
	if dir := os.Getenv("GNOEL_PLAN"); dir != "" {
		return dir
	}
	data := os.Getenv("XDG_DATA_HOME")
	if data == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return ""
		}
		data = filepath.Join(home, ".local", "share")
	}
	return filepath.Join(data, "gnoel", "plan")
}

// loadPlan fails only when plan.toml itself is unusable. A broken door is
// recorded in its problems so that one bad draft never blocks the other days.
func loadPlan(dir string) (*plan, error) {
	if dir == "" {
		return nil, errors.New("no plan folder: pass -plan or set GNOEL_PLAN")
	}
	raw, err := os.ReadFile(filepath.Join(dir, "plan.toml"))
	if err != nil {
		return nil, err
	}
	conf, err := parseTOML(string(raw))
	if err != nil {
		return nil, fmt.Errorf("plan.toml: %w", err)
	}
	p := &plan{dir: dir, year: 2026, gas: "30000000", fee: "90000ugnot", doors: map[int]*planDoor{}}
	zone := "Europe/Paris"
	for key, val := range conf {
		var ok bool
		switch key {
		case "chain_id":
			p.chain, ok = val.(string)
		case "rpc":
			p.rpc, ok = val.([]string)
		case "realm":
			p.realm, ok = val.(string)
		case "signer":
			p.signer, ok = val.(string)
		case "gnokey_home":
			p.gnokeyHome, ok = val.(string)
		case "door_key":
			p.doorKey, ok = val.(string)
		case "rotate_door_key":
			p.rotateDoorKey, ok = val.(bool)
		case "old_door_keys":
			p.oldDoorKeys, ok = val.([]string)
		case "timezone":
			zone, ok = val.(string)
		case "gas":
			p.gas, ok = val.(string)
		case "fee":
			p.fee, ok = val.(string)
		case "insecure_password_stdin":
			p.passwordStdin, ok = val.(bool)
		case "year":
			var n int64
			n, ok = val.(int64)
			p.year = int(n)
		default:
			return nil, fmt.Errorf("plan.toml: unknown key %q", key)
		}
		if !ok {
			return nil, fmt.Errorf("plan.toml: %s has the wrong type", key)
		}
	}
	if p.chain == "" || len(p.rpc) == 0 || p.realm == "" || p.signer == "" || p.doorKey == "" {
		return nil, errors.New("plan.toml needs chain_id, rpc, realm, signer and door_key")
	}
	for _, r := range p.rpc {
		if !strings.HasPrefix(r, "http://") && !strings.HasPrefix(r, "https://") {
			return nil, fmt.Errorf("plan.toml: rpc %q is not an http(s) URL", r)
		}
	}
	if p.timezone, err = time.LoadLocation(zone); err != nil {
		return nil, fmt.Errorf("plan.toml: timezone: %w", err)
	}
	if !filepath.IsAbs(p.doorKey) {
		p.doorKey = filepath.Join(dir, p.doorKey)
	}
	for i, k := range p.oldDoorKeys {
		if !filepath.IsAbs(k) {
			p.oldDoorKeys[i] = filepath.Join(dir, k)
		}
	}
	if p.gnokeyHome != "" && !filepath.IsAbs(p.gnokeyHome) {
		p.gnokeyHome = filepath.Join(dir, p.gnokeyHome)
	}

	entries, err := os.ReadDir(filepath.Join(dir, "days"))
	if err != nil {
		return nil, err
	}
	titles := map[string]int{}
	for _, e := range entries {
		day, err := strconv.Atoi(e.Name())
		if !e.IsDir() || err != nil || len(e.Name()) != 2 || day < 1 || day > 24 {
			p.problems = append(p.problems, fmt.Sprintf("days/%s: not a door folder (01 to 24)", e.Name()))
			continue
		}
		d := p.loadDoor(day)
		p.doors[day] = d
		if d.title == "" {
			continue
		}
		if other, dup := titles[d.title]; dup {
			d.problems = append(d.problems, fmt.Sprintf("title already used by day %d", other))
		} else {
			titles[d.title] = day
		}
	}
	return p, nil
}

func (p *plan) loadDoor(day int) *planDoor {
	d := &planDoor{day: day, publishAt: time.Date(p.year, time.December, day, 0, 0, 0, 0, p.timezone)}
	folder := filepath.Join(p.dir, "days", fmt.Sprintf("%02d", day))
	problem := func(format string, args ...any) { d.problems = append(d.problems, fmt.Sprintf(format, args...)) }
	raw, err := os.ReadFile(filepath.Join(folder, "door.toml"))
	if err != nil {
		problem("door.toml: %v", err)
		return d
	}
	conf, err := parseTOML(string(raw))
	if err != nil {
		problem("door.toml: %v", err)
		return d
	}
	for key, val := range conf {
		s, ok := val.(string)
		if !ok {
			problem("door.toml: %s must be a string", key)
			continue
		}
		switch key {
		case "title":
			d.title = strings.TrimSpace(s)
		case "status":
			d.status = s
		case "publish_at":
			at, err := time.Parse(time.RFC3339, s)
			if err != nil {
				problem("door.toml: publish_at: %v", err)
			} else {
				d.publishAt = at
			}
		default:
			problem("door.toml: unknown key %q", key)
		}
	}
	switch d.status {
	case statusAccepted, statusDraft, statusSkip:
	default:
		problem("door.toml: status %q is not accepted, draft or skip", d.status)
	}
	if d.status == statusSkip {
		return d
	}
	if d.title == "" || len(d.title) > 100 {
		problem("title must hold 1 to 100 bytes")
	}
	if clue, err := os.ReadFile(filepath.Join(folder, "clue.md")); err == nil {
		d.clue = clueText(string(clue))
	} else if d.status == statusAccepted {
		problem("clue.md: %v", err)
	}
	if d.status == statusAccepted && (d.clue == "" || len(d.clue) > 2500) {
		problem("clue.md must hold 1 to 2500 bytes")
	}
	answers, err := os.ReadFile(filepath.Join(folder, "answers.txt"))
	if err != nil {
		if d.status == statusAccepted {
			problem("answers.txt: %v", err)
		}
		return d
	}
	for i, line := range strings.Split(string(answers), "\n") {
		a := canonicalAnswer(line)
		if a == "" {
			continue
		}
		if len(a) > 1024 {
			problem("answers.txt line %d is longer than 1024 bytes", i+1)
			continue
		}
		d.answers = append(d.answers, a)
	}
	if d.status == statusAccepted && len(d.answers) == 0 {
		problem("answers.txt holds no answer")
	}
	return d
}

// clueText is what goes on chain and what drift is measured against: an
// editor's trailing newline must not count as a correction.
func clueText(s string) string { return strings.TrimSpace(s) }

func (p *plan) days() []int {
	var days []int
	for day := range p.doors {
		days = append(days, day)
	}
	sort.Ints(days)
	return days
}

// options turns the plan into transaction options. GNOEL_GNOKEY_HOME wins
// over gnokey_home: the plan is shared, the key home belongs to the host.
func (p *plan) options(run bool) options {
	home := p.gnokeyHome
	if keyHome != "" {
		home = keyHome
	}
	return options{
		chain: p.chain, remote: p.rpc[0], remotes: p.rpc, realm: p.realm, key: p.signer,
		run: run, gas: p.gas, fee: p.fee, home: home, passwordStdin: p.passwordStdin,
	}
}

// publicDoorKey derives the hex SPKI that Publish pins from the private PEM.
func (p *plan) publicDoorKey() (string, error) {
	return publicOf(p.doorKey)
}

// reviewKey is the plan's private key for a door that pins publicKey:
// door_key, else the first of old_door_keys that matches. An unreadable key
// is an error only when no other key matches.
func (p *plan) reviewKey(publicKey string) (string, error) {
	var errs error
	for _, path := range append([]string{p.doorKey}, p.oldDoorKeys...) {
		spki, err := publicOf(path)
		if err != nil {
			errs = errors.Join(errs, err)
			continue
		}
		if spki == publicKey {
			return path, nil
		}
	}
	if errs != nil {
		return "", errs
	}
	return "", errNoDoorKey
}

var errNoDoorKey = errors.New("no key in the plan matches the pinned key (door_key, old_door_keys)")

func publicOf(path string) (string, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	key, err := decodePrivate(raw)
	if err != nil {
		return "", err
	}
	spki, err := x509.MarshalPKIXPublicKey(&key.PublicKey)
	if err != nil {
		return "", err
	}
	return hex.EncodeToString(spki), nil
}

// parseTOML reads the subset of TOML the plan uses: top-level `key = value`
// pairs whose value is a string, an integer, a boolean or an array of
// strings, with comments. Tables are refused rather than misread.
func parseTOML(src string) (map[string]any, error) {
	out := map[string]any{}
	s := src
	for {
		s = skipSpace(s, true)
		if s == "" {
			return out, nil
		}
		eq := strings.IndexByte(s, '=')
		nl := strings.IndexByte(s, '\n')
		if eq < 0 || (nl >= 0 && nl < eq) {
			line, _, _ := strings.Cut(s, "\n")
			return nil, fmt.Errorf("unsupported line %q", strings.TrimSpace(line))
		}
		key := strings.TrimSpace(s[:eq])
		if key == "" || strings.Trim(key, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-") != "" {
			return nil, fmt.Errorf("unsupported key %q", key)
		}
		if _, dup := out[key]; dup {
			return nil, fmt.Errorf("duplicate key %q", key)
		}
		val, rest, err := tomlValue(s[eq+1:])
		if err != nil {
			return nil, fmt.Errorf("%s: %w", key, err)
		}
		rest = skipSpace(rest, false)
		if rest != "" && rest[0] != '\n' {
			return nil, fmt.Errorf("%s: unexpected %q after the value", key, strings.SplitN(rest, "\n", 2)[0])
		}
		out[key] = val
		s = rest
	}
}

// skipSpace drops blanks and comments, and newlines too when lines is set.
func skipSpace(s string, lines bool) string {
	for s != "" {
		switch {
		case s[0] == ' ' || s[0] == '\t' || s[0] == '\r' || (lines && s[0] == '\n'):
			s = s[1:]
		case s[0] == '#':
			if i := strings.IndexByte(s, '\n'); i >= 0 {
				s = s[i:]
			} else {
				s = ""
			}
		default:
			return s
		}
	}
	return s
}

func tomlValue(s string) (any, string, error) {
	s = skipSpace(s, false)
	switch {
	case s == "":
		return nil, "", errors.New("missing value")
	case s[0] == '"':
		for i := 1; i < len(s) && s[i] != '\n'; i++ {
			if s[i] == '\\' {
				i++
				continue
			}
			if s[i] == '"' {
				v, err := strconv.Unquote(s[:i+1])
				return v, s[i+1:], err
			}
		}
		return nil, "", errors.New("unterminated string")
	case s[0] == '\'':
		end := strings.IndexAny(s[1:], "'\n")
		if end < 0 || s[1+end] != '\'' {
			return nil, "", errors.New("unterminated string")
		}
		return s[1 : 1+end], s[end+2:], nil
	case s[0] == '[':
		items := []string{}
		s = s[1:]
		for {
			s = skipSpace(s, true)
			if strings.HasPrefix(s, "]") {
				return items, s[1:], nil
			}
			v, rest, err := tomlValue(s)
			if err != nil {
				return nil, "", err
			}
			str, ok := v.(string)
			if !ok {
				return nil, "", errors.New("arrays hold strings only")
			}
			items = append(items, str)
			s = skipSpace(rest, true)
			if strings.HasPrefix(s, ",") {
				s = s[1:]
			} else if !strings.HasPrefix(s, "]") {
				return nil, "", errors.New("unterminated array")
			}
		}
	case strings.HasPrefix(s, "true"):
		return true, s[4:], nil
	case strings.HasPrefix(s, "false"):
		return false, s[5:], nil
	default:
		end := 0
		for end < len(s) && strings.IndexByte("+-0123456789_", s[end]) >= 0 {
			end++
		}
		n, err := strconv.ParseInt(strings.ReplaceAll(s[:end], "_", ""), 10, 64)
		if end == 0 || err != nil {
			return nil, "", fmt.Errorf("unsupported value %q", strings.SplitN(s, "\n", 2)[0])
		}
		return n, s[end:], nil
	}
}
