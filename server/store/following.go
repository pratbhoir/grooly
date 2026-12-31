package store

import (
	"cmp"
	"database/sql"
	"strings"
	"time"
)

// What Grooly keeps about requests besides the requests themselves: notes, what happened, songs that were
// left out, and playlists that are looked at again. Like downloads, these tables are made when they are missing
// and are not numbered steps, so a Grooly without them still opens the library.
const requestExtras = `
create table if not exists request_more(id integer primary key references request(id) on delete cascade, note text not null default '', picture text not null default '',
  held int not null default 0, archived int not null default 0, kept int not null default 0, ready int not null default 0, tell text not null default '',
  follow text not null default '', checked int not null default 0, trouble text not null default '', long int not null default 0);
create table if not exists request_event(id integer primary key, request_id int not null references request(id) on delete cascade, at int not null, kind text not null,
  who int not null default 0, n int not null default 0, m int not null default 0, text text not null default '');
create index if not exists request_events on request_event(request_id);
create table if not exists request_seen(request_id int not null references request(id) on delete cascade, key text not null, primary key(request_id, key)) without rowid;
create table if not exists request_song_more(id integer primary key references request_song(id) on delete cascade, added int not null default 0, reported int not null default 0, old_song int not null default 0);
create table if not exists request_track(id integer primary key references request(id) on delete cascade, stopped int not null default 0, wanted int not null default 0);
insert or ignore into request_more(id,ready) select q.id,case when q.state='approved' and ` + complete + ` then q.updated else 0 end from request q;`

// complete is true for a request with nothing left to do: every song is here or was left out.
const complete = `not exists(select 1 from request_song r left join download d on d.id=r.id where r.request_id=q.id and r.song_id is null and coalesce(d.state,'')<>'skipped')`

type Event struct {
	At   int64  `json:"at"`
	Kind string `json:"kind"`
	Who  string `json:"who"` // empty when Grooly did it
	N    int    `json:"n"`
	M    int    `json:"m"`
	Text string `json:"text"`
}

func event(tx *sql.Tx, request int64, kind string, who int64, n, m int, text string) error {
	_, err := tx.Exec("insert into request_event(request_id,at,kind,who,n,m,text) values(?,?,?,?,?,?,?)", request, time.Now().UnixMilli(), kind, who, n, m, text)
	return err
}

// tell leaves one message for the person who asked. A newer one takes the place of the last.
func (s *Store) tell(tx *sql.Tx, request int64, what string) error {
	var off bool
	if err := tx.QueryRow("select exists(select 1 from setting where key='tellPeople' and value='0')").Scan(&off); err != nil || off {
		return err
	}
	_, err := tx.Exec("update request_more set tell=? where id=?", what, request)
	return err
}

type News struct {
	ID       int64  `json:"id,string"`
	Name     string `json:"name"`
	Kind     string `json:"kind"` // approved, declined, ready, grew, tracked or untracked
	Reason   string `json:"reason"`
	Playlist int64  `json:"playlist,string"`
}

// News gives the messages for a person, once.
func (s *Store) News(uid int64) (l []News, err error) {
	var any bool // most often there is none, and then nothing is written
	if err = s.r.QueryRow("select exists(select 1 from request q join request_more m on m.id=q.id where q.user_id=? and m.tell<>'')", uid).Scan(&any); err != nil || !any {
		return []News{}, err
	}
	err = s.tx(func(tx *sql.Tx) (err error) {
		l, err = list(tx, func(r *sql.Rows, n *News) error { return r.Scan(&n.ID, &n.Name, &n.Kind, &n.Reason, &n.Playlist) },
			"select q.id,q.name,m.tell,q.reason,coalesce(q.playlist_id,0) from request q join request_more m on m.id=q.id where q.user_id=? and m.tell<>'' and q.state<>'cancelled' order by q.created", uid)
		if err == nil {
			_, err = tx.Exec("update request_more set tell='' where id in (select id from request where user_id=?)", uid)
		}
		return
	})
	return
}

