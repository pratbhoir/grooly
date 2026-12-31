package store

import (
	"cmp"
	"database/sql"
	"encoding/json"
	"errors"
	"regexp"
	"slices"
	"strings"
	"time"
)

// ---------- Artists the owner joined or renamed

// The tags' own artists stay in credit, song.own_id, song.own_artist and album.own_id.
// What people see is worked out from them, so every join and every new name can be undone,
// and a scan keeps them.

func (s *Store) realArtist(id int64) int64 {
	to := id
	s.r.QueryRow("select to_id from artist_join where from_id=?", id).Scan(&to)
	return to
}

// settle works out a song's artists and how they are written.
func settle(tx *sql.Tx, song int64) error {
	type credited struct {
		to         int64
		own, shown string
	}
	l, err := list(tx, func(r *sql.Rows, c *credited) error { return r.Scan(&c.to, &c.own, &c.shown) },
		`select t.id,case when a.own='' then a.name else a.own end,t.name from credit c join artist a on a.id=c.artist_id
		left join artist_join j on j.from_id=a.id join artist t on t.id=coalesce(j.to_id,a.id) where c.song_id=?`, song)
	if err != nil {
		return err
	}
	var own string
	if err = tx.QueryRow("select own_artist from song where id=?", song).Scan(&own); err != nil {
		return err
	}
	if _, err = tx.Exec("delete from song_artist where song_id=?", song); err != nil {
		return err
	}
	slices.SortFunc(l, func(a, b credited) int { return cmp.Compare(len(b.own), len(a.own)) }) // "Ann Lee" before "Ann"
	text := own
	for _, c := range l {
		if _, err = tx.Exec("insert or ignore into song_artist(song_id,artist_id) values(?,?)", song, c.to); err != nil {
			return err
		}
		text = rewrite(text, c.own, c.shown)
	}
	find := text
	if norm(text) != norm(own) {
		find += " " + own // the old name still finds it
	}
	if _, err = tx.Exec("update song set artist=?1,artist_id=coalesce((select to_id from artist_join where from_id=own_id),own_id) where id=?2", text, song); err != nil {
		return err
	}
	_, err = tx.Exec("update find set artist=? where rowid=?", find, song)
	return err
}

// rewrite puts one artist's new name into a line such as "A feat. B".
func rewrite(text, own, shown string) string {
	if own == shown || own == "" {
		return text
	}
	if norm(text) == norm(own) {
		return shown
	}
	re, err := regexp.Compile(`(?i)(^|[^\p{L}\p{N}])` + regexp.QuoteMeta(own) + `($|[^\p{L}\p{N}])`)
	if err != nil {
		return text
	}
	if m := re.FindStringSubmatchIndex(text); m != nil {
		return text[:m[3]] + shown + text[m[4]:]
	}
	return text
}

// resettle does it for all songs and albums of some artists, named as in the tags.
func resettle(tx *sql.Tx, artists []int64) error {
	b, _ := json.Marshal(artists)
	songs, err := list(tx, one[int64], "select distinct song_id from credit where artist_id in (select value from json_each(?))", string(b))
	if err != nil {
		return err
	}
	for _, id := range songs {
		if err := settle(tx, id); err != nil {
			return err
		}
	}
	_, err = tx.Exec("update album set artist_id=coalesce((select to_id from artist_join where from_id=own_id),own_id) where own_id in (select value from json_each(?))", string(b))
	return err
}

func special(tx *sql.Tx, id int64) error {
	var key string
	if err := tx.QueryRow("select key from artist where id=?", id).Scan(&key); err != nil {
		return say(404, "One of these artists is not here any more.")
	}
	if key == various || key == "unknownartist" {
		return say(400, "“Various artists” and “Unknown artist” stand for many people, so they cannot be joined or renamed.")
	}
	return nil
}

