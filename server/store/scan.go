package store

import (
	"cmp"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"

	"go.senan.xyz/taglib"
)

// AudioTypes are the files Grooly recognises.
var AudioTypes = map[string]bool{".mp3": true, ".flac": true, ".m4a": true, ".ogg": true, ".opus": true, ".wav": true, ".wma": true, ".aiff": true}

// Folders that network drives keep for themselves.
var nasDirs = map[string]bool{"@eaDir": true, "#recycle": true, "$RECYCLE.BIN": true, "System Volume Information": true}

// Hidden says if a scan leaves out files and folders with this name.
func Hidden(name string) bool { return strings.HasPrefix(name, ".") || nasDirs[name] }

type found struct {
	path        string
	size, mtime int64
}

// walk lists folders in parallel, which matters on a network drive.
// bad holds folders that could not be read: their songs must not be called missing.
func walk(root string, workers int) (files []found, bad []string) {
	var mu sync.Mutex
	var wg sync.WaitGroup
	slots := make(chan struct{}, workers)
	var visit func(string)
	visit = func(dir string) {
		defer wg.Done()
		slots <- struct{}{}
		list, err := os.ReadDir(dir)
		var mine []found
		var broken bool
		for _, e := range list {
			if Hidden(e.Name()) || e.Type()&fs.ModeSymlink != 0 {
				continue
			}
			p := filepath.Join(dir, e.Name())
			if e.IsDir() {
				wg.Add(1)
				go visit(p)
			} else if AudioTypes[strings.ToLower(filepath.Ext(p))] {
				if i, e := e.Info(); e == nil {
					mine = append(mine, found{p, i.Size(), i.ModTime().UnixNano()})
				} else {
					broken = true
				}
			}
		}
		<-slots
		mu.Lock()
		files = append(files, mine...)
		if err != nil || broken {
			bad = append(bad, dir)
		}
		mu.Unlock()
	}
	wg.Add(1)
	go visit(root)
	wg.Wait()
	return
}

type info struct {
	found
	title, artist, album, albumArtist string
	artists                           []string
	genre, lang, langSrc              string
	albumKey, audio, format           string
	disc, no, year, kbps              int
	ms                                int64
	level                             Level
	guessed                           bool // the title or artist came from the file name
	raw                               raw  // what the file says, before any tidying or edits
	err                               error
}

var (
	number = regexp.MustCompile(`^\s*\d{1,3}\s*[-._ )]+\s*`)
	cdDir  = regexp.MustCompile(`(?i)^(cd|disc|disk)\s*\d+$`)
)

func first(t map[string][]string, k string) string {
	for _, v := range t[k] {
		if v = strings.TrimSpace(strings.ToValidUTF8(strings.ReplaceAll(v, "\x00", ""), "")); v != "" {
			return v
		}
	}
	return ""
}

func num(s string) int {
	s, _, _ = strings.Cut(s, "/")
	n, _ := strconv.Atoi(strings.TrimSpace(s))
	return max(n, 0)
}

func norm(s string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsLetter(r) || unicode.IsNumber(r) || unicode.IsMark(r) {
			return unicode.ToLower(r)
		}
		return -1
	}, s)
}

