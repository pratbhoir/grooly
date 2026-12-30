package api

import (
	"encoding/json"
	"io"
	"net"
	"net/http"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"grooly/cast"
	"grooly/cast/casttest"
	"grooly/tone"
)

type casts struct {
	State, Key, Note, Repeat string
	Playing, Busy, Stop      bool
	Ms                       int64
	Volume                   float64
	Ended                    *farewell
	Speaker                  struct{ Name string }
	Queue                    []struct {
		Key  string
		Song struct{ Title string }
	}
}

// eventually waits for something that happens on another line.
func eventually(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for range 500 {
		if ok() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("never happened: " + what)
}

func TestCasting(t *testing.T) {
	r := newRig(t)
	r.s.casting.loopback = true
	o := r.signin("Owner", "owner", "")
	mem := r.signin("Mem", "member", o)
	for i, name := range []string{"Alpha", "Beta", "Gamma"} {
		tone.Write(t, filepath.Join(r.music, name+".mp3"), byte(i+1), name, "X", "Y")
	}
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	songs := r.songs(o)
	queue := []m{{"key": "1", "song": itoa(songs["Alpha"].ID)}, {"key": "2", "song": itoa(songs["Beta"].ID)}, {"key": "3", "song": itoa(songs["Gamma"].ID)}}
	for _, q := range queue {
		q["song"] = strings.Trim(q["song"].(string), `"`)
	}

	sp := casttest.New(t)
	if c, b, _ := r.do(mem, "POST", "/api/v1/speakers", m{"address": sp.Addr}); c != 403 {
		t.Fatal("a member added a speaker", c, string(b))
	}
	for _, bad := range []string{"8.8.8.8", "example.com", "", "192.168.1.1:0"} {
		if c, _, _ := r.do(o, "POST", "/api/v1/speakers", m{"address": bad}); c != 400 {
			t.Error("took the address", bad, c)
		}
	}
	var added struct{ ID string }
	r.get(o, "POST", "/api/v1/speakers", m{"address": sp.Addr, "name": "Kitchen"}, &added)
	var list struct {
		Speakers []struct {
			ID, Name, By string
			Added        bool
		}
	}
	r.get(mem, "GET", "/api/v1/speakers", nil, &list)
	if len(list.Speakers) != 1 || list.Speakers[0].Name != "Kitchen" || !list.Speakers[0].Added {
		t.Fatalf("%+v", list)
	}

	ask := m{"speaker": added.ID, "origin": r.u, "queue": queue, "key": "1", "ms": 2000, "play": true, "repeat": "off"}
	state := func(token string) (s casts) {
		r.get(token, "GET", "/api/v1/cast?queue=1", nil, &s)
		return s
	}
	do := func(action string, more m) {
		t.Helper()
		b := m{"action": action}
		for k, v := range more {
			b[k] = v
		}
		r.get(o, "POST", "/api/v1/cast/do", b, nil)
	}
	loaded := func(n int) casttest.Load {
		t.Helper()
		eventually(t, "a song was sent", func() bool { return len(sp.Loads()) >= n })
		eventually(t, "the song was accepted", func() bool { return !state(o).Busy })
		return sp.Loads()[n-1]
	}
	r.get(o, "POST", "/api/v1/cast", ask, nil)
	l := loaded(1)
	if l.Title != "Alpha" || l.At != 2 || !l.Autoplay || l.Type != "audio/mpeg" || !strings.HasPrefix(l.URL, r.u+"/cast/") {
		t.Fatalf("%+v", l)
	}
	if s := state(o); s.State != "on" || !s.Playing || s.Key != "1" || s.Volume != 0.5 || s.Speaker.Name != "Kitchen" || len(s.Queue) != 3 || s.Queue[1].Song.Title != "Beta" {
		t.Fatalf("%+v", s)
	}

	// The speaker fetches without signing in, in parts, and as a web page from somewhere else.
	q, _ := http.NewRequest("GET", l.URL, nil)
	q.Header.Set("Range", "bytes=100-299")
	q.Header.Set("Origin", "https://www.gstatic.com")
	a, err := http.DefaultClient.Do(q)
	if err != nil {
		t.Fatal(err)
	}
	part, _ := io.ReadAll(a.Body)
	a.Body.Close()
	if a.StatusCode != 206 || len(part) != 200 || a.Header.Get("Access-Control-Allow-Origin") != "*" || a.Header.Get("Content-Type") != "audio/mpeg" {
		t.Fatal(a.StatusCode, len(part), a.Header)
	}
	if c, _, _ := r.do("", "OPTIONS", strings.TrimPrefix(l.URL, r.u), nil, "Origin", "https://www.gstatic.com", "Sec-Fetch-Site", "cross-site"); c != 204 {
		t.Error("the check before fetching failed", c)
	}
	for _, p := range []string{"/cast/nothing/song.mp3", "/cast/nothing/cover"} {
		if c, _, _ := r.do("", "GET", p, nil); c != 404 {
			t.Error(p, c)
		}
	}

	do("pause", nil)
	eventually(t, "paused", func() bool { s, _, _, _ := sp.Now(); return s == "PAUSED" })
	do("seek", m{"ms": 4000})
	eventually(t, "moved", func() bool { _, at, _, _ := sp.Now(); return at == 4 })
	do("volume", m{"volume": 0.25})
	eventually(t, "quieter", func() bool { _, _, v, _ := sp.Now(); return v == 0.25 })
	do("play", nil)
	eventually(t, "playing", func() bool { s, _, _, _ := sp.Now(); return s == "PLAYING" })

	// The queue goes on by itself, with no page looking.
	sp.Finish()
	if l := loaded(2); l.Title != "Beta" || l.At != 0 {
		t.Fatalf("%+v", l)
	}
	// A song the speaker cannot play is left out.
	if r.s.copies.offers() { // once more as a copy, and then it is left out
		sp.Refuse(2)
	} else {
		sp.Refuse(1)
	}
	do("jump", m{"key": "2", "play": true})
	eventually(t, "the next song", func() bool { s := state(o); return s.Key == "3" && s.Playing && !s.Busy })
	if s := state(o); !strings.Contains(s.Note, "Beta") {
		t.Error("nothing was said about it:", s.Note)
	}
	// At the end it rests, and play starts the last song again.
	n := len(sp.Loads())
	sp.Finish()
	eventually(t, "rested", func() bool { s := state(o); return !s.Playing && s.Ms == 0 })
	do("play", nil)
	if l := loaded(n + 1); l.Title != "Gamma" {
		t.Fatalf("%+v", l)
	}
	r.get(o, "PUT", "/api/v1/cast", m{"repeat": "all"}, nil)
	sp.Finish()
	if l := loaded(n + 2); l.Title != "Alpha" {
		t.Fatalf("%+v", l)
	}
	r.get(o, "PUT", "/api/v1/cast", m{"stopAfter": true}, nil)
	sp.Finish()
	eventually(t, "stopped by the timer", func() bool { s := state(o); return !s.Playing && s.Key == "2" })

	// Wi-Fi drops and comes back.
	do("play", nil)
	eventually(t, "playing again", func() bool { s := state(o); return s.Playing && !s.Busy })
	sp.Drop()
	eventually(t, "asked again", func() bool { return slices.Contains(sp.Said(), "GET_STATUS") })
	eventually(t, "back", func() bool { s := state(o); return s.State == "on" && !s.Busy })

	// Another person takes the speaker.
	r.get(mem, "POST", "/api/v1/cast", ask, nil)
	if s := state(o); s.State != "off" || s.Ended == nil || !strings.Contains(s.Ended.Message, "Mem") {
		t.Fatalf("%+v", s)
	}
	eventually(t, "Mem is on", func() bool { s := state(mem); return s.State == "on" && s.Playing })
	sp.Elsewhere()
	eventually(t, "let go", func() bool { return r.s.casting.get(mem) == nil })
	if s := state(mem); s.Ended == nil {
		t.Fatalf("%+v", s)
	}

	// Stopping tells where the song was, ends the addresses and leaves the speaker silent.
	r.get(o, "POST", "/api/v1/cast", ask, nil)
	eventually(t, "on again", func() bool { s := state(o); return s.State == "on" && s.Playing && !s.Busy })
	last := sp.Loads()[len(sp.Loads())-1]
	var at struct {
		Key string
		Ms  int64
	}
	r.get(o, "DELETE", "/api/v1/cast", nil, &at)
	if at.Key != "1" || at.Ms < 2000 {
		t.Fatalf("%+v", at)
	}
	if _, _, _, app := sp.Now(); app {
		t.Error("the speaker was not stopped")
	}
	if c, _, _ := r.do("", "GET", strings.TrimPrefix(last.URL, r.u), nil); c != 404 {
		t.Error("the address still works", c)
	}

	// Signing out stops it too.
	r.get(mem, "POST", "/api/v1/cast", ask, nil)
	eventually(t, "Mem is on again", func() bool { return state(mem).State == "on" })
	r.get(mem, "POST", "/api/v1/signout", m{}, nil)
	eventually(t, "stopped on sign-out", func() bool { _, _, _, app := sp.Now(); return !app })

	r.get(o, "DELETE", "/api/v1/speakers/"+added.ID, nil, nil)
	if c, _, _ := r.do(o, "POST", "/api/v1/cast", ask); c != 404 {
		t.Error("a removed speaker is still there", c)
	}
}

// A speaker takes a while to answer. What is pressed meanwhile counts, and a failure keeps the place.
func TestCastingBeforeTheSpeakerAnswers(t *testing.T) {
	r := newRig(t)
	r.s.casting.loopback = true
	o := r.signin("Owner", "owner", "")
	quiet, err := net.Listen("tcp", "127.0.0.1:0") // accepts, and says nothing
	if err != nil {
		t.Fatal(err)
	}
	defer quiet.Close()
	line := make(chan net.Conn, 1)
	go func() {
		if c, err := quiet.Accept(); err == nil {
			line <- c
		}
	}()
	r.s.casting.keep([]cast.Speaker{{ID: "q", Name: "Quiet", Host: "127.0.0.1", Port: quiet.Addr().(*net.TCPAddr).Port}})
	queue := []m{{"key": "1", "song": "1"}, {"key": "2", "song": "2"}}
	var s casts
	r.get(o, "POST", "/api/v1/cast", m{"speaker": "q", "origin": r.u, "queue": queue, "key": "1", "ms": 9000, "play": true}, &s)
	if s.State != "connecting" {
		t.Fatalf("%+v", s)
	}
	r.get(o, "POST", "/api/v1/cast/do", m{"action": "jump", "key": "2", "ms": 7000, "play": false}, &s)
	(<-line).Close() // it hangs up
	eventually(t, "given up", func() bool {
		r.get(o, "GET", "/api/v1/cast", nil, &s)
		return s.State == "off"
	})
	if s.Ended == nil || s.Ended.Key != "2" || s.Ended.Ms != 7000 || !strings.Contains(s.Ended.Message, "did not answer") {
		t.Fatalf("%+v", s.Ended)
	}
}

// The speakers are in the owner's home.
func TestWhoMayUseTheSpeakers(t *testing.T) {
	r := newRig(t)
	r.s.casting.loopback = true
	o := r.signin("Owner", "owner", "")
	mem, kid, guest := r.signin("Mem", "member", o), r.signin("Kid", "child", o), r.signin("Guest", "guest", o)
	tone.Write(t, filepath.Join(r.music, "a.mp3"), 1, "Alpha", "X", "Y")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	sp := casttest.New(t)
	var added struct{ ID string }
	r.get(o, "POST", "/api/v1/speakers", m{"address": sp.Addr, "name": "Kitchen"}, &added)
	ask := m{"speaker": added.ID, "origin": r.u, "queue": []m{{"key": "1", "song": itoa(r.songs(o)["Alpha"].ID)}}, "key": "1", "play": true}
	ask["queue"].([]m)[0]["song"] = strings.Trim(ask["queue"].([]m)[0]["song"].(string), `"`)
	outside := []string{"X-Forwarded-For", "203.0.113.9"}

	status := func(token, method, path string, body any, head ...string) (int, string) {
		t.Helper()
		c, b, _ := r.do(token, method, "/api/v1"+path, body, head...)
		return c, string(b)
	}
	type list struct {
		Speakers      []struct{ Name string }
		Away, Allowed bool
	}
	speakers := func(token string, head ...string) (l list) {
		t.Helper()
		c, b := status(token, "GET", "/speakers", nil, head...)
		if c != 200 || json.Unmarshal([]byte(b), &l) != nil {
			t.Fatal(c, b)
		}
		return l
	}
	playing := func(token string) {
		t.Helper()
		r.get(token, "POST", "/api/v1/cast", ask, nil)
		eventually(t, "playing", func() bool { s, _, _, app := sp.Now(); return app && s == "PLAYING" })
	}
	silenced := func(token, why string, c int, body string) {
		t.Helper()
		var s casts
		if c != 200 || json.Unmarshal([]byte(body), &s) != nil || s.State != "off" || s.Ended == nil || !strings.Contains(s.Ended.Message, why) {
			t.Fatal(c, body)
		}
		eventually(t, "silent", func() bool { _, _, _, app := sp.Now(); return !app })
	}

	// Guests, wherever they are.
	for _, head := range [][]string{nil, outside} {
		if c, b := status(guest, "GET", "/speakers", nil, head...); c != 403 || !strings.Contains(b, "Guests") {
			t.Error("a guest sees the speakers", c, b)
		}
		if c, _ := status(guest, "POST", "/cast", ask, head...); c != 403 {
			t.Error("a guest can cast", c)
		}
	}
	// Members and children, only at home.
	for _, who := range []string{mem, kid} {
		if l := speakers(who); !l.Allowed || l.Away || len(l.Speakers) != 1 {
			t.Errorf("at home: %+v", l)
		}
		if l := speakers(who, outside...); l.Allowed || !l.Away || len(l.Speakers) != 0 {
			t.Errorf("outside: %+v", l)
		}
		if c, b := status(who, "POST", "/cast", ask, outside...); c != 403 || !strings.Contains(b, "home network") {
			t.Error("cast from outside", c, b)
		}
	}
	// The owner from anywhere, and is told that these are not the speakers nearby.
	if l := speakers(o, outside...); !l.Allowed || !l.Away || len(l.Speakers) != 1 {
		t.Errorf("the owner outside: %+v", l)
	}
	if c, b := status(o, "POST", "/cast", ask, outside...); c != 200 {
		t.Fatal(c, b)
	}
	eventually(t, "the owner plays", func() bool { _, _, _, app := sp.Now(); return app })
	r.get(o, "DELETE", "/api/v1/cast", nil, nil)

	// Leaving home ends it, whether the next thing the page does is to look or to press something.
	playing(kid)
	c, b := status(kid, "GET", "/cast", nil, outside...)
	silenced(kid, "home network", c, b)
	playing(mem)
	c, b = status(mem, "POST", "/cast/do", m{"action": "volume", "volume": 1}, outside...)
	silenced(mem, "home network", c, b)
	if _, _, v, _ := sp.Now(); v == 1 {
		t.Error("the volume was changed from outside")
	}
	// Stopping is always possible.
	playing(mem)
	if c, _ := status(mem, "DELETE", "/cast", nil, outside...); c != 200 {
		t.Error("could not stop from outside", c)
	}
	eventually(t, "stopped", func() bool { _, _, _, app := sp.Now(); return !app })

	// The owner can allow it, and can take that back while somebody is playing.
	if c, _ := status(mem, "PUT", "/server", m{"speakersAway": true}); c != 403 {
		t.Error("a member changed the rule", c)
	}
	r.get(o, "PUT", "/api/v1/server", m{"speakersAway": true}, nil)
	if l := speakers(mem, outside...); !l.Allowed || !l.Away || len(l.Speakers) != 1 {
		t.Errorf("allowed outside: %+v", l)
	}
	if c, _ := status(guest, "GET", "/speakers", nil); c != 403 {
		t.Error("the switch let a guest in", c)
	}
	if c, b := status(mem, "POST", "/cast", ask, outside...); c != 200 {
		t.Fatal(c, b)
	}
	eventually(t, "playing from outside", func() bool { _, _, _, app := sp.Now(); return app })
	r.get(o, "PUT", "/api/v1/server", m{"speakersAway": false}, nil)
	eventually(t, "silenced by the owner", func() bool { _, _, _, app := sp.Now(); return !app })

	// Somebody who is made a guest is cut off too.
	playing(mem)
	var people []struct{ ID, Name string }
	r.get(o, "GET", "/api/v1/users", nil, &people)
	for _, p := range people {
		if p.Name == "Mem" {
			r.get(o, "PUT", "/api/v1/users/"+p.ID, m{"role": "guest", "closed": []string{}}, nil)
		}
	}
	eventually(t, "silenced as a guest", func() bool { _, _, _, app := sp.Now(); return !app })
}

func TestReachBack(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	t.Setenv("GROOLY_CONTAINER", "1")
	t.Setenv("GROOLY_URL", "")
	sp := casttest.New(t)
	r.s.casting.loopback = true
	var added struct{ ID string }
	r.get(o, "POST", "/api/v1/speakers", m{"address": sp.Addr}, &added)
	r.s.casting.loopback = false
	c, b, _ := r.do(o, "POST", "/api/v1/cast", m{"speaker": added.ID, "origin": "http://localhost:1971", "queue": []m{{"key": "1", "song": "1"}}, "key": "1"})
	if c != 409 || !strings.Contains(string(b), "network address") {
		t.Fatal(c, string(b))
	}
}
