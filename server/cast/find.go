package cast

import (
	"context"
	"encoding/binary"
	"net"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Speaker is a device that plays what it is sent.
type Speaker struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Model string `json:"model"`
	Kind  string `json:"kind"` // speaker, tv or group
	Host  string `json:"host"`
	Port  int    `json:"port"`
}

// Addr is where to reach it.
func (s Speaker) Addr() string { return net.JoinHostPort(s.Host, strconv.Itoa(s.Port)) }

const service = "_googlecast._tcp.local."

// Find asks the network which speakers there are, and listens for answers for as long as ctx lasts.
// It asks from a port of its own, so answers come straight back and nothing else using
// multicast DNS on this computer is in the way.
func Find(ctx context.Context) []Speaker {
	var mu sync.Mutex
	found := map[string]Speaker{}
	var wg sync.WaitGroup
	for _, from := range addresses() {
		c, err := net.ListenUDP("udp4", &net.UDPAddr{IP: from})
		if err != nil {
			continue
		}
		wg.Go(func() {
			stop := context.AfterFunc(ctx, func() { c.Close() })
			defer stop()
			defer c.Close()
			to := &net.UDPAddr{IP: net.IPv4(224, 0, 0, 251), Port: 5353}
			go func() {
				for range 3 { // packets get lost on Wi-Fi
					c.WriteToUDP(question(), to)
					select {
					case <-ctx.Done():
						return
					case <-time.After(700 * time.Millisecond):
					}
				}
			}()
			b := make([]byte, 9000)
			for {
				n, src, err := c.ReadFromUDP(b)
				if err != nil {
					return
				}
				for _, s := range answers(b[:n], src.IP) {
					mu.Lock()
					found[s.ID] = s
					mu.Unlock()
				}
			}
		})
	}
	wg.Wait()
	var l []Speaker
	for _, s := range found {
		l = append(l, s)
	}
	slices.SortFunc(l, func(a, b Speaker) int { return strings.Compare(strings.ToLower(a.Name), strings.ToLower(b.Name)) })
	return l
}

// addresses are this computer's addresses on home networks.
func addresses() (l []net.IP) {
	all, _ := net.Interfaces()
	for _, i := range all {
		if i.Flags&net.FlagUp == 0 || i.Flags&net.FlagMulticast == 0 || i.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			if n, ok := a.(*net.IPNet); ok && n.IP.To4() != nil && n.IP.IsPrivate() {
				l = append(l, n.IP.To4())
			}
		}
	}
	return l
}

func question() []byte {
	b := []byte{0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, part := range strings.Split(strings.TrimSuffix(service, "."), ".") {
		b = append(append(b, byte(len(part))), part...)
	}
	return append(b, 0, 0, 12, 0x80, 1) // a pointer record, answer to me alone
}

// name reads a DNS name at i, following the pointers that save space, and returns what comes after it.
func name(b []byte, i int) (string, int, bool) {
	var out strings.Builder
	end := 0
	for hops := 0; hops < 32 && i < len(b); {
		n := int(b[i])
		switch {
		case n == 0:
			if end == 0 {
				end = i + 1
			}
			return out.String(), end, true
		case n&0xc0 == 0xc0:
			if i+1 >= len(b) {
				return "", 0, false
			}
			if end == 0 {
				end = i + 2
			}
			i, hops = (n&0x3f)<<8|int(b[i+1]), hops+1
		case n&0xc0 != 0 || i+1+n > len(b) || out.Len() > 255:
			return "", 0, false
		default:
			out.Write(b[i+1 : i+1+n])
			out.WriteByte('.')
			i += 1 + n
		}
	}
	return "", 0, false
}

// answers reads the speakers out of one reply. Anything on the network can send one, so
// nothing in it is trusted to be well formed, and only home network addresses are taken.
func answers(b []byte, from net.IP) []Speaker {
	if len(b) < 12 || b[2]&0x80 == 0 {
		return nil
	}
	count := func(i int) int { return int(binary.BigEndian.Uint16(b[i:])) }
	i := 12
	for range count(4) {
		_, next, ok := name(b, i)
		if !ok {
			return nil
		}
		i = next + 4
	}
	type srv struct {
		port int
		host string
	}
	services, texts, hosts := map[string]srv{}, map[string]map[string]string{}, map[string]net.IP{}
	var instances []string
	for range count(6) + count(8) + count(10) {
		owner, next, ok := name(b, i)
		if !ok || next+10 > len(b) {
			break
		}
		kind, size := count(next), count(next+8)
		data := next + 10
		if data+size > len(b) {
			break
		}
		owner = strings.ToLower(owner)
		switch kind {
		case 12: // PTR
			if to, _, ok := name(b, data); ok && owner == service {
				instances = append(instances, strings.ToLower(to))
			}
		case 33: // SRV
			if size > 6 {
				if host, _, ok := name(b, data+6); ok {
					services[owner] = srv{count(data + 4), strings.ToLower(host)}
				}
			}
		case 16: // TXT
			t := map[string]string{}
			for j := data; j < data+size; {
				n := int(b[j])
				if j+1+n > data+size {
					break
				}
				if k, v, ok := strings.Cut(string(b[j+1:j+1+n]), "="); ok {
					t[k] = strings.ToValidUTF8(v, "")
				}
				j += 1 + n
			}
			texts[owner] = t
		case 1: // A
			if size == 4 {
				hosts[owner] = net.IP(slices.Clone(b[data : data+4]))
			}
		}
		i = data + size
	}
	var l []Speaker
	for _, x := range instances {
		s, ok := services[x]
		t := texts[x]
		if !ok || t["id"] == "" || s.port == 0 {
			continue
		}
		ip := hosts[s.host]
		if ip == nil {
			ip = from
		}
		if !ip.IsPrivate() && !ip.IsLinkLocalUnicast() {
			continue
		}
		caps, err := strconv.Atoi(t["ca"])
		if err != nil {
			caps = 4
		}
		kind := "speaker"
		if caps&32 != 0 || t["md"] == "Google Cast Group" {
			kind = "group"
		} else if caps&1 != 0 {
			kind = "tv"
		}
		n := strings.TrimSpace(t["fn"])
		if n == "" {
			n = "Speaker"
		}
		l = append(l, Speaker{ID: t["id"], Name: n, Model: t["md"], Kind: kind, Host: ip.String(), Port: s.port})
	}
	return l
}
