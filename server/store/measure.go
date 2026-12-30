package store

import (
	"database/sql"
	"encoding/json"
	"strconv"
)

// What ffmpeg heard in a file. Tags that already say how loud it is are kept.

type Unheard struct {
	ID, Ms, Mtime int64
	Path          string
}

const (
	heardIt    = 2
	notAudible = 3
)

// NextUnheard gives files that were not listened to yet: those people play come first.
func (s *Store) NextUnheard(n int, skip string) ([]Unheard, error) {
	return list(s.r, func(r *sql.Rows, u *Unheard) error { return r.Scan(&u.ID, &u.Path, &u.Ms, &u.Mtime) },
		`select f.id,f.path,s.ms,f.mtime from file f join song s on s.id=f.song_id where f.level=1 and f.missing=0 and f.id not in (select value from json_each(?))
		order by (select coalesce(max(last),0) from user_song where song_id=s.id) desc,f.id limit ?`, skip, n)
}

// Heard keeps what ffmpeg heard. Some files give a wrong length in their tags; ms is the real one.
func (s *Store) Heard(u Unheard, gain *float64, peak float64, head, tail, ms int64) error {
	r, err := s.w.Exec("update file set level=?,peak=case when gain is null then ? else peak end,gain=coalesce(gain,?),head=?,tail=? where id=? and mtime=?", heardIt, peak, gain, head, tail, u.ID, u.Mtime)
	if err != nil || ms <= 0 {
		return err
	}
	if n, _ := r.RowsAffected(); n == 0 {
		return nil // it changed meanwhile
	}
	_, err = s.w.Exec("update song set ms=? where id=(select song_id from file where id=?) and abs(ms-?)>1500", ms, u.ID, ms)
	return err
}

// Inaudible marks a file ffmpeg cannot read, so that it is not tried again until it changes.
func (s *Store) Inaudible(u Unheard) error {
	_, err := s.w.Exec("update file set level=? where id=? and mtime=?", notAudible, u.ID, u.Mtime)
	return err
}

// HeardAll counts files that were listened to, out of all there are.
func (s *Store) HeardAll() (done, all int, err error) {
	err = s.r.QueryRow("select count(case when level>=2 then 1 end),count(*) from file where missing=0").Scan(&done, &all)
	return
}

// Known is what players need to play a song evenly and without its silence.
type Known struct {
	Gain  *float64 `json:"gain,omitempty"`
	Album *float64 `json:"album,omitempty"`
	Peak  float64  `json:"peak,omitempty"`
	Head  int64    `json:"head,omitempty"`
	Tail  int64    `json:"tail,omitempty"`
}

// LevelsOf gives this for the songs it is known of, by their ID.
func (s *Store) LevelsOf(uid int64, ids []string) (map[string]Known, error) {
	b, _ := json.Marshal(ids)
	l, err := s.songs(uid, "s.id in (select cast(value as integer) from json_each(?)) and "+can(uid), string(b))
	out := map[string]Known{}
	for _, x := range l {
		if x.Gain != nil || x.AlbumGain != nil || x.Head > 0 || x.Tail > 0 {
			out[strconv.FormatInt(x.ID, 10)] = Known{x.Gain, x.AlbumGain, x.Peak, x.Head, x.Tail}
		}
	}
	return out, err
}
