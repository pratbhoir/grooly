package store

import (
	"cmp"
	"database/sql"
	"fmt"
	"math/rand/v2"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf16"
)

// Auto is a playlist that makes itself. The numbers in this file are starting values.
type Auto struct {
	Key    string `json:"key"`
	Title  string `json:"title"`
	Sub    string `json:"sub"`
	Covers IDs    `json:"covers"`
	Color  int    `json:"color"` // one of autoColors, so that neighbours never share one
	Count  int    `json:"count"`
	Songs  []Song `json:"songs,omitempty"`
}

type autoCache struct {
	sync.Mutex
	made  map[int64]autoDay
	turns int // how often the lists were cleared
}
type autoDay struct {
	day string
	at  time.Time
	l   []Auto
}

func (c *autoCache) clear() { c.Lock(); c.made = nil; c.turns++; c.Unlock() }

// keep stores lists that were begun at the given turn. Lists that something changed under
// meanwhile are out of date already, so they are not kept.
func (c *autoCache) keep(uid int64, d autoDay, turn int) {
	c.Lock()
	defer c.Unlock()
	if c.turns != turn {
		return
	}
	if c.made == nil {
		c.made = map[int64]autoDay{}
	}
	c.made[uid] = d
}

// played makes the lists of somebody without mixes again at once, since the first one may be due.
// Everybody else's hold still.
func (c *autoCache) played(uid int64) {
	c.Lock()
	defer c.Unlock()
	if !slices.ContainsFunc(c.made[uid].l, Auto.mix) {
		delete(c.made, uid)
		c.turns++
	}
}

// mix says whether this is one of the mixes made from what somebody plays.
func (a Auto) mix() bool { return len(a.Key) == 4 && a.Key[:3] == "mix" }

const dayMs = int64(24 * time.Hour / time.Millisecond)

// Autos makes a person's automatic playlists. Lists of plays are refreshed every
// ten minutes, while the mixes stay the same all day.
func (s *Store) Autos(uid int64, now time.Time) ([]Auto, error) {
	day := now.Format("2006-01-02")
	s.auto.Lock()
	c, ok := s.auto.made[uid]
	turn := s.auto.turns
	s.auto.Unlock()
	if ok && c.day == day && now.Sub(c.at) < 10*time.Minute {
		return c.l, nil
	}
	l, err := s.makeAutos(uid, now, day)
	if err != nil {
		return nil, err
	}
	s.auto.keep(uid, autoDay{day, now, l}, turn)
	return l, nil
}

func (s *Store) Auto(uid int64, key string, now time.Time) (Auto, error) {
	l, err := s.Autos(uid, now)
	for _, a := range l {
		if a.Key == key {
			return a, err
		}
	}
	return Auto{}, cmp.Or(err, say(404, "This playlist is not ready today."))
}

const autoColors = 8

// autoColor is the colour that the key asks for, or the next one that none of the seven lists before it has:
// a row shows up to seven. The players work the first one out in the same way.
func autoColor(key string, before []Auto) int {
	n := uint32(7)
	for _, c := range utf16.Encode([]rune(key)) {
		n = n*31 + uint32(c)
	}
	c := int(n % autoColors)
	for slices.ContainsFunc(before[max(0, len(before)-(autoColors-1)):], func(a Auto) bool { return a.Color == c }) {
		c = (c + 1) % autoColors
	}
	return c
}

type sat struct{ at, song, artist int64 }

