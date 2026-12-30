package lyric

import (
	"strings"
	"testing"
)

func TestAdverts(t *testing.T) {
	for _, s := range []string{"www.SongsPK.info\nwww.SongsPK.info", "gortha_ii@ferialaw.com", "HotNewHipHop.com", "YRICS", "C-MOB EXCLUSIVE @ YOUNGMONEYWEB.COM",
		"www.DJMaza.Com\nExclusivE Album Released At www.DJMaza.Com\nwww.DJMaza.Com", "WWW.iM1MUSIC.NET\nWWW.iM1MUSIC.NET // ONLY THE HOTTEST JAMS!!\nWWW.iM1MUSIC.NET",
		"[00:00.00]www.site.com\n[00:05.00]Downloaded from www.site.com", "", "\n\n", "[ar:Someone]\n[ti:Song]", "Lyrics provided by Someone", "https://t.me/songs/1 Join us on Telegram for more"} {
		if got := Tidy(s); got != "" {
			t.Errorf("%q left %q", s, got)
		}
	}
	for in, want := range map[string]string{
		"www.x.com\nHello there my friend\nHow are you today\nDownloaded from www.x.com":                                    "Hello there my friend\nHow are you today",
		"One two\nThree four\nI'm on facebook.com all day\nFive six":                                                        "One two\nThree four\nI'm on facebook.com all day\nFive six",
		"One two\r\nThree four\r\rwww.x.net\rFive six\r\n":                                                                  "One two\nThree four\n\nFive six",
		"Hold me.To the end\nStay in.Me too\nGo":                                                                            "Hold me.To the end\nStay in.Me too\nGo",
		"[00:00.00]One two\n[00:00.00]Three four\n[00:00.00]Five six":                                                       "One two\nThree four\nFive six",
		"[by:www.x.com]\n[00:01.00]One\n[00:02.00]Two\n[00:03.00]Three":                                                     "[00:01.00]One\n[00:02.00]Two\n[00:03.00]Three",
		"[offset:+500]\n[00:01.00]One\n[00:02.00]Two\n[00:03.00]Three":                                                      "[offset:+500]\n[00:01.00]One\n[00:02.00]Two\n[00:03.00]Three",
		"12 ContributorsTranslationsEspañolSong Lyrics[Verse 1]\nOne two\nYou might also like\nThree four\nFive six34Embed": "[Verse 1]\nOne two\nThree four\nFive six",
		"Don&#39;t go<br>Please stay here<br/>I need you now":                                                               "Don't go\nPlease stay here\nI need you now",
		"桜が咲く季節に君と歩いた":                                                                                                      "桜が咲く季節に君と歩いた",
	} {
		if got := Tidy(in); got != want {
			t.Errorf("%q\n got %q\nwant %q", in, got, want)
		}
	}
}

func TestTimes(t *testing.T) {
	for in, want := range map[string]bool{"[00:01.00]a\n[00:02.00]b": true, "[00:00.00]a\n[00:00.00]b": false, "a\nb": false, "[1:02]a\n[1:05]b\n[1:09]c": true,
		"[00:01.00]a\nb\nc\nd\ne": false, "[00:01.00][00:09.00][00:20.00]a": true, "[Chorus]\na": false} {
		if Timed(in) != want {
			t.Error(in)
		}
	}
	if Fits("[04:00.00]a\n[04:30.00]b", 200000) || !Fits("[03:10.00]a\n[03:21.00]\n[09:00.00]", 200000) || !Fits("a", 5) {
		t.Error("fits")
	}
	if got := Decode([]byte("Don\x92t")); got != "Don’t" {
		t.Error(got)
	}
	if got := Decode([]byte{0xFF, 0xFE, 'H', 0, 'i', 0, 0x05, 0x09}); got != "Hiअ" {
		t.Error(got)
	}
	if got := Decode([]byte("\ufeffé")); got != "é" {
		t.Error(got)
	}
}

func TestTitles(t *testing.T) {
	for _, x := range [][3]string{
		{"Abdul Hannan - Haaray | Prod by Shahmeer Raza Khan (Official Music Video)", "Abdul Hannan", "Haaray"},
		{"Tu Hai Kahan by AUR | تو ہے کہاں feat. ZAYN (Official Music Video)", "AUR", "Tu Hai Kahan"},
		{"Hasan Raheem - Wishes ft Talwiinder | Prod by Umair (Official Lyric Video)", "Hasan Raheem", "Wishes"},
		{"Saiyaara (Movie: Saiyaara)", "Faheem Abdullah, Tanishk Bagchi", "Saiyaara"}, {"Soni Soni (From \"Ishq Vishk Rebound\")", "Darshan Raval", "Soni Soni"},
		{"Kiliye Kiliye - Afrobeat Mix", "S. Janaki", "Kiliye Kiliye - Afrobeat Mix"}, {"In My Head (Calle-A Remix)", "Jason Derulo", "In My Head (Calle-A Remix)"},
		{"Huzur (Reprise)", "Rusha & Blizza", "Huzur (Reprise)"}, {"When You're Gone Ft. Melanie C", "Bryan Adams", "When You're Gone"}, {"03. Faint", "Linkin Park", "Faint"},
		{"Kaise Bataaoon [Cantabile] - www.Songs.PK", "X", "Kaise Bataaoon [Cantabile]"}, {"DJ Got Us (Feat. Pitbull) (Final Version)", "Usher", "DJ Got Us"}, {"DJ Got Us (Feat. Pit", "Usher", "DJ Got Us"},
		{"www.x.com", "X", "www.x.com"}, {"21 Guns", "Green Day", "21 Guns"}, {"99 Problems", "Jay-Z", "99 Problems"}, {"Stand by Me", "Ben E. King", "Stand by Me"}, {"(Lyrics)", "X", "(Lyrics)"}, {"Let It Be - Remastered 2009", "The Beatles", "Let It Be"},
	} {
		if got := Title(x[0], x[1]); got != x[2] {
			t.Errorf("%s: %s", x[0], got)
		}
	}
	for in, want := range map[string]string{"Hassan & Roshaan, Amna Riaz": "Hassan & Roshaan", "A feat. B": "A", "Earth, Wind & Fire": "Earth", "AC/DC": "AC", "": ""} {
		if got := Artist(in); got != want {
			t.Error(in, got)
		}
	}
}

