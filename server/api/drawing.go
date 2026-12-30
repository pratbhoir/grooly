package api

import (
	"sync"
	"time"
)

// drawing makes covers, a few at a time and each only once. A network drive can stop answering
// for minutes. Nobody waits for that: a browser has only six connections to a server, and
// covers holding all of them would freeze every page.
type drawing struct {
	slots    chan struct{}
	patience time.Duration
	mu       sync.Mutex
	jobs     map[string]*drawn
	stuck    time.Time // until then nobody waits for a free slot
}

type drawn struct {
	done chan struct{}
	b    []byte
	err  error
}

func (d *drawing) do(key string, f func() ([]byte, error)) ([]byte, error) {
	away := bad(503, "The music drive does not answer.")
	d.mu.Lock()
	j, stuck := d.jobs[key], time.Now().Before(d.stuck)
	if j == nil {
		if stuck && len(d.slots) == cap(d.slots) {
			d.mu.Unlock()
			return nil, away
		}
		if d.jobs == nil {
			d.jobs = map[string]*drawn{}
		}
		j = &drawn{done: make(chan struct{})}
		d.jobs[key] = j
		go func() {
			defer func() {
				if recover() != nil {
					j.b, j.err = nil, away
				}
				d.mu.Lock()
				delete(d.jobs, key)
				d.mu.Unlock()
				close(j.done)
			}()
			d.slots <- struct{}{}
			defer func() { <-d.slots }()
			j.b, j.err = f()
		}()
		stuck = false
	}
	d.mu.Unlock()
	if stuck {
		select {
		case <-j.done:
			return j.b, j.err
		default:
			return nil, away
		}
	}
	t := time.NewTimer(d.patience)
	defer t.Stop()
	select {
	case <-j.done:
		return j.b, j.err
	case <-t.C:
		d.mu.Lock()
		if len(d.slots) == cap(d.slots) {
			d.stuck = time.Now().Add(15 * time.Second)
		}
		d.mu.Unlock()
		return nil, away
	}
}
