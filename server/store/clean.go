package store

import (
	"regexp"
	"slices"
	"strconv"
	"strings"
	"unicode"
)

// Names in downloaded files often carry the website they came from, a quality label or a
// track number. CleanName takes these out. It errs on the side of leaving a name alone:
// "will.i.am", "7 Years" and "(Remix)" stay as they are.

// What was taken out of a name.
const (
	Website = 1 << iota
	TrackNo
	Quality
	Remark // "Official Video", underscores and the like
	Unsure // it may be part of the real name: ask before changing
)

var (
	// Endings that only an address has.
	sureSite = regexp.MustCompile(`(?i)(?:https?://|www\s?\.)\S+|\b[\w-]+(?:\.[\w-]+)*\.(?:com|net|org|info|biz|mobi|pk|xyz|ru|site|online)\b(?:/\S*)?|\S+@[\w-]+\.[\w.]+|\bt\.me/\S+`)
	// Endings that are also words count only when the name before them speaks of music.
	wordSite = regexp.MustCompile(`(?i)\b[\w-]*(?:song|music|mp3|pagal|jatt|maza|wap|raag|gaana|download|masti|bollywood|punjab|dj)[\w-]*\.(?:in|co|me|io|fm|ws|cc|to|pro|club|im|se|cool|vip|live)\b(?:/\S*)?`)
	// Sites that are often written without their ending.
	knownSite = regexp.MustCompile(`(?i)\b(?:pagalworld|pagalfree|pagalsongs|mr[ -]?jatt|djmaza|djpunjab|songspk|wapking|pendujatt|mp3skull|downloadming|bestwap|raagjatt|webmusic)\b`)
	quality   = regexp.MustCompile(`(?i)\b(?:\d{2,3}\s?kbps(?:\s+mp3)?|high quality|hq audio)\b`)
	remark    = regexp.MustCompile(`(?i)^(?:official(?:\s+(?:music|lyric|lyrics))?(?:\s+(?:video|audio))?|(?:full\s+)?(?:video|audio)\s+song|full\s+song|lyrics?\s+video|free\s+download|hd|hq|(?:hd|full hd)\s+video)$`)
	download  = regexp.MustCompile(`(?i)\b(?:free\s+download(?:ed)?(?:\s+from)?|downloaded\s+from|download\s+from)\b`)
	bracket   = regexp.MustCompile(`\([^()]*\)|\[[^\[\]]*\]|\{[^{}]*\}`)
	divider   = regexp.MustCompile(`\s+[-–—|~:]+\s+|\s*(?:\||::)\s*`)
	leading   = regexp.MustCompile(`^\s*(?:(\d{1,3})\s*(?:[.)_]|-\s)|(0\d)\s)\s*`)
	emptied   = regexp.MustCompile(`\(\s*\)|\[\s*\]|\{\s*\}`)
)

func siteIn(s string) bool {
	return sureSite.MatchString(s) || wordSite.MatchString(s) || knownSite.MatchString(s)
}

func dropSites(s string) string {
	for _, re := range []*regexp.Regexp{sureSite, wordSite, knownSite} {
		s = re.ReplaceAllString(s, " ")
	}
	return s
}

func letters(s string) bool {
	return strings.ContainsFunc(s, func(r rune) bool { return unicode.IsLetter(r) || unicode.IsNumber(r) })
}

// tidyUp removes what a cut leaves behind: empty brackets, doubled spaces, stray dashes.
func tidyUp(s string) string {
	s = emptied.ReplaceAllString(s, " ")
	s = strings.Join(strings.Fields(s), " ")
	s = strings.ReplaceAll(strings.ReplaceAll(s, " ,", ","), " ;", ";")
	return strings.TrimRight(strings.TrimLeft(strings.Trim(s, " -–—_|~:,;"), ")]} "), "([{ -–—_|~:,;")
}

// CleanName returns the name without junk, and what was taken out. An empty result
// means the whole value was junk. no is the track number from the tags, for titles.
func CleanName(s string, no int, title bool) (string, int) {
	out, what := s, 0
	if !strings.Contains(out, " ") && strings.Count(out, "_") > 1 {
		out, what = strings.ReplaceAll(out, "_", " "), what|Remark
	}
	// Brackets: the whole remark goes.
	out = bracket.ReplaceAllStringFunc(out, func(b string) string {
		in := strings.TrimSpace(b[1 : len(b)-1])
		switch {
		case siteIn(in):
			what |= Website
		case quality.MatchString(in) && !letters(quality.ReplaceAllString(in, "")):
			what |= Quality
		case remark.MatchString(in):
			what |= Remark
		default:
			return b
		}
		return " "
	})
	// Parts set off by a dash or a bar: a part that holds an address and little else goes.
	if parts := divider.Split(out, -1); len(parts) > 1 {
		seps := divider.FindAllString(out, -1)
		kept, dropped := "", false
		for i, p := range parts {
			switch {
			case siteIn(p) && len(strings.Fields(dropSites(download.ReplaceAllString(p, " ")))) <= 1:
				what, dropped = what|Website, true
				continue
			case quality.MatchString(p) && !letters(quality.ReplaceAllString(p, "")):
				what, dropped = what|Quality, true
				continue
			}
			if kept != "" {
				kept += seps[i-1]
			}
			kept += p
		}
		if dropped {
			out = kept
		}
	}
	// What is left in running text.
	if download.MatchString(out) && siteIn(out) {
		out, what = download.ReplaceAllString(out, " "), what|Website
	}
	if siteIn(out) {
		// An address in the middle of other words, or making up the whole name, may be meant.
		known := knownSite.MatchString(out) || wordSite.MatchString(out) || strings.Contains(strings.ToLower(out), "www.")
		rest := tidyUp(dropSites(out))
		if !known && (what&Website == 0) {
			what |= Unsure
		}
		out, what = rest, what|Website
	}
	if quality.MatchString(out) {
		out, what = quality.ReplaceAllString(out, " "), what|Quality
	}
	if title {
		if m := leading.FindStringSubmatch(out); m != nil {
			num := m[1] + m[2]
			n, _ := strconv.Atoi(num)
			// "01 - Song", or a number that is this song's track number. "7 Years" has no mark after it.
			if rest := out[len(m[0]):]; (strings.HasPrefix(num, "0") || n == no && no > 0) && letters(rest) {
				out, what = rest, what|TrackNo
			}
		}
	}
	if what == 0 {
		return s, 0
	}
	if out = tidyUp(out); !letters(out) {
		out = ""
	}
	if out == s {
		return s, 0
	}
	return out, what
}

// cleanList tidies each artist and drops those that were only junk.
func cleanList(l []string) (out []string) {
	for _, n := range l {
		if c, _ := CleanName(n, 0, false); c != "" && !slices.Contains(out, c) {
			out = append(out, c)
		}
	}
	return
}
