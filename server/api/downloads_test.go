package api

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/png"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"go.senan.xyz/taglib"

	"grooly/store"
	"grooly/tone"
)

// hit is a row of a search, as YouTube Music gave it on 31 December 2026.
func hit(title, by, album, disc, long, video string) string {
	col := func(runs string) string {
		return `{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[` + runs + `]}}}`
	}
	link := func(t, id, kind string) string {
		return fmt.Sprintf(`{"text":%q,"navigationEndpoint":{"browseEndpoint":{"browseId":%q,"browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_%s"}}}}}`, t, id, kind)
	}
	return fmt.Sprintf(`{"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":%q},"overlay":{"musicVideoType":"MUSIC_VIDEO_TYPE_ATV"},"flexColumns":[%s,%s,%s]}}`,
		video, col(fmt.Sprintf(`{"text":%q}`, title)), col(link(by, "UCx", "ARTIST")+`,{"text":" • "},`+link(album, disc, "ALBUM")+`,{"text":" • "},{"text":"`+long+`"}`), col(`{"text":"210M plays"}`))
}

type tubeRig struct {
	*rig
	owner string
	mu    sync.Mutex
	asked []string
	got   []string
	fail  map[string]error

	online  []string          // what was asked about lyrics and genres
	answers map[string]string // by path; without one there is none
}

func newTube(t *testing.T) *tubeRig {
	x := &tubeRig{rig: newRig(t), fail: map[string]error{}, answers: map[string]string{}}
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		if strings.HasPrefix(q.URL.Path, "/cover") {
			png.Encode(w, image.NewGray(image.Rect(0, 0, 8, 8)))
			return
		}
		if strings.HasPrefix(q.URL.Path, "/api/") || strings.HasPrefix(q.URL.Path, "/ws/2/") || q.URL.Path == "/search" {
			x.mu.Lock()
			defer x.mu.Unlock()
			v := q.URL.Query()
			x.online = append(x.online, q.URL.Path+" "+v.Get("track_name")+v.Get("query")+v.Get("term"))
			if a := x.answers[q.URL.Path]; a != "" {
				io.WriteString(w, a)
			} else {
				http.Error(w, "{}", 404)
			}
			return
		}
		var b struct{ Query, BrowseID string }
		json.NewDecoder(q.Body).Decode(&b)
		x.mu.Lock()
		x.asked = append(x.asked, b.Query+b.BrowseID)
		x.mu.Unlock()
		switch {
		case b.BrowseID == "MPREb_0zVXxrZ8Ohp":
			fmt.Fprintf(w, `{%s,"head":{"musicResponsiveHeaderRenderer":{"title":%s,"subtitle":%s,"straplineTextOne":%s,"thumbnail":{"thumbnails":[{"url":"http://%s/cover=w544-h544","width":544}]}}},
				"list":{"musicShelfRenderer":{"contents":[%s,%s]}}}`, `"x":1`, said("Vaaqif"), said("Album • 2018"), said("The Local Train"), q.Host,
				rowOf("OMV", "Gustaakh", `{}`, "3:05"), rowOf("ATV", "Khudi", `{}`, "0:01"))
		case b.Query == "The Local Train Khudi" && x.times(b.Query) == 1:
			fmt.Fprintf(w, `{"l":[%s]}`, hit("Khudi", "Somebody Else", "Covers", "MPREb_covers00000", "0:01", "covercovers"))
		case strings.Contains(b.Query, "Khudi"):
			fmt.Fprintf(w, `{"l":[%s,%s,%s]}`,
				hit("Khudi (Live)", "The Local Train", "On Stage", "MPREb_live0000000", "0:01", "liveliveliv"),
				hit("Khudi", "Somebody Else", "Covers", "MPREb_covers00000", "0:01", "covercovers"),
				hit("Khudi", "The Local Train", "Vaaqif", "MPREb_0zVXxrZ8Ohp", "0:01", "khudikhudi1"))
		case strings.Contains(b.Query, "Odd"):
			if b.Query != "The Local Train Odd One" || x.times("chosen") > 0 { // gone from the answers when it is chosen
				io.WriteString(w, `{"l":[]}`)
				return
			}
			fmt.Fprintf(w, `{"l":[%s]}`, hit("Quite Another Name", "The Local Train", "Vaaqif", "MPREb_0zVXxrZ8Ohp", "0:01", "anothername"))
		default:
			io.WriteString(w, `{"l":[]}`)
		}
	}))
	t.Cleanup(fake.Close)
	x.s.urls.music, x.s.urls.lyrics, x.s.urls.albums, x.s.urls.apple = fake.URL, fake.URL, fake.URL, fake.URL
	x.s.turn.gap, x.s.shop.gap = 0, 0
	x.s.fetching.gap = 0
	x.s.fetching.sound = func(ctx context.Context, video, format, dir string, at func(int)) (string, error) {
		x.mu.Lock()
		defer x.mu.Unlock()
		x.got = append(x.got, video+"."+format)
		if err := x.fail[video]; err != nil {
			return "", err
		}
		at(50)
		p := filepath.Join(dir, "song.mp3")
		tone.Write(t, p, byte(len(x.got)), "TITLE", "junk from the video", "COMMENT", "junk")
		return p, nil
	}
	x.owner = x.signin("Owner", "owner", "")
	x.get(x.owner, "POST", "/api/v1/folders", m{"path": x.music}, nil)
	x.settle()
	// The programs need not be on the computer that runs the tests.
	me, _ := os.Executable()
	t.Setenv("GROOLY_FFMPEG", me)
	t.Setenv("GROOLY_YTDLP", me)
	st, _ := os.Stat(me)
	x.s.fetching.knows[fmt.Sprint(me, []string(nil), st.Size(), st.ModTime().UnixNano())] = "2026.01.02"
	return x
}

