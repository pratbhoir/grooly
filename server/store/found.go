package store

// What services say about songs, waiting for a person or already taken. A taken value is kept
// beside the edits under "o:", so it can be undone and never wins over what a person typed.

import (
	"database/sql"
	"encoding/json"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Found is one answer from a service about one song.
type Found struct {
	Title       string   `json:"title"`
	Artists     []string `json:"artists"`
	Album       string   `json:"album"`
	AlbumArtist string   `json:"albumArtist"`
	Year        int      `json:"year"`
	Genre       string   `json:"genre"`
	Ms          int      `json:"ms"`
	Group       string   `json:"group,omitempty"` // the album at MusicBrainz, for its cover
	Kind        string   `json:"kind"`            // album, soundtrack, compilation, single or ""
	Sources     []string `json:"sources"`
	Points      int      `json:"points"`
	Off         int      `json:"off"` // how much longer than the file, in ms
	Seen        int      `json:"-"`   // how many more answers said the same
}

// States of a song that was, or is to be, looked up.
const (
	Waiting = "waiting"
	Check   = "check"
	Sure    = "sure"
	None    = "none"
	Done    = "done"
	Skipped = "skipped"
	Never   = "never"
)

type Match struct {
	Song    int64   `json:"id,string"`
	State   string  `json:"state"`
	Replace bool    `json:"replace"` // asked to compare everything, not only to fill gaps
	Found   []Found `json:"found"`
}

func (s *Store) Lookup(id int64) (Match, error) {
	m := Match{Song: id, Found: []Found{}}
	var data string
	err := s.r.QueryRow("select state,replace,data from match where song_id=?", id).Scan(&m.State, &m.Replace, &data)
	if err == sql.ErrNoRows {
		return m, nil
	}
	if err == nil {
		err = json.Unmarshal([]byte(data), &m.Found)
	}
	return m, err
}

// SaveMatch keeps what was found for a song.
func (s *Store) SaveMatch(m Match) error {
	if m.Found == nil {
		m.Found = []Found{}
	}
	b, err := json.Marshal(m.Found)
	if err != nil {
		return err
	}
	_, err = s.w.Exec(`insert into match(song_id,state,replace,at,data) select ?1,?2,?3,?4,?5 where exists(select 1 from song where id=?1)
		on conflict(song_id) do update set state=excluded.state,replace=excluded.replace,at=excluded.at,data=excluded.data`, m.Song, m.State, m.Replace, time.Now().UnixMilli(), string(b))
	return err
}

// SetState moves songs on without touching what was found for them.
func (s *Store) SetState(ids []int64, state string, replace bool) error {
	return s.tx(func(tx *sql.Tx) error {
		for _, id := range ids {
			if _, err := tx.Exec(`insert into match(song_id,state,replace,at,data) select ?1,?2,?3,?4,'[]' where exists(select 1 from song where id=?1)
				on conflict(song_id) do update set state=excluded.state,replace=excluded.replace,at=excluded.at`, id, state, replace, time.Now().UnixMilli()); err != nil {
				return err
			}
		}
		return nil
	})
}

// lacking picks songs with something worth looking up: no artist, no year, or names guessed from files.
const lacking = `(s.artist='` + unknown + `' or al.year=0 or coalesce(json_extract(x.data,'$.Guess'),0)>0)`

// Guesses says which of a song's names were not in the file, but made up from where it lies.
func (s *Store) Guesses(id int64) (title, artist, album bool, err error) {
	if err = s.fillRaw([]int64{id}); err != nil {
		return
	}
	r, _, err := loadRaw(s.r, id)
	if err != nil {
		return
	}
	var typed edits
	if typed, err = loadEdit(s.r, id); err != nil {
		return
	}
	guess := func(flag int, k string) bool {
		_, mine := typed[k]
		_, theirs := typed["o:"+k]
		return r.Guess&flag != 0 && !mine && !theirs
	}
	return guess(guessTitle, "title"), guess(guessArtist, "artist"), guess(guessAlbum, "album"), nil
}

// Wanting is the next song to look up: first those asked for, then songs that lack something.
func (s *Store) Wanting() (id int64, replace bool, ok bool, err error) {
	err = s.r.QueryRow(`select s.id,coalesce(m.replace,0) from song s join album al on al.id=s.album_id left join match m on m.song_id=s.id left join song_file x on x.song_id=s.id
		where (m.state='waiting' or m.song_id is null and `+lacking+` and `+wanted+`) and exists(select 1 from file f where f.song_id=s.id and f.missing=0)
		order by m.song_id is null, al.id, s.disc, s.no limit 1`).Scan(&id, &replace)
	if err == sql.ErrNoRows {
		return 0, false, false, nil
	}
	return id, replace, err == nil, err
}

type Health struct {
	Songs   int `json:"songs"`
	Unknown int `json:"unknown"` // no artist
	NoYear  int `json:"noYear"`
	Guessed int `json:"guessed"` // named after their files
	NoCover int `json:"noCover"` // looked for and not found
	Waiting int `json:"waiting"` // still to be looked up
	Check   int `json:"check"`
	Sure    int `json:"sure"`
	None    int `json:"none"`
	Skipped int `json:"skipped"` // passed over, or never to be suggested
}

func (s *Store) Health() (h Health, err error) {
	err = s.r.QueryRow(`select count(*), coalesce(sum(`+minds("artist")+`),0), coalesce(sum(`+minds("year")+`),0), coalesce(sum(`+minds("guessed")+`),0),
		coalesce(sum(m.state='waiting' or m.song_id is null and `+lacking+` and `+wanted+`),0), coalesce(sum(m.state='check'),0), coalesce(sum(m.state='sure'),0), coalesce(sum(m.state='none'),0),
		coalesce(sum(`+minds("cover")+`),0), coalesce(sum(m.state in ('skipped','never')),0)
		from song s join album al on al.id=s.album_id left join match m on m.song_id=s.id left join song_file x on x.song_id=s.id
		where exists(select 1 from file f where f.song_id=s.id and f.missing=0)`).Scan(&h.Songs, &h.Unknown, &h.NoYear, &h.Guessed, &h.Waiting, &h.Check, &h.Sure, &h.None, &h.NoCover, &h.Skipped)
	return
}

// ---------- What a match would change

type Diff struct {
	Field   string `json:"field"`
	Now     string `json:"now"`
	To      string `json:"to"`
	Missing bool   `json:"missing"` // there is nothing worth keeping now
	Yours   bool   `json:"yours"`   // typed by a person
}

type Candidate struct {
	Found
	Changes []Diff `json:"changes"`
}

type Review struct {
	Song     int64       `json:"id,string"`
	State    string      `json:"state"`
	Replace  bool        `json:"replace"`
	Title    string      `json:"title"`
	Artist   string      `json:"artist"`
	Album    string      `json:"album"`
	AlbumID  int64       `json:"albumId,string"`
	Path     string      `json:"path"`
	Ms       int64       `json:"ms"`
	Found    []Candidate `json:"found"`
	Unlikely bool        `json:"unlikely"` // every answer is much longer or shorter than the file
	Query    string      `json:"query"`    // what to start a search with
}

func offered(c Found) map[string]string {
	m := map[string]string{"title": c.Title, "artist": strings.Join(c.Artists, "; "), "album": PlainName(c.Album), "albumArtist": c.AlbumArtist, "genre": c.Genre}
	if c.Album == "" {
		m["album"] = ""
	}
	if c.Year > 0 {
		m["year"] = strconv.Itoa(c.Year)
	}
	return m
}

// Offered is what a candidate says, field by field.
func Offered(c Found) map[string]string { return offered(c) }

// Far says that an answer is so much longer or shorter than a song that it is likely another one.
func Far(ms int64, f Found) bool { return unlikely(ms, []Found{f}) }

var offerable = []string{"title", "artist", "album", "albumArtist", "year", "genre"}

// diffs compares what a candidate says with what is shown now.
func (s *Store) diffs(q querier, song int64, c Found) ([]Diff, error) {
	r, ok, err := loadRaw(q, song)
	if err != nil || !ok {
		return []Diff{}, err
	}
	e, err := loadEdit(q, song)
	if err != nil {
		return nil, err
	}
	now := effective(r, e, tidying(q))
	var year int
	var genre, genreSrc string
	if err = q.QueryRow("select al.year,s.genre,s.genre_src from song s join album al on al.id=s.album_id where s.id=?", song).Scan(&year, &genre, &genreSrc); err != nil {
		return nil, err
	}
	out := []Diff{}
	to := offered(c)
	for _, k := range offerable {
		have := shown(now, k)
		switch k {
		case "year":
			if have = ""; year > 0 {
				have = strconv.Itoa(year)
			}
		case "genre":
			have = genre
		}
		v := strings.TrimSpace(to[k])
		if v == "" || Norm(v) == Norm(have) {
			continue
		}
		_, yours := e[k]
		_, taken := e["o:"+k]
		d := Diff{Field: k, Now: have, To: v, Yours: yours}
		switch k {
		case "title":
			d.Missing = r.Guess&guessTitle != 0
		case "artist":
			d.Missing = have == unknown || r.Guess&guessArtist != 0
		case "album":
			d.Missing = r.Guess&guessAlbum != 0
		case "genre":
			d.Missing = have == "" || genreSrc == "artist"
		default:
			d.Missing = have == ""
		}
		// An album artist on some songs of an album and not others would split it, so a person decides.
		d.Missing = d.Missing && !yours && !taken && k != "albumArtist"
		out = append(out, d)
	}
	return out, nil
}

// Reviews lists songs in one state, album by album.
func (s *Store) Reviews(state string, limit int) ([]Review, error) {
	type row struct {
		r    Review
		data string
	}
	l, err := list(s.r, func(r *sql.Rows, x *row) error {
		return r.Scan(&x.r.Song, &x.r.State, &x.r.Replace, &x.data, &x.r.Title, &x.r.Artist, &x.r.Album, &x.r.AlbumID, &x.r.Path, &x.r.Ms)
	}, `select s.id,m.state,m.replace,m.data,s.title,s.artist,al.name,al.id,f.path,s.ms from match m join song s on s.id=m.song_id join album al on al.id=s.album_id
		join file f on f.id=(select f.id from file f where f.song_id=s.id and f.missing=0 order by `+finest+` limit 1) where m.state=?1 or ?1='skipped' and m.state='never' order by al.name collate nocase,al.id,s.disc,s.no,f.path limit ?2`, state, limit)
	if err != nil {
		return nil, err
	}
	out := []Review{}
	for _, x := range l {
		var found []Found
		if err := json.Unmarshal([]byte(x.data), &found); err != nil {
			return nil, err
		}
		x.r.Found, x.r.Unlikely = []Candidate{}, unlikely(x.r.Ms, found)
		if state == Skipped { // only listed, so what would change is not worked out
			out = append(out, x.r)
			continue
		}
		for _, c := range found {
			d, err := s.diffs(s.r, x.r.Song, c)
			if err != nil {
				return nil, err
			}
			x.r.Found = append(x.r.Found, Candidate{c, d})
		}
		out = append(out, x.r)
	}
	return out, nil
}

// Review is one song with what was found for it.
func (s *Store) Review(uid, id int64) (Review, error) {
	x, err := s.Song(uid, id)
	if err != nil {
		return Review{}, err
	}
	m, err := s.Lookup(id)
	if err != nil {
		return Review{}, err
	}
	if err = s.fillRaw([]int64{id}); err != nil {
		return Review{}, err
	}
	r := Review{Song: id, State: m.State, Replace: m.Replace, Title: x.Title, Artist: x.Artist, Album: x.Album, AlbumID: x.AlbumID, Path: x.Path, Ms: x.Ms, Found: []Candidate{}, Unlikely: unlikely(x.Ms, m.Found)}
	for _, c := range m.Found {
		d, err := s.diffs(s.r, id, c)
		if err != nil {
			return r, err
		}
		r.Found = append(r.Found, Candidate{c, d})
	}
	return r, nil
}

// ---------- Taking it

// Take says which of a song's candidates to use, and for which fields. No fields means the missing ones.
type Take struct {
	Song   int64    `json:"id,string"`
	Pick   int      `json:"pick"`
	Fields []string `json:"fields"`
}

// Apply takes what was found, as one change that can be undone.
func (s *Store) Apply(takes []Take, label string) (Change, error) {
	if len(takes) == 0 || len(takes) > 2000 {
		return Change{}, say(400, "Choose what to take.")
	}
	want := map[int64]map[string]string{}
	var ids []int64
	for _, t := range takes {
		m, err := s.Lookup(t.Song)
		if err != nil {
			return Change{}, err
		}
		if t.Pick < 0 || t.Pick >= len(m.Found) {
			return Change{}, say(409, "This list has changed. Look at it again.")
		}
		d, err := s.diffs(s.r, t.Song, m.Found[t.Pick])
		if err != nil {
			return Change{}, err
		}
		set := map[string]string{}
		for _, x := range d {
			if t.Fields == nil && x.Missing || slices.Contains(t.Fields, x.Field) {
				set[x.Field] = x.To
			}
		}
		if _, twice := want[t.Song]; !twice {
			ids = append(ids, t.Song)
		}
		want[t.Song] = set
	}
	at := 0
	c, err := s.change("found", label, ids, func(e edits, _ info) {
		for k, v := range want[ids[at]] {
			delete(e, k) // chosen over what was typed before
			e["o:"+k] = v
		}
		at++
	})
	if err != nil {
		return c, err
	}
	return c, s.SetState(ids, Done, false)
}

// Reread takes the files' details again, for songs whose tags were changed without their date.
// Files are read first: what is known about a song whose file cannot be read stays. It says how many were read.
func (s *Store) Reread(ids []int64) (int, error) {
	b, _ := json.Marshal(ids)
	type file struct {
		song       int64
		path, root string
		now        raw
	}
	l, err := list(s.r, func(r *sql.Rows, f *file) error { return r.Scan(&f.song, &f.path, &f.root) },
		`select s.id,f.path,d.path from song s join file f on f.id=(select f.id from file f where f.song_id=s.id and f.missing=0 order by `+finest+` limit 1)
		join folder d on d.id=f.folder_id where s.id in (select value from json_each(?))`, string(b))
	if err != nil {
		return 0, err
	}
	var good []file
	for _, f := range l {
		if in := read(f.root, found{path: f.path}); in.err == nil && in.raw.Title != "" {
			f.now = in.raw
			good = append(good, f)
		}
	}
	if len(good) == 0 {
		return 0, say(409, "Grooly cannot read the file just now, so nothing was changed. Check that its drive is connected.")
	}
	var done []int64
	if err := s.tx(func(tx *sql.Tx) error {
		for _, f := range good {
			old, had, err := loadRaw(tx, f.song)
			if err != nil {
				return err
			}
			e, err := loadEdit(tx, f.song)
			if err != nil {
				return err
			}
			if had && outdated(e, old, f.now) {
				if err := saveEdit(tx, f.song, e); err != nil {
					return err
				}
			}
			if err := saveRaw(tx, f.song, f.now); err != nil {
				return err
			}
			done = append(done, f.song)
		}
		return s.resettle(tx, done)
	}); err != nil {
		return 0, err
	}
	return len(done), s.refresh()
}
