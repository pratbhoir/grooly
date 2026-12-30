// Command demo makes a small library of invented, silent songs with drawn covers, for trying Grooly.
//
//	go run ./tone/demo FOLDER
package main

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"log"
	"math"
	"math/rand/v2"
	"os"
	"path/filepath"

	"go.senan.xyz/taglib"
)

type album struct {
	artist, name, genre, year string
	songs                     []string
}

var albums = []album{
	{"Mira Vale", "Paper Lanterns", "Indie Pop", "2024", []string{"Window Seat", "Paper Lanterns", "Slow Trains", "Almost Home", "The Long Way Round to Your House in the Rain"}},
	{"Mira Vale", "Blue Hour", "Indie Pop", "2021", []string{"Blue Hour", "Kitchen Radio", "Salt", "Undertow"}},
	{"The Northern Lines", "Cartographer", "Rock", "2019", []string{"Cartographer", "Signal Fires", "Meridian", "Black Ice", "Last Bus North"}},
	{"The Northern Lines", "Weather Report", "Rock", "2022", []string{"Weather Report", "Cloudbreak", "Pressure Drop Off"}},
	{"Jassa Rehal", "Pind Diyan Raahan", "Punjabi Folk", "2023", []string{"Pind Diyan Raahan", "Chann Tere Naal", "Mitti Di Khushboo", "Saun Da Mahina"}},
	{"Jassa Rehal", "Dhol Nights", "Bhangra", "2025", []string{"Dhol Nights", "Nach Lai", "Balle Shava"}},
	{"Ilse Brandt", "Rooms", "Classical", "2018", []string{"Room I", "Room II", "Room III", "Room IV"}},
	{"Kaito Mori", "Neon Harbour", "Electronic", "2020", []string{"Neon Harbour", "Pier 9", "Night Ferry", "Afterglow"}},
	{"Kaito Mori", "Tidal", "Electronic", "2024", []string{"Tidal", "Low Orbit", "Glass"}},
	{"Rosa Ibarra", "Azul", "Latin", "2017", []string{"Azul", "Luna de Papel", "Volver al Mar", "Domingo"}},
	{"Dele & The Sundays", "Sunday Service", "Soul", "1998", []string{"Sunday Service", "Good Thing", "Hold the Door", "Porch Light"}},
	{"Dele & The Sundays", "Golden Hour", "Soul", "1995", []string{"Golden Hour", "Sweet Talk", "Ain't No Hurry"}},
	{"Anaya Kulkarni", "Chandni", "Hindi Pop", "2023", []string{"Chandni", "Dheere Dheere", "Khwabon Ka Shehar", "Baarish"}},
	{"Fenwick", "Small Machines", "Hip-Hop", "2022", []string{"Small Machines", "Receipts", "Elevator Music", "No Signal"}},
	{"Oona Lark", "Birdsong for Beginners", "Folk", "2016", []string{"Wren", "Heron", "Swift", "Nightjar"}},
	{"Oona Lark", "Winter Coats", "Folk", "1999", []string{"Winter Coats", "Candle", "Frostwork"}},
}

func main() {
	if len(os.Args) != 2 {
		log.Fatal("usage: demo FOLDER")
	}
	for i, a := range albums {
		c := cover(i)
		for n, s := range a.songs {
			dir := filepath.Join(os.Args[1], a.artist, a.name)
			must(os.MkdirAll(dir, 0o755))
			base := filepath.Join(dir, fmt.Sprintf("%02d %s", n+1, s))
			must(os.WriteFile(base+".mp3", silence(150+(i*37+n*53)%130, byte(i), byte(n)), 0o644))
			must(taglib.WriteTags(base+".mp3", map[string][]string{"TITLE": {s}, "ARTIST": {a.artist}, "ALBUMARTIST": {a.artist}, "ALBUM": {a.name}, "GENRE": {a.genre}, "DATE": {a.year}, "TRACKNUMBER": {fmt.Sprint(n + 1)}}, taglib.Clear))
			must(taglib.WriteImage(base+".mp3", c))
			if n == 0 {
				must(os.WriteFile(base+".lrc", []byte(words(a.genre)), 0o644))
			}
		}
	}
	fmt.Println("done")
}

func must(err error) {
	if err != nil {
		log.Fatal(err)
	}
}

func silence(seconds int, a, b byte) []byte {
	var o bytes.Buffer
	for i := range seconds * 1000 / 26 {
		f := make([]byte, 104) // MPEG-1 layer 3, 32 kbps, 44.1 kHz
		copy(f, []byte{0xFF, 0xFB, 0x10, 0x00})
		f[60], f[61], f[62] = a, b, byte(i)
		o.Write(f)
	}
	return o.Bytes()
}

func words(genre string) string {
	l := []string{"The kettle sings before the sun", "And every street is still undone", "I left the window half ajar", "To hear the morning from afar", "", "So take the slow train, take your time", "The hills will wait, the bells will chime", "We'll write our names on paper light", "And let them drift into the night"}
	if genre == "Punjabi Folk" {
		l = []string{"ਪਿੰਡ ਦੀਆਂ ਰਾਹਾਂ ਤੇ ਤੁਰਦੇ", "ਮਿੱਟੀ ਦੀ ਖੁਸ਼ਬੂ ਆਉਂਦੀ", "ਚੰਨ ਵੀ ਅੱਜ ਸਾਡੇ ਨਾਲ ਏ", "ਰਾਤ ਕਹਾਣੀ ਸੁਣਾਉਂਦੀ"}
	}
	s := ""
	for i := range 30 {
		at := 2 + i*5
		s += fmt.Sprintf("[%02d:%02d.00]%s\n", at/60, at%60, l[i%len(l)])
	}
	return s
}

// cover paints soft blobs of colour, a different picture for each number.
func cover(n int) []byte {
	r := rand.New(rand.NewPCG(uint64(n), 11))
	type blob struct{ x, y, s, r, g, b float64 }
	hue := float64(n*67%360) / 60
	rgb := func(h, v float64) (float64, float64, float64) {
		k := func(o float64) float64 {
			d := math.Mod(h+o, 6)
			return v * (1 - .62*math.Max(0, math.Min(1, math.Min(d, 4-d))))
		}
		return k(5), k(3), k(1)
	}
	var bl []blob
	for i := range 6 {
		a, b, c := rgb(hue+float64(i%3)*.7, .35+.65*r.Float64())
		bl = append(bl, blob{r.Float64(), r.Float64(), .05 + .12*r.Float64(), a, b, c})
	}
	m := image.NewRGBA(image.Rect(0, 0, 600, 600))
	for y := range 600 {
		for x := range 600 {
			var w, a, b, c float64
			for _, q := range bl {
				dx, dy := float64(x)/600-q.x, float64(y)/600-q.y
				k := math.Exp(-(dx*dx + dy*dy) / q.s)
				w, a, b, c = w+k, a+k*q.r, b+k*q.g, c+k*q.b
			}
			e := 1.0
			if n%3 == 0 && math.Hypot(float64(x)-300, float64(y)-300) < 150 {
				e = 1.35
			} else if n%3 == 1 && (x/75+n)%4 == 0 {
				e = .72
			} else if n%3 == 2 && y > 300+int(60*math.Sin(float64(x)/70+float64(n))) {
				e = .6
			}
			f := func(v float64) uint8 { return uint8(math.Min(255, 255*v/w*e)) }
			m.Set(x, y, color.RGBA{f(a), f(b), f(c), 255})
		}
	}
	var o bytes.Buffer
	must(jpeg.Encode(&o, m, nil))
	return o.Bytes()
}
