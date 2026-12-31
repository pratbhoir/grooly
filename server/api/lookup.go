package api

import (
	"cmp"
	"context"
	"errors"
	"log"
	"net/url"
	"strconv"
	"strings"
	"time"

	"grooly/found"
	"grooly/links"
	"grooly/lyric"
	"grooly/store"
)

// Missing details come from MusicBrainz and the lyrics database, and from Apple if the owner adds it.
// Only a song's name, artist and what the owner types are sent.

var errQuiet = errors.New("no music database answers")

// question is what the services are asked: either a song's names, or words a person typed.
type question struct {
	title, artist, typed string
	ms                   int
	missed               *bool // set when one of the services did not answer
}

func (s *Server) services(ctx context.Context, q question, album string) (all []store.Found, err error) {
	answered := false
	add := func(l []store.Found, e error) {
		if e != nil {
			err = e
			return
		}
		all, answered = append(all, l...), true
	}
	mb := func(query string, loose bool) ([]store.Found, error) {
		v := url.Values{"query": {query}, "fmt": {"json"}, "limit": {"30"}}
		if loose {
			v.Set("dismax", "true")
		}
		b, err := s.ask(ctx, s.urls.albums+"/ws/2/recording?"+v.Encode())
		if err != nil {
			return nil, err
		}
		return found.MusicBrainz(b, album)
	}
	lr := func(v url.Values) ([]store.Found, error) {
		b, code, err := s.fetch(ctx, s.http, s.urls.lyrics+"/api/search?"+v.Encode(), 4<<20)
		if err == nil && code != 200 {
			err = errors.New("the lyrics database did not answer")
		}
		if err != nil {
			return nil, err
		}
		return found.LRCLIB(b)
	}

	switch {
	case q.typed != "":
		if w := words(q.typed); w != "" {
			// Every word must be in the song's name, its singer or its album. If that finds nothing, any may.
			var each []string
			for _, x := range strings.Fields(w)[:min(len(strings.Fields(w)), 10)] {
				each = append(each, "(recording:"+x+" OR artist:"+x+" OR release:"+x+")")
			}
			all, dur := strings.Join(each, " AND "), ""
			if q.ms > 10000 {
				dur = " AND dur:[" + strconv.Itoa(q.ms-4000) + " TO " + strconv.Itoa(q.ms+4000) + "]"
			}
			var sung []store.Found
			var no error
			asked := make(chan struct{})
			go func() {
				sung, no = lr(url.Values{"q": {q.typed}})
				close(asked)
			}()
			l, e := []store.Found(nil), error(nil)
			if dur != "" {
				l, e = mb(all+dur, false)
			}
			if len(l) == 0 && e == nil {
				l, e = mb(all, false)
			}
			if len(l) == 0 && e == nil {
				l, e = mb(w, true)
			}
			add(l, e)
			<-asked
			add(sung, no)
		}
	case words(q.title) != "":
		ask := "recording:(" + words(q.title) + ")"
		if w := words(q.artist); w != "" {
			ask += " AND artist:(" + w + ")"
		}
		var l []store.Found
		var e error
		// Recordings as long as the file come first: they are the ones least likely to be live or edited.
		if q.ms > 10000 {
			l, e = mb(ask+" AND dur:["+strconv.Itoa(q.ms-4000)+" TO "+strconv.Itoa(q.ms+4000)+"]", false)
		}
		if len(l) == 0 && e == nil {
			l, e = mb(ask, false)
		}
		if len(l) == 0 && e == nil && q.artist != "" {
			l, e = mb("recording:("+words(q.title)+")", false)
		}
		add(l, e)
		v := url.Values{"track_name": {q.title}}
		if q.artist != "" {
			v.Set("artist_name", q.artist)
		}
		add(lr(v))
	default:
		return nil, nil
	}
	if s.db.Setting("askApple") == "1" {
		term := cmp.Or(q.typed, strings.TrimSpace(q.title+" "+q.artist))
		if e := s.shop.wait(ctx); e != nil {
			return nil, e
		}
		b, code, e := s.fetch(ctx, s.http, s.urls.apple+"/search?"+url.Values{"term": {term}, "entity": {"song"}, "limit": {"10"}}.Encode(), 4<<20)
		if e == nil && code != 200 {
			e = errors.New("Apple did not answer")
		}
		if e != nil {
			err = e
		} else {
			add(found.Apple(b))
		}
	}
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if !answered {
		return nil, errors.Join(errQuiet, err)
	}
	if err != nil { // one of them did not answer; what the others said still counts
		log.Print("details: ", err)
		if q.missed != nil {
			*q.missed = true
		}
	}
	return all, nil
}

