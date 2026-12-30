package lyric

import (
	"regexp"
	"slices"
	"strings"
	"unicode"

	"golang.org/x/text/unicode/norm"
)

// Song is what is known about a recording.
type Song struct {
	Title, Artist, Album string
	Ms                   int
}

// Found is one answer of the lyrics database.
type Found struct {
	TrackName, ArtistName, AlbumName string
	Duration                         float64
	Instrumental                     bool
	SyncedLyrics, PlainLyrics        string
}

var (
	extra   = regexp.MustCompile(`(?i)\b(?:official|video|audio|lyrics?|lyrical|visuali[sz]er|hd|hq|4k|full song|prod|feat|ft|featuring|with|from|movie|film|ost|soundtrack|explicit|clean|bonus|album version|remaster(?:ed)?|(?:final|full|single|radio|original|main|explicit|new) (?:version|edit|mix))\b`)
	noWords = regexp.MustCompile(`(?i)\binstrumental\b`)
	groups  = regexp.MustCompile(`\s*[(\[（【][^()\[\]（）【】]*[)\]）】]`)
	guests  = regexp.MustCompile(`(?i)\s+(?:feat\.?|ft\.?|featuring)\s.*$`)
	rest    = regexp.MustCompile(`\s*[|｜•].*$`)
	tail    = regexp.MustCompile(`(?i)\s+-\s+(?:from\b.*|(?:\d{4}\s+)?remaster(?:ed)?.*|single version|album version|bonus track.*|official.*|lyric.*)$`)
	number  = regexp.MustCompile(`^\d{1,3}[\s.\-_]+(\pL.*)$`)
	and     = regexp.MustCompile(`(?i)\s*(?:[,;/•&×]|\b(?:feat|ft|featuring|and|x|vs)\b\.?)\s*`)
)

// Title is the name of the song alone: no guests, no film, no "official video". A remix, a live
// or a reprise stays one, since its words come at other times.
func Title(t, artist string) string {
	was := t
	t = strings.TrimRight(address.ReplaceAllString(t, ""), " -_|~")
	t = rest.ReplaceAllString(t, "")
	t = groups.ReplaceAllStringFunc(t, func(g string) string {
		if extra.MatchString(g) {
			return ""
		}
		return g
	})
	if i := strings.LastIndexAny(t, "(["); i > 0 && !strings.ContainsAny(t[i:], ")]") && extra.MatchString(t[i:]) {
		t = t[:i] // a bracket that was cut off
	}
	t = tail.ReplaceAllString(guests.ReplaceAllString(t, ""), "")
	t = strings.TrimSpace(t)
	if a, b, ok := strings.Cut(t, " - "); ok && sameArtist(a, artist) {
		t = strings.TrimSpace(b)
	}
	if i := strings.LastIndex(strings.ToLower(t), " by "); i > 0 && sameArtist(t[i+4:], artist) {
		t = strings.TrimSpace(t[:i])
	}
	if m := number.FindStringSubmatch(t); m != nil && strings.ContainsAny(t[:4], ".-_") {
		t = m[1]
	}
	if fold(t) == "" {
		return was
	}
	return t
}

// Artist is the first of several artists, the one a song is most often listed under.
func Artist(a string) string {
	for _, p := range regexp.MustCompile(`(?i)\s*(?:[,;/•]|\b(?:feat|ft|featuring)\b\.?)\s*`).Split(a, -1) {
		if p = strings.TrimSpace(p); p != "" {
			return p
		}
	}
	return a
}

// fold leaves only letters and digits, without accents, so spellings of one name compare equal.
func fold(s string) string {
	var b strings.Builder
	space := false
	for _, r := range norm.NFKD.String(strings.ToLower(s)) {
		switch {
		case unicode.IsLetter(r) || unicode.IsDigit(r) || unicode.Is(unicode.Mc, r) || r > 0x36F && unicode.Is(unicode.Mn, r):
			if space && b.Len() > 0 {
				b.WriteByte(' ')
			}
			space = false
			b.WriteRune(r)
		case r == '\'' || r == '’' || r == '.' || unicode.Is(unicode.Mn, r):
		default:
			space = true
		}
	}
	return b.String()
}

