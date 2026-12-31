// Package api answers the web client and the phone app.
package api

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"grooly/store"
)

// Version may be set when building: -ldflags "-X grooly/api.Version=1.2.3".
var Version = "0.1.0"

type Server struct {
	Data      string
	SetupCode string // needed to become the owner from another computer
	db        *store.Store
	scan      scanner
	find      finder
	faces     finder      // pictures of artists
	lookups   finder      // missing details of songs
	unseen    atomic.Bool // the owner hid the home notice until this run is over
	shop      turn        // Apple allows about twenty questions a minute
	volume    measurer
	copies    *copying
	casting   *casting
	fetching  *fetcher // songs of approved requests
	drafts    drafts
	files     sync.Mutex    // held while music files are read or moved
	looking   sync.Mutex    // one playlist at a time
	rest      time.Duration // before a playlist is looked at again by hand
	photos    *http.Client
	turn      turn
	archive   *http.Client
	tries     tries
	pairs     pairs
	web       fs.FS
	http      *http.Client
	urls      services
	draw      drawing
	covers    chan struct{} // pictures fetched from the archive at the same time
	linked    chan struct{} // pictures of pasted links fetched at the same time
	hashing   chan struct{}
}

func New(db *store.Store, data string, web fs.FS) *Server {
	s := &Server{Data: data, SetupCode: rand.Text()[:8], db: db, web: web, urls: public, covers: make(chan struct{}, 3), linked: make(chan struct{}, 8), draw: drawing{slots: make(chan struct{}, 3), patience: 4 * time.Second}, hashing: make(chan struct{}, 2), rest: 30 * time.Second}
	leftBackups(data)
	s.copies = newCopying(s)
	s.casting = newCasting(s)
	s.fetching = newFetcher(s)
	s.scan.s, s.find.s, s.faces.s, s.volume.s, s.turn.gap = s, s, s, s, pause
	s.lookups.s, s.lookups.what, s.lookups.look, s.shop.gap = s, "details", s.lookForDetails, 3*time.Second
	s.find.what, s.find.look, s.faces.what, s.faces.look = "covers", s.lookForCovers, "artist pictures", s.lookForFaces
	s.archive = &http.Client{Timeout: 25 * time.Second, CheckRedirect: archiveOnly}
	s.photos = &http.Client{Timeout: 25 * time.Second, CheckRedirect: commonsOnly}
	if db.Setting("spotifyLists") == "1" && db.Setting("linkSongs") == "" { // its name while it was only for Spotify
		if err := db.Set("linkSongs", "1"); err != nil {
			log.Print("problem: ", err)
		}
	}
	if db.Setting("id") == "" { // lets the phone app know this server again when its address changes
		if err := db.Set("id", rand.Text()); err != nil {
			log.Print("problem: ", err)
		}
	}
	s.http = &http.Client{Timeout: 12 * time.Second, CheckRedirect: func(r *http.Request, via []*http.Request) error {
		if len(via) > 3 || r.URL.Host != via[0].URL.Host { // never led to another address
			return http.ErrUseLastResponse
		}
		return nil
	}}
	return s
}

type ask struct {
	*http.Request
	w     http.ResponseWriter
	user  store.User
	token string
	dev   string
}

func (a *ask) id(k string) int64 { n, _ := strconv.ParseInt(a.PathValue(k), 10, 64); return n }
func (a *ask) q(k string) string { return a.URL.Query().Get(k) }
func (a *ask) limit(d, m int) int {
	n, _ := strconv.Atoi(a.q("limit"))
	return min(max(orr(n, d), 1), m)
}
func (a *ask) skip() int { n, _ := strconv.Atoi(a.q("skip")); return max(n, 0) }
func (a *ask) body(v any) error {
	if err := json.NewDecoder(http.MaxBytesReader(a.w, a.Body, 4<<20)).Decode(v); err != nil {
		return store.Said{Code: 400, Text: "Grooly did not understand this request."}
	}
	return nil
}

// now is the time where the person is: tz is a name such as Asia/Kolkata, or minutes ahead of UTC.
func (a *ask) now() time.Time {
	if n, err := strconv.Atoi(a.q("tz")); err == nil && n > -1500 && n < 1500 {
		return time.Now().In(time.FixedZone("", n*60))
	}
	if l, err := time.LoadLocation(a.q("tz")); err == nil && a.q("tz") != "" {
		return time.Now().In(l)
	}
	return time.Now()
}

func orr(a, b int) int {
	if a != 0 {
		return a
	}
	return b
}

type m = map[string]any

func ids(l []string) []int64 {
	out := make([]int64, 0, len(l))
	for _, x := range l {
		if n, err := strconv.ParseInt(x, 10, 64); err == nil {
			out = append(out, n)
		}
	}
	return out
}

func send(w http.ResponseWriter, v any, err error) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	if err != nil {
		said := store.Said{Code: 500, Text: "Something went wrong on the server."}
		if !errors.As(err, &said) && !errors.Is(err, context.Canceled) {
			log.Print("problem: ", err)
		}
		w.WriteHeader(said.Code)
		v = m{"error": said.Text}
	}
	json.NewEncoder(w).Encode(v)
}

