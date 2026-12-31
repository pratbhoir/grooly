package store

import (
	"testing"
	"time"
)

// A favourite may change while the lists are being made. What was made from the old ones must not stay.
func TestListsMadeDuringAChangeAreNotKept(t *testing.T) {
	var c autoCache
	turn := c.turns
	c.clear() // the change, while the lists are being made
	c.keep(1, autoDay{"2026-12-31", time.Now(), []Auto{{Key: "liked"}}}, turn)
	if len(c.made) != 0 {
		t.Fatal("lists that are out of date were kept")
	}
	c.keep(1, autoDay{"2026-12-31", time.Now(), []Auto{{Key: "new"}}}, c.turns)
	if len(c.made[1].l) != 1 {
		t.Fatal("lists that are right were not kept")
	}
}
