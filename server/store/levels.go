package store

import (
	"context"
	"database/sql"
	"math"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"

	"go.senan.xyz/taglib"
)

// Level says how loud a file is: how many decibels to turn it up or down so that it
// sounds as loud as others. Album keeps the differences inside an album.
type Level struct {
	Gain, Album *float64
	Peak        float64 // the loudest sample, 1 being the most a file can hold; 0 when unknown
}

var decibels = regexp.MustCompile(`^\s*([+-]?\d+(?:\.\d+)?)`)

// levelOf reads what other programs have written into the tags: ReplayGain, the
// Opus way of writing it, or the volume note of iTunes.
func levelOf(tags map[string][]string) (l Level) {
	read := func(k string, scale, shift float64) *float64 {
		m := decibels.FindStringSubmatch(first(tags, k))
		if m == nil {
			return nil
		}
		v, err := strconv.ParseFloat(m[1], 64)
		if v = v*scale + shift; err != nil || math.Abs(v) > 40 {
			return nil
		}
		return &v
	}
	l.Gain, l.Album = read("REPLAYGAIN_TRACK_GAIN", 1, 0), read("REPLAYGAIN_ALBUM_GAIN", 1, 0)
	if p := read("REPLAYGAIN_TRACK_PEAK", 1, 0); p != nil && *p > 0 {
		l.Peak = *p
	}
	if l.Gain == nil { // in 1/256 dB, and 5 dB quieter than ReplayGain
		l.Gain, l.Album = read("R128_TRACK_GAIN", 1./256, 5), read("R128_ALBUM_GAIN", 1./256, 5)
	}
	if l.Gain == nil {
		for k, v := range tags {
			if !strings.HasSuffix(strings.ToUpper(k), "ITUNNORM") || len(v) == 0 {
				continue
			}
			f := strings.Fields(v[0])
			if len(f) < 2 {
				continue
			}
			a, e1 := strconv.ParseUint(f[0], 16, 32)
			b, e2 := strconv.ParseUint(f[1], 16, 32)
			if n := max(a, b); e1 == nil && e2 == nil && n > 0 {
				if g := -10 * math.Log10(float64(n)/1000); math.Abs(g) <= 40 {
					l.Gain = &g
				}
			}
		}
	}
	return
}

