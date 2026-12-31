package api

import (
	"bytes"
	"context"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"grooly/store"
	"grooly/tone"
)

func TestCovers(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	const id = "11111111-2222-3333-4444-55555555555"
	var mu sync.Mutex
	asked, busy, down := []string{}, true, false
	h := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		if down {
			w.WriteHeader(500)
			return
		}
		if !strings.HasPrefix(q.UserAgent(), "Grooly/") {
			t.Error(q.UserAgent())
		}
		if q.URL.Path == "/ws/2/release-group" {
			if busy {
				busy = false
				w.WriteHeader(503)
				return
			}
			asked = append(asked, q.URL.Query().Get("query"))
			w.Write([]byte(`{"release-groups":[
				{"id":"` + id + `1","score":100,"title":"Another Name","primary-type":"Album","artist-credit":[{"name":"Beyoncé","artist":{"name":"Beyoncé"}}]},
				{"id":"` + id + `2","score":90,"title":"Lemonade","primary-type":"Album","first-release-date":"2016-04-23","artist-credit":[{"name":"Somebody Else","artist":{"name":"Somebody Else"}}]},
				{"id":"` + id + `3","score":80,"title":"Lemonade","primary-type":"Single","artist-credit":[{"name":"Beyoncé","artist":{"name":"Beyoncé"}}]},
				{"id":"` + id + `4","score":70,"title":"LEMONADE","primary-type":"Album","first-release-date":"2016-04-23","artist-credit":[{"name":"Beyoncé","artist":{"name":"Beyoncé"}}]},
				{"id":"../../x","score":70,"title":"LEMONADE","artist-credit":[]}]}`))
			return
		}
		switch q.URL.Path {
		case "/release-group/" + id + "4/front-500", "/release-group/" + id + "4/front-250":
			http.Redirect(w, q, "/picture", 307)
		case "/picture":
			p := image.NewRGBA(image.Rect(0, 0, 500, 500))
			for i := range p.Pix {
				p.Pix[i] = 200
			}
			jpeg.Encode(w, p, nil)
		case "/release-group/" + id + "2/front-500":
			http.Redirect(w, q, "http://localhost:1/away", 307)
		default:
			w.WriteHeader(404)
		}
	}))
	defer h.Close()
	r.s.urls.albums, r.s.urls.pictures, r.s.turn.gap = h.URL, h.URL, time.Millisecond

	tone.Write(t, filepath.Join(r.music, "a", "1.mp3"), 1, "Sorry", "Beyonce", "Lemonade [Explicit]", "", "2016", "Beyonce")
	tone.Write(t, filepath.Join(r.music, "b", "2.mp3"), 2, "Other", "Nobody", "Not Known (AND OR)", "", "", "Nobody")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	ready := func() findState {
		t.Helper()
		for range 300 {
			if x := r.s.find.state(); !x.Running {
				return x
			}
			time.Sleep(10 * time.Millisecond)
		}
		t.Fatal("the search did not end")
		return findState{}
	}
	if ready(); len(asked) != 0 {
		t.Fatal("asked online without being told to")
	}
	if c, _, _ := r.do(o, "POST", "/api/v1/covers", nil); c != 409 {
		t.Fatal(c)
	}
	var l []store.Album
	r.get(o, "GET", "/api/v1/albums?by=name", nil, &l)
	if len(l) != 2 || l[0].Artist != "Beyonce" {
		t.Fatal(l)
	}
	cover := func(i int) string { return "/api/v1/albums/" + fmt.Sprint(l[i].ID) + "/cover" }
	if c, _, _ := r.do(o, "GET", cover(0), nil); c != 404 {
		t.Fatal(c)
	}
	r.get(o, "PUT", "/api/v1/server", m{"onlineCovers": true}, nil)
	if x := ready(); x.Found != 1 || x.All != 2 || x.Done != 2 || x.Problem != "" {
		t.Fatalf("%+v", x)
	}
	if len(asked) != 2 || asked[0] != "releasegroup:(lemonade) AND artist:(beyonce)" || asked[1] != "releasegroup:(not known) AND artist:(nobody)" {
		t.Fatal(asked)
	}
	c, b, head := r.do(o, "GET", cover(0), nil)
	if p, _, err := image.DecodeConfig(bytes.NewReader(b)); c != 200 || err != nil || p.Width != 320 {
		t.Fatal(c, err)
	}
	r.s.find.start(false)
	if x := ready(); x.All != 0 || len(asked) != 2 {
		t.Fatal("asked for the same album again", asked)
	}
	r.get(o, "POST", "/api/v1/covers", nil, nil)
	if x := ready(); x.All != 1 || len(asked) != 3 {
		t.Fatal(x, asked)
	}

	// By hand
	var rs []Release
	r.get(o, "GET", "/api/v1/covers?album=Lemonade&artist=Beyonce", nil, &rs)
	if len(rs) != 4 || rs[3].Year != 2016 || rs[3].Artist != "Beyoncé" {
		t.Fatal(rs)
	}
	if c, _, _ := r.do(o, "GET", "/api/v1/covers/"+id+"4", nil); c != 200 {
		t.Fatal(c)
	}
	for _, x := range []string{id + "1", "..%2f..%2fx"} {
		if c, _, _ := r.do(o, "GET", "/api/v1/covers/"+x, nil); c != 404 {
			t.Fatal(x, c)
		}
	}
	if c, _, _ := r.do(o, "PUT", cover(1)+"?from="+id+"2", nil); c != 502 {
		t.Fatal("followed a link to another address", c)
	}
	r.get(o, "PUT", cover(1)+"?from="+id+"4", nil, nil)
	if c, _, _ := r.do(o, "GET", cover(1), nil); c != 200 {
		t.Fatal(c)
	}
	red := image.NewRGBA(image.Rect(0, 0, 40, 40))
	for x := range 40 {
		for y := range 40 {
			red.Set(x, y, color.RGBA{255, 0, 0, 255})
		}
	}
	var pic bytes.Buffer
	png.Encode(&pic, red)
	if c, _, _ := r.do(o, "PUT", cover(0), strings.NewReader("no picture")); c != 400 {
		t.Fatal(c)
	}
	if c, _, _ := r.do(o, "PUT", "/api/v1/albums/999/cover", bytes.NewReader(pic.Bytes())); c != 404 {
		t.Fatal(c)
	}
	r.get(o, "PUT", cover(0), bytes.NewReader(pic.Bytes()), nil)
	c, b, h2 := r.do(o, "GET", cover(0), nil)
	if p, _, err := image.Decode(bytes.NewReader(b)); c != 200 || err != nil || p.Bounds().Dx() != 40 || h2.Get("ETag") == head.Get("ETag") {
		t.Fatal(c, err)
	}
	r.get(o, "DELETE", cover(0), nil, nil)
	if c, _, _ := r.do(o, "GET", cover(0), nil); c != 404 {
		t.Fatal("a removed cover is still shown", c)
	}
	r.get(o, "POST", "/api/v1/covers", nil, nil)
	if x := ready(); x.All != 0 {
		t.Fatal("looked for a cover the owner removed", x)
	}
	var tidy struct{ Found, Bare []store.Album }
	r.get(o, "GET", "/api/v1/tidy", nil, &tidy)
	if len(tidy.Found)+len(tidy.Bare) != 0 {
		t.Fatal(tidy)
	}

	// A database that is down leaves nothing marked, so these albums are tried again.
	for i := range 4 {
		tone.Write(t, filepath.Join(r.music, "c"+fmt.Sprint(int64(i)), "x.mp3"), byte(20+i), "T"+fmt.Sprint(int64(i)), "Q", "Album number "+fmt.Sprint(int64(i)), "", "", "Q")
	}
	mu.Lock()
	down = true
	mu.Unlock()
	r.get(o, "POST", "/api/v1/scan", nil, nil)
	r.settle()
	if x := ready(); x.All != 4 || x.Found != 0 || x.Problem == "" || x.Done != 2 {
		t.Fatalf("%+v", x)
	}
	if n, _ := r.s.db.Artless(0); len(n) != 4 {
		t.Fatal(len(n))
	}
}

