package store

import (
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"grooly/tone"
)

func (l *lib) user(name, role string) User {
	l.t.Helper()
	id, err := l.AddUser(name, "long enough", role, false)
	if err != nil {
		l.t.Fatal(err)
	}
	return User{ID: id, Name: name, Role: role}
}

func no(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func TestSwappedNamesAndMovedFolders(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("a.mp3"), 1, "Alpha", "X", "Y")
	tone.Write(t, l.p("b.mp3"), 2, "Beta", "X", "Y")
	l.scan()
	a, b := l.find("alpha").ID, l.find("beta").ID
	os.Rename(l.p("a.mp3"), l.p("c.mp3"))
	os.Rename(l.p("b.mp3"), l.p("a.mp3"))
	os.Rename(l.p("c.mp3"), l.p("b.mp3"))
	later := time.Now().Add(time.Hour)
	os.Chtimes(l.p("a.mp3"), later, later)
	os.Chtimes(l.p("b.mp3"), later, later)
	l.scan()
	if l.find("alpha").ID != a || l.find("beta").ID != b {
		t.Fatal("two files that swapped names mixed up their songs")
	}
	fs, _ := l.Folders()
	no(t, l.RemoveFolder(fs[0].ID))
	if l.has("alpha") {
		t.Fatal("songs of a removed folder still show")
	}
	no(t, l.AddFolder(l.root, "Hindi"))
	l.scan()
	if x := l.find("alpha"); x.ID != a {
		t.Fatal("adding the folder again made new songs")
	}
	if l.AddFolder(l.p("sub/.."), "") == nil || l.AddFolder("relative", "") == nil {
		t.Fatal("a doubled or relative folder was accepted")
	}
}

func TestClosedFolderIsClosedEverywhere(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("a.mp3"), 1, "Alpha", "Open Artist", "Open Album", "Pop")
	l.scan()
	secret := t.TempDir()
	tone.Write(t, secret+"/s.mp3", 2, "Secret Song", "Secret Artist", "Secret Album", "Hush")
	no(t, l.AddFolder(secret, "Punjabi"))
	l.scan()
	l.user("Owner", "owner")
	kid := l.user("Kid", "child")
	song := l.find("secret song")
	if song.Lang != "Punjabi" {
		t.Error("the folder's language was not used", song.Lang)
	}
	pid, err := l.NewPlaylist(kid.ID, "Mine", []Want{{Song: song.ID}})
	no(t, err)
	fs, _ := l.Folders()
	var closed []int64
	for _, f := range fs {
		if f.Path != l.root {
			closed = append(closed, f.ID)
		}
	}
	no(t, l.EditUser(kid.ID, "child", closed))

	u := kid.ID
	r, instead, _ := l.Search(u, "secret", 10)
	r2, i2, _ := l.Search(u, "secrte", 10)
	if len(r)+len(r2) > 0 || instead != "" || i2 != "" {
		t.Error("search shows it", r, r2, instead, i2)
	}
	if _, _, _, err := l.File(u, song.ID); err == nil {
		t.Error("it can be played")
	}
	if _, _, err := l.Album(u, song.AlbumID); err == nil {
		t.Error("the album opens")
	}
	if _, err := l.Artist(u, song.ArtistID, 100); err == nil {
		t.Error("the artist opens")
	}
	if p, _, _, _ := l.AlbumFiles(u, song.AlbumID); len(p) > 0 {
		t.Error("the cover shows")
	}
	al, _ := l.Albums(u, "", 50, 0)
	ar, _ := l.Artists(u, "", 50, 0)
	so, _ := l.Songs(u, "", "", 50, 0)
	ge, _ := l.Genres(u)
	fa, _ := l.FindAlbums(u, "secret", 5)
	if len(al) != 1 || len(ar) != 1 || len(so) != 1 || len(ge) != 1 || len(fa) != 0 {
		t.Error("a list shows it", al, ar, so, ge, fa)
	}
	d, _, _ := l.Browse(u, "", false)
	if len(d) != 1 {
		t.Error("the folder shows", d)
	}
	if _, _, err := l.Browse(u, secret, false); err == nil {
		t.Error("the folder opens")
	}
	if _, _, err := l.Browse(u, l.p(".."), true); err == nil {
		t.Error("a folder outside the music opens")
	}
	if l.Played(u, song.ID, 1, 5000, "") == nil || l.LikeSong(u, song.ID, 1) == nil {
		t.Error("it can be liked or counted")
	}
	if sure, m, _ := l.Match(u, Want{Title: "Secret Song", Artist: "Secret Artist"}); sure || len(m) > 0 {
		t.Error("a request reveals it")
	}
	if _, items, _ := l.Playlist(u, pid); slices.ContainsFunc(items, func(i Item) bool { return i.Song != nil && i.Song.Playable }) {
		t.Error("an old playlist plays it")
	}
}

