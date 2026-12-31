package api

import (
	"strconv"
	"time"
)

// The second step of setting up a new server: where the music is, and what Grooly may do with its names.
// It is asked once, and these routes answer only until then.

func (s *Server) firstRun() bool { return s.db.Setting("firstRun") == "1" }

// halt stops a scan and waits until it has, so what it reads by can be changed.
func (c *scanner) halt() {
	c.mu.Lock()
	if c.stop != nil {
		c.stop()
	}
	c.next = sweep{}
	c.mu.Unlock()
	c.wg.Wait()
}

// onlyFolder reads this folder in place of those there were. If it cannot be read, those stay.
func (s *Server) onlyFolder(path string) error {
	was, err := s.db.Folders()
	if err != nil {
		return err
	}
	s.scan.halt()
	defer s.scan.start()
	// The new one may lie inside an old one, so the old go first.
	for _, f := range was {
		if err := s.db.RemoveFolder(f.ID); err != nil {
			return err
		}
	}
	if err := s.db.AddFolder(path, ""); err != nil {
		for _, f := range was {
			if e := s.db.AddFolder(f.Path, f.Lang); e != nil {
				return e
			}
		}
		return err
	}
	return nil
}

func (s *Server) settingUp(owner route) {
	still := func() error {
		if !s.firstRun() {
			return bad(409, "This server is already set up. Change this on the server page.")
		}
		return nil
	}
	owner("POST /api/v1/firstrun/folder", func(a *ask) (any, error) {
		var b struct{ Path string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if err := still(); err != nil {
			return nil, err
		}
		return m{}, s.onlyFolder(b.Path)
	})
	owner("POST /api/v1/firstrun", func(a *ask) (any, error) {
		var b struct {
			Later, Tidy, Online, Fill bool
			Links, Download           *bool // as they are when nothing is said
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if err := still(); err != nil {
			return nil, err
		}
		yes := map[bool]string{true: "1", false: "0"}
		for k, v := range map[string]*bool{"linkSongs": b.Links, "download": b.Download} {
			if v != nil {
				if err := s.db.Set(k, yes[*v]); err != nil {
					return nil, err
				}
			}
		}
		if b.Later {
			return m{}, s.db.Set("firstRun", "")
		}
		if on := s.db.Tidying() == "on"; on != b.Tidy {
			// A scan reads the setting file by file, so it is stopped, and started again.
			running := s.scan.state().Running
			s.scan.halt()
			_, err := s.db.SetTidying(b.Tidy, nil)
			if running {
				s.scan.start()
			}
			if err != nil {
				return nil, err
			}
		}
		// Sure matches may fill in the songs found during setup too: the owner has just said so.
		since := "1"
		if !b.Fill {
			since = strconv.FormatInt(time.Now().UnixMilli(), 10)
		}
		for k, v := range map[string]string{"onlineDetails": yes[b.Online], "onlineCovers": yes[b.Online], "onlineLyrics": yes[b.Online],
			"fillSure": yes[b.Fill], "detailsSince": since, "firstRun": ""} {
			if err := s.db.Set(k, v); err != nil {
				return nil, err
			}
		}
		// While music is being read, these start when it has finished.
		if b.Online && !s.scan.state().Running {
			s.find.start(false)
			s.lookups.start(false)
		}
		return m{}, nil
	})
}
