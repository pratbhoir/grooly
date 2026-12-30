//go:build !windows

package api

import (
	"os/exec"
	"syscall"
)

// runQuietly lets other programs go first.
func runQuietly(c *exec.Cmd) error {
	if err := c.Start(); err != nil {
		return err
	}
	syscall.Setpriority(syscall.PRIO_PROCESS, c.Process.Pid, 10)
	return c.Wait()
}
