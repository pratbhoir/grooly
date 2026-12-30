package links

import (
	"strings"
	"testing"
)

func TestRead(t *testing.T) {
	good := map[string]Link{
		"https://music.youtube.com/watch?v=Ae9w4z7S5UA&si=x&drli=1":                                          {"youtube", "song", "Ae9w4z7S5UA", ""},
		"https://music.youtube.com/playlist?list=PLcw4uXTGSF4DFIr8kI3VMBBkv-A7hrchu&si=x&drli=1":             {"youtube", "playlist", "PLcw4uXTGSF4DFIr8kI3VMBBkv-A7hrchu", ""},
		"https://youtu.be/eVTXPUF4Oz4?si=x":                                                                  {"youtube", "song", "eVTXPUF4Oz4", ""},
		"https://youtube.com/playlist?list=PLcw4uXTGSF4BqFIAoibzJ6hpvHnScjGhn&si=x":                          {"youtube", "playlist", "PLcw4uXTGSF4BqFIAoibzJ6hpvHnScjGhn", ""},
		"https://open.spotify.com/track/06zJUeKU5KFy50Cho6pDcr?si=x&utm_source=copy-link&sci=spotify%3Acard": {"spotify", "track", "06zJUeKU5KFy50Cho6pDcr", ""},
		"https://open.spotify.com/playlist/37i9dQZF1E4y0CRDTWps4P?si=x&pi=y":                                 {"spotify", "playlist", "37i9dQZF1E4y0CRDTWps4P", ""},
		"https://open.spotify.com/intl-de/track/06zJUeKU5KFy50Cho6pDcr":                                      {"spotify", "track", "06zJUeKU5KFy50Cho6pDcr", ""},
		" spotify:track:06zJUeKU5KFy50Cho6pDcr ":                                                             {"spotify", "track", "06zJUeKU5KFy50Cho6pDcr", ""},
		"https://www.youtube.com/watch?v=eVTXPUF4Oz4&list=PLcw4uXTGSF4BqFIAoibzJ6hpvHnScjGhn&index=3":        {"youtube", "song", "eVTXPUF4Oz4", ""},
		"https://music.youtube.com/@thelocaltrain?si=x&drli=1":                                               {"youtube", "artist", "@thelocaltrain", ""},
		"https://www.youtube.com/@LinkinPark/videos":                                                         {"youtube", "artist", "@LinkinPark", ""},
		"https://www.youtube.com/@%E0%A4%85%E0%A4%B0%E0%A4%BF%E0%A4%9C%E0%A5%80%E0%A4%A4":                    {"youtube", "artist", "@अरिजीत", ""},
		"https://music.youtube.com/channel/UCwXvxgmYjgO1PKBCXdufT4Q?si=x":                                    {"youtube", "artist", "UCwXvxgmYjgO1PKBCXdufT4Q", ""},
		"https://music.youtube.com/browse/MPREb_0zVXxrZ8Ohp":                                                 {"youtube", "album", "MPREb_0zVXxrZ8Ohp", ""},
		"https://music.youtube.com/browse/VLPLcw4uXTGSF4BqFIAoibzJ6hpvHnScjGhn":                              {"youtube", "playlist", "PLcw4uXTGSF4BqFIAoibzJ6hpvHnScjGhn", ""},
		"https://open.spotify.com/artist/4YRxDV8wJFPHPTeXepOstw?si=x":                                        {"spotify", "artist", "4YRxDV8wJFPHPTeXepOstw", ""},
	}
	for in, want := range good {
		got, err := Read(in)
		if err != nil || got.Service != want.Service || got.Kind != want.Kind || got.ID != want.ID || strings.Contains(got.Clean, "si=") {
			t.Errorf("%s: %+v %v", in, got, err)
		}
	}
	for _, in := range []string{"", "hello", "https://youtube.com.evil.example/watch?v=eVTXPUF4Oz4", "https://evil.example/?u=https://youtu.be/eVTXPUF4Oz4", "http://youtu.be@127.0.0.1/eVTXPUF4Oz4", "https://youtu.be:8080/eVTXPUF4Oz4", "file:///etc/passwd", "https://youtu.be/", "https://youtu.be/short", "https://open.spotify.com/show/06zJUeKU5KFy50Cho6pDcr", "https://www.youtube.com/@", "https://www.youtube.com/@a/../../x?y", "https://music.youtube.com/channel/UCshort", "https://music.youtube.com/browse/FEmusic_home", "https://music.youtube.com.evil.example/@thelocaltrain"} {
		if l, err := Read(in); err == nil {
			t.Errorf("accepted %q as %+v", in, l)
		}
	}
}

func TestName(t *testing.T) {
	for _, c := range [][4]string{ // the first two are the real answers for the links the user sent
		{"Kal X Aasa Kooda X Majboor", "Nirvair Cheema - Topic", "Nirvair Cheema", "Kal X Aasa Kooda X Majboor"},
		{"In The End [Official HD Music Video] - Linkin Park", "Linkin Park", "Linkin Park", "In The End"},
		{"Linkin Park - Numb (Official Music Video)", "Linkin Park", "Linkin Park", "Numb"},
		{"Song (Live at Home)", "Someone", "Someone", "Song (Live at Home)"},
	} {
		if a, s := Name(c[0], c[1]); a != c[2] || s != c[3] {
			t.Errorf("%q: got %q / %q", c[0], a, s)
		}
	}
}
