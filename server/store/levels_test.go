package store

import (
	"context"
	"math"
	"path/filepath"
	"testing"

	"go.senan.xyz/taglib"
	"grooly/tone"
)

func TestLevelOf(t *testing.T) {
	for name, c := range map[string]struct {
		tags        map[string][]string
		gain, album float64 // 99 is none
		peak        float64
	}{
		"replaygain": {map[string][]string{"REPLAYGAIN_TRACK_GAIN": {"-7.31 dB"}, "REPLAYGAIN_ALBUM_GAIN": {"+1.5 dB"}, "REPLAYGAIN_TRACK_PEAK": {"0.98"}}, -7.31, 1.5, .98},
		"opus":       {map[string][]string{"R128_TRACK_GAIN": {"-1280"}}, 0, 99, 0},
		"itunes":     {map[string][]string{"COMMENT:ITUNNORM": {" 000003E8 00002710 00000000 00000000"}}, -10, 99, 0},
		"nothing":    {map[string][]string{"TITLE": {"x"}}, 99, 99, 0},
		"nonsense":   {map[string][]string{"REPLAYGAIN_TRACK_GAIN": {"loud"}, "COMMENT:ITUNNORM": {"0 0"}}, 99, 99, 0},
		"absurd":     {map[string][]string{"REPLAYGAIN_TRACK_GAIN": {"-400 dB"}}, 99, 99, 0},
	} {
		l := levelOf(c.tags)
		same := func(v *float64, w float64) bool { return v == nil && w == 99 || v != nil && math.Abs(*v-w) < .001 }
		if !same(l.Gain, c.gain) || !same(l.Album, c.album) || l.Peak != c.peak {
			t.Errorf("%s: %v %v %v", name, l.Gain, l.Album, l.Peak)
		}
	}
}

func TestLevelsReachSongs(t *testing.T) {
	l := newLib(t)
	me := l.user("Asha", "member").ID
	p := l.p("A/1.mp3")
	tone.Write(t, p, 1, "One", "Ann", "First")
	tone.Write(t, l.p("A/2.mp3"), 2, "Two", "Ann", "First")
	no(t, taglib.WriteTags(p, map[string][]string{"REPLAYGAIN_TRACK_GAIN": {"-6.00 dB"}, "REPLAYGAIN_TRACK_PEAK": {"0.5"}}, 0))
	l.scan()
	check := func(when string) {
		t.Helper()
		if x := l.find("one"); x.Gain == nil || *x.Gain != -6 || x.Peak != .5 {
			t.Fatal(when, x.Gain, x.Peak)
		}
		if x := l.find("two"); x.Gain != nil {
			t.Fatal(when, "a gain from nowhere")
		}
		if known, all, err := l.Levels(me); known != 1 || all != 2 || err != nil {
			t.Fatal(when, known, all, err)
		}
	}
	check("after a scan")
	// A library from before loudness was known.
	_, err := l.w.Exec("update file set level=0,gain=null,peak=0")
	no(t, err)
	no(t, l.ReadLevels(context.Background()))
	check("after filling in")
}

func TestFindFolders(t *testing.T) {
	l := newLib(t)
	l.user("Owner", "owner")
	me := l.user("Asha", "member").ID
	tone.Write(t, l.p("Rock/Road mixes/1.mp3"), 1, "One", "Ann", "First")
	tone.Write(t, l.p("Rock/Road mixes/CD 1/2.mp3"), 2, "Two", "Ann", "First")
	tone.Write(t, l.p("Pop/Mixes/3.mp3"), 3, "Three", "Ben", "Second")
	l.scan()
	f, err := l.FindFolders(me, "road mi", 10)
	if err != nil || len(f) != 1 || f[0].Name != "Road mixes" || f[0].Songs != 2 || f[0].In != filepath.Base(l.root)+" / Rock" {
		t.Fatal(f, err)
	}
	if f, _ = l.FindFolders(me, "mixes", 10); len(f) != 2 || f[0].Name != "Mixes" {
		t.Fatal(f)
	}
	if f, _ = l.FindFolders(me, "  ", 10); len(f) != 0 {
		t.Fatal(f)
	}
	a, err := l.About(me, l.p("Rock/Road mixes"))
	if err != nil || a.Songs != 2 || a.Ms == 0 || len(a.Trail) != 3 || a.Trail[1].Name != "Rock" || a.Trail[0].Path != l.root {
		t.Fatal(a, err)
	}
	if _, err := l.About(me, filepath.Dir(l.root)); err == nil {
		t.Fatal("a folder outside the library was described")
	}
	fs, _ := l.Folders()
	kid := l.user("Kid", "child").ID
	no(t, l.EditUser(kid, "child", []int64{fs[0].ID}))
	if f, _ = l.FindFolders(kid, "mixes", 10); len(f) != 0 {
		t.Fatal("a closed folder was found", f)
	}
	if _, err := l.About(kid, l.root); err == nil {
		t.Fatal("a closed folder was described")
	}
}
