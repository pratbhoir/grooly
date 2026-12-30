package api

import (
	"bytes"
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"grooly/links"
	"grooly/store"
)

// YouTube Music's own web page asks these addresses for what it shows, without an account. They are not an
// official service, so they can change at any time: the owner switches this on, and without it links work as before.

const (
	topMost     = 50   // songs of an artist that are offered at once
	releaseMost = 200  // albums and singles of an artist
	listMost    = 1000 // songs of a playlist
)

var errNoSongs = errors.New("nothing to list")

// reached is what a link leads to.
type reached struct {
	kind, name, by, picture string
	year                    string // of an album
	songs                   []store.Want
	releases                []release
	note                    string
}

// release is an album or single of an artist, to be opened by its own link.
type release struct {
	Title   string `json:"title"`
	Kind    string `json:"kind"` // Album, Single or EP
	Year    string `json:"year"`
	Picture string `json:"picture"`
	Link    string `json:"link"`
}

func (s *Server) tube(ctx context.Context, what string, ask m) (map[string]any, error) {
	ask["context"] = m{"client": m{"clientName": "WEB_REMIX", "clientVersion": "1." + time.Now().UTC().Format("20060102") + ".01.00", "hl": "en"}}
	b, err := json.Marshal(ask)
	if err != nil {
		return nil, err
	}
	r, err := http.NewRequestWithContext(ctx, "POST", s.urls.music+"/youtubei/v1/"+what+"?prettyPrint=false", bytes.NewReader(b))
	if err != nil {
		return nil, err
	}
	r.Header.Set("User-Agent", "Grooly/"+Version)
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Origin", s.urls.music)
	res, err := s.http.Do(r)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, errors.New(res.Status)
	}
	var v map[string]any
	return v, json.NewDecoder(io.LimitReader(res.Body, 16<<20)).Decode(&v)
}

// tubeMusic lists what an artist, album or playlist link of YouTube or YouTube Music holds.
func (s *Server) tubeMusic(ctx context.Context, l links.Link) (reached, error) {
	ctx, stop := context.WithTimeout(ctx, 45*time.Second)
	defer stop()
	switch l.Kind {
	case "playlist":
		return s.tubePlaylist(ctx, l.ID)
	case "album":
		return s.tubeAlbum(ctx, l.ID)
	}
	id := l.ID
	if strings.HasPrefix(id, "@") {
		v, err := s.tube(ctx, "navigation/resolve_url", m{"url": l.Clean})
		if err != nil {
			return reached{}, err
		}
		if id = text(at(v, "endpoint", "browseEndpoint", "browseId")); !strings.HasPrefix(id, "UC") { // unknown names lead to the home page
			return reached{}, errNoSongs
		}
	}
	return s.tubeArtist(ctx, id)
}

func (s *Server) tubeAlbum(ctx context.Context, id string) (f reached, err error) {
	v, err := s.tube(ctx, "browse", m{"browseId": id})
	if err != nil {
		return
	}
	f = heading(v)
	for _, shelf := range all(v, "musicShelfRenderer") { // other albums are in shelves of another kind
		f.songs = append(f.songs, songs(shelf, f.by, true)...)
	}
	return f, f.empty()
}

func (s *Server) tubePlaylist(ctx context.Context, id string) (f reached, err error) {
	v, err := s.tube(ctx, "browse", m{"browseId": "VL" + id})
	if err != nil {
		return
	}
	shelves := all(v, "musicPlaylistShelfRenderer")
	if f = heading(v); f.name == "" && strings.HasPrefix(id, "OLAK5uy_") { // an album's own playlist: its page knows more
		for _, e := range all(shelves, "browseId") {
			if a := text(e); strings.HasPrefix(a, "MPREb_") {
				return s.tubeAlbum(ctx, a)
			}
		}
	}
	if len(shelves) == 0 {
		return f, errNoSongs
	}
	f.by = "" // who made the list does not sing in it
	f.songs = songs(shelves[0], "", false)
	next := more(shelves[0])
	for next != "" && len(f.songs) < listMost {
		if v, err = s.tube(ctx, "browse", m{"continuation": next}); err != nil {
			break
		}
		page := all(v, "continuationItems")
		l := songs(page, "", false)
		if len(l) == 0 {
			break
		}
		f.songs, next = append(f.songs, l...), more(page)
	}
	if next != "" && len(f.songs) < listMost {
		f.note = fmt.Sprintf("Only the first %d songs could be read. Try again later for the others.", len(f.songs))
	}
	return f, f.empty()
}

