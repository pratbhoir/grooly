package store

// What a song is called has three layers: what its file says (song_file), what Grooly
// tidies out of that, and what a person typed (song_edit). The song table holds the
// result, so files are never changed and every correction can be taken back.

import (
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"
)

// raw is what was read from a song's file.
type raw struct {
	Title, Artist, Album, AlbumArtist string
	Artists                           []string
	Tags                              []string // the artist tags as written, which may name several
	Genre, Lang, LangSrc              string
	Disc, No, Year                    int
	Name, Dir, Top                    string // file name, album folder, first folder under the music folder
	Guess                             int    // which values came from names instead of tags
}

const (
	guessTitle = 1 << iota
	guessArtist
	guessAlbum
)

// edits holds what a person typed, by field. "keep" means: do not tidy this song.
type edits map[string]string

// Fields that can be edited.
var fields = []string{"title", "artist", "album", "albumArtist", "year", "no", "disc", "genre", "lang"}

const unknown = "Unknown artist"

// effective works out what to show from the file's details, the tidying and the edits.
func effective(r raw, e edits, tidy bool) (i info) {
	i.title, i.artist, i.album, i.albumArtist = r.Title, r.Artist, r.Album, r.AlbumArtist
	i.artists = r.Artists
	i.genre, i.lang, i.langSrc = r.Genre, r.Lang, r.LangSrc
	i.disc, i.no, i.year = r.Disc, r.No, r.Year
	i.guessed = r.Guess&(guessTitle|guessArtist) != 0
	if tidy && e["keep"] == "" {
		title, _ := CleanName(r.Title, r.No, true)
		if title == "" {
			title, _ = CleanName(r.Name, r.No, true)
		}
		if title != "" {
			i.title = title
		}
		if artist, what := CleanName(r.Artist, 0, false); what != 0 {
			i.artist, i.artists = artist, nil
			if artist == "" { // only a website: try "Artist - Title" in the file name, then the folder
				if a, _, ok := strings.Cut(r.Name, " - "); ok && !siteIn(a) {
					i.artist, _ = CleanName(number.ReplaceAllString(a, ""), 0, false)
				}
				if i.artist == "" && !siteIn(r.Top) {
					i.artist = r.Top
				}
				if i.artist == "" {
					i.artist = unknown
				}
			}
			i.artists = split(i.artist, cleanList(r.Tags))
		}
		if album, what := CleanName(r.Album, 0, false); what != 0 {
			if album == "" {
				album, _ = CleanName(filepath.Base(r.Dir), 0, false)
			}
			if album != "" {
				i.album = album
			}
		}
		if owner, what := CleanName(r.AlbumArtist, 0, false); what != 0 {
			i.albumArtist = owner
		}
	}
	// What a person typed wins over what was found online.
	typed := func(k string) (string, bool) {
		if v, ok := e[k]; ok {
			return v, true
		}
		v, ok := e["o:"+k]
		return v, ok
	}
	text := func(k string, to *string) {
		if v, ok := typed(k); ok {
			*to = v
		}
	}
	whole := func(k string, to *int) {
		if v, ok := typed(k); ok {
			*to, _ = strconv.Atoi(v)
		}
	}
	text("title", &i.title)
	text("album", &i.album)
	text("albumArtist", &i.albumArtist)
	text("genre", &i.genre)
	text("lang", &i.lang)
	whole("year", &i.year)
	whole("no", &i.no)
	whole("disc", &i.disc)
	if _, ok := typed("lang"); ok {
		i.langSrc = "you"
	}
	if v, ok := typed("artist"); ok {
		var l []string
		for _, n := range strings.Split(v, ";") {
			if n = strings.TrimSpace(n); n != "" {
				l = append(l, n)
			}
		}
		i.artist, i.artists = strings.Join(l, ", "), l
	}
	if i.artist == "" {
		i.artist = unknown
	}
	if len(i.artists) == 0 {
		i.artists = []string{i.artist}
	}
	i.disc = max(i.disc, 1)
	owner := norm(i.albumArtist)
	if owner == "" { // without an album artist, a folder keeps an album together
		owner = "dir:" + r.Dir
	}
	i.albumKey = norm(i.album) + "|" + owner
	return
}

