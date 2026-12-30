package store

import (
	"os"
	"slices"
	"testing"

	"grooly/tone"
)

func (l *lib) song(id int64) Song {
	l.t.Helper()
	s, err := l.Song(l.me, id)
	if err != nil {
		l.t.Fatal(err)
	}
	return s
}

func (l *lib) person() {
	l.t.Helper()
	id, err := l.AddUser("Asha", "long enough pass", "owner", true)
	if err != nil {
		l.t.Fatal(err)
	}
	l.me = id
}

const junk = " - PagalWorld.com"

func TestNewLibraryIsTidiedAsItIsRead(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("Hills/01 - a.mp3"), 1, "Morning Rain"+junk, "Sam Lee (PagalWorld.com)", "Hill Station [320Kbps]")
	tone.Write(t, l.p("Hills/03.mp3"), 3, "Two Voices", "Sam Lee [www.songs.pk], Ann Roy (PagalWorld.com)", "Hill Station [320Kbps]")
	tone.Write(t, l.p("Sam Lee - Night.mp3"), 2, "Night", "www.pagalworld.com", "PagalWorld.com")
	l.scan()
	s := l.find("morning rain")
	if s.Title != "Morning Rain" || s.Artist != "Sam Lee" || s.Album != "Hill Station" {
		t.Fatalf("%+v", s)
	}
	if n := l.find("night"); n.Artist != "Sam Lee" || n.ArtistID != s.ArtistID || n.Album == "PagalWorld.com" {
		t.Fatalf("%+v", n)
	}
	if l.has("pagalworld") && l.find("pagalworld").Title != "" && l.find("morning rain").Artist != "Sam Lee" {
		t.Fatal("junk stayed")
	}
	if v := l.find("two voices"); v.Artist != "Sam Lee, Ann Roy" || v.ArtistID != s.ArtistID {
		t.Fatalf("%+v", v)
	}
	if a, _ := l.Artists(l.me, "songs", 20, 0); len(a) != 2 {
		t.Fatal("junk artists stayed", a)
	}
	if r := l.scan(); r.New+r.Changed != 0 {
		t.Fatal("a second scan found changes", r)
	}
}

func TestExistingLibraryIsAskedFirst(t *testing.T) {
	l := newLib(t)
	l.person()
	if err := l.Set("tidy", "ask"); err != nil {
		t.Fatal(err)
	}
	tone.Write(t, l.p("a/one.mp3"), 1, "Morning Rain"+junk, "Sam Lee", "Hill Station [320Kbps]")
	tone.Write(t, l.p("a/two.mp3"), 2, "Evening Sun"+junk, "Sam Lee", "Hill Station [320Kbps]")
	l.scan()
	one, two := l.find("morning rain"), l.find("evening sun")
	if one.Title != "Morning Rain"+junk {
		t.Fatal("changed without asking", one.Title)
	}
	if err := l.LikeAlbum(l.me, one.AlbumID, true, 1); err != nil {
		t.Fatal(err)
	}
	p, err := l.Preview()
	if err != nil || len(p) != 2 || !slices.Contains(p[0].Kinds, "website") {
		t.Fatal(p, err)
	}
	c, err := l.SetTidying(true, []int64{two.ID})
	if err != nil || c.Songs != 1 {
		t.Fatal(c, err)
	}
	a, b := l.song(one.ID), l.song(two.ID)
	if a.Title != "Morning Rain" || b.Title != "Evening Sun"+junk || l.Tidying() != "on" {
		t.Fatal("unticked song changed, or ticked one did not", a.Title, b.Title)
	}
	// The unticked song keeps its whole file, so the album splits from the tidied one.
	if a.Album != "Hill Station" || b.Album != "Hill Station [320Kbps]" {
		t.Fatal(a.Album, b.Album)
	}
	if p, _ := l.Preview(); len(p) != 0 {
		t.Fatal("still proposed", p)
	}
	if _, err := l.Undo(c.ID); err != nil {
		t.Fatal(err)
	}
	a, b = l.song(one.ID), l.song(two.ID)
	if a.Title != "Morning Rain"+junk || a.AlbumID != b.AlbumID || l.Tidying() != "ask" {
		t.Fatal("undo did not put it back", a, b)
	}
	if p, _ := l.Preview(); len(p) != 2 {
		t.Fatal("not offered again", p)
	}
	if _, err := l.Undo(c.ID); err == nil {
		t.Fatal("undone twice")
	}
	// A whole album tidied is the same album, so its like stays.
	if _, err := l.SetTidying(true, nil); err != nil {
		t.Fatal(err)
	}
	liked, _ := l.Albums(l.me, "liked", 10, 0)
	if len(liked) != 1 || liked[0].Name != "Hill Station" || liked[0].Songs != 2 {
		t.Fatal("the like was lost", liked)
	}
}