func (s *Store) makeAutos(uid int64, now time.Time, day string) (out []Auto, err error) {
	ms := now.UnixMilli()
	add := func(key, title, sub string, least int, l []Song) {
		if len(l) < least {
			return
		}
		a := Auto{Key: key, Title: title, Sub: sub, Count: len(l), Songs: l, Covers: IDs{}}
		// Four artists if there are as many: two albums of one artist often have the same picture.
		of := map[int64]bool{}
		for _, any := range []bool{false, true} {
			for _, x := range l {
				if len(a.Covers) < 4 && !slices.Contains(a.Covers, x.AlbumID) && (any || !of[x.ArtistID]) {
					a.Covers, of[x.ArtistID] = append(a.Covers, x.AlbumID), true
				}
			}
		}
		a.Color = autoColor(key, out)
		out = append(out, a)
	}
	out = []Auto{}

	plays, edge, err := s.mixPlays(uid, now)
	if err != nil {
		return nil, err
	}
	plays = slices.DeleteFunc(plays, func(p sat) bool { return p.at >= edge })
	for most := mixesFor(len(plays), artistsOf(plays)); most > 0; most-- {
		mixes, err := s.mixes(uid, plays, edge, day, most)
		if err != nil {
			return nil, err
		}
		if len(mixes) == 0 {
			continue // too few songs to share out: fewer mixes, with more artists in each
		}
		for i, m := range mixes {
			add(fmt.Sprintf("mix%d", i+1), fmt.Sprintf("Mix %d", i+1), m.names, mixLeast, m.songs)
		}
		break
	}

	most := func(days int64, least, limit int) ([]Song, error) {
		type n struct {
			id int64
			n  int
		}
		l, err := list(s.r, func(r *sql.Rows, x *n) error { return r.Scan(&x.id, &x.n) },
			"select p.song_id,count(*) n from play p join song s on s.id=p.song_id where p.user_id=? and p.counted=1 and p.at>=? and "+can(uid)+" group by 1 having n>=? order by n desc,max(p.at) desc limit ?", uid, ms-days*dayMs, least, limit)
		if err != nil || len(l) == 0 {
			return nil, err
		}
		ids := make([]string, len(l))
		for i, x := range l {
			ids[i] = strconv.FormatInt(x.id, 10)
		}
		songs, err := s.songs(uid, "s.id in ("+strings.Join(ids, ",")+")")
		at := map[int64]int{}
		for i, x := range l {
			at[x.id] = i
		}
		slices.SortFunc(songs, func(a, b Song) int { return at[a.ID] - at[b.ID] })
		for i := range songs {
			songs[i].Why = times(l[at[songs[i].ID]].n)
		}
		return songs, err
	}
	l, err := most(30, 1, 50)
	if err != nil {
		return nil, err
	}
	add("top", "Your Top 50", "Most played in the last 30 days", 50, l)
	if l, err = most(7, 2, 50); err != nil {
		return nil, err
	}
	add("repeat", "On repeat", "Songs you keep playing this week", 10, l)

	if l, err = s.songs(uid, can(uid)+" and s.added>=? and coalesce(us.plays,0)=0 order by s.added desc limit 100", ms-30*dayMs); err != nil {
		return nil, err
	}
	why(l, func(x Song) string { return "Added " + time.UnixMilli(x.Added).In(now.Location()).Format("2 January") })
	add("new", "New and unheard", "Added in the last 30 days", 10, l)

	if l, err = s.songs(uid, can(uid)+" and (us.plays>=3 or us.liked>0) and us.last>0 and us.last<? order by us.plays desc,us.last limit 60", ms-90*dayMs); err != nil {
		return nil, err
	}
	why(l, func(x Song) string { return since(x.Last, now) })
	add("back", "Not played lately", "Favourites from months ago", 25, l)

	yearDays := int64(now.YearDay())
	if l, err = most(yearDays, 1, 100); err != nil {
		return nil, err
	}
	add("best", fmt.Sprintf("Best of %d", now.Year()), "Your Top 100 of the year", 100, l)

	// Songs of the artists somebody chose. With few artists, each may have more songs in it.
	chosen, err := s.artists(uid, "ar.id in (select artist_id from user_artist where user_id=?) group by ar.id order by (select liked from user_artist where user_id=? and artist_id=ar.id) desc,ar.id limit 200", uid, uid)
	if err != nil {
		return nil, err
	}
	if len(chosen) > 0 {
		if l, err = s.songs(uid, can(uid)+" and s.id in (select song_id from song_artist where artist_id in (select artist_id from user_artist where user_id=?)) order by coalesce(us.plays,0) desc,(s.id*?)%1000003 limit 2000", uid, seed(uid, day, "liked")%99991+1); err != nil {
			return nil, err
		}
		names := chosen[0].Name
		if len(chosen) > 1 {
			names += ", " + chosen[1].Name
		}
		if len(chosen) > 2 {
			names += " and more"
		}
		r := rand.New(rand.NewPCG(uint64(uid), uint64(seed(uid, day, "liked"))))
		add("liked", "Artists you like", names, 5, spread(shuffleTop(l, r), 50, max(5, (50+len(chosen)-1)/len(chosen))))
	}

	// Groups of 25 songs or more: the ones played most come first in the list of groups.
	type group struct {
		key, title, sub string
		songs           []Song
	}
	var groups [3][]group
	var all int
	if err := s.r.QueryRow("select count(*) from song s" + from(uid) + "where " + can(uid)).Scan(&all); err != nil {
		return nil, err
	}
	for kind, g := range []struct{ key, col, where string }{
		{"lang", "s.lang", "s.lang<>''"}, {"genre", "s.genre", "s.genre<>''"}, {"decade", "al.year/10*10", "al.year>=1920"}} {
		names, err := list(s.r, func(r *sql.Rows, x *Group) error { var n int; return r.Scan(&x.Name, &x.Songs, &n) },
			"select "+g.col+",count(*) n,sum(coalesce(us.plays,0)) p from song s"+from(uid)+"where "+g.where+" and "+can(uid)+" group by 1 having n>=25 order by p desc,n desc limit 8", nil...)
		if err != nil {
			return nil, err
		}
		for _, n := range names {
			if n.Songs*10 > all*9 { // nearly everything here: not a choice worth offering
				continue
			}
			l, err := s.songs(uid, g.where+" and "+g.col+"=? and "+can(uid)+" order by coalesce(us.plays,0) desc,(s.id*?)%1000003 limit 300", val(g.key, n.Name), seed(uid, day, g.key+n.Name)%99991+1)
			if err != nil {
				return nil, err
			}
			title := n.Name
			if g.key == "decade" {
				title += "s"
			}
			r := rand.New(rand.NewPCG(uint64(uid), uint64(seed(uid, day, title))))
			groups[kind] = append(groups[kind], group{g.key + ":" + n.Name, title, fmt.Sprintf("%d songs in your library", n.Songs), spread(shuffleTop(l, r), 50, 5)})
		}
	}
	// A language, a genre and a decade in turn, so that a short row has something of each.
	for i := range 8 {
		for _, l := range groups {
			if i < len(l) {
				add(l[i].key, l[i].title, l[i].sub, 25, l[i].songs)
			}
		}
	}
	return out, nil
}

