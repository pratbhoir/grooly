package store

import (
	"database/sql"
	"regexp"
	"slices"
	"strings"
	"time"
)

var (
	extra    = regexp.MustCompile(`(?i)\s*[\(\[][^\)\]]*\b(official|video|audio|lyrics?|lyrical|visuali[sz]er|hd|4k|full song|remaster(ed)?|explicit|from)\b[^\)\]]*[\)\]]|\s+-\s+(\d{4}\s+)?remaster(ed)?(\s+\d{4})?$|\s+-\s+from\s+["“].*$`)
	guest    = regexp.MustCompile(`(?i)\s*[\(\[]?\b(feat|ft|featuring)\b\.?.*$`)
	versions = []string{"live", "remix", "demo", "acoustic", "instrumental", "karaoke", "cover", "8bit", "slowed", "reverb", "lofi", "unplugged", "reprise", "mashup", "sped", "edit", "mix"}
)

func plain(title string) string {
	return norm(guest.ReplaceAllString(extra.ReplaceAllString(title, ""), ""))
}

// version lists the words that make it another recording, so a remix never stands in for the original.
func version(title string) string {
	var l []string
	ws := words(strings.ReplaceAll(strings.ToLower(title), "8-bit", "8bit"))
	for _, v := range versions {
		if slices.Contains(ws, v) {
			l = append(l, v)
		}
	}
	return strings.Join(l, " ")
}

// Match finds a wanted song in the library. sure is false when a person should choose.
func (s *Store) Match(uid int64, w Want) (sure bool, l []Song, err error) {
	title := plain(w.Title)
	ws := words(guest.ReplaceAllString(extra.ReplaceAllString(w.Title, ""), ""))
	if title == "" || len(ws) == 0 {
		return
	}
	ws = ws[:min(len(ws), 10)]
	found, err := s.pick(uid, `title:("`+strings.Join(ws, `" "`)+`")`, 200)
	if err != nil {
		return
	}
	var want []string
	for _, a := range split(w.Artist) {
		if k := norm(a); k != "" {
			want = append(want, k)
		}
	}
	var right, maybe []Song
	for _, x := range found {
		if plain(x.Title) != title || version(x.Title) != version(w.Title) {
			continue
		}
		same := false
		for _, a := range split(x.Artist) {
			same = same || slices.Contains(want, norm(a))
		}
		near := w.Ms == 0 || x.Ms == 0 || max(w.Ms-x.Ms, x.Ms-w.Ms) <= 12_000
		switch {
		case same && near:
			right = append(right, x)
		case same || len(want) == 0:
			maybe = append(maybe, x)
		}
	}
	if len(right) > 0 { // the same recording on several albums: any of them is right
		return true, right, nil
	}
	return false, maybe[:min(len(maybe), 5)], nil
}

type Request struct {
	ID       int64  `json:"id,string"`
	UserID   int64  `json:"-"`
	By       string `json:"by"`
	Name     string `json:"name"`
	Source   string `json:"source"`
	State    string `json:"state"` // asked, approved, declined, cancelled; ready is worked out
	Reason   string `json:"reason"`
	Playlist int64  `json:"playlist,string"`
	Auto     bool   `json:"auto"`
	Created  int64  `json:"created"`
	Total    int    `json:"total"`
	Here     int    `json:"here"`
	Covers   IDs    `json:"covers"`
	Missing  []Want `json:"missing"`
	Coming   int    `json:"coming"` // missing songs that are being downloaded

	Note     string `json:"note"`     // from the person who asked
	Picture  string `json:"picture"`  // of the link
	Link     string `json:"link"`     // where it came from
	Held     bool   `json:"held"`     // the owner paused it
	Archived int64  `json:"archived"` // when it was put away
	Done     int64  `json:"done"`     // when everything was ready
	Follow   string `json:"follow"`   // auto, ask, or empty when the playlist is not tracked
	Wanted   bool   `json:"wanted"`   // the person asks for tracking, and the owner has not answered
	Stopped  bool   `json:"stopped"`  // the owner switched tracking off
	Checked  int64  `json:"checked"`  // when the playlist was last looked at
	Trouble  string `json:"trouble"`  // why that did not work
	Long     bool   `json:"long"`     // the playlist may be longer than what can be read

	// Songs by how far they are. The rest is here.
	Waiting  int `json:"waiting"` // in the queue
	Files    int `json:"files"`   // wait for a file from the owner
	Look     int `json:"look"`    // a person should decide
	Left     int `json:"left"`    // left out
	New      int `json:"new"`     // added to the playlist later, not approved yet
	Reported int `json:"reported"`
}

