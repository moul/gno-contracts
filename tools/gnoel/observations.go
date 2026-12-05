package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const editWindow = time.Hour

type observation struct {
	Snapshot string    `json:"snapshot"`
	Seen     time.Time `json:"seen"`
}

type observations struct {
	path    string
	records map[string]observation
	dirty   bool
}

func loadObservations(path string) (*observations, error) {
	state := &observations{path: path, records: make(map[string]observation)}
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return state, nil
	}
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(data, &state.records); err != nil {
		return nil, err
	}
	if state.records == nil {
		state.records = make(map[string]observation)
	}
	return state, nil
}

// observe records every pending seal and returns the length of the mature
// prefix that the realm's review cursor can accept. Measuring from the first
// observation gives players at least an hour even if polling was interrupted.
func (s *observations) observe(scope string, reviewed int, batch []publicAttempt, now time.Time) int {
	for key := range s.records {
		idText, match := strings.CutPrefix(key, scope)
		if id, err := strconv.Atoi(idText); match && err == nil && id <= reviewed {
			delete(s.records, key)
			s.dirty = true
		}
	}

	ready := 0
	for i, a := range batch {
		key := scope + strconv.Itoa(a.id)
		fingerprint := snapshot(batch[i : i+1])
		previous := s.records[key]
		if previous.Snapshot != fingerprint || previous.Seen.IsZero() {
			s.records[key] = observation{fingerprint, now}
			s.dirty = true
		} else if ready == i && !now.Before(previous.Seen.Add(editWindow)) {
			ready++
		}
	}
	return ready
}

// save is a no-op for a state without a path: a dry run planned against
// -now must not record fake observation times.
func (s *observations) save() error {
	if !s.dirty || s.path == "" {
		return nil
	}
	f, err := os.CreateTemp(filepath.Dir(s.path), ".gnoel-observations-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if err := errors.Join(json.NewEncoder(f).Encode(s.records), f.Close()); err != nil {
		return err
	}
	if err := os.Rename(f.Name(), s.path); err != nil {
		return err
	}
	s.dirty = false
	return nil
}
