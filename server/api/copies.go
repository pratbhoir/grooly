package api

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io/fs"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Smaller copies of songs, for mobile data and small phones. ffmpeg makes one when somebody asks for it,
// and it is kept in the data folder up to a limit. The music files are only read.

var (
	qualities = []string{"original", "high", "normal", "saving"} // from best to smallest
	kbps      = map[string]int{"high": 256, "normal": 128, "saving": 64}
	errLeft   = errors.New("nobody waits for this copy any more")
)

type copying struct {
	s       *Server
	mu      sync.Mutex
	free    *sync.Cond
	busy    int
	plays   int // people waiting to listen, who go before downloads
	jobs    map[string]*copyJob
	ctx     context.Context
	stop    context.CancelFunc
	ended   bool
	wg      sync.WaitGroup
	tidying sync.Mutex
	knows   struct {
		ff   string
		opus bool
	}
}

type copyJob struct {
	done    chan struct{}
	waiting int
	play    bool // somebody wants to listen now
	started bool
	err     error
}

type copyState struct {
	Ready   bool   `json:"ready"`
	Offer   bool   `json:"offer"`
	Highest string `json:"highest"`
	Most    int    `json:"most"`  // songs at the same time
	Limit   int    `json:"limit"` // GB
	Used    int64  `json:"used"`
	Count   int    `json:"count"`
	Making  int    `json:"making"`
}

func (c *copying) dir() string { return filepath.Join(c.s.Data, "copies") }

func (c *copying) number(k string, otherwise, low, high int) int {
	n, err := strconv.Atoi(c.s.db.Setting(k))
	if err != nil {
		return otherwise
	}
	return min(max(n, low), high)
}
func (c *copying) most() int  { return c.number("copiesMost", 2, 1, 8) }
func (c *copying) limit() int { return c.number("copiesLimit", 10, 1, 10000) }
func (c *copying) highest() string {
	if h := c.s.db.Setting("copiesHighest"); slices.Contains(qualities, h) {
		return h
	}
	return "original"
}

// offers says if smaller copies can be had: ffmpeg is there and the owner has not switched them off.
func (c *copying) offers() bool { return c.s.db.Setting("copies") != "0" && ffmpeg() != "" }

func (c *copying) list() []string {
	if !c.offers() {
		return qualities[:1]
	}
	return qualities[slices.Index(qualities, c.highest()):]
}

func (c *copying) state() copyState {
	x := copyState{Ready: ffmpeg() != "", Offer: c.s.db.Setting("copies") != "0", Highest: c.highest(), Most: c.most(), Limit: c.limit()}
	for _, f := range c.kept() {
		x.Used += f.Size()
		x.Count++
	}
	c.mu.Lock()
	x.Making = c.busy
	c.mu.Unlock()
	return x
}

func (c *copying) kept() (l []fs.FileInfo) {
	es, _ := os.ReadDir(c.dir())
	for _, e := range es {
		if x := filepath.Ext(e.Name()); x != ".opus" && x != ".m4a" && x != ".flac" {
			continue
		}
		if f, err := e.Info(); err == nil && f.Mode().IsRegular() {
			l = append(l, f)
		}
	}
	return l
}

// tidy removes the copies that were not used for the longest time, until the rest fits.
func (c *copying) tidy(limit int64) {
	c.tidying.Lock()
	defer c.tidying.Unlock()
	l, used := c.kept(), int64(0)
	for _, f := range l {
		used += f.Size()
	}
	slices.SortFunc(l, func(a, b fs.FileInfo) int { return a.ModTime().Compare(b.ModTime()) })
	for _, f := range l {
		if used <= limit {
			return
		}
		if os.Remove(filepath.Join(c.dir(), f.Name())) == nil { // one being played stays on Windows until next time
			used -= f.Size()
		}
	}
}

// pick decides what somebody gets. "" is the file itself.
func (c *copying) pick(want, as, format string, size, ms int64) (quality, ext string) {
	if !c.offers() {
		return "", ""
	}
	asked := slices.Contains(qualities, want)
	quality = qualities[max(slices.Index(qualities, want), slices.Index(qualities, c.highest()), 0)]
	rate := 0
	if ms > 0 {
		rate = int(size * 8 / ms)
	}
	// Few players know these: Windows Media, AIFF, and Apple's lossless kind of M4A.
	odd := format == "wma" || format == "aiff" || format == "m4a" && rate > 500
	if quality == "original" {
		if !odd || !asked {
			return "", ""
		}
		if format != "wma" {
			return "lossless", "flac"
		}
		quality = "high"
	}
	// A file that is small already would only lose quality.
	if !odd && format != "flac" && format != "wav" && rate > 0 && rate <= kbps[quality]*115/100 {
		return "", ""
	}
	if as == "aac" || !c.opus() {
		return quality, "m4a"
	}
	return quality, "opus"
}

