// Command onyxbundle writes a deploy script that publishes a chain of this
// repository's packages on the onyx-1 testnet under a signer's namespace.
//
// Onyx takes an upload only under the uploading key's own address, so
// gno.land/p/moul/lineage/v0 has to land at gno.land/p/<signer>/lineage/v0, and
// every package of the chain that imports it has to be rewritten to match. A
// dependency that is NOT part of the chain (cow, kit/ui, md, realmpath) is not
// re-uploaded: it is imported from where it already lives on onyx, read off the
// `[[deployment]]` record its own gnomod.toml carries for that chain. A
// dependency with no such record is an error, not a guess. Anything outside
// p/moul and r/moul (p/nt/...) is the chain's genesis and is left alone.
//
//	go -C tools tool onyxbundle -root .. -ns g1... -out ../.cache/onyx-bundle \
//		-call 'r/moul/affinity/gen1:AllowExtension:@r/moul/affinity/gen2' \
//		p/moul/lineage p/moul/affinity p/moul/affinity/graph r/moul/affinity/gen1 ...
//
// The order on the command line does not matter: packages are sorted so each
// one is uploaded after everything in the bundle it imports.
//
// # It never signs
//
// It writes <out>/NN/ (the rewritten source, tests left out) and
// <out>/deploy.sh, a `gnokey maketx` line per package and per -call, run as
// KEY=<key name> sh deploy.sh. It holds no key, reads no passphrase, and
// dials nothing. It refuses every chain id but onyx-1: the namespace rewrite
// is only right where uploads are namespaced by signer.
//
// # Sizing
//
// Measured on onyx-1 on 2026-12-09: a p/ package stores about 0.79 byte per
// source byte uploaded, and the storage price is 100 ugnot a byte. A realm
// stores far more (its package value, its globals' initial state): the
// round-4 publish gave realms 0.85 and the approver refused two, gen1/v0
// with 18,599 source bytes needing 43,361 stored (2.33 per source byte) and
// scoped/v1 with 5,982 needing 16,445 (2.75). So the max-deposit is 0.85 x
// 100 ugnot per source byte for a p/ package and 3.0 x for a realm, plus 1
// GNOT of headroom each; a max-deposit is a cap, so headroom costs nothing.
// A -call gets 30,000,000 gas: AllowExtension used 8,569,805 and the
// 5,000,000 it was first given ran out.
package main

import (
	"errors"
	"flag"
	"fmt"
	"go/parser"
	"go/token"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

const (
	onyxChainID   = "onyx-1"
	onyxRemote    = "https://rpc.onyx.testnets.gno.land:443"
	depositRatio  = 0.85      // p/: bytes stored per source byte, with margin over the measured 0.79
	realmRatio    = 3.0       // r/: bytes stored per source byte, with margin over the measured 2.33-2.75
	storagePrice  = 100       // ugnot per stored byte
	depositFloor  = 1_000_000 // 1 GNOT of headroom on every upload
	callGas       = 30_000_000
	callDeposit   = 1_000_000
	gasPrice      = 0.003 // ugnot per gas, what the last onyx deploy paid
	addpkgGasBase = 12_000_000
	addpkgGasByte = 2600
	addpkgGasMax  = 100_000_000
)

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "onyxbundle:", err)
		os.Exit(1)
	}
}

type callSpec struct {
	dir  string // package dir of the realm called
	fn   string
	args []string // "@dir" is replaced by that package's onyx path
}

type multiFlag []string

func (m *multiFlag) String() string     { return strings.Join(*m, " ") }
func (m *multiFlag) Set(v string) error { *m = append(*m, v); return nil }

