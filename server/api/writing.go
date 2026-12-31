package api

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"image"
	"io"
	"log"
	"maps"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"go.senan.xyz/taglib"

	"grooly/store"
)

// Writing details into a music file. The file itself is never changed in place: a copy beside it gets the new
// tags, is read back and compared, and only then takes the place of the old one. So the file that was there
// can be played until the very end, whatever goes wrong.

// tags holds the names that music files use for what Grooly calls a song.
var tagOf = map[string]string{"title": "TITLE", "artist": "ARTIST", "album": "ALBUM", "albumArtist": "ALBUMARTIST", "year": "DATE", "no": "TRACKNUMBER", "disc": "DISCNUMBER", "genre": "GENRE", "lang": "LANGUAGE"}

// asTags says which tags have to change so that a file says what is chosen.
func asTags(have map[string][]string, chosen map[string]string, artists []string) map[string][]string {
	out := map[string][]string{}
	for k, v := range chosen {
		tag := tagOf[k]
		if v == "" && k == "artist" {
			continue
		}
		val := v
		switch k {
		case "artist":
			val = strings.Join(artists, ", ")
			if l := have["ARTISTS"]; len(l) > 0 && !slices.Equal(l, artists) { // a second list, which must not name others
				out["ARTISTS"] = artists
			}
		case "year":
			if d := strings.Join(have[tag], ""); len(d) > 4 && d[:4] == v { // a whole date of that year says more
				continue
			}
		case "no", "disc":
			old := strings.Join(have[tag], "")
			n, of, ok := strings.Cut(old, "/")
			if x, err := strconv.Atoi(strings.TrimSpace(n)); err == nil && strconv.Itoa(x) == v {
				continue
			}
			if v == "0" {
				val = ""
			} else if ok && v != "" {
				val = v + "/" + of
			}
		case "lang":
			val = store.LangCode(v)
			if l := have[tag]; len(l) == 1 && v != "" && store.SameLang(l[0], v) {
				continue
			}
		case "genre":
			if l := have[tag]; len(l) == 1 && v != "" && store.Genre(l[0]) == v {
				continue
			}
		}
		to := []string{}
		if val != "" {
			to = []string{val}
		}
		if !slices.Equal(to, have[tag]) {
			out[tag] = to
		}
	}
	return out
}

type picBody struct {
	body             []byte
	kind, note, mime string
}

