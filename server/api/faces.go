package api

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"

	"grooly/store"
)

// Pictures of artists: MusicBrainz knows who an artist is, Wikidata which picture shows them,
// and Wikimedia Commons has the picture with its photographer and licence. Only the artist's
// name is sent, and an album's name when several artists share one.

// wikimedia says if an address is one of Wikimedia's own; small pictures come from more than one of its hosts.
func wikimedia(u *url.URL) bool {
	return u.Scheme == "https" && u.User == nil && u.Port() == "" && strings.HasSuffix(u.Hostname(), ".wikimedia.org")
}

func commonsOnly(r *http.Request, via []*http.Request) error {
	if len(via) > 3 || !wikimedia(r.URL) && r.URL.Host != via[0].URL.Host {
		return errors.New("led to another address")
	}
	return nil
}

type Person struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	About string `json:"about"` // such as "Indian composer" or "Sweden"
	score int
	names []string
}

func (s *Server) persons(ctx context.Context, name string) ([]Person, error) {
	q := words(name)
	if q == "" {
		return []Person{}, nil
	}
	b, err := s.ask(ctx, s.urls.albums+"/ws/2/artist?"+url.Values{"query": {"artist:(" + q + ") OR alias:(" + q + ")"}, "fmt": {"json"}, "limit": {"12"}}.Encode())
	if err != nil {
		return nil, err
	}
	var v struct {
		Artists []struct {
			ID, Name       string
			Sort           string `json:"sort-name"`
			Score          int
			Disambiguation string
			Area           struct{ Name string }
			Aliases        []struct{ Name string }
		}
	}
	if err := json.Unmarshal(b, &v); err != nil {
		return nil, errors.New("the album database gave an unexpected answer")
	}
	out := []Person{}
	for _, a := range v.Artists {
		if !mbid.MatchString(a.ID) {
			continue
		}
		p := Person{ID: a.ID, Name: a.Name, About: a.Disambiguation, score: a.Score, names: []string{store.Norm(a.Name), store.Norm(a.Sort)}}
		if p.About == "" {
			p.About = a.Area.Name
		}
		for _, x := range a.Aliases {
			p.names = append(p.names, store.Norm(x.Name))
		}
		out = append(out, p)
	}
	return out, nil
}

// whichOne picks the artist, and nobody when it is not clear: no picture is better than a stranger's.
func (s *Server) whichOne(ctx context.Context, a store.Artist) (string, error) {
	name := store.Norm(a.Name)
	if name == "" {
		return "", nil
	}
	l, err := s.persons(ctx, a.Name)
	if err != nil {
		return "", err
	}
	real := slices.DeleteFunc(slices.Clone(l), func(p Person) bool { return p.names[0] != name })
	if len(real) == 0 {
		real = slices.DeleteFunc(l, func(p Person) bool { return !slices.Contains(p.names, name) })
	}
	if len(real) == 1 {
		return real[0].ID, nil
	}
	if len(real) == 0 {
		return "", nil
	}
	page, err := s.db.Artist(0, a.ID, 1)
	if err != nil {
		return "", err
	}
	tried := 0
	for _, al := range page.Albums {
		if store.Norm(store.PlainName(al.Name)) == "" || tried == 2 {
			continue
		}
		tried++
		rs, err := s.releases(ctx, store.PlainName(al.Name), a.Name)
		if err != nil {
			return "", err
		}
		for _, r := range sure(al, rs) {
			for _, p := range real {
				if slices.Contains(r.by, p.ID) {
					return p.ID, nil
				}
			}
		}
	}
	return "", nil
}

var (
	entity = regexp.MustCompile(`/(Q\d{1,12})$`)
	tag    = regexp.MustCompile(`<[^>]*>`)
)

