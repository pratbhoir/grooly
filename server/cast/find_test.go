package cast

import (
	"encoding/binary"
	"net"
	"strings"
	"testing"
)

func label(s string) (b []byte) {
	for _, p := range strings.Split(s, ".") {
		b = append(append(b, byte(len(p))), p...)
	}
	return append(b, 0)
}

func record(owner []byte, kind int, data []byte) []byte {
	b := append([]byte(nil), owner...)
	b = binary.BigEndian.AppendUint16(b, uint16(kind))
	b = append(b, 0x80, 1, 0, 0, 0, 120)
	return append(binary.BigEndian.AppendUint16(b, uint16(len(data))), data...)
}

func txt(pairs ...string) (b []byte) {
	for _, p := range pairs {
		b = append(append(b, byte(len(p))), p...)
	}
	return b
}

func answer(ip []byte, pairs ...string) []byte {
	instance, host := label("Chromecast-abc._googlecast._tcp.local"), label("abc.local")
	b := []byte{0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 3}
	b = append(b, record(label("_googlecast._tcp.local"), 12, instance)...)
	b = append(b, record(instance, 33, append([]byte{0, 0, 0, 0, 0x1f, 0x49}, host...))...)
	b = append(b, record(instance, 16, txt(pairs...))...)
	return append(b, record(host, 1, ip)...)
}

func TestAnswers(t *testing.T) {
	from := net.IPv4(192, 168, 1, 9)
	l := answers(answer([]byte{192, 168, 1, 30}, "id=abc", "fn=Kitchen", "md=Nest Mini", "ca=2052"), from)
	want := Speaker{ID: "abc", Name: "Kitchen", Model: "Nest Mini", Kind: "speaker", Host: "192.168.1.30", Port: 8009}
	if len(l) != 1 || l[0] != want {
		t.Fatalf("%+v", l)
	}
	for ca, kind := range map[string]string{"ca=4101": "tv", "ca=2084": "group"} {
		if l := answers(answer([]byte{192, 168, 1, 30}, "id=a", ca), from); len(l) != 1 || l[0].Kind != kind || l[0].Name != "Speaker" {
			t.Errorf("%s: %+v", ca, l)
		}
	}
	if l := answers(answer([]byte{8, 8, 8, 8}, "id=a"), from); len(l) != 0 {
		t.Error("an address outside the home network was taken", l)
	}
	if l := answers(question(), from); l != nil {
		t.Error("a question was read as an answer")
	}
}

// Whatever arrives, nothing may crash.
func TestDamaged(t *testing.T) {
	whole := answer([]byte{192, 168, 1, 30}, "id=abc", "fn=Kitchen")
	for i := range whole {
		answers(whole[:i], net.IPv4(192, 168, 1, 9))
		for _, v := range []byte{0, 0x3f, 0xc0, 0xff} {
			b := append([]byte(nil), whole...)
			b[i] = v
			answers(b, net.IPv4(192, 168, 1, 9))
		}
	}
	m := message{"a", "b", "c", "d"}.encode()[4:]
	if got, err := decode(m); err != nil || got != (message{"a", "b", "c", "d"}) {
		t.Fatal(got, err)
	}
	for i := range m {
		decode(m[:i])
		b := append([]byte(nil), m...)
		b[i] = 0xff
		decode(b)
	}
}