// rewrite gives a file other tags and, with pic, another first picture. An empty picture takes it away.
// what tells which tags to set, seeing those that are there.
func rewrite(ctx context.Context, path string, what func(map[string][]string) map[string][]string, pic *picBody) (w store.Wrote, err error) {
	defer func() {
		if r := recover(); r != nil { // a damaged file must not stop the server
			log.Print("writing: ", path, ": ", r)
			err = errDamaged
		}
	}()
	w.Path = path
	ext := strings.ToLower(filepath.Ext(path))
	st, err := os.Lstat(path)
	if err != nil {
		return w, err
	}
	if !st.Mode().IsRegular() || !store.Writable[ext] {
		return w, bad(409, "Grooly can write into MP3, FLAC, M4A and Opus files only.")
	}
	if linked(st) {
		return w, bad(409, "This file is also used under another name, for example by a download program, so it was left as it is.")
	}
	have, err := taglib.ReadTags(path)
	if err != nil {
		return w, unreadable(path)
	}
	about, err := taglib.ReadProperties(path)
	if err != nil || about.Length <= 0 {
		return w, unreadable(path)
	}
	set := what(have)
	w.Was, w.Made = map[string][]string{}, set
	for k := range set {
		w.Was[k] = append([]string{}, have[k]...)
	}
	if pic != nil {
		if w.Picture, err = taglib.ReadImage(path); err != nil {
			return w, unreadable(path)
		}
		if len(about.Images) > 0 {
			w.Kind, w.Note, w.Mime = about.Images[0].Type, about.Images[0].Description, about.Images[0].MIMEType
		}
		w.Pictured, w.Mine = !bytes.Equal(w.Picture, pic.body), store.Sum(pic.body)
	}
	w.Size, w.Date = st.Size(), st.ModTime().UnixNano()
	if len(set) == 0 && !w.Pictured {
		return w, nil // it says so already
	}
	sound, err := store.SoundSum(path)
	if err != nil {
		return w, unreadable(path)
	}

	tmp := filepath.Join(filepath.Dir(path), ".grooly-edit-"+rand.Text()[:10]+ext)
	defer os.Remove(tmp) // gone already when all went well
	f, err := os.Open(path)
	if err != nil {
		return w, err
	}
	n, err := copyTo(tmp, f, 4<<30)
	f.Close()
	if err != nil {
		return w, err
	}
	if n != st.Size() {
		return w, errBusy
	}
	if err = taglib.WriteTags(tmp, set, 0); err != nil {
		return w, errDamaged
	}
	if w.Pictured {
		if len(pic.body) == 0 {
			err = taglib.WriteImage(tmp, nil)
		} else if pic.kind != "" {
			err = taglib.WriteImageOptions(tmp, pic.body, 0, pic.kind, pic.note, pic.mime)
		} else {
			err = taglib.WriteImage(tmp, pic.body)
		}
		if err != nil {
			return w, errDamaged
		}
	}

	// Only what was meant to change may have changed.
	got, err := taglib.ReadTags(tmp)
	if err != nil {
		return w, errDamaged
	}
	want := maps.Clone(have)
	if want == nil {
		want = map[string][]string{}
	}
	for k, v := range set {
		want[k] = v
	}
	for _, m := range []map[string][]string{got, want} {
		maps.DeleteFunc(m, func(_ string, v []string) bool { return len(v) == 0 })
	}
	if !maps.EqualFunc(got, want, slices.Equal) {
		log.Print("writing: ", path, ": the tags came out differently")
		return w, errDamaged
	}
	after, err := taglib.ReadProperties(tmp)
	if err != nil || after.Length != about.Length || after.SampleRate != about.SampleRate || after.Channels != about.Channels {
		return w, errDamaged
	}
	if s, err := store.SoundSum(tmp); err != nil || s != sound {
		log.Print("writing: ", path, ": the sound came out differently")
		return w, errDamaged
	}
	if w.Pictured {
		if b, err := taglib.ReadImage(tmp); err != nil || len(pic.body) > 0 && !bytes.Equal(b, pic.body) {
			return w, errDamaged
		}
	}
	if ff := ffmpeg(); (ext == ".m4a" || ext == ".opus") && ff != "" { // where each piece of sound lies has moved
		a, e1 := decoded(ctx, ff, path)
		b, e2 := decoded(ctx, ff, tmp)
		if e1 == nil && (e2 != nil || a != b) {
			log.Print("writing: ", path, ": it plays differently")
			return w, errDamaged
		}
	}

	if err = os.Chmod(tmp, st.Mode().Perm()); err != nil {
		return w, err
	}
	if err = likeOwner(tmp, st); err != nil {
		return w, err
	}
	if h, err := os.OpenFile(tmp, os.O_RDWR, 0); err == nil { // on the disk before the old one goes
		err = h.Sync()
		h.Close()
		if err != nil {
			return w, err
		}
	}
	if now, err := os.Stat(path); err != nil || now.Size() != st.Size() || !now.ModTime().Equal(st.ModTime()) {
		return w, errBusy
	}
	if err = ctx.Err(); err != nil {
		return w, err
	}
	for try := 0; ; try++ { // Windows does not replace a file that is being played
		if err = os.Rename(tmp, path); err == nil {
			break
		}
		if try == 10 {
			log.Print("writing: ", err)
			return w, errBusy
		}
		time.Sleep(100 * time.Millisecond)
	}
	if st, err = os.Stat(path); err == nil {
		w.Size, w.Date = st.Size(), st.ModTime().UnixNano()
	}
	return w, err
}

var (
	errDamaged = bad(409, "Grooly could not change this file safely, so it was left as it is.")
	errBusy    = bad(409, "Another program is using this file. Try again in a moment.")
)