func TestPeople(t *testing.T) {
	l := newLib(t)
	if _, err := l.AddUser("A", "short", "owner", true); err == nil {
		t.Error("a short password was accepted")
	}
	id, err := l.AddUser("Asha", "long enough", "owner", true)
	no(t, err)
	if _, err := l.AddUser("Eve", "long enough", "owner", true); err == nil {
		t.Fatal("a second person could set up the server")
	}
	if _, err := l.AddUser("asha", "long enough", "member", false); err == nil {
		t.Error("the same name twice")
	}
	if l.RemoveUser(id) == nil || l.EditUser(id, "member", nil) == nil {
		t.Error("the last owner could be removed")
	}
	if _, err := l.Check("ASHA ", "long enough"); err != nil {
		t.Error(err)
	}
	if _, err := l.Check("Asha", "wrong wrong"); err == nil {
		t.Error("wrong password accepted")
	}
	a, _ := l.SignIn(id, "One")
	b, _ := l.SignIn(id, "Two")
	no(t, l.SetPass(id, "another one", a))
	if _, _, err := l.Who(a); err != nil {
		t.Error("this device was signed out")
	}
	if _, _, err := l.Who(b); err == nil {
		t.Error("the other device stayed signed in after a new password")
	}
	no(t, l.SignOut(a))
	if _, _, err := l.Who(a); err == nil {
		t.Error("still signed in")
	}
}

func TestPlaysAndStats(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("a.mp3"), 1, "Alpha", "X", "Y")
	tone.Write(t, l.p("b.mp3"), 2, "Beta", "Z", "W")
	l.scan()
	u := l.user("U", "member").ID
	a, b := l.find("alpha"), l.find("beta")
	loc := time.FixedZone("India", 19800)
	now := time.Date(2026, 12, 29, 1, 0, 0, 0, loc) // still the day before in UTC
	at := func(days int, song Song, ms int64) {
		no(t, l.Played(u, song.ID, now.AddDate(0, 0, -days).UnixMilli(), ms, "Web"))
	}
	at(0, a, a.Ms)
	at(1, a, 1<<40) // never longer than the song
	at(1, b, 100)   // too short to count
	at(8, b, b.Ms)
	st, err := l.Stats(u, "week", now)
	no(t, err)
	if len(st.Buckets) != 7 || st.Plays != 2 || st.Songs != 1 || st.New != 1 || st.Ms != 2*a.Ms+100 || !st.Compare || st.Before != b.Ms {
		t.Fatalf("%+v", st)
	}
	if st.Buckets[6].Ms != a.Ms || st.Buckets[5].Ms != a.Ms+100 {
		t.Error("plays fell on the wrong day", st.Buckets)
	}
	if len(st.TopA) != 1 || st.TopA[0].Name != "X" || st.TopA[0].Was != 0 {
		t.Error(st.TopA)
	}
	for _, p := range []string{"month", "year", "all"} {
		s, err := l.Stats(u, p, now)
		var sum int64
		for _, x := range s.Buckets {
			sum += x.Ms
		}
		if err != nil || s.Plays != 3 || sum != s.Ms || len(s.Buckets) == 0 || len(s.Buckets) > 30 {
			t.Error(p, err, s.Plays, sum, s.Ms, len(s.Buckets))
		}
	}
	h, _ := l.History(u, 1<<52, "", 10)
	if len(h) != 3 || h[0].Song.Title != "Alpha" || h[0].Device != "Web" {
		t.Fatal(h)
	}
	no(t, l.Forget(u, h[0].ID))
	if x, _ := l.Song(u, a.ID); x.Plays != 1 {
		t.Error("forgetting a play left the count", x.Plays)
	}
	other := l.user("V", "member").ID
	if l.Forget(other, h[1].ID) == nil {
		t.Error("someone else could change the history")
	}
	no(t, l.LikeSong(u, a.ID, 5))
	no(t, l.Forget(u, 0))
	if x, _ := l.Song(u, a.ID); x.Plays != 0 || !x.Liked {
		t.Error("clearing the history", x)
	}
}

