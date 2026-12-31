package api

import (
	"context"
	"errors"
	"log"
	"maps"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"

	"grooly/store"
)

type scanner struct {
	s     *Server
	mu    sync.Mutex
	stop  context.CancelFunc
	next  sweep // asked for while running
	wg    sync.WaitGroup
	ctx   context.Context // ends when the server stops
	loud  sync.Mutex      // held while loudness is read
	State scanState
}

type scanState struct {
	Running  bool     `json:"running"`
	Quiet    bool     `json:"quiet"` // only looks for songs that just arrived
	Folder   string   `json:"folder"`
	Done     int      `json:"done"`
	All      int      `json:"all"`
	At       int64    `json:"at"` // when the last one ended
	New      int      `json:"new"`
	Changed  int      `json:"changed"`
	Missing  int      `json:"missing"`
	Problems []string `json:"problems"`
}

func (c *scanner) state() scanState { c.mu.Lock(); defer c.mu.Unlock(); return c.State }

// sweep says what to look through: everything, or only some folders.
type sweep struct {
	all, last bool // last: no more songs are on their way, so the other work for new songs can begin
	some      map[int64]bool
}

// start looks through every music folder. Asked while running, it runs once more afterwards.
func (c *scanner) start() { c.begin(sweep{all: true, last: true}) }

// only looks through one folder, for songs that Grooly itself put there.
func (c *scanner) only(folder int64, last bool) {
	c.begin(sweep{last: last, some: map[int64]bool{folder: true}})
}

func (c *scanner) begin(x sweep) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.State.Running {
		some := map[int64]bool{}
		maps.Copy(some, c.next.some)
		maps.Copy(some, x.some)
		c.next = sweep{c.next.all || x.all, c.next.last || x.last, some}
		return
	}
	if c.ctx == nil || c.ctx.Err() != nil {
		c.ctx, c.stop = context.WithCancel(context.Background())
	}
	ctx := c.ctx
	c.State = scanState{Running: true, Quiet: !x.all, At: c.State.At, Problems: []string{}}
	c.wg.Go(func() {
		for {
			c.run(ctx, x)
			c.mu.Lock()
			x, c.next = c.next, sweep{}
			if !x.all && len(x.some) == 0 || ctx.Err() != nil {
				c.State.Running, c.State.At, c.State.Folder = false, time.Now().UnixMilli(), ""
				c.mu.Unlock()
				return
			}
			c.State.Quiet = !x.all
			c.mu.Unlock()
		}
	})
}

func (c *scanner) run(ctx context.Context, x sweep) {
	began := time.Now()
	folders, err := c.s.db.Folders()
	if err != nil {
		log.Print("scan: ", err)
	}
	note := func(p string) {
		c.mu.Lock()
		if len(c.State.Problems) < 100 {
			c.State.Problems = append(c.State.Problems, p)
		}
		c.mu.Unlock()
	}
	for _, f := range folders {
		if !x.all && !x.some[f.ID] {
			continue
		}
		c.mu.Lock()
		c.State.Folder, c.State.Done, c.State.All = f.Path, 0, 0
		c.mu.Unlock()
		c.s.files.Lock()
		rep, err := c.s.db.Scan(ctx, f, min(max(runtime.NumCPU(), 4), 8), func(done, all int) {
			c.mu.Lock()
			c.State.Done, c.State.All = done, all
			c.mu.Unlock()
		})
		c.s.files.Unlock()
		if err != nil {
			if ctx.Err() == nil {
				note(f.Path + ": " + err.Error())
			}
			continue
		}
		c.mu.Lock()
		c.State.New, c.State.Changed, c.State.Missing = c.State.New+rep.New, c.State.Changed+rep.Changed+rep.Moved, c.State.Missing+rep.Missing
		c.mu.Unlock()
		for _, p := range rep.BadFolders {
			note("Could not open the folder " + p)
		}
		for _, p := range rep.Problems {
			note(p)
		}
		log.Printf("scan: %s: %d files, %d new, %d changed, %d moved, %d missing, %s", f.Path, rep.Files, rep.New, rep.Changed, rep.Moved, rep.Missing, rep.Total.Round(time.Millisecond))
	}
	if ctx.Err() == nil {
		err := c.s.db.FillGaps()
		if err == nil && x.all { // only then is it sure that a file without a song is gone
			err = c.s.db.LostDownloads(began)
		}
		if err != nil {
			log.Print("requests: ", err)
		}
		if !x.last {
			return
		}
		c.wg.Go(func() { // on a large library the first time takes minutes, so nothing waits for it
			defer c.s.volume.start()
			if !c.loud.TryLock() {
				return
			}
			defer c.loud.Unlock()
			if err := c.s.db.ReadLevels(ctx); err != nil && ctx.Err() == nil {
				log.Print("loudness: ", err)
			}
		})
		if c.s.db.Setting("onlineCovers") == "1" {
			c.s.find.start(false)
		}
		if c.s.db.Setting("onlineFaces") == "1" {
			c.s.faces.start(false)
		}
		if c.s.db.Setting("onlineDetails") == "1" {
			c.s.lookups.start(false)
		}
	}
}

