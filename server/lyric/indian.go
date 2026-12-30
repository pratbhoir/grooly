package lyric

import (
	"slices"
	"strings"
)

// The scripts of India keep the same letter at the same place in their Unicode block,
// so one table reads them all. What differs is how each language sounds.
type script struct {
	name  string
	drop  bool // the unwritten "a" is often not said: "karta", not "karata"
	south bool // t and th, long vowels and a closing "m" are spelled the southern way
}

var (
	devanagari = &script{name: "devanagari", drop: true}
	bengali    = &script{name: "bengali"}
	gurmukhi   = &script{name: "gurmukhi", drop: true}
	gujarati   = &script{name: "gujarati", drop: true}
	odia       = &script{name: "odia"}
	tamil      = &script{name: "tamil", south: true}
	telugu     = &script{name: "telugu", south: true}
	kannada    = &script{name: "kannada", south: true}
	malayalam  = &script{name: "malayalam", south: true}
	arabic     = &script{name: "arabic", drop: true}
	hangul     = &script{name: "hangul"}
	cyr        = &script{name: "cyrillic"}
	greek      = &script{name: "greek"}
	indic      = []*script{devanagari, bengali, gurmukhi, gujarati, odia, tamil, telugu, kannada, malayalam}
)

// Words whose usual spelling does not follow from their letters.
var known = map[string]string{
	"ਕਿਉਂ": "kyon", "ਕਿਉਂਕਿ": "kyonki", "ਜਿਉਂ": "jyon", "ਗਿਆ": "gaya", "ੴ": "ik onkaar",
	"वह": "woh", "वो": "wo", "यह": "yeh", "हम": "hum", "में": "mein", "न": "na", "ॐ": "om",
	"हमसफ़र": "humsafar", "हमसफर": "humsafar", "वाला": "wala", "वाले": "wale", "वाली": "wali",
	"आवाज़": "aawaaz", "आवाज": "aawaaz",
	"কলকাতা": "kolkata", "একটা": "ekta", "একটু": "ektu", "এক": "ek", "এত": "eto", "এমন": "emon", "কেন": "keno", "যেন": "jeno", "কত": "koto", "যত": "joto", "তত": "toto", "মত": "moto", "মতো": "moto", "ছিল": "chilo", "গেল": "gelo", "হল": "holo", "হলো": "holo", "বড়": "boro", "ভাল": "bhalo", "তুমিই": "tumii", "বলব": "bolbo", "করব": "korbo", "দেব": "debo", "নেব": "nebo", "যাব": "jabo", "থাকব": "thakbo", "ছোট": "choto",
}

var consonants = map[rune]string{
	0x15: "k", 0x16: "kh", 0x17: "g", 0x18: "gh", 0x19: "ng", 0x1A: "ch", 0x1B: "chh", 0x1C: "j", 0x1D: "jh", 0x1E: "n",
	0x1F: "t", 0x20: "th", 0x21: "d", 0x22: "dh", 0x23: "n", 0x24: "t", 0x25: "th", 0x26: "d", 0x27: "dh", 0x28: "n",
	0x29: "n", 0x2A: "p", 0x2B: "ph", 0x2C: "b", 0x2D: "bh", 0x2E: "m", 0x2F: "y", 0x30: "r", 0x31: "r", 0x32: "l",
	0x33: "l", 0x34: "l", 0x35: "v", 0x36: "sh", 0x37: "sh", 0x38: "s", 0x39: "h",
	0x58: "q", 0x59: "kh", 0x5A: "gh", 0x5B: "z", 0x5C: "d", 0x5D: "dh", 0x5E: "f", 0x5F: "y",
}

// What a dot under a letter turns it into.
var dotted = map[rune]rune{0x15: 0x58, 0x16: 0x59, 0x17: 0x5A, 0x1C: 0x5B, 0x21: 0x5C, 0x22: 0x5D, 0x2B: 0x5E, 0x2F: 0x5F, 0x38: 0x36}

// Vowels by the place of their sign. Long ones are doubled here and spelled later.
var signs = map[rune]string{
	0x3E: "aa", 0x3F: "i", 0x40: "ii", 0x41: "u", 0x42: "uu", 0x43: "ri", 0x44: "ri", 0x45: "e", 0x46: "e", 0x47: "e",
	0x48: "ai", 0x49: "o", 0x4A: "o", 0x4B: "o", 0x4C: "au", 0x57: "au",
}
var vowels = map[rune]string{
	0x05: "a", 0x06: "aa", 0x07: "i", 0x08: "ii", 0x09: "u", 0x0A: "uu", 0x0B: "ri", 0x0D: "e", 0x0E: "e", 0x0F: "e",
	0x10: "ai", 0x11: "o", 0x12: "o", 0x13: "o", 0x14: "au", 0x60: "ri",
}

