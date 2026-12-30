package api

import (
	"cmp"
	"crypto/rand"
	"fmt"
	"net"
	"net/url"
	"os"
	"slices"
	"strings"
	"sync"
	"time"

	"rsc.io/qr"
)

// A code shown on one screen signs in one phone, once, within a few minutes.
const pairFor = 5 * time.Minute

type pairs struct {
	sync.Mutex
	l map[string]pair
}
type pair struct {
	token string // the sign-in that showed the code; signing out there ends the code too
	until time.Time
}

func (p *pairs) add(token string) string {
	p.Lock()
	defer p.Unlock()
	now := time.Now()
	for k, x := range p.l { // a newer code replaces the one before
		if x.token == token || now.After(x.until) {
			delete(p.l, k)
		}
	}
	if p.l == nil {
		p.l = map[string]pair{}
	}
	code := rand.Text()[:16]
	p.l[code] = pair{token, now.Add(pairFor)}
	return code
}

func (p *pairs) use(code string) (string, bool) {
	p.Lock()
	defer p.Unlock()
	x, ok := p.l[code]
	delete(p.l, code)
	return x.token, ok && time.Now().Before(x.until)
}

type spot struct {
	Address string `json:"address"`
	Size    int    `json:"size"` // squares on each side
	QR      string `json:"qr"`   // an SVG path
}

func (s *Server) pairing(open, user route) {
	user("POST /api/v1/pair", func(a *ask) (any, error) {
		var b struct{ Address string } // as the browser sees it
		if err := a.body(&b); err != nil {
			return nil, err
		}
		u, err := url.Parse(b.Address)
		if err != nil || u.Host == "" || u.Scheme != "http" && u.Scheme != "https" || len(b.Address) > 300 {
			return nil, bad(400, "Grooly did not understand this request.")
		}
		ways := reach(u, os.Getenv("GROOLY_URL"), os.Getenv("GROOLY_CONTAINER") != "")
		if len(ways) == 0 {
			return nil, bad(409, "Open Grooly at this computer's network address, such as http://192.168.1.20:1971, and show the code there. The phone cannot use “localhost”.")
		}
		code := s.pairs.add(a.token)
		l := []spot{}
		for _, at := range ways {
			c, err := qr.Encode(at+" "+code, qr.M)
			if err != nil {
				return nil, err
			}
			var p strings.Builder
			for y := range c.Size {
				for x := range c.Size {
					if c.Black(x, y) {
						fmt.Fprintf(&p, "M%d %dh1v1h-1z", x, y)
					}
				}
			}
			l = append(l, spot{at, c.Size, p.String()})
		}
		return m{"addresses": l, "seconds": int(pairFor.Seconds())}, nil
	})
	open("POST /api/v1/pair/use", func(a *ask) (any, error) {
		var b struct{ Code string }
		if err := a.body(&b); err != nil {
			return nil, err
		}
		key := "code " + address(a.Request)
		if s.tries.wait(key) > 0 {
			return nil, bad(429, "Too many tries. Wait a little and try again.")
		}
		gone := bad(403, "This code has been used or is too old. Show a new one.")
		t, ok := s.pairs.use(strings.TrimSpace(b.Code))
		if !ok {
			s.tries.failed(10, key)
			return nil, gone
		}
		u, _, err := s.db.Who(t)
		if err != nil {
			return nil, gone
		}
		s.tries.ok(key)
		return s.enter(a, u)
	})
}

// reach lists the addresses a phone may use. "localhost" only means something on this computer,
// so it is replaced by the address the owner set, or else by the computer's addresses on the home
// network, the likeliest first. In a container those lead nowhere, so there are none.
func reach(u *url.URL, set string, container bool) []string {
	h := u.Hostname()
	if ip := net.ParseIP(h); h != "localhost" && !strings.HasSuffix(h, ".localhost") && (ip == nil || !ip.IsLoopback()) {
		return []string{u.Scheme + "://" + u.Host}
	}
	if set != "" {
		return []string{strings.TrimRight(set, "/")}
	}
	if container {
		return nil
	}
	main := ""
	if c, err := net.Dial("udp4", "192.0.2.1:9"); err == nil { // sends nothing, only asks which way out is used
		main, _, _ = net.SplitHostPort(c.LocalAddr().String())
		c.Close()
	}
	var l []string
	all, _ := net.InterfaceAddrs()
	for _, x := range all {
		if n, ok := x.(*net.IPNet); ok && n.IP.To4() != nil && n.IP.IsPrivate() {
			l = append(l, n.IP.String())
		}
	}
	slices.SortStableFunc(l, func(a, b string) int { return cmp.Compare(b2i(b == main), b2i(a == main)) })
	for i, x := range l {
		if p := u.Port(); p != "" {
			x += ":" + p
		}
		l[i] = u.Scheme + "://" + x
	}
	if len(l) == 0 {
		return []string{u.Scheme + "://" + u.Host}
	}
	return l
}

func b2i(b bool) int {
	if b {
		return 1
	}
	return 0
}