func TestUndoKeepsAFavouritesPlace(t *testing.T) {
	l := newLib(t)
	for i, n := range []string{"Alpha", "Beta", "Gamma"} {
		tone.Write(t, l.p(n+".mp3"), byte(i+1), n, "X", "Y")
	}
	l.scan()
	u := l.user("U", "member").ID
	alpha, beta := l.find("alpha").ID, l.find("beta").ID
	no(t, l.LikeSong(u, alpha, 100))
	no(t, l.LikeSong(u, beta, 200))
	no(t, l.LikeSong(u, alpha, 300)) // said twice: it stays where it is
	was, err := l.UnlikeSong(u, alpha)
	if no(t, err); was != 100 {
		t.Fatal("was a favourite since", was)
	}
	if again, err := l.UnlikeSong(u, alpha); err != nil || again != 0 {
		t.Fatal(again, err)
	}
	if none, err := l.UnlikeSong(u, l.find("gamma").ID); err != nil || none != 0 {
		t.Fatal(none, err)
	}
	no(t, l.LikeSong(u, alpha, was))
	if w, _ := l.UnlikeSong(u, alpha); w != 100 {
		t.Fatal("did not get its place back", w)
	}
}

func TestPlaylists(t *testing.T) {
	l := newLib(t)
	var w []Want
	for i, n := range []string{"Alpha", "Beta", "Gamma"} {
		tone.Write(t, l.p(n+".mp3"), byte(i+1), n, "X", "Y")
	}
	l.scan()
	for _, n := range []string{"alpha", "beta", "gamma"} {
		w = append(w, Want{Song: l.find(n).ID})
	}
	u, v := l.user("U", "member").ID, l.user("V", "member").ID
	id, err := l.NewPlaylist(u, " Mine ", w)
	no(t, err)
	order := func() (s string) {
		_, l, err := l.Playlist(u, id)
		no(t, err)
		for _, i := range l {
			s += i.Song.Title[:1]
		}
		return
	}
	_, items, _ := l.Playlist(u, id)
	no(t, l.MoveItem(u, id, items[2].ID, items[0].ID))
	if order() != "GAB" {
		t.Error(order())
	}
	no(t, l.MoveItem(u, id, items[2].ID, 0))
	if order() != "ABG" {
		t.Error(order())
	}
	no(t, l.RemoveItem(u, id, items[1].ID))
	no(t, l.AddToPlaylist(u, id, []int64{w[0].Song, 0, 999}))
	if order() != "AGA" {
		t.Error(order())
	}
	if _, _, err := l.Playlist(v, id); err == nil {
		t.Error("someone else can open it")
	}
	if l.RemovePlaylist(v, id) == nil || l.AddToPlaylist(v, id, nil) == nil || l.RenamePlaylist(v, id, "x") == nil {
		t.Error("someone else can change it")
	}
}

