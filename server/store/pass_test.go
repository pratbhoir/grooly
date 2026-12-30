package store

import (
	"testing"

	"grooly/tone"
)

func TestUnlikelyMatches(t *testing.T) {
	for i, x := range []struct {
		ms   int64
		l    []Found
		want bool
	}{
		{200000, []Found{{Ms: 175000, Off: -25000}}, true},
		{200000, []Found{{Ms: 220000, Off: 20000}}, false},                           // just near enough
		{200000, []Found{{Ms: 175000, Off: -25000}, {Ms: 201000, Off: 1000}}, false}, // one of them fits
		{200000, []Found{{Ms: 175000, Off: -25000}, {}}, false},                      // one does not say how long it is
		{0, []Found{{Ms: 175000, Off: 175000}}, false},                               // the file does not
		{200000, nil, false},
	} {
		if got := unlikely(x.ms, x.l); got != x.want {
			t.Error(i, got)
		}
	}
}

// reviewed makes songs and puts a match in each state.
func reviewed(t *testing.T, names ...string) (*lib, map[string]int64) {
	l := newLib(t)
	for i, p := range names {
		tone.Write(t, l.p(p), byte(i+1), "Song "+p, "Sam Lee", "Album "+p)
	}
	l.scan()
	all, _, _, err := l.Problems(l.me, "year", "", 100, false)
	if err != nil || len(all) != len(names) {
		t.Fatal(len(all), err)
	}
	id := map[string]int64{}
	for _, x := range all {
		id[x.Title[len("Song "):]] = x.ID
	}
	return l, id
}

func (l *lib) stateOf(id int64) string {
	l.t.Helper()
	m, err := l.Lookup(id)
	if err != nil {
		l.t.Fatal(err)
	}
	return m.State
}

func TestPassingAndBringingBack(t *testing.T) {
	l, id := reviewed(t, "a.mp3", "b.mp3", "c.mp3", "d.mp3")
	a, b, c, d := id["a.mp3"], id["b.mp3"], id["c.mp3"], id["d.mp3"]
	found := []Found{{Title: "X", Ms: 1000}}
	for _, m := range []Match{{Song: a, State: Check, Found: found}, {Song: b, State: Sure, Found: found}, {Song: c, State: None}, {Song: d, State: Done, Found: found}} {
		if err := l.SaveMatch(m); err != nil {
			t.Fatal(err)
		}
	}
	// One already dealt with is not skipped, and is not said to be.
	got, err := l.Pass([]int64{a, b, c, d, 999}, false)
	if err != nil || len(got) != 3 || l.stateOf(a) != Skipped || l.stateOf(d) != Done {
		t.Fatal(got, err)
	}
	if h, _ := l.Health(); h.Skipped != 3 || h.Check+h.Sure+h.None != 0 {
		t.Fatalf("%+v", h)
	}
	if x, err := l.Reviews(Skipped, 100); err != nil || len(x) != 3 {
		t.Fatal(len(x), err)
	}
	// From skipped to never, it still knows where it came from.
	if got, err = l.Pass([]int64{b}, true); err != nil || len(got) != 1 || l.stateOf(b) != Never {
		t.Fatal(got, err)
	}
	if x, _ := l.Reviews(Skipped, 100); len(x) != 3 {
		t.Fatal("never is not listed", len(x))
	}
	// Looking up the whole library leaves both alone.
	if _, err := l.AskAll(); err != nil || l.stateOf(a) != Skipped || l.stateOf(b) != Never || l.stateOf(d) != Waiting {
		t.Fatal(err, l.stateOf(a), l.stateOf(b), l.stateOf(d))
	}
	if got, err = l.BringBack([]int64{a, b, c, d}); err != nil || len(got) != 3 {
		t.Fatal(got, err)
	}
	if l.stateOf(a) != Check || l.stateOf(b) != Sure || l.stateOf(c) != None || l.stateOf(d) != Waiting {
		t.Fatal(l.stateOf(a), l.stateOf(b), l.stateOf(c), l.stateOf(d))
	}
	if m, _ := l.Lookup(a); len(m.Found) != 1 {
		t.Fatal("what was found is gone")
	}
	// Songs passed over by an older Grooly do not say where they were.
	l.SetState([]int64{a, c}, Never, false)
	if _, err = l.BringBack([]int64{a, c}); err != nil || l.stateOf(a) != Check || l.stateOf(c) != None {
		t.Fatal(err, l.stateOf(a), l.stateOf(c))
	}
}

