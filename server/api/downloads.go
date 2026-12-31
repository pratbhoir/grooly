package api

import (
	"cmp"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"go.senan.xyz/taglib"

	"grooly/store"
)

// Songs of approved requests, fetched one after another: each is looked up on YouTube Music, and when a
// recording surely fits, yt-dlp gets its sound. Grooly writes the names and the cover into the file and puts it
// in the music folder, where the next scan finds it. All of this is off until the owner switches it on.

const (
	songMost  = 20 * time.Minute // longer ones are mixes and whole concerts
	roomLeast = 1 << 30          // free space that is always left on the drive
	settleAt  = 10               // songs after which they are added to the library, without waiting for the rest
)

var (
	errGone  = errors.New("this recording cannot be had") // another one may
	errSlow  = errors.New("YouTube wants a pause")
	tryAgain = []time.Duration{time.Minute, 10 * time.Minute, time.Hour}
)

// offer is a recording on YouTube Music.
type offer struct {
	store.Want
	disc string // the album's page
}

type fetchNow struct {
	ID      int64  `json:"id,string"`
	Request int64  `json:"request,string"`
	For     string `json:"for"`
	Title   string `json:"title"`
	Artist  string `json:"artist"`
	Step    string `json:"step"` // looking, downloading, adding
	Percent int    `json:"percent"`
}

type fetchState struct {
	On       bool             `json:"on"`
	Ready    bool             `json:"ready"`
	Version  string           `json:"version"` // of yt-dlp
	Format   string           `json:"format"`
	Folder   string           `json:"folder"`
	Problem  string           `json:"problem"`
	Until    int64            `json:"until"` // a pause that YouTube asked for
	Now      *fetchNow        `json:"now"`
	Waiting  int              `json:"waiting"`
	Placed   int              `json:"placed"`
	Failed   []store.Download `json:"failed"`
	Updating bool             `json:"updating"`
	Paused   bool             `json:"paused"` // by the owner

	Names     string    `json:"names"`
	Tree      string    `json:"tree"`
	Apart     string    `json:"apart"`     // the downloads folder, if there is one
	Inside    string    `json:"inside"`    // the folder inside the collection that new songs go to, if they do
	Root      string    `json:"root"`      // the whole path that new songs go to
	Offered   string    `json:"offered"`   // a folder on this computer that could become it
	Elsewhere int       `json:"elsewhere"` // downloaded songs in other folders than the chosen one
	Moving    moveState `json:"moving"`
	Hours     int       `json:"hours"`  // between two looks at a playlist
	Weekly    int       `json:"weekly"` // songs a week that a playlist may bring by itself
	Archive   bool      `json:"archive"`
	Tell      bool      `json:"tell"`
	Extras    bool      `json:"extras"` // lyrics and genre go into the files
}

type fetcher struct {
	s       *Server
	ctx     context.Context
	stop    context.CancelFunc
	wg      sync.WaitGroup
	wake    chan struct{}
	gap     time.Duration // between two songs, to be gentle
	hub     string        // where new versions of yt-dlp are
	sound   func(ctx context.Context, video, format, dir string, at func(int)) (string, error)
	changes sync.Mutex // one new version at a time
	moving  mover

	mu       sync.Mutex
	running  bool
	begun    bool
	halt     context.CancelFunc // ends the song in the making
	now      *fetchNow
	problem  string
	until    time.Time
	slow     int // pauses in a row
	fresh    int // files that wait for a scan
	updating bool
	knows    map[string]string // versions of the programs that were found
	broken   string            // the yt-dlp that could not be asked for its version
	albums   map[string]reached
	genres   map[string]string // by album, and by key of MusicBrainz
	seen     map[string]offer  // recordings that searches gave, by video
}

func newFetcher(s *Server) *fetcher {
	c := &fetcher{s: s, wake: make(chan struct{}, 1), gap: 4 * time.Second, hub: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/",
		knows: map[string]string{}, albums: map[string]reached{}, genres: map[string]string{}, seen: map[string]offer{}}
	c.sound = c.ytdlp
	c.ctx, c.stop = context.WithCancel(context.Background())
	left, _ := filepath.Glob(filepath.Join(c.dir(), "song-*")) // from when the computer was switched off
	for _, p := range left {
		os.RemoveAll(p)
	}
	return c
}

func (c *fetcher) dir() string   { return c.in("downloads") }
func (c *fetcher) tools() string { return c.in("tools") }

// in gives the whole path, because yt-dlp runs in a folder of its own.
func (c *fetcher) in(name string) string {
	p := filepath.Join(c.s.Data, name)
	if whole, err := filepath.Abs(p); err == nil {
		return whole
	}
	return p
}

func (c *fetcher) on() bool { return c.s.db.Setting("download") == "1" }

