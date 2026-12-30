package lyric

import (
	"encoding/json"
	"os"
	"strings"
	"testing"
)

func one(w string) string {
	s, ok := Letters(w)
	if !ok {
		return w
	}
	return strings.ToLower(s)
}

func TestIndianWords(t *testing.T) {
	b, err := os.ReadFile("letters.words.json")
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]string
	if err := json.Unmarshal(b, &m); err != nil {
		t.Fatal(err)
	}
	for w, want := range m {
		if got := one(w); got != want {
			t.Errorf("%s: %s, want %s", w, got, want)
		}
	}
}

func TestWords(t *testing.T) {
	for _, l := range [][]string{
		{"malayalam", "കിളിയേ", "kiliye", "മണിമണിമേഘത്തോപ്പിൽ", "manimanimeghathoppil", "ഒരുമലർനുള്ളാൻ", "orumalarnullaan", "പോകും", "pokum", "അഴകിൻ", "azhakin", "അഴകേ", "azhake", "ഞാൻ", "njaan", "എന്ന്", "ennu", "പാട്ട്", "paattu", "മലരേ", "malare", "നിന്നെ", "ninne", "കണ്ണ്", "kannu", "നെഞ്ച്", "nenchu"},
		{"telugu", "నువ్వు", "nuvvu", "నేను", "nenu", "ప్రేమ", "prema", "తెలుసా", "telusa", "నా", "naa", "నీ", "nee", "నీతో", "neetho", "చూడు", "choodu", "సామజవరగమన", "saamajavaragamana", "ఇంకేం", "inkem", "కావాలే", "kaavaale", "మనసు", "manasu", "అందం", "andam"},
		{"kannada", "ನಿನ್ನ", "ninna", "ಪ್ರೀತಿ", "preethi", "ನಾನು", "naanu", "ಬೆಳಗೆದ್ದು", "belageddu", "ಯಾರ", "yaara", "ಮುಖವಾ", "mukhava", "ನೀನು", "neenu"},
		{"tamil", "நான்", "naan", "நீ", "nee", "காதல்", "kaadhal|kaathal", "உன்னை", "unnai", "என்", "en", "தள்ளிப்", "thallip", "போகாதே", "pogaathe", "இல்லை", "illai", "சொல்லு", "sollu", "வந்தேன்", "vandhen", "காற்று", "kaatru", "மச்சான்", "machaan", "பாடல்", "paadal", "மழை", "mazhai", "தங்கம்", "thangam", "நெஞ்சம்", "nenjam", "கண்", "kan", "அன்பே", "anbe", "எங்கே", "enge", "பட்டு", "pattu"},
		{"bengali", "আমি", "ami", "তোমার", "tomar", "ভালোবাসা", "bhalobasa", "মন", "mon", "কখনো", "kokhono", "আজকে", "ajke", "হয়", "hoy", "যাবো", "jabo", "চাঁদ", "chand", "সোনার", "sonar", "রং", "rong", "বাংলা", "bangla", "স্বপ্ন", "sopno", "আকাশ", "akash", "নয়", "noy"},
		{"odia", "ମନ", "mana", "ତୁମ", "tuma", "ମୋର", "mora", "ଭଲ", "bhala"},
		{"korean", "사랑", "sarang", "사랑이", "sarangi", "보고", "bogo", "싶다", "sipda", "없는", "eomneun", "같이", "gachi", "좋아", "joa", "안녕하세요", "annyeonghaseyo", "눈물", "nunmul", "독립", "dongnip", "신라", "silla", "봄날", "bomnal", "읽어", "ilgeo", "좋다", "jota", "입니다", "imnida", "한국어", "hangugeo", "밟아", "balba"},
		{"russian", "ты", "ty", "меня", "menya", "любовь", "lyubov", "моего", "moevo|moyevo", "ничего", "nichevo", "есть", "yest", "хорошо", "khorosho", "щека", "shcheka", "много", "mnogo"},
		{"greek", "αγάπη", "agapi", "μου", "mou", "και", "ke", "είναι", "ine", "μπορώ", "boro", "ευχαριστώ", "efharisto", "αύριο", "avrio", "μάτια", "matia", "ντροπή", "dropi", "πάντα", "panda", "τσάι", "tsai"},
	} {
		all := strings.Join(l, " ")
		if l[0] == "russian" {
			all += " ы"
		}
		how := cyrillicOf(all)
		for i := 1; i < len(l); i += 2 {
			got := line(l[i], how)
			got = strings.ToLower(got)
			if !strings.Contains("|"+l[i+1]+"|", "|"+got+"|") {
				t.Errorf("%s %s: %s, want %s", l[0], l[i], got, l[i+1])
			}
		}
	}
}