type querier interface {
	QueryRow(string, ...any) *sql.Row
}

func loadRaw(q querier, song int64) (r raw, ok bool, err error) {
	var b string
	if err = q.QueryRow("select data from song_file where song_id=?", song).Scan(&b); err == sql.ErrNoRows {
		return r, false, nil
	}
	if err == nil {
		err = json.Unmarshal([]byte(b), &r)
	}
	return r, err == nil, err
}

func saveRaw(tx *sql.Tx, song int64, r raw) error {
	b, err := json.Marshal(r)
	if err == nil {
		_, err = tx.Exec("insert or replace into song_file(song_id,data) values(?,?)", song, string(b))
	}
	return err
}

func loadEdit(q querier, song int64) (edits, error) {
	e, b := edits{}, ""
	err := q.QueryRow("select data from song_edit where song_id=?", song).Scan(&b)
	if err == sql.ErrNoRows {
		return e, nil
	}
	if err == nil {
		err = json.Unmarshal([]byte(b), &e)
	}
	return e, err
}

func saveEdit(tx *sql.Tx, song int64, e edits) (err error) {
	if len(e) == 0 {
		_, err = tx.Exec("delete from song_edit where song_id=?", song)
		return
	}
	b, err := json.Marshal(e)
	if err == nil {
		_, err = tx.Exec("insert or replace into song_edit(song_id,data) values(?,?)", song, string(b))
	}
	return err
}

// Tidying reports whether junk is taken out of names: "on", "off", or "ask" for a
// library that was here before Grooly could tidy.
func (s *Store) Tidying() string {
	if v := s.Setting("tidy"); v != "" {
		return v
	}
	return "on"
}

func tidying(q querier) bool {
	var v string
	q.QueryRow("select value from setting where key='tidy'").Scan(&v)
	return v == "" || v == "on"
}

// fillRaw reads the files of songs that were added before their details were kept.
func (s *Store) fillRaw(ids []int64) error {
	b, _ := json.Marshal(ids)
	type file struct {
		song       int64
		path, root string
	}
	q := `select s.id,f.path,d.path from song s join file f on f.id=(select f.id from file f where f.song_id=s.id and f.missing=0 order by ` + finest + ` limit 1)
		join folder d on d.id=f.folder_id where not exists(select 1 from song_file x where x.song_id=s.id)`
	args := []any{}
	if ids != nil {
		q, args = q+" and s.id in (select value from json_each(?))", []any{string(b)}
	}
	l, err := list(s.r, func(r *sql.Rows, f *file) error { return r.Scan(&f.song, &f.path, &f.root) }, q, args...)
	if err != nil {
		return err
	}
	for part := range slices.Chunk(l, 200) {
		read_ := make([]raw, len(part))
		for n, f := range part {
			if h, err := os.Open(f.path); err != nil { // out of reach: names made up from its place would be wrong
				continue
			} else {
				h.Close()
			}
			read_[n] = read(f.root, found{path: f.path}).raw
		}
		if err := s.tx(func(tx *sql.Tx) error {
			for n, f := range part {
				if read_[n].Title == "" { // too damaged to read: leave the song as it is
					continue
				}
				if err := saveRaw(tx, f.song, read_[n]); err != nil {
					return err
				}
			}
			return nil
		}); err != nil {
			return err
		}
	}
	return nil
}

