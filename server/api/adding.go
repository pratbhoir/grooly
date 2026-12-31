package api

import (
	"cmp"
	"context"
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"

	"grooly/links"
	"grooly/store"
)

type services struct{ youtube, google, spotify, lyrics, albums, pictures, facts, commons, apple, music string }

var public = services{"https://www.youtube.com", "https://www.googleapis.com", "https://open.spotify.com", "https://lrclib.net", "https://musicbrainz.org", "https://coverartarchive.org", "https://www.wikidata.org", "https://commons.wikimedia.org", "https://itunes.apple.com", "https://music.youtube.com"}

func (s *Server) get(ctx context.Context, u string, v any) error {
	r, err := http.NewRequestWithContext(ctx, "GET", u, nil)
	if err != nil {
		return err
	}
	r.Header.Set("User-Agent", "Grooly/"+Version)
	res, err := s.http.Do(r)
	if err != nil {
		return errors.New("no answer") // the real error would show the address, which can hold a key
	}
	return decode(res, v)
}

type wanted struct {
	store.Want
	State string       `json:"state"` // have, choose, need
	Found []store.Song `json:"found"`
}

type looked struct {
	Name   string   `json:"name"`
	Source string   `json:"source"`
	Link   string   `json:"link"`
	Many   bool     `json:"many"`
	Songs  []wanted `json:"songs"`
	Notes  []string `json:"notes"`

	Kind     string    `json:"kind"`     // song, album, artist, playlist or list
	By       string    `json:"by"`       // who made the album
	Picture  string    `json:"picture"`  // to be fetched through this server
	Fetches  bool      `json:"fetches"`  // songs that are not here can be downloaded
	Follow   bool      `json:"follow"`   // this playlist can be tracked
	Releases []release `json:"releases"` // albums and singles of an artist, whose songs are the most played ones
}

