package lyric

import (
	"strings"

	"golang.org/x/text/unicode/norm"
)

// korean follows the official spelling, with the sounds that change where two blocks meet:
// 같이 aside, "sarangi" for 사랑이, "eomneun" for 없는.
func korean(word string) string {
	first := []string{"g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"}
	mid := []string{"a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i"}
	// How a block ends, and what is left of the ending when the next block opens with a vowel.
	type tail struct{ said, stay, move string }
	last := []tail{{}, {"k", "", "g"}, {"k", "", "kk"}, {"k", "k", "s"}, {"n", "", "n"}, {"n", "n", "j"}, {"n", "", "n"}, {"t", "", "d"}, {"l", "", "r"},
		{"k", "l", "g"}, {"m", "l", "m"}, {"l", "l", "b"}, {"l", "l", "s"}, {"l", "l", "t"}, {"p", "l", "p"}, {"l", "", "r"}, {"m", "", "m"}, {"p", "", "b"},
		{"p", "p", "s"}, {"t", "", "s"}, {"t", "", "ss"}, {"ng", "ng", ""}, {"t", "", "j"}, {"t", "", "ch"}, {"k", "", "k"}, {"t", "", "t"}, {"p", "", "p"}, {"", "", ""}}
	aspirated := map[string]string{"g": "k", "d": "t", "b": "p", "j": "ch"}
	var out strings.Builder
	rs := []rune(word)
	carried, has := "", false
	for i, r := range rs {
		if r < 0xAC00 || r > 0xD7A3 {
			continue
		}
		n := int(r - 0xAC00)
		a, v, t := n/588, n%588/28, n%28
		if has {
			out.WriteString(carried)
		} else {
			out.WriteString(first[a])
		}
		has = false
		out.WriteString(mid[v])
		if i+1 >= len(rs) || rs[i+1] < 0xAC00 || rs[i+1] > 0xD7A3 {
			out.WriteString(last[t].said)
			continue
		}
		b := int(rs[i+1]-0xAC00) / 588
		nextV := int(rs[i+1]-0xAC00) % 588 / 28
		opens := first[b]
		breathy := t == 27 || t == 6 || t == 15 // ㅎ, ㄶ, ㅀ
		said := last[t].said
		switch {
		case t == 0:
		case b == 11: // opens with a vowel
			out.WriteString(last[t].stay)
			if t != 21 {
				carried, has = last[t].move, true
				if nextV == 20 && t == 25 { // 같이 is gachi
					carried = "ch"
				} else if nextV == 20 && t == 7 {
					carried = "j"
				}
			}
		case breathy && aspirated[opens] != "":
			out.WriteString(said)
			carried, has = aspirated[opens], true
		case b == 18 && (said == "k" || said == "t" || said == "p"): // meets ㅎ
			carried, has = said, true
			if t == 22 {
				carried = "ch"
			}
		case b == 2 || b == 6: // before n and m
			out.WriteString(map[string]string{"k": "ng", "t": "n", "p": "m"}[said])
			if said != "k" && said != "t" && said != "p" {
				out.WriteString(said)
			}
			if said == "l" && b == 2 {
				carried, has = "l", true
			} else if t == 27 && b == 2 {
				out.WriteString("n")
			}
		case b == 5: // before r
			switch said {
			case "l", "n":
				out.WriteString("l")
				carried, has = "l", true
			case "k", "t", "p":
				out.WriteString(map[string]string{"k": "ng", "t": "n", "p": "m"}[said])
				carried, has = "n", true
			default:
				out.WriteString(said)
				carried, has = "n", true
			}
		default:
			out.WriteString(said)
		}
	}
	return out.String()
}

type cyrillic struct{ russian, ukrainian, bulgarian bool }

// cyrillicOf tells the languages apart by the letters only one of them has.
func cyrillicOf(t string) (c cyrillic) {
	t = strings.ToLower(t)
	c.ukrainian = strings.ContainsAny(t, "іїєґ")
	c.russian = !c.ukrainian && strings.ContainsAny(t, "ыэё")
	if !c.russian && !c.ukrainian {
		rs := []rune(t)
		for i := 1; i+1 < len(rs); i++ {
			if rs[i] == 'ъ' && !strings.ContainsRune("еёюя", rs[i+1]) {
				c.bulgarian = true
			}
		}
	}
	return
}

