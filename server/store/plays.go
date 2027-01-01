package store

import (
	"cmp"
	"database/sql"
	"slices"
	"time"
)

// Counts says whether a play was long enough: half the song or 4 minutes.
func Counts(heard, length int64) bool { return heard > 0 && heard >= min(max(length, 2)/2, 240_000) }

// Played keeps one play, and what it was started from when that is known.
func (s *Store) Played(uid, song, at, heard int64, device string, from ...Source) error {
	x, err := s.Song(uid, song)
	if err != nil {
		return err
	}
	if x.Ms > 0 {
		heard = min(heard, x.Ms)
	}
	heard = max(heard, 0)
	counted := Counts(heard, x.Ms)
	if counted {
		defer s.auto.played(uid)
	}
	return s.tx(func(tx *sql.Tx) error {
		made, err := tx.Exec("insert into play(user_id,song_id,at,ms,counted,device) values(?,?,?,?,?,?)", uid, song, at, heard, counted, device)
		if err != nil || !counted {
			return err
		}
		if len(from) > 0 && from[0].known() {
			id, err := made.LastInsertId()
			if err != nil {
				return err
			}
			if _, err = tx.Exec("insert into play_from(play_id,kind,ref) values(?,?,?)", id, from[0].Kind, from[0].ID); err != nil {
				return err
			}
		}
		_, err = tx.Exec("insert into user_song(user_id,song_id,plays,last) values(?,?,1,?) on conflict do update set plays=plays+1,last=max(last,excluded.last)", uid, song, at)
		return err
	})
}

type Heard struct {
	ID     int64  `json:"id,string"`
	At     int64  `json:"at"`
	Device string `json:"device"`
	Song   Song   `json:"song"`
}

func (s *Store) History(uid, before int64, q string, limit int) ([]Heard, error) {
	args := []any{uid, before}
	where := "p.user_id=? and p.at<? and p.counted=1"
	if q != "" {
		where += ` and (s.title like ? escape '\' or s.artist like ? escape '\')`
		args = append(args, "%"+like(q)+"%", "%"+like(q)+"%")
	}
	return list(s.r, func(r *sql.Rows, h *Heard) error {
		return r.Scan(append([]any{&h.ID, &h.At, &h.Device}, h.Song.into()...)...)
	}, "select p.id,p.at,p.device,"+cols(uid)+" from play p join song s on s.id=p.song_id"+from(uid)+"where "+where+" order by p.at desc,p.id desc limit ?", append(args, limit)...)
}

// Forget removes one play, or everything when id is 0. Favourites stay.
func (s *Store) Forget(uid, id int64) error {
	defer s.auto.clear()
	return s.tx(func(tx *sql.Tx) error {
		if id == 0 {
			if _, err := tx.Exec("delete from play where user_id=?", uid); err != nil {
				return err
			}
			_, err := tx.Exec("update user_song set plays=0,last=0 where user_id=?", uid)
			return err
		}
		var song int64
		if err := tx.QueryRow("select song_id from play where id=? and user_id=?", id, uid).Scan(&song); err != nil {
			return say(404, "This play is already gone.")
		}
		if _, err := tx.Exec("delete from play where id=?", id); err != nil {
			return err
		}
		_, err := tx.Exec(`update user_song set plays=(select count(*) from play p where p.user_id=user_song.user_id and p.song_id=user_song.song_id and p.counted=1),
			last=(select coalesce(max(at),0) from play p where p.user_id=user_song.user_id and p.song_id=user_song.song_id and p.counted=1) where user_id=? and song_id=?`, uid, song)
		return err
	})
}

type Bucket struct {
	At int64 `json:"at"`
	Ms int64 `json:"ms"`
}

type Top struct {
	ID      int64  `json:"id,string"`
	Name    string `json:"name"`
	Sub     string `json:"sub"`
	Cover   int64  `json:"cover,string"`
	Picture int64  `json:"picture,omitempty"` // of an artist
	Plays   int    `json:"plays"`
	Ms      int64  `json:"ms"`
	Was     int    `json:"was"` // place in the period before; 0 = not there
}

type Stats struct {
	Ms      int64    `json:"ms"`
	Before  int64    `json:"before"` // time in the period before
	Compare bool     `json:"compare"`
	Plays   int      `json:"plays"`
	Songs   int      `json:"songs"`
	New     int      `json:"new"` // songs heard for the first time
	Unit    string   `json:"unit"`
	Buckets []Bucket `json:"buckets"`
	TopS    []Top    `json:"topSongs"`
	TopA    []Top    `json:"topArtists"`
	TopL    []Top    `json:"topAlbums"`
}

type playRow struct {
	at, ms, song, artist, album int64
	counted                     bool
	title, by, name             string
}

