// Run with: npm test
import test from 'node:test'
import assert from 'node:assert/strict'
import { rowOf, rowTitle, stageNow, tipsOf, unseen, type HomeInfo, type Recent } from './home.ts'
import { sourceOf } from './source.ts'
import { apartBy, chosen, inside, names, type Passable } from './choose.ts'
import { apart } from './mix.ts'
import { fits, movedTo, moves, rows, same, ticked, toSend, toWrite, type Edit, type Hit } from './editing.ts'
import { lines, written } from './words.ts'
import { canDelete, deleting, group, inTracked, isCancel, isTracked } from './tracking.ts'
import { moved } from './moved.ts'
import { Turns } from './turns.ts'
import { browserOf, reportAt } from './about.ts'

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
test('cleaning up counts a song once and keeps to the folder', () => {
  const l: Passable[] = [
    { id: '1', state: 'check', unlikely: true, folder: '/m/one' }, { id: '2', state: 'check', unlikely: false, folder: '/m/one/sub' },
    { id: '3', state: 'none', unlikely: false, folder: '/m/onetwo' }, { id: '4', state: 'sure', unlikely: false, folder: '/m/three' }]
  const no = { unlikely: false, none: false, all: false, folder: '' }
  assert.deepEqual(chosen(l, no), [])
  assert.deepEqual(chosen(l, { ...no, unlikely: true, folder: '/m/one' }), ['1', '2'])
  assert.deepEqual(chosen(l, { ...no, none: true }), ['3'])
  assert.deepEqual(chosen(l, { ...no, all: true, unlikely: true }), ['1', '2', '4'])
  assert.ok(inside('D:\\m\\a\\b', 'D:\\m\\a') && !inside('D:\\m\\ab', 'D:\\m\\a') && inside('D:\\a', 'D:\\') && inside('/a', '/'))
})
test('folders that would read the same are named in full', () => {
  const n = names(['/x/a/b', '/y/a/b', '/x/c'])
  assert.deepEqual(['/x/a/b', '/y/a/b', '/x/c'].map(n), ['/x/a/b', '/y/a/b', 'x / c'])
})
test('how far a match is off, in words', () => {
  assert.deepEqual([-25000, 21000, 185000].map(apartBy), ['25 seconds shorter', '21 seconds longer', 'about 3 minutes longer'])
})
test('a request is tracked only after the owner said yes', () => {
  const r = (more: object) => ({ state: 'ready', follow: '', wanted: false, archived: 0, reported: 0, ...more }) as unknown as Parameters<typeof group>[0]
  assert.ok(!isTracked(r({ state: 'asked', follow: 'ask', wanted: true })) && !inTracked(r({ state: 'asked', follow: 'ask', wanted: true })))
  assert.ok(isTracked(r({ follow: 'auto' })) && inTracked(r({ wanted: true })) && !inTracked(r({})) && !isTracked(r({ state: 'declined', follow: 'ask' })))
  assert.equal(group(r({ wanted: true })), 'Open')
  assert.equal(group(r({ follow: 'ask' })), 'Ready')
})
test('favourites are saved in the order they were chosen', async () => {
  const t = new Turns(), sent: string[] = []
  let shown = false, busy = 0
  const later = (what: string, fail = false) => async () => { assert.equal(++busy, 1); await new Promise((r) => setTimeout(r, 5)); busy--; sent.push(what); if (fail) throw new Error('away') }
  const show = (on: boolean) => { shown = on }
  const soon = () => new Promise((r) => setTimeout(r, 1))
  const first = t.set('a', true, later('put'), show)
  await soon()
  await Promise.all([first, t.set('a', false, later('skipped'), show), t.set('a', true, later('put again'), show)])
  assert.deepEqual([sent, shown], [['put', 'put again'], true])
  await assert.rejects(t.set('a', false, later('del', true), show), /away/)
  assert.equal(shown, true, 'goes back to what the server has')
  // The first fails, but the listener has already chosen again: no message, and the last choice stands.
  const failing = t.set('a', false, later('del', true), show)
  await soon()
  await Promise.all([failing, t.set('a', true, later('put'), show)])
  assert.equal(shown, true)
  await assert.rejects(Promise.all([t.set('b', true, later('put', true), show), t.set('b', false, later('del', true), show)]), /away/)
  assert.equal(shown, false)
})

