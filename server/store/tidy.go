package store

import (
	"cmp"
	"database/sql"
	"errors"
	"regexp"
	"slices"
	"strings"
	"unicode"

	unorm "golang.org/x/text/unicode/norm"
)

// ---------- Albums the owner joined

// A join never touches files. album_join sends new songs of the old album to the new
// one, and album_move remembers each song's own album, so a scan keeps the join and
// splitting brings everything back.

// real follows a join, so old links and downloads keep working.
func (s *Store) real(album int64) int64 {
	to := album
	s.r.QueryRow("select to_id from album_join where from_id=?", album).Scan(&to)
	return to
}

// joined gives the album a song belongs to when its tags say album.
func joined(tx *sql.Tx, album, song int64) (int64, error) {
	var from, to int64
	var a, b string
	err := tx.QueryRow("select from_id,to_id,x.name,y.name from album_move join album x on x.id=from_id join album y on y.id=? where song_id=?", album, song).Scan(&from, &to, &a, &b)
	if err == nil {
		if from == album || norm(a) == norm(b) {
			return to, nil
		}
		_, err = tx.Exec("delete from album_move where song_id=?", song) // its tags name another album now
	}
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return 0, err
	}
	err = tx.QueryRow("select to_id from album_join where from_id=?", album).Scan(&to)
	if errors.Is(err, sql.ErrNoRows) {
		return album, nil
	}
	return to, err
}

func (s *Store) JoinAlbums(to int64, from []int64) error {
	from = slices.DeleteFunc(slices.Compact(slices.Sorted(slices.Values(from))), func(id int64) bool { return id == to })
	if len(from) == 0 {
		return say(400, "Choose at least two albums.")
	}
	err := s.tx(func(tx *sql.Tx) error {
		for _, id := range append([]int64{to}, from...) {
			var n int
			if err := tx.QueryRow("select count(*) from song where album_id=?", id).Scan(&n); err != nil {
				return err
			}
			if n == 0 {
				return say(404, "One of these albums is not here any more.")
			}
		}
		for _, id := range from {
			for _, q := range []string{
				"insert or ignore into user_album(user_id,album_id,liked) select user_id,?1,liked from user_album where album_id=?2",
				"insert or ignore into album_move(song_id,from_id,to_id) select id,?2,?1 from song where album_id=?2",
				"update album_move set to_id=?1 where to_id=?2",
				"update album_join set to_id=?1 where to_id=?2",
				"insert into album_join(from_id,to_id) values(?2,?1)",
				"update song set album_id=?1 where album_id=?2",
				"update album set year=(select year from album where id=?2) where id=?1 and year=0",
				"delete from art where album_id=?1 and source='none' and exists(select 1 from art where album_id=?2 and source<>'none')",
				"insert or ignore into art(album_id,source,body,at) select ?1,source,body,at from art where album_id=?2 and source<>'off'",
			} {
				if _, err := tx.Exec(q, to, id); err != nil {
					return err
				}
			}
		}
		return nil
	})
	if err != nil {
		return err
	}
	s.auto.clear()
	return s.finish()
}

// SplitAlbum gives an album its own songs back.
func (s *Store) SplitAlbum(from int64) error {
	err := s.tx(func(tx *sql.Tx) error {
		r, err := tx.Exec("delete from album_join where from_id=?", from)
		if err != nil {
			return err
		}
		if n, _ := r.RowsAffected(); n == 0 {
			return say(404, "This album is not joined to another.")
		}
		if _, err = tx.Exec("update song set album_id=?1 where id in (select song_id from album_move where from_id=?1)", from); err != nil {
			return err
		}
		_, err = tx.Exec("delete from album_move where from_id=?", from)
		return err
	})
	if err != nil {
		return err
	}
	s.auto.clear()
	return s.finish()
}

type Joined struct {
	ID    int64  `json:"id,string"`
	Name  string `json:"name"`
	Songs int    `json:"songs"`
	To    int64  `json:"to,string"`
	Into  string `json:"into"`
}