// resettle gives songs the names that their file, the tidying and the edits now add up to.
func (s *Store) resettle(tx *sql.Tx, ids []int64) error {
	type now struct {
		song, album, artist, folder, own int64
		title, credit                    string
		i                                info
	}
	tidy := tidying(tx)
	var l []now
	byAlbum := map[int64][]int{}
	for _, id := range ids {
		r, ok, err := loadRaw(tx, id)
		if err != nil {
			return err
		}
		if !ok {
			continue
		}
		e, err := loadEdit(tx, id)
		if err != nil {
			return err
		}
		n := now{song: id, i: effective(r, e, tidy)}
		if err := tx.QueryRow("select album_id,artist_id,ms,title,artist,coalesce((select folder_id from file where song_id=?1 and missing=0 limit 1),0) from song where id=?1", id).Scan(&n.album, &n.artist, &n.i.ms, &n.title, &n.credit, &n.folder); err == sql.ErrNoRows {
			continue
		} else if err != nil {
			return err
		}
		// The album its names put it in, which differs from where it is shown after a join.
		if err := tx.QueryRow("select coalesce((select from_id from album_move where song_id=?),?)", id, n.album).Scan(&n.own); err != nil {
			return err
		}
		var folderLang string
		tx.QueryRow("select lang from folder where id=?", n.folder).Scan(&folderLang)
		n.i.settleLang(folderLang)
		byAlbum[n.own] = append(byAlbum[n.own], len(l))
		l = append(l, n)
	}

	// An album that is renamed as a whole stays the same album, with its likes and cover.
	for album, members := range byAlbum {
		key, name := l[members[0]].i.albumKey, l[members[0]].i.album
		var songs, taken int
		if err := tx.QueryRow("select (select count(*) from song s left join album_move m on m.song_id=s.id where coalesce(m.from_id,s.album_id)=?1), (select count(*) from album where key=?2 and id<>?1)", album, key).Scan(&songs, &taken); err != nil {
			return err
		}
		if songs == len(members) && taken == 0 && !slices.ContainsFunc(members, func(n int) bool { return l[n].i.albumKey != key }) {
			// A cover looked for under the old name is looked for again.
			if _, err := tx.Exec("delete from art where album_id=?1 and source in ('none','online') and exists(select 1 from album where id=?1 and key<>?2)", album, key); err != nil {
				return err
			}
			if _, err := tx.Exec("update album set key=?,name=? where id=?", key, name, album); err != nil {
				return err
			}
		}
	}

	var changed bool // some artists were joined or renamed
	if err := tx.QueryRow("select exists(select 1 from artist_join) or exists(select 1 from artist where own<>'')").Scan(&changed); err != nil {
		return err
	}
	for _, n := range l {
		e, err := loadEdit(tx, n.song)
		if err != nil {
			return err
		}
		album, own, err := albumOf(tx, n.i)
		if err != nil {
			return err
		}
		// The name and year follow edits, also where the key stays as it was.
		if _, err := tx.Exec("update album set name=? where id=?", n.i.album, own); err != nil {
			return err
		}
		_, mine := e["year"]
		_, theirs := e["o:year"]
		if ok := mine || theirs; ok || n.i.year > 0 {
			q := "update album set year=? where id=? and year=0"
			if ok {
				q = "update album set year=? where id=?"
			}
			if _, err := tx.Exec(q, n.i.year, own); err != nil {
				return err
			}
		}
		if album, err = joined(tx, own, n.song); err != nil {
			return err
		}
		if err := writeSong(tx, n.song, false, n.i, album, 0, e, changed); err != nil {
			return err
		}
		var artist int64
		if err := tx.QueryRow("select artist_id from song where id=?", n.song).Scan(&artist); err != nil {
			return err
		}
		if err := carry(tx, n.album, album, n.artist, artist); err != nil {
			return err
		}
		if n.i.title != n.title || n.i.artist != n.credit { // words found for other names may be another song's
			if _, err := tx.Exec("delete from lyric where song_id=? and source='LRCLIB'", n.song); err != nil {
				return err
			}
		}
	}
	return nil
}

