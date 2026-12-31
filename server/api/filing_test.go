package api

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"grooly/store"
	"grooly/tone"
)

func TestNamesOfFiles(t *testing.T) {
	root := t.TempDir()
	n := named{title: "Suit", by: "Guru Randhawa, Arjun", album: "Suit", track: "3/9"}
	long := named{title: strings.Repeat("Long Title ", 7), by: strings.Repeat("Band ", 12)}
	for want, x := range map[string]filing{
		"Guru Randhawa - Suit":               filing{names: "artist", tree: "none"},
		"Guru Randhawa, Arjun - Suit":        filing{names: "artists", tree: "none"},
		"04 Suit":                            filing{names: "number", tree: "none", no: 4},
		"Suit":                               filing{names: "number", tree: "none"},
		"Guru Randhawa, Arjun/Suit/03 Suit":  filing{names: "number", tree: "album", no: 4},
		"Mira/Guru Randhawa - Suit":          filing{names: "artist", tree: "person", by: "Mira"},
		"Road_ Trip/Guru Randhawa - Suit":    filing{names: "artist", tree: "request", request: "Road: Trip"},
		"Added by the owner/04 Suit":         filing{names: "number", tree: "request", no: 4},
		"Guru Randhawa/Guru Randhawa - Suit": filing{names: "artist", tree: "artist"},
	} {
		x.root = root
		dir, file := x.place(n)
		if got, _ := filepath.Rel(root, filepath.Join(dir, file)); filepath.ToSlash(got) != want {
			t.Errorf("%q, not %q", got, want)
		}
	}
	if _, f := (filing{names: "artist", tree: "none"}).place(long); !strings.Contains(f, "Long Title Long Title Long Title Long") {
		t.Error(f)
	}
}

type detail struct {
	Request   store.Request
	Songs     []store.Piece
	Events    []store.Event
	Still     string
	CanFollow bool
	Folder    string
}

func (x *tubeRig) detail(who string, id int64) (d detail) {
	x.get(who, "GET", fmt.Sprintf("/api/v1/requests/%d", id), nil, &d)
	return
}