// Stats covers "week", "month", "year" or "all", in the person's own time zone.
func (s *Store) Stats(uid int64, period string, now time.Time) (st Stats, err error) {
	y, m, d := now.Date()
	day := time.Date(y, m, d, 0, 0, 0, 0, now.Location())
	var start, prev time.Time
	next := func(t time.Time) time.Time { return t.AddDate(0, 0, 1) }
	st.Unit = "day"
	switch period {
	case "week":
		start, prev = day.AddDate(0, 0, -6), day.AddDate(0, 0, -13)
	case "month":
		start, prev = day.AddDate(0, 0, -29), day.AddDate(0, 0, -59)
	case "year":
		start = time.Date(y, m-11, 1, 0, 0, 0, 0, now.Location())
		prev = start.AddDate(-1, 0, 0)
		next, st.Unit = func(t time.Time) time.Time { return t.AddDate(0, 1, 0) }, "month"
	default:
		var first sql.NullInt64
		if err = s.r.QueryRow("select min(at) from play where user_id=?", uid).Scan(&first); err != nil {
			return
		}
		f := now
		if first.Valid {
			f = time.UnixMilli(first.Int64).In(now.Location())
		}
		if f.Year() >= y-1 {
			start = time.Date(f.Year(), f.Month(), 1, 0, 0, 0, 0, now.Location())
			next, st.Unit = func(t time.Time) time.Time { return t.AddDate(0, 1, 0) }, "month"
		} else {
			start = time.Date(f.Year(), 1, 1, 0, 0, 0, 0, now.Location())
			next, st.Unit = func(t time.Time) time.Time { return t.AddDate(1, 0, 0) }, "year"
		}
		prev = start
	}
	rows, err := list(s.r, func(r *sql.Rows, p *playRow) error {
		return r.Scan(&p.at, &p.ms, &p.counted, &p.song, &p.title, &p.artist, &p.by, &p.album, &p.name)
	}, `select p.at,p.ms,p.counted,s.id,s.title,s.artist_id,ar.name,s.album_id,al.name from play p join song s on s.id=p.song_id
		join artist ar on ar.id=s.artist_id join album al on al.id=s.album_id where p.user_id=? and p.at>=? and p.at<=? order by p.at`, uid, prev.UnixMilli(), now.UnixMilli())
	if err != nil {
		return
	}
	cut, _ := slices.BinarySearchFunc(rows, start.UnixMilli(), func(p playRow, t int64) int { return cmp.Compare(p.at, t) })
	old, cur := rows[:cut], rows[cut:]
	for _, p := range old {
		st.Before += p.ms
	}
	st.Compare = len(old) > 0
	seen := map[int64]bool{}
	i := 0
	for t := start; !t.After(now); {
		n, b := next(t), Bucket{At: t.UnixMilli()}
		for ; i < len(cur) && cur[i].at < n.UnixMilli(); i++ {
			p := cur[i]
			b.Ms += p.ms
			st.Ms += p.ms
			if p.counted {
				st.Plays++
				seen[p.song] = true
			}
		}
		st.Buckets = append(st.Buckets, b)
		t = n
	}
	st.Songs = len(seen)
	if err = s.r.QueryRow("select count(*) from (select song_id from play where user_id=? and counted=1 group by song_id having min(at)>=?)", uid, start.UnixMilli()).Scan(&st.New); err != nil {
		return
	}
	st.TopS = top(cur, old, func(p playRow) Top { return Top{ID: p.song, Name: p.title, Sub: p.by, Cover: p.album} })
	st.TopA = top(cur, old, func(p playRow) Top { return Top{ID: p.artist, Name: p.by, Cover: p.album} })
	pics, err := list(s.r, func(r *sql.Rows, x *[2]int64) error { return r.Scan(&x[0], &x[1]) }, "select artist_id,at from artist_art where source in ('owner','online')")
	if err != nil {
		return
	}
	for _, x := range pics {
		for i := range st.TopA {
			if st.TopA[i].ID == x[0] {
				st.TopA[i].Picture = x[1]
			}
		}
	}
	st.TopL = top(cur, old, func(p playRow) Top { return Top{ID: p.album, Name: p.name, Sub: p.by, Cover: p.album} })
	return
}

func top(cur, old []playRow, of func(playRow) Top) []Top {
	rank := func(l []playRow) []Top {
		m := map[int64]*Top{}
		for _, p := range l {
			if !p.counted {
				continue
			}
			t := of(p)
			if m[t.ID] == nil {
				m[t.ID] = &t
			}
			m[t.ID].Plays++
			m[t.ID].Ms += p.ms
		}
		out := []Top{}
		for _, t := range m {
			out = append(out, *t)
		}
		slices.SortFunc(out, func(a, b Top) int {
			return cmp.Or(cmp.Compare(b.Plays, a.Plays), cmp.Compare(b.Ms, a.Ms), cmp.Compare(a.Name, b.Name), cmp.Compare(a.ID, b.ID))
		})
		return out
	}
	was := map[int64]int{}
	for i, t := range rank(old) {
		was[t.ID] = i + 1
	}
	l := rank(cur)
	l = l[:min(len(l), 50)]
	for i := range l {
		l[i].Was = was[l[i].ID]
	}
	return l
}
