package store

// Saving what a person changed about one song, all at once: its details, the year and cover of its album
// and, when asked, its files. One Undo takes all of it back, so everything that was there before is kept here.

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
)

const savings = `
create table if not exists change_art(change_id int primary key references change(id) on delete cascade, album_id int not null,
  source text not null, body blob not null, at int not null, made int not null);
create table if not exists change_file(change_id int not null references change(id) on delete cascade, song_id int not null, path text not null,
  was text not null, made text not null, pictured int not null, picture blob not null, kind text not null, note text not null, mime text not null, mine text not null,
  primary key(change_id, path)) without rowid;`

// yearDelta is the year of an album before and after a change. A year belongs to a whole album.
type yearDelta struct {
	Album    int64 `json:"album,string"`
	Was, Now int
}

// logged is what a change remembers. Changes from before years were kept are only a list of songs.
type logged struct {
	Songs []delta     `json:"songs"`
	Years []yearDelta `json:"years"`
}

func readLog(b string) (l logged, old bool, err error) {
	if strings.HasPrefix(b, "[") {
		return l, true, json.Unmarshal([]byte(b), &l.Songs)
	}
	return l, false, json.Unmarshal([]byte(b), &l)
}

func yearsOf(tx *sql.Tx) (map[int64]int, error) {
	type row struct {
		id   int64
		year int
	}
	l, err := list(tx, func(r *sql.Rows, x *row) error { return r.Scan(&x.id, &x.year) }, "select id,year from album")
	out := make(map[int64]int, len(l))
	for _, x := range l {
		out[x.id] = x.year
	}
	return out, err
}

func yearEdit(e edits) (string, bool) {
	if v, ok := e["year"]; ok {
		return v, true
	}
	v, ok := e["o:year"]
	return v, ok
}

