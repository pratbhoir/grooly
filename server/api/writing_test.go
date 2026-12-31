package api

import (
	"bytes"
	"context"
	"image"
	"image/color"
	"image/jpeg"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	"go.senan.xyz/taglib"

	"grooly/store"
	"grooly/tone"
)

func photo(size int, c color.Color) []byte {
	p := image.NewRGBA(image.Rect(0, 0, size, size))
	for i := range p.Pix {
		p.Pix[i] = 255
	}
	for x := range size {
		p.Set(x, x, c)
	}
	var w bytes.Buffer
	jpeg.Encode(&w, p, nil)
	return w.Bytes()
}

func leftovers(t *testing.T, dir string) {
	t.Helper()
	l, _ := os.ReadDir(dir)
	for _, e := range l {
		if strings.HasPrefix(e.Name(), ".grooly") {
			t.Error("left behind: ", e.Name())
		}
	}
}

type saved struct {
	Change store.Change
	Files  []fileResult
	Song   store.Song
}

func TestEditingASongAndItsFile(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	mem := r.signin("Mem", "member", o)
	at := filepath.Join(r.music, "Hills", "one.mp3")
	tone.Write(t, at, 1, "Mornin Rain", "Sam Lee", "Hill Station", "Pop", "2001-05-06")
	taglib.WriteTags(at, map[string][]string{"COMMENT": {"mine"}, "TRACKNUMBER": {"3/12"}, "MY OWN": {"x"}}, 0)
	taglib.WriteImage(at, photo(1200, color.Black))
	tone.Write(t, filepath.Join(r.music, "Hills", "two.mp3"), 2, "Evening Sun", "Sam Lee", "Hill Station", "Pop", "2001")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	var songs []store.Song
	r.get(o, "GET", "/api/v1/songs", nil, &songs)
	i := slices.IndexFunc(songs, func(s store.Song) bool { return s.Title == "Mornin Rain" })
	id := strconv.FormatInt(songs[i].ID, 10)
	path := "/api/v1/songs/" + id + "/edit"

	for _, x := range [][2]string{{"GET", path}, {"POST", path}, {"GET", "/api/v1/songs/" + id + "/find?q=x"}, {"POST", "/api/v1/pictures"}, {"POST", "/api/v1/songs/" + id + "/files"}} {
		if code, _, _ := r.do(mem, x[0], x[1], m{"set": m{}}); code != 403 {
			t.Error("a member got", code, x)
		}
	}
	var e editing
	r.get(o, "GET", path, nil, &e)
	if len(e.Files) != 1 || e.Files[0].Problem != "" || e.Files[0].Width != 1200 || e.AlbumSongs != 2 || e.Query != "Mornin Rain Sam Lee" || e.Online {
		t.Fatalf("%+v", e)
	}

	// Without the box, the file stays as it is to the last byte.
	first, _ := os.ReadFile(at)
	var c saved
	r.get(o, "POST", path, m{"version": e.Version, "set": m{"title": m{"value": "Morning Rain"}, "year": m{"value": "2004", "online": true}}}, &c)
	if b, _ := os.ReadFile(at); !bytes.Equal(b, first) || c.Song.Title != "Morning Rain" || c.Song.Year != 2004 || len(c.Files) != 0 {
		t.Fatal("the file was touched", c)
	}
	if code, b, _ := r.do(o, "POST", path, m{"version": e.Version, "set": m{"title": m{"value": "x"}}}); code != 409 {
		t.Fatal(code, string(b))
	}
	r.get(o, "POST", "/api/v1/changes/"+strconv.FormatInt(c.Change.ID, 10)+"/undo", m{}, nil)

	// With it, only what was chosen changes.
	sound, _ := store.SoundSum(at)
	var pic struct{ ID string }
	code, b, _ := r.do(o, "POST", "/api/v1/pictures", bytes.NewReader(photo(1400, color.White)))
	if code != 200 {
		t.Fatal(code, string(b))
	}
	pic.ID = strings.Split(string(b), `"`)[3]
	r.get(o, "GET", path, nil, &e)
	r.get(o, "POST", path, m{"version": e.Version, "file": true, "cover": m{"picture": pic.ID}, "set": m{"title": m{"value": "Morning Rain"}, "artist": m{"value": "Sam Lee; Ann Roy"}, "no": m{"value": "4"}, "year": m{"value": "2004", "online": true}, "lang": m{"value": "Hindi"}, "genre": m{"value": ""}}}, &c)
	if len(c.Files) != 1 || !c.Files[0].Saved || c.Files[0].Problem != "" {
		t.Fatalf("%+v", c.Files)
	}
	tags, _ := taglib.ReadTags(at)
	for k, v := range map[string]string{"TITLE": "Morning Rain", "ARTIST": "Sam Lee, Ann Roy", "ALBUM": "Hill Station", "TRACKNUMBER": "4/12", "DATE": "2004", "LANGUAGE": "hin", "GENRE": "", "COMMENT": "mine", "MY OWN": "x"} {
		if strings.Join(tags[k], "|") != v {
			t.Errorf("%s: %q instead of %q", k, tags[k], v)
		}
	}
	im, _ := taglib.ReadImage(at)
	if d, _, err := image.DecodeConfig(bytes.NewReader(im)); err != nil || d.Width != coverMost {
		t.Error("the picture is", d.Width, err)
	}
	if s, _ := store.SoundSum(at); s != sound {
		t.Error("the sound changed")
	}
	r.get(o, "GET", path, nil, &e)
	if e.Fields["title"].From != "file" || e.Fields["title"].Value != "Morning Rain" || e.Fields["year"].From != "file" || e.Fields["lang"].Value != "Hindi" || e.Last == nil || e.Fields["artist"].Value != "Sam Lee; Ann Roy" {
		t.Fatalf("%+v", e.Fields)
	}
	if e.Fields["genre"].Value != "" {
		t.Error("a guess came back for the emptied genre")
	}
	var rep struct{ Changed, New, Missing int }
	r.get(o, "POST", "/api/v1/scan", nil, nil)
	r.settle()
	r.get(o, "GET", "/api/v1/scan", nil, &rep)
	if rep.Changed+rep.New+rep.Missing != 0 {
		t.Error("the scan found changes: ", rep)
	}

	// Undo puts everything back, in the file too.
	var u struct {
		Songs int
		Left  []string
	}
	r.get(o, "POST", "/api/v1/changes/"+strconv.FormatInt(c.Change.ID, 10)+"/undo", m{}, &u)
	tags, _ = taglib.ReadTags(at)
	old, _ := taglib.ReadImage(at)
	if len(u.Left) != 0 || tags["TITLE"][0] != "Mornin Rain" || tags["DATE"][0] != "2001-05-06" || tags["TRACKNUMBER"][0] != "3/12" || tags["GENRE"][0] != "Pop" || len(tags["LANGUAGE"]) != 0 || !bytes.Equal(old, photo(1200, color.Black)) {
		t.Fatal(u, tags)
	}
	r.get(o, "GET", path, nil, &e)
	if e.Song.Title != "Mornin Rain" || e.Song.Year != 2001 || e.Song.Genre != "Pop" || e.Cover != "file" || e.Edited {
		t.Fatalf("%+v", e)
	}

	// What another program changed since is left alone and named.
	r.get(o, "POST", path, m{"file": true, "set": m{"title": m{"value": "Morning Rain"}, "album": m{"value": "Hills"}}}, &c)
	taglib.WriteTags(at, map[string][]string{"TITLE": {"Theirs"}}, 0)
	r.get(o, "POST", "/api/v1/changes/"+strconv.FormatInt(c.Change.ID, 10)+"/undo", m{}, &u)
	tags, _ = taglib.ReadTags(at)
	if len(u.Left) != 1 || tags["TITLE"][0] != "Theirs" || tags["ALBUM"][0] != "Hill Station" {
		t.Fatal(u, tags)
	}

	// A file that is not there: saved in Grooly, and the file later.
	os.Rename(at, at+".away")
	r.get(o, "POST", path, m{"file": true, "set": m{"title": m{"value": "Morning Rain 3"}}}, &c)
	if len(c.Files) != 1 || c.Files[0].Saved || c.Files[0].Problem == "" || c.Song.Title != "Morning Rain 3" {
		t.Fatalf("%+v", c)
	}
	os.Rename(at+".away", at)
	r.get(o, "POST", "/api/v1/songs/"+id+"/files", m{"change": strconv.FormatInt(c.Change.ID, 10), "paths": []string{at}}, &c)
	if tags, _ = taglib.ReadTags(at); !c.Files[0].Saved || tags["TITLE"][0] != "Morning Rain 3" {
		t.Fatalf("%+v", c)
	}
	leftovers(t, filepath.Dir(at))
}