func (s *Store) JoinArtists(to int64, from []int64) error {
	from = slices.DeleteFunc(slices.Compact(slices.Sorted(slices.Values(from))), func(id int64) bool { return id == to })
	if len(from) == 0 {
		return say(400, "Choose at least two artists.")
	}
	err := s.tx(func(tx *sql.Tx) error {
		for _, id := range append([]int64{to}, from...) {
			if err := special(tx, id); err != nil {
				return err
			}
			var there bool
			if err := tx.QueryRow("select exists(select 1 from song_artist where artist_id=?1) or exists(select 1 from album where artist_id=?1)", id).Scan(&there); err != nil {
				return err
			}
			if !there {
				return say(404, "One of these artists is not here any more.")
			}
		}
		moved := slices.Clone(from)
		for _, id := range from {
			before, err := list(tx, one[int64], "select from_id from artist_join where to_id=?", id)
			if err != nil {
				return err
			}
			moved = append(moved, before...)
			for _, q := range []string{
				"insert or ignore into user_artist(user_id,artist_id,liked) select user_id,?1,liked from user_artist where artist_id=?2",
				"update artist_join set to_id=?1 where to_id=?2",
				"insert into artist_join(from_id,to_id) values(?2,?1)",
				"delete from artist_art where artist_id=?1 and source='none' and exists(select 1 from artist_art where artist_id=?2 and source in ('owner','online'))",
				"insert or ignore into artist_art(artist_id,source,body,credit,link,at) select ?1,source,body,credit,link,at from artist_art where artist_id=?2 and source in ('owner','online')",
			} {
				if _, err := tx.Exec(q, to, id); err != nil {
					return err
				}
			}
		}
		return resettle(tx, moved)
	})
	if err != nil {
		return err
	}
	return s.finish1()
}

func (s *Store) finish1() error { s.auto.clear(); return s.finish() }

// SplitArtist gives an artist its own songs back.
func (s *Store) SplitArtist(from int64) error {
	err := s.tx(func(tx *sql.Tx) error {
		r, err := tx.Exec("delete from artist_join where from_id=?", from)
		if err != nil {
			return err
		}
		if n, _ := r.RowsAffected(); n == 0 {
			return say(404, "This artist is not joined to another.")
		}
		return resettle(tx, []int64{from})
	})
	if err != nil {
		return err
	}
	return s.finish1()
}

func (s *Store) ArtistJoins() ([]Joined, error) {
	return list(s.r, func(r *sql.Rows, j *Joined) error { return r.Scan(&j.ID, &j.Name, &j.Songs, &j.To, &j.Into) },
		`select a.id,a.name,(select count(*) from credit where artist_id=a.id),b.id,b.name from artist_join j
		join artist a on a.id=j.from_id join artist b on b.id=j.to_id order by b.name collate nocase,a.name collate nocase`)
}

// RenameArtist shows another name. An empty one brings back the name from the files.
func (s *Store) RenameArtist(id int64, name string) error {
	id = s.realArtist(id)
	name = strings.Join(strings.Fields(name), " ")
	if len([]rune(name)) > 200 {
		return say(400, "This name is too long.")
	}
	err := s.tx(func(tx *sql.Tx) error {
		if err := special(tx, id); err != nil {
			return err
		}
		var now, own string
		if err := tx.QueryRow("select name,own from artist where id=?", id).Scan(&now, &own); err != nil {
			return err
		}
		own = cmp.Or(own, now)
		name := cmp.Or(name, own)
		if norm(name) == "" {
			return say(400, "A name needs at least one letter or number.")
		}
		if norm(name) != norm(own) {
			var other string
			err := tx.QueryRow("select ar.name from artist ar where ar.id<>? and (ar.key=? or ar.name=? collate nocase) and exists(select 1 from song_artist where artist_id=ar.id)", id, norm(name), name).Scan(&other)
			if err == nil {
				return say(409, "There is already an artist called %s. Join the two instead.", other)
			}
			if !errors.Is(err, sql.ErrNoRows) {
				return err
			}
		}
		if name == own {
			own = ""
		}
		if _, err := tx.Exec("update artist set name=?,own=? where id=?", name, own, id); err != nil {
			return err
		}
		all, err := list(tx, one[int64], "select from_id from artist_join where to_id=?", id)
		if err != nil {
			return err
		}
		return resettle(tx, append(all, id))
	})
	if err != nil {
		return err
	}
	return s.finish1()
}

