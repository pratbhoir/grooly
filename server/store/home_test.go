package store

import (
	"fmt"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	"grooly/tone"
)

func (l *lib) fill(artists, each int) []Song {
	l.t.Helper()
	n := 0
	for a := range artists {
		for i := range each {
			n++
			tone.Write(l.t, l.p(fmt.Sprintf("%d/%d.mp3", a, i)), byte(n), fmt.Sprintf("Song %d", n), fmt.Sprintf("Artist %d", a), fmt.Sprintf("Album %d", a), []string{"Rock", "Pop"}[a%2], []string{"1991", "2004"}[a%2])
		}
	}
	l.scan()
	all, err := l.Songs(1, "", "", 500, 0)
	no(l.t, err)
	if len(all) != n {
		l.t.Fatal(len(all), n)
	}
	return all
}

func TestHomeStages(t *testing.T) {
	l := newLib(t)
	u, guest := l.user("U", "member"), l.user("G", "guest")
	now := time.Date(2026, 12, 30, 12, 0, 0, 0, time.UTC)
	is := func(who User, keeps bool, at time.Time, want string) Home {
		t.Helper()
		l.auto.clear()
		h, err := l.Home(who, keeps, at)
		no(t, err)
		if h.Stage != want {
			t.Fatalf("the stage is %s, not %s: %+v", h.Stage, want, h)
		}
		if h.Growing && want != "start" {
			t.Fatal("mixes are promised at stage", want)
		}
		return h
	}
	is(u, true, now, "empty")
	all := l.fill(12, 8)
	play := func(who User, x Song, at time.Time) {
		t.Helper()
		no(t, l.Played(who.ID, x.ID, at.UnixMilli(), x.Ms, "Web"))
	}

	if h := is(u, true, now, "new"); h.Songs != 96 || h.Last != nil || len(h.Recent) != 0 {
		t.Fatal(h)
	}
	is(u, false, now, "off")
	is(guest, true, now, "guest")
	no(t, l.Played(u.ID, all[0].ID, now.UnixMilli(), 1, "Web")) // too short to count
	is(u, true, now, "new")

	play(u, all[0], now.Add(-time.Hour))
	h := is(u, true, now, "start")
	if !h.Growing || h.Plays != 1 || h.By != 1 || h.Last == nil || h.Last.Song.ID != all[0].ID || len(h.Recent) != 1 {
		t.Fatalf("%+v", h)
	}
	is(u, false, now, "off")
	is(u, true, now.AddDate(0, 0, 91), "away")

	// The first mix is there with the play that makes it enough, not the day after.
	by := func(n int) Song {
		return all[slices.IndexFunc(all, func(x Song) bool { return x.Artist == fmt.Sprintf("Artist %d", n) })]
	}
	for i := range 28 {
		play(u, by(i%4), now.Add(-time.Duration(i)*time.Minute))
	}
	if h = is(u, true, now, "start"); h.Plays != 29 || !h.Growing || h.NeedPlays != 30 || h.NeedArtists != 5 {
		t.Fatalf("%+v", h)
	}
	play(u, by(0), now)
	if h = is(u, true, now, "start"); h.Plays != 30 || h.By != 4 || !h.Growing {
		t.Fatalf("30 plays of 4 artists: %+v", h)
	}
	play(u, by(4), now)
	if h = is(u, true, now, "regular"); h.Growing || h.Plays != 31 || h.By != 5 {
		t.Fatalf("%+v", h)
	}
	is(u, true, now.AddDate(0, 0, 1), "regular")
	is(u, false, now.AddDate(0, 0, 1), "regular") // its mixes stay until the plays are too old
	is(User{ID: u.ID, Role: "guest"}, true, now.AddDate(0, 0, 1), "guest")

	no(t, l.LikeSong(u.ID, all[3].ID, 5))
	no(t, l.LikeArtist(u.ID, all[3].ArtistID, true, 5))
	no(t, l.Forget(u.ID, 0))
	if h = is(u, true, now, "new"); h.Favourites != 1 || h.Artists != 1 || len(h.Recent) != 0 {
		t.Fatalf("favourites did not stay: %+v", h)
	}
}

func TestSmallLibraryIsNotPromisedMixes(t *testing.T) {
	l := newLib(t)
	u := l.user("U", "member")
	all := l.fill(9, 2) // 18 songs, and a mix has 20
	now := time.Now()
	no(t, l.Played(u.ID, all[0].ID, now.UnixMilli(), all[0].Ms, "Web"))
	if h, err := l.Home(u, true, now); err != nil || h.Stage != "start" || h.Growing {
		t.Fatalf("%+v %v", h, err)
	}
}

