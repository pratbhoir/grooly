export type Song = { via?: { kind: string; id: string }; id: string; title: string; artist: string; artistId: string; album: string; albumId: string; disc: number; no: number; ms: number; year: number; genre: string; lang: string; plays: number; last: number; added: number; liked: boolean; playable: boolean; why?: string; path: string; kbps: number; gain?: number; albumGain?: number; peak?: number; head?: number; tail?: number }
export type Album = { id: string; name: string; artist: string; artistId: string; year: number; songs: number; liked: boolean }
export type Artist = { id: string; name: string; songs: number; cover: string; picture: number; liked: boolean } // picture: when it was added, 0 for none
export type Auto = { key: string; title: string; sub: string; covers: string[]; color: number; count: number; songs?: Song[] }
export type Playlist = { id: string; name: string; updated: number; songs: number; covers: string[]; pinned: boolean }
export type Group = { name: string; songs: number }
export type Item = { id: string; song: Song | null; title: string; artist: string }
export type User = { id: string; name: string; role: 'owner' | 'member' | 'child' | 'guest'; created: number; closed: string[] | null }
export type Want = { title: string; artist: string; ms: number; song: string; album?: string; video?: string }
export type Scan = { running: boolean; quiet: boolean; folder: string; done: number; all: number; at: number; new: number; changed: number; missing: number; problems: string[] | null }
export type Request = { id: string; by: string; name: string; source: string; state: 'asked' | 'approved' | 'declined' | 'ready'; reason: string; playlist: string; auto: boolean; created: number; total: number; here: number; covers: string[]; missing: Want[]; coming?: number
  note: string; picture: string; link: string; held: boolean; archived: number; done: number; follow: '' | 'ask' | 'auto'; wanted: boolean; stopped: boolean; checked: number; trouble: string; long: boolean
  waiting: number; files: number; look: number; left: number; new: number; reported: number }
export type Piece = { id: string; title: string; artist: string; ms: number; state: 'here' | 'got' | 'waiting' | 'getting' | 'placed' | 'file' | 'look' | 'asked' | 'left'; why: string; place: number; percent: number; song: Song | null; reported: boolean; fresh: boolean; swap: boolean; path: string }
export type Told = { at: number; kind: string; who: string; n: number; m: number; text: string }
export type Detail = { request: Request; songs: Piece[]; events: Told[]; still: '' | 'paused' | 'blocked'; folder: string; canFollow: boolean; hours: number; weekly: number }
export type Fetching = { on: boolean; ready: boolean; version: string; format: 'opus' | 'm4a' | 'mp3'; folder: string; problem: string; until: number; now: { id: string; request: string; for: string; title: string; artist: string; step: 'looking' | 'downloading' | 'adding'; percent: number } | null; waiting: number; placed: number; failed: { id: string }[]; updating: boolean; paused: boolean
  names: 'artist' | 'artists' | 'number'; tree: 'none' | 'person' | 'request' | 'artist' | 'album'; apart: string; inside: string; root: string; offered: string; elsewhere: number; moving: { running: boolean; done: number; all: number; problem: string }; hours: number; weekly: number; archive: boolean; tell: boolean; extras: boolean }
export type Folder = { id: string; path: string; lang: string; scanned: number; songs: number; missing: number }

export type Field = { value: string; from: '' | 'you' | 'online' | 'tidied' | 'file' | 'name' | 'artist' | 'folder' | 'script'; file: string }
export type Details = { fields: Record<string, Field>; edited: boolean; kept: boolean; path?: string; kbps: number; format: string; size: number; ms: number; cover?: 'chosen' | 'online' | 'file' | ''; words?: string; lines?: number }
export type Change = { id: string; at: number; kind: 'edit' | 'reset' | 'tidy' | 'found'; label: string; songs: number }
export type Candidate = { title: string; artists: string[]; album: string; year: number; ms: number; off: number; albumArtist: string; genre: string; kind: string; group?: string; sources: string[]; changes: { field: string; now: string; to: string; missing: boolean; yours: boolean }[] }
export type Review = { id: string; state: 'waiting' | 'check' | 'sure' | 'none' | 'done' | 'skipped' | 'never' | ''; replace: boolean; title: string; artist: string; album: string; albumId: string; path: string; ms: number; found: Candidate[]; unlikely: boolean; query: string }
export type Lacking = Song & { reasons: string[]; kinds: string[] }
export type Health = { songs: number; unknown: number; noYear: number; guessed: number; noCover: number; waiting: number; check: number; sure: number; none: number; skipped: number }

export class Problem extends Error { constructor(public code: number, text: string) { super(text) } }

let left = () => {}
export const onSignedOut = (f: () => void) => { left = f }

async function call<T>(method: string, path: string, body?: unknown, more: RequestInit = {}): Promise<T> {
  let r: Response
  try {
    r = await fetch('/api/v1' + path, { method, body: body === undefined ? undefined : JSON.stringify(body), ...more })
  } catch {
    throw new Problem(0, 'Grooly cannot reach the server.')
  }
  const v = await r.json().catch(() => null)
  if (!r.ok) {
    if (r.status === 401 && !path.startsWith('/signin')) left()
    throw new Problem(r.status, v?.error ?? 'Something went wrong.')
  }
  return v as T
}

export type Disk = { path: string; up: string; folders: { name: string; path: string }[] }

export const get = <T>(p: string) => call<T>('GET', p)
export const post = <T = unknown>(p: string, body: unknown = {}, more?: RequestInit) => call<T>('POST', p, body, more)
export const put = <T = unknown>(p: string, body: unknown = {}) => call<T>('PUT', p, body)
export const del = <T = unknown>(p: string) => call<T>('DELETE', p)
export const tz = () => encodeURIComponent(Intl.DateTimeFormat().resolvedOptions().timeZone)
export const cover = (album: string, size: 96 | 320 | 800 = 320) => `/api/v1/albums/${album}/cover?size=${size}`

export const face = (a: { id: string; picture?: number }, size: 96 | 320 | 800 = 320) => `/api/v1/artists/${a.id}/picture?size=${size}&v=${a.picture}`

// An album without a cover gets a quiet colour of its own, so a page of them does not look broken.
export const hue = (id: string) => [...id].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 360, 217)

export const clock = (ms: number) => {
  const s = Math.max(0, Math.round(ms / 1000)), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60
  return (h ? h + ':' + String(m).padStart(2, '0') : m) + ':' + String(s % 60).padStart(2, '0')
}
export const long = (ms: number) => {
  const m = Math.round(ms / 60000), h = Math.floor(m / 60)
  return h ? (m % 60 && h < 100 ? `${h} h ${m % 60} min` : `${h} h`) : `${m} min`
}
export const many = (n: number, one: string, more = one + 's') => `${n.toLocaleString('en')} ${n === 1 ? one : more}`
export const day = (at: number, o: Intl.DateTimeFormatOptions = { day: 'numeric', month: 'long', year: 'numeric' }) => new Date(at).toLocaleDateString('en-GB', o)
export const midnight = (at: number) => new Date(at).setHours(0, 0, 0, 0)
export const dayName = (at: number) => {
  const d = Math.round((midnight(Date.now()) - midnight(at)) / 864e5)
  return d === 0 ? 'Today' : d === 1 ? 'Yesterday' : day(at, { weekday: 'long', day: 'numeric', month: 'long', ...(new Date(at).getFullYear() === new Date().getFullYear() ? {} : { year: 'numeric' }) })
}
