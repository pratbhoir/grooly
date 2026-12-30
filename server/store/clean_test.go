package store

import "testing"

func TestCleanName(t *testing.T) {
	for _, c := range []struct {
		in    string
		no    int
		title bool
		want  string
		what  int
	}{
		{"Morning Rain - PagalWorld.com", 0, true, "Morning Rain", Website},
		{"Morning Rain (PagalWorld.com)", 0, true, "Morning Rain", Website},
		{"Morning Rain [www.songs.pk]", 0, true, "Morning Rain", Website},
		{"Morning Rain | Mr-Jatt.com", 0, true, "Morning Rain", Website},
		{"Morning Rain - DjPunjab.in", 0, true, "Morning Rain", Website},
		{"Morning Rain Mr-Jatt", 0, true, "Morning Rain", Website},
		{"Morning Rain www.example.com", 0, true, "Morning Rain", Website},
		{"Morning Rain (320 Kbps)", 0, true, "Morning Rain", Quality},
		{"Hill Station [320Kbps]", 0, false, "Hill Station", Quality},
		{"Morning Rain - 128kbps", 0, true, "Morning Rain", Quality},
		{"01 - Morning Rain", 0, true, "Morning Rain", TrackNo},
		{"3. Morning Rain", 3, true, "Morning Rain", TrackNo},
		{"07_Morning_Rain_(Official_Video)", 0, true, "Morning Rain", TrackNo | Remark},
		{"Morning Rain (Official Music Video)", 0, true, "Morning Rain", Remark},
		{"Downloaded from songsite.com", 0, false, "", Website},
		{"PagalWorld.com", 0, false, "", Website},
		{"www.pagalworld.com", 0, false, "", Website},
		{"Sam Lee, PagalWorld.com", 0, false, "Sam Lee", Website},
		{"The Example.com Story", 0, true, "The Story", Website | Unsure},

		// Real names are left alone.
		{"will.i.am", 0, false, "will.i.am", 0},
		{"M.I.A.", 0, false, "M.I.A.", 0},
		{"Mr. Big", 0, false, "Mr. Big", 0},
		{"7 Years", 7, true, "7 Years", 0},
		{"1999", 1, true, "1999", 0},
		{"3. Liga", 9, true, "3. Liga", 0},
		{"99.9 FM", 0, true, "99.9 FM", 0},
		{"Morning Rain (Remix)", 0, true, "Morning Rain (Remix)", 0},
		{`Morning Rain (From "Hill Station")`, 0, true, `Morning Rain (From "Hill Station")`, 0},
		{"Anna - Live", 0, true, "Anna - Live", 0},
		{"Sign.in", 0, true, "Sign.in", 0},
		{"Snake_Eyes", 0, true, "Snake_Eyes", 0},
		{"तुम ही हो", 0, true, "तुम ही हो", 0},
		{"HQ", 0, false, "HQ", 0},
		{"  Spaces  Kept ", 0, true, "  Spaces  Kept ", 0},
	} {
		if got, what := CleanName(c.in, c.no, c.title); got != c.want || what != c.what {
			t.Errorf("%q: got %q (%d), want %q (%d)", c.in, got, what, c.want, c.what)
		}
	}
}