func TestRecentlyPlayedNamesItsSource(t *testing.T) {
	l := newLib(t)
	u, other := l.user("U", "member"), l.user("O", "member")
	all := l.fill(12, 8)
	id := func(n int64) string { return strconv.FormatInt(n, 10) }
	pl, err := l.NewPlaylist(u.ID, "Mine", []Want{{Song: all[0].ID}, {Song: all[1].ID}})
	no(t, err)
	theirs, err := l.NewPlaylist(other.ID, "Theirs", []Want{{Song: all[0].ID}})
	no(t, err)
	no(t, l.LikeSong(u.ID, all[2].ID, 9))
	now := time.Now()
	at := now.UnixMilli() - 1000_000
	play := func(x Song, from ...Source) { t.Helper(); at++; no(t, l.Played(u.ID, x.ID, at, x.Ms, "Web", from...)) }
	x := all[20]
	for _, bad := range []Source{{}, {"folder", "C:/secret"}, {"search", "words"}, {"playlist", id(theirs)}, {"playlist", "1' or 1"}, {"mix", "nothing"}, {"album", "999"}, {"liked", "x"}} {
		play(x, bad)
	}
	var kept int
	no(t, l.r.QueryRow("select count(*) from play_from where kind in ('folder','search') or ref like '%secret%'").Scan(&kept))
	if kept != 0 {
		t.Fatal("a folder or a search was kept")
	}
	play(all[30], Source{"mix", "genre:Rock"})
	play(all[31], Source{"mix", "genre:Rock"})
	play(all[0], Source{"playlist", id(pl)})
	play(all[1], Source{"playlist", id(pl)})
	play(all[2], Source{"liked", ""})
	play(all[40], Source{"artist", id(all[40].ArtistID)})
	play(all[50], Source{"song", id(all[50].ID)})
	play(all[51], Source{"song", id(all[50].ID)}) // what followed it
	play(all[60], Source{"album", id(all[60].AlbumID)})
	h, err := l.Home(u, true, now)
	no(t, err)
	got := []string{}
	for _, r := range h.Recent {
		got = append(got, r.Kind+"/"+r.Title)
		if r.Artist == nil && len(r.Covers) == 0 {
			t.Error("no picture for", r.Title)
		}
	}
	want := []string{"album/" + all[60].Album, "song/" + all[50].Title, "artist/" + all[40].Artist, "liked/Favourites", "playlist/Mine", "mix/Rock", "album/" + x.Album}
	if !slices.Equal(got, want) {
		t.Fatalf("\n%q\n%q", got, want)
	}
	// A playlist that is gone leaves its album.
	no(t, l.RemovePlaylist(u.ID, pl))
	if h, err = l.Home(u, true, now); err != nil || slices.ContainsFunc(h.Recent, func(r Recent) bool { return r.Kind == "playlist" }) || !slices.ContainsFunc(h.Recent, func(r Recent) bool { return r.Kind == "album" && r.Title == all[1].Album }) {
		t.Fatalf("%+v %v", h.Recent, err)
	}
	if h, _ = l.Home(other, true, now); len(h.Recent) != 0 || h.Last != nil || h.Favourites != 0 {
		t.Fatal("somebody else sees it")
	}
	no(t, l.Forget(u.ID, 0))
	no(t, l.r.QueryRow("select count(*) from play_from").Scan(&kept))
	if kept != 0 {
		t.Fatal("clearing the history left something behind")
	}
}

