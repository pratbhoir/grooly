package api

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"log"
	"net/url"
	"slices"
	"strings"
	"time"

	"grooly/found"
	"grooly/lyric"
	"grooly/store"
)

// Lyrics and the genre go into the files that Grooly downloads, so that other players show them too.
// Only the song's name and artist are sent, and a song without them is still a song.

func (c *fetcher) extras() bool { return c.s.db.Setting("downloadExtras") != "0" }

// lyrics finds the words of a recording. What is not found stays empty.
func (c *fetcher) lyrics(ctx context.Context, w store.Want) string {
	if !c.extras() || lyric.Wordless(w.Title) {
		return ""
	}
	ctx, stop := context.WithTimeout(ctx, 20*time.Second)
	defer stop()
	x, err := c.s.lookup(ctx, store.Song{Title: w.Title, Artist: w.Artist, Album: w.Album, Ms: w.Ms}, "")
	if err != nil && !errors.Is(err, context.Canceled) {
		log.Print("downloads: lyrics: ", err)
	}
	return x.Text
}

// genreSoon looks for the genre while the song is on its way, since MusicBrainz is often busy and takes its time.
func (c *fetcher) genreSoon(ctx context.Context, w store.Want, disc string) <-chan string {
	out := make(chan string, 1)
	if !c.extras() {
		out <- ""
		return out
	}
	go func() {
		ctx, stop := context.WithTimeout(ctx, 45*time.Second)
		defer stop()
		g, err := c.genre(ctx, w, disc)
		if err != nil && !errors.Is(err, context.Canceled) {
			log.Print("downloads: genre: ", err)
		}
		out <- g
	}()
	return out
}

// genre asks Apple if the owner allows it, and otherwise MusicBrainz: first about the album, then about the artist.
func (c *fetcher) genre(ctx context.Context, w store.Want, disc string) (string, error) {
	recall := func(k string) (string, bool) { c.mu.Lock(); defer c.mu.Unlock(); g, ok := c.genres[k]; return g, ok }
	keep := func(k, g string) string { c.mu.Lock(); defer c.mu.Unlock(); c.genres[k] = g; return g }
	by, _, _ := strings.Cut(w.Artist, ", ")
	by = lyric.Artist(by)
	disc = "disc " + cmp.Or(disc, store.Norm(w.Title)) + " " + store.Norm(by)
	if g, ok := recall(disc); ok {
		return g, nil
	}
	title := lyric.Title(w.Title, w.Artist)
	if words(title) == "" || words(by) == "" {
		return "", nil
	}
	if c.s.db.Setting("askApple") == "1" && c.s.shop.wait(ctx) == nil {
		b, code, err := c.s.fetch(ctx, c.s.http, c.s.urls.apple+"/search?"+url.Values{"term": {title + " " + by}, "entity": {"song"}, "limit": {"10"}}.Encode(), 4<<20)
		if err == nil && code == 200 {
			l, _ := found.Apple(b)
			for _, x := range l {
				if g := store.Genre(x.Genre); g != "" && found.Same(w.Title, w.Artist, x.Title, x.Artists) {
					return keep(disc, g), nil
				}
			}
		}
	}

	type artist struct {
		ID, Name string
		Genres   []tagged
	}
	type credit []struct {
		Name   string
		Artist artist
	}
	ask := func(path string, v url.Values, to any) error {
		v.Set("fmt", "json")
		b, err := c.s.ask(ctx, c.s.urls.albums+"/ws/2/"+path+"?"+v.Encode())
		if err != nil {
			return err
		}
		return json.Unmarshal(b, to)
	}
	var said struct {
		Recordings []struct {
			Title    string
			Credit   credit `json:"artist-credit"`
			Releases []struct {
				Title string
				Group struct{ ID string } `json:"release-group"`
			}
		}
	}
	q := "recording:(" + words(title) + ") AND artist:(" + words(by) + ")"
	if err := ask("recording", url.Values{"query": {q}, "limit": {"25"}}, &said); err != nil {
		return "", err
	}
	album, group, singer := store.Norm(store.PlainName(w.Album)), "", ""
	for _, r := range said.Recordings {
		var names []string
		for _, a := range r.Credit {
			names = append(names, a.Name)
		}
		if !found.Same(w.Title, w.Artist, r.Title, names) {
			continue
		}
		for _, a := range r.Credit {
			if singer == "" && found.Named(by, []string{a.Name, a.Artist.Name}) {
				singer = a.Artist.ID
			}
		}
		for _, x := range r.Releases {
			if group == "" && album != "" && store.Norm(store.PlainName(x.Title)) == album {
				group = x.Group.ID
			}
		}
	}
	for _, x := range [][2]string{{"release-group", group}, {"artist", singer}} {
		if !found.IsID(x[1]) {
			continue
		}
		g, known := recall(x[1])
		if !known {
			var v struct{ Genres []tagged }
			if err := ask(x[0]+"/"+x[1], url.Values{"inc": {"genres"}}, &v); err != nil {
				return "", err
			}
			g = keep(x[1], most(v.Genres))
		}
		if g != "" {
			return keep(disc, g), nil
		}
	}
	return "", nil
}

// tagged is a genre and how many people say so.
type tagged struct {
	Name  string
	Count int
}

func most(l []tagged) string {
	slices.SortStableFunc(l, func(a, b tagged) int { return b.Count - a.Count })
	for _, x := range l {
		if g := store.Genre(x.Name); g != "" && x.Count > 0 {
			return g
		}
	}
	return ""
}