var cyrLetters = map[rune]string{'а': "a", 'б': "b", 'в': "v", 'г': "g", 'д': "d", 'е': "e", 'ё': "yo", 'ж': "zh", 'з': "z", 'и': "i", 'й': "y", 'к': "k", 'л': "l", 'м': "m",
	'н': "n", 'о': "o", 'п': "p", 'р': "r", 'с': "s", 'т': "t", 'у': "u", 'ф': "f", 'х': "kh", 'ц': "ts", 'ч': "ch", 'ш': "sh", 'щ': "shch", 'ъ': "", 'ы': "y", 'ь': "", 'э': "e", 'ю': "yu", 'я': "ya",
	'і': "i", 'ї': "yi", 'є': "ye", 'ґ': "g", 'ў': "w", 'ђ': "dj", 'ј': "j", 'љ': "lj", 'њ': "nj", 'ћ': "c", 'џ': "dz", 'ѓ': "gj", 'ќ': "kj", 'ѕ': "dz", 'ә': "a", 'ғ': "gh", 'қ': "q", 'ң': "ng", 'ө': "o", 'ұ': "u", 'ү': "u", 'һ': "h"}

func (c cyrillic) write(word string) string {
	w := strings.ToLower(word)
	if c.russian || !c.ukrainian && !c.bulgarian {
		if s, ok := map[string]string{"что": "chto", "чтобы": "chtoby", "его": "yevo", "него": "nevo", "сегодня": "sevodnya", "много": "mnogo", "немного": "nemnogo", "строго": "strogo", "дорого": "dorogo", "убого": "ubogo"}[w]; ok {
			return s
		}
		// The ending -ого is said -ovo: moyevo, nichevo.
		if c.russian && len([]rune(w)) > 4 {
			for _, e := range []string{"ого", "его"} {
				if strings.HasSuffix(w, e) {
					w = strings.TrimSuffix(w, "го") + "во"
				}
			}
		}
	}
	var out strings.Builder
	rs := []rune(w)
	for i, r := range rs {
		s, ok := cyrLetters[r]
		if !ok {
			s = map[bool]string{true: "", false: string(r)}[r > 0x36F]
		}
		soft := i == 0 || strings.ContainsRune("аеёиоуыэюяьъ", rs[i-1])
		switch {
		case r == 'е' && c.russian && soft:
			s = "ye"
		case r == 'г' && c.ukrainian:
			s = "h"
		case r == 'и' && c.ukrainian:
			s = "y"
		case r == 'щ' && c.bulgarian:
			s = "sht"
		case r == 'ъ' && c.bulgarian:
			s = "a"
		case (r == 'ю' || r == 'я') && i > 0 && c.ukrainian && !soft:
			s = "i" + s[1:]
		case r == 'ы' && i+1 < len(rs) && rs[i+1] == 'й', r == 'и' && i+1 < len(rs) && rs[i+1] == 'й' && i+2 == len(rs) && !c.ukrainian:
			s = "i"
		}
		out.WriteString(s)
	}
	return out.String()
}

var greekLetters = map[rune]string{'α': "a", 'β': "v", 'γ': "g", 'δ': "d", 'ε': "e", 'ζ': "z", 'η': "i", 'θ': "th", 'ι': "i", 'κ': "k", 'λ': "l", 'μ': "m", 'ν': "n",
	'ξ': "x", 'ο': "o", 'π': "p", 'ρ': "r", 'σ': "s", 'ς': "s", 'τ': "t", 'υ': "i", 'φ': "f", 'χ': "h", 'ψ': "ps", 'ω': "o"}

func greekWord(word string) string {
	var ls []rune
	split := map[int]bool{} // letters with two dots, or after a stressed one, are said on their own
	for _, r := range norm.NFD.String(strings.ToLower(word)) {
		switch {
		case r == 0x308:
			split[len(ls)-1] = true
		case r == 0x301 || r == 0x300 || r == 0x342:
			split[len(ls)] = true
		case greekLetters[r] != "":
			ls = append(ls, r)
		}
	}
	var out strings.Builder
	for i := 0; i < len(ls); i++ {
		two := ""
		if i+1 < len(ls) && !split[i+1] {
			two = string(ls[i : i+2])
		}
		s := map[string]string{"ου": "ou", "αι": "e", "ει": "i", "οι": "i", "υι": "i", "γγ": "ng", "γκ": "g", "γχ": "nh", "μπ": "b", "ντ": "d", "τζ": "tz", "αυ": "av", "ευ": "ev"}[two]
		switch two {
		case "μπ", "ντ", "γκ":
			if i > 0 {
				s = map[string]string{"μπ": "mb", "ντ": "nd", "γκ": "ng"}[two]
			}
		case "αυ", "ευ":
			if i+2 == len(ls) || strings.ContainsRune("θκξπσςτφχψ", ls[i+2]) {
				s = s[:1] + "f"
			}
		}
		if s != "" {
			out.WriteString(s)
			i++
			continue
		}
		s = greekLetters[ls[i]]
		if ls[i] == 'γ' && i+1 < len(ls) && strings.ContainsRune("ειηυ", ls[i+1]) {
			s = "y"
		}
		out.WriteString(s)
	}
	return out.String()
}
