package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const testNS = "g1jutn0scfag6kp4cty4z3j35nz4jln9lr926j6z"

// fixture writes a tiny repository: a shared dep live on onyx (cow), a dep
// that is not (orphan), and a three-package chain over them.
func fixture(t *testing.T) string {
	t.Helper()
	root := t.TempDir()
	files := map[string]string{
		"p/moul/cow/gnomod.toml": `module = "gno.land/p/moul/cow/v0"
gno = "0.9"

[[deployment]]
  chain = "onyx-1"
  path = "gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/cow/v0"
  revision = "4c02d6d"
`,
		// live elsewhere, not on onyx: a record for another chain must not count
		"p/moul/orphan/gnomod.toml": "module = \"gno.land/p/moul/orphan/v0\"\ngno = \"0.9\"\n\n[[deployment]]\n  chain = \"gnoland1\"\n  path = \"gno.land/p/moul/orphan/v0\"\n",
		"p/moul/lineage/gnomod.toml": `module = "gno.land/p/moul/lineage/v0"
gno = "0.9"
# a comment that costs deposit
`,
		"p/moul/lineage/lineage.gno":               "package lineage\n\nimport \"gno.land/p/moul/cow/v0\"\n\nvar _ = cow.NewTree\n",
		"p/moul/lineage/lineage_test.gno":          "package lineage\n\nimport \"gno.land/p/moul/orphan/v0\"\n",
		"r/moul/aff/gen1/gnomod.toml":              "module = \"gno.land/r/moul/aff/v1\"\ngno = \"0.9\"\n",
		"r/moul/aff/gen1/a.gno":                    "package aff\n\nimport (\n\t\"chain\"\n\t\"gno.land/p/moul/lineage/v0\"\n\t\"gno.land/p/nt/avl/v0\"\n)\n",
		"r/moul/aff/gen1/filetests/z_filetest.gno": "package main\n",
		"r/moul/aff/gen2/gnomod.toml":              "module = \"gno.land/r/moul/aff/v2\"\ngno = \"0.9\"\nprivate = true\n",
		"r/moul/aff/gen2/b.gno":                    "package aff\n\nimport v1 \"gno.land/r/moul/aff/v1\"\n\nconst self = \"gno.land/r/moul/aff/v2\"\n",
		"r/moul/bad/gnomod.toml":                   "module = \"gno.land/r/moul/bad/v0\"\ngno = \"0.9\"\n",
		"r/moul/bad/c.gno":                         "package bad\n\nimport \"gno.land/p/moul/orphan/v0\"\n",
	}
	for name, body := range files {
		p := filepath.Join(root, name)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return root
}

func TestRun(t *testing.T) {
	chain := []string{"r/moul/aff/gen2", "r/moul/aff/gen1", "p/moul/lineage"} // deliberately out of order
	tests := []struct {
		name    string
		args    []string
		wantErr string
		want    []string // substrings of deploy.sh, in this order
		files   map[string][]string
		absent  []string // files that must not be shipped
	}{
		{
			name:    "refuses any other chain",
			args:    append([]string{"-chain-id", "gnoland-1"}, chain...),
			wantErr: `chain id "gnoland-1" refused`,
		},
		{
			name:    "refuses a dep that is not live on onyx",
			args:    []string{"r/moul/bad"},
			wantErr: "imports gno.land/p/moul/orphan/v0, which is neither in the bundle nor recorded as live on onyx-1",
		},
		{
			name:    "refuses a bad namespace",
			args:    append([]string{"-ns", "moul"}, chain...),
			wantErr: "is not a g1 address",
		},
		{
			name: "rewrites the chain, maps shared deps, orders by import",
			args: append([]string{"-call", "r/moul/aff/gen1:AllowExtension:@r/moul/aff/gen2"}, chain...),
			want: []string{
				"set -eu",
				"CHAIN=onyx-1",
				`REMOTE="${REMOTE:-https://rpc.onyx.testnets.gno.land:443}"`,
				"-pkgpath 'gno.land/p/" + testNS + "/lineage/v0' ",
				"-pkgpath 'gno.land/r/" + testNS + "/aff/v1' ",
				"-pkgpath 'gno.land/r/" + testNS + "/aff/v2' ",
				"maketx call -pkgpath 'gno.land/r/" + testNS + "/aff/v1' -func 'AllowExtension' -args 'gno.land/r/" + testNS + "/aff/v2' -gas-wanted 30000000 -gas-fee 90000ugnot",
			},
			files: map[string][]string{
				"00/lineage.gno": {`"gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/cow/v0"`},
				"00/gnomod.toml": {`module = "gno.land/p/` + testNS + `/lineage/v0"`},
				"01/a.gno":       {`"gno.land/p/` + testNS + `/lineage/v0"`, `"gno.land/p/nt/avl/v0"`, `"chain"`},
				"02/b.gno":       {`v1 "gno.land/r/` + testNS + `/aff/v1"`, `"gno.land/r/` + testNS + `/aff/v2"`},
				"02/gnomod.toml": {"private = true"},
			},
			absent: []string{"00/lineage_test.gno", "01/filetests"},
		},
		{
			name: "imports a -live package from the namespace and uploads only the rest",
			args: []string{"-live", "p/moul/lineage=v2", "r/moul/aff/gen1"},
			want: []string{"-pkgpath 'gno.land/r/" + testNS + "/aff/v1' "},
			files: map[string][]string{
				"00/a.gno": {`"gno.land/p/` + testNS + `/lineage/v2"`},
			},
			absent: []string{"01"},
		},
		{
			name: "a -call reaches a -live package, and an @arg names one",
			args: []string{"-live", "r/moul/aff/gen1=v1", "-version", "r/moul/aff/gen2=v3",
				"-call", "r/moul/aff/gen1:AllowExtension:@r/moul/aff/gen2", "r/moul/aff/gen2"},
			want: []string{
				"-pkgpath 'gno.land/r/" + testNS + "/aff/v3' ",
				"maketx call -pkgpath 'gno.land/r/" + testNS + "/aff/v1' -func 'AllowExtension' -args 'gno.land/r/" + testNS + "/aff/v3'",
			},
			files: map[string][]string{
				"00/b.gno": {`v1 "gno.land/r/` + testNS + `/aff/v1"`},
			},
			absent: []string{"01"},
		},
		{
			name:    "refuses a -live with an empty major",
			args:    []string{"-live", "p/moul/lineage=", "r/moul/aff/gen1"},
			wantErr: "want dir=vN",
		},
		{
			name:    "refuses a package both uploaded and -live",
			args:    append([]string{"-live", "p/moul/lineage=v2"}, chain...),
			wantErr: "both in the bundle and -live",
		},
		{
			name:    "refuses a -live without a major",
			args:    []string{"-live", "p/moul/lineage", "r/moul/aff/gen1"},
			wantErr: "want dir=vN",
		},
		{
			name:    "refuses two packages landing on one path",
			args:    append([]string{"-version", "r/moul/aff/gen1=v2"}, chain...),
			wantErr: "would both upload to",
		},
		{
			name:    "refuses a -call into a package outside the bundle",
			args:    append([]string{"-call", "r/moul/bad:Foo"}, chain...),
			wantErr: "not in the bundle",
		},
		{
			name:    "refuses a function name that is not one",
			args:    append([]string{"-call", "r/moul/aff/gen1:Allow$(id)"}, chain...),
			wantErr: "is not an exported function name",
		},
		{
			name:    "refuses an unexported function",
			args:    append([]string{"-call", "r/moul/aff/gen1:allow"}, chain...),
			wantErr: "is not an exported function name",
		},
		{
			name: "a call argument is never expanded by the shell",
			args: append([]string{"-call", "r/moul/aff/gen1:Note:$HOME`id`'x"}, chain...),
			want: []string{`-args '$HOME` + "`id`" + `'\''x'`},
		},
		{
			name: "a new major for a path already taken",
			args: append([]string{"-version", "p/moul/lineage=v1"}, chain...),
			want: []string{"-pkgpath 'gno.land/p/" + testNS + "/lineage/v1' "},
			files: map[string][]string{
				"01/a.gno": {`"gno.land/p/` + testNS + `/lineage/v1"`},
			},
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			root := fixture(t)
			out := filepath.Join(t.TempDir(), "bundle")
			args := append([]string{"-root", root, "-ns", testNS, "-out", out}, tt.args...)
			err := run(args)
			if tt.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
					t.Fatalf("err = %v, want %q", err, tt.wantErr)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			script, err := os.ReadFile(filepath.Join(out, "deploy.sh"))
			if err != nil {
				t.Fatal(err)
			}
			rest := string(script)
			for _, w := range tt.want {
				i := strings.Index(rest, w)
				if i < 0 {
					t.Fatalf("deploy.sh lacks %q (in order):\n%s", w, script)
				}
				rest = rest[i+len(w):]
			}
			for name, subs := range tt.files {
				raw, err := os.ReadFile(filepath.Join(out, name))
				if err != nil {
					t.Fatal(err)
				}
				for _, s := range subs {
					if !strings.Contains(string(raw), s) {
						t.Errorf("%s lacks %q:\n%s", name, s, raw)
					}
				}
				if strings.Contains(string(raw), "gno.land/p/moul/") || strings.Contains(string(raw), "gno.land/r/moul/") {
					t.Errorf("%s still names a moul path:\n%s", name, raw)
				}
			}
			for _, name := range tt.absent {
				if _, err := os.Stat(filepath.Join(out, name)); err == nil {
					t.Errorf("%s was shipped", name)
				}
			}
		})
	}
}