func TestFindingWithoutATrace(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	asked, down := []string{}, false
	h := musicServices(&asked, &down)
	defer h.Close()
	r.s.urls.lyrics, r.s.urls.albums, r.s.urls.apple, r.s.turn.gap, r.s.shop.gap = h.URL, h.URL, h.URL, time.Millisecond, time.Millisecond
	tone.Write(t, filepath.Join(r.music, "Hills", "one.mp3"), 1, "Mornin", "Sam Lee", "Hill Station", "", "2001")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	var songs []store.Song
	r.get(o, "GET", "/api/v1/songs", nil, &songs)
	path := "/api/v1/songs/" + strconv.FormatInt(songs[0].ID, 10) + "/find?q=morning+rain"
	if code, _, _ := r.do(o, "GET", path, nil); code != 409 || len(asked) != 0 {
		t.Fatal("asked while it was off", code, asked)
	}
	r.s.db.Set("onlineDetails", "1")
	var f struct {
		Found []struct {
			To  map[string]string
			Far bool
			Off int
		}
	}
	r.get(o, "GET", path, nil, &f)
	if len(f.Found) == 0 || f.Found[0].To["title"] != "Morning Rain" || f.Found[0].Far {
		t.Fatalf("%+v", f)
	}
	if x, _ := r.s.db.Lookup(songs[0].ID); x.State != "" || len(x.Found) != 0 {
		t.Fatal("something was kept", x)
	}
	// One database is busy: what the other one knows is still shown, soon, and that something is missing is said.
	tries := 0
	busy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { tries++; w.WriteHeader(503) }))
	defer busy.Close()
	r.s.urls.albums = busy.URL
	var part struct {
		Found  []struct{ Title string }
		Missed bool
	}
	if r.get(o, "GET", path, nil, &part); len(part.Found) == 0 || !part.Missed || tries != 3 {
		t.Fatalf("%+v %d", part, tries)
	}
	r.s.urls.albums = h.URL
	down = true
	if code, _, _ := r.do(o, "GET", path, nil); code != http.StatusBadGateway {
		t.Fatal(code)
	}
}