// Piece is one song of a request, and how far it is.
type Piece struct {
	ID       int64  `json:"id,string"`
	Title    string `json:"title"`
	Artist   string `json:"artist"`
	Ms       int64  `json:"ms"`
	State    string `json:"state"`
	Why      string `json:"why"`
	Place    int    `json:"place"` // in the queue, from 1
	Percent  int    `json:"percent"`
	Song     *Song  `json:"song"`
	Reported bool   `json:"reported"` // somebody says it is the wrong one
	Fresh    bool   `json:"fresh"`    // added to the playlist after the request
	Swap     bool   `json:"swap"`     // another recording is to take its place
	Path     string `json:"path"`     // of the downloaded file
}

// The states of a piece: here (was in the library), got (downloaded), waiting, getting, placed (the library has
// still to read it), file (waits for a file from the owner), look (a person should decide), asked (found in the
// playlist later, not approved yet) and left (left out).

// Pieces lists the songs of a request as this person may see them.
func (s *Store) Pieces(viewer, id int64) ([]Piece, error) {
	on := s.Setting("download") == "1"
	type raw struct {
		Piece
		song  sql.NullInt64
		state string
	}
	l, err := list(s.r, func(r *sql.Rows, p *raw) error {
		return r.Scan(&p.ID, &p.Title, &p.Artist, &p.Ms, &p.song, &p.state, &p.Why, &p.Path, &p.Reported, &p.Fresh, &p.Swap)
	}, `select r.id,r.title,r.artist,r.ms,r.song_id,coalesce(d.state,'waiting'),coalesce(d.why,''),coalesce(d.path,''),coalesce(m.reported,0)>0,coalesce(m.added,0)>0,coalesce(m.old_song,0)<>0
		from request_song r left join download d on d.id=r.id left join request_song_more m on m.id=r.id where r.request_id=? order by r.pos`, id)
	if err != nil {
		return nil, err
	}
	songs, err := s.songs(viewer, "s.id in (select song_id from request_song where request_id=?)", id)
	if err != nil {
		return nil, err
	}
	by := map[int64]*Song{}
	for i := range songs {
		by[songs[i].ID] = &songs[i]
	}
	place := map[int64]int{}
	if on {
		q, err := list(s.r, one[int64], "select d.id"+downloading+"d.state='waiting' and coalesce(qm.held,0)=0 order by q.created,r.pos limit 5000")
		if err != nil {
			return nil, err
		}
		for i, x := range q {
			place[x] = i + 1
		}
	}
	out := make([]Piece, 0, len(l))
	for _, x := range l {
		p := x.Piece
		if x.song.Valid {
			p.Song = by[x.song.Int64]
		}
		switch {
		case x.song.Valid && !p.Swap && p.Path != "":
			p.State = "got"
		case x.song.Valid && !p.Swap:
			p.State = "here"
		case x.state == "skipped":
			p.State = "left"
		case x.state == "asked":
			p.State = "asked"
		case !on && x.state != "placed":
			p.State = "file"
		case x.state == "failed":
			p.State = "look"
		default:
			p.State, p.Place = x.state, place[p.ID]
		}
		if p.State != "look" {
			p.Why = ""
		}
		out = append(out, p)
	}
	return out, nil
}

// Events tells what happened to a request, oldest first.
func (s *Store) Events(q Request) ([]Event, error) {
	l, err := list(s.r, func(r *sql.Rows, e *Event) error {
		return r.Scan(&e.At, &e.Kind, &e.Who, &e.N, &e.M, &e.Text)
	}, "select e.at,e.kind,coalesce(u.name,''),e.n,e.m,e.text from request_event e left join user u on u.id=e.who where e.id in (select id from request_event where request_id=? order by id desc limit 200) order by e.id", q.ID)
	if err == nil && (len(l) == 0 || l[0].Kind != "asked") && len(l) < 200 { // from before events were kept
		l = append([]Event{{At: q.Created, Kind: "asked", Who: q.By, N: q.Total}}, l...)
	}
	return l, err
}

