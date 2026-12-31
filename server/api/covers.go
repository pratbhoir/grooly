package api

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"

	"grooly/store"
)

// Missing covers come from MusicBrainz, which knows the albums, and the Cover Art
// Archive, which holds the pictures. Only an album's name and artist are sent.
// MusicBrainz asks for one question a second at most.

const pause = 1100 * time.Millisecond

var errNone = errors.New("no picture")

type turn struct {
	sync.Mutex
	last   time.Time
	gap    time.Duration
	people atomic.Int32 // how many wait who are looking at the screen
}

type watching struct{}

// watched marks a question whose answer a person is waiting for. It goes before what Grooly looks up by itself.
func watched(ctx context.Context) context.Context {
	return context.WithValue(ctx, watching{}, true)
}

func (t *turn) wait(ctx context.Context) error {
	if ctx.Value(watching{}) != nil {
		t.people.Add(1)
		defer t.people.Add(-1)
		t.Lock()
	} else {
		for t.Lock(); t.people.Load() > 0; t.Lock() {
			t.Unlock()
			select {
			case <-time.After(20 * time.Millisecond):
			case <-ctx.Done():
				return ctx.Err()
			}
		}
	}
	defer t.Unlock()
	select {
	case <-time.After(time.Until(t.last.Add(t.gap))):
		t.last = time.Now()
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

// pictures may be led on, but only within the archive.
func archiveOnly(r *http.Request, via []*http.Request) error {
	h := r.URL.Hostname()
	ok := r.URL.Scheme == "https" && (h == "coverartarchive.org" || h == "archive.org" || strings.HasSuffix(h, ".archive.org"))
	if len(via) > 5 || !ok && r.URL.Host != via[0].URL.Host {
		return errors.New("led to another address")
	}
	return nil
}

func (s *Server) fetch(ctx context.Context, c *http.Client, u string, most int64) ([]byte, int, error) {
	r, err := http.NewRequestWithContext(ctx, "GET", u, nil)
	if err != nil {
		return nil, 0, err
	}
	r.Header.Set("User-Agent", "Grooly/"+Version+" (self-hosted music server)")
	r.Header.Set("Accept", "application/json, image/*")
	res, err := c.Do(r)
	if err != nil {
		return nil, 0, err
	}
	defer res.Body.Close()
	b, err := io.ReadAll(io.LimitReader(res.Body, most+1))
	if err == nil && int64(len(b)) > most {
		err = errors.New("too large")
	}
	return b, res.StatusCode, err
}

type Release struct {
	ID     string   `json:"id"`
	Title  string   `json:"title"`
	Artist string   `json:"artist"`
	Year   int      `json:"year"`
	Kind   string   `json:"kind"`
	more   []string // second kinds, such as Soundtrack
	names  []string
	by     []string // the artists' numbers
}

// words keeps letters and digits, so nothing in a name can change the question.
func words(s string) string {
	return strings.ToLower(strings.Join(strings.FieldsFunc(s, func(r rune) bool { return !unicode.IsLetter(r) && !unicode.IsDigit(r) && !unicode.IsMark(r) }), " "))
}

// ask puts one question to MusicBrainz, and waits when it is busy.
func (s *Server) ask(ctx context.Context, u string) (b []byte, err error) {
	for try := 0; ; try++ {
		if err := s.turn.wait(ctx); err != nil {
			return nil, err
		}
		var code int
		if b, code, err = s.fetch(ctx, s.http, u, 4<<20); err != nil {
			return nil, err
		}
		if code == 200 {
			break
		}
		most := 4
		if ctx.Value(watching{}) != nil { // nobody looks at a screen for half a minute
			most = 2
		}
		if code != 503 || try >= most {
			return nil, fmt.Errorf("the album database answered %d", code)
		}
		select { // it is busy
		case <-time.After(2 * s.turn.gap << try):
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
	return b, nil
}

func (s *Server) releases(ctx context.Context, album, artist string) ([]Release, error) {
	q := words(album)
	if q == "" {
		return []Release{}, nil
	}
	q = "releasegroup:(" + q + ")"
	if w := words(artist); w != "" {
		q += " AND artist:(" + w + ")"
	}
	u := s.urls.albums + "/ws/2/release-group?" + url.Values{"query": {q}, "fmt": {"json"}, "limit": {"25"}}.Encode()
	b, err := s.ask(ctx, u)
	if err != nil {
		return nil, err
	}
	var v struct {
		Groups []struct {
			ID, Title string
			Kind      string   `json:"primary-type"`
			More      []string `json:"secondary-types"`
			First     string   `json:"first-release-date"`
			Credit    []struct {
				Name   string
				Join   string `json:"joinphrase"`
				Artist struct{ ID, Name string }
			} `json:"artist-credit"`
		} `json:"release-groups"`
	}
	if err := json.Unmarshal(b, &v); err != nil {
		return nil, errors.New("the album database gave an unexpected answer")
	}
	out := []Release{}
	for _, g := range v.Groups {
		if !mbid.MatchString(g.ID) {
			continue
		}
		x := Release{ID: g.ID, Title: g.Title, Kind: g.Kind, more: g.More}
		if len(g.First) >= 4 {
			x.Year, _ = strconv.Atoi(g.First[:4])
		}
		for _, c := range g.Credit {
			x.Artist += c.Name + c.Join
			x.by = append(x.by, c.Artist.ID)
			x.names = append(x.names, store.Norm(c.Name), store.Norm(c.Artist.Name))
		}
		x.names = append(x.names, store.Norm(x.Artist))
		out = append(out, x)
	}
	return out, nil
}

var mbid = regexp.MustCompile(`^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$`)

// sure keeps only albums that are this one beyond reasonable doubt: a missing cover is better than a wrong one.
func sure(al store.Album, l []Release) []Release {
	name, artist := store.Norm(store.PlainName(al.Name)), store.Norm(al.Artist)
	mixed := artist == "" || artist == "variousartists"
	near := func(x Release) bool { return al.Year != 0 && x.Year != 0 && max(al.Year-x.Year, x.Year-al.Year) <= 1 }
	out := slices.DeleteFunc(slices.Clone(l), func(x Release) bool {
		if title := store.Norm(store.PlainName(x.Title)); name == "" || title != name && (mixed || !store.Alike(title, name)) {
			return true
		}
		if mixed { // many albums share a name, so the year must agree too
			return !near(x) || !slices.Contains(x.names, "variousartists") && !slices.Contains(x.more, "Soundtrack")
		}
		return !slices.ContainsFunc(x.names, func(n string) bool {
			return n == artist || len(n) > 5 && strings.Contains(artist, n)
		})
	})
	slices.SortStableFunc(out, func(a, b Release) int {
		rank := func(x Release) int {
			n := 0
			if near(x) {
				n -= 4
			}
			if x.Kind == "Album" {
				n -= 2
			}
			if len(x.more) == 0 {
				n--
			}
			return n
		}
		return cmp.Compare(rank(a), rank(b))
	})
	return out[:min(len(out), 3)]
}

func (s *Server) front(ctx context.Context, id string, size int) ([]byte, error) {
	return s.frontOf(ctx, id, size, 800)
}

// frontOf fetches a front cover in one of the archive's sizes and gives it back no larger than most.
func (s *Server) frontOf(ctx context.Context, id string, size, most int) ([]byte, error) {
	b, code, err := s.fetch(ctx, s.archive, fmt.Sprintf("%s/release-group/%s/front-%d", s.urls.pictures, id, size), 15<<20)
	if err != nil {
		return nil, err
	}
	if code == 404 {
		return nil, errNone
	}
	if code != 200 {
		return nil, fmt.Errorf("the picture archive answered %d", code)
	}
	if b = shrink(b, most); len(b) == 0 {
		return nil, errNone
	}
	return b, nil
}

// ---------- Looking through the whole library

type finder struct {
	s     *Server
	what  string
	look  func(f *finder, ctx context.Context, again bool) (problem string)
	mu    sync.Mutex
	stop  context.CancelFunc
	wg    sync.WaitGroup
	State findState
}

type findState struct {
	Running bool   `json:"running"`
	Checked bool   `json:"checked"` // the albums without a cover have been counted
	Done    int    `json:"done"`
	All     int    `json:"all"`
	Found   int    `json:"found"`
	Album   string `json:"album"`
	Filled  int    `json:"filled"` // songs whose sure answer was taken by itself
	At      int64  `json:"at"`
	Problem string `json:"problem"`
}

func (f *finder) state() findState { f.mu.Lock(); defer f.mu.Unlock(); return f.State }

func (f *finder) start(again bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.State.Running {
		return
	}
	ctx, stop := context.WithCancel(context.Background())
	f.stop = stop
	f.State = findState{Running: true}
	f.wg.Go(func() {
		defer stop()
		problem := f.look(f, ctx, again)
		f.mu.Lock()
		f.State.Running, f.State.Album, f.State.At, f.State.Problem = false, "", time.Now().UnixMilli(), problem
		if f.State.All > 0 {
			log.Printf("%s: %d of %d found%s", f.what, f.State.Found, f.State.All, map[bool]string{true: ", stopped early"}[problem != "" || ctx.Err() != nil])
		}
		f.mu.Unlock()
	})
}

func (f *finder) end() {
	f.mu.Lock()
	if f.stop != nil {
		f.stop()
	}
	f.mu.Unlock()
	f.wg.Wait()
}

func (s *Server) lookForCovers(f *finder, ctx context.Context, again bool) string {
	before := time.Now()
	if !again {
		before = before.AddDate(0, -3, 0) // new covers are added all the time
	}
	albums, err := f.s.db.Artless(before.UnixMilli())
	if err != nil {
		log.Print("covers: ", err)
		return "Something went wrong on the server."
	}
	bare := []store.Album{}
	for _, al := range albums {
		if ctx.Err() != nil {
			return ""
		}
		if b, _, err := f.s.picOf(0, al.ID, 320); err == nil && len(b) == 0 {
			bare = append(bare, al)
		}
	}
	f.mu.Lock()
	f.State.All, f.State.Checked = len(bare), true
	f.mu.Unlock()
	failed := 0
	for _, al := range bare {
		f.mu.Lock()
		f.State.Album = al.Name
		f.mu.Unlock()
		pic, err := f.one(ctx, al)
		if ctx.Err() != nil {
			return ""
		}
		if err != nil {
			if failed++; failed == 3 {
				log.Print("covers: ", err)
				return "The cover database does not answer. Grooly tries again later."
			}
		} else {
			failed = 0
			a := store.Art{Source: "none", At: time.Now().UnixMilli()}
			if pic != nil {
				a.Source, a.Body = "online", pic
			}
			if err := f.s.db.SaveArt(al.ID, a); err != nil {
				log.Print("covers: ", err)
				return "Something went wrong on the server."
			}
		}
		f.mu.Lock()
		f.State.Done++
		if pic != nil {
			f.State.Found++
		}
		f.mu.Unlock()
	}
	return ""
}

func (f *finder) one(ctx context.Context, al store.Album) ([]byte, error) {
	name, artist := store.PlainName(al.Name), al.Artist
	switch store.Norm(name) {
	case "", "unknown", "unknownalbum", "untitled", "music", "songs", "album":
		return nil, nil
	}
	if store.Norm(artist) == "variousartists" {
		if al.Year == 0 {
			return nil, nil
		}
		artist = ""
	}
	l, err := f.s.releases(ctx, name, artist)
	if err != nil {
		return nil, err
	}
	for _, x := range sure(al, l) {
		b, err := f.s.front(ctx, x.ID, 500)
		if err == nil {
			return b, nil
		}
		if !errors.Is(err, errNone) {
			return nil, err
		}
	}
	return nil, nil
}

// ---------- What the owner can do

func (s *Server) tidying(owner route) {
	owner("GET /api/v1/tidy", func(a *ask) (any, error) {
		found, err := s.db.Pictured("online", a.limit(60, 500))
		if err != nil {
			return nil, err
		}
		bare, err := s.db.Pictured("none", a.limit(60, 500))
		if err != nil {
			return nil, err
		}
		same, err := s.db.SplitAlbums(a.user.ID)
		if err != nil {
			return nil, err
		}
		joins, err := s.db.Joins()
		return m{"found": found, "bare": bare, "same": same, "joins": joins}, err
	})
	owner("POST /api/v1/covers", func(a *ask) (any, error) {
		if s.db.Setting("onlineCovers") != "1" {
			return nil, bad(409, "Switch on looking for covers first.")
		}
		s.find.start(true)
		return s.find.state(), nil
	})
	owner("DELETE /api/v1/covers", func(a *ask) (any, error) { s.find.end(); return s.find.state(), nil })
	owner("GET /api/v1/covers", func(a *ask) (any, error) {
		l, err := s.releases(watched(a.Context()), a.q("album"), a.q("artist"))
		if err != nil {
			log.Print("covers: ", err)
			return nil, bad(502, "The cover database does not answer right now. Try again in a minute.")
		}
		return l[:min(len(l), 18)], nil
	})
	owner("GET /api/v1/covers/{id}", func(a *ask) (any, error) {
		id := a.PathValue("id")
		if !mbid.MatchString(id) {
			return nil, bad(404, "There is no such cover.")
		}
		s.covers <- struct{}{}
		b, err := s.front(a.Context(), id, 250)
		<-s.covers
		if err != nil {
			return nil, bad(404, "There is no such cover.")
		}
		a.w.Header().Set("Content-Type", "image/jpeg")
		a.w.Header().Set("Cache-Control", "private, max-age=86400")
		a.w.Write(b)
		return done, nil
	})
	// The owner's own choice: a picture sent as it is, or one from the archive by ?from=.
	owner("PUT /api/v1/albums/{id}/cover", func(a *ask) (any, error) {
		var pic []byte
		if from := a.q("from"); from != "" {
			if !mbid.MatchString(from) {
				return nil, bad(404, "There is no such cover.")
			}
			var err error
			if pic, err = s.front(a.Context(), from, 500); err != nil {
				return nil, bad(502, "This cover could not be fetched. Try again in a minute.")
			}
		} else {
			b, err := io.ReadAll(http.MaxBytesReader(a.w, a.Body, 20<<20))
			if err != nil {
				return nil, bad(413, "This picture is too large. The limit is 20 MB.")
			}
			if pic = shrink(b, 800); len(pic) == 0 {
				return nil, bad(400, "Grooly cannot read this picture. Use a JPEG, PNG, GIF or WebP file.")
			}
		}
		if err := s.known(a); err != nil {
			return nil, err
		}
		return m{}, s.db.SaveArt(a.id("id"), store.Art{Source: "owner", Body: pic, At: time.Now().UnixMilli()})
	})
	owner("DELETE /api/v1/albums/{id}/cover", func(a *ask) (any, error) {
		if err := s.known(a); err != nil {
			return nil, err
		}
		return m{}, s.db.SaveArt(a.id("id"), store.Art{Source: "off", At: time.Now().UnixMilli()})
	})
	owner("GET /api/v1/albums/{id}/art", func(a *ask) (any, error) {
		x, err := s.db.Art(a.id("id"))
		return m{"source": x.Source}, err
	})

	type group struct {
		To   string
		From []string
	}
	owner("POST /api/v1/joins", func(a *ask) (any, error) {
		var b group
		if err := a.body(&b); err != nil {
			return nil, err
		}
		to := ids([]string{b.To})
		if len(to) == 0 || len(b.From) > 200 {
			return nil, bad(400, "Choose at least two albums.")
		}
		return m{}, s.db.JoinAlbums(to[0], ids(b.From))
	})
	owner("DELETE /api/v1/joins/{id}", func(a *ask) (any, error) { return m{}, s.db.SplitAlbum(a.id("id")) })
	owner("POST /api/v1/apart", func(a *ask) (any, error) {
		var b group
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.KeepApart(ids(b.From))
	})
}

func (s *Server) known(a *ask) error { _, _, err := s.db.Album(a.user.ID, a.id("id")); return err }