func val(key, name string) any {
	if key == "decade" {
		n, _ := strconv.Atoi(name)
		return n
	}
	return name
}

func times(n int) string {
	if n == 1 {
		return "Played once"
	}
	return fmt.Sprintf("Played %d times", n)
}

func since(last int64, now time.Time) string {
	t := time.UnixMilli(last).In(now.Location())
	if t.Year() == now.Year() {
		return "Not heard since " + t.Format("January")
	}
	return "Not heard since " + t.Format("January 2006")
}

func why(l []Song, f func(Song) string) {
	for i := range l {
		l[i].Why = f(l[i])
	}
}

func seed(uid int64, day, what string) int64 {
	h := uint64(uid)
	for _, c := range []byte(day + what) {
		h = (h ^ uint64(c)) * 1099511628211
	}
	return int64(h >> 1)
}

// shuffleTop keeps liked and played songs likely to be near the front, in a new order each day.
func shuffleTop(l []Song, r *rand.Rand) []Song {
	score := map[int64]float64{}
	for i, x := range l {
		score[x.ID] = r.Float64()*float64(len(l)) + float64(i)*.5
	}
	slices.SortFunc(l, func(a, b Song) int { return cmp.Compare(score[a.ID], score[b.ID]) })
	return l
}

// spread takes up to n songs with at most each of one artist, and never two in a row if it can be avoided.
func spread(l []Song, n, each int) []Song {
	count := map[int64]int{}
	var pool []Song
	for _, x := range l {
		if count[x.ArtistID] < each && len(pool) < n {
			count[x.ArtistID]++
			pool = append(pool, x)
		}
	}
	out := make([]Song, 0, len(pool))
	var last int64
	for len(pool) > 0 {
		// The artist with the most songs left must go now if nothing else could separate them later.
		left := map[int64]int{}
		big := int64(0)
		for _, x := range pool {
			if left[x.ArtistID]++; left[x.ArtistID] > left[big] {
				big = x.ArtistID
			}
		}
		pick := slices.IndexFunc(pool, func(x Song) bool { return x.ArtistID != last })
		if left[big] > (len(pool))/2 && big != last {
			pick = slices.IndexFunc(pool, func(x Song) bool { return x.ArtistID == big })
		}
		pick = max(pick, 0)
		last = pool[pick].ArtistID
		out = append(out, pool[pick])
		pool = slices.Delete(pool, pick, pick+1)
	}
	return out
}

