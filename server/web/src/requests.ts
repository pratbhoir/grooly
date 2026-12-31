// Words about requests, the same on every page.
import { clock, dayName, many, type Fetching, type Piece, type Request, type Told } from './api'
import { isTracked } from './tracking'
export * from './tracking'

// A person’s own colour, with dark letters on it.
export const tint = (n: string) => `hsl(${[...n].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 360, 9)} 78% 80%)`
export const hour = (at: number) => new Date(at).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })
export const when = (at: number) => { const d = dayName(at); return `${d === 'Today' || d === 'Yesterday' ? d.toLowerCase() : 'on ' + d.replace(/^\w+,? /, '')}, ${hour(at)}` }
export const everyHours = (h: number) => (h === 1 ? 'every hour' : h === 24 ? 'once a day' : `every ${h} hours`)

export const over = (r: Request) => r.state === 'declined' || r.state === 'ready'

export function tracking(r: Request, owner: boolean) {
  if (!isTracked(r)) return ''
  const how = r.follow === 'auto' ? 'New songs come by themselves' : owner ? 'New songs wait for you' : 'The owner is asked about new songs'
  return `${how} · ${r.checked ? `last looked ${when(r.checked)}` : 'the first look comes soon'}`
}

export function line(r: Request, still = '', getting = 0) {
  if (r.state === 'asked') return `${r.here} already here · ${r.total - r.here} to get`
  if (r.state === 'declined') return `Not approved${r.reason ? `: “${r.reason}”` : ''}`
  const left = r.left ? `${r.left} left out` : ''
  if (r.state === 'ready') return [`Ready · ${r.here} of ${many(r.total, 'song')}`, left].filter(Boolean).join(' · ')
  const waits = r.waiting - getting
  return [`${r.here} of ${r.total} ready`, getting ? `${getting} downloading` : '', waits > 0 ? `${waits} ${r.held || still === 'paused' ? 'paused' : 'waiting'}` : '', r.files ? `${r.files} ${r.files === 1 ? 'needs a file' : 'need a file'}` : '', left].filter(Boolean).join(' · ')
}
export function needs(r: Request, owner: boolean) {
  if (r.state === 'asked' || r.state === 'declined') return ''
  return [r.look ? (owner ? `${r.look} ${r.look === 1 ? 'needs' : 'need'} you` : `${r.look} being looked at by the owner`) : '', r.new ? `${r.new} added to the playlist` : '', r.reported ? (owner ? `${many(r.reported, 'song')} reported as wrong` : `${r.reported} reported`) : '', r.wanted ? (owner ? `${r.by} wants it tracked` : '') : ''].filter(Boolean).join(' · ')
}

export type Mood = 'plain' | 'live' | 'warn'
export function word(p: Piece, r: Request, still: string, owner: boolean): [string, Mood] {
  if (p.reported) return [owner ? 'Reported as the wrong song' : 'The owner was told', 'warn']
  if (r.state === 'asked' && !p.song) return ['Not approved yet', 'plain']
  if (r.state === 'declined' && !p.song) return ['Not approved', 'plain']
  switch (p.state) {
    case 'here': return ['Was already here', 'plain']
    case 'got': return ['Downloaded', 'plain']
    case 'getting': return [p.percent ? `Downloading ${p.percent}%` : 'Looking for it', 'live']
    case 'placed': return ['Being added', 'live']
    case 'file': return [owner ? 'Needs a file' : 'Waits for a file from the owner', 'plain']
    case 'look': return [owner ? 'Needs you' : p.why.includes('hoose') ? 'The owner is choosing a recording' : 'Not found yet', 'warn']
    case 'asked': return ['Added later, not approved yet', 'warn']
    case 'left': return [owner ? 'Left out' : 'Not added', 'plain']
  }
  if (r.held || still === 'paused') return ['Paused', 'plain']
  return [p.place && still !== 'blocked' ? `Waiting, number ${p.place}` : 'Waiting', 'plain']
}

export function happened(e: Told, me: string, by: string) {
  const you = e.who === me, w = you ? 'You' : e.who, their = by === me ? 'your' : `${by}’s`
  switch (e.kind) {
    case 'asked': return `${w} asked for ${many(e.n, 'song')}`
    case 'auto': return 'Approved by itself'
    case 'approved': return `${w} approved ${many(e.n, 'song')}${e.m ? ` and left out ${e.m}` : ''}`
    case 'declined': return `${w} rejected it${e.text ? `: “${e.text}”` : ''}`
    case 'reopened': return `${w} reopened it`
    case 'again': return `${w} asked again, for ${many(e.n, 'song')}`
    case 'changed': return `${w} changed the list to ${many(e.n, 'new song')}`
    case 'paused': return `${w} paused it`
    case 'continued': return `${w} let it go on`
    case 'stopped': return `${w} stopped the rest. ${many(e.n, 'song')} left out`
    case 'ready': return `Everything is ready: ${many(e.n, 'song')}${e.m ? `, ${e.m} left out` : ''}`
    case 'archived': return `${w} archived it`
    case 'restored': return `${w} brought it back`
    case 'stored': return 'Archived by itself'
    case 'follow': return e.text === 'auto' ? `${w} switched on tracking. New songs of ${their} playlist come by themselves` : `${w} switched on tracking. New songs wait for the owner`
    case 'unfollow': return `${w} switched off tracking`
    case 'wanted': return `${w} asked to track the playlist`
    case 'unwanted': return `${w} chose not to track the playlist`
    case 'found': return `${many(e.n, 'song was', 'songs were')} added on ${e.text}${e.m ? `. ${e.m === e.n ? '' : e.m + ' '}${e.m === 1 ? 'Waits' : 'Wait'} for the owner` : ''}`
    case 'added': return `${w} approved ${many(e.n, 'new song')}${e.m ? ` and left out ${e.m}` : ''}`
    case 'refused': return `${w} did not want ${many(e.n, 'new song')}${e.text ? `: “${e.text}”` : ''}`
    case 'reported': return `${w} reported “${e.text}” as the wrong song`
  }
  return e.kind
}

export const formats = { opus: 'Opus', m4a: 'M4A', mp3: 'MP3' } as const
export const main = (artist: string) => artist.split(/\s*,\s*|\s*;\s*|\s+\(?(?:feat|ft|featuring)\b\.?\s*/i)[0] || artist

// How a new file will be called, for the settings page.
export function example(f: Pick<Fetching, 'names' | 'tree' | 'format'>, root: string) {
  const by = 'Guru Randhawa, Arjun', title = 'Suit'
  const name = { artist: `${main(by)} - ${title}`, artists: `${by} - ${title}`, number: `03 ${title}` }[f.names]
  const dir = { none: '', person: 'Riya/', request: 'Punjabi Party/', artist: main(by) + '/', album: `${by}/${title}/` }[f.tree]
  const slash = root.includes('\\') ? '\\' : '/'
  return root.replace(/[\\/]$/, '') + slash + dir.replaceAll('/', slash) + name + '.' + f.format
}
export const length = (ms: number) => (ms ? clock(ms) : '')