func (x *tubeRig) times(q string) (n int) {
	x.mu.Lock()
	defer x.mu.Unlock()
	for _, a := range x.asked {
		if a == q {
			n++
		}
	}
	return
}

func (x *tubeRig) state() (s fetchState) { x.get(x.owner, "GET", "/api/v1/downloads", nil, &s); return }

func (x *tubeRig) mine() (l []store.Request) {
	x.get(x.owner, "GET", "/api/v1/requests/mine", nil, &l)
	return
}

func (x *tubeRig) until(what string, f func() bool) {
	x.t.Helper()
	for range 400 {
		if f() {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	x.t.Fatalf("%s did not happen: %+v %+v", what, x.state(), x.mine())
}

func TestDownloads(t *testing.T) {
	x := newTube(t)
	want := func(l ...m) m { return m{"name": "Wanted", "source": "List", "songs": l, "playlist": true} }
	khudi := m{"title": "Khudi", "artist": "The Local Train", "ms": 1000, "song": "0"}
	odd := m{"title": "Odd One", "artist": "The Local Train", "ms": 0, "song": "0"}

	// Off: nothing happens, and the request waits for files as before.
	x.get(x.owner, "POST", "/api/v1/requests", want(khudi, odd), nil)
	time.Sleep(100 * time.Millisecond)
	if s := x.state(); s.On || len(x.got) != 0 || x.mine()[0].Coming != 0 {
		t.Fatal("it downloads without being switched on", s)
	}

	// Switched on, it also gets what was asked for before.
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"on": true, "format": "m4a"}, nil)
	x.until("the song", func() bool { q := x.mine()[0]; return q.Here == 1 })
	if !slices.Equal(x.got, []string{"khudikhudi1.m4a"}) {
		t.Fatal("not the live one, and not somebody else's: ", x.got)
	}
	at := filepath.Join(x.music, "The Local Train", "Vaaqif", "02 Khudi.mp3")
	tags, err := taglib.ReadTags(at)
	if err != nil {
		t.Fatal(err)
	}
	if fmt.Sprint(tags["TITLE"], tags["ARTIST"], tags["ALBUM"], tags["ALBUMARTIST"], tags["DATE"], tags["TRACKNUMBER"], tags["COMMENT"]) != "[Khudi] [The Local Train] [Vaaqif] [The Local Train] [2018] [2] []" {
		t.Fatal(tags)
	}
	if b, err := taglib.ReadImage(at); err != nil || len(b) == 0 {
		t.Fatal("no cover", err)
	}
	var p struct{ Items []store.Item }
	x.get(x.owner, "GET", fmt.Sprintf("/api/v1/playlists/%d", x.mine()[0].Playlist), nil, &p)
	if len(p.Items) != 2 {
		t.Fatal(p)
	}
	if l, _ := filepath.Glob(filepath.Join(x.s.Data, "downloads", "song-*")); len(l) != 0 {
		t.Fatal("left behind: ", l)
	}

	// The other one is not surely right, so the owner is asked.
	x.until("the question", func() bool { return len(x.state().Failed) == 1 })
	f := x.state().Failed[0]
	if f.Title != "Odd One" || f.For != "Wanted" || !strings.Contains(f.Why, "choose") {
		t.Fatal(f)
	}
	var o struct {
		Q      string
		Offers []struct {
			Title, Album, Video string
			Sure                bool
		}
	}
	x.get(x.owner, "GET", fmt.Sprintf("/api/v1/downloads/%d/offers", f.ID), nil, &o)
	if len(o.Offers) != 1 || o.Offers[0].Sure || o.Offers[0].Video != "anothername" || o.Offers[0].Album != "Vaaqif" || o.Q != "The Local Train Odd One" {
		t.Fatalf("%+v", o)
	}
	if c, _, _ := x.do(x.owner, "POST", fmt.Sprintf("/api/v1/downloads/%d", f.ID), m{"video": "--exec=evil"}); c != 400 {
		t.Fatal("took something that is not a video", c)
	}
	x.mu.Lock()
	x.asked = append(x.asked, "chosen")
	x.mu.Unlock()
	x.get(x.owner, "POST", fmt.Sprintf("/api/v1/downloads/%d", f.ID), m{"video": "anothername"}, nil)
	// The names differ from what was asked, so only the file itself can link them.
	x.until("all songs", func() bool { return x.mine()[0].State == "ready" })
	x.get(x.owner, "GET", fmt.Sprintf("/api/v1/playlists/%d", x.mine()[0].Playlist), nil, &p)
	for _, i := range p.Items {
		if i.Song == nil {
			t.Fatalf("a hole in the playlist: %+v", p.Items)
		}
	}
	if !exists(filepath.Join(x.music, "The Local Train", "Vaaqif", "Quite Another Name.mp3")) {
		t.Fatal("the chosen recording lost its own names")
	}
	if c, _, _ := x.do(x.owner, "DELETE", fmt.Sprintf("/api/v1/downloads/%d", f.ID), nil); c != 404 {
		t.Fatal(c)
	}

	// Asked again, it is here already.
	n := len(x.got)
	var again store.Request
	x.get(x.owner, "POST", "/api/v1/requests", want(khudi), &again)
	x.until("the second request", func() bool { return x.mine()[0].State == "ready" })
	if len(x.got) != n {
		t.Fatal("downloaded twice", x.got)
	}

	// Deleted, the request is gone, but its songs, its playlist and the knowledge about its file stay. Undo works.
	old := x.mine()[0]
	del := m{"ids": []string{fmt.Sprint(old.ID)}}
	x.get(x.owner, "POST", "/api/v1/requests/delete", del, nil)
	if len(x.mine()) != 1 || !exists(at) {
		t.Fatal("not deleted, or the song went with it")
	}
	if c, _, _ := x.do(x.owner, "GET", fmt.Sprintf("/api/v1/requests/%d", old.ID), nil); c != 404 {
		t.Fatal(c)
	}
	x.get(x.owner, "GET", fmt.Sprintf("/api/v1/playlists/%d", old.Playlist), nil, &p)
	if len(p.Items) != 1 || p.Items[0].Song == nil {
		t.Fatal("the playlist changed", p.Items)
	}
	if c, _, _ := x.do(x.owner, "POST", "/api/v1/requests/delete", del); c != 404 {
		t.Fatal("deleted twice", c)
	}
	x.get(x.owner, "POST", "/api/v1/requests/undelete", del, nil)
	if len(x.mine()) != 2 {
		t.Fatal("Undo did nothing")
	}
	if c, _, _ := x.do(x.owner, "POST", "/api/v1/requests/delete", m{"ids": []string{}}); c != 400 {
		t.Fatal(c)
	}
	var w struct{ Waiting int }
	if x.get(x.owner, "GET", "/api/v1/requests/waiting", nil, &w); w.Waiting != 0 {
		t.Fatal(w)
	}
}

