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

type services struct{ youtube, google, spotify, lyrics, albums, pictures, facts, commons, apple string }

var public = services{"https://www.youtube.com", "https://www.googleapis.com", "https://open.spotify.com", "https://lrclib.net", "https://musicbrainz.org", "https://coverartarchive.org", "https://www.wikidata.org", "https://commons.wikimedia.org", "https://itunes.apple.com"}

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
		return s.db.Ask(a.user, b.Name, b.Source, b.Link, b.Songs, b.Playlist)
	})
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
		return m{}, s.db.Decide(a.id("id"), a.PathValue("answer") == "approve", b.Reason)
	})
	owner("POST /api/v1/add", s.upload)
}

// look reads links, or a list of songs, and compares them with the library.
func (s *Server) look(a *ask, text string) (looked, error) {
	out := looked{Songs: []wanted{}, Notes: []string{}}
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
				out.Notes = append(out.Notes, "One link was left out. Grooly reads YouTube, YouTube Music and Spotify links to songs and playlists.")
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
		return out, bad(400, "This link cannot be read. Grooly reads YouTube, YouTube Music and Spotify links to songs and playlists.")
	case len(ls) > 20:
		return out, bad(400, "Paste up to 20 links at a time.")
	default:
		for _, l := range ls {
			name, w, note := s.follow(a, l)
			if note != "" {
				out.Notes = append(out.Notes, note)
			}
			out.Name = cmp.Or(out.Name, name)
			want = append(want, w...)
			out.Many = out.Many || l.Kind != "song" && l.Kind != "track"
		}
		out.Link = ls[0].Clean
		out.Source = map[string]string{"youtube": "YouTube", "spotify": "Spotify"}[ls[0].Service] + map[bool]string{true: " playlist", false: " song"}[out.Many]
		if ls[0].Kind == "album" {
			out.Source = "Spotify album"
		}
		if len(ls) > 1 {
			out.Source = fmt.Sprintf("%d links", len(ls))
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

func (s *Server) follow(a *ask, l links.Link) (name string, want []store.Want, note string) {
	var o struct {
		Title  string
		Author string `json:"author_name"`
	}
	lists := l.Service == "spotify" && s.db.Setting("spotifyLists") == "1"
	if lists {
		name, want, err := s.spotifyList(a.Context(), l)
		if err == nil {
			if l.Kind == "playlist" && len(want) >= spotifyMost {
				note = fmt.Sprintf("Spotify shows only the first %d songs of a playlist. If “%s” is longer, paste the others as a list.", spotifyMost, name)
			}
			return name, want, note
		}
		log.Print("spotify: ", err)
	}
	base := s.urls.youtube
	if l.Service == "spotify" {
		base = s.urls.spotify
	}
	if err := s.get(a.Context(), base+"/oembed?format=json&url="+url.QueryEscape(l.Clean), &o); err != nil || o.Title == "" {
		return "", nil, "One link could not be opened. It may be private or removed."
	}
	switch l.Service + " " + l.Kind {
	case "youtube song":
		by, title := links.Name(o.Title, o.Author)
		return title, []store.Want{{Title: title, Artist: by}}, ""
	case "youtube playlist":
		key := s.db.Setting("googleKey")
		if key == "" {
			return o.Title, nil, "Found the playlist “" + o.Title + "”. To list its songs, the owner adds a free Google key on the server page. Until then, paste the songs as a list."
		}
		want, err := s.tubeList(a, l.ID, key)
		if err != nil {
			return o.Title, nil, "YouTube did not give the songs of “" + o.Title + "”. Ask the owner to check the Google key, or try again later."
		}
		return o.Title, want, ""
	case "spotify track":
		return o.Title, []store.Want{{Title: o.Title}}, "Spotify does not say who sings “" + o.Title + "”. Please check the artist."
	}
	if lists {
		return o.Title, nil, "Found “" + o.Title + "”, but Spotify did not give its songs. Try again later, or paste them as a list."
	}
	return o.Title, nil, "Found “" + o.Title + "”. To list its songs, the owner switches on Spotify song lists on the server page. Until then, paste the songs as a list."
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
		if x.Title, x.By, err = keep(to.Path, x.Name, p); err != nil {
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
func keep(root, name string, from io.Reader) (title, by string, err error) {
	ext := strings.ToLower(filepath.Ext(name))
	if !store.AudioTypes[ext] {
		return "", "", bad(400, "This is not a music file.")
	}
	tmp, err := os.CreateTemp(root, ".grooly-*"+ext)
	if err != nil {
		return "", "", err
	}
	at := tmp.Name()
	tmp.Close()
	os.Remove(at)
	defer os.Remove(at) // gone already when all went well
	if _, err = copyTo(at, from, 2<<30); err != nil {
		return
	}
	if p, e := taglib.ReadProperties(at); e != nil || p.Length <= 0 {
		return "", "", bad(400, "This file is damaged or is not music.")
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
			return "", "", e
		}
		c.Close()
		if err = os.Rename(at, to); err != nil {
			os.Remove(to)
		}
		return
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