func (s *Store) Requests(where string, args ...any) ([]Request, error) {
	l, err := list(s.r, func(r *sql.Rows, q *Request) error {
		return r.Scan(&q.ID, &q.UserID, &q.By, &q.Name, &q.Source, &q.State, &q.Reason, &q.Playlist, &q.Auto, &q.Created, &q.Link,
			&q.Note, &q.Picture, &q.Held, &q.Archived, &q.Done, &q.Follow, &q.Checked, &q.Trouble, &q.Long, &q.Wanted, &q.Stopped)
	}, `select q.id,q.user_id,u.name,q.name,q.source,q.state,q.reason,coalesce(q.playlist_id,0),q.auto,q.created,q.link,
		coalesce(m.note,''),coalesce(m.picture,''),coalesce(m.held,0),coalesce(m.archived,0),coalesce(m.ready,0),coalesce(m.follow,''),coalesce(m.checked,0),coalesce(m.trouble,''),coalesce(m.long,0),
		coalesce(t.wanted,0) or q.state='asked' and coalesce(m.follow,'')<>'',coalesce(t.stopped,0)
		from request q join user u on u.id=q.user_id left join request_more m on m.id=q.id left join request_track t on t.id=q.id where `+where+` order by q.created desc limit 500`, args...)
	on, paused := s.Setting("download") == "1", s.Setting("downloadPaused") == "1"
	for i := range l {
		if err != nil {
			break
		}
		q := &l[i]
		if err = s.r.QueryRow(`select count(*),count(r.song_id),count(*) filter (where r.song_id is null and d.state='skipped'),count(*) filter (where r.song_id is null and d.state='asked'),
			count(*) filter (where (r.song_id is null or m.old_song<>0) and d.state='failed'),
			count(*) filter (where (r.song_id is null or m.old_song<>0) and coalesce(d.state,'waiting') in ('waiting','getting','placed')),count(*) filter (where m.reported<>0)
			from request_song r left join download d on d.id=r.id left join request_song_more m on m.id=r.id where r.request_id=?`, q.ID).Scan(&q.Total, &q.Here, &q.Left, &q.New, &q.Look, &q.Waiting, &q.Reported); err != nil {
			break
		}
		if q.Covers, err = list(s.r, one[int64], "select s.album_id from request_song r join song s on s.id=r.song_id where r.request_id=? and "+can(q.UserID)+" group by 1 order by min(r.pos) limit 4", q.ID); err != nil {
			break
		}
		if q.Missing, err = list(s.r, func(r *sql.Rows, w *Want) error { return r.Scan(&w.Title, &w.Artist, &w.Ms) },
			"select title,artist,ms from request_song where request_id=? and song_id is null order by pos", q.ID); err != nil {
			break
		}
		if !on {
			q.Files, q.Look, q.Waiting = q.Look+q.Waiting, 0, 0
		}
		if q.State == "approved" && on && !paused && !q.Held {
			q.Coming = q.Waiting
		}
		if q.State == "approved" && q.Here+q.Left == q.Total {
			q.State = "ready"
		}
	}
	return l, err
}