// amend edits a request in one go. uid 0 means the owner, who may change everyone's.
func (s *Store) amend(uid, id int64, f func(tx *sql.Tx, q Request) error) error {
	return s.tx(func(tx *sql.Tx) error {
		var q Request
		if err := tx.QueryRow("select id,user_id,name,state,coalesce(playlist_id,0) from request where id=? and (?2=0 or user_id=?2) and state<>'cancelled'", id, uid).Scan(&q.ID, &q.UserID, &q.Name, &q.State, &q.Playlist); err != nil {
			return gone(err)
		}
		if _, err := tx.Exec("insert or ignore into request_more(id) values(?)", id); err != nil {
			return err
		}
		return f(tx, q)
	})
}

func gone(err error) error {
	if err == sql.ErrNoRows {
		return say(404, "This request is not here any more.")
	}
	return err
}

func affected(r sql.Result, err error) (int, error) {
	if err != nil {
		return 0, err
	}
	n, err := r.RowsAffected()
	return int(n), err
}

// Hold pauses the downloads of one request, or lets them go on.
func (s *Store) Hold(id, who int64, on bool) error {
	return s.amend(0, id, func(tx *sql.Tx, q Request) error {
		if q.State != "approved" {
			return say(409, "This request is not being downloaded.")
		}
		n, err := affected(tx.Exec("update request_more set held=?1 where id=?2 and held<>?1", on, id))
		if err != nil || n == 0 {
			return err
		}
		return event(tx, id, map[bool]string{true: "paused", false: "continued"}[on], who, 0, 0, "")
	})
}

// Archive puts a finished request away, or brings it back. Songs and playlist stay as they are.
func (s *Store) Archive(uid, id, who int64, on bool) error {
	return s.amend(uid, id, func(tx *sql.Tx, q Request) error {
		if !on {
			n, err := affected(tx.Exec("update request_more set archived=0,kept=1 where id=? and archived<>0", id))
			if err != nil || n == 0 {
				return err
			}
			return event(tx, id, "restored", who, 0, 0, "")
		}
		var over bool
		if err := tx.QueryRow("select q.state='declined' or q.state='approved' and "+complete+" from request q where q.id=?", id).Scan(&over); err != nil {
			return err
		}
		if !over {
			return say(409, "Songs of this request are still on their way. Stop the rest first.")
		}
		n, err := affected(tx.Exec("update request_more set archived=? where id=? and archived=0", time.Now().UnixMilli(), id))
		if err != nil || n == 0 {
			return err
		}
		return event(tx, id, "archived", who, 0, 0, "")
	})
}

// Reopen lets the owner think again about a request that was not approved.
func (s *Store) Reopen(id, who int64) error {
	return s.amend(0, id, func(tx *sql.Tx, q Request) error {
		if q.State != "declined" {
			return say(409, "Only a request that was not approved can be opened again.")
		}
		return s.askedAgain(tx, id, "reopened", who, 0)
	})
}

func (s *Store) askedAgain(tx *sql.Tx, id int64, kind string, who int64, n int) error {
	if _, err := tx.Exec("update request set state='asked',reason='',updated=? where id=?", time.Now().UnixMilli(), id); err != nil {
		return err
	}
	if _, err := tx.Exec("update request_more set archived=0,kept=0,tell='' where id=?", id); err != nil {
		return err
	}
	return event(tx, id, kind, who, n, 0, "")
}

// AskAgain lets a person take songs out of a request that is waiting or was not approved, and ask once more.
func (s *Store) AskAgain(uid, id int64, leave []int64) error {
	return s.amend(uid, id, func(tx *sql.Tx, q Request) error {
		if q.State != "asked" && q.State != "declined" {
			return say(409, "This request was already answered.")
		}
		for _, x := range leave {
			var title, artist string
			err := tx.QueryRow("select title,artist from request_song where id=? and request_id=? and song_id is null", x, id).Scan(&title, &artist)
			if err == sql.ErrNoRows {
				continue
			}
			if err != nil {
				return err
			}
			if _, err = tx.Exec("insert or ignore into request_seen values(?,?)", id, seenKey(Want{Title: title, Artist: artist})); err != nil {
				return err
			}
			if _, err = tx.Exec("delete from playlist_item where id=(select id from playlist_item where playlist_id=? and song_id is null and title=? and artist=? order by pos desc limit 1)", q.Playlist, title, artist); err != nil {
				return err
			}
			if _, err = tx.Exec("delete from request_song where id=?", x); err != nil {
				return err
			}
		}
		var left int
		if err := tx.QueryRow("select count(*) from request_song where request_id=? and song_id is null", id).Scan(&left); err != nil {
			return err
		}
		if left == 0 {
			return say(400, "Keep at least one song that is not here yet, or cancel the request.")
		}
		return s.askedAgain(tx, id, map[string]string{"asked": "changed", "declined": "again"}[q.State], uid, left)
	})
}