func TestUrdu(t *testing.T) {
	// None of these is in the list, so the rules alone have to spell them.
	for w, want := range map[string]string{"بازار": "baazaar", "مکان": "makaan", "سفید": "safeed", "نماز": "namaaz", "پیاس": "pyaas", "جگر": "jagar", "شبنم": "shabnam", "فسانہ": "fasaana", "صنم": "sanam", "بہار": "bahaar", "کبھی": "kabhi", "ناراض": "naaraaz", "مرہم": "marham", "بدنام": "badnaam", "چہروں": "chehron", "تاجدارِ": "taajdaar-e", "ھم": "hum", "ملاوے": "malaawe", "سوال": "sawaal"} {
		if got := urdu(w); !strings.Contains("|"+want+"|", "|"+got+"|") {
			t.Errorf("%s: %s, want %s", w, got, want)
		}
	}
	for a, b := range map[string]string{
		"دریا کے پار آہستہ-آہستہ":         "Dariya ke paar aahista-aahista",
		"تم نے کبھی یہ شہر دیکھا ہے؟":     "Tum ne kabhi yeh shehar dekha hai?",
		"شامِ شہر ہو نگاہِ دوست":          "Shaam-e-shehar ho nigaah-e-dost",
		"مجھے یاد آیا تھا، ہوا میں":       "Mujhe yaad aaya tha, hawa mein",
		"میں نے کہا تھا تو آ، میں تو ہوں": "Main ne kaha tha to aa, main to hoon",
		"رات بھر کیوں جاگ رہے ہیں ہم؟":    "Raat bhar kyon jaag rahe hain hum?",
	} {
		if got, _ := Letters(a); got != b {
			t.Errorf("%s\n got %s\nwant %s", a, got, b)
		}
	}
}

func TestWholeTexts(t *testing.T) {
	for a, b := range map[string]string{
		"[00:01.00] മലരേ (മലരേ)\n[00:03.00]\n[00:04.00] Hello മലരേ": "[00:01.00] Malare (malare)\n[00:03.00]\n[00:04.00] Hello malare",
		"[00:01.00]<00:01.00>मेरा <00:02.00>दिल<00:03.00>":          "[00:01.00]<00:01.00>Mera <00:02.00>dil<00:03.00>",
		"[ti:मेरा]\n[00:01.00]मेरा दिल":                             "[ti:मेरा]\n[00:01.00]Mera dil",
		"Поплыли туманы 茫茫霧":                                        "Poplyli tumany 茫茫霧",
		"Привет, мир! Ты":                                           "Privet, mir! Ty",
		"ਇਹ ਸਾਡਾ daily ਦਾ ਕੰਮ, ਯਾਰ!":                                "Eh saada daily da kamm, yaar!",
		"ਘਰ 'ਚ ਚਾਹ":                                                 "Ghar 'ch chaah",
		"मैं घर जाऊँगा।":                                            "Main ghar jaaoonga.",
		"१२ बजे":                                                    "12 baje",
	} {
		if got, ok := Letters(a); !ok || got != b {
			t.Errorf("got %q want %q", got, b)
		}
	}
	// English and Spanish have nothing to write. Japanese, Chinese, Thai, Arabic and Persian need more than rules.
	for _, a := range []string{"", "Don't stop ♪ – 1 2", "Año nuevo, straße", "桜が咲く", "我爱你", "ฉันรักเธอ", "حبيبي يا نور العين", "ای یار", "さくらさくら ты"} {
		if got, ok := Letters(a); ok {
			t.Errorf("%q gave %q", a, got)
		}
	}
	// Nothing of a script is left, whatever comes in.
	for base := rune(0x900); base < 0xD80; base += 0x80 {
		for a := rune(0); a < 0x80; a++ {
			for b := rune(0); b < 0x80; b++ {
				in := string([]rune{base + 0x15, base + a, base + b, base + 0x3E})
				got, _ := Letters(in)
				if strings.ContainsFunc(got, func(r rune) bool { return r >= base && r < base+0x80 }) {
					t.Fatalf("%q left %q", in, got)
				}
			}
		}
	}
}
