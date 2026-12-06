package advent

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"strconv"
	"strings"
	"testing"
	"time"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

// seasonOneRows is a v1 door as v1's Calendar and Attempts print it.
type seasonOneRows struct {
	calendar string
	attempts []string
}

func seasonOneDoor(day int, title, clue, key string, reviewFrom int64, players []address, statuses string, origins map[int]string) seasonOneRows {
	var s seasonOneRows
	reviewed, solves := 0, 0
	for i, p := range players {
		status := int(statuses[i] - '0')
		if status != pending {
			reviewed++
		}
		if status == solved {
			solves++
		}
		s.attempts = append(s.attempts, strings.Join([]string{
			strconv.Itoa(i + 1), p.String(), commitmentFor(day, i), strings.Repeat("b", 512), strconv.Itoa(status), origins[i+1],
		}, "\t"))
	}
	s.calendar = strings.Join([]string{
		strconv.Itoa(day), strconv.Itoa(len(players)), strconv.Itoa(reviewed), strconv.Itoa(solves),
		strconv.FormatInt(reviewFrom, 10), key,
		base64.StdEncoding.EncodeToString([]byte(title)), base64.StdEncoding.EncodeToString([]byte(clue)),
	}, "\t") + "\n"
	return s
}

// page is what v1's Attempts(day, start) returns for these rows, capped at count.
func (s seasonOneRows) page(start, count int) string {
	end := start - 1 + count
	if end > len(s.attempts) {
		end = len(s.attempts)
	}
	return strings.Join(s.attempts[start-1:end], "\n") + "\n"
}

// TestMigration carries a short v1 season into v3: door 1 with more reviewed
// seals than one page and two still pending, door 2 re-keyed with one pending.
func TestMigration(cur realm, t *testing.T) {
	reset()
	migrating = true
	defer reset()
	oldKey, newKey := strings.Repeat("a", 588), strings.Repeat("c", 588)
	const reviewFrom = int64(1796252400)
	legacyV0 := "gno.land/r/moul/advent/v0"

	players := make([]address, 37)
	statuses := ""
	for i := range players {
		players[i] = testutils.TestAddress("player" + strconv.Itoa(i))
		switch {
		case i >= 35:
			statuses += "1" // still pending on v1
		case i%3 == 1:
			statuses += "2"
		default:
			statuses += "3"
		}
	}
	one := seasonOneDoor(1, "Door one", "First clue", oldKey, reviewFrom, players, statuses, map[int]string{1: legacyV0})
	two := seasonOneDoor(2, "Door two", "Second clue", oldKey, reviewFrom+86400, players[:3], "321", nil)
	pendingPlayer := players[2]

	// Only the organizer migrates, and guesses wait until it is done.
	testing.SetRealm(testing.NewUserRealm(fleetPeer))
	uassert.AbortsWithMessage(t, cur, "organizer only", func() {
		MigrateDoor(cross(cur), one.calendar, "")
	})
	testing.SetRealm(testing.NewUserRealm(organizer))
	uassert.AbortsWithMessage(t, cur, "expected one v1 Calendar row", func() {
		MigrateDoor(cross(cur), one.calendar+two.calendar, "")
	})
	MigrateDoor(cross(cur), one.calendar, "")
	MigrateDoor(cross(cur), two.calendar, newKey)
	uassert.AbortsWithMessage(t, cur, "invalid or already open door", func() {
		MigrateDoor(cross(cur), one.calendar, "")
	})
	uassert.AbortsWithMessage(t, cur, "door 1 still has seals to carry over", func() {
		FinishMigration(cross(cur))
	})
	testing.SetRealm(testing.NewUserRealm(pendingPlayer))
	uassert.AbortsWithMessage(t, cur, "the v1 season is being carried over", func() {
		Submit(cross(cur), 2, commitmentFor(2, 9), strings.Repeat("b", 512))
	})

	// The rows must come in order, reviewed, at most a page at a time.
	testing.SetRealm(testing.NewUserRealm(organizer))
	uassert.AbortsWithMessage(t, cur, "expected the next v1 Attempts row", func() {
		MigrateSeals(cross(cur), 1, one.page(2, 1))
	})
	uassert.AbortsWithMessage(t, cur, "expected 1 to 32 rows, none past v1's reviewed seals", func() {
		MigrateSeals(cross(cur), 1, one.page(1, 33))
	})
	uassert.Equal(t, 3, MigrateSeals(cross(cur), 1, one.page(1, PageLimit)))
	uassert.AbortsWithMessage(t, cur, "expected 1 to 32 rows, none past v1's reviewed seals", func() {
		MigrateSeals(cross(cur), 1, one.page(33, 4)) // 33 to 35 are reviewed, 36 is pending
	})
	uassert.Equal(t, 0, MigrateSeals(cross(cur), 1, one.page(33, 3)))
	uassert.Equal(t, 0, MigrateSeals(cross(cur), 2, two.page(1, 2)))
	FinishMigration(cross(cur))
	uassert.False(t, Migrating())
	uassert.AbortsWithMessage(t, cur, "migration is closed", func() {
		MigrateSeals(cross(cur), 1, one.page(36, 1))
	})

	// The doors: same text and schedule, v1's key unless re-keyed, counts
	// without the pending guesses.
	d1, d2 := doors(1), doors(2)
	uassert.Equal(t, "Door one", d1.title)
	uassert.Equal(t, "First clue", d1.clue)
	uassert.Equal(t, reviewFrom, d1.reviewFrom)
	uassert.Equal(t, oldKey, d1.publicKey)
	uassert.Equal(t, newKey, d2.publicKey)
	uassert.True(t, strings.HasPrefix(Calendar(), "1\t35\t35\t23\t1796252400\t"+oldKey+"\t"), "door 1 counts its reviewed seals only")
	uassert.Equal(t, 2, d2.submitted)
	uassert.Equal(t, 1, d2.solves)

	// The verdicts: v1's rows under v1's IDs, each dated by the realm it was
	// sent to, so the page can still find the transaction of every solve. A
	// seal v1 carried from v0 keeps v0 as its origin.
	first := one.attempts[0] + "\n" + one.attempts[1] + seasonOne() + "\n"
	uassert.Equal(t, first, Attempts(1, 1)[:len(first)])
	uassert.True(t, strings.HasSuffix(one.attempts[0], "\t"+legacyV0))
	uassert.Equal(t, 32, strings.Count(Attempts(1, 1), "\n"))
	uassert.Equal(t, 3, strings.Count(Attempts(1, 33), "\n"))
	uassert.Equal(t, 23, strings.Count(Leaders(), "\n"), "every v1 solver is on the Nice List")
	uassert.True(t, strings.HasPrefix(Leaders(), players[0].String()+"\t2\n"), "two solves lead")
	uassert.Equal(t, "33"+strings.Repeat("0", 22), Progress(players[0].String()))
	uassert.Equal(t, "22"+strings.Repeat("0", 22), Progress(players[1].String()))
	uassert.Equal(t, "30"+strings.Repeat("0", 22), Progress(pendingPlayer.String()), "the pending v1 guess did not come over")
	uassert.Equal(t, strings.Repeat("0", 24), Progress(players[35].String()))
	uassert.True(t, strings.Contains(Render(""), "The first 2 doors and their verdicts came over from [the v1 season](/r/moul/advent/v1)"))
	uassert.True(t, strings.Contains(Render("seal/1/2"), "**Sealed on** `gno.land/r/moul/advent/v1`"))

	// After: a miss guesses again, the pending players resubmit, a solve cannot.
	salt := strings.Repeat("b", 512)
	testing.SetRealm(testing.NewUserRealm(players[1]))
	uassert.Equal(t, 36, Submit(cross(cur), 1, commitmentFor(1, 99), salt))
	testing.SetRealm(testing.NewUserRealm(players[35]))
	uassert.Equal(t, 37, Submit(cross(cur), 1, commitmentFor(1, 98), salt))
	testing.SetRealm(testing.NewUserRealm(pendingPlayer))
	uassert.Equal(t, 3, Submit(cross(cur), 2, commitmentFor(2, 9), salt))
	testing.SetRealm(testing.NewUserRealm(players[0]))
	uassert.AbortsWithMessage(t, cur, "you already have a pending guess or a solve", func() {
		Submit(cross(cur), 1, commitmentFor(1, 97), salt)
	})
	testing.SetRealm(testing.NewUserRealm(fleetPeer))
	d2.reviewFrom = time.Now().Unix()
	Review(cross(cur), 2, 3, "1", d2.snapshot(3, 1))
	uassert.Equal(t, "3", Progress(pendingPlayer.String())[1:2])
	uassert.True(t, strings.HasSuffix(Attempts(2, 3), "\t3\t\n"), "a v3 seal has no origin")
}