func TestNewsBringsTheNoticeBack(t *testing.T) {
	l, id := reviewed(t, "a.mp3", "b.mp3")
	l.SaveMatch(Match{Song: id["a.mp3"], State: Check, Found: []Found{{Title: "X"}}})
	l.w.Exec("update match set at=1000")
	news := func(at int64) bool {
		t.Helper()
		yes, err := l.NewsSince(at)
		if err != nil {
			t.Fatal(err)
		}
		return yes
	}
	if !news(999) || news(1000) {
		t.Fatal("wrong moment")
	}
	// Skipping and bringing back is nothing new.
	l.Pass([]int64{id["a.mp3"]}, false)
	l.BringBack([]int64{id["a.mp3"]})
	if news(1000) {
		t.Fatal("bringing back counted as new")
	}
	l.SaveMatch(Match{Song: id["b.mp3"], State: None})
	if news(1000) {
		t.Fatal("nothing found counted as new")
	}
	l.SaveMatch(Match{Song: id["b.mp3"], State: Sure, Found: []Found{{Title: "X"}}})
	if !news(1000) {
		t.Fatal("a new match was missed")
	}
}

func TestQuietFolders(t *testing.T) {
	l, id := reviewed(t, "one/a.mp3", "one/sub/b.mp3", "onetwo/c.mp3")
	waiting := func(want int) {
		t.Helper()
		if h, err := l.Health(); err != nil || h.Waiting != want {
			t.Fatal(h.Waiting, err)
		}
	}
	waiting(3)
	if err := l.SetQuiet(l.p("one"), true); err != nil {
		t.Fatal(err)
	}
	waiting(1) // "onetwo" is another folder
	if n, _, ok, err := l.Wanting(); err != nil || !ok || n != id["onetwo/c.mp3"] {
		t.Fatal(n, ok, err)
	}
	if n, err := l.AskAll(); err != nil || n != 1 {
		t.Fatal(n, err)
	}
	// Asked for by name, it is looked up all the same.
	l.SetState([]int64{id["one/a.mp3"]}, Waiting, false)
	waiting(2)
	if q, err := l.QuietFolders(); err != nil || len(q) != 1 || q[0] != l.p("one") {
		t.Fatal(q, err)
	}
	if err := l.SetQuiet(l.p("nowhere"), true); err == nil {
		t.Fatal("a folder that is not there")
	}
	if err := l.SetQuiet(l.p("one"), false); err != nil {
		t.Fatal(err)
	}
	waiting(3)
}

func TestIgnoringProblems(t *testing.T) {
	l, id := reviewed(t, "a.mp3", "b.mp3")
	a := id["a.mp3"]
	l.w.Exec("insert into art(album_id,source,body,at) select id,'none',x'',0 from album")
	see := func(kind string, ignored bool, want, gone int) []Problem {
		t.Helper()
		x, n, g, err := l.Problems(l.me, kind, "", 100, ignored)
		if err != nil || n != want || g != gone {
			t.Fatal(kind, ignored, n, g, err)
		}
		return x
	}
	x := see("", false, 2, 0)
	if len(x[0].Kinds) != 2 || x[0].Reasons[1] != "No cover" {
		t.Fatalf("%+v", x[0])
	}
	// One kind of problem is ignored, the other is still listed.
	done, err := l.Ignore([]int64{a}, "cover")
	if err != nil || len(done) != 1 {
		t.Fatal(done, err)
	}
	see("cover", false, 1, 1)
	for _, p := range see("", false, 2, 1) {
		if p.ID == a && (len(p.Kinds) != 1 || p.Kinds[0] != "year") {
			t.Fatalf("%+v", p)
		}
	}
	if h, _ := l.Health(); h.NoCover != 1 || h.NoYear != 2 {
		t.Fatalf("%+v", h)
	}
	// All that is left of it goes too; what was ignored before is not counted again.
	if done, err = l.Ignore([]int64{a}, ""); err != nil || len(done) != 1 || done[0].Kind != "year" {
		t.Fatal(done, err)
	}
	see("", false, 1, 1)
	if x = see("", true, 1, 1); len(x) != 1 || x[0].ID != a || len(x[0].Kinds) != 2 {
		t.Fatalf("%+v", x)
	}
	if err = l.Unignore(done); err != nil {
		t.Fatal(err)
	}
	see("", false, 2, 1)
}
