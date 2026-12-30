package api

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"testing"

	"grooly/tone"
)

// Pieces of YouTube Music's answers, cut down from real ones of 31 December 2026.

func said(t string) string { return fmt.Sprintf(`{"runs":[{"text":%q}]}`, t) }

func sungBy(l ...string) string {
	var b []string
	for _, n := range l {
		b = append(b, fmt.Sprintf(`{"text":%q,"navigationEndpoint":{"browseEndpoint":{"browseId":"UCx","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_ARTIST"}}}}}`, n))
	}
	return `{"runs":[` + strings.Join(b, `,{"text":" & "},`) + `]}`
}

func rowOf(kind, title, by, long string) string {
	col := func(t string) string { return `{"musicResponsiveListItemFlexColumnRenderer":{"text":` + t + `}}` }
	return `{"musicResponsiveListItemRenderer":{"overlay":{"watchEndpointMusicConfig":{"musicVideoType":"MUSIC_VIDEO_TYPE_` + kind + `"}},"flexColumns":[` +
		col(said(title)) + `,` + col(by) + `,` + col(`{"runs":[{"text":"Vaaqif","navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb_0zVXxrZ8Ohp"}}}]}`) +
		`],"fixedColumns":[{"musicResponsiveListItemFixedColumnRenderer":{"text":` + said(long) + `}}]}}`
}

func cardOf(base, title, under, id string) string {
	return fmt.Sprintf(`{"musicTwoRowItemRenderer":{"title":%s,"subtitle":%s,"navigationEndpoint":{"browseEndpoint":{"browseId":%q}},"thumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"%s/cover=w226-h226","width":226},{"url":"%s/cover=w544-h544","width":544},{"url":"%s/cover=w1200-h1200","width":1200}]}}}}`,
		said(title), said(under), id, base, base, base)
}

func headOf(title, under, by string) string {
	return `"tabs":[{"musicResponsiveHeaderRenderer":{"title":` + said(title) + `,"subtitle":` + said(under) + `,"straplineTextOne":` + said(by) + `}}]`
}

