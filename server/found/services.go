package found

import (
	"encoding/json"
	"regexp"
	"slices"
	"strings"

	"grooly/store"
)

// MusicBrainz reads the answer to a search for recordings. Each recording gives its most likely albums.
func MusicBrainz(b []byte, album string) ([]store.Found, error) {
	type release struct {
		Title, Date, Status string
		Group               struct {
			ID   string
			Kind string   `json:"primary-type"`
			More []string `json:"secondary-types"`
		} `json:"release-group"`
		Credit []struct{ Name string } `json:"artist-credit"`
	}
	var v struct {
		Recordings []struct {
			Title    string
			Length   int
			First    string                  `json:"first-release-date"`
			Credit   []struct{ Name string } `json:"artist-credit"`
			Releases []release
		}
	}
	if err := json.Unmarshal(b, &v); err != nil {
		return nil, err
	}
	want := store.Norm(store.PlainName(album))
	var out []store.Found
	for _, r := range v.Recordings {
		c := store.Found{Title: r.Title, Ms: r.Length, Year: Year(r.First), Sources: []string{"MusicBrainz"}}
		for _, a := range r.Credit {
			c.Artists = append(c.Artists, a.Name)
		}
		kind := func(x release) string {
			switch {
			case slices.Contains(x.Group.More, "Soundtrack"):
				return "soundtrack"
			case slices.ContainsFunc(x.Group.More, func(t string) bool {
				return t == "Compilation" || t == "Live" || t == "DJ-mix" || t == "Remix" || t == "Mixtape/Street"
			}):
				return "compilation"
			case x.Group.Kind == "Album":
				return "album"
			}
			return strings.ToLower(x.Group.Kind)
		}
		rank := func(x release) int {
			n := map[string]int{"soundtrack": 0, "album": 1, "single": 2, "ep": 2, "": 3, "compilation": 5}[kind(x)]
			if want != "" && store.Norm(store.PlainName(x.Title)) == want {
				n -= 10
			}
			if x.Status != "" && x.Status != "Official" {
				n += 4
			}
			return n
		}
		slices.SortStableFunc(r.Releases, func(a, b release) int {
			if n := rank(a) - rank(b); n != 0 {
				return n
			}
			return strings.Compare(orLast(a.Date), orLast(b.Date))
		})
		seen := map[string]bool{}
		for _, x := range r.Releases {
			if k := store.Norm(store.PlainName(x.Title)); k == "" || seen[k] || len(seen) == 3 {
				continue
			} else {
				seen[k] = true
			}
			one := c
			one.Album, one.Kind = x.Title, kind(x)
			if group.MatchString(x.Group.ID) {
				one.Group = x.Group.ID
			}
			if y := Year(x.Date); y != 0 {
				one.Year = y
			}
			for _, a := range x.Credit {
				if a.Name != "Various Artists" {
					one.AlbumArtist = a.Name
					break
				}
			}
			out = append(out, one)
		}
		if len(r.Releases) == 0 {
			out = append(out, c)
		}
	}
	return out, nil
}

// IsID says whether this is a key of MusicBrainz.
func IsID(s string) bool { return group.MatchString(s) }

var group = regexp.MustCompile(`^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$`)

func orLast(d string) string {
	if d == "" {
		return "9999"
	}
	return d
}

// LRCLIB reads a search of the lyrics database, which also knows names, albums and lengths.
func LRCLIB(b []byte) ([]store.Found, error) {
	var v []struct {
		TrackName, ArtistName, AlbumName string
		Duration                         float64
	}
	if err := json.Unmarshal(b, &v); err != nil {
		return nil, err
	}
	var out []store.Found
	for _, x := range v[:min(len(v), 12)] {
		artists := strings.FieldsFunc(x.ArtistName, func(r rune) bool { return r == ',' || r == ';' || r == '&' })
		for i := range artists {
			artists[i] = strings.TrimSpace(artists[i])
		}
		album := x.AlbumName
		if album == "-" || strings.EqualFold(album, "unknown") || strings.EqualFold(album, "null") {
			album = ""
		}
		out = append(out, store.Found{Title: x.TrackName, Artists: artists, Album: album, Ms: int(x.Duration * 1000), Sources: []string{"LRCLIB"}})
	}
	return out, nil
}

// Apple reads a search of its music shop.
func Apple(b []byte) ([]store.Found, error) {
	var v struct {
		Results []struct {
			TrackName, ArtistName, CollectionName, CollectionArtistName, ReleaseDate, PrimaryGenreName string
			TrackTimeMillis                                                                            int
		}
	}
	if err := json.Unmarshal(b, &v); err != nil {
		return nil, err
	}
	var out []store.Found
	for _, x := range v.Results {
		artists := strings.FieldsFunc(x.ArtistName, func(r rune) bool { return r == ',' || r == '&' })
		for i := range artists {
			artists[i] = strings.TrimSpace(artists[i])
		}
		c := store.Found{Title: x.TrackName, Artists: artists, Album: x.CollectionName, Year: Year(x.ReleaseDate), Genre: x.PrimaryGenreName, Ms: x.TrackTimeMillis, Sources: []string{"Apple"}}
		if x.CollectionArtistName != "Various Artists" {
			c.AlbumArtist = x.CollectionArtistName
		}
		out = append(out, c)
	}
	return out, nil
}
