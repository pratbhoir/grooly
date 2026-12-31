package store

import (
	"cmp"
	"database/sql"
	"slices"
	"strconv"
	"time"
)

// What a play was started from, and the cards on the home page that a person has closed.
// A card also closes by itself, and stays closed, once somebody has done what it offers: signed in
// with the app, or brought in a list, which always makes a request.
// These stand beside the older tables, so an older Grooly can still open the library.
const homeExtras = `
create table if not exists play_from(play_id integer primary key references play(id) on delete cascade, kind text not null, ref text not null);
create table if not exists user_tip(user_id int not null references user(id) on delete cascade, key text not null, primary key(user_id, key)) without rowid;
create trigger if not exists tip_phone after insert on session when new.device like 'Grooly app%' begin
  insert or ignore into user_tip(user_id,key) values(new.user_id,'phone'); end;
create trigger if not exists tip_bring after insert on request begin
  insert or ignore into user_tip(user_id,key) values(new.user_id,'bring'); end;
insert or ignore into user_tip(user_id,key) select user_id,'phone' from session where device like 'Grooly app%' union select user_id,'bring' from request;`

// Source is what somebody pressed play on. Searches and folders are never kept: those plays name their first song.
type Source struct {
	Kind string `json:"kind"` // album, artist, playlist, mix, liked or song
	ID   string `json:"id"`
}

func (x Source) known() bool {
	switch x.Kind {
	case "album", "artist", "playlist", "song":
		n, err := strconv.ParseInt(x.ID, 10, 64)
		return err == nil && n > 0
	case "mix":
		return x.ID != "" && len(x.ID) <= 200
	case "liked":
		return x.ID == ""
	}
	return false
}

// Recent is one thing that was played, as the home page shows it.
type Recent struct {
	Source
	Title  string  `json:"title"`
	Sub    string  `json:"sub"`
	Covers IDs     `json:"covers"`
	Color  int     `json:"color"` // of a mix
	Artist *Artist `json:"artist,omitempty"`
	Song   *Song   `json:"song,omitempty"`
}

// Mixes look at the plays of this many days. One has mixLeast songs or more, with up to mixEach of an artist.
const (
	mixDays  = 90
	mixLeast = 20
	mixEach  = 5
)

// What the first, second and third mix need. Only the first is shown to people, as a goal: the others just appear.
var mixSteps = [...]struct{ plays, artists int }{{30, 5}, {60, 8}, {100, 10}}

// mixesFor says how many mixes there is enough to go by for.
func mixesFor(plays, artists int) (n int) {
	for _, x := range mixSteps {
		if plays >= x.plays && artists >= x.artists {
			n++
		}
	}
	return
}

type LastPlay struct {
	At   int64 `json:"at"`
	Song Song  `json:"song"`
}

type Home struct {
	Stage       string    `json:"stage"` // empty, guest, regular, off, new, away or start
	Songs       int       `json:"songs"`
	Favourites  int       `json:"favourites"` // songs that can be played
	Artists     int       `json:"artists"`    // liked ones
	Closed      []string  `json:"closed"`     // cards
	Recent      []Recent  `json:"recent"`
	Last        *LastPlay `json:"last,omitempty"`
	Growing     bool      `json:"growing"` // mixes are possible, and not there yet
	Soon        bool      `json:"soon"`    // enough was played: they start tomorrow
	Plays       int       `json:"plays"`
	By          int       `json:"by"` // artists played
	NeedPlays   int       `json:"needPlays"`
	NeedArtists int       `json:"needArtists"`
}

