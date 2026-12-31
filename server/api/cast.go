package api

import (
	"cmp"
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"grooly/cast"
	"grooly/store"
)

// Casting: the server holds the line to the speaker, and the web player is its remote control.
// It also holds the queue, so the music goes on when the page is closed or the phone sleeps.
//
// The speakers stand where the server does, so not everyone who can sign in may use them:
// guests never, members and children from the home network unless the owner says otherwise.

const (
	longestQueue = 1000
	quietFor     = 30 * time.Minute // a speaker with nothing playing and nobody looking is let go
)

type casting struct {
	s        *Server
	mu       sync.Mutex
	sessions map[string]*session // by sign-in, so each browser has its own
	last     map[string]farewell // why a session ended, for the page to say once
	links    map[string]link     // addresses handed to speakers
	found    []cast.Speaker
	foundAt  time.Time
	looking  chan struct{}
	loopback bool // tests run their pretend speaker on this computer
}

// link is what one address given to a speaker leads to.
type link struct {
	user store.User // as it was when the address was made
	song int64
}

type entry struct {
	Key  string       `json:"key"` // tells apart the same song standing twice in a queue
	Song int64        `json:"song,string"`
	From store.Source `json:"from"` // what it was started from, for the history
}

type farewell struct {
	Message string `json:"message"`
	Key     string `json:"key"`
	Ms      int64  `json:"ms"`
}

type session struct {
	s       *Server
	token   string
	user    store.User
	device  string
	speaker cast.Speaker
	base    string // where the speaker finds this server
	away    bool   // last used from outside the home network. Guarded by mu

	mu       sync.Mutex
	deck     *cast.Deck // nil while connecting
	ended    bool
	queue    []entry
	key      string // the entry on the speaker
	ms       int64  // where to start it, and whether to play, while still connecting
	play     bool
	repeat   string // off, all or one
	stopHere bool   // stop when this song ends
	sleep    *time.Timer
	sleeps   time.Time // when the timer pauses the music
	note     string    // said by the page once
	noted    int
	failed   int
	again    bool      // this song was already sent once more as a smaller copy
	keys     []string  // the last few addresses handed to the speaker
	seen     time.Time // the page last asked
	moved    time.Time // something last played
	quit     chan struct{}

	// What is heard of the song, for the history.
	playing  int64 // the song being counted, 0 for none
	from     store.Source
	began    int64
	listened time.Duration
	since    time.Time
}

func newCasting(s *Server) *casting {
	return &casting{s: s, sessions: map[string]*session{}, last: map[string]farewell{}, links: map[string]link{}}
}

// ---------- Who may

// refusal says why somebody may not use the speakers, or nothing when they may.
func (c *casting) refusal(role string, away bool) string {
	switch {
	case role == "guest":
		return "Guests cannot use the speakers at home."
	case away && role != "owner" && c.s.db.Setting("speakersAway") != "1":
		return "The speakers are at home, and you are not on the home network."
	}
	return ""
}

// mine is the session this request may still steer. Where the person has left home, or
// may no longer use the speakers, the speaker falls silent, as it does for the phone app.
func (c *casting) mine(a *ask) *session {
	x := c.get(a.token)
	if x == nil {
		return nil
	}
	away := !atHome(a.Request)
	if why := c.refusal(a.user.Role, away); why != "" {
		x.end("Casting stopped. "+why, true)
		return nil
	}
	x.mu.Lock()
	x.away = away
	x.mu.Unlock()
	return x
}

// ---------- Which speakers there are

func (c *casting) added() (l []cast.Speaker) {
	json.Unmarshal([]byte(c.s.db.Setting("speakers")), &l)
	return l
}

// look searches the network, one search at a time.
func (c *casting) look() chan struct{} {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.looking != nil {
		return c.looking
	}
	done := make(chan struct{})
	if time.Since(c.foundAt) < 10*time.Second {
		close(done)
		return done
	}
	c.looking = done
	go func() {
		ctx, stop := context.WithTimeout(context.Background(), 3*time.Second)
		defer stop()
		var l []cast.Speaker
		if !c.loopback {
			l = cast.Find(ctx)
		}
		c.mu.Lock()
		c.found, c.foundAt, c.looking = l, time.Now(), nil
		c.mu.Unlock()
		close(done)
	}()
	return done
}