// Closing consonants of Malayalam that have letters of their own.
var chillu = map[rune]string{0x7A: "n", 0x7B: "n", 0x7C: "r", 0x7D: "l", 0x7E: "l", 0x7F: "k"}

type syllable struct {
	onset    []string // consonants before the vowel, none for a vowel standing alone
	vowel    string   // empty when silent
	inherent bool     // the unwritten "a" every consonant carries
	nasal    bool
	doubled  bool
}

func (s *script) write(word string, clipped bool) string {
	if k, ok := known[word]; ok {
		return k
	}
	if s == tamil {
		return tamilWord(word)
	}
	digits := ""
	for _, r := range word {
		if p := r & 0x7F; p >= 0x66 && p <= 0x6F && s != gurmukhi || s == gurmukhi && r >= 0xA66 && r <= 0xA6F {
			digits += string('0' + p - 0x66)
		}
	}
	l := s.read([]rune(word))
	if len(l) == 0 {
		return digits
	}
	if clipped && len(l) == 1 && l[0].inherent {
		l[0].vowel = ""
	}
	switch {
	case s == bengali:
		return bengaliWord(l) + digits
	case s.south:
		return s.southern(l) + digits
	case s == odia:
		return plain(l) + digits
	}
	dropSilent(l, s == gurmukhi)
	return spell(l, s == gurmukhi) + digits
}

func (s *script) read(rs []rune) (out []*syllable) {
	g := s == gurmukhi
	var waiting []string
	doubled := false
	end := func(v string, inherent bool) {
		out = append(out, &syllable{onset: waiting, vowel: v, inherent: inherent, doubled: doubled})
		waiting, doubled = nil, false
	}
	for i := 0; i < len(rs); i++ {
		p := rs[i] & 0x7F
		after := func() rune {
			if i+1 < len(rs) {
				return rs[i+1] & 0x7F
			}
			return -1
		}
		switch {
		case g && p == 0x71:
			doubled = true
		case s == bengali && p == 0x02:
			waiting = append(waiting, "ng")
			end("", false)
		case p == 0x01 || p == 0x02 || g && p == 0x70:
			if len(out) > 0 {
				out[len(out)-1].nasal = true
			}
		case g && (p == 0x72 || p == 0x73): // bare vowel carriers: the sign that follows says which vowel
			if v := signs[after()]; v != "" {
				end(v, false)
				i++
			}
		case s == malayalam && chillu[p] != "":
			waiting = append(waiting, chillu[p])
			end("", false)
		case s == bengali && p == 0x4E:
			waiting = append(waiting, "t")
			end("", false)
		case vowels[p] != "":
			end(vowels[p], false)
		case consonants[p] != "" || s == bengali && (p == 0x70 || p == 0x71):
			if after() == 0x3C {
				if d := dotted[p]; d != 0 {
					p = d
				}
				i++
			}
			c := s.consonant(p)
			// An "h" joined below another letter is one sound with it, as in tumhaari.
			if n := len(waiting); c == "h" && n > 0 && slices.Contains([]string{"r", "l", "n", "m"}, waiting[n-1]) {
				waiting[n-1] += "h"
			} else {
				waiting = append(waiting, c)
			}
			next := after()
			if next == 0x4D {
				i++
				if i == len(rs)-1 {
					v := ""
					if s == malayalam {
						v = "u" // the short sound that closes "ennu" and "paattu"
					}
					end(v, false)
				}
			} else if v := signs[next]; v != "" {
				i++
				// Some fonts write one vowel with two signs.
				if two := after(); signs[two] != "" && (next == 0x46 || next == 0x47) {
					switch two {
					case 0x3E:
						v = "o"
						i++
					case 0x57, 0x4C:
						v = "au"
						i++
					}
				}
				end(v, false)
			} else {
				end("a", true)
			}
		case p == 0x03 && !g && len(out) > 0:
			if s != bengali {
				waiting = append(waiting, "h")
				end("", false)
			}
		}
	}
	if len(waiting) > 0 {
		end("", false)
	}
	return
}