func (s *Store) Joins() ([]Joined, error) {
	return list(s.r, func(r *sql.Rows, j *Joined) error { return r.Scan(&j.ID, &j.Name, &j.Songs, &j.To, &j.Into) },
		`select a.id,a.name,(select count(*) from album_move where from_id=a.id),b.id,b.name from album_join j
		join album a on a.id=j.from_id join album b on b.id=j.to_id order by b.name collate nocase,a.name collate nocase`)
}

// once leaves out a second copy of a song that both joined albums had. Only this page
// hides it: search, playlists and history still know both.
func (s *Store) once(album int64, l []Song) ([]Song, error) {
	type origin struct{ song, from int64 }
	moved, err := list(s.r, func(r *sql.Rows, o *origin) error { return r.Scan(&o.song, &o.from) }, "select song_id,from_id from album_move where to_id=?", album)
	if err != nil || len(moved) == 0 {
		return l, err
	}
	from := map[int64]int64{}
	for _, o := range moved {
		from[o.song] = o.from
	}
	out := l[:0]
	for _, x := range l {
		i := slices.IndexFunc(out, func(y Song) bool {
			return from[x.ID] != from[y.ID] && x.ArtistID == y.ArtistID && max(x.Ms-y.Ms, y.Ms-x.Ms) <= 3000 && norm(x.Title) == norm(y.Title)
		})
		if i < 0 {
			out = append(out, x)
		} else if x.Playable && !out[i].Playable || x.Playable == out[i].Playable && x.Liked && !out[i].Liked {
			out[i] = x
		}
	}
	return out, nil
}

// ---------- Albums that look like one

var (
	aside = regexp.MustCompile(`\([^()]*\)|\[[^\[\]]*\]|\{[^{}]*\}`)
	site  = regexp.MustCompile(`(?i)(https?://)?(www\.\S+|\S+\.(com|net|org|info|pk|in|co|me|fm|ws|biz)\b\S*)`)
	discs = regexp.MustCompile(`(?i)[\s,:-]*\b(cd|disc|disk)\s*\d+\s*$`)
)

// PlainName is an album's name without remarks such as (Deluxe Edition), web addresses and disc numbers.
func PlainName(n string) string {
	x := aside.ReplaceAllString(site.ReplaceAllString(n, " "), " ")
	x = discs.ReplaceAllString(x, "")
	x = strings.Trim(strings.Join(strings.Fields(x), " "), " -_.,:;~|")
	return cmp.Or(x, strings.TrimSpace(n))
}

func digits(s string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsDigit(r) {
			return r
		}
		return -1
	}, s)
}

// Alike forgives one letter in longer names, but never a number: volumes 1 and 2 are two albums.
func Alike(a, b string) bool {
	if a == b {
		return a != ""
	}
	x, y := []rune(a), []rune(b)
	if len(x) > len(y) {
		x, y = y, x
	}
	if len(x) < 8 || len(y)-len(x) > 1 || digits(a) != digits(b) {
		return false
	}
	i := 0
	for i < len(x) && x[i] == y[i] {
		i++
	}
	if len(x) == len(y) {
		return slices.Equal(x[i+1:], y[i+1:])
	}
	return slices.Equal(x[i:], y[i+1:])
}

const various = "variousartists"