// mixPlays lists what somebody played lately, oldest first, and the moment up to which today's mixes go by it.
// That is the start of the day, so that mixes hold still. On the day when enough was played for the
// first one, it is that very moment, so that nobody has to wait for the next day.
func (s *Store) mixPlays(uid int64, now time.Time) (plays []sat, edge int64, err error) {
	edge = time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, now.Location()).UnixMilli()
	plays, err = list(s.r, func(r *sql.Rows, p *sat) error { return r.Scan(&p.at, &p.song, &p.artist) },
		"select p.at,p.song_id,s.artist_id from play p join song s on s.id=p.song_id where p.user_id=? and p.counted=1 and p.at>=? and "+can(uid)+" order by p.at,p.id", uid, edge-mixDays*dayMs)
	by := map[int64]bool{}
	for i, p := range plays {
		if p.at >= edge && mixesFor(i, len(by)) > 0 {
			break // enough before today
		}
		by[p.artist] = true
		if p.at >= edge && mixesFor(i+1, len(by)) > 0 {
			edge = p.at + 1
			break
		}
	}
	return
}

func artistsOf(plays []sat) int {
	by := map[int64]bool{}
	for _, p := range plays {
		by[p.artist] = true
	}
	return len(by)
}

type mix struct {
	names string
	songs []Song
}