// start begins with the queue, or looks at it again.
func (c *fetcher) start() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.ctx.Err() != nil || !c.on() {
		return
	}
	if c.running {
		select {
		case c.wake <- struct{}{}:
		default:
		}
		return
	}
	c.running = true
	c.wg.Go(c.run)
}

// off ends the song in the making, which stays in the queue.
func (c *fetcher) off() {
	c.mu.Lock()
	if c.halt != nil {
		c.halt()
	}
	select {
	case c.wake <- struct{}{}:
	default:
	}
	c.mu.Unlock()
}

func (c *fetcher) end() {
	c.stop()
	c.wg.Wait()
}

func (c *fetcher) paused() bool { return c.s.db.Setting("downloadPaused") == "1" }

// drop ends the song in the making if it is one of these, for when it is not wanted any more or has to wait.
func (c *fetcher) drop(these func(*fetchNow) bool) {
	c.mu.Lock()
	if c.now != nil && c.halt != nil && these(c.now) {
		c.halt()
	}
	c.mu.Unlock()
}

// doing gives the song in the making, and why nothing goes on: paused, blocked or nothing.
func (c *fetcher) doing() (now *fetchNow, still string) {
	paused := c.on() && c.paused()
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.now != nil {
		n := *c.now
		now = &n
	}
	switch {
	case paused:
		still = "paused"
	case now == nil && (c.problem != "" || time.Now().Before(c.until)):
		still = "blocked"
	}
	return
}

func (c *fetcher) run() {
	for {
		c.mu.Lock()
		if c.ctx.Err() != nil || !c.on() {
			c.running, c.now, c.problem = false, nil, ""
			c.mu.Unlock()
			c.settle(true)
			return
		}
		begun, until := c.begun, c.until
		c.begun = true
		c.mu.Unlock()

		wait := time.Until(until)
		if wait <= 0 {
			wait = c.turn(!begun)
		}
		if wait > 0 {
			t := time.NewTimer(wait)
			select {
			case <-c.wake:
			case <-t.C:
			case <-c.ctx.Done():
			}
			t.Stop()
		}
	}
}

// turn gets one song, and says how long to wait before the next.
func (c *fetcher) turn(first bool) time.Duration {
	if err := c.s.db.QueueDownloads(first); err != nil {
		log.Print("downloads: ", err)
		return time.Minute
	}
	if c.paused() {
		c.say("")
		c.settle(true)
		return time.Hour
	}
	d, ok, at, err := c.s.db.NextDownload(time.Now())
	if err != nil {
		log.Print("downloads: ", err)
		return time.Minute
	}
	if !ok {
		c.say("")
		c.settle(true)
		if at > 0 {
			return max(time.Until(time.UnixMilli(at)), time.Second)
		}
		return time.Hour
	}
	folder, problem := c.ready()
	if c.say(problem); problem != "" {
		return time.Minute
	}
	c.one(d, folder)
	c.settle(false)
	return c.gap
}

func (c *fetcher) say(problem string) {
	c.mu.Lock()
	if problem != "" && problem != c.problem {
		log.Print("downloads: waiting: ", problem)
	}
	c.problem = problem
	c.mu.Unlock()
}

func (c *fetcher) step(what string, percent int) {
	c.mu.Lock()
	if c.now != nil {
		c.now.Step, c.now.Percent = what, percent
	}
	c.mu.Unlock()
}

// settle has the library read songs that were added. A downloads folder is small, so there every song can be
// played at once. In a large collection it waits for a few.
func (c *fetcher) settle(all bool) {
	f, ok := c.folder()
	few := settleAt
	if ok && c.s.apart(f) {
		few = 1
	}
	c.mu.Lock()
	due := c.fresh >= few || all && c.fresh > 0
	if due {
		c.fresh = 0
	}
	if all {
		clear(c.albums)
		clear(c.genres)
	}
	c.mu.Unlock()
	if due && ok && c.ctx.Err() == nil {
		c.s.scan.only(f.ID, all)
	}
}

// folder is where new songs go: the one the owner chose, or the first.
func (c *fetcher) folder() (store.Folder, bool) {
	l, err := c.s.db.Folders()
	if err != nil || len(l) == 0 {
		return store.Folder{}, false
	}
	for _, f := range l {
		if strconv.FormatInt(f.ID, 10) == c.s.db.Setting("downloadFolder") {
			return f, true
		}
	}
	return l[0], true
}

