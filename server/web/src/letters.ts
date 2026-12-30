// Writes Punjabi (Gurmukhi), Hindi (Devanagari) and Gujarati words in English letters,
// spelled the way song words usually are: "main ghar jaanda", not "maĩ ghara jāndā".
// The phone app has the same rules in letters.dart; its word list tests both.

const WORD = /[\u0900-\u0963\u0966-\u097F\u0A00-\u0A7F\u0A80-\u0AFF\u200C\u200D]+/g
const SCRIPT = /[\u0904-\u0939\u0958-\u0961\u0A05-\u0A39\u0A59-\u0A5E\u0A85-\u0AB9]/

export const foreign = (t: string) => SCRIPT.test(t)

export function toLetters(text: string, start = true): string {
  if (!SCRIPT.test(text)) return text
  let first = start, at = 0, out = ''
  const t = text.replace(/[।॥]/g, '.')
  const other = (s: string) => { if (/[A-Za-z0-9]/.test(s)) first = false; out += s }
  for (const m of t.matchAll(WORD)) {
    other(t.slice(at, m.index))
    at = m.index + m[0].length
    // 'ਚ is short for ਵਿੱਚ and is sung as one sound, "ch".
    const w = convert(m[0], m.index > 0 && "'’‘".includes(t[m.index - 1]))
    if (first && w) { first = false; out += w[0].toUpperCase() + w.slice(1) } else out += w
  }
  other(t.slice(at))
  return out
}

// Words whose usual spelling does not follow from their letters.
const KNOWN: Record<string, string> = {
  'ਕਿਉਂ': 'kyon', 'ਕਿਉਂਕਿ': 'kyonki', 'ਜਿਉਂ': 'jyon', 'ਗਿਆ': 'gaya', 'ੴ': 'ik onkaar',
  'वह': 'woh', 'वो': 'wo', 'यह': 'yeh', 'हम': 'hum', 'में': 'mein', 'न': 'na', 'ॐ': 'om',
  'हमसफ़र': 'humsafar', 'हमसफर': 'humsafar', 'वाला': 'wala', 'वाले': 'wale', 'वाली': 'wali',
  'आवाज़': 'aawaaz', 'आवाज': 'aawaaz',
}

// The three scripts keep the same letter at the same place in their Unicode block.
const CONSONANTS: Record<number, string> = {
  0x15: 'k', 0x16: 'kh', 0x17: 'g', 0x18: 'gh', 0x19: 'ng', 0x1a: 'ch', 0x1b: 'chh', 0x1c: 'j', 0x1d: 'jh', 0x1e: 'n',
  0x1f: 't', 0x20: 'th', 0x21: 'd', 0x22: 'dh', 0x23: 'n', 0x24: 't', 0x25: 'th', 0x26: 'd', 0x27: 'dh', 0x28: 'n',
  0x29: 'n', 0x2a: 'p', 0x2b: 'ph', 0x2c: 'b', 0x2d: 'bh', 0x2e: 'm', 0x2f: 'y', 0x30: 'r', 0x31: 'r', 0x32: 'l',
  0x33: 'l', 0x34: 'l', 0x35: 'v', 0x36: 'sh', 0x37: 'sh', 0x38: 's', 0x39: 'h',
  0x58: 'q', 0x59: 'kh', 0x5a: 'gh', 0x5b: 'z', 0x5c: 'd', 0x5d: 'dh', 0x5e: 'f', 0x5f: 'y',
}
// What a dot under a letter turns it into.
const DOTTED: Record<number, number> = { 0x15: 0x58, 0x16: 0x59, 0x17: 0x5a, 0x1c: 0x5b, 0x21: 0x5c, 0x22: 0x5d, 0x2b: 0x5e, 0x38: 0x36 }
// Vowels by the place of their sign. Long ones are doubled here and spelled later.
const SIGNS: Record<number, string> = { 0x3e: 'aa', 0x3f: 'i', 0x40: 'ii', 0x41: 'u', 0x42: 'uu', 0x43: 'ri', 0x44: 'ri', 0x45: 'e', 0x46: 'e', 0x47: 'e', 0x48: 'ai', 0x49: 'o', 0x4a: 'o', 0x4b: 'o', 0x4c: 'au' }
const VOWELS: Record<number, string> = { 0x05: 'a', 0x06: 'aa', 0x07: 'i', 0x08: 'ii', 0x09: 'u', 0x0a: 'uu', 0x0b: 'ri', 0x0d: 'e', 0x0e: 'e', 0x0f: 'e', 0x10: 'ai', 0x11: 'o', 0x12: 'o', 0x13: 'o', 0x14: 'au' }

