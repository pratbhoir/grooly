package store

import (
	"testing"

	"grooly/tone"
)

func TestANewTagReplacesWhatWasFoundOnline(t *testing.T) {
	was := raw{Title: "Old", Album: "Downloads", Year: 0, Guess: guessAlbum}
	now := raw{Title: "New", Album: "Other folder", Year: 2001, Guess: guessAlbum}
	e := edits{"o:title": "Found", "o:album": "Hill Station", "o:year": "1999", "artist": "Typed"}
	if !outdated(e, was, now) {
		t.Fatal("nothing dropped")
	}
	// The album was only a folder's name, so moving the file keeps what was found.
	if _, ok := e["o:title"]; ok || e["o:year"] != "" || e["o:album"] != "Hill Station" || e["artist"] != "Typed" {
		t.Fatal(e)
	}
	if outdated(e, now, now) {
		t.Fatal("dropped with nothing changed")
	}
}

func TestTrackNumbersAtTheStartOfNames(t *testing.T) {
	for name, want := range map[string]string{"01 - Song": "01", "7. Song": "7", "12_Song": "12", "(3) Song": "3", "04 Song": "04", "1999": "", "01": "01", "Song 2": "", "1000 Miles": ""} {
		got := ""
		if m := fileNumber.FindStringSubmatch(name); m != nil {
			got = m[1]
		}
		if got != want {
			t.Errorf("%q: %q", name, got)
		}
	}
}

func TestProblemsInOneFolder(t *testing.T) {
	l := newLib(t)
	for i, p := range []string{"one/a.mp3", "one/sub/b.mp3", "onetwo/c.mp3"} {
		tone.Write(t, l.p(p), byte(i+1), "Song "+p, "Sam Lee", "Album "+p)
	}
	l.scan()
	all, n, _, err := l.Problems(l.me, "year", "", 100, false)
	if err != nil || n != 3 || len(all) != 3 {
		t.Fatal(n, err)
	}
	folders, err := l.ProblemFolders()
	if err != nil || len(folders) != 3 || folders[0] != l.p("one") {
		t.Fatal(folders, err)
	}
	// "onetwo" only starts the same, so it is another folder.
	if _, n, _, err = l.Problems(l.me, "year", l.p("one"), 100, false); err != nil || n != 2 {
		t.Fatal(n, err)
	}
}