// ready says in plain words what is missing, if anything.
func (c *fetcher) ready() (folder store.Folder, problem string) {
	if name, _, _ := c.program(); name == "" {
		return folder, "yt-dlp was not found on the server. The Docker image of this version has it."
	}
	if ffmpeg() == "" {
		return folder, "ffmpeg was not found on the server. Downloads need it."
	}
	f, ok := c.folder()
	if !ok {
		return folder, "Add a music folder first, so that there is a place for the songs."
	}
	x := c.s.filing(f)
	if p := x.problem(); p != "" {
		return folder, p
	}
	for _, p := range []string{x.root, f.Path, c.s.Data} {
		if n, err := room(p); err == nil && n < roomLeast {
			return folder, "Less than 1 GB is free on the drive of " + p + ". Downloads go on when there is room."
		}
	}
	return f, ""
}

// one gets a single song, or decides what becomes of it.
func (c *fetcher) one(d store.Download, folder store.Folder) {
	ctx, stop := context.WithTimeout(c.ctx, 15*time.Minute)
	defer stop()
	c.mu.Lock()
	c.halt = stop
	c.now = &fetchNow{ID: d.ID, Request: d.Request, For: d.For, Title: d.Title, Artist: d.Artist, Step: "looking"}
	c.mu.Unlock()
	defer func() { c.mu.Lock(); c.halt, c.now = nil, nil; c.mu.Unlock() }()

	note := func(err error) {
		if err != nil {
			log.Print("downloads: ", err)
		}
	}
	if ok, err := c.s.db.Getting(d.ID); err != nil || !ok { // left out a moment ago
		note(err)
		return
	}
	log.Printf("downloads: %s - %s, for “%s” by %s", d.Artist, d.Title, d.For, d.By)
	why, err := c.get(ctx, d, folder)
	switch {
	case err == nil && why == "":
		c.mu.Lock()
		c.fresh++
		if d.Old != "" { // the wrong file is gone, so the right one should not have to wait
			c.fresh = settleAt
		}
		c.slow = 0
		c.mu.Unlock()
	case err == nil:
		log.Printf("downloads: %s - %s: %s", d.Artist, d.Title, why)
		note(c.s.db.DownloadFailed(d.ID, why))
	case errors.Is(ctx.Err(), context.Canceled): // switched off, or the server stops
		note(c.s.db.DownloadAgain(d.ID, d.Tries, time.Now()))
	case errors.Is(err, errSlow):
		c.mu.Lock()
		rest := min(15*time.Minute<<min(c.slow, 5), 6*time.Hour)
		c.slow++
		c.until = time.Now().Add(rest)
		c.problem = "YouTube asked for a pause, which happens after many songs."
		log.Printf("downloads: YouTube asked for a pause, until %s", c.until.Format("15:04"))
		c.mu.Unlock()
		note(c.s.db.DownloadAgain(d.ID, d.Tries, time.Now()))
	default:
		log.Printf("downloads: %s - %s: %v", d.Artist, d.Title, err)
		if d.Tries < len(tryAgain) {
			note(c.s.db.DownloadAgain(d.ID, d.Tries+1, time.Now().Add(tryAgain[d.Tries])))
			return
		}
		said := store.Said{Text: "It did not work after several tries. An update of yt-dlp often helps."}
		errors.As(err, &said)
		note(c.s.db.DownloadFailed(d.ID, said.Text))
	}
}

// get finds and downloads a song. why is set when only a person can help.
func (c *fetcher) get(ctx context.Context, d store.Download, folder store.Folder) (why string, err error) {
	if !d.Chosen { // it may have arrived in another way
		sure, l, err := c.s.db.Match(d.UserID, d.Want)
		if err != nil {
			return "", err
		}
		if sure {
			return "", c.s.db.LinkRequest(d.ID, l[0].ID)
		}
	}
	offers, err := c.offers(ctx, d)
	if err != nil {
		return "", err
	}
	if len(offers) == 0 {
		return "No recording on YouTube Music surely is this song. You can choose one.", nil
	}
	for _, o := range offers[:min(len(offers), 3)] {
		if p := c.s.db.DownloadedAs(o.Video); p != "" && exists(p) {
			if p != d.Old {
				if _, err := c.s.replacing(d, func() (string, error) { return p, nil }); err != nil {
					return "", err
				}
			}
			return "", c.s.db.Downloaded(d.ID, o.Video, p)
		}
		var path string
		if path, err = c.bring(ctx, o, d, folder); err == nil {
			log.Print("downloads: saved ", path)
			return "", c.s.db.Downloaded(d.ID, o.Video, path)
		}
		if !errors.Is(err, errGone) {
			return "", err
		}
	}
	return "YouTube does not give this recording: it is private, blocked in this country, only for signed-in people, or too long. You can choose another one.", nil
}

