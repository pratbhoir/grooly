package store

import (
	"os"
	"testing"

	"grooly/tone"
)

func TestReadingAgainWithoutTheFileKeepsTheNames(t *testing.T) {
	l := newLib(t)
	l.person()
	tone.Write(t, l.p("Hills/track 7.mp3"), 1, "Morning Rain", "Sam Lee", "Hill Station", "Pop", "2001")
	tone.Write(t, l.p("Hills/track 8.mp3"), 2, "Evening Sun", "Sam Lee", "Hill Station", "Pop", "2001")
	l.scan()
	id, other := l.find("morning rain").ID, l.find("evening sun").ID
	if _, err := l.Edit([]int64{id}, map[string]string{"genre": "Folk"}); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(l.p("Hills/track 7.mp3"), l.p("away")); err != nil {
		t.Fatal(err)
	}
	before := l.song(id)
	if _, err := l.Reread([]int64{id}); err == nil {
		t.Fatal("said it was read")
	}
	if now := l.song(id); now != before {
		t.Fatalf("changed: %+v %+v", before, now)
	}
	if n, err := l.Reread([]int64{id, other}); n != 1 || err != nil || l.song(id) != before {
		t.Fatal("one that is there is read, the other stays", n, err)
	}
	// Nothing is made up for a song whose details are not kept yet either.
	if _, err := l.w.Exec("delete from song_file where song_id=?", id); err != nil {
		t.Fatal(err)
	}
	if err := l.fillRaw([]int64{id}); err != nil {
		t.Fatal(err)
	}
	if _, ok, _ := loadRaw(l.r, id); ok {
		t.Fatal("names were made up")
	}
	os.Rename(l.p("away"), l.p("Hills/track 7.mp3"))
	tone.Tag(t, l.p("Hills/track 7.mp3"), "Morning Rain (Live)", "Sam Lee", "Hill Station", "Pop", "2001")
	if n, err := l.Reread([]int64{id}); n != 1 || err != nil || l.song(id).Title != "Morning Rain (Live)" || l.song(id).Genre != "Folk" {
		t.Fatal(n, err, l.song(id))
	}
}

func TestUndoBringsBackTheYearOfAnAlbum(t *testing.T) {
	l := newLib(t)
	l.person()
	tone.Write(t, l.p("Hills/1.mp3"), 1, "Morning Rain", "Sam Lee", "Hill Station", "Pop", "2001")
	tone.Write(t, l.p("Hills/2.mp3"), 2, "Evening Sun", "Sam Lee", "Hill Station", "Pop", "2001")
	tone.Write(t, l.p("Bare/3.mp3"), 3, "No Year", "Ann Roy", "Bare", "Pop")
	l.scan()
	one, two, bare := l.find("morning rain").ID, l.find("evening sun").ID, l.find("no year").ID
	year := func(id int64, want int) {
		t.Helper()
		if y := l.song(id).Year; y != want {
			t.Fatal("year", y, "instead of", want)
		}
	}
	undo := func(c Change, err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
		if _, err = l.Undo(c.ID); err != nil {
			t.Fatal(err)
		}
	}
	a, err := l.Edit([]int64{one}, map[string]string{"year": "2003"})
	year(two, 2003)
	b, err2 := l.Edit([]int64{two}, map[string]string{"year": "2010"})
	year(one, 2010)
	undo(b, err2)
	year(one, 2003)
	undo(a, err)
	year(one, 2001)

	c, err := l.Edit([]int64{bare}, map[string]string{"year": "1999"})
	year(bare, 1999)
	undo(c, err)
	year(bare, 0)

	// Taking every correction off gives the file's year back as well.
	if _, err = l.Edit([]int64{one}, map[string]string{"year": "2003"}); err != nil {
		t.Fatal(err)
	}
	r, err := l.UseFile([]int64{one})
	year(one, 2001)
	undo(r, err)
	year(one, 2003)

	// A change that was made before years were kept is undone as far as the files tell.
	if _, err = l.w.Exec("update change set data=json_extract(data,'$.songs')"); err != nil {
		t.Fatal(err)
	}
	h, _ := l.Changes(1)
	undo(h[0], nil)
	year(one, 2001)
}

