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
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"unicode"

	"go.senan.xyz/taglib"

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
			Name, Source, Link string
			Songs              []store.Want
			Playlist           bool
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		q, err := s.db.Ask(a.user, b.Name, b.Source, b.Link, b.Songs, b.Playlist)
		if err == nil && q.State == "approved" {
			s.fetching.start()
		}
		return q, err
	})
	member("GET /api/v1/requests/picture", s.linkPicture)
	member("GET /api/v1/requests/mine", func(a *ask) (any, error) {
		return s.db.Requests("q.user_id=? and q.state<>'cancelled'", a.user.ID)
	})
	member("DELETE /api/v1/requests/{id}", func(a *ask) (any, error) { return m{}, s.db.CancelRequest(a.user.ID, a.id("id")) })
	owner("GET /api/v1/requests", func(a *ask) (any, error) { return s.db.Requests("q.state<>'cancelled'") })
	owner("POST /api/v1/requests/{id}/{answer}", func(a *ask) (any, error) {
		var b struct{ Reason string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if w := a.PathValue("answer"); w != "approve" && w != "decline" {
			return nil, bad(404, "There is nothing at this address.")
		}
		err := s.db.Decide(a.id("id"), a.PathValue("answer") == "approve", b.Reason)
		s.fetching.start()
		return m{}, err
	})
	owner("POST /api/v1/add", s.upload)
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
			f = s.follow(a, l)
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
func (s *Server) follow(a *ask, l links.Link) (f reached) {
	open := s.db.Setting("linkSongs") == "1"
	if open && l.Kind != "song" {
		read := s.tubeMusic
		if l.Service == "spotify" {
			read = s.spotifyList
		}
		f, err := read(a.Context(), l)
		if err == nil {
			f.kind = kindOf(f.kind, l.Kind)
			return f
		}
		log.Print("link: ", l.Service, " ", l.Kind, ": ", err)
	}
	f.kind = kindOf("", l.Kind)
	switchOn := "the owner switches on “List the songs of links” on the server page, under Requests."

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
	if err := s.get(a.Context(), base+"/oembed?format=json&url="+url.QueryEscape(l.Clean), &o); err != nil || o.Title == "" {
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
		if f.songs, err = s.tubeList(a, l.ID, key); err != nil {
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

func (s *Server) tubeList(a *ask, id, key string) (l []store.Want, err error) {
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
		if err = s.get(a.Context(), s.urls.google+"/youtube/v3/playlistItems?"+q.Encode(), &r); err != nil {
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

func (s *Server) upload(a *ask) (any, error) {
	folders, err := s.db.Folders()
	if err != nil {
		return nil, err
	}
	if len(folders) == 0 {
		return nil, bad(409, "Add a music folder first.")
	}
	to := folders[0]
	for _, f := range folders {
		if strconv.FormatInt(f.ID, 10) == a.q("folder") {
			to = f
		}
	}
	mr, err := a.MultipartReader()
	if err != nil {
		return nil, bad(400, "No files arrived.")
	}
	out := []added{}
	good := 0
	for {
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
		x := added{Name: filepath.Base(p.FileName())}
		var k kept
		k, err = keep(to.Path, x.Name, p)
		if x.Title, x.By = k.title, k.by; err != nil {
			said := store.Said{Text: "Grooly could not write to the music folder."}
			errors.As(err, &said)
			x.Error = said.Text
		} else {
			good++
		}
		out = append(out, x)
	}
	if good > 0 {
		s.scan.start()
	}
	return out, nil
}

// keep checks an arriving file, fills in a missing title and artist, and puts it under Artist/Album.
// It never replaces a file.
func keep(root, name string, from io.Reader) (k kept, err error) {
	k.title, k.by, k.path, err = keepAt(root, name, from)
	return
}

type kept struct{ title, by, path string }

func keepAt(root, name string, from io.Reader) (title, by, path string, err error) {
	ext := strings.ToLower(filepath.Ext(name))
	if !store.AudioTypes[ext] {
		return "", "", "", bad(400, "This is not a music file.")
	}
	tmp, err := os.CreateTemp(root, ".grooly-*"+ext)
	if err != nil {
		return "", "", "", err
	}
	at := tmp.Name()
	tmp.Close()
	os.Remove(at)
	defer os.Remove(at) // gone already when all went well
	if _, err = copyTo(at, from, 2<<30); err != nil {
		return
	}
	if p, e := taglib.ReadProperties(at); e != nil || p.Length <= 0 {
		return "", "", "", bad(400, "This file is damaged or is not music.")
	}
	tags, _ := taglib.ReadTags(at)
	tag := func(k string) string { return strings.TrimSpace(strings.Join(tags[k], ", ")) }
	title, by = tag("TITLE"), tag("ARTIST")
	if title == "" || by == "" {
		bare := strings.TrimSuffix(name, filepath.Ext(name))
		if a, t, ok := strings.Cut(bare, " - "); ok {
			by, title = cmp.Or(by, strings.TrimSpace(a)), cmp.Or(title, strings.TrimSpace(t))
		}
		title, by = cmp.Or(title, bare), cmp.Or(by, "Unknown artist")
		if err = taglib.WriteTags(at, map[string][]string{"TITLE": {title}, "ARTIST": {by}}, 0); err != nil {
			return
		}
	}
	album := cmp.Or(tag("ALBUM"), "Singles")
	dir := filepath.Join(root, safeName(cmp.Or(tag("ALBUMARTIST"), by)), safeName(album))
	if err = os.MkdirAll(dir, 0o755); err != nil {
		return
	}
	file := title
	if n, _, _ := strings.Cut(tag("TRACKNUMBER"), "/"); n != "" {
		if i, e := strconv.Atoi(n); e == nil && i > 0 {
			file = fmt.Sprintf("%02d %s", i, title)
		}
	}
	for i := 1; ; i++ {
		to := filepath.Join(dir, safeName(file)+ext)
		if i > 1 {
			to = filepath.Join(dir, fmt.Sprintf("%s (%d)%s", safeName(file), i, ext))
		}
		// Claim the name first, so two arriving files can never overwrite each other.
		c, e := os.OpenFile(to, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o644)
		if errors.Is(e, os.ErrExist) && i < 100 {
			continue
		}
		if e != nil {
			return "", "", "", e
		}
		c.Close()
		if err = os.Rename(at, to); err != nil {
			os.Remove(to)
		}
		return title, by, to, err
	}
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
