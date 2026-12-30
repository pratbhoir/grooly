package store

import (
	"os"
	"testing"

	"grooly/tone"
)

func (l *lib) songsOf(id int64) int {
	l.t.Helper()
	_, s, err := l.Album(l.me, id)
	if err != nil {
		return 0
	}
	return len(s)
}

func TestJoiningAlbums(t *testing.T) {
	l := newLib(t)
	if _, err := l.w.Exec("insert into user(id,name,pass,role,created) values(1,'Me','','owner',0)"); err != nil {
		t.Fatal(err)
	}
	tone.Write(t, l.p("a/1.mp3"), 1, "Alpha", "Bryan Adams", "18 Til I Die", "", "1996", "Bryan Adams")
	tone.Write(t, l.p("a/2.mp3"), 2, "Bravo", "Bryan Adams", "18 Til I Die", "", "1996", "Bryan Adams")
	tone.Write(t, l.p("b/3.mp3"), 3, "Charlie", "Bryan Adams", "18 till I die", "", "", "Bryan Adams")
	tone.Write(t, l.p("c/4.mp3"), 4, "Delta", "Bryan Adams", "[Site.com] 18 Til I Die (Deluxe)", "", "", "Adams")
	tone.Write(t, l.p("d/5.mp3"), 5, "Echo", "Bryan Adams", "Hits Vol 1", "", "", "Bryan Adams")
	tone.Write(t, l.p("d/6.mp3"), 6, "Foxtrot", "Bryan Adams", "Hits Vol 2", "", "", "Bryan Adams")
	tone.Write(t, l.p("e/7.mp3"), 7, "Golf", "Someone", "18 Til I Die", "", "", "Someone")
	l.scan()
	id := func(q string) int64 { return l.find(q).AlbumID }
	a, c, d := id("alpha"), id("charlie"), id("delta")
	g, err := l.SplitAlbums(l.me)
	if err != nil || len(g) != 1 || len(g[0]) != 3 || g[0][0].ID != a {
		t.Fatal(g, err)
	}
	if err := l.LikeAlbum(l.me, c, true, 1); err != nil {
		t.Fatal(err)
	}
	charlie := l.find("charlie").ID
	if err := l.JoinAlbums(c, []int64{d}); err != nil { // one after the other
		t.Fatal(err)
	}
	if err := l.JoinAlbums(a, []int64{c, a, c}); err != nil {
		t.Fatal(err)
	}
	if l.songsOf(a) != 4 || l.songsOf(c) != 4 || l.songsOf(d) != 4 { // old links lead to the joined album
		t.Fatal(l.songsOf(a), l.songsOf(c), l.songsOf(d))
	}
	if al, _, _ := l.Album(l.me, c); al.ID != a || !al.Liked || al.Name != "18 Til I Die" {
		t.Fatal(al)
	}
	if err := l.JoinAlbums(a, []int64{d}); err == nil {
		t.Fatal("joined twice")
	}
	if err := l.JoinAlbums(a, []int64{a}); err == nil {
		t.Fatal("joined with itself")
	}
	if g, _ := l.SplitAlbums(l.me); len(g) != 0 {
		t.Fatal(g)
	}

	// The same recording in both is listed once.
	tone.Write(t, l.p("b/9.mp3"), 9, "ALPHA", "Bryan Adams", "18 till I die", "", "", "Bryan Adams")
	l.scan()
	if al, s, _ := l.Album(l.me, a); len(s) != 4 || al.Songs != 4 {
		t.Fatal(al, s)
	}
	os.Remove(l.p("b/9.mp3"))
	l.scan()

	// Edited tags, moved files and new songs of the old album all stay in the joined one.
	tone.Tag(t, l.p("b/3.mp3"), "Charlie", "Bryan Adams", "18 till I die", "Rock", "1996", "Bryan Adams")
	tone.Write(t, l.p("b/8.mp3"), 8, "Hotel", "Bryan Adams", "18 till I die", "", "", "Bryan Adams")
	l.scan()
	if x := l.find("charlie"); x.ID != charlie || x.AlbumID != a || id("hotel") != a {
		t.Fatal("a scan undid the join", x)
	}
	// A song whose tags name another album now follows its tags.
	tone.Tag(t, l.p("c/4.mp3"), "Delta", "Bryan Adams", "Reckless", "", "", "Bryan Adams")
	l.scan()
	if x := l.find("delta"); x.AlbumID == a || x.Album != "Reckless" {
		t.Fatal(x)
	}
	if j, err := l.Joins(); err != nil || len(j) != 2 {
		t.Fatal(j, err)
	}
	if err := l.SplitAlbum(c); err != nil {
		t.Fatal(err)
	}
	if id("charlie") != c || id("hotel") != c || l.songsOf(a) != 2 || l.songsOf(c) != 2 {
		t.Fatal("splitting did not bring the album back", l.songsOf(a), l.songsOf(c))
	}
	if l.SplitAlbum(c) == nil {
		t.Fatal("split twice")
	}
	l.scan()
	if id("charlie") != c {
		t.Fatal("a scan joined them again")
	}
	if err := l.KeepApart([]int64{c, a}); err != nil {
		t.Fatal(err)
	}
	if g, _ := l.SplitAlbums(l.me); len(g) != 0 {
		t.Fatal("suggested again", g)
	}
}

func TestPlainNames(t *testing.T) {
	for in, want := range map[string]string{
		"Reckless (30th Anniversary) [Deluxe]": "Reckless", "Hum Tum - www.Songs.PK": "Hum Tum", "The Wall CD 2": "The Wall", "(What's the Story)": "(What's the Story)",
		"Vol. 2": "Vol. 2", "Discovery": "Discovery", "Made in India": "Made in India", "1989": "1989",
	} {
		if got := PlainName(in); got != want {
			t.Errorf("%q became %q, not %q", in, got, want)
		}
	}
	for _, x := range [][2]string{{"hitsvolume1", "hitsvolume2"}, {"songs1998", "songs1999"}, {"bad", "bat"}, {"greatesthits", "greatesthitsii"}, {"", ""}} {
		if Alike(x[0], x[1]) {
			t.Error(x)
		}
	}
	if !Alike("18tilidie", "18tillidie") || !Alike("greatesthits", "greatesthit") || !Alike("backstreet", "backstreat") {
		t.Error("a typing mistake makes two albums")
	}
	if Norm("Beyoncé & Jay‐Z") != Norm("beyonce and jay-z") || Norm("की") == Norm("क") {
		t.Error(Norm("Beyoncé & Jay‐Z"), Norm("की"))
	}
}
