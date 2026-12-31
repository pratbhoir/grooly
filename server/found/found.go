// Package found reads what outside services say about a song and judges how well it fits.
// A wrong detail is worse than a missing one, so "sure" is hard to earn.
package found

import (
	"cmp"
	"regexp"
	"slices"
	"strconv"
	"strings"

	"grooly/lyric"
	"grooly/store"
)

// Song is what is known about the file.
type Song struct {
	Title, Artist, Album string
	Ms                   int
}

// Unknown reports an artist that says nothing.
func Unknown(artist string) bool {
	a := store.Norm(artist)
	return a == "" || a == "unknownartist" || a == "variousartists" || a == "unknown"
}

var (
	from    = regexp.MustCompile(`(?i)\s*[(\[]\s*from\s+["“']?([^"”')\]]+)["”']?\s*[)\]]`)
	other   = regexp.MustCompile(`(?i)\b(remix|live|karaoke|instrumental|cover|unplugged|reprise|lofi|lo-fi|slowed|reverb|mashup|acoustic)\b`)
	film    = regexp.MustCompile(`(?i)\s*[(\[][^)\]]*\b(?:soundtrack|motion picture|ost)\b[^)\]]*[)\]]`)
	singles = regexp.MustCompile(`(?i)\s*-\s*(?:single|ep)\s*$`)
	// Albums named like this gather songs from elsewhere, whether or not the service says so.
	gathered = regexp.MustCompile(`(?i)\b(?:greatest|best of|very best|hits|top \d+|now that'?s what|collection|anthology|essentials?|playlist|bangers|mashups?|favou?rites?|love songs|vol(?:ume|\.)?\s*\d+|\d{2,4}'?s\b)|^now\b|^this is\b|^\d{4}-\d{2}-\d{2}|\btour\b|\blive (?:at|in|from)\b`)
	nothing  = regexp.MustCompile(`(?i)^\s*(?:track|audio|song|untitled|unknown|recording|new recording|voice|file|aud)?[\s_\-#.()]*\d*[\s()]*$`)
)

// Nameless reports a file name that says nothing about the song, such as "track07".
func Nameless(title string) bool { return nothing.MatchString(title) }

// Neat takes the service's own remarks off a candidate's names.
func Neat(c store.Found) store.Found {
	if m := from.FindStringSubmatch(c.Title); m != nil {
		c.Title = from.ReplaceAllString(c.Title, "")
		if c.Album == "" || c.Kind == "compilation" {
			c.Album, c.Kind = strings.TrimSpace(m[1]), "soundtrack"
		}
	}
	if film.MatchString(c.Album) {
		c.Album, c.Kind = film.ReplaceAllString(c.Album, ""), cmp.Or(c.Kind, "soundtrack")
	}
	c.Album = strings.TrimSpace(singles.ReplaceAllString(c.Album, ""))
	if c.Kind != "soundtrack" && gathered.MatchString(c.Album) {
		c.Kind = "compilation"
	}
	c.Title = strings.TrimSpace(c.Title)
	return c
}

func title(t, artist string) string {
	return store.Norm(lyric.Title(from.ReplaceAllString(t, ""), artist))
}

// Named says whether two artist lines share somebody.
func Named(song string, artists []string) bool {
	s := store.Norm(song)
	return slices.ContainsFunc(artists, func(a string) bool {
		n := store.Norm(a)
		return n != "" && (n == s || len(n) > 4 && strings.Contains(s, n) || len(s) > 4 && strings.Contains(n, s))
	})
}

// Same says whether two names stand for the same song.
func Same(t, artist, other string, artists []string) bool {
	return title(t, artist) == title(other, strings.Join(artists, ", ")) && Named(artist, artists)
}

func off(a, b int) int {
	if a == 0 || b == 0 {
		return -1
	}
	return max(a-b, b-a)
}

// fits gives a candidate points: the higher, the better it fits the file. Under zero it is another song.
func fits(s Song, c store.Found) int {
	points := 0
	switch a, b := title(s.Title, s.Artist), title(c.Title, strings.Join(c.Artists, ", ")); {
	case a != "" && a == b:
		points += 50
	case store.Alike(a, b):
		points += 35
	case len(a) > 5 && strings.Contains(b, a) || len(b) > 5 && strings.Contains(a, b):
		points += 20
	default:
		return -1
	}
	if !Unknown(s.Artist) {
		if Named(s.Artist, c.Artists) {
			points += 30
		} else {
			points -= 20
		}
	}
	switch d := off(s.Ms, c.Ms); {
	case d < 0:
	case d <= 3000:
		points += 25
	case d <= 10000:
		points += 8
	default:
		points -= 30
	}
	if a, b := store.Norm(store.PlainName(s.Album)), store.Norm(store.PlainName(c.Album)); a != "" && a == b {
		points += 20
	}
	if other.MatchString(c.Title) && !other.MatchString(s.Title) {
		points -= 30
	}
	switch c.Kind {
	case "soundtrack", "album":
		points += 6
	case "compilation":
		points -= 10
	}
	if c.Album == "" {
		points -= 12
	}
	return points + 4*(len(c.Sources)-1) + 2*min(c.Seen, 3) // the usual album is listed again and again
}

