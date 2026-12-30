package api

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"grooly/store"
	"grooly/tone"
)

func TestArtistPictures(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	const id = "11111111-2222-3333-4444-55555555555"
	var mu sync.Mutex
	var asked []string
	var h *httptest.Server
	h = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		mu.Lock()
		asked = append(asked, q.URL.Path+" "+q.URL.Query().Get("query"))
		mu.Unlock()
		p := q.URL.Query()
		switch {
		case q.URL.Path == "/ws/2/artist":
			switch {
			case strings.Contains(p.Get("query"), "asha"):
				fmt.Fprintf(w, `{"artists":[{"id":"%s1","name":"Asha","score":100,"disambiguation":"Indian singer"},{"id":"%s2","name":"Asha","score":98,"area":{"name":"Sweden"}},{"id":"%s3","name":"Asha Bhosle","score":90}]}`, id, id, id)
			case strings.Contains(p.Get("query"), "bob"):
				fmt.Fprintf(w, `{"artists":[{"id":"%s4","name":"Robert","score":100,"aliases":[{"name":"Bob"}]}]}`, id)
			default:
				w.Write([]byte(`{"artists":[]}`))
			}
		case q.URL.Path == "/ws/2/release-group":
			fmt.Fprintf(w, `{"release-groups":[{"id":"%s9","score":100,"title":"First Light","primary-type":"Album","artist-credit":[{"name":"Asha","artist":{"id":"%s2","name":"Asha"}}]}]}`, id, id)
		case q.URL.Path == "/ws/2/artist/"+id+"2":
			w.Write([]byte(`{"relations":[{"type":"wikidata","url":{"resource":"https://www.wikidata.org/wiki/Q42"}}]}`))
		case strings.HasPrefix(q.URL.Path, "/ws/2/artist/"):
			w.Write([]byte(`{"relations":[]}`))
		case p.Get("action") == "wbgetclaims" && p.Get("entity") == "Q42":
			w.Write([]byte(`{"claims":{"P18":[{"mainsnak":{"datavalue":{"value":"Asha on stage.jpg"}}}]}}`))
		case p.Get("titles") == "File:Asha on stage.jpg":
			fmt.Fprintf(w, `{"query":{"pages":{"7":{"imageinfo":[{"thumburl":"%s/thumb.jpg","descriptionurl":"https://commons.wikimedia.org/wiki/File:Asha","extmetadata":{"Artist":{"value":"<a href=\"x\">A. &amp; B.</a>"},"LicenseShortName":{"value":"CC BY-SA 4.0"}}}]}}}}`, h.URL)
		case q.URL.Path == "/thumb.jpg":
			p := image.NewRGBA(image.Rect(0, 0, 400, 600))
			for y := range 600 {
				for x := range 400 {
					p.Set(x, y, color.RGBA{uint8(y / 3), 0, 0, 255})
				}
			}
			jpeg.Encode(w, p, nil)
		default:
			t.Error("asked for ", q.URL)
			w.WriteHeader(404)
		}
	}))
	defer h.Close()
	r.s.urls.albums, r.s.urls.facts, r.s.urls.commons, r.s.turn.gap = h.URL, h.URL, h.URL, time.Millisecond

	tone.Write(t, filepath.Join(r.music, "a", "1.mp3"), 1, "One", "Asha", "First Light", "", "", "Asha")
	tone.Write(t, filepath.Join(r.music, "b", "2.mp3"), 2, "Two", "Bob", "Second", "", "", "Bob")
	tone.Write(t, filepath.Join(r.music, "c", "3.mp3"), 3, "Three", "Nobody Knows", "Third", "", "", "Nobody Knows")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	if len(asked) != 0 {
		t.Fatal("asked online without being told to")
	}
	if c, _, _ := r.do(o, "POST", "/api/v1/faces", nil); c != 409 {
		t.Fatal(c)
	}
	r.get(o, "PUT", "/api/v1/server", m{"onlineFaces": true}, nil)
	var x findState
	for range 300 {
		if x = r.s.faces.state(); !x.Running {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if x.Running || x.All != 3 || x.Done != 3 || x.Found != 1 || x.Problem != "" {
		t.Fatalf("%+v %v", x, asked)
	}
	var l []store.Artist
	r.get(o, "GET", "/api/v1/artists?by=name", nil, &l)
	if len(l) != 3 || l[0].Name != "Asha" || l[0].Picture == 0 || l[1].Picture != 0 {
		t.Fatal(l)
	}
	at := func(i int) string { return fmt.Sprintf("/api/v1/artists/%d", l[i].ID) }
	var p store.ArtistPage
	r.get(o, "GET", at(0), nil, &p)
	if p.Photo != "Photo: A. & B., CC BY-SA 4.0, Wikimedia Commons" || !strings.HasPrefix(p.Link, "https://commons.") {
		t.Fatalf("%+v", p)
	}
	c, b, _ := r.do(o, "GET", at(0)+"/picture?size=320", nil)
	i, _, err := image.Decode(bytes.NewReader(b))
	if c != 200 || err != nil || i.Bounds().Dx() != 320 {
		t.Fatal(c, err)
	}
	if top, _, _, _ := i.At(100, 0).RGBA(); top>>8 > 20 { // the top is kept, not the middle
		t.Fatal(top >> 8)
	}
	if c, _, _ := r.do(o, "GET", at(1)+"/picture", nil); c != 404 {
		t.Fatal(c)
	}

	// By hand
	var who []Person
	r.get(o, "GET", "/api/v1/faces?name=asha", nil, &who)
	if len(who) != 3 || who[0].About != "Indian singer" || who[1].About != "Sweden" {
		t.Fatal(who)
	}
	if c, _, _ := r.do(o, "PUT", at(1)+"/picture?from="+id+"4", nil); c != 404 {
		t.Fatal(c)
	}
	r.get(o, "PUT", at(1)+"/picture?from="+id+"2", nil, nil)
	r.get(o, "DELETE", at(0)+"/picture", nil, nil)
	r.get(o, "GET", "/api/v1/artists?by=name", nil, &l)
	if l[0].Picture != 0 || l[1].Picture == 0 {
		t.Fatal(l)
	}
	var pic bytes.Buffer
	jpeg.Encode(&pic, image.NewRGBA(image.Rect(0, 0, 50, 50)), nil)
	r.get(o, "PUT", at(2)+"/picture", &pic, nil)
	if c, _, _ := r.do(o, "PUT", at(2)+"/picture", strings.NewReader("not a picture")); c != 400 {
		t.Fatal(c)
	}
	r.get(o, "PUT", at(0)+"/like", nil, nil)
	r.get(o, "PUT", at(0), m{"name": "Asha B"}, nil)
	r.get(o, "POST", "/api/v1/artistjoins", m{"to": fmt.Sprint(l[0].ID), "from": []string{fmt.Sprint(l[1].ID)}}, nil)
	r.get(o, "GET", at(1), nil, &p)
	if p.Name != "Asha B" || !p.Liked || p.Songs != 2 || p.Own != "Asha" {
		t.Fatalf("%+v", p.Artist)
	}
	var tidy struct{ Joins []store.Joined }
	r.get(o, "GET", "/api/v1/tidy/artists", nil, &tidy)
	if len(tidy.Joins) != 1 {
		t.Fatal(tidy)
	}
	r.get(o, "DELETE", fmt.Sprintf("/api/v1/artistjoins/%d", l[1].ID), nil, nil)

	mem := r.signin("Tom", "member", o)
	for _, q := range [][2]string{{"PUT", at(0)}, {"PUT", at(0) + "/picture"}, {"POST", "/api/v1/artistjoins"}, {"GET", "/api/v1/tidy/artists"}, {"POST", "/api/v1/volume"}, {"POST", "/api/v1/faces"}} {
		if c, _, _ := r.do(mem, q[0], q[1], m{}); c != 403 {
			t.Error(q, c)
		}
	}
}

func TestWikimediaAddresses(t *testing.T) {
	for address, good := range map[string]bool{
		"https://upload.wikimedia.org/a.jpg": true, "https://thumb.wikimedia.org/a.jpg?utm=1": true,
		"http://upload.wikimedia.org/a.jpg": false, "https://wikimedia.org.example.com/a.jpg": false, "https://evilwikimedia.org/a.jpg": false,
		"https://upload.wikimedia.org:8080/a.jpg": false, "https://x@upload.wikimedia.org/a.jpg": false, "https://127.0.0.1/a.jpg": false,
	} {
		if u, err := url.Parse(address); err != nil || wikimedia(u) != good {
			t.Errorf("%s: %v, want %v", address, !good, good)
		}
	}
}
