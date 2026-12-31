package store

import (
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
var Writable = map[string]bool{".mp3": true, ".flac": true, ".m4a": true}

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
	default:
		err = errNoSound
	}
	if err != nil {
		return "", err
	}
	return hex.EncodeToString(sum.Sum(nil)), nil
}
