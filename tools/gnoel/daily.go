package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"text/tabwriter"
	"time"
)

// dailyOutcome is the one line a timer leaves in the journal, and the error
// main turns into exit 1 (something failed) or 2 (a human must decide).
type dailyOutcome struct {
	summary string
	human   []string
	failed  error
}

func (o dailyOutcome) Error() string {
	msg := o.summary
	if len(o.human) > 0 {
		msg += "; needs a human: " + strings.Join(o.human, "; ")
	}
	if o.failed != nil {
		msg += "; failed: " + strings.ReplaceAll(o.failed.Error(), "\n", "; ")
	}
	return msg
}

// Unwrap lets main see needsHuman only when nothing failed: an error wins
// over a decision, because the run did not finish.
func (o dailyOutcome) Unwrap() error {
	if o.failed != nil {
		return o.failed
	}
	if len(o.human) > 0 {
		return needsHuman(o.human)
	}
	return nil
}

func defaultStatePath() string {
	state := os.Getenv("XDG_STATE_HOME")
	if state == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return ""
		}
		state = filepath.Join(home, ".local", "state")
	}
	return filepath.Join(state, "gnoel", "observed.json")
}

// daily makes the chain match the plan, one step at a time, and is safe to
// run every 15 minutes: every action is decided from the chain's state.
//
//  1. One Calendar() read, through the RPC fallback list.
//  2. A door that is due, absent from the chain and accepted is published
//     with door_key, which must be the key pinned on the latest open door
//     unless rotate_door_key is set. A due draft or skip is never published,
//     and is logged.
//  3. An open door whose clue differs from clue.md gets UpdateClue. A title
//     cannot change on chain, so a title mismatch is only reported.
//  4. Pending guesses are reviewed against answers.txt, each door with the
//     key among door_key and old_door_keys that matches the one it pins.
//
// The publish and edit of this run are not in the calendar it read, so their
// doors are reviewed on the next run; a fresh door has no guess anyway.
func daily(p *plan, opts options, now time.Time, statePath string, out io.Writer) error {
	raw, remote, err := opts.query("Calendar()")
	if err != nil {
		return dailyOutcome{summary: "calendar unreadable", failed: err}
	}
	opts.remote = remote // broadcast through the endpoint that answered
	onChain, err := parseCalendar(raw)
	if err != nil {
		return dailyOutcome{summary: "calendar unreadable", failed: err}
	}
	live := map[int]door{}
	pinned, pinnedDay := "", 0
	for _, d := range onChain {
		live[d.day] = d
		if d.day > pinnedDay {
			pinned, pinnedDay = d.publicKey, d.day
		}
	}

	var o dailyOutcome
	var published, edited []string
	human := func(format string, args ...any) {
		msg := fmt.Sprintf(format, args...)
		fmt.Fprintln(out, "NEEDS A HUMAN:", msg)
		o.human = append(o.human, msg)
	}
	for _, day := range p.days() {
		d := p.doors[day]
		if c, open := live[day]; open {
			if d.status == statusSkip {
				human("day %d is open on chain but marked skip in the plan", day)
				continue
			}
			if d.title != "" && d.title != c.title {
				human("day %d title on chain is %q, the plan says %q, and a title cannot change", day, c.title, d.title)
			}
			if d.clue == "" || d.clue == clueText(c.clue) {
				continue
			}
			if d.status != statusAccepted || len(d.problems) > 0 {
				human("day %d clue differs from the chain but the door is %s, not editing", day, describe(d))
				continue
			}
			fmt.Fprintf(out, "day %d: clue differs from the chain, correcting it\n", day)
			if err := opts.call("UpdateClue", strconv.Itoa(day), d.clue); err != nil {
				o.failed = errors.Join(o.failed, fmt.Errorf("day %d edit: %w", day, err))
				continue
			}
			edited = append(edited, strconv.Itoa(day))
			continue
		}
		if now.Before(d.publishAt) {
			continue
		}
		switch {
		case d.status == statusSkip:
			fmt.Fprintf(out, "DAY %d IS DUE SINCE %s AND MARKED SKIP: not publishing\n", day, d.publishAt.Format(time.RFC3339))
			continue
		case d.status != statusAccepted || len(d.problems) > 0:
			human("day %d is due since %s and is %s, not publishing", day, d.publishAt.Format(time.RFC3339), describe(d))
			continue
		}
		mine, err := p.publicDoorKey()
		if err != nil {
			o.failed = errors.Join(o.failed, fmt.Errorf("day %d: door key: %w", day, err))
			continue
		}
		key := mine
		if pinned != "" && pinned != mine && !p.rotateDoorKey {
			human("day %d: door_key does not match the key pinned on day %d; set rotate_door_key = true to open it with door_key anyway", day, pinnedDay)
			continue
		}
		fmt.Fprintf(out, "day %d: due since %s and accepted, publishing %q\n", day, d.publishAt.Format(time.RFC3339), d.title)
		reviewFrom := strconv.FormatInt(now.Add(editWindow).Unix(), 10)
		if err := opts.call("Publish", strconv.Itoa(day), d.title, d.clue, key, reviewFrom); err != nil {
			o.failed = errors.Join(o.failed, fmt.Errorf("day %d publish: %w", day, err))
			continue
		}
		published = append(published, strconv.Itoa(day))
	}

	reviewed := 0
	state, err := loadObservations(statePath)
	if err != nil {
		o.failed = errors.Join(o.failed, err)
	} else {
		for _, c := range onChain {
			if c.submitted == c.reviewed {
				continue
			}
			var answers []string
			if d := p.doors[c.day]; d != nil {
				answers = d.answers
			}
			key, err := p.reviewKey(c.publicKey)
			if errors.Is(err, errNoDoorKey) {
				human("day %d has %d pending guess(es) and %v", c.day, c.submitted-c.reviewed, err)
				continue
			}
			if err != nil {
				o.failed = errors.Join(o.failed, fmt.Errorf("day %d review key: %w", c.day, err))
				continue
			}
			reviewed++
			if err := opts.reviewDoor(c, p.dir, solution{Key: key, Answers: answers}, state); err != nil {
				o.failed = errors.Join(o.failed, fmt.Errorf("day %d review: %w", c.day, err))
			}
		}
	}

	o.summary = fmt.Sprintf("gnoel daily %s: %d open on chain, published [%s], edited [%s], %d door(s) with pending guesses",
		now.Format(time.RFC3339), len(onChain), strings.Join(published, " "), strings.Join(edited, " "), reviewed)
	if o.failed != nil || len(o.human) > 0 {
		return o
	}
	fmt.Fprintln(os.Stderr, o.summary)
	return nil
}