// offers are the recordings that may stand for a song, best first.
func (c *fetcher) offers(ctx context.Context, d store.Download) ([]offer, error) {
	// The same question is not always answered the same way, so a song that is not found is asked for in other words.
	by, _, _ := strings.Cut(d.Artist, ", ")
	asked := []string{asking(d.Want), strings.TrimSpace(d.Title + " " + by), asking(d.Want), strings.TrimSpace(d.Title + " song " + by)}
	if d.Album != "" {
		asked = slices.Insert(asked, 1, asked[0]+" "+d.Album)
	}
	type rated struct {
		offer
		n int
	}
	var l []rated
	for i, q := range asked {
		if i > 0 && c.gap > 0 {
			select {
			case <-time.After(time.Second):
			case <-ctx.Done():
				return nil, ctx.Err()
			}
		}
		found, err := c.search(ctx, q)
		if err != nil {
			if i > 0 {
				break
			}
			return nil, err
		}
		for _, o := range found {
			n := store.Closeness(d.Want, o.Want)
			if o.Video == d.Video { // the very one that was linked or chosen
				n = 1000
			} else if d.Chosen {
				n = 0
			}
			if n > 0 && !slices.ContainsFunc(l, func(x rated) bool { return x.Video == o.Video }) {
				l = append(l, rated{o, n})
			}
		}
		enough := 1
		if d.Album != "" && i == 0 { // one from the right album is worth another question
			enough = 110
		}
		if slices.ContainsFunc(l, func(x rated) bool { return x.n >= enough }) {
			break
		}
	}
	slices.SortStableFunc(l, func(a, b rated) int { return b.n - a.n })
	out := make([]offer, 0, len(l)+1)
	for _, x := range l {
		out = append(out, x.offer)
	}
	if d.Video != "" && !slices.ContainsFunc(out, func(o offer) bool { return o.Video == d.Video }) {
		c.mu.Lock()
		o, known := c.seen[d.Video]
		c.mu.Unlock()
		if !known { // a video that YouTube Music does not list as a song
			o = offer{Want: d.Want}
		}
		if d.Chosen || known && store.Closeness(d.Want, o.Want) > 0 {
			out = slices.Insert(out, 0, o)
		} else {
			out = append(out, o)
		}
	}
	return out, nil
}

// search asks YouTube Music, and remembers the answers for when the owner chooses one of them.
func (c *fetcher) search(ctx context.Context, q string) ([]offer, error) {
	l, err := c.s.searchSongs(ctx, q)
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.seen) > 5000 {
		clear(c.seen)
	}
	for _, o := range l {
		c.seen[o.Video] = o
	}
	return l, err
}

func asking(w store.Want) string {
	by, _, _ := strings.Cut(w.Artist, ", ")
	return strings.TrimSpace(by + " " + w.Title)
}

// bring downloads a recording, names it and puts it in the music folder.
func (c *fetcher) bring(ctx context.Context, o offer, d store.Download, folder store.Folder) (string, error) {
	if err := os.MkdirAll(c.dir(), 0o755); err != nil {
		return "", err
	}
	dir, err := os.MkdirTemp(c.dir(), "song-")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(dir)
	album, no := c.album(ctx, o)
	w := o.Want
	w.Album = cmp.Or(album.name, o.Album)
	looking, enough := context.WithCancel(ctx)
	defer enough()
	genre := c.genreSoon(looking, w, o.disc)
	c.step("downloading", 0)
	at, err := c.sound(ctx, o.Video, store.DownloadFormat(c.s.db.Setting("downloadFormat")), dir, func(p int) { c.step("downloading", p) })
	if err != nil {
		return "", err
	}
	c.step("adding", 100)
	tags := map[string][]string{"TITLE": {o.Title}, "ARTIST": {cmp.Or(o.Artist, "Unknown artist")}}
	if name := cmp.Or(album.name, o.Album); name != "" {
		tags["ALBUM"] = []string{name}
	}
	if album.by != "" {
		tags["ALBUMARTIST"] = []string{album.by}
	}
	if album.year != "" {
		tags["DATE"] = []string{album.year}
	}
	if no > 0 {
		tags["TRACKNUMBER"] = []string{strconv.Itoa(no)}
	}
	if p, err := taglib.ReadProperties(at); err == nil && p.Length > 0 { // tells the words of two versions apart
		w.Ms = p.Length.Milliseconds()
	}
	if words := c.lyrics(ctx, w); words != "" {
		tags["LYRICS"] = []string{words}
	}
	if g := <-genre; g != "" {
		tags["GENRE"] = []string{g}
	}
	if err := taglib.WriteTags(at, tags, taglib.Clear); err != nil {
		return "", err
	}
	if u := sized.ReplaceAllString(album.picture, "=w1000-h1000"); u != "" && c.s.pictured(u) {
		b, code, err := c.s.fetch(ctx, c.s.http, u, 8<<20)
		if kind := http.DetectContentType(b); err == nil && code == 200 && (kind == "image/jpeg" || kind == "image/png") {
			if err := taglib.WriteImage(at, b); err != nil {
				log.Print("downloads: cover: ", err) // a song without one is still a song
			}
		}
	}
	if err := ctx.Err(); err != nil {
		return "", err
	}
	f, err := os.Open(at)
	if err != nil {
		return "", err
	}
	defer f.Close()
	return c.s.replacing(d, func() (string, error) {
		k, err := c.s.filing(folder).of(d.By, d.For, d.No).keep(filepath.Base(at), f)
		return k.path, err
	})
}