// Home says what a person's home page should show. keeps is false for people who switched history off.
func (s *Store) Home(u User, keeps bool, now time.Time) (h Home, err error) {
	h = Home{Closed: []string{}, Recent: []Recent{}, NeedPlays: mixSteps[0].plays, NeedArtists: mixSteps[0].artists}
	uid, see := u.ID, can(u.ID)
	var artists, room int // room: how many songs a mix could have
	if err = s.r.QueryRow("select coalesce(sum(n),0),count(*),coalesce(sum(min(n,?)),0) from (select count(*) n from song s where "+see+" group by s.artist_id)", mixEach).Scan(&h.Songs, &artists, &room); err != nil {
		return
	}
	if u.Role == "guest" || h.Songs == 0 {
		h.Stage = "guest"
		if h.Songs == 0 {
			h.Stage = "empty"
		}
		return
	}
	if h.Closed, err = list(s.r, one[string], "select key from user_tip where user_id=? order by key", uid); err != nil {
		return
	}
	if err = s.r.QueryRow("select count(*) from user_song x join song s on s.id=x.song_id where x.user_id=? and x.liked>0 and "+see, uid).Scan(&h.Favourites); err != nil {
		return
	}
	if err = s.r.QueryRow("select count(distinct x.artist_id) from user_artist x join song_artist sa on sa.artist_id=x.artist_id join song s on s.id=sa.song_id where x.user_id=? and "+see, uid).Scan(&h.Artists); err != nil {
		return
	}
	autos, err := s.Autos(uid, now)
	if err != nil {
		return
	}
	if h.Recent, h.Last, err = s.recent(uid, autos, 7); err != nil {
		return
	}
	// The same rules as for making the mixes: only plays from before this morning count for today's.
	var ever, before, lately bool
	morning := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, now.Location()).UnixMilli()
	edge := now.UnixMilli() - mixDays*dayMs
	if err = s.r.QueryRow("select exists(select 1 from play where user_id=?1 and counted=1),exists(select 1 from play where user_id=?1 and counted=1 and at>=?2)", uid, edge).Scan(&ever, &lately); err != nil {
		return
	}
	enough := "select count(*),count(distinct s.artist_id) from play p join song s on s.id=p.song_id where p.user_id=? and p.counted=1 and p.at>=? and p.at<? and " + see
	var n, by int
	if err = s.r.QueryRow(enough, uid, edge, morning).Scan(&n, &by); err != nil {
		return
	}
	before = mixesFor(n, by) > 0
	if err = s.r.QueryRow(enough, uid, edge, int64(1)<<60).Scan(&h.Plays, &h.By); err != nil {
		return
	}
	switch {
	case slices.ContainsFunc(autos, func(a Auto) bool { return len(a.Key) == 4 && a.Key[:3] == "mix" }):
		h.Stage = "regular"
	case !keeps:
		h.Stage = "off"
	case !ever:
		h.Stage = "new"
	case !lately:
		h.Stage = "away"
	default:
		h.Stage = "start"
		// Where enough was played and there is still no mix, the library is too small for one: promise nothing.
		h.Growing = artists >= h.NeedArtists && room >= mixLeast && !before
		h.Soon = h.Growing && mixesFor(h.Plays, h.By) > 0
	}
	return
}

// recent lists what was played last, each thing once. Plays that do not say what they were started
// from, or whose playlist or mix is gone, show their album.
func (s *Store) recent(uid int64, autos []Auto, limit int) (out []Recent, last *LastPlay, err error) {
	type play struct {
		at, song, album int64
		from            Source
	}
	l, err := list(s.r, func(r *sql.Rows, p *play) error { return r.Scan(&p.at, &p.song, &p.album, &p.from.Kind, &p.from.ID) },
		"select p.at,p.song_id,s.album_id,coalesce(f.kind,''),coalesce(f.ref,'') from play p join song s on s.id=p.song_id left join play_from f on f.play_id=p.id where p.user_id=? and p.counted=1 and "+can(uid)+" order by p.at desc,p.id desc limit 1000", uid)
	out = []Recent{}
	if err != nil || len(l) == 0 {
		return
	}
	x, err := s.Song(uid, l[0].song)
	if err != nil {
		return
	}
	last = &LastPlay{l[0].at, x}
	gone, shown := map[Source]bool{}, map[Source]bool{}
	for _, p := range l {
		for _, from := range []Source{p.from, {"album", strconv.FormatInt(p.album, 10)}} {
			if shown[from] {
				break
			}
			if gone[from] || !from.known() {
				continue
			}
			v, ok, err := s.shown(uid, from, autos)
			if err != nil {
				return nil, nil, err
			}
			if !ok {
				gone[from] = true
				continue
			}
			shown[from] = true
			if !shown[v.Source] || v.Source == from { // artists and albums may have been joined since
				shown[v.Source] = true
				out = append(out, v)
			}
			break
		}
		if len(out) == limit {
			break
		}
	}
	return
}