func (s *Store) LikeArtist(uid, id int64, on bool, now int64) (err error) {
	defer s.auto.clear() // they have a list of their own
	id = s.realArtist(id)
	l, err := s.artists(uid, "ar.id=? group by ar.id", id)
	if err != nil {
		return
	}
	if len(l) == 0 {
		return say(404, "This artist is not here any more.")
	}
	if on {
		_, err = s.w.Exec("insert into user_artist(user_id,artist_id,liked) values(?,?,?) on conflict do nothing", uid, id, now)
	} else {
		_, err = s.w.Exec("delete from user_artist where user_id=? and artist_id=?", uid, id)
	}
	return
}

// ---------- Artists that look like one

// sortedName ignores the order of the words, "The", accents, and web addresses.
func sortedName(n string) string {
	ws := strings.FieldsFunc(strings.ToLower(PlainName(n)), func(r rune) bool { return norm(string(r)) == "" })
	out := []string{}
	for _, w := range ws {
		if w = Norm(w); w != "" && w != "the" && w != "and" {
			out = append(out, w)
		}
	}
	slices.Sort(out)
	return strings.Join(out, " ")
}

func (s *Store) SameArtists(uid int64) ([][]Artist, error) {
	all, err := s.artists(uid, "ar.key not in ('"+various+"','unknownartist') group by ar.id order by ar.id")
	if err != nil {
		return nil, err
	}
	apart := map[[2]int64]bool{}
	l, err := list(s.r, func(r *sql.Rows, p *[2]int64) error { return r.Scan(&p[0], &p[1]) }, "select a_id,b_id from artist_apart")
	if err != nil {
		return nil, err
	}
	for _, p := range l {
		apart[p] = true
	}
	plain := make([]string, len(all))
	near := map[string][]int{}
	for i, a := range all {
		plain[i] = Norm(PlainName(a.Name))
		if k := sortedName(a.Name); k != "" {
			near["="+k] = append(near["="+k], i)
		}
		if r := []rune(plain[i]); len(r) > 1 { // one wrong letter, but not both at the start and at the end
			near["<"+string(r[:2])] = append(near["<"+string(r[:2])], i)
			near[">"+string(r[len(r)-2:])] = append(near[">"+string(r[len(r)-2:])], i)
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
	for k, l := range near {
		for n, i := range l {
			for _, j := range l[n+1:] {
				if (k[0] == '=' || Alike(plain[i], plain[j])) && !apart[[2]int64{min(all[i].ID, all[j].ID), max(all[i].ID, all[j].ID)}] {
					root[find(j)] = find(i)
				}
			}
		}
	}
	groups := map[int][]Artist{}
	for i, a := range all {
		groups[find(i)] = append(groups[find(i)], a)
	}
	out := [][]Artist{}
	for _, g := range groups {
		if len(g) > 1 {
			slices.SortFunc(g, func(a, b Artist) int { return cmp.Or(b.Songs-a.Songs, cmp.Compare(a.ID, b.ID)) })
			out = append(out, g)
		}
	}
	slices.SortFunc(out, func(a, b []Artist) int {
		return cmp.Or(strings.Compare(strings.ToLower(a[0].Name), strings.ToLower(b[0].Name)), cmp.Compare(a[0].ID, b[0].ID))
	})
	return out, nil
}

func (s *Store) KeepArtistsApart(ids []int64) error { return s.keepApart("artist_apart", ids) }

// near lists artists heard in the same sittings: plays with less than half an hour between them.
func (s *Store) near(uid, id int64, limit int) ([]Artist, error) {
	type heard struct{ at, artist int64 }
	l, err := list(s.r, func(r *sql.Rows, h *heard) error { return r.Scan(&h.at, &h.artist) },
		"select p.at,s.artist_id from play p join song s on s.id=p.song_id where p.user_id=? and p.counted=1 and p.at>? order by p.at", uid, time.Now().AddDate(-1, 0, 0).UnixMilli())
	if err != nil {
		return nil, err
	}
	times, sitting := map[int64]int{}, map[int64]bool{}
	count := func() {
		if sitting[id] {
			for a := range sitting {
				times[a]++
			}
		}
		clear(sitting)
	}
	for i, h := range l {
		if i > 0 && h.at-l[i-1].at > 30*60_000 {
			count()
		}
		sitting[h.artist] = true
	}
	count()
	delete(times, id)
	ids := []int64{}
	for a, n := range times {
		if n > 1 {
			ids = append(ids, a)
		}
	}
	slices.SortFunc(ids, func(a, b int64) int { return cmp.Or(times[b]-times[a], cmp.Compare(a, b)) })
	b, _ := json.Marshal(ids)
	out, err := s.artists(uid, "ar.key<>'"+various+"' and ar.id in (select value from json_each(?)) group by ar.id", string(b))
	slices.SortFunc(out, func(a, b Artist) int { return slices.Index(ids, a.ID) - slices.Index(ids, b.ID) })
	return out[:min(limit, len(out))], err
}

// ---------- Pictures of artists

const pictured = "coalesce((select at from artist_art where artist_id=ar.id and source in ('owner','online')),0)"

// Photo is like Art, with the photographer and licence of a picture found online.
type Photo struct {
	Art
	Credit, Link string
}

func (s *Store) photo(artist int64) (credit, link string, err error) {
	err = s.r.QueryRow("select credit,link from artist_art where artist_id=? and source='online'", artist).Scan(&credit, &link)
	if errors.Is(err, sql.ErrNoRows) {
		err = nil
	}
	return
}

func (s *Store) Photo(uid, artist int64) (p Photo, err error) {
	artist = s.realArtist(artist)
	err = s.r.QueryRow("select source,body,at from artist_art a where artist_id=? and source in ('owner','online') and exists(select 1 from song_artist sa join song s on s.id=sa.song_id where sa.artist_id=a.artist_id and "+can(uid)+")", artist).Scan(&p.Source, &p.Body, &p.At)
	if errors.Is(err, sql.ErrNoRows) {
		err = say(404, "This artist has no picture.")
	}
	return
}

func (s *Store) SavePhoto(artist int64, p Photo) error {
	if p.Body == nil {
		p.Body = []byte{}
	}
	keep := ""
	if p.Source == "none" || p.Source == "online" {
		keep = " where artist_art.source not in ('owner','off')"
	}
	_, err := s.w.Exec("insert into artist_art(artist_id,source,body,credit,link,at) values(?,?,?,?,?,?) on conflict(artist_id) do update set source=excluded.source,body=excluded.body,credit=excluded.credit,link=excluded.link,at=excluded.at"+keep, s.realArtist(artist), p.Source, p.Body, p.Credit, p.Link, p.At)
	return err
}

// ChosenPhoto saves what the owner picked, also one found online, over everything else.
func (s *Store) ChosenPhoto(artist int64, p Photo) error {
	if _, err := s.w.Exec("delete from artist_art where artist_id=?", s.realArtist(artist)); err != nil {
		return err
	}
	return s.SavePhoto(artist, p)
}

// Faceless lists artists that were not looked for online, or without result before a time. Those with most songs come first.
func (s *Store) Faceless(before int64) ([]Artist, error) {
	return s.artists(0, "ar.key not in ('"+various+"','unknownartist') and ar.id not in (select artist_id from artist_art where source<>'none' or at>=?) group by ar.id order by n desc,ar.id", before)
}

func (s *Store) PicturedArtists(source string, limit int) ([]Artist, error) {
	return s.artists(0, "ar.id in (select artist_id from artist_art where source=?) group by ar.id order by (select at from artist_art where artist_id=ar.id) desc,ar.id limit ?", source, limit)
}
