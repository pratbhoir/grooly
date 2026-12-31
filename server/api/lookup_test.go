package api

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"grooly/store"
	"grooly/tone"
)

type lookupState struct {
	On     bool
	Run    findState
	Health store.Health
	Songs  []store.Review
}

// musicServices pretends to be MusicBrainz, the lyrics database and Apple.
func musicServices(asked *[]string, down *bool) *httptest.Server {
	var mu sync.Mutex // two services may be asked at once
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		v := q.URL.Query()
		text := v.Get("query") + v.Get("track_name") + v.Get("q") + v.Get("term")
		mu.Lock()
		*asked = append(*asked, q.URL.Path+" "+text)
		mu.Unlock()
		if *down {
			http.Error(w, "busy", 500)
			return
		}
		has := func(s string) bool { return strings.Contains(strings.ToLower(text), s) }
		type rec struct {
			title, artist, album, year string
		}
		var l []rec
		switch {
		case has("morning rain"):
			l = []rec{{"Morning Rain", "Sam Lee", "Hill Station", "2001"}}
		case has("night train"):
			l = []rec{{"Night Train", "Ann Roy", "Far Away", "1999"}}
		case has("cold river"):
			l = []rec{{"Cold River", "Jo Fern", "Valley", "2015"}}
		case has("paper boats"):
			l = []rec{{"Paper Boats", "Mira Das", "Monsoon", "2010"}}
		}
		switch {
		case strings.HasSuffix(q.URL.Path, "/recording"):
			var out []any
			for _, x := range l {
				out = append(out, m{"title": x.title, "length": 5200, "artist-credit": []any{m{"name": x.artist}},
					"releases": []any{m{"title": x.album, "date": x.year, "status": "Official", "release-group": m{"primary-type": "Album"}}}})
			}
			json.NewEncoder(w).Encode(m{"recordings": out})
		case strings.HasSuffix(q.URL.Path, "/api/search"):
			out := []any{}
			for _, x := range l {
				out = append(out, m{"trackName": x.title, "artistName": x.artist, "albumName": x.album, "duration": 5.2})
			}
			json.NewEncoder(w).Encode(out)
		default:
			io.WriteString(w, `{"results":[]}`)
		}
	}))
}

