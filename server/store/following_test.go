package store

import (
	"path/filepath"
	"testing"
	"time"
)

func happened(t *testing.T, s *Store, q Request) (l []string) {
	t.Helper()
	e, err := s.Events(q)
	no(t, err)
	for _, x := range e {
		l = append(l, x.Kind)
	}
	return
}

func follow(t *testing.T) func(bool, error) {
	t.Helper()
	return func(_ bool, err error) { t.Helper(); no(t, err) }
}

func TestLifeOfARequest(t *testing.T) {
	s, err := Open(filepath.Join(t.TempDir(), "x.db"))
	no(t, err)
	defer s.Close()
	oid, err := s.AddUser("Owner", "password1", "owner", true)
	no(t, err)
	mid, err := s.AddUser("Mira", "password1", "member", false)
	no(t, err)
	owner, mira := User{ID: oid, Role: "owner"}, User{ID: mid, Role: "member"}
	no(t, s.Set("download", "1"))
	want := []Want{{Title: "One", Artist: "Ana"}, {Title: "Two", Artist: "Ana"}, {Title: "Three", Artist: "Ana, Ben"}}
	link := "https://open.spotify.com/playlist/1111111111111111111111"
	q, err := s.AskFor(mira, "Road", "Spotify playlist", link, want, true, Asking{Note: " please ", Left: []Want{{Title: "Not This", Artist: "Ana"}}, Follow: true})
	no(t, err)
	if q.State != "asked" || q.Note != "please" || q.Follow != "ask" || q.Waiting != 3 || q.Coming != 0 {
		t.Fatalf("%+v", q)
	}
	get := func() Request { t.Helper(); x, err := s.OneRequest(0, q.ID); no(t, err); return x }
	pieces := func() []Piece { t.Helper(); l, err := s.Pieces(mid, q.ID); no(t, err); return l }

	// Turned down, asked again with fewer songs, and approved without one of them.
	no(t, s.Decline(q.ID, oid, "Too many songs"))
	if n, _ := s.News(mid); len(n) != 1 || n[0].Kind != "declined" || n[0].Reason != "Too many songs" {
		t.Fatal(n)
	}
	if n, _ := s.News(mid); len(n) != 0 {
		t.Fatal("told twice", n)
	}
	if s.AskAgain(oid, q.ID, nil) == nil {
		t.Fatal("somebody else asked again")
	}
	no(t, s.AskAgain(mid, q.ID, []int64{pieces()[1].ID}))
	if x := get(); x.State != "asked" || x.Total != 2 {
		t.Fatalf("%+v", x)
	}
	if _, items, _ := s.Playlist(mid, q.Playlist); len(items) != 2 {
		t.Fatal(items)
	}
	no(t, s.Approve(q.ID, oid, []int64{pieces()[1].ID}))
	if x := get(); x.State != "approved" || x.Left != 1 || x.Waiting != 1 || x.Coming != 1 {
		t.Fatalf("%+v", x)
	}
	if n, _ := s.News(mid); len(n) != 1 || n[0].Kind != "approved" {
		t.Fatal(n)
	}
	if s.Approve(q.ID, oid, nil) == nil || s.Archive(mid, q.ID, mid, true) == nil {
		t.Fatal("approved twice, or archived while songs are coming")
	}

	// Paused: nothing is fetched.
	no(t, s.QueueDownloads(true))
	no(t, s.Hold(q.ID, oid, true))
	if _, ok, _, _ := s.NextDownload(time.Now()); ok || get().Coming != 0 {
		t.Fatal("it goes on")
	}
	no(t, s.Hold(q.ID, oid, false))
	d, ok, _, err := s.NextDownload(time.Now())
	if err != nil || !ok || d.Title != "One" || d.No != 1 || d.For != "Road" {
		t.Fatal(d, ok, err)
	}
	// Left out while it is being fetched: it stays out, whatever the download says afterwards.
	if ok, _ := s.Getting(d.ID); !ok {
		t.Fatal("not begun")
	}
	no(t, s.Leave(d.ID))
	no(t, s.DownloadAgain(d.ID, 0, time.Now()))
	no(t, s.DownloadFailed(d.ID, "x"))
	if p := pieces(); p[0].State != "left" || get().State != "ready" {
		t.Fatalf("%+v", p)
	}
	no(t, s.Tend(time.Now()))
	if n, _ := s.News(mid); len(n) != 0 {
		t.Fatal("nothing came, so nothing is ready", n)
	}

	// The playlist grows. What was asked for, taken out or left out does not come back.
	list := append([]Want{{Title: "Not This", Artist: "Ana"}, {Title: "One (Official Video)", Artist: "Ana"}, {Title: "Four", Artist: "Cem"}}, want...)
	g, err := s.Grow(q.ID, list, 50)
	if err != nil || g != (Grown{Asked: 1}) {
		t.Fatal(g, err)
	}
	if g, _ = s.Grow(q.ID, list, 50); g.All() != 0 {
		t.Fatal("found twice", g)
	}
	if x := get(); x.New != 1 || x.State != "approved" {
		t.Fatalf("%+v", x)
	}
	if _, ok, _, _ := s.NextDownload(time.Now()); ok {
		t.Fatal("fetched without being approved")
	}
	no(t, s.Decline(q.ID, oid, ""))
	no(t, s.Tend(time.Now()))
	if n, _ := s.News(mid); len(n) != 0 || get().State != "ready" {
		t.Fatal(n)
	}
	list = append(list, Want{Title: "Five", Artist: "Cem"}, Want{Title: "Six", Artist: "Cem"})
	g, err = s.Grow(q.ID, list, 50)
	if err != nil || g.Asked != 2 {
		t.Fatal(g, err)
	}
	p := pieces()
	no(t, s.Approve(q.ID, oid, []int64{p[len(p)-1].ID}))
	if x := get(); x.Waiting != 1 || x.New != 0 || x.Left != 4 {
		t.Fatalf("%+v", x)
	}
	if _, items, _ := s.Playlist(mid, q.Playlist); len(items) != 3 || items[2].Title != "Five" {
		t.Fatal(items)
	}

	// By itself, up to so many a week. The rest waits for the owner.
	follow(t)(s.Follow(0, q.ID, oid, "auto"))
	list = append(list, Want{Title: "Seven", Artist: "Cem"}, Want{Title: "Eight", Artist: "Cem"})
	if g, err = s.Grow(q.ID, list, 2); err != nil || g != (Grown{Coming: 1, Asked: 1}) {
		t.Fatal(g, err)
	}
	no(t, s.StopRest(q.ID, oid))
	if x := get(); x.State != "ready" || x.Waiting+x.New != 0 {
		t.Fatalf("%+v", x)
	}

	// Finished requests go to the archive after a week, but not while Grooly keeps up with the playlist.
	no(t, s.Tend(time.Now()))
	later := time.Now().Add(8 * 24 * time.Hour)
	no(t, s.Tend(later))
	if get().Archived != 0 {
		t.Fatal("archived too early")
	}
	follow(t)(s.Follow(mid, q.ID, mid, ""))
	if _, err := s.Following(q.ID); err == nil {
		t.Fatal("still following")
	}
	no(t, s.Tend(later))
	if get().Archived == 0 {
		t.Fatal("not archived")
	}
	no(t, s.Archive(mid, q.ID, mid, false))
	no(t, s.Tend(later.Add(time.Hour)))
	if get().Archived != 0 {
		t.Fatal("archived again right after it was brought back")
	}
	l := happened(t, s, get())
	if l[0] != "asked" || l[1] != "declined" || l[2] != "again" || l[3] != "approved" || l[len(l)-1] != "restored" {
		t.Fatal(l)
	}

	// Before all this was kept, a finished request was simply there. Nobody is told about it again.
	old, err := s.Ask(owner, "Old", "List", "", []Want{{Title: "Nine", Artist: "Cem"}}, false)
	no(t, err)
	no(t, s.Leave(mustPiece(t, s, old.ID)))
	for _, x := range []string{"delete from request_more", "delete from request_event"} {
		_, err = s.w.Exec(x)
		no(t, err)
	}
	no(t, s.upgrade())
	no(t, s.Tend(time.Now()))
	if n, _ := s.News(oid); len(n) != 0 {
		t.Fatal(n)
	}
	if l := happened(t, s, old); len(l) != 1 || l[0] != "asked" {
		t.Fatal(l)
	}
}