// opus says if this ffmpeg can make Opus. Nearly all can.
func (c *copying) opus() bool {
	ff := ffmpeg()
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.knows.ff != ff {
		k := exec.Command(ff, "-hide_banner", "-encoders")
		var b strings.Builder
		k.Stdout, k.WaitDelay = &b, 5*time.Second
		if err := runQuietly(k); err != nil {
			return false
		}
		c.knows.ff, c.knows.opus = ff, strings.Contains(b.String(), "libopus")
	}
	return c.knows.opus
}

// get gives the path of a copy, and makes it first if needed. People who ask for the same one share the work.
func (c *copying) get(ctx context.Context, src string, st fs.FileInfo, quality, ext string, play bool) (string, error) {
	h := sha256.Sum256(fmt.Appendf(nil, "%s|%d|%d", src, st.Size(), st.ModTime().UnixNano()))
	name := hex.EncodeToString(h[:12]) + "-" + quality + "." + ext
	at := filepath.Join(c.dir(), name)
	if f, err := os.Stat(at); err == nil {
		if time.Since(f.ModTime()) > time.Hour { // remembers when it was last used
			os.Chtimes(at, time.Time{}, time.Now())
		}
		return at, nil
	}
	c.mu.Lock()
	if c.ended {
		c.mu.Unlock()
		return "", errLeft
	}
	j := c.jobs[name]
	if j == nil {
		j = &copyJob{done: make(chan struct{})}
		c.jobs[name] = j
		c.wg.Go(func() { c.work(j, name, src, at, quality, ext) })
	}
	j.waiting++
	if play && !j.play {
		j.play = true
		if !j.started {
			c.plays++
		}
	}
	c.free.Broadcast()
	c.mu.Unlock()
	defer func() {
		c.mu.Lock()
		j.waiting--
		c.free.Broadcast()
		c.mu.Unlock()
	}()
	select {
	case <-j.done:
		return at, j.err
	case <-ctx.Done(): // the work goes on, so asking again is quick
		return "", errLeft
	}
}

func (c *copying) work(j *copyJob, name, src, at, quality, ext string) {
	c.mu.Lock()
	for j.waiting > 0 && !c.ended {
		most := c.most()
		if !j.play { // downloads leave a place for somebody who wants to listen
			most = max(most-1, 1)
		}
		if c.busy < most && (j.play || c.plays == 0) {
			break
		}
		c.free.Wait()
	}
	if j.play {
		c.plays--
	}
	j.started = true
	left := j.waiting == 0 || c.ended
	if left {
		delete(c.jobs, name)
	} else {
		c.busy++
	}
	c.mu.Unlock()
	if left {
		j.err = errLeft
		close(j.done)
		return
	}
	j.err = c.make(src, at, quality, ext)
	c.mu.Lock()
	c.busy--
	delete(c.jobs, name)
	c.free.Broadcast()
	c.mu.Unlock()
	close(j.done)
	if j.err == nil {
		c.tidy(int64(c.limit()) << 30)
	}
}

func (c *copying) make(src, at, quality, ext string) error {
	if err := os.MkdirAll(c.dir(), 0o755); err != nil {
		return err
	}
	ctx, stop := context.WithTimeout(c.ctx, 10*time.Minute)
	defer stop()
	part := at + ".part"
	defer os.Remove(part)
	args := []string{"-hide_banner", "-nostdin", "-nostats", "-loglevel", "error", "-y", "-i", "file:" + src,
		"-map", "0:a:0", "-map_metadata", "-1", "-map_chapters", "-1"}
	rate := strconv.Itoa(kbps[quality]) + "k"
	switch ext {
	case "flac":
		args = append(args, "-c:a", "flac", "-f", "flac")
	case "m4a":
		args = append(args, "-ac", "2", "-c:a", "aac", "-b:a", rate, "-movflags", "+faststart", "-f", "mp4")
	default:
		args = append(args, "-ac", "2", "-ar", "48000", "-c:a", "libopus", "-b:a", rate, "-f", "ogg")
	}
	k := exec.CommandContext(ctx, ffmpeg(), append(args, "file:"+part)...)
	var said strings.Builder
	k.Stderr, k.WaitDelay = &said, 5*time.Second
	if err := runQuietly(k); err != nil {
		if ctx.Err() == nil {
			log.Printf("smaller files: %s: %v %s", src, err, strings.TrimSpace(said.String()[:min(said.Len(), 300)]))
		}
		return err
	}
	if f, err := os.Stat(part); err != nil || f.Size() < 200 {
		return errors.New("ffmpeg made nothing")
	}
	return os.Rename(part, at)
}

