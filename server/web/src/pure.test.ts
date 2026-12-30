// Run with: npm test
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { toLetters } from './letters.ts'
import { apart } from './mix.ts'

test('English letters agree with the phone app', () => {
  const t = readFileSync(new URL('./letters.words.json', import.meta.url), 'utf8')
  for (const [w, want] of Object.entries(JSON.parse(t) as Record<string, string>)) assert.equal(toLetters(w, false), want, w)
})
test('whole lines keep their English and punctuation', () => {
  for (const [a, b] of [['ਇਹ ਸਾਡਾ daily ਦਾ ਕੰਮ, ਯਾਰ!', 'Eh saada daily da kamm, yaar!'], ["ਘਰ 'ਚ ਚਾਹ", "Ghar 'ch chaah"], ['Bombay ਦੀ ਗੱਲ', 'Bombay di gall'], ['मैं घर जाऊँगा।', 'Main ghar jaaoonga.'], ['१२ बजे', '12 baje'], ["Don't stop ♪", "Don't stop ♪"], ['', ''], ['میرا دل', 'میرا دل']]) assert.equal(toLetters(a), b)
})
test('nothing of the script is left, whatever comes in', () => {
  for (const base of [0x900, 0xa00, 0xa80]) for (let a = 0; a < 128; a++) for (let b = 0; b < 128; b++) {
    const t = String.fromCharCode(base + 0x15, base + a, base + b, base + 0x3e)
    assert.ok(!/[\u0900-\u097F\u0A00-\u0AFF]/.test(toLetters(t)), t)
  }
})
const songs = (o: Record<string, number>) => Object.entries(o).flatMap(([a, n]) => [...Array(n)].map((_, i) => ({ artistId: a, i })))
const runs = (l: { artistId: string }[], last = '') => l.filter((s, i) => s.artistId === (i ? l[i - 1].artistId : last)).length
test('artists are kept apart whenever it is possible', () => {
  for (let n = 0; n < 400; n++) {
    assert.equal(runs(apart(songs({ a: 5, b: 3, c: 2 }))), 0)
    assert.equal(runs(apart(songs({ a: 5, b: 4 }))), 0)
    assert.equal(runs(apart(songs({ a: 4, b: 2, c: 2 }), 'a'), 'a'), 0)
    assert.equal(runs(apart(songs({ a: 30, b: 1, c: 7, d: 12, e: 10 }), 'b'), 'b'), 0)
  }
})
test('no song is lost, and one artist alone still plays', () => {
  const l = songs({ a: 9, b: 1 }), r = apart(l)
  assert.equal(r.length, 10)
  assert.equal(new Set(r).size, 10)
  assert.equal(apart(songs({ a: 4 }), 'a').length, 4)
  assert.deepEqual(apart([]), [])
})
test('every song can come first', () => {
  const seen = new Set<string>()
  for (let n = 0; n < 3000; n++) { const s = apart(songs({ a: 2, b: 2, c: 2 }))[0]; seen.add(s.artistId + s.i) }
  assert.equal(seen.size, 6)
})
test('a large library shuffles quickly', () => {
  const l = [...Array(40000)].map((_, i) => ({ artistId: String(i % 9000) })), t = performance.now()
  apart(l)
  assert.ok(performance.now() - t < 400)
})
