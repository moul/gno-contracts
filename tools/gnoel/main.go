// gnoel prepares sealed guesses and the organizer's Onyx transactions.
package main

import (
	"bytes"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	defaultRealm = "gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/advent/v3"
	// seasonOneRealm is the Onyx v1 calendar that `migrate` copies from.
	seasonOneRealm = "gno.land/r/g1f4k94fjje9tpeekkrnyv2qc7stwxdqp9vcfjg8/advent/v1"
	defaultRPC     = "https://rpc.onyx.testnets.gno.land:443"
	batchSize      = 16 // mirrors ReviewLimit in r/moul/advent/advent.gno.
)

var addressPattern = regexp.MustCompile(`^g1[023456789acdefghjklmnpqrstuvwxyz]{38}$`)
var keyHome = os.Getenv("GNOEL_GNOKEY_HOME")

type options struct {
	chain, remote, realm, key string
	remotes                   []string // ordered fallbacks for reads; remote alone when empty
	run                       bool
	gas                       string
	fee                       string
	home                      string // gnokey -home, GNOEL_GNOKEY_HOME by default
	passwordStdin             bool   // gnokey -insecure-password-stdin
}

// Seams for the tests: a fake chain answers qeval over HTTP, and these
// stand in for gnokey, the wall clock and the 429 backoff.
var (
	runGnokey = func(args []string) error {
		cmd := exec.Command("gnokey", args...)
		cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
		return cmd.Run()
	}
	clock = time.Now
	sleep = time.Sleep
)

// needsHuman is an outcome the script must not decide alone. main exits 2.
type needsHuman []string

func (n needsHuman) Error() string { return "needs a human: " + strings.Join(n, "; ") }

type door struct {
	day, submitted, reviewed int
	reviewFrom               int64
	publicKey                string
	title, clue              string
}

type solution struct {
	Key     string   `json:"key"`
	Answers []string `json:"answers"`
}

type publicAttempt struct {
	id                             int
	player, commitment, sealedSalt string
	status                         int
	origin                         string
}

func main() {
	if err := dispatch(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "gnoel:", err)
		var human needsHuman
		if errors.As(err, &human) {
			os.Exit(2)
		}
		os.Exit(1)
	}
}

