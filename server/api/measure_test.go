package api

import (
	"database/sql"
	"encoding/binary"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"grooly/store"
)

func TestReadingWhatFfmpegSays(t *testing.T) {
	const end = "Summary:\n\n  Integrated loudness:\n    I:         -11.5 LUFS\n    Threshold: -21.6 LUFS\n\n  Sample peak:\n    Peak:       -0.3 dBFS\n"
	for _, x := range []struct {
		said       string
		head, tail int64
	}{
		{"", 0, 0},
		{"[silencedetect @ 0] silence_start: 0\n[silencedetect @ 0] silence_end: 1.25 | silence_duration: 1.25\n", 1200, 0},
		{"silence_start: 60\nsilence_end: 61 | silence_duration: 1\nsilence_start: 96.5\nsilence_end: 100 | silence_duration: 3.5\n", 0, 3450},
		{"silence_start: -0.01\nsilence_end: 2 | x\nsilence_start: 98\n", 1950, 1950},
		{"silence_start: 1\nsilence_end: 100 | x\n", 0, 0}, // nearly all silent
	} {
		h, err := heard(x.said+end, "out_time_us=50\nprogress=continue\nout_time_us=100000000\nprogress=end\n")
		if err != nil || h.gain == nil || *h.gain != -6.5 || h.peak != .9661 || h.head != x.head || h.tail != x.tail {
			t.Error(x.said, h, err)
		}
	}
	if h, err := heard("    I:         -70.0 LUFS\n", "out_time_us=9000000"); err != nil || h.gain != nil {
		t.Error(h, err)
	}
	if _, err := heard("no audio", ""); err == nil {
		t.Error("heard something")
	}
}

// wave writes a second of silence, then a tone, then two seconds of silence.
func wave(t *testing.T, path string, loud float64) {
	const rate = 22050
	var b []byte
	for i := range rate * 9 {
		v := 0.
		if i > rate && i < rate*7 {
			v = loud * math.Sin(float64(i)*2*math.Pi*997/rate)
		}
		b = binary.LittleEndian.AppendUint16(b, uint16(int16(v*32767)))
	}
	h := []byte("RIFF\x00\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00")
	binary.LittleEndian.PutUint32(h[4:], uint32(36+len(b)))
	h = binary.LittleEndian.AppendUint32(h, rate)
	h = binary.LittleEndian.AppendUint32(h, rate*2)
	h = append(h, "\x02\x00\x10\x00data"...)
	h = binary.LittleEndian.AppendUint32(h, uint32(len(b)))
	os.MkdirAll(filepath.Dir(path), 0o755)
	if err := os.WriteFile(path, append(h, b...), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestMeasuring(t *testing.T) {
	if ffmpeg() == "" {
		t.Skip("ffmpeg is not here")
	}
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	wave(t, filepath.Join(r.music, "loud.wav"), .8)
	wave(t, filepath.Join(r.music, "it's 50% #quiet é.wav"), .05)
	os.WriteFile(filepath.Join(r.music, "broken.mp3"), []byte(strings.Repeat("no music", 900)), 0o644)
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	raw, err := sql.Open("sqlite", filepath.Join(r.s.Data, "grooly.db")) // as if the tags gave a wrong length
	if err != nil {
		t.Fatal(err)
	}
	if _, err = raw.Exec("update song set ms=4000"); err != nil {
		t.Fatal(err)
	}
	raw.Close()
	r.s.volume.calm = time.Millisecond
	r.get(o, "PUT", "/api/v1/server", m{"measure": true}, nil)
	var x volumeState
	for range 600 {
		if x = r.s.volume.state(); !x.Running && x.Done == x.All && x.All > 0 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if x.Done != x.All || x.All < 2 || x.Problem != "" {
		t.Fatalf("%+v", x)
	}
	var l struct{ Songs []store.Song }
	r.get(o, "GET", "/api/v1/browse?path="+strings.ReplaceAll(r.music, `\`, "%5C"), nil, &l)
	n := 0
	for _, s := range l.Songs {
		if !strings.HasSuffix(s.Path, ".wav") {
			continue
		}
		n++
		if s.Gain == nil || s.Head < 900 || s.Head > 1000 || s.Tail < 1900 || s.Tail > 2000 || s.Ms < 8900 || s.Ms > 9100 {
			t.Fatalf("%+v", s)
		}
		want := -18 - (20*math.Log10(.8) - 3.7)
		if strings.Contains(s.Path, "quiet") {
			want = -18 - (20*math.Log10(.05) - 3.7)
		}
		if math.Abs(*s.Gain-want) > 1 {
			t.Error(s.Path, *s.Gain, want)
		}
	}
	if n != 2 {
		t.Fatal(n, l)
	}
	ids, known := []string{"5", "x"}, map[string]store.Known{}
	for _, s := range l.Songs {
		ids = append(ids, strconv.FormatInt(s.ID, 10))
	}
	r.get(o, "POST", "/api/v1/levels", m{"ids": ids}, &known)
	if len(known) != 2 {
		t.Error(known)
	}
	for _, s := range l.Songs {
		if k, ok := known[strconv.FormatInt(s.ID, 10)]; ok && (*k.Gain != *s.Gain || k.Head != s.Head || k.Tail != s.Tail) {
			t.Error(k, s)
		}
	}
}
