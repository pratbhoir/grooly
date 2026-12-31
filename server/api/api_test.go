package api

import (
	"bytes"
	"context"
	"encoding/json"
	"image"
	"image/png"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
	"time"

	"go.senan.xyz/taglib"

	"grooly/store"
	"grooly/tone"
)

type rig struct {
	t     *testing.T
	s     *Server
	u     string
	music string
}

func newRig(t *testing.T) *rig {
	d := t.TempDir()
	db, err := store.Open(filepath.Join(d, "grooly.db"))
	if err != nil {
		t.Fatal(err)
	}
	s := New(db, d, fstest.MapFS{"index.html": {Data: []byte("<title>page</title>")}, "assets/a.js": {Data: []byte("x")}})
	h := httptest.NewServer(s.Handler())
	t.Cleanup(func() { h.Close(); s.Stop(); db.Close() })
	r := &rig{t, s, h.URL, filepath.Join(d, "music")}
	os.MkdirAll(r.music, 0o755)
	return r
}

func (r *rig) do(token, method, path string, body any, head ...string) (int, []byte, http.Header) {
	r.t.Helper()
	var b io.Reader
	if x, ok := body.(io.Reader); ok {
		b = x
	} else if body != nil {
		j, _ := json.Marshal(body)
		b = bytes.NewReader(j)
	}
	q, _ := http.NewRequest(method, r.u+path, b)
	if token != "" {
		q.Header.Set("Authorization", "Bearer "+token)
	}
	for i := 0; i+1 < len(head); i += 2 {
		q.Header.Set(head[i], head[i+1])
	}
	a, err := http.DefaultClient.Do(q)
	if err != nil {
		r.t.Fatal(err)
	}
	defer a.Body.Close()
	out, _ := io.ReadAll(a.Body)
	return a.StatusCode, out, a.Header
}

func (r *rig) get(token, method, path string, body, into any) {
	r.t.Helper()
	c, b, _ := r.do(token, method, path, body)
	if c != 200 {
		r.t.Fatalf("%s %s: %d %s", method, path, c, b)
	}
	if into != nil {
		if err := json.Unmarshal(b, into); err != nil {
			r.t.Fatal(err)
		}
	}
}

func (r *rig) signin(name, role, owner string) string {
	r.t.Helper()
	var a struct{ Token string }
	if role == "owner" {
		r.get("", "POST", "/api/v1/setup", m{"name": name, "password": "long enough"}, &a)
		// On at first. Tests switch on what they need, and none may reach the internet.
		for _, k := range []string{"linkSongs", "download"} {
			if r.s.db.Setting(k) != "1" {
				r.t.Fatal("not on at first: ", k)
			}
			if err := r.s.db.Set(k, ""); err != nil {
				r.t.Fatal(err)
			}
		}
		return a.Token
	}
	r.get(owner, "POST", "/api/v1/users", m{"name": name, "password": "long enough", "role": role}, nil)
	r.get("", "POST", "/api/v1/signin", m{"name": name, "password": "long enough"}, &a)
	return a.Token
}