// ---------- One song, edited
const field = (value: string, from = 'file', file = value, base = file) => ({ value, from, file, base, plain: file })
const song = (more: Partial<Edit> = {}): Edit => ({
  fields: { title: field('salt (site)'), artist: field('Mara Voss'), album: field('Low Tide'), albumArtist: field(''), year: field('', ''), no: field('2'), disc: field('1'), genre: field('Folk', 'you', 'Pop'), lang: field('English', 'folder', '', 'English') },
  edited: true, kept: false, version: 'v', albumId: '1', albumSongs: 6, last: null, song: {} as Edit['song'], files: [], cover: '', lacks: false, query: '', online: true, covers: true, apple: false, ...more,
})
const values = (e: Edit, more: Record<string, string> = {}) => ({ ...Object.fromEntries(Object.entries(e.fields).map(([k, f]) => [k, f.value])), ...more })
const hit = (more: Partial<Hit> = {}): Hit => ({ title: '', artists: [], album: '', year: 0, kind: '', sources: [], off: 0, far: false, group: 'g', to: { title: 'Salt', artist: 'Mara Voss; Theo Lind', album: 'Low Tide', albumArtist: 'Mara Voss', year: '2023', genre: 'Indie pop' }, ...more })

test('empty and wrong details are ticked, never what a person typed', () => {
  const e = song(), l = rows(e, values(e), {}, hit(), false)
  assert.deepEqual(l.map((r) => r.k), ['title', 'artist', 'albumArtist', 'year', 'genre', 'cover'])
  assert.deepEqual([...ticked(l, hit())].sort(), ['albumArtist', 'artist', 'cover', 'title', 'year'])
  assert.equal(l.find((r) => r.k === 'genre')!.note, 'you typed this')
  assert.equal(ticked(l, hit({ far: true })).size, 0)
  const typed = rows(e, values(e, { title: 'Salz' }), { title: 'you typed this' }, hit(), false)
  assert.equal(ticked(typed, hit()).has('title'), false)
})
test('a cover of another album is not ticked, and moving a song is said', () => {
  const e = song(), other = hit({ to: { album: 'Rainy Day Mix', title: 'Salt' } }), l = rows(e, values(e), {}, other, false), t = ticked(l, other)
  assert.equal(t.has('album') || t.has('cover'), false)
  assert.equal(fits(l, t), false)
  assert.equal(moves(l, new Set(['album'])), true)
  assert.equal(moves(l, t), false)
  assert.equal(rows(e, values(e), {}, hit(), true).at(-1)!.blank, false)
  assert.equal(rows(song({ covers: false }), values(e), {}, hit(), false).some((r) => r.k === 'cover'), false)
})
test('only what was typed or taken is written, never a guess', () => {
  const e = song()
  assert.deepEqual(toWrite(e, values(e), null), ['genre'])
  assert.deepEqual(toWrite(e, values(e, { year: '2023', lang: 'Hindi' }), { src: 'x', from: 'g' }), ['year', 'genre', 'lang', 'cover'])
  assert.deepEqual(toWrite(e, values(e, { genre: 'Pop' }), null), [])
  assert.deepEqual(toWrite(e, values(e, { genre: 'Pop' }), { src: '', use: 'file' }), [])
  assert.deepEqual(toWrite(song({ lacks: true }), values(e, { genre: 'Pop' }), null), ['cover'])
})
test('naming the album artist does not move a song, another album does', () => {
  const e = song({ lacks: true })
  assert.equal(movedTo(e, values(e, { albumArtist: 'mara voss' })), false)
  assert.equal(movedTo(e, values(e, { albumArtist: 'Various Artists' })), true)
  assert.equal(movedTo(e, values(e, { album: 'Rainy Day Mix' })), true)
  assert.deepEqual(toWrite(e, values(e, { genre: 'Pop', album: 'Rainy Day Mix' }), null, false, true), ['album'])
})
test('going back to the file takes the correction away', () => {
  const e = song()
  assert.deepEqual(toSend(e, values(e, { genre: 'Pop', title: ' Salt ', year: '2023' }), new Set(['year']), false), { set: { title: { value: 'Salt', online: false }, year: { value: '2023', online: true } }, back: ['genre'], all: false })
  assert.deepEqual(toSend(e, values(e, { genre: 'Pop', lang: '' }), new Set(), true), { set: {}, back: [], all: true })
})
test('spellings that sound the same are the same', () => {
  assert.ok(same('Beyoncé & Co', 'beyonce and co'))
  assert.ok(!same('की', 'का'))
  assert.ok(!same('', 'x') && !same('!', '?'))
})
test('deleting a request says what ends and what stays', () => {
  const r = (o: object) => ({ by: 'Riya', state: 'ready', here: 0, playlist: '0', follow: '', reported: 0, wanted: false, archived: 0, ...o }) as never
  const say = (l: never[], me: string, owner: boolean) => deleting(l, me, owner).map((x) => (x.stays ? '+' : '-') + x.text)
  const going = r({ state: 'approved', here: 14, playlist: '7', follow: 'auto' }), asked = r({ state: 'asked', here: 1 })
  assert.deepEqual(say([going], 'Asha', true), ['-Songs that are not here yet are not downloaded', '-Tracking stops: songs added to the playlist later are not noticed', '-Riya will not see it any more either', '+14 songs and the playlist stay'])
  assert.deepEqual(say([asked], 'Riya', false), ['-The owner does not see it any more', '+1 song stays'])
  assert.deepEqual(say([asked, going, r({ by: 'Asha', here: 3, playlist: '8' })], 'Asha', true), ['-Songs that are not here yet are not downloaded', '-Nothing is downloaded for the one that waits for an answer', '-Tracking stops for the playlists among them', '-Riya will not see them any more either', '+Songs that are here and the playlists stay'])
  assert.deepEqual([canDelete(going, true), canDelete(going, false), canDelete(asked, false), isCancel([asked], false), isCancel([asked], true)], [true, false, true, true, false])
})
test('old addresses lead to the pages that have moved', () => {
  assert.deepEqual(['/history', '/server?tab=Requests', '/server?tab=Requests&open=5', '/server?tab=Requests&view=settings', '/add?tab=mine', '/add?tab=mine&open=5', '/add', '/add?url=x', '/server?tab=Folders', '/requests?open=5'].map(moved),
    ['/library?tab=History', '/requests', '/requests?open=5', '/server?tab=Downloads', '/requests?whose=mine', '/requests?open=5', '', '', '', ''])
})