func (s *Server) adding(member, owner route) {
	member("POST /api/v1/requests/look", func(a *ask) (any, error) {
		var b struct{ Text string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return s.look(a, b.Text)
	})
	member("POST /api/v1/requests", func(a *ask) (any, error) {
		var b struct {
			Name, Source, Link  string
			Note, Picture       string
			Songs, Left         []store.Want
			Playlist, Following bool
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		more := store.Asking{Note: b.Note, Left: b.Left[:min(len(b.Left), 1000)]}
		if s.pictured(b.Picture) {
			more.Picture = b.Picture
		}
		if _, ok := followable(b.Source, b.Link); ok {
			more.Follow = b.Following
		}
		q, err := s.db.AskFor(a.user, b.Name, b.Source, b.Link, b.Songs, b.Playlist, more)
		if err == nil && q.State == "approved" {
			s.fetching.start()
		}
		return q, err
	})
	member("GET /api/v1/requests/picture", s.linkPicture)
	member("GET /api/v1/requests/mine", func(a *ask) (any, error) {
		return s.db.Requests("q.user_id=? and q.state<>'cancelled'", a.user.ID)
	})
	member("POST /api/v1/requests/news", func(a *ask) (any, error) { return s.db.News(a.user.ID) })
	member("GET /api/v1/requests/{id}", s.oneRequest)
	member("DELETE /api/v1/requests/{id}", func(a *ask) (any, error) { return m{}, s.deleteRequests(a, []int64{a.id("id")}) })
	member("POST /api/v1/requests/delete", func(a *ask) (any, error) {
		l, err := chosen(a)
		if err != nil {
			return nil, err
		}
		return m{}, s.deleteRequests(a, l)
	})
	member("POST /api/v1/requests/undelete", func(a *ask) (any, error) {
		l, err := chosen(a)
		if err != nil {
			return nil, err
		}
		if err = s.db.UndoDelete(whose(a), l); err == nil {
			s.fetching.start()
		}
		return m{}, err
	})
	member("POST /api/v1/requests/{id}/archive", func(a *ask) (any, error) {
		var b struct{ Untrack bool }
		a.body(&b) // older apps send nothing
		err := s.db.Archive(whose(a), a.id("id"), a.user.ID, true)
		if err == nil && b.Untrack {
			_, err = s.db.Follow(whose(a), a.id("id"), a.user.ID, "")
		}
		return m{}, err
	})
	member("POST /api/v1/requests/{id}/restore", func(a *ask) (any, error) {
		return m{}, s.db.Archive(whose(a), a.id("id"), a.user.ID, false)
	})
	member("POST /api/v1/requests/{id}/again", func(a *ask) (any, error) {
		var b struct{ Leave []string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.AskAgain(a.user.ID, a.id("id"), ids(b.Leave))
	})
	member("POST /api/v1/requests/{id}/follow", func(a *ask) (any, error) {
		var b struct{ Mode, Missed string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if b.Mode != "" && b.Mode != "ask" && b.Mode != "auto" {
			return nil, bad(400, "Grooly did not understand this request.")
		}
		if b.Mode == "auto" && a.user.Role != "owner" {
			return nil, bad(403, "Only the owner can let new songs come by themselves.")
		}
		q, err := s.db.OneRequest(whose(a), a.id("id"))
		if err != nil {
			return nil, err
		}
		if _, ok := followable(q.Source, q.Link); !ok && b.Mode != "" {
			return nil, bad(409, cannotTrack)
		}
		on := b.Mode != "" && q.Follow == "" && (q.State == "approved" || q.State == "ready") && (a.user.Role == "owner" || !q.Stopped)
		var past []store.Want
		if on && b.Missed == "skip" { // only what comes from now on
			if past, _, err = s.addedSince(a.Context(), q); err != nil {
				return nil, err
			}
		}
		asked, err := s.db.Follow(whose(a), q.ID, a.user.ID, b.Mode, past...)
		if err != nil {
			return nil, err
		}
		var g store.Grown
		if on && b.Missed == "take" {
			if f, err := s.db.Following(q.ID); err == nil {
				g, _ = s.lookAgain(a.Context(), f) // it is tracked now, and says itself what went wrong
			}
		}
		return m{"asked": asked, "found": g.All()}, nil
	})
	// How many songs came to a playlist while it was not tracked.
	member("GET /api/v1/requests/{id}/added", func(a *ask) (any, error) {
		q, err := s.db.OneRequest(whose(a), a.id("id"))
		if err != nil {
			return nil, err
		}
		_, l, err := s.addedSince(a.Context(), q)
		names := []string{}
		for _, w := range l[:min(len(l), 3)] {
			names = append(names, w.Title)
		}
		return m{"songs": len(l), "names": names}, err
	})
	member("POST /api/v1/requests/{id}/check", func(a *ask) (any, error) {
		q, err := s.db.OneRequest(whose(a), a.id("id"))
		if err != nil {
			return nil, err
		}
		f, err := s.db.Following(q.ID)
		if err != nil {
			return nil, err
		}
		if time.Since(time.UnixMilli(f.Checked)) < s.rest {
			return nil, bad(429, "Grooly looked a moment ago. Try again in a minute.")
		}
		return s.lookAgain(a.Context(), f)
	})
	member("POST /api/v1/requests/songs/{id}/wrong", func(a *ask) (any, error) {
		var b struct{ On bool }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if a.user.Role == "owner" && !b.On {
			return m{}, s.db.Settled(a.id("id"))
		}
		return m{}, s.db.Report(a.user.ID, a.id("id"), b.On)
	})
	owner("GET /api/v1/requests", func(a *ask) (any, error) { return s.db.Requests("q.state<>'cancelled'") })
	owner("GET /api/v1/requests/waiting", func(a *ask) (any, error) {
		n, err := s.db.WaitingRequests()
		return m{"waiting": n}, err
	})
	owner("POST /api/v1/requests/{id}/{answer}", func(a *ask) (any, error) {
		var b struct {
			Reason string
			Leave  []string
			Track  *string // only when the person wants the playlist tracked
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		id, me := a.id("id"), a.user.ID
		var err error
		switch a.PathValue("answer") {
		case "approve":
			var track []string
			if b.Track != nil {
				if *b.Track != "" && *b.Track != "ask" && *b.Track != "auto" {
					return nil, bad(400, "Grooly did not understand this request.")
				}
				track = append(track, *b.Track)
			}
			err = s.db.Approve(id, me, ids(b.Leave), track...)
		case "decline":
			err = s.db.Decline(id, me, b.Reason)
		case "reopen":
			err = s.db.Reopen(id, me)
		case "pause":
			if err = s.db.Hold(id, me, true); err == nil {
				s.fetching.drop(func(n *fetchNow) bool { return n.Request == id })
			}
		case "continue":
			err = s.db.Hold(id, me, false)
		case "stop":
			if err = s.db.StopRest(id, me); err == nil {
				s.fetching.drop(func(n *fetchNow) bool { return n.Request == id })
				err = s.db.Tend(time.Now())
			}
		default:
			return nil, bad(404, "There is nothing at this address.")
		}
		s.fetching.start()
		return m{}, err
	})
	owner("POST /api/v1/add", s.upload)
}

// chosen reads which requests are meant.
func chosen(a *ask) ([]int64, error) {
	var b struct{ IDs []string }
	if err := a.body(&b); err != nil {
		return nil, err
	}
	if len(b.IDs) == 0 || len(b.IDs) > 1000 {
		return nil, bad(400, "Choose between 1 and 1,000 requests.")
	}
	return ids(b.IDs), nil
}

func (s *Server) deleteRequests(a *ask, l []int64) error {
	if err := s.db.DeleteRequests(whose(a), a.user.ID, l); err != nil {
		return err
	}
	s.fetching.drop(func(n *fetchNow) bool { return slices.Contains(l, n.Request) })
	return nil
}

// whose is the person whose requests may be changed: 0 stands for everyone's.
func whose(a *ask) int64 {
	if a.user.Role == "owner" {
		return 0
	}
	return a.user.ID
}

// oneRequest is everything about a request: its songs, how far each one is, and what happened.
func (s *Server) oneRequest(a *ask) (any, error) {
	q, err := s.db.OneRequest(whose(a), a.id("id"))
	if err != nil {
		return nil, err
	}
	l, err := s.db.Pieces(a.user.ID, q.ID)
	if err != nil {
		return nil, err
	}
	e, err := s.db.Events(q)
	if err != nil {
		return nil, err
	}
	now, still := s.fetching.doing()
	for i := range l {
		if now != nil && l[i].ID == now.ID && (l[i].State == "getting" || l[i].State == "waiting") {
			l[i].State, l[i].Percent, l[i].Place = "getting", now.Percent, 0
		} else if l[i].State == "getting" {
			l[i].State = "waiting"
		}
	}
	folder := ""
	if f, ok := s.fetching.folder(); ok {
		folder = s.filing(f).root
	}
	_, can := followable(q.Source, q.Link)
	return m{"request": q, "songs": l, "events": e, "still": still, "folder": folder, "canFollow": can, "hours": s.every(), "weekly": s.weekly()}, nil
}

const canRead = "Grooly reads YouTube, YouTube Music and Spotify links to songs, albums, artists and playlists."

// look reads links, or a list of songs, and compares them with the library.
func (s *Server) look(a *ask, text string) (looked, error) {
	out := looked{Kind: "list", Songs: []wanted{}, Notes: []string{}, Releases: []release{}, Fetches: s.db.Setting("download") == "1"}
	text = strings.TrimSpace(strings.TrimPrefix(text, "\ufeff"))
	if text == "" {
		return out, bad(400, "Paste a link or a list of songs first.")
	}
	var want []store.Want
	var ls []links.Link
	for _, w := range strings.Fields(text) {
		if strings.HasPrefix(w, "http://") || strings.HasPrefix(w, "https://") || strings.HasPrefix(w, "spotify:") {
			l, err := links.Read(w)
			if err != nil {
				out.Notes = append(out.Notes, "One link was left out. "+canRead)
				continue
			}
			ls = append(ls, l)
		}
	}
	switch {
	case strings.HasPrefix(text, "#EXTM3U"), len(ls) == 0 && len(out.Notes) == 0:
		out.Source, out.Name = "List", "My list"
		want = songList(text)
		if len(want) == 0 {
			return out, bad(400, "No songs found. Write one on each line, like: Artist - Song")
		}
	case len(ls) == 0:
		return out, bad(400, "This link cannot be read. "+canRead)
	case len(ls) > 20:
		return out, bad(400, "Paste up to 20 links at a time.")
	default:
		var f reached
		for _, l := range ls {
			f = s.follow(a.Context(), l)
			if f.note != "" {
				out.Notes = append(out.Notes, f.note)
			}
			out.Name = cmp.Or(out.Name, f.name)
			for i := range f.songs {
				if f.kind == "album" || f.kind == "EP" || f.kind == "single" {
					f.songs[i].Album = f.name
				}
			}
			want = append(want, f.songs...)
			out.Many = out.Many || f.kind != "song"
		}
		out.Link = ls[0].Clean
		if len(ls) > 1 {
			out.Source = fmt.Sprintf("%d links", len(ls))
			break
		}
		out.Kind, out.By, out.Picture = f.kind, f.by, f.picture
		out.Releases = append(out.Releases, f.releases...)
		out.Source = map[string]string{"youtube": "YouTube ", "spotify": "Spotify "}[ls[0].Service] + f.kind
		if ls[0].Service == "youtube" && f.kind != "song" && f.kind != "playlist" {
			out.Source = "YouTube Music " + f.kind
		}
	}
	out.Many = out.Many || len(want) > 1
	if _, ok := followable(out.Source, out.Link); ok && len(want) > 0 && len(ls) == 1 {
		out.Follow = true
	}
	if len(want) > 1000 {
		want = want[:1000]
		out.Notes = append(out.Notes, "Only the first 1,000 songs are shown.")
	}
	for _, w := range want {
		sure, found, err := s.db.Match(a.user.ID, w)
		if err != nil {
			return out, err
		}
		x := wanted{w, "need", []store.Song{}}
		if sure {
			x.State, x.Found, x.Song = "have", found[:1], found[0].ID
		} else if len(found) > 0 {
			x.State, x.Found = "choose", found
		}
		out.Songs = append(out.Songs, x)
	}
	return out, nil
}

// follow finds out what a link leads to. A note says why when that is less than one would expect.
func (s *Server) follow(ctx context.Context, l links.Link) (f reached) {
	open := s.db.Setting("linkSongs") == "1"
	if open && l.Kind != "song" {
		read := s.tubeMusic
		if l.Service == "spotify" {
			read = s.spotifyList
		}
		f, err := read(ctx, l)
		if err == nil {
			f.kind = kindOf(f.kind, l.Kind)
			return f
		}
		log.Print("link: ", l.Service, " ", l.Kind, ": ", err)
	}
	f.kind = kindOf("", l.Kind)
	switchOn := "the owner switches on “List the songs of links” on the server page, under Downloads."

	// The official way knows only names, and nothing of YouTube's artists and albums.
	if l.Service == "youtube" && (l.Kind == "artist" || l.Kind == "album") {
		f.note = "No songs were found behind this " + l.Kind + " link. It may not be music, or YouTube Music is not answering. Try again later, or paste a list."
		if !open {
			f.note = "To list the songs of this " + l.Kind + ", " + switchOn
		}
		return
	}
	var o struct {
		Title  string
		Author string `json:"author_name"`
	}
	base := s.urls.youtube
	if l.Service == "spotify" {
		base = s.urls.spotify
	}
	if err := s.get(ctx, base+"/oembed?format=json&url="+url.QueryEscape(l.Clean), &o); err != nil || o.Title == "" {
		f.note = "One link could not be opened. It may be private or removed."
		return
	}
	f.name = o.Title
	key := s.db.Setting("googleKey")
	switch {
	case f.kind == "song" && l.Service == "youtube":
		by, title := links.Name(o.Title, o.Author)
		f.name, f.songs = title, []store.Want{{Title: title, Artist: by, Video: l.ID}}
	case f.kind == "song":
		f.songs = []store.Want{{Title: o.Title}}
		f.note = "Spotify does not say who sings “" + o.Title + "”. Please check the artist."
	case l.Service == "youtube" && key != "":
		var err error
		if f.songs, err = s.tubeList(ctx, l.ID, key); err != nil {
			f.note = "YouTube did not give the songs of “" + o.Title + "”. Ask the owner to check the Google key, or try again later."
		}
	case open:
		f.note = "Found “" + o.Title + "”, but its songs could not be listed. Try again later, or paste them as a list."
	default:
		f.note = "Found “" + o.Title + "”. To list its songs, " + switchOn + " Until then, paste the songs as a list."
	}
	return
}

// kindOf says what a link leads to, in the words shown to people. The page itself knows best.
func kindOf(page, link string) string {
	switch p := strings.ToLower(page); p {
	case "album", "single", "artist", "playlist":
		return p
	case "ep":
		return "EP"
	}
	if link == "track" {
		return "song"
	}
	return link
}

func (s *Server) tubeList(ctx context.Context, id, key string) (l []store.Want, err error) {
	page := ""
	for range 20 {
		var r struct {
			NextPageToken string
			Items         []struct {
				Snippet struct {
					Title                  string
					VideoOwnerChannelTitle string
				}
			}
		}
		q := url.Values{"part": {"snippet"}, "maxResults": {"50"}, "playlistId": {id}, "key": {key}, "pageToken": {page}}
		if err = s.get(ctx, s.urls.google+"/youtube/v3/playlistItems?"+q.Encode(), &r); err != nil {
			return
		}
		for _, i := range r.Items {
			if i.Snippet.VideoOwnerChannelTitle != "" { // empty for private and removed videos
				by, t := links.Name(i.Snippet.Title, i.Snippet.VideoOwnerChannelTitle)
				l = append(l, store.Want{Title: t, Artist: by})
			}
		}
		if page = r.NextPageToken; page == "" {
			break
		}
	}
	return
}

var numbered = regexp.MustCompile(`^\s*\d{1,4}[.)]\s+`)

// songList reads M3U, CSV with a heading line, or one "Artist - Song" on each line.
func songList(text string) (l []store.Want) {
	lines := strings.Split(strings.ReplaceAll(text, "\r\n", "\n"), "\n")
	pair := func(t string) (w store.Want) {
		t = strings.TrimSpace(numbered.ReplaceAllString(t, ""))
		for _, d := range []string{" - ", " – ", " — ", "\t"} {
			if a, b, ok := strings.Cut(t, d); ok {
				return store.Want{Artist: strings.TrimSpace(a), Title: strings.TrimSpace(b)}
			}
		}
		return store.Want{Title: t}
	}
	if strings.HasPrefix(lines[0], "#EXTM3U") {
		for _, x := range lines {
			if v, ok := strings.CutPrefix(x, "#EXTINF:"); ok {
				if secs, t, ok := strings.Cut(v, ","); ok && strings.TrimSpace(t) != "" {
					w := pair(t)
					n, _ := strconv.ParseFloat(strings.Fields(secs + " 0")[0], 64)
					w.Ms = int64(max(n, 0) * 1000)
					l = append(l, w)
				}
			}
		}
		return
	}
	r := csv.NewReader(strings.NewReader(text))
	r.FieldsPerRecord, r.LazyQuotes = -1, true
	if head, err := r.Read(); err == nil && len(head) > 1 {
		title, artist, ms := -1, -1, -1
		for i, h := range head {
			switch h = strings.ToLower(strings.TrimSpace(h)); {
			case title < 0 && (h == "title" || h == "track name" || h == "track" || h == "song" || h == "name" || h == "song title"):
				title = i
			case artist < 0 && strings.HasPrefix(h, "artist"):
				artist = i
			case h == "duration (ms)" || h == "track duration (ms)" || h == "duration_ms":
				ms = i
			}
		}
		if title >= 0 && artist >= 0 {
			for {
				rec, err := r.Read()
				if errors.Is(err, io.EOF) || err != nil && rec == nil {
					return
				}
				if len(rec) > max(title, artist) && strings.TrimSpace(rec[title]) != "" {
					w := store.Want{Title: strings.TrimSpace(rec[title]), Artist: strings.TrimSpace(rec[artist])}
					if ms >= 0 && ms < len(rec) {
						w.Ms, _ = strconv.ParseInt(rec[ms], 10, 64)
					}
					l = append(l, w)
				}
			}
		}
	}
	for _, x := range lines {
		if x = strings.TrimSpace(x); x != "" && !strings.HasPrefix(x, "#") && !strings.Contains(x, "://") {
			l = append(l, pair(x))
		}
	}
	return
}

// ---------- Files the owner adds

type added struct {
	Name  string `json:"name"`
	Title string `json:"title"`
	By    string `json:"by"`
	Error string `json:"error"`
}

// upload takes files from the owner. With a song of a request in the address, the file is for that song.
func (s *Server) upload(a *ask) (any, error) {
	to, ok := s.fetching.folder()
	if !ok {
		return nil, bad(409, "Add a music folder first.")
	}
	folders, err := s.db.Folders()
	if err != nil {
		return nil, err
	}
	for _, f := range folders {
		if strconv.FormatInt(f.ID, 10) == a.q("folder") {
			to = f
		}
	}
	x := s.filing(to).of(a.user.Name, "", 0)
	var d store.Download
	if a.q("song") != "" {
		id, _ := strconv.ParseInt(a.q("song"), 10, 64)
		if d, err = s.db.OneDownload(id); err != nil {
			return nil, err
		}
		x = x.of(d.By, d.For, d.No)
	}
	mr, err := a.MultipartReader()
	if err != nil {
		return nil, bad(400, "No files arrived.")
	}
	out := []added{}
	good := 0
	for d.ID == 0 || good == 0 {
		p, err := mr.NextPart()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, bad(400, "The files stopped arriving. Try again.")
		}
		if p.FileName() == "" {
			continue
		}
		one := added{Name: filepath.Base(p.FileName())}
		var k kept
		if d.ID == 0 {
			k, err = x.keep(one.Name, p)
		} else {
			s.fetching.drop(func(n *fetchNow) bool { return n.ID == d.ID })
			if d.Old == "" { // the file it has now, if it was downloaded
				d.Old = s.db.DownloadedPath(d.ID)
			}
			_, err = s.replacing(d, func() (string, error) {
				var err error
				k, err = x.keep(cmp.Or(d.Artist, "Unknown artist")+" - "+d.Title+filepath.Ext(one.Name), p)
				return k.path, err
			})
			if err == nil {
				err = s.db.OwnFile(d.ID, k.path)
			}
		}
		if one.Title, one.By = k.title, k.by; err != nil {
			said := store.Said{Text: cmp.Or(x.problem(), "Grooly could not write to the music folder.")}
			errors.As(err, &said)
			one.Error = said.Text
		} else {
			good++
		}
		out = append(out, one)
	}
	if good > 0 {
		s.scan.only(to.ID, true)
	}
	return out, nil
}

var reserved = regexp.MustCompile(`(?i)^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$`)

// safeName makes a folder or file name that works on Windows, Mac and Linux.
func safeName(n string) string {
	n = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || strings.ContainsRune(`<>:"/\|?*`, r) {
			return '_'
		}
		return r
	}, n)
	if r := []rune(n); len(r) > 80 {
		n = string(r[:80])
	}
	n = strings.Trim(n, " .")
	if n == "" || reserved.MatchString(n) {
		n = "_" + n
	}
	return n
}