// A page whose verdicts disagree with v1's own solve count is refused, so a
// mistyped page cannot inflate the Nice List.
func TestMigrationSolveCount(cur realm, t *testing.T) {
	reset()
	migrating = true
	defer reset()
	players := []address{testutils.TestAddress("a"), testutils.TestAddress("b")}
	door := seasonOneDoor(3, "Door three", "Third clue", strings.Repeat("a", 588), 1796252400, players, "32", nil)
	door.attempts[1] = strings.Replace(door.attempts[1], "\t2\t", "\t3\t", 1)
	testing.SetRealm(testing.NewUserRealm(organizer))
	MigrateDoor(cross(cur), door.calendar, "")
	// A test keeps the writes of an aborted call, a transaction would not:
	// the check that refuses before writing goes first.
	uassert.AbortsWithMessage(t, cur, "v1 seal is not reviewed", func() {
		MigrateSeals(cross(cur), 3, strings.Replace(door.page(1, 1), "\t3\t", "\t1\t", 1))
	})
	uassert.AbortsWithMessage(t, cur, "the solves do not add up to v1's count", func() {
		MigrateSeals(cross(cur), 3, door.page(1, 2))
	})
}

func TestFinishWithoutSeasonOne(cur realm, t *testing.T) {
	reset()
	migrating = true
	defer reset()
	testing.SetRealm(testing.NewUserRealm(organizer))
	FinishMigration(cross(cur))
	uassert.False(t, Migrating())
	uassert.False(t, strings.Contains(Render(""), "v1 season"), "nothing came over, nothing to say")
}

func commitmentFor(day, i int) string {
	sum := sha256.Sum256([]byte(strconv.Itoa(day) + "/" + strconv.Itoa(i)))
	return hex.EncodeToString(sum[:])
}
