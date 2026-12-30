// Package cast speaks to Google Cast speakers and TVs: finds them, and plays one song at a time on one.
package cast

import (
	"encoding/binary"
	"errors"
	"io"
)

// The namespaces Grooly uses.
const (
	connection = "urn:x-cast:com.google.cast.tp.connection"
	heartbeat  = "urn:x-cast:com.google.cast.tp.heartbeat"
	receiver   = "urn:x-cast:com.google.cast.receiver"
	media      = "urn:x-cast:com.google.cast.media"
)

type message struct{ from, to, space, text string }

var errDamaged = errors.New("damaged cast message")

// Protocol buffers by hand: seven fields do not need a code generator.
func (m message) encode() []byte {
	b := []byte{8, 0} // protocol version 1.0
	words := func(field int, s string) {
		b = binary.AppendUvarint(b, uint64(field<<3|2))
		b = binary.AppendUvarint(b, uint64(len(s)))
		b = append(b, s...)
	}
	words(2, m.from)
	words(3, m.to)
	words(4, m.space)
	b = append(b, 40, 0) // the payload is text
	words(6, m.text)
	return append(binary.BigEndian.AppendUint32(nil, uint32(len(b))), b...)
}

// decode passes over fields it does not know.
func decode(b []byte) (m message, err error) {
	for len(b) > 0 {
		key, n := binary.Uvarint(b)
		if n <= 0 {
			return m, errDamaged
		}
		b = b[n:]
		skip := 0
		switch key & 7 {
		case 0:
			if _, skip = binary.Uvarint(b); skip <= 0 {
				return m, errDamaged
			}
		case 1:
			skip = 8
		case 5:
			skip = 4
		case 2:
			size, n := binary.Uvarint(b)
			if n <= 0 || size > uint64(len(b)-n) {
				return m, errDamaged
			}
			v := string(b[n : n+int(size)])
			switch key >> 3 {
			case 2:
				m.from = v
			case 3:
				m.to = v
			case 4:
				m.space = v
			case 6:
				m.text = v
			}
			skip = n + int(size)
		default:
			return m, errDamaged
		}
		if skip > len(b) {
			return m, errDamaged
		}
		b = b[skip:]
	}
	return m, nil
}

func read(r io.Reader) (message, error) {
	var size [4]byte
	if _, err := io.ReadFull(r, size[:]); err != nil {
		return message{}, err
	}
	n := binary.BigEndian.Uint32(size[:])
	if n > 1<<20 {
		return message{}, errDamaged
	}
	b := make([]byte, n)
	if _, err := io.ReadFull(r, b); err != nil {
		return message{}, err
	}
	return decode(b)
}