func dispatch(args []string) error {
	if len(args) == 0 {
		return errors.New("usage: gnoel <keygen|publish|edit|seal|review|daily|plan-check|migrate> -h")
	}
	fs := flag.NewFlagSet(args[0], flag.ContinueOnError)
	var opts options
	fs.StringVar(&opts.chain, "chain", "onyx-1", "Gno chain ID")
	fs.StringVar(&opts.remote, "rpc", defaultRPC, "Gno JSON-RPC endpoint")
	fs.StringVar(&opts.realm, "realm", defaultRealm, "deployed realm package path")
	fs.StringVar(&opts.key, "signer", "moul", "gnokey key name")
	fs.BoolVar(&opts.run, "run", false, "run gnokey interactively")
	fs.StringVar(&opts.gas, "gas", "30000000", "transaction gas limit")
	fs.StringVar(&opts.fee, "fee", "90000ugnot", "transaction fee")
	day := fs.Int("day", 0, "door number (1–24)")
	private := fs.String("key", "", "private key path for keygen")
	public := fs.String("public", "", "public key path for publish, or for migrate to re-key the copied doors")
	title := fs.String("title", "", "door title")
	clueFile := fs.String("clue", "", "UTF-8 clue text file")
	replace := fs.Bool("replace", false, "replace your pending seal")
	answerFile := fs.String("answer", "", "read guess from this file, or stdin with -")
	player := fs.String("address", "", "guessing player's g1 address")
	config := fs.String("solutions", "", "private JSON solution manifest for review")
	planDir := fs.String("plan", defaultPlanDir(), "private plan folder for daily and plan-check ($GNOEL_PLAN)")
	nowFlag := fs.String("now", "", "daily: RFC3339 time to plan against, dry runs only")
	offline := fs.Bool("offline", false, "plan-check: skip the chain read")
	from := fs.String("from", seasonOneRealm, "migrate: the v1 realm to copy the season from")
	page := fs.Int("page", migratePage, "migrate: v1 seals per MigrateSeals transaction (1 to 32)")
	finish := fs.Bool("finish", false, "migrate: end with FinishMigration, which opens guesses and reviews")
	if err := fs.Parse(args[1:]); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return nil
		}
		return err
	}
	opts.home = keyHome
	switch args[0] {
	case "daily":
		now, statePath := clock(), defaultStatePath()
		if *nowFlag != "" {
			if opts.run {
				return errors.New("-now is for dry runs: the chain checks review times against its own clock")
			}
			t, err := time.Parse(time.RFC3339, *nowFlag)
			if err != nil {
				return err
			}
			now, statePath = t, "" // fake times must not reach the observation file
			clock = func() time.Time { return t }
		}
		p, err := loadPlan(*planDir)
		if err != nil {
			return err
		}
		if statePath != "" {
			if err := os.MkdirAll(filepath.Dir(statePath), 0o700); err != nil {
				return err
			}
		}
		return daily(p, p.options(opts.run), now, statePath, os.Stdout)
	case "plan-check":
		p, err := loadPlan(*planDir)
		if err != nil {
			return err
		}
		return planCheck(p, p.options(false), *offline, os.Stdout)
	case "migrate":
		newKey := ""
		if *public != "" {
			raw, err := os.ReadFile(*public)
			if err != nil {
				return err
			}
			newKey = strings.TrimSpace(string(raw))
			if _, err := parsePublic(newKey); err != nil {
				return err
			}
		}
		return migrate(opts, *from, newKey, *page, *finish)
	case "keygen":
		return keygen(*private)
	case "publish":
		if *day < 1 || *day > 24 || strings.TrimSpace(*title) == "" || *clueFile == "" || *public == "" {
			return errors.New("publish requires -day, -title, -clue and -public")
		}
		clue, err := os.ReadFile(*clueFile)
		if err != nil {
			return err
		}
		key, err := os.ReadFile(*public)
		if err != nil {
			return err
		}
		spki := strings.TrimSpace(string(key))
		if _, err := parsePublic(spki); err != nil {
			return err
		}
		firstReview := clock().Add(editWindow)
		return opts.call("Publish", strconv.Itoa(*day), *title, string(clue), spki, strconv.FormatInt(firstReview.Unix(), 10))
	case "edit":
		if *day < 1 || *day > 24 || *clueFile == "" {
			return errors.New("edit requires -day and -clue")
		}
		clue, err := os.ReadFile(*clueFile)
		if err != nil {
			return err
		}
		return opts.call("UpdateClue", strconv.Itoa(*day), string(clue))
	case "seal":
		if *day < 1 || *day > 24 || !addressPattern.MatchString(*player) || *answerFile == "" {
			return errors.New("seal requires -day, -address and -answer")
		}
		open, err := opts.calendar()
		if err != nil {
			return err
		}
		for _, d := range open {
			if d.day != *day {
				continue
			}
			key, err := parsePublic(d.publicKey)
			if err != nil {
				return err
			}
			var raw []byte
			if *answerFile == "-" {
				raw, err = io.ReadAll(io.LimitReader(os.Stdin, 4097))
			} else {
				raw, err = os.ReadFile(*answerFile)
			}
			if err != nil {
				return err
			}
			answer := canonicalAnswer(string(raw))
			if answer == "" || len(answer) > 1024 {
				return errors.New("guess must contain 1–1024 bytes")
			}
			sum, sealed, err := seal(opts, *day, *player, answer, key)
			if err != nil {
				return err
			}
			method := "Submit"
			if *replace {
				method = "ReplaceGuess"
			}
			return opts.call(method, strconv.Itoa(*day), sum, sealed)
		}
		return errors.New("this door is still locked")
	case "review":
		if *config == "" {
			return errors.New("review requires -solutions")
		}
		return opts.review(*config, *day)
	default:
		return fmt.Errorf("unknown command %q", args[0])
	}
}

func keygen(path string) error {
	if path == "" {
		return errors.New("keygen requires -key")
	}
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		return err
	}
	public, err := x509.MarshalPKIXPublicKey(&key.PublicKey)
	if err != nil {
		return err
	}
	if err := writeNew(path, pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)}), 0600); err != nil {
		return err
	}
	if err := writeNew(path+".public", []byte(hex.EncodeToString(public)+"\n"), 0644); err != nil {
		return err
	}
	fmt.Println(path + ".public")
	return nil
}

