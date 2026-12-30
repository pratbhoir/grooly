package cast

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"sync"
	"time"
)

// The player Google built into every cast device. It needs no registration.
const player = "CC1AD845"

// Media is one song as a speaker is given it. It fetches the addresses itself.
type Media struct {
	URL, Type, Title, Artist, Album, Cover string
	Ms                                     int64
}

// Status is what is known about the speaker now.
type Status struct {
	Playing bool    // what the listener wants; the speaker may still be getting there
	Busy    bool    // it is getting there
	Ms      int64   // place in the song
	Volume  float64 // 0 to 1
	Fixed   bool    // only its own buttons change its volume
}

// Events are told one after another, never while the deck is busy, so they may call back into it.
type Events struct {
	Finished func()
	Failed   func(why string)
	Gone     func(lost bool) // lost: the line dropped, rather than the speaker ending it
}

// Deck is one speaker playing one song at a time. The queue stays with whoever holds it.
type Deck struct {
	addr   string
	on     Events
	events chan func()

	mu      sync.Mutex
	line    *link
	session string
	door    string
	media   int
	turn    int // counts the songs sent, so late answers about an earlier one are dropped
	song    *Media
	moved   bool
	over    bool

	playing, busy, fixed bool
	volume               float64
	base, length         time.Duration
	since                time.Time // zero while the song stands still
	nextVolume           *float64
	sending              bool
}

type app struct {
	AppID       string `json:"appId"`
	SessionID   string `json:"sessionId"`
	TransportID string `json:"transportId"`
}

type receiverStatus struct {
	Applications []app `json:"applications"`
	Volume       *struct {
		Level       *float64 `json:"level"`
		ControlType string   `json:"controlType"`
	} `json:"volume"`
}

type mediaStatus struct {
	ID     int     `json:"mediaSessionId"`
	State  string  `json:"playerState"`
	At     float64 `json:"currentTime"`
	Reason string  `json:"idleReason"`
	Media  *struct {
		Duration float64 `json:"duration"`
	} `json:"media"`
}

// Open connects and starts the player on the speaker.
func Open(ctx context.Context, addr string, on Events) (*Deck, error) {
	d := &Deck{addr: addr, on: on, events: make(chan func(), 16)}
	go func() {
		for f := range d.events {
			f()
		}
	}()
	if err := d.connect(ctx, true); err != nil {
		d.Close()
		return nil, err
	}
	return d, nil
}

// connect dials, then starts the player, or with launch false finds the one started earlier.
func (d *Deck) connect(ctx context.Context, launch bool) error {
	found := make(chan app, 1)
	failed := make(chan error, 1)
	d.mu.Lock()
	before := d.session
	d.mu.Unlock()
	line, err := dial(ctx, d.addr, func(h heard) {
		switch {
		case h.space == receiver && h.Type == "LAUNCH_ERROR":
			select {
			case failed <- errors.New("LAUNCH_ERROR " + h.Reason):
			default:
			}
		case h.space == receiver && h.Type == "RECEIVER_STATUS":
			var s receiverStatus
			json.Unmarshal(h.Status, &s)
			i := slices.IndexFunc(s.Applications, func(a app) bool { return a.AppID == player && (launch || a.SessionID == before) })
			if i >= 0 {
				select {
				case found <- s.Applications[i]:
				default:
				}
			} else if !launch {
				select {
				case failed <- errEnded:
				default:
				}
			}
		}
		d.hear(h)
	})
	if err != nil {
		return err
	}
	d.mu.Lock()
	if d.over {
		d.mu.Unlock()
		line.close()
		return errClosed
	}
	d.line = line
	d.mu.Unlock()
	body := map[string]any{"type": "GET_STATUS"}
	if launch {
		body = map[string]any{"type": "LAUNCH", "appId": player}
	}
	body["requestId"] = 1_000_000
	line.tell("receiver-0", receiver, body)
	wait := time.NewTimer(20 * time.Second)
	defer wait.Stop()
	select {
	case a := <-found:
		d.mu.Lock()
		d.door, d.session = a.TransportID, a.SessionID
		d.mu.Unlock()
		line.tell(a.TransportID, connection, map[string]any{"type": "CONNECT", "origin": map[string]any{}})
	case err = <-failed:
	case <-line.closed:
		err = errClosed
	case <-ctx.Done():
		err = ctx.Err()
	case <-wait.C:
		err = errTimeout
	}
	if err != nil {
		line.close()
		return err
	}
	go func() { <-line.closed; d.dropped(line) }()
	return nil
}

var errEnded = errors.New("ENDED")

