package api

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	_ "image/png"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"

	"go.senan.xyz/taglib"
	"golang.org/x/image/draw"
	_ "golang.org/x/image/webp"

	"grooly/store"
)

var mime = map[string]string{"mp3": "audio/mpeg", "flac": "audio/flac", "m4a": "audio/mp4", "ogg": "audio/ogg", "opus": "audio/ogg", "wav": "audio/wav", "wma": "audio/x-ms-wma", "aiff": "audio/aiff"}

func (s *Server) music(user, member route) {
	user("GET /api/v1/search", func(a *ask) (any, error) {
		q := strings.TrimSpace(a.q("q"))
		if r := []rune(q); len(r) > 200 {
			q = string(r[:200])
		}
		songs, instead, err := s.db.Search(a.user.ID, q, a.limit(30, 100))
		if err != nil {
			return nil, err
		}
		albums, artists := []store.Album{}, []store.Artist{}
		if q != "" {
			look := q
			if instead != "" {
				look = instead
			}
			if albums, err = s.db.FindAlbums(a.user.ID, look, 20); err != nil {
				return nil, err
			}
			if artists, err = s.db.FindArtists(a.user.ID, look, 20); err != nil {
				return nil, err
			}
		}
		out := m{"songs": songs, "albums": albums, "artists": artists, "instead": instead}
		if a.q("folders") == "1" {
			if out["folders"], err = s.db.FindFolders(a.user.ID, q, 10); err != nil {
				return nil, err
			}
		}
		return out, nil
	})
	user("GET /api/v1/songs", func(a *ask) (any, error) {
		return s.db.Songs(a.user.ID, a.q("by"), a.q("genre"), a.limit(100, 500), a.skip())
	})
	user("GET /api/v1/albums", func(a *ask) (any, error) { return s.db.Albums(a.user.ID, a.q("by"), a.limit(60, 200), a.skip()) })
	user("GET /api/v1/albums/{id}", func(a *ask) (any, error) {
		al, l, err := s.db.Album(a.user.ID, a.id("id"))
		return m{"album": al, "songs": l}, err
	})
	user("GET /api/v1/artists", func(a *ask) (any, error) { return s.db.Artists(a.user.ID, a.q("by"), a.limit(60, 200), a.skip()) })
	user("GET /api/v1/artists/{id}", func(a *ask) (any, error) { return s.db.Artist(a.user.ID, a.id("id"), a.limit(100, 5000)) })
	user("GET /api/v1/genres", func(a *ask) (any, error) { return s.db.Genres(a.user.ID) })
	user("GET /api/v1/browse", func(a *ask) (any, error) {
		d, l, err := s.db.Browse(a.user.ID, a.q("path"), a.q("deep") == "1")
		if err != nil || a.q("deep") == "1" {
			return m{"folders": d, "songs": l}, err
		}
		about, err := s.db.About(a.user.ID, a.q("path"))
		return m{"folders": d, "songs": l, "about": about}, err
	})
	user("GET /api/v1/levels", func(a *ask) (any, error) {
		heard, _, _ := s.db.HeardAll()
		known, all, err := s.db.Levels(a.user.ID)
		return m{"known": known, "all": all, "heard": heard}, err
	})
	// For apps that keep songs of their own: what is known about how loud these are.
	user("POST /api/v1/levels", func(a *ask) (any, error) {
		var b struct{ IDs []string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if len(b.IDs) > 2000 {
			return nil, bad(400, "These are too many songs at once.")
		}
		return s.db.LevelsOf(a.user.ID, b.IDs)
	})
	user("GET /api/v1/songs/{id}/audio", s.audio)
	user("GET /api/v1/songs/{id}/lyrics", s.lyrics)
	user("GET /api/v1/albums/{id}/cover", s.cover)

	like := func(f func(uid, id int64, on bool, now int64) error, on bool) func(*ask) (any, error) {
		return func(a *ask) (any, error) { return m{}, f(a.user.ID, a.id("id"), on, time.Now().UnixMilli()) }
	}
	member("PUT /api/v1/songs/{id}/like", like(s.db.LikeSong, true))
	member("DELETE /api/v1/songs/{id}/like", like(s.db.LikeSong, false))
	member("PUT /api/v1/artists/{id}/like", like(s.db.LikeArtist, true))
	member("DELETE /api/v1/artists/{id}/like", like(s.db.LikeArtist, false))
	member("PUT /api/v1/albums/{id}/like", like(s.db.LikeAlbum, true))
	member("DELETE /api/v1/albums/{id}/like", like(s.db.LikeAlbum, false))

	keeps := func(a *ask) string { return "nohistory:" + strconv.FormatInt(a.user.ID, 10) }
	member("GET /api/v1/me", func(a *ask) (any, error) { return m{"history": s.db.Setting(keeps(a)) != "1"}, nil })
	member("PUT /api/v1/me", func(a *ask) (any, error) {
		var b struct{ History bool }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.Set(keeps(a), map[bool]string{true: "0", false: "1"}[b.History])
	})
	member("POST /api/v1/plays", func(a *ask) (any, error) {
		var b struct {
			Song int64 `json:"song,string"`
			At   int64
			Ms   int64
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if now := time.Now().UnixMilli(); b.At <= 0 || b.At > now {
			b.At = now
		}
		if s.db.Setting(keeps(a)) == "1" {
			return m{}, nil
		}
		return m{}, s.db.Played(a.user.ID, b.Song, b.At, b.Ms, a.dev)
	})
	member("GET /api/v1/history", func(a *ask) (any, error) {
		var before int64
		if fmt.Sscan(a.q("before"), &before); before <= 0 {
			before = 1 << 52
		}
		return s.db.History(a.user.ID, before, a.q("q"), a.limit(100, 300))
	})
	member("DELETE /api/v1/history/{id}", func(a *ask) (any, error) {
		if a.id("id") == 0 {
			return nil, bad(400, "This play is not known.")
		}
		return m{}, s.db.Forget(a.user.ID, a.id("id"))
	})
	member("DELETE /api/v1/history", func(a *ask) (any, error) { return m{}, s.db.Forget(a.user.ID, 0) })
	member("GET /api/v1/stats", func(a *ask) (any, error) { return s.db.Stats(a.user.ID, a.q("period"), a.now()) })

	user("GET /api/v1/autos", func(a *ask) (any, error) {
		l, err := s.db.Autos(a.user.ID, a.now())
		out := make([]store.Auto, len(l))
		for i, x := range l {
			x.Songs = nil
			out[i] = x
		}
		return out, err
	})
	user("GET /api/v1/autos/{key}", func(a *ask) (any, error) { return s.db.Auto(a.user.ID, a.PathValue("key"), a.now()) })

	member("GET /api/v1/playlists", func(a *ask) (any, error) { return s.db.Playlists(a.user.ID) })
	member("GET /api/v1/playlists/{id}", func(a *ask) (any, error) {
		p, l, err := s.db.Playlist(a.user.ID, a.id("id"))
		return m{"playlist": p, "items": l}, err
	})
	type named struct {
		Name   string
		Songs  []string
		Item   int64 `json:"item,string"`
		Before int64 `json:"before,string"`
		Pinned *bool
	}
	with := func(f func(*ask, named) (any, error)) func(*ask) (any, error) {
		return func(a *ask) (any, error) {
			var b named
			if err := a.body(&b); err != nil {
				return nil, err
			}
			return f(a, b)
		}
	}
	member("POST /api/v1/playlists", with(func(a *ask, b named) (any, error) {
		var w []store.Want
		for _, id := range ids(b.Songs) {
			w = append(w, store.Want{Song: id})
		}
		id, err := s.db.NewPlaylist(a.user.ID, b.Name, w)
		return m{"id": fmt.Sprint(id)}, err
	}))
	member("PUT /api/v1/playlists/{id}", with(func(a *ask, b named) (any, error) {
		if b.Pinned != nil {
			if err := s.db.PinPlaylist(a.user.ID, a.id("id"), *b.Pinned); err != nil || b.Name == "" {
				return m{}, err
			}
		}
		return m{}, s.db.RenamePlaylist(a.user.ID, a.id("id"), b.Name)
	}))
	member("DELETE /api/v1/playlists/{id}", func(a *ask) (any, error) { return m{}, s.db.RemovePlaylist(a.user.ID, a.id("id")) })
	member("POST /api/v1/playlists/{id}/songs", with(func(a *ask, b named) (any, error) {
		return m{}, s.db.AddToPlaylist(a.user.ID, a.id("id"), ids(b.Songs))
	}))
	member("POST /api/v1/playlists/{id}/move", with(func(a *ask, b named) (any, error) {
		return m{}, s.db.MoveItem(a.user.ID, a.id("id"), b.Item, b.Before)
	}))
	member("DELETE /api/v1/playlists/{id}/items/{item}", func(a *ask) (any, error) {
		return m{}, s.db.RemoveItem(a.user.ID, a.id("id"), a.id("item"))
	})
}

// cover makes small pictures once and keeps them, so a page of albums does not read the music drive again.
func (s *Server) cover(a *ask) (any, error) {
	size := map[string]int{"96": 96, "320": 320, "800": 800}[a.q("size")]
	if size == 0 {
		size = 320
	}
	b, tag, err := s.picOf(a.user.ID, a.id("id"), size)
	if err != nil {
		return nil, err
	}
	if len(b) == 0 {
		return nil, bad(404, "This album has no cover.")
	}
	a.w.Header().Set("Content-Type", "image/jpeg")
	a.w.Header().Set("Cache-Control", "private, max-age=600, stale-while-revalidate=604800")
	a.w.Header().Set("ETag", `"`+tag+`"`)
	http.ServeContent(a.w, a.Request, "", time.Time{}, bytes.NewReader(b))
	return done, nil
}

// picOf gives an album's picture, or nothing: the owner's choice first, then the files, then what was found online.
func (s *Server) picOf(uid, id int64, size int) (b []byte, tag string, err error) {
	paths, version, folder, err := s.db.AlbumFiles(uid, id)
	if err != nil {
		return nil, "", err
	}
	if len(paths) == 0 {
		return nil, "", bad(404, "This album has no cover.")
	}
	art, err := s.db.Art(id)
	if err != nil {
		return nil, "", err
	}
	given := art.Source == "owner" || art.Source == "online"
	tag = fmt.Sprintf("%d-%x-%d", id, version, size)
	if given {
		tag = fmt.Sprintf("%d-%x-%x-%d", id, version, art.At, size)
	}
	dir := filepath.Join(s.Data, "covers")
	at := filepath.Join(dir, tag+".jpg")
	if b, err = os.ReadFile(at); err == nil {
		return b, tag, nil
	}
	b, err = s.draw.do(at, func() ([]byte, error) { return s.drawCover(id, size, paths, folder, art.Source, dir, at) })
	return b, tag, err
}

func (s *Server) drawCover(id int64, size int, paths []string, folder bool, source, dir, at string) ([]byte, error) {
	var b []byte
	sure := true // that there is none
	if source != "owner" {
		if b, sure = picture(paths, folder); len(b) > 0 {
			b = shrink(b, size)
		}
	}
	given := source == "owner" || source == "online"
	if len(b) == 0 && given {
		body, err := s.db.ArtBody(id)
		if err != nil {
			return nil, err
		}
		b = shrink(body, size)
	}
	if !sure && source != "owner" { // the drive is away, so what is shown now must not be remembered
		if len(b) == 0 {
			return nil, bad(503, "The music drive does not answer.")
		}
		return b, nil
	}
	if os.MkdirAll(dir, 0o700) == nil { // an empty file remembers that there is none
		if t, err := os.CreateTemp(dir, ".new-*"); err == nil {
			t.Write(b)
			t.Close()
			if os.Rename(t.Name(), at) != nil {
				os.Remove(t.Name())
			}
		}
	}
	return b, nil
}

// picture looks in the music files and beside them. sure is false when some of them could not be reached.
func picture(paths []string, folder bool) (b []byte, sure bool) {
	sure = true
	for _, p := range paths {
		b, err := taglib.ReadImage(p)
		if err == nil && len(b) > 0 {
			return b, true
		}
		if err != nil {
			if _, err := os.Stat(p); err != nil {
				sure = false
			}
		}
	}
	if !folder {
		return nil, sure
	}
	dir := filepath.Dir(paths[0])
	list, err := os.ReadDir(dir)
	if err != nil {
		return nil, false
	}
	best, size := "", int64(0)
	for _, e := range list {
		n := strings.ToLower(e.Name())
		if x := filepath.Ext(n); strings.HasPrefix(n, ".") || x != ".jpg" && x != ".jpeg" && x != ".png" && x != ".webp" {
			continue
		}
		i, err := e.Info()
		if err != nil || i.Size() > 30<<20 {
			continue
		}
		z := i.Size()
		if strings.HasPrefix(n, "cover") || strings.HasPrefix(n, "folder") || strings.HasPrefix(n, "front") {
			z += 1 << 40
		}
		if z > size {
			best, size = e.Name(), z
		}
	}
	if best == "" {
		return nil, sure
	}
	b, err = os.ReadFile(filepath.Join(dir, best))
	return b, sure && err == nil
}

// shrink makes a square JPEG. Damaged or enormous pictures give nothing.
func shrink(b []byte, size int) []byte { return square(b, size, .5) }

// square cuts at a height: .5 is the middle, and less keeps more of the top, where faces are.
func square(b []byte, size int, height float64) (out []byte) {
	defer func() {
		if recover() != nil {
			out = nil
		}
	}()
	c, _, err := image.DecodeConfig(bytes.NewReader(b))
	if err != nil || c.Width < 1 || c.Height < 1 || c.Width*c.Height > 60_000_000 {
		return nil
	}
	src, _, err := image.Decode(bytes.NewReader(b))
	if err != nil {
		return nil
	}
	r := src.Bounds()
	side := min(r.Dx(), r.Dy())
	x, y := r.Min.X+(r.Dx()-side)/2, r.Min.Y+int(float64(r.Dy()-side)*height)
	size = min(size, side)
	dst := image.NewRGBA(image.Rect(0, 0, size, size))
	draw.Draw(dst, dst.Bounds(), image.NewUniform(color.Black), image.Point{}, draw.Src)
	draw.CatmullRom.Scale(dst, dst.Bounds(), src, image.Rect(x, y, x+side, y+side), draw.Over, nil)
	var w bytes.Buffer
	if jpeg.Encode(&w, dst, &jpeg.Options{Quality: 86}) != nil {
		return nil
	}
	return w.Bytes()
}

var timed = regexp.MustCompile(`(?m)^\s*\[\d{1,3}:\d{2}`)

// lyrics looks beside the file, inside it, in what was saved before, and online only if the owner allows it.
func (s *Server) lyrics(a *ask) (any, error) {
	x, err := s.db.Song(a.user.ID, a.id("id"))
	if err != nil {
		return nil, err
	}
	answer := func(t, source string) (any, error) {
		return m{"text": t, "timed": timed.MatchString(t), "source": source, "online": s.db.Setting("onlineLyrics") == "1"}, nil
	}
	path, _, _, err := s.db.File(a.user.ID, x.ID)
	if err != nil {
		return nil, err
	}
	if b, err := os.ReadFile(strings.TrimSuffix(path, filepath.Ext(path)) + ".lrc"); err == nil && len(b) < 1<<20 && len(bytes.TrimSpace(b)) > 0 {
		return answer(strings.ToValidUTF8(strings.TrimPrefix(string(b), "\ufeff"), ""), "file")
	}
	plain := ""
	if tags, err := taglib.ReadTags(path); err == nil {
		for _, k := range []string{"SYNCEDLYRICS", "LYRICS", "UNSYNCEDLYRICS"} {
			if t := strings.TrimSpace(strings.Join(tags[k], "\n")); t != "" {
				if timed.MatchString(t) {
					return answer(t, "file")
				}
				if plain == "" {
					plain = t
				}
			}
		}
	}
	if t, src := s.db.Lyric(x.ID); t != "" {
		return answer(t, src)
	}
	if s.db.Setting("onlineLyrics") == "1" {
		if t, err := s.lrclib(a, x); err == nil && t != "" && (plain == "" || timed.MatchString(t)) {
			s.db.SaveLyric(x.ID, t, "LRCLIB", time.Now().UnixMilli())
			return answer(t, "LRCLIB")
		}
	}
	return answer(plain, "file")
}

func (s *Server) lrclib(a *ask, x store.Song) (string, error) {
	q := url.Values{"track_name": {x.Title}, "artist_name": {x.Artist}, "duration": {fmt.Sprint(x.Ms / 1000)}}
	var r struct{ SyncedLyrics, PlainLyrics string }
	if err := s.get(a.Context(), s.urls.lyrics+"/api/get?"+q.Encode(), &r); err != nil {
		return "", err
	}
	if r.SyncedLyrics != "" {
		return r.SyncedLyrics, nil
	}
	return r.PlainLyrics, nil
}

func decode(r *http.Response, v any) error {
	defer r.Body.Close()
	if r.StatusCode != 200 {
		return errors.New(r.Status)
	}
	return json.NewDecoder(http.MaxBytesReader(nil, r.Body, 4<<20)).Decode(v)
}
