package lyric

import (
	_ "embed"
	"slices"
	"strings"
	"sync"
)

//go:embed urdu.words.txt
var urduList string

// Urdu leaves its short vowels out, so the words songs use most have their spelling in a list.
var urduWords = sync.OnceValue(func() map[string]string {
	m := map[string]string{}
	for _, l := range strings.Split(urduList, "\n") {
		if a, b, ok := strings.Cut(strings.TrimSpace(l), " "); ok {
			m[urduSame.Replace(a)] = b
			if s := bare(a); m[s] == "" {
				m[s] = b
			}
		}
	}
	return m
})

// One letter can be typed in several ways that look the same.
var urduSame = strings.NewReplacer("ي", "ی", "ى", "ی", "ك", "ک", "ه", "ہ", "ۂ", "ہ", "ۀ", "ہ", "ة", "ہ", "أ", "ا", "إ", "ا", "ٱ", "ا", "ا\u0653", "آ", "ی\u0654", "ئ", "و\u0654", "ؤ", "ۓ", "ئے", "ݨ", "ن", "ڻ", "ن")

// bare is the word without its vowel marks.
func bare(w string) string {
	return strings.Map(func(r rune) rune {
		if r >= 0x610 && r <= 0x61A || r >= 0x64B && r <= 0x65F || r == 0x670 || r == 0x640 {
			return -1
		}
		return r
	}, urduSame.Replace(w))
}

var urduLetters = map[rune]string{'ب': "b", 'پ': "p", 'ت': "t", 'ٹ': "t", 'ث': "s", 'ج': "j", 'چ': "ch", 'ح': "h", 'خ': "kh", 'د': "d", 'ڈ': "d", 'ذ': "z", 'ر': "r", 'ڑ': "d",
	'ز': "z", 'ژ': "zh", 'س': "s", 'ش': "sh", 'ص': "s", 'ض': "z", 'ط': "t", 'ظ': "z", 'غ': "gh", 'ف': "f", 'ق': "q", 'ک': "k", 'گ': "g", 'ل': "l", 'م': "m", 'ن': "n", 'ہ': "h", 'ھ': "h", 'ݨ': "n", 'ڻ': "n", 'ڪ': "k"}

// urdu spells one word. A closing zer binds it to the next one: taajdaar-e-haram.
func urdu(word string) string {
	if w, ok := strings.CutSuffix(word, "ِ"); ok && len([]rune(w)) > 2 {
		return urduWord(w) + "-e"
	}
	return urduWord(word)
}

func urduWord(word string) string {
	if w, ok := strings.CutPrefix(word, "ھ"); ok { // typed for a plain h
		word = "ہ" + w
	}
	if s := urduWords()[urduSame.Replace(word)]; s != "" {
		return s
	}
	if s := urduWords()[bare(word)]; s != "" {
		return s
	}
	rs := []rune(urduSame.Replace(word))
	letter := func(i int) rune {
		if i < 0 || i >= len(rs) {
			return 0
		}
		return rs[i]
	}
	vowel := func(r rune) bool { return strings.ContainsRune("اآویےئؤع", r) && r != 0 }
	var l []*syllable
	open := false // the last consonant still waits for its vowel
	give := func(v string) {
		if open {
			l[len(l)-1].vowel, l[len(l)-1].inherent, open = v, false, false
		} else {
			l = append(l, &syllable{vowel: v})
		}
	}
	for i := 0; i < len(rs); i++ {
		r, next, end := rs[i], letter(i+1), i == len(rs)-1
		switch {
		case r == 'َ' || r == 'ِ' || r == 'ُ':
			give(map[rune]string{'َ': "a", 'ِ': "i", 'ُ': "u"}[r])
		case r == 'ّ':
			if len(l) > 0 {
				l[len(l)-1].doubled = true
			}
		case r == 'ْ':
			if open {
				l[len(l)-1].vowel, l[len(l)-1].inherent, open = "", false, false
			}
		case r == 'آ':
			give("aa")
		case r == 'ا':
			switch {
			case i > 0:
				give("aa")
			case next == 'ی' && letter(i+2) != 0:
				give("e")
				i++
			case next == 'و' && letter(i+2) != 0:
				give("o")
				i++
			case next == 'َ' || next == 'ِ' || next == 'ُ':
			default:
				give("a")
			}
		case r == 'ع':
			switch {
			case i == 0 && (next == 'ا' || next == 'ی' || next == 'و'):
			case i == 0:
				give("a")
			case open && !vowel(next):
				give("aa")
			}
		case r == 'ں':
			if len(l) > 0 {
				l[len(l)-1].nasal = true
			}
		case r == 'ے':
			give("e")
			if end && len(l) > 1 && letter(i-1) == 'ئ' {
				l[len(l)-1].vowel = "e"
			}
		case r == 'ئ' || r == 'ء':
			if next != 'ی' && next != 'ے' && !end && r == 'ئ' {
				give("i")
			}
		case r == 'ؤ':
			give("o")
		case r == 'و' || r == 'ی':
			before := open || i > 0 && letter(i-1) == 'ئ'
			after := vowel(next)
			switch {
			case i == 0, after && !(next == 'ں') && (next == 'ا' || next == 'آ' || next == 'ی' && r == 'و' || next == 'ے' && r == 'و' || next == 'و' && r == 'ی'), !before && i > 0 && letter(i-1) != 'ئ':
				// A consonant here. After another one, as in پیاس, both share a vowel.
				c := map[rune]string{'و': "w", 'ی': "y"}[r]
				if open && i == 1 && r == 'ی' {
					l[len(l)-1].onset = append(l[len(l)-1].onset, c)
				} else {
					if open && r == 'ی' {
						l[len(l)-1].vowel, l[len(l)-1].inherent = "i", false
					}
					l = append(l, &syllable{onset: []string{c}, vowel: "a", inherent: true})
					open = true
				}
			case r == 'و' && next == 'ں' && i+2 == len(rs):
				give("o")
			case r == 'و':
				give("o")
			case next == 'ں' && i+2 == len(rs):
				give("e")
			default:
				give("ii")
			}
		case r == 'ہ' && end && open:
			give("aa") // written h, said a: naghma
		case r == 'ھ' && open:
			o := l[len(l)-1].onset
			o[len(o)-1] += "h"
		case urduLetters[r] != "":
			l = append(l, &syllable{onset: []string{urduLetters[r]}, vowel: "a", inherent: true})
			open = true
		}
	}
	if len(l) == 0 {
		return ""
	}
	// A dropped n before a hard sound belongs to the vowel before it.
	for i := 1; i+1 < len(l); i++ {
		if x, p := l[i], l[i-1]; x.inherent && slices.Equal(x.onset, []string{"n"}) && len(p.vowel) == 2 && len(l[i+1].onset) > 0 && strings.ContainsAny(l[i+1].onset[0][:1], "dtgkjc") {
			x.vowel = ""
		}
	}
	dropSilent(l, false)
	return spell(l, false)
}