// Leave takes a song out of the queue. A song whose recording was to be replaced keeps the one it has.
func (s *Store) Leave(song int64) error {
	return s.tx(func(tx *sql.Tx) error {
		n, err := leave(tx, "r.id=?", song)
		if err == nil && n == 0 {
			err = say(404, "This song is not waiting any more.")
		}
		return err
	})
}

// StopRest leaves out every song of a request that is not here yet.
func (s *Store) StopRest(id, who int64) error {
	return s.amend(0, id, func(tx *sql.Tx, q Request) error {
		if q.State != "approved" {
			return say(409, "This request is not being downloaded.")
		}
		n, err := leave(tx, "r.request_id=?", id)
		if err != nil || n == 0 {
			return err
		}
		if _, err = tx.Exec("update request_more set held=0 where id=?", id); err != nil {
			return err
		}
		return event(tx, id, "stopped", who, n, 0, "")
	})
}

func leave(tx *sql.Tx, which string, id int64) (int, error) {
	of := "(select r.id from request_song r join request q on q.id=r.request_id where q.state='approved' and " + which
	if _, err := tx.Exec("insert or ignore into download(id) select id from request_song where id in "+of+") and song_id is null", id); err != nil {
		return 0, err
	}
	now := time.Now().UnixMilli()
	kept, err := affected(tx.Exec("update download set state='placed',why='',video='',at=? where id in "+of+") and id in (select id from request_song_more where old_song<>0) and state<>'placed'", now, id))
	if err != nil {
		return 0, err
	}
	if _, err = tx.Exec("update request_song_more set old_song=0 where old_song<>0 and id in "+of+")", id); err != nil {
		return 0, err
	}
	n, err := affected(tx.Exec("update download set state='skipped',why='',at=? where id in "+of+" and r.song_id is null) and state not in ('placed','skipped')", now, id))
	return n + kept, err
}

// Report is how the person who asked says that a song is the wrong one.
func (s *Store) Report(uid, song int64, on bool) error {
	return s.tx(func(tx *sql.Tx) error {
		var id int64
		var title string
		err := tx.QueryRow("select q.id,r.title from request_song r join request q on q.id=r.request_id where r.id=? and q.user_id=? and r.song_id is not null", song, uid).Scan(&id, &title)
		if err != nil {
			return gone(err)
		}
		n, err := affected(tx.Exec("insert into request_song_more(id,reported) values(?1,?2) on conflict(id) do update set reported=?2 where reported<>?2", song, on))
		if err != nil || n == 0 || !on {
			return err
		}
		if _, err = tx.Exec("update request_more set archived=0 where id=?", id); err != nil {
			return err
		}
		return event(tx, id, "reported", uid, 0, 0, title)
	})
}

// Settled is how the owner says that a reported song is right after all.
func (s *Store) Settled(song int64) error {
	_, err := s.w.Exec("update request_song_more set reported=0 where id=?", song)
	return err
}

const doneFor = 7 * dayMs // after which finished requests go to the archive

