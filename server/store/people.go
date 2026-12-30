package store

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

type User struct {
	ID      int64  `json:"id,string"`
	Name    string `json:"name"`
	Role    string `json:"role"` // owner, member, child, guest
	Created int64  `json:"created"`
	Closed  IDs    `json:"closed"` // folders this person may not use
}

// IDs are sent as text, because JavaScript cannot hold every whole number.
type IDs []int64

func (l IDs) MarshalJSON() ([]byte, error) {
	b := []byte{'['}
	for i, n := range l {
		if i > 0 {
			b = append(b, ',')
		}
		b = append(strconv.AppendInt(append(b, '"'), n, 10), '"')
	}
	return append(b, ']'), nil
}

func (l *IDs) UnmarshalJSON(b []byte) error {
	var t []string
	if err := json.Unmarshal(b, &t); err != nil {
		return err
	}
	*l = IDs{}
	for _, x := range t {
		n, err := strconv.ParseInt(x, 10, 64)
		if err != nil {
			return err
		}
		*l = append(*l, n)
	}
	return nil
}

var roles = []string{"owner", "member", "child", "guest"}

const rounds = 600_000 // advised for PBKDF2 with SHA-256

func hash(pass string) (string, error) {
	salt := make([]byte, 16)
	rand.Read(salt)
	k, err := pbkdf2.Key(sha256.New, pass, salt, rounds, 32)
	return fmt.Sprintf("pbkdf2$%d$%s$%s", rounds, base64.RawStdEncoding.EncodeToString(salt), base64.RawStdEncoding.EncodeToString(k)), err
}

func matches(pass, stored string) bool {
	p := strings.Split(stored, "$")
	if len(p) != 4 {
		return false
	}
	n, _ := strconv.Atoi(p[1])
	salt, _ := base64.RawStdEncoding.DecodeString(p[2])
	want, _ := base64.RawStdEncoding.DecodeString(p[3])
	k, err := pbkdf2.Key(sha256.New, pass, salt, max(n, 1), 32)
	return err == nil && len(want) == 32 && subtle.ConstantTimeCompare(k, want) == 1
}

func checkPass(p string) error {
	if n := utf8.RuneCountInString(p); n < 8 || n > 200 {
		return say(400, "Use at least 8 characters for the password.")
	}
	return nil
}

func (s *Store) HasOwner() (yes bool) {
	s.r.QueryRow("select exists(select 1 from user where role='owner')").Scan(&yes)
	return
}

func (s *Store) AddUser(name, pass, role string, first bool) (id int64, err error) {
	name = strings.TrimSpace(name)
	if n := utf8.RuneCountInString(name); n < 1 || n > 40 {
		return 0, say(400, "Write a name of up to 40 letters.")
	}
	if !slices.Contains(roles, role) {
		return 0, say(400, "Choose a role.")
	}
	if err = checkPass(pass); err != nil {
		return
	}
	h, err := hash(pass)
	if err != nil {
		return
	}
	id = newID()
	err = s.tx(func(tx *sql.Tx) error {
		var taken, owner bool
		if err := tx.QueryRow("select exists(select 1 from user where name=?),exists(select 1 from user where role='owner')", name).Scan(&taken, &owner); err != nil {
			return err
		}
		if first && owner { // two people opening the first page at once
			return say(409, "This server already has an owner. Sign in instead.")
		}
		if taken {
			return say(409, "Someone already uses this name.")
		}
		_, err := tx.Exec("insert into user(id,name,pass,role,created) values(?,?,?,?,?)", id, name, h, role, time.Now().UnixMilli())
		return err
	})
	return
}

func (s *Store) Users() ([]User, error) {
	l, err := list(s.r, func(r *sql.Rows, u *User) error { return r.Scan(&u.ID, &u.Name, &u.Role, &u.Created) }, "select id,name,role,created from user order by created")
	for i := range l {
		if err == nil {
			l[i].Closed, err = list(s.r, one[int64], "select folder_id from folder_hide where user_id=?", l[i].ID)
		}
	}
	return l, err
}

var nobody, _ = hash("nobody") // compared when the name is unknown, so timing tells nothing

func (s *Store) Check(name, pass string) (u User, err error) {
	var h string
	err = s.r.QueryRow("select id,name,role,created,pass from user where name=?", strings.TrimSpace(name)).Scan(&u.ID, &u.Name, &u.Role, &u.Created, &h)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return
	}
	if err != nil {
		h = nobody
	}
	if ok := matches(pass, h); err != nil || !ok {
		return User{}, say(401, "The name or password is not right.")
	}
	return u, nil
}

