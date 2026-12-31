package store

import (
	"encoding/binary"
	"os"
	"path/filepath"
	"testing"
)

// oggPage makes one page. Packets that fill their last piece go on in the next page.
func oggPage(kind byte, time uint64, stream, no uint32, lace []byte, body []byte) []byte {
	b := append([]byte("OggS\x00"), kind)
	b = binary.LittleEndian.AppendUint64(b, time)
	b = binary.LittleEndian.AppendUint32(b, stream)
	b = binary.LittleEndian.AppendUint32(b, no)
	b = append(b, 0, 0, 0, 0, byte(len(lace)))
	b = append(append(b, lace...), body...)
	binary.LittleEndian.PutUint32(b[22:], oggSum(b))
	return b
}

func TestTheSoundOfAnOpusFile(t *testing.T) {
	p := filepath.Join(t.TempDir(), "a.opus")
	sum := func(pages ...[]byte) string {
		var b []byte
		for _, x := range pages {
			b = append(b, x...)
		}
		os.WriteFile(p, b, 0o644)
		s, _ := SoundSum(p)
		return s
	}
	fill := func(first string, n int) []byte { return append([]byte(first), make([]byte, n-len(first))...) }
	head := oggPage(2, 0, 7, 0, []byte{19}, fill("OpusHead", 19))
	tags := oggPage(0, 0, 7, 1, []byte{40}, fill("OpusTags", 40))
	was := sum(head, tags, oggPage(0, 960, 7, 2, []byte{3}, []byte("one")), oggPage(4, 1920, 7, 3, []byte{3}, []byte("two")))
	if was == "" {
		t.Fatal("not read")
	}
	// Tags that take two pages move the sound along, and it is still the same.
	long, rest := oggPage(0, 0, 7, 1, []byte{255}, fill("OpusTags", 255)), oggPage(1, 0, 7, 2, []byte{9}, make([]byte, 9))
	if now := sum(head, long, rest, oggPage(0, 960, 7, 3, []byte{3}, []byte("one")), oggPage(4, 1920, 7, 4, []byte{3}, []byte("two"))); now != was {
		t.Error("longer tags changed the sound")
	}
	for what, pages := range map[string][][]byte{
		"other sound":             {head, tags, oggPage(0, 960, 7, 2, []byte{3}, []byte("one")), oggPage(4, 1920, 7, 3, []byte{3}, []byte("tow"))},
		"another time":            {head, tags, oggPage(0, 961, 7, 2, []byte{3}, []byte("one")), oggPage(4, 1920, 7, 3, []byte{3}, []byte("two"))},
		"a missing end":           {head, tags, oggPage(0, 960, 7, 2, []byte{3}, []byte("one"))},
		"a page too few":          {head, tags, oggPage(4, 1920, 7, 3, []byte{3}, []byte("two"))},
		"another stream":          {head, tags, oggPage(4, 1920, 8, 2, []byte{3}, []byte("two"))},
		"no sound at all":         {head, tags},
		"sound in the tags' page": {head, oggPage(0, 0, 7, 1, []byte{40, 3}, append(fill("OpusTags", 40), "one"...)), oggPage(4, 960, 7, 2, []byte{3}, []byte("two"))},
	} {
		if sum(pages...) == was {
			t.Error(what, "went unnoticed")
		}
	}
	bad := oggPage(4, 1920, 7, 3, []byte{3}, []byte("two"))
	bad[len(bad)-1] ^= 1
	if sum(head, tags, oggPage(0, 960, 7, 2, []byte{3}, []byte("one")), bad) != "" {
		t.Error("a damaged page went unnoticed")
	}
}