func (r *rig) settle() {
	r.t.Helper()
	for range 200 {
		if !r.s.scan.state().Running {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	r.t.Fatal("the scan did not end")
}

func TestWhoMayDoWhat(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	mem, kid, guest := r.signin("Mem", "member", o), r.signin("Kid", "child", o), r.signin("Guest", "guest", o)
	type row struct {
		method, path string
		none         int
		g, k, m      bool // guest, child, member allowed
	}
	for _, x := range []row{
		{"GET", "/songs", 401, true, true, true}, {"GET", "/albums", 401, true, true, true}, {"GET", "/search?q=a", 401, true, true, true}, {"GET", "/browse", 401, true, true, true},
		{"GET", "/autos", 401, true, true, true}, {"GET", "/cast", 401, true, true, true}, {"POST", "/speakers", 401, false, false, false}, {"DELETE", "/speakers/x", 401, false, false, false}, {"GET", "/devices", 401, true, true, true},
		{"GET", "/history", 401, false, true, true}, {"GET", "/stats?period=week", 401, false, true, true}, {"GET", "/playlists", 401, false, true, true}, {"GET", "/requests/mine", 401, false, true, true}, {"POST", "/requests/delete", 401, false, true, true}, {"POST", "/requests/undelete", 401, false, true, true}, {"DELETE", "/requests/1", 401, false, true, true},
		{"DELETE", "/history", 401, false, true, true},
		{"GET", "/home", 401, true, true, true}, {"PUT", "/tips/bring", 401, false, true, true}, {"DELETE", "/tips/bring", 401, false, true, true}, {"POST", "/artists/likes", 401, false, true, true}, {"GET", "/songs?by=random", 401, true, true, true}, {"GET", "/artists?q=a", 401, true, true, true},
		{"GET", "/users", 401, false, false, false}, {"GET", "/server", 401, false, false, false}, {"GET", "/requests", 401, false, false, false}, {"GET", "/folders", 401, false, false, false},
		{"GET", "/disk", 401, false, false, false}, {"GET", "/backup", 401, false, false, false}, {"POST", "/scan", 401, false, false, false}, {"GET", "/tidy", 401, false, false, false}, {"POST", "/covers", 401, false, false, false}, {"DELETE", "/covers", 401, false, false, false}, {"PUT", "/albums/1/cover", 401, false, false, false}, {"DELETE", "/albums/1/cover", 401, false, false, false}, {"POST", "/joins", 401, false, false, false}, {"DELETE", "/joins/1", 401, false, false, false}, {"POST", "/apart", 401, false, false, false}, {"POST", "/add", 401, false, false, false},
		{"POST", "/requests/1/approve", 401, false, false, false}, {"GET", "/requests/waiting", 401, false, false, false}, {"GET", "/downloads", 401, false, false, false}, {"PUT", "/downloads", 401, false, false, false}, {"POST", "/downloads/1", 401, false, false, false}, {"DELETE", "/downloads/1", 401, false, false, false}, {"GET", "/downloads/1/offers", 401, false, false, false}, {"POST", "/downloads/update", 401, false, false, false}, {"POST", "/downloads/again", 401, false, false, false}, {"GET", "/names", 401, false, false, false}, {"POST", "/names", 401, false, false, false}, {"POST", "/details", 401, false, false, false}, {"POST", "/details/reset", 401, false, false, false}, {"POST", "/changes/1/undo", 401, false, false, false}, {"GET", "/found", 401, false, false, false}, {"POST", "/found/take", 401, false, false, false}, {"POST", "/found/sure", 401, false, false, false}, {"POST", "/found/run", 401, false, false, false}, {"POST", "/found/ask", 401, false, false, false}, {"POST", "/found/pass", 401, false, false, false}, {"POST", "/found/1/search", 401, false, false, false}, {"GET", "/found/1/words", 401, false, false, false}, {"POST", "/songs/reread", 401, false, false, false}, {"GET", "/problems", 401, false, false, false}, {"POST", "/found/all", 401, false, false, false}, {"GET", "/found/1/cover", 401, false, false, false}, {"POST", "/firstrun", 401, false, false, false}, {"POST", "/firstrun/folder", 401, false, false, false}, {"DELETE", "/users/1", 401, false, false, false}, {"PUT", "/server", 401, false, false, false}, {"POST", "/users/1/password", 401, false, false, false},
	} {
		for _, w := range []struct {
			who, token string
			ok         bool
		}{{"guest", guest, x.g}, {"child", kid, x.k}, {"member", mem, x.m}} {
			c, _, _ := r.do(w.token, x.method, "/api/v1"+x.path, m{})
			if (c == 403) == w.ok || c >= 500 {
				t.Errorf("%s %s as %s gave %d", x.method, x.path, w.who, c)
			}
		}
		if c, _, _ := r.do("", x.method, "/api/v1"+x.path, m{}); c != x.none {
			t.Errorf("%s %s without signing in gave %d", x.method, x.path, c)
		}
		if c, _, _ := r.do("made up", x.method, "/api/v1"+x.path, m{}); c != x.none {
			t.Errorf("%s %s with a made-up token gave %d", x.method, x.path, c)
		}
	}
}

func TestSetupAndSignIn(t *testing.T) {
	r := newRig(t)
	proxy := []string{"X-Forwarded-For", "10.0.0.9"}
	if c, _, _ := r.do("", "POST", "/api/v1/setup", m{"name": "Eve", "password": "long enough", "code": "guess"}, proxy...); c != 403 {
		t.Fatal("another computer could take the server", c)
	}
	if c, _, _ := r.do("", "POST", "/api/v1/setup", m{"name": "Owner", "password": "long enough", "code": strings.ToLower(r.s.SetupCode)}, proxy...); c != 200 {
		t.Fatal("the setup code does not work", c)
	}
	if c, _, _ := r.do("", "POST", "/api/v1/setup", m{"name": "Eve", "password": "long enough"}); c != 409 {
		t.Fatal(c)
	}
	c, _, h := r.do("", "POST", "/api/v1/signin", m{"name": "owner", "password": "long enough"})
	if k := h.Get("Set-Cookie"); c != 200 || !strings.Contains(k, "HttpOnly") || !strings.Contains(k, "SameSite=Lax") {
		t.Fatal(c, k)
	}
	key := strings.Split(h.Get("Set-Cookie"), ";")[0]
	if c, _, _ := r.do("", "POST", "/api/v1/signout", m{}, "Cookie", key, "Sec-Fetch-Site", "cross-site"); c != 403 {
		t.Error("another website can act for a signed-in person", c)
	}
	if c, _, _ := r.do("", "GET", "/api/v1/users", nil, "Cookie", key); c != 200 {
		t.Error("the cookie does not work", c)
	}
	for range 5 {
		r.do("", "POST", "/api/v1/signin", m{"name": "owner", "password": "wrong"})
	}
	if c, _, _ := r.do("", "POST", "/api/v1/signin", m{"name": "owner", "password": "long enough"}); c != 429 {
		t.Error("passwords can be guessed without end", c)
	}
}

func TestPagesAndErrors(t *testing.T) {
	r := newRig(t)
	for p, want := range map[string]int{"/": 200, "/album/12": 200, "/assets/a.js": 200, "/assets/none.js": 404, "/api/v1/none": 404, "/../grooly.db": 200} {
		c, b, h := r.do("", "GET", p, nil)
		if c != want || h.Get("Content-Security-Policy") == "" || strings.Contains(string(b), "SQLite") {
			t.Error(p, c, string(b))
		}
	}
}

func TestMusic(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	p := filepath.Join(r.music, "a", "x.mp3")
	tone.Write(t, p, 1, "Alpha", "X", "Y")
	var pic bytes.Buffer
	png.Encode(&pic, image.NewRGBA(image.Rect(0, 0, 500, 400)))
	if err := taglib.WriteImage(p, pic.Bytes()); err != nil {
		t.Fatal(err)
	}
	os.WriteFile(filepath.Join(r.music, "a", "x.lrc"), []byte("[00:01.00]Hello\n[00:02.00]World"), 0o644)
	tone.Write(t, filepath.Join(r.music, "b", "y.mp3"), 2, "Beta", "X", "Z")
	os.WriteFile(filepath.Join(r.music, "b", "folder.jpg"), []byte("not a picture"), 0o644)
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	var found struct{ Songs []store.Song }
	r.get(o, "GET", "/api/v1/search?q=alpha", nil, &found)
	x := found.Songs[0]
	id := json.Number(itoa(x.ID)).String()
	want, _ := os.ReadFile(p)
	if c, b, h := r.do(o, "GET", "/api/v1/songs/"+id+"/audio", nil); c != 200 || !bytes.Equal(b, want) || h.Get("Content-Type") != "audio/mpeg" {
		t.Fatal(c, len(b), h)
	}
	if c, b, _ := r.do(o, "GET", "/api/v1/songs/"+id+"/audio", nil, "Range", "bytes=1000-1999"); c != 206 || !bytes.Equal(b, want[1000:2000]) {
		t.Fatal("seeking failed", c, len(b))
	}
	for _, bad := range []string{"1", "abc", "..%2f..%2fx"} {
		if c, _, _ := r.do(o, "GET", "/api/v1/songs/"+bad+"/audio", nil); c != 404 {
			t.Error(bad, c)
		}
	}
	for range 2 { // made, then kept
		c, b, _ := r.do(o, "GET", "/api/v1/albums/"+itoa(x.AlbumID)+"/cover?size=96", nil)
		if i, _, err := image.Decode(bytes.NewReader(b)); c != 200 || err != nil || i.Bounds().Dx() != 96 || i.Bounds().Dy() != 96 {
			t.Fatal("cover", c, err)
		}
	}
	r.get(o, "GET", "/api/v1/search?q=beta", nil, &found)
	for range 2 {
		if c, _, _ := r.do(o, "GET", "/api/v1/albums/"+itoa(found.Songs[0].AlbumID)+"/cover", nil); c != 404 {
			t.Error("a damaged cover", c)
		}
	}
	var ly struct {
		Text  string
		Timed bool
	}
	r.get(o, "GET", "/api/v1/songs/"+id+"/lyrics", nil, &ly)
	if !ly.Timed || !strings.Contains(ly.Text, "World") {
		t.Error(ly)
	}
	c, b, _ := r.do(o, "GET", "/api/v1/backup", nil)
	if c != 200 || !bytes.HasPrefix(b, []byte("SQLite format 3")) {
		t.Error("backup", c)
	}
	var left []string
	for range 1000 {
		if left, _ = filepath.Glob(filepath.Join(r.s.Data, "backup-*")); len(left) == 0 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if len(left) > 0 {
		t.Error("the backup was left behind", left)
	}
}

func TestLeftBackups(t *testing.T) {
	d := t.TempDir()
	for _, n := range []string{"backup-20261230-041201.152.db", "backup-mine.db", "grooly.db", "grooly-2026-12-30.db"} {
		os.WriteFile(filepath.Join(d, n), nil, 0o600)
	}
	leftBackups(d)
	l, _ := filepath.Glob(filepath.Join(d, "*"))
	if len(l) != 3 || exists(filepath.Join(d, "backup-20261230-041201.152.db")) {
		t.Error(l)
	}
}

func itoa(n int64) string { b, _ := json.Marshal(n); return string(b) }

func (r *rig) send(token string, files map[string][]byte) (out []added) {
	r.t.Helper()
	var b bytes.Buffer
	w := multipart.NewWriter(&b)
	for n, d := range files {
		f, _ := w.CreateFormFile("file", n)
		f.Write(d)
	}
	w.Close()
	c, a, _ := r.do(token, "POST", "/api/v1/add", io.Reader(&b), "Content-Type", w.FormDataContentType())
	if c != 200 {
		r.t.Fatal(c, string(a))
	}
	json.Unmarshal(a, &out)
	return
}

func spotifyPage(entity string) string {
	return `<html><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":` + entity + `}}}}}</script></html>`
}

func TestLinksToSongs(t *testing.T) {
	r := newRig(t)
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		u := q.URL.Query().Get("url")
		switch {
		case strings.HasPrefix(q.URL.Path, "/youtubei/"):
			http.Error(w, "not now", 503)
		case strings.HasSuffix(q.URL.Path, "/playlistItems"):
			if q.URL.Query().Get("key") != "good" {
				http.Error(w, "no", 403)
			} else if q.URL.Query().Get("pageToken") == "" {
				io.WriteString(w, `{"nextPageToken":"2","items":[{"snippet":{"title":"In The End","videoOwnerChannelTitle":"Linkin Park - Topic"}},{"snippet":{"title":"Private video"}}]}`)
			} else {
				io.WriteString(w, `{"items":[{"snippet":{"title":"New One (Official Video)","videoOwnerChannelTitle":"Someone"}}]}`)
			}
		case q.URL.Path == "/embed/track/06zJUeKU5KFy50Cho6pDcr":
			io.WriteString(w, spotifyPage(`{"type":"track","name":"In The End","duration":2000,"artists":[{"name":"Linkin Park"},{"name":"Guest"}]}`))
		case q.URL.Path == "/embed/album/4aawyAB9vmqN3uQ7FjRGTy":
			io.WriteString(w, spotifyPage(`{"type":"album","name":"Two","subtitle":"Linkin Park","visualIdentity":{"image":[{"url":"https://i.scdn.co/image/small","maxWidth":64},{"url":"https://i.scdn.co/image/large","maxWidth":640}]},"trackList":[{"title":"In The End","subtitle":"Linkin Park,\u00a0Guest","duration":1000,"entityType":"track"},{"title":"Talk","subtitle":"Someone","entityType":"episode"},{"title":"Other","subtitle":"Someone","duration":3000,"entityType":"track"}]}`))
		case q.URL.Path == "/embed/playlist/1111111111111111111111":
			one := `{"title":"Other","subtitle":"Someone","entityType":"track"}`
			io.WriteString(w, spotifyPage(`{"type":"playlist","name":"Long","trackList":[`+strings.Repeat(one+",", 99)+one+`]}`))
		case strings.HasPrefix(q.URL.Path, "/embed/"): // the page has changed
			io.WriteString(w, spotifyPage(`{}`))
		case strings.Contains(u, "watch"):
			io.WriteString(w, `{"title":"In The End [Official HD Music Video] - Linkin Park","author_name":"Linkin Park"}`)
		case strings.Contains(u, "playlist?list"):
			io.WriteString(w, `{"title":"Party Songs","author_name":"Me"}`)
		case strings.Contains(u, "/track/"):
			io.WriteString(w, `{"title":"In The End"}`)
		case strings.Contains(u, "/playlist/"):
			io.WriteString(w, `{"title":"Radio"}`)
		default:
			http.NotFound(w, q)
		}
	}))
	defer fake.Close()
	r.s.urls = services{fake.URL, fake.URL, fake.URL, fake.URL, "", "", "", "", "", fake.URL}
	o := r.signin("Owner", "owner", "")
	u := r.signin("U", "member", o)
	tone.Write(t, filepath.Join(r.music, "x.mp3"), 1, "In the End", "Linkin Park", "Hybrid Theory")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	look := func(text string) (l looked) {
		t.Helper()
		r.get(u, "POST", "/api/v1/requests/look", m{"text": text}, &l)
		return
	}
	list := "https://youtube.com/playlist?list=PLcw4uXTGSF4BqFIAoibzJ6hpvHnScjGhn&si=x"
	if l := look("https://youtu.be/eVTXPUF4Oz4?si=x"); len(l.Songs) != 1 || l.Songs[0].State != "have" || l.Source != "YouTube song" {
		t.Errorf("%+v", l)
	}
	if l := look("https://open.spotify.com/track/06zJUeKU5KFy50Cho6pDcr?si=x"); len(l.Songs) != 1 || l.Songs[0].State != "choose" || len(l.Notes) != 1 {
		t.Errorf("%+v", l)
	}
	if l := look("https://open.spotify.com/playlist/37i9dQZF1E4y0CRDTWps4P"); l.Name != "Radio" || len(l.Songs) != 0 || len(l.Notes) != 1 {
		t.Errorf("%+v", l)
	}
	r.get(o, "PUT", "/api/v1/server", m{"linkSongs": true}, nil)
	if l := look("https://open.spotify.com/track/06zJUeKU5KFy50Cho6pDcr"); len(l.Songs) != 1 || l.Songs[0].State != "have" || l.Songs[0].Artist != "Linkin Park, Guest" || len(l.Notes) != 0 || l.Source != "Spotify song" {
		t.Errorf("%+v", l)
	}
	if l := look("https://open.spotify.com/album/4aawyAB9vmqN3uQ7FjRGTy"); l.Name != "Two" || l.By != "Linkin Park" || l.Picture != "https://i.scdn.co/image/large" || l.Kind != "album" || l.Source != "Spotify album" || len(l.Notes) != 0 || len(l.Songs) != 2 ||
		l.Songs[0].State != "have" || l.Songs[0].Artist != "Linkin Park, Guest" || l.Songs[1].State != "need" || l.Songs[1].Ms != 3000 {
		t.Errorf("%+v", l)
	}
	if l := look("https://open.spotify.com/playlist/1111111111111111111111"); l.Source != "Spotify playlist" || len(l.Songs) != 100 || len(l.Notes) != 1 {
		t.Errorf("%+v", l)
	}
	if l := look("https://open.spotify.com/playlist/37i9dQZF1E4y0CRDTWps4P"); l.Name != "Radio" || len(l.Songs) != 0 || len(l.Notes) != 1 {
		t.Errorf("%+v", l) // as before when Spotify's page cannot be read
	}
	if l := look(list); l.Name != "Party Songs" || len(l.Songs) != 0 || len(l.Notes) != 1 {
		t.Errorf("%+v", l)
	}
	r.get(o, "PUT", "/api/v1/server", m{"googleKey": "good"}, nil)
	if _, b, _ := r.do(o, "GET", "/api/v1/server", nil); strings.Contains(string(b), "good") {
		t.Error("the key is shown")
	}
	l := look(list)
	if len(l.Songs) != 2 || l.Songs[0].State != "have" || l.Songs[1].State != "need" || l.Songs[1].Title != "New One" {
		t.Fatalf("%+v", l)
	}
	for _, x := range []string{"http://127.0.0.1/x", "https://example.com/a", "", "file:///etc/passwd\nhttps://evil.example/"} {
		if c, _, _ := r.do(u, "POST", "/api/v1/requests/look", m{"text": x}); c != 400 {
			t.Error(x, c)
		}
	}

	// The whole way: ask, approve, add the file, ready.
	var q store.Request
	var songs []store.Want
	for _, x := range l.Songs {
		songs = append(songs, x.Want)
	}
	r.get(u, "POST", "/api/v1/requests", m{"name": l.Name, "source": l.Source, "link": l.Link, "songs": songs, "playlist": true}, &q)
	if q.State != "asked" {
		t.Fatalf("%+v", q)
	}
	r.get(o, "POST", "/api/v1/requests/"+itoa(q.ID)+"/approve", m{}, nil)
	got := r.send(o, map[string][]byte{"Someone - New One.mp3": tone.Bytes(5)})
	if len(got) != 1 || got[0].Error != "" || got[0].By != "Someone" {
		t.Fatalf("%+v", got)
	}
	r.settle()
	var mine []store.Request
	r.get(u, "GET", "/api/v1/requests/mine", nil, &mine)
	if mine[0].State != "ready" {
		t.Errorf("%+v", mine[0])
	}
}