func TestChosenArtistsAndChance(t *testing.T) {
	l := newLib(t)
	u, other := l.user("U", "member"), l.user("O", "member")
	all := l.fill(12, 8)
	now := time.Now()
	if _, err := l.Autos(u.ID, now); err != nil {
		t.Fatal(err)
	}
	a, b := all[0].ArtistID, all[20].ArtistID
	no(t, l.LikeArtists(u.ID, []int64{a, b}, nil, 5))
	list, err := l.Auto(u.ID, "liked", now) // at once, not after ten minutes
	no(t, err)
	if len(list.Songs) != 16 || slices.ContainsFunc(list.Songs, func(x Song) bool { return x.ArtistID != a && x.ArtistID != b }) {
		t.Fatal(len(list.Songs), list.Sub)
	}
	if _, err = l.Auto(other.ID, "liked", now); err == nil {
		t.Fatal("somebody else has the list")
	}
	if l.LikeArtists(u.ID, []int64{all[40].ArtistID, 999}, []int64{a}, 5) == nil {
		t.Fatal("an unknown artist was taken")
	}
	if h, _ := l.Home(u, true, now); h.Artists != 2 {
		t.Fatal("half of the change was kept", h.Artists)
	}
	no(t, l.LikeArtists(u.ID, nil, []int64{a, b}, 5))
	if _, err = l.Auto(u.ID, "liked", now); err == nil {
		t.Fatal("the list stayed")
	}

	one, err := l.AnySongs(u.ID, false, 50)
	no(t, err)
	two, _ := l.AnySongs(u.ID, false, 50)
	every, _ := l.AnySongs(u.ID, false, 500)
	ids := func(l []Song) (out []int64) {
		for _, x := range l {
			out = append(out, x.ID)
		}
		return
	}
	if len(one) != 50 || slices.Equal(ids(one), ids(two)) || len(every) != 96 {
		t.Fatal(len(one), len(every))
	}
	no(t, l.LikeSong(u.ID, all[7].ID, 5))
	if f, err := l.AnySongs(u.ID, true, 50); err != nil || len(f) != 1 || f[0].ID != all[7].ID {
		t.Fatal(f, err)
	}
	if f, err := l.AnySongs(other.ID, true, 50); err != nil || f == nil || len(f) != 0 {
		t.Fatal(f, err)
	}

	no(t, l.Tip(u.ID, "bring", true))
	no(t, l.Tip(u.ID, "bring", true))
	no(t, l.Tip(u.ID, "phone", true))
	no(t, l.Tip(u.ID, "phone", false))
	if l.Tip(u.ID, "other", true) == nil {
		t.Fatal("an unknown card was closed")
	}
	h, _ := l.Home(u, true, now)
	g, _ := l.Home(other, true, now)
	if !slices.Equal(h.Closed, []string{"bring"}) || len(g.Closed) != 0 {
		t.Fatal(h.Closed, g.Closed)
	}
}

func TestMixesComeOneByOne(t *testing.T) {
	now := time.Date(2026, 12, 30, 12, 0, 0, 0, time.UTC)
	for _, c := range []struct{ artists, each, plays, by, want int }{
		{12, 8, 29, 12, 0},
		{12, 8, 30, 4, 0},
		{12, 8, 30, 5, 1},
		{12, 8, 30, 12, 1},
		{12, 8, 59, 12, 1},
		{12, 8, 60, 7, 1},
		{12, 8, 60, 8, 2},
		{12, 8, 99, 12, 2},
		{12, 8, 100, 12, 3},
		{5, 4, 30, 5, 1},  // every song there is
		{8, 3, 100, 8, 1}, // too few songs for two, so all in one
	} {
		t.Run(fmt.Sprint(c), func(t *testing.T) {
			l := newLib(t)
			u := l.user("U", "member")
			of := map[string]Song{}
			for _, x := range l.fill(c.artists, c.each) {
				of[x.Artist] = x
			}
			for i := range c.plays {
				x := of[fmt.Sprintf("Artist %d", i%c.by)]
				no(t, l.Played(u.ID, x.ID, now.AddDate(0, 0, -1).Add(-time.Duration(i)*time.Minute).UnixMilli(), x.Ms, "Web"))
			}
			l.auto.clear()
			autos, err := l.Autos(u.ID, now)
			no(t, err)
			n, seen := 0, map[int64]bool{}
			for _, a := range autos {
				if !strings.HasPrefix(a.Key, "mix") {
					continue
				}
				n++
				if a.Key != fmt.Sprintf("mix%d", n) || a.Count < 20 {
					t.Fatal(a.Key, a.Count)
				}
				for _, x := range a.Songs {
					if seen[x.ID] {
						t.Fatal("a song is in two mixes")
					}
					seen[x.ID] = true
				}
			}
			if n != c.want {
				t.Fatalf("%d mixes, not %d", n, c.want)
			}
			h, err := l.Home(u, true, now)
			if err != nil || (h.Stage == "regular") != (n > 0) || n > 0 && h.Growing {
				t.Fatalf("%+v %v", h, err)
			}
		})
	}
}

