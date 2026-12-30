package api

// Song details: what a song is called, correcting it, tidying names and undoing.
func (s *Server) details(user, owner route) {
	user("GET /api/v1/songs/{id}/details", func(a *ask) (any, error) {
		d, err := s.db.Details(a.user.ID, a.id("id"))
		if a.user.Role != "owner" {
			d.Path = ""
		}
		return d, err
	})

	// For a player that holds songs whose names have just changed.
	user("POST /api/v1/songs/these", func(a *ask) (any, error) {
		var b struct{ IDs []string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if len(b.IDs) > 2000 {
			return nil, bad(400, "These are too many songs at once.")
		}
		return s.db.These(a.user.ID, ids(b.IDs))
	})

	type chosen struct {
		IDs []string
		Set map[string]string
	}
	// songs reads which songs are meant. Every one must be a song the person can see.
	songs := func(a *ask) ([]int64, map[string]string, error) {
		var b chosen
		if err := a.body(&b); err != nil {
			return nil, nil, err
		}
		l := ids(b.IDs)
		if len(l) == 0 || len(l) != len(b.IDs) || len(l) > 2000 {
			return nil, nil, bad(400, "Choose the songs to change.")
		}
		for _, id := range l {
			if _, err := s.db.Song(a.user.ID, id); err != nil {
				return nil, nil, err
			}
		}
		return l, b.Set, nil
	}
	owner("POST /api/v1/details", func(a *ask) (any, error) {
		l, set, err := songs(a)
		if err != nil {
			return nil, err
		}
		c, err := s.db.Edit(l, set)
		if err == nil {
			s.renamedAlbums()
		}
		return c, err
	})
	owner("POST /api/v1/details/reset", func(a *ask) (any, error) {
		l, _, err := songs(a)
		if err != nil {
			return nil, err
		}
		return s.db.UseFile(l)
	})

	owner("GET /api/v1/names", func(a *ask) (any, error) {
		changes, err := s.db.Preview()
		if err != nil {
			return nil, err
		}
		history, err := s.db.Changes(30)
		return m{"state": s.db.Tidying(), "changes": changes, "history": history, "scanning": s.scan.state().Running}, err
	})
	owner("POST /api/v1/names", func(a *ask) (any, error) {
		var b struct {
			On   bool
			Skip []string
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		// A scan reads the setting file by file, so it must not change halfway through one.
		if s.scan.state().Running {
			return nil, bad(409, "Grooly is reading your music. Try again when it has finished.")
		}
		c, err := s.db.SetTidying(b.On, ids(b.Skip))
		if err != nil {
			return nil, err
		}
		return m{"change": c, "state": s.db.Tidying()}, nil
	})
	owner("POST /api/v1/changes/{id}/undo", func(a *ask) (any, error) {
		if s.scan.state().Running {
			return nil, bad(409, "Grooly is reading your music. Try again when it has finished.")
		}
		n, err := s.db.Undo(a.id("id"))
		return m{"songs": n}, err
	})
}