// onset: consonants before the vowel. inherent: the unwritten "a" every consonant carries, which speech often drops.
type Syllable = { onset: string[]; vowel: string; inherent: boolean; nasal: boolean; doubled: boolean }

function convert(raw: string, clipped: boolean): string {
  const word = raw.replace(/[\u200C\u200D]/g, '')
  if (Object.hasOwn(KNOWN, word)) return KNOWN[word]
  const units = [...Array(word.length)].map((_, i) => word.charCodeAt(i))
  const gurmukhi = units.some((c) => c >= 0xa00 && c < 0xa80)
  const digits = units.map((c) => c & 0x7f).filter((p) => p >= 0x66 && p <= 0x6f).map((p) => p - 0x66).join('')
  const s = read(units, gurmukhi)
  if (!s.length) return digits
  if (clipped && s.length === 1 && s[0].inherent) s[0].vowel = ''
  dropSilent(s, gurmukhi)
  return spell(s, gurmukhi) + digits
}

function read(units: number[], gurmukhi: boolean): Syllable[] {
  const out: Syllable[] = []
  let waiting: string[] = [], doubled = false
  const close = (vowel: string, inherent = false) => {
    out.push({ onset: waiting, vowel, inherent, nasal: false, doubled })
    waiting = []
    doubled = false
  }
  for (let i = 0; i < units.length; i++) {
    let p = units[i] & 0x7f
    const after = () => (i + 1 < units.length ? units[i + 1] & 0x7f : -1)
    if (gurmukhi && p === 0x71) doubled = true
    else if (p === 0x01 || p === 0x02 || (gurmukhi && p === 0x70)) { if (out.length) out[out.length - 1].nasal = true }
    else if (gurmukhi && (p === 0x72 || p === 0x73)) { // bare vowel carriers: the sign that follows says which vowel
      const v = SIGNS[after()]
      if (v) { close(v); i++ }
    } else if (VOWELS[p]) close(VOWELS[p])
    else if (CONSONANTS[p]) {
      if (after() === 0x3c) { p = DOTTED[p] ?? p; i++ }
      const sound = gurmukhi && p === 0x5c ? 'r' : CONSONANTS[p]
      // An "h" joined below another letter is one sound with it, as in tumhaari.
      if (sound === 'h' && waiting.length && ['r', 'l', 'n', 'm'].includes(waiting[waiting.length - 1])) waiting[waiting.length - 1] += 'h'
      else waiting.push(sound)
      const next = after()
      if (next === 0x4d) { i++; if (i === units.length - 1) close('') }
      else if (SIGNS[next]) { close(SIGNS[next]); i++ }
      else close('a', true)
    } else if (p === 0x03 && !gurmukhi && out.length) { waiting.push('h'); close('') }
  }
  if (waiting.length) close('')
  return out
}