func TestMatchAndRequests(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("1.mp3"), 1, "In The End", "Linkin Park", "Hybrid Theory")
	tone.Write(t, l.p("2.mp3"), 2, "In The End (Live)", "Linkin Park", "Road")
	tone.Write(t, l.p("3.mp3"), 3, "In The End (8-Bit)", "Linkin Park", "Bits")
	tone.Write(t, l.p("4.mp3"), 4, `Tum Hi Ho (From "Aashiqui 2")`, "Arijit Singh, Mithoon", "Aashiqui 2")
	l.scan()
	owner, u, kid := l.user("O", "owner"), l.user("U", "member"), l.user("K", "child")
	for _, c := range []struct {
		title, artist string
		ms            int64
		sure          bool
		n             int
		is            string
	}{
		{"In The End [Official HD Music Video]", "Linkin Park", 0, true, 1, "Hybrid Theory"},
		{"in the end (live)", "LINKIN PARK", 0, true, 1, "Road"},
		{"In the End (Remix)", "Linkin Park", 0, false, 0, ""},
		{"In The End", "", 0, false, 1, "Hybrid Theory"},
		{"In The End", "Someone Else", 0, false, 0, ""},
		{"In The End", "Linkin Park", 216_000, false, 1, "Hybrid Theory"}, // very different length
		{"Tum Hi Ho", "Mithoon", 0, true, 1, "Aashiqui 2"},
		{`"; drop table song --`, "x", 0, false, 0, ""}, {"((", "", 0, false, 0, ""}, {"NEAR title:", "", 0, false, 0, ""},
	} {
		sure, m, err := l.Match(u.ID, Want{Title: c.title, Artist: c.artist, Ms: c.ms})
		if err != nil || sure != c.sure || len(m) != c.n || c.n > 0 && m[0].Album != c.is {
			t.Errorf("%q by %q: %v %v %v", c.title, c.artist, sure, m, err)
		}
	}
	have := Want{Song: l.find("hybrid theory").ID}
	want := []Want{have, {Title: "New One", Artist: "Someone"}}
	q, err := l.Ask(u, "Party", "Test", "", want, true)
	no(t, err)
	if q.State != "asked" || q.Here != 1 || q.Total != 2 || len(q.Missing) != 1 {
		t.Fatalf("%+v", q)
	}
	if _, items, _ := l.Playlist(u.ID, q.Playlist); len(items) != 2 || items[1].Song != nil || items[1].Title != "New One" {
		t.Fatal("the playlist does not keep a place", items)
	}
	no(t, l.Approve(q.ID, 0, nil))
	if l.Decline(q.ID, 0, "") == nil {
		t.Error("answered twice")
	}
	tone.Write(t, l.p("new.mp3"), 9, "New One", "Someone", "S")
	l.scan()
	no(t, l.FillGaps())
	if r, _ := l.Requests("q.id=?", q.ID); r[0].State != "ready" {
		t.Errorf("%+v", r[0])
	}
	if _, items, _ := l.Playlist(u.ID, q.Playlist); items[1].Song == nil || items[1].Song.Title != "New One" {
		t.Error("the song did not join the playlist")
	}

	no(t, l.Set("autoApprove", "1"))
	more := func(n int) (w []Want) {
		for i := range n {
			w = append(w, Want{Title: fmt.Sprint("Wanted ", i), Artist: "A"})
		}
		return
	}
	for _, c := range []struct {
		u     User
		n     int
		state string
	}{{kid, 1, "asked"}, {u, 40, "approved"}, {u, 11, "asked"}, {owner, 200, "approved"}} {
		if q, err = l.Ask(c.u, "More", "Test", "", more(c.n), false); err != nil || q.State != c.state {
			t.Error(c.u.Name, c.n, q.State, err)
		}
	}
	if _, err := l.Ask(User{ID: u.ID, Role: "guest"}, "x", "", "", more(1), false); err == nil {
		t.Error("a guest could ask")
	}
}