// WaitingRequests counts those that the owner should look at.
func (s *Store) WaitingRequests() (n int, err error) {
	err = s.r.QueryRow(`select count(*) from request q left join request_more m on m.id=q.id left join request_track t on t.id=q.id
		where coalesce(m.archived,0)=0 and (q.state='asked' or q.state<>'cancelled' and coalesce(t.wanted,0)<>0
		or q.state='approved' and exists(select 1 from request_song r join download d on d.id=r.id where r.request_id=q.id and r.song_id is null and d.state='asked')
		or q.state<>'cancelled' and exists(select 1 from request_song r join request_song_more x on x.id=r.id where r.request_id=q.id and x.reported<>0))`).Scan(&n)
	return
}

// OneRequest is a request as its own person or the owner may see it. uid 0 is the owner.
func (s *Store) OneRequest(uid, id int64) (Request, error) {
	l, err := s.Requests("q.id=? and (?2=0 or q.user_id=?2) and q.state<>'cancelled'", id, uid)
	if err == nil && len(l) == 0 {
		err = say(404, "This request is not here any more.")
	}
	if err != nil {
		return Request{}, err
	}
	return l[0], nil
}

const weekly = 50 // songs a person may add without the owner looking

// Asking is what a person may say with a request besides the songs.
type Asking struct {
	Note, Picture string
	Left          []Want // songs of the link that are not wanted
	Follow        bool   // track the playlist
}

func (s *Store) Ask(u User, name, source, link string, want []Want, playlist bool) (Request, error) {
	return s.AskFor(u, name, source, link, want, playlist, Asking{})
}

// AskFor records a request. Songs already here are linked at once; asking for nothing new only makes the playlist.
func (s *Store) AskFor(u User, name, source, link string, want []Want, playlist bool, more Asking) (q Request, err error) {
	if name, err = plName(name); err != nil {
		return
	}
	if u.Role == "guest" {
		return q, say(403, "Guests cannot ask for music.")
	}
	if len(want) == 0 || len(want) > 1000 {
		return q, say(400, "Ask for between 1 and 1,000 songs at a time.")
	}
	missing := 0
	seen := map[string]bool{}
	for _, w := range more.Left {
		seen[seenKey(w)] = true
	}
	for i := range want {
		want[i].Title, want[i].Artist = strings.TrimSpace(want[i].Title), strings.TrimSpace(want[i].Artist)
		if want[i].Title == "" && want[i].Song == 0 {
			return q, say(400, "Each song needs a title.")
		}
		seen[seenKey(want[i])] = true
		if want[i].Song == 0 {
			missing++
			want[i].Album = cut(strings.TrimSpace(want[i].Album), 200)
			if !IsVideo(want[i].Video) {
				want[i].Video = ""
			}
		} else if x, err := s.Song(u.ID, want[i].Song); err != nil {
			return q, err
		} else {
			want[i].Title, want[i].Artist, want[i].Ms = x.Title, x.Artist, x.Ms
		}
	}
	id, now := newID(), time.Now().UnixMilli()
	err = s.tx(func(tx *sql.Tx) error {
		var pid any
		if playlist {
			p := newID()
			if err := s.newPlaylist(tx, u.ID, p, name, want); err != nil {
				return err
			}
			pid = p
		}
		state, auto := "asked", false
		if missing == 0 || u.Role == "owner" {
			state = "approved"
		} else if u.Role == "member" {
			var on bool
			var week int
			if err := tx.QueryRow(`select exists(select 1 from setting where key='autoApprove' and value='1'),
				(select count(*) from request_song r join request q on q.id=r.request_id where q.user_id=? and q.auto=1 and q.created>? and r.song_id is null)`, u.ID, now-7*dayMs).Scan(&on, &week); err != nil {
				return err
			}
			if on && week+missing <= weekly {
				state, auto = "approved", true
			}
		}
		if _, err := tx.Exec("insert into request(id,user_id,name,source,link,state,playlist_id,auto,created,updated) values(?,?,?,?,?,?,?,?,?,?)", id, u.ID, name, source, link, state, pid, auto, now, now); err != nil {
			return err
		}
		ready, follow := int64(0), ""
		if missing == 0 {
			ready = now
		}
		if more.Follow {
			follow = map[bool]string{true: "auto", false: "ask"}[u.Role == "owner"]
		}
		if _, err := tx.Exec("insert into request_more(id,note,picture,ready,follow,checked) values(?,?,?,?,?,?)", id, cut(strings.TrimSpace(more.Note), 300), cut(more.Picture, 1000), ready, follow, now); err != nil {
			return err
		}
		if err := event(tx, id, "asked", u.ID, len(want), 0, ""); err != nil {
			return err
		}
		if auto {
			if err := event(tx, id, "auto", 0, 0, 0, ""); err != nil {
				return err
			}
		}
		for k := range seen {
			if _, err := tx.Exec("insert or ignore into request_seen values(?,?)", id, k); err != nil {
				return err
			}
		}
		for i, w := range want {
			var song any
			if w.Song != 0 {
				song = w.Song
			}
			row := newID()
			if _, err := tx.Exec("insert into request_song(id,request_id,pos,title,artist,ms,song_id) values(?,?,?,?,?,?,?)", row, id, i+1, w.Title, w.Artist, w.Ms, song); err != nil {
				return err
			}
			if song == nil {
				if err := addDownload(tx, row, w); err != nil {
					return err
				}
			}
		}
		return nil
	})
	if err != nil {
		return
	}
	l, err := s.Requests("q.id=?", id)
	if err == nil && len(l) == 1 {
		q = l[0]
	}
	return
}