func run(args []string) error {
	fs := flag.NewFlagSet("onyxbundle", flag.ContinueOnError)
	root := fs.String("root", ".", "repository root (holds gnowork.toml)")
	chainID := fs.String("chain-id", onyxChainID, "target chain; only onyx-1 is accepted")
	ns := fs.String("ns", "", "signer address whose namespace receives the bundle (required)")
	out := fs.String("out", "", "output directory, replaced on every run (required)")
	var calls, versions, lives multiFlag
	fs.Var(&calls, "call", "after the uploads, call dir:Func[:arg,arg...]; an arg @dir is that package's onyx path (repeatable)")
	fs.Var(&versions, "version", "dir=vN: publish dir at a new major on onyx, for a path already taken there (repeatable)")
	fs.Var(&lives, "live", "dir=vN: dir is already live under -ns at major vN; import it from there and upload nothing (repeatable)")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if *chainID != onyxChainID {
		return fmt.Errorf("chain id %q refused: this tool rewrites paths to a signer namespace, which only %s does", *chainID, onyxChainID)
	}
	if !validAddr(*ns) {
		return fmt.Errorf("-ns %q is not a g1 address", *ns)
	}
	if *out == "" || fs.NArg() == 0 {
		return errors.New("usage: onyxbundle -ns <g1...> -out <dir> [-call dir:Func:args] [-version dir=vN] [-live dir=vN] <pkgdir>...")
	}
	b, err := plan(*root, *ns, fs.Args(), versions, lives)
	if err != nil {
		return err
	}
	for _, c := range calls {
		cs, err := parseCall(c)
		if err != nil {
			return err
		}
		b.calls = append(b.calls, cs)
	}
	script, err := b.write(*out)
	if err != nil {
		return err
	}
	fmt.Print(script)
	return nil
}

func validAddr(s string) bool {
	if !strings.HasPrefix(s, "g1") || len(s) != 40 {
		return false
	}
	for _, c := range s[2:] {
		if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9') {
			return false
		}
	}
	return true
}

func parseCall(s string) (callSpec, error) {
	parts := strings.SplitN(s, ":", 3)
	if len(parts) < 2 || parts[0] == "" || parts[1] == "" {
		return callSpec{}, fmt.Errorf("-call %q: want dir:Func[:arg,arg]", s)
	}
	// A realm function MsgCall can reach is an exported Go identifier. Checking
	// it here means deploy.sh never carries a name the chain would refuse, or
	// one that is not a name at all.
	if !token.IsIdentifier(parts[1]) || !token.IsExported(parts[1]) {
		return callSpec{}, fmt.Errorf("-call %q: %q is not an exported function name", s, parts[1])
	}
	c := callSpec{dir: filepath.Clean(parts[0]), fn: parts[1]}
	if len(parts) == 3 && parts[2] != "" {
		c.args = strings.Split(parts[2], ",")
	}
	return c, nil
}

// gnomod is the part of a gnomod.toml this tool reads.
type gnomod struct {
	module  string
	private bool
	deploys map[string]string // chain id -> path
}