func (c *casting) speakers() []cast.Speaker {
	l := c.added()
	c.mu.Lock()
	defer c.mu.Unlock()
	for _, s := range c.found {
		if !slices.ContainsFunc(l, func(x cast.Speaker) bool { return x.Addr() == s.Addr() }) {
			l = append(l, s)
		}
	}
	slices.SortStableFunc(l, func(a, b cast.Speaker) int { return strings.Compare(strings.ToLower(a.Name), strings.ToLower(b.Name)) })
	return l
}

// add keeps a speaker that the network search does not find, after trying it.
func (c *casting) add(ctx context.Context, address, name string) (cast.Speaker, error) {
	host, port, err := net.SplitHostPort(strings.TrimSpace(address))
	if err != nil {
		host, port = strings.TrimSpace(address), "8009"
	}
	ip := net.ParseIP(host).To4()
	n, _ := strconv.Atoi(port)
	// Only home network addresses, so this cannot be used to reach anything further away.
	if ip == nil || n < 1 || n > 65535 || !(ip.IsPrivate() || ip.IsLinkLocalUnicast() || c.loopback && ip.IsLoopback()) {
		return cast.Speaker{}, bad(400, "Type the speaker's address on your home network, such as 192.168.1.30.")
	}
	name = strings.TrimSpace(name)
	if r := []rune(name); len(r) > 60 {
		name = string(r[:60])
	}
	x := cast.Speaker{Name: cmp.Or(name, "Speaker at "+ip.String()), Kind: "speaker", Host: ip.String(), Port: n}
	x.ID = "at-" + x.Addr()
	ctx, stop := context.WithTimeout(ctx, 8*time.Second)
	defer stop()
	if err := cast.Probe(ctx, x.Addr()); err != nil {
		return cast.Speaker{}, bad(409, "No Google Cast speaker or TV answers at this address. Is it switched on and on the same network?")
	}
	l := slices.DeleteFunc(c.added(), func(s cast.Speaker) bool { return s.ID == x.ID })
	if len(l) >= 50 {
		return x, bad(400, "That is already a lot of speakers. Remove one first.")
	}
	return x, c.keep(append(l, x))
}

func (c *casting) keep(l []cast.Speaker) error {
	b, err := json.Marshal(l)
	if err != nil {
		return err
	}
	return c.s.db.Set("speakers", string(b))
}

// ---------- Where the speaker finds this server

// reachBack gives the address a speaker can fetch songs from. A speaker knows nothing of
// "localhost" or names that only this network's computers understand.
func (c *casting) reachBack(a *ask, origin string, to cast.Speaker) (string, error) {
	u, err := url.Parse(origin)
	if err != nil || u.Host == "" || u.Scheme != "http" && u.Scheme != "https" || len(origin) > 300 {
		return "", bad(400, "Grooly did not understand this request.")
	}
	host := u.Hostname()
	ip := net.ParseIP(host)
	// The page reached Grooly at a home network address, so the speaker can too.
	if ip != nil && (ip.IsPrivate() || c.loopback && ip.IsLoopback()) {
		return u.Scheme + "://" + u.Host, nil
	}
	if set := os.Getenv("GROOLY_URL"); set != "" {
		return strings.TrimRight(set, "/"), nil
	}
	local := host == "localhost" || strings.HasSuffix(host, ".localhost") || strings.HasSuffix(host, ".local")
	// A name with a real certificate works from anywhere.
	if ip == nil && u.Scheme == "https" && !local && strings.Contains(host, ".") {
		return "https://" + u.Host, nil
	}
	// A name of this home network: many speakers cannot look those up, so give them the number.
	if ip == nil && u.Scheme == "http" && host != "localhost" {
		ctx, stop := context.WithTimeout(a.Context(), 2*time.Second)
		defer stop()
		found, _ := net.DefaultResolver.LookupIP(ctx, "ip4", host)
		if i := slices.IndexFunc(found, net.IP.IsPrivate); i >= 0 {
			if p := u.Port(); p != "" {
				return "http://" + net.JoinHostPort(found[i].String(), p), nil
			}
			return "http://" + found[i].String(), nil
		}
	}
	// Otherwise this computer's own address on the way to the speaker. In a container that leads nowhere.
	if os.Getenv("GROOLY_CONTAINER") == "" {
		if at, _ := a.Context().Value(http.LocalAddrContextKey).(net.Addr); at != nil {
			_, port, _ := net.SplitHostPort(at.String())
			if out, err := net.Dial("udp4", to.Addr()); err == nil { // sends nothing, only asks which way out is used
				own, _, _ := net.SplitHostPort(out.LocalAddr().String())
				out.Close()
				return "http://" + net.JoinHostPort(own, port), nil
			}
		}
	}
	return "", bad(409, "The speaker cannot find Grooly at this address. Open Grooly by the server's network address, such as http://192.168.1.20:1971, and try again.")
}

