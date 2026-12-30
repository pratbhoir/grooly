package store

import (
	"cmp"
	"slices"
	"strings"
	"unicode"

	norm2 "golang.org/x/text/unicode/norm"
)

// fold makes accents and capitals not matter, as the search index does.
func fold(s string) string {
	return strings.Map(func(r rune) rune {
		if r >= 0x300 && r <= 0x36F {
			return -1
		}
		return unicode.ToLower(r)
	}, norm2.NFD.String(s))
}

func words(s string) []string {
	return strings.FieldsFunc(norm2.NFC.String(fold(s)), func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsNumber(r) && !unicode.IsMark(r)
	})
}

const enough = 400 // matches looked at before ranking, so one letter stays quick

// match finds songs that have, for every word, a word starting with it.
func (s *Store) match(uid int64, ws []string) ([]Song, error) {
	l, err := s.pick(uid, `"`+strings.Join(ws, `"* "`)+`"*`, enough)
	if err != nil || len(l) < enough {
		return l, err
	}
	// Too many to look at them all: make sure songs people play, and exact words, are included.
	played, err := s.songs(uid, "us.plays>0 and "+can(uid)+" order by us.plays desc limit 300")
	if err != nil {
		return nil, err
	}
	for _, x := range played {
		have := words(x.Title + " " + x.Artist + " " + x.Album)
		if !slices.ContainsFunc(ws, func(w string) bool {
			return !slices.ContainsFunc(have, func(h string) bool { return strings.HasPrefix(h, w) })
		}) {
			l = append(l, x)
		}
	}
	exact, err := s.pick(uid, `"`+strings.Join(ws, `" "`)+`"`, 200)
	return append(l, exact...), err
}

func (s *Store) pick(uid int64, q string, limit int) ([]Song, error) {
	return s.songs(uid, "s.id in (select s.id from find join song s on s.id=find.rowid where find match ? and "+can(uid)+" limit ?)", q, limit)
}

// Search returns the best songs and, if a word was misspelled, what it searched for instead.
func (s *Store) Search(uid int64, q string, limit int) ([]Song, string, error) {
	ws := words(q)
	if len(ws) == 0 {
		return []Song{}, "", nil
	}
	ws = ws[:min(len(ws), 12)]
	l, err := s.match(uid, ws)
	if err != nil {
		return nil, "", err
	}
	if len(l) > 0 {
		return best(l, func(x Song) int { return rank(x, ws) }, limit), "", nil
	}
	return s.guess(uid, ws, limit)
}

func best(l []Song, score func(Song) int, limit int) []Song {
	points := make(map[int64]int, len(l))
	one := l[:0]
	for _, x := range l {
		if _, twice := points[x.ID]; !twice {
			points[x.ID] = score(x)
			one = append(one, x)
		}
	}
	slices.SortFunc(one, func(a, b Song) int {
		return cmp.Or(cmp.Compare(points[b.ID], points[a.ID]), cmp.Compare(len(a.Title), len(b.Title)), cmp.Compare(a.Title, b.Title), cmp.Compare(a.ID, b.ID))
	})
	return one[:min(limit, len(one))]
}

func rank(x Song, ws []string) int {
	n := min(x.Plays, 50)
	title, artist := words(x.Title), words(x.Artist)
	if slices.Equal(title, ws) {
		n += 200
	}
	if slices.Equal(artist, ws) {
		n += 120
	}
	for i, w := range ws {
		switch {
		case slices.Contains(title, w):
			n += 40
		case slices.Contains(artist, w):
			n += 35
		case i < len(title) && strings.HasPrefix(title[i], w):
			n += 25
		}
	}
	if !x.Playable {
		n -= 100
	}
	return n
}

type near struct {
	w           string
	slips, uses int
}

