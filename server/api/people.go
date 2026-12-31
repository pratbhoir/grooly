package api

import (
	"net/http"
	"strings"
	"time"

	"grooly/store"
)

type route = func(string, func(*ask) (any, error))

// device turns a browser's long description into something a person recognises.
func device(ua string) string {
	if strings.HasPrefix(ua, "Grooly/") {
		return "Grooly app on Android"
	}
	pick := func(l ...string) string {
		for i := 0; i+1 < len(l); i += 2 {
			if strings.Contains(ua, l[i]) {
				return l[i+1]
			}
		}
		return ""
	}
	b := pick("Edg", "Edge", "OPR", "Opera", "Firefox", "Firefox", "Chrome", "Chrome", "Safari", "Safari")
	o := pick("Android", "Android", "iPhone", "iPhone", "iPad", "iPad", "Windows", "Windows", "Mac OS", "Mac", "Linux", "Linux")
	if b == "" || o == "" {
		return "Browser"
	}
	return b + " on " + o
}

func (s *Server) enter(a *ask, u store.User) (any, error) {
	t, err := s.db.SignIn(u.ID, device(a.UserAgent()))
	if err != nil {
		return nil, err
	}
	a.setCookie(t, 90*24*3600)
	return m{"user": u, "token": t}, nil // the phone app keeps the token itself
}

func (a *ask) setCookie(v string, age int) {
	http.SetCookie(a.w, &http.Cookie{Name: cookie, Value: v, Path: "/", MaxAge: age, HttpOnly: true, SameSite: http.SameSiteLaxMode,
		Secure: a.TLS != nil || a.Header.Get("X-Forwarded-Proto") == "https"})
}

func (s *Server) people(open, user, member, owner route) {
	open("GET /api/v1/hello", func(a *ask) (any, error) {
		v := m{"app": "Grooly", "version": Version, "setup": !s.db.HasOwner(), "code": !here(a.Request), "user": nil, "id": s.db.Setting("id")}
		if u, _, err := s.db.Who(a.token); err == nil {
			v["user"] = u
			v["first"] = u.Role == "owner" && s.firstRun()
		}
		return v, nil
	})
	open("POST /api/v1/setup", func(a *ask) (any, error) {
		var b struct{ Name, Password, Code string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if s.db.HasOwner() {
			return nil, bad(409, "This server already has an owner. Sign in instead.")
		}
		if !here(a.Request) {
			if s.tries.wait("setup") > 0 {
				return nil, bad(429, "Too many tries. Wait a little and try again.")
			}
			if !strings.EqualFold(strings.TrimSpace(b.Code), s.SetupCode) {
				s.tries.failed(5, "setup")
				return nil, bad(403, "The setup code is not right. The server shows it in its window or log.")
			}
		}
		id, err := s.db.AddUser(b.Name, b.Password, "owner", true)
		if err != nil {
			return nil, err
		}
		// On from the start, on new servers only: an update never switches them on. The next page shows both.
		for _, k := range []string{"firstRun", "linkSongs", "download"} {
			if err := s.db.Set(k, "1"); err != nil {
				return nil, err
			}
		}
		return s.enter(a, store.User{ID: id, Name: strings.TrimSpace(b.Name), Role: "owner", Created: time.Now().UnixMilli()})
	})
	open("POST /api/v1/signin", func(a *ask) (any, error) {
		var b struct{ Name, Password string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		if len(b.Password) > 1000 {
			return nil, bad(401, "The name or password is not right.")
		}
		ip, pair := "ip "+address(a.Request), "pair "+address(a.Request)+" "+strings.ToLower(strings.TrimSpace(b.Name))
		if s.tries.wait(ip, pair) > 0 {
			return nil, bad(429, "Too many tries. Wait a little and try again.")
		}
		s.hashing <- struct{}{} // checking a password is slow on purpose, so only two at once
		u, err := s.db.Check(b.Name, b.Password)
		<-s.hashing
		if err != nil {
			s.tries.failed(5, pair)
			s.tries.failed(30, ip)
			return nil, err
		}
		s.tries.ok(pair)
		return s.enter(a, u)
	})
	user("POST /api/v1/signout", func(a *ask) (any, error) {
		a.setCookie("", -1)
		s.casting.signedOut(a.token)
		return m{}, s.db.SignOut(a.token)
	})
	s.pairing(open, user)
	user("GET /api/v1/devices", func(a *ask) (any, error) { return s.db.Devices(a.user.ID, a.token) })
	user("DELETE /api/v1/devices/{id}", func(a *ask) (any, error) { return m{}, s.db.SignOutDevice(a.user.ID, a.PathValue("id")) })
	member("POST /api/v1/password", func(a *ask) (any, error) {
		var b struct{ Old, New string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		key := "old " + a.user.Name
		if s.tries.wait(key) > 0 {
			return nil, bad(429, "Too many tries. Wait a little and try again.")
		}
		if _, err := s.db.Check(a.user.Name, b.Old); err != nil {
			s.tries.failed(5, key)
			return nil, bad(403, "The old password is not right.")
		}
		return m{}, s.db.SetPass(a.user.ID, b.New, a.token)
	})

	owner("GET /api/v1/users", func(a *ask) (any, error) { return s.db.Users() })
	owner("POST /api/v1/users", func(a *ask) (any, error) {
		var b struct{ Name, Password, Role string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		_, err := s.db.AddUser(b.Name, b.Password, b.Role, false)
		return m{}, err
	})
	owner("PUT /api/v1/users/{id}", func(a *ask) (any, error) {
		var b struct {
			Role   string
			Closed []string
		}
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.EditUser(a.id("id"), b.Role, ids(b.Closed))
	})
	owner("POST /api/v1/users/{id}/password", func(a *ask) (any, error) {
		var b struct{ New string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		return m{}, s.db.SetPass(a.id("id"), b.New, "")
	})
	owner("DELETE /api/v1/users/{id}", func(a *ask) (any, error) { return m{}, s.db.RemoveUser(a.id("id")) })
}