// parseGnomod reads module, private and the [[deployment]] chain/path pairs.
// It is not a TOML parser: it reads the flat key = "value" lines gnopm writes.
func parseGnomod(src string) gnomod {
	m := gnomod{deploys: map[string]string{}}
	inDeploy := false
	var chain, path string
	flush := func() {
		if inDeploy && chain != "" && path != "" {
			m.deploys[chain] = path
		}
		chain, path = "", ""
	}
	for _, line := range strings.Split(src, "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "[") {
			flush()
			inDeploy = line == "[[deployment]]"
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok || strings.HasPrefix(line, "#") {
			continue
		}
		k, v = strings.TrimSpace(k), strings.TrimSpace(v)
		if uq, err := strconv.Unquote(v); err == nil {
			v = uq
		}
		switch {
		case inDeploy && k == "chain":
			chain = v
		case inDeploy && k == "path":
			path = v
		case !inDeploy && k == "module":
			m.module = v
		case !inDeploy && k == "private":
			m.private = v == "true"
		}
	}
	flush()
	return m
}

type pkg struct {
	dir     string
	module  string // repository module line
	path    string // where it lands on onyx
	private bool
	files   map[string]string // name -> source, test files excluded
	imports []string
}

type bundle struct {
	ns    string
	pkgs  []*pkg // dependency order
	byDir map[string]*pkg
	live  map[string]string // -live dir -> its onyx path
	calls []callSpec
}

// pathOf is where dir lives on onyx: uploaded by this bundle, or -live.
func (b *bundle) pathOf(dir string) (string, bool) {
	if p := b.byDir[dir]; p != nil {
		return p.path, true
	}
	path, ok := b.live[dir]
	return path, ok
}

// ownPath maps a repository path into the signer namespace.
func ownPath(module, ns string) (string, error) {
	for _, pre := range []string{"gno.land/p/moul/", "gno.land/r/moul/"} {
		if strings.HasPrefix(module, pre) {
			return pre[:len("gno.land/p/")] + ns + "/" + module[len(pre):], nil
		}
	}
	return "", fmt.Errorf("%s is not under p/moul or r/moul", module)
}

func withMajor(path, v string) (string, error) {
	if len(v) < 2 || v[0] != 'v' {
		return "", fmt.Errorf("-version wants vN, not %q", v)
	}
	if _, err := strconv.Atoi(v[1:]); err != nil {
		return "", fmt.Errorf("-version wants vN, not %q", v)
	}
	i := strings.LastIndex(path, "/")
	last := path[i+1:]
	if len(last) > 1 && last[0] == 'v' {
		if _, err := strconv.Atoi(last[1:]); err == nil {
			return path[:i+1] + v, nil
		}
	}
	return path + "/" + v, nil
}

func plan(root, ns string, dirs, versions, lives []string) (*bundle, error) {
	known, err := indexDeployments(root)
	if err != nil {
		return nil, err
	}
	// -live: a package an earlier bundle already published under ns. Its
	// gnomod.toml carries no record of it (that is written on main, for the
	// repository's own namespace), so the operator names the major it took.
	liveDir := map[string]string{}
	for _, l := range lives {
		d, major, ok := strings.Cut(l, "=")
		if !ok || d == "" || major == "" {
			return nil, fmt.Errorf("-live %q: want dir=vN", l)
		}
		d = filepath.Clean(d)
		raw, err := os.ReadFile(filepath.Join(root, d, "gnomod.toml"))
		if err != nil {
			return nil, fmt.Errorf("-live %q: %w", l, err)
		}
		m := parseGnomod(string(raw))
		path, err := ownPath(m.module, ns)
		if err != nil {
			return nil, err
		}
		if path, err = withMajor(path, major); err != nil {
			return nil, fmt.Errorf("-live %q: %w", l, err)
		}
		known[m.module] = path
		liveDir[d] = path
	}
	b := &bundle{ns: ns, byDir: map[string]*pkg{}, live: liveDir}
	byModule := map[string]*pkg{}
	var all []*pkg
	for _, d := range dirs {
		if _, live := liveDir[filepath.Clean(d)]; live {
			return nil, fmt.Errorf("%s is both in the bundle and -live: upload it or import it, not both", d)
		}
		p, err := loadPkg(root, filepath.Clean(d))
		if err != nil {
			return nil, err
		}
		if p.path, err = ownPath(p.module, ns); err != nil {
			return nil, err
		}
		b.byDir[p.dir] = p
		byModule[p.module] = p
		all = append(all, p)
	}
	for _, v := range versions {
		d, major, ok := strings.Cut(v, "=")
		p := b.byDir[filepath.Clean(d)]
		if !ok || p == nil {
			return nil, fmt.Errorf("-version %q: want dir=vN for a dir in the bundle", v)
		}
		if p.path, err = withMajor(p.path, major); err != nil {
			return nil, err
		}
	}
	// Resolve every import: in the bundle, live on onyx, or genesis.
	mapping := map[string]string{}
	taken := map[string]string{}
	for _, p := range all {
		if other, dup := taken[p.path]; dup {
			return nil, fmt.Errorf("%s and %s would both upload to %s; give one a different -version", other, p.dir, p.path)
		}
		taken[p.path] = p.dir
		mapping[p.module] = p.path
	}
	for _, p := range all {
		for _, imp := range p.imports {
			if _, ok := mapping[imp]; ok {
				continue
			}
			if !strings.HasPrefix(imp, "gno.land/p/moul/") && !strings.HasPrefix(imp, "gno.land/r/moul/") {
				continue
			}
			live, ok := known[imp]
			if !ok {
				return nil, fmt.Errorf("%s imports %s, which is neither in the bundle nor recorded as live on %s", p.dir, imp, onyxChainID)
			}
			mapping[imp] = live
		}
	}
	for _, p := range all {
		for name, src := range p.files {
			p.files[name] = rewrite(src, mapping)
		}
	}
	if b.pkgs, err = topo(all, byModule); err != nil {
		return nil, err
	}
	return b, nil
}

// rewrite replaces every quoted occurrence of a mapped path, and the module
// line, which is the only place a path appears unquoted-in-context we care
// about (gnomod.toml quotes it too).
func rewrite(src string, mapping map[string]string) string {
	keys := make([]string, 0, len(mapping))
	for k := range mapping {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	pairs := make([]string, 0, 2*len(keys))
	for _, k := range keys {
		pairs = append(pairs, strconv.Quote(k), strconv.Quote(mapping[k]))
	}
	return strings.NewReplacer(pairs...).Replace(src)
}

func indexDeployments(root string) (map[string]string, error) {
	known := map[string]string{}
	for _, top := range []string{"p", "r"} {
		err := filepath.WalkDir(filepath.Join(root, top), func(path string, d os.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if d.IsDir() || d.Name() != "gnomod.toml" {
				return nil
			}
			raw, err := os.ReadFile(path)
			if err != nil {
				return err
			}
			m := parseGnomod(string(raw))
			if live, ok := m.deploys[onyxChainID]; ok && m.module != "" {
				known[m.module] = live
			}
			return nil
		})
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			return nil, err
		}
	}
	return known, nil
}

func isShipped(name string) bool {
	if strings.HasSuffix(name, "_test.gno") || strings.HasSuffix(name, "_filetest.gno") {
		return false
	}
	return strings.HasSuffix(name, ".gno") || name == "gnomod.toml" || name == "README.md"
}

func loadPkg(root, dir string) (*pkg, error) {
	entries, err := os.ReadDir(filepath.Join(root, dir))
	if err != nil {
		return nil, err
	}
	p := &pkg{dir: dir, files: map[string]string{}}
	seen := map[string]bool{}
	for _, e := range entries {
		if e.IsDir() || !isShipped(e.Name()) {
			continue // subdirectories are other packages, filetests, testdata
		}
		raw, err := os.ReadFile(filepath.Join(root, dir, e.Name()))
		if err != nil {
			return nil, err
		}
		src := string(raw)
		if e.Name() == "gnomod.toml" {
			m := parseGnomod(src)
			p.module, p.private = m.module, m.private
			src = minimalGnomod(m)
		} else if strings.HasSuffix(e.Name(), ".gno") {
			f, err := parser.ParseFile(token.NewFileSet(), e.Name(), src, parser.ImportsOnly)
			if err != nil {
				return nil, fmt.Errorf("%s/%s: %w", dir, e.Name(), err)
			}
			for _, is := range f.Imports {
				imp, _ := strconv.Unquote(is.Path.Value)
				if !seen[imp] {
					seen[imp] = true
					p.imports = append(p.imports, imp)
				}
			}
		}
		p.files[e.Name()] = src
	}
	if p.module == "" {
		return nil, fmt.Errorf("%s: no module line in gnomod.toml", dir)
	}
	sort.Strings(p.imports)
	return p, nil
}

// minimalGnomod drops comments and deployment records: they describe the
// repository copy, and every byte uploaded is a byte of deposit.
func minimalGnomod(m gnomod) string {
	s := "module = " + strconv.Quote(m.module) + "\ngno = \"0.9\"\n"
	if m.private {
		s += "private = true\n"
	}
	return s
}

func topo(all []*pkg, byModule map[string]*pkg) ([]*pkg, error) {
	sort.Slice(all, func(i, j int) bool { return all[i].dir < all[j].dir })
	state := map[*pkg]int{} // 1 visiting, 2 done
	var order []*pkg
	var visit func(p *pkg, stack []string) error
	visit = func(p *pkg, stack []string) error {
		switch state[p] {
		case 1:
			return fmt.Errorf("import cycle: %s", strings.Join(append(stack, p.dir), " -> "))
		case 2:
			return nil
		}
		state[p] = 1
		for _, imp := range p.imports {
			if dep, ok := byModule[imp]; ok {
				if err := visit(dep, append(stack, p.dir)); err != nil {
					return err
				}
			}
		}
		state[p] = 2
		order = append(order, p)
		return nil
	}
	for _, p := range all {
		if err := visit(p, nil); err != nil {
			return nil, err
		}
	}
	return order, nil
}

func (p *pkg) size() int {
	n := 0
	for _, s := range p.files {
		n += len(s)
	}
	return n
}

// deposit is the max-deposit for an upload of size source bytes to path: a
// realm (a path under gno.land/r/) stores more per source byte than a pure
// package.
func deposit(path string, size int) int {
	ratio := depositRatio
	if strings.HasPrefix(path, "gno.land/r/") {
		ratio = realmRatio
	}
	return int(math.Ceil(ratio*storagePrice*float64(size))) + depositFloor
}

func addpkgGas(size int) int {
	g := addpkgGasBase + addpkgGasByte*size
	if g > addpkgGasMax {
		g = addpkgGasMax
	}
	return g
}

func fee(gas int) int { return int(math.Ceil(float64(gas) * gasPrice)) }

// comment makes s safe on a "# ..." line of deploy.sh: a newline in a
// directory name would otherwise end the comment and start a command.
func comment(s string) string {
	return strings.Map(func(r rune) rune {
		if r < 0x20 || r == 0x7f {
			return '?'
		}
		return r
	}, s)
}

// shellQuote single-quotes s for sh, so no $, backtick or backslash in an
// argument is ever expanded.
func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

// marker is the file every bundle directory holds, written by this tool and
// by nothing else: clearOut replaces only a directory that carries it, with
// exactly this content, so a directory that merely holds some deploy.sh (a
// repository with its own) is never wiped.
const (
	marker        = ".onyxbundle"
	markerContent = "written by tools/onyxbundle; this directory is replaced on every run\n"
)

// clearOut empties out only when it is missing, empty, or a bundle this tool
// wrote (it holds the marker): -out . must never wipe a repository.
func clearOut(out string) error {
	entries, err := os.ReadDir(out)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if len(entries) == 0 {
		return nil
	}
	raw, err := os.ReadFile(filepath.Join(out, marker))
	if err != nil || string(raw) != markerContent {
		return fmt.Errorf("-out %s is not empty and holds no %s written by this tool: refusing to replace it", out, marker)
	}
	return os.RemoveAll(out)
}

func (b *bundle) write(out string) (string, error) {
	var sb strings.Builder
	sb.WriteString("#!/bin/sh\n")
	sb.WriteString("# Written by tools/onyxbundle. onyx-1 only; nothing here was signed or sent.\n")
	sb.WriteString("# Run as: KEY=<gnokey key name for " + b.ns + "> sh deploy.sh\n")
	// rpc.onyx sat 5,900 blocks behind, catching up, on 2026-12-11: a node that
	// is not at the tip cannot take a broadcast, so the signer can pick another.
	sb.WriteString("# REMOTE=https://onyx.rpc.onbloc.xyz:443 picks another RPC; check its /status first.\n")
	sb.WriteString("set -eu\n")
	sb.WriteString(`: "${KEY:?name of the gnokey key holding ` + b.ns + `}"` + "\n")
	sb.WriteString(`cd "$(dirname "$0")"` + "\n")
	sb.WriteString("CHAIN=" + onyxChainID + "\nREMOTE=\"${REMOTE:-" + onyxRemote + "}\"\n")
	for i, p := range b.pkgs {
		sub := fmt.Sprintf("%02d", i)
		size := p.size()
		gas := addpkgGas(size)
		fmt.Fprintf(&sb, "\n# %s -> %s (%d source bytes)\n", comment(p.dir), comment(p.path), size)
		fmt.Fprintf(&sb, "gnokey maketx addpkg -pkgdir %s -pkgpath %s -gas-wanted %d -gas-fee %dugnot -max-deposit %dugnot -broadcast -chainid \"$CHAIN\" -remote \"$REMOTE\" \"$KEY\"\n",
			sub, shellQuote(p.path), gas, fee(gas), deposit(p.path, size))
	}
	for _, c := range b.calls {
		target, ok := b.pathOf(c.dir)
		if !ok {
			return "", fmt.Errorf("-call %s: that package is not in the bundle, nor -live", c.dir)
		}
		fmt.Fprintf(&sb, "\n# %s.%s\ngnokey maketx call -pkgpath %s -func %s", comment(c.dir), c.fn, shellQuote(target), shellQuote(c.fn))
		for _, a := range c.args {
			if strings.HasPrefix(a, "@") {
				ref, ok := b.pathOf(filepath.Clean(a[1:]))
				if !ok {
					return "", fmt.Errorf("-call arg %s: that package is not in the bundle, nor -live", a)
				}
				a = ref
			}
			sb.WriteString(" -args " + shellQuote(a))
		}
		fmt.Fprintf(&sb, " -gas-wanted %d -gas-fee %dugnot -max-deposit %dugnot -broadcast -chainid \"$CHAIN\" -remote \"$REMOTE\" \"$KEY\"\n",
			callGas, fee(callGas), callDeposit)
	}
	script := sb.String()
	if err := clearOut(out); err != nil {
		return "", err
	}
	for i, p := range b.pkgs {
		d := filepath.Join(out, fmt.Sprintf("%02d", i))
		if err := os.MkdirAll(d, 0o755); err != nil {
			return "", err
		}
		for name, src := range p.files {
			if err := os.WriteFile(filepath.Join(d, name), []byte(src), 0o644); err != nil {
				return "", err
			}
		}
	}
	if err := os.WriteFile(filepath.Join(out, "deploy.sh"), []byte(script), 0o755); err != nil {
		return "", err
	}
	if err := os.WriteFile(filepath.Join(out, marker), []byte(markerContent), 0o644); err != nil {
		return "", err
	}
	return script, nil
}