func TestAddingFiles(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	evil := tone.Bytes(1)
	p := filepath.Join(t.TempDir(), "t.mp3")
	os.WriteFile(p, evil, 0o644)
	tone.Tag(t, p, "../../up", "..", "CON", "", "", "..\\..\\x")
	evil, _ = os.ReadFile(p)
	for range 2 {
		for _, g := range r.send(o, map[string][]byte{"../../../e.mp3": evil}) {
			if g.Error != "" {
				t.Error(g)
			}
		}
	}
	for _, g := range r.send(o, map[string][]byte{"x.exe": {1}, "x.mp3": []byte("not music"), "y.mp3": nil}) {
		if g.Error == "" {
			t.Error("accepted", g)
		}
	}
	r.settle()
	n := 0
	filepath.WalkDir(filepath.Dir(r.music), func(p string, d os.DirEntry, _ error) error {
		if strings.HasSuffix(p, ".mp3") {
			n++
			if !strings.HasPrefix(p, r.music) || strings.HasPrefix(d.Name(), ".") {
				t.Error("in the wrong place", p)
			}
		}
		return nil
	})
	if n != 2 {
		t.Error("expected both copies, found", n)
	}
}

func TestSongList(t *testing.T) {
	for in, want := range map[string]string{
		"1. Adele - Hello\n\nSkyfall":                                                      "Adele/Hello /Skyfall",
		"#EXTM3U\n#EXTINF:215,Adele - Hello\nfile.mp3\n":                                   "Adele/Hello",
		"Track Name,Artist Name(s),Track Duration (ms)\n\"Hello, You\",Adele,215000\n,,\n": "Adele/Hello, You",
		"Hello, World\nCome, Go":                                                           "/Hello, World /Come, Go",
	} {
		var got []string
		for _, w := range songList(in) {
			got = append(got, w.Artist+"/"+w.Title)
		}
		if strings.Join(got, " ") != want {
			t.Errorf("%q: %q", in, got)
		}
	}
	if songList("#EXTM3U\n#EXTINF:215,A - B")[0].Ms != 215000 {
		t.Error("length lost")
	}
}