// yearAgain gives the albums of songs whose own year was taken away the year that their files say.
func yearAgain(tx *sql.Tx, songs []int64) error {
	seen := map[int64]bool{}
	for _, id := range songs {
		var album, own int64
		if err := tx.QueryRow("select album_id,coalesce((select from_id from album_move where song_id=?1),album_id) from song where id=?1", id).Scan(&album, &own); err == sql.ErrNoRows {
			continue
		} else if err != nil {
			return err
		}
		for _, al := range []int64{own, album} {
			if seen[al] {
				continue
			}
			seen[al] = true
			members, err := list(tx, one[int64], "select s.id from song s left join album_move m on m.song_id=s.id where s.album_id=?1 or m.from_id=?1 order by s.disc,s.no,s.id", al)
			if err != nil {
				return err
			}
			year, typed := 0, false
			for _, m := range members {
				e, err := loadEdit(tx, m)
				if err != nil {
					return err
				}
				if _, typed = yearEdit(e); typed { // another song still says what a person chose
					break
				}
				if r, ok, err := loadRaw(tx, m); err != nil {
					return err
				} else if ok && year == 0 {
					year = r.Year
				}
			}
			if !typed {
				if _, err := tx.Exec("update album set year=? where id=?", year, al); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

// ---------- What there is to edit

type EditField struct {
	Field
	Base  string `json:"base"`  // what is shown when the correction is taken away
	Plain string `json:"plain"` // what the file says, or its name when it says nothing
}

type Editing struct {
	Fields     map[string]EditField `json:"fields"`
	Edited     bool                 `json:"edited"`
	Kept       bool                 `json:"kept"`
	Version    string               `json:"version"`
	AlbumID    int64                `json:"albumId,string"`
	AlbumSongs int                  `json:"albumSongs"`
	Last       *Change              `json:"last"` // the newest change to this song alone, which can be undone
}

func versionOf(q querier, song int64) (string, error) {
	var f, e, art string
	var album int64
	var year int
	err := q.QueryRow(`select coalesce((select data from song_file where song_id=s.id),''),coalesce((select data from song_edit where song_id=s.id),''),
		coalesce((select source||at from art where album_id=al.id),''),al.id,al.year from song s join album al on al.id=s.album_id where s.id=?`, song).Scan(&f, &e, &art, &album, &year)
	if err == sql.ErrNoRows {
		return "", say(404, "This song is not here any more.")
	}
	sum := sha256.Sum256([]byte(fmt.Sprint(f, "\x00", e, "\x00", art, "\x00", album, "\x00", year)))
	return hex.EncodeToString(sum[:12]), err
}

// Editing is everything a person needs to see to change a song.
func (s *Store) Editing(uid, id int64) (x Editing, err error) {
	d, err := s.Details(uid, id)
	if err != nil {
		return
	}
	r, _, err := loadRaw(s.r, id)
	if err != nil {
		return
	}
	e, err := loadEdit(s.r, id)
	if err != nil {
		return
	}
	bare := edits{}
	if e["keep"] != "" {
		bare["keep"] = "1"
	}
	base, plain := effective(r, bare, tidying(s.r)), effective(r, edits{}, false)
	x.Edited, x.Kept, x.Fields = d.Edited, d.Kept, map[string]EditField{}
	for k, f := range d.Fields {
		if k == "artist" { // with the signs that keep the artists apart
			f.Value = shown(effective(r, e, tidying(s.r)), k)
			if f.File != "" {
				f.File = shown(plain, k)
			}
		}
		b := shown(base, k)
		if k == "genre" || k == "lang" { // where Grooly fills in a guess, that is what comes back
			if _, mine := e[k]; !mine {
				if _, theirs := e["o:"+k]; !theirs {
					b = f.Value
				}
			}
		}
		x.Fields[k] = EditField{f, b, shown(plain, k)}
	}
	if x.Version, err = versionOf(s.r, id); err != nil {
		return
	}
	if err = s.r.QueryRow("select album_id,(select count(*) from song o where o.album_id=s.album_id and exists(select 1 from file f where f.song_id=o.id and f.missing=0)) from song s where id=?", id).Scan(&x.AlbumID, &x.AlbumSongs); err != nil {
		return
	}
	var c Change
	err = s.r.QueryRow(`select c.id,c.at,c.kind,c.label,c.songs from change c, json_each(case json_type(c.data) when 'array' then c.data else json_extract(c.data,'$.songs') end) j
		where json_extract(j.value,'$.song')=? order by c.at desc,c.rowid desc limit 1`, strconv.FormatInt(id, 10)).Scan(&c.ID, &c.At, &c.Kind, &c.Label, &c.Songs)
	if errors.Is(err, sql.ErrNoRows) {
		return x, nil
	}
	if err == nil && c.Songs == 1 && c.Kind != "tidy" {
		x.Last = &c
	}
	return
}

// ---------- Saving

type Value struct {
	Value  string `json:"value"`
	Online bool   `json:"online"` // chosen from what was found, not typed
}

type Saving struct {
	Version string           // what the person was looking at; "" does not ask
	Set     map[string]Value // new values
	Back    []string         // fields that go back to what the file gives
	All     bool             // everything goes back to exactly what the file says, before Set
	Cover   *Art             // for the whole album
}

// SaveSong saves what a person changed about one song. The change it gives back is there even when
// nothing in Grooly changed, so that writing to the file alone can be undone too.
func (s *Store) SaveSong(id int64, x Saving) (Change, error) {
	set := map[string]string{}
	for k, v := range x.Set {
		set[k] = v.Value
	}
	if len(set) > 0 {
		var err error
		if set, err = checked(set, 1); err != nil {
			return Change{}, err
		}
	}
	for _, k := range x.Back {
		if !slices.Contains(fields, k) {
			return Change{}, say(400, "Grooly cannot change %q.", k)
		}
	}
	year := 0
	return s.changing("edit", "", []int64{id}, saver{always: true, cover: x.Cover, first: func(tx *sql.Tx) error {
		if x.Version != "" {
			now, err := versionOf(tx, id)
			if err != nil {
				return err
			}
			if now != x.Version {
				return say(409, "This song was changed in the meantime. Look at it again before you save.")
			}
		}
		return tx.QueryRow("select al.year from song s join album al on al.id=s.album_id where s.id=?", id).Scan(&year)
	}}, func(e edits, now info) {
		if x.All {
			clear(e)
			e["keep"] = "1"
		}
		for _, k := range x.Back {
			delete(e, k)
			delete(e, "o:"+k)
		}
		for k, v := range set {
			if x.Set[k].Online {
				delete(e, k) // chosen over what was typed before
				e["o:"+k] = v
			} else if x.All || slices.Contains(x.Back, k) || v != shown(now, k) || k == "year" && v != strconv.Itoa(year) && (v != "" || year != 0) {
				e[k] = v
			}
		}
	})
}

// putArt gives an album its cover and remembers the one before.
func putArt(tx *sql.Tx, change, album int64, a Art) error {
	var was Art
	err := tx.QueryRow("select source,body,at from art where album_id=?", album).Scan(&was.Source, &was.Body, &was.At)
	if err != nil && err != sql.ErrNoRows {
		return err
	}
	if was.Body == nil {
		was.Body = []byte{}
	}
	if a.Body == nil {
		a.Body = []byte{}
	}
	a.At = max(a.At, was.At+1) // also tells apart two covers of one moment
	if _, err := tx.Exec("insert into change_art(change_id,album_id,source,body,at,made) values(?,?,?,?,?,?)", change, album, was.Source, was.Body, was.At, a.At); err != nil {
		return err
	}
	_, err = tx.Exec("insert into art(album_id,source,body,at) values(?,?,?,?) on conflict(album_id) do update set source=excluded.source,body=excluded.body,at=excluded.at", album, a.Source, a.Body, a.At)
	return err
}

func backArt(tx *sql.Tx, change int64) error {
	var album, made int64
	var was Art
	err := tx.QueryRow("select album_id,source,body,at,made from change_art where change_id=?", change).Scan(&album, &was.Source, &was.Body, &was.At, &made)
	if err == sql.ErrNoRows {
		return nil
	} else if err != nil {
		return err
	}
	if was.Body == nil {
		was.Body = []byte{}
	}
	if was.Source == "" {
		_, err = tx.Exec("delete from art where album_id=? and at=?", album, made)
	} else { // one chosen since stays
		_, err = tx.Exec("update art set source=?,body=?,at=? where album_id=? and at=?", was.Source, was.Body, was.At, album, made)
	}
	return err
}

// ---------- The files

type SongFile struct {
	Path   string
	Root   string
	Format string
	Kbps   int
	Size   int64
	Date   int64
	Song   int64
}

// FilesOf lists every file of a song that is there, the best first.
func (s *Store) FilesOf(song int64) ([]SongFile, error) {
	return list(s.r, func(r *sql.Rows, f *SongFile) error {
		return r.Scan(&f.Path, &f.Root, &f.Format, &f.Kbps, &f.Size, &f.Date, &f.Song)
	}, "select f.path,d.path,f.format,f.kbps,f.size,f.mtime,f.song_id from file f join folder d on d.id=f.folder_id where f.song_id=? and f.missing=0 order by "+finest+",f.path", song)
}

// Chosen are the details of a song that a person typed or took, as they are shown now.
func (s *Store) Chosen(song int64) (map[string]string, []string, error) {
	r, ok, err := loadRaw(s.r, song)
	if err != nil {
		return nil, nil, err
	}
	if !ok {
		return nil, nil, say(409, "Grooly cannot read this song's file just now.")
	}
	e, err := loadEdit(s.r, song)
	if err != nil {
		return nil, nil, err
	}
	now, out := effective(r, e, tidying(s.r)), map[string]string{}
	for _, k := range fields {
		_, mine := e[k]
		_, theirs := e["o:"+k]
		if mine || theirs {
			out[k] = shown(now, k)
		}
	}
	return out, now.artists, nil
}

// Wrote is what was done to one file: the tags that were touched, before and after, and the picture before.
type Wrote struct {
	Song       int64
	Path       string
	Size, Date int64
	Was, Made  map[string][]string
	Pictured   bool // the picture was replaced
	Picture    []byte
	Kind       string // what the old picture was
	Note, Mime string
	Mine       string // a sum of the picture that was put in
	Fields     []string
}

// Sum tells pictures apart.
func Sum(b []byte) string {
	x := sha256.Sum256(b)
	return hex.EncodeToString(x[:16])
}

func written(tx *sql.Tx, w Wrote) error {
	if _, err := tx.Exec("update file set size=?,mtime=?,missing=0 where path=?", w.Size, w.Date, w.Path); err != nil {
		return err
	}
	var best, root string
	err := tx.QueryRow("select f.path,d.path from file f join folder d on d.id=f.folder_id where f.song_id=? and f.missing=0 order by "+finest+",f.path limit 1", w.Song).Scan(&best, &root)
	if err != nil || best != w.Path {
		return err
	}
	in := read(root, found{path: w.Path, size: w.Size, mtime: w.Date})
	if in.err != nil {
		return in.err
	}
	return saveRaw(tx, w.Song, in.raw)
}

// FileWritten notes that a file now says what Grooly shows. Corrections that the file has taken over are
// dropped, unless tidying would change them or there would be a guess in their place.
func (s *Store) FileWritten(change int64, w Wrote) error {
	was, err := json.Marshal(w.Was)
	if err != nil {
		return err
	}
	made, err := json.Marshal(w.Made)
	if err != nil {
		return err
	}
	if w.Picture == nil {
		w.Picture = []byte{}
	}
	err = s.tx(func(tx *sql.Tx) error {
		if len(w.Was) > 0 || w.Pictured {
			if _, err := tx.Exec("insert or replace into change_file(change_id,song_id,path,was,made,pictured,picture,kind,note,mime,mine) values(?,?,?,?,?,?,?,?,?,?,?)",
				change, w.Song, w.Path, string(was), string(made), w.Pictured, w.Picture, w.Kind, w.Note, w.Mime, w.Mine); err != nil {
				return err
			}
		}
		if err := written(tx, w); err != nil {
			return err
		}
		r, ok, err := loadRaw(tx, w.Song)
		if err != nil || !ok {
			return err
		}
		e, err := loadEdit(tx, w.Song)
		if err != nil {
			return err
		}
		for _, k := range w.Fields {
			now := shown(effective(r, e, tidying(tx)), k)
			if now == "" {
				continue
			}
			less := edits{}
			for n, v := range e {
				if n != k && n != "o:"+k {
					less[n] = v
				}
			}
			if shown(effective(r, less, tidying(tx)), k) == now {
				e = less
			}
		}
		if err := saveEdit(tx, w.Song, e); err != nil {
			return err
		}
		var b string
		if err := tx.QueryRow("select data from change where id=?", change).Scan(&b); err != nil {
			return err
		}
		l, _, err := readLog(b)
		if err != nil {
			return err
		}
		for i := range l.Songs {
			if l.Songs[i].Song == w.Song {
				l.Songs[i].After = e
			}
		}
		next, err := json.Marshal(l)
		if err != nil {
			return err
		}
		if _, err := tx.Exec("update change set data=? where id=?", string(next), change); err != nil {
			return err
		}
		return s.resettle(tx, []int64{w.Song})
	})
	if err == nil {
		err = s.refresh()
	}
	return err
}

// Overwritten lists the files a change has written to.
func (s *Store) Overwritten(change int64) ([]Wrote, error) {
	type row struct {
		Wrote
		was, made string
	}
	l, err := list(s.r, func(r *sql.Rows, x *row) error {
		return r.Scan(&x.Song, &x.Path, &x.was, &x.made, &x.Pictured, &x.Picture, &x.Kind, &x.Note, &x.Mime, &x.Mine)
	}, "select song_id,path,was,made,pictured,picture,kind,note,mime,mine from change_file where change_id=? order by path", change)
	if err != nil {
		return nil, err
	}
	out := []Wrote{}
	for _, x := range l {
		if err := json.Unmarshal([]byte(x.was), &x.Was); err != nil {
			return nil, err
		}
		if err := json.Unmarshal([]byte(x.made), &x.Made); err != nil {
			return nil, err
		}
		out = append(out, x.Wrote)
	}
	return out, nil
}

// LastOf is a change, to go on with it. It must be about this song alone.
func (s *Store) LastOf(change, song int64) error {
	var there bool
	err := s.r.QueryRow(`select exists(select 1 from change c, json_each(case json_type(c.data) when 'array' then c.data else json_extract(c.data,'$.songs') end) j
		where c.id=? and c.songs=1 and json_extract(j.value,'$.song')=?)`, change, strconv.FormatInt(song, 10)).Scan(&there)
	if err == nil && !there {
		err = say(404, "This change has already been undone.")
	}
	return err
}

// Pic is the picture of an album's cover as Grooly keeps it, or nothing.
func (s *Store) Pic(album int64) ([]byte, error) {
	a, err := s.Art(album)
	if err != nil || a.Source != "owner" && a.Source != "online" {
		return nil, err
	}
	return s.ArtBody(album)
}

// saver is what comes with a change besides the edits.
type saver struct {
	first  func(*sql.Tx) error // may refuse
	always bool                // also when no edit changed
	cover  *Art
}

// LangCode is a language the way music files name it, such as "hin", or the name itself.
func LangCode(name string) string {
	if c := langCodes[name]; c != "" {
		return c
	}
	return name
}
