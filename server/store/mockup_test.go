package store

import "testing"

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