// carry takes likes and pictures along when the last song leaves an album or artist.
func carry(tx *sql.Tx, album, toAlbum, artist, toArtist int64) error {
	do := func(gone string, from, to int64, qs ...string) error {
		if from == to {
			return nil
		}
		var left bool
		if err := tx.QueryRow(gone, from).Scan(&left); err != nil || left {
			return err
		}
		for _, q := range qs {
			if _, err := tx.Exec(q, to, from); err != nil {
				return err
			}
		}
		return nil
	}
	if err := do("select exists(select 1 from song where album_id=?)", album, toAlbum,
		"insert or ignore into user_album(user_id,album_id,liked) select user_id,?1,liked from user_album where album_id=?2",
		"insert or ignore into art(album_id,source,body,at) select ?1,source,body,at from art where album_id=?2"); err != nil {
		return err
	}
	return do("select exists(select 1 from song_artist where artist_id=?)", artist, toArtist,
		"insert or ignore into user_artist(user_id,artist_id,liked) select user_id,?1,liked from user_artist where artist_id=?2",
		"insert or ignore into artist_art(artist_id,source,body,credit,link,at) select ?1,source,body,credit,link,at from artist_art where artist_id=?2")
}

// ---------- Changes by people

// A change remembers the edits of each song before and after, so it can be undone.
type delta struct {
	Song          int64 `json:"song,string"`
	Before, After edits
}

type Change struct {
	ID    int64  `json:"id,string"`
	At    int64  `json:"at"`
	Kind  string `json:"kind"` // "edit", "reset", "tidy" or "found"
	Label string `json:"label"`
	Songs int    `json:"songs"`
}

func (s *Store) Changes(limit int) ([]Change, error) {
	return list(s.r, func(r *sql.Rows, c *Change) error { return r.Scan(&c.ID, &c.At, &c.Kind, &c.Label, &c.Songs) },
		"select id,at,kind,label,songs from change order by at desc, rowid desc limit ?", limit)
}

func record(tx *sql.Tx, kind, label string, songs int, l []delta, years ...yearDelta) (Change, error) {
	c := Change{newID(), time.Now().UnixMilli(), kind, label, songs}
	b, err := json.Marshal(logged{l, years})
	if err == nil {
		_, err = tx.Exec("insert into change(id,at,kind,label,songs,data) values(?,?,?,?,?,?)", c.ID, c.At, c.Kind, c.Label, c.Songs, string(b))
	}
	return c, err
}

// change applies f to the edits of each song, saves them and records what happened.
func (s *Store) change(kind, label string, ids []int64, f func(edits, info)) (Change, error) {
	return s.changing(kind, label, ids, saver{}, f)
}