// ---------- A session

func (c *casting) get(token string) *session {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.sessions[token]
}

func (c *casting) start(a *ask, to cast.Speaker, base string) *session {
	x := &session{s: c.s, token: a.token, user: a.user, device: a.dev, speaker: to, base: base, repeat: "off",
		away: !atHome(a.Request), quit: make(chan struct{}), seen: time.Now(), moved: time.Now()}
	// This browser lets go of its old speaker, and whoever else had this one loses it.
	c.mu.Lock()
	var out []*session
	for t, old := range c.sessions {
		if t == a.token || old.speaker.ID == to.ID {
			out = append(out, old)
		}
	}
	delete(c.last, a.token)
	c.mu.Unlock()
	for _, old := range out {
		why := ""
		if old.token != a.token {
			why = a.user.Name + " is now playing on " + to.Name + "."
		}
		old.end(why, true)
	}
	c.mu.Lock()
	c.sessions[a.token] = x
	c.mu.Unlock()
	return x
}

// connect calls the speaker, and then sends the song asked for.
func (x *session) connect() {
	var d *cast.Deck
	ready := make(chan struct{})
	ctx, stop := context.WithTimeout(context.Background(), 30*time.Second)
	defer stop()
	d, err := cast.Open(ctx, x.speaker.Addr(), cast.Events{
		Finished: func() { <-ready; x.finished() },
		Failed:   func(why string) { <-ready; x.trouble(why) },
		Gone: func(lost bool) {
			<-ready
			if lost {
				x.end("The connection to "+x.speaker.Name+" was lost.", false)
			} else {
				x.end(x.speaker.Name+" stopped playing for Grooly.", false)
			}
		},
	})
	defer close(ready)
	if err != nil {
		log.Printf("cast: %s: %v", x.speaker.Name, err)
		x.end(x.speaker.Name+" did not answer. Is it switched on?", false)
		return
	}
	x.mu.Lock()
	defer x.mu.Unlock()
	if x.ended { // stopped while it was being called
		go d.Close()
		return
	}
	x.deck = d
	go x.watch()
	x.send(x.ms, x.play)
}

// watch counts what is heard, and lets go of a speaker nobody uses.
func (x *session) watch() {
	t := time.NewTicker(time.Second)
	defer t.Stop()
	for n := 1; ; n++ {
		select {
		case <-x.quit:
			return
		case <-t.C:
		}
		x.mu.Lock()
		if x.ended {
			x.mu.Unlock()
			return
		}
		x.count()
		if !x.since.IsZero() {
			x.failed = 0
		}
		idle := time.Since(x.moved) > quietFor && time.Since(x.seen) > quietFor
		away := x.away
		x.mu.Unlock()
		why := ""
		if !idle && n%2 == 0 { // signed out, made a guest, or the owner changed their mind
			u, _, err := x.s.db.Who(x.token)
			if idle = err != nil; !idle {
				why = x.s.casting.refusal(u.Role, away)
			}
		}
		if why != "" {
			why = "Casting stopped. " + why
		}
		if idle || why != "" {
			x.end(why, true)
			return
		}
	}
}

// count adds up the time the song was really heard. The session is locked.
func (x *session) count() {
	on := false
	if x.deck != nil {
		s := x.deck.Status()
		on = s.Playing && !s.Busy
	}
	if !x.since.IsZero() {
		x.listened += time.Since(x.since)
		x.since = time.Time{}
	}
	if on {
		x.since, x.moved = time.Now(), time.Now()
	}
}