func unreadable(path string) error {
	if f, err := os.Open(path); err != nil {
		return err
	} else {
		f.Close()
	}
	return bad(409, "This file is damaged, so it was left as it is.")
}

func decoded(ctx context.Context, ff, path string) (string, error) {
	ctx, stop := context.WithTimeout(ctx, 3*time.Minute)
	defer stop()
	k := exec.CommandContext(ctx, ff, "-v", "error", "-nostdin", "-i", "file:"+path, "-map", "0:a:0", "-f", "md5", "-")
	var out bytes.Buffer
	k.Stdout, k.WaitDelay = &out, 5*time.Second
	err := runQuietly(k)
	return out.String(), err
}

// whyNot says in plain words why a file was not written.
func whyNot(path string, err error) string {
	said := store.Said{}
	switch {
	case errors.As(err, &said):
		return said.Text
	case errors.Is(err, os.ErrNotExist):
		return "The file is not there just now. Check that its drive is connected."
	case errors.Is(err, syscall.ENOSPC):
		return "The drive is full."
	}
	log.Print("writing: ", path, ": ", err)
	if p := writable(filepath.Dir(path)); p != "" {
		return p
	}
	return "The file could not be written. The reason is in the server’s log."
}

type fileResult struct {
	Path    string `json:"path"`
	Saved   bool   `json:"saved"`
	Problem string `json:"problem"`
}

// intoFiles writes what was chosen for a song into its files. only narrows it to some of them.
func (s *Server) intoFiles(ctx context.Context, change, song int64, cover []byte, only []string) ([]fileResult, error) {
	s.files.Lock()
	defer s.files.Unlock()
	files, err := s.db.FilesOf(song)
	if err != nil {
		return nil, err
	}
	out := []fileResult{}
	chosen, artists, err := s.db.Chosen(song) // before the first file takes some of them over
	if err != nil {
		return nil, err
	}
	before, err := s.db.Overwritten(change)
	if err != nil {
		return nil, err
	}
	var pic *picBody
	if len(cover) > 0 {
		pic = &picBody{body: cover}
	}
	for _, f := range files {
		if len(only) > 0 && !slices.Contains(only, f.Path) {
			continue
		}
		r := fileResult{Path: f.Path}
		if slices.ContainsFunc(before, func(w store.Wrote) bool { return w.Path == f.Path }) { // done the first time
			r.Saved = true
			out = append(out, r)
			continue
		}
		w, err := rewrite(ctx, f.Path, func(have map[string][]string) map[string][]string { return asTags(have, chosen, artists) }, pic)
		if err == nil {
			w.Song, w.Fields = song, slices.Collect(maps.Keys(chosen))
			if err = s.db.FileWritten(change, w); err != nil && (len(w.Made) > 0 || w.Pictured) { // without a note of it, it could not be undone
				var old *picBody
				if w.Pictured {
					old = &picBody{w.Picture, w.Kind, w.Note, w.Mime}
				}
				if _, e := rewrite(ctx, f.Path, func(map[string][]string) map[string][]string { return w.Was }, old); e != nil {
					log.Print("writing: ", f.Path, " could not be put back: ", e)
				}
			}
		}
		if r.Saved = err == nil; err != nil {
			r.Problem = whyNot(f.Path, err)
		}
		out = append(out, r)
	}
	return out, nil
}