func (s *Store) changing(kind, label string, ids []int64, with saver, f func(edits, info)) (c Change, err error) {
	if err = s.fillRaw(ids); err != nil {
		return
	}
	err = s.tx(func(tx *sql.Tx) error {
		if with.first != nil {
			if err := with.first(tx); err != nil {
				return err
			}
		}
		years, err := yearsOf(tx)
		if err != nil {
			return err
		}
		var l []delta
		var changed, newYear, noYear []int64
		from := map[int64]int64{} // the album each song was on
		for _, id := range ids {
			r, ok, err := loadRaw(tx, id)
			if err != nil {
				return err
			}
			if !ok {
				return say(409, "Grooly cannot read the file of one of these songs, so nothing was changed.")
			}
			e, err := loadEdit(tx, id)
			if err != nil {
				return err
			}
			before := edits{}
			for k, v := range e {
				before[k] = v
			}
			f(e, effective(r, e, tidying(tx)))
			if mapsEqual(before, e) && !with.always {
				continue
			}
			if err := saveEdit(tx, id, e); err != nil {
				return err
			}
			l, changed = append(l, delta{id, before, e}), append(changed, id)
			var on int64
			if err := tx.QueryRow("select album_id from song where id=?", id).Scan(&on); err != nil {
				return err
			}
			from[id] = on
			was, had := yearEdit(before)
			if y, has := yearEdit(e); has && (!had || was != y) {
				newYear = append(newYear, id)
			} else if had && !has {
				noYear = append(noYear, id)
			}
		}
		if len(l) == 0 {
			return nil
		}
		if err := s.resettle(tx, changed); err != nil {
			return err
		}
		// First the album that is shown, so that the year and the cover go to that one.
		if err := joinAlbums(tx); err != nil {
			return err
		}
		for _, id := range newYear { // an album that was joined to another is shown with that one's year
			e, err := loadEdit(tx, id)
			if err != nil {
				return err
			}
			y, _ := yearEdit(e)
			n, _ := strconv.Atoi(y)
			if _, err := tx.Exec("update album set year=? where id=(select album_id from song where id=?)", n, id); err != nil {
				return err
			}
		}
		if err := yearAgain(tx, noYear); err != nil {
			return err
		}
		after, err := yearsOf(tx)
		if err != nil {
			return err
		}
		// An album that is new now may take in the songs of the old one, so it goes back to the old one's year.
		for _, id := range changed {
			var on int64
			if err := tx.QueryRow("select album_id from song where id=?", id).Scan(&on); err != nil {
				return err
			}
			if _, there := years[on]; !there {
				years[on] = years[from[id]]
			}
		}
		var moved []yearDelta
		for id, y := range after {
			if was, there := years[id]; there && was != y {
				moved = append(moved, yearDelta{id, was, y})
			}
		}
		if label == "" { // one song by its title, several by their album when they share one
			q := "select title from song where id=?"
			if len(changed) > 1 {
				q = "select case when (select count(distinct album_id) from song where id in (select value from json_each(?2)))=1 then name else '' end from album where id=(select album_id from song where id=?1)"
			}
			args := []any{changed[0]}
			if len(changed) > 1 {
				b, _ := json.Marshal(changed)
				args = append(args, string(b))
			}
			if err := tx.QueryRow(q, args...).Scan(&label); err != nil {
				return err
			}
		}
		if c, err = record(tx, kind, label, len(l), l, moved...); err != nil || with.cover == nil {
			return err
		}
		var album int64
		if err := tx.QueryRow("select album_id from song where id=?", changed[0]).Scan(&album); err != nil {
			return err
		}
		return putArt(tx, c.ID, album, *with.cover)
	})
	if err == nil && c.ID != 0 {
		err = s.refresh()
	}
	return
}

func (s *Store) refresh() error {
	s.auto.clear()
	return s.finish()
}

func mapsEqual(a, b edits) bool {
	if len(a) != len(b) {
		return false
	}
	for k, v := range a {
		if w, ok := b[k]; !ok || w != v {
			return false
		}
	}
	return true
}

func shown(i info, k string) string {
	switch k {
	case "title":
		return i.title
	case "artist":
		return strings.Join(i.artists, "; ")
	case "album":
		return i.album
	case "albumArtist":
		return i.albumArtist
	case "genre":
		return i.genre
	case "lang":
		return i.lang
	}
	n := map[string]int{"year": i.year, "no": i.no, "disc": i.disc}[k]
	if n == 0 {
		return ""
	}
	return strconv.Itoa(n)
}

func checked(set map[string]string, songs int) (map[string]string, error) {
	out := map[string]string{}
	for k, v := range set {
		v = strings.TrimSpace(strings.ToValidUTF8(strings.ReplaceAll(v, "\x00", ""), ""))
		if !slices.Contains(fields, k) {
			return nil, say(400, "Grooly cannot change %q.", k)
		}
		if len([]rune(v)) > 300 {
			return nil, say(400, "That is too long.")
		}
		if v == "" && (k == "title" || k == "album") {
			return nil, say(400, "A song needs a title and an album.")
		}
		if (k == "year" || k == "no" || k == "disc") && v != "" {
			top := map[string]int{"year": 2200, "no": 999, "disc": 99}[k]
			if n, err := strconv.Atoi(v); err != nil || n < 0 || n > top {
				return nil, say(400, "%q is not a number Grooly can use here.", v)
			}
		}
		if (k == "title" || k == "no") && songs > 1 {
			return nil, say(400, "A title or track number can be changed one song at a time.")
		}
		out[k] = v
	}
	if len(out) == 0 {
		return nil, say(400, "There is nothing to change.")
	}
	return out, nil
}