const (
	urduA  = "[00:10.00]دریا کے پار چھوٹا سا گھر ہے\n[00:20.00]ہوا میرا نام لیتی ہے ہر شام\n[00:30.00]رات بھر چراغ جلتا رہتا ہے"
	latinA = "[00:10.20]Darya ke paar chhota sa ghar hai\n[00:20.10]Hawa mera naam leti hai har shaam\n[00:30.90]Raat bhar charagh jalta rehta hai"
	trans  = "[00:10.20]There is a small house over the river\n[00:20.10]The wind calls my name every evening\n[00:30.90]And the lamp is burning all of the night"
)

func TestPick(t *testing.T) {
	s := Song{Title: "Ahista Ahista", Artist: "Kazinama, Musarrat Nazir", Ms: 177748}
	f := func(title, artist string, sec float64, text string) Found {
		x := Found{TrackName: title, ArtistName: artist, Duration: sec}
		if strings.HasPrefix(text, "[") {
			x.SyncedLyrics = text
		} else {
			x.PlainLyrics = text
		}
		return x
	}
	plain := "Darya ke paar\nHawa mera naam\nRaat bhar charagh"
	for _, c := range []struct {
		name string
		own  string
		all  []Found
		want Words
	}{
		{"nothing", "", nil, Words{}},
		{"another singer", "", []Found{f("Ahista Ahista", "Someone Else", 177, latinA)}, Words{}},
		{"another song", "", []Found{f("Ahista", "Kazinama", 177, latinA)}, Words{}},
		{"a remix", "", []Found{f("Ahista Ahista (Lofi Mix)", "Kazinama", 177, latinA)}, Words{}},
		{"native first, English letters beside it", "", []Found{f("Ahista Ahista", "Musarrat Nazir & Kazinama", 178, latinA), f("Ahista Ahista", "Kazinama", 177.7, urduA)}, Words{Text: urduA, English: latinA}},
		{"never a translation", "", []Found{f("Ahista Ahista", "Kazinama", 178, trans), f("Ahista Ahista", "Kazinama", 177.7, urduA)}, Words{Text: urduA}},
		{"a translation loses to the words as sung", "", []Found{f("Ahista Ahista", "Kazinama", 177.7, trans), f("Ahista Ahista", "Kazinama", 178, latinA)}, Words{Text: latinA}},
		{"an English song stays English", "", []Found{f("Ahista Ahista", "Kazinama", 177.7, "[00:10.00]你好我的爱\n[00:20.00]我想念你\n[00:30.00]再见"), f("Ahista Ahista", "Kazinama", 178, trans), f("Ahista Ahista", "Kazinama", 178, trans)}, Words{Text: trans}},
		{"times beat no times", "", []Found{f("Ahista Ahista", "Kazinama", 177.7, plain), f("Ahista Ahista (feat. X)", "Kazinama", 176, latinA)}, Words{Text: latinA}},
		{"times of a longer cut are dropped, its words kept", "", []Found{f("Ahista Ahista", "Kazinama", 200, latinA)}, Words{Text: said3(latinA)}},
		{"for own words", urduA, []Found{f("Ahista Ahista", "Kazinama", 178, latinA)}, Words{Text: latinA, English: latinA}},
		{"no words at all", "", []Found{{TrackName: "Ahista Ahista", ArtistName: "Kazinama", Duration: 178, Instrumental: true}}, Words{Music: true}},
		{"an advert", "", []Found{f("Ahista Ahista", "Kazinama", 178, "www.x.com")}, Words{}},
	} {
		if got := Pick(s, c.all, c.own); got != c.want {
			t.Errorf("%s: %+v", c.name, got)
		}
	}
	if w := Pick(Song{Title: "Ahista Ahista (Instrumental)", Artist: "Kazinama", Ms: 177748}, []Found{f("Ahista Ahista (Instrumental)", "Kazinama", 177.7, latinA)}, ""); !w.Music || w.Text != "" {
		t.Error("an instrumental got words", w)
	}
	film := Song{Title: "Aas Paas Khuda", Artist: "Anjaana Anjaani", Ms: 321149}
	x := f("Aas Paas Khuda", "Rahat Fateh Ali Khan", 321, plain)
	if Pick(film, []Found{x}, "").Text != "" {
		t.Error("no link to the film")
	}
	x.AlbumName = "Anjaana Anjaani (Original Soundtrack)"
	if Pick(film, []Found{x}, "").Text == "" {
		t.Error("a song listed under its film")
	}
}

func said3(t string) string {
	l := strings.Split(t, "\n")
	for i := range l {
		l[i] = said(l[i])
	}
	return strings.Join(l, "\n")
}
