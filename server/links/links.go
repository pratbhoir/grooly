// Package links turns a pasted music link into something the server can look up.
package links

import (
	"errors"
	"net/url"
	"regexp"
	"strings"
)

// Link is a cleaned link. Tracking parts such as "si" are dropped.
type Link struct{ Service, Kind, ID, Clean string }

var (
	ytID   = regexp.MustCompile(`^[A-Za-z0-9_-]{11}$`)
	ytList = regexp.MustCompile(`^[A-Za-z0-9_-]{10,64}$`)
	ytUser = regexp.MustCompile(`^@[\p{L}\p{M}\p{N}._·-]{3,60}$`)
	ytChan = regexp.MustCompile(`^UC[A-Za-z0-9_-]{22}$`)
	ytDisc = regexp.MustCompile(`^MPREb_[A-Za-z0-9_-]{8,24}$`)
	spID   = regexp.MustCompile(`^[A-Za-z0-9]{22}$`)
	ErrBad = errors.New("not a YouTube or Spotify song, album, artist or playlist link")
)

// Read accepts only the exact hosts below, so a pasted link can never make the server call another address.
func Read(s string) (Link, error) {
	s = strings.TrimSpace(s)
	if p := strings.Split(s, ":"); len(p) == 3 && p[0] == "spotify" {
		s = "https://open.spotify.com/" + p[1] + "/" + p[2]
	}
	u, err := url.Parse(s)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.User != nil || u.Port() != "" {
		return Link{}, ErrBad
	}
	parts, q := strings.Split(strings.Trim(u.Path, "/"), "/"), u.Query()
	switch strings.ToLower(u.Hostname()) {
	case "youtu.be":
		return video(parts[0])
	case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
		switch {
		case parts[0] == "playlist" && ytList.MatchString(q.Get("list")):
			id := q.Get("list")
			return Link{"youtube", "playlist", id, "https://www.youtube.com/playlist?list=" + id}, nil
		case parts[0] == "watch":
			return video(q.Get("v"))
		case parts[0] == "shorts" && len(parts) == 2:
			return video(parts[1])
		case ytUser.MatchString(parts[0]):
			return Link{"youtube", "artist", parts[0], "https://music.youtube.com/" + url.PathEscape(parts[0])}, nil
		case len(parts) >= 2 && ytChan.MatchString(parts[1]) && (parts[0] == "channel" || parts[0] == "browse"):
			return Link{"youtube", "artist", parts[1], "https://music.youtube.com/channel/" + parts[1]}, nil
		case len(parts) == 2 && parts[0] == "browse" && ytDisc.MatchString(parts[1]):
			return Link{"youtube", "album", parts[1], "https://music.youtube.com/browse/" + parts[1]}, nil
		case len(parts) == 2 && parts[0] == "browse" && strings.HasPrefix(parts[1], "VL") && ytList.MatchString(parts[1][2:]):
			return Link{"youtube", "playlist", parts[1][2:], "https://www.youtube.com/playlist?list=" + parts[1][2:]}, nil
		}
	case "open.spotify.com":
		if len(parts) == 3 && strings.HasPrefix(parts[0], "intl-") {
			parts = parts[1:]
		}
		if len(parts) == 2 && spID.MatchString(parts[1]) && (parts[0] == "track" || parts[0] == "album" || parts[0] == "artist" || parts[0] == "playlist") {
			return Link{"spotify", parts[0], parts[1], "https://open.spotify.com/" + parts[0] + "/" + parts[1]}, nil
		}
	}
	return Link{}, ErrBad
}

func video(id string) (Link, error) {
	if !ytID.MatchString(id) {
		return Link{}, ErrBad
	}
	return Link{"youtube", "song", id, "https://www.youtube.com/watch?v=" + id}, nil
}

var noise = regexp.MustCompile(`(?i)\s*[\(\[][^\)\]]*\b(official|video|audio|lyrics?|lyrical|visuali[sz]er|hd|4k|full song)\b[^\)\]]*[\)\]]`)

// Name splits a video title into artist and song, using the channel name to tell which side is which.
func Name(title, channel string) (artist, song string) {
	title = strings.TrimSpace(noise.ReplaceAllString(title, ""))
	channel = strings.TrimSpace(strings.TrimSuffix(strings.TrimSuffix(channel, "VEVO"), " - Topic"))
	a, b, ok := strings.Cut(title, " - ")
	if !ok {
		return channel, title
	}
	a, b = strings.TrimSpace(a), strings.TrimSpace(b)
	if strings.EqualFold(b, channel) {
		return b, a
	}
	return a, b
}
