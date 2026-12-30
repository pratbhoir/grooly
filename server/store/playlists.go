package store

import (
	"database/sql"
	"slices"
	"strings"
	"time"
)

type Playlist struct {
	ID      int64  `json:"id,string"`
	Name    string `json:"name"`
	Updated int64  `json:"updated"`
	Songs   int    `json:"songs"`
	Covers  IDs    `json:"covers"`
	Pinned  bool   `json:"pinned"`
}

// Item is one place in a playlist. Song is empty while a requested song is not here yet.
type Item struct {
	ID     int64  `json:"id,string"`
	Song   *Song  `json:"song"`
	Title  string `json:"title"`
	Artist string `json:"artist"`
}

type Want struct {
	Title  string `json:"title"`
	Artist string `json:"artist"`
	Ms     int64  `json:"ms"`
	Song   int64  `json:"song,string"`

	// What a link says besides, which helps to find the right recording.
	Album string `json:"album,omitempty"`
	Video string `json:"video,omitempty"`
}

func (s *Store) Playlists(uid int64) ([]Playlist, error) {
	l, err := list(s.r, func(r *sql.Rows, p *Playlist) error { return r.Scan(&p.ID, &p.Name, &p.Updated, &p.Pinned, &p.Songs) },
		"select id,name,updated,pinned,(select count(*) from playlist_item where playlist_id=playlist.id) from playlist where user_id=? order by pinned desc,updated desc", uid)
	for i := range l {
		if err == nil {
			l[i].Covers, err = list(s.r, one[int64], "select s.album_id from playlist_item i join song s on s.id=i.song_id where i.playlist_id=? and "+can(uid)+" group by s.album_id order by min(i.pos) limit 4", l[i].ID)
		}
	}
	return l, err
}

func (s *Store) Playlist(uid, id int64) (p Playlist, items []Item, err error) {
	if err = s.r.QueryRow("select id,name,updated,pinned from playlist where id=? and user_id=?", id, uid).Scan(&p.ID, &p.Name, &p.Updated, &p.Pinned); err != nil {
		return p, nil, say(404, "This playlist is not here any more.")
	}
	type raw struct {
		Item
		song sql.NullInt64
	}
	l, err := list(s.r, func(r *sql.Rows, x *raw) error { return r.Scan(&x.ID, &x.song, &x.Title, &x.Artist) },
		"select id,song_id,title,artist from playlist_item where playlist_id=? order by pos,id", id)
	if err != nil {
		return
	}
	songs, err := s.songs(uid, "s.id in (select song_id from playlist_item where playlist_id=?)", id)
	if err != nil {
		return
	}
	by := map[int64]*Song{}
	for i := range songs {
		by[songs[i].ID] = &songs[i]
	}
	items, p.Covers = []Item{}, IDs{}
	for _, x := range l {
		if x.song.Valid {
			if x.Song = by[x.song.Int64]; x.Song == nil {
				continue
			}
			if a := x.Song.AlbumID; len(p.Covers) < 4 && x.Song.Playable && !slices.Contains(p.Covers, a) {
				p.Covers = append(p.Covers, a)
			}
		}
		items = append(items, x.Item)
	}
	p.Songs = len(items)
	return
}

func plName(n string) (string, error) {
	n = strings.TrimSpace(n)
	if r := []rune(n); len(r) == 0 || len(r) > 100 {
		return "", say(400, "Give the playlist a name of up to 100 letters.")
	}
	return n, nil
}

func (s *Store) NewPlaylist(uid int64, name string, want []Want) (id int64, err error) {
	if name, err = plName(name); err != nil {
		return
	}
	id = newID()
	err = s.tx(func(tx *sql.Tx) error { return s.newPlaylist(tx, uid, id, name, want) })
	return
}

func (s *Store) newPlaylist(tx *sql.Tx, uid, id int64, name string, want []Want) error {
	now := time.Now().UnixMilli()
	if _, err := tx.Exec("insert into playlist(id,user_id,name,created,updated) values(?,?,?,?,?)", id, uid, name, now, now); err != nil {
		return err
	}
	return addItems(tx, uid, id, want)
}

func addItems(tx *sql.Tx, uid, id int64, want []Want) error {
	var pos int
	if err := tx.QueryRow("select coalesce(max(pos),0) from playlist_item where playlist_id=?", id).Scan(&pos); err != nil {
		return err
	}
	if pos+len(want) > 10_000 {
		return say(400, "A playlist can hold 10,000 songs.")
	}
	for i, w := range want {
		var song any
		if w.Song != 0 {
			var ok bool
			if err := tx.QueryRow("select exists(select 1 from song s where s.id=? and "+can(uid)+")", w.Song).Scan(&ok); err != nil {
				return err
			}
			if !ok {
				continue
			}
			song = w.Song
		}
		if _, err := tx.Exec("insert into playlist_item(id,playlist_id,pos,song_id,title,artist,ms) values(?,?,?,?,?,?,?)", newID(), id, pos+i+1, song, w.Title, w.Artist, w.Ms); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) edit(uid, id int64, f func(*sql.Tx) error) error {
	return s.tx(func(tx *sql.Tx) error {
		r, err := tx.Exec("update playlist set updated=? where id=? and user_id=?", time.Now().UnixMilli(), id, uid)
		if err != nil {
			return err
		}
		if n, _ := r.RowsAffected(); n == 0 {
			return say(404, "This playlist is not here any more.")
		}
		return f(tx)
	})
}

func (s *Store) AddToPlaylist(uid, id int64, songs []int64) error {
	return s.edit(uid, id, func(tx *sql.Tx) error {
		var w []Want
		for _, x := range songs {
			if x != 0 {
				w = append(w, Want{Song: x})
			}
		}
		return addItems(tx, uid, id, w)
	})
}

func (s *Store) RenamePlaylist(uid, id int64, name string) error {
	name, err := plName(name)
	if err != nil {
		return err
	}
	return s.edit(uid, id, func(tx *sql.Tx) error {
		_, err := tx.Exec("update playlist set name=? where id=?", name, id)
		return err
	})
}

func (s *Store) PinPlaylist(uid, id int64, on bool) error {
	r, err := s.w.Exec("update playlist set pinned=? where id=? and user_id=?", on, id, uid)
	if err != nil {
		return err
	}
	if n, _ := r.RowsAffected(); n == 0 {
		return say(404, "This playlist is not here any more.")
	}
	return nil
}

func (s *Store) RemoveItem(uid, id, item int64) error {
	return s.edit(uid, id, func(tx *sql.Tx) error {
		_, err := tx.Exec("delete from playlist_item where id=? and playlist_id=?", item, id)
		return err
	})
}

// MoveItem puts an item before another, or last when before is 0.
func (s *Store) MoveItem(uid, id, item, before int64) error {
	return s.edit(uid, id, func(tx *sql.Tx) error {
		l, err := list(tx, one[int64], "select id from playlist_item where playlist_id=? order by pos,id", id)
		if err != nil {
			return err
		}
		at := slices.Index(l, item)
		if at < 0 || item == before {
			return nil
		}
		l = slices.Delete(l, at, at+1)
		to := slices.Index(l, before)
		if to < 0 {
			to = len(l)
		}
		for i, x := range slices.Insert(l, to, item) {
			if _, err := tx.Exec("update playlist_item set pos=? where id=?", i+1, x); err != nil {
				return err
			}
		}
		return nil
	})
}

func (s *Store) RemovePlaylist(uid, id int64) error {
	return s.edit(uid, id, func(tx *sql.Tx) error { _, err := tx.Exec("delete from playlist where id=?", id); return err })
}
