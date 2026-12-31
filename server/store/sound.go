package store

import (
	"bufio"
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
)

// Writable are the kinds of files whose tags Grooly can change while proving that the sound stays the same.
var Writable = map[string]bool{".mp3": true, ".flac": true, ".m4a": true, ".opus": true}

var errNoSound = errors.New("the sound was not found in the file")

// SoundSum is a sum over all of the sound in a file, without its tags and pictures.
func SoundSum(path string) (string, error) {
	h, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer h.Close()
	st, err := h.Stat()
	if err != nil {
		return "", err
	}
	size, sum := st.Size(), sha256.New()
	add := func(start, end int64) error {
		if end <= start {
			return errNoSound
		}
		n, err := io.Copy(sum, io.NewSectionReader(h, start, end-start))
		if err == nil && n != end-start {
			err = io.ErrUnexpectedEOF
		}
		return err
	}
	switch strings.ToLower(filepath.Ext(path)) {
	case ".mp3":
		start, end := mp3Sound(h, size)
		err = add(start, end)
	case ".flac":
		b := make([]byte, 4)
		if _, err = h.ReadAt(b, 0); err != nil || string(b) != "fLaC" {
			return "", errNoSound
		}
		info := make([]byte, 34) // what the decoder needs, with the checksum of the sound
		if _, err = h.ReadAt(info, 8); err != nil {
			return "", err
		}
		sum.Write(info)
		at := int64(4)
		for last := false; !last; {
			if _, err = h.ReadAt(b, at); err != nil {
				return "", errNoSound
			}
			last = b[0]&0x80 != 0
			at += 4 + int64(b[1])<<16 + int64(b[2])<<8 + int64(b[3])
		}
		err = add(at, size)
	case ".m4a":
		b, any := make([]byte, 16), false
		for at := int64(0); at+8 <= size; {
			if _, err = h.ReadAt(b[:8], at); err != nil {
				return "", err
			}
			n, head := int64(binary.BigEndian.Uint32(b)), int64(8)
			if n == 1 {
				if _, err = h.ReadAt(b[8:], at+8); err != nil {
					return "", err
				}
				n, head = int64(binary.BigEndian.Uint64(b[8:])), 16
			} else if n == 0 {
				n = size - at
			}
			if n < head || n > size-at {
				return "", errNoSound
			}
			if string(b[4:8]) == "mdat" && n > head {
				any = true
				if err = add(at+head, at+n); err != nil {
					return "", err
				}
			}
			at += n
		}
		if !any {
			err = errNoSound
		}
	case ".opus":
		err = opusSound(bufio.NewReaderSize(io.NewSectionReader(h, 0, size), 1<<16), sum)
	default:
		err = errNoSound
	}
	if err != nil {
		return "", err
	}
	return hex.EncodeToString(sum.Sum(nil)), nil
}

// opusSound sums up an Opus file. Its tags are the second packet of the same stream as the sound, so longer tags
// give every later page another number and checksum. Those two are checked here and left out of the sum;
// the sound itself, how it is cut into pages and when each is played are in it.
func opusSound(r io.Reader, sum io.Writer) error {
	head, page := make([]byte, 27), make([]byte, 0, 27+255+255*255)
	var stream, next uint32
	tags, any, last := false, false, false // tags: the second packet has ended
	for n := 0; ; n++ {
		if _, err := io.ReadFull(r, head); err == io.EOF && any {
			return nil
		} else if err != nil || string(head[:5]) != "OggS\x00" {
			return errNoSound
		}
		page = append(page[:0], head...)
		page = page[:27+int(head[26])]
		if _, err := io.ReadFull(r, page[27:]); err != nil {
			return errNoSound
		}
		size := 0
		for _, x := range page[27:] {
			size += int(x)
		}
		from := len(page)
		page = page[:from+size]
		if _, err := io.ReadFull(r, page[from:]); err != nil {
			return errNoSound
		}
		check := binary.LittleEndian.Uint32(page[22:])
		clear(page[22:26])
		id, no := binary.LittleEndian.Uint32(page[14:]), binary.LittleEndian.Uint32(page[18:])
		if oggSum(page) != check || last || n > 0 && (id != stream || no != next) { // also a file of several streams
			return errNoSound
		}
		stream, next, last = id, no+1, page[5]&4 != 0
		body := page[from:]
		switch {
		case n == 0:
			if !bytes.HasPrefix(body, []byte("OpusHead")) {
				return errNoSound
			}
			sum.Write(body)
		case !tags:
			if n == 1 && !bytes.HasPrefix(body, []byte("OpusTags")) {
				return errNoSound
			}
			for i, x := range page[27:from] {
				if x < 255 {
					if i != from-28 { // sound may not begin on the page where the tags end
						return errNoSound
					}
					tags = true
				}
			}
		default:
			any = any || size > 0
			sum.Write(page[5:14]) // the kind of page and its time
			sum.Write(page[26:])
		}
	}
}

var oggTable = func() (t [256]uint32) {
	for i := range t {
		x := uint32(i) << 24
		for range 8 {
			if x&(1<<31) != 0 {
				x = x<<1 ^ 0x04c11db7
			} else {
				x <<= 1
			}
		}
		t[i] = x
	}
	return
}()

func oggSum(b []byte) (x uint32) {
	for _, c := range b {
		x = x<<8 ^ oggTable[byte(x>>24)^c]
	}
	return
}