// Keep scans now and then every hour, until the server stops.
func (s *Server) Keep(ctx context.Context) {
	if l, err := s.db.Folders(); err == nil && len(l) > 0 {
		s.scan.start()
	}
	s.fetching.start()
	s.fetching.wg.Go(s.fetching.watch)
	t := time.NewTicker(time.Hour)
	defer t.Stop()
	for {
		select {
		case <-t.C:
			s.scan.start()
		case <-ctx.Done():
			s.Stop()
			return
		}
	}
}

func (s *Server) Stop() {
	s.fetching.end()
	s.scan.mu.Lock()
	if s.scan.stop != nil {
		s.scan.stop()
	}
	s.scan.mu.Unlock()
	s.scan.wg.Wait()
	s.find.end()
	s.faces.end()
	s.lookups.end()
	s.volume.end()
	s.casting.end()
	s.copies.end()
}

func (s *Server) running(owner route) {
	owner("GET /api/v1/server", func(a *ask) (any, error) {
		t, err := s.db.Totals()
		return m{"version": Version, "totals": t, "scan": s.scan.state(), "autoApprove": s.db.Setting("autoApprove") == "1",
			"onlineLyrics": s.db.Setting("onlineLyrics") == "1", "onlineCovers": s.db.Setting("onlineCovers") == "1", "covers": s.find.state(),
			"onlineFaces": s.db.Setting("onlineFaces") == "1", "faces": s.faces.state(), "volume": s.volume.state(), "copies": s.copies.state(),
			"speakersAway": s.db.Setting("speakersAway") == "1", "googleKey": s.db.Setting("googleKey") != "", "linkSongs": s.db.Setting("linkSongs") == "1", "tidy": s.db.Tidying(), "review": s.waitingForYou(), "reviewHidden": s.hidden(), "detailsHidden": s.unseen.Load(),
			"onlineDetails": s.db.Setting("onlineDetails") == "1", "fillSure": s.db.Setting("fillSure") != "0", "askApple": s.db.Setting("askApple") == "1", "details": s.lookups.state()}, err
	})
	owner("PUT /api/v1/server", func(a *ask) (any, error) {
		var b struct {
			AutoApprove, OnlineLyrics, OnlineCovers, OnlineFaces, Measure *bool
			SpeakersAway, OnlineDetails, FillSure, AskApple, LinkSongs    *bool
			GoogleKey                                                     *string
			Copies                                                        *copyChoice
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		for k, v := range map[string]*bool{"autoApprove": b.AutoApprove, "onlineLyrics": b.OnlineLyrics, "onlineCovers": b.OnlineCovers, "onlineFaces": b.OnlineFaces, "measure": b.Measure, "speakersAway": b.SpeakersAway, "onlineDetails": b.OnlineDetails, "fillSure": b.FillSure, "askApple": b.AskApple, "linkSongs": b.LinkSongs} {
			if v != nil {
				if err := s.db.Set(k, map[bool]string{true: "1", false: "0"}[*v]); err != nil {
					return nil, err
				}
			}
		}
		if b.OnlineDetails != nil {
			if *b.OnlineDetails {
				// Songs added from now on may be filled in by themselves; those already here are shown first.
				if err := s.db.Set("detailsSince", strconv.FormatInt(time.Now().UnixMilli(), 10)); err != nil {
					return nil, err
				}
				s.lookups.start(false)
			} else {
				s.lookups.end()
			}
		}
		if b.Copies != nil {
			if err := s.chooseCopies(*b.Copies); err != nil {
				return nil, err
			}
		}
		if b.OnlineCovers != nil {
			if *b.OnlineCovers {
				s.find.start(false)
			} else {
				s.find.end()
			}
		}
		if b.OnlineFaces != nil {
			if *b.OnlineFaces {
				s.faces.start(false)
			} else {
				s.faces.end()
			}
		}
		if b.Measure != nil {
			if *b.Measure {
				s.volume.start()
			} else {
				s.volume.end()
			}
		}
		if b.GoogleKey != nil {
			return m{}, s.db.Set("googleKey", strings.TrimSpace(*b.GoogleKey))
		}
		return m{}, nil
	})
	owner("POST /api/v1/scan", func(a *ask) (any, error) { s.scan.start(); return s.scan.state(), nil })
	owner("GET /api/v1/scan", func(a *ask) (any, error) { return s.scan.state(), nil })
	owner("GET /api/v1/folders", func(a *ask) (any, error) { return s.db.Folders() })
	type folder struct{ Path, Lang string }
	owner("POST /api/v1/folders", func(a *ask) (any, error) {
		var b folder
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if err := s.db.AddFolder(b.Path, b.Lang); err != nil {
			return nil, err
		}
		s.scan.start()
		return m{}, nil
	})
	owner("PUT /api/v1/folders/{id}", func(a *ask) (any, error) {
		var b folder
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.FolderLang(a.id("id"), b.Lang)
	})
	owner("DELETE /api/v1/folders/{id}", func(a *ask) (any, error) { return m{}, s.db.RemoveFolder(a.id("id")) })
	owner("GET /api/v1/disk", disk)
	owner("GET /api/v1/backup", func(a *ask) (any, error) {
		at := filepath.Join(s.Data, "backup-"+time.Now().Format("20060102-150405.000")+".db")
		defer func() { go discard(at) }()
		if err := s.db.Backup(at); err != nil {
			return nil, err
		}
		a.w.Header().Set("Content-Disposition", `attachment; filename="grooly-`+time.Now().Format("2006-01-02")+`.db"`)
		a.w.Header().Set("Cache-Control", "no-store")
		http.ServeFile(a.w, a.Request, at)
		return done, nil
	})
}

// discard deletes a file that was just sent. Windows may hold on to it for a moment.
func discard(path string) {
	var err error
	for wait := 10 * time.Millisecond; wait < 20*time.Second; wait *= 2 {
		if err = os.Remove(path); err == nil || errors.Is(err, os.ErrNotExist) {
			return
		}
		time.Sleep(wait)
	}
	log.Print("could not delete ", path, ": ", err)
}

var sent = regexp.MustCompile(`^backup-\d{8}-\d{6}\.\d{3}\.db$`)

// leftBackups deletes downloads that were cut off when Grooly was closed. Each is as large as the database.
func leftBackups(data string) {
	l, _ := os.ReadDir(data)
	for _, f := range l {
		if f.Type().IsRegular() && sent.MatchString(f.Name()) {
			os.Remove(filepath.Join(data, f.Name()))
		}
	}
}

// disk lists folders on the server, so the owner can pick one instead of typing it.
func disk(a *ask) (any, error) {
	path := a.q("path")
	l := []store.Entry{}
	if path == "" {
		if runtime.GOOS != "windows" {
			path = "/"
		} else {
			for c := 'A'; c <= 'Z'; c++ {
				if d := string(c) + `:\`; exists(d) {
					l = append(l, store.Entry{Name: d, Path: d})
				}
			}
			return m{"path": "", "up": "", "folders": l}, nil
		}
	}
	path = filepath.Clean(path)
	if !filepath.IsAbs(path) {
		return nil, bad(400, "This folder cannot be opened.")
	}
	es, err := os.ReadDir(path)
	if err != nil {
		return nil, bad(400, "This folder cannot be opened.")
	}
	for _, e := range es {
		if e.IsDir() && !strings.HasPrefix(e.Name(), ".") && !strings.HasPrefix(e.Name(), "$") {
			l = append(l, store.Entry{Name: e.Name(), Path: filepath.Join(path, e.Name())})
		}
	}
	up := filepath.Dir(path)
	if up == path {
		up = ""
	}
	return m{"path": path, "up": up, "folders": l}, nil
}

func exists(p string) bool { _, err := os.Stat(p); return err == nil }