const answered = "This request was already answered or cancelled."

// Approve lets a waiting request go ahead, without the songs to leave out. For a request that was approved before
// it does the same with songs that were added to its playlist since.
// track is the owner's answer to a person who wants the playlist tracked: auto, ask, or empty for no.
func (s *Store) Approve(id, who int64, leaveOut []int64, track ...string) error {
	err := s.amend(0, id, func(tx *sql.Tx, q Request) error {
		var fresh []Want
		if q.State == "approved" {
			l, err := newSongs(tx, id)
			if err != nil {
				return err
			}
			fresh = l
		}
		if q.State != "asked" && len(fresh) == 0 {
			return say(409, answered)
		}
		out := 0
		for _, x := range leaveOut {
			if _, err := tx.Exec("insert or ignore into download(id) select id from request_song where id=? and request_id=? and song_id is null", x, id); err != nil {
				return err
			}
			n, err := affected(tx.Exec(`update download set state='skipped' where id=(select id from request_song where id=? and request_id=? and song_id is null) and (?3 or state='asked')`, x, id, q.State == "asked"))
			if err != nil {
				return err
			}
			out += n
		}
		if q.State == "approved" {
			l, err := newSongs(tx, id) // without those that were just left out
			if err != nil {
				return err
			}
			if err := joinPlaylist(tx, q, l); err != nil {
				return err
			}
			if _, err := tx.Exec("update download set state='waiting' where state='asked' and id in (select id from request_song where request_id=?)", id); err != nil {
				return err
			}
			return event(tx, id, "added", who, len(l), out, "")
		}
		if _, err := tx.Exec("update request set state='approved',reason='',updated=? where id=?", time.Now().UnixMilli(), id); err != nil {
			return err
		}
		var n int
		if err := tx.QueryRow("select count(*) from request_song where request_id=? and song_id is null", id).Scan(&n); err != nil {
			return err
		}
		if err := event(tx, id, "approved", who, n-out, out, ""); err != nil {
			return err
		}
		if len(track) > 0 {
			n, err := affected(tx.Exec("update request_more set follow=? where id=? and follow<>''", track[0], id))
			if err != nil {
				return err
			}
			if n > 0 && track[0] == "" {
				if _, err := tx.Exec("insert into request_track(id,stopped) values(?1,?2) on conflict(id) do update set stopped=?2,wanted=0", id, who != q.UserID); err != nil {
					return err
				}
			}
			if n > 0 {
				if err := event(tx, id, map[bool]string{true: "unwanted", false: "follow"}[track[0] == ""], who, 0, 0, track[0]); err != nil {
					return err
				}
			}
		}
		if who == q.UserID {
			return nil
		}
		return s.tell(tx, id, "approved")
	})
	if err != nil {
		return err
	}
	return s.FillGaps()
}

