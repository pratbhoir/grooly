package store

import (
	"context"
	"encoding/binary"
	"fmt"
	"os"
	"path/filepath"
	"testing"

	"grooly/tone"
)

type lib struct {
	*Store
	t    *testing.T
	root string
	me   int64
}

func newLib(t *testing.T) *lib {
	d := t.TempDir()
	s, err := Open(filepath.Join(d, "it's a #1 test", "x.db")) // awkward names must work
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Close)
	l := &lib{s, t, filepath.Join(d, "music"), 1}
	os.MkdirAll(l.root, 0o755)
	if err := s.AddFolder(l.root, ""); err != nil {
		t.Fatal(err)
	}
	return l
}
func (l *lib) p(s string) string { return filepath.Join(l.root, filepath.FromSlash(s)) }
func (l *lib) scan() Report {
	l.t.Helper()
	r, err := l.try()
	if err != nil {
		l.t.Fatal(err)
	}
	return r
}
func (l *lib) try() (r Report, err error) {
	fs, _ := l.Folders()
	for _, f := range fs {
		if r, err = l.Scan(context.Background(), f, 4, nil); err != nil {
			return
		}
	}
	return
}
func (l *lib) find(q string) Song {
	l.t.Helper()
	r, _, err := l.Search(l.me, q, 10)
	if err != nil || len(r) == 0 {
		l.t.Fatalf("nothing found for %q (%v)", q, err)
	}
	return r[0]
}

func (l *lib) has(q string) bool { r, _, _ := l.Search(l.me, q, 10); return len(r) > 0 }

func TestSongKeepsItsID(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("A/one.mp3"), 1, "Hello There", "Adele", "25")
	tone.Write(t, l.p("A/two.mp3"), 2, "Skyfall", "Adele", "25")
	if r := l.scan(); r.New != 2 || r.NoAudioKey != 0 {
		t.Fatalf("%+v", r)
	}
	id := l.find("hello there").ID

	tone.Tag(t, l.p("A/one.mp3"), "Hello", "Adele", "25 Deluxe Edition With A Much Longer Name")
	if r := l.scan(); r.Changed != 1 || l.find("hello deluxe").ID != id {
		t.Fatal("correcting tags changed the song", r)
	}
	os.MkdirAll(l.p("B/new"), 0o755)
	os.Rename(l.p("A/one.mp3"), l.p("B/new/renamed.mp3"))
	if r := l.scan(); r.Moved != 1 || r.New != 0 || r.Missing != 0 || l.find("hello").ID != id {
		t.Fatal("moving changed the song", r)
	}
	os.Rename(l.p("B/new/renamed.mp3"), l.p("again.mp3"))
	tone.Tag(t, l.p("again.mp3"), "Hello Again", "Adele", "Other")
	if r := l.scan(); r.Moved != 1 || l.find("hello again").ID != id {
		t.Fatal("moving and correcting together changed the song", r)
	}
	if r := l.scan(); r.New+r.Changed+r.Moved+r.Missing != 0 {
		t.Fatal("a second scan found changes", r)
	}
}

// From Windows to Docker, or to another drive: the same files are somewhere else, and nothing is lost.
func TestLibraryMovesToAnotherPlace(t *testing.T) {
	l := newLib(t)
	next := filepath.Join(t.TempDir(), "music")
	for n, s := range []string{"One", "Two", "Three"} {
		tone.Write(t, l.p("A/"+s+".mp3"), byte(n+1), s, "Adele", "25")
		tone.Write(t, filepath.Join(next, "A", s+".mp3"), byte(n+1), s, "Adele", "25")
	}
	l.scan()
	ids := map[string]int64{}
	for _, s := range []string{"One", "Two", "Three"} {
		ids[s] = l.find(s).ID
	}
	f, _ := l.Folders()
	if err := l.RemoveFolder(f[0].ID); err != nil {
		t.Fatal(err)
	}
	if err := l.AddFolder(next, ""); err != nil {
		t.Fatal(err)
	}
	if r := l.scan(); r.New != 0 || r.Moved != 3 {
		t.Fatalf("%+v", r)
	}
	for s, id := range ids {
		if x := l.find(s); x.ID != id || !x.Playable {
			t.Fatal(s, x)
		}
	}
}

