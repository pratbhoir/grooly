package api

import (
	"cmp"
	"errors"
	"fmt"
	"io"
	"log"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"

	"go.senan.xyz/taglib"

	"grooly/store"
)

// How new files are named and where they go. In a downloads folder they are called "Main artist - Title",
// without folders, and so they are in a folder inside the collection. In the owner's own collection they are filed under artist and album. Both can be changed.

var (
	nameStyles = []string{"artist", "artists", "number"}
	treeStyles = []string{"none", "person", "request", "artist", "album"}
)

type filing struct {
	folder      store.Folder
	root        string // the folder, or one inside it that is only for new songs
	names, tree string
	by, request string // who asked, and the request's name
	no          int    // place in the request
}

// apart says if a folder is only for requests.
func (s *Server) apart(f store.Folder) bool {
	return f.ID != 0 && strconv.FormatInt(f.ID, 10) == s.db.Setting("requestsFolder")
}

func (s *Server) filing(f store.Folder) filing {
	x := filing{folder: f, root: f.Path, names: s.db.Setting("downloadNames"), tree: s.db.Setting("downloadTree")}
	apart := s.apart(f)
	if in := s.db.Setting("downloadInside"); in != "" && !apart {
		if to, ok := s.fetching.folder(); ok && to.ID == f.ID {
			x.root, apart = filepath.Join(f.Path, in), true
		}
	}
	if !slices.Contains(nameStyles, x.names) {
		x.names = map[bool]string{true: "artist", false: "number"}[apart]
	}
	if !slices.Contains(treeStyles, x.tree) {
		x.tree = map[bool]string{true: "none", false: "album"}[apart]
	}
	return x
}

// problem says why nothing can be saved there, or "". The folder inside is made with the first song.
func (x filing) problem() string {
	if x.root == x.folder.Path || !exists(x.root) {
		return writable(x.folder.Path)
	}
	p := writable(x.root)
	if p != "" { // most often the whole music folder is read-only, and that is what has to change
		p = cmp.Or(writable(x.folder.Path), p)
	}
	return p
}

func (x filing) of(by, request string, no int) filing {
	x.by, x.request, x.no = by, request, no
	return x
}

type named struct{ title, by, album, albumBy, track string }

func namesIn(tags map[string][]string) named {
	tag := func(k string) string { return strings.TrimSpace(strings.Join(tags[k], ", ")) }
	return named{tag("TITLE"), tag("ARTIST"), tag("ALBUM"), tag("ALBUMARTIST"), tag("TRACKNUMBER")}
}

// place gives the folder and the name without its ending.
func (x filing) place(n named) (dir, file string) {
	main := store.MainArtist(n.by)
	dir = x.root
	switch x.tree {
	case "person":
		dir = filepath.Join(dir, safeName(cmp.Or(x.by, "Added by the owner")))
	case "request":
		dir = filepath.Join(dir, safeName(cmp.Or(x.request, "Added by the owner")))
	case "artist":
		dir = filepath.Join(dir, safeName(main))
	case "album":
		dir = filepath.Join(dir, safeName(cmp.Or(n.albumBy, n.by)), safeName(cmp.Or(n.album, "Singles")))
	}
	with := func(by string) string {
		if r := []rune(by); len(r) > 36 && len(r)+len([]rune(n.title)) > 76 { // the title matters more
			by = strings.TrimSpace(string(r[:36]))
		}
		return safeName(by + " - " + n.title)
	}
	switch x.names {
	case "artist":
		return dir, with(main)
	case "artists":
		return dir, with(n.by)
	}
	no := x.no
	if x.tree == "album" {
		t, _, _ := strings.Cut(n.track, "/")
		no, _ = strconv.Atoi(strings.TrimSpace(t))
	}
	if no > 0 {
		return dir, safeName(fmt.Sprintf("%02d %s", no, n.title))
	}
	return dir, safeName(n.title)
}

// claim makes an empty file with a name that is free, so that two arriving files can never overwrite each other.
func claim(dir, file, ext string) (string, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	for i := 1; ; i++ {
		to := filepath.Join(dir, file+ext)
		if i > 1 {
			to = filepath.Join(dir, fmt.Sprintf("%s (%d)%s", file, i, ext))
		}
		c, err := os.OpenFile(to, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o644)
		if errors.Is(err, os.ErrExist) && i < 100 {
			continue
		}
		if err != nil {
			return "", err
		}
		return to, c.Close()
	}
}

type kept struct{ title, by, path string }