// portrait fetches the picture of one artist, by their number at MusicBrainz.
func (s *Server) portrait(ctx context.Context, id string) (p store.Photo, err error) {
	b, err := s.ask(ctx, s.urls.albums+"/ws/2/artist/"+id+"?inc=url-rels&fmt=json")
	if err != nil {
		return p, err
	}
	var who struct {
		Relations []struct {
			Type string
			URL  struct{ Resource string }
		}
	}
	if err = json.Unmarshal(b, &who); err != nil {
		return p, errors.New("the album database gave an unexpected answer")
	}
	file, item := "", ""
	for _, r := range who.Relations {
		if m := entity.FindStringSubmatch(r.URL.Resource); r.Type == "wikidata" && m != nil {
			item = m[1]
		}
		if _, f, ok := strings.Cut(r.URL.Resource, "commons.wikimedia.org/wiki/File:"); r.Type == "image" && ok {
			file, _ = url.PathUnescape(f)
		}
	}
	read := func(u string, into any) error {
		b, code, err := s.fetch(ctx, s.http, u, 4<<20)
		if err != nil {
			return err
		}
		if code != 200 {
			return fmt.Errorf("the picture collection answered %d", code)
		}
		return json.Unmarshal(b, into)
	}
	if item != "" {
		var v struct {
			Claims struct {
				P18 []struct {
					Mainsnak struct{ Datavalue struct{ Value any } }
				}
			}
		}
		if err = read(s.urls.facts+"/w/api.php?"+url.Values{"action": {"wbgetclaims"}, "entity": {item}, "property": {"P18"}, "format": {"json"}}.Encode(), &v); err != nil {
			return p, err
		}
		if l := v.Claims.P18; len(l) > 0 {
			if f, ok := l[0].Mainsnak.Datavalue.Value.(string); ok {
				file = f
			}
		}
	}
	if file == "" || strings.ContainsAny(file, "|#") {
		return p, errNone
	}
	type info struct {
		ThumbURL       string
		DescriptionURL string
		Extmetadata    map[string]struct{ Value any }
	}
	var v struct {
		Query struct {
			Pages map[string]struct{ Imageinfo []info }
		}
	}
	if err = read(s.urls.commons+"/w/api.php?"+url.Values{"action": {"query"}, "titles": {"File:" + strings.ReplaceAll(file, "_", " ")}, "prop": {"imageinfo"}, "iiprop": {"url|extmetadata"}, "iiurlwidth": {"960"}, "format": {"json"}}.Encode(), &v); err != nil {
		return p, err
	}
	for _, page := range v.Query.Pages {
		if len(page.Imageinfo) == 0 {
			continue
		}
		i := page.Imageinfo[0]
		text := func(k string) string {
			t, _ := i.Extmetadata[k].Value.(string)
			t = strings.Join(strings.Fields(html.UnescapeString(tag.ReplaceAllString(t, " "))), " ")
			if r := []rune(t); len(r) > 90 {
				t = strings.TrimSpace(string(r[:88])) + "…"
			}
			return t
		}
		u, err := url.Parse(i.ThumbURL)
		if err != nil || !(wikimedia(u) || strings.HasPrefix(i.ThumbURL, s.urls.commons+"/")) {
			return p, errNone
		}
		b, code, err := s.fetch(ctx, s.photos, i.ThumbURL, 15<<20)
		if err != nil {
			return p, err
		}
		if code != 200 {
			return p, fmt.Errorf("the picture collection answered %d", code)
		}
		if p.Body = square(b, 800, .15); len(p.Body) == 0 {
			return p, errNone
		}
		p.Credit = "Photo"
		if by := text("Artist"); by != "" {
			p.Credit += ": " + by
		}
		if l := text("LicenseShortName"); l != "" {
			p.Credit += ", " + l
		}
		p.Credit += ", Wikimedia Commons"
		if strings.HasPrefix(i.DescriptionURL, "https://commons.wikimedia.org/") {
			p.Link = i.DescriptionURL
		}
		p.Source, p.At = "online", time.Now().UnixMilli()
		return p, nil
	}
	return p, errNone
}

func (s *Server) lookForFaces(f *finder, ctx context.Context, again bool) string {
	wrong := func(err error) string {
		log.Print("artist pictures: ", err)
		return "Something went wrong on the server."
	}
	before := time.Now()
	if !again {
		before = before.AddDate(0, -3, 0)
	}
	l, err := s.db.Faceless(before.UnixMilli())
	if err != nil {
		return wrong(err)
	}
	f.mu.Lock()
	f.State.All, f.State.Checked = len(l), true
	f.mu.Unlock()
	failed := 0
	for _, a := range l {
		f.mu.Lock()
		f.State.Album = a.Name
		f.mu.Unlock()
		id, err := s.whichOne(ctx, a)
		p := store.Photo{Art: store.Art{Source: "none", At: time.Now().UnixMilli()}}
		if err == nil && id != "" {
			if q, e := s.portrait(ctx, id); e == nil {
				p = q
			} else if !errors.Is(e, errNone) {
				err = e
			}
		}
		if ctx.Err() != nil {
			return ""
		}
		if err != nil {
			if failed++; failed == 3 {
				log.Print("artist pictures: ", err)
				return "The picture collection does not answer. Grooly tries again later."
			}
		} else {
			failed = 0
			if err := s.db.SavePhoto(a.ID, p); err != nil {
				return wrong(err)
			}
		}
		f.mu.Lock()
		f.State.Done++
		if p.Source == "online" {
			f.State.Found++
		}
		f.mu.Unlock()
	}
	return ""
}

// face serves an artist's picture. Small sizes are made once and kept.
func (s *Server) face(a *ask) (any, error) {
	size := map[string]int{"96": 96, "320": 320, "800": 800}[a.q("size")]
	if size == 0 {
		size = 320
	}
	p, err := s.db.Photo(a.user.ID, a.id("id"))
	if err != nil {
		return nil, err
	}
	b, name := p.Body, fmt.Sprintf("artist-%d-%x-%d", a.id("id"), p.At, size)
	if size < 800 {
		at := filepath.Join(s.Data, "covers", name+".jpg")
		if b, err = os.ReadFile(at); err != nil {
			if b, err = s.draw.do(at, func() ([]byte, error) {
				b := shrink(p.Body, size)
				if os.MkdirAll(filepath.Dir(at), 0o700) == nil {
					os.WriteFile(at, b, 0o600)
				}
				return b, nil
			}); err != nil {
				return nil, err
			}
		}
	}
	a.w.Header().Set("Content-Type", "image/jpeg")
	a.w.Header().Set("Cache-Control", "private, max-age=600, stale-while-revalidate=604800")
	a.w.Header().Set("ETag", `"`+name+`"`)
	http.ServeContent(a.w, a.Request, "", time.Time{}, bytes.NewReader(b))
	return done, nil
}

