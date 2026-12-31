package store

import (
	"database/sql"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"
)

// Songs of approved requests that are not here yet, and how far getting each one is.
//
// This table is made when it is missing and is not one of the numbered steps, so a library that was used
// with downloads still opens in a Grooly without them.
const downloads = `create table if not exists download(id integer primary key references request_song(id) on delete cascade,
  state text not null default 'waiting', tries int not null default 0, after int not null default 0, why text not null default '',
  video text not null default '', chosen int not null default 0, album text not null default '', path text not null default '', at int not null default 0)`

// The states are waiting, getting, placed (the file is in the music folder), failed (a person should look),
// skipped (the owner does not want it) and asked (it was added to a playlist later, and is not approved yet).

type Download struct {
	ID      int64  `json:"id,string"`
	Request int64  `json:"request,string"`
	UserID  int64  `json:"-"`
	By      string `json:"by"`
	For     string `json:"for"` // name of the request
	Why     string `json:"why"`
	Tries   int    `json:"-"`
	Chosen  bool   `json:"-"` // the owner picked this very recording
	No      int    `json:"-"` // its place in the request
	Old     string `json:"-"` // the file of the wrong recording, which this one replaces
	Want
}

const everyDownload = ` from download d join request_song r on r.id=d.id join request q on q.id=r.request_id join user u on u.id=q.user_id
	left join request_more qm on qm.id=q.id left join request_song_more rm on rm.id=r.id where q.state='approved' and `

// downloading leaves out songs that are here, unless another recording is to take their place.
const downloading = everyDownload + `(r.song_id is null or rm.old_song<>0) and `

func (s *Store) downloads(where string, args ...any) ([]Download, error) {
	return list(s.r, func(r *sql.Rows, d *Download) error {
		return r.Scan(&d.ID, &d.Request, &d.UserID, &d.By, &d.For, &d.Why, &d.Tries, &d.Chosen, &d.Title, &d.Artist, &d.Ms, &d.Album, &d.Video, &d.No, &d.Old)
	}, "select d.id,q.id,q.user_id,u.name,q.name,d.why,d.tries,d.chosen,r.title,r.artist,r.ms,d.album,d.video,r.pos,case when rm.old_song<>0 then d.path else '' end"+where, args...)
}

// QueueDownloads lines up approved songs that are not in the queue, such as those asked for before downloading
// was switched on. Songs that were in the making when the server stopped start again.
func (s *Store) QueueDownloads(fresh bool) error {
	if fresh {
		if _, err := s.w.Exec("update download set state='waiting' where state='getting'"); err != nil {
			return err
		}
	}
	_, err := s.w.Exec("insert or ignore into download(id) select r.id from request_song r join request q on q.id=r.request_id where r.song_id is null and q.state='approved'")
	return err
}

// NextDownload gives the song to get now. Without one, at says when the next may be tried again, or 0 for never.
func (s *Store) NextDownload(now time.Time) (d Download, ok bool, at int64, err error) {
	l, err := s.downloads(downloading+"d.state='waiting' and coalesce(qm.held,0)=0 and d.after<=? order by q.created,r.pos limit 1", now.UnixMilli())
	if err != nil {
		return
	}
	if len(l) == 1 {
		return l[0], true, 0, nil
	}
	err = s.r.QueryRow("select coalesce(min(d.after),0)" + downloading + "d.state='waiting' and coalesce(qm.held,0)=0").Scan(&at)
	return
}

// Getting says that a song is being fetched now. ok is false when it was left out, or its request deleted, a moment ago.
func (s *Store) Getting(id int64) (ok bool, err error) {
	n, err := affected(s.w.Exec("update download set state='getting',why='',at=? where id=? and state='waiting' and exists(select 1 from request_song r join request q on q.id=r.request_id where r.id=download.id and q.state='approved')", time.Now().UnixMilli(), id))
	return n > 0, err
}