func bad(code int, text string) error { return store.Said{Code: code, Text: text} }

const cookie = "grooly"

func token(r *http.Request) string {
	if t, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer "); ok {
		return t
	}
	if c, err := r.Cookie(cookie); err == nil {
		return c.Value
	}
	return ""
}

// Handler lists every address. Each one names who may use it.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	open := func(p string, f func(*ask) (any, error)) {
		mux.HandleFunc(p, func(w http.ResponseWriter, r *http.Request) {
			v, err := f(&ask{Request: r, w: w, token: token(r)})
			if v != done || err != nil {
				send(w, v, err)
			}
		})
	}
	user := func(p string, f func(*ask) (any, error)) {
		open(p, func(a *ask) (v any, err error) {
			if a.user, a.dev, err = s.db.Who(a.token); err != nil {
				return
			}
			return f(a)
		})
	}
	member := func(p string, f func(*ask) (any, error)) { // everyone except guests, who keep nothing
		user(p, func(a *ask) (any, error) {
			if a.user.Role == "guest" {
				return nil, bad(403, "Guests can listen, but not change or keep anything.")
			}
			return f(a)
		})
	}
	owner := func(p string, f func(*ask) (any, error)) {
		user(p, func(a *ask) (any, error) {
			if a.user.Role != "owner" {
				return nil, bad(403, "Only the owner of this server can do this.")
			}
			return f(a)
		})
	}
	s.people(open, user, member, owner)
	s.music(user, member)
	s.adding(member, owner)
	s.downloading(owner)
	s.running(owner)
	s.tidying(owner)
	s.details(user, owner)
	s.editingSongs(owner)
	s.lookingUp(owner)
	s.settingUp(owner)
	s.aboutArtists(user, member, owner)
	s.measuring(owner)
	s.sizes(user, owner)
	s.speaking(user, owner, mux)
	mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		send(w, nil, bad(404, "There is nothing at this address."))
	})
	mux.HandleFunc("/", s.page)

	safe := http.NewCrossOriginProtection()
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "same-origin")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Content-Security-Policy", "default-src 'self'; img-src 'self' data: blob:; media-src 'self' blob:; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'")
		safe.Handler(mux).ServeHTTP(w, r)
	})
}

type finished struct{}

var done any = finished{} // the answer was already written

func (s *Server) page(w http.ResponseWriter, r *http.Request) {
	if r.Method != "GET" && r.Method != "HEAD" {
		send(w, nil, bad(405, "This is not possible here."))
		return
	}
	p := strings.TrimPrefix(r.URL.Path, "/")
	if st, err := fs.Stat(s.web, p); p == "" || err != nil || st.IsDir() {
		if filepath.Ext(p) != "" && strings.HasPrefix(p, "assets/") {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Cache-Control", "no-cache")
		http.ServeFileFS(w, r, s.web, "index.html")
		return
	}
	if strings.HasPrefix(p, "assets/") {
		w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
	}
	http.ServeFileFS(w, r, s.web, p)
}

// ---------- Slowing down password guessing

type tries struct {
	sync.Mutex
	l map[string]*try
}
type try struct {
	n     int
	until time.Time
}

func (t *tries) wait(keys ...string) time.Duration {
	t.Lock()
	defer t.Unlock()
	var d time.Duration
	for _, k := range keys {
		if x := t.l[k]; x != nil {
			d = max(d, time.Until(x.until))
		}
	}
	return d
}

func (t *tries) failed(limit int, keys ...string) {
	t.Lock()
	defer t.Unlock()
	if t.l == nil || len(t.l) > 10_000 {
		t.l = map[string]*try{}
	}
	for _, k := range keys {
		x := t.l[k]
		if x == nil {
			x = &try{}
			t.l[k] = x
		}
		if x.n++; x.n >= limit {
			x.until = time.Now().Add(min(time.Duration(1<<min(x.n-limit, 10))*15*time.Second, 15*time.Minute))
		}
	}
}

func (t *tries) ok(keys ...string) {
	t.Lock()
	for _, k := range keys {
		delete(t.l, k)
	}
	t.Unlock()
}

func address(r *http.Request) string {
	h, _, _ := net.SplitHostPort(r.RemoteAddr)
	return h
}

// here is true only for a browser on this very computer, not one passed on by a proxy.
func here(r *http.Request) bool {
	ip := net.ParseIP(address(r))
	return ip != nil && ip.IsLoopback() && r.Header.Get("X-Forwarded-For") == "" && r.Header.Get("Forwarded") == "" && r.Header.Get("X-Real-Ip") == ""
}

func copyTo(path string, from io.Reader, most int64) (int64, error) {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
	if err != nil {
		return 0, err
	}
	n, err := io.Copy(f, io.LimitReader(from, most+1))
	if e := f.Close(); err == nil {
		err = e
	}
	if err == nil && n > most {
		err = bad(413, "This file is too large.")
	}
	return n, err
}