// undo takes a change back, in the files too. A file that cannot be reached stops it before anything is changed;
// what another program changed since is left alone and named.
func (s *Server) undo(ctx context.Context, id int64) (n int, left []string, err error) {
	l, err := s.db.Overwritten(id)
	if err != nil {
		return
	}
	left = []string{}
	if len(l) == 0 {
		n, err = s.db.Undo(id)
		return
	}
	s.files.Lock()
	defer s.files.Unlock()
	for _, w := range l {
		if _, err := os.Stat(w.Path); errors.Is(err, os.ErrNotExist) && exists(filepath.Dir(w.Path)) {
			continue // deleted or renamed since
		}
		if p := writable(filepath.Dir(w.Path)); p != "" {
			return 0, nil, bad(409, "Nothing was undone, because the file cannot be put back. "+p)
		}
	}
	var back []store.Wrote
	for _, w := range l {
		if !exists(w.Path) {
			left = append(left, w.Path)
			continue
		}
		mixed := false
		var pic *picBody
		if w.Pictured {
			now, err := taglib.ReadImage(w.Path)
			if err == nil && store.Sum(now) == w.Mine {
				pic = &picBody{w.Picture, w.Kind, w.Note, w.Mime}
			} else {
				mixed = true
			}
		}
		x, err := rewrite(ctx, w.Path, func(have map[string][]string) map[string][]string {
			set := map[string][]string{}
			for k, v := range w.Made {
				if !slices.Equal(v, have[k]) {
					mixed = true
				} else {
					set[k] = append([]string{}, w.Was[k]...)
				}
			}
			return set
		}, pic)
		if err != nil {
			why := whyNot(w.Path, err)
			if len(back) == 0 {
				return 0, nil, bad(409, "Nothing was undone, because the file cannot be put back. "+why)
			}
			mixed = true // others were put back already, so the rest goes on
		}
		if mixed {
			left = append(left, w.Path)
		}
		if err == nil {
			x.Song = w.Song
			back = append(back, x)
		}
	}
	n, err = s.db.Undo(id, back...)
	return
}

// ---------- Pictures on their way to being a cover

// drafts keeps pictures that were chosen but not saved yet, and large ones for files that are tried again.
type drafts struct {
	mu sync.Mutex
	l  []draft
}

type draft struct {
	id   string
	body []byte
	at   time.Time
}

func (d *drafts) put(id string, b []byte) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.l = slices.DeleteFunc(d.l, func(x draft) bool { return x.id == id || time.Since(x.at) > 2*time.Hour })
	if len(d.l) >= 16 {
		d.l = d.l[1:]
	}
	d.l = append(d.l, draft{id, b, time.Now()})
}

func (d *drafts) get(id string) []byte {
	d.mu.Lock()
	defer d.mu.Unlock()
	for _, x := range d.l {
		if x.id == id {
			return x.body
		}
	}
	return nil
}

const coverMost = 1000 // of a cover in a file; more only makes it slow in cars and on old players

// ---------- One song, edited

type editFile struct {
	Path    string `json:"path"`
	Format  string `json:"format"`
	Kbps    int    `json:"kbps"`
	Size    int64  `json:"size"`
	Problem string `json:"problem"` // why Grooly cannot write to it, or ""
	Locked  bool   `json:"locked"`  // the folder does not let Grooly write, which can be changed
	Width   int    `json:"width"`   // of its picture
	Height  int    `json:"height"`
}

func (s *Server) editFiles(song int64) ([]editFile, bool, error) {
	l, err := s.db.FilesOf(song)
	if err != nil {
		return nil, false, err
	}
	out, bare := []editFile{}, false
	for _, f := range l {
		x := editFile{Path: f.Path, Format: f.Format, Kbps: f.Kbps, Size: f.Size}
		st, err := os.Lstat(f.Path)
		switch {
		case err != nil:
			x.Problem = "The file is not there just now. Check that its drive is connected."
		case !store.Writable[strings.ToLower(filepath.Ext(f.Path))]:
			x.Problem = "Grooly cannot write into " + strings.ToUpper(f.Format) + " files yet. It can with MP3, FLAC, M4A and Opus."
		case linked(st):
			x.Problem = "This file is also used under another name, for example by a download program, so Grooly leaves it as it is."
		default:
			x.Problem = writable(filepath.Dir(f.Path))
			x.Locked = x.Problem != ""
		}
		if err == nil {
			if b, err := taglib.ReadImage(f.Path); err == nil && len(b) > 0 {
				if c, _, err := image.DecodeConfig(bytes.NewReader(b)); err == nil {
					x.Width, x.Height = c.Width, c.Height
				}
			} else if err == nil && x.Problem == "" {
				bare = true
			}
		}
		out = append(out, x)
	}
	return out, bare, nil
}