func mustPiece(t *testing.T, s *Store, id int64) int64 {
	t.Helper()
	l, err := s.Pieces(1, id)
	no(t, err)
	return l[0].ID
}

// A playlist is tracked only when the person wants it and the owner agrees, and the owner's no stays a no.
func TestWhoMayTrack(t *testing.T) {
	s, err := Open(filepath.Join(t.TempDir(), "x.db"))
	no(t, err)
	defer s.Close()
	oid, err := s.AddUser("Owner", "password1", "owner", true)
	no(t, err)
	mid, err := s.AddUser("Mira", "password1", "member", false)
	no(t, err)
	mira := User{ID: mid, Role: "member"}
	want := []Want{{Title: "One", Artist: "Ana"}}
	ask := func(u User, track bool) Request {
		t.Helper()
		q, err := s.AskFor(u, "Road", "Spotify playlist", "https://open.spotify.com/playlist/1111111111111111111111", want, false, Asking{Follow: track})
		no(t, err)
		return q
	}
	get := func(q Request) Request { t.Helper(); x, err := s.OneRequest(0, q.ID); no(t, err); return x }
	is := func(q Request, follow string, wanted, stopped bool) {
		t.Helper()
		if x := get(q); x.Follow != follow || x.Wanted != wanted || x.Stopped != stopped {
			t.Fatalf("%q wanted %v stopped %v", x.Follow, x.Wanted, x.Stopped)
		}
	}
	tracked := func(q Request) bool { _, err := s.Following(q.ID); return err == nil }

	// Not wanted: the owner's answer about songs does not start it.
	a := ask(mira, false)
	is(a, "", false, false)
	no(t, s.Approve(a.ID, oid, nil, "auto"))
	is(a, "", false, false)

	// Wanted, and nothing happens before the owner says how.
	b := ask(mira, true)
	is(b, "ask", true, false)
	if tracked(b) {
		t.Fatal("tracked before it was approved")
	}
	no(t, s.Approve(b.ID, oid, nil, "auto"))
	is(b, "auto", false, false)
	if !tracked(b) {
		t.Fatal("not tracked")
	}
	// The person may not make it less automatic by switching it on once more, but may switch it off and on.
	follow(t)(s.Follow(mid, b.ID, mid, "ask"))
	is(b, "auto", false, false)
	follow(t)(s.Follow(mid, b.ID, mid, ""))
	is(b, "", false, false)
	follow(t)(s.Follow(mid, b.ID, mid, "ask"))
	is(b, "ask", false, false)

	// Songs without tracking. Then the person can only ask, and take that back.
	c := ask(mira, true)
	no(t, s.Approve(c.ID, oid, nil, ""))
	is(c, "", false, true)
	s.News(mid)
	if asked, err := s.Follow(mid, c.ID, mid, "ask"); err != nil || !asked {
		t.Fatal(asked, err)
	}
	is(c, "", true, true)
	if tracked(c) {
		t.Fatal("tracked against the owner's will")
	}
	follow(t)(s.Follow(mid, c.ID, mid, ""))
	is(c, "", false, true)
	follow(t)(s.Follow(mid, c.ID, mid, "ask"))
	follow(t)(s.Follow(0, c.ID, oid, ""))
	is(c, "", false, true)
	if n, _ := s.News(mid); len(n) != 1 || n[0].Kind != "untracked" {
		t.Fatal(n)
	}
	follow(t)(s.Follow(mid, c.ID, mid, "ask"))
	follow(t)(s.Follow(0, c.ID, oid, "ask", Want{Title: "Two", Artist: "Ana"}))
	is(c, "ask", false, false)
	if n, _ := s.News(mid); len(n) != 1 || n[0].Kind != "tracked" {
		t.Fatal(n)
	}
	// What came before is not asked about, and the rest is.
	list := append(want, Want{Title: "Two", Artist: "Ana"}, Want{Title: "Three", Artist: "Ana"})
	if fresh, _, err := s.Added(c.ID, list); err != nil || len(fresh) != 1 || fresh[0].Title != "Three" {
		t.Fatal(fresh, err)
	}
	if g, err := s.Grow(c.ID, list, 50); err != nil || g != (Grown{Asked: 1}) {
		t.Fatal(g, err)
	}
	follow(t)(s.Follow(0, c.ID, oid, ""))
	is(c, "", false, true)
	if l := happened(t, s, get(c)); l[len(l)-1] != "unfollow" {
		t.Fatal(l)
	}

	// The owner's own request has nobody to ask.
	d := ask(User{ID: oid, Role: "owner"}, true)
	is(d, "auto", false, false)
	follow(t)(s.Follow(0, d.ID, oid, ""))
	is(d, "", false, false)
	is(ask(User{ID: oid, Role: "owner"}, false), "", false, false)

	// A question that waits for the owner is not put away.
	no(t, s.StopRest(b.ID, oid))
	follow(t)(s.Follow(0, b.ID, oid, ""))
	follow(t)(s.Follow(mid, b.ID, mid, "ask"))
	later := time.Now().Add(8 * 24 * time.Hour)
	no(t, s.Tend(time.Now()))
	no(t, s.Tend(later))
	if x := get(b); x.Archived != 0 || !x.Wanted {
		t.Fatalf("%+v", x)
	}
}
