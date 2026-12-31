package store

import (
	"regexp"
	"slices"
	"strings"
	"unicode"
)

var langs, langCodes = map[string]string{}, map[string]string{}

func init() {
	for _, l := range strings.Fields("English:en,eng Hindi:hi,hin Punjabi:pa,pan,panjabi Marathi:mr,mar Tamil:ta,tam Telugu:te,tel Bengali:bn,ben,bangla Gujarati:gu,guj Kannada:kn,kan Malayalam:ml,mal Urdu:ur,urd Haryanvi:bgc Bhojpuri:bho Spanish:es,spa French:fr,fra,fre German:de,deu,ger Italian:it,ita Portuguese:pt,por Russian:ru,rus Japanese:ja,jpn Korean:ko,kor Chinese:zh,zho,chi Arabic:ar,ara Turkish:tr,tur Persian:fa,fas,per") {
		name, codes, _ := strings.Cut(l, ":")
		langs[strings.ToLower(name)] = name
		for _, c := range strings.Split(codes, ",") {
			langs[c] = name
			if len(c) == 3 && langCodes[name] == "" { // the code that tags use
				langCodes[name] = c
			}
		}
	}
}

// SameLang says if a tag names this language, by its code or in full.
func SameLang(tag, name string) bool { return langs[strings.ToLower(strings.TrimSpace(tag))] == name }

var genreNames = map[string]string{"soulandrb": "R&B", "rb": "R&B", "rnb": "R&B", "rbsoul": "R&B", "rhythmandblues": "R&B", "hiphop": "Hip-hop", "hiphoprap": "Hip-hop", "rap": "Hip-hop", "raphiphop": "Hip-hop",
	"electronica": "Electronic", "electronic": "Electronic", "dance": "Dance", "danceedm": "Dance", "edm": "Dance", "altrock": "Alternative", "alternative": "Alternative", "alternativerock": "Alternative", "alternrock": "Alternative",
	"indianpop": "Indian pop", "indipop": "Indian pop", "bollywood": "Bollywood", "filmi": "Bollywood", "soundtrack": "Soundtrack", "soundtracks": "Soundtrack", "ost": "Soundtrack"}

var noGenre = map[string]bool{"": true, "other": true, "others": true, "unknown": true, "misc": true, "genre": true, "music": true, "none": true, "general": true}

// Genre writes a genre the way Grooly does, or gives "" when it is none.
func Genre(g string) string {
	g, _, _ = kind(map[string][]string{"GENRE": {g}})
	return g
}

// kind works out genre and language. Many files keep the language in the genre tag.
func kind(tags map[string][]string) (genre, lang, src string) {
	if l := langs[strings.ToLower(first(tags, "LANGUAGE"))]; l != "" {
		lang, src = l, "tag"
	}
	for _, v := range tags["GENRE"] {
		for _, g := range strings.FieldsFunc(v, func(r rune) bool { return r == ';' || r == '/' || r == ',' || r == '|' || r == 0 }) {
			g = strings.TrimSpace(strings.ToValidUTF8(g, ""))
			k := norm(g)
			if l := langs[strings.ToLower(g)]; l != "" && len(g) > 3 {
				if lang == "" {
					lang, src = l, "genre"
				}
				continue
			}
			if noGenre[k] || genre != "" || strings.Contains(g, ".") || len([]rune(g)) > 30 || strings.Trim(g, "()0123456789 ") == "" {
				continue // website names and bare numbers are not genres
			}
			if genre = genreNames[k]; genre == "" {
				genre = strings.ToUpper(string([]rune(g)[:1])) + string([]rune(g)[1:])
			}
		}
	}
	return
}

// script names the language of letters that only one common language uses.
func script(s string) string {
	for _, r := range s {
		for _, x := range []struct {
			t *unicode.RangeTable
			l string
		}{{unicode.Gurmukhi, "Punjabi"}, {unicode.Devanagari, "Hindi"}, {unicode.Tamil, "Tamil"}, {unicode.Telugu, "Telugu"}, {unicode.Bengali, "Bengali"}, {unicode.Gujarati, "Gujarati"},
			{unicode.Kannada, "Kannada"}, {unicode.Malayalam, "Malayalam"}, {unicode.Hangul, "Korean"}, {unicode.Hiragana, "Japanese"}, {unicode.Katakana, "Japanese"}} {
			if unicode.Is(x.t, r) {
				return x.l
			}
		}
	}
	return ""
}

var (
	joins = regexp.MustCompile(`(?i)\s*(?:;|\x00|,|\s\(?(?:feat|ft|featuring)\b\.?)\s*`)
	// Names that contain a comma themselves.
	whole = map[string]bool{"tylerthecreator": true, "earthwindfire": true, "crosbystillsnash": true, "crosbystillsnashyoung": true, "emersonlakepalmer": true, "bloodsweattears": true, "peterpaulandmary": true}
)

// MainArtist is the first one named, as in "A" of "A, B feat. C".
func MainArtist(shown string) string { return split(shown)[0] }

// split separates "A, B feat. C" into its artists. The first one leads.
func split(shown string, lists ...[]string) []string {
	var l []string
	for _, v := range append([]string{shown}, slices.Concat(lists...)...) {
		if whole[norm(v)] {
			l = append(l, strings.TrimSpace(v))
			continue
		}
		for _, n := range joins.Split(strings.ToValidUTF8(v, ""), -1) {
			if n = strings.Trim(n, " ()[]"); n != "" {
				l = append(l, n)
			}
		}
	}
	var out []string
	seen := map[string]bool{}
	for _, n := range l {
		if k := norm(n); !seen[k] {
			seen[k] = true
			out = append(out, n)
		}
	}
	if len(out) == 0 {
		return []string{shown}
	}
	return out
}