func names(a string) (out []string) {
	for _, p := range append(and.Split(a, -1), a) {
		if p = strings.ReplaceAll(strings.TrimPrefix(fold(p), "the "), " ", ""); p != "" {
			out = append(out, strings.TrimSuffix(p, "topic"))
		}
	}
	return
}

func sameArtist(a, b string) bool {
	x := names(b)
	return slices.ContainsFunc(names(a), func(n string) bool { return slices.Contains(x, n) })
}

func sameTitle(a, b string) bool {
	x, y := strings.Fields(fold(a)), strings.Fields(fold(b))
	if strings.Join(x, "") == strings.Join(y, "") {
		return true
	}
	slices.Sort(x)
	slices.Sort(y)
	return len(x) > 0 && slices.Equal(x, y)
}

// off is how far a result's length is from the song's, in milliseconds.
func (s Song) off(f Found) int {
	if s.Ms <= 0 || f.Duration <= 0 {
		return 1 << 30
	}
	d := int(f.Duration*1000) - s.Ms
	if d < 0 {
		return -d
	}
	return d
}

// is reports whether a result is this song. The words of another song would be worse than none,
// so the title has to match, and the artist, or else the film and the length.
func (s Song) is(f Found) bool {
	if !sameTitle(Title(f.TrackName, f.ArtistName), Title(s.Title, s.Artist)) {
		return false
	}
	return sameArtist(f.ArtistName, s.Artist) || s.off(f) < 2000 && fold(f.AlbumName) != "" &&
		(strings.HasPrefix(fold(f.AlbumName), fold(s.Artist)) || s.Album != "" && fold(f.AlbumName) == fold(s.Album))
}

// Times count only when both recordings are this close in length.
const close = 3000

// Words are the best answers for one song.
type Words struct {
	Text    string // with times when some fit
	English string // the same words, typed by a person in English letters
	Music   bool   // the song has no words
}

// Wordless reports whether the title itself says that nothing is sung.
func Wordless(title string) bool { return noWords.MatchString(title) }

// Pick chooses among everything found. Own are the words the file came with, if any.
func Pick(s Song, all []Found, own string) (w Words) {
	type one struct {
		text    string
		timed   bool
		off     int
		foreign bool
		english int // of a hundred words
	}
	if Wordless(s.Title) {
		return Words{Music: true}
	}
	var l []one
	music := 0
	for _, f := range all {
		if !s.is(f) {
			continue
		}
		if f.Instrumental && s.off(f) <= close {
			music++
		}
		t := Tidy(f.SyncedLyrics)
		if t == "" || !Timed(t) || !Fits(t, s.Ms) || s.off(f) > close {
			if t = Tidy(f.PlainLyrics); t == "" {
				t = Tidy(stamp.ReplaceAllString(f.SyncedLyrics, ""))
			}
			if t == "" || s.off(f) > 60000 && s.off(f) < 1<<30 {
				continue
			}
			t = Tidy(stamp.ReplaceAllString(t, ""))
		}
		if t != "" {
			l = append(l, one{t, Timed(t), s.off(f), Foreign(t), englishness(t)})
		}
	}
	if len(l) == 0 {
		w.Music = music > 0
		return
	}
	// Times first. Then the alphabet: the one the file's own words are in, or else the song's own,
	// unless that differs from the file's, when English letters serve more people.
	mine := script1(own)
	alphabet := func(o one) int {
		switch {
		case script1(o.text) == mine:
			return 0
		case own != "" && o.foreign:
			return 2
		case own == "" && !o.foreign:
			return 1
		case own == "":
			return 0
		}
		return 1
	}
	// A translation gives itself away by being far more English than another version of the song.
	// The other way round, an English song with a version for readers of Chinese stays English.
	least, sung, plainEnglish := 100, 0, 0
	for _, o := range l {
		if !o.foreign {
			least = min(least, o.english)
		}
		if !o.foreign && o.english >= 20 {
			plainEnglish++
		} else {
			sung++
		}
	}
	inEnglish := least >= 20 && plainEnglish > sung
	translated := func(o one) int {
		if inEnglish && o.foreign || !inEnglish && !o.foreign && (o.english > least+12 || sung > 0 && o.english >= 20 && least >= 20) {
			return 1
		}
		return 0
	}
	slices.SortStableFunc(l, func(a, b one) int {
		if a.timed != b.timed {
			if a.timed {
				return -1
			}
			return 1
		}
		if x := translated(a) - translated(b); x != 0 {
			return x
		}
		if x := alphabet(a) - alphabet(b); x != 0 {
			return x
		}
		return a.off/1000 - b.off/1000
	})
	w.Text = l[0].text
	for _, t := range []string{own, w.Text} { // words in English letters for whichever is shown
		if t == "" || !Foreign(t) || w.English != "" {
			continue
		}
		for _, o := range l {
			if !o.foreign && Same(t, o.text) {
				w.English = o.text
				break
			}
		}
	}
	return
}

