package api

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"slices"
	"strings"

	"grooly/links"
	"grooly/store"
)

// Spotify's player for other websites lists songs without an account. It is a web page and not an official
// service, so it can change at any time: the owner switches it on, and without it links work as before.

const spotifyMost = 100 // songs the page shows of a longer playlist

type spotifyImage struct {
	URL      string
	MaxWidth int
}

var spotifyData = regexp.MustCompile(`(?s)<script id="__NEXT_DATA__"[^>]*>(.*?)</script>`)

func (s *Server) spotifyList(ctx context.Context, l links.Link) (f reached, err error) {
	r, err := http.NewRequestWithContext(ctx, "GET", s.urls.spotify+"/embed/"+l.Kind+"/"+l.ID, nil)
	if err != nil {
		return
	}
	r.Header.Set("User-Agent", "Grooly/"+Version)
	res, err := s.http.Do(r)
	if err != nil {
		return
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return f, errors.New(res.Status)
	}
	page, err := io.ReadAll(io.LimitReader(res.Body, 4<<20))
	if err != nil {
		return
	}
	if f, err = spotifySongs(page); err != nil {
		return
	}
	switch {
	case l.Kind == "playlist" && len(f.songs) >= spotifyMost:
		f.note = fmt.Sprintf("Spotify shows only the first %d songs of a playlist. If “%s” is longer, paste the others as a list.", spotifyMost, f.name)
	case l.Kind == "artist":
		f.note = "These are the most played songs, all that Spotify shows of an artist. For a whole album, paste the album’s link."
	}
	return
}

func spotifySongs(page []byte) (f reached, err error) {
	found := spotifyData.FindSubmatch(page)
	if found == nil {
		return f, errNoSongs
	}
	var d struct {
		Props struct {
			PageProps struct {
				State struct {
					Data struct {
						Entity struct {
							Type, Name, Title, Subtitle string

							Duration       int64
							Artists        []struct{ Name string }
							VisualIdentity struct{ Image []spotifyImage }
							CoverArt       struct{ Sources []spotifyImage }
							TrackList      []struct {
								Title, Subtitle, EntityType string
								Duration                    int64
							}
						}
					}
				}
			}
		}
	}
	if err = json.Unmarshal(found[1], &d); err != nil {
		return
	}
	e := d.Props.PageProps.State.Data.Entity
	tidy := func(t string) string { return strings.Join(strings.Fields(t), " ") } // names are joined with hard spaces
	f.name = tidy(cmp.Or(e.Name, e.Title))
	if e.Type == "album" {
		f.by = tidy(e.Subtitle)
	}
	wide := 0
	for _, i := range slices.Concat(e.CoverArt.Sources, e.VisualIdentity.Image) {
		if f.picture == "" || i.MaxWidth > wide {
			f.picture, wide = i.URL, i.MaxWidth
		}
	}
	if e.Type == "track" {
		var by []string
		for _, a := range e.Artists {
			if a.Name != "" {
				by = append(by, tidy(a.Name))
			}
		}
		if f.name != "" && len(by) > 0 {
			f.songs = append(f.songs, store.Want{Title: f.name, Artist: strings.Join(by, ", "), Ms: max(e.Duration, 0)})
		}
	}
	for _, t := range e.TrackList {
		if title := tidy(t.Title); title != "" && t.EntityType == "track" { // playlists can hold podcasts too
			f.songs = append(f.songs, store.Want{Title: title, Artist: tidy(t.Subtitle), Ms: max(t.Duration, 0)})
		}
	}
	return f, f.empty()
}
