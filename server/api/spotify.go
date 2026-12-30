package api

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"strings"

	"grooly/links"
	"grooly/store"
)

// Spotify's player for other websites lists songs without an account. It is a web page and not an official
// service, so it can change at any time: the owner switches it on, and without it links work as before.

const spotifyMost = 100 // songs the page shows of a longer playlist

var spotifyData = regexp.MustCompile(`(?s)<script id="__NEXT_DATA__"[^>]*>(.*?)</script>`)

func (s *Server) spotifyList(ctx context.Context, l links.Link) (name string, want []store.Want, err error) {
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
		return "", nil, errors.New(res.Status)
	}
	page, err := io.ReadAll(io.LimitReader(res.Body, 4<<20))
	if err != nil {
		return
	}
	return spotifySongs(page)
}

func spotifySongs(page []byte) (name string, want []store.Want, err error) {
	found := spotifyData.FindSubmatch(page)
	if found == nil {
		return "", nil, errors.New("no songs in Spotify's page")
	}
	var d struct {
		Props struct {
			PageProps struct {
				State struct {
					Data struct {
						Entity struct {
							Type, Name, Title string
							Duration          int64
							Artists           []struct{ Name string }
							TrackList         []struct {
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
	name = tidy(cmp.Or(e.Name, e.Title))
	if e.Type == "track" {
		var by []string
		for _, a := range e.Artists {
			if a.Name != "" {
				by = append(by, tidy(a.Name))
			}
		}
		if name != "" && len(by) > 0 {
			want = append(want, store.Want{Title: name, Artist: strings.Join(by, ", "), Ms: max(e.Duration, 0)})
		}
	}
	for _, t := range e.TrackList {
		if title := tidy(t.Title); title != "" && t.EntityType == "track" { // playlists can hold podcasts too
			want = append(want, store.Want{Title: title, Artist: tidy(t.Subtitle), Ms: max(t.Duration, 0)})
		}
	}
	if name == "" || len(want) == 0 {
		return "", nil, errors.New("no songs in Spotify's page")
	}
	return
}
