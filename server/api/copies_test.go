package api

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"grooly/store"
)

func (r *rig) songs(token string) map[string]store.Song {
	var l struct{ Songs []store.Song }
	r.get(token, "GET", "/api/v1/browse?path="+strings.ReplaceAll(r.music, `\`, "%5C"), nil, &l)
	by := map[string]store.Song{}
	for _, s := range l.Songs {
		by[s.Title] = s
	}
	return by
}

func TestSmallerCopies(t *testing.T) {
	ff := ffmpeg()
	if ff == "" {
		t.Skip("ffmpeg is not here")
	}
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	big := filepath.Join(r.music, "it's 50% #big é.wav")
	wave(t, big, .5)
	for _, x := range [][]string{{"small.mp3", "-b:a", "64k"}, {"apple.m4a", "-c:a", "alac", "-ar", "96000", "-sample_fmt", "s32p", "-ac", "2"}, {"other.aiff"}, {"win.wma", "-b:a", "192k"}} {
		if b, err := exec.Command(ff, append(append([]string{"-loglevel", "error", "-i", big}, x[1:]...), filepath.Join(r.music, x[0]))...).CombinedOutput(); err != nil {
			t.Fatal(string(b))
		}
	}
	os.WriteFile(filepath.Join(r.music, "broken.wav"), append([]byte("RIFF"), bytes.Repeat([]byte("nonsense"), 900)...), 0o644)
	before, _ := os.Stat(big)
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	by := r.songs(o)
	ask := func(title, how string, head ...string) (int, []byte, string, string) {
		s, ok := by[title]
		if !ok {
			t.Fatalf("no song %q in %v", title, by)
		}
		c, b, h := r.do(o, "GET", "/api/v1/songs/"+strconv.FormatInt(s.ID, 10)+"/audio"+how, nil, head...)
		return c, b, h.Get("Grooly-Quality"), h.Get("Content-Type")
	}
	const wav = "it's 50% #big é"
	for _, x := range []struct{ title, how, quality, kind, starts string }{
		{wav, "", "original", "audio/wav", "RIFF"},
		{wav, "?quality=original", "original", "audio/wav", "RIFF"},
		{wav, "?quality=normal", "normal", "audio/ogg", "OggS"},
		{wav, "?quality=saving&as=aac", "saving", "audio/mp4", "\x00\x00\x00"},
		{wav, "?quality=../../x", "original", "audio/wav", "RIFF"},
		{"small", "?quality=normal", "original", "audio/mpeg", ""}, // would only get worse
		{"apple", "", "original", "audio/mp4", ""},                 // an app that does not know about qualities
		{"apple", "?quality=original", "lossless", "audio/flac", "fLaC"},
		{"other", "?quality=original", "lossless", "audio/flac", "fLaC"},
		{"win", "?quality=original", "high", "audio/ogg", "OggS"},
		{"broken", "?quality=normal", "original", "audio/wav", "RIFF"}, // better than an error
	} {
		if _, there := by[x.title]; !there && x.title == "broken" {
			continue
		}
		c, b, q, k := ask(x.title, x.how)
		if c != 200 || q != x.quality || k != x.kind || !strings.HasPrefix(string(b), x.starts) {
			t.Errorf("%s%s: %d %s %s %q", x.title, x.how, c, q, k, b[:min(4, len(b))])
		}
	}
	// Parts of a copy, as players ask for them, and asking again.
	if c, b, _, _ := ask(wav, "?quality=normal", "Range", "bytes=0-99"); c != 206 || len(b) != 100 {
		t.Error("range", c, len(b))
	}
	_, _, h := r.do(o, "GET", "/api/v1/songs/"+strconv.FormatInt(by[wav].ID, 10)+"/audio?quality=normal", nil)
	if c, _, _ := r.do(o, "GET", "/api/v1/songs/"+strconv.FormatInt(by[wav].ID, 10)+"/audio?quality=normal", nil, "If-None-Match", h.Get("ETag")); c != 304 || h.Get("ETag") == "" {
		t.Error("etag", c, h.Get("ETag"))
	}
	// Many at once share one piece of work and all get the same.
	r.get(o, "DELETE", "/api/v1/copies", nil, nil)
	var wg sync.WaitGroup
	var mu sync.Mutex
	got := map[string]int{}
	for i := range 12 {
		wg.Go(func() {
			how := []string{"?quality=high", "?quality=normal&for=keep", "?quality=saving"}[i%3]
			c, b, q, _ := ask(wav, how)
			mu.Lock()
			defer mu.Unlock()
			if c == 200 {
				got[q+string(rune('0'+len(b)%7))]++
			}
		})
	}
	wg.Wait()
	if len(got) != 3 {
		t.Error("shared work", got)
	}
	var x struct{ Copies copyState }
	r.get(o, "GET", "/api/v1/server", nil, &x)
	if x.Copies.Count != 3 || x.Copies.Used < 3000 || x.Copies.Making != 0 || x.Copies.Highest != "original" || x.Copies.Limit != 10 {
		t.Errorf("%+v", x.Copies)
	}
	// The least used goes first.
	l := r.s.copies.kept()
	oldest := l[1]
	os.Chtimes(filepath.Join(r.s.copies.dir(), oldest.Name()), time.Time{}, time.Now().Add(-48*time.Hour))
	r.s.copies.tidy(x.Copies.Used - 1)
	if _, err := os.Stat(filepath.Join(r.s.copies.dir(), oldest.Name())); err == nil || len(r.s.copies.kept()) != 2 {
		t.Error("the oldest stayed")
	}
	// The owner decides what is on offer.
	r.get(o, "PUT", "/api/v1/server", m{"copies": m{"highest": "normal", "most": 99, "limit": 0}}, nil)
	var list []string
	r.get(o, "GET", "/api/v1/qualities", nil, &list)
	if strings.Join(list, " ") != "normal saving" || r.s.copies.most() != 8 || r.s.copies.limit() != 1 {
		t.Error(list, r.s.copies.most(), r.s.copies.limit())
	}
	if _, _, q, _ := ask(wav, ""); q != "normal" {
		t.Error("above the highest:", q)
	}
	if c, _, _ := r.do(o, "PUT", "/api/v1/server", m{"copies": m{"highest": "best"}}); c != 400 {
		t.Error(c)
	}
	// A file ffmpeg cannot read is sent as it is: better than silence.
	os.WriteFile(filepath.Join(r.music, "other.aiff"), bytes.Repeat([]byte("nonsense"), 900), 0o644)
	if c, b, q, _ := ask("other", "?quality=saving"); c != 200 || q != "original" || len(b) != 7200 {
		t.Error("broken file:", c, q, len(b))
	}
	r.get(o, "PUT", "/api/v1/server", m{"copies": m{"offer": false}}, nil)
	r.get(o, "GET", "/api/v1/qualities", nil, &list)
	if _, _, q, _ := ask(wav, "?quality=saving"); q != "original" || len(list) != 1 {
		t.Error("switched off:", q, list)
	}
	if after, _ := os.Stat(big); !after.ModTime().Equal(before.ModTime()) || after.Size() != before.Size() {
		t.Error("the music file changed")
	}
	if left, _ := filepath.Glob(filepath.Join(r.s.copies.dir(), "*.part")); len(left) > 0 {
		t.Error(left)
	}
}