// report writes the song that ends into the history, as the web player does for itself.
func (x *session) report() {
	x.count()
	song, ms := x.playing, x.listened.Milliseconds()
	x.playing, x.listened, x.since = 0, 0, time.Time{}
	if song == 0 || ms < 5000 || x.user.Role == "guest" || x.s.db.Setting("nohistory:"+strconv.FormatInt(x.user.ID, 10)) == "1" {
		return
	}
	if err := x.s.db.Played(x.user.ID, song, x.began, ms, x.device, x.from); err != nil {
		log.Print("problem: ", err)
	}
}

func (x *session) place() int {
	return slices.IndexFunc(x.queue, func(e entry) bool { return e.Key == x.key })
}

func (x *session) say(text string) {
	x.note = text
	x.noted++
}

// send puts the current entry on the speaker. The session is locked.
func (x *session) send(ms int64, play bool) {
	i := x.place()
	if x.deck == nil || i < 0 {
		return
	}
	u, _, err := x.s.db.Who(x.token)
	if err != nil { // signed out, or removed
		go x.end("", true)
		return
	}
	x.user = u
	song, err := x.s.db.Song(x.user.ID, x.queue[i].Song)
	var path, format string
	var size int64
	if err == nil {
		path, format, _, err = x.s.db.File(x.user.ID, song.ID)
	}
	if err != nil {
		x.giveUp("gone")
		return
	}
	if st, err := os.Stat(path); err == nil {
		size = st.Size()
	}
	// The same choice the address will make, so that the speaker is told the right kind of file.
	quality := "original"
	if x.again {
		quality = "high"
	}
	kind := format
	if _, ext := x.s.copies.pick(quality, "aac", format, size, song.Ms); ext != "" {
		kind = ext
	}
	if kind == "wma" || kind == "aiff" {
		x.say("“" + song.Title + "” cannot play on a speaker without ffmpeg on the server.")
		x.skip()
		return
	}
	key := rand.Text()
	x.hand(key, song.ID)
	if x.playing != song.ID {
		x.report()
		x.playing, x.began, x.from = song.ID, time.Now().UnixMilli(), x.queue[i].From
	}
	x.moved = time.Now()
	at := x.base + "/cast/" + key + "/"
	x.deck.Load(cast.Media{
		URL:    at + "song." + kind + "?quality=" + quality,
		Type:   cmp.Or(mime[kind], "audio/mpeg"),
		Title:  song.Title,
		Artist: song.Artist,
		Album:  song.Album,
		Cover:  at + "cover",
		Ms:     song.Ms,
	}, ms, play)
}

// hand makes an address work, and ends the oldest ones. The session is locked.
func (x *session) hand(key string, song int64) {
	c := x.s.casting
	c.mu.Lock()
	defer c.mu.Unlock()
	c.links[key] = link{x.user, song}
	x.keys = append(x.keys, key)
	for len(x.keys) > 4 {
		delete(c.links, x.keys[0])
		x.keys = x.keys[1:]
	}
}

// rest makes the current entry ready without sending it.
func (x *session) rest(ms int64) {
	x.report()
	if x.deck != nil {
		x.deck.Rest(ms)
	}
}

func (x *session) finished() {
	x.mu.Lock()
	defer x.mu.Unlock()
	if x.ended {
		return
	}
	x.failed, x.again = 0, false
	x.report()
	i := x.place()
	switch {
	case x.stopHere:
		x.stopHere = false
		if i >= 0 && i < len(x.queue)-1 {
			x.key = x.queue[i+1].Key
		}
		x.rest(0)
		x.say("The sleep timer stopped the music.")
	case x.repeat == "one":
		x.send(0, true)
	default:
		x.next()
	}
}

// next goes on to the following entry, or rests at the end of the queue.
func (x *session) next() {
	i := x.place()
	switch {
	case i >= 0 && i < len(x.queue)-1:
		x.key = x.queue[i+1].Key
		x.send(0, true)
	case x.repeat == "all" && len(x.queue) > 0:
		x.key = x.queue[0].Key
		x.send(0, true)
	default:
		x.rest(0)
	}
}

// skip leaves out a song that cannot play, but not a whole queue of them.
func (x *session) skip() {
	x.again = false
	if x.failed++; x.failed < 3 && x.place() < len(x.queue)-1 {
		x.next()
	} else {
		x.rest(0)
	}
}

func (x *session) trouble(why string) {
	x.mu.Lock()
	defer x.mu.Unlock()
	if !x.ended {
		log.Printf("cast: %s: %s", x.speaker.Name, why)
		x.giveUp(why)
	}
}