// guess handles misspellings. Each word may stand for several similar ones, and the
// songs decide: only combinations that really occur together are found.
func (s *Store) guess(uid int64, ws []string, limit int) ([]Song, string, error) {
	var parts []string
	var options [][]near
	for _, w := range ws {
		o, err := s.similar(w)
		if err != nil {
			return nil, "", err
		}
		if len(o) == 0 {
			continue // nothing like it in the library, so go by the other words
		}
		var q []string
		for _, c := range o {
			q = append(q, `"`+c.w+`"`)
		}
		parts, options = append(parts, "("+strings.Join(q, " OR ")+")"), append(options, o)
	}
	if len(parts) == 0 {
		return []Song{}, "", nil
	}
	l, err := s.pick(uid, strings.Join(parts, " AND "), enough)
	if err != nil {
		return nil, "", err
	}
	for skip := 0; len(l) == 0 && len(parts) > 2 && skip < len(parts); skip++ { // one word may be plain wrong
		few := slices.Delete(slices.Clone(parts), skip, skip+1)
		if l, err = s.pick(uid, strings.Join(few, " AND "), enough); err != nil {
			return nil, "", err
		}
	}
	read := func(x Song) (n int, said []string) {
		title, artist, album := words(x.Title), words(x.Artist), words(x.Album)
		for _, o := range options {
			top, w := 0, ""
			for _, c := range o {
				p := 0
				switch {
				case slices.Contains(artist, c.w):
					p = 40
				case slices.Contains(title, c.w):
					p = 38
				case slices.Contains(album, c.w):
					p = 20
				}
				if p -= 12 * c.slips; p > top {
					top, w = p, c.w
				}
			}
			if n += top; w != "" {
				said = append(said, w)
			}
		}
		return n + min(x.Plays, 50)/5, said
	}
	l = best(l, func(x Song) int { n, _ := read(x); return n }, limit)
	if len(l) == 0 {
		return []Song{}, "", nil
	}
	_, said := read(l[0])
	return l, strings.Join(said, " "), nil
}

// similar lists library words close to w, nearest first.
func (s *Store) similar(w string) ([]near, error) {
	r := []rune(w)
	allowed := min(1+len(r)/4, 3)
	if len(r) < 3 {
		allowed = 0
	}
	// People rarely get the first letter wrong; if they do, it is mostly swapped with the second.
	rows, err := s.r.Query("select w,uses from word where w>=? and w<? union all select w,uses from word where w>=? and w<?",
		string(r[:1]), string(r[0]+1), string(r[min(1, len(r)-1):][:1]), string(r[min(1, len(r)-1)]+1))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var l []near
	seen := map[string]bool{}
	for rows.Next() {
		var c near
		if err := rows.Scan(&c.w, &c.uses); err != nil {
			return nil, err
		}
		b := []rune(c.w)
		if d := len(b) - len(r); d > allowed || -d > allowed || seen[c.w] {
			continue
		}
		if c.slips = slips(r, b); c.slips <= allowed {
			seen[c.w] = true
			l = append(l, c)
		}
	}
	slices.SortFunc(l, func(a, b near) int {
		return cmp.Or(cmp.Compare(a.slips, b.slips), cmp.Compare(b.uses, a.uses), cmp.Compare(a.w, b.w))
	})
	return l[:min(len(l), 12)], rows.Err()
}

// slips counts wrong, missing, extra or swapped letters.
func slips(a, b []rune) int {
	p2, p := make([]int, len(b)+1), make([]int, len(b)+1)
	for j := range p {
		p[j] = j
	}
	for i := 1; i <= len(a); i++ {
		c := make([]int, len(b)+1)
		c[0] = i
		for j := 1; j <= len(b); j++ {
			d := 1
			if a[i-1] == b[j-1] {
				d = 0
			}
			c[j] = min(p[j]+1, c[j-1]+1, p[j-1]+d)
			if i > 1 && j > 1 && a[i-1] == b[j-2] && a[i-2] == b[j-1] {
				c[j] = min(c[j], p2[j-2]+1)
			}
		}
		p2, p = p, c
	}
	return p[len(b)]
}