func TestAutomaticPlaylists(t *testing.T) {
	l := newLib(t)
	u := l.user("U", "member").ID
	now := time.Date(2026, 12, 29, 12, 0, 0, 0, time.UTC)
	if a, err := l.Autos(u, now); err != nil || len(a) != 0 {
		t.Fatal("an empty library makes playlists", a, err)
	}
	langs := []string{"Rock", "Pop", "Jazz"}
	n := 0
	for a := range 18 {
		for i := range 8 {
			n++
			p := l.p(fmt.Sprintf("%d/%d.mp3", a, i))
			tone.Write(t, p, byte(n), fmt.Sprintf("Song %d", n), fmt.Sprintf("Artist %d", a), fmt.Sprintf("Album %d", a), langs[a%3], []string{"1991", "1994", "2004"}[a%3])
			os.Chtimes(p, now.AddDate(0, 0, -a*4), now.AddDate(0, 0, -a*4))
		}
	}
	l.scan()
	all, _ := l.Songs(u, "", "", 500, 0)
	if len(all) != n {
		t.Fatal(len(all), n)
	}
	for i := range 400 { // sittings of one genre
		x := all[(i*7)%len(all)]
		if strings.HasSuffix(x.Artist, "0") || strings.HasSuffix(x.Artist, "5") {
			continue
		}
		no(t, l.Played(u, x.ID, now.Add(-time.Duration(i)*5*time.Hour).UnixMilli(), x.Ms, "Web"))
	}
	l.auto.clear()
	autos, err := l.Autos(u, now)
	no(t, err)
	got := map[string]Auto{}
	mixArtists := map[int64]string{}
	for i, a := range autos {
		got[a.Key] = a
		for _, b := range autos[max(0, i-6):i] {
			if a.Color == b.Color {
				t.Error(a.Key, "and", b.Key, "have the same colour in one row")
			}
		}
		if by := map[int64]bool{}; true {
			for _, c := range a.Covers {
				i := slices.IndexFunc(a.Songs, func(x Song) bool { return x.AlbumID == c })
				by[a.Songs[i].ArtistID] = true
			}
			all := map[int64]bool{}
			for _, x := range a.Songs {
				all[x.ArtistID] = true
			}
			if len(by) != min(4, len(all)) {
				t.Error(a.Key, "shows an artist twice while there are others", a.Covers)
			}
		}
		seen := map[int64]bool{}
		per := map[int64]int{}
		for i, x := range a.Songs {
			if seen[x.ID] {
				t.Error(a.Key, "holds a song twice")
			}
			seen[x.ID] = true
			per[x.ArtistID]++
			if a.Key[:3] == "mix" {
				if x.Why == "" {
					t.Error("no reason given")
				}
				if o := mixArtists[x.ArtistID]; o != "" && o != a.Key {
					t.Error("an artist is in two mixes")
				}
				mixArtists[x.ArtistID] = a.Key
				if per[x.ArtistID] > 5 {
					t.Error(a.Key, "has too much of one artist")
				}
				if i > 0 && a.Songs[i-1].ArtistID == x.ArtistID {
					t.Error(a.Key, "plays one artist twice in a row")
				}
			}
		}
		if a.Count != len(a.Songs) || len(a.Songs) > 100 || len(a.Covers) == 0 {
			t.Error(a.Key, a.Count, len(a.Songs), a.Covers)
		}
	}
	for _, k := range []string{"mix1", "mix2", "mix3", "top", "new", "genre:Rock", "decade:1990"} {
		if _, ok := got[k]; !ok {
			t.Error("missing", k)
		}
	}
	if _, ok := got["decade:2000"]; !ok {
		t.Error("missing the 2000s")
	}
	ids := func(a Auto) (l []int64) {
		for _, x := range a.Songs {
			l = append(l, x.ID)
		}
		return
	}
	l.auto.clear()
	same, _ := l.Auto(u, "mix1", now.Add(3*time.Hour))
	if !slices.Equal(ids(same), ids(got["mix1"])) {
		t.Error("the mix changed during the day")
	}
	next, err := l.Auto(u, "mix1", now.AddDate(0, 0, 1))
	if err != nil || slices.Equal(ids(next), ids(got["mix1"])) {
		t.Error("the mix is the same the next day", err)
	}
}

