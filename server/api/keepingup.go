package api

import (
	"context"
	"errors"
	"log"
	"slices"
	"strconv"
	"strings"
	"time"

	"grooly/links"
	"grooly/store"
)

// Playlists that grow: Grooly reads the link of a request again now and then, and adds the songs that are new.
// Nothing is taken away when a song leaves the playlist.

var lookEvery = []int{1, 6, 24} // hours

func (s *Server) every() int {
	if n, _ := strconv.Atoi(s.db.Setting("syncHours")); slices.Contains(lookEvery, n) {
		return n
	}
	return lookEvery[0]
}

func (s *Server) weekly() int {
	if n, _ := strconv.Atoi(s.db.Setting("syncMost")); n > 0 {
		return min(n, 1000)
	}
	return 50
}

// followable gives the playlist behind a request. Albums do not grow, and an artist's top songs only change places.
func followable(source, link string) (links.Link, bool) {
	l, err := links.Read(link)
	return l, err == nil && l.Kind == "playlist" && strings.HasSuffix(source, " playlist")
}

func (s *Server) readList(ctx context.Context, l links.Link) (reached, error) {
	key := s.db.Setting("googleKey")
	if s.db.Setting("linkSongs") == "1" {
		read := s.tubeMusic
		if l.Service == "spotify" {
			read = s.spotifyList
		}
		f, err := read(ctx, l)
		if err == nil || l.Service != "youtube" || key == "" {
			return f, err
		}
	} else if l.Service != "youtube" || key == "" {
		return reached{}, bad(409, "“List the songs of links” is switched off, so the playlist cannot be read.")
	}
	songs, err := s.tubeList(ctx, l.ID, key)
	return reached{songs: songs}, err
}

// addedSince reads the playlist of a request that is not tracked, and gives the songs that came after it.
func (s *Server) addedSince(ctx context.Context, q store.Request) (all, fresh []store.Want, err error) {
	l, ok := followable(q.Source, q.Link)
	if !ok {
		return nil, nil, bad(409, cannotTrack)
	}
	s.looking.Lock()
	defer s.looking.Unlock()
	r, err := s.readList(ctx, l)
	if err != nil {
		log.Printf("playlist “%s”: %v", q.Name, err)
		said := store.Said{Code: 502, Text: "The playlist could not be read. It may be private now, or the service is not answering. Try again later."}
		errors.As(err, &said)
		return nil, nil, said
	}
	fresh, _, err = s.db.Added(q.ID, r.songs)
	return r.songs, fresh, err
}

const cannotTrack = "Grooly can only track a single playlist from Spotify or YouTube."

// lookAgain reads one playlist and adds what is new.
func (s *Server) lookAgain(ctx context.Context, f store.Following) (g store.Grown, err error) {
	s.looking.Lock()
	defer s.looking.Unlock()
	l, err := links.Read(f.Link)
	if err != nil {
		return g, s.db.Checked(f.ID, "The link of this request cannot be read.", false)
	}
	r, err := s.readList(ctx, l)
	if ctx.Err() != nil {
		return g, ctx.Err()
	}
	if err == nil {
		g, err = s.db.Grow(f.ID, r.songs, s.weekly())
	}
	if err != nil {
		log.Printf("playlist “%s”: %v", f.Name, err)
		said := store.Said{Code: 502, Text: "The playlist could not be read. It may be private now, or the service is not answering. Grooly tries again by itself."}
		errors.As(err, &said)
		if e := s.db.Checked(f.ID, said.Text, false); e != nil {
			return g, e
		}
		return g, said
	}
	if g.All() > 0 {
		log.Printf("playlist “%s”: %d new songs, %d of them here already, %d wait for the owner", f.Name, g.All(), g.Here, g.Asked)
		s.fetching.start()
	}
	return g, s.db.Checked(f.ID, "", l.Service == "spotify" && len(r.songs) >= spotifyMost)
}

// watch looks at the playlists that are due, one after another, and tidies up finished requests.
func (c *fetcher) watch() {
	t := time.NewTicker(time.Minute)
	defer t.Stop()
	for {
		if err := c.s.db.Tend(time.Now()); err != nil {
			log.Print("requests: ", err)
		}
		l, err := c.s.db.DueFollowings(time.Now().Add(-time.Duration(c.s.every()) * time.Hour))
		if err != nil {
			log.Print("requests: ", err)
		}
		for _, f := range l {
			c.s.lookAgain(c.ctx, f) // says itself what went wrong
			select {
			case <-time.After(3 * time.Second):
			case <-c.ctx.Done():
				return
			}
		}
		select {
		case <-t.C:
		case <-c.ctx.Done():
			return
		}
	}
}
