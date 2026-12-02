package main

import (
	"strings"
	"testing"
)

func TestReadmeShowsPublicDeploymentsWithoutCheckTime(t *testing.T) {
	const deployed = "gno.land/r/g1test/advent/v0"
	manifest := &Manifest{
		Networks:        defaultNetworks(),
		StatusCheckedAt: "2026-12-02T10:00:00Z",
		Contracts: []Contract{{
			PkgPath: "gno.land/r/moul/advent/v0",
			Dir:     "r/moul/advent",
			Kind:    "r",
			Published: map[string]Pub{
				"onyx": {Uploaded: true, Path: deployed},
			},
		}},
	}

	got := renderTable(manifest)
	for _, want := range []string{
		"| Package | onyx | mainnet | Monorepo |",
		"[✅](https://onyx.testnets.gno.land/r/g1test/advent/v0)",
	} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %q in README table", want)
		}
	}
	if strings.Contains(got, "| staging |") || strings.Contains(got, "| Deps |") {
		t.Error("internal columns should be absent from the README")
	}
	manifest.StatusCheckedAt = "2026-12-02T11:00:00Z"
	if got != renderTable(manifest) {
		t.Error("check timestamp changed the rendered table")
	}
}
