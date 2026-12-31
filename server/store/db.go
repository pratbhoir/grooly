// Package store holds everything Grooly remembers. All database code lives here,
// so another database could be added without touching the rest.
package store

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"net/url"
	"os"
	"path/filepath"

	_ "modernc.org/sqlite"
)

// Store has one connection for writing and several for reading, so browsing
// carries on while a scan is saving.
type Store struct {
	w, r *sql.DB
	auto autoCache
}

// Said is a problem that can be shown to the person as it is.
type Said struct {
	Code int
	Text string
}

func (e Said) Error() string { return e.Text }

func say(code int, f string, a ...any) error { return Said{code, fmt.Sprintf(f, a...)} }

// Each entry runs once, in order. Never change one that has been released: add another.
var steps = []string{`
create table artist(id integer primary key, key text not null unique, name text not null);
create table album(id integer primary key, key text not null unique, name text not null,
  artist_id integer references artist(id), year int not null default 0);
create table song(id integer primary key, title text not null, artist text not null, artist_id int not null references artist(id),
  album_id int not null references album(id), disc int not null, no int not null, ms int not null, added int not null,
  genre text not null default '', genre_src text not null default '', lang text not null default '', lang_src text not null default '');
create table song_artist(song_id int not null references song(id) on delete cascade, artist_id int not null references artist(id),
  primary key(song_id, artist_id)) without rowid;
create table folder(id integer primary key, path text not null unique, lang text not null default '', scanned int not null default 0);
create table file(id integer primary key, song_id int not null references song(id), folder_id int not null, path text not null unique,
  dir text not null, size int not null, mtime int not null, kbps int not null, format text not null,
  audio text not null, missing int not null default 0);
create index song_album on song(album_id, disc, no);
create index song_by on song_artist(artist_id);
create index song_added on song(added);
create index song_genre on song(genre);
create index album_name on album(name collate nocase, id);
create index album_artist on album(artist_id);
create index file_song on file(song_id);
create index file_audio on file(audio);
create index file_dir on file(dir);
create virtual table find using fts5(title, artist, album, tokenize="unicode61 remove_diacritics 2 categories 'L* N* M* Co'", prefix='2 3');
create virtual table findwords using fts5vocab(find, row);
create table word(id integer primary key, w text not null unique, uses int not null);

create table user(id integer primary key, name text not null unique collate nocase, pass text not null, role text not null, created int not null);
create table session(token text primary key, user_id int not null references user(id) on delete cascade, device text not null, created int not null, seen int not null);
create table folder_hide(user_id int not null references user(id) on delete cascade, folder_id int not null, primary key(user_id, folder_id)) without rowid;
create table setting(key text primary key, value text not null);

create table play(id integer primary key, user_id int not null references user(id) on delete cascade, song_id int not null references song(id),
  at int not null, ms int not null, counted int not null, device text not null);
create index play_user on play(user_id, at);
create table user_song(user_id int not null references user(id) on delete cascade, song_id int not null references song(id),
  plays int not null default 0, last int not null default 0, liked int not null default 0, primary key(user_id, song_id)) without rowid;
create table user_album(user_id int not null references user(id) on delete cascade, album_id int not null references album(id), liked int not null, primary key(user_id, album_id)) without rowid;

create table playlist(id integer primary key, user_id int not null references user(id) on delete cascade, name text not null, created int not null, updated int not null);
create table playlist_item(id integer primary key, playlist_id int not null references playlist(id) on delete cascade, pos int not null,
  song_id int references song(id), title text not null default '', artist text not null default '', ms int not null default 0);
create index playlist_items on playlist_item(playlist_id, pos);

create table request(id integer primary key, user_id int not null references user(id) on delete cascade, name text not null, source text not null,
  link text not null, state text not null, reason text not null default '', playlist_id int references playlist(id) on delete set null, auto int not null default 0, created int not null, updated int not null);
create table request_song(id integer primary key, request_id int not null references request(id) on delete cascade, pos int not null,
  title text not null, artist text not null, ms int not null, song_id int references song(id));
create index request_songs on request_song(request_id, pos);
create table lyric(song_id int primary key references song(id) on delete cascade, body text not null, source text not null, at int not null);
`,
	"alter table playlist add column pinned int not null default 0", `
create table art(album_id integer primary key references album(id), source text not null, body blob not null, at int not null);
create table album_join(from_id integer primary key references album(id), to_id int not null references album(id));
create table album_move(song_id integer primary key references song(id) on delete cascade, from_id int not null references album(id), to_id int not null references album(id));
create index album_moved on album_move(from_id);
create table album_apart(a_id int not null references album(id), b_id int not null references album(id), primary key(a_id, b_id)) without rowid;
`, `
alter table file add column gain real;
alter table file add column album_gain real;
alter table file add column peak real not null default 0;
alter table file add column head int not null default 0;
alter table file add column tail int not null default 0;
alter table file add column level int not null default 0;
create index file_level on file(level) where missing=0;
`,
	// What the tags say is kept apart from what is shown, so joining and renaming artists can be undone.
	`
alter table song add column own_id int not null default 0;
alter table song add column own_artist text not null default '';
update song set own_id=artist_id,own_artist=artist;
alter table album add column own_id int not null default 0;
update album set own_id=coalesce(artist_id,0);
alter table artist add column own text not null default '';
create index artist_renamed on artist(id) where own<>'';
create index song_own on song(own_id);
create index album_own on album(own_id);
create table credit(song_id int not null references song(id) on delete cascade, artist_id int not null references artist(id), primary key(song_id, artist_id)) without rowid;
insert into credit select song_id,artist_id from song_artist;
create index credit_by on credit(artist_id);
create table artist_join(from_id integer primary key references artist(id), to_id int not null references artist(id));
create table artist_apart(a_id int not null references artist(id), b_id int not null references artist(id), primary key(a_id, b_id)) without rowid;
create table artist_art(artist_id integer primary key references artist(id), source text not null, body blob not null, credit text not null default '', link text not null default '', at int not null);
create table user_artist(user_id int not null references user(id) on delete cascade, artist_id int not null references artist(id), liked int not null, primary key(user_id, artist_id)) without rowid;
`,
	// Words found before are looked up once more, for times and English letters they may lack.
	`
alter table lyric add column english text not null default '';
alter table lyric add column music int not null default 0;
update lyric set at=0;
`,
	// What the files say and what people typed are kept apart, so names can be tidied and put back.
	// A library that is already here is asked before its names are changed.
	`
create table song_file(song_id int primary key references song(id) on delete cascade, data text not null);
create table song_edit(song_id int primary key references song(id) on delete cascade, data text not null);
create table change(id integer primary key, at int not null, kind text not null, label text not null, songs int not null, data text not null);
insert or ignore into setting(key,value) select 'tidy', case when exists(select 1 from song) then 'ask' else 'on' end;
`,
	// What outside services say about songs, until it is taken or passed over.
	`create table match(song_id int primary key references song(id) on delete cascade, state text not null, replace int not null default 0, at int not null, data text not null);
create index match_state on match(state);`,
	// What the owner does not want to go through: where a passed match stood, problems that do not matter, folders not looked up.
	`alter table match add column was text not null default '';
create table ignored(song_id int not null references song(id) on delete cascade, kind text not null, primary key(song_id, kind)) without rowid;
create table quiet_folder(path text primary key) without rowid;`}