func TestWritingEveryKindOfFile(t *testing.T) {
	ff := ffmpeg()
	if ff == "" {
		t.Skip("ffmpeg is not here")
	}
	d := t.TempDir()
	for _, x := range [][]string{{"a.mp3", "-c:a", "libmp3lame", "-id3v2_version", "3", "-write_id3v1", "1"}, {"a.flac", "-c:a", "flac"}, {"a.m4a", "-c:a", "aac"}, {"front.m4a", "-c:a", "aac", "-movflags", "+faststart"}, {"alac.m4a", "-c:a", "alac"}, {"a.opus", "-c:a", "libopus"}, {"a.ogg", "-c:a", "libvorbis"}} {
		p := filepath.Join(d, x[0])
		args := append([]string{"-v", "error", "-y", "-f", "lavfi", "-i", "sine=duration=6", "-metadata", "title=Old", "-metadata", "genre=Pop", "-metadata", "comment=hi"}, x[1:]...)
		if b, err := exec.Command(ff, append(args, p)...).CombinedOutput(); err != nil {
			t.Fatal(string(b))
		}
		before, _ := os.ReadFile(p)
		played, _ := decoded(context.Background(), ff, p)
		first, _ := taglib.ReadTags(p)
		set := func(v ...string) func(map[string][]string) map[string][]string {
			return func(map[string][]string) map[string][]string { return map[string][]string{"TITLE": v, "GENRE": {}} }
		}
		w, err := rewrite(context.Background(), p, set("नया गाना"), &picBody{body: photo(900, color.Black)})
		if x[0] == "a.ogg" {
			if now, _ := os.ReadFile(p); err == nil || !bytes.Equal(now, before) {
				t.Error("an Ogg file was written")
			}
			continue
		}
		if err != nil {
			t.Fatal(x[0], err)
		}
		tags, _ := taglib.ReadTags(p)
		if again, _ := decoded(context.Background(), ff, p); again != played || played == "" || tags["TITLE"][0] != "नया गाना" || len(tags["GENRE"]) != 0 || w.Was["GENRE"][0] != "Pop" {
			t.Error(x[0], tags, w.Was)
		}
		// And back again.
		if _, err := rewrite(context.Background(), p, func(map[string][]string) map[string][]string { return w.Was }, &picBody{w.Picture, w.Kind, w.Note, w.Mime}); err != nil {
			t.Error(x[0], err)
		}
		back, _ := taglib.ReadTags(p)
		pic, _ := taglib.ReadImage(p)
		if again, _ := decoded(context.Background(), ff, p); again != played || !reflect.DeepEqual(back, first) || len(pic) != 0 {
			t.Error(x[0], "not as before:", first, back, len(pic))
		}
		// Whatever goes wrong, the file that was there stays.
		now, _ := os.ReadFile(p)
		stopped, stop := context.WithCancel(context.Background())
		stop()
		if _, err := rewrite(stopped, p, set("No"), nil); err == nil {
			t.Error("written although it was stopped")
		}
		if b, _ := os.ReadFile(p); !bytes.Equal(b, now) {
			t.Error(x[0], "was changed by a failure")
		}
		rubbish := []byte(strings.Repeat("this is no music. ", 20))
		os.WriteFile(p, rubbish, 0o644)
		if _, err := rewrite(context.Background(), p, set("No"), nil); err == nil {
			t.Error(x[0], "is damaged but was written")
		}
		if b, _ := os.ReadFile(p); !bytes.Equal(b, rubbish) {
			t.Error("a damaged file was changed")
		}
	}
	leftovers(t, d)
}