func describe(d *planDoor) string {
	if len(d.problems) > 0 {
		return "broken (" + strings.Join(d.problems, ", ") + ")"
	}
	return d.status
}

// planCheck validates the folder and prints one row per door. It prints the
// number of accepted answers and never the answers themselves.
func planCheck(p *plan, opts options, offline bool, out io.Writer) error {
	problems := append([]string(nil), p.problems...)
	live := map[int]door{}
	var chainErr error
	if !offline {
		var onChain []door
		if onChain, chainErr = opts.calendar(); chainErr == nil {
			for _, d := range onChain {
				live[d.day] = d
			}
		}
	}
	mine, keyErr := p.publicDoorKey()
	if keyErr != nil {
		problems = append(problems, "door_key: "+keyErr.Error())
	}

	w := tabwriter.NewWriter(out, 0, 0, 2, ' ', 0)
	fmt.Fprintln(w, "DAY\tTITLE\tSTATUS\tOPENS\tANSWERS\tON CHAIN\tNOTES")
	for _, day := range p.days() {
		d := p.doors[day]
		chain := "no"
		var notes []string
		switch c, open := live[day]; {
		case offline:
			chain = "not checked"
		case chainErr != nil:
			chain = "unknown"
		case open:
			chain = "yes"
			if d.title != "" && d.title != c.title {
				notes = append(notes, "title differs on chain")
			}
			if d.clue != "" && d.clue != clueText(c.clue) {
				notes = append(notes, "clue differs on chain")
			}
			if keyErr == nil && c.publicKey != mine {
				if _, err := p.reviewKey(c.publicKey); err != nil {
					notes = append(notes, "no plan key matches the pinned key")
				} else {
					notes = append(notes, "pinned key is an old_door_keys entry")
				}
			}
		}
		for _, problem := range d.problems {
			notes = append(notes, problem)
			problems = append(problems, fmt.Sprintf("day %d: %s", day, problem))
		}
		fmt.Fprintf(w, "%02d\t%s\t%s\t%s\t%d\t%s\t%s\n", day, d.title, d.status,
			d.publishAt.In(p.timezone).Format("2006-01-02 15:04 MST"), len(d.answers), chain, strings.Join(notes, ", "))
	}
	if err := w.Flush(); err != nil {
		return err
	}
	if chainErr != nil {
		problems = append(problems, "chain: "+strings.ReplaceAll(chainErr.Error(), "\n", "; "))
	}
	if len(problems) > 0 {
		return fmt.Errorf("%d problem(s): %s", len(problems), strings.Join(problems, "; "))
	}
	return nil
}
