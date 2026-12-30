package api

import (
	"bufio"
	"bytes"
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"log"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// ffmpeg is a separate program that Grooly uses when it is there. It is looked for where
// GROOLY_FFMPEG says, in a folder "ffmpeg" beside Grooly, and then among the installed programs.
func ffmpeg() string {
	name := "ffmpeg"
	if runtime.GOOS == "windows" {
		name += ".exe"
	}
	places := []string{os.Getenv("GROOLY_FFMPEG")}
	if me, err := os.Executable(); err == nil {
		d := filepath.Dir(me)
		places = append(places, filepath.Join(d, "ffmpeg", name), filepath.Join(filepath.Dir(d), "ffmpeg", name))
	}
	for _, p := range places {
		if st, err := os.Stat(p); p != "" && err == nil && !st.IsDir() {
			return p
		}
	}
	p, err := exec.LookPath("ffmpeg")
	if err != nil {
		return ""
	}
	return p
}

type heardFile struct {
	gain       *float64
	peak       float64
	head, tail int64
	ms         int64 // how long it really is
}

var (
	silence  = regexp.MustCompile(`silence_(start|end): (-?[\d.]+)`)
	loudness = regexp.MustCompile(`(?m)^\s+I:\s+(-?[\d.]+) LUFS`)
	loudest  = regexp.MustCompile(`(?m)^\s+Peak:\s+(-?[\d.]+) dBFS`)
)

// listen lets ffmpeg play a file to nobody. It only reads the file.
func listen(ctx context.Context, ff, path string) (h heardFile, err error) {
	ctx, stop := context.WithTimeout(ctx, 10*time.Minute)
	defer stop()
	c := exec.CommandContext(ctx, ff, "-hide_banner", "-nostdin", "-nostats", "-threads", "1", "-i", "file:"+path, "-map", "0:a:0",
		"-af", "silencedetect=noise=-50dB:d=0.4,ebur128=peak=sample:framelog=quiet", "-progress", "pipe:1", "-f", "null", "-")
	var said, progress bytes.Buffer
	c.Stderr, c.Stdout, c.WaitDelay = &said, &progress, 5*time.Second
	if err = runQuietly(c); err != nil {
		return h, err
	}
	return heard(said.String(), progress.String())
}

func heard(said, progress string) (h heardFile, err error) {
	var length float64
	for l := range strings.Lines(progress) {
		if v, ok := strings.CutPrefix(strings.TrimSpace(l), "out_time_us="); ok {
			if n, err := strconv.ParseFloat(v, 64); err == nil {
				length = n / 1e6
			}
		}
	}
	all := loudness.FindAllStringSubmatch(said, -1)
	if len(all) == 0 || length <= 0 {
		return h, errors.New("ffmpeg heard nothing")
	}
	h.ms = int64(length * 1000)
	lufs, _ := strconv.ParseFloat(all[len(all)-1][1], 64)
	if lufs <= -69 {
		return h, nil // silent from start to end
	}
	g := math.Round((-18-lufs)*100) / 100
	h.gain = &g
	if p := loudest.FindAllStringSubmatch(said, -1); len(p) > 0 {
		v, _ := strconv.ParseFloat(p[len(p)-1][1], 64)
		h.peak = math.Round(math.Pow(10, v/20)*1e4) / 1e4
	}
	const breath = .05 // left where it is, so that no beginning sounds cut
	start, quiet := 0., false
	for _, x := range silence.FindAllStringSubmatch(said, -1) {
		at, _ := strconv.ParseFloat(x[2], 64)
		if x[1] == "start" {
			start, quiet = at, true
			continue
		}
		if start < .06 && at < length-.1 {
			h.head = int64(max(at-breath, 0) * 1000)
		}
		if at < length-.1 {
			quiet = false
		}
	}
	if quiet && start > .06 {
		h.tail = int64(max(length-start-breath, 0) * 1000)
	}
	if h.head+h.tail > int64(length*500) { // mostly silence: better leave it alone
		h.head, h.tail = 0, 0
	}
	return h, nil
}

// ---------- Listening to the whole library, one file at a time, when nobody else listens

type measurer struct {
	s      *Server
	mu     sync.Mutex
	stop   context.CancelFunc
	wg     sync.WaitGroup
	paused bool
	State  volumeState
	last   atomic.Int64 // when a song was last sent to somebody
	calm   time.Duration
}

type volumeState struct {
	Ready   bool   `json:"ready"` // ffmpeg is there
	On      bool   `json:"on"`
	Running bool   `json:"running"`
	Paused  bool   `json:"paused"`
	Waiting bool   `json:"waiting"` // somebody is listening
	Done    int    `json:"done"`
	All     int    `json:"all"`
	Problem string `json:"problem"`
}

func (v *measurer) state() volumeState {
	v.mu.Lock()
	x := v.State
	x.Paused = v.paused
	v.mu.Unlock()
	x.Ready, x.On = ffmpeg() != "", v.s.db.Setting("measure") == "1"
	x.Done, x.All, _ = v.s.db.HeardAll()
	return x
}

// begin goes on after a pause.
func (v *measurer) begin() {
	v.mu.Lock()
	v.paused = false
	v.mu.Unlock()
	v.start()
}

func (v *measurer) pause() {
	v.mu.Lock()
	v.paused = true
	v.mu.Unlock()
	v.end()
}

func (v *measurer) start() {
	ff := ffmpeg()
	if ff == "" || v.s.db.Setting("measure") != "1" {
		return
	}
	v.mu.Lock()
	defer v.mu.Unlock()
	if v.State.Running || v.paused {
		return
	}
	ctx, stop := context.WithCancel(context.Background())
	v.stop, v.State = stop, volumeState{Running: true}
	v.wg.Go(func() {
		defer stop()
		problem := v.run(ctx, ff)
		v.mu.Lock()
		v.State = volumeState{Problem: problem}
		v.mu.Unlock()
	})
}

func (v *measurer) end() {
	v.mu.Lock()
	if v.stop != nil {
		v.stop()
	}
	v.mu.Unlock()
	v.wg.Wait()
}

func (v *measurer) run(ctx context.Context, ff string) string {
	n, failed, skipped := 0, 0, []int64{}
	began := time.Now()
	defer func() {
		if n > 0 {
			log.Printf("volume: listened to %d files in %s", n, time.Since(began).Round(time.Second))
		}
	}()
	calm := cmp.Or(v.calm, 8*time.Minute)
	for {
		skip, _ := json.Marshal(skipped)
		l, err := v.s.db.NextUnheard(20, string(skip))
		if err != nil {
			log.Print("volume: ", err)
			return "Something went wrong on the server."
		}
		if len(l) == 0 {
			return ""
		}
		for _, u := range l {
			for {
				left := time.Until(time.UnixMilli(v.last.Load()).Add(calm))
				v.mu.Lock()
				v.State.Waiting = left > 0
				v.mu.Unlock()
				if left <= 0 {
					break
				}
				select {
				case <-time.After(min(left, 20*time.Second)):
				case <-ctx.Done():
					return ""
				}
			}
			if ctx.Err() != nil {
				return ""
			}
			if !reachable(ctx, u.Path) {
				if ctx.Err() != nil {
					return ""
				}
				if skipped, failed = append(skipped, u.ID), failed+1; failed == 3 {
					return "The music drive does not answer. Grooly tries again later."
				}
				continue
			}
			h, err := listen(ctx, ff, u.Path)
			if ctx.Err() != nil {
				return ""
			}
			switch {
			case err == nil:
				failed = 0
				err = v.s.db.Heard(u, h.gain, h.peak, h.head, h.tail, h.ms)
			case reachable(ctx, u.Path): // the file is the problem, not the drive
				log.Printf("volume: %s: %v", u.Path, err)
				err = v.s.db.Inaudible(u)
			default:
				err = nil
				skipped = append(skipped, u.ID)
			}
			if err != nil {
				log.Print("volume: ", err)
				return "Something went wrong on the server."
			}
			n++
		}
	}
}

// reachable gives a sleeping network drive ten seconds.
func reachable(ctx context.Context, path string) bool {
	ok := make(chan bool, 1)
	go func() {
		f, err := os.Open(path)
		if err == nil {
			_, err = bufio.NewReader(f).Peek(16)
			f.Close()
		}
		ok <- err == nil
	}()
	select {
	case y := <-ok:
		return y
	case <-time.After(10 * time.Second):
	case <-ctx.Done():
	}
	return false
}

func (s *Server) measuring(owner route) {
	owner("POST /api/v1/volume", func(a *ask) (any, error) {
		if ffmpeg() == "" {
			return nil, bad(409, "Grooly needs ffmpeg to measure. It was not found on the server.")
		}
		s.volume.begin()
		return s.volume.state(), nil
	})
	owner("DELETE /api/v1/volume", func(a *ask) (any, error) { s.volume.pause(); return s.volume.state(), nil })
}