func (s *Server) aboutArtists(user, member, owner route) {
	user("GET /api/v1/artists/{id}/picture", s.face)
	owner("GET /api/v1/tidy/artists", func(a *ask) (any, error) {
		same, err := s.db.SameArtists(a.user.ID)
		if err != nil {
			return nil, err
		}
		joins, err := s.db.ArtistJoins()
		if err != nil {
			return nil, err
		}
		found, err := s.db.PicturedArtists("online", a.limit(60, 500))
		if err != nil {
			return nil, err
		}
		bare, err := s.db.PicturedArtists("none", a.limit(60, 500))
		return m{"same": same, "joins": joins, "found": found, "bare": bare}, err
	})
	owner("POST /api/v1/faces", func(a *ask) (any, error) {
		if s.db.Setting("onlineFaces") != "1" {
			return nil, bad(409, "Switch on artist pictures first.")
		}
		s.faces.start(true)
		return s.faces.state(), nil
	})
	owner("DELETE /api/v1/faces", func(a *ask) (any, error) { s.faces.end(); return s.faces.state(), nil })
	owner("GET /api/v1/faces", func(a *ask) (any, error) {
		l, err := s.persons(a.Context(), a.q("name"))
		if err != nil {
			log.Print("artist pictures: ", err)
			return nil, bad(502, "The artist database does not answer right now. Try again in a minute.")
		}
		return l[:min(len(l), 8)], nil
	})
	owner("GET /api/v1/faces/{id}", func(a *ask) (any, error) {
		p, err := s.chosen(a, a.PathValue("id"))
		if err != nil {
			return nil, err
		}
		a.w.Header().Set("Content-Type", "image/jpeg")
		a.w.Header().Set("Cache-Control", "private, max-age=86400")
		a.w.Write(shrink(p.Body, 320))
		return done, nil
	})
	owner("PUT /api/v1/artists/{id}/picture", func(a *ask) (any, error) {
		var p store.Photo
		if from := a.q("from"); from != "" {
			var err error
			if p, err = s.chosen(a, from); err != nil {
				return nil, err
			}
		} else {
			b, err := io.ReadAll(http.MaxBytesReader(a.w, a.Body, 20<<20))
			if err != nil {
				return nil, bad(413, "This picture is too large. The limit is 20 MB.")
			}
			if p.Body = square(b, 800, .15); len(p.Body) == 0 {
				return nil, bad(400, "Grooly cannot read this picture. Use a JPEG, PNG, GIF or WebP file.")
			}
			p.Source, p.At = "owner", time.Now().UnixMilli()
		}
		if _, err := s.db.Artist(a.user.ID, a.id("id"), 1); err != nil {
			return nil, err
		}
		return m{}, s.db.ChosenPhoto(a.id("id"), p)
	})
	owner("DELETE /api/v1/artists/{id}/picture", func(a *ask) (any, error) {
		return m{}, s.db.ChosenPhoto(a.id("id"), store.Photo{Art: store.Art{Source: "off", At: time.Now().UnixMilli()}})
	})
	owner("PUT /api/v1/artists/{id}", func(a *ask) (any, error) {
		var b struct{ Name string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.RenameArtist(a.id("id"), b.Name)
	})
	type group struct {
		To   string
		From []string
	}
	owner("POST /api/v1/artistjoins", func(a *ask) (any, error) {
		var b group
		if err := a.body(&b); err != nil {
			return nil, err
		}
		to := ids([]string{b.To})
		if len(to) == 0 || len(b.From) > 200 {
			return nil, bad(400, "Choose at least two artists.")
		}
		return m{}, s.db.JoinArtists(to[0], ids(b.From))
	})
	owner("DELETE /api/v1/artistjoins/{id}", func(a *ask) (any, error) { return m{}, s.db.SplitArtist(a.id("id")) })
	owner("POST /api/v1/artistsapart", func(a *ask) (any, error) {
		var b group
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.KeepArtistsApart(ids(b.From))
	})
}

func (s *Server) chosen(a *ask, id string) (p store.Photo, err error) {
	none := bad(404, "There is no free picture of this artist.")
	if !mbid.MatchString(id) {
		return p, none
	}
	if p, err = s.portrait(a.Context(), id); errors.Is(err, errNone) {
		return p, none
	} else if err != nil {
		log.Print("artist pictures: ", err)
		return p, bad(502, "This picture could not be fetched. Try again in a minute.")
	}
	return p, nil
}