// ReadLevels looks once at files that were in the library before Grooly knew about loudness.
func (s *Store) ReadLevels(ctx context.Context) error {
	type file struct {
		id   int64
		path string
	}
	todo, err := list(s.r, func(r *sql.Rows, f *file) error { return r.Scan(&f.id, &f.path) }, "select id,path from file where level=0 and missing=0")
	if err != nil {
		return err
	}
	for part := range slices.Chunk(todo, 100) {
		found := make([]*Level, len(part))
		var wg sync.WaitGroup
		slots := make(chan struct{}, 3)
		for i, f := range part {
			wg.Go(func() {
				slots <- struct{}{}
				defer func() { recover(); <-slots }() // one damaged file must not stop the others
				if ctx.Err() != nil {
					return
				}
				if tags, err := taglib.ReadTags(f.path); err == nil {
					l := levelOf(tags)
					found[i] = &l
				}
			})
		}
		wg.Wait()
		if err := ctx.Err(); err != nil {
			return err
		}
		if err := s.tx(func(tx *sql.Tx) error {
			for i, l := range found {
				if l == nil {
					continue // perhaps the drive is away: look again next time
				}
				if _, err := tx.Exec("update file set level=1,gain=?,album_gain=?,peak=? where id=? and level=0", l.Gain, l.Album, l.Peak, part[i].id); err != nil {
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

// Levels counts the songs whose loudness is known, out of all this person can play.
func (s *Store) Levels(uid int64) (known, all int, err error) {
	err = s.r.QueryRow("select count(distinct case when f.gain is not null then f.song_id end),count(distinct f.song_id) from file f where f.missing=0 and "+open_(uid)).Scan(&known, &all)
	return
}

// ---------- Finding folders

type Place struct {
	Entry
	In string `json:"in"` // the folders above it
}

// roots are the music folders this person may look into.
func (s *Store) roots(uid int64) ([]string, error) {
	return list(s.r, one[string], "select path from folder where id not in (select folder_id from folder_hide where user_id=?) order by path", uid)
}

func rootOf(roots []string, path string) string {
	for _, r := range roots {
		if inside(r, path) {
			return r
		}
	}
	return ""
}

// FindFolders finds folders by name, at any depth.
func (s *Store) FindFolders(uid int64, q string, limit int) ([]Place, error) {
	ws := words(q)
	out := []Place{}
	if len(ws) == 0 {
		return out, nil
	}
	roots, err := s.roots(uid)
	if err != nil {
		return nil, err
	}
	dirs, err := list(s.r, func(r *sql.Rows, e *Entry) error { return r.Scan(&e.Path, &e.Songs) },
		"select f.dir,count(distinct f.song_id) from file f where f.missing=0 and "+open_(uid)+" group by 1")
	if err != nil {
		return nil, err
	}
	songs := map[string]int{}
	for _, d := range dirs {
		root := rootOf(roots, d.Path)
		if root == "" {
			continue
		}
		for p := d.Path; ; p = filepath.Dir(p) {
			songs[p] += d.Songs
			if p == root || len(p) <= len(root) {
				break
			}
		}
	}
	score := map[string]int{}
	for p, n := range songs {
		have, points := words(filepath.Base(p)), 0
		for i, w := range ws {
			at := slices.IndexFunc(have, func(h string) bool { return strings.HasPrefix(h, w) })
			if at < 0 {
				points = -1
				break
			}
			if at == i {
				points += 2
			}
			if have[at] == w {
				points++
			}
		}
		if points < 0 {
			continue
		}
		score[p] = points
		in := []string{}
		for root, d := rootOf(roots, p), p; d != root && len(d) > len(root); {
			d = filepath.Dir(d)
			in = append([]string{filepath.Base(d)}, in...)
		}
		out = append(out, Place{Entry{filepath.Base(p), p, n}, strings.Join(in, " / ")})
	}
	slices.SortFunc(out, func(a, b Place) int {
		if d := score[b.Path] - score[a.Path]; d != 0 {
			return d
		}
		if d := b.Songs - a.Songs; d != 0 {
			return d
		}
		return strings.Compare(a.Path, b.Path)
	})
	return out[:min(limit, len(out))], nil
}

type About struct {
	Trail []Entry `json:"trail"` // from the music folder down to this one
	Songs int     `json:"songs"`
	Ms    int64   `json:"ms"`
}

// About tells where a folder is and how much music is below it.
func (s *Store) About(uid int64, path string) (a About, err error) {
	a.Trail = []Entry{}
	roots, err := s.roots(uid)
	if err != nil || path == "" {
		return
	}
	path = filepath.Clean(path)
	root := rootOf(roots, path)
	if root == "" {
		return a, say(404, "This folder is not here.")
	}
	for p := path; ; p = filepath.Dir(p) {
		a.Trail = append([]Entry{{Name: filepath.Base(p), Path: p}}, a.Trail...)
		if p == root || len(p) <= len(root) {
			break
		}
	}
	low, high := below(path)
	err = s.r.QueryRow("select count(*),coalesce(sum(ms),0) from song where id in (select f.song_id from file f where f.missing=0 and (f.dir=? or f.dir>=? and f.dir<?) and "+open_(uid)+")", path, low, high).Scan(&a.Songs, &a.Ms)
	return
}

// below gives the first and the last name a folder inside path can have.
func below(path string) (low, high string) {
	sep := string(filepath.Separator)
	low = strings.TrimSuffix(path, sep) + sep
	return low, low[:len(low)-1] + string(rune(low[len(low)-1]+1))
}
