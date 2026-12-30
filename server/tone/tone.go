// Package tone makes tiny music files for tests.
package tone

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"

	"go.senan.xyz/taglib"
)

// Bytes is a small valid MP3 (silent, with bytes that differ by seed), about 5 seconds long.
func Bytes(seed byte) []byte {
	var b bytes.Buffer
	for i := range 200 {
		f := make([]byte, 417) // MPEG-1 layer 3, 128 kbps, 44.1 kHz
		copy(f, []byte{0xFF, 0xFB, 0x90, 0x00})
		f[60], f[61] = seed, byte(i)
		b.Write(f)
	}
	return b.Bytes()
}

func Write(t testing.TB, path string, seed byte, tags ...string) {
	t.Helper()
	os.MkdirAll(filepath.Dir(path), 0o755)
	if err := os.WriteFile(path, Bytes(seed), 0o644); err != nil {
		t.Fatal(err)
	}
	Tag(t, path, tags...)
}

// Tag sets title, artist, album, genre, date and album artist, in that order.
func Tag(t testing.TB, path string, tags ...string) {
	t.Helper()
	m := map[string][]string{}
	for i, v := range tags {
		if v != "" {
			m[[]string{"TITLE", "ARTIST", "ALBUM", "GENRE", "DATE", "ALBUMARTIST"}[i]] = []string{v}
		}
	}
	if err := taglib.WriteTags(path, m, taglib.Clear); err != nil {
		t.Fatal(err)
	}
}
