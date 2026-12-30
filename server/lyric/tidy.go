package lyric

import (
	"html"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf16"
	"unicode/utf8"

	"golang.org/x/text/encoding/charmap"
)

// Decode reads a lyrics file, also one saved by an old Windows program.
func Decode(b []byte) string {
	if len(b) > 2 && (b[0] == 0xFF && b[1] == 0xFE || b[0] == 0xFE && b[1] == 0xFF) {
		u := make([]uint16, 0, len(b)/2)
		for i := 2; i+1 < len(b); i += 2 {
			if b[0] == 0xFF {
				u = append(u, uint16(b[i])|uint16(b[i+1])<<8)
			} else {
				u = append(u, uint16(b[i])<<8|uint16(b[i+1]))
			}
		}
		return string(utf16.Decode(u))
	}
	if !utf8.Valid(b) {
		b, _ = charmap.Windows1252.NewDecoder().Bytes(b)
	}
	return strings.TrimPrefix(string(b), "\ufeff")
}

var (
	stamp = regexp.MustCompile(`\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]`)
	about = regexp.MustCompile(`(?i)^\s*\[(?:ar|ti|al|by|re|ve|la|au|lr|tool|length|id|encoding|total|kana|#)\s*:[^\]]*\]\s*$`)
	// An address of a website or of a person. Endings that are also words count only after "www." or before "/".
	address = regexp.MustCompile(`(?i)(?:https?://|www\s?\.)\S+|\b[\w-]+(?:\.[\w-]+)*\.(?:com|net|org|info|biz|mobi|pk|tk|xyz|ru)\b(?:/\S*)?|\b[\w-]+\.(?:in|me|to|co|cc|us|io|fm|ws|site|online)/\S*|\S+@[\w-]+\.[\w.]+|\bt\.me\b\S*`)
	advert  = regexp.MustCompile(`(?i)\b(?:download(?:ed)?|exclusive|visit|ripped|encoded|uploaded|brought to you|hottest|join us|follow us|subscribe|for more|telegram|whatsapp|free mp3|mp3 songs?|320 ?kbps)\b`)
	credit  = regexp.MustCompile(`(?i)^\W*(?:lyrics? (?:provided|licensed|powered|found|submitted|synced|by|from)\b.*|this lyrics is not for commercial use\W*|\(\d{10,}\)|you might also like|see .{1,60} live|get tickets as low as.*)$`)
	genius  = regexp.MustCompile(`(?is)^\s*\d+\s*contributors?.{0,300}?lyrics(?:\[|\n|$)`)
	embed   = regexp.MustCompile(`(?i)\d*embed\s*$`)
	breaks  = regexp.MustCompile(`(?i)<br\s*/?>\n?|</?p>`)
	timesIn = regexp.MustCompile(`<\d{1,3}:\d{2}(?:[.:]\d{1,3})?>`)
)

// Tidy takes adverts, credits and other leftovers out of lyrics. Nothing is left of a text
// that is only a website's name, which is what many music files carry in place of words.
func Tidy(t string) string {
	t = strings.ReplaceAll(strings.ReplaceAll(t, "\r\n", "\n"), "\r", "\n")
	t = strings.ToValidUTF8(strings.ReplaceAll(t, "\x00", ""), "")
	if strings.Contains(t, "&") {
		t = html.UnescapeString(t)
	}
	t = breaks.ReplaceAllString(t, "\n")
	if m := genius.FindString(t); m != "" {
		t = strings.TrimPrefix(t, strings.TrimSuffix(m, "["))
		t = embed.ReplaceAllString(t, "")
	}
	var l []string
	for _, x := range strings.Split(t, "\n") {
		if about.MatchString(x) || credit.MatchString(said(x)) {
			continue
		}
		l = append(l, strings.TrimSpace(x))
	}
	// Adverts stand at the edges. Inside a song only a bare address goes, since a singer may name a site.
	for len(l) > 0 && (said(l[0]) == "" && !stamp.MatchString(l[0]) || isAdvert(l[0])) {
		l = l[1:]
	}
	for len(l) > 0 && (said(l[len(l)-1]) == "" && !stamp.MatchString(l[len(l)-1]) || isAdvert(l[len(l)-1])) {
		l = l[:len(l)-1]
	}
	l = slices.DeleteFunc(l, func(x string) bool {
		s := said(x)
		return s != "" && address.MatchString(s) && !strings.ContainsFunc(address.ReplaceAllString(s, ""), unicode.IsLetter)
	})
	if !enough(l) {
		return ""
	}
	if !timed(l) { // stamps that are all the same say nothing
		for i, x := range l {
			l[i] = said(x)
		}
	}
	return strings.Join(l, "\n")
}

func said(l string) string {
	return strings.TrimSpace(timesIn.ReplaceAllString(stamp.ReplaceAllString(l, ""), ""))
}

func isAdvert(l string) bool {
	s := said(l)
	if s == "" {
		return false
	}
	return address.MatchString(s) && (len(strings.Fields(s)) <= 8 || advert.MatchString(s))
}

// enough tells words of a song from a stray name: three different lines, two with times,
// or a few words' worth of letters.
func enough(l []string) bool {
	seen, letters := map[string]bool{}, 0
	for _, x := range l {
		s := said(x)
		n := 0
		for _, r := range s {
			if unicode.IsLetter(r) {
				n++
				if r > 0x2E80 { // one of these says as much as a short word
					n += 2
				}
			}
		}
		if n > 0 {
			seen[s] = true
		}
		letters += n
	}
	return len(seen) >= 3 || letters >= 30 || len(seen) == 2 && timed(l)
}

// Timed reports whether lines carry times that tell them apart.
func Timed(t string) bool { return timed(strings.Split(t, "\n")) }

func timed(l []string) bool {
	seen, with, words := map[int]bool{}, 0, 0
	for _, x := range l {
		m := stamp.FindAllStringSubmatch(x, -1)
		if said(x) == "" {
			continue
		}
		words++
		if len(m) > 0 {
			with++
		}
		for _, m := range m {
			seen[at(m)] = true
		}
	}
	return len(seen) > 1 && with*2 >= words && (len(seen) > 2 || with < 4)
}

func at(m []string) int {
	a, _ := strconv.Atoi(m[1])
	b, _ := strconv.Atoi(m[2])
	c, _ := strconv.Atoi((m[3] + "000")[:3])
	return a*60000 + b*1000 + c
}

// times are the moments at which something is sung, in order.
func times(t string) (out []int) {
	for _, x := range strings.Split(t, "\n") {
		if said(x) != "" {
			for _, m := range stamp.FindAllStringSubmatch(x, -1) {
				out = append(out, at(m))
			}
		}
	}
	slices.Sort(out)
	return
}

// Fits reports whether the times belong to a recording this long. Words of a longer version
// run past its end.
func Fits(t string, ms int) bool {
	l := times(t)
	return ms <= 0 || len(l) == 0 || l[len(l)-1] <= ms+3000
}