// Finds the unwritten "a" sounds that speech leaves out: "karta", not "karata".
function dropSilent(s: Syllable[], gurmukhi: boolean) {
  if (s.length > 1) {
    const last = s[s.length - 1]
    const hard = last.onset.length > 1 && ['r', 'y', 'v'].includes(last.onset[last.onset.length - 1])
    if (!last.nasal && last.onset.length) {
      if (last.inherent && !hard) last.vowel = ''
      if (gurmukhi && last.vowel === 'i') last.vowel = '' // written at the end of a Punjabi word but not said
    }
  }
  // "a" before "h" is said "eh": shehar, pehla, rehna. In Punjabi also "i", and "u" as "oh".
  if (s.length > 1 && s[1].onset.length === 1 && s[1].onset[0] === 'h' && !s[0].nasal) {
    const open = s[1].inherent || (gurmukhi && (s[1].vowel === 'i' || !s[1].vowel))
    if (open && s[0].vowel === 'a') {
      s[0].vowel = 'e'
      if (!s[1].inherent && s[1].vowel === 'i') s[1].vowel = s.length === 3 && !s[2].vowel && !s[1].nasal ? 'a' : ''
    } else if (open && gurmukhi && s[1].inherent) s[0].vowel = ({ i: 'e', u: 'o' } as Record<string, string>)[s[0].vowel] ?? s[0].vowel
  }
  for (let i = s.length - 2; i > 0; i--) {
    const x = s[i], next = s[i + 1], prev = s[i - 1]
    if (x.inherent && x.vowel === 'a' && !x.nasal && x.onset.length === 1 && prev.vowel && !prev.nasal && next.vowel && next.onset.length === 1 && !next.doubled) x.vowel = ''
  }
}

function spell(s: Syllable[], gurmukhi: boolean): string {
  let out = ''
  s.forEach((x, i) => {
    const last = i === s.length - 1, next = last ? null : s[i + 1], alone = !!next && !next.onset.length
    out += join(x.onset, x.doubled, last && !x.vowel)
    // Punjabi ਆਇਆ and ਹੋਇਆ: the short "i" between two vowels is a "y".
    if (gurmukhi && !x.onset.length && x.vowel === 'i' && !x.nasal && i > 0 && alone && s[i - 1].vowel) { out += 'y'; return }
    // Punjabi ਪਿਆਰ and ਖਿਆਲ are pyaar and khyaal.
    if (gurmukhi && i === 0 && x.vowel === 'i' && x.onset.length === 1 && alone && next!.vowel === 'aa' && !next!.nasal && s.length > 2) { out += 'y'; return }
    const end = last && !x.nasal
    out += x.vowel === 'aa' ? (end && !(!x.onset.length && i === 0) ? 'a' : 'aa')
      : x.vowel === 'ii' ? (last || alone ? 'i' : 'ee')
      : x.vowel === 'uu' ? (end || alone || (last && gurmukhi) ? 'u' : 'oo')
      : x.vowel === 'e' && last && x.nasal && !gurmukhi ? 'ei' : x.vowel
    if (x.nasal && !(last && gurmukhi && x.vowel === 'uu')) out += ['p', 'ph', 'b', 'bh', 'm'].includes(next?.onset[0] ?? '') ? 'm' : 'n'
    if (alone && !x.nasal) {
      const n = next!.vowel, v = x.vowel
      if (((v === 'i' || v === 'ii') && ['aa', 'e', 'o', 'a'].includes(n)) || (v === 'aa' && n === 'e') || (v === 'a' && (n === 'e' || n === 'ii'))) out += 'y'
    }
  })
  return out
}

function join(c: string[], doubled: boolean, end: boolean): string {
  const all = doubled && c.length ? [c[0], ...c] : c
  let out = ''
  for (let i = 0; i < all.length; i++) {
    const x = all[i], next = all[i + 1]
    if (next && (next === x || next === x + 'h')) {
      // Doubled sounds: "tth" and "cch", but "chh" and "sh" stay as they are.
      if (next === 'chh' || next === 'sh' || (next === 'ch' && end && all.length === 2)) continue
      out += x[0]
    } else if (x === 'j' && next === 'n' && !doubled) { out += 'gy'; i++ }
    else out += x === 'v' && i > 0 && all[i - 1] !== 'v' ? 'w' : x
  }
  return out
}
