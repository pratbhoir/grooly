package store

import (
	"database/sql"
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

// The states are waiting, getting, placed (the file is in the music folder), failed (a person should look)
// and skipped (the owner does not want it downloaded).

type Download struct {
	ID     int64  `json:"id,string"`
	UserID int64  `json:"-"`
	By     string `json:"by"`
	For    string `json:"for"` // name of the request
	Why    string `json:"why"`
	Tries  int    `json:"-"`
	Chosen bool   `json:"-"` // the owner picked this very recording
	Want
}

const downloading = ` from download d join request_song r on r.id=d.id join request q on q.id=r.request_id join user u on u.id=q.user_id
	where r.song_id is null and q.state='approved' and `

func (s *Store) downloads(where string, args ...any) ([]Download, error) {
	return list(s.r, func(r *sql.Rows, d *Download) error {
		return r.Scan(&d.ID, &d.UserID, &d.By, &d.For, &d.Why, &d.Tries, &d.Chosen, &d.Title, &d.Artist, &d.Ms, &d.Album, &d.Video)
	}, "select d.id,q.user_id,u.name,q.name,d.why,d.tries,d.chosen,r.title,r.artist,r.ms,d.album,d.video"+downloading+where, args...)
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
	l, err := s.downloads("d.state='waiting' and d.after<=? order by q.created,r.pos limit 1", now.UnixMilli())
	if err != nil {
		return
	}
	if len(l) == 1 {
		return l[0], true, 0, nil
	}
	err = s.r.QueryRow("select coalesce(min(d.after),0)" + downloading + "d.state='waiting'").Scan(&at)
	return
}

func (s *Store) DownloadState(id int64, state, why string) error {
	_, err := s.w.Exec("update download set state=?,why=?,at=? where id=?", state, why, time.Now().UnixMilli(), id)
	return err
}

// DownloadAgain puts a song back in the queue for later.
func (s *Store) DownloadAgain(id int64, tries int, after time.Time, why string) error {
	_, err := s.w.Exec("update download set state='waiting',tries=?,after=?,why=?,at=? where id=?", tries, after.UnixMilli(), why, time.Now().UnixMilli(), id)
	return err
}

// Downloaded remembers which file a song became. The next scan links it.
func (s *Store) Downloaded(id int64, video, path string) error {
	_, err := s.w.Exec("update download set state='placed',why='',video=?,path=?,at=? where id=?", video, path, time.Now().UnixMilli(), id)
	return err
}

// DownloadedAs gives the file made from a recording earlier, so that two requests share one file.
func (s *Store) DownloadedAs(video string) (path string) {
	s.r.QueryRow("select path from download where video=? and path<>'' order by at desc limit 1", video).Scan(&path)
	return
}

// OneDownload is a song that waits for the owner's decision or for its turn.
func (s *Store) OneDownload(id int64) (Download, error) {
	l, err := s.downloads("d.id=? and d.state in ('waiting','failed','skipped')", id)
	if err == nil && len(l) == 0 {
		err = say(404, "This song is not waiting any more.")
	}
	if err != nil {
		return Download{}, err
	}
	return l[0], nil
}

// RetryDownload tries a song again. With a video the owner has chosen the recording. id 0 means every failed song.
func (s *Store) RetryDownload(id int64, video string) error {
	if id == 0 {
		_, err := s.w.Exec("update download set state='waiting',tries=0,after=0,why='' where state='failed'")
		return err
	}
	r, err := s.w.Exec("update download set state='waiting',tries=0,after=0,why='',chosen=case when ?1='' then chosen else 1 end,video=case when ?1='' then video else ?1 end where id=?2 and state in ('waiting','failed','skipped')", video, id)
	if err != nil {
		return err
	}
	if n, _ := r.RowsAffected(); n == 0 {
		return say(404, "This song is not waiting any more.")
	}
	return nil
}

type DownloadCount struct{ Waiting, Placed, Failed int }

func (s *Store) CountDownloads() (c DownloadCount, err error) {
	err = s.r.QueryRow("select count(*) filter (where d.state in ('waiting','getting')),count(*) filter (where d.state='placed'),count(*) filter (where d.state='failed')"+downloading+"1").Scan(&c.Waiting, &c.Placed, &c.Failed)
	return
}

func (s *Store) FailedDownloads() ([]Download, error) {
	return s.downloads("d.state='failed' order by d.at desc limit 200")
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
	_, err = s.w.Exec("update playlist_item set song_id=(select r.song_id" + same + " limit 1) where song_id is null and exists(select 1" + same + ")")
	return err
}

// LostDownloads marks files that a finished scan did not find, so that they do not wait forever.
func (s *Store) LostDownloads(before time.Time) error {
	_, err := s.w.Exec(`update download set state='failed',why='The file was saved, but it is no longer in the music folder.'
		where state='placed' and at<? and exists(select 1 from request_song r where r.id=download.id and r.song_id is null)`, before.UnixMilli())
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
	return "opus"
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