func (s *Server) tubeArtist(ctx context.Context, id string) (f reached, err error) {
	v, err := s.tube(ctx, "browse", m{"browseId": id})
	if err != nil {
		return
	}
	f.kind = "artist"
	head := at(v, "header")
	for _, k := range []string{"musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer", "musicHeaderRenderer"} {
		if h := at(head, k); h != nil && f.name == "" {
			f.name = runs(at(h, "title"))
			// An artist's picture is a wide one; the same address gives a square when asked.
			f.picture = squared(cmp.Or(largest(at(h, "foregroundThumbnail")), largest(at(h, "thumbnail"))))
		}
	}
	if f.name == "" {
		return f, errNoSongs
	}

	var wait sync.WaitGroup
	if shelves := all(v, "musicShelfRenderer"); len(shelves) > 0 {
		f.songs = songs(shelves[0], f.name, false)
		if e := text(at(shelves[0], "bottomEndpoint", "browseEndpoint", "browseId")); strings.HasPrefix(e, "VL") {
			wait.Go(func() { // the page itself shows five
				if v, err := s.tube(ctx, "browse", m{"browseId": e}); err == nil {
					if l := songs(all(v, "musicPlaylistShelfRenderer"), f.name, false); len(l) > len(f.songs) {
						f.songs = l
					}
				}
			})
		}
	}
	shelves := all(v, "musicCarouselShelfRenderer")
	groups := make([][]release, len(shelves))
	for i, c := range shelves {
		if groups[i] = releases(c); len(groups[i]) == 0 {
			continue // videos, playlists and other artists
		}
		b := at(c, "header", "musicCarouselShelfBasicHeaderRenderer", "moreContentButton", "buttonRenderer", "navigationEndpoint", "browseEndpoint")
		if e := text(at(b, "browseId")); strings.HasPrefix(e, "MPAD") {
			wait.Go(func() { // the page itself shows ten
				if v, err := s.tube(ctx, "browse", m{"browseId": e, "params": text(at(b, "params"))}); err == nil {
					if l := releases(v); len(l) > len(groups[i]) {
						groups[i] = l
					}
				}
			})
		}
	}
	wait.Wait()
	seen := map[string]bool{}
	for _, r := range slices.Concat(groups...) {
		if !seen[r.Link] && len(f.releases) < releaseMost {
			seen[r.Link] = true
			f.releases = append(f.releases, r)
		}
	}
	f.songs = f.songs[:min(len(f.songs), topMost)]
	return f, f.empty()
}

func (f reached) empty() error {
	if f.name == "" || len(f.songs) == 0 && len(f.releases) == 0 {
		return errNoSongs
	}
	return nil
}

// ---------- Reading the answers. They are deep and change shape now and then, so parts are looked up by name.

// at follows names into v. It gives nil when one is missing.
func at(v any, names ...string) any {
	for _, n := range names {
		o, _ := v.(map[string]any)
		v = o[n]
	}
	return v
}

// all gives every part of v with this name, in a steady order.
func all(v any, name string) (l []any) {
	switch v := v.(type) {
	case []any:
		for _, x := range v {
			l = append(l, all(x, name)...)
		}
	case map[string]any:
		keys := make([]string, 0, len(v))
		for k := range v {
			keys = append(keys, k)
		}
		slices.Sort(keys)
		for _, k := range keys {
			if k == name {
				l = append(l, v[k])
			} else {
				l = append(l, all(v[k], name)...)
			}
		}
	}
	return
}