func TestFolderForRequests(t *testing.T) {
	x := newTube(t)
	khudi := m{"title": "Khudi", "artist": "The Local Train", "ms": 1000, "song": "0"}
	odd := m{"title": "Odd One", "artist": "The Local Train", "ms": 0, "song": "0"}
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"on": true}, nil)
	var q store.Request
	x.get(x.owner, "POST", "/api/v1/requests", m{"name": "Wanted", "source": "List", "songs": []m{khudi, odd}, "playlist": true, "note": "for the car"}, &q)
	x.until("the song", func() bool { return x.mine()[0].Here == 1 })
	x.until("the question", func() bool { return x.mine()[0].Look == 1 })
	was := filepath.Join(x.music, "The Local Train", "Vaaqif", "02 Khudi.mp3")
	d := x.detail(x.owner, q.ID)
	if d.Request.Note != "for the car" || d.Songs[0].State != "got" || d.Songs[0].Song == nil || d.Songs[0].Path != was || d.Songs[1].State != "look" || d.Songs[1].Why == "" {
		t.Fatalf("%+v", d)
	}
	song := d.Songs[0].Song.ID

	// A downloads folder, with other names. The song that is here already moves, and stays the same song.
	apart := filepath.Join(filepath.Dir(x.music), "requests")
	if err := os.MkdirAll(apart, 0o755); err != nil {
		t.Fatal(err)
	}
	if c, _, _ := x.do(x.owner, "PUT", "/api/v1/downloads", m{"apart": filepath.Join(x.music, "The Local Train")}); c < 400 {
		t.Fatal("a folder inside the collection", c)
	}
	var s fetchState
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"apart": apart}, &s)
	if s.Apart != s.Folder || s.Names != "artist" || s.Tree != "none" || s.Elsewhere != 1 {
		t.Fatalf("%+v", s)
	}
	x.settle()
	x.get(x.owner, "POST", "/api/v1/downloads/move", nil, nil)
	x.until("the move", func() bool { s := x.state(); return !s.Moving.Running && s.Elsewhere == 0 })
	x.settle()
	to := filepath.Join(apart, "The Local Train - Khudi.mp3")
	if !exists(to) || exists(was) || exists(filepath.Join(x.music, "The Local Train")) || !exists(x.music) {
		t.Fatal("not moved, or empty folders left", x.state())
	}
	d = x.detail(x.owner, q.ID)
	if d.Songs[0].Song == nil || d.Songs[0].Song.ID != song || d.Songs[0].Path != to || !d.Songs[0].Song.Playable {
		t.Fatalf("%+v", d.Songs[0])
	}

	// It was the wrong recording: the chosen one takes its place, also in the playlist.
	if c, _, _ := x.do(x.owner, "POST", fmt.Sprintf("/api/v1/requests/songs/%d/wrong", d.Songs[0].ID), m{"on": true}); c != 200 {
		t.Fatal(c)
	}
	if x.mine()[0].Reported != 1 {
		t.Fatal(x.mine()[0])
	}
	x.get(x.owner, "POST", fmt.Sprintf("/api/v1/downloads/%d", d.Songs[0].ID), m{"video": "liveliveliv"}, nil)
	x.until("the other recording", func() bool {
		p := x.detail(x.owner, q.ID).Songs[0]
		return p.State == "got" && p.Song != nil && p.Song.ID != song && !p.Swap && !p.Reported
	})
	x.settle()
	if exists(to) || x.mine()[0].Reported != 0 {
		t.Fatal("the wrong file is still there")
	}
	var p struct{ Items []store.Item }
	x.get(x.owner, "GET", fmt.Sprintf("/api/v1/playlists/%d", q.Playlist), nil, &p)
	if p.Items[0].Song == nil || p.Items[0].Song.ID == song {
		t.Fatalf("%+v", p.Items[0])
	}

	// The owner's own file completes the other one.
	f := filepath.Join(t.TempDir(), "whatever.mp3")
	tone.Write(t, f, 77)
	raw, _ := os.ReadFile(f)
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	part, _ := w.CreateFormFile("file", "whatever.mp3")
	part.Write(raw)
	w.Close()
	if c, a, _ := x.do(x.owner, "POST", fmt.Sprintf("/api/v1/add?song=%d", d.Songs[1].ID), io.Reader(&body), "Content-Type", w.FormDataContentType()); c != 200 {
		t.Fatal(c, string(a))
	}
	x.until("the own file", func() bool { return x.mine()[0].State == "ready" })
	if !exists(filepath.Join(apart, "The Local Train - Odd One.mp3")) {
		l, _ := os.ReadDir(apart)
		t.Fatal(l)
	}
}