func TestOnlySureCovers(t *testing.T) {
	x := func(title, artist string, year int, more ...string) Release {
		return Release{Title: title, Year: year, Kind: "Album", more: more, names: []string{store.Norm(artist)}}
	}
	for _, c := range []struct {
		al   store.Album
		r    Release
		want bool
	}{
		{store.Album{Name: "Reckless (Deluxe)", Artist: "Bryan Adams"}, x("Reckless", "Bryan Adams", 1984), true},
		{store.Album{Name: "Reckless", Artist: "Bryan Adams/Tina Turner"}, x("Reckless", "Bryan Adams", 1984), true},
		{store.Album{Name: "Reckless", Artist: "Bryan Adams"}, x("Reckless 2", "Bryan Adams", 1984), false},
		{store.Album{Name: "18 till I die", Artist: "Bryan Adams"}, x("18 til I Die", "Bryan Adams", 1996), true},
		{store.Album{Name: "Greatest Hits", Artist: "Queen"}, x("Greatest Hits", "ABBA", 1981), false},
		{store.Album{Name: "Titanic", Artist: "Various Artists", Year: 1997}, x("Titanic", "James Horner", 1997, "Soundtrack"), true},
		{store.Album{Name: "Titanic", Artist: "Various Artists", Year: 1997}, x("Titanic", "James Horner", 1953, "Soundtrack"), false},
		{store.Album{Name: "Hip Hop", Artist: "Various Artists"}, x("Hip Hop", "Various Artists", 2001), false},
		{store.Album{Name: "???", Artist: "Queen"}, x("!!!", "Queen", 2001), false},
	} {
		if got := len(sure(c.al, []Release{c.r})) == 1; got != c.want {
			t.Errorf("%+v %+v: %v", c.al, c.r, got)
		}
	}
}

func TestPeopleGoFirst(t *testing.T) {
	q := turn{gap: 30 * time.Millisecond, last: time.Now()}
	var mu sync.Mutex
	var order []string
	var all sync.WaitGroup
	ask := func(who string, c context.Context) {
		all.Add(1)
		go func() {
			defer all.Done()
			if err := q.wait(c); err != nil {
				t.Error(err)
			}
			mu.Lock()
			order = append(order, who)
			mu.Unlock()
		}()
	}
	for range 4 {
		ask("grooly", context.Background())
	}
	time.Sleep(5 * time.Millisecond)
	ask("person", watched(context.Background()))
	all.Wait()
	if i := slices.Index(order, "person"); i > 1 {
		t.Errorf("a person waited behind %d lookups: %v", i, order)
	}
	off, stop := context.WithCancel(context.Background())
	stop()
	q.people.Add(1)
	if q.wait(off) == nil {
		t.Error("a stopped lookup went on")
	}
	q.people.Add(-1)
}