// end waits for copies in the making. Unfinished ones are thrown away.
func (c *copying) end() {
	c.mu.Lock()
	c.ended = true
	c.free.Broadcast()
	c.mu.Unlock()
	c.stop()
	c.wg.Wait()
}

func newCopying(s *Server) *copying {
	c := &copying{s: s, jobs: map[string]*copyJob{}}
	c.free = sync.NewCond(&c.mu)
	c.ctx, c.stop = context.WithCancel(context.Background())
	old, _ := filepath.Glob(filepath.Join(c.dir(), "*.part")) // left over when the computer was switched off
	for _, p := range old {
		os.Remove(p)
	}
	return c
}

// ---------- Sending a song

func (s *Server) audio(a *ask) (any, error) {
	err := s.sendSong(a, a.id("id"), a.q("quality"), a.q("as"), a.q("for") != "keep")
	if err != nil {
		return nil, err
	}
	return done, nil
}

// sendSong sends a song the person may hear, or a smaller copy of it. play says somebody listens now.
func (s *Server) sendSong(a *ask, id int64, want, as string, play bool) error {
	// Addresses hold only an ID, so nobody can ask for any other file on the computer.
	path, format, ms, err := s.db.File(a.user.ID, id)
	if err != nil {
		return err
	}
	gone := bad(404, "The file cannot be read. Is the music drive connected?")
	f, err := os.Open(path)
	if err != nil {
		return gone
	}
	defer func() { f.Close() }()
	st, err := f.Stat()
	if err != nil {
		return gone
	}
	s.volume.last.Store(time.Now().UnixMilli())
	head := a.w.Header()
	kind, got := mime[format], "original"
	if quality, ext := s.copies.pick(want, as, format, st.Size(), ms); quality != "" {
		at, err := s.copies.get(a.Context(), path, st, quality, ext, play)
		if a.Context().Err() != nil {
			return nil
		}
		if err == nil {
			var small *os.File
			if small, err = os.Open(at); err == nil {
				f.Close()
				f = small
				kind, got = mime[ext], quality
				head.Set("ETag", `"`+strings.TrimSuffix(filepath.Base(at), filepath.Ext(at))+`"`)
			}
		} // otherwise the song itself: better large than silent
	}
	head.Set("Content-Type", kind)
	head.Set("Cache-Control", "private, no-cache")
	head.Set("Grooly-Quality", got)
	http.ServeContent(a.w, a.Request, "", st.ModTime(), f)
	return nil
}

func (s *Server) sizes(user, owner route) {
	user("GET /api/v1/qualities", func(a *ask) (any, error) { return s.copies.list(), nil })
	owner("DELETE /api/v1/copies", func(a *ask) (any, error) { s.copies.tidy(0); return s.copies.state(), nil })
}

type copyChoice struct {
	Offer       *bool
	Highest     *string
	Most, Limit *int
}

func (s *Server) chooseCopies(b copyChoice) error {
	set := map[string]string{}
	if b.Offer != nil {
		set["copies"] = map[bool]string{true: "1", false: "0"}[*b.Offer]
	}
	if b.Highest != nil {
		if !slices.Contains(qualities, *b.Highest) {
			return bad(400, "Grooly does not know this quality.")
		}
		set["copiesHighest"] = *b.Highest
	}
	if b.Most != nil {
		set["copiesMost"] = strconv.Itoa(min(max(*b.Most, 1), 8))
	}
	if b.Limit != nil {
		set["copiesLimit"] = strconv.Itoa(min(max(*b.Limit, 1), 10000))
	}
	for k, v := range set {
		if err := s.db.Set(k, v); err != nil {
			return err
		}
	}
	if b.Limit != nil {
		s.copies.tidy(int64(s.copies.limit()) << 30)
	}
	s.copies.mu.Lock()
	s.copies.free.Broadcast()
	s.copies.mu.Unlock()
	return nil
}