// same says whether two answers speak of one song on one album.
func same(a, b store.Found) bool {
	d := off(a.Ms, b.Ms)
	return title(a.Title, "") == title(b.Title, "") && Named(strings.Join(a.Artists, ", "), b.Artists) && (d < 0 || d <= 4000) &&
		store.Norm(store.PlainName(a.Album)) == store.Norm(store.PlainName(b.Album))
}

// merge joins answers that say the same, and notes which services gave them.
func merge(all []store.Found) (out []store.Found) {
	for _, c := range all {
		c = Neat(c)
		i := slices.IndexFunc(out, func(x store.Found) bool { return same(x, c) })
		if i < 0 {
			out = append(out, c)
			continue
		}
		x := &out[i]
		for _, from := range c.Sources {
			if !slices.Contains(x.Sources, from) {
				x.Sources = append(x.Sources, from)
			}
		}
		// An album keeps the year it first came out, and is not a compilation because one edition of it is.
		if c.Year != 0 && (x.Year == 0 || c.Year < x.Year) {
			x.Year = c.Year
		}
		x.Ms, x.Genre, x.AlbumArtist = cmp.Or(x.Ms, c.Ms), cmp.Or(x.Genre, c.Genre), cmp.Or(x.AlbumArtist, c.AlbumArtist)
		x.Group = cmp.Or(x.Group, c.Group)
		if x.Kind == "" || x.Kind == "compilation" && (c.Kind == "album" || c.Kind == "soundtrack") {
			x.Kind = cmp.Or(c.Kind, x.Kind)
		}
		x.Seen++
	}
	return
}

// Rank puts what several services found into one list, best first, and drops other songs.
func Rank(s Song, all []store.Found, most int) []store.Found {
	out := merge(all)
	for i := range out {
		out[i].Points = fits(s, out[i])
		if d := off(s.Ms, out[i].Ms); d >= 0 {
			out[i].Off = out[i].Ms - s.Ms
		}
	}
	out = slices.DeleteFunc(out, func(c store.Found) bool { return c.Points < 0 })
	slices.SortStableFunc(out, func(a, b store.Found) int {
		return cmp.Or(cmp.Compare(b.Points, a.Points), cmp.Compare(cmp.Or(a.Year, 9999), cmp.Or(b.Year, 9999)))
	})
	return out[:min(len(out), most)]
}

// Searched orders the answers to words a person typed. The file's own names may be nonsense,
// so nothing is dropped: what is as long as the file comes first.
func Searched(typed string, ms int, all []store.Found, most int) []store.Found {
	typed = store.Norm(typed)
	out := merge(all)
	for i := range out {
		c := &out[i]
		c.Points = 4*(len(c.Sources)-1) + 2*min(c.Seen, 3)
		// What was typed names this song, or this singer.
		if t := title(c.Title, ""); t != "" && strings.Contains(typed, t) {
			c.Points += 12
		}
		if slices.ContainsFunc(c.Artists, func(a string) bool { n := store.Norm(a); return n != "" && strings.Contains(typed, n) }) {
			c.Points += 12
		}
		switch c.Kind {
		case "soundtrack", "album":
			c.Points += 8
		}
		if c.Album == "" {
			c.Points -= 8
		}
		switch d := off(ms, c.Ms); {
		case d < 0:
		case d <= 3000:
			c.Points, c.Off = c.Points+25, c.Ms-ms
		case d <= 10000:
			c.Points, c.Off = c.Points+12, c.Ms-ms
		default:
			c.Off = c.Ms - ms
		}
		if c.Kind == "compilation" {
			c.Points -= 10
		}
	}
	// Services list their likeliest first, which a stable sort keeps among equals.
	slices.SortStableFunc(out, func(a, b store.Found) int { return cmp.Compare(b.Points, a.Points) })
	return out[:min(len(out), most)]
}

// Sure says whether the best of a ranked list can be taken without a person looking.
func Sure(s Song, l []store.Found) bool {
	if len(l) == 0 || Unknown(s.Artist) {
		return false
	}
	c := l[0]
	if title(s.Title, s.Artist) != title(c.Title, strings.Join(c.Artists, ", ")) || !Named(s.Artist, c.Artists) {
		return false
	}
	if d := off(s.Ms, c.Ms); d < 0 || d > 3000 || c.Kind == "compilation" || c.Album == "" {
		return false
	}
	album := store.Norm(store.PlainName(c.Album))
	if album == store.Norm(store.PlainName(s.Album)) {
		return true
	}
	// Two services must agree, and no equally good answer may name another album.
	if len(c.Sources) < 2 {
		return false
	}
	return !slices.ContainsFunc(l[1:], func(x store.Found) bool {
		return x.Points >= c.Points-4 && x.Kind != "compilation" && store.Norm(store.PlainName(x.Album)) != album
	})
}

// Year reads the year at the start of a date.
func Year(date string) int {
	if len(date) < 4 {
		return 0
	}
	n, err := strconv.Atoi(date[:4])
	if err != nil || n < 1900 || n > 2200 {
		return 0
	}
	return n
}