// Edit sets the given fields on songs. A value equal to what Grooly would show anyway is not kept.
// Edit can also number the tracks from the start of their file names.
func (s *Store) Edit(ids []int64, set map[string]string, numbered ...bool) (Change, error) {
	if len(ids) == 0 || len(ids) > 2000 {
		return Change{}, say(400, "Choose the songs to change.")
	}
	no := map[int64]int{}
	if len(numbered) > 0 && numbered[0] {
		var err error
		if no, err = s.numbers(ids); err != nil {
			return Change{}, err
		}
		if len(no) == 0 && len(set) == 0 {
			return Change{}, say(400, "None of these file names starts with a number.")
		}
	}
	if len(set) > 0 || len(no) == 0 {
		var err error
		if set, err = checked(set, len(ids)); err != nil {
			return Change{}, err
		}
	}
	at := 0
	return s.change("edit", "", ids, func(e edits, now info) {
		if n := no[ids[at]]; n > 0 && strconv.Itoa(n) != shown(now, "no") {
			e["no"] = strconv.Itoa(n)
		}
		at++
		for k, v := range set {
			if v != shown(now, k) {
				e[k] = v
			}
		}
	})
}

// UseFile takes every correction off songs, so they show what their files say.
func (s *Store) UseFile(ids []int64) (Change, error) {
	if len(ids) == 0 || len(ids) > 2000 {
		return Change{}, say(400, "Choose the songs to change.")
	}
	return s.change("reset", "", ids, func(e edits, _ info) {
		clear(e)
		e["keep"] = "1"
	})
}

// Undo takes one change back. A field that was changed again since is left as it is now.
// restored are files that were put back before, so that they are read again.
func (s *Store) Undo(id int64, restored ...Wrote) (int, error) {
	n := 0
	err := s.tx(func(tx *sql.Tx) error {
		var kind, b string
		if err := tx.QueryRow("select kind,data from change where id=?", id).Scan(&kind, &b); err == sql.ErrNoRows {
			return say(404, "This change has already been undone.")
		} else if err != nil {
			return err
		}
		l, old, err := readLog(b)
		if err != nil {
			return err
		}
		for _, w := range restored {
			if err := written(tx, w); err != nil {
				return err
			}
		}
		var ids, noYear []int64
		for _, d := range l.Songs {
			var there bool
			if err := tx.QueryRow("select exists(select 1 from song where id=?)", d.Song).Scan(&there); err != nil {
				return err
			}
			if !there {
				continue
			}
			e, err := loadEdit(tx, d.Song)
			if err != nil {
				return err
			}
			keys := []string{"keep"}
			for _, k := range fields {
				keys = append(keys, k, "o:"+k)
			}
			_, dated := yearEdit(e)
			for _, k := range keys {
				was, had := d.Before[k]
				made, has := d.After[k]
				now, is := e[k]
				if had == has && was == made || is != has || now != made {
					continue
				}
				if had {
					e[k] = was
				} else {
					delete(e, k)
				}
			}
			if err := saveEdit(tx, d.Song, e); err != nil {
				return err
			}
			if _, still := yearEdit(e); dated && !still && old {
				noYear = append(noYear, d.Song)
			}
			ids = append(ids, d.Song)
		}
		if kind == "tidy" { // back to asking
			if _, err := tx.Exec("update setting set value='ask' where key='tidy'"); err != nil {
				return err
			}
			var err error
			if ids, err = list(tx, one[int64], "select song_id from song_file"); err != nil {
				return err
			}
		}
		n = len(ids)
		if err := s.resettle(tx, ids); err != nil {
			return err
		}
		if err := joinAlbums(tx); err != nil {
			return err
		}
		if err := yearAgain(tx, noYear); err != nil {
			return err
		}
		for _, y := range l.Years { // a year that was changed again since stays
			if _, err := tx.Exec("update album set year=? where id=? and year=?", y.Was, y.Album, y.Now); err != nil {
				return err
			}
		}
		if err := backArt(tx, id); err != nil {
			return err
		}
		_, err = tx.Exec("delete from change where id=?", id)
		return err
	})
	if err == nil {
		err = s.refresh()
	}
	return n, err
}

