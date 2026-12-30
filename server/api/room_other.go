//go:build !windows

package api

import "syscall"

// room is how much may still be written to the drive of a folder.
func room(path string) (int64, error) {
	var s syscall.Statfs_t
	if err := syscall.Statfs(path, &s); err != nil {
		return 0, err
	}
	return int64(s.Bavail) * int64(s.Bsize), nil
}