func read(root string, f found) (in info) {
	in.found = f
	in.format = strings.TrimPrefix(strings.ToLower(filepath.Ext(f.path)), ".")
	defer func() {
		if r := recover(); r != nil { // one damaged file must never stop a scan
			in.err = fmt.Errorf("damaged file: %v", r)
		}
	}()
	tags, err := taglib.ReadTags(f.path)
	in.err = err
	if p, e := taglib.ReadProperties(f.path); e == nil {
		in.ms, in.kbps = p.Length.Milliseconds(), int(p.BitRate)
	} else {
		in.err = errors.Join(in.err, e)
	}
	in.audio = audioKey(f)
	in.title, in.artist, in.album = first(tags, "TITLE"), first(tags, "ARTIST"), first(tags, "ALBUM")
	in.albumArtist = first(tags, "ALBUMARTIST")
	in.genre, in.lang, in.langSrc = kind(tags)
	in.level = levelOf(tags)
	in.no, in.disc = num(first(tags, "TRACKNUMBER")), max(num(first(tags, "DISCNUMBER")), 1)
	if y := first(tags, "DATE"); len(y) >= 4 {
		in.year = num(y[:4])
	}
	dir := filepath.Dir(f.path)
	if cdDir.MatchString(filepath.Base(dir)) {
		dir = filepath.Dir(dir)
	}
	r := &in.raw
	if in.title == "" {
		r.Guess |= guessTitle
	}
	if in.artist == "" {
		r.Guess |= guessArtist
	}
	r.Name = strings.TrimSuffix(filepath.Base(f.path), filepath.Ext(f.path))
	r.Dir = dir
	if rel, e := filepath.Rel(root, dir); e == nil && rel != "." {
		r.Top = strings.Split(rel, string(filepath.Separator))[0]
	}
	if in.title == "" || in.artist == "" {
		in.guessed = true
		name := strings.TrimSuffix(filepath.Base(f.path), filepath.Ext(f.path))
		if n := number.ReplaceAllString(name, ""); n != "" {
			name = n
		}
		if a, t, ok := strings.Cut(name, " - "); ok {
			if in.artist == "" {
				in.artist = strings.TrimSpace(a)
			}
			name = t
		}
		if in.title == "" {
			in.title = strings.TrimSpace(name)
		}
		if in.artist == "" {
			in.artist = "Unknown artist"
			if rel, e := filepath.Rel(root, dir); e == nil && rel != "." {
				in.artist = strings.Split(rel, string(filepath.Separator))[0]
			}
		}
	}
	in.artists = split(in.artist, tags["ARTIST"], tags["ARTISTS"])
	if in.album == "" {
		in.album = filepath.Base(dir)
		r.Guess |= guessAlbum
	}
	r.Title, r.Artist, r.Album, r.AlbumArtist, r.Artists = in.title, in.artist, in.album, in.albumArtist, in.artists
	r.Tags = slices.Concat(tags["ARTIST"], tags["ARTISTS"])
	r.Genre, r.Lang, r.LangSrc, r.Disc, r.No, r.Year = in.genre, in.lang, in.langSrc, in.disc, in.no, in.year
	return
}

// settleLang decides the language from the tag, the folder or the script of the name.
func (i *info) settleLang(folder string) {
	if i.langSrc == "you" {
		return
	}
	if i.langSrc != "tag" && folder != "" {
		i.lang, i.langSrc = folder, "folder"
	} else if i.lang == "" {
		if i.lang = script(i.title + " " + i.album); i.lang != "" {
			i.langSrc = "script"
		}
	}
}

// albumOf finds or makes the album a song belongs to by its names. own is that album,
// album the one it was joined into, which is the same when nobody joined it.
func albumOf(tx *sql.Tx, i info) (album, own int64, err error) {
	if own, err = upsert(tx, "album", i.albumKey, i.album); err != nil {
		return
	}
	if i.albumArtist != "" {
		a, err := artistID(tx, i.albumArtist)
		if err != nil {
			return 0, 0, err
		}
		if _, err = tx.Exec("update album set own_id=?1,artist_id=coalesce((select to_id from artist_join where from_id=?1),?1) where id=?2", a, own); err != nil {
			return 0, 0, err
		}
	}
	album, err = joined(tx, own, 0)
	return
}

