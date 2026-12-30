package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"grooly/store"
)

func TestFirstFolder(t *testing.T) {
	d, music := t.TempDir(), t.TempDir()
	db, err := store.Open(filepath.Join(d, "grooly.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	count := func(want int) {
		t.Helper()
		if l, err := db.Folders(); err != nil || len(l) != want {
			t.Fatal(l, err)
		}
	}
	firstFolder(db, "")
	firstFolder(db, filepath.Join(music, "not there"))
	count(0)
	firstFolder(db, music)
	firstFolder(db, music)
	count(1)
	l, _ := db.Folders()
	if err := db.RemoveFolder(l[0].ID); err != nil {
		t.Fatal(err)
	}
	firstFolder(db, music) // the owner removed it: leave it so
	count(0)
}

func TestWritable(t *testing.T) {
	d := t.TempDir()
	if err := writable(filepath.Join(d, "new", "data")); err != nil {
		t.Fatal(err)
	}
	if l, _ := os.ReadDir(filepath.Join(d, "new", "data")); len(l) != 0 {
		t.Fatal("left something behind", l)
	}
	f := filepath.Join(d, "file")
	os.WriteFile(f, nil, 0o600)
	if err := writable(f); err == nil || !strings.Contains(err.Error(), "cannot write to its data folder") {
		t.Fatal(err)
	}
}

func TestHealth(t *testing.T) {
	code := 200
	h := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(code) }))
	at := strings.TrimPrefix(h.URL, "http://")
	for _, a := range []string{at, strings.Replace(at, "127.0.0.1", "", 1), strings.Replace(at, "127.0.0.1", "0.0.0.0", 1)} {
		if err := well(a); err != nil {
			t.Fatal(a, err)
		}
	}
	code = 500
	if well(at) == nil {
		t.Fatal("a broken server is not well")
	}
	h.Close()
	if well(at) == nil {
		t.Fatal("a stopped server is not well")
	}
}
