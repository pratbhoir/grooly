package api

import (
	"path/filepath"
	"testing"
	"time"

	"grooly/store"
	"grooly/tone"
)

func TestFirstRun(t *testing.T) {
	r := newRig(t)
	tone.Write(t, filepath.Join(r.music, "a", "x.mp3"), 1, "Morning Rain (www.site.com)", "Sam Lee", "Hill")
	other := filepath.Join(r.music, "b")
	tone.Write(t, filepath.Join(other, "y.mp3"), 2, "Night Train", "Ann Roy", "Far")
	if err := r.s.db.AddFolder(filepath.Join(r.music, "a"), ""); err != nil {
		t.Fatal(err)
	}
	o := r.signin("Owner", "owner", "")

	var hello struct{ First bool }
	r.get(o, "GET", "/api/v1/hello", nil, &hello)
	if !hello.First {
		t.Fatal("a new server does not ask")
	}
	titles := func() (out []string) {
		var l []store.Song
		r.get(o, "GET", "/api/v1/songs", nil, &l)
		for _, x := range l {
			out = append(out, x.Title)
		}
		return
	}
	folders := func() []store.Folder {
		l, err := r.s.db.Folders()
		if err != nil {
			t.Fatal(err)
		}
		return l
	}

	// A folder that cannot be read leaves the old one.
	if code := first3(r.do(o, "POST", "/api/v1/firstrun/folder", m{"path": filepath.Join(r.music, "none")})); code < 400 {
		t.Fatal("took a folder that is not there", code)
	}
	r.settle()
	if l := folders(); len(l) != 1 || filepath.Base(l[0].Path) != "a" {
		t.Fatal(l)
	}
	r.get(o, "POST", "/api/v1/firstrun/folder", m{"path": other}, nil)
	r.settle()
	if l := folders(); len(l) != 1 || filepath.Base(l[0].Path) != "b" {
		t.Fatal(l)
	}
	if l := titles(); len(l) != 1 || l[0] != "Night Train" {
		t.Fatal(l)
	}
	// And back to the whole folder, which holds the old one.
	r.get(o, "POST", "/api/v1/firstrun/folder", m{"path": r.music}, nil)
	r.settle()
	if l := titles(); len(l) != 2 {
		t.Fatal(l)
	}

	// What the owner switches off on the setup page stays off, and what is not mentioned stays as it is.
	if err := r.s.db.Set("linkSongs", "1"); err != nil {
		t.Fatal(err)
	}

	// Turning tidying off shows names as the files have them.
	r.get(o, "POST", "/api/v1/firstrun", m{"tidy": false, "download": false}, nil)
	r.settle()
	found := false
	for _, x := range titles() {
		found = found || x == "Morning Rain (www.site.com)"
	}
	if !found || r.s.db.Tidying() != "off" || r.s.db.Setting("onlineDetails") == "1" {
		t.Fatal(titles(), r.s.db.Tidying())
	}

	if r.s.db.Setting("download") != "0" || r.s.db.Setting("linkSongs") != "1" {
		t.Fatal(r.s.db.Setting("download"), r.s.db.Setting("linkSongs"))
	}

	// Asked once only.
	r.get(o, "GET", "/api/v1/hello", nil, &hello)
	if hello.First {
		t.Fatal("asks again")
	}
	for _, p := range []string{"/api/v1/firstrun", "/api/v1/firstrun/folder"} {
		if code := first3(r.do(o, "POST", p, m{"tidy": true, "path": other})); code != 409 {
			t.Fatal(p, code)
		}
	}
}

func TestFirstRunFillsWhatWasFound(t *testing.T) {
	r := newRig(t)
	asked, down := []string{}, false
	fake := musicServices(&asked, &down)
	defer fake.Close()
	r.s.urls.lyrics, r.s.urls.albums, r.s.urls.pictures, r.s.turn.gap = fake.URL, fake.URL, fake.URL, 1
	tone.Write(t, filepath.Join(r.music, "x.mp3"), 1, "Morning Rain", "Sam Lee", "")
	if err := r.s.db.AddFolder(r.music, ""); err != nil {
		t.Fatal(err)
	}
	r.s.scan.start()
	r.settle()
	o := r.signin("Owner", "owner", "")
	if len(asked) != 0 {
		t.Fatal("asked before being allowed", asked)
	}
	r.get(o, "POST", "/api/v1/firstrun", m{"tidy": true, "online": true, "fill": true}, nil)
	for i := 0; ; i++ {
		var l []store.Song
		r.get(o, "GET", "/api/v1/songs", nil, &l)
		if len(l) == 1 && l[0].Album == "Hill Station" && !r.s.lookups.state().Running {
			break
		}
		if i > 500 {
			t.Fatal("not filled in", l, asked)
		}
		r.settle()
		time.Sleep(5 * time.Millisecond)
	}
	if r.s.db.Setting("detailsSince") == "1" || r.s.db.Setting("onlineLyrics") != "1" || r.s.db.Setting("onlineCovers") != "1" {
		t.Fatal("settings", r.s.db.Setting("detailsSince"))
	}
}