func (s *script) consonant(p rune) string {
	switch s {
	case gurmukhi:
		if p == 0x5C {
			return "r"
		}
	case bengali:
		switch p {
		case 0x2F:
			return "j"
		case 0x5C, 0x70:
			return "r"
		case 0x5D:
			return "rh"
		case 0x71:
			return "w"
		case 0x1B:
			return "chh"
		}
	case malayalam:
		switch p {
		case 0x24:
			return "th"
		case 0x34:
			return "zh"
		case 0x1E:
			return "nj"
		case 0x2B:
			return "f"
		}
	case telugu, kannada:
		if p == 0x24 {
			return "T" // spelled t or th, depending on where it stands
		}
	case odia:
		if p == 0x5C {
			return "d"
		}
	}
	return consonants[p]
}

var lips = []string{"p", "ph", "b", "bh", "m"}

// dropSilent finds the unwritten "a" sounds that speech leaves out: "karta", not "karata".
func dropSilent(s []*syllable, gurmukhi bool) {
	n := len(s)
	if n > 1 {
		last := s[n-1]
		hard := len(last.onset) > 1 && slices.Contains([]string{"r", "y", "v"}, last.onset[len(last.onset)-1])
		if !last.nasal && len(last.onset) > 0 {
			if last.inherent && !hard {
				last.vowel = ""
			}
			if gurmukhi && last.vowel == "i" {
				last.vowel = "" // written at the end of a Punjabi word but not said
			}
		}
	}
	// "a" before "h" is said "eh": shehar, pehla, rehna. In Punjabi also "i", and "u" as "oh".
	if n > 1 && len(s[1].onset) == 1 && s[1].onset[0] == "h" && !s[0].nasal {
		open := s[1].inherent || gurmukhi && (s[1].vowel == "i" || s[1].vowel == "")
		if open && s[0].vowel == "a" {
			s[0].vowel = "e"
			if !s[1].inherent && s[1].vowel == "i" {
				s[1].vowel = ""
				if n == 3 && s[2].vowel == "" && !s[1].nasal {
					s[1].vowel = "a"
				}
			}
		} else if open && gurmukhi && s[1].inherent {
			switch s[0].vowel {
			case "i":
				s[0].vowel = "e"
			case "u":
				s[0].vowel = "o"
			}
		}
	}
	for i := n - 2; i > 0; i-- {
		x, next, prev := s[i], s[i+1], s[i-1]
		if x.inherent && x.vowel == "a" && !x.nasal && len(x.onset) == 1 && prev.vowel != "" && !prev.nasal &&
			next.vowel != "" && len(next.onset) == 1 && !next.doubled {
			x.vowel = ""
		}
	}
}

func spell(s []*syllable, gurmukhi bool) string {
	var out strings.Builder
	for i, x := range s {
		last := i == len(s)-1
		var next *syllable
		if !last {
			next = s[i+1]
		}
		alone := next != nil && len(next.onset) == 0
		out.WriteString(join(x.onset, x.doubled, last && x.vowel == ""))
		// Punjabi ਆਇਆ and ਹੋਇਆ: the short "i" between two vowels is a "y".
		if gurmukhi && len(x.onset) == 0 && x.vowel == "i" && !x.nasal && i > 0 && alone && s[i-1].vowel != "" {
			out.WriteString("y")
			continue
		}
		// Punjabi ਪਿਆਰ and ਖਿਆਲ are pyaar and khyaal.
		if gurmukhi && i == 0 && x.vowel == "i" && len(x.onset) == 1 && alone && next.vowel == "aa" && !next.nasal && len(s) > 2 {
			out.WriteString("y")
			continue
		}
		end := last && !x.nasal
		v := x.vowel
		switch {
		case v == "aa" && end && (len(x.onset) > 0 || i > 0):
			v = "a"
		case v == "ii" && (last || alone):
			v = "i"
		case v == "ii":
			v = "ee"
		case v == "uu" && (end || alone || last && gurmukhi):
			v = "u"
		case v == "uu":
			v = "oo"
		case v == "e" && last && x.nasal && !gurmukhi:
			v = "ei"
		}
		out.WriteString(v)
		if x.nasal && !(last && gurmukhi && x.vowel == "uu") {
			out.WriteString(nasal(next))
		}
		if alone && !x.nasal {
			n := next.vowel
			if (x.vowel == "i" || x.vowel == "ii") && (n == "aa" || n == "e" || n == "o" || n == "a") || x.vowel == "aa" && n == "e" || x.vowel == "a" && (n == "e" || n == "ii") {
				out.WriteString("y")
			}
		}
	}
	return out.String()
}

func nasal(next *syllable) string {
	if next != nil && len(next.onset) > 0 && slices.Contains(lips, next.onset[0]) {
		return "m"
	}
	return "n"
}