const filled = "filled" // a sure answer was taken by itself

// lookUp finds one song's details and says where the song stands now.
func (s *Server) lookUp(ctx context.Context, id int64, replace bool) (string, error) {
	x, err := s.db.Song(0, id)
	if err != nil {
		return "", err
	}
	noTitle, noArtist, noAlbum, err := s.db.Guesses(id)
	if err != nil {
		return "", err
	}
	song := found.Song{Title: x.Title, Artist: x.Artist, Album: x.Album, Ms: int(x.Ms)}
	// A folder's name is no singer and no album, so it is neither asked about nor compared with.
	if noArtist {
		song.Artist = ""
	}
	if noAlbum {
		song.Album = ""
	}
	var all []store.Found
	if !noTitle || !found.Nameless(x.Title) {
		q := question{title: lyric.Title(x.Title, x.Artist), ms: int(x.Ms)}
		if !found.Unknown(song.Artist) {
			q.artist = lyric.Artist(song.Artist)
		}
		if all, err = s.services(ctx, q, song.Album); err != nil {
			return "", err
		}
	}
	m := store.Match{Song: id, State: store.None, Replace: replace, Found: found.Rank(song, all, 6)}
	if len(m.Found) > 0 {
		m.State = store.Check
		if found.Sure(song, m.Found) {
			m.State = store.Sure
		}
	}
	if err := s.db.SaveMatch(m); err != nil || m.State == store.None {
		return m.State, err
	}
	r, err := s.db.Review(0, id)
	if err != nil {
		return "", err
	}
	gaps, differs := false, len(r.Found[0].Changes) > 0
	for _, d := range r.Found[0].Changes {
		gaps = gaps || d.Missing
	}
	switch {
	case replace && differs:
		return m.State, nil
	case replace || !gaps: // nothing to fill in, and what is there is not questioned unasked
		return store.Done, s.db.SetState([]int64{id}, store.Done, false)
	}
	since, _ := strconv.ParseInt(s.db.Setting("detailsSince"), 10, 64)
	if m.State == store.Sure && s.db.Setting("fillSure") != "0" && since > 0 && x.Added > since {
		if _, err := s.db.Apply([]store.Take{{Song: id}}, x.Title); err != nil {
			return "", err
		}
		return filled, nil
	}
	return m.State, nil
}

func (s *Server) lookForDetails(f *finder, ctx context.Context, _ bool) string {
	defer s.unseen.Store(false)
	h, err := s.db.Health()
	if err != nil {
		log.Print("details: ", err)
		return "Something went wrong on the server."
	}
	f.mu.Lock()
	f.State.All, f.State.Checked = h.Waiting, true
	f.mu.Unlock()
	failed := 0
	for ctx.Err() == nil {
		if s.scan.state().Running { // it may rename what is about to be looked up
			select {
			case <-time.After(s.turn.gap):
			case <-ctx.Done():
			}
			continue
		}
		id, replace, more, err := s.db.Wanting()
		if err != nil {
			log.Print("details: ", err)
			return "Something went wrong on the server."
		}
		if !more {
			// Those found during setup are done. From now on only new music fills itself in.
			if s.db.Setting("detailsSince") == "1" {
				if err := s.db.Set("detailsSince", strconv.FormatInt(time.Now().UnixMilli(), 10)); err != nil {
					log.Print("details: ", err)
				}
			}
			s.renamedAlbums()
			return ""
		}
		if x, err := s.db.Song(0, id); err == nil {
			f.mu.Lock()
			f.State.Album = x.Title
			f.mu.Unlock()
		}
		state, err := s.lookUp(ctx, id, replace)
		if ctx.Err() != nil {
			return ""
		}
		if errors.Is(err, errQuiet) {
			if failed++; failed == 3 {
				log.Print("details: ", err)
				return "The music databases do not answer. Grooly tries again later."
			}
			select {
			case <-time.After(5 * s.turn.gap):
			case <-ctx.Done():
			}
			continue
		}
		if err != nil { // one song that cannot be looked up must not hold up the rest
			log.Print("details: ", err)
			if err := s.db.SetState([]int64{id}, store.None, false); err != nil {
				return "Something went wrong on the server."
			}
		}
		failed = 0
		f.mu.Lock()
		f.State.Done++
		f.State.All = max(f.State.All, f.State.Done)
		if state == store.Sure || state == store.Check {
			f.State.Found++
		}
		if state == filled {
			f.State.Filled++
		}
		f.mu.Unlock()
	}
	return ""
}