// Tend notices requests that have become ready, tells the people who asked, and archives old ones.
func (s *Store) Tend(now time.Time) error {
	type req struct {
		id           int64
		ready        int64
		over, before bool
		here, left   int
	}
	l, err := list(s.r, func(r *sql.Rows, x *req) error {
		return r.Scan(&x.id, &x.ready, &x.over, &x.before, &x.here, &x.left)
	}, `select * from (select q.id,m.ready ready,`+complete+` fin,exists(select 1 from request_event e where e.request_id=q.id and e.kind='ready'),
		(select count(*) from request_song where request_id=q.id and song_id is not null),(select count(*) from request_song where request_id=q.id and song_id is null)
		from request q join request_more m on m.id=q.id where q.state='approved') where (ready>0)<>fin`)
	if err != nil {
		return err
	}
	for _, x := range l {
		err := s.tx(func(tx *sql.Tx) error {
			if !x.over {
				_, err := tx.Exec("update request_more set ready=0 where id=?", x.id)
				return err
			}
			if _, err := tx.Exec("update request_more set ready=?,held=0 where id=?", now.UnixMilli(), x.id); err != nil {
				return err
			}
			if x.here == 0 { // everything was left out
				return nil
			}
			if err := event(tx, x.id, "ready", 0, x.here, x.left, ""); err != nil {
				return err
			}
			return s.tell(tx, x.id, map[bool]string{true: "grew", false: "ready"}[x.before])
		})
		if err != nil {
			return err
		}
	}
	if err := s.forget(now); err != nil {
		return err
	}
	if s.Setting("archiveDone") == "0" {
		return nil
	}
	// A playlist that Grooly keeps up with stays in sight, because it is never quite finished.
	old, err := list(s.r, one[int64], `select q.id from request q join request_more m on m.id=q.id where m.archived=0 and m.kept=0 and m.follow=''
		and not exists(select 1 from request_track t where t.id=q.id and t.wanted<>0)
		and (q.state='declined' and q.updated<?1 or q.state='approved' and m.ready>0 and m.ready<?1)
		and not exists(select 1 from request_song r join request_song_more x on x.id=r.id where r.request_id=q.id and (x.reported<>0 or x.old_song<>0))`, now.UnixMilli()-doneFor)
	for _, id := range old {
		if err == nil {
			err = s.tx(func(tx *sql.Tx) error {
				if _, err := tx.Exec("update request_more set archived=? where id=?", now.UnixMilli(), id); err != nil {
					return err
				}
				return event(tx, id, "stored", 0, 0, 0, "")
			})
		}
	}
	return err
}

// ---------- Playlists that grow

// Tracking belongs to one request at a time, and is off until somebody switches it on. While a request waits,
// its mode only says that the person would like it: the owner decides together with the songs. Later the person may
// switch it off and on, unless the owner switched it off. Then they can only ask for it (request_track.wanted).

// Following is a request whose playlist Grooly looks at now and then.
type Following struct {
	ID, UserID    int64
	Link, Mode    string
	Name, Trouble string
	Checked       int64
}

const following = "select q.id,q.user_id,q.link,m.follow,q.name,m.trouble,m.checked from request q join request_more m on m.id=q.id where q.state='approved' and m.follow<>'' and "

func (s *Store) followings(where string, args ...any) ([]Following, error) {
	return list(s.r, func(r *sql.Rows, f *Following) error {
		return r.Scan(&f.ID, &f.UserID, &f.Link, &f.Mode, &f.Name, &f.Trouble, &f.Checked)
	}, following+where, args...)
}

// DueFollowings gives the playlists that were last looked at before then.
func (s *Store) DueFollowings(before time.Time) ([]Following, error) {
	return s.followings("m.checked<=? order by m.checked limit 20", before.UnixMilli())
}

func (s *Store) Following(id int64) (Following, error) {
	l, err := s.followings("q.id=?", id)
	if err == nil && len(l) == 0 {
		err = say(409, "Grooly does not keep up with this playlist.")
	}
	if err != nil {
		return Following{}, err
	}
	return l[0], nil
}