// giveUp tries a song once more as a copy that every speaker knows, then leaves it out.
func (x *session) giveUp(why string) {
	if !x.again && why != "gone" && x.deck != nil && x.s.copies.offers() {
		x.again = true
		x.send(x.deck.Status().Ms, true)
		return
	}
	title := "This song"
	if i := x.place(); i >= 0 {
		if s, err := x.s.db.Song(x.user.ID, x.queue[i].Song); err == nil {
			title = "“" + s.Title + "”"
		}
	}
	x.say(title + " cannot be played on " + x.speaker.Name + ".")
	x.skip()
}

// at is the place in the song. The session is locked.
func (x *session) at() int64 {
	if x.deck == nil {
		return x.ms
	}
	return x.deck.Status().Ms
}

// end stops the session. why is told to the page; stop says whether the speaker is to fall silent.
func (x *session) end(why string, stop bool) {
	x.mu.Lock()
	if x.ended {
		x.mu.Unlock()
		return
	}
	ms := x.at()
	x.report()
	x.ended = true
	d, key := x.deck, x.key
	close(x.quit)
	if x.sleep != nil {
		x.sleep.Stop()
	}
	keys := x.keys
	x.mu.Unlock()
	c := x.s.casting
	c.mu.Lock()
	for _, k := range keys {
		delete(c.links, k)
	}
	if c.sessions[x.token] == x {
		delete(c.sessions, x.token)
		if why != "" {
			if len(c.last) > 100 {
				clear(c.last)
			}
			c.last[x.token] = farewell{why, key, ms}
		}
	}
	c.mu.Unlock()
	if d != nil && stop {
		d.Close()
	}
}

// signedOut lets go of the speaker a browser was using when it signs out.
func (c *casting) signedOut(token string) {
	if x := c.get(token); x != nil {
		x.end("", true)
	}
}

func (c *casting) end() {
	c.mu.Lock()
	var all []*session
	for _, x := range c.sessions {
		all = append(all, x)
	}
	c.mu.Unlock()
	var wg sync.WaitGroup
	for _, x := range all {
		wg.Go(func() { x.end("", true) })
	}
	wg.Wait()
}

// ---------- What the page sees and says

type castState struct {
	State   string       `json:"state"` // off, connecting or on
	Speaker cast.Speaker `json:"speaker"`
	Playing bool         `json:"playing"`
	Busy    bool         `json:"busy"`
	Ms      int64        `json:"ms"`
	Volume  float64      `json:"volume"`
	Fixed   bool         `json:"fixed"`
	Key     string       `json:"key"`
	Stop    bool         `json:"stopAfter"`
	Sleep   int          `json:"sleep"` // seconds left on the timer
	Note    string       `json:"note"`
	Noted   int          `json:"noted"` // counts the notes, so each is said once
	Ended   *farewell    `json:"ended,omitempty"`
	Queue   []queued     `json:"queue,omitempty"`
	Repeat  string       `json:"repeat"`
}

type queued struct {
	Key  string       `json:"key"`
	Song store.Song   `json:"song"`
	From store.Source `json:"from"`
}

func (c *casting) state(a *ask, whole bool) castState {
	c.mu.Lock()
	x := c.sessions[a.token]
	var gone *farewell
	if f, ok := c.last[a.token]; ok && x == nil {
		gone = &f
		delete(c.last, a.token)
	}
	c.mu.Unlock()
	if x == nil {
		return castState{State: "off", Ended: gone}
	}
	x.mu.Lock()
	defer x.mu.Unlock()
	x.seen = time.Now()
	v := castState{State: "connecting", Speaker: x.speaker, Key: x.key, Stop: x.stopHere, Note: x.note, Noted: x.noted, Repeat: x.repeat}
	if x.deck != nil {
		s := x.deck.Status()
		v.State, v.Playing, v.Busy, v.Ms, v.Volume, v.Fixed = "on", s.Playing, s.Busy, s.Ms, s.Volume, s.Fixed
	}
	if x.sleep != nil {
		v.Sleep = max(int(time.Until(x.sleeps).Seconds()), 0)
	}
	if whole {
		v.Queue = []queued{}
		for _, e := range x.queue {
			if s, err := c.s.db.Song(a.user.ID, e.Song); err == nil {
				v.Queue = append(v.Queue, queued{e.Key, s, e.From})
			}
		}
	}
	return v
}