test('a play names what it was started from, but never a search or a folder', () => {
  const of = (href: string) => { const s = sourceOf({ href }, '7'); return s.kind + ':' + s.id }
  assert.equal(of('/album/12'), 'album:12')
  assert.equal(of('/playlist/9'), 'playlist:9')
  assert.equal(of('/mix/' + encodeURIComponent('genre:R&B / Soul')), 'mix:genre:R&B / Soul')
  assert.equal(of('/library?tab=Songs&by=liked'), 'liked:')
  for (const h of ['/search?q=secret', '/library?tab=Folders&path=C%3A%2Fsecret', '/library?tab=Songs', '/', '/mix/%E0%A4%A']) assert.equal(of(h), 'song:7')
  assert.deepEqual(sourceOf(null, '7'), { kind: 'song', id: '7' })
})

test('the home page changes with what was played', () => {
  const a = (key: string) => ({ key, title: key, sub: '', covers: [], color: 0, count: 1 })
  const l = ['mix1', 'mix2', 'mix3', 'repeat', 'new', 'back', 'lang:Hindi', 'genre:Rock', 'decade:1990'].map(a)
  assert.deepEqual(rowOf(l, 'regular').map((x) => x.key), ['mix1', 'mix2', 'mix3', 'repeat', 'back', 'lang:Hindi', 'genre:Rock'])
  assert.equal(rowOf(l.slice(3), 'away')[0].key, 'back')
  assert.equal(rowTitle(l.slice(6), 'new'), 'Start with a mood or language')
  assert.equal(rowTitle([a('liked')], 'new'), 'Start here')
  assert.equal(stageNow('new', true), 'start')
  assert.equal(stageNow('off', true), 'off')
  const h = { closed: [], artists: 0 } as unknown as HomeInfo
  assert.deepEqual(tipsOf(h, 'new', true), ['bring', 'phone'])
  assert.deepEqual(tipsOf(h, 'start', false), ['pick', 'bring', 'phone'])
  assert.deepEqual(tipsOf({ ...h, closed: ['bring'], artists: 2 }, 'start', false), ['phone'])
  for (const s of ['regular', 'away', 'guest', 'empty'] as const) assert.deepEqual(tipsOf(h, s, false), [])
  const r = [{ kind: 'album', id: '1', covers: ['1'] }, { kind: 'playlist', id: '9', covers: ['2'] }, { kind: 'song', id: '8', covers: ['3'] }] as unknown as Recent[]
  assert.deepEqual(unseen(['1', '2', '3', '4', '5'].map((id) => ({ id })), r, { albumId: '4' } as never, 7).map((x) => x.id), ['2', '5'])
})

test('a problem report names the versions and nothing else', () => {
  const win = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36'
  assert.equal(browserOf(win), 'Chrome on Windows')
  assert.equal(browserOf(win + ' Edg/143.0.0.0'), 'Edge on Windows')
  assert.equal(browserOf('Mozilla/5.0 (X11; Linux x86_64; rv:146.0) Gecko/20100101 Firefox/146.0'), 'Firefox on Linux')
  assert.equal(browserOf('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15'), 'Safari on macOS')
  assert.equal(browserOf('Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/143.0 Mobile/15E148 Safari/604.1'), 'Chrome on iOS')
  assert.equal(browserOf('Mozilla/5.0 (Linux; Android 16) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0 Mobile Safari/537.36'), 'Chrome on Android')
  assert.equal(browserOf(''), 'Another browser')
  const u = new URL(reportAt('Grooly 0.3.0, Firefox on Linux'))
  assert.equal(u.origin + u.pathname, 'https://github.com/pratbhoir/grooly/issues/new')
  assert.deepEqual([...u.searchParams.keys()], ['body'])
  assert.ok(u.searchParams.get('body')!.endsWith('**Versions**\nGrooly 0.3.0, Firefox on Linux\n'))
})