func join(c []string, doubled, end bool) string {
	all := c
	if doubled && len(c) > 0 {
		all = append([]string{c[0]}, c...)
	}
	var out strings.Builder
	for i := 0; i < len(all); i++ {
		x, next := all[i], ""
		if i+1 < len(all) {
			next = all[i+1]
		}
		switch {
		case next != "" && (next == x || next == x+"h"):
			// Doubled sounds: "tth" and "cch", but "chh" and "sh" stay as they are.
			if next == "chh" || next == "sh" || next == "ch" && end && len(all) == 2 {
				continue
			}
			out.WriteString(x[:1])
		case x == "j" && next == "n" && !doubled:
			out.WriteString("gy")
			i++
		case x == "v" && i > 0 && all[i-1] != "v":
			out.WriteString("w")
		default:
			out.WriteString(x)
		}
	}
	return out.String()
}

// southern spells Telugu, Kannada and Malayalam, where every written vowel is said.
func (s *script) southern(l []*syllable) string {
	var out strings.Builder
	for i, x := range l {
		last := i == len(l)-1
		var next *syllable
		if !last {
			next = l[i+1]
		}
		o := slices.Clone(x.onset)
		for j, c := range o {
			if c == "T" { // naatho and preethi, but tella, atta and prastutam
				o[j] = "t"
				if i > 0 && len(o) == 1 && !l[i-1].nasal {
					o[j] = "th"
				}
			}
		}
		if s == malayalam {
			// A single t between vowels is said d; റ്റ is a hard t; ന്റ is nt; ഞ്ച is nch.
			switch {
			case len(o) == 1 && o[0] == "t" && i > 0 && l[i-1].vowel != "":
				o[0] = "d"
			case len(o) == 2 && o[0] == "r" && o[1] == "r":
				o = []string{"t", "t"}
			case len(o) == 2 && o[0] == "n" && o[1] == "r":
				o = []string{"n", "t"}
			}
			if len(o) == 2 && o[0] == "nj" {
				o[0] = "n"
				if o[1] == "nj" {
					o = o[1:]
				}
			}
			if len(o) == 2 && o[0] == "th" && o[1] == "th" {
				o = o[1:]
			}
		}
		if len(o) == 2 && o[0] == "ng" { // ng is written before k and g, where n is enough
			if o[1] == "ng" {
				o = o[1:]
			} else {
				o[0] = "n"
			}
		}
		out.WriteString(join(o, false, false))
		out.WriteString(long(x.vowel, i == 0, last && !x.nasal))
		if x.nasal {
			n := "m"
			if next != nil && len(next.onset) > 0 && strings.ContainsAny(next.onset[0][:1], "kgcjtdTn") {
				n = "n"
			}
			out.WriteString(n)
		}
		if next != nil && len(next.onset) == 0 && !x.nasal && (x.vowel == "i" || x.vowel == "ii" || x.vowel == "e") {
			out.WriteString("y")
		}
	}
	return out.String()
}

// long spells a long vowel: "nee" and "naa" alone, but "telusa" and "kiliye" at the end of longer words.
func long(v string, first, last bool) string {
	short := last && !first
	switch v {
	case "aa":
		if short {
			return "a"
		}
	case "ii":
		if short {
			return "i"
		}
		return "ee"
	case "uu":
		if last {
			return "u"
		}
		return "oo"
	}
	return v
}

func plain(l []*syllable) string {
	var out strings.Builder
	for i, x := range l {
		var next *syllable
		if i+1 < len(l) {
			next = l[i+1]
		}
		out.WriteString(join(x.onset, false, false))
		out.WriteString(map[string]string{"aa": "a", "ii": "i", "uu": "u"}[x.vowel])
		if len(x.vowel) != 2 || x.vowel[0] != x.vowel[1] {
			out.WriteString(x.vowel)
		}
		if x.nasal {
			out.WriteString(nasal(next))
		}
	}
	return out.String()
}