// writeSong saves a song's names. changed says that some artists were joined or renamed.
func writeSong(tx *sql.Tx, song int64, fresh bool, i info, album, added int64, e edits, changed bool) (err error) {
	var by []int64
	for _, n := range i.artists {
		id, err := artistID(tx, n)
		if err != nil {
			return err
		}
		if !slices.Contains(by, id) {
			by = append(by, id)
		}
	}
	artist := by[0]
	gsrc := ""
	if i.genre != "" {
		gsrc = "tag"
		if _, theirs := e["o:genre"]; theirs {
			gsrc = "online"
		}
		if _, mine := e["genre"]; mine {
			gsrc = "you"
		}
	} else if _, mine := e["genre"]; mine {
		gsrc = "you" // emptied by a person: not filled in again
	}
	if fresh {
		_, err = tx.Exec("insert into song(id,title,artist,artist_id,own_artist,own_id,album_id,disc,no,ms,added,genre,genre_src,lang,lang_src) values(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
			song, i.title, i.artist, artist, i.artist, artist, album, i.disc, i.no, i.ms, added, i.genre, gsrc, i.lang, i.langSrc)
	} else {
		if _, err = tx.Exec("update song set title=?,artist=?,artist_id=?,own_artist=?,own_id=?,album_id=?,disc=?,no=?,ms=?,genre=?,genre_src=?,lang=?,lang_src=? where id=?",
			i.title, i.artist, artist, i.artist, artist, album, i.disc, i.no, i.ms, i.genre, gsrc, i.lang, i.langSrc, song); err != nil {
			return err
		}
		for _, t := range []string{"song_artist", "credit"} {
			if _, err = tx.Exec("delete from "+t+" where song_id=?", song); err != nil {
				return err
			}
		}
		_, err = tx.Exec("delete from find where rowid=?", song)
	}
	if err != nil {
		return err
	}
	for _, a := range by {
		for _, t := range []string{"song_artist", "credit"} {
			if _, err = tx.Exec("insert into "+t+"(song_id,artist_id) values(?,?)", song, a); err != nil {
				return err
			}
		}
	}
	if _, err = tx.Exec("insert into find(rowid,title,artist,album) values(?,?,?,?)", song, i.title, i.artist, i.album); err != nil {
		return err
	}
	if changed {
		err = settle(tx, song)
	}
	return err
}

// audioKey identifies the sound itself, leaving out tags, so a song is still
// recognised after it is moved or its tags are corrected. "" means unknown.
func audioKey(f found) string {
	h, err := os.Open(f.path)
	if err != nil {
		return ""
	}
	defer h.Close()
	b := make([]byte, 64<<10)
	n, _ := io.ReadFull(h, b[:42])
	switch {
	case n == 42 && string(b[:4]) == "fLaC":
		if md5 := b[26:42]; strings.Trim(string(md5), "\x00") != "" {
			return "flac:" + hex.EncodeToString(md5)
		}
		return ""
	case n == 42 && string(b[4:8]) == "ftyp":
		if start, end := soundBox(h, f.size); end-start >= 1024 {
			return part("m4a:", h, b, start, end)
		}
		return ""
	case !strings.EqualFold(filepath.Ext(f.path), ".mp3"):
		return ""
	}
	start, end := mp3Sound(h, f.size)
	if end-start < 1024 {
		return ""
	}
	return part("mp3:", h, b, start, end)
}

// mp3Sound finds where the sound of an MP3 lies between its tags.
func mp3Sound(h io.ReaderAt, size int64) (start, end int64) {
	b := make([]byte, 42)
	n, _ := h.ReadAt(b, 0)
	start, end = 0, size
	for n == 42 && string(b[:3]) == "ID3" {
		start += 10 + int64(b[6]&127)<<21 + int64(b[7]&127)<<14 + int64(b[8]&127)<<7 + int64(b[9]&127)
		if b[5]&0x10 != 0 {
			start += 10
		}
		n, _ = h.ReadAt(b, start)
	}
	for more := true; more && end-start > 128; { // some programs leave several tags at the end
		more = false
		if n, _ = h.ReadAt(b[:3], end-128); n == 3 && string(b[:3]) == "TAG" {
			end, more = end-128, true
		}
		if n, _ = h.ReadAt(b[:32], end-32); n == 32 && string(b[:8]) == "APETAGEX" {
			if size := int64(binary.LittleEndian.Uint32(b[12:])); size >= 32 {
				end, more = end-size, true
				if b[23]&0x80 != 0 {
					end -= 32
				}
			}
		}
	}
	return
}

// soundBox finds where an MP4 file keeps its sound.
func soundBox(h io.ReaderAt, size int64) (start, end int64) {
	b := make([]byte, 16)
	for at := int64(0); at+16 <= size; {
		if _, err := h.ReadAt(b, at); err != nil {
			return 0, 0
		}
		n, head := int64(binary.BigEndian.Uint32(b)), int64(8)
		if n == 1 {
			n, head = int64(binary.BigEndian.Uint64(b[8:])), 16
		} else if n == 0 {
			n = size - at
		}
		if n < head || n > size-at {
			return 0, 0
		}
		if string(b[4:8]) == "mdat" {
			return at + head, at + n
		}
		at += n
	}
	return 0, 0
}