func (s *Store) mixes(uid int64, plays []sat, now int64, day string, most int) ([]mix, error) {
	// How much each artist matters now, and which are played in the same sitting.
	score, together := map[int64]float64{}, map[[2]int64]float64{}
	var sitting []int64
	var last int64
	for _, p := range plays {
		score[p.artist] += 1 / (1 + float64(now-p.at)/float64(30*dayMs))
		if p.at-last > 45*60*1000 {
			sitting = nil
		}
		last = p.at
		for _, a := range sitting {
			if a != p.artist {
				together[[2]int64{min(a, p.artist), max(a, p.artist)}]++
			}
		}
		if !slices.Contains(sitting, p.artist) {
			sitting = append(sitting, p.artist)
		}
		sitting = sitting[max(0, len(sitting)-6):]
	}
	type about struct {
		id          int64
		name        string
		genre, lang string
	}
	l, err := list(s.r, func(r *sql.Rows, a *about) error { return r.Scan(&a.id, &a.name, &a.genre, &a.lang) },
		`select ar.id,ar.name,coalesce((select genre from song where artist_id=ar.id and genre<>'' group by 1 order by count(*) desc limit 1),''),
		coalesce((select lang from song where artist_id=ar.id and lang<>'' group by 1 order by count(*) desc limit 1),'') from artist ar
		where exists(select 1 from song s where s.artist_id=ar.id and `+can(uid)+`)`)
	if err != nil {
		return nil, err
	}
	played := []about{}
	for _, a := range l {
		if score[a.id] > 0 {
			played = append(played, a)
		}
	}
	slices.SortFunc(played, func(a, b about) int { return cmp.Or(cmp.Compare(score[b.id], score[a.id]), cmp.Compare(a.id, b.id)) })
	near := func(a, b about) float64 {
		n := together[[2]int64{min(a.id, b.id), max(a.id, b.id)}] / (1 + min(score[a.id], score[b.id]))
		if a.genre != "" && a.genre == b.genre {
			n += 1.5
		}
		if a.lang != "" && a.lang == b.lang {
			n += .4
		}
		return n
	}
	// What was played since then does not count yet, or songs would come and go while somebody listens.
	type laterPlays struct{ song, plays, last int64 }
	later, err := list(s.r, func(r *sql.Rows, x *laterPlays) error { return r.Scan(&x.song, &x.plays, &x.last) },
		`select song_id,sum(at>=?2),coalesce(max(case when at<?2 then at end),0) from play where user_id=?1 and counted=1
		and song_id in (select song_id from play where user_id=?1 and counted=1 and at>=?2) group by 1`, uid, now)
	if err != nil {
		return nil, err
	}
	after := map[int64]laterPlays{}
	for _, x := range later {
		after[x.song] = x
	}
	used := map[int64]bool{}
	var out []mix
	size := min(10, max(4, len(played)/most))
	for range most {
		i := slices.IndexFunc(played, func(a about) bool { return !used[a.id] })
		if i < 0 {
			break
		}
		lead := played[i]
		group := []about{lead}
		used[lead.id] = true
		rest := slices.DeleteFunc(slices.Clone(played), func(a about) bool { return used[a.id] })
		slices.SortStableFunc(rest, func(a, b about) int { return cmp.Compare(near(lead, b), near(lead, a)) })
		for _, a := range rest[:min(len(rest), size-1)] {
			group, used[a.id] = append(group, a), true
		}
		// A few artists never played, of the same kind, bring something new.
		for _, a := range l {
			if len(group) < size+4 && !used[a.id] && score[a.id] == 0 && lead.genre != "" && a.genre == lead.genre && (a.lang == lead.lang || a.lang == "") {
				group, used[a.id] = append(group, a), true
			}
		}
		ids := make([]string, len(group))
		for i, a := range group {
			ids[i] = strconv.FormatInt(a.id, 10)
		}
		all, err := s.songs(uid, "s.artist_id in ("+strings.Join(ids, ",")+") and "+can(uid))
		if err != nil {
			return nil, err
		}
		r := rand.New(rand.NewPCG(uint64(uid), uint64(seed(uid, day, "mix"+strconv.Itoa(len(out))))))
		var known, back, fresh []Song
		at := time.UnixMilli(now)
		heard := map[int64]int{}
		for _, x := range shuffleTop(all, r) {
			n, last := x.Plays, x.Last
			if l, ok := after[x.ID]; ok {
				n, last = max(0, n-int(l.plays)), l.last
			}
			heard[x.ID] = n
			switch {
			case n == 0:
				x.Why = "New to you"
				if score[x.ArtistID] > 0 {
					x.Why = "You play " + x.Artist + ", but not this one yet"
				}
				fresh = append(fresh, x)
			case last < now-30*dayMs:
				x.Why = since(last, at)
				back = append(back, x)
			default:
				x.Why = times(n)
				known = append(known, x)
			}
		}
		// Weighted order: often-played songs first, but never the same order twice.
		weight := map[int64]float64{}
		for _, x := range known {
			weight[x.ID] = r.Float64() * float64(1+min(heard[x.ID], 20))
		}
		slices.SortFunc(known, func(a, b Song) int { return cmp.Compare(weight[b.ID], weight[a.ID]) })
		take := slices.Concat(spread(known, 30, mixEach), spread(back, 13, mixEach), spread(fresh, 7, 2))
		have := map[int64]bool{}
		for _, x := range take {
			have[x.ID] = true
		}
		for _, x := range slices.Concat(back, fresh, known) { // short of one kind: use the others
			if len(take) < 60 && !have[x.ID] {
				have[x.ID] = true
				take = append(take, x)
			}
		}
		take = spread(take, 50, mixEach)
		r.Shuffle(len(take), func(i, j int) { take[i], take[j] = take[j], take[i] })
		if take = spread(take, 50, mixEach); len(take) < mixLeast {
			continue
		}
		names := lead.name
		if len(group) > 2 {
			names += ", " + group[1].name + " and more"
		}
		out = append(out, mix{names, take})
	}
	return out, nil
}