type editing struct {
	store.Editing
	Song   store.Song `json:"song"`
	Files  []editFile `json:"files"`
	Cover  string     `json:"cover"`
	Lacks  bool       `json:"lacks"` // Grooly shows a chosen cover that a file does not have
	Query  string     `json:"query"`
	Online bool       `json:"online"` // details may be looked up
	Covers bool       `json:"covers"` // and covers
	Apple  bool       `json:"apple"`
}

func (s *Server) editingOf(uid, id int64) (x editing, err error) {
	if x.Song, err = s.db.Song(uid, id); err != nil {
		return
	}
	// Another program may have changed the file since it was read.
	if l, err := s.db.FilesOf(id); err == nil && len(l) > 0 && !s.scan.state().Running {
		if st, err := os.Stat(l[0].Path); err == nil && (st.Size() != l[0].Size || st.ModTime().UnixNano() != l[0].Date) {
			if _, err := s.db.Reread([]int64{id}); err != nil {
				log.Print("details: ", err)
			} else if x.Song, err = s.db.Song(uid, id); err != nil {
				return x, err
			}
		}
	}
	if x.Editing, err = s.db.Editing(uid, id); err != nil {
		return
	}
	bare := false
	if x.Files, bare, err = s.editFiles(id); err != nil {
		return
	}
	if x.Cover, _, _, err = s.having(uid, id); err != nil {
		return
	}
	x.Lacks = bare && (x.Cover == "chosen" || x.Cover == "online")
	r := store.Review{Song: id, Title: x.Song.Title, Artist: x.Song.Artist}
	if err = s.review(&r); err != nil {
		return
	}
	x.Query = r.Query
	x.Online, x.Covers, x.Apple = s.db.Setting("onlineDetails") == "1", s.db.Setting("onlineCovers") == "1", s.db.Setting("askApple") == "1"
	return
}