// Wi-Fi often drops for a moment, and the speaker may still be playing.
func (d *Deck) dropped(line *link) {
	d.mu.Lock()
	if d.over || d.line != line {
		d.mu.Unlock()
		return
	}
	d.stand(d.place())
	d.busy = d.playing
	d.mu.Unlock()
	for _, pause := range []time.Duration{0, time.Second, 3 * time.Second, 5 * time.Second} {
		time.Sleep(pause)
		if d.Over() {
			return
		}
		err := d.connect(context.Background(), false)
		if errors.Is(err, errEnded) {
			d.gone(false)
			return
		}
		if err != nil {
			continue
		}
		d.mu.Lock()
		l, door := d.line, d.door
		d.mu.Unlock()
		r, err := l.ask(door, media, map[string]any{"type": "GET_STATUS"}, 10*time.Second)
		if err != nil {
			return // if it dropped again, that drop is being mended
		}
		var all []mediaStatus
		json.Unmarshal(r.Status, &all)
		d.mu.Lock()
		d.busy = false
		if i := slices.IndexFunc(all, func(s mediaStatus) bool { return s.ID == d.media }); i >= 0 {
			d.take(all[i])
		} else {
			d.media = 0
			if d.playing && d.song != nil {
				d.send(*d.song, d.place())
			}
		}
		d.mu.Unlock()
		return
	}
	d.gone(true)
}

func (d *Deck) hear(h heard) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.over {
		return
	}
	switch {
	case h.space == connection && h.Type == "CLOSE" && h.from == d.door:
		go d.gone(false)
	case h.space == receiver && h.Type == "RECEIVER_STATUS":
		var s receiverStatus
		json.Unmarshal(h.Status, &s)
		if v := s.Volume; v != nil {
			if v.Level != nil && d.nextVolume == nil && !d.sending {
				d.volume = min(max(*v.Level, 0), 1)
			}
			d.fixed = v.ControlType == "fixed"
		}
		// Another app took the speaker, or someone stopped it there.
		if d.door != "" && !slices.ContainsFunc(s.Applications, func(a app) bool { return a.SessionID == d.session }) {
			go d.gone(false)
		}
	case h.space == media && h.Type == "MEDIA_STATUS" && h.RequestID == 0: // answers are handled where they were asked for
		var all []mediaStatus
		json.Unmarshal(h.Status, &all)
		// Until the new song answers, all news is about the old one.
		if i := slices.IndexFunc(all, func(s mediaStatus) bool { return d.media != 0 && s.ID == d.media }); i >= 0 {
			d.take(all[i])
		}
	}
}

// take reads the speaker's news about the song. The deck is locked.
func (d *Deck) take(s mediaStatus) {
	if s.Media != nil && s.Media.Duration > 0 {
		d.length = time.Duration(s.Media.Duration * float64(time.Second))
	}
	at := time.Duration(s.At * float64(time.Second))
	switch s.State {
	case "PLAYING":
		d.playing, d.busy = true, false
		d.base, d.since = at, time.Now()
	case "PAUSED":
		d.playing, d.busy = false, false
		d.stand(at)
	case "BUFFERING", "LOADING":
		d.busy = true
		d.stand(at)
	case "IDLE":
		reached := d.place()
		d.media, d.busy = 0, false
		switch s.Reason {
		case "FINISHED":
			d.stand(0)
			d.tell(d.on.Finished)
		case "ERROR":
			d.stand(reached)
			d.tell(func() { d.on.Failed("ERROR") })
		default:
			d.playing = false
			d.stand(reached)
		}
	}
}

func (d *Deck) tell(f func()) {
	if !d.over {
		select {
		case d.events <- f:
		default:
		}
	}
}

func (d *Deck) stand(at time.Duration) { d.base, d.since = at, time.Time{} }

func (d *Deck) place() time.Duration {
	p := d.base
	if !d.since.IsZero() {
		p += time.Since(d.since)
	}
	if d.length > 0 {
		p = min(p, d.length)
	}
	return p
}

func (d *Deck) gone(lost bool) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.over {
		return
	}
	d.stand(d.place())
	d.tell(func() { d.on.Gone(lost) })
	d.shut()
}

// shut ends the deck. It is locked.
func (d *Deck) shut() {
	if d.over {
		return
	}
	d.over = true
	d.stand(d.place())
	if d.line != nil {
		d.line.close()
	}
	close(d.events)
}

// Over reports whether the deck has ended.
func (d *Deck) Over() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.over
}

// Close stops the speaker and hangs up.
func (d *Deck) Close() {
	d.mu.Lock()
	line, session, over := d.line, d.session, d.over
	d.mu.Unlock()
	if !over && line != nil && line.open() && session != "" {
		// If this fails it falls silent anyway, because the songs come from here.
		line.ask("receiver-0", receiver, map[string]any{"type": "STOP", "sessionId": session}, 2*time.Second)
	}
	d.mu.Lock()
	d.shut()
	d.mu.Unlock()
}

// Status tells what the speaker does now.
func (d *Deck) Status() Status {
	d.mu.Lock()
	defer d.mu.Unlock()
	return Status{Playing: d.playing, Busy: d.busy, Ms: d.place().Milliseconds(), Volume: d.volume, Fixed: d.fixed}
}