// album looks up the album of a recording and its place there. Albums are remembered while the queue runs.
func (c *fetcher) album(ctx context.Context, o offer) (f reached, no int) {
	if o.disc == "" {
		return
	}
	c.mu.Lock()
	f, known := c.albums[o.disc]
	c.mu.Unlock()
	if !known {
		var err error
		if f, err = c.s.tubeAlbum(ctx, o.disc); err != nil {
			return reached{}, 0
		}
		c.mu.Lock()
		c.albums[o.disc] = f
		c.mu.Unlock()
	}
	for i, w := range f.songs {
		if w.Video == o.Video || strings.EqualFold(w.Title, o.Title) {
			return f, i + 1
		}
	}
	return f, 0
}

// ---------- yt-dlp

// program finds yt-dlp: the newest of the one that came with Grooly and the one the owner updated.
func (c *fetcher) program() (name string, args []string, version string) {
	try := func(n string, a ...string) {
		if v := c.versionOf(n, a...); v > version {
			name, args, version = n, a, v
		}
	}
	if p := os.Getenv("GROOLY_YTDLP"); p != "" {
		try(p)
	}
	if p, err := exec.LookPath("yt-dlp"); err == nil {
		try(p)
	}
	if mine := filepath.Join(c.tools(), "yt-dlp"); exists(mine) {
		if py := python(); py != "" {
			try(py, "-I", mine)
		}
	}
	return
}

func python() string {
	for _, n := range []string{"python3", "python"} {
		if p, err := exec.LookPath(n); err == nil {
			return p
		}
	}
	return ""
}

var aVersion = regexp.MustCompile(`^20\d\d\.\d\d\.\d\d[0-9.]*$`)

func (c *fetcher) versionOf(name string, args ...string) string {
	st, err := os.Stat(append([]string{name}, args...)[len(args)])
	if err != nil {
		return ""
	}
	key := fmt.Sprint(name, args, st.Size(), st.ModTime().UnixNano())
	c.mu.Lock()
	v, known := c.knows[key]
	c.mu.Unlock()
	if known {
		return v
	}
	ctx, stop := context.WithTimeout(c.ctx, time.Minute)
	defer stop()
	k := exec.CommandContext(ctx, name, append(slices.Clone(args), "--ignore-config", "--version")...)
	var said strings.Builder
	k.Stdout, k.WaitDelay = &said, 5*time.Second
	if err := runQuietly(k); err != nil {
		c.mu.Lock()
		if c.broken != key { // said once, but asked again next time
			c.broken = key
			log.Print("yt-dlp: ", err)
		}
		c.mu.Unlock()
		return ""
	}
	if v = strings.TrimSpace(said.String()); !aVersion.MatchString(v) {
		v = ""
	}
	c.mu.Lock()
	c.knows[key] = v
	c.mu.Unlock()
	return v
}

// soundArgs asks for the sound only. Opus and M4A are kept as YouTube has them, without loss; MP3 is converted.
func soundArgs(video, format, dir, cache, ff string) []string {
	want := map[string]string{"opus": "bestaudio[acodec=opus]/bestaudio", "m4a": "bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]/bestaudio", "mp3": "bestaudio"}[format]
	args := []string{"--ignore-config", "--no-plugin-dirs", "--no-playlist", "--no-colors", "--newline", "--progress",
		"--progress-template", "download:grooly %(progress._percent)s", "--progress-template", "postprocess:",
		"--js-runtimes", "deno", "--js-runtimes", "node", "--js-runtimes", "quickjs",
		"--cache-dir", cache, "--ffmpeg-location", ff, "--socket-timeout", "20", "--retries", "3", "--max-filesize", "500M",
		"--match-filters", fmt.Sprintf("!is_live & duration<%d", int(songMost.Seconds())),
		"--no-mtime", "--format", want, "--extract-audio", "--audio-format", format}
	if format == "mp3" {
		args = append(args, "--audio-quality", "320K")
	}
	return append(args, "--output", filepath.Join(strings.ReplaceAll(dir, "%", "%%"), "song.%(ext)s"), "--", "https://music.youtube.com/watch?v="+video)
}