func TestMissingComesBack(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("a.mp3"), 1, "Alpha", "X", "Y")
	tone.Write(t, l.p("b.mp3"), 2, "Beta", "X", "Y")
	l.scan()
	id := l.find("alpha").ID
	os.Rename(l.p("a.mp3"), l.p("../kept.mp3"))
	if r := l.scan(); r.Missing != 1 || l.has("alpha") {
		t.Fatal(r)
	}
	os.Rename(l.p("../kept.mp3"), l.p("elsewhere.mp3"))
	if r := l.scan(); r.Moved != 1 {
		t.Fatal(r)
	}
	if s := l.find("alpha"); s.ID != id || !s.Playable {
		t.Fatal("song did not come back", s)
	}
}

func TestDisconnectedDriveChangesNothing(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("a.mp3"), 1, "Alpha", "X", "Y")
	l.scan()
	os.Rename(l.root, l.root+"-off")
	if _, err := l.try(); err == nil {
		t.Fatal("no error for a missing drive")
	}
	os.MkdirAll(l.root, 0o755)
	if _, err := l.try(); err == nil {
		t.Fatal("no error for an empty drive")
	}
	if !l.find("alpha").Playable {
		t.Fatal("song was lost")
	}
}

func TestCopiesAndReplacedFiles(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("a/x.mp3"), 1, "Alpha", "X", "Y")
	l.scan()
	b, _ := os.ReadFile(l.p("a/x.mp3"))
	os.WriteFile(l.p("a/x (copy).mp3"), b, 0o644)
	if r := l.scan(); r.Copies != 1 || r.New != 0 {
		t.Fatal(r)
	}
	id := l.find("alpha").ID
	os.Remove(l.p("a/x (copy).mp3"))
	l.scan()
	if !l.find("alpha").Playable {
		t.Fatal("removing one copy lost the song")
	}
	tone.Write(t, l.p("a/x.mp3"), 9, "Alpha", "X", "Y")
	l.scan()
	if l.find("alpha").ID != id {
		t.Fatal("a better copy became another song")
	}
	tone.Write(t, l.p("a/x.mp3"), 7, "Something Else", "X", "Y")
	l.scan()
	if l.find("something else").ID == id {
		t.Fatal("a different song took over the old one's place in playlists")
	}
}

func TestNoTagsAndDamagedFiles(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("Akon/01 - Lonely.mp3"), 1, "", "", "")
	tone.Write(t, l.p("Mix/Taio Cruz - Dynamite.mp3"), 2, "", "", "")
	tone.Write(t, l.p("Hindi/गाना.mp3"), 3, "तुम ही हो", "अरिजीत सिंह", "आशिकी")
	os.WriteFile(l.p("Mix/broken.mp3"), []byte("not music"), 0o644)
	os.WriteFile(l.p("Mix/empty.mp3"), nil, 0o644)
	size := make([]byte, 20)
	copy(size, "ID3\x03\x00\x00\x7f\x7f\x7f\x7f")
	os.WriteFile(l.p("Mix/liar.mp3"), size, 0o644)
	r := l.scan()
	if r.Files != 6 || r.New != 6 {
		t.Fatalf("%+v", r)
	}
	if s := l.find("lonely"); s.Title != "Lonely" || s.Artist != "Akon" {
		t.Fatal(s)
	}
	if s := l.find("dynamite"); s.Title != "Dynamite" || s.Artist != "Taio Cruz" {
		t.Fatal(s)
	}
	if s := l.find("अरिजीत"); s.Title != "तुम ही हो" {
		t.Fatal(s)
	}
}

func TestSearch(t *testing.T) {
	l := newLib(t)
	for i, x := range [][3]string{{"Señorita", "Justin Timberlake", "Justified"}, {"Cry Me a River", "Justin Timberlake", "Justified"},
		{"Hips Don't Lie", "Shakira", "Oral Fixation"}, {"Beyoncé Song", "Beyoncé", "B"}, {"Tiësto Theme", "Tiësto", "T"}, {"ਸਿਰਾ", "ਗੁਰਿੰਦਰ", "P"}} {
		tone.Write(t, l.p("s"+string(rune('a'+i))+".mp3"), byte(i+1), x[0], x[1], x[2])
	}
	l.scan()
	for q, want := range map[string]string{"senorita": "Señorita", "SHAKIRA": "Hips Don't Lie", "hips dont": "Hips Don't Lie", "timberlke river": "Cry Me a River",
		"shakria": "Hips Don't Lie", "beyonce": "Beyoncé Song", "tiesto th": "Tiësto Theme", "cry me": "Cry Me a River", "beyoncé": "Beyoncé Song", "tmiberlake rivr": "Cry Me a River", "hsakira hps": "Hips Don't Lie", "ਸਿਰਾ": "ਸਿਰਾ", "ਗੁਰਿਦੰਰ": "ਸਿਰਾ"} {
		r, _, err := l.Search(l.me, q, 10)
		if err != nil || len(r) == 0 || r[0].Title != want {
			t.Errorf("%q gave %v %v, wanted %q", q, r, err, want)
		}
	}
	for _, q := range []string{"", "  ", `"`, "*", "NEAR(", "zzzzzzzz", "' or 1=1", `"; drop table song --hips`} {
		if _, _, err := l.Search(l.me, q, 10); err != nil {
			t.Errorf("%q: %v", q, err)
		}
	}
}