func TestStopDuringScan(t *testing.T) {
	r := newRig(t)
	for i := range 40 {
		tone.Write(t, filepath.Join(r.music, string(rune('a'+i%26))+itoa(int64(i))+".mp3"), byte(i), "T"+itoa(int64(i)), "A", "B")
	}
	if err := r.s.db.AddFolder(r.music, ""); err != nil {
		t.Fatal(err)
	}
	ctx, stop := context.WithCancel(context.Background())
	end := make(chan struct{})
	go func() { r.s.Keep(ctx); close(end) }()
	time.Sleep(10 * time.Millisecond)
	stop()
	select {
	case <-end:
	case <-time.After(10 * time.Second):
		t.Fatal("the server did not stop")
	}
}

func TestPairing(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	kid := r.signin("Kid", "child", o)
	var p struct {
		Addresses []struct{ Address, QR string }
		Seconds   int
	}
	show := func(token string) string {
		r.get(token, "POST", "/api/v1/pair", m{"address": "http://192.168.1.20:1971"}, &p)
		if len(p.Addresses) != 1 || p.Addresses[0].Address != "http://192.168.1.20:1971" || !strings.HasPrefix(p.Addresses[0].QR, "M") {
			t.Fatal(p)
		}
		for c, x := range r.s.pairs.l {
			if x.token == token {
				return c
			}
		}
		t.Fatal("no code")
		return ""
	}
	use := func(code string) (int, string) {
		c, b, _ := r.do("", "POST", "/api/v1/pair/use", m{"code": code}, "User-Agent", "Grooly/1.9")
		var a struct{ Token string }
		json.Unmarshal(b, &a)
		return c, a.Token
	}
	old := show(kid)
	code := show(kid)
	if c, _ := use(old); c != 403 {
		t.Fatal("a replaced code still works", c)
	}
	c, phone := use(code)
	if c != 200 {
		t.Fatal(c)
	}
	var h struct{ User store.User }
	r.get(phone, "GET", "/api/v1/hello", nil, &h)
	if h.User.Name != "Kid" || h.User.Role != "child" {
		t.Fatal("signed in as someone else", h)
	}
	var d []store.Device
	r.get(kid, "GET", "/api/v1/devices", nil, &d)
	if len(d) != 2 || d[0].Name != "Grooly app on Android" {
		t.Fatal(d)
	}
	if c, _ := use(code); c != 403 {
		t.Fatal("a code worked twice", c)
	}
	code = show(kid)
	r.get(kid, "POST", "/api/v1/signout", nil, nil)
	if c, _ := use(code); c != 403 {
		t.Fatal("a code outlived the sign-in that showed it", c)
	}
	code = show(o)
	x := r.s.pairs.l[code]
	x.until = time.Now().Add(-time.Second)
	r.s.pairs.l[code] = x
	if c, _ := use(code); c != 403 {
		t.Fatal("an old code works", c)
	}
	if c, _, _ := r.do("", "POST", "/api/v1/pair", m{"address": "http://a"}); c != 401 {
		t.Fatal("a stranger got a code", c)
	}
	for range 12 {
		use("guess")
	}
	if c, _ := use(show(o)); c != 429 {
		t.Fatal("guessing is not slowed down", c)
	}
	r.get(o, "POST", "/api/v1/pair", m{"address": "http://localhost:1971"}, &p)
	for _, a := range p.Addresses {
		if strings.Contains(a.Address, "127.") || !strings.HasSuffix(a.Address, ":1971") {
			t.Fatal(a.Address)
		}
	}
}

func TestAddressForPhones(t *testing.T) {
	for _, x := range []struct {
		seen, set string
		container bool
		want      string
	}{
		{"http://192.168.1.20:1971", "", true, "http://192.168.1.20:1971"},
		{"http://192.168.1.20:1971", "https://music.example", true, "http://192.168.1.20:1971"},
		{"http://localhost:1971", "https://music.example/", true, "https://music.example"},
		{"http://127.0.0.1:1971", "http://192.168.1.20:8080", false, "http://192.168.1.20:8080"},
		{"http://localhost:1971", "", true, ""}, // the container's own address would lead nowhere
	} {
		u, _ := url.Parse(x.seen)
		if got := strings.Join(reach(u, x.set, x.container), " "); got != x.want {
			t.Errorf("%+v: %q", x, got)
		}
	}
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	t.Setenv("GROOLY_CONTAINER", "1")
	if c, b, _ := r.do(o, "POST", "/api/v1/pair", m{"address": "http://localhost:1971"}); c != 409 || !strings.Contains(string(b), "network address") {
		t.Fatal(c, string(b))
	}
}
