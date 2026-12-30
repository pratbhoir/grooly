package api

import (
	"cmp"
	"context"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"

	"go.senan.xyz/taglib"

	"grooly/lyric"
	"grooly/store"
)

// A search that did not find all there could be is made again after a week, since people keep adding words.
const lyricsAgain = 7 * 24 * time.Hour

// lyrics looks beside the file, inside it, in what was found before, and online only if the owner allows it.
// Words with times come first, wherever they are from.
func (s *Server) lyrics(a *ask) (any, error) {
	x, err := s.db.Song(a.user.ID, a.id("id"))
	if err != nil {
		return nil, err
	}
	path, _, _, err := s.db.File(a.user.ID, x.ID)
	if err != nil {
		return nil, err
	}
	own := ownWords(path, int(x.Ms))
	kept := s.db.Lyric(x.ID)
	kept.Body = lyric.Tidy(kept.Body)
	online := s.db.Setting("onlineLyrics") == "1"
	if lyric.Wordless(x.Title) { // words found for it earlier were another version's
		kept.Body, kept.English, kept.Music = "", "", true
	}

	text, source, letters := best(own, kept, int(x.Ms))
	finished := lyric.Timed(text) && lyric.Fits(text, int(x.Ms)) && (letters != "" && !lyric.Guessed(text) || !lyric.Foreign(text) || kept.English != "")
	old := time.Since(time.UnixMilli(kept.At)) > lyricsAgain
	if online && (a.URL.Query().Get("again") != "" || !finished && old) {
		wait := 20 * time.Second
		if text != "" { // there is something to show already
			wait = 6 * time.Second
		}
		ctx, stop := context.WithTimeout(a.Context(), wait)
		defer stop()
		if w, err := s.lookup(ctx, x, own); err == nil {
			next := store.Lyric{Body: w.Text, Source: "LRCLIB", English: w.English, Music: w.Music, At: time.Now().UnixMilli()}
			// A song now known to have no words drops what was taken for its words before.
			if !next.Music && (next.Body == "" || !lyric.Timed(next.Body) && lyric.Timed(kept.Body)) {
				next.Body, next.English = kept.Body, cmp.Or(w.English, kept.English)
			}
			if err := s.db.SaveLyric(x.ID, next); err != nil {
				return nil, err
			}
			kept = next
			text, source, letters = best(own, kept, int(x.Ms))
		}
	}
	return m{"text": text, "timed": lyric.Timed(text), "letters": letters, "source": source, "music": text == "" && kept.Music, "online": online}, nil
}

// best chooses between the words that came with the file and those found online, and writes them in English letters.
func best(own string, kept store.Lyric, ms int) (text, source, letters string) {
	text, source = own, "file"
	if own == "" || !(lyric.Timed(own) && lyric.Fits(own, ms)) && lyric.Timed(kept.Body) {
		text, source = kept.Body, kept.Source
	}
	if !lyric.Foreign(text) {
		return
	}
	made, ok := lyric.Letters(text)
	if ok && !lyric.Guessed(text) {
		return text, source, made
	}
	if kept.English != "" && lyric.Same(text, kept.English) {
		return text, source, kept.English
	}
	return text, source, made
}

// ownWords reads the words that came with a song. Adverts do not count as words.
func ownWords(path string, ms int) string {
	plain := ""
	good := func(t string) bool {
		if t = lyric.Tidy(t); t == "" {
			return false
		}
		if lyric.Timed(t) && lyric.Fits(t, ms) {
			plain = t
			return true
		}
		if plain == "" {
			plain = t
		}
		return false
	}
	stem := strings.TrimSuffix(path, filepath.Ext(path))
	for _, e := range []string{".lrc", ".LRC", ".Lrc", ".txt"} {
		if i, err := os.Stat(stem + e); err != nil || !i.Mode().IsRegular() || i.Size() > 1<<20 {
			continue
		}
		if b, err := os.ReadFile(stem + e); err == nil && good(lyric.Decode(b)) {
			return plain
		}
	}
	if tags, err := taglib.ReadTags(path); err == nil {
		for _, k := range []string{"SYNCEDLYRICS", "LYRICS", "UNSYNCEDLYRICS"} {
			if good(strings.Join(tags[k], "\n")) {
				return plain
			}
		}
	}
	return plain
}

// lookup asks the lyrics database, from the surest question to the widest, and stops at words with times.
func (s *Server) lookup(ctx context.Context, x store.Song, own string) (w lyric.Words, err error) {
	song := lyric.Song{Title: x.Title, Artist: x.Artist, Album: x.Album, Ms: int(x.Ms)}
	title, artist := lyric.Title(x.Title, x.Artist), lyric.Artist(x.Artist)
	var all []lyric.Found
	answered := false
	search := func(q url.Values) error {
		var l []lyric.Found
		if err := s.get(ctx, s.urls.lyrics+"/api/search?"+q.Encode(), &l); err != nil {
			return err
		}
		all, answered = append(all, l...), true
		return nil
	}
	for _, ask := range []func() error{
		func() error { return search(url.Values{"track_name": {title}, "artist_name": {artist}}) },
		func() error {
			var f lyric.Found
			q := url.Values{"track_name": {x.Title}, "artist_name": {x.Artist}, "duration": {fmt.Sprint(x.Ms / 1000)}}
			if err := s.get(ctx, s.urls.lyrics+"/api/get?"+q.Encode(), &f); err != nil {
				return nil // also the answer when it has none
			}
			all = append(all, f)
			return nil
		},
		func() error {
			if w.Text != "" || w.Music {
				return nil
			}
			return search(url.Values{"track_name": {title}}) // songs of a film are often listed under the singer
		},
	} {
		if e := ask(); e != nil {
			err = e
		}
		if w = lyric.Pick(song, all, own); lyric.Timed(w.Text) {
			return w, nil
		}
	}
	if w.Text != "" || answered && err == nil {
		return w, nil
	}
	return w, cmp.Or(err, context.Cause(ctx))
}