func TestCardsCloseOnceTheyAreDone(t *testing.T) {
	l := newLib(t)
	u, other := l.user("U", "member"), l.user("O", "member")
	l.fill(1, 2)
	closed := func(who User, want ...string) {
		t.Helper()
		h, err := l.Home(who, true, time.Now())
		if no(t, err); !slices.Equal(h.Closed, want) {
			t.Fatalf("closed are %v, not %v", h.Closed, want)
		}
	}
	_, err := l.SignIn(u.ID, "Chrome on Android") // the web page on a phone is not the app
	no(t, err)
	closed(u)
	_, err = l.SignIn(u.ID, "Grooly app on Android")
	no(t, err)
	closed(u, "phone")
	_, err = l.SignIn(u.ID, "Grooly app on Android")
	no(t, err)

	// Also a list with every song here, and it stays closed when the request is gone.
	q, err := l.AskFor(u, "Mine", "list", "", []Want{{Title: "Song 1", Artist: "Artist 0"}}, false, Asking{})
	no(t, err)
	closed(u, "bring", "phone")
	_, err = l.w.Exec("delete from request where id=?", q.ID)
	no(t, err)
	_, err = l.w.Exec("delete from session where user_id=?", u.ID)
	no(t, err)
	closed(u, "bring", "phone")
	closed(other)

	// Phones and requests from before this rule count when the server starts.
	_, err = l.w.Exec("drop trigger tip_phone; drop trigger tip_bring")
	no(t, err)
	_, err = l.SignIn(other.ID, "Grooly app on Android")
	no(t, err)
	_, err = l.AskFor(other, "Mine", "list", "", []Want{{Title: "Nowhere", Artist: "Nobody"}}, false, Asking{})
	no(t, err)
	closed(other)
	no(t, l.upgrade())
	no(t, l.upgrade())
	closed(other, "bring", "phone")
}

// The first mix comes with the 30th play, without waiting for the lists to be made again, and holds still for the day.
func TestFirstMixComesAtOnce(t *testing.T) {
	l := newLib(t)
	u, other := l.user("U", "member"), l.user("O", "member")
	all := l.fill(12, 8)
	now := time.Date(2026, 12, 30, 12, 0, 0, 0, time.UTC)
	// Each artist in turn, and then other songs of theirs.
	of := map[string][]Song{}
	for _, x := range all {
		of[x.Artist] = append(of[x.Artist], x)
	}
	song := func(i int) Song { return of[fmt.Sprintf("Artist %d", i%12)][i/12%8] }
	play := func(i int, at time.Time) {
		t.Helper()
		no(t, l.Played(u.ID, song(i).ID, at.UnixMilli(), song(i).Ms, "Web"))
	}
	mixes := func(who User, at time.Time) (out []Auto) {
		t.Helper()
		autos, err := l.Autos(who.ID, at)
		no(t, err)
		for _, a := range autos {
			if a.mix() {
				out = append(out, a)
			}
		}
		return
	}
	look := func(m []Auto) (out string) {
		for _, a := range m {
			out += a.Key + a.Sub
			for _, x := range a.Songs {
				out += fmt.Sprint(" ", x.ID, x.Why)
			}
		}
		return
	}
	for i := range 20 { // on two days
		play(i, now.AddDate(0, 0, -1).Add(time.Duration(i)*time.Minute))
	}
	for i := range 9 {
		play(i, now.Add(time.Duration(i)*time.Minute))
	}
	if len(mixes(u, now.Add(10*time.Minute))) != 0 {
		t.Fatal("a mix after 29 plays")
	}
	play(9, now.Add(10*time.Minute))
	at := now.Add(11 * time.Minute)
	first := mixes(u, at) // the lists were made a minute ago
	if len(first) != 1 || first[0].Count < 20 {
		t.Fatal(len(first), "mixes after 30 plays")
	}
	if h, err := l.Home(u, true, at); err != nil || h.Stage != "regular" || h.Growing {
		t.Fatalf("%+v %v", h, err)
	}
	if len(mixes(other, at)) != 0 {
		t.Fatal("somebody else has a mix")
	}

	// 90 more plays today, songs of the mix among them: the same mix until midnight, then three.
	for i := range 90 {
		x := first[0].Songs[i%len(first[0].Songs)]
		if i%2 == 0 {
			x = song(i)
		}
		no(t, l.Played(u.ID, x.ID, at.Add(time.Duration(i)*time.Minute).UnixMilli(), x.Ms, "Web"))
	}
	l.auto.clear()
	if got := mixes(u, now.Add(11*time.Hour)); look(got) != look(first) {
		t.Fatalf("the mix changed during the day:\n%s\n%s", look(first), look(got))
	}
	next := mixes(u, now.AddDate(0, 0, 1))
	if len(next) != 3 || look(next[:1]) == look(first) {
		t.Fatal(len(next), "mixes the day after")
	}
	l.auto.clear()
	no(t, l.Played(u.ID, all[5].ID, now.AddDate(0, 0, 1).UnixMilli(), all[5].Ms, "Web"))
	if got := mixes(u, now.AddDate(0, 0, 1).Add(time.Hour)); look(got) != look(next) {
		t.Fatal("a play changed the mixes of a regular listener")
	}
}
