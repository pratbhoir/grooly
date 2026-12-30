package cast

import (
	"context"
	"crypto/rand"
	"crypto/tls"
	"encoding/json"
	"errors"
	"net"
	"sync"
	"time"
)

var (
	errClosed  = errors.New("CLOSED")
	errTimeout = errors.New("TIMEOUT")
)

// What a speaker says, as far as Grooly listens.
type reply struct {
	Type      string          `json:"type"`
	RequestID int             `json:"requestId"`
	Reason    string          `json:"reason"`
	Status    json.RawMessage `json:"status"`
}

type heard struct {
	message
	reply
}

// link is an open line to one speaker.
type link struct {
	c       net.Conn
	me      string
	write   sync.Mutex
	mu      sync.Mutex
	waiting map[int]chan reply
	last    int
	news    func(heard) // called one at a time, in the order things were said
	closed  chan struct{}
	once    sync.Once
}

func dial(ctx context.Context, addr string, news func(heard)) (*link, error) {
	// Speakers sign their own certificates, so there is nothing to check them against.
	// Nothing secret is sent to them.
	d := tls.Dialer{NetDialer: &net.Dialer{Timeout: 8 * time.Second}, Config: &tls.Config{InsecureSkipVerify: true}}
	c, err := d.DialContext(ctx, "tcp", addr)
	if err != nil {
		return nil, err
	}
	l := &link{c: c, me: "sender-" + rand.Text()[:10], waiting: map[int]chan reply{}, news: news, closed: make(chan struct{})}
	go l.listen()
	go l.beat()
	l.tell("receiver-0", connection, map[string]any{"type": "CONNECT", "origin": map[string]any{}})
	return l, nil
}

func (l *link) listen() {
	defer l.close()
	for {
		l.c.SetReadDeadline(time.Now().Add(16 * time.Second)) // silent for longer than three beats: it is gone
		m, err := read(l.c)
		if err != nil {
			return
		}
		var r reply
		if json.Unmarshal([]byte(m.text), &r) != nil {
			continue
		}
		if m.space == heartbeat {
			if r.Type == "PING" {
				l.tell(m.from, heartbeat, map[string]any{"type": "PONG"})
			}
			continue
		}
		l.news(heard{m, r})
		l.mu.Lock()
		w := l.waiting[r.RequestID]
		delete(l.waiting, r.RequestID)
		l.mu.Unlock()
		if w != nil {
			w <- r
		}
	}
}

func (l *link) beat() {
	t := time.NewTicker(5 * time.Second)
	defer t.Stop()
	for {
		select {
		case <-t.C:
			l.tell("receiver-0", heartbeat, map[string]any{"type": "PING"})
		case <-l.closed:
			return
		}
	}
}

func (l *link) tell(to, space string, body map[string]any) {
	text, err := json.Marshal(body)
	if err != nil {
		return
	}
	l.write.Lock()
	defer l.write.Unlock()
	l.c.SetWriteDeadline(time.Now().Add(5 * time.Second))
	if _, err := l.c.Write(message{l.me, to, space, string(text)}.encode()); err != nil {
		l.close()
	}
}

// ask sends a request and waits for its answer.
func (l *link) ask(to, space string, body map[string]any, patience time.Duration) (reply, error) {
	l.mu.Lock()
	l.last++
	id, w := l.last, make(chan reply, 1)
	l.waiting[id] = w
	l.mu.Unlock()
	body["requestId"] = id
	l.tell(to, space, body)
	t := time.NewTimer(patience)
	defer t.Stop()
	var err error
	select {
	case r := <-w:
		return r, nil
	case <-l.closed:
		err = errClosed
	case <-t.C:
		err = errTimeout
	}
	l.mu.Lock()
	delete(l.waiting, id)
	l.mu.Unlock()
	return reply{}, err
}

func (l *link) close() {
	l.once.Do(func() {
		close(l.closed)
		l.c.Close()
	})
}

func (l *link) open() bool {
	select {
	case <-l.closed:
		return false
	default:
		return true
	}
}