func (c *fetcher) ytdlp(ctx context.Context, video, format, dir string, at func(int)) (string, error) {
	name, args, _ := c.program()
	if name == "" || !store.IsVideo(video) {
		return "", errGone
	}
	k := exec.CommandContext(ctx, name, append(slices.Clone(args), soundArgs(video, format, dir, filepath.Join(c.dir(), "cache"), ffmpeg())...)...)
	var said tail
	k.Stdout, k.Stderr, k.WaitDelay = &progress{at: at}, &said, 5*time.Second
	k.Dir = dir
	k.Env = append(os.Environ(), "PYTHONUTF8=1", "PYTHONDONTWRITEBYTECODE=1",
		"DENO_DIR="+filepath.Join(c.dir(), "cache", "deno"), "DENO_NO_UPDATE_CHECK=1") // a container has no home folder to write to
	err := runQuietly(k)
	if ctx.Err() != nil {
		return "", ctx.Err()
	}
	if err != nil {
		log.Printf("yt-dlp: %s: %s", video, said.last())
		return "", complaint(said.String())
	}
	out := filepath.Join(dir, "song."+format)
	if st, e := os.Stat(out); e != nil || st.Size() < 1000 {
		return "", errGone // left out by the filter: too long, or live
	}
	return out, nil
}

// complaint sorts what yt-dlp says into: wait, take another recording, or try this one again.
func complaint(said string) error {
	low := strings.ToLower(said)
	has := func(l ...string) bool {
		return slices.ContainsFunc(l, func(t string) bool { return strings.Contains(low, t) })
	}
	switch {
	case has("not a bot", "http error 429", "too many requests", "rate-limited", "rate limited", "try again later"):
		return errSlow
	case has("requested format is not available"): // most often yt-dlp is too old for a change at YouTube
	case has("video unavailable", "private video", "not available", "available in your country", "has been removed", "removed by", "confirm your age", "members-only", "join this channel", "music premium", "account associated with this video", "blocked it"):
		return errGone
	case has("no space left"):
		return bad(507, "The drive is full.")
	}
	return errors.New("yt-dlp did not get it")
}

// tail keeps the end of what a program says.
type tail struct{ b []byte }

func (t *tail) Write(p []byte) (int, error) {
	t.b = append(t.b, p...)
	if n := len(t.b) - 8000; n > 0 {
		t.b = slices.Clone(t.b[n:])
	}
	return len(p), nil
}
func (t *tail) String() string { return string(t.b) }
func (t *tail) last() string {
	l := strings.Split(strings.TrimSpace(t.String()), "\n")
	return strings.TrimSpace(l[len(l)-1])
}

// progress reads lines such as "grooly 41.5".
type progress struct {
	at   func(int)
	left string
}

func (p *progress) Write(b []byte) (int, error) {
	l := strings.Split(p.left+string(b), "\n")
	p.left = l[len(l)-1]
	if len(p.left) > 1000 {
		p.left = ""
	}
	for _, x := range l[:len(l)-1] {
		if v, ok := strings.CutPrefix(strings.TrimSpace(x), "grooly "); ok {
			if n, err := strconv.ParseFloat(strings.TrimSpace(v), 64); err == nil {
				p.at(int(min(max(n, 0), 100)))
			}
		}
	}
	return len(b), nil
}

// update gets the newest yt-dlp from its makers and checks it before it is used. YouTube changes often, and
// an old yt-dlp stops working long before the next Grooly.
func (c *fetcher) update(ctx context.Context) (string, error) {
	if !c.changes.TryLock() {
		return "", bad(409, "An update is already running.")
	}
	defer c.changes.Unlock()
	c.mu.Lock()
	c.updating = true
	c.mu.Unlock()
	defer func() { c.mu.Lock(); c.updating = false; c.mu.Unlock() }()
	py := python()
	if py == "" {
		return "", bad(409, "This server has no Python, which the new yt-dlp needs. Update yt-dlp the way you installed it.")
	}
	web := &http.Client{Timeout: 3 * time.Minute, CheckRedirect: func(r *http.Request, via []*http.Request) error {
		h := r.URL.Hostname()
		if len(via) > 5 || r.URL.Scheme != "https" || h != "github.com" && !strings.HasSuffix(h, ".githubusercontent.com") {
			return http.ErrUseLastResponse
		}
		return nil
	}}
	away := bad(502, "The new yt-dlp could not be fetched from GitHub. Try again later.")
	sums, code, err := c.s.fetch(ctx, web, c.hub+"SHA2-256SUMS", 1<<20)
	if err != nil || code != 200 {
		return "", away
	}
	want := ""
	for _, l := range strings.Split(string(sums), "\n") {
		if f := strings.Fields(l); len(f) == 2 && strings.TrimPrefix(f[1], "*") == "yt-dlp" {
			want = f[0]
		}
	}
	b, code, err := c.s.fetch(ctx, web, c.hub+"yt-dlp", 64<<20)
	if err != nil || code != 200 || want == "" {
		return "", away
	}
	if h := sha256.Sum256(b); !strings.EqualFold(hex.EncodeToString(h[:]), want) {
		return "", bad(502, "The new yt-dlp arrived damaged, so it was thrown away. Try again.")
	}
	if err := os.MkdirAll(c.tools(), 0o755); err != nil {
		return "", err
	}
	next := filepath.Join(c.tools(), "yt-dlp.new")
	defer os.Remove(next)
	if err := os.WriteFile(next, b, 0o644); err != nil {
		return "", err
	}
	if c.versionOf(py, "-I", next) == "" {
		return "", bad(502, "The new yt-dlp does not run on this server, so the old one stays.")
	}
	if err := os.Rename(next, filepath.Join(c.tools(), "yt-dlp")); err != nil {
		return "", bad(409, "yt-dlp is in use. Try again when the song is done.")
	}
	_, _, v := c.program()
	return v, nil
}

