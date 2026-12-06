package main

import (
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
)

// Gas for the migration calls, from what r/moul/advent/v3's tests measured:
// MigrateDoor 11.8M, MigrateSeals about 15.5M per seal (124M for 8, 509M for
// 32), FinishMigration 0.5M. Each limit leaves room for the transaction's own
// cost and for v1 rows longer than the test's.
const (
	migratePage     = 8
	migrateDoorGas  = 30_000_000
	migrateSealGas  = 20_000_000
	migrateBaseGas  = 30_000_000
	migrateFinalGas = 10_000_000
)

// migrate carries the v1 season into v3. v1 is a private realm that no realm
// can import, so this reads its public rows over RPC and sends them to v3,
// which checks their shape and order:
//
//  1. MigrateDoor with v1's Calendar row, for each v1 door not on v3 yet.
//  2. MigrateSeals with the next rows of v1's Attempts, page by page, until
//     every seal v1 had reviewed when the door came over is on v3.
//  3. FinishMigration, with -finish.
//
// It resumes from v3's Migration() read, so a run cut short is simply run
// again. Without -run it prints the transactions of a full run.
func migrate(opts options, from, newKey string, page int, finish bool) error {
	if page < 1 || page > 32 {
		return errors.New("-page must be 1 to 32")
	}
	source := opts
	source.realm = from
	seasonOne, err := source.eval("Calendar()")
	if err != nil {
		return fmt.Errorf("v1 calendar: %w", err)
	}
	rows := map[int]string{}
	var oldDoors []door
	for _, line := range strings.Split(strings.TrimSuffix(seasonOne, "\n"), "\n") {
		if line == "" {
			continue
		}
		d, err := parseCalendar(line)
		if err != nil {
			return fmt.Errorf("v1 calendar: %w", err)
		}
		rows[d[0].day] = line
		oldDoors = append(oldDoors, d[0])
	}
	sort.Slice(oldDoors, func(i, j int) bool { return oldDoors[i].day < oldDoors[j].day })

	current, err := opts.calendar()
	if err != nil {
		return fmt.Errorf("v3 calendar: %w", err)
	}
	onV3 := map[int]door{}
	for _, d := range current {
		onV3[d.day] = d
	}
	status, err := opts.eval("Migration()")
	if err != nil {
		return fmt.Errorf("v3 migration: %w", err)
	}
	if status == "closed\n" {
		return errors.New("the migration on v3 is closed")
	}
	left := map[int]int{}
	for _, line := range strings.Split(strings.TrimSuffix(status, "\n"), "\n") {
		if line == "" {
			continue
		}
		day, count, ok := strings.Cut(line, "\t")
		d, e1 := strconv.Atoi(day)
		n, e2 := strconv.Atoi(count)
		if !ok || e1 != nil || e2 != nil {
			return fmt.Errorf("v3 migration: unreadable row %q", line)
		}
		left[d] = n
	}

	for _, old := range oldDoors {
		start, todo := 1, old.reviewed
		if d, open := onV3[old.day]; open {
			if left[old.day] == 0 {
				continue // carried over already, or opened on v3 directly
			}
			start, todo = d.submitted+1, left[old.day]
		} else {
			fmt.Printf("# door %d: %q, %d reviewed seal(s) to carry over\n", old.day, old.title, old.reviewed)
			if err := opts.withGas(migrateDoorGas).call("MigrateDoor", rows[old.day], newKey); err != nil {
				return fmt.Errorf("door %d: %w", old.day, err)
			}
		}
		for todo > 0 {
			raw, err := source.eval(fmt.Sprintf("Attempts(%d,%d)", old.day, start))
			if err != nil {
				return fmt.Errorf("door %d v1 attempts: %w", old.day, err)
			}
			lines := strings.Split(strings.TrimSuffix(raw, "\n"), "\n")
			if raw == "" || len(lines) == 0 {
				return fmt.Errorf("door %d: v1 has no attempt %d", old.day, start)
			}
			lines = lines[:min(len(lines), todo)]
			for len(lines) > 0 {
				batch := lines[:min(page, len(lines))]
				if !strings.HasPrefix(batch[0], strconv.Itoa(start)+"\t") {
					return fmt.Errorf("door %d: expected v1 attempt %d", old.day, start)
				}
				gas := migrateBaseGas + migrateSealGas*len(batch)
				if err := opts.withGas(gas).call("MigrateSeals", strconv.Itoa(old.day), strings.Join(batch, "\n")+"\n"); err != nil {
					return fmt.Errorf("door %d seals from %d: %w", old.day, start, err)
				}
				start += len(batch)
				todo -= len(batch)
				lines = lines[len(batch):]
			}
		}
	}
	if finish {
		return opts.withGas(migrateFinalGas).call("FinishMigration")
	}
	return nil
}

// withGas sizes one transaction, at the 0.003 ugnot per gas unit of the
// default 30M gas for 90000ugnot.
func (opts options) withGas(gas int) options {
	opts.gas = strconv.Itoa(gas)
	opts.fee = strconv.Itoa(gas*3/1000) + "ugnot"
	return opts
}