func TestDownloadTroubles(t *testing.T) {
	x := newTube(t)
	khudi := m{"title": "Khudi", "artist": "The Local Train", "ms": 1000, "song": "0"}
	ask := func(l ...m) {
		x.get(x.owner, "POST", "/api/v1/requests", m{"name": "Wanted", "source": "List", "songs": l}, nil)
	}
	x.fail["khudikhudi1"] = errSlow
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"on": true}, nil)
	ask(khudi)
	x.until("the pause", func() bool {
		s := x.state()
		return s.Until > time.Now().UnixMilli() && strings.Contains(s.Problem, "pause")
	})
	if s := x.state(); s.Waiting != 1 || len(s.Failed) != 0 {
		t.Fatalf("%+v", s)
	}
	set := func(err error) { x.mu.Lock(); x.fail["khudikhudi1"] = err; x.mu.Unlock() }
	set(errGone)
	x.get(x.owner, "POST", "/api/v1/downloads/again", nil, nil)
	x.until("giving up", func() bool { return len(x.state().Failed) == 1 })
	f := x.state().Failed[0]

	// Another kind of trouble is tried again later, not at once.
	set(errors.New("the line was cut"))
	x.get(x.owner, "POST", fmt.Sprintf("/api/v1/downloads/%d", f.ID), m{}, nil)
	x.until("waiting", func() bool { s := x.state(); return s.Waiting == 1 && s.Now == nil })
	x.mu.Lock()
	n := len(x.got)
	x.mu.Unlock()
	time.Sleep(150 * time.Millisecond)
	if x.mu.Lock(); len(x.got) != n {
		t.Fatal("it hammers")
	}
	x.mu.Unlock()

	// The owner does not want it.
	x.get(x.owner, "DELETE", fmt.Sprintf("/api/v1/downloads/%d", f.ID), nil, nil)
	if s := x.state(); s.Waiting != 0 || len(s.Failed) != 0 || len(x.mine()[0].Missing) != 1 {
		t.Fatalf("%+v", s)
	}

	// Switched off in the middle of a song: it ends, and stays in the queue.
	begun := make(chan bool, 1)
	x.s.fetching.sound = func(ctx context.Context, video, format, dir string, at func(int)) (string, error) {
		begun <- true
		<-ctx.Done()
		return "", ctx.Err()
	}
	ask(khudi)
	<-begun
	if s := x.state(); s.Now == nil || s.Now.Step != "downloading" || s.Now.Title != "Khudi" {
		t.Fatalf("%+v", s.Now)
	}
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"on": false}, nil)
	x.until("the end", func() bool { s := x.state(); return !s.On && s.Now == nil && s.Waiting == 1 })

	// A folder that cannot be written to is said in plain words.
	os.RemoveAll(x.music)
	x.get(x.owner, "PUT", "/api/v1/downloads", m{"on": true}, nil)
	if s := x.state(); !strings.Contains(s.Problem, "is not there") {
		t.Fatalf("%+v", s)
	}
}

