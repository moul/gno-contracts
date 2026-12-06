package main

import (
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
)

// seasonOneChain is a v1 with two doors: door 1 has 11 reviewed seals and a
// pending one, door 2 has 2 reviewed seals.
func seasonOneChain() *fakeChain {
	v1 := &fakeChain{attempts: map[int][]publicAttempt{}}
	for day, n := range map[int]int{1: 12, 2: 2} {
		reviewed := n
		if day == 1 {
			reviewed = 11
		}
		v1.doors = append(v1.doors, door{day: day, submitted: n, reviewed: reviewed, reviewFrom: 1796252400,
			publicKey: strings.Repeat("a", 588), title: "Door " + strconv.Itoa(day), clue: "Clue"})
		for id := 1; id <= n; id++ {
			status := 3
			if id > reviewed {
				status = 1
			}
			v1.attempts[day] = append(v1.attempts[day], publicAttempt{id: id, player: "g1manfred47kzduec920z88wfr64ylksmdcedlf5",
				commitment: strings.Repeat("c", 64), sealedSalt: strings.Repeat("b", 512), status: status})
		}
	}
	return v1
}

func TestMigrate(t *testing.T) {
	for _, tt := range []struct {
		name      string
		v3        []door
		migration string
		finish    bool
		want      []string // "Func day/rows", rows being the first attempt ID and the count
		wantErr   string
	}{
		{
			name:      "fresh v3 gets every door and reviewed seal, in pages of 8",
			migration: "",
			finish:    true,
			want: []string{
				"MigrateDoor 1", "MigrateSeals 1 from 1 x8", "MigrateSeals 1 from 9 x3",
				"MigrateDoor 2", "MigrateSeals 2 from 1 x2", "FinishMigration",
			},
		},
		{
			name:      "a cut-short run resumes where v3 stands",
			v3:        []door{{day: 1, submitted: 8, reviewed: 8, publicKey: "k", title: "Door 1", clue: "Clue"}},
			migration: "1\t3\n",
			want:      []string{"MigrateSeals 1 from 9 x3", "MigrateDoor 2", "MigrateSeals 2 from 1 x2"},
		},
		{
			name: "a carried-over door is left alone",
			v3: []door{
				{day: 1, submitted: 11, reviewed: 11, publicKey: "k", title: "Door 1", clue: "Clue"},
				{day: 2, submitted: 2, reviewed: 2, publicKey: "k", title: "Door 2", clue: "Clue"},
			},
			migration: "",
			finish:    true,
			want:      []string{"FinishMigration"},
		},
		{
			name:      "a closed migration sends nothing",
			migration: "closed\n",
			wantErr:   "closed",
		},
	} {
		t.Run(tt.name, func(t *testing.T) {
			calls := fakeGnokey(t)
			chain := &fakeChain{doors: tt.v3, migration: tt.migration, v1: seasonOneChain()}
			srv := httptest.NewServer(chain)
			defer srv.Close()
			opts := options{chain: "onyx-1", remote: srv.URL, realm: defaultRealm, run: true, key: "agent"}
			err := migrate(opts, seasonOneRealm, "", 8, tt.finish)
			if tt.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
					t.Fatalf("err = %v, want %q", err, tt.wantErr)
				}
				if len(*calls) > 0 {
					t.Fatalf("calls = %+v, want none", *calls)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			var got []string
			for _, c := range *calls {
				switch c.fn {
				case "MigrateDoor":
					if !strings.HasPrefix(c.args[0], c.args[0][:1]+"\t") || strings.Count(c.args[0], "\t") != 7 || c.args[1] != "" {
						t.Errorf("MigrateDoor args = %q", c.args)
					}
					got = append(got, "MigrateDoor "+c.args[0][:1])
				case "MigrateSeals":
					rows := strings.Split(strings.TrimSuffix(c.args[1], "\n"), "\n")
					for _, r := range rows {
						if !strings.HasSuffix(r, "\t3\t") {
							t.Errorf("a pending or malformed row was sent: %q", r)
						}
					}
					first, _, _ := strings.Cut(rows[0], "\t")
					got = append(got, "MigrateSeals "+c.args[0]+" from "+first+" x"+strconv.Itoa(len(rows)))
				default:
					got = append(got, c.fn)
				}
			}
			if strings.Join(got, ",") != strings.Join(tt.want, ",") {
				t.Fatalf("calls = %q\nwant    %q", got, tt.want)
			}
		})
	}
}

func TestWithGas(t *testing.T) {
	o := options{gas: "30000000", fee: "90000ugnot"}.withGas(migrateBaseGas + 8*migrateSealGas)
	if o.gas != "190000000" || o.fee != "570000ugnot" {
		t.Fatalf("withGas = %s, %s", o.gas, o.fee)
	}
}
