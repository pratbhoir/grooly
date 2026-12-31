package store

import (
	"database/sql"
	"time"
)

// Deleting a request takes it out of every list, and ends its downloads and its tracking. Songs, files and the
// playlist stay. At first it is only hidden, so that Undo brings all of it back. A week later it is removed for
// good, unless a file was downloaded for it: Grooly has to go on knowing those files, to move and share them.
const requestGone = `
create table if not exists request_gone(id integer primary key references request(id) on delete cascade, state text not null, at int not null, who int not null);`

// DeleteRequests deletes all of these or none. uid 0 is the owner, who may delete everyone's. Others may delete
// their own, but not while its songs are on their way. Those that are gone already do not matter.
func (s *Store) DeleteRequests(uid, who int64, ids []int64) error {
	n, now := 0, time.Now().UnixMilli()
	return s.tx(func(tx *sql.Tx) error {
		for _, id := range ids {
			var state string
			var over bool
			err := tx.QueryRow("select q.state,"+complete+" from request q where q.id=?1 and (?2=0 or q.user_id=?2) and q.state<>'cancelled'", id, uid).Scan(&state, &over)
			if err == sql.ErrNoRows {
				continue
			}
			if err != nil {
				return err
			}
			if uid != 0 && state == "approved" && !over {
				return say(409, "This request was approved, and its songs are on their way. Ask the owner to stop it.")
			}
			if _, err := tx.Exec("insert or replace into request_gone(id,state,at,who) values(?,?,?,?)", id, state, now, who); err != nil {
				return err
			}
			for _, q := range []string{
				"update request set state='cancelled' where id=?",
				"update request_more set tell='' where id=?",
				"update download set state='waiting' where state='getting' and id in (select id from request_song where request_id=?)",
			} {
				if _, err := tx.Exec(q, id); err != nil {
					return err
				}
			}
			n++
		}
		if n == 0 {
			return say(404, "This request is not here any more.")
		}
		return nil
	})
}

// UndoDelete brings deleted requests back as they were. Others than the owner can do that with what they deleted
// themselves.
func (s *Store) UndoDelete(uid int64, ids []int64) error {
	n := 0
	err := s.tx(func(tx *sql.Tx) error {
		for _, id := range ids {
			k, err := affected(tx.Exec(`update request set state=(select state from request_gone g where g.id=request.id) where id=?1 and state='cancelled'
				and exists(select 1 from request_gone g where g.id=request.id and (?2=0 or g.who=?2 and request.user_id=?2))`, id, uid))
			if err != nil {
				return err
			}
			if k == 0 {
				continue
			}
			if _, err := tx.Exec("delete from request_gone where id=?", id); err != nil {
				return err
			}
			n++
		}
		if n == 0 {
			return say(404, "This request cannot be brought back any more.")
		}
		return nil
	})
	if err != nil {
		return err
	}
	return s.FillGaps() // songs may have arrived in the meantime
}

// forget removes requests that were deleted a while ago. It waits as long as the weekly count of songs that need
// no approval, so that deleting a request does not start that count again.
func (s *Store) forget(now time.Time) error {
	_, err := s.w.Exec(`delete from request where state='cancelled' and id in (select id from request_gone where at<?)
		and not exists(select 1 from request_song r join download d on d.id=r.id where r.request_id=request.id and d.path<>'')`, now.UnixMilli()-7*dayMs)
	return err
}
