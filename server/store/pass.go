package store

// What the owner does not want to go through: matches passed over, problems that do not matter,
// and folders that are never looked up. All of it can be brought back.

import (
	"database/sql"
	"encoding/json"
	"path/filepath"
	"slices"
	"strings"
)

const farOff = 20000 // a match this many ms longer or shorter is probably another recording

// unlikely says if every answer has a length, and none comes near the file's.
func unlikely(ms int64, l []Found) bool {
	if ms <= 0 || len(l) == 0 {
		return false
	}
	return !slices.ContainsFunc(l, func(f Found) bool { return f.Ms <= 0 || f.Off >= -farOff && f.Off <= farOff })
}

func idList(ids []int64) string {
	if ids == nil {
		ids = []int64{}
	}
	b, _ := json.Marshal(ids)
	return string(b)
}

// Pass takes songs out of the review: skipped, or never to be suggested again. What was found is kept.
// It returns the songs it changed, so exactly those can be brought back.
func (s *Store) Pass(ids []int64, never bool) ([]int64, error) {
	state, where := Skipped, " and state in ('check','sure','none')"
	if never {
		state, where = Never, " and state<>'never'"
	}
	return list(s.w, one[int64], `update match set was=case when state in ('skipped','never') then was else state end, state=?1
		where song_id in (select value from json_each(?2))`+where+" returning song_id", state, idList(ids))
}

// BringBack puts passed songs back where they were.
func (s *Store) BringBack(ids []int64) ([]int64, error) {
	return list(s.w, one[int64], `update match set state=case when was<>'' then was when json_array_length(data)>0 then 'check' else 'none' end, was=''
		where song_id in (select value from json_each(?)) and state in ('skipped','never') returning song_id`, idList(ids))
}

// NewsSince says if something to review was found after a moment.
func (s *Store) NewsSince(at int64) (yes bool, err error) {
	err = s.r.QueryRow(`select exists(select 1 from match m where m.state in ('check','sure') and m.at>? and exists(select 1 from file f where f.song_id=m.song_id and f.missing=0))`, at).Scan(&yes)
	return
}

type Passable struct {
	Song     int64  `json:"id,string"`
	State    string `json:"state"`
	Unlikely bool   `json:"unlikely"`
	Folder   string `json:"folder"`
}

// Passables lists every song in the review with what it could be passed over for.
func (s *Store) Passables() ([]Passable, error) {
	var bad error
	l, err := list(s.r, func(r *sql.Rows, p *Passable) error {
		var data string
		var ms int64
		if err := r.Scan(&p.Song, &p.State, &data, &ms, &p.Folder); err != nil {
			return err
		}
		p.Folder = filepath.Dir(p.Folder)
		var found []Found
		if err := json.Unmarshal([]byte(data), &found); err != nil {
			bad = err
		}
		p.Unlikely = p.State != None && unlikely(ms, found)
		return nil
	}, `select s.id,m.state,m.data,s.ms,f.path from match m join song s on s.id=m.song_id
		join file f on f.id=(select f.id from file f where f.song_id=s.id and f.missing=0 order by `+finest+` limit 1) where m.state in ('check','sure','none') order by f.path`)
	if err == nil {
		err = bad
	}
	return l, err
}

// ---------- Folders that are not looked up

// wanted is true for a song with a file outside every quiet folder.
const wanted = `exists(select 1 from file f where f.song_id=s.id and f.missing=0 and not exists(select 1 from quiet_folder q where substr(f.path,1,length(q.path))=q.path))`

func under(dir string) string { return strings.TrimRight(dir, `/\`) + string(filepath.Separator) }

func (s *Store) QuietFolders() ([]string, error) {
	l, err := list(s.r, one[string], "select path from quiet_folder order by path")
	for i := range l {
		l[i] = strings.TrimSuffix(l[i], string(filepath.Separator))
	}
	return l, err
}

// SetQuiet stops songs in a folder and those below it from being looked up by themselves, or allows it again.
func (s *Store) SetQuiet(dir string, on bool) error {
	p := under(dir)
	if !on {
		_, err := s.w.Exec("delete from quiet_folder where path=?", p)
		return err
	}
	var known bool
	if err := s.r.QueryRow("select exists(select 1 from file where substr(path,1,length(?1))=?1)", p).Scan(&known); err != nil {
		return err
	}
	if !known {
		return say(404, "That folder holds no music.")
	}
	_, err := s.w.Exec("insert or ignore into quiet_folder(path) values(?)", p)
	return err
}

// ---------- Problems that do not matter

type Ignored struct {
	Song int64  `json:"id,string"`
	Kind string `json:"kind"`
}

// Ignore takes problems songs have now off the list. No kind means all of them.
func (s *Store) Ignore(ids []int64, kind string) ([]Ignored, error) {
	out := []Ignored{}
	err := s.tx(func(tx *sql.Tx) error {
		for _, k := range kinds {
			if kind != "" && kind != k {
				continue
			}
			l, err := list(tx, one[int64], `insert or ignore into ignored(song_id,kind) select s.id,?1 from song s join album al on al.id=s.album_id left join song_file x on x.song_id=s.id
				where s.id in (select value from json_each(?2)) and `+problemKinds[k]+` returning song_id`, k, idList(ids))
			if err != nil {
				return err
			}
			for _, id := range l {
				out = append(out, Ignored{id, k})
			}
		}
		return nil
	})
	return out, err
}

// Unignore lists problems again: the ones given.
func (s *Store) Unignore(l []Ignored) error {
	return s.tx(func(tx *sql.Tx) error {
		for _, x := range l {
			if _, err := tx.Exec("delete from ignored where song_id=? and kind=?", x.Song, x.Kind); err != nil {
				return err
			}
		}
		return nil
	})
}