func TestSplitAndKind(t *testing.T) {
	for in, want := range map[string][]string{"A feat. B": {"A", "B"}, "Arijit Singh, Shreya Ghoshal": {"Arijit Singh", "Shreya Ghoshal"}, "Tyler, The Creator": {"Tyler, The Creator"},
		"Simon & Garfunkel": {"Simon & Garfunkel"}, "A (ft. B)": {"A", "B"}, "Swift": {"Swift"}, "AC/DC": {"AC/DC"}, ",": {","}} {
		if got := split(in); !slices.Equal(got, want) {
			t.Errorf("%q: %q", in, got)
		}
	}
	for in, want := range map[string][2]string{"English": {"", "English"}, "Soul and R&B": {"R&B", ""}, "Punjabi; Pop": {"Pop", "Punjabi"}, "Other": {"", ""}, "www.site.com": {"", ""}, "indie rock": {"Indie rock", ""}, "(12)": {"", ""}} {
		if g, l, _ := kind(map[string][]string{"GENRE": {in}}); g != want[0] || l != want[1] {
			t.Errorf("%q: %q %q", in, g, l)
		}
	}
	if script("ਸਿਰਾ") != "Punjabi" || script("गाना") != "Hindi" || script("Song") != "" {
		t.Error("script")
	}
}

// What the phone app needs to show folders, download them and sort by what was played.
func TestForThePhone(t *testing.T) {
	l := newLib(t)
	me := l.user("Asha", "member").ID
	tone.Write(t, l.p("A/1.mp3"), 1, "One", "Ann", "First")
	tone.Write(t, l.p("A b/2.mp3"), 2, "Two", "Ben", "Second")
	tone.Write(t, l.p("A/deep/3.mp3"), 3, "Three", "Cat", "Third")
	l.scan()
	top, _, _ := l.Browse(me, "", false)
	if len(top) != 1 || top[0].Songs != 3 {
		t.Fatal(top)
	}
	d, _, err := l.Browse(me, top[0].Path, false)
	if err != nil || len(d) != 2 || d[0].Name != "A" || d[0].Songs != 2 || d[1].Name != "A b" || d[1].Songs != 1 {
		t.Fatal(d, err)
	}
	for _, at := range []string{d[0].Path, filepath.ToSlash(d[0].Path)} {
		if _, s, err := l.Browse(me, at, true); err != nil || len(s) != 2 || s[0].Title != "One" || s[1].Title != "Three" {
			t.Fatal(s, err)
		}
	}
	three := l.find("three")
	if three.Path != l.p("A/deep/3.mp3") || three.Kbps == 0 {
		t.Fatal(three)
	}
	if err := l.Played(me, three.ID, time.Now().UnixMilli(), 200_000, "phone"); err != nil {
		t.Fatal(err)
	}
	for _, by := range []string{"plays", "last"} {
		a, err := l.Albums(me, by, 10, 0)
		b, err2 := l.Artists(me, by, 10, 0)
		if err != nil || err2 != nil || len(a) != 3 || a[0].Name != "Third" || len(b) != 3 || b[0].Name != "Cat" {
			t.Fatal(by, a, b, err, err2)
		}
	}
	// Yours: the one played most, and then the ones with the most songs, not the first names of the alphabet.
	tone.Write(t, l.p("d.mp3"), 77, "Four", "Ben", "Second")
	l.scan()
	if b, err := l.Artists(me, "yours", 10, 0); err != nil || len(b) != 3 || b[0].Name != "Cat" || b[1].Name != "Ben" {
		t.Fatal(b, err)
	}
	x, _ := l.NewPlaylist(me, "Old", nil)
	l.NewPlaylist(me, "New", nil)
	if err := l.PinPlaylist(me, x, true); err != nil {
		t.Fatal(err)
	}
	if p, err := l.Playlists(me); err != nil || p[0].Name != "Old" || !p[0].Pinned || p[1].Pinned {
		t.Fatal(p, err)
	}
	if l.PinPlaylist(me+1, x, false) == nil {
		t.Fatal("pinned someone else's playlist")
	}
}