// part hashes the length and three pieces, which is enough and quick over a network.
func part(kind string, h io.ReaderAt, b []byte, start, end int64) string {
	sum := sha256.New()
	fmt.Fprint(sum, end-start, ";")
	for _, at := range []int64{start, start + (end-start)/2, max(start, end-int64(len(b)))} {
		n, err := h.ReadAt(b[:min(int64(len(b)), end-at)], at)
		if err != nil && err != io.EOF {
			return ""
		}
		sum.Write(b[:n])
	}
	return kind + hex.EncodeToString(sum.Sum(nil)[:16])
}

type Report struct {
	Files, New, Changed, Moved, Copies, Missing, Back, Unreadable, Guessed, NoAudioKey int
	BadFolders                                                                         []string
	Problems                                                                           []string
	List, Total                                                                        time.Duration
}

type row struct {
	id, song, folder, size, mtime int64
	missing                       bool
	path, audio                   string
}

// Scan reads one music folder and records what changed.
func (s *Store) Scan(ctx context.Context, folder Folder, workers int, progress func(done, all int)) (rep Report, err error) {
	t0, root := time.Now(), folder.Path
	if _, err = os.ReadDir(root); err != nil {
		return rep, fmt.Errorf("the music folder cannot be read, so nothing was changed: %w", err)
	}
	files, bad := walk(root, workers)
	rep.Files, rep.BadFolders, rep.List = len(files), bad, time.Since(t0)

	known, sounds, here := map[string]*row{}, map[string]*row{}, 0
	rows, err := s.w.QueryContext(ctx, "select path,id,song_id,folder_id,size,mtime,missing,audio from file")
	if err != nil {
		return rep, err
	}
	for rows.Next() {
		r := &row{}
		if err = rows.Scan(&r.path, &r.id, &r.song, &r.folder, &r.size, &r.mtime, &r.missing, &r.audio); err != nil {
			rows.Close()
			return rep, err
		}
		known[r.path] = r
		if r.folder == folder.ID {
			here++
		}
		if r.audio != "" {
			sounds[r.audio] = r
		}
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return rep, err
	}
	if len(files) == 0 && here > 0 {
		return rep, errors.New("the music folder is empty, which usually means the drive is not connected; nothing was changed")
	}

	seen := make(map[string]bool, len(files))
	var todo []found
	var back []int64
	for _, f := range files {
		seen[f.path] = true
		if r := known[f.path]; r == nil || r.size != f.size || r.mtime != f.mtime {
			todo = append(todo, f)
		} else if r.missing || r.folder != folder.ID {
			back = append(back, r.id)
		}
	}
	unsure := func(p string) bool {
		for _, d := range bad {
			if strings.HasPrefix(p, d+string(filepath.Separator)) {
				return true
			}
		}
		return false
	}
	gone := map[string][]*row{} // by sound, so a moved file finds its song
	goneAt := map[*row]bool{}
	for p, r := range known {
		if mine := r.folder == folder.ID; !seen[p] && (mine && !unsure(p) || !mine && r.missing) {
			if mine {
				goneAt[r] = true
			}
			if r.audio != "" {
				gone[r.audio] = append(gone[r.audio], r)
			}
		}
	}

	// Read tags in parallel; save in batches from one place.
	in, out := make(chan found), make(chan info, workers)
	ctx, stop := context.WithCancel(ctx)
	defer stop()
	var wg sync.WaitGroup
	for range workers {
		wg.Go(func() {
			for f := range in {
				select {
				case out <- read(root, f):
				case <-ctx.Done():
					return
				}
			}
		})
	}
	go func() {
		defer func() { close(in); wg.Wait(); close(out) }()
		for _, f := range todo {
			select {
			case in <- f:
			case <-ctx.Done():
				return
			}
		}
	}()

	p := &putter{known: known, sounds: sounds, gone: gone, goneAt: goneAt, folder: folder, rep: &rep, now: t0}
	done := 0
	var batch []info
	save := func() error {
		if len(batch) == 0 {
			return nil
		}
		err := s.tx(func(tx *sql.Tx) error {
			for _, i := range batch {
				if err := p.put(tx, i); err != nil {
					return fmt.Errorf("%s: %w", i.path, err)
				}
			}
			return nil
		})
		batch = batch[:0]
		return err
	}
	for i := range out {
		done++
		if i.err != nil {
			rep.Unreadable++
			rep.Problems = append(rep.Problems, i.path+": "+i.err.Error())
		}
		if i.guessed {
			rep.Guessed++
		}
		if i.audio == "" {
			rep.NoAudioKey++
		}
		if batch = append(batch, i); len(batch) >= 200 {
			if err = save(); err != nil {
				return rep, err
			}
		}
		if progress != nil {
			progress(done, len(todo))
		}
	}
	if err = ctx.Err(); err != nil {
		return rep, err
	}
	if err = save(); err != nil {
		return rep, err
	}
	err = s.tx(func(tx *sql.Tx) error {
		for r := range goneAt {
			if !r.missing {
				rep.Missing++
				if _, err := tx.Exec("update file set missing=1 where id=?", r.id); err != nil {
					return err
				}
			}
		}
		for _, id := range back {
			rep.Back++
			if _, err := tx.Exec("update file set missing=0,folder_id=? where id=?", folder.ID, id); err != nil {
				return err
			}
		}
		return nil
	})
	if err == nil && (len(todo) > 0 || len(back) > 0) {
		err = s.finish()
	}
	if err == nil {
		err = s.fillRaw(nil) // songs from before their details were kept
	}
	if err == nil {
		_, err = s.w.Exec("update folder set scanned=? where id=?", time.Now().UnixMilli(), folder.ID)
		s.auto.clear()
	}
	rep.Total = time.Since(t0)
	return rep, err
}