// ---------- For the owner

func (c *fetcher) state() (x fetchState, err error) {
	n, err := c.s.db.CountDownloads()
	if err != nil {
		return
	}
	if x.Failed, err = c.s.db.FailedDownloads(); err != nil {
		return
	}
	name, _, version := c.program()
	x.On, x.Ready, x.Version, x.Format = c.on(), name != "" && ffmpeg() != "", version, store.DownloadFormat(c.s.db.Setting("downloadFormat"))
	x.Waiting, x.Placed = n.Waiting, n.Placed
	if f, ok := c.folder(); ok {
		x.Folder = strconv.FormatInt(f.ID, 10)
		n := c.s.filing(f)
		x.Names, x.Tree, x.Root = n.names, n.tree, n.root
		if n.root != f.Path {
			x.Inside = filepath.Base(n.root)
		}
		l, folders, err := c.s.elsewhere(f)
		if err != nil {
			return x, err
		}
		x.Elsewhere = len(l)
		for _, f := range folders {
			if c.s.apart(f) {
				x.Apart = strconv.FormatInt(f.ID, 10)
			}
		}
		for _, p := range usualFolders {
			if st, err := os.Stat(p); x.Apart == "" && x.Offered == "" && err == nil && st.IsDir() {
				x.Offered = p
			}
		}
	}
	x.Paused, x.Moving, x.Hours, x.Weekly = c.paused(), c.moving.now(), c.s.every(), c.s.weekly()
	x.Archive, x.Tell = c.s.db.Setting("archiveDone") != "0", c.s.db.Setting("tellPeople") != "0"
	x.Extras = c.extras()
	if x.On {
		_, x.Problem = c.ready()
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	x.Updating = c.updating
	if x.Problem == "" && x.On {
		x.Problem = c.problem
	}
	if x.On && time.Now().Before(c.until) {
		x.Until = c.until.UnixMilli()
	}
	if c.now != nil {
		now := *c.now
		x.Now = &now
	}
	return
}

// Where the documentation says to put a downloads folder, and where it said so at first.
var usualFolders = []string{"/downloads", "/requests"}

func (s *Server) downloading(owner route) {
	c := s.fetching
	owner("GET /api/v1/downloads", func(a *ask) (any, error) { return c.state() })
	owner("PUT /api/v1/downloads", func(a *ask) (any, error) {
		var b struct {
			On             *bool
			Format, Folder *string
			Names, Tree    *string
			Apart          *string // the path of a downloads folder
			Inside         *string // the name of a folder inside the collection, or ""
			Paused         *bool
			Hours, Weekly  *int
			Archive, Tell  *bool
			Extras         *bool
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		set := map[string]string{}
		if b.Format != nil {
			if store.DownloadFormat(*b.Format) != *b.Format {
				return nil, bad(400, "Grooly does not know this kind of file.")
			}
			set["downloadFormat"] = *b.Format
		}
		if b.Folder != nil {
			l, err := s.db.Folders()
			if err != nil {
				return nil, err
			}
			if !slices.ContainsFunc(l, func(f store.Folder) bool { return strconv.FormatInt(f.ID, 10) == *b.Folder }) {
				return nil, bad(404, "This music folder is gone.")
			}
			set["downloadFolder"] = *b.Folder
		}
		for k, v := range map[string]*bool{"download": b.On, "downloadPaused": b.Paused, "archiveDone": b.Archive, "tellPeople": b.Tell, "downloadExtras": b.Extras} {
			if v != nil {
				set[k] = map[bool]string{true: "1", false: "0"}[*v]
			}
		}
		for _, x := range []struct {
			key   string
			v     *string
			known []string
		}{{"downloadNames", b.Names, nameStyles}, {"downloadTree", b.Tree, treeStyles}} {
			if x.v != nil {
				if !slices.Contains(x.known, *x.v) {
					return nil, bad(400, "Grooly does not know this way of naming files.")
				}
				set[x.key] = *x.v
			}
		}
		if b.Hours != nil {
			if !slices.Contains(lookEvery, *b.Hours) {
				return nil, bad(400, "Choose every hour, every 6 hours or once a day.")
			}
			set["syncHours"] = strconv.Itoa(*b.Hours)
		}
		if b.Weekly != nil {
			if *b.Weekly < 1 || *b.Weekly > 1000 {
				return nil, bad(400, "Choose between 1 and 1,000 songs a week.")
			}
			set["syncMost"] = strconv.Itoa(*b.Weekly)
		}
		if b.Apart != nil {
			id, err := s.setApart(*b.Apart)
			if err != nil {
				return nil, err
			}
			set["requestsFolder"], set["downloadFolder"] = id, id
		}
		if b.Inside != nil {
			in := strings.TrimSpace(*b.Inside)
			if in != "" && (in != safeName(in) || store.Hidden(in)) {
				return nil, bad(400, "Choose a simple name for the folder, such as Downloads.")
			}
			set["downloadInside"] = in
		}
		for k, v := range set {
			if err := s.db.Set(k, v); err != nil {
				return nil, err
			}
		}
		if b.On != nil && !*b.On || b.Paused != nil && *b.Paused {
			c.off()
		}
		c.start()
		return c.state()
	})
	owner("POST /api/v1/downloads/update", func(a *ask) (any, error) {
		v, err := c.update(a.Context())
		return m{"version": v}, err
	})
	owner("POST /api/v1/downloads/again", func(a *ask) (any, error) {
		c.mu.Lock()
		c.until = time.Time{}
		c.mu.Unlock()
		err := s.db.RetryDownload(0, "")
		c.start()
		return m{}, err
	})
	owner("POST /api/v1/downloads/{id}", func(a *ask) (any, error) {
		var b struct{ Video string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if b.Video != "" && !store.IsVideo(b.Video) {
			return nil, bad(400, "This is not a recording on YouTube.")
		}
		if a.id("id") == 0 {
			return nil, bad(404, "This song is not waiting any more.")
		}
		err := s.db.RetryDownload(a.id("id"), b.Video)
		c.start()
		return m{}, err
	})
	owner("DELETE /api/v1/downloads/{id}", func(a *ask) (any, error) {
		id := a.id("id")
		if err := s.db.Leave(id); err != nil {
			return nil, err
		}
		c.drop(func(n *fetchNow) bool { return n.ID == id })
		return m{}, s.db.Tend(time.Now())
	})
	owner("POST /api/v1/downloads/move", func(a *ask) (any, error) {
		if err := c.moveAll(); err != nil {
			return nil, err
		}
		return c.state()
	})
	owner("GET /api/v1/downloads/{id}/offers", func(a *ask) (any, error) {
		d, err := s.db.OneDownload(a.id("id"))
		if err != nil {
			return nil, err
		}
		q := cmp.Or(strings.TrimSpace(a.q("q")), asking(d.Want))
		if r := []rune(q); len(r) > 200 {
			q = string(r[:200])
		}
		l, err := c.search(a.Context(), q)
		if err != nil {
			log.Print("downloads: ", err)
			return nil, bad(502, "YouTube Music is not answering. Try again later.")
		}
		out := []m{}
		for _, o := range l {
			out = append(out, m{"title": o.Title, "artist": o.Artist, "album": o.Album, "ms": o.Ms, "video": o.Video, "sure": store.Closeness(d.Want, o.Want) > 0})
		}
		return m{"q": q, "offers": out[:min(len(out), 12)]}, nil
	})
}

// setApart makes a folder the one only for requests, and gives its ID. It becomes a music folder like the others.
func (s *Server) setApart(path string) (string, error) {
	path = filepath.Clean(strings.TrimSpace(path))
	find := func() (store.Folder, error) {
		l, err := s.db.Folders()
		for _, f := range l {
			if f.Path == path {
				return f, nil
			}
		}
		return store.Folder{}, err
	}
	f, err := find()
	if err != nil {
		return "", err
	}
	if f.ID == 0 {
		if filepath.IsAbs(path) && exists(path) {
			if p := writable(path); p != "" {
				return "", bad(409, p)
			}
		}
		if err := s.db.AddFolder(path, ""); err != nil {
			return "", err
		}
		if f, err = find(); err != nil {
			return "", err
		}
		s.scan.only(f.ID, true)
	}
	return strconv.FormatInt(f.ID, 10), nil
}