func TestSavingOneSong(t *testing.T) {
	l := newLib(t)
	l.person()
	tone.Write(t, l.p("Hills/1.mp3"), 1, "Mornin Rain", "Sam Lee; Ann Roy", "Hill Station", "Pop", "2001")
	tone.Write(t, l.p("Hills/2.mp3"), 2, "Evening Sun", "Sam Lee; Ann Roy", "Hill Station", "Pop", "2001")
	l.scan()
	id := l.find("mornin rain").ID
	x, err := l.Editing(l.me, id)
	if err != nil || x.AlbumSongs != 2 || x.Fields["artist"].Value != "Sam Lee; Ann Roy" || x.Fields["artist"].File != "Sam Lee; Ann Roy" || x.Last != nil {
		t.Fatalf("%+v %v", x, err)
	}
	was := l.song(id)
	c, err := l.SaveSong(id, Saving{Version: x.Version, Set: map[string]Value{"title": {"Morning Rain", false}, "year": {"2004", true}}, Cover: &Art{Source: "owner", Body: []byte("one"), At: 5}})
	if err != nil {
		t.Fatal(err)
	}
	y, _ := l.Editing(l.me, id)
	if y.Fields["title"].From != "you" || y.Fields["title"].Base != "Mornin Rain" || y.Fields["year"].From != "online" || y.Fields["year"].Value != "2004" || y.Last == nil || y.Last.ID != c.ID {
		t.Fatalf("%+v", y)
	}
	if b, _ := l.Pic(was.AlbumID); string(b) != "one" {
		t.Fatal("no cover")
	}
	if _, err := l.SaveSong(id, Saving{Version: x.Version, Set: map[string]Value{"title": {"Other", false}}}); err == nil {
		t.Fatal("an old window wrote over a newer change")
	}
	d, err := l.SaveSong(id, Saving{Version: y.Version, Back: []string{"title"}, Cover: &Art{Source: "owner", Body: []byte("two"), At: 5}})
	if err != nil || l.song(id).Title != "Mornin Rain" {
		t.Fatal(err, l.song(id).Title)
	}
	if _, err = l.Undo(d.ID); err != nil {
		t.Fatal(err)
	}
	if b, _ := l.Pic(was.AlbumID); string(b) != "one" || l.song(id).Title != "Morning Rain" {
		t.Fatal("not as before", string(b))
	}
	if _, err = l.Undo(c.ID); err != nil {
		t.Fatal(err)
	}
	if a, _ := l.Art(was.AlbumID); a.Source != "" || l.song(id) != was {
		t.Fatalf("%+v %+v %+v", a, was, l.song(id))
	}
	// Exactly what the file says, with one correction on top.
	if _, err = l.SaveSong(id, Saving{All: true, Set: map[string]Value{"genre": {"Folk", false}}}); err != nil || l.song(id).Genre != "Folk" || l.song(id).Title != "Mornin Rain" {
		t.Fatal(err)
	}
}

// A song that is told its album artist gets an album of its own, which then takes in the rest.
func TestUndoAfterAnAlbumWasMadeAnew(t *testing.T) {
	l := newLib(t)
	l.person()
	tone.Write(t, l.p("Bare/1.mp3"), 1, "First Light", "Ann Roy", "Bare", "Pop")
	tone.Write(t, l.p("Bare/2.mp3"), 2, "Last Light", "Ann Roy", "Bare", "Pop")
	l.scan()
	one, two := l.find("first light").ID, l.find("last light").ID
	x, err := l.Editing(1, one)
	if err != nil {
		t.Fatal(err)
	}
	c, err := l.SaveSong(one, Saving{Version: x.Version, Set: map[string]Value{"albumArtist": {"Ann Roy", true}, "year": {"2004", true}}, Cover: &Art{Source: "owner", Body: []byte("one"), At: 5}})
	if err != nil {
		t.Fatal(err)
	}
	a, b := l.song(one), l.song(two)
	if a.AlbumID != b.AlbumID || a.Year != 2004 || b.Year != 2004 {
		t.Fatalf("%+v %+v", a, b)
	}
	if art, err := l.Art(a.AlbumID); err != nil || art.Source != "owner" {
		t.Fatal(art, err)
	}
	if _, err := l.Undo(c.ID); err != nil {
		t.Fatal(err)
	}
	a, b = l.song(one), l.song(two)
	if a.AlbumID != b.AlbumID || a.Year != 0 || b.Year != 0 {
		t.Fatalf("%+v %+v", a, b)
	}
	if art, _ := l.Art(a.AlbumID); art.Source == "owner" {
		t.Fatal("the cover stayed")
	}
}

// Some files of an album name the album artist and others not. The album is shown as one,
// so its cover and year change for all, whichever of its songs is edited.
func TestSavingASongOfAMendedAlbum(t *testing.T) {
	l := newLib(t)
	l.person()
	tone.Write(t, l.p("Bare/1.mp3"), 1, "First Light", "Ann Roy", "Bare", "Pop", "2001")
	tone.Write(t, l.p("Bare/2.mp3"), 2, "Last Light", "Ann Roy", "Bare", "Pop", "2001")
	l.scan()
	one, two := l.find("first light").ID, l.find("last light").ID
	x, _ := l.Editing(l.me, two)
	if _, err := l.SaveSong(two, Saving{Version: x.Version, Set: map[string]Value{"albumArtist": {"Ann Roy", false}}, Cover: &Art{Source: "online", Body: []byte("old"), At: 5}}); err != nil {
		t.Fatal(err)
	}
	for _, id := range []int64{one, two} {
		was := l.song(id)
		x, err := l.Editing(l.me, id)
		if err != nil || l.song(one).AlbumID != l.song(two).AlbumID {
			t.Fatal("not one album", err)
		}
		c, err := l.SaveSong(id, Saving{Version: x.Version, Set: map[string]Value{"year": {"1999", false}, "genre": {"Folk", false}}, Cover: &Art{Source: "owner", Body: []byte("new"), At: 9}})
		if err != nil {
			t.Fatal(err)
		}
		for _, s := range []int64{one, two} {
			now := l.song(s)
			b, _ := l.Pic(now.AlbumID)
			if now.AlbumID != was.AlbumID || now.Year != 1999 || string(b) != "new" {
				t.Fatalf("song %d: year %d, cover %q", s, now.Year, b)
			}
		}
		if _, err := l.Undo(c.ID); err != nil {
			t.Fatal(err)
		}
		if b, _ := l.Pic(was.AlbumID); l.song(id) != was || string(b) != "old" {
			t.Fatalf("not as before: %+v %+v %q", was, l.song(id), b)
		}
	}
}