func Open(path string) (*Store, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	dsn := "file:" + (&url.URL{Path: filepath.ToSlash(path)}).EscapedPath() +
		"?_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=cache_size(-16000)"
	w, err := sql.Open("sqlite", dsn+"&_txlock=immediate")
	if err != nil {
		return nil, err
	}
	w.SetMaxOpenConns(1)
	s := &Store{w: w}
	if err = s.upgrade(); err != nil {
		w.Close()
		return nil, err
	}
	if s.r, err = sql.Open("sqlite", dsn+"&_pragma=query_only(1)"); err != nil {
		w.Close()
		return nil, err
	}
	s.r.SetMaxOpenConns(8)
	s.r.SetMaxIdleConns(8)
	return s, nil
}

func (s *Store) upgrade() error {
	var at int
	if err := s.w.QueryRow("pragma user_version").Scan(&at); err != nil {
		return err
	}
	if at > len(steps) {
		return fmt.Errorf("this library was made by a newer Grooly; please update the server")
	}
	for ; at < len(steps); at++ {
		if err := s.tx(func(tx *sql.Tx) error {
			if _, err := tx.Exec(steps[at]); err != nil {
				return err
			}
			_, err := tx.Exec(fmt.Sprintf("pragma user_version=%d", at+1))
			return err
		}); err != nil {
			return fmt.Errorf("updating the library: %w", err)
		}
	}
	for _, q := range []string{downloads, requestExtras, requestGone, savings, homeExtras} {
		if _, err := s.w.Exec(q); err != nil {
			return fmt.Errorf("updating the library: %w", err)
		}
	}
	return nil
}

func (s *Store) Close() { s.r.Close(); s.w.Close() }

// Backup writes a complete copy while the server keeps running.
func (s *Store) Backup(to string) error { _, err := s.w.Exec("vacuum into ?", to); return err }

func (s *Store) tx(f func(*sql.Tx) error) error {
	tx, err := s.w.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err = f(tx); err != nil {
		return err
	}
	return tx.Commit()
}

func newID() int64 { return rand.Int64N(1<<53-1) + 1 } // safe in JavaScript too

// list reads every row with one function, so no caller can forget to close or check.
func list[T any](db interface {
	Query(string, ...any) (*sql.Rows, error)
}, scan func(*sql.Rows, *T) error, q string, args ...any) ([]T, error) {
	rows, err := db.Query(q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	l := []T{}
	for rows.Next() {
		var x T
		if err := scan(rows, &x); err != nil {
			return nil, err
		}
		l = append(l, x)
	}
	return l, rows.Err()
}

func one[T any](r *sql.Rows, x *T) error { return r.Scan(x) }

// Setting returns "" when it was never set.
func (s *Store) Setting(k string) (v string) {
	s.r.QueryRow("select value from setting where key=?", k).Scan(&v)
	return
}

func (s *Store) Set(k, v string) error {
	_, err := s.w.Exec("insert into setting(key,value) values(?,?) on conflict(key) do update set value=excluded.value", k, v)
	return err
}