// search looks for the words a person typed, or for what a pasted link names.
func (s *Server) search(a *ask, id int64, text string) error {
	x, err := s.db.Song(a.user.ID, id)
	if err != nil {
		return err
	}
	_, l, err := s.seek(a.Context(), x, text, nil)
	if err != nil {
		return err
	}
	m, err := s.db.Lookup(id)
	if err != nil {
		return err
	}
	m.Found, m.State = l, store.Check
	if len(m.Found) == 0 {
		m.State = store.None
	}
	return s.db.SaveMatch(m)
}

// seek asks the services about a song in a person's words, and keeps nothing.
func (s *Server) seek(c context.Context, x store.Song, text string, missed *bool) (string, []store.Found, error) {
	if strings.HasPrefix(text, "http://") || strings.HasPrefix(text, "https://") || strings.HasPrefix(text, "spotify:") {
		l, err := links.Read(text)
		if err != nil || l.Kind != "song" && l.Kind != "track" {
			return "", nil, bad(400, "Paste a link to one song on YouTube, YouTube Music or Spotify, or type its name.")
		}
		f := s.follow(c, l)
		if len(f.songs) == 0 {
			return "", nil, bad(502, cmp.Or(f.note, "That link could not be opened."))
		}
		by, _, _ := strings.Cut(f.songs[0].Artist, ", ") // all eight singers and writers of a film song would find nothing
		text = strings.TrimSpace(f.songs[0].Title + " " + by)
	}
	ctx, stop := context.WithTimeout(watched(c), 40*time.Second)
	defer stop()
	all, err := s.services(ctx, question{typed: text, ms: int(x.Ms), missed: missed}, x.Album)
	if err != nil {
		log.Print("details: ", err)
		return "", nil, bad(502, "The music databases do not answer right now. Try again in a minute.")
	}
	return text, found.Searched(text, int(x.Ms), all, 8), nil
}

// review adds what to start a search with: only names that say something.
func (s *Server) review(r *store.Review) error {
	noTitle, noArtist, _, err := s.db.Guesses(r.Song)
	if err != nil {
		return err
	}
	l := []string{}
	if !noTitle || !found.Nameless(r.Title) {
		name, _ := store.CleanName(r.Title, 0, true) // the name of a website finds nothing
		l = append(l, cmp.Or(name, r.Title))
	}
	if !noArtist && !found.Unknown(r.Artist) {
		l = append(l, r.Artist)
	}
	r.Query = strings.Join(l, " ")
	return nil
}

func (s *Server) reviewOf(uid, id int64) (any, error) {
	r, err := s.db.Review(uid, id)
	if err == nil {
		err = s.review(&r)
	}
	return r, err
}

// waitingForYou is how many matches wait for the owner.
func (s *Server) waitingForYou() int {
	h, err := s.db.Health()
	if err != nil {
		log.Print("details: ", err)
	}
	return h.Check + h.Sure
}

// hidden says if the owner put the home notice away and nothing new was found since.
func (s *Server) hidden() bool {
	at, _ := strconv.ParseInt(s.db.Setting("reviewHidden"), 10, 64)
	if at == 0 {
		return false
	}
	news, err := s.db.NewsSince(at)
	if err != nil {
		log.Print("details: ", err)
	}
	return !news
}

func texts(l []int64) []string {
	out := []string{}
	for _, id := range l {
		out = append(out, strconv.FormatInt(id, 10))
	}
	return out
}

// renamedAlbums looks for covers again, since an album with a new name may now be found.
func (s *Server) renamedAlbums() {
	if s.db.Setting("onlineCovers") == "1" {
		s.find.start(false)
	}
}

// ---------- What the owner can do

