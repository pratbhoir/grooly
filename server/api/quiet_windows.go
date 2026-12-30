package api

import (
	"os/exec"
	"syscall"
)

// runQuietly lets other programs go first, and shows no window.
func runQuietly(c *exec.Cmd) error {
	c.SysProcAttr = &syscall.SysProcAttr{CreationFlags: 0x4000 | 0x08000000} // BELOW_NORMAL_PRIORITY_CLASS, CREATE_NO_WINDOW
	return c.Run()
}