func writeNew(path string, data []byte, mode os.FileMode) error {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, mode)
	if err != nil {
		return err
	}
	_, err = f.Write(data)
	return errors.Join(err, f.Close())
}

func parsePublic(s string) (*rsa.PublicKey, error) {
	data, err := hex.DecodeString(s)
	if err != nil || len(s) != 588 || s != strings.ToLower(s) {
		return nil, errors.New("invalid public key encoding")
	}
	parsed, err := x509.ParsePKIXPublicKey(data)
	if err != nil {
		return nil, err
	}
	key, ok := parsed.(*rsa.PublicKey)
	if !ok || key.N.BitLen() != 2048 || key.E != 65537 {
		return nil, errors.New("expected an RSA-2048 key with exponent 65537")
	}
	return key, nil
}

func readPrivate(path, public string) (*rsa.PrivateKey, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	key, err := decodePrivate(raw)
	if err != nil {
		return nil, err
	}
	encoded, err := x509.MarshalPKIXPublicKey(&key.PublicKey)
	if err != nil || hex.EncodeToString(encoded) != public {
		return nil, errors.New("private key does not match the key on this door")
	}
	return key, nil
}

func decodePrivate(raw []byte) (*rsa.PrivateKey, error) {
	block, _ := pem.Decode(raw)
	if block == nil {
		return nil, errors.New("invalid private key PEM")
	}
	return x509.ParsePKCS1PrivateKey(block.Bytes)
}

func canonicalAnswer(s string) string { return strings.Trim(s, " \t\r\n") }

// The commitment wire format mirrors web/advent/seal.js.
func commitment(opts options, day int, player string, salt []byte, answer string) string {
	s := strings.Join([]string{"gnoel/v1", opts.chain, opts.realm, strconv.Itoa(day), player, hex.EncodeToString(salt), canonicalAnswer(answer)}, "\n")
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:])
}

func seal(opts options, day int, player, answer string, key *rsa.PublicKey) (string, string, error) {
	salt := make([]byte, 32)
	if _, err := rand.Read(salt); err != nil {
		return "", "", err
	}
	sum := commitment(opts, day, player, salt, answer)
	ciphertext, err := rsa.EncryptOAEP(sha256.New(), rand.Reader, key, salt, []byte(sum))
	return sum, hex.EncodeToString(ciphertext), err
}

func matches(opts options, day int, a publicAttempt, answers []string, key *rsa.PrivateKey) bool {
	ciphertext, err := hex.DecodeString(a.sealedSalt)
	if err != nil {
		return false
	}
	salt, err := rsa.DecryptOAEP(sha256.New(), nil, key, ciphertext, []byte(a.commitment))
	if err != nil || len(salt) != 32 {
		return false
	}
	if a.origin != "" {
		opts.realm = a.origin
	}
	for _, answer := range answers {
		if commitment(opts, day, a.player, salt, answer) == a.commitment {
			return true
		}
	}
	return false
}