// DownloadFailed leaves the song for a person to look at. Songs left out in the meantime stay so.
func (s *Store) DownloadFailed(id int64, why string) error {
	_, err := s.w.Exec("update download set state='failed',why=?,at=? where id=? and state='getting'", why, time.Now().UnixMilli(), id)
	return err
}

// DownloadAgain puts a song back in the queue for later.
func (s *Store) DownloadAgain(id int64, tries int, after time.Time) error {
	_, err := s.w.Exec("update download set state='waiting',tries=?,after=?,why='',at=? where id=? and state='getting'", tries, after.UnixMilli(), time.Now().UnixMilli(), id)
	return err
}

// Downloaded remembers which file a song became. The next scan links it.
func (s *Store) Downloaded(id int64, video, path string) error {
	_, err := s.w.Exec("update download set state='placed',why='',video=?,path=?,at=? where id=?", video, path, time.Now().UnixMilli(), id)
	return err
}

// DownloadedAs gives the file made from a recording earlier, so that two requests share one file.
func (s *Store) DownloadedAs(video string) (path string) {
	s.r.QueryRow("select path from download where video=? and path<>'' and state='placed' order by at desc limit 1", video).Scan(&path)
	return
}

// SharedDownload says if another request uses the same file.
func (s *Store) SharedDownload(id int64, path string) (shared bool) {
	s.r.QueryRow("select exists(select 1 from download where path=? and id<>?)", path, id).Scan(&shared)
	return
}

// DownloadedPath is the file a song became, if it was downloaded.
func (s *Store) DownloadedPath(id int64) (path string) {
	s.r.QueryRow("select path from download where id=?", id).Scan(&path)
	return
}

// FileGone is for a file that was just deleted or replaced: until the next scan it counts as missing.
func (s *Store) FileGone(path string) error {
	_, err := s.w.Exec("update file set missing=1 where path=?", path)
	return err
}

// OneDownload is a song that the owner may decide about: one that is not here yet, or one that was downloaded.
func (s *Store) OneDownload(id int64) (Download, error) {
	if _, err := s.w.Exec("insert or ignore into download(id) select id from request_song where id=? and song_id is null", id); err != nil { // asked for before there were downloads
		return Download{}, err
	}
	l, err := s.downloads(everyDownload+"d.id=? and (r.song_id is null and d.state in ('waiting','failed','skipped') or d.path<>'')", id)
	if err == nil && len(l) == 0 {
		err = say(404, "This song is not waiting any more.")
	}
	if err != nil {
		return Download{}, err
	}
	return l[0], nil
}

// RetryDownload tries a song again. With a video the owner has chosen the recording, which also replaces one that
// was downloaded before. id 0 means every failed song.
func (s *Store) RetryDownload(id int64, video string) error {
	if id == 0 {
		_, err := s.w.Exec("update download set state='waiting',tries=0,after=0,why='' where state='failed'")
		return err
	}
	return s.tx(func(tx *sql.Tx) error {
		if err := swap(tx, id, video != ""); err != nil {
			return err
		}
		n, err := affected(tx.Exec(`update download set state='waiting',tries=0,after=0,why='',chosen=case when ?1='' then chosen else 1 end,video=case when ?1='' then video else ?1 end
			where id=?2 and (state in ('waiting','failed','skipped') or state='placed' and ?1<>'')
			and exists(select 1 from request_song r join request q on q.id=r.request_id left join request_song_more m on m.id=r.id where r.id=?2 and q.state='approved' and (r.song_id is null or m.old_song<>0))`, video, id))
		if err == nil && n == 0 {
			err = say(404, "This song is not waiting any more.")
		}
		if err != nil {
			return err
		}
		_, err = tx.Exec("update request_more set archived=0 where id=(select request_id from request_song where id=?)", id)
		return err
	})
}

