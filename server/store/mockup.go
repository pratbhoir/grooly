package store

// What the library still lacks, and small things that go with looking it up.

import (
	"database/sql"
	"encoding/json"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

// outdated drops what was found online for a detail the file has since been given anew.
// What a person typed stays.
func outdated(e edits, was, now raw) (dropped bool) {
	drop := func(k string, changed bool) {
		if _, ok := e["o:"+k]; ok && changed {
			delete(e, "o:"+k)
			dropped = true
		}
	}
	// A name made up from where the file lies is not a tag, so moving a file takes nothing away.
	drop("title", now.Guess&guessTitle == 0 && was.Title != now.Title)
	drop("artist", now.Guess&guessArtist == 0 && was.Artist != now.Artist)
	drop("album", now.Guess&guessAlbum == 0 && was.Album != now.Album)
	drop("albumArtist", now.AlbumArtist != "" && was.AlbumArtist != now.AlbumArtist)
	drop("genre", now.Genre != "" && was.Genre != now.Genre)
	drop("year", now.Year != 0 && was.Year != now.Year)
	return
}

// Settle takes songs out of the review once a person has written their details.
func (s *Store) Settle(ids []int64) error {
	b, _ := json.Marshal(ids)
	_, err := s.w.Exec("update match set state='done' where state in ('check','sure','none','waiting') and song_id in (select value from json_each(?))", string(b))
	return err
}

// AskAll lines up every song to be looked up, but those the owner passed over and those in quiet folders.
func (s *Store) AskAll() (int, error) {
	res, err := s.w.Exec(`insert into match(song_id,state,replace,at,data) select s.id,'waiting',0,unixepoch()*1000,'[]' from song s where ` + wanted + `
		on conflict(song_id) do update set state='waiting',replace=0,at=excluded.at where match.state not in ('skipped','never')`)
	if err != nil {
		return 0, err
	}
	n, err := res.RowsAffected()
	return int(n), err
}

var fileNumber = regexp.MustCompile(`^\s*\(?(\d{1,3})\)?(?:\s*[-._)]\s*|\s+|$)`)

// numbers reads the track number each song's file name starts with.
func (s *Store) numbers(ids []int64) (map[int64]int, error) {
	out := map[int64]int{}
	for _, id := range ids {
		var path string
		err := s.r.QueryRow("select path from file f where song_id=? and missing=0 order by "+finest+" limit 1", id).Scan(&path)
		if err == sql.ErrNoRows {
			continue
		} else if err != nil {
			return nil, err
		}
		name := filepath.Base(path)
		if m := fileNumber.FindStringSubmatch(strings.TrimSuffix(name, filepath.Ext(name))); m != nil {
			n := 0
			for _, c := range m[1] {
				n = n*10 + int(c-'0')
			}
			if n > 0 {
				out[id] = n
			}
		}
	}
	return out, nil
}

type Problem struct {
	Song
	Reasons []string `json:"reasons"`
	Kinds   []string `json:"kinds"`
}

const guessed = "coalesce(json_extract(x.data,'$.Guess'),0)>0"
const coverless = "exists(select 1 from art a where a.album_id=s.album_id and a.source in ('none','off'))"

var problemKinds = map[string]string{
	"artist":  "s.artist='" + unknown + "'",
	"year":    "al.year=0",
	"cover":   coverless,
	"guessed": guessed,
}

var kinds = []string{"artist", "year", "cover", "guessed"}

func dropped(kind string) string {
	return "exists(select 1 from ignored i where i.song_id=s.id and i.kind='" + kind + "')"
}

// minds is true for a song with this problem, unless the owner said it does not matter.
func minds(kind string) string { return "(" + problemKinds[kind] + " and not " + dropped(kind) + ")" }

// shrugs is true for a song whose problem was set aside.
func shrugs(kind string) string { return "(" + problemKinds[kind] + " and " + dropped(kind) + ")" }

func anyKind(kind string, f func(string) string) string {
	if problemKinds[kind] != "" {
		return f(kind)
	}
	var all []string
	for _, k := range kinds {
		all = append(all, f(k))
	}
	return "(" + strings.Join(all, " or ") + ")"
}

// ProblemFolders lists the folders that hold a song with something lacking.
func (s *Store) ProblemFolders() ([]string, error) {
	paths, err := list(s.r, one[string], `select f.path from song s join album al on al.id=s.album_id left join song_file x on x.song_id=s.id join file f on f.song_id=s.id and f.missing=0 where `+anyKind("", func(k string) string { return problemKinds[k] }))
	if err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	out := []string{}
	for _, p := range paths {
		if d := filepath.Dir(p); !seen[d] {
			seen[d] = true
			out = append(out, d)
		}
	}
	slices.Sort(out)
	return out, nil
}

// Problems lists songs that lack something, and says what. in narrows it to one folder and those below it.
// With ignored it lists what the owner said does not matter instead. gone is how many songs have such.
func (s *Store) Problems(uid int64, kind, in string, limit int, ignored bool) (out []Problem, all, gone int, err error) {
	tables := ` from song s join album al on al.id=s.album_id left join song_file x on x.song_id=s.id where `
	place := ` and exists(select 1 from file f where f.song_id=s.id and f.missing=0`
	var args []any
	if in != "" {
		place += ` and substr(f.path,1,length(?1))=?1`
		args = append(args, under(in))
	}
	place += `)`
	if err = s.r.QueryRow("select count(*)"+tables+anyKind(kind, minds)+place, args...).Scan(&all); err != nil {
		return
	}
	if err = s.r.QueryRow("select count(*)"+tables+anyKind(kind, shrugs)+place, args...).Scan(&gone); err != nil {
		return
	}
	has := minds
	if ignored {
		has = shrugs
	}
	type row struct {
		id                         int64
		artist, year, cover, names bool
		guess                      int
	}
	cols := ""
	for _, k := range kinds {
		cols += "," + has(k)
	}
	l, err := list(s.r, func(r *sql.Rows, x *row) error {
		return r.Scan(&x.id, &x.artist, &x.year, &x.cover, &x.names, &x.guess)
	}, "select s.id"+cols+",coalesce(json_extract(x.data,'$.Guess'),0)"+tables+anyKind(kind, has)+place+" order by al.name collate nocase,al.id,s.disc,s.no,s.id limit "+strconv.Itoa(limit), args...)
	if err != nil {
		return
	}
	out = []Problem{}
	for _, x := range l {
		song, err := s.Song(uid, x.id)
		if err != nil {
			continue // in a folder this person has hidden
		}
		p := Problem{Song: song, Reasons: []string{}, Kinds: []string{}}
		add := func(kind, text string) { p.Kinds, p.Reasons = append(p.Kinds, kind), append(p.Reasons, text) }
		if x.artist {
			add("artist", "Unknown artist")
		}
		if x.year {
			add("year", "No year")
		}
		if x.cover {
			add("cover", "No cover")
		}
		var from []string
		for _, g := range []struct {
			flag int
			name string
		}{{guessTitle, "title"}, {guessArtist, "artist"}, {guessAlbum, "album"}} {
			if x.guess&g.flag != 0 {
				from = append(from, g.name)
			}
		}
		if x.names && len(from) > 0 {
			text := strings.Join(from, ", ")
			if n := len(from); n > 1 {
				text = strings.Join(from[:n-1], ", ") + " and " + from[n-1]
			}
			add("guessed", strings.ToUpper(text[:1])+text[1:]+" taken from the file or folder name")
		}
		out = append(out, p)
	}
	return out, all, gone, nil
}