func (s *Server) editingSongs(owner route) {
	still := func() error {
		if s.scan.state().Running {
			return bad(409, "Grooly is reading your music. Try again when it has finished.")
		}
		return nil
	}
	owner("GET /api/v1/songs/{id}/edit", func(a *ask) (any, error) { return s.editingOf(a.user.ID, a.id("id")) })
	// Looks for a song without keeping anything, so that closing the window leaves no trace.
	owner("GET /api/v1/songs/{id}/find", func(a *ask) (any, error) {
		if s.db.Setting("onlineDetails") != "1" {
			return nil, bad(409, "Finding details online is off.")
		}
		x, err := s.db.Song(a.user.ID, a.id("id"))
		if err != nil {
			return nil, err
		}
		q := strings.TrimSpace(a.q("q"))
		if q == "" || len([]rune(q)) > 500 {
			return nil, bad(400, "Type the name of the song.")
		}
		missed := false
		text, l, err := s.seek(a.Context(), x, q, &missed)
		if err != nil {
			return nil, err
		}
		type hit struct {
			store.Found
			To  map[string]string `json:"to"`
			Far bool              `json:"far"` // much longer or shorter than this song
		}
		out := []hit{}
		for _, f := range l {
			out = append(out, hit{f, store.Offered(f), store.Far(x.Ms, f)})
		}
		return m{"query": text, "found": out, "missed": missed}, nil
	})
	owner("POST /api/v1/pictures", func(a *ask) (any, error) {
		b, err := io.ReadAll(http.MaxBytesReader(a.w, a.Body, 20<<20))
		if err != nil {
			return nil, bad(413, "This picture is too large. The limit is 20 MB.")
		}
		if b = shrink(b, coverMost); len(b) == 0 {
			return nil, bad(400, "Grooly cannot read this picture. Use a JPEG, PNG, GIF or WebP file.")
		}
		id := rand.Text()
		s.drafts.put(id, b)
		return m{"id": id}, nil
	})
	owner("POST /api/v1/songs/{id}/edit", func(a *ask) (any, error) {
		var b struct {
			Version string
			Set     map[string]store.Value
			Back    []string
			All     bool
			Cover   struct{ From, Picture, Use string } // from the archive, a picture that was sent, or "file"
			File    bool
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		id := a.id("id")
		if _, err := s.db.Song(a.user.ID, id); err != nil {
			return nil, err
		}
		if err := still(); err != nil {
			return nil, err
		}
		x := store.Saving{Version: b.Version, Set: b.Set, Back: b.Back, All: b.All}
		var large []byte
		now := time.Now().UnixMilli()
		switch {
		case b.Cover.Picture != "":
			if large = s.drafts.get(b.Cover.Picture); large == nil {
				return nil, bad(410, "Choose the picture again. It was waiting for too long.")
			}
		case b.Cover.From != "":
			if !mbid.MatchString(b.Cover.From) {
				return nil, bad(404, "There is no such cover.")
			}
			var err error
			if large, err = s.frontOf(a.Context(), b.Cover.From, 1200, coverMost); err != nil {
				if large, err = s.frontOf(a.Context(), b.Cover.From, 500, coverMost); err != nil {
					return nil, bad(502, "This cover could not be fetched, so nothing was saved. Try again in a minute.")
				}
			}
		case b.Cover.Use == "file":
			x.Cover = &store.Art{Source: "off", At: now}
		}
		if large != nil {
			x.Cover = &store.Art{Source: "owner", Body: shrink(large, 800), At: now}
		}
		if len(x.Set) == 0 && len(x.Back) == 0 && !x.All && x.Cover == nil && !b.File {
			return nil, bad(400, "There is nothing to change.")
		}
		c, err := s.db.SaveSong(id, x)
		if err != nil {
			return nil, err
		}
		key := "change " + strconv.FormatInt(c.ID, 10)
		if large != nil {
			s.drafts.put(key, large)
		}
		if err := s.db.Settle([]int64{id}); err != nil {
			return nil, err
		}
		files := []fileResult{}
		if b.File {
			if files, err = s.intoAll(a, c.ID, id, x.Cover, large, nil); err != nil {
				log.Print("writing: ", err)
				files = []fileResult{{Problem: "The file could not be written. The reason is in the server’s log."}}
			}
		}
		s.renamedAlbums()
		song, err := s.db.Song(a.user.ID, id)
		return m{"change": c, "files": files, "song": song}, err
	})
	// Tries again for files that could not be written. It belongs to the change that was saved, so one Undo is enough.
	owner("POST /api/v1/songs/{id}/files", func(a *ask) (any, error) {
		var b struct {
			Change string
			Paths  []string
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if err := still(); err != nil {
			return nil, err
		}
		id := a.id("id")
		song, err := s.db.Song(a.user.ID, id)
		if err != nil {
			return nil, err
		}
		change, _ := strconv.ParseInt(b.Change, 10, 64)
		if err := s.db.LastOf(change, id); err != nil {
			return nil, err
		}
		files, err := s.intoAll(a, change, id, nil, s.drafts.get("change "+b.Change), b.Paths)
		return m{"files": files, "song": song}, err
	})
}

// intoAll writes the details and, when one was chosen, the cover.
func (s *Server) intoAll(a *ask, change, id int64, art *store.Art, large []byte, only []string) ([]fileResult, error) {
	if large == nil && art == nil { // a cover that was chosen before goes to files that have none
		_, bare, err := s.editFiles(id)
		if err != nil {
			return nil, err
		}
		if bare {
			x, err := s.db.Song(a.user.ID, id)
			if err != nil {
				return nil, err
			}
			if large, err = s.db.Pic(x.AlbumID); err != nil {
				return nil, err
			}
		}
	}
	// Once it has begun it is finished, even when the page is closed.
	ctx, stop := context.WithTimeout(context.WithoutCancel(a.Context()), 10*time.Minute)
	defer stop()
	return s.intoFiles(ctx, change, id, large, only)
}
