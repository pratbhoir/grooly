package store

import (
	"path/filepath"
	"testing"
	"time"
)

// Deleting hides a request and stops what it started. Undo brings it back as it was.
func TestDeletingRequests(t *testing.T) {
	s, err := Open(filepath.Join(t.TempDir(), "x.db"))
	no(t, err)
	defer s.Close()
	oid, err := s.AddUser("Owner", "password1", "owner", true)
	no(t, err)
	mid, err := s.AddUser("Mira", "password1", "member", false)
	no(t, err)
	kid, err := s.AddUser("Ben", "password1", "member", false)
	no(t, err)
	mira := User{ID: mid, Role: "member"}
	no(t, s.Set("download", "1"))
	link := "https://open.spotify.com/playlist/1111111111111111111111"
	ask := func(name string) Request {
		t.Helper()
		q, err := s.AskFor(mira, name, "Spotify playlist", link, []Want{{Title: name + " One", Artist: "Ana"}, {Title: name + " Two", Artist: "Ana"}}, true, Asking{Follow: true})
		no(t, err)
		return q
	}
	here := func(id int64) bool { t.Helper(); _, err := s.OneRequest(0, id); return err == nil }
	count := func(q string, args ...any) (n int) { t.Helper(); no(t, s.r.QueryRow(q, args...).Scan(&n)); return }

	// Waiting: the person may take it back, somebody else may not.
	a := ask("A")
	if s.DeleteRequests(kid, kid, []int64{a.ID}) == nil || !here(a.ID) {
		t.Fatal("somebody else deleted it")
	}
	no(t, s.DeleteRequests(mid, mid, []int64{a.ID}))
	if here(a.ID) || s.DeleteRequests(mid, mid, []int64{a.ID}) == nil || s.Approve(a.ID, oid, nil) == nil {
		t.Fatal("still there")
	}
	if s.UndoDelete(kid, []int64{a.ID}) == nil {
		t.Fatal("somebody else brought it back")
	}
	no(t, s.UndoDelete(mid, []int64{a.ID}))
	if x, err := s.OneRequest(mid, a.ID); err != nil || x.State != "asked" {
		t.Fatal(x, err)
	}

	if n, err := s.WaitingRequests(); err != nil || n != 1 {
		t.Fatal(n, err)
	}

	// Approved: only the owner may stop it. A song that is being fetched goes back in the queue, for Undo.
	no(t, s.Approve(a.ID, oid, nil, "auto"))
	if s.DeleteRequests(mid, mid, []int64{a.ID}) == nil {
		t.Fatal("deleted while songs are coming")
	}
	d, ok, _, err := s.NextDownload(time.Now())
	if err != nil || !ok {
		t.Fatal(ok, err)
	}
	if ok, _ := s.Getting(d.ID); !ok {
		t.Fatal("not begun")
	}
	no(t, s.DeleteRequests(0, oid, []int64{a.ID}))
	if _, ok, _, _ := s.NextDownload(time.Now()); ok {
		t.Fatal("it goes on")
	}
	if ok, _ := s.Getting(d.ID); ok {
		t.Fatal("begun after it was deleted")
	}
	if _, err := s.Following(a.ID); err == nil {
		t.Fatal("still tracked")
	}
	if n, _ := s.News(mid); len(n) != 0 {
		t.Fatal(n)
	}
	if _, _, err := s.Playlist(mid, a.Playlist); err != nil {
		t.Fatal("the playlist is gone", err)
	}
	if s.UndoDelete(mid, []int64{a.ID}) == nil {
		t.Fatal("a member took back what the owner did")
	}
	no(t, s.UndoDelete(0, []int64{a.ID}))
	if x, err := s.OneRequest(0, a.ID); err != nil || x.State != "approved" || x.Waiting != 2 || x.Follow != "auto" {
		t.Fatalf("%+v %v", x, err)
	}
	if _, ok, _, _ := s.NextDownload(time.Now()); !ok {
		t.Fatal("it does not go on after Undo")
	}

	// All or none.
	b := ask("B")
	if s.DeleteRequests(mid, mid, []int64{b.ID, a.ID}) == nil || !here(b.ID) {
		t.Fatal("only some were deleted")
	}
	no(t, s.Decline(b.ID, oid, ""))
	no(t, s.StopRest(a.ID, oid))
	no(t, s.DeleteRequests(mid, mid, []int64{a.ID, b.ID, 12345}))
	if l, _ := s.Requests("q.state<>'cancelled'"); len(l) != 0 {
		t.Fatal(l)
	}
	no(t, s.UndoDelete(mid, []int64{a.ID, b.ID}))

	// Removed for good after a week, but not when Grooly has to know a file of it.
	c := ask("C")
	no(t, s.Downloaded(mustPiece(t, s, c.ID), "", "/music/c.mp3"))
	no(t, s.DeleteRequests(0, oid, []int64{b.ID, c.ID}))
	no(t, s.Tend(time.Now().Add(6*24*time.Hour)))
	if count("select count(*) from request") != 3 {
		t.Fatal("removed too early")
	}
	no(t, s.Tend(time.Now().Add(8*24*time.Hour)))
	if count("select count(*) from request where id=?", b.ID) != 0 || count("select count(*) from request_song where request_id=?", b.ID) != 0 || count("select count(*) from request where id=?", c.ID) != 1 {
		t.Fatal("the wrong ones were removed")
	}
	if s.UndoDelete(0, []int64{b.ID}) == nil {
		t.Fatal("brought back from nothing")
	}
	if l, _ := s.PlacedFiles(); len(l) != 1 {
		t.Fatal("a file was forgotten", l)
	}
}