func text(v any) string { t, _ := v.(string); return strings.Join(strings.Fields(t), " ") }

func runs(v any) string {
	l, _ := at(v, "runs").([]any)
	var b strings.Builder
	for _, r := range l {
		t, _ := at(r, "text").(string)
		b.WriteString(t)
	}
	return strings.Join(strings.Fields(b.String()), " ")
}

func heading(v any) (f reached) {
	if l := all(v, "musicResponsiveHeaderRenderer"); len(l) > 0 {
		kind, rest, _ := strings.Cut(runs(at(l[0], "subtitle")), " • ")
		if aYear.MatchString(rest) {
			f.year = rest
		}
		f.kind, f.name, f.by = kind, runs(at(l[0], "title")), runs(at(l[0], "straplineTextOne"))
		f.picture = largest(at(l[0], "thumbnail"))
	}
	return
}

// more is where a long playlist goes on.
func more(v any) string {
	for _, c := range all(v, "continuationItemRenderer") {
		for _, t := range all(c, "token") {
			if t := text(t); t != "" {
				return t
			}
		}
	}
	return ""
}

// songs reads the rows of a list. by sings where a row does not say who does.
func songs(v any, by string, album bool) (l []store.Want) {
	for _, r := range all(v, "musicResponsiveListItemRenderer") {
		var cols []any
		for _, c := range all(at(r, "flexColumns"), "musicResponsiveListItemFlexColumnRenderer") {
			cols = append(cols, at(c, "text"))
		}
		if len(cols) == 0 || runs(cols[0]) == "" {
			continue
		}
		w := store.Want{Title: runs(cols[0]), Video: text(at(r, "playlistItemData", "videoId"))}
		var long int64 // search results have the length among the names
		var names []string
		for _, c := range cols[1:] {
			rs, _ := at(c, "runs").([]any)
			for _, x := range rs {
				if t := text(at(x, "text")); aLength.MatchString(t) {
					long = clock(t)
				}
				for _, p := range all(at(x, "navigationEndpoint"), "pageType") {
					if p == "MUSIC_PAGE_TYPE_ALBUM" {
						w.Album = text(at(x, "text"))
					}
					if n := text(at(x, "text")); n != "" && (p == "MUSIC_PAGE_TYPE_ARTIST" || p == "MUSIC_PAGE_TYPE_USER_CHANNEL") {
						names = append(names, n)
					}
				}
			}
		}
		if w.Artist = strings.Join(names, ", "); w.Artist == "" && len(cols) > 1 {
			w.Artist, _, _ = strings.Cut(runs(cols[1]), " • ")
		}
		w.Artist = cmp.Or(w.Artist, by)
		var kind any
		if k := all(r, "musicVideoType"); len(k) > 0 {
			kind = k[0]
		}
		switch {
		case album || kind == "MUSIC_VIDEO_TYPE_ATV":
			// The recording itself. In other lists a video may stand in, and is often longer than its song. Albums
			// have videos too, but show the length of the song.
			for _, c := range all(at(r, "fixedColumns"), "musicResponsiveListItemFixedColumnRenderer") {
				w.Ms = clock(runs(at(c, "text")))
			}
			w.Ms = cmp.Or(w.Ms, long)
		case kind == "MUSIC_VIDEO_TYPE_OMV":
		default: // somebody's own video: its title often holds the artist
			w.Artist, w.Title = links.Name(w.Title, w.Artist)
		}
		l = append(l, w)
	}
	return
}

// clock reads "3:54" and "1:02:03".
func clock(t string) (ms int64) {
	for _, p := range strings.Split(t, ":") {
		n, err := strconv.ParseInt(p, 10, 32)
		if err != nil || n < 0 {
			return 0
		}
		ms = ms*60 + n
	}
	return ms * 1000
}

var aLength = regexp.MustCompile(`^\d{1,2}(:\d\d){1,2}$`)