// keep checks an arriving file, fills in a missing title and artist, and puts it in its place.
// It never replaces a file.
func (x filing) keep(name string, from io.Reader) (k kept, err error) {
	ext := strings.ToLower(filepath.Ext(name))
	if !store.AudioTypes[ext] {
		return k, bad(400, "This is not a music file.")
	}
	if err = os.MkdirAll(x.root, 0o755); err != nil {
		return
	}
	tmp, err := os.CreateTemp(x.root, ".grooly-*"+ext)
	if err != nil {
		return
	}
	at := tmp.Name()
	tmp.Close()
	os.Remove(at)
	defer os.Remove(at) // gone already when all went well
	if _, err = copyTo(at, from, 2<<30); err != nil {
		return
	}
	if p, e := taglib.ReadProperties(at); e != nil || p.Length <= 0 {
		return k, bad(400, "This file is damaged or is not music.")
	}
	tags, _ := taglib.ReadTags(at)
	n, set := namesIn(tags), map[string][]string{}
	if n.title == "" || n.by == "" {
		bare := strings.TrimSuffix(name, filepath.Ext(name))
		if a, t, ok := strings.Cut(bare, " - "); ok {
			n.by, n.title = cmp.Or(n.by, strings.TrimSpace(a)), cmp.Or(n.title, strings.TrimSpace(t))
		}
		n.title, n.by = cmp.Or(n.title, bare), cmp.Or(n.by, "Unknown artist")
		set["TITLE"], set["ARTIST"] = []string{n.title}, []string{n.by}
	}
	if n.album == "" && x.tree != "album" { // otherwise the whole folder would look like one album
		n.album = n.title
		set["ALBUM"] = []string{n.album}
	}
	if len(set) > 0 {
		if err = taglib.WriteTags(at, set, 0); err != nil {
			return
		}
	}
	k.title, k.by = n.title, n.by
	dir, file := x.place(n)
	to, err := claim(dir, file, ext)
	if err != nil {
		return
	}
	if err = os.Rename(at, to); err != nil {
		os.Remove(to)
		return
	}
	k.path = to
	return
}

// writable says in plain words why nothing can be saved in a folder, or "".
func writable(path string) string {
	t, err := os.CreateTemp(path, ".grooly-*")
	if err == nil {
		t.Close()
		os.Remove(t.Name())
		return ""
	}
	switch {
	case errors.Is(err, os.ErrNotExist):
		return "The folder " + path + " is not there. Check that its drive is connected and, with Docker, that the folder is among the app’s volumes."
	case errors.Is(err, syscall.EROFS):
		return "The folder " + path + " is read-only for Grooly. In CasaOS or another app that shows the volumes, change “read_only: true” to “read_only: false” for " + path + " and save. With Grooly’s own compose.yaml, put MUSIC_READ_ONLY=false in .env."
	}
	return "Grooly may not write to " + path + ". The user it runs as needs the right to write there: in Docker that is “user:”, or PUID and PGID with Grooly’s own compose.yaml. Also check that the folder is not read-only (“read_only: false”, or MUSIC_READ_ONLY=false in .env)."
}

// replacing puts a new file where a wrong one was. The old file is only set aside until the new one is in its
// place, and comes back when that fails.
func (s *Server) replacing(d store.Download, put func() (string, error)) (string, error) {
	aside := ""
	if d.Old != "" && exists(d.Old) && !s.db.SharedDownload(d.ID, d.Old) {
		to := filepath.Join(filepath.Dir(d.Old), ".grooly-old-"+strconv.FormatInt(d.ID, 10)+filepath.Ext(d.Old))
		if err := os.Rename(d.Old, to); err != nil {
			log.Print("downloads: the old file stays: ", err)
		} else {
			aside = to
		}
	}
	path, err := put()
	if aside == "" {
		return path, err
	}
	if err != nil || path == "" {
		if e := os.Rename(aside, d.Old); e != nil {
			log.Print("downloads: ", e)
		}
		return path, err
	}
	if e := os.Remove(aside); e != nil {
		log.Print("downloads: ", e)
	}
	return path, s.db.FileGone(d.Old)
}

// ---------- Moving songs that were downloaded before to where new ones go

type moveState struct {
	Running bool   `json:"running"`
	Done    int    `json:"done"`
	All     int    `json:"all"`
	Problem string `json:"problem"`
}

type mover struct {
	mu    sync.Mutex
	state moveState
}

func (m *mover) now() moveState { m.mu.Lock(); defer m.mu.Unlock(); return m.state }

func within(root, p string) bool {
	rel, err := filepath.Rel(root, p)
	return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))
}

