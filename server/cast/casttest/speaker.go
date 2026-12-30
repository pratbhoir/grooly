// Package casttest is a pretend Google Cast speaker for tests. It reads and writes the protocol
// by itself, so it does not share mistakes with the code it tries.
package casttest

import (
	"crypto/tls"
	"encoding/binary"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
)

const (
	connection = "urn:x-cast:com.google.cast.tp.connection"
	heartbeat  = "urn:x-cast:com.google.cast.tp.heartbeat"
	receiver   = "urn:x-cast:com.google.cast.receiver"
	media      = "urn:x-cast:com.google.cast.media"
)

// Load is one song the speaker was sent.
type Load struct {
	URL, Type, Title, Cover string
	At                      float64
	Autoplay                bool
}

// Speaker is the pretend device.
type Speaker struct {
	Addr string

	mu     sync.Mutex
	conns  []net.Conn
	app    bool
	song   int
	state  string
	at     float64
	volume float64
	loads  []Load
	said   []string
	refuse int
	ln     net.Listener
}

// New starts a speaker on this computer.
func New(t *testing.T) *Speaker {
	h := httptest.NewTLSServer(http.NotFoundHandler()) // only for its certificate
	cert := h.TLS.Certificates
	h.Close()
	ln, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: cert})
	if err != nil {
		t.Fatal(err)
	}
	s := &Speaker{Addr: ln.Addr().String(), state: "IDLE", volume: 0.5, ln: ln}
	t.Cleanup(func() { ln.Close(); s.Drop() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			s.mu.Lock()
			s.conns = append(s.conns, c)
			s.mu.Unlock()
			go s.serve(c)
		}
	}()
	return s
}

// Loads are the songs sent so far.
func (s *Speaker) Loads() []Load {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]Load(nil), s.loads...)
}

// Said are the commands received, oldest first.
func (s *Speaker) Said() []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]string(nil), s.said...)
}

// Now tells what the speaker does.
func (s *Speaker) Now() (state string, at, volume float64, app bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.state, s.at, s.volume, s.app
}

// Finish ends the song, as when it has played to its end.
func (s *Speaker) Finish() { s.idle("FINISHED") }

// Fail gives up on the song.
func (s *Speaker) Fail() { s.idle("ERROR") }

func (s *Speaker) idle(why string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.state = "IDLE"
	s.all(media, map[string]any{"type": "MEDIA_STATUS", "requestId": 0,
		"status": []any{map[string]any{"mediaSessionId": s.song, "playerState": "IDLE", "idleReason": why}}})
}

// Refuse makes the next n songs fail to load.
func (s *Speaker) Refuse(n int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.refuse = n
}

// Drop cuts every line, as Wi-Fi does.
func (s *Speaker) Drop() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, c := range s.conns {
		c.Close()
	}
	s.conns = nil
}

// Elsewhere is another app taking over the speaker.
func (s *Speaker) Elsewhere() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.app, s.state = false, "IDLE"
	s.all(receiver, s.status(0))
}

func (s *Speaker) status(id int) map[string]any {
	apps := []any{}
	if s.app {
		apps = append(apps, map[string]any{"appId": "CC1AD845", "sessionId": "session", "transportId": "web"})
	}
	return map[string]any{"type": "RECEIVER_STATUS", "requestId": id,
		"status": map[string]any{"applications": apps, "volume": map[string]any{"level": s.volume, "controlType": "attenuation"}}}
}

func (s *Speaker) songStatus(id int) map[string]any {
	l := []any{}
	if s.song > 0 {
		l = append(l, map[string]any{"mediaSessionId": s.song, "playerState": s.state, "currentTime": s.at})
	}
	return map[string]any{"type": "MEDIA_STATUS", "requestId": id, "status": l}
}

// all writes to every line. The speaker is locked.
func (s *Speaker) all(space string, body map[string]any) {
	from := "receiver-0"
	if space == media {
		from = "web"
	}
	for _, c := range s.conns {
		write(c, from, "*", space, body)
	}
}

func (s *Speaker) serve(c net.Conn) {
	for {
		from, to, space, text, err := read(c)
		if err != nil {
			return
		}
		var q struct {
			Type        string
			RequestID   int `json:"requestId"`
			CurrentTime float64
			Autoplay    bool
			Volume      struct{ Level float64 }
			Media       struct {
				ContentID, ContentType string
				Metadata               struct {
					Title  string
					Images []struct{ URL string }
				}
			}
		}
		json.Unmarshal([]byte(text), &q)
		s.mu.Lock()
		reply := func(body map[string]any) { write(c, to, from, space, body) }
		switch {
		case space == heartbeat && q.Type == "PING":
			reply(map[string]any{"type": "PONG"})
		case space == connection || space == heartbeat:
		case space == receiver:
			s.said = append(s.said, q.Type)
			switch q.Type {
			case "LAUNCH":
				s.app = true
			case "STOP":
				s.app, s.state = false, "IDLE"
			case "SET_VOLUME":
				s.volume = q.Volume.Level
			}
			reply(s.status(q.RequestID))
		case space == media:
			s.said = append(s.said, q.Type)
			switch q.Type {
			case "LOAD":
				cover := ""
				if len(q.Media.Metadata.Images) > 0 {
					cover = q.Media.Metadata.Images[0].URL
				}
				s.loads = append(s.loads, Load{q.Media.ContentID, q.Media.ContentType, q.Media.Metadata.Title, cover, q.CurrentTime, q.Autoplay})
				if s.refuse > 0 {
					s.refuse--
					reply(map[string]any{"type": "LOAD_FAILED", "requestId": q.RequestID})
					s.mu.Unlock()
					continue
				}
				s.song++
				s.at, s.state = q.CurrentTime, "PAUSED"
				if q.Autoplay {
					s.state = "PLAYING"
				}
			case "PLAY":
				s.state = "PLAYING"
			case "PAUSE":
				s.state = "PAUSED"
			case "SEEK":
				s.at = q.CurrentTime
			case "STOP":
				s.state = "IDLE"
			}
			reply(s.songStatus(q.RequestID))
		}
		s.mu.Unlock()
	}
}

func write(w io.Writer, from, to, space string, body map[string]any) {
	text, _ := json.Marshal(body)
	b := []byte{0x08, 0x00}
	field := func(key byte, v string) {
		b = append(b, key)
		b = binary.AppendUvarint(b, uint64(len(v)))
		b = append(b, v...)
	}
	field(0x12, from)
	field(0x1a, to)
	field(0x22, space)
	b = append(b, 0x28, 0x00)
	field(0x32, string(text))
	w.Write(append(binary.BigEndian.AppendUint32(nil, uint32(len(b))), b...))
}

func read(r io.Reader) (from, to, space, text string, err error) {
	var size [4]byte
	if _, err = io.ReadFull(r, size[:]); err != nil {
		return
	}
	b := make([]byte, min(binary.BigEndian.Uint32(size[:]), 1<<20))
	if _, err = io.ReadFull(r, b); err != nil {
		return
	}
	for len(b) > 1 {
		key := b[0]
		v, n := binary.Uvarint(b[1:])
		if n <= 0 {
			return from, to, space, text, io.ErrUnexpectedEOF
		}
		b = b[1+n:]
		if key&7 != 2 {
			continue
		}
		if v > uint64(len(b)) {
			return from, to, space, text, io.ErrUnexpectedEOF
		}
		word := string(b[:v])
		b = b[v:]
		switch key {
		case 0x12:
			from = word
		case 0x1a:
			to = word
		case 0x22:
			space = word
		case 0x32:
			text = word
		}
	}
	return
}
