package store

import (
	"testing"
	"time"

	"grooly/tone"
)

func (l *lib) owner() {
	l.t.Helper()
	if _, err := l.w.Exec("insert into user(id,name,pass,role,created) values(1,'Me','','owner',0)"); err != nil {
		l.t.Fatal(err)
	}
}

func (l *lib) by(id int64) (n string, songs int) {
	l.t.Helper()
	p, err := l.Artist(l.me, id, 100)
	if err != nil {
		return "", 0
	}
	return p.Name, p.Songs
}

func TestJoiningAndNamingArtists(t *testing.T) {
	l := newLib(t)
	l.owner()
	tone.Write(t, l.p("a/1.mp3"), 1, "Alpha", "A.R. Rahman", "One")
	tone.Write(t, l.p("a/2.mp3"), 2, "Bravo", "Rahman, A.R. Rahman", "One")
	tone.Write(t, l.p("b/3.mp3"), 3, "Charlie", "AR Rehman feat. Shreya", "Two", "", "", "AR Rehman")
	tone.Write(t, l.p("c/4.mp3"), 4, "Delta", "The Bangles", "Three")
	tone.Write(t, l.p("c/5.mp3"), 5, "Echo", "Bangles", "Four")
	tone.Write(t, l.p("d/6.mp3"), 6, "Foxtrot", "Udit Narayan", "Five")
	tone.Write(t, l.p("d/7.mp3"), 7, "Golf", "Udit Narayana", "Five")
	tone.Write(t, l.p("e/8.mp3"), 8, "Hotel", "Unit 1", "Six")
	tone.Write(t, l.p("e/9.mp3"), 9, "India", "Unit 2", "Six")
	l.scan()
	id := func(q string) int64 { return l.find(q).ArtistID }
	a, c, d, e := id("alpha"), id("charlie"), id("delta"), id("echo")

	g, err := l.SameArtists(1)
	if err != nil || len(g) != 3 {
		t.Fatal(g, err)
	}
	if g[1][0].Name != "Bangles" && g[1][0].Name != "The Bangles" {
		t.Fatal(g)
	}
	no(t, l.KeepArtistsApart([]int64{d, e}))
	if g, _ = l.SameArtists(1); len(g) != 2 {
		t.Fatal(g)
	}

	no(t, l.LikeArtist(1, c, true, 5))
	no(t, l.SavePhoto(c, Photo{Art: Art{Source: "online", Body: []byte("x"), At: 9}, Credit: "Someone"}))
	no(t, l.JoinArtists(a, []int64{c, a}))
	if n, k := l.by(a); n != "A.R. Rahman" || k != 3 {
		t.Fatal(n, k)
	}
	if n, _ := l.by(c); n != "A.R. Rahman" { // old links lead on
		t.Fatal(n)
	}
	x := l.find("charlie")
	if x.Artist != "A.R. Rahman feat. Shreya" || x.ArtistID != a || l.find("rehman charlie").ID != x.ID {
		t.Fatal(x)
	}
	p, err := l.Artist(1, a, 10)
	if err != nil || !p.Liked || p.Picture != 9 || p.Photo != "Someone" || len(p.Albums) != 1 || len(p.Appears) != 1 {
		t.Fatalf("%+v %v", p, err)
	}

	// A scan changes nothing about it, also for new and changed files.
	tone.Write(t, l.p("b/10.mp3"), 10, "Juliet", "AR Rehman", "Two", "", "", "AR Rehman")
	tone.Tag(t, l.p("b/3.mp3"), "Charlie Again", "AR Rehman feat. Shreya", "Two", "", "", "AR Rehman")
	l.scan()
	if n, k := l.by(a); k != 4 || l.find("charlie again").Artist != "A.R. Rahman feat. Shreya" {
		t.Fatal(n, k)
	}

	no(t, l.RenameArtist(a, " AR  Rahman "))
	if x = l.find("juliet"); x.Artist != "AR Rahman" || l.find("alpha").Artist != "AR Rahman" {
		t.Fatal(x.Artist)
	}
	if err := l.RenameArtist(a, "Udit Narayan"); err == nil {
		t.Fatal("two artists with one name")
	}
	if err := l.RenameArtist(a, "!!"); err == nil {
		t.Fatal("no name")
	}
	tone.Write(t, l.p("a/11.mp3"), 11, "Kilo", "A.R. Rahman", "One")
	l.scan()
	if x = l.find("kilo"); x.Artist != "AR Rahman" || x.ArtistID != a {
		t.Fatal(x)
	}

	j, err := l.ArtistJoins()
	if err != nil || len(j) != 1 || j[0].Into != "AR Rahman" || j[0].Songs != 2 {
		t.Fatal(j, err)
	}
	no(t, l.SplitArtist(c))
	if n, k := l.by(c); n != "AR Rehman" || k != 2 || l.find("charlie again").Artist != "AR Rehman feat. Shreya" {
		t.Fatal(n, k)
	}
	no(t, l.RenameArtist(a, ""))
	if x = l.find("alpha"); x.Artist != "A.R. Rahman" || l.has("kilo again") {
		t.Fatal(x)
	}
	if l.SplitArtist(c) == nil || l.JoinArtists(a, []int64{a}) == nil || l.JoinArtists(a, []int64{12345}) == nil {
		t.Fatal("impossible things worked")
	}
	if n, _ := l.by(a); n != "A.R. Rahman" {
		t.Fatal(n)
	}
}

func TestPlayedTogether(t *testing.T) {
	l := newLib(t)
	l.owner()
	for i, n := range []string{"Ann", "Bob", "Cat", "Dan"} {
		tone.Write(t, l.p(n+".mp3"), byte(i+1), n+" song", n, "Album "+n)
	}
	l.scan()
	at := time.Now().Add(-100 * time.Hour).UnixMilli()
	play := func(n string, min int64) {
		no(t, l.Played(1, l.find(n+" song").ID, at+min*60_000, 5000, ""))
	}
	for day := range int64(3) {
		play("Ann", day*1440)
		play("Bob", day*1440+4)
		play("Dan", day*1440+300)
	}
	play("Cat", 9)
	p, err := l.Artist(1, l.find("Ann").ArtistID, 5)
	if err != nil || len(p.Near) != 1 || p.Near[0].Name != "Bob" {
		t.Fatal(p.Near, err)
	}
}