func (s *Server) lookingUp(owner route) {
	on := func() error {
		if s.db.Setting("onlineDetails") != "1" {
			return bad(409, "Switch on finding details first, on the server page under Tidy up.")
		}
		return nil
	}
	// A scan reads names file by file, so they must not change halfway through one.
	still := func() error {
		if s.scan.state().Running {
			return bad(409, "Grooly is reading your music. Try again when it has finished.")
		}
		return nil
	}
	// songs checks that every song named is one that is there.
	songs := func(a *ask, l []string) ([]int64, error) {
		out := ids(l)
		if len(out) == 0 || len(out) != len(l) || len(out) > 2000 {
			return nil, bad(400, "Choose the songs.")
		}
		for _, id := range out {
			if _, err := s.db.Song(a.user.ID, id); err != nil {
				return nil, err
			}
		}
		return out, nil
	}
	// many takes any number of songs; those that are not there are left out by the store.
	many := func(l []string) ([]int64, error) {
		out := ids(l)
		if len(out) == 0 || len(out) != len(l) || len(out) > 50000 {
			return nil, bad(400, "Choose the songs.")
		}
		return out, nil
	}
	owner("GET /api/v1/found", func(a *ask) (any, error) {
		state := cmp.Or(a.q("state"), store.Check)
		l, err := s.db.Reviews(state, a.limit(200, 500))
		if err != nil {
			return nil, err
		}
		for i := range l {
			if err := s.review(&l[i]); err != nil {
				return nil, err
			}
		}
		h, err := s.db.Health()
		if err != nil {
			return nil, err
		}
		quiet, err := s.db.QuietFolders()
		return m{"quiet": quiet, "on": s.db.Setting("onlineDetails") == "1", "apple": s.db.Setting("askApple") == "1", "fill": s.db.Setting("fillSure") != "0",
			"run": s.lookups.state(), "health": h, "songs": l}, err
	})
	owner("POST /api/v1/found/run", func(a *ask) (any, error) {
		if err := on(); err != nil {
			return nil, err
		}
		s.lookups.start(true)
		return s.lookups.state(), nil
	})
	owner("DELETE /api/v1/found/run", func(a *ask) (any, error) { s.lookups.end(); return s.lookups.state(), nil })
	owner("POST /api/v1/found/take", func(a *ask) (any, error) {
		var b struct{ Takes []store.Take }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if err := still(); err != nil {
			return nil, err
		}
		var l []string
		for _, t := range b.Takes {
			l = append(l, strconv.FormatInt(t.Song, 10))
		}
		if _, err := songs(a, l); err != nil {
			return nil, err
		}
		c, err := s.db.Apply(b.Takes, "")
		if err == nil {
			s.renamedAlbums()
		}
		return c, err
	})
	owner("POST /api/v1/found/sure", func(a *ask) (any, error) {
		if err := still(); err != nil {
			return nil, err
		}
		l, err := s.db.Reviews(store.Sure, 2000)
		if err != nil {
			return nil, err
		}
		takes := []store.Take{}
		for _, r := range l {
			takes = append(takes, store.Take{Song: r.Song})
		}
		c, err := s.db.Apply(takes, "")
		if err == nil {
			s.renamedAlbums()
		}
		return c, err
	})
	owner("POST /api/v1/found/pass", func(a *ask) (any, error) {
		var b struct {
			IDs         []string
			Never, Done bool // Done: it was dealt with, so it is not one to bring back
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		l, err := many(b.IDs)
		if err != nil {
			return nil, err
		}
		if b.Done {
			return m{"ids": []string{}}, s.db.SetState(l, store.Done, false)
		}
		l, err = s.db.Pass(l, b.Never)
		return m{"ids": texts(l)}, err
	})
	owner("POST /api/v1/found/back", func(a *ask) (any, error) {
		var b struct{ IDs []string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		l, err := many(b.IDs)
		if err != nil {
			return nil, err
		}
		if l, err = s.db.BringBack(l); err == nil && on() == nil {
			s.lookups.start(false) // some may have been waiting for their turn
		}
		return m{"ids": texts(l)}, err
	})
	// What there is to pass over at once, song by song, so a choice can be counted before it is made.
	owner("GET /api/v1/found/passable", func(a *ask) (any, error) {
		l, err := s.db.Passables()
		return m{"songs": l}, err
	})
	owner("PUT /api/v1/found/quiet", func(a *ask) (any, error) {
		var b struct {
			Folder string
			On     bool
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if strings.Trim(b.Folder, `/\ `) == "" {
			return nil, bad(400, "Choose a folder.")
		}
		if err := s.db.SetQuiet(b.Folder, b.On); err != nil {
			return nil, err
		}
		if !b.On && on() == nil {
			s.lookups.start(false)
		}
		return m{}, nil
	})
	// The notice on the home page: hidden until something new is found, or until a running search is over.
	owner("PUT /api/v1/found/notice", func(a *ask) (any, error) {
		var b struct{ Hide, Run bool }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if b.Run {
			s.unseen.Store(b.Hide && s.lookups.state().Running)
			return m{}, nil
		}
		at := int64(0)
		if b.Hide {
			at = time.Now().UnixMilli()
		}
		return m{}, s.db.Set("reviewHidden", strconv.FormatInt(at, 10))
	})
	owner("POST /api/v1/found/ask", func(a *ask) (any, error) {
		var b struct {
			IDs     []string
			Replace bool
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if err := on(); err != nil {
			return nil, err
		}
		l, err := songs(a, b.IDs)
		if err != nil {
			return nil, err
		}
		if err := s.db.SetState(l, store.Waiting, b.Replace); err != nil {
			return nil, err
		}
		s.lookups.start(true)
		return m{"songs": len(l)}, nil
	})
	owner("GET /api/v1/problems", func(a *ask) (any, error) {
		l, all, gone, err := s.db.Problems(a.user.ID, a.q("kind"), a.q("in"), a.limit(100, 2000), a.q("ignored") == "1")
		if err != nil {
			return nil, err
		}
		folders, err := s.db.ProblemFolders()
		return m{"songs": l, "all": all, "ignored": gone, "folders": folders}, err
	})
	owner("POST /api/v1/problems/ignore", func(a *ask) (any, error) {
		var b struct {
			IDs  []string
			Kind string
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		l, err := many(b.IDs)
		if err != nil {
			return nil, err
		}
		done, err := s.db.Ignore(l, b.Kind)
		return m{"ignored": done}, err
	})
	owner("POST /api/v1/problems/mind", func(a *ask) (any, error) {
		var b struct{ Ignored []store.Ignored }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.Unignore(b.Ignored)
	})
	owner("POST /api/v1/found/all", func(a *ask) (any, error) {
		if err := on(); err != nil {
			return nil, err
		}
		n, err := s.db.AskAll()
		if err != nil {
			return nil, err
		}
		s.lookups.start(true)
		return m{"songs": n}, nil
	})
	// The cover of a suggested album, to look at beside the song. Nothing is kept.
	owner("GET /api/v1/found/{id}/cover", func(a *ask) (any, error) {
		if err := on(); err != nil {
			return nil, err
		}
		if s.db.Setting("onlineCovers") != "1" {
			return nil, bad(404, "Looking for covers online is off.")
		}
		mt, err := s.db.Lookup(a.id("id"))
		if err != nil {
			return nil, err
		}
		n, _ := strconv.Atoi(a.q("pick"))
		if n < 0 || n >= len(mt.Found) || !mbid.MatchString(mt.Found[n].Group) {
			return nil, bad(404, "No cover is known for this.")
		}
		b, err := s.front(a.Context(), mt.Found[n].Group, 250)
		if err != nil {
			return nil, bad(404, "No cover is known for this.")
		}
		a.w.Header().Set("Content-Type", "image/jpeg")
		a.w.Header().Set("Cache-Control", "private, max-age=86400")
		a.w.Write(b)
		return done, nil
	})
	owner("GET /api/v1/found/{id}", func(a *ask) (any, error) { return s.reviewOf(a.user.ID, a.id("id")) })
	owner("POST /api/v1/found/{id}/search", func(a *ask) (any, error) {
		var b struct{ Q string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if b.Q = strings.TrimSpace(b.Q); b.Q == "" || len(b.Q) > 500 {
			return nil, bad(400, "Type the song's name, with its singer, film or album.")
		}
		if err := on(); err != nil {
			return nil, err
		}
		if err := s.search(a, a.id("id"), b.Q); err != nil {
			return nil, err
		}
		return s.reviewOf(a.user.ID, a.id("id"))
	})
	// The words of a suggested song, to follow while the file plays. Nothing is kept.
	owner("GET /api/v1/found/{id}/words", func(a *ask) (any, error) {
		if err := on(); err != nil {
			return nil, err
		}
		x, err := s.db.Song(a.user.ID, a.id("id"))
		if err != nil {
			return nil, err
		}
		mt, err := s.db.Lookup(x.ID)
		if err != nil {
			return nil, err
		}
		n, _ := strconv.Atoi(a.q("pick"))
		if n < 0 || n >= len(mt.Found) {
			return m{"text": ""}, nil
		}
		c := mt.Found[n]
		x.Title, x.Artist, x.Album = c.Title, strings.Join(c.Artists, ", "), c.Album
		ctx, stop := context.WithTimeout(a.Context(), 12*time.Second)
		defer stop()
		w, err := s.lookup(ctx, x, "")
		if err != nil || !lyric.Timed(w.Text) || !lyric.Fits(w.Text, int(x.Ms)) {
			return m{"text": ""}, nil
		}
		return m{"text": w.Text}, nil
	})
	owner("POST /api/v1/songs/reread", func(a *ask) (any, error) {
		var b struct{ IDs []string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if err := still(); err != nil {
			return nil, err
		}
		l, err := songs(a, b.IDs)
		if err != nil {
			return nil, err
		}
		n, err := s.db.Reread(l)
		return m{"songs": n}, err
	})
}
