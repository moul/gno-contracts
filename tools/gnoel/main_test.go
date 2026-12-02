package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"fmt"
	"strings"
	"testing"
	"time"
)

func TestGuessReview(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	opts := options{chain: "onyx-1", realm: defaultRealm}
	player := "g1manfred47kzduec920z88wfr64ylksmdcedlf5"
	sum, sealed, err := seal(opts, 1, player, "Gnoël", &key.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	valid := publicAttempt{id: 1, player: player, commitment: sum, sealedSalt: sealed, status: 1}
	wrongAddress := valid
	wrongAddress.player = "g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv"
	wrongCiphertext := valid
	wrongCiphertext.sealedSalt = strings.Repeat("a", 512)
	for _, tt := range []struct {
		name    string
		day     int
		guess   publicAttempt
		answers []string
		want    bool
	}{
		{"accepted variant", 1, valid, []string{"gnoland", "  Gnoël\n"}, true},
		{"case matters", 1, valid, []string{"gnoël"}, false},
		{"different signer", 1, wrongAddress, []string{"Gnoël"}, false},
		{"different door", 2, valid, []string{"Gnoël"}, false},
		{"invalid ciphertext", 1, wrongCiphertext, []string{"Gnoël"}, false},
	} {
		t.Run(tt.name, func(t *testing.T) {
			if got := matches(opts, tt.day, tt.guess, tt.answers, key); got != tt.want {
				t.Fatalf("got %t, want %t", got, tt.want)
			}
		})
	}
}

func TestReviewCarriedSeal(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	current := options{chain: "onyx-1", realm: defaultRealm}
	legacy := current
	legacy.realm = strings.TrimSuffix(current.realm, "/v1") + "/v0"
	player := "g1manfred47kzduec920z88wfr64ylksmdcedlf5"
	sum, sealed, err := seal(legacy, 1, player, "answer", &key.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	line := fmt.Sprintf("1\t%s\t%s\t%s\t1\t%s\n", player, sum, sealed, legacy.realm)
	batch, err := parseAttempts(line)
	if err != nil || len(batch) != 1 {
		t.Fatalf("invalid carried attempt: %v", err)
	}
	if !matches(current, 1, batch[0], []string{"answer"}, key) {
		t.Fatal("review must check a carried seal against its original realm")
	}
	if got, want := snapshot(batch), fmt.Sprintf("%x", sha256.Sum256([]byte(line))); got != want {
		t.Fatalf("snapshot = %s, want %s", got, want)
	}
}

func TestCalendarWireFormat(t *testing.T) {
	row := "2\t4\t2\t1\t1796252400\tpublic-key\tVGl0bGU=\tQ2x1ZQ==\n"
	raw, err := parseEvalString(fmt.Sprintf("(%q string)\n", row))
	if err != nil {
		t.Fatal(err)
	}
	got, err := parseCalendar(raw)
	if err != nil || len(got) != 1 || got[0] != (door{2, 4, 2, 1796252400, "public-key"}) {
		t.Fatalf("got %#v, %v", got, err)
	}
	if _, err := parseCalendar(strings.Replace(row, "\t4\t2\t", "\t2\t4\t", 1)); err == nil {
		t.Fatal("review count beyond submissions accepted")
	}
}

func TestNextMidnight(t *testing.T) {
	paris, err := time.LoadLocation("Europe/Paris")
	if err != nil {
		t.Fatal(err)
	}
	for _, day := range []time.Time{
		time.Date(2026, 12, 31, 23, 55, 0, 0, paris),
		time.Date(2026, 3, 29, 0, 0, 0, 0, paris),
	} {
		got := nextMidnight(day)
		if got.Day() != day.AddDate(0, 0, 1).Day() || got.Hour() != 0 || got.Location() != paris {
			t.Fatalf("next midnight after %s: %s", day, got)
		}
	}
}
