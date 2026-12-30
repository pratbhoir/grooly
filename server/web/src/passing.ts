// Passing over matches and problems. Each says what it did and offers to undo exactly that.
import { many, post, put } from './api'
import { notes, over, trying } from './state.svelte'

type Ids = { ids: string[] }
export type Dropped = { id: string; kind: string }

export async function pass(ids: string[], never: boolean, name = '', done?: () => unknown) {
  const r = await trying(() => post<Ids>('/found/pass', { ids, never }))
  if (!r) return false
  const what = r.ids.length === 1 && name ? `“${name}”` : many(r.ids.length, 'song')
  if (r.ids.length) notes.say(never ? `${what} will not be suggested again` : `Skipped ${what}`, { label: 'Undo', run: async () => { if (await trying(() => post('/found/back', { ids: r.ids }), 'Undone')) { await done?.(); over.edited++ } } })
  return true
}

// Skipped songs and those never to be suggested go back to where they stood; Undo parts them again.
export async function bringBack(songs: { id: string; state: string }[], name = '') {
  const r = await trying(() => post<Ids>('/found/back', { ids: songs.map((s) => s.id) }))
  if (!r) return false
  const of = (never: boolean) => songs.filter((s) => r.ids.includes(s.id) && (s.state === 'never') === never).map((s) => s.id)
  if (r.ids.length) notes.say(`${r.ids.length === 1 && name ? `“${name}”` : many(r.ids.length, 'song')} ${r.ids.length === 1 ? 'is' : 'are'} back in the review`, { label: 'Undo', run: async () => {
    if (await trying(async () => { for (const never of [false, true]) { const ids = of(never); if (ids.length) await post('/found/pass', { ids, never }) } return true }, 'Undone')) over.edited++
  } })
  return true
}

export async function ignore(ids: string[], kind: string, name = '') {
  const r = await trying(() => post<{ ignored: Dropped[] }>('/problems/ignore', { ids, kind }))
  if (!r) return false
  const n = new Set(r.ignored.map((x) => x.id)).size
  if (n) notes.say(`Ignored for ${n === 1 && name ? `“${name}”` : many(n, 'song')}`, { label: 'Undo', run: async () => { if (await trying(() => post('/problems/mind', { ignored: r.ignored }), 'Undone')) over.edited++ } })
  return true
}

// The notice on the home page. run is the one shown while songs are being looked up.
export async function hideNotice(run: boolean) {
  if (!(await trying(() => put('/found/notice', { hide: true, run })))) return
  over.edited++
  notes.say(run ? 'Hidden until the search is over' : 'Hidden. It returns when there are new matches.', { label: 'Undo', run: async () => { if (await trying(() => put('/found/notice', { hide: false, run }))) over.edited++ } })
}
export async function stopLooking() {
  if (!(await trying(() => put('/server', { onlineDetails: false })))) return
  over.edited++
  notes.say('Grooly no longer looks online for details', { label: 'Undo', run: async () => { if (await trying(() => put('/server', { onlineDetails: true }))) over.edited++ } })
}