// New songs can go to a folder inside the collection. It stays one music folder.
func TestFolderInside(t *testing.T) {
	x := newTube(t)
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"on": true}, nil)
	x.get(x.owner, "POST", "/api/v1/requests", m{"name": "One", "source": "List", "songs": []m{{"title": "Khudi", "artist": "The Local Train", "ms": 1000, "song": "0"}}}, nil)
	x.until("the song", func() bool { return x.mine()[0].Here == 1 })
	was := filepath.Join(x.music, "The Local Train", "Vaaqif", "02 Khudi.mp3")
	if s := x.state(); s.Inside != "" || s.Root != x.music || s.Elsewhere != 0 {
		t.Fatalf("%+v", s)
	}
	for _, bad := range []string{"..", "a/b", `a\b`, ".hidden", "@eaDir", "con"} {
		if c, _, _ := x.do(x.owner, "PUT", "/api/v1/downloads", m{"inside": bad}); c != 400 {
			t.Fatal(bad, c)
		}
	}
	var s fetchState
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"inside": " Downloads "}, &s)
	in := filepath.Join(x.music, "Downloads")
	if s.Inside != "Downloads" || s.Root != in || s.Names != "artist" || s.Tree != "none" || s.Elsewhere != 1 || s.Apart != "" || s.Problem != "" {
		t.Fatalf("%+v", s)
	}
	x.settle()
	song := x.detail(x.owner, x.mine()[0].ID).Songs[0].Song.ID
	x.get(x.owner, "POST", "/api/v1/downloads/move", nil, nil)
	x.until("the move", func() bool { s := x.state(); return !s.Moving.Running && s.Elsewhere == 0 })
	x.settle()
	to := filepath.Join(in, "The Local Train - Khudi.mp3")
	d := x.detail(x.owner, x.mine()[0].ID)
	if !exists(to) || exists(was) || d.Songs[0].Song == nil || d.Songs[0].Song.ID != song || d.Songs[0].Path != to || d.Folder != in {
		t.Fatalf("%+v", d)
	}
	if l, _ := x.s.db.Folders(); len(l) != 1 {
		t.Fatal("it became a music folder of its own", l)
	}

	// The next one goes there too, also when the folder was deleted.
	if err := os.RemoveAll(in); err != nil {
		t.Fatal(err)
	}
	f := filepath.Join(t.TempDir(), "The Local Train - Odd One.mp3")
	tone.Write(t, f, 77)
	raw, _ := os.ReadFile(f)
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	part, _ := w.CreateFormFile("file", filepath.Base(f))
	part.Write(raw)
	w.Close()
	if c, a, _ := x.do(x.owner, "POST", "/api/v1/add", io.Reader(&body), "Content-Type", w.FormDataContentType()); c != 200 {
		t.Fatal(c, string(a))
	}
	if !exists(filepath.Join(in, "The Local Train - Odd One.mp3")) {
		t.Fatal("not in the folder inside")
	}

	x.get(x.owner, "PUT", "/api/v1/downloads", m{"inside": ""}, &s)
	if s.Inside != "" || s.Root != x.music || s.Names != "number" || s.Tree != "album" {
		t.Fatalf("%+v", s)
	}
}

func TestPauseAndStop(t *testing.T) {
	x := newTube(t)
	khudi := m{"title": "Khudi", "artist": "The Local Train", "ms": 1000, "song": "0"}
	begun := make(chan bool, 9)
	sound := x.s.fetching.sound
	x.s.fetching.sound = func(ctx context.Context, video, format, dir string, at func(int)) (string, error) {
		at(43)
		begun <- true
		<-ctx.Done()
		return "", ctx.Err()
	}
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"on": true}, nil)
	var q store.Request
	x.get(x.owner, "POST", "/api/v1/requests", m{"name": "Wanted", "source": "List", "songs": []m{khudi}}, &q)
	<-begun
	if d := x.detail(x.owner, q.ID); d.Songs[0].State != "getting" || d.Songs[0].Percent != 43 || d.Still != "" {
		t.Fatalf("%+v", d)
	}
	at := fmt.Sprintf("/api/v1/requests/%d/", q.ID)
	x.get(x.owner, "POST", at+"pause", m{}, nil)
	x.until("the pause", func() bool { d := x.detail(x.owner, q.ID); return d.Songs[0].State == "waiting" && d.Request.Held })
	if len(begun) != 0 {
		t.Fatal("it went on")
	}
	x.get(x.owner, "POST", at+"continue", m{}, nil)
	<-begun
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"paused": true}, nil)
	x.until("the pause of all", func() bool { s := x.state(); return s.Paused && s.Now == nil && s.Waiting == 1 })
	if d := x.detail(x.owner, q.ID); d.Still != "paused" {
		t.Fatal(d)
	}
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"paused": false}, nil)
	<-begun
	x.get(x.owner, "POST", at+"stop", m{}, nil)
	x.until("the end", func() bool { return x.state().Now == nil && x.mine()[0].State == "ready" && x.mine()[0].Left == 1 })

	// Wanted after all.
	x.until("rest", func() bool { return x.state().Now == nil })
	x.s.fetching.sound = sound
	x.get(x.owner, "POST", fmt.Sprintf("/api/v1/downloads/%d", x.detail(x.owner, q.ID).Songs[0].ID), m{}, nil)
	x.until("the song", func() bool { return x.mine()[0].Here == 1 })
}

