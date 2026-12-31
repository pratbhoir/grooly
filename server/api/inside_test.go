package api

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"go.senan.xyz/taglib"
)

const timedKhudi = "[00:00.10] One line of it\n[00:00.40] And another one\n[00:00.70] And the last"

func (x *tubeRig) answer(l map[string]string) {
	x.mu.Lock()
	defer x.mu.Unlock()
	x.answers, x.online = l, nil
}

// again downloads the song anew and gives what is in its file.
func (x *tubeRig) again() map[string][]string {
	x.t.Helper()
	khudi := m{"title": "Khudi", "artist": "The Local Train", "ms": 1000, "song": "0"}
	x.get(x.owner, "POST", "/api/v1/requests", m{"name": "Wanted", "source": "List", "songs": []m{khudi}}, nil)
	x.until("the song", func() bool { return x.mine()[0].State == "ready" })
	at := filepath.Join(x.music, "The Local Train", "Vaaqif", "02 Khudi.mp3")
	tags, err := taglib.ReadTags(at)
	if err != nil {
		x.t.Fatal(err)
	}
	if tags["TITLE"][0] != "Khudi" || tags["TRACKNUMBER"][0] != "2" {
		x.t.Fatal(tags)
	}
	if b, err := taglib.ReadImage(at); err != nil || len(b) == 0 {
		x.t.Fatal("no cover", err)
	}
	return tags
}

func TestLyricsAndGenreInFiles(t *testing.T) {
	const group, singer, other = "11111111-1111-1111-1111-111111111111", "22222222-2222-2222-2222-222222222222", "33333333-3333-3333-3333-333333333333"
	lrclib := `[{"trackName":"Khudi","artistName":"The Local Train","albumName":"Vaaqif","duration":DUR,"syncedLyrics":"` + strings.ReplaceAll(timedKhudi, "\n", `\n`) + `"}]`
	recordings := `{"recordings":[
		{"title":"Khudi","artist-credit":[{"name":"Somebody Else","artist":{"id":"` + other + `","name":"Somebody Else"}}],"releases":[{"title":"Vaaqif","release-group":{"id":"` + other + `"}}]},
		{"title":"Khudi","artist-credit":[{"name":"The Local Train","artist":{"id":"` + singer + `","name":"The Local Train"}}],"releases":[{"title":"Hits","release-group":{"id":"` + other + `"}},{"title":"Vaaqif","release-group":{"id":"` + group + `"}}]}]}`
	albumRock := `{"genres":[{"name":"hindi","count":9},{"name":"indie rock","count":1},{"name":"rock","count":4}]}`
	for _, c := range []struct {
		name    string
		answers map[string]string
		set     m
		apple   bool
		genre   string
		lyrics  bool
	}{
		{name: "from the album", genre: "Rock", lyrics: true, answers: map[string]string{"/api/search": lrclib, "/ws/2/recording": recordings, "/ws/2/release-group/" + group: albumRock}},
		{name: "from the artist", genre: "Pop", answers: map[string]string{"/api/search": "[]", "/ws/2/recording": recordings, "/ws/2/release-group/" + group: `{"genres":[]}`, "/ws/2/artist/" + singer: `{"genres":[{"name":"pop","count":2}]}`}},
		{name: "from Apple", apple: true, genre: "Alternative", answers: map[string]string{"/api/search": "[]", "/search": `{"results":[{"trackName":"Khudi","artistName":"Somebody Else","primaryGenreName":"Jazz"},{"trackName":"Khudi","artistName":"The Local Train","primaryGenreName":"Alternative"}]}`}},
		{name: "nobody answers"},
		{name: "switched off", set: m{"extras": false}, answers: map[string]string{"/api/search": lrclib, "/ws/2/recording": recordings, "/ws/2/release-group/" + group: albumRock}},
	} {
		t.Run(c.name, func(t *testing.T) {
			x := newTube(t)
			for k, v := range c.answers {
				c.answers[k] = strings.ReplaceAll(v, "DUR", "5")
			}
			x.answer(c.answers)
			if !x.state().Extras {
				t.Fatal("not on from the start")
			}
			if c.apple {
				x.get(x.owner, "PUT", "/api/v1/server", m{"askApple": true}, nil)
			}
			if c.set != nil {
				x.get(x.owner, "PUT", "/api/v1/downloads", c.set, nil)
			}
			x.get(x.owner, "PUT", "/api/v1/downloads", m{"on": true}, nil)
			tags := x.again()
			if g := strings.Join(tags["GENRE"], "|"); g != c.genre {
				t.Errorf("genre %q instead of %q; asked %q", g, c.genre, x.online)
			}
			got := strings.Join(tags["LYRICS"], "\n")
			if c.lyrics != strings.Contains(got, "[00:00.40]") || !c.lyrics && got != "" {
				t.Errorf("lyrics: %q; asked %q", got, x.online)
			}
			x.mu.Lock()
			asked := slices.Clone(x.online)
			x.mu.Unlock()
			if c.set != nil && len(asked) != 0 {
				t.Error("asked although it is off: ", asked)
			}
			if !c.apple && slices.ContainsFunc(asked, func(s string) bool { return strings.HasPrefix(s, "/search") }) {
				t.Error("asked Apple without leave")
			}
			if l, _ := os.ReadDir(filepath.Join(x.s.Data, "downloads")); slices.ContainsFunc(l, func(e os.DirEntry) bool { return strings.HasPrefix(e.Name(), "song-") }) {
				t.Error("left something behind")
			}
			// Grooly itself reads the words from the file, without looking online.
			if c.lyrics {
				var f struct{ Songs []struct{ ID, Genre string } }
				x.get(x.owner, "GET", "/api/v1/search?q=Khudi", nil, &f)
				var w wordsOf
				x.get(x.owner, "GET", "/api/v1/songs/"+f.Songs[0].ID+"/lyrics", nil, &w)
				if w.Source != "file" || !w.Timed || f.Songs[0].Genre != "Rock" {
					t.Errorf("%+v %+v", w, f)
				}
			}
		})
	}
}