// swap prepares a downloaded song for another file. The one it has can be played until then.
func swap(tx *sql.Tx, id int64, really bool) error {
	if !really {
		return nil
	}
	if _, err := tx.Exec(`insert into request_song_more(id,old_song) select r.id,r.song_id from request_song r join download d on d.id=r.id where r.id=? and r.song_id is not null and d.path<>''
		on conflict(id) do update set old_song=excluded.old_song`, id); err != nil {
		return err
	}
	_, err := tx.Exec("update request_song_more set reported=0 where id=?", id)
	return err
}

// OwnFile completes a song with a file from the owner.
func (s *Store) OwnFile(id int64, path string) error {
	return s.tx(func(tx *sql.Tx) error {
		if err := swap(tx, id, true); err != nil {
			return err
		}
		_, err := tx.Exec("update download set state='placed',why='',video='',chosen=1,path=?,at=? where id=?", path, time.Now().UnixMilli(), id)
		return err
	})
}

// Placed is a file that a download became, with what its name is made of.
type Placed struct {
	Path, By, For string
	No            int
}

func (s *Store) PlacedFiles() ([]Placed, error) {
	return list(s.r, func(r *sql.Rows, p *Placed) error {
		var first int64 // two requests can share a file, which is named after the older one
		return r.Scan(&p.Path, &p.By, &p.For, &p.No, &first)
	},
		"select d.path,u.name,q.name,r.pos,min(q.created) from download d join request_song r on r.id=d.id join request q on q.id=r.request_id join user u on u.id=q.user_id where d.path<>'' and d.state='placed' group by d.path order by d.path")
}

// MoveFile follows a file that Grooly moved itself, so that its song keeps plays, favourites and playlists.
func (s *Store) MoveFile(from, to string, folder, size, mtime int64) error {
	defer s.auto.clear()
	return s.tx(func(tx *sql.Tx) error {
		var known bool
		if err := tx.QueryRow("select exists(select 1 from file where path=?)", from).Scan(&known); err != nil {
			return err
		}
		if known {
			if _, err := tx.Exec("delete from file where path=?", to); err != nil {
				return err
			}
			if _, err := tx.Exec("update file set path=?,dir=?,folder_id=?,size=?,mtime=?,missing=0 where path=?", to, filepath.Dir(to), folder, size, mtime, from); err != nil {
				return err
			}
		}
		_, err := tx.Exec("update download set path=? where path=?", to, from)
		return err
	})
}

type DownloadCount struct{ Waiting, Placed, Failed int }

func (s *Store) CountDownloads() (c DownloadCount, err error) {
	err = s.r.QueryRow("select count(*) filter (where d.state in ('waiting','getting') and coalesce(qm.held,0)=0),count(*) filter (where d.state='placed'),count(*) filter (where d.state='failed')"+downloading+"1").Scan(&c.Waiting, &c.Placed, &c.Failed)
	return
}

func (s *Store) FailedDownloads() ([]Download, error) {
	return s.downloads(downloading + "d.state='failed' order by d.at desc limit 200")
}

// linkDownloads gives downloaded files to the requests they were made for. The file is known by its path,
// so this works even when its names were tidied or differ from what was asked.
func (s *Store) linkDownloads() error {
	_, err := s.w.Exec(`update request_song set song_id=(select f.song_id from download d join file f on f.path=d.path and f.missing=0 where d.id=request_song.id)
		where song_id is null and exists(select 1 from download d join file f on f.path=d.path and f.missing=0 where d.id=request_song.id)`)
	if err != nil {
		return err
	}
	// The playlist made with the request has a place for the same song.
	const same = ` from request_song r join request q on q.id=r.request_id join download d on d.id=r.id and d.path<>''
		where q.playlist_id=playlist_item.playlist_id and r.title=playlist_item.title and r.artist=playlist_item.artist and r.song_id is not null`
	if _, err = s.w.Exec("update playlist_item set song_id=(select r.song_id" + same + " limit 1) where song_id is null and exists(select 1" + same + ")"); err != nil {
		return err
	}
	return s.linkSwaps()
}