// Follow sets what happens to songs that are added to the playlist later: "auto" gets them, "ask" waits for the
// owner, and "" stops looking. uid 0 is the owner, whose word is final: what the owner switched off, others can only
// ask for. asked says that this is what happened. past are songs that nobody wants to hear about again.
func (s *Store) Follow(uid, id, who int64, mode string, past ...Want) (asked bool, err error) {
	err = s.amend(uid, id, func(tx *sql.Tx, q Request) error {
		var was string
		var stopped, wanted bool
		if err := tx.QueryRow("select m.follow,coalesce(t.stopped,0),coalesce(t.wanted,0) from request_more m left join request_track t on t.id=m.id where m.id=?", id).Scan(&was, &stopped, &wanted); err != nil {
			return err
		}
		owner := uid == 0
		if !owner && mode != "" && (was != "" || wanted) {
			asked = wanted
			return nil // it is on already, perhaps in a way that only the owner may choose
		}
		if !owner && mode != "" && stopped {
			asked = true
			if _, err := tx.Exec("update request_track set wanted=1 where id=?", id); err != nil {
				return err
			}
			if _, err := tx.Exec("update request_more set archived=0 where id=?", id); err != nil {
				return err
			}
			return event(tx, id, "wanted", who, 0, 0, "")
		}
		if owner && (mode != "" || was != "" || wanted) {
			stopped = mode == "" && who != q.UserID
		}
		if _, err := tx.Exec("insert into request_track(id,stopped,wanted) values(?1,?2,0) on conflict(id) do update set stopped=?2,wanted=0", id, stopped); err != nil {
			return err
		}
		if was == mode {
			if !owner || !wanted {
				return nil
			}
			if err := event(tx, id, "unwanted", who, 0, 0, ""); err != nil {
				return err
			}
			return s.tell(tx, id, "untracked")
		}
		if err := remember(tx, id, past); err != nil {
			return err
		}
		if _, err := tx.Exec("update request_more set follow=?1,trouble='',checked=case when follow='' then 0 else checked end where id=?2", mode, id); err != nil {
			return err
		}
		if wanted {
			if err := s.tell(tx, id, "tracked"); err != nil {
				return err
			}
		}
		return event(tx, id, map[bool]string{true: "unfollow", false: "follow"}[mode == ""], who, 0, 0, mode)
	})
	return
}

func remember(tx *sql.Tx, id int64, l []Want) error {
	for _, w := range l {
		if _, err := tx.Exec("insert or ignore into request_seen values(?,?)", id, seenKey(w)); err != nil {
			return err
		}
	}
	return nil
}

// Checked remembers how the last look at a playlist went.
func (s *Store) Checked(id int64, trouble string, long bool) error {
	_, err := s.w.Exec("update request_more set checked=?,trouble=?,long=? where id=?", time.Now().UnixMilli(), trouble, long, id)
	return err
}

func seenKey(w Want) string { return norm(w.Title) + "|" + norm(split(w.Artist)[0]) }

// sameSong is for telling if a playlist's song was asked for already, also when the library writes it differently.
func sameSong(a, b Want) bool {
	if plain(a.Title) != plain(b.Title) || version(a.Title) != version(b.Title) {
		return false
	}
	x, y := split(a.Artist), split(b.Artist)
	for _, i := range x {
		for _, j := range y {
			if norm(i) == norm(j) || norm(i) == "" || norm(j) == "" {
				return true
			}
		}
	}
	return false
}

type Grown struct {
	Here   int `json:"here"`   // in the library already
	Coming int `json:"coming"` // to be downloaded
	Asked  int `json:"asked"`  // wait for the owner
}

func (g Grown) All() int { return g.Here + g.Coming + g.Asked }

const requestMost = 5000 // songs of one request, however long its playlist becomes

// Added gives the songs of a playlist that a request does not know yet. marks also has those that were only
// written differently, so that they need not be compared again.
func (s *Store) Added(id int64, found []Want) (fresh, marks []Want, err error) {
	have, err := list(s.r, func(r *sql.Rows, w *Want) error { return r.Scan(&w.Title, &w.Artist) }, "select title,artist from request_song where request_id=?", id)
	if err != nil {
		return
	}
	keys, err := list(s.r, one[string], "select key from request_seen where request_id=?", id)
	if err != nil {
		return
	}
	seen, titles := map[string]bool{}, map[string][]Want{}
	for _, k := range keys {
		seen[k] = true
	}
	for _, w := range have {
		titles[plain(w.Title)] = append(titles[plain(w.Title)], w)
	}
	for _, w := range found {
		w.Title, w.Artist = strings.TrimSpace(w.Title), strings.TrimSpace(w.Artist)
		k := seenKey(w)
		if w.Title == "" || seen[k] {
			continue
		}
		known := false
		for _, x := range titles[plain(w.Title)] {
			known = known || sameSong(w, x)
		}
		if !known && len(have)+len(fresh) >= requestMost {
			break
		}
		seen[k] = true
		marks = append(marks, w)
		titles[plain(w.Title)] = append(titles[plain(w.Title)], w)
		if known {
			continue
		}
		w.Song = 0
		fresh = append(fresh, w)
	}
	return
}