// EditUser changes a role and the folders closed to a person.
func (s *Store) EditUser(id int64, role string, closed []int64) error {
	if !slices.Contains(roles, role) {
		return say(400, "Choose a role.")
	}
	defer s.auto.clear()
	return s.tx(func(tx *sql.Tx) error {
		if role != "owner" {
			if err := otherOwner(tx, id); err != nil {
				return err
			}
		} else {
			closed = nil
		}
		if _, err := tx.Exec("update user set role=? where id=?", role, id); err != nil {
			return err
		}
		if _, err := tx.Exec("delete from folder_hide where user_id=?", id); err != nil {
			return err
		}
		for _, f := range closed {
			if _, err := tx.Exec("insert or ignore into folder_hide(user_id,folder_id) select ?,id from folder where id=?", id, f); err != nil {
				return err
			}
		}
		return nil
	})
}

func otherOwner(tx *sql.Tx, id int64) error {
	var ok bool
	if err := tx.QueryRow("select exists(select 1 from user where role='owner' and id<>?)", id).Scan(&ok); err != nil {
		return err
	}
	if !ok {
		return say(409, "The server needs at least one owner. Make someone else an owner first.")
	}
	return nil
}

func (s *Store) RemoveUser(id int64) error {
	return s.tx(func(tx *sql.Tx) error {
		if err := otherOwner(tx, id); err != nil {
			return err
		}
		_, err := tx.Exec("delete from user where id=?", id)
		return err
	})
}

// SetPass changes a password and signs out every other device.
func (s *Store) SetPass(id int64, pass, keep string) error {
	if err := checkPass(pass); err != nil {
		return err
	}
	h, err := hash(pass)
	if err != nil {
		return err
	}
	return s.tx(func(tx *sql.Tx) error {
		if _, err := tx.Exec("update user set pass=? where id=?", h, id); err != nil {
			return err
		}
		_, err := tx.Exec("delete from session where user_id=? and token<>?", id, tokenKey(keep))
		return err
	})
}

// ---------- Signed-in devices. Only a hash of each token is kept.

const stay = 90 * 24 * time.Hour

func tokenKey(t string) string {
	h := sha256.Sum256([]byte(t))
	return base64.RawURLEncoding.EncodeToString(h[:])
}

func (s *Store) SignIn(user int64, device string) (string, error) {
	t, now := rand.Text()+rand.Text(), time.Now().UnixMilli()
	if r := []rune(device); len(r) > 80 {
		device = string(r[:80])
	}
	if _, err := s.w.Exec("delete from session where seen<?", now-stay.Milliseconds()); err != nil {
		return "", err
	}
	_, err := s.w.Exec("insert into session(token,user_id,device,created,seen) values(?,?,?,?,?)", tokenKey(t), user, device, now, now)
	return t, err
}

func (s *Store) Who(token string) (u User, device string, err error) {
	if token == "" {
		return u, "", say(401, "Please sign in.")
	}
	var seen int64
	now := time.Now().UnixMilli()
	err = s.r.QueryRow("select u.id,u.name,u.role,u.created,x.device,x.seen from session x join user u on u.id=x.user_id where x.token=? and x.seen>=?", tokenKey(token), now-stay.Milliseconds()).
		Scan(&u.ID, &u.Name, &u.Role, &u.Created, &device, &seen)
	if errors.Is(err, sql.ErrNoRows) {
		return u, "", say(401, "Please sign in.")
	}
	if err == nil && now-seen > time.Hour.Milliseconds() {
		s.w.Exec("update session set seen=? where token=?", now, tokenKey(token))
	}
	return
}

func (s *Store) SignOut(token string) error {
	_, err := s.w.Exec("delete from session where token=?", tokenKey(token))
	return err
}

type Device struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Seen int64  `json:"seen"`
	This bool   `json:"this"`
}

func (s *Store) Devices(uid int64, token string) ([]Device, error) {
	return list(s.r, func(r *sql.Rows, d *Device) error {
		var k string
		err := r.Scan(&k, &d.Name, &d.Seen)
		d.ID, d.This = k[:min(16, len(k))], k == tokenKey(token)
		return err
	}, "select token,device,seen from session where user_id=? order by seen desc,rowid desc", uid)
}

func (s *Store) SignOutDevice(uid int64, id string) error {
	if len(id) != 16 {
		return say(400, "This device is not known.")
	}
	_, err := s.w.Exec("delete from session where user_id=? and substr(token,1,16)=?", uid, id)
	return err
}
