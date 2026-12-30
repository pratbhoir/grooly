// Run with: npm test
import test from 'node:test'
import assert from 'node:assert/strict'
import { apart } from './mix.ts'
import { lines, written } from './words.ts'

test('words typed in English letters are paired by time when the lines differ', () => {
  const was = lines('[00:10.00]एक\n[00:20.00]दो\n[00:30.00]तीन', true)
  const typed = lines('[00:02.00]Intro\n[00:10.80]Ek\n[00:19.20]Do\n[00:45.00]Char\n[00:46.00]Paanch', true)
  assert.deepEqual(written(was, typed, true, 'both').map((l) => [l.text, l.was]), [['Intro', undefined], ['Ek', 'एक'], ['Do', 'दो'], ['Char', undefined], ['Paanch', undefined]])
  assert.equal(written(was, typed, true, 'letters'), typed)
  assert.equal(written(was, typed, true, 'original'), was)
  assert.equal(written(was, [], true, 'both'), was)
})
test('words without times are paired only when the lines match up', () => {
  const was = lines('एक\n\nदो', false)
  assert.deepEqual(written(was, lines('Ek\nDo', false), false, 'both').map((l) => l.was), ['एक', 'दो'])
  assert.deepEqual(written(was, lines('Ek\nDo\nTeen\nChar', false), false, 'both').map((l) => l.was), [undefined, undefined, undefined, undefined])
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