func upsert(tx *sql.Tx, table, key, name string) (id int64, err error) {
	err = tx.QueryRow("select id from "+table+" where key=?", key).Scan(&id)
	if err == sql.ErrNoRows {
		id = newID()
		_, err = tx.Exec("insert into "+table+"(id,key,name) values(?,?,?)", id, key, name)
	}
	return
}

type putter struct {
	known, sounds map[string]*row
	gone          map[string][]*row
	goneAt        map[*row]bool
	folder        Folder
	rep           *Report
	now           time.Time
}

func artistID(tx *sql.Tx, name string) (int64, error) {
	return upsert(tx, "artist", cmp.Or(norm(name), name), name)
}

func (p *putter) put(tx *sql.Tx, i info) (err error) {
	known, gone, goneAt, rep := p.known, p.gone, p.goneAt, p.rep
	// Which names it gets depends on edits, which belong to a song: find that first by the file.
	of := func(song int64) (info, edits, error) {
		e := edits{}
		if song != 0 {
			var err error
			if e, err = loadEdit(tx, song); err != nil {
				return i, nil, err
			}
			was, had, err := loadRaw(tx, song)
			if err != nil {
				return i, nil, err
			}
			if had && outdated(e, was, i.raw) {
				if err := saveEdit(tx, song, e); err != nil {
					return i, nil, err
				}
			}
		}
		x := effective(i.raw, e, tidying(tx))
		x.found, x.ms, x.kbps, x.level, x.audio, x.format = i.found, i.ms, i.kbps, i.level, i.audio, i.format
		x.settleLang(p.folder.Lang)
		return x, e, nil
	}
	var guess int64
	if r := known[i.path]; r != nil {
		guess = r.song
	} else if l := gone[i.audio]; i.audio != "" && len(l) > 0 {
		guess = l[0].song
	}
	named, _, err := of(guess)
	if err != nil {
		return err
	}
	_, own, err := albumOf(tx, named)
	if err != nil {
		return err
	}
	album, err := joined(tx, own, 0)
	if err != nil {
		return err
	}

	// Which song is this? The same path, else a file that vanished with the same sound,
	// else another copy of a song on this album, else a new one.
	var file, song int64
	if r := known[i.path]; r != nil {
		file, song = r.id, r.song
		rep.Changed++
		if i.audio != "" && r.audio != "" && i.audio != r.audio {
			// Different sound under the same name: a better copy keeps the song, another title does not.
			// Compared with what the old file said, so tidying and edits do not look like another song.
			before, had, err := loadRaw(tx, song)
			if err != nil {
				return err
			}
			title := before.Title
			if !had {
				if err = tx.QueryRow("select title from song where id=?", song).Scan(&title); err != nil {
					return err
				}
			}
			if norm(title) != norm(i.raw.Title) && norm(title) != norm(named.title) {
				song = 0
				if o := p.sounds[i.audio]; o != nil && o != r { // two files swapped names
					song = o.song
				}
			}
		}
	} else if l := gone[i.audio]; i.audio != "" && len(l) > 0 {
		pick := 0
		for n, r := range l {
			if filepath.Base(r.path) == filepath.Base(i.path) {
				pick = n
			}
		}
		r := l[pick]
		gone[i.audio] = append(l[:pick:pick], l[pick+1:]...)
		delete(goneAt, r)
		file, song = r.id, r.song
		rep.Moved++
	} else if i.audio != "" {
		err = tx.QueryRow("select s.id from file f join song s on s.id=f.song_id where f.audio=? and s.album_id=? limit 1", i.audio, album).Scan(&song)
		if err == nil {
			rep.Copies++
		} else if err != sql.ErrNoRows {
			return err
		}
	}
	if song != 0 {
		if album, err = joined(tx, own, song); err != nil {
			return err
		}
	} else if album != own { // new here, and its album was joined to another
		defer func() {
			if err == nil {
				_, err = tx.Exec("insert or replace into album_move(song_id,from_id,to_id) values(?,?,?)", song, own, album)
			}
		}()
	}
	n, e, err := of(song)
	if err != nil {
		return err
	}
	if n.albumKey != named.albumKey { // the song turned out to be another one, with other edits
		if _, own, err = albumOf(tx, n); err != nil {
			return err
		}
		if album, err = joined(tx, own, song); err != nil {
			return err
		}
	}
	if n.year > 0 {
		q := "update album set year=? where id=? and year=0"
		_, mine := e["year"]
		if _, theirs := e["o:year"]; mine || theirs {
			q = "update album set year=? where id=?"
		}
		if _, err = tx.Exec(q, n.year, own); err != nil {
			return err
		}
	}
	var changed bool // some artists were joined or renamed
	if err = tx.QueryRow("select exists(select 1 from artist_join) or exists(select 1 from artist where own<>'')").Scan(&changed); err != nil {
		return err
	}
	fresh, added := song == 0, p.now.UnixMilli()
	if fresh {
		song = newID()
		rep.New++
		if p.folder.Scanned == 0 { // the first scan of a folder: go by the age of the file
			added = min(added, i.mtime/1e6)
		}
	}
	if err = writeSong(tx, song, fresh, n, album, added, e, changed); err != nil {
		return err
	}
	if err = saveRaw(tx, song, i.raw); err != nil {
		return err
	}
	if file == 0 {
		file = newID()
	}
	_, err = tx.Exec(`insert into file(id,song_id,folder_id,path,dir,size,mtime,kbps,format,audio,level,gain,album_gain,peak) values(?,?,?,?,?,?,?,?,?,?,1,?,?,?)
		on conflict(id) do update set song_id=excluded.song_id,folder_id=excluded.folder_id,path=excluded.path,dir=excluded.dir,size=excluded.size,mtime=excluded.mtime,
		kbps=excluded.kbps,format=excluded.format,audio=excluded.audio,missing=0,level=1,gain=excluded.gain,album_gain=excluded.album_gain,peak=excluded.peak,head=0,tail=0`,
		file, song, p.folder.ID, i.path, filepath.Dir(i.path), i.size, i.mtime, i.kbps, i.format, i.audio, i.level.Gain, i.level.Album, i.level.Peak)
	return err
}