func TestWhatYtdlpSays(t *testing.T) {
	for said, want := range map[string]error{
		"ERROR: [youtube] x: Sign in to confirm you’re not a bot. Use --cookies":                                                          errSlow,
		"ERROR: unable to download video data: HTTP Error 429: Too Many Requests":                                                         errSlow,
		"ERROR: [youtube] x: Video unavailable. This content isn't available, try again later. The current session has been rate-limited": errSlow,
		"ERROR: [youtube] x: Video unavailable":                                                                                           errGone,
		"ERROR: [youtube] x: Private video. Sign in if you've been granted access":                                                        errGone,
		"ERROR: [youtube] x: The uploader has not made this video available in your country":                                              errGone,
		"ERROR: [youtube] x: Requested format is not available. Use --list-formats":                                                       nil,
	} {
		if got := complaint(said); want != nil && !errors.Is(got, want) || want == nil && (errors.Is(got, errSlow)) {
			t.Errorf("%s: %v", said, got)
		}
	}
	var n []int
	p := &progress{at: func(i int) { n = append(n, i) }}
	io.WriteString(p, "grooly 0.0\r\ngrooly 4")
	io.WriteString(p, "1.5\nother words\ngrooly NA\ngrooly 100.0\n")
	if !slices.Equal(n, []int{0, 41, 100}) {
		t.Error(n)
	}
	args := soundArgs("dQw4w9WgXcQ", "mp3", "/a%b", "/c", "/ff")
	if l := len(args); args[l-2] != "--" || args[l-1] != "https://music.youtube.com/watch?v=dQw4w9WgXcQ" || !slices.Contains(args, "320K") || !slices.Contains(args, filepath.Join("/a%%b", "song.%(ext)s")) {
		t.Error(args)
	}
}

func TestUpdateOfYtdlp(t *testing.T) {
	x := newRig(t)
	c := x.s.fetching
	body, sum := "not a program", ""
	hub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		if strings.HasSuffix(q.URL.Path, "SUMS") {
			fmt.Fprintf(w, "%064d  yt-dlp.exe\n%s  yt-dlp\n", 1, sum)
			return
		}
		io.WriteString(w, body)
	}))
	defer hub.Close()
	c.hub = hub.URL + "/"
	if python() == "" {
		t.Skip("no Python here")
	}
	sum = strings.Repeat("0", 64)
	if _, err := c.update(t.Context()); err == nil || !strings.Contains(err.Error(), "damaged") {
		t.Fatal(err)
	}
	sum = fmt.Sprintf("%x", sha256.Sum256([]byte(body)))
	if _, err := c.update(t.Context()); err == nil || !strings.Contains(err.Error(), "does not run") {
		t.Fatal(err)
	}
	if l, _ := os.ReadDir(c.tools()); len(l) != 0 {
		t.Fatal("kept something that does not run")
	}
	body = "print('2099.01.02')"
	sum = fmt.Sprintf("%x", sha256.Sum256([]byte(body)))
	if v, err := c.update(t.Context()); err != nil || v != "2099.01.02" {
		t.Fatal(v, err)
	}
}