// elsewhere lists downloaded files in other places than where new ones go.
func (s *Server) elsewhere(to store.Folder) (l []store.Placed, folders []store.Folder, err error) {
	all, err := s.db.PlacedFiles()
	if err != nil {
		return
	}
	if folders, err = s.db.Folders(); err != nil {
		return
	}
	root := s.filing(to).root
	for _, p := range all {
		if !within(root, p.Path) && slices.ContainsFunc(folders, func(f store.Folder) bool { return within(f.Path, p.Path) }) {
			l = append(l, p)
		}
	}
	return
}

func (c *fetcher) moveAll() error {
	to, ok := c.folder()
	if !ok {
		return bad(409, "Add a music folder first.")
	}
	if p := c.s.filing(to).problem(); p != "" {
		return bad(409, p)
	}
	l, folders, err := c.s.elsewhere(to)
	if err != nil {
		return err
	}
	c.moving.mu.Lock()
	defer c.moving.mu.Unlock()
	if c.moving.state.Running {
		return bad(409, "The songs are being moved already.")
	}
	c.moving.state = moveState{Running: true, All: len(l)}
	c.wg.Go(func() {
		left, why := 0, ""
		for _, p := range l {
			if c.ctx.Err() != nil {
				break
			}
			if err := c.moveOne(p, to, folders); err != nil {
				log.Print("moving: ", p.Path, ": ", err)
				said := store.Said{Text: "The reason is in the log."}
				errors.As(err, &said)
				left, why = left+1, said.Text
			}
			c.moving.mu.Lock()
			c.moving.state.Done++
			c.moving.mu.Unlock()
		}
		c.moving.mu.Lock()
		c.moving.state.Running = false
		if left > 0 {
			c.moving.state.Problem = fmt.Sprintf("%d of %d songs could not be moved and stay where they are. %s", left, len(l), why)
		}
		c.moving.mu.Unlock()
		log.Printf("moving: %d songs moved to %s, %d stayed", len(l)-left, c.s.filing(to).root, left)
		c.s.scan.only(to.ID, true)
	})
	return nil
}

func (c *fetcher) moveOne(p store.Placed, to store.Folder, folders []store.Folder) error {
	c.s.files.Lock() // a scan at the same moment would take it for a song that is gone
	defer c.s.files.Unlock()
	was, err := os.Stat(p.Path)
	if errors.Is(err, os.ErrNotExist) {
		return bad(404, "Some files are not there any more.")
	}
	if err != nil {
		return err
	}
	tags, err := taglib.ReadTags(p.Path)
	if err != nil {
		return err
	}
	n := namesIn(tags)
	n.title, n.by = cmp.Or(n.title, strings.TrimSuffix(filepath.Base(p.Path), filepath.Ext(p.Path))), cmp.Or(n.by, "Unknown artist")
	dir, file := c.s.filing(to).of(p.By, p.For, p.No).place(n)
	at, err := claim(dir, file, strings.ToLower(filepath.Ext(p.Path)))
	if err != nil {
		return err
	}
	if os.Rename(p.Path, at) != nil { // another drive
		if err := c.copyOver(p.Path, at, was); err != nil {
			os.Remove(at)
			return err
		}
	}
	now, err := os.Stat(at)
	if err != nil {
		return err
	}
	if err := c.s.db.MoveFile(p.Path, at, to.ID, now.Size(), now.ModTime().UnixNano()); err != nil {
		return err
	}
	for _, f := range folders { // folders that Grooly made for it, if nothing else is in them
		for d := filepath.Dir(p.Path); d != f.Path && within(f.Path, d); d = filepath.Dir(d) {
			if os.Remove(d) != nil {
				break
			}
		}
	}
	return nil
}

func (c *fetcher) copyOver(from, to string, was os.FileInfo) error {
	tmp := filepath.Join(filepath.Dir(to), ".grooly-move"+filepath.Ext(to))
	os.Remove(tmp)
	defer os.Remove(tmp)
	f, err := os.Open(from)
	if err != nil {
		return err
	}
	n, err := copyTo(tmp, f, 2<<30)
	f.Close()
	if err != nil {
		return err
	}
	if n != was.Size() {
		return errors.New("the copy is not complete")
	}
	if err := os.Chtimes(tmp, was.ModTime(), was.ModTime()); err != nil {
		return err
	}
	if err := os.Rename(tmp, to); err != nil {
		return err
	}
	if err := os.Remove(from); err != nil { // never two copies
		return bad(409, "Grooly may not delete files in "+filepath.Dir(from)+". Let it write to that folder until the songs are moved.")
	}
	return nil
}
