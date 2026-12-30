package api

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"go.senan.xyz/taglib"

	"grooly/lyric"
	"grooly/store"
	"grooly/tone"
)

type wordsOf struct {
	Text, Letters, Source string
	Timed, Music, Online  bool
}

func TestLyrics(t *testing.T) {
	r := newRig(t)
	const mine = "नदी के किनारे\nनदी के पार घर है\nहवा मेरा नाम लेती है\nरात भर दिया जलता है"
	const urdu = "[00:00.10]دریا کے پار ایک گھر ہے\n[00:00.60]ہوا میرا نام لیتی ہے\n[00:01.20]رات بھر چراغ جلتا ہے"
	const latin = "[00:00.10]Darya ke paar ek ghar hai\n[00:00.60]Hawa mera naam leti hai\n[00:01.20]Raat bhar charagh jalta hai"
	asked, down := []string{}, false
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		asked = append(asked, q.URL.Path+" "+q.URL.Query().Get("track_name")+" / "+q.URL.Query().Get("artist_name"))
		if down {
			http.Error(w, "busy", 429)
			return
		}
		if strings.HasSuffix(q.URL.Path, "/get") {
			http.Error(w, "none", 404)
			return
		}
		l := []lyric.Found{}
		switch q.URL.Query().Get("track_name") {
		case "Duur Se":
			l = append(l, lyric.Found{TrackName: "Duur Se", ArtistName: "Hassan & Roshaan", Duration: 5, PlainLyrics: mine},
				lyric.Found{TrackName: "Duur Se", ArtistName: "Hassan & Roshaan feat. Amna Riaz", Duration: 5, SyncedLyrics: urdu},
				lyric.Found{TrackName: "Duur Se (feat. Amna Riaz)", ArtistName: "Hassan & Roshaan", Duration: 5, SyncedLyrics: latin})
		case "Advert":
			l = append(l, lyric.Found{TrackName: "Advert", ArtistName: "A", Duration: 5, SyncedLyrics: "[00:00.10]One\n[00:00.60]Two\n[00:01.20]Three"})
		case "Tune":
			l = append(l, lyric.Found{TrackName: "Tune", ArtistName: "A", Duration: 5, Instrumental: true})
		}
		json.NewEncoder(w).Encode(l)
	}))
	defer fake.Close()
	r.s.urls.lyrics = fake.URL
	put := func(file, title, artist, tag, beside, ext string) {
		p := filepath.Join(r.music, file+".mp3")
		tone.Write(t, p, file[0], title, artist, "Album")
		if tag != "" {
			if err := taglib.WriteTags(p, map[string][]string{"LYRICS": {tag}}, 0); err != nil {
				t.Fatal(err)
			}
		}
		if beside != "" {
			os.WriteFile(filepath.Join(r.music, file+ext), []byte(beside), 0o644)
		}
	}
	put("1", "Duur Se", "Hassan & Roshaan, Amna Riaz, Roshaan Sherwani", "", mine, ".lrc")
	put("2", "Advert", "A", "www.Songs.PK\nwww.Songs.PK", "", "")
	put("3", "Bulleya", "B", "", urdu, ".LRC")
	put("4", "Tune", "A", "", "", "")
	put("5", "Unknown", "A", "Downloaded from www.x.com", "", "")
	put("7", "Girl (Instrumental Edit)", "A", "", "", "")
	put("6", "Old", "A", "", "[00:00.10]Don\x92t go\n[00:00.60]Two\n[00:01.20]Three", ".lrc")
	o := r.signin("Owner", "owner", "")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	ask := func(title, more string) (w wordsOf) {
		t.Helper()
		var found struct{ Songs []store.Song }
		r.get(o, "GET", "/api/v1/search?q="+strings.ReplaceAll(title, " ", "+"), nil, &found)
		if len(found.Songs) == 0 {
			t.Fatal("no song", title)
		}
		r.get(o, "GET", "/api/v1/songs/"+itoa(found.Songs[0].ID)+"/lyrics"+more, nil, &w)
		return
	}
	// Without the owner's leave nothing is asked, adverts stay hidden and letters are written here.
	if w := ask("Advert", ""); w.Text != "" || w.Online {
		t.Error("an advert was shown", w)
	}
	if w := ask("Bulleya", ""); !w.Timed || !strings.Contains(w.Letters, "[00:01.20]Raat bhar charaagh jalta hai") {
		t.Error(w)
	}
	if w := ask("Old", ""); !strings.Contains(w.Text, "Don’t go") || w.Letters != "" {
		t.Error(w)
	}
	if w := ask("Duur Se", ""); w.Timed || !strings.Contains(w.Letters, "Hava mera naam leti hai") {
		t.Error(w)
	}
	if len(asked) != 0 {
		t.Fatal("asked without leave", asked)
	}
	r.get(o, "PUT", "/api/v1/server", m{"onlineLyrics": true}, nil)
	// Too busy is not the same as none: it is asked again next time.
	down = true
	if w := ask("Duur Se", ""); w.Timed || w.Text == "" {
		t.Error(w)
	}
	down, asked = false, nil
	if w := ask("Duur Se", ""); !w.Timed || w.Text != latin || w.Source != "LRCLIB" {
		t.Error("words with times should win over words without", w)
	}
	if len(asked) != 1 || asked[0] != "/api/search Duur Se / Hassan & Roshaan" {
		t.Error(asked)
	}
	if w := ask("Advert", ""); !w.Timed || !strings.Contains(w.Text, "Two") {
		t.Error("an advert hid the real words", w)
	}
	if w := ask("Tune", ""); !w.Music || w.Text != "" {
		t.Error(w)
	}
	if w := ask("Unknown", ""); w.Music || w.Text != "" || !w.Online {
		t.Error(w)
	}
	// Words taken for an instrumental's before it was known as one are dropped.
	var girl struct{ Songs []store.Song }
	r.get(o, "GET", "/api/v1/search?q=Girl", nil, &girl)
	if err := r.s.db.SaveLyric(girl.Songs[0].ID, store.Lyric{Body: latin, Source: "LRCLIB"}); err != nil {
		t.Fatal(err)
	}
	if w := ask("Girl", ""); !w.Music || w.Text != "" {
		t.Error("an instrumental kept old words", w)
	}
	// What was found, and what was not, is remembered until someone asks again.
	asked = nil
	for _, n := range []string{"Duur Se", "Advert", "Tune", "Unknown", "Old"} {
		ask(n, "")
	}
	if len(asked) != 0 {
		t.Error("asked twice", asked)
	}
	ask("Unknown", "?again=1")
	if len(asked) == 0 {
		t.Error("not asked again")
	}
	r.get(o, "PUT", "/api/v1/server", m{"onlineLyrics": false}, nil)
	if w := ask("Duur Se", ""); w.Text != latin {
		t.Error("what was found is kept", w)
	}
}