func TestEditsStayAndCanBeUndone(t *testing.T) {
	l := newLib(t)
	l.person()
	tone.Write(t, l.p("Mix/one.mp3"), 1, "Mornin Rain", "Sam Lee", "Hill Station", "Pop", "2001")
	tone.Write(t, l.p("Mix/two.mp3"), 2, "Evening Sun", "Sam Lee", "Hill Station", "Pop", "2001")
	l.scan()
	one, two := l.find("mornin"), l.find("evening sun")

	first, err := l.Edit([]int64{one.ID}, map[string]string{"title": "Morning Rain", "artist": "Sam Lee; Ann Roy", "year": "2003"})
	if err != nil || first.Songs != 1 || first.Label != "Morning Rain" {
		t.Fatal(first, err)
	}
	s := l.song(one.ID)
	if s.Title != "Morning Rain" || s.Artist != "Sam Lee, Ann Roy" || s.Year != 2003 {
		t.Fatalf("%+v", s)
	}
	d, err := l.Details(l.me, one.ID)
	if err != nil || d.Fields["title"].From != "you" || d.Fields["title"].File != "Mornin Rain" || d.Fields["album"].From != "file" || !d.Edited {
		t.Fatal(d.Fields, err)
	}

	// A rescan, a move and a change of tags leave the edit in place.
	tone.Tag(t, l.p("Mix/one.mp3"), "Mornin Rain", "Sam Lee", "Hill Station", "Rock", "2001")
	os.MkdirAll(l.p("Other"), 0o755)
	l.scan()
	if s = l.song(one.ID); s.Title != "Morning Rain" || s.Genre != "Rock" {
		t.Fatal("a rescan lost the edit", s)
	}
	os.Rename(l.p("Mix/one.mp3"), l.p("Other/one.mp3"))
	l.scan()
	if s = l.song(one.ID); s.Title != "Morning Rain" || s.Artist != "Sam Lee, Ann Roy" {
		t.Fatal("moving lost the edit", s)
	}

	// Many songs at once, and a later change wins over undoing an earlier one.
	many, err := l.Edit([]int64{one.ID, two.ID}, map[string]string{"album": "Hill Songs", "albumArtist": "Ann Roy"})
	if err != nil || many.Songs != 2 || many.Label != "Hill Songs" {
		t.Fatal(many, err)
	}
	a, b := l.song(one.ID), l.song(two.ID)
	if a.Album != "Hill Songs" || a.AlbumID != b.AlbumID {
		t.Fatal("not one album", a.Album, b.Album, a.AlbumID, b.AlbumID)
	}
	if _, err := l.Edit([]int64{one.ID}, map[string]string{"title": "Morning Rain (Live)"}); err != nil {
		t.Fatal(err)
	}
	if _, err := l.Undo(first.ID); err != nil {
		t.Fatal(err)
	}
	if a = l.song(one.ID); a.Title != "Morning Rain (Live)" || a.Artist != "Sam Lee" || a.Album != "Hill Songs" {
		t.Fatal("undo went too far or not far enough", a.Title, a.Artist, a.Album)
	}

	if _, err := l.UseFile([]int64{one.ID}); err != nil {
		t.Fatal(err)
	}
	if a = l.song(one.ID); a.Title != "Mornin Rain" || a.Album != "Hill Station" {
		t.Fatal("not the file's details", a.Title, a.Album)
	}
	if h, _ := l.Changes(10); len(h) != 3 {
		t.Fatal(h)
	}
	for _, bad := range []map[string]string{{"title": " "}, {"year": "soon"}, {"path": "x"}, {}} {
		if _, err := l.Edit([]int64{one.ID}, bad); err == nil {
			t.Fatal("allowed", bad)
		}
	}
	if _, err := l.Edit([]int64{one.ID, two.ID}, map[string]string{"title": "Same"}); err == nil {
		t.Fatal("one title for many songs")
	}
}

func TestDetailsOfSongsFromBeforeTheyWereKept(t *testing.T) {
	l := newLib(t)
	l.person()
	tone.Write(t, l.p("Sam Lee/03 - Lonely.mp3"), 1, "", "", "")
	l.scan()
	id := l.find("lonely").ID
	if _, err := l.w.Exec("delete from song_file"); err != nil {
		t.Fatal(err)
	}
	d, err := l.Details(l.me, id)
	if err != nil || d.Fields["title"].From != "name" || d.Fields["artist"].Value != "Sam Lee" || d.Format != "mp3" {
		t.Fatal(d, err)
	}
}
