package store

import "testing"

func TestCloseness(t *testing.T) {
	w := Want{Title: "Khudi", Artist: "The Local Train", Ms: 200000, Album: "Vaaqif"}
	for name, c := range map[string]struct {
		x    Want
		sure bool
	}{
		"the same":         {Want{Title: "Khudi", Artist: "The Local Train", Ms: 201000, Album: "Vaaqif"}, true},
		"with a guest":     {Want{Title: "Khudi (feat. Someone)", Artist: "The Local Train, Someone", Ms: 200000}, true},
		"no length":        {Want{Title: "Khudi", Artist: "the local train"}, true},
		"live":             {Want{Title: "Khudi (Live)", Artist: "The Local Train", Ms: 200000}, false},
		"karaoke":          {Want{Title: "Khudi (Karaoke Version)", Artist: "The Local Train", Ms: 200000}, false},
		"by somebody else": {Want{Title: "Khudi", Artist: "Cover Band", Ms: 200000}, false},
		"much longer":      {Want{Title: "Khudi", Artist: "The Local Train", Ms: 260000}, false},
		"another song":     {Want{Title: "Choo Lo", Artist: "The Local Train", Ms: 200000}, false},
		"nobody is named":  {Want{Title: "Khudi", Ms: 200000}, false},
	} {
		if n := Closeness(w, c.x); n > 0 != c.sure {
			t.Errorf("%s: %d", name, n)
		}
	}
	same := Want{Title: "Khudi", Artist: "The Local Train", Ms: 200000}
	right, other, live := same, same, same
	right.Album, other.Album, live.Album = "Vaaqif", "Hits", "Live in Delhi"
	if a, b, c := Closeness(w, right), Closeness(w, other), Closeness(w, live); !(a > b && b > c && c > 0) {
		t.Error("the order of albums is wrong: ", a, b, c)
	}
	for id, ok := range map[string]bool{"dQw4w9WgXcQ": true, "": false, "--exec=evil": true, "dQw4w9WgXcQ&x=1": false, "dQw4w9WgX/Q": false} {
		if id == "--exec=evil" {
			ok = false // “=” is never part of an ID
		}
		if IsVideo(id) != ok {
			t.Error(id)
		}
	}
}
