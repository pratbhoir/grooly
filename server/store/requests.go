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
}

func (s *Store) Requests(where string, args ...any) ([]Request, error) {
	l, err := list(s.r, func(r *sql.Rows, q *Request) error {
		return r.Scan(&q.ID, &q.UserID, &q.By, &q.Name, &q.Source, &q.State, &q.Reason, &q.Playlist, &q.Auto, &q.Created, &q.Total, &q.Here)
	}, `select q.id,q.user_id,u.name,q.name,q.source,q.state,q.reason,coalesce(q.playlist_id,0),q.auto,q.created,
		(select count(*) from request_song where request_id=q.id),(select count(*) from request_song where request_id=q.id and song_id is not null)
		from request q join user u on u.id=q.user_id where `+where+` order by q.created desc limit 200`, args...)
	for i := range l {
		if err != nil {
			break
		}
		q := &l[i]
		if q.Covers, err = list(s.r, one[int64], "select s.album_id from request_song r join song s on s.id=r.song_id where r.request_id=? and "+can(q.UserID)+" group by 1 order by min(r.pos) limit 4", q.ID); err != nil {
			break
		}
		q.Missing, err = list(s.r, func(r *sql.Rows, w *Want) error { return r.Scan(&w.Title, &w.Artist, &w.Ms) },
			"select title,artist,ms from request_song where request_id=? and song_id is null order by pos", q.ID)
		if err == nil && q.State == "approved" && len(q.Missing) > 0 && s.Setting("download") == "1" {
			err = s.r.QueryRow("select count(*)"+downloading+"q.id=? and d.state in ('waiting','getting','placed')", q.ID).Scan(&q.Coming)
		}
		if q.State == "approved" && len(q.Missing) == 0 {
			q.State = "ready"
		}
	}
	return l, err
}

const weekly = 50 // songs a person may add without the owner looking

// Ask records a request. Songs already here are linked at once; asking for nothing new only makes the playlist.
func (s *Store) Ask(u User, name, source, link string, want []Want, playlist bool) (q Request, err error) {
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
	for i := range want {
		want[i].Title, want[i].Artist = strings.TrimSpace(want[i].Title), strings.TrimSpace(want[i].Artist)
		if want[i].Title == "" && want[i].Song == 0 {
			return q, say(400, "Each song needs a title.")
		}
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

// Decide approves or declines a request that is waiting.
func (s *Store) Decide(id int64, approve bool, reason string) error {
	state := "declined"
	if approve {
		state, reason = "approved", ""
	}
	if r := []rune(reason); len(r) > 300 {
		reason = string(r[:300])
	}
	r, err := s.w.Exec("update request set state=?,reason=?,updated=? where id=? and state='asked'", state, strings.TrimSpace(reason), time.Now().UnixMilli(), id)
	if err != nil {
		return err
	}
	if n, _ := r.RowsAffected(); n == 0 {
		return say(409, "This request was already answered or cancelled.")
	}
	return s.FillGaps()
}

func (s *Store) CancelRequest(uid, id int64) error {
	r, err := s.w.Exec("update request set state='cancelled',updated=? where id=? and user_id=? and state='asked'", time.Now().UnixMilli(), id, uid)
	if err != nil {
		return err
	}
	if n, _ := r.RowsAffected(); n == 0 {
		return say(409, "This request was already answered.")
	}
	return nil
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
	return nil
}
