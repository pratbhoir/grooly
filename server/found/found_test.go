package found

import (
	"testing"

	"grooly/store"
)

func c(title, artist, album string, ms int, kind string, sources ...string) store.Found {
	if len(sources) == 0 {
		sources = []string{"MusicBrainz"}
	}
	return store.Found{Title: title, Artists: []string{artist}, Album: album, Ms: ms, Kind: kind, Sources: sources}
}

func TestSureIsHardToEarn(t *testing.T) {
	song := Song{Title: "Morning Rain", Artist: "Sam Lee", Album: "Downloads", Ms: 200000}
	for _, x := range []struct {
		why  string
		song Song
		all  []store.Found
		sure bool
		best string
	}{
		{"two services agree", song, []store.Found{c("Morning Rain", "Sam Lee", "Hill Station", 201000, "soundtrack"), c("Morning Rain", "Sam Lee", "Hill Station", 200000, "", "LRCLIB")}, true, "Hill Station"},
		{"the album is the file's own", Song{"Morning Rain", "Sam Lee", "Hill Station", 200000}, []store.Found{c("Morning Rain", "Sam Lee", "Hill Station", 200000, "album")}, true, "Hill Station"},
		{"one service only", song, []store.Found{c("Morning Rain", "Sam Lee", "Hill Station", 200000, "album")}, false, "Hill Station"},
		{"another singer", song, []store.Found{c("Morning Rain", "Ann Roy", "Covers", 200000, "album", "MusicBrainz", "LRCLIB")}, false, "Covers"},
		{"another length", song, []store.Found{c("Morning Rain", "Sam Lee", "Hill Station", 260000, "album", "MusicBrainz", "LRCLIB")}, false, "Hill Station"},
		{"unknown artist", Song{"Morning Rain", "Unknown artist", "Downloads", 200000}, []store.Found{c("Morning Rain", "Sam Lee", "Hill Station", 200000, "album", "MusicBrainz", "LRCLIB")}, false, "Hill Station"},
		{"a compilation", song, []store.Found{c("Morning Rain", "Sam Lee", "Best Of", 200000, "compilation", "MusicBrainz", "LRCLIB")}, false, "Best Of"},
		{"two albums are as good", song, []store.Found{c("Morning Rain", "Sam Lee", "Hill Station", 200000, "album", "MusicBrainz", "LRCLIB"), c("Morning Rain", "Sam Lee", "Night Songs", 200000, "album", "MusicBrainz", "LRCLIB")}, false, ""},
		{"a remix is not this song", song, []store.Found{c("Morning Rain (Remix)", "Sam Lee", "Mixes", 200000, "album", "MusicBrainz", "LRCLIB"), c("Morning Rain", "Sam Lee", "Hill Station", 202000, "album")}, false, "Hill Station"},
		{"another song", song, []store.Found{c("Evening Sun", "Sam Lee", "Hill Station", 200000, "album")}, false, "-"},
	} {
		l := Rank(x.song, x.all, 6)
		if got := Sure(x.song, l); got != x.sure {
			t.Error(x.why, "sure =", got, l)
		}
		switch {
		case x.best == "-" && len(l) != 0:
			t.Error(x.why, "kept another song", l)
		case x.best != "" && x.best != "-" && (len(l) == 0 || l[0].Album != x.best):
			t.Error(x.why, "best is", l)
		}
	}
}

func TestRemarksComeOff(t *testing.T) {
	got := Neat(store.Found{Title: `Morning Rain (From "Hill Station")`, Album: "Best Of Sam", Kind: "compilation"})
	if got.Title != "Morning Rain" || got.Album != "Hill Station" || got.Kind != "soundtrack" {
		t.Fatal(got)
	}
	if got = Neat(store.Found{Album: "Hill Station (Original Motion Picture Soundtrack)"}); got.Album != "Hill Station" || got.Kind != "soundtrack" {
		t.Fatal(got)
	}
	if got = Neat(store.Found{Album: "Morning Rain - Single"}); got.Album != "Morning Rain" {
		t.Fatal(got)
	}
}

func TestWhichAlbum(t *testing.T) {
	song := Song{Title: "Morning Rain", Artist: "Sam Lee", Ms: 200000}
	gathered := c("Morning Rain", "Sam Lee", "100 Greatest Morning Songs", 200000, "", "LRCLIB")
	own := c("Morning Rain", "Sam Lee", "Hill Station", 200000, "", "LRCLIB")
	if l := Rank(song, []store.Found{gathered, own}, 6); l[0].Album != "Hill Station" || l[1].Kind != "compilation" {
		t.Fatal(l)
	}
	// One boxed edition does not make an album a compilation, and the first year stays.
	box, first := c("Morning Rain", "Sam Lee", "Hill Station", 200000, "compilation"), c("Morning Rain", "Sam Lee", "Hill Station", 200000, "album", "LRCLIB")
	box.Year, first.Year = 2020, 2001
	if l := Rank(song, []store.Found{box, first}, 6); len(l) != 1 || l[0].Kind != "album" || l[0].Year != 2001 {
		t.Fatal(l)
	}
	for _, x := range []string{"track07", "Track 7", "AUD-0003", "07", "New Recording 2"} {
		if !Nameless(x) {
			t.Error("has a name", x)
		}
	}
	for _, x := range []string{"Yellow", "Song 2 Remember", "7 Years"} {
		if Nameless(x) {
			t.Error("has no name", x)
		}
	}
}

func TestServices(t *testing.T) {
	mb, err := MusicBrainz([]byte(`{"recordings":[{"title":"Morning Rain","length":200000,"first-release-date":"2001-02-03","artist-credit":[{"name":"Sam Lee"}],"releases":[
		{"title":"Best Of","date":"2010","status":"Official","release-group":{"primary-type":"Album","secondary-types":["Compilation"]}},
		{"title":"Hill Station","date":"2001","status":"Official","release-group":{"primary-type":"Album","secondary-types":["Soundtrack"]},"artist-credit":[{"name":"Ann Roy"}]}]}]}`), "")
	if err != nil || len(mb) != 2 || mb[0].Album != "Hill Station" || mb[0].Kind != "soundtrack" || mb[0].Year != 2001 || mb[0].AlbumArtist != "Ann Roy" {
		t.Fatal(mb, err)
	}
	lr, err := LRCLIB([]byte(`[{"trackName":"Morning Rain","artistName":"Sam Lee & Ann Roy","albumName":"Hill Station","duration":200.4}]`))
	if err != nil || len(lr[0].Artists) != 2 || lr[0].Ms != 200400 {
		t.Fatal(lr, err)
	}
	ap, err := Apple([]byte(`{"results":[{"trackName":"Morning Rain","artistName":"Sam Lee","collectionName":"Hill Station","releaseDate":"2001-01-01T00:00:00Z","trackTimeMillis":200000,"primaryGenreName":"Pop"}]}`))
	if err != nil || ap[0].Year != 2001 || ap[0].Genre != "Pop" {
		t.Fatal(ap, err)
	}
	for _, bad := range []string{"", "<html>", "{}x"} {
		if _, err := Apple([]byte(bad)); err == nil {
			t.Fatal("read nonsense", bad)
		}
	}
}