func TestFindingDetails(t *testing.T) {
	r := newRig(t)
	asked, down := []string{}, false
	fake := musicServices(&asked, &down)
	defer fake.Close()
	r.s.urls.lyrics, r.s.urls.albums, r.s.urls.apple, r.s.turn.gap, r.s.shop.gap = fake.URL, fake.URL, fake.URL, time.Millisecond, time.Millisecond

	tone.Write(t, filepath.Join(r.music, "1.mp3"), 1, "Morning Rain", "Sam Lee", "")
	tone.Write(t, filepath.Join(r.music, "2.mp3"), 2, "Night Train", "", "")
	tone.Write(t, filepath.Join(r.music, "3.mp3"), 3, "zzqx", "", "")
	o := r.signin("Owner", "owner", "")
	u := r.signin("U", "member", o)
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()

	look := func(state string) (s lookupState) {
		t.Helper()
		r.get(o, "GET", "/api/v1/found?state="+state, nil, &s)
		return
	}
	wait := func() {
		t.Helper()
		for i := 0; r.s.lookups.state().Running; i++ {
			if i > 1000 {
				t.Fatal("still looking")
			}
			time.Sleep(5 * time.Millisecond)
		}
	}
	id := func(title string) string {
		t.Helper()
		var found struct{ Songs []store.Song }
		r.get(o, "GET", "/api/v1/search?q="+strings.ReplaceAll(title, " ", "+"), nil, &found)
		if len(found.Songs) != 1 {
			t.Fatal(title, found.Songs)
		}
		return strconv.FormatInt(found.Songs[0].ID, 10)
	}

	// Nothing is asked until the owner switches it on.
	if s := look("check"); s.On || s.Health.Songs != 3 || s.Health.Unknown != 2 || s.Health.Waiting != 3 {
		t.Fatalf("before: %+v", s.Health)
	}
	if code := first3(r.do(o, "POST", "/api/v1/found/run", nil)); code != 409 || len(asked) != 0 {
		t.Fatal("run while off", code, asked)
	}
	r.get(o, "PUT", "/api/v1/server", m{"onlineDetails": true}, nil)
	wait()

	sure, check, none := look("sure"), look("check"), look("none")
	if len(sure.Songs) != 1 || sure.Songs[0].Title != "Morning Rain" || len(check.Songs) != 1 || check.Songs[0].Title != "Night Train" || len(none.Songs) != 1 {
		t.Fatalf("sure %+v\ncheck %+v\nnone %+v", sure.Songs, check.Songs, none.Songs)
	}
	for _, x := range asked {
		if strings.HasPrefix(x, "/search") {
			t.Fatal("Apple was asked though it is off", x)
		}
	}
	first := check.Songs[0].Found[0]
	if len(first.Changes) == 0 || first.Album != "Far Away" || len(first.Sources) != 2 {
		t.Fatalf("%+v", first)
	}
	// Songs that were here already are not changed by themselves.
	if s := look("done"); len(s.Songs) != 0 {
		t.Fatal(s.Songs)
	}

	// Take what is missing, and undo it.
	song := check.Songs[0].Song
	sid := strconv.FormatInt(song, 10)
	var c store.Change
	r.get(o, "POST", "/api/v1/found/take", m{"takes": []any{m{"id": sid, "pick": 0}}}, &c)
	var d store.Details
	r.get(o, "GET", "/api/v1/songs/"+sid+"/details", nil, &d)
	field := func(k string) (string, string) { return d.Fields[k].Value, d.Fields[k].From }
	if v, from := field("artist"); v != "Ann Roy" || from != "online" {
		t.Fatal(v, from, d.Fields)
	}
	if v, _ := field("album"); v != "Far Away" {
		t.Fatal(v)
	}
	if v, _ := field("year"); v != "1999" {
		t.Fatal(v)
	}
	// Undo puts the old names back, and taking them again works.
	r.get(o, "POST", "/api/v1/changes/"+strconv.FormatInt(c.ID, 10)+"/undo", nil, nil)
	r.get(o, "GET", "/api/v1/songs/"+sid+"/details", nil, &d)
	if v, _ := field("artist"); v != "Unknown artist" {
		t.Fatal("undo", v)
	}
	r.get(o, "POST", "/api/v1/found/take", m{"takes": []any{m{"id": sid, "pick": 0}}}, nil)

	// What is typed by a person wins over what was taken.
	r.get(o, "POST", "/api/v1/details", m{"ids": []string{sid}, "set": m{"artist": "Typed Name"}}, nil)
	r.get(o, "POST", "/api/v1/scan", nil, nil)
	r.settle()
	r.get(o, "GET", "/api/v1/songs/"+sid+"/details", nil, &d)
	if v, from := field("artist"); v != "Typed Name" || from != "you" {
		t.Fatal(v, from)
	}
	r.get(o, "POST", "/api/v1/details/reset", m{"ids": []string{sid}}, nil)
	r.get(o, "GET", "/api/v1/songs/"+sid+"/details", nil, &d)
	if v, from := field("album"); from == "online" || v == "Far Away" {
		t.Fatal("reset kept", v, from)
	}

	// A song nothing was found for is searched for by typed words.
	lost := id("zzqx")
	var rv store.Review
	r.get(o, "POST", "/api/v1/found/"+lost+"/search", m{"q": "paper boats mira"}, &rv)
	if rv.State != "check" || len(rv.Found) != 1 || rv.Found[0].Title != "Paper Boats" {
		t.Fatalf("%+v", rv)
	}
	r.get(o, "POST", "/api/v1/found/take", m{"takes": []any{m{"id": lost, "pick": 0, "fields": []string{"title", "artist"}}}}, nil)
	r.get(o, "GET", "/api/v1/songs/"+lost+"/details", nil, &d)
	if v, _ := field("title"); v != "Paper Boats" {
		t.Fatal(v)
	}
	if v, _ := field("album"); v == "Monsoon" {
		t.Fatal("took a field that was not ticked")
	}
	if code := first3(r.do(o, "POST", "/api/v1/found/take", m{"takes": []any{m{"id": lost, "pick": 9}}})); code != 409 {
		t.Fatal("bad pick", code)
	}
	if code := first3(r.do(o, "POST", "/api/v1/found/"+lost+"/search", m{"q": " "})); code != 400 {
		t.Fatal("empty search", code)
	}

	// Tags changed by another program without a new date are read on request.
	p := filepath.Join(r.music, "3.mp3")
	old, err := os.Stat(p)
	if err != nil {
		t.Fatal(err)
	}
	tone.Tag(t, p, "Kite", "Lee", "Sky")
	if err := os.Chtimes(p, old.ModTime(), old.ModTime()); err != nil {
		t.Fatal(err)
	}
	r.get(o, "POST", "/api/v1/songs/reread", m{"ids": []string{lost}}, nil)
	r.get(o, "GET", "/api/v1/songs/"+lost+"/details", nil, &d)
	if v, _ := field("album"); v != "Sky" {
		t.Fatal("not read again", d.Fields)
	}

	// Never ask again about a song.
	r.get(o, "POST", "/api/v1/found/pass", m{"ids": []string{sid}, "never": true}, nil)
	if x, _ := r.s.db.Lookup(song); x.State != store.Never {
		t.Fatal(x.State)
	}

	// Apple joins in when the owner adds it.
	r.get(o, "PUT", "/api/v1/server", m{"askApple": true}, nil)
	asked = asked[:0]
	r.get(o, "POST", "/api/v1/found/ask", m{"ids": []string{lost}, "replace": true}, nil)
	wait()
	if !strings.Contains(strings.Join(asked, "\n"), "/search ") {
		t.Fatal("Apple was not asked", asked)
	}

	// Silent services are reported, and the song waits.
	down = true
	r.get(o, "POST", "/api/v1/found/ask", m{"ids": []string{lost}}, nil)
	wait()
	if s := r.s.lookups.state(); s.Problem == "" {
		t.Fatal(s)
	}
	if x, _ := r.s.db.Lookup(mustID(lost)); x.State != store.Waiting {
		t.Fatal(x.State)
	}
	down = false

	// A song added later is filled in by itself when the answer is sure.
	time.Sleep(5 * time.Millisecond)
	tone.Write(t, filepath.Join(r.music, "new", "4.mp3"), 4, "Cold River", "Jo Fern", "")
	r.get(o, "POST", "/api/v1/scan", nil, nil)
	r.settle()
	for i := 0; ; i++ {
		r.get(o, "GET", "/api/v1/songs/"+id("Cold River")+"/details", nil, &d)
		if v, from := field("album"); v == "Valley" && from == "online" {
			break
		}
		if i > 500 {
			t.Fatal("not filled in", d.Fields, r.s.lookups.state())
		}
		time.Sleep(5 * time.Millisecond)
	}
	if h, _ := r.s.db.Health(); h.Waiting != 0 {
		t.Fatal("still waiting", h.Waiting)
	}

	for _, p := range []string{"/api/v1/found", "/api/v1/found/" + lost} {
		if code := first3(r.do(u, "GET", p, nil)); code != 403 {
			t.Fatal("member", p, code)
		}
	}
}

func first3(code int, _ []byte, _ http.Header) int { return code }

func mustID(s string) int64 { n, _ := strconv.ParseInt(s, 10, 64); return n }