// shown is what a source looks like now, if this person can still see it.
func (s *Store) shown(uid int64, from Source, autos []Auto) (v Recent, ok bool, err error) {
	id, _ := strconv.ParseInt(from.ID, 10, 64)
	v = Recent{Source: from, Covers: IDs{}}
	switch from.Kind {
	case "album":
		l, err := s.albums(uid, "al.id=?", id)
		if err != nil || len(l) == 0 {
			return v, false, err
		}
		v.Title, v.Sub, v.Covers = l[0].Name, l[0].Artist, IDs{id}
	case "artist":
		l, err := s.artists(uid, "ar.id=? group by ar.id", s.realArtist(id))
		if err != nil || len(l) == 0 {
			return v, false, err
		}
		v.ID = strconv.FormatInt(l[0].ID, 10)
		v.Title, v.Sub, v.Artist = l[0].Name, "Artist", &l[0]
	case "playlist":
		l, err := s.Playlists(uid)
		i := slices.IndexFunc(l, func(p Playlist) bool { return p.ID == id })
		if err != nil || i < 0 || len(l[i].Covers) == 0 {
			return v, false, err
		}
		v.Title, v.Sub, v.Covers = l[i].Name, "Playlist", l[i].Covers
	case "mix":
		i := slices.IndexFunc(autos, func(a Auto) bool { return a.Key == from.ID })
		if i < 0 {
			return v, false, nil
		}
		v.Title, v.Sub, v.Covers, v.Color = autos[i].Title, "Made by Grooly", autos[i].Covers, autos[i].Color
	case "liked":
		l, err := list(s.r, one[int64], "select s.album_id from user_song x join song s on s.id=x.song_id where x.user_id=? and x.liked>0 and "+can(uid)+" group by s.album_id order by max(x.liked) desc limit 4", uid)
		if err != nil || len(l) == 0 {
			return v, false, err
		}
		v.Title, v.Sub, v.Covers = "Favourites", "Your songs", l
	case "song":
		l, err := s.songs(uid, "s.id=? and "+can(uid), id)
		if err != nil || len(l) == 0 {
			return v, false, err
		}
		v.Title, v.Sub, v.Covers, v.Song = l[0].Title, "Song · "+l[0].Artist, IDs{l[0].AlbumID}, &l[0]
	}
	return v, true, nil
}

// Tip closes a card on the home page, or brings it back.
func (s *Store) Tip(uid int64, key string, closed bool) (err error) {
	if !slices.Contains([]string{"pick", "bring", "phone"}, key) {
		return say(404, "This card is not known.")
	}
	if closed {
		_, err = s.w.Exec("insert or ignore into user_tip(user_id,key) values(?,?)", uid, key)
	} else {
		_, err = s.w.Exec("delete from user_tip where user_id=? and key=?", uid, key)
	}
	return
}

// AnySongs picks songs by chance, from everything or only from favourites.
func (s *Store) AnySongs(uid int64, liked bool, limit int) ([]Song, error) {
	from := "song s"
	if liked {
		from = "user_song x join song s on s.id=x.song_id and x.liked>0 and x.user_id=" + strconv.FormatInt(uid, 10)
	}
	ids, err := list(s.r, one[int64], "select s.id from "+from+" where "+can(uid)+" order by random() limit ?", limit)
	if err != nil || len(ids) == 0 {
		return []Song{}, err
	}
	at, in := map[int64]int{}, ""
	for i, id := range ids {
		at[id] = i
		in += "," + strconv.FormatInt(id, 10)
	}
	l, err := s.songs(uid, "s.id in ("+in[1:]+")")
	slices.SortFunc(l, func(a, b Song) int { return cmp.Compare(at[a.ID], at[b.ID]) })
	return l, err
}

// LikeArtists changes several favourite artists at once: all or none.
func (s *Store) LikeArtists(uid int64, on, off []int64, now int64) error {
	defer s.auto.clear()
	for i := range on {
		on[i] = s.realArtist(on[i])
		if l, err := s.artists(uid, "ar.id=? group by ar.id", on[i]); err != nil || len(l) == 0 {
			return cmp.Or(err, say(404, "One of these artists is not here any more."))
		}
	}
	return s.tx(func(tx *sql.Tx) error {
		for _, id := range on {
			if _, err := tx.Exec("insert into user_artist(user_id,artist_id,liked) values(?,?,?) on conflict do nothing", uid, id, now); err != nil {
				return err
			}
		}
		for _, id := range off {
			if _, err := tx.Exec("delete from user_artist where user_id=? and artist_id=?", uid, s.realArtist(id)); err != nil {
				return err
			}
		}
		return nil
	})
}