// -out . must never wipe a repository: only a missing, empty or previous
// bundle directory is replaced.
func TestOutIsNeverAStrangersDirectory(t *testing.T) {
	root := fixture(t)
	busy := t.TempDir()
	if err := os.WriteFile(filepath.Join(busy, "precious.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	err := run([]string{"-root", root, "-ns", testNS, "-out", busy, "p/moul/lineage"})
	if err == nil || !strings.Contains(err.Error(), "refusing to replace it") {
		t.Fatalf("err = %v", err)
	}
	if _, err := os.Stat(filepath.Join(busy, "precious.txt")); err != nil {
		t.Fatal("a refused run must leave the directory alone")
	}
	out := filepath.Join(t.TempDir(), "bundle")
	for i := 0; i < 2; i++ { // the second run replaces the first bundle
		if err := run([]string{"-root", root, "-ns", testNS, "-out", out, "p/moul/lineage"}); err != nil {
			t.Fatalf("run %d: %s", i, err)
		}
	}
	// A deploy.sh alone is no proof of a bundle (round-3 review): a directory
	// with its own deploy.sh and no marker this tool wrote is left alone, and
	// so is one whose marker says something else.
	for _, m := range []string{"", "x"} {
		repo := t.TempDir()
		for name, body := range map[string]string{"deploy.sh": "#!/bin/sh\n", "main.go": "package main\n"} {
			if err := os.WriteFile(filepath.Join(repo, name), []byte(body), 0o644); err != nil {
				t.Fatal(err)
			}
		}
		if m != "" {
			if err := os.WriteFile(filepath.Join(repo, marker), []byte(m), 0o644); err != nil {
				t.Fatal(err)
			}
		}
		err := run([]string{"-root", root, "-ns", testNS, "-out", repo, "p/moul/lineage"})
		if err == nil || !strings.Contains(err.Error(), "refusing to replace it") {
			t.Fatalf("marker %q: err = %v", m, err)
		}
		if _, err := os.Stat(filepath.Join(repo, "main.go")); err != nil {
			t.Fatalf("marker %q: a refused run must leave the directory alone", m)
		}
	}
}

// A newline in a directory name must not end a deploy.sh comment and start
// a command (round-4 review).
func TestCommentNeverBreaksTheLine(t *testing.T) {
	if got := comment("r/moul/x\nrm -rf ~\r"); strings.ContainsAny(got, "\n\r") {
		t.Errorf("comment = %q", got)
	}
}

func TestDeposit(t *testing.T) {
	tests := []struct {
		path       string
		size, want int
	}{
		{"gno.land/p/ns/x/v0", 0, 1_000_000},
		{"gno.land/p/ns/x/v0", 38279, 4_253_715}, // 0.85 x 100 x 38,279 + 1 GNOT
		{"gno.land/p/ns/x/v0", 100_000, 9_500_000},
		// The round-4 refusals: gen1/v0, 18,599 source bytes, needed
		// 4,336,100; scoped/v1, 5,982, needed 1,644,500. Both fit now.
		{"gno.land/r/ns/affinity/gen1/v0", 18599, 6_579_700}, // 3.0 x 100 x 18,599 + 1 GNOT
		{"gno.land/r/ns/affinity/examples/scoped/v1", 5982, 2_794_600},
		{"gno.land/r/ns/x/v0", 100_000, 31_000_000},
	}
	for _, tt := range tests {
		if got := deposit(tt.path, tt.size); got != tt.want {
			t.Errorf("deposit(%s, %d) = %d, want %d", tt.path, tt.size, got, tt.want)
		}
	}
}
