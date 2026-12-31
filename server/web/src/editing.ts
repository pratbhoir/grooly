// The rules behind the form for one song: what differs, what is ticked, and what goes into the file.
export type EditField = { value: string; from: string; file: string; base: string; plain: string }
export type EditFile = { path: string; format: string; kbps: number; size: number; problem: string; locked: boolean; width: number; height: number }
export type Edit = {
  fields: Record<string, EditField>; edited: boolean; kept: boolean; version: string; albumId: string; albumSongs: number
  last: { id: string; at: number } | null; song: import('./api').Song; files: EditFile[]; cover: '' | 'file' | 'online' | 'chosen'
  lacks: boolean; query: string; online: boolean; covers: boolean; apple: boolean
}
export type Hit = { title: string; artists: string[]; album: string; year: number; group?: string; kind: string; sources: string[]; off: number; to: Record<string, string>; far: boolean }
export type FileResult = { path: string; saved: boolean; problem: string }
export type Pic = { src: string; from?: string; picture?: string; use?: string; album?: string } // a cover that was chosen but not saved

export const FIELDS = [['title', 'Title', 'w6'], ['artist', 'Artists', 'w6'], ['album', 'Album', 'w6'], ['albumArtist', 'Album artist', 'w6'], ['year', 'Year', 'w2'], ['no', 'Track', 'w2'], ['disc', 'Disc', 'w2'], ['genre', 'Genre', 'w3'], ['lang', 'Language', 'w3']] as const
const NAMES: Record<string, string> = { title: 'title', artist: 'artists', album: 'album', albumArtist: 'album artist', year: 'year', no: 'track', disc: 'disc', genre: 'genre', lang: 'language', cover: 'cover' }
export const nameOf = (k: string) => NAMES[k]
export const listed = (l: string[]) => (l.length < 2 ? l.join('') : l.slice(0, -1).join(', ') + ' and ' + l[l.length - 1])
export const words = (l: string[]) => listed(l.map(nameOf))
export const base = (path: string) => path.split(/[\\/]/).pop() ?? path
export const GUESSED = ['name', 'artist', 'folder', 'script'] // made up by Grooly, not in the file

// Two spellings that differ only in case, accents or signs are the same.
const plain = (s: string) => s.normalize('NFD').replace(/&/g, ' and ').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^\p{L}\p{N}\p{M}]/gu, '')
export const same = (a: string, b: string) => a.trim() === b.trim() || (plain(a) !== '' && plain(a) === plain(b))

const value = (now: Record<string, string>, k: string) => (now[k] ?? '').trim()
export const changed = (e: Edit, now: Record<string, string>) => FIELDS.map(([k]) => k as string).filter((k) => value(now, k) !== e.fields[k].value)
export const inFile = (e: Edit, k: string) => (e.fields[k].from === 'name' ? '' : e.fields[k].file)

// What a save with the box ticked writes: what was typed or taken, now or earlier, and is not in the file yet.
export function toWrite(e: Edit, now: Record<string, string>, cover: Pic | null, all = false, moved = false): string[] {
  const l = FIELDS.map(([k]) => k as string).filter((k) => {
    const v = value(now, k), f = e.fields[k], moved = v !== f.value
    if (v === inFile(e, k)) return false
    if (all) return v !== f.plain
    if (moved) return v !== f.base
    return f.from === 'you' || f.from === 'online'
  })
  if (cover ? !cover.use : e.lacks && !moved) l.push('cover') // the other album has a cover of its own
  return l
}

// Sending: a value that is what the file gives anyway takes the correction away instead of keeping a copy.
export function toSend(e: Edit, now: Record<string, string>, online: Set<string>, all: boolean) {
  const set: Record<string, { value: string; online: boolean }> = {}, back: string[] = []
  for (const [k] of FIELDS) {
    const v = value(now, k), f = e.fields[k]
    if (all) { if (v !== f.plain) set[k] = { value: v, online: online.has(k) && v !== '' } }
    else if (v === f.value) continue
    else if (v === f.base && (f.from === 'you' || f.from === 'online')) back.push(k)
    else set[k] = { value: v, online: online.has(k) && v !== '' }
  }
  return { set, back, all }
}

export type Row = { k: string; label: string; was: string; to: string; blank: boolean; note: string }
// The rows of old and new. before is the form as it was without anything found online.
export function rows(e: Edit, before: Record<string, string>, how: Record<string, string>, hit: Hit, hasCover: boolean): Row[] {
  const out: Row[] = []
  for (const [k, label] of FIELDS) {
    const to = (hit.to[k] ?? '').trim(), was = value(before, k), f = e.fields[k], kept = was === f.value
    if (!to || same(to, was)) continue
    const blank = !was || (kept && (f.from === 'name' || (k === 'genre' && f.from === 'artist'))) || (k === 'artist' && was === 'Unknown artist')
    out.push({ k, label, was, to, blank, note: kept ? (f.from === 'you' ? 'you typed this' : blank && was ? 'only a guess' : '') : how[k] ?? '' })
  }
  if (hit.group && e.covers) out.push({ k: 'cover', label: 'Cover', was: hasCover ? 'your cover' : '', to: 'new', blank: !hasCover, note: how.cover ?? (hasCover && e.cover === 'chosen' ? 'chosen by you' : '') })
  return out
}
// The album a song is on is told by its name and its artist. An album artist that was empty and is now the singer moves nothing.
export function movedTo(e: Edit, now: Record<string, string>) {
  const by = (artist: string, singer: string) => artist.trim() || singer.split(';')[0].trim()
  return value(now, 'album') !== e.fields.album.value || !same(by(now.albumArtist, now.artist), by(e.fields.albumArtist.value, e.fields.artist.value))
}

// The cover belongs to the album that the song will show.
export const fits = (l: Row[], ticks: Set<string>) => !l.some((r) => r.k === 'album') || ticks.has('album')
export function ticked(l: Row[], hit: Hit): Set<string> {
  if (hit.far) return new Set()
  const t = new Set(l.filter((r) => r.blank || (!r.note && ['title', 'artist', 'year', 'genre'].includes(r.k))).map((r) => r.k))
  if (!fits(l, t)) t.delete('cover')
  return t
}
export const moves = (l: Row[], ticks: Set<string>) => l.some((r) => (r.k === 'album' || r.k === 'albumArtist') && ticks.has(r.k) && !!r.was)

// What another window changed while this one was open.
export const news = (old: Edit, e: Edit) => FIELDS.map(([k]) => k as string).filter((k) => old.fields[k].value !== e.fields[k].value)
export const lengthNote = (off: number) => { const s = Math.round(Math.abs(off) / 1000); return s <= 2 ? 'Same length' : `${s >= 60 ? Math.floor(s / 60) + ' min ' + (s % 60) : s} s ${off > 0 ? 'longer' : 'shorter'}` }
