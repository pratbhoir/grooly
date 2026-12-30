package api

import (
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"grooly/tone"
)

func TestCoversDoNotWaitForAHungDrive(t *testing.T) {
	d := drawing{slots: make(chan struct{}, 2), patience: 80 * time.Millisecond}
	hang := make(chan struct{})
	var made atomic.Int32
	slow := func() ([]byte, error) { made.Add(1); <-hang; return []byte("x"), nil }
	var wg sync.WaitGroup
	from := time.Now()
	for i := range 40 { // twenty covers, each asked for twice
		wg.Go(func() {
			if _, err := d.do(fmt.Sprint(i%20), slow); err == nil {
				t.Error("a hung drive gave a cover")
			}
		})
	}
	wg.Wait()
	if x := time.Since(from); x > time.Second {
		t.Fatal("waited", x)
	}
	from = time.Now()
	if _, err := d.do("later", slow); err == nil || time.Since(from) > 40*time.Millisecond {
		t.Fatal("waited again although the drive is known to hang", time.Since(from))
	}
	close(hang)
	time.Sleep(50 * time.Millisecond)
	if b, err := d.do("new", slow); err != nil || string(b) != "x" {
		t.Fatal("covers do not come back with the drive", err)
	}
	if n := made.Load(); n != 21 {
		t.Fatal("made more than once:", n)
	}
}

func TestAMissingDriveIsNotRememberedAsNoCover(t *testing.T) {
	p := filepath.Join(t.TempDir(), "a", "1.mp3")
	if _, sure := picture([]string{p}, true); sure {
		t.Fatal("sure although the folder is not there")
	}
	tone.Write(t, p, 1, "One", "Ann", "First")
	if b, sure := picture([]string{p}, true); !sure || b != nil {
		t.Fatal("not sure about a file that has no cover")
	}
	os.WriteFile(filepath.Join(filepath.Dir(p), "cover.jpg"), []byte("jpg"), 0o644)
	if b, sure := picture([]string{p}, true); !sure || string(b) != "jpg" {
		t.Fatal(string(b), sure)
	}
}