func (opts options) review(path string, only int) error {
	if only < 0 || only > 24 {
		return errors.New("invalid door number")
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	var solutions map[int]solution
	if err := json.Unmarshal(data, &solutions); err != nil {
		return err
	}
	days, err := opts.calendar()
	if err != nil {
		return err
	}
	state, err := loadObservations(path + ".observed.json")
	if err != nil {
		return err
	}
	var reviewErr error
	for _, d := range days {
		if only != 0 && only != d.day {
			continue
		}
		if err := opts.reviewDoor(d, filepath.Dir(path), solutions[d.day], state); err != nil {
			reviewErr = errors.Join(reviewErr, fmt.Errorf("door %d: %w", d.day, err))
		}
	}
	return reviewErr
}

func (opts options) reviewDoor(d door, dir string, correct solution, state *observations) error {
	batch, err := opts.pending(d)
	if err != nil {
		return err
	}
	now := clock()
	scope := fmt.Sprintf("%s/%s/%d/", opts.chain, opts.realm, d.day)
	ready := state.observe(scope, d.reviewed, batch, now)
	if err := state.save(); err != nil {
		return err
	}
	if len(batch) == 0 {
		return nil
	}
	if now.Unix() < d.reviewFrom || ready == 0 {
		fmt.Fprintf(os.Stderr, "door %d: %d pending, waiting for the review window\n", d.day, len(batch))
		return nil
	}
	batch = batch[:ready]
	if correct.Key == "" || len(correct.Answers) == 0 {
		return errors.New("missing private key or accepted answers")
	}
	for _, answer := range correct.Answers {
		if canonicalAnswer(answer) == "" || len(canonicalAnswer(answer)) > 1024 {
			return errors.New("accepted answers must contain 1–1024 bytes")
		}
	}
	path := correct.Key
	if !filepath.IsAbs(path) {
		path = filepath.Join(dir, path)
	}
	key, err := readPrivate(path, d.publicKey)
	if err != nil {
		return err
	}
	for len(batch) > 0 {
		size := min(batchSize, len(batch))
		current := batch[:size]
		var verdicts strings.Builder
		for _, a := range current {
			if matches(opts, d.day, a, correct.Answers, key) {
				verdicts.WriteByte('1')
			} else {
				verdicts.WriteByte('0')
			}
		}
		if err := opts.call("Review", strconv.Itoa(d.day), strconv.Itoa(current[0].id), verdicts.String(), snapshot(current)); err != nil {
			return err
		}
		batch = batch[size:]
	}
	return nil
}

func (opts options) pending(d door) ([]publicAttempt, error) {
	var pending []publicAttempt
	for start := d.reviewed + 1; start <= d.submitted; {
		raw, err := opts.eval(fmt.Sprintf("Attempts(%d,%d)", d.day, start))
		if err != nil {
			return nil, err
		}
		batch, err := parseAttempts(raw)
		if err != nil {
			return nil, err
		}
		count := min(len(batch), d.submitted-start+1)
		if count == 0 {
			return nil, errors.New("incomplete attempt page")
		}
		for i, a := range batch[:count] {
			if a.id != start+i {
				return nil, errors.New("unexpected attempt ID")
			}
		}
		pending = append(pending, batch[:count]...)
		start += count
	}
	return pending, nil
}

func (opts options) calendar() ([]door, error) {
	raw, err := opts.eval("Calendar()")
	if err != nil {
		return nil, err
	}
	return parseCalendar(raw)
}

func parseCalendar(raw string) ([]door, error) {
	var doors []door
	for _, line := range strings.Split(strings.TrimSuffix(raw, "\n"), "\n") {
		if line == "" {
			continue
		}
		f := strings.Split(line, "\t")
		if len(f) != 8 {
			return nil, errors.New("invalid calendar row")
		}
		day, e1 := strconv.Atoi(f[0])
		submitted, e2 := strconv.Atoi(f[1])
		reviewed, e3 := strconv.Atoi(f[2])
		reviewFrom, e4 := strconv.ParseInt(f[4], 10, 64)
		title, e5 := base64.StdEncoding.DecodeString(f[6])
		clue, e6 := base64.StdEncoding.DecodeString(f[7])
		if errors.Join(e1, e2, e3, e4, e5, e6) != nil || day < 1 || day > 24 || reviewed < 0 || reviewed > submitted || reviewFrom < 0 {
			return nil, errors.New("invalid calendar counts")
		}
		doors = append(doors, door{day, submitted, reviewed, reviewFrom, f[5], string(title), string(clue)})
	}
	return doors, nil
}

func parseAttempts(raw string) ([]publicAttempt, error) {
	var attempts []publicAttempt
	for _, line := range strings.Split(strings.TrimSuffix(raw, "\n"), "\n") {
		if line == "" {
			continue
		}
		f := strings.Split(line, "\t")
		if len(f) != 6 {
			return nil, errors.New("invalid attempt row")
		}
		id, err := strconv.Atoi(f[0])
		status, statusErr := strconv.Atoi(f[4])
		if err != nil || statusErr != nil || id < 1 || len(f[2]) != 64 || len(f[3]) != 512 || status != 1 {
			return nil, errors.New("invalid sealed guess")
		}
		attempts = append(attempts, publicAttempt{id, f[1], f[2], f[3], status, f[5]})
	}
	return attempts, nil
}

// snapshot mirrors challenge.rows in r/moul/advent/advent.gno.
func snapshot(batch []publicAttempt) string {
	h := sha256.New()
	for _, a := range batch {
		fmt.Fprintf(h, "%d\t%s\t%s\t%s\t%d\t%s\n", a.id, a.player, a.commitment, a.sealedSalt, a.status, a.origin)
	}
	return hex.EncodeToString(h.Sum(nil))
}

var httpClient = &http.Client{Timeout: 15 * time.Second}

func (opts options) eval(expr string) (string, error) {
	out, _, err := opts.query(expr)
	return out, err
}

// errTransient marks a failure that another endpoint, or a later try, may
// not repeat: a refused connection, a 5xx, a 429.
type errTransient struct {
	err        error
	retryAfter time.Duration
}

func (e errTransient) Error() string { return e.err.Error() }

const queryRounds = 3

// query asks each RPC in order and returns the answer with the endpoint that
// gave it. A transient failure moves on to the next endpoint; once the whole
// list has failed it waits (the longest Retry-After a 429 sent, capped at a
// minute, else 2s then 4s) and goes round again. An answer from the realm,
// even an error, is final.
func (opts options) query(expr string) (string, string, error) {
	remotes := opts.remotes
	if len(remotes) == 0 {
		remotes = []string{opts.remote}
	}
	var errs error
	for round := 0; round < queryRounds; round++ {
		wait := time.Duration(2<<round) * time.Second
		for _, remote := range remotes {
			out, err := opts.evalAt(remote, expr)
			var transient errTransient
			if !errors.As(err, &transient) {
				return out, remote, err
			}
			errs = errors.Join(errs, fmt.Errorf("%s: %w", remote, err))
			wait = max(wait, min(transient.retryAfter, time.Minute))
		}
		if round < queryRounds-1 {
			sleep(wait)
		}
	}
	return "", "", errs
}

func (opts options) evalAt(remote, expr string) (string, error) {
	payload := base64.StdEncoding.EncodeToString([]byte(opts.realm + "." + expr))
	body, err := json.Marshal(map[string]any{
		"jsonrpc": "2.0", "id": 1, "method": "abci_query",
		"params": map[string]string{"path": "vm/qeval", "data": payload},
	})
	if err != nil {
		return "", err
	}
	res, err := httpClient.Post(remote, "application/json", bytes.NewReader(body))
	if err != nil {
		return "", errTransient{err: err}
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusTooManyRequests || res.StatusCode >= 500 {
		secs, _ := strconv.Atoi(res.Header.Get("Retry-After"))
		return "", errTransient{fmt.Errorf("Gno RPC returned %s", res.Status), time.Duration(secs) * time.Second}
	}
	if res.StatusCode != http.StatusOK {
		return "", fmt.Errorf("Gno RPC returned %s", res.Status)
	}
	var reply struct {
		Error  *struct{ Message string }
		Result struct {
			Response struct {
				ResponseBase struct {
					Data  []byte
					Error json.RawMessage
					Log   string
				}
			}
		}
	}
	if err := json.NewDecoder(io.LimitReader(res.Body, 2<<20)).Decode(&reply); err != nil {
		return "", errTransient{err: err}
	}
	if reply.Error != nil {
		return "", errors.New(reply.Error.Message)
	}
	base := reply.Result.Response.ResponseBase
	if len(base.Error) > 0 && string(base.Error) != "null" {
		return "", errors.New(strings.TrimSpace(base.Log))
	}
	return parseEvalString(string(base.Data))
}

func parseEvalString(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if !strings.HasPrefix(raw, "(") || !strings.HasSuffix(raw, " string)") {
		return "", errors.New("unexpected Gno string response")
	}
	return strconv.Unquote(strings.TrimSuffix(raw[1:], " string)"))
}

func (opts options) call(funcName string, values ...string) error {
	var args []string
	if opts.home != "" {
		args = append(args, "-home", opts.home)
	}
	if opts.passwordStdin {
		args = append(args, "-insecure-password-stdin")
	}
	args = append(args, "maketx", "call", "-pkgpath", opts.realm, "-func", funcName)
	for _, val := range values {
		args = append(args, "-args", val)
	}
	args = append(args, "-gas-wanted", opts.gas, "-gas-fee", opts.fee, "-broadcast", "-chainid", opts.chain, "-remote", opts.remote, opts.key)
	parts := []string{"gnokey"}
	for _, arg := range args {
		parts = append(parts, "'"+strings.ReplaceAll(arg, "'", "'\"'\"'")+"'")
	}
	fmt.Println(strings.Join(parts, " "))
	if !opts.run {
		return nil
	}
	return runGnokey(args)
}
