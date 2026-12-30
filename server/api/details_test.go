package api

import (
	"path/filepath"
	"strconv"
	"testing"

	"grooly/store"
	"grooly/tone"
)

func TestSongDetails(t *testing.T) {
	r := newRig(t)
	o := r.signin("Owner", "owner", "")
	mem := r.signin("Mem", "member", o)
	tone.Write(t, filepath.Join(r.music, "Hills", "one.mp3"), 1, "Morning Rain - PagalWorld.com", "Sam Lee", "Hill Station")
	r.get(o, "POST", "/api/v1/folders", m{"path": r.music}, nil)
	r.settle()
	var songs []store.Song
	r.get(o, "GET", "/api/v1/songs", nil, &songs)
	if len(songs) != 1 || songs[0].Title != "Morning Rain" {
		t.Fatal(songs)
	}
	id := strconv.FormatInt(songs[0].ID, 10)

	var d store.Details
	var these []store.Song
	r.get(mem, "POST", "/api/v1/songs/these", m{"ids": []string{id, "12"}}, &these)
	if len(these) != 1 || these[0].Title != "Morning Rain" {
		t.Fatal(these)
	}
	r.get(mem, "GET", "/api/v1/songs/"+id+"/details", nil, &d)
	if d.Path != "" || d.Fields["title"].From != "tidied" || d.Fields["title"].File != "Morning Rain - PagalWorld.com" {
		t.Fatal(d)
	}
	r.get(o, "GET", "/api/v1/songs/"+id+"/details", nil, &d)
	if d.Path == "" {
		t.Fatal("the owner sees where the file is")
	}

	var c store.Change
	r.get(o, "POST", "/api/v1/details", m{"ids": []string{id}, "set": m{"title": "Morning Rain (Live)"}}, &c)
	for _, x := range []m{
		{"ids": []string{}, "set": m{"title": "x"}}, {"ids": []string{"12"}, "set": m{"title": "x"}}, {"ids": []string{id, "nonsense"}, "set": m{"title": "x"}},
		{"ids": []string{id}, "set": m{"kbps": "1"}}, {"ids": []string{id}, "set": m{}},
	} {
		if code, b, _ := r.do(o, "POST", "/api/v1/details", x); code < 400 || code >= 500 {
			t.Error(x, code, string(b))
		}
	}
	var names struct {
		State   string
		Changes []store.Proposal
		History []store.Change
	}
	r.get(o, "GET", "/api/v1/names", nil, &names)
	if names.State != "on" || len(names.Changes) != 0 || len(names.History) != 1 {
		t.Fatal(names)
	}
	r.get(o, "POST", "/api/v1/changes/"+strconv.FormatInt(c.ID, 10)+"/undo", m{}, nil)
	r.get(o, "GET", "/api/v1/songs", nil, &songs)
	if songs[0].Title != "Morning Rain" {
		t.Fatal(songs[0].Title)
	}

	// Switched off, the names are as the files have them, and tidying is offered again.
	r.get(o, "POST", "/api/v1/names", m{"on": false}, nil)
	r.get(o, "GET", "/api/v1/names", nil, &names)
	r.get(o, "GET", "/api/v1/songs", nil, &songs)
	if names.State != "off" || len(names.Changes) != 1 || songs[0].Title != "Morning Rain - PagalWorld.com" {
		t.Fatal(names, songs[0].Title)
	}
}
