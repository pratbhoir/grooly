// Songs of one folder or album are reviewed together when their suggestions name the same album.
import type { Candidate, Review } from './api'

export type Option = { key: string; album: string; picks: Record<string, number>; kind: string }
export type Group = { id: string; songs: Review[]; options: Option[] }

const plain = (s: string) => s.toLowerCase().replace(/[([].*?[)\]]/g, '').replace(/[^\p{L}\p{M}\p{N}]/gu, '')

export function options(songs: Review[]): Option[] {
  const by = new Map<string, Option>()
  for (const s of songs)
    s.found.forEach((c, i) => {
      const key = plain(c.album)
      if (!key) return
      const o = by.get(key) ?? { key, album: c.album, picks: {}, kind: c.kind }
      o.picks[s.id] ??= i
      by.set(key, o)
    })
  // The album most songs are on comes first; among equals, the one suggested higher up, and no compilation.
  const rank = (o: Option) => Object.values(o.picks).reduce((a, b) => a + b, 0) / Object.keys(o.picks).length + (o.kind === 'compilation' ? 10 : 0)
  return [...by.values()].filter((o) => Object.keys(o.picks).length > 1).sort((a, b) => Object.keys(b.picks).length - Object.keys(a.picks).length || rank(a) - rank(b))
}

export function grouped(list: Review[]): (Group | Review)[] {
  const by = new Map<string, Review[]>()
  for (const s of list) by.set(s.albumId, [...(by.get(s.albumId) ?? []), s])
  const out: (Group | Review)[] = []
  for (const [id, songs] of by) {
    const o = songs.length > 1 ? options(songs) : []
    if (!o.length) out.push(...songs)
    else {
      out.push({ id, songs: songs.filter((s) => o.some((x) => s.id in x.picks)), options: o })
      out.push(...songs.filter((s) => !o.some((x) => s.id in x.picks)))
    }
  }
  return out
}

// What most of the covered songs would get, for one detail.
export function common(songs: Review[], o: Option, field: string) {
  const n = new Map<string, number>()
  let missing = 0, yours = false, now = ''
  for (const s of songs) {
    if (!(s.id in o.picks)) continue
    const c: Candidate = s.found[o.picks[s.id]], d = c.changes.find((x) => x.field === field)
    if (!d) continue
    n.set(d.to, (n.get(d.to) ?? 0) + 1)
    now ||= d.now
    if (d.missing) missing++
    yours ||= d.yours
  }
  const all = [...n].sort((a, b) => b[1] - a[1])
  return all.length ? { field, to: all[0][0], differs: all.length > 1, now, missing: missing > 0, yours } : null
}