func script1(t string) string {
	n := map[string]int{}
	best := ""
	for _, r := range t {
		if !unicode.IsLetter(r) {
			continue
		}
		k := "latin"
		if s := scriptOf(r); s != nil {
			k = s.name
		} else if Foreign(string(r)) {
			k = "other"
		}
		n[k]++
		if best == "" || n[k] > n[best] {
			best = k
		}
	}
	return best
}

var english = map[string]bool{}

func init() {
	for _, w := range strings.Fields("the you and is to of my your i i'm im it a that this in on for with be are was me we don't dont can can't not but when what all so just like know love never will if there have no") {
		english[w] = true
	}
}

// Same reports whether english holds the words of foreign as they sound, and not a translation:
// what remains of both without vowels has to be alike, and the lines have to be sung at the same times.
func Same(foreign, latin string) bool {
	if Timed(foreign) != Timed(latin) {
		return false
	}
	if Timed(foreign) && !together(times(foreign), times(latin)) {
		return false
	}
	var a string
	how := cyrillicOf(foreign)
	for _, l := range strings.Split(foreign, "\n") {
		if s := said(l); s != "" {
			out := line(s, how)
			a += " " + out
		}
	}
	if Foreign(a) && script1(foreign) == "other" { // no rules for these: go by how English it looks
		return englishness(latin) < 20
	}
	x, y := pairs(a), pairs(said1(latin))
	both := 0
	total := 0
	for k, n := range x {
		both += min(n, y[k])
		total += n
	}
	for _, n := range y {
		total += n
	}
	return total > 0 && both*2*100 >= total*45
}

// englishness is how many of a hundred words are everyday English ones.
func englishness(t string) int {
	n, e := 0, 0
	for _, w := range strings.Fields(strings.ToLower(said1(t))) {
		n++
		if english[strings.Trim(w, ",.!?()\"")] {
			e++
		}
	}
	return e * 100 / max(n, 1)
}

func said1(t string) string {
	var b strings.Builder
	for _, l := range strings.Split(t, "\n") {
		b.WriteString(said(l))
		b.WriteByte(' ')
	}
	return b.String()
}

// pairs counts neighbouring consonants, with letters that spell one sound taken as one.
var oneSound = strings.NewReplacer("ph", "f", "ch", "c", "sh", "s", "th", "t", "dh", "d", "kh", "k", "gh", "g", "bh", "b", "zh", "l", "q", "k", "w", "v", "z", "j", "x", "ks")

func pairs(t string) map[string]int {
	var c []rune
	for _, r := range oneSound.Replace(fold(t)) {
		if r < 'a' || r > 'z' || strings.ContainsRune("aeiouyh", r) || len(c) > 0 && c[len(c)-1] == r {
			continue
		}
		c = append(c, r)
	}
	m := map[string]int{}
	for i := 0; i+1 < len(c); i++ {
		m[string(c[i:i+2])]++
	}
	return m
}

// together reports whether most lines of one text start close to a line of the other.
func together(a, b []int) bool {
	if len(a) == 0 || len(b) == 0 {
		return false
	}
	hit := 0
	for _, x := range a {
		i, _ := slices.BinarySearch(b, x)
		if i < len(b) && b[i]-x <= 1500 || i > 0 && x-b[i-1] <= 1500 {
			hit++
		}
	}
	return hit*10 >= len(a)*7
}