// ---------- The preview for a library that is already here

type NameChange struct {
	Field string `json:"field"`
	Was   string `json:"was"`
	Now   string `json:"now"`
}

type Proposal struct {
	Song    int64        `json:"id,string"`
	Path    string       `json:"path"`
	Changes []NameChange `json:"changes"`
	Kinds   []string     `json:"kinds"`
	Unsure  bool         `json:"unsure"`
}

var kindNames = map[int]string{Website: "website", TrackNo: "number", Quality: "quality", Remark: "remark"}

// Preview lists what tidying would change, without changing anything.
func (s *Store) Preview() ([]Proposal, error) {
	if s.Tidying() == "on" {
		return []Proposal{}, nil
	}
	if err := s.fillRaw(nil); err != nil {
		return nil, err
	}
	type row struct {
		song       int64
		data, path string
		edit       string
	}
	l, err := list(s.r, func(r *sql.Rows, x *row) error { return r.Scan(&x.song, &x.data, &x.path, &x.edit) },
		`select x.song_id,x.data,f.path,coalesce(e.data,'{}') from song_file x join file f on f.id=(select f.id from file f where f.song_id=x.song_id and f.missing=0 order by `+finest+` limit 1)
		left join song_edit e on e.song_id=x.song_id order by f.path`)
	if err != nil {
		return nil, err
	}
	out := []Proposal{}
	for _, x := range l {
		var r raw
		e := edits{}
		if err := json.Unmarshal([]byte(x.data), &r); err != nil {
			return nil, err
		}
		if err := json.Unmarshal([]byte(x.edit), &e); err != nil {
			return nil, err
		}
		if e["keep"] != "" {
			continue
		}
		was, now := effective(r, e, false), effective(r, e, true)
		p := Proposal{Song: x.song, Path: x.path, Kinds: []string{}}
		for _, k := range []string{"title", "artist", "album", "albumArtist"} {
			a, b := shown(was, k), shown(now, k)
			if k == "artist" { // as written, brackets and all
				a, b = was.artist, now.artist
			}
			if a != b {
				p.Changes = append(p.Changes, NameChange{k, a, b})
			}
		}
		if len(p.Changes) == 0 {
			continue
		}
		what := 0
		for n, v := range []string{r.Title, r.Artist, r.Album, r.AlbumArtist} {
			_, w := CleanName(v, r.No, n == 0)
			what |= w
		}
		for _, k := range []int{Website, TrackNo, Quality, Remark} {
			if what&k != 0 {
				p.Kinds = append(p.Kinds, kindNames[k])
			}
		}
		p.Unsure = what&Unsure != 0
		out = append(out, p)
	}
	return out, nil
}

// SetTidying turns tidying on or off for the whole library. Songs in skip keep their names.
func (s *Store) SetTidying(on bool, skip []int64) (c Change, err error) {
	if err = s.fillRaw(nil); err != nil {
		return
	}
	preview, err := s.Preview()
	if err != nil {
		return c, err
	}
	err = s.tx(func(tx *sql.Tx) error {
		value := "off"
		var l []delta
		if on {
			value = "on"
			for _, id := range skip {
				e, err := loadEdit(tx, id)
				if err != nil {
					return err
				}
				if e["keep"] != "" {
					continue
				}
				before := edits{}
				for k, v := range e {
					before[k] = v
				}
				e["keep"] = "1"
				var there bool
				if err := tx.QueryRow("select exists(select 1 from song where id=?)", id).Scan(&there); err != nil {
					return err
				}
				if !there {
					continue
				}
				if err := saveEdit(tx, id, e); err != nil {
					return err
				}
				l = append(l, delta{id, before, e})
			}
		}
		was := tidying(tx)
		if _, err := tx.Exec("insert into setting(key,value) values('tidy',?) on conflict(key) do update set value=excluded.value", value); err != nil {
			return err
		}
		ids, err := list(tx, one[int64], "select song_id from song_file")
		if err != nil {
			return err
		}
		if err := s.resettle(tx, ids); err != nil {
			return err
		}
		if on && !was {
			changed := 0
			for _, p := range preview {
				if !slices.Contains(skip, p.Song) {
					changed++
				}
			}
			c, err = record(tx, "tidy", "Tidied names", changed, l)
		}
		return err
	})
	if err == nil {
		err = s.refresh()
	}
	return
}