// SplitAlbums finds groups that may be one album. The owner decides.
func (s *Store) SplitAlbums(uid int64) ([][]Album, error) {
	all, err := s.albums(uid, "1 order by al.id")
	if err != nil {
		return nil, err
	}
	type pair struct{ a, b int64 }
	apart := map[pair]bool{}
	l, err := list(s.r, func(r *sql.Rows, p *pair) error { return r.Scan(&p.a, &p.b) }, "select a_id,b_id from album_apart")
	if err != nil {
		return nil, err
	}
	for _, p := range l {
		apart[p] = true
	}
	type entry struct{ name, artist string }
	of := make([]entry, len(all))
	near := map[string][]int{} // only albums sharing the first three letters are compared
	for i, a := range all {
		of[i] = entry{norm(PlainName(a.Name)), norm(a.Artist)}
		if r := []rune(of[i].name); len(r) > 0 {
			k := string(r[:min(len(r), 3)])
			near[k] = append(near[k], i)
		}
	}
	root := make([]int, len(all))
	for i := range root {
		root[i] = i
	}
	find := func(i int) int {
		for root[i] != i {
			i = root[i]
		}
		return i
	}
	for _, l := range near {
		for n, i := range l {
			for _, j := range l[n+1:] {
				a, b := of[i], of[j]
				who := a.artist == b.artist || a.artist == various || b.artist == various ||
					len(a.artist) > 3 && strings.Contains(b.artist, a.artist) || len(b.artist) > 3 && strings.Contains(a.artist, b.artist)
				if who && Alike(a.name, b.name) && !apart[pair{all[i].ID, all[j].ID}] {
					root[find(j)] = find(i)
				}
			}
		}
	}
	groups := map[int][]Album{}
	for i, a := range all {
		groups[find(i)] = append(groups[find(i)], a)
	}
	out := [][]Album{}
	for _, g := range groups {
		if len(g) > 1 {
			slices.SortFunc(g, func(a, b Album) int { return cmp.Or(b.Songs-a.Songs, cmp.Compare(a.ID, b.ID)) })
			out = append(out, g)
		}
	}
	slices.SortFunc(out, func(a, b []Album) int {
		return cmp.Or(strings.Compare(strings.ToLower(a[0].Name), strings.ToLower(b[0].Name)), cmp.Compare(a[0].ID, b[0].ID))
	})
	return out, nil
}

// KeepApart stops a group from being suggested again.
func (s *Store) KeepApart(ids []int64) error { return s.keepApart("album_apart", ids) }

func (s *Store) keepApart(table string, ids []int64) error {
	ids = slices.Compact(slices.Sorted(slices.Values(ids)))
	if len(ids) > 200 {
		return say(400, "These are too many at once.")
	}
	return s.tx(func(tx *sql.Tx) error {
		for i, a := range ids {
			for _, b := range ids[i+1:] {
				if _, err := tx.Exec("insert or ignore into "+table+"(a_id,b_id) values(?,?)", a, b); err != nil {
					return err
				}
			}
		}
		return nil
	})
}

// ---------- Covers that are not in the files

// Art is a cover the owner chose ("owner"), one found online ("online"), a search
// without result ("none"), or the owner's wish to have none from outside ("off").
type Art struct {
	Source string
	Body   []byte
	At     int64
}

func (s *Store) Art(album int64) (a Art, err error) { // without the picture
	err = s.r.QueryRow("select source,at from art where album_id=?", s.real(album)).Scan(&a.Source, &a.At)
	if errors.Is(err, sql.ErrNoRows) {
		err = nil
	}
	return
}

func (s *Store) ArtBody(album int64) (b []byte, err error) {
	err = s.r.QueryRow("select body from art where album_id=?", s.real(album)).Scan(&b)
	return
}

// Pictured lists albums by where their cover came from, newest first.
func (s *Store) Pictured(source string, limit int) ([]Album, error) {
	return s.albums(0, "al.id in (select album_id from art where source=?) order by (select at from art where album_id=al.id) desc,al.id limit ?", source, limit)
}

func (s *Store) SaveArt(album int64, a Art) error {
	if a.Body == nil {
		a.Body = []byte{}
	}
	keep := ""
	if a.Source == "none" || a.Source == "online" { // the owner may have chosen while Grooly was looking
		keep = " where art.source not in ('owner','off')"
	}
	_, err := s.w.Exec("insert into art(album_id,source,body,at) values(?,?,?,?) on conflict(album_id) do update set source=excluded.source,body=excluded.body,at=excluded.at"+keep, s.real(album), a.Source, a.Body, a.At)
	return err
}

// Artless lists albums that were not looked for online, or without result before a time.
func (s *Store) Artless(before int64) ([]Album, error) {
	return s.albums(0, "al.id not in (select album_id from art where source<>'none' or at>=?) order by al.name collate nocase,al.id", before)
}

// Norm is a name without case, accents, spaces and signs, for comparing with names from elsewhere.
func Norm(s string) string {
	return norm(strings.Map(func(r rune) rune {
		if r >= 0x300 && r < 0x370 { // accents only: Indian vowel signs are marks too, and matter
			return -1
		}
		return r
	}, unorm.NFD.String(strings.ReplaceAll(s, "&", " and "))))
}

func decomposed(s string) string { return unorm.NFD.String(s) }
