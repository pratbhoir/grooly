// Package lyric looks after the words of songs: it tells lyrics from adverts, reads their
// times, picks the right ones among many found online, and writes them in English letters.
package lyric

import (
	"regexp"
	"strings"
	"unicode"

	"golang.org/x/text/unicode/norm"
)

// Letters writes the words of other alphabets in English letters, spelled the way song words
// usually are: "main ghar jaanda", not "maĩ ghara jāndā". It is not a translation.
// Everything else in the text, times included, stays as it is.
// It reports false when there is nothing to write, or when most of the words are in a script,
// such as Chinese, that takes a dictionary to read.
func Letters(text string) (string, bool) {
	if Guessed(text) && !strings.ContainsAny(text, "ٹڈڑںےھہ") { // Arabic and Persian, not Urdu
		return "", false
	}
	text = norm.NFC.String(text)
	can, cannot := 0, 0
	for _, r := range marks.ReplaceAllString(text, "") {
		if scriptOf(r) != nil {
			can++
		} else if Foreign(string(r)) {
			cannot++
		}
	}
	if can <= cannot {
		return "", false
	}
	how := cyrillicOf(text)
	lines := strings.Split(text, "\n")
	for i, l := range lines {
		if !strings.ContainsFunc(l, func(r rune) bool { return r > 0x36F && unicode.IsLetter(r) }) {
			continue
		}
		lines[i] = line(l, how)
	}
	return strings.Join(lines, "\n"), true
}

// Foreign reports whether most people who read only English letters could not read some of the text.
func Foreign(text string) bool {
	for _, r := range text {
		if r > 0x36F && unicode.IsLetter(r) && !unicode.Is(unicode.Latin, r) && !unicode.Is(unicode.Common, r) {
			return true
		}
	}
	return false
}

// Guessed reports whether the script leaves sounds out, so that a spelling by rules is only a guess.
func Guessed(text string) bool {
	return strings.ContainsFunc(text, func(r rune) bool { return unicode.Is(unicode.Arabic, r) && unicode.IsLetter(r) })
}

var marks = regexp.MustCompile(`\[[^\]]*\]|<\d[^>]*>`)

func line(l string, how cyrillic) string {
	var b strings.Builder
	first := true // the first letter of a line is a capital when it opens with a word written here
	rs := []rune(l)
	inMark := map[int]bool{}
	for _, m := range marks.FindAllStringIndex(l, -1) {
		from := len([]rune(l[:m[0]]))
		for i := range []rune(l[m[0]:m[1]]) {
			inMark[from+i] = true
		}
	}
	for i := 0; i < len(rs); {
		r := rs[i]
		if inMark[i] {
			b.WriteRune(r)
			i++
			continue
		}
		s := scriptOf(r)
		if s == nil {
			if p, ok := points[r]; ok {
				b.WriteString(p)
			} else {
				b.WriteRune(r)
			}
			if unicode.IsLetter(r) || unicode.IsDigit(r) {
				first = false
			}
			i++
			continue
		}
		j := i + 1
		for j < len(rs) && !inMark[j] && (scriptOf(rs[j]) == s || joiner(rs[j]) || unicode.Is(unicode.Mn, rs[j])) {
			j++
		}
		word := strings.Map(func(r rune) rune {
			if joiner(r) {
				return -1
			}
			return r
		}, string(rs[i:j]))
		var out string
		switch s {
		case arabic:
			out = urdu(word)
			switch before, next := wordBefore(rs, i), wordAfter(rs, j); bare(word) {
			case "تو": // "you" opens a line, "then" comes later in one
				if before != "" && !strings.Contains(" جب اور کہ کیا اب بس مگر ", " "+before+" ") && !strings.Contains(word, "ُ") {
					out = "to"
				}
			case "میں": // "I" opens a line or is followed by "ne", "in" comes after a thing
				if before == "" || next == "نے" || next == "تو" {
					out = "main"
				}
			case "ہوا": // "hua" is what happened, "hawa" is the wind
				if next != "" && strings.Contains(" میں کے کی سے کا نے کو ", " "+next+" ") {
					out = "hawa"
				}
			}
			if strings.HasSuffix(out, "-e") {
				for j < len(rs) && rs[j] == ' ' {
					j++
				}
				if j < len(rs) && scriptOf(rs[j]) == arabic {
					out += "-"
				} else {
					out = strings.TrimSuffix(out, "-e")
				}
			}
		case hangul:
			out = korean(word)
		case cyr:
			out = how.write(word)
		case greek:
			out = greekWord(word)
		default:
			// 'ਚ is short for ਵਿੱਚ and is sung as one sound, "ch".
			out = s.write(word, i > 0 && strings.ContainsRune("'’‘", rs[i-1]))
		}
		if first && out != "" {
			first = false
			if s == cyr || s == greek { // these have capitals of their own
				out = like(word, out)
			}
			out = strings.ToUpper(out[:1]) + out[1:]
		} else if s == cyr || s == greek {
			out = like(word, out)
		}
		b.WriteString(out)
		i = j
	}
	return b.String()
}

func wordBefore(rs []rune, i int) string {
	for i > 0 && rs[i-1] == ' ' {
		i--
	}
	from := i
	for from > 0 && scriptOf(rs[from-1]) == arabic {
		from--
	}
	return bare(string(rs[from:i]))
}

func wordAfter(rs []rune, i int) string {
	for i < len(rs) && rs[i] == ' ' {
		i++
	}
	to := i
	for to < len(rs) && scriptOf(rs[to]) == arabic {
		to++
	}
	return bare(string(rs[i:to]))
}

// like gives out the capitals of the word it was written from.
func like(word, out string) string {
	rs := []rune(word)
	if out == "" || !unicode.IsUpper(rs[0]) {
		return out
	}
	if len(rs) > 1 && unicode.IsUpper(rs[1]) {
		return strings.ToUpper(out)
	}
	return strings.ToUpper(out[:1]) + out[1:]
}

func joiner(r rune) bool { return r == 0x200C || r == 0x200D || r == 0x200E || r == 0x200F }

var points = map[rune]string{'।': ".", '॥': ".", '؟': "?", '،': ",", '؛': ";", '۔': ".", '“': "“", '٪': "%", '\u200C': "", '\u200D': "", '\u200E': "", '\u200F': "",
	'٠': "0", '١': "1", '٢': "2", '٣': "3", '٤': "4", '٥': "5", '٦': "6", '٧': "7", '٨': "8", '٩': "9",
	'۰': "0", '۱': "1", '۲': "2", '۳': "3", '۴': "4", '۵': "5", '۶': "6", '۷': "7", '۸': "8", '۹': "9"}

func scriptOf(r rune) *script {
	switch {
	case r < 0x370:
		return nil
	case r < 0x400:
		if unicode.IsLetter(r) {
			return greek
		}
	case r < 0x530:
		return cyr
	case r >= 0x600 && r < 0x780:
		if unicode.IsLetter(r) || unicode.Is(unicode.Mn, r) {
			return arabic
		}
	case r == 0x964 || r == 0x965:
		return nil
	case r >= 0x900 && r < 0xD80:
		return indic[(r-0x900)/0x80]
	case r >= 0x1F00 && r < 0x2000:
		return greek
	case r >= 0xAC00 && r < 0xD7A4:
		return hangul
	}
	return nil
}