// linkSwaps puts a newly chosen recording where the wrong one was.
func (s *Store) linkSwaps() error {
	type change struct{ id, playlist, old, new int64 }
	l, err := list(s.r, func(r *sql.Rows, x *change) error { return r.Scan(&x.id, &x.playlist, &x.old, &x.new) }, `select r.id,coalesce(q.playlist_id,0),m.old_song,f.song_id
		from request_song_more m join request_song r on r.id=m.id join request q on q.id=r.request_id join download d on d.id=r.id join file f on f.path=d.path and f.missing=0 where m.old_song<>0 and d.state='placed' group by r.id`)
	if err != nil {
		return err
	}
	for _, x := range l {
		if err := s.tx(func(tx *sql.Tx) error {
			for _, q := range []string{
				"update request_song set song_id=?1 where id=?2",
				// When the wrong file is gone altogether, the right one takes its place for everyone.
				"update playlist_item set song_id=?1 where song_id=?3 and (playlist_id=?4 or not exists(select 1 from file where song_id=?3 and missing=0))",
				"update request_song_more set old_song=0,reported=0 where id=?2",
			} {
				if _, err := tx.Exec(q, x.new, x.id, x.old, x.playlist); err != nil {
					return err
				}
			}
			return nil
		}); err != nil {
			return err
		}
	}
	return nil
}

// LostDownloads marks files that a finished scan did not find, so that they do not wait forever.
func (s *Store) LostDownloads(before time.Time) error {
	_, err := s.w.Exec(`update download set state='failed',why='The file was saved, but it is no longer in the music folder.'
		where state='placed' and at<? and exists(select 1 from request_song r left join request_song_more m on m.id=r.id where r.id=download.id and (r.song_id is null or m.old_song<>0))`, before.UnixMilli())
	return err
}

// LinkRequest completes one song of a request with a song that is here already.
func (s *Store) LinkRequest(id, song int64) error {
	_, err := s.w.Exec("update request_song set song_id=? where id=? and song_id is null", song, id)
	return err
}

// Closeness says how well something on offer fits what was asked: 0 when it is not surely the same recording.
func Closeness(w, x Want) int {
	title := plain(w.Title)
	if title == "" || plain(x.Title) != title || version(x.Title) != version(w.Title) {
		return 0
	}
	same := false
	for _, a := range split(w.Artist) {
		for _, b := range split(x.Artist) {
			same = same || norm(a) != "" && norm(a) == norm(b)
		}
	}
	if !same {
		return 0
	}
	n := 100
	if w.Ms > 0 && x.Ms > 0 {
		off := max(w.Ms-x.Ms, x.Ms-w.Ms) / 1000
		if off > 12 {
			return 0
		}
		n -= int(off) * 3
	}
	if a := plain(w.Album); a != "" && a == plain(x.Album) { // the same recording is often on several albums
		n += 50
	}
	// A live album may hold a song whose title does not say so.
	if v := version(x.Album); v != "" && v != version(w.Title) && v != version(w.Album) {
		n -= 40
	}
	return max(n, 1)
}

// addDownload keeps what the link said about songs that are not here, for when they are approved.
func addDownload(tx *sql.Tx, id int64, w Want) error {
	_, err := tx.Exec("insert into download(id,video,album) values(?,?,?)", id, w.Video, w.Album)
	return err
}

// DownloadFormat is the kind of file downloads are kept as.
func DownloadFormat(f string) string {
	if slices.Contains([]string{"opus", "m4a", "mp3"}, strings.ToLower(f)) {
		return strings.ToLower(f)
	}
	return "mp3"
}

var videoID = regexp.MustCompile(`^[A-Za-z0-9_-]{11}$`)

// IsVideo says if this is a YouTube video's ID and nothing else.
func IsVideo(id string) bool { return videoID.MatchString(id) }

func cut(t string, n int) string {
	if r := []rune(t); len(r) > n {
		return string(r[:n])
	}
	return t
}
