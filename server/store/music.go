package store

import (
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

type Song struct {
	ID        int64    `json:"id,string"`
	Title     string   `json:"title"`
	Artist    string   `json:"artist"`
	ArtistID  int64    `json:"artistId,string"`
	Album     string   `json:"album"`
	AlbumID   int64    `json:"albumId,string"`
	Disc      int      `json:"disc"`
	No        int      `json:"no"`
	Ms        int64    `json:"ms"`
	Year      int      `json:"year"`
	Genre     string   `json:"genre"`
	Lang      string   `json:"lang"`
	Plays     int      `json:"plays"`
	Last      int64    `json:"last"`
	Added     int64    `json:"added"`
	Liked     bool     `json:"liked"`
	Playable  bool     `json:"playable"`
	Why       string   `json:"why,omitempty"`
	Path      string   `json:"path"` // the best copy, for showing its folder and type
	Kbps      int      `json:"kbps"`
	Gain      *float64 `json:"gain,omitempty"` // decibels to turn it up or down, when known
	AlbumGain *float64 `json:"albumGain,omitempty"`
	Peak      float64  `json:"peak,omitempty"`
	Head      int64    `json:"head,omitempty"` // silence at the start, in ms
	Tail      int64    `json:"tail,omitempty"` // and at the end
}

// can is the one rule for what a person may see and play: a file that is there,
// in a folder that is not closed to them. Every list and every stream uses it.
func can(uid int64) string {
	return fmt.Sprintf("exists(select 1 from file f where f.song_id=s.id and f.missing=0 and %s)", open_(uid))
}

func open_(uid int64) string {
	return fmt.Sprintf("f.folder_id not in (select folder_id from folder_hide where user_id=%d)", uid)
}

func cols(uid int64) string {
	return "s.id,s.title,s.artist,s.artist_id,al.name,al.id,s.disc,s.no,s.ms,al.year,s.genre,s.lang,coalesce(us.plays,0),coalesce(us.last,0),s.added,coalesce(us.liked,0)>0,coalesce(bf.path,''),coalesce(bf.kbps,0),bf.gain,bf.album_gain,coalesce(bf.peak,0),coalesce(bf.head,0),coalesce(bf.tail,0)," + can(uid)
}

func from(uid int64) string {
	return fmt.Sprintf(" join album al on al.id=s.album_id left join user_song us on us.song_id=s.id and us.user_id=%d left join file bf on bf.id=(select f.id from file f where f.song_id=s.id and f.missing=0 and %s order by "+finest+" limit 1) ", uid, open_(uid))
}

// finest puts the copy worth playing first.
const finest = "f.format='flac' desc,f.kbps desc"

func (x *Song) into() []any {
	return []any{&x.ID, &x.Title, &x.Artist, &x.ArtistID, &x.Album, &x.AlbumID, &x.Disc, &x.No, &x.Ms, &x.Year, &x.Genre, &x.Lang, &x.Plays, &x.Last, &x.Added, &x.Liked, &x.Path, &x.Kbps, &x.Gain, &x.AlbumGain, &x.Peak, &x.Head, &x.Tail, &x.Playable}
}

func (s *Store) songs(uid int64, where string, args ...any) ([]Song, error) {
	return list(s.r, func(r *sql.Rows, x *Song) error { return r.Scan(x.into()...) }, "select "+cols(uid)+" from song s"+from(uid)+"where "+where, args...)
}

func (s *Store) Song(uid, id int64) (Song, error) {
	l, err := s.songs(uid, "s.id=? and "+can(uid), id)
	if err != nil {
		return Song{}, err
	}
	if len(l) == 0 {
		return Song{}, say(404, "This song is not here any more.")
	}
	return l[0], nil
}

// Songs lists by "title", "new", "plays" or "liked".
func (s *Store) Songs(uid int64, by, genre string, limit, skip int) ([]Song, error) {
	where, args := can(uid), []any{}
	if genre != "" {
		where, args = "s.genre=? and "+where, append(args, genre)
	}
	order := map[string]string{"new": "s.added desc,s.id", "plays": "us.plays desc,us.last desc", "liked": "us.liked desc"}[by]
	switch by {
	case "plays":
		where = "us.plays>0 and " + where
	case "liked":
		where = "us.liked>0 and " + where
	}
	if order == "" {
		order = "s.title collate nocase,s.id"
	}
	return s.songs(uid, where+" order by "+order+" limit ? offset ?", append(args, limit, skip)...)
}

type Album struct {
	ID       int64  `json:"id,string"`
	Name     string `json:"name"`
	Artist   string `json:"artist"`
	ArtistID int64  `json:"artistId,string"`
	Year     int    `json:"year"`
	Songs    int    `json:"songs"`
	Liked    bool   `json:"liked"`
}

func (s *Store) albums(uid int64, where string, args ...any) ([]Album, error) {
	return list(s.r, func(r *sql.Rows, a *Album) error {
		return r.Scan(&a.ID, &a.Name, &a.Artist, &a.ArtistID, &a.Year, &a.Songs, &a.Liked)
	}, fmt.Sprintf(`select al.id,al.name,coalesce(ar.name,''),coalesce(ar.id,0),al.year,(select count(*) from song s where s.album_id=al.id and %s),
		exists(select 1 from user_album ua where ua.album_id=al.id and ua.user_id=%d)
		from album al left join artist ar on ar.id=al.artist_id where exists(select 1 from song s where s.album_id=al.id and %s) and `, can(uid), uid, can(uid))+where, args...)
}

var heard = map[string]string{"plays": "sum(us.plays)", "last": "max(us.last)"}

func (s *Store) Albums(uid int64, by string, limit, skip int) ([]Album, error) {
	order := "al.name collate nocase,al.id"
	where := "1"
	switch by {
	case "new":
		order = "(select max(added) from song where album_id=al.id) desc,al.id"
	case "year":
		order = "al.year desc,al.name collate nocase,al.id"
	case "plays", "last":
		order = fmt.Sprintf("(select %s from song x join user_song us on us.song_id=x.id and us.user_id=%d where x.album_id=al.id) desc,al.name collate nocase,al.id", heard[by], uid)
	case "liked":
		where = fmt.Sprintf("al.id in (select album_id from user_album where user_id=%d)", uid)
	}
	return s.albums(uid, where+" order by "+order+" limit ? offset ?", limit, skip)
}

func (s *Store) Album(uid, id int64) (a Album, l []Song, err error) {
	id = s.real(id)
	al, err := s.albums(uid, "al.id=?", id)
	if err != nil {
		return
	}
	if len(al) == 0 {
		return a, nil, say(404, "This album is not here any more.")
	}
	l, err = s.songs(uid, "s.album_id=? and "+can(uid)+" order by s.disc,s.no,s.title", id)
	if err == nil {
		l, err = s.once(id, l)
	}
	al[0].Songs = len(l)
	return al[0], l, err
}

type Artist struct {
	ID      int64  `json:"id,string"`
	Name    string `json:"name"`
	Songs   int    `json:"songs"`
	Cover   int64  `json:"cover,string"` // an album to show when there is no picture
	Picture int64  `json:"picture"`      // when the picture was added; 0 for none
	Liked   bool   `json:"liked"`
}

func (s *Store) artists(uid int64, where string, args ...any) ([]Artist, error) {
	return list(s.r, func(r *sql.Rows, a *Artist) error {
		return r.Scan(&a.ID, &a.Name, &a.Songs, &a.Cover, &a.Picture, &a.Liked)
	},
		`select ar.id,ar.name,count(*) n,min(s.album_id),`+pictured+`,exists(select 1 from user_artist ua where ua.artist_id=ar.id and ua.user_id=`+fmt.Sprint(uid)+`) from artist ar join song_artist sa on sa.artist_id=ar.id join song s on s.id=sa.song_id where `+can(uid)+` and `+where, args...)
}

func (s *Store) Artists(uid int64, by string, limit, skip int) ([]Artist, error) {
	order, where := "ar.name collate nocase,ar.id", "1"
	switch by {
	case "liked":
		where = fmt.Sprintf("ar.id in (select artist_id from user_artist where user_id=%d)", uid)
	case "songs":
		order = "n desc,ar.name"
	case "yours": // the ones played most, then the ones with the most songs
		where = "ar.key not in ('" + various + "','unknownartist')"
		order = fmt.Sprintf("coalesce((select sum(us.plays) from song_artist x join user_song us on us.song_id=x.song_id and us.user_id=%d where x.artist_id=ar.id),0) desc,n desc,ar.name collate nocase,ar.id", uid)
	case "plays", "last":
		order = fmt.Sprintf("(select %s from song_artist x join user_song us on us.song_id=x.song_id and us.user_id=%d where x.artist_id=ar.id) desc,ar.name collate nocase,ar.id", heard[by], uid)
	}
	return s.artists(uid, where+" group by ar.id order by "+order+" limit ? offset ?", limit, skip)
}

type ArtistPage struct {
	Artist
	Top     []Song   `json:"top"`
	Albums  []Album  `json:"albums"`
	Appears []Album  `json:"appears"`
	Near    []Artist `json:"near"`  // often played in the same sitting
	Photo   string   `json:"photo"` // who took the picture, and its licence
	Link    string   `json:"link"`
	Own     string   `json:"own"` // the name in the files, when the owner corrected it
}

func (s *Store) Artist(uid, id int64, limit int) (p ArtistPage, err error) {
	id = s.realArtist(id)
	l, err := s.artists(uid, "ar.id=? group by ar.id", id)
	if err != nil {
		return
	}
	if len(l) == 0 {
		return p, say(404, "This artist is not here any more.")
	}
	p.Artist = l[0]
	mine := "s.id in (select song_id from song_artist where artist_id=?)"
	if p.Top, err = s.songs(uid, mine+" and "+can(uid)+" order by coalesce(us.plays,0) desc,al.year desc,s.disc,s.no limit ?", id, limit); err != nil {
		return
	}
	if p.Albums, err = s.albums(uid, "al.artist_id=? order by al.year desc,al.name", id); err != nil {
		return
	}
	p.Appears, err = s.albums(uid, "al.artist_id is not ? and al.id in (select s.album_id from song s where "+mine+") order by al.year desc,al.name", id, id)
	if err != nil {
		return
	}
	if err = s.r.QueryRow("select own from artist where id=?", id).Scan(&p.Own); err != nil {
		return
	}
	if p.Photo, p.Link, err = s.photo(id); err != nil {
		return
	}
	p.Near, err = s.near(uid, id, 8)
	return
}

func (s *Store) FindAlbums(uid int64, q string, limit int) ([]Album, error) {
	return s.albums(uid, `al.name like ? escape '\' order by al.name like ? escape '\' desc,length(al.name),al.name limit ?`, "%"+like(q)+"%", like(q)+"%", limit)
}

func (s *Store) FindArtists(uid int64, q string, limit int) ([]Artist, error) {
	return s.artists(uid, `ar.key<>'unknownartist' and ar.name like ? escape '\' group by ar.id order by ar.name like ? escape '\' desc,n desc limit ?`, "%"+like(q)+"%", like(q)+"%", limit)
}

func like(q string) string {
	return strings.NewReplacer(`\`, `\\`, "%", `\%`, "_", `\_`).Replace(strings.TrimSpace(q))
}

type Group struct {
	Name  string `json:"name"`
	Songs int    `json:"songs"`
}

func (s *Store) Genres(uid int64) ([]Group, error) {
	return list(s.r, func(r *sql.Rows, g *Group) error { return r.Scan(&g.Name, &g.Songs) },
		"select s.genre,count(*) n from song s where s.genre<>'' and "+can(uid)+" group by 1 order by n desc,1")
}

// LikeSong makes a song a favourite since at. One that already is keeps its place in the list.
func (s *Store) LikeSong(uid, id, at int64) error {
	if _, err := s.Song(uid, id); err != nil {
		return err
	}
	_, err := s.w.Exec("insert into user_song(user_id,song_id,liked) values(?,?,?) on conflict do update set liked=excluded.liked where liked=0", uid, id, at)
	return err
}

// UnlikeSong says since when the song was a favourite, so that undoing it can give its place back.
func (s *Store) UnlikeSong(uid, id int64) (was int64, err error) {
	if _, err = s.Song(uid, id); err != nil {
		return
	}
	if err = s.w.QueryRow("select liked from user_song where user_id=? and song_id=?", uid, id).Scan(&was); errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	} else if err != nil {
		return
	}
	_, err = s.w.Exec("update user_song set liked=0 where user_id=? and song_id=?", uid, id)
	return
}

func (s *Store) LikeAlbum(uid, id int64, on bool, now int64) (err error) {
	id = s.real(id)
	if _, _, err = s.Album(uid, id); err != nil {
		return
	}
	if on {
		_, err = s.w.Exec("insert into user_album(user_id,album_id,liked) values(?,?,?) on conflict do nothing", uid, id, now)
	} else {
		_, err = s.w.Exec("delete from user_album where user_id=? and album_id=?", uid, id)
	}
	return
}

// File returns the best copy of a song that this person may play.
func (s *Store) File(uid, song int64) (path, format string, ms int64, err error) {
	err = s.r.QueryRow("select f.path,f.format,(select ms from song where id=f.song_id) from file f where f.song_id=? and f.missing=0 and "+open_(uid)+" order by "+finest+" limit 1", song).Scan(&path, &format, &ms)
	if errors.Is(err, sql.ErrNoRows) {
		err = say(404, "This song is not here any more.")
	}
	return
}

// AlbumFiles are the files a cover may come from. version changes when they do.
// folder says whether a picture beside the files is about this album.
func (s *Store) AlbumFiles(uid, album int64) (paths []string, version int64, folder bool, err error) {
	album = s.real(album)
	paths, err = list(s.r, func(r *sql.Rows, p *string) error {
		var m int64
		err := r.Scan(p, &m)
		version = max(version, m)
		return err
	}, "select f.path,f.mtime from file f join song s on s.id=f.song_id where s.album_id=? and f.missing=0 and "+open_(uid)+" order by s.disc,s.no,f.id limit 3", album)
	if err != nil || len(paths) == 0 {
		return
	}
	// A picture lying in a folder of mixed songs belongs to none of them in particular.
	err = s.r.QueryRow("select 2*sum(s.album_id=?)>=count(*) from file f join song s on s.id=f.song_id where f.dir=? and f.missing=0", album, filepath.Dir(paths[0])).Scan(&folder)
	if folder {
		version = version<<1 | 1
	}
	return
}

// ---------- Folders

type Folder struct {
	ID      int64  `json:"id,string"`
	Path    string `json:"path"`
	Lang    string `json:"lang"`
	Scanned int64  `json:"scanned"`
	Songs   int    `json:"songs"`
	Missing int    `json:"missing"`
}

func (s *Store) Folders() ([]Folder, error) {
	return list(s.r, func(r *sql.Rows, f *Folder) error {
		return r.Scan(&f.ID, &f.Path, &f.Lang, &f.Scanned, &f.Songs, &f.Missing)
	}, `select id,path,lang,scanned,(select count(*) from file where folder_id=folder.id and missing=0),(select count(*) from file where folder_id=folder.id and missing=1) from folder order by path`)
}

func (s *Store) AddFolder(path, lang string) error {
	path = filepath.Clean(strings.TrimSpace(path))
	if !filepath.IsAbs(path) {
		return say(400, "Write the whole path, starting from the drive or from /.")
	}
	if st, err := os.Stat(path); err != nil || !st.IsDir() {
		return say(400, "Grooly cannot open this folder. Check the spelling, and that the drive is connected.")
	}
	l, err := s.Folders()
	if err != nil {
		return err
	}
	for _, f := range l {
		if inside(f.Path, path) || inside(path, f.Path) {
			return say(409, "This overlaps with a folder you already have: %s", f.Path)
		}
	}
	_, err = s.w.Exec("insert into folder(id,path,lang) values(?,?,?)", newID(), path, lang)
	return err
}

func inside(root, p string) bool {
	rel, err := filepath.Rel(root, p)
	return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))
}

func (s *Store) FolderLang(id int64, lang string) error {
	defer s.auto.clear()
	return s.tx(func(tx *sql.Tx) error {
		if _, err := tx.Exec("update folder set lang=? where id=?", lang, id); err != nil {
			return err
		}
		if lang == "" {
			return nil
		}
		_, err := tx.Exec("update song set lang=?,lang_src='folder' where lang_src<>'tag' and id in (select song_id from file where folder_id=?)", lang, id)
		return err
	})
}

// RemoveFolder forgets the folder but keeps plays, favourites and playlists, so adding it again brings all back.
func (s *Store) RemoveFolder(id int64) error {
	defer s.auto.clear()
	return s.tx(func(tx *sql.Tx) error {
		if _, err := tx.Exec("update file set missing=1,folder_id=0 where folder_id=?", id); err != nil {
			return err
		}
		if _, err := tx.Exec("delete from folder_hide where folder_id=?", id); err != nil {
			return err
		}
		_, err := tx.Exec("delete from folder where id=?", id)
		return err
	})
}

type Entry struct {
	Name  string `json:"name"`
	Path  string `json:"path"`
	Songs int    `json:"songs"` // in it and in the folders inside it
}

// Browse shows a music folder the way it is on disk. deep gives every song below it instead.
func (s *Store) Browse(uid int64, path string, deep bool) (dirs []Entry, songs []Song, err error) {
	roots, err := list(s.r, func(r *sql.Rows, e *Entry) error { return r.Scan(&e.Path, &e.Songs) },
		"select path,(select count(distinct song_id) from file where folder_id=f0.id and missing=0) from folder f0 where id not in (select folder_id from folder_hide where user_id=?) order by path", uid)
	if err != nil {
		return
	}
	dirs, songs = []Entry{}, []Song{}
	if path == "" {
		for _, r := range roots {
			r.Name = filepath.Base(r.Path)
			dirs = append(dirs, r)
		}
		return
	}
	path = filepath.Clean(path)
	ok := false
	for _, r := range roots {
		ok = ok || inside(r.Path, path)
	}
	if !ok {
		return nil, nil, say(404, "This folder is not here.")
	}
	sep := string(filepath.Separator)
	low, high := below(path)
	pre := low
	if deep {
		songs, err = s.songs(uid, "s.id in (select f.song_id from file f where f.missing=0 and (f.dir=? or f.dir>=? and f.dir<?) and "+open_(uid)+") order by bf.dir,s.disc,s.no,s.title", path, low, high)
		return
	}
	all, err := list(s.r, func(r *sql.Rows, e *Entry) error { return r.Scan(&e.Path, &e.Songs) },
		"select f.dir,count(distinct f.song_id) from file f where f.missing=0 and f.dir>=? and f.dir<? and "+open_(uid)+" group by 1 order by 1", low, high)
	if err != nil {
		return
	}
	at := map[string]int{} // "A", "A b" and "A/c" sort in that order, so the same name can come back later
	for _, d := range all {
		n, _, _ := strings.Cut(d.Path[len(pre):], sep)
		i, known := at[n]
		if !known {
			i = len(dirs)
			at[n] = i
			dirs = append(dirs, Entry{n, pre + n, 0})
		}
		dirs[i].Songs += d.Songs
	}
	songs, err = s.songs(uid, "s.id in (select f.song_id from file f where f.missing=0 and f.dir=? and "+open_(uid)+") order by s.disc,s.no,s.title", path)
	return
}

type Totals struct {
	Songs   int   `json:"songs"`
	Albums  int   `json:"albums"`
	Artists int   `json:"artists"`
	Ms      int64 `json:"ms"`
	Bytes   int64 `json:"bytes"`
	Missing int   `json:"missing"`
}

func (s *Store) Totals() (t Totals, err error) {
	err = s.r.QueryRow(`with s as (select * from song where id in (select song_id from file where missing=0))
		select count(*),count(distinct album_id),count(distinct artist_id),coalesce(sum(ms),0),(select coalesce(sum(size),0) from file where missing=0),
		(select count(*) from file where missing=1 and folder_id<>0) from s`).Scan(&t.Songs, &t.Albums, &t.Artists, &t.Ms, &t.Bytes, &t.Missing)
	return
}

// Lyric is what the search for a song's words came to. Body is empty when nothing was found.
type Lyric struct {
	Body, Source string
	English      string // the same words in English letters, typed by a person
	Music        bool   // the song has no words
	At           int64
}

func (s *Store) Lyric(song int64) (l Lyric) {
	s.r.QueryRow("select body,source,english,music,at from lyric where song_id=?", song).Scan(&l.Body, &l.Source, &l.English, &l.Music, &l.At)
	return
}

func (s *Store) SaveLyric(song int64, l Lyric) error {
	_, err := s.w.Exec("insert into lyric(song_id,body,source,english,music,at) values(?,?,?,?,?,?) on conflict do update set body=excluded.body,source=excluded.source,english=excluded.english,music=excluded.music,at=excluded.at", song, l.Body, l.Source, l.English, l.Music, l.At)
	return err
}