// These are the songs asked for that the person may see, in no particular order.
func (s *Store) These(uid int64, ids []int64) ([]Song, error) {
	b, _ := json.Marshal(ids)
	return s.songs(uid, "s.id in (select value from json_each(?)) and "+can(uid), string(b))
}

// ---------- One song in full

type Field struct {
	Value string `json:"value"`
	From  string `json:"from"` // "you", "tidied", "file", "name" or ""
	File  string `json:"file"` // what the file says
}

type Details struct {
	Fields map[string]Field `json:"fields"`
	Edited bool             `json:"edited"`
	Kept   bool             `json:"kept"` // the file's own details are asked for
	Path   string           `json:"path,omitempty"`
	Kbps   int              `json:"kbps"`
	Format string           `json:"format"`
	Size   int64            `json:"size"`
	Ms     int64            `json:"ms"`
}

func (s *Store) Details(uid, id int64) (d Details, err error) {
	if _, err = s.Song(uid, id); err != nil {
		return
	}
	if err = s.fillRaw([]int64{id}); err != nil {
		return
	}
	r, ok, err := loadRaw(s.r, id)
	if err != nil {
		return d, err
	}
	if !ok {
		return d, say(409, "Grooly cannot read this song's file just now.")
	}
	e, err := loadEdit(s.r, id)
	if err != nil {
		return d, err
	}
	now, plain := effective(r, e, tidying(s.r)), effective(r, edits{}, false)
	var genre, genreSrc, lang, langSrc string
	var year int
	if err = s.r.QueryRow("select s.genre,s.genre_src,s.lang,s.lang_src,al.year from song s join album al on al.id=s.album_id where s.id=?", id).Scan(&genre, &genreSrc, &lang, &langSrc, &year); err != nil {
		return
	}
	d.Fields = map[string]Field{}
	for _, k := range fields {
		f := Field{Value: shown(now, k), File: shown(plain, k), From: "file"}
		same := f.Value == f.File
		if k == "artist" {
			f.File = plain.artist
		}
		switch {
		case k == "genre":
			f.Value = genre
		case k == "lang":
			f.Value = lang
		case k == "year" && year > 0:
			f.Value = strconv.Itoa(year)
		}
		if k == "title" && r.Guess&guessTitle != 0 || k == "artist" && r.Guess&guessArtist != 0 || k == "album" && r.Guess&guessAlbum != 0 {
			f.From, f.File = "name", ""
		}
		if _, mine := e[k]; mine {
			f.From = "you"
		} else if _, theirs := e["o:"+k]; theirs {
			f.From = "online"
		} else if k != "genre" && k != "lang" && k != "year" && !same {
			f.From = "tidied"
		} else if k == "genre" && genreSrc == "artist" {
			f.From = "artist"
		} else if k == "lang" && (langSrc == "folder" || langSrc == "script") {
			f.From = langSrc
		}
		if f.Value == "" {
			f.From = ""
		}
		d.Fields[k] = f
	}
	for _, k := range fields {
		_, mine := e[k]
		_, theirs := e["o:"+k]
		d.Edited = d.Edited || mine || theirs
	}
	d.Kept = e["keep"] != ""
	err = s.r.QueryRow("select f.path,f.kbps,f.format,f.size,s.ms from file f join song s on s.id=f.song_id where s.id=? and f.missing=0 and "+open_(uid)+" order by "+finest+" limit 1", id).Scan(&d.Path, &d.Kbps, &d.Format, &d.Size, &d.Ms)
	return
}
