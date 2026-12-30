package api

import (
	"net"
	"net/http"
	"slices"
	"strings"
)

// atHome says if a request comes from the home network, as far as the server can tell.
// A proxy or tunnel makes a visitor from outside look like a neighbour, so when one says
// whom it speaks for, everyone it names has to be at home as well. One that says nothing
// cannot be seen through.
func atHome(r *http.Request) bool {
	if !homely(addressIn(address(r)), ownAddresses) {
		return false
	}
	var named []string
	for _, h := range []string{"X-Forwarded-For", "X-Real-Ip", "Cf-Connecting-Ip", "True-Client-Ip"} {
		for _, v := range r.Header.Values(h) {
			named = append(named, strings.Split(v, ",")...)
		}
	}
	for _, v := range r.Header.Values("Forwarded") {
		for part := range strings.FieldsFuncSeq(v, func(c rune) bool { return c == ',' || c == ';' }) {
			if k, to, ok := strings.Cut(strings.TrimSpace(part), "="); ok && strings.EqualFold(k, "for") {
				named = append(named, to)
			}
		}
	}
	// Anyone can add to these headers, but only to make themselves look further away.
	return !slices.ContainsFunc(named, func(s string) bool { return !homely(addressIn(s), ownAddresses) })
}

// addressIn reads an address as headers write them, with or without quotes, brackets and port.
func addressIn(s string) net.IP {
	s = strings.Trim(strings.TrimSpace(s), `"`)
	if h, _, err := net.SplitHostPort(s); err == nil {
		s = h
	}
	s, _, _ = strings.Cut(strings.Trim(s, "[]"), "%")
	return net.ParseIP(s)
}

// homely says if an address belongs to the home network. With IPv6 the devices at home have
// public addresses too, which are known by beginning like the server's own.
func homely(ip net.IP, own func() []*net.IPNet) bool {
	if ip == nil {
		return false
	}
	if ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() {
		return true
	}
	if ip.To4() != nil {
		return false
	}
	half := net.CIDRMask(64, 128)
	return slices.ContainsFunc(own(), func(n *net.IPNet) bool {
		return n.IP.To4() == nil && n.IP.IsGlobalUnicast() && n.IP.Mask(half).Equal(ip.Mask(half))
	})
}

func ownAddresses() (l []*net.IPNet) {
	all, _ := net.InterfaceAddrs()
	for _, a := range all {
		if n, ok := a.(*net.IPNet); ok {
			l = append(l, n)
		}
	}
	return l
}
