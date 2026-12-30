package api

import (
	"path/filepath"
	"strconv"
	"testing"
	"time"

	"grooly/store"
	"grooly/tone"
)

func TestPassingOverMatches(t *testing.T) {
	r := newRig(t)
	asked, down := []string{}, false
	fake := musicServices(&asked, &down)
	defer fake.Close()
	r.s.urls.lyrics, r.s.urls.albums, r.s.urls.apple, r.s.turn.gap = fake.URL, fake.URL, fake.URL, time.Millisecond
	tone.Write(t, filepath.Join(r.music, "a", "1.mp3"), 1, "Morning Rain", "Sam Lee", "")
	tone.Write(t, filepath.Join(r.music, "a", "2.mp3"), 2, "Night Train", "", "")
	tone.Write(t, filepath.Join(r.music, "b", "3.mp3"), 3, "zzqx", "", "")
	o := r.signin("Owner", "owner", "")
	u := r.signin("U", "member", o)
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	wait := func() {
		t.Helper()
		for i := 0; r.s.lookups.state().Running; i++ {
			if i > 1000 {
				t.Fatal("still looking")
			}
			time.Sleep(5 * time.Millisecond)
		}
	}
	r.get(o, "PUT", "/api/v1/server", m{"onlineDetails": true}, nil)
	wait()

	type home struct {
		Review                      int
		ReviewHidden, DetailsHidden bool
	}
	at := func() (h home) { t.Helper(); r.get(o, "GET", "/api/v1/server", nil, &h); return }
	if h := at(); h.Review != 2 || h.ReviewHidden {
		t.Fatalf("%+v", h)
	}
	// Hidden, brought back by Undo, and hidden again until there is something new.
	time.Sleep(3 * time.Millisecond)
	hide := func(on bool) { t.Helper(); r.get(o, "PUT", "/api/v1/found/notice", m{"hide": on}, nil) }
	hide(true)
	if h := at(); h.Review != 2 || !h.ReviewHidden {
		t.Fatalf("%+v", h)
	}
	hide(false)
	if at().ReviewHidden {
		t.Fatal("undo did not show it")
	}
	hide(true)
	// Nothing is running, so there is no running notice to hide.
	r.get(o, "PUT", "/api/v1/found/notice", m{"hide": true, "run": true}, nil)
	if at().DetailsHidden {
		t.Fatal("hid a search that is not running")
	}

	var p struct{ Songs []store.Passable }
	r.get(o, "GET", "/api/v1/found/passable", nil, &p)
	if len(p.Songs) != 3 || p.Songs[0].Folder != filepath.Join(r.music, "a") || p.Songs[2].State != "none" || p.Songs[0].Unlikely {
		t.Fatalf("%+v", p.Songs)
	}
	all := []string{}
	for _, x := range p.Songs {
		all = append(all, strconv.FormatInt(x.Song, 10))
	}
	var done struct{ IDs []string }
	r.get(o, "POST", "/api/v1/found/pass", m{"ids": all}, &done)
	if len(done.IDs) != 3 || at().Review != 0 {
		t.Fatal(done, at())
	}
	var s lookupState
	r.get(o, "GET", "/api/v1/found?state=skipped", nil, &s)
	if len(s.Songs) != 3 || s.Health.Skipped != 3 {
		t.Fatalf("%+v", s.Health)
	}
	r.get(o, "POST", "/api/v1/found/back", m{"ids": all}, &done)
	if h := at(); len(done.IDs) != 3 || h.Review != 2 || !h.ReviewHidden {
		t.Fatalf("back: %v %+v", done, h)
	}

	// Dealt with is not the same as skipped.
	r.get(o, "POST", "/api/v1/found/pass", m{"ids": all[2:], "done": true}, nil)
	r.get(o, "GET", "/api/v1/found?state=skipped", nil, &s)
	if len(s.Songs) != 0 {
		t.Fatal(s.Songs)
	}

	// New songs in a quiet folder are not looked up; elsewhere they are, and the notice returns.
	r.get(o, "PUT", "/api/v1/server", m{"fillSure": false}, nil)
	r.get(o, "PUT", "/api/v1/found/quiet", m{"folder": filepath.Join(r.music, "a"), "on": true}, nil)
	tone.Write(t, filepath.Join(r.music, "a", "4.mp3"), 4, "Cold River", "Jo Fern", "")
	r.get(o, "POST", "/api/v1/scan", nil, nil)
	r.settle()
	wait()
	if h := at(); h.Review != 2 || !h.ReviewHidden {
		t.Fatalf("quiet: %+v", h)
	}
	tone.Write(t, filepath.Join(r.music, "b", "5.mp3"), 5, "Paper Boats", "Mira Das", "")
	r.get(o, "POST", "/api/v1/scan", nil, nil)
	r.settle()
	for i := 0; at().Review != 3; i++ {
		if i > 500 {
			t.Fatalf("%+v", at())
		}
		time.Sleep(5 * time.Millisecond)
	}
	if at().ReviewHidden {
		t.Fatal("a new match did not bring the notice back")
	}
	r.get(o, "PUT", "/api/v1/found/quiet", m{"folder": filepath.Join(r.music, "a"), "on": false}, nil)
	for i := 0; at().Review != 4; i++ {
		if i > 500 {
			t.Fatalf("allowed again: %+v", at())
		}
		time.Sleep(5 * time.Millisecond)
	}

	// Problems that do not matter.
	var pr struct {
		Songs        []store.Problem
		All, Ignored int
	}
	var ig struct{ Ignored []store.Ignored }
	r.get(o, "GET", "/api/v1/problems?kind=year", nil, &pr)
	was := pr.All
	r.get(o, "POST", "/api/v1/problems/ignore", m{"ids": all[:2], "kind": "year"}, &ig)
	r.get(o, "GET", "/api/v1/problems?kind=year&ignored=1", nil, &pr)
	if len(ig.Ignored) != 2 || pr.All != was-2 || pr.Ignored != 2 || len(pr.Songs) != 2 {
		t.Fatalf("%+v %+v", ig, pr)
	}
	r.get(o, "POST", "/api/v1/problems/mind", m{"ignored": ig.Ignored}, nil)
	r.get(o, "GET", "/api/v1/problems?kind=year", nil, &pr)
	if pr.All != was || pr.Ignored != 0 {
		t.Fatalf("%+v", pr)
	}

	for _, x := range [][2]string{{"GET", "found/passable"}, {"POST", "found/pass"}, {"POST", "found/back"}, {"PUT", "found/quiet"}, {"PUT", "found/notice"}, {"POST", "problems/ignore"}, {"POST", "problems/mind"}} {
		if code := first3(r.do(u, x[0], "/api/v1/"+x[1], m{})); code != 403 {
			t.Fatal("member", x, code)
		}
	}
	for _, x := range []any{m{}, m{"ids": []string{"x"}}} {
		if code := first3(r.do(o, "POST", "/api/v1/found/pass", x)); code != 400 {
			t.Fatal("bad list", code)
		}
	}
	if code := first3(r.do(o, "PUT", "/api/v1/found/quiet", m{"folder": "/", "on": true})); code != 400 {
		t.Fatal("whole disk", code)
	}
}
