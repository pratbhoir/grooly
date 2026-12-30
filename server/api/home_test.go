package api

import (
	"net"
	"net/http"
	"testing"
)

func TestAtHome(t *testing.T) {
	for _, x := range []struct {
		from string
		head []string
		home bool
	}{
		{"192.168.1.5:40000", nil, true},
		{"10.0.0.7:40000", nil, true},
		{"172.18.0.1:40000", nil, true},
		{"127.0.0.1:40000", nil, true},
		{"[fe80::1%eth0]:40000", nil, true},
		{"[fd00::5]:40000", nil, true},
		{"203.0.113.9:40000", nil, false},
		{"100.101.102.103:40000", nil, false}, // a VPN such as Tailscale
		{"", nil, false},
		// Through a proxy at home.
		{"192.168.1.2:40000", []string{"X-Forwarded-For", "192.168.1.50"}, true},
		{"192.168.1.2:40000", []string{"X-Forwarded-For", "203.0.113.9"}, false},
		{"192.168.1.2:40000", []string{"X-Forwarded-For", "192.168.1.50, 203.0.113.9"}, false}, // claiming to be at home
		{"127.0.0.1:40000", []string{"X-Real-Ip", "203.0.113.9"}, false},
		{"127.0.0.1:40000", []string{"Cf-Connecting-Ip", "203.0.113.9"}, false},
		{"127.0.0.1:40000", []string{"True-Client-Ip", "203.0.113.9"}, false},
		{"127.0.0.1:40000", []string{"Forwarded", `for="[2001:db8::1]:4711";proto=https`}, false},
		{"127.0.0.1:40000", []string{"Forwarded", `For=192.168.1.9;host=music.example.com, for="[fd00::9]"`}, true},
		{"127.0.0.1:40000", []string{"X-Forwarded-For", "unknown"}, false},
		// A header cannot bring a stranger in.
		{"203.0.113.9:40000", []string{"X-Forwarded-For", "192.168.1.50"}, false},
	} {
		r := &http.Request{RemoteAddr: x.from, Header: http.Header{}}
		for i := 0; i+1 < len(x.head); i += 2 {
			r.Header.Add(x.head[i], x.head[i+1])
		}
		if atHome(r) != x.home {
			t.Error(x.from, x.head, "should be at home:", x.home)
		}
	}
	own := func() []*net.IPNet {
		_, n, _ := net.ParseCIDR("2001:db8:1:2::10/64")
		n.IP = net.ParseIP("2001:db8:1:2::10")
		return []*net.IPNet{n}
	}
	if !homely(net.ParseIP("2001:db8:1:2:aaaa::1"), own) || homely(net.ParseIP("2001:db8:1:3::1"), own) {
		t.Error("public IPv6 addresses at home are told apart wrongly")
	}
}