// finish names the artist of albums that did not state one, and refreshes the
// word list behind "did you mean".
func (s *Store) finish() error {
	return s.tx(func(tx *sql.Tx) error {
		various, err := upsert(tx, "artist", "variousartists", "Various artists")
		if err != nil {
			return err
		}
		if _, err = tx.Exec(`with a as (select album_id, min(artist_id) one, max(artist_id) other from song group by album_id)
			update album set artist_id=case when a.one=a.other then a.one else ? end from a
			where a.album_id=album.id and album.key like '%|dir:%'`, various); err != nil {
			return err
		}
		if err = joinAlbums(tx); err != nil {
			return err
		}
		for _, q := range []string{
			// Songs without a genre take the one their artist has most.
			`update song set genre='', genre_src='' where genre_src='artist'`,
			`with g as (select artist_id, genre, count(*) n from song where genre<>'' group by 1,2), m as (select artist_id, genre, max(n) from g group by 1)
			 update song set genre=m.genre, genre_src='artist' from m where m.artist_id=song.artist_id and song.genre='' and song.genre_src=''`,
			"delete from word",
			"insert into word(w,uses) select term,doc from findwords where length(term)>1",
		} {
			if _, err := tx.Exec(q); err != nil {
				return err
			}
		}
		return nil
	})
}