func TestSoundKeyIgnoresOldTags(t *testing.T) {
	d := t.TempDir()
	p := filepath.Join(d, "a.mp3")
	tone.Write(t, p, 1, "A", "B", "C")
	key := func() string { st, _ := os.Stat(p); return audioKey(found{p, st.Size(), 0}) }
	a := key()
	b, _ := os.ReadFile(p)
	old := append([]byte("TAG"), make([]byte, 125)...)
	os.WriteFile(p, append(append([]byte{}, b...), old...), 0o644)
	if key() != a || a == "" {
		t.Error("an old-style tag changed the key")
	}
	ape := make([]byte, 32) // footer only: 32 bytes, no items
	copy(ape, "APETAGEX")
	binary.LittleEndian.PutUint32(ape[8:], 2000)
	binary.LittleEndian.PutUint32(ape[12:], 32)
	os.WriteFile(p, append(append(append([]byte{}, b...), ape...), old...), 0o644)
	if key() != a {
		t.Error("an APE tag changed the key")
	}
}

func TestOneFolderOneAlbum(t *testing.T) {
	l := newLib(t)
	tone.Write(t, l.p("Blue/1.mp3"), 1, "All Rise", "Blue", "Best Of", "", "", "")
	tone.Write(t, l.p("Blue/2.mp3"), 2, "Too Close", "Blue", "Best Of", "", "2002", "Blue")
	tone.Write(t, l.p("Blue/3.mp3"), 3, "Hollow", "Someone Else", "Best Of", "", "", "Someone Else")
	tone.Write(t, l.p("Other/1.mp3"), 4, "Far Away", "Blue", "Best Of", "", "", "")
	l.scan()
	a := l.find("all rise")
	if b := l.find("too close"); a.AlbumID != b.AlbumID || a.Year != 2002 {
		t.Fatal("one album was split", a, b)
	}
	if b := l.find("hollow"); a.AlbumID == b.AlbumID {
		t.Fatal("another artist's album was joined")
	}
	if b := l.find("far away"); a.AlbumID == b.AlbumID {
		t.Fatal("another folder was joined")
	}
	for i, by := range []string{"Alex", "Boys", "Cazzi"} { // a different album artist on every track
		tone.Write(t, l.p(fmt.Sprintf("Club/%d.mp3", i)), byte(10+i), "Club "+by, "Tiesto", "Las Vegas", "", "", by)
	}
	l.scan()
	if x, y, z := l.find("club alex"), l.find("club boys"), l.find("club cazzi"); x.AlbumID != y.AlbumID || y.AlbumID != z.AlbumID {
		t.Fatal("an album with many album artists was split")
	} else if c, _, err := l.Album(l.me, x.AlbumID); err != nil || c.Artist != "Tiesto" {
		t.Fatal(c, err)
	}
	tone.Tag(t, l.p("Blue/1.mp3"), "All Rise", "Blue", "Best Of", "Pop", "", "")
	l.scan()
	if c := l.find("all rise"); c.ID != a.ID || c.AlbumID != a.AlbumID {
		t.Fatal("editing tags moved the song", a, c)
	}
}

func TestFolderPicture(t *testing.T) {
	l := newLib(t)
	for i := range 3 {
		tone.Write(t, l.p(fmt.Sprintf("mixed/%d.mp3", i)), byte(i+1), fmt.Sprintf("Mixed %d", i), fmt.Sprintf("Artist %d", i), fmt.Sprintf("Album %d", i))
		tone.Write(t, l.p(fmt.Sprintf("one/%d.mp3", i)), byte(i+9), fmt.Sprintf("Single %d", i), "One", "Whole")
	}
	l.scan()
	if _, _, f, err := l.AlbumFiles(l.me, l.find("mixed 1").AlbumID); f || err != nil {
		t.Fatal("a mixed folder lends its picture to one song", err)
	}
	if _, _, f, err := l.AlbumFiles(l.me, l.find("single 1").AlbumID); !f || err != nil {
		t.Fatal("an album lost its folder picture", err)
	}
}