func bengaliWord(l []*syllable) string {
	n := len(l)
	if last := l[n-1]; n > 1 && last.inherent && len(last.onset) == 1 && !last.nasal && last.onset[0] != "h" {
		last.vowel = ""
	}
	for i := n - 2; i > 0; i-- { // aajke, but kokhono
		x := l[i]
		if x.inherent && !x.nasal && len(x.onset) == 1 && l[i-1].vowel != "" && !l[i-1].inherent && l[i+1].vowel != "" && !l[i+1].inherent && len(l[i+1].onset) == 1 {
			x.vowel = ""
		}
	}
	for i, x := range l {
		if x.inherent && x.vowel == "a" || len(x.onset) == 0 && x.vowel == "a" {
			x.vowel = "o"
		}
		switch x.vowel {
		case "ai":
			x.vowel = "oi"
		case "au":
			x.vowel = "ou"
		}
		if o := x.onset; len(o) > 1 {
			switch e := o[len(o)-1]; {
			case e == "j" && o[len(o)-2] != "j" && o[len(o)-2] != "n": // the joined form of j is said y
				o[len(o)-1] = "y"
			case o[0] == "k" && e == "sh":
				x.onset = []string{"k", "kh"}
				if i == 0 {
					x.onset = []string{"kh"}
				}
			case e == "b" && !slices.Contains([]string{"m", "r", "b", "l"}, o[len(o)-2]): // silent at the start, else a w
				if i == 0 {
					x.onset = o[:len(o)-1]
				} else {
					o[len(o)-1] = "w"
				}
			}
		}
	}
	return plain(l)
}

// tamilWord: one Tamil letter stands for several sounds, told apart by its neighbours.
func tamilWord(word string) string {
	rs := []rune(word)
	type unit struct {
		c     rune
		v     string
		bare  bool // no vowel
		f     bool
		digit string
	}
	var l []unit
	f := false
	for i := 0; i < len(rs); i++ {
		p := rs[i] & 0x7F
		switch {
		case p == 0x03:
			f = true
		case p >= 0x66 && p <= 0x6F:
			l = append(l, unit{digit: string('0' + p - 0x66)})
		case vowels[p] != "":
			l = append(l, unit{v: vowels[p]})
		case consonants[p] != "":
			u := unit{c: p, v: "a", f: f && p == 0x2A}
			f = false
			if i+1 < len(rs) {
				n := rs[i+1] & 0x7F
				if n == 0x4D {
					u.v, u.bare = "", true
					i++
				} else if signs[n] != "" {
					u.v = signs[n]
					i++
					if i+1 < len(rs) && (n == 0x46 || n == 0x47) {
						switch rs[i+1] & 0x7F {
						case 0x3E:
							u.v = "o"
							i++
						case 0x57:
							u.v = "au"
							i++
						}
					}
				}
			}
			l = append(l, u)
		}
	}
	var out strings.Builder
	nasals := map[rune]bool{0x19: true, 0x1E: true, 0x23: true, 0x28: true, 0x29: true, 0x2E: true}
	hard := map[rune]bool{0x15: true, 0x1A: true, 0x1F: true, 0x24: true, 0x2A: true, 0x31: true}
	for i, u := range l {
		if u.digit != "" {
			out.WriteString(u.digit)
			continue
		}
		var before, next *unit
		if i > 0 {
			before = &l[i-1]
		}
		if i+1 < len(l) {
			next = &l[i+1]
		}
		twin := u.bare && next != nil && next.c == u.c // the first of a doubled letter
		second := before != nil && before.bare && before.c == u.c
		afterNasal := before != nil && before.bare && nasals[before.c]
		afterHard := before != nil && before.bare && hard[before.c]
		between := before != nil && !before.bare || afterNasal || before != nil && before.bare && !afterHard
		s := ""
		if u.c != 0 {
			s = consonants[u.c]
		}
		switch u.c {
		case 0x15: // க
			if between && !u.bare && !twin {
				s = "g"
			}
		case 0x1A: // ச
			switch {
			case twin:
				s = ""
			case afterNasal:
				s = "j"
			case !second && !afterHard:
				s = "s"
			}
		case 0x1F: // ட
			if between && !twin && !(u.bare && next != nil) {
				s = "d"
			}
		case 0x24: // த
			s = "th"
			if twin {
				s = ""
			} else if afterNasal {
				s = "dh"
			}
		case 0x2A: // ப
			if u.f {
				s = "f"
			} else if between && !u.bare && !twin && before.c != 0x30 {
				s = "b"
			}
		case 0x31: // ற
			switch {
			case twin:
				s = "t"
			case second:
				s = "r"
			case before != nil && before.bare && before.c == 0x29:
				s = "dr"
			}
		case 0x34:
			s = "zh"
		case 0x19:
			s = "n"
		case 0x1E:
			s = "nj"
			if u.bare {
				s = "n"
				if next != nil && next.c == 0x1E {
					s = ""
				}
			}
		}
		out.WriteString(s)
		out.WriteString(long(u.v, i == 0, next == nil))
		if next != nil && next.c == 0 && next.digit == "" && (u.v == "i" || u.v == "ii" || u.v == "e") {
			out.WriteString("y")
		}
	}
	return out.String()
}