// Grow adds songs that a playlist has got since the last look. Nothing is ever taken away. most is how many
// songs a week may come without the owner looking.
func (s *Store) Grow(id int64, found []Want, most int) (g Grown, err error) {
	f, err := s.Following(id)
	if err != nil {
		return
	}
	fresh, marks, err := s.Added(id, found)
	if err != nil {
		return
	}
	for i, w := range fresh {
		sure, l, err := s.Match(f.UserID, w)
		if err != nil {
			return g, err
		}
		if sure {
			w.Song, w.Title, w.Artist, w.Ms = l[0].ID, l[0].Title, l[0].Artist, l[0].Ms
		}
		if w.Album = cut(strings.TrimSpace(w.Album), 200); !IsVideo(w.Video) {
			w.Video = ""
		}
		fresh[i] = w
	}
	if len(marks) == 0 {
		return
	}
	now := time.Now().UnixMilli()
	err = s.amend(0, id, func(tx *sql.Tx, q Request) error {
		g = Grown{}
		var week, pos int
		var mode string
		if err := tx.QueryRow(`select m.follow,(select coalesce(max(pos),0) from request_song where request_id=?1),
			(select count(*) from request_song r join request_song_more x on x.id=r.id join download d on d.id=r.id where r.request_id=?1 and x.added>?2 and d.state not in ('asked','skipped')) from request_more m where m.id=?1`, id, now-7*dayMs).Scan(&mode, &pos, &week); err != nil {
			return err
		}
		if mode == "" || q.State != "approved" { // changed in the meantime
			return nil
		}
		if err := remember(tx, id, marks); err != nil {
			return err
		}
		var join []Want
		for _, w := range fresh {
			pos++
			row := newID()
			var song any
			state := "waiting"
			switch {
			case w.Song != 0:
				song = w.Song
				g.Here++
			case mode == "auto" && week < most:
				week++
				g.Coming++
			default:
				state = "asked"
				g.Asked++
			}
			if _, err := tx.Exec("insert into request_song(id,request_id,pos,title,artist,ms,song_id) values(?,?,?,?,?,?,?)", row, id, pos, w.Title, w.Artist, w.Ms, song); err != nil {
				return err
			}
			if _, err := tx.Exec("insert into request_song_more(id,added) values(?,?)", row, now); err != nil {
				return err
			}
			if song == nil {
				if _, err := tx.Exec("insert into download(id,state,video,album) values(?,?,?,?)", row, state, w.Video, w.Album); err != nil {
					return err
				}
			}
			if state != "asked" {
				join = append(join, w)
			}
		}
		if g.All() == 0 {
			return nil
		}
		if err := joinPlaylist(tx, q, join); err != nil {
			return err
		}
		if _, err := tx.Exec("update request_more set archived=0 where id=?", id); err != nil {
			return err
		}
		return event(tx, id, "found", 0, g.All(), g.Asked, cmp.Or(serviceOf(f.Link), "the web"))
	})
	if err == nil {
		err = s.Tend(time.Now())
	}
	return
}

func serviceOf(link string) string {
	switch {
	case strings.Contains(link, "spotify.com"):
		return "Spotify"
	case strings.Contains(link, "youtube.com"):
		return "YouTube"
	}
	return ""
}

// joinPlaylist puts songs at the end of the playlist that was made with a request, if it is still there.
func joinPlaylist(tx *sql.Tx, q Request, l []Want) error {
	if q.Playlist == 0 || len(l) == 0 {
		return nil
	}
	if _, err := tx.Exec("update playlist set updated=? where id=?", time.Now().UnixMilli(), q.Playlist); err != nil {
		return err
	}
	return addItems(tx, q.UserID, q.Playlist, l)
}