func TestPlaylistsThatGrow(t *testing.T) {
	x := newTube(t)
	songs := []string{"One", "Two"}
	broken := false
	sp := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		x.mu.Lock()
		defer x.mu.Unlock()
		if broken {
			w.WriteHeader(500)
			return
		}
		l := []string{}
		for _, s := range songs {
			l = append(l, fmt.Sprintf(`{"title":%q,"subtitle":"Ana","duration":1000,"entityType":"track"}`, s))
		}
		io.WriteString(w, spotifyPage(`{"type":"playlist","name":"Road","title":"Road","trackList":[`+strings.Join(l, ",")+`]}`))
	}))
	defer sp.Close()
	x.s.urls.spotify, x.s.rest = sp.URL, 0
	x.get(x.owner, "PUT", "/api/v1/server", m{"linkSongs": true}, nil)
	link := "https://open.spotify.com/playlist/1111111111111111111111"
	member := x.signin("Mira", "member", x.owner)
	ask := func(who string) (q store.Request) {
		x.get(who, "POST", "/api/v1/requests", m{"name": "Road", "source": "Spotify playlist", "link": link, "playlist": true, "following": true,
			"songs": []m{{"title": "One", "artist": "Ana", "song": "0"}, {"title": "Two", "artist": "Ana", "song": "0"}}}, &q)
		return
	}
	mine, theirs := ask(x.owner), ask(member)
	if mine.Follow != "auto" || theirs.Follow != "ask" {
		t.Fatal(mine.Follow, theirs.Follow)
	}
	if !x.detail(x.owner, mine.ID).CanFollow {
		t.Fatal("cannot follow")
	}
	path := func(q store.Request, what string) string { return fmt.Sprintf("/api/v1/requests/%d/%s", q.ID, what) }
	x.get(x.owner, "POST", path(theirs, "approve"), m{}, nil)
	x.mu.Lock()
	songs = append(songs, "Three")
	x.mu.Unlock()
	var g store.Grown
	if x.get(x.owner, "POST", path(mine, "check"), nil, &g); g != (store.Grown{Coming: 1}) {
		t.Fatal(g)
	}
	if x.get(member, "POST", path(theirs, "check"), nil, &g); g != (store.Grown{Asked: 1}) {
		t.Fatal(g)
	}
	if x.get(x.owner, "POST", path(mine, "check"), nil, &g); g.All() != 0 {
		t.Fatal(g)
	}
	// Nobody else may look, or let songs come by themselves.
	if c, _, _ := x.do(member, "GET", fmt.Sprintf("/api/v1/requests/%d", mine.ID), nil); c != 404 {
		t.Fatal(c)
	}
	if c, _, _ := x.do(member, "POST", path(theirs, "follow"), m{"mode": "auto"}); c != 403 {
		t.Fatal(c)
	}
	if c, _, _ := x.do(member, "POST", path(theirs, "pause"), m{}); c != 403 {
		t.Fatal(c)
	}
	if d := x.detail(member, theirs.ID); d.Songs[2].State != "asked" || !d.Songs[2].Fresh || d.Request.New != 1 {
		t.Fatalf("%+v", d)
	}
	x.get(x.owner, "POST", path(theirs, "approve"), m{}, nil)
	if d := x.detail(member, theirs.ID); d.Request.New != 0 || d.Request.Total != 3 {
		t.Fatalf("%+v", d.Request)
	}
	// It says why when it cannot read the list, and nothing is lost.
	x.mu.Lock()
	broken = true
	x.mu.Unlock()
	if c, _, _ := x.do(x.owner, "POST", path(mine, "check"), nil); c != 502 {
		t.Fatal(c)
	}
	if d := x.detail(x.owner, mine.ID); d.Request.Trouble == "" || d.Request.Total != 3 {
		t.Fatalf("%+v", d.Request)
	}
	x.get(member, "POST", path(theirs, "follow"), m{"mode": ""}, nil)
	if c, _, _ := x.do(member, "POST", path(theirs, "check"), nil); c != 409 {
		t.Fatal(c)
	}
}