func TestYouTubeMusic(t *testing.T) {
	r := newRig(t)
	var fake *httptest.Server
	fake = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		if strings.HasPrefix(q.URL.Path, "/cover") {
			w.Write([]byte("\x89PNG\r\n\x1a\n and so on"))
			return
		}
		if q.URL.Path == "/page" {
			io.WriteString(w, "<html>not a picture</html>")
			return
		}
		var b struct{ URL, BrowseID, Params, Continuation string }
		json.NewDecoder(q.Body).Decode(&b)
		local := sungBy("The Local Train")
		switch cut := b.URL + b.BrowseID + b.Params + b.Continuation; cut {
		case "https://music.youtube.com/@thelocaltrain":
			io.WriteString(w, `{"endpoint":{"browseEndpoint":{"browseId":"UCTzjnbxgPIHYD0_qDBvNOSQ"}}}`)
		case "https://music.youtube.com/@nobodyatall":
			io.WriteString(w, `{"endpoint":{"browseEndpoint":{"browseId":"FEmusic_home"}}}`)
		case "UCTzjnbxgPIHYD0_qDBvNOSQ":
			fmt.Fprintf(w, `{"header":{"musicImmersiveHeaderRenderer":{"title":%s,"thumbnail":{"thumbnails":[{"url":"%s/cover=w540-h225-p-l90-rj","width":540}]}}},"contents":[
				{"musicShelfRenderer":{"contents":[%s],"bottomEndpoint":{"browseEndpoint":{"browseId":"VLOLAK5uy_top"}}}},
				{"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":%s,"moreContentButton":{"buttonRenderer":{"navigationEndpoint":{"browseEndpoint":{"browseId":"MPADx","params":"all"}}}}}},"contents":[%s]}},
				{"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":%s}},"contents":[%s]}},
				{"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":%s}},"contents":[%s]}}]}`,
				said("The Local Train"), fake.URL, rowOf("ATV", "Choo Lo", local, "3:54"),
				said("Albums"), cardOf(fake.URL, "Vaaqif", "2018", "MPREb_0zVXxrZ8Ohp"),
				said("Singles & EPs"), cardOf(fake.URL, "Gustaakh", "2017", "MPREb_8t1klZaS2dx")+","+cardOf(fake.URL, "Small", "EP • 2016", "MPREb_9t1klZaS2dx"),
				said("Featured on"), cardOf(fake.URL, "Indie", "Playlist • YouTube Music", "VLRDCLAK5uy_x"))
		case "VLOLAK5uy_top":
			fmt.Fprintf(w, `{"contents":{%s,"musicPlaylistShelfRenderer":{"contents":[%s,%s]}}}`, headOf("Top songs", "Playlist • 2026", ""),
				rowOf("ATV", "Choo Lo", local, "3:54"), rowOf("ATV", "Dil Mere", local, "1:04:21"))
		case "MPADxall":
			fmt.Fprintf(w, `{"contents":{"gridRenderer":{"items":[%s,%s]}}}`, cardOf(fake.URL, "Vaaqif", "Album • 2018", "MPREb_0zVXxrZ8Ohp"), cardOf(fake.URL, "Aalas Ka Pedh", "Album • 2015", "MPREb_1zVXxrZ8Ohp"))
		case "MPREb_0zVXxrZ8Ohp":
			fmt.Fprintf(w, `{"contents":{%s,"more":[{"musicShelfRenderer":{"contents":[%s,%s]}},{"musicCarouselShelfRenderer":{"contents":[%s]}}]}}`, headOf("Vaaqif", "Album • 2018", "The Local Train"),
				rowOf("ATV", "Gustaakh", `{}`, "3:05"), rowOf("OMV", "Khudi", `{}`, "0:01"), cardOf(fake.URL, "Another", "Album", "MPREb_2zVXxrZ8Ohp"))
		case "VLOLAK5uy_kVbJ7Y_Jhs7aS26erWG09Ze6tmP5czZN4":
			fmt.Fprintf(w, `{"contents":{"musicPlaylistShelfRenderer":{"contents":[%s]}}}`, rowOf("ATV", "Gustaakh", local, "3:05"))
		case "VLPLcw4uXTGSF4BqFIAoibzJ6hpvHnScjGhn":
			fmt.Fprintf(w, `{"contents":{%s,"musicPlaylistShelfRenderer":{"contents":[%s,%s,%s,{"continuationItemRenderer":{"x":{"token":"page2"}}}]},"continuations":[{"nextContinuationData":{"continuation":"suggestions"}}]}}`,
				headOf("Party Songs", "Playlist • 2026", ""), rowOf("OMV", "Derp", sungBy("Bassjackers", "MAKJ"), "3:26")+","+rowOf("OMV", "Khudi", local, "9:58"),
				rowOf("UGC", "Party Favor - Give It To Me (Official Video)", said("Broken Keys"), "2:54"), rowOf("ATV", "", local, ""))
		case "page2":
			fmt.Fprintf(w, `{"onResponseReceivedActions":[{"appendContinuationItemsAction":{"continuationItems":[%s,{"continuationItemRenderer":{"x":{"token":"gone"}}}]}}]}`, rowOf("ATV", "Last", local, "2:00"))
		case "gone":
			http.Error(w, "no", 500)
		default:
			io.WriteString(w, `{"responseContext":{}}`)
		}
	}))
	defer fake.Close()
	r.s.urls = services{youtube: fake.URL, spotify: fake.URL, music: fake.URL}
	o := r.signin("Owner", "owner", "")
	u := r.signin("U", "member", o)
	g := r.signin("G", "guest", o)
	tone.Write(t, filepath.Join(r.music, "x.mp3"), 1, "Khudi", "The Local Train", "Vaaqif")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	look := func(text string) (l looked) {
		t.Helper()
		r.get(u, "POST", "/api/v1/requests/look", m{"text": text}, &l)
		return
	}
	const artist = "https://music.youtube.com/@thelocaltrain?si=m3P8arNt7yG8al88&drli=1"
	if l := look(artist); len(l.Songs) != 0 || len(l.Releases) != 0 || len(l.Notes) != 1 || !strings.Contains(l.Notes[0], "the owner switches on") {
		t.Errorf("switched off: %+v", l)
	}
	pic := "/api/v1/requests/picture?u=" + url.QueryEscape(fake.URL+"/cover=w544-h544")
	if c, _, _ := r.do(u, "GET", pic, nil); c != 404 {
		t.Error("a picture while switched off", c)
	}
	r.get(o, "PUT", "/api/v1/server", m{"linkSongs": true}, nil)

	l := look(artist)
	if l.Name != "The Local Train" || l.Kind != "artist" || l.Source != "YouTube Music artist" || !l.Many || len(l.Notes) != 0 || l.Picture != fake.URL+"/cover=w544-h544-p-l90-rj" {
		t.Errorf("%+v", l)
	}
	if len(l.Songs) != 2 || l.Songs[0].Title != "Choo Lo" || l.Songs[0].Artist != "The Local Train" || l.Songs[0].Ms != 234_000 || l.Songs[1].Ms != 3_861_000 {
		t.Errorf("%+v", l.Songs)
	}
	var got []string
	for _, x := range l.Releases {
		got = append(got, x.Kind+" "+x.Title+" "+x.Year)
		if x.Picture != fake.URL+"/cover=w544-h544" {
			t.Error(x)
		}
	}
	if s := strings.Join(got, ", "); s != "Album Vaaqif 2018, Album Aalas Ka Pedh 2015, Single Gustaakh 2017, EP Small 2016" {
		t.Error(s)
	}

	// An album of the artist, by its own link and by that of its playlist.
	for _, x := range []string{l.Releases[0].Link, "https://music.youtube.com/playlist?list=OLAK5uy_kVbJ7Y_Jhs7aS26erWG09Ze6tmP5czZN4"} {
		l = look(x)
		if l.Name != "Vaaqif" || l.By != "The Local Train" || l.Source != "YouTube Music album" || len(l.Songs) != 2 || len(l.Releases) != 0 ||
			l.Songs[0].Artist != "The Local Train" || l.Songs[0].State != "need" || l.Songs[1].State != "have" || l.Songs[1].Ms != 1000 {
			t.Errorf("%s: %+v", x, l)
		}
	}
	l = look("https://youtube.com/playlist?list=PLcw4uXTGSF4BqFIAoibzJ6hpvHnScjGhn&si=x")
	if l.Name != "Party Songs" || l.Source != "YouTube playlist" || len(l.Songs) != 4 || len(l.Notes) != 1 || l.Songs[1].State != "have" || // the length of a video is not compared
		l.Songs[0].Artist != "Bassjackers, MAKJ" || l.Songs[2].Artist != "Party Favor" || l.Songs[2].Title != "Give It To Me" || l.Songs[3].Title != "Last" {
		t.Errorf("%+v", l)
	}
	for _, x := range []string{"https://www.youtube.com/@nobodyatall", "https://music.youtube.com/browse/MPREb_aaaaaaaaaaa", "https://music.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaaa"} {
		if l := look(x); len(l.Songs) != 0 || len(l.Notes) != 1 || !strings.Contains(l.Notes[0], "No songs were found") {
			t.Errorf("%s: %+v", x, l)
		}
	}

	if c, b, h := r.do(u, "GET", pic, nil); c != 200 || h.Get("Content-Type") != "image/png" || !strings.HasPrefix(string(b), "\x89PNG") {
		t.Error("no picture", c)
	}
	if c, _, _ := r.do(g, "GET", pic, nil); c != 403 {
		t.Error("a guest", c)
	}
	if c, _, _ := r.do("", "GET", pic, nil); c != 401 {
		t.Error("nobody", c)
	}
	for _, x := range []string{fake.URL + "/page", "http://127.0.0.1/x.png", "https://evil.example/x.png", ""} {
		if c, _, _ := r.do(u, "GET", "/api/v1/requests/picture?u="+url.QueryEscape(x), nil); c != 404 {
			t.Error(x, c)
		}
	}
	for x, want := range map[string]bool{
		"https://yt3.googleusercontent.com/a=w1-h1": true, "https://image-cdn-ak.spotifycdn.com/image/a": true, "https://i.scdn.co/image/a": true,
		"http://i.scdn.co/a": false, "https://i.scdn.co:8443/a": false, "https://x@i.scdn.co/a": false, "https://i.scdn.co.evil.example/a": false,
		"https://evilspotifycdn.com/a": false, "https://i.scdn.co@127.0.0.1/a": false,
	} {
		if r.s.pictured(x) != want {
			t.Error(x, !want)
		}
	}
}