// joinAlbums mends albums that careless tags have split: some files name the album
// artist and others not, or every track names another one. Songs in one folder, with
// one album name and one artist, are one album. Two "Greatest Hits" in a folder of
// mixed music stay two, as their artists differ.
func joinAlbums(tx *sql.Tx) error {
	type album struct {
		id, artist int64
		name       string
		own        bool // the album artist is the artist of the songs
		songs      int
	}
	albums := map[int64]*album{}
	groups := map[string][]int64{}
	rows, err := tx.Query(`select a.id, substr(a.key,1,instr(a.key,'|')), a.key=substr(a.key,1,instr(a.key,'|'))||r.key, o.artist, o.n, f.dir
		from (select album_id, min(own_id) artist, count(*) n from song group by album_id having min(own_id)=max(own_id)) o
		join album a on a.id=o.album_id join artist r on r.id=o.artist
		join song s on s.album_id=a.id join file f on f.song_id=s.id group by a.id, f.dir`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var a album
		var dir string
		if err := rows.Scan(&a.id, &a.name, &a.own, &a.artist, &a.songs, &dir); err != nil {
			return err
		}
		albums[a.id] = &a
		k := fmt.Sprint(a.artist, "|", a.name, dir)
		groups[k] = append(groups[k], a.id)
	}
	if err := rows.Err(); err != nil {
		return err
	}
	rows.Close()

	into := map[int64]int64{}
	var root func(int64) int64
	root = func(id int64) int64 {
		if to, ok := into[id]; ok {
			return root(to)
		}
		return id
	}
	better := func(a, b *album) bool {
		if a.own != b.own {
			return a.own
		}
		if a.songs != b.songs {
			return a.songs > b.songs
		}
		return a.id < b.id
	}
	for _, g := range groups {
		for _, id := range g[1:] {
			a, b := albums[root(g[0])], albums[root(id)]
			if a == b {
				continue
			}
			if better(b, a) {
				a, b = b, a
			}
			into[b.id] = a.id
		}
	}
	for old := range into {
		to := root(old)
		for _, q := range []string{
			"insert or ignore into user_album(user_id,album_id,liked) select user_id,?1,liked from user_album where album_id=?2",
			"delete from user_album where album_id=?2 and ?1<>0",
			"update album set year=(select year from album where id=?2) where id=?1 and year=0",
			"update song set album_id=?1 where album_id=?2",
			"update album_join set to_id=?1 where to_id=?2",
			"update album_move set to_id=?1 where to_id=?2",
			"insert or ignore into art(album_id,source,body,at) select ?1,source,body,at from art where album_id=?2",
		} {
			if _, err := tx.Exec(q, to, old); err != nil {
				return err
			}
		}
		if _, err := tx.Exec("update album set own_id=?1,artist_id=coalesce((select to_id from artist_join where from_id=?1),?1) where id=?2", albums[to].artist, to); err != nil {
			return err
		}
	}
	return nil
}