type castAsk struct {
	Speaker, Origin, Key string
	Ms                   int64
	Play                 bool
	Queue                []entry
	Repeat               *string
	StopAfter            *bool
	Sleep                *int // seconds until the music pauses, 0 for no timer
	Action               string
	Volume               float64
}

// apply takes what the page says about the queue. The session is locked.
func (x *session) apply(b castAsk) error {
	if b.Queue != nil {
		if len(b.Queue) > longestQueue {
			return bad(400, "These are too many songs at once.")
		}
		x.queue = b.Queue
	}
	if b.Repeat != nil {
		if r := *b.Repeat; r == "off" || r == "all" || r == "one" {
			x.repeat = r
		}
	}
	if b.StopAfter != nil {
		x.stopHere = *b.StopAfter
	}
	if b.Sleep != nil {
		if x.sleep != nil {
			x.sleep.Stop()
			x.sleep = nil
		}
		if n := *b.Sleep; n > 0 {
			x.sleeps = time.Now().Add(time.Duration(min(n, 86400)) * time.Second)
			x.sleep = time.AfterFunc(time.Duration(min(n, 86400))*time.Second, func() {
				x.mu.Lock()
				defer x.mu.Unlock()
				x.sleep = nil
				if x.deck != nil && !x.ended {
					x.deck.Play(false)
					x.say("The sleep timer stopped the music.")
				}
			})
		}
	}
	return nil
}

// do carries out one button press. The session is locked.
func (x *session) do(b castAsk) error {
	if x.deck == nil { // still calling the speaker: remember what to do when it answers
		switch b.Action {
		case "play", "pause":
			x.play = b.Action == "play"
		case "seek":
			x.ms = max(b.Ms, 0)
		case "jump":
			x.key, x.ms, x.play = b.Key, max(b.Ms, 0), b.Play
		}
		return nil
	}
	switch b.Action {
	case "play":
		if x.deck.Loaded() {
			x.deck.Play(true)
		} else { // rested at the end of the queue, or after the sleep timer
			x.failed = 0
			x.send(x.deck.Status().Ms, true)
		}
	case "pause":
		x.deck.Play(false)
	case "seek":
		x.deck.SeekTo(b.Ms)
	case "volume":
		x.deck.SetVolume(b.Volume)
	case "jump":
		x.key, x.failed, x.again = b.Key, 0, false
		if x.place() < 0 {
			return bad(400, "This song is not in the queue.")
		}
		x.report()
		if b.Play {
			x.send(b.Ms, true)
		} else {
			x.rest(b.Ms)
		}
	default:
		return bad(400, "Grooly did not understand this request.")
	}
	x.moved = time.Now()
	return nil
}