// Load sends a song. With play false it arrives paused.
func (d *Deck) Load(m Media, ms int64, play bool) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.playing = play
	d.send(m, time.Duration(ms)*time.Millisecond)
}

// send is Load on a locked deck.
func (d *Deck) send(m Media, at time.Duration) {
	if d.over {
		return
	}
	d.turn++
	d.song, d.moved, d.media, d.busy = &m, false, 0, true
	d.length = time.Duration(m.Ms) * time.Millisecond
	d.stand(at)
	body := map[string]any{"type": "LOAD", "sessionId": d.session, "autoplay": d.playing, "currentTime": at.Seconds(),
		"media": map[string]any{"contentId": m.URL, "streamType": "BUFFERED", "contentType": m.Type, "duration": d.length.Seconds(),
			"metadata": map[string]any{"metadataType": 3, "title": m.Title, "artist": m.Artist, "albumName": m.Album,
				"images": []any{map[string]any{"url": m.Cover}}}}}
	go d.load(d.turn, d.line, d.door, body, d.playing)
}

func (d *Deck) load(turn int, line *link, door string, body map[string]any, autoplay bool) {
	r, err := line.ask(door, media, body, 30*time.Second)
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.over || turn != d.turn || errors.Is(err, errClosed) { // a dropped line is mended elsewhere
		return
	}
	var all []mediaStatus
	if err == nil {
		json.Unmarshal(r.Status, &all)
	}
	if err != nil || r.Type != "MEDIA_STATUS" || len(all) == 0 {
		why := r.Type
		if err != nil {
			why = err.Error()
		}
		d.busy = false
		d.tell(func() { d.on.Failed(why) })
		return
	}
	d.media = all[0].ID
	wanted, place := d.playing, d.base
	d.take(all[0])
	if d.media == 0 {
		return
	}
	// Changed while the song was on its way.
	if d.moved {
		d.seek(place)
	}
	if wanted != autoplay {
		d.set(wanted)
	}
}

// Rest forgets the song and keeps the line, so ms is where the next Load would start.
func (d *Deck) Rest(ms int64) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.turn++
	if d.media != 0 {
		d.command(map[string]any{"type": "STOP", "mediaSessionId": d.media})
	}
	d.media, d.playing, d.busy, d.song = 0, false, false, nil
	d.stand(time.Duration(ms) * time.Millisecond)
}

// Loaded reports whether a song is on the speaker or on its way.
func (d *Deck) Loaded() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.media != 0 || d.busy
}

func (d *Deck) command(body map[string]any) {
	if line, door := d.line, d.door; line != nil && door != "" && !d.over {
		go line.ask(door, media, body, 10*time.Second)
	}
}

// Play carries on, or pauses.
func (d *Deck) Play(on bool) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.set(on)
}

func (d *Deck) set(on bool) {
	d.playing = on
	if !on {
		d.stand(d.place())
	}
	if d.media != 0 {
		kind := "PAUSE"
		if on {
			kind = "PLAY"
		}
		d.command(map[string]any{"type": kind, "mediaSessionId": d.media})
	}
}

// SeekTo moves within the song.
func (d *Deck) SeekTo(ms int64) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.seek(time.Duration(max(ms, 0)) * time.Millisecond)
}

func (d *Deck) seek(to time.Duration) {
	d.moved = d.media == 0
	d.base = to
	if !d.since.IsZero() {
		d.since = time.Now()
	}
	if d.media != 0 {
		d.command(map[string]any{"type": "SEEK", "mediaSessionId": d.media, "currentTime": to.Seconds()})
	}
}

// SetVolume shows at once and sends one at a time, so a dragged slider does not flood the speaker.
func (d *Deck) SetVolume(v float64) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.fixed || d.over {
		return
	}
	v = min(max(v, 0), 1)
	d.volume, d.nextVolume = v, &v
	if d.sending {
		return
	}
	d.sending = true
	go func() {
		d.mu.Lock()
		for d.nextVolume != nil && !d.over {
			level, line := *d.nextVolume, d.line
			d.nextVolume = nil
			d.mu.Unlock()
			line.ask("receiver-0", receiver, map[string]any{"type": "SET_VOLUME", "volume": map[string]any{"level": level}}, 3*time.Second)
			d.mu.Lock()
		}
		d.sending = false
		d.mu.Unlock()
	}()
}

// Probe reports whether something that speaks Google Cast answers at an address.
func Probe(ctx context.Context, addr string) error {
	answered := make(chan struct{}, 1)
	l, err := dial(ctx, addr, func(h heard) {
		if h.space == receiver && h.Type == "RECEIVER_STATUS" {
			select {
			case answered <- struct{}{}:
			default:
			}
		}
	})
	if err != nil {
		return err
	}
	defer l.close()
	l.tell("receiver-0", receiver, map[string]any{"type": "GET_STATUS", "requestId": 1})
	select {
	case <-answered:
		return nil
	case <-l.closed:
		return errClosed
	case <-ctx.Done():
		return ctx.Err()
	}
}