func newSongs(tx *sql.Tx, id int64) ([]Want, error) {
	return list(tx, func(r *sql.Rows, w *Want) error { return r.Scan(&w.Title, &w.Artist, &w.Ms) },
		"select r.title,r.artist,r.ms from request_song r join download d on d.id=r.id where r.request_id=? and r.song_id is null and d.state='asked' order by r.pos", id)
}

// Decline turns down a waiting request, or only the songs that were added to its playlist since.
func (s *Store) Decline(id, who int64, reason string) error {
	reason = cut(strings.TrimSpace(reason), 300)
	return s.amend(0, id, func(tx *sql.Tx, q Request) error {
		now := time.Now().UnixMilli()
		if q.State == "approved" {
			n, err := affected(tx.Exec("update download set state='skipped',at=? where state='asked' and id in (select id from request_song where request_id=? and song_id is null)", now, id))
			if err != nil {
				return err
			}
			if n > 0 { // nothing new came, so nobody is told that it is ready
				if _, err := tx.Exec("update request_more set ready=? where id=? and exists(select 1 from request q where q.id=request_more.id and "+complete+")", now, id); err != nil {
					return err
				}
				return event(tx, id, "refused", who, n, 0, reason)
			}
		}
		if q.State != "asked" {
			return say(409, answered)
		}
		if _, err := tx.Exec("update request set state='declined',reason=?,updated=? where id=?", reason, now, id); err != nil {
			return err
		}
		if err := event(tx, id, "declined", who, 0, 0, reason); err != nil || who == q.UserID {
			return err
		}
		return s.tell(tx, id, "declined")
	})
}

// FillGaps looks for wanted songs that have arrived, and puts them in requests and playlists.
func (s *Store) FillGaps() error {
	type gap struct {
		id, uid int64
		w       Want
	}
	if err := s.linkDownloads(); err != nil {
		return err
	}
	for _, t := range []struct{ table, q string }{
		{"request_song", "select r.id,q.user_id,r.title,r.artist,r.ms from request_song r join request q on q.id=r.request_id where r.song_id is null and q.state in ('asked','approved')"},
		{"playlist_item", "select i.id,p.user_id,i.title,i.artist,i.ms from playlist_item i join playlist p on p.id=i.playlist_id where i.song_id is null"},
	} {
		l, err := list(s.r, func(r *sql.Rows, g *gap) error { return r.Scan(&g.id, &g.uid, &g.w.Title, &g.w.Artist, &g.w.Ms) }, t.q)
		if err != nil {
			return err
		}
		for _, g := range l {
			sure, found, err := s.Match(g.uid, g.w)
			if err != nil {
				return err
			}
			if sure {
				if _, err = s.w.Exec("update "+t.table+" set song_id=? where id=?", found[0].ID, g.id); err != nil {
					return err
				}
			}
		}
	}
	if err := s.joinArrived(); err != nil {
		return err
	}
	return s.Tend(time.Now())
}

// joinArrived is for songs that were added to a playlist later and came here in another way before the owner
// answered: there is nothing left to approve.
func (s *Store) joinArrived() error {
	type row struct {
		id int64
		q  Request
		w  Want
	}
	l, err := list(s.r, func(r *sql.Rows, x *row) error {
		return r.Scan(&x.id, &x.q.ID, &x.q.UserID, &x.q.Playlist, &x.w.Title, &x.w.Artist, &x.w.Ms, &x.w.Song)
	}, "select r.id,q.id,q.user_id,coalesce(q.playlist_id,0),r.title,r.artist,r.ms,r.song_id from download d join request_song r on r.id=d.id join request q on q.id=r.request_id where d.state='asked' and r.song_id is not null order by r.pos")
	for _, x := range l {
		if err == nil {
			err = s.tx(func(tx *sql.Tx) error {
				if _, err := tx.Exec("update download set state='placed' where id=?", x.id); err != nil {
					return err
				}
				return joinPlaylist(tx, x.q, []Want{x.w})
			})
		}
	}
	return err
}