func (s *Server) speaking(user, owner route, mux *http.ServeMux) {
	c := s.casting
	user("GET /api/v1/speakers", func(a *ask) (any, error) {
		away := !atHome(a.Request)
		if why := c.refusal(a.user.Role, away); why != "" {
			if a.user.Role == "guest" {
				return nil, bad(403, why)
			}
			return m{"speakers": []m{}, "looking": false, "container": false, "away": true, "allowed": false}, nil
		}
		done := c.look()
		select { // a short wait finds most; the page asks again while the search goes on
		case <-done:
		case <-time.After(1200 * time.Millisecond):
		}
		c.mu.Lock()
		looking := c.looking != nil
		busy := map[string]string{}
		for t, x := range c.sessions {
			if t != a.token {
				busy[x.speaker.ID] = x.user.Name
			}
		}
		c.mu.Unlock()
		added := map[string]bool{}
		for _, x := range c.added() {
			added[x.ID] = true
		}
		l := []m{}
		for _, x := range c.speakers() {
			l = append(l, m{"id": x.ID, "name": x.Name, "model": x.Model, "kind": x.Kind, "added": added[x.ID], "by": busy[x.ID]})
		}
		return m{"speakers": l, "looking": looking, "container": os.Getenv("GROOLY_CONTAINER") != "", "away": away, "allowed": true}, nil
	})
	owner("POST /api/v1/speakers", func(a *ask) (any, error) {
		var b struct{ Address, Name string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return c.add(a.Context(), b.Address, b.Name)
	})
	owner("DELETE /api/v1/speakers/{id}", func(a *ask) (any, error) {
		return m{}, c.keep(slices.DeleteFunc(c.added(), func(x cast.Speaker) bool { return x.ID == a.PathValue("id") }))
	})

	user("GET /api/v1/cast", func(a *ask) (any, error) {
		c.mine(a)
		return c.state(a, a.q("queue") == "1"), nil
	})
	user("POST /api/v1/cast", func(a *ask) (any, error) {
		var b castAsk
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if why := c.refusal(a.user.Role, !atHome(a.Request)); why != "" {
			return nil, bad(403, why)
		}
		l := c.speakers()
		i := slices.IndexFunc(l, func(x cast.Speaker) bool { return x.ID == b.Speaker })
		if i < 0 {
			return nil, bad(404, "This speaker is not there any more.")
		}
		if len(b.Queue) == 0 || len(b.Queue) > longestQueue || !slices.ContainsFunc(b.Queue, func(e entry) bool { return e.Key == b.Key }) {
			return nil, bad(400, "Play a song first, then choose a speaker.")
		}
		base, err := c.reachBack(a, b.Origin, l[i])
		if err != nil {
			return nil, err
		}
		x := c.start(a, l[i], base)
		x.mu.Lock()
		x.key, x.ms, x.play = b.Key, max(b.Ms, 0), b.Play
		err = x.apply(b)
		x.mu.Unlock()
		go x.connect()
		return c.state(a, false), err
	})
	change := func(f func(*session, castAsk) error) func(*ask) (any, error) {
		return func(a *ask) (any, error) {
			var b castAsk
			if err := a.body(&b); err != nil {
				return nil, err
			}
			x := c.mine(a)
			if x == nil {
				return c.state(a, false), nil
			}
			x.mu.Lock()
			var err error
			if !x.ended {
				err = f(x, b)
			}
			x.mu.Unlock()
			if err != nil {
				return nil, err
			}
			return c.state(a, false), nil
		}
	}
	user("PUT /api/v1/cast", change((*session).apply))
	user("POST /api/v1/cast/do", change(func(x *session, b castAsk) error {
		if err := x.apply(b); err != nil { // what the queue became travels with the button that was pressed
			return err
		}
		return x.do(b)
	}))
	user("DELETE /api/v1/cast", func(a *ask) (any, error) {
		var ms int64
		key := ""
		if x := c.get(a.token); x != nil {
			x.mu.Lock()
			ms, key = x.at(), x.key
			x.mu.Unlock()
			x.end("", true)
		}
		return m{"key": key, "ms": ms}, nil
	})

	// The speaker cannot sign in, so it gets addresses nobody can guess, for the last few songs only.
	mux.HandleFunc("/cast/{key}/{name}", c.serve)
}

// serve gives a speaker a song or its cover.
func (c *casting) serve(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	// The player on the speaker is a web page, and pages need this to read other sites.
	h.Set("Access-Control-Allow-Origin", "*")
	h.Set("Access-Control-Allow-Headers", "Content-Type, Accept-Encoding, Range")
	h.Set("Access-Control-Expose-Headers", "Content-Length, Content-Range, Accept-Ranges")
	switch r.Method {
	case "OPTIONS":
		w.WriteHeader(204)
		return
	case "GET", "HEAD":
	default:
		send(w, nil, bad(405, "This is not possible here."))
		return
	}
	c.mu.Lock()
	l, ok := c.links[r.PathValue("key")]
	c.mu.Unlock()
	if !ok {
		send(w, nil, bad(404, "There is nothing at this address."))
		return
	}
	a := &ask{Request: r, w: w, user: l.user}
	var err error
	if r.PathValue("name") == "cover" {
		var s store.Song
		var b []byte
		if s, err = c.s.db.Song(l.user.ID, l.song); err == nil {
			b, _, err = c.s.picOf(l.user.ID, s.AlbumID, 800)
		}
		if err == nil && len(b) == 0 {
			err = bad(404, "This album has no cover.")
		}
		if err == nil {
			h.Set("Content-Type", "image/jpeg")
			w.Write(b)
		}
	} else {
		err = c.s.sendSong(a, l.song, r.URL.Query().Get("quality"), "aac", true)
	}
	var said store.Said
	if errors.As(err, &said) || err != nil {
		send(w, nil, err)
	}
}
