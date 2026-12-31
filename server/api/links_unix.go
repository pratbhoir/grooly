//go:build !windows

package api

import (
	"os"
	"syscall"
)

// linked says if a file is also there under another name.
func linked(st os.FileInfo) bool {
	x, ok := st.Sys().(*syscall.Stat_t)
	return ok && x.Nlink > 1
}

// likeOwner gives a new file the owner of the old one.
func likeOwner(path string, was os.FileInfo) error {
	x, ok := was.Sys().(*syscall.Stat_t)
	if !ok {
		return nil
	}
	st, err := os.Stat(path)
	if err != nil {
		return err
	}
	if y, ok := st.Sys().(*syscall.Stat_t); ok && y.Uid == x.Uid && y.Gid == x.Gid {
		return nil
	}
	if err := os.Chown(path, int(x.Uid), int(x.Gid)); err != nil {
		return bad(409, "This file belongs to another user of the server, and Grooly may not keep it that way. Let Grooly run as that user, or as root.")
	}
	return nil
}