// searchSongs asks YouTube Music for recordings. Videos are left out.
func (s *Server) searchSongs(ctx context.Context, q string) (l []offer, err error) {
	ctx, stop := context.WithTimeout(ctx, 30*time.Second)
	defer stop()
	v, err := s.tube(ctx, "search", m{"query": q, "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA=="}) // the “Songs” button
	if err != nil {
		return
	}
	for _, r := range all(v, "musicResponsiveListItemRenderer") {
		w := songs(map[string]any{"musicResponsiveListItemRenderer": r}, "", false)
		if len(w) == 0 || !store.IsVideo(w[0].Video) {
			continue
		}
		o := offer{Want: w[0]}
		for _, e := range all(at(r, "flexColumns"), "browseId") {
			if id := text(e); strings.HasPrefix(id, "MPREb_") {
				o.disc = id
			}
		}
		l = append(l, o)
	}
	return
}

var aYear = regexp.MustCompile(`^(19|20)\d\d$`)

func releases(v any) (l []release) {
	usual := "Album"
	if strings.Contains(runs(at(v, "header", "musicCarouselShelfBasicHeaderRenderer", "title")), "Single") {
		usual = "Single"
	}
	for _, x := range all(v, "musicTwoRowItemRenderer") {
		id := text(at(x, "navigationEndpoint", "browseEndpoint", "browseId"))
		clean, err := links.Read("https://music.youtube.com/browse/" + id)
		if r := (release{Title: runs(at(x, "title")), Kind: usual, Link: clean.Clean}); err == nil && clean.Kind == "album" && r.Title != "" {
			for _, p := range strings.Split(runs(at(x, "subtitle")), " • ") {
				if aYear.MatchString(p) {
					r.Year = p
				} else if p == "Album" || p == "Single" || p == "EP" {
					r.Kind = p
				}
			}
			r.Picture = largest(at(x, "thumbnailRenderer"))
			l = append(l, r)
		}
	}
	return
}

// largest is the address of the largest size on offer that is not wasteful.
func largest(v any) (best string) {
	for _, l := range all(v, "thumbnails") {
		l, _ := l.([]any)
		for _, x := range l {
			wide, _ := at(x, "width").(float64)
			if u := text(at(x, "url")); best == "" || wide <= 600 {
				best = u
			}
		}
	}
	return
}

var sized = regexp.MustCompile(`=w\d+-h\d+`)

func squared(u string) string { return sized.ReplaceAllString(u, "=w544-h544") }

// ---------- Pictures

// pictured says if an address is one of the places the services keep their covers.
func (s *Server) pictured(u string) bool {
	if s.urls.music != public.music && strings.HasPrefix(u, s.urls.music+"/") { // in tests
		return true
	}
	x, err := url.Parse(u)
	if err != nil || x.Scheme != "https" || x.User != nil || x.Port() != "" {
		return false
	}
	h := x.Hostname()
	return h == "lh3.googleusercontent.com" || h == "yt3.googleusercontent.com" || h == "yt3.ggpht.com" || h == "i.ytimg.com" ||
		h == "i.scdn.co" || strings.HasSuffix(h, ".spotifycdn.com")
}

// linkPicture passes on a cover, so that nobody's browser or phone calls these services itself.
func (s *Server) linkPicture(a *ask) (any, error) {
	u := a.q("u")
	if s.db.Setting("linkSongs") != "1" && s.db.Setting("download") != "1" || !s.pictured(u) {
		return nil, bad(404, "There is no picture here.")
	}
	select {
	case s.linked <- struct{}{}:
		defer func() { <-s.linked }()
	case <-a.Context().Done():
		return nil, a.Context().Err()
	}
	b, code, err := s.fetch(a.Context(), s.http, u, 4<<20)
	kind := http.DetectContentType(b)
	if err != nil || code != 200 || kind != "image/jpeg" && kind != "image/png" && kind != "image/webp" {
		return nil, bad(404, "There is no picture here.")
	}
	a.w.Header().Set("Content-Type", kind)
	a.w.Header().Set("Cache-Control", "private, max-age=604800")
	a.w.Write(b)
	return done, nil
}
