import type { Request } from './api'

// A request that still needs somebody, or is still arriving, is open.
export const group = (r: Request) => (r.archived ? 'Archive' : r.state === 'declined' ? 'Rejected' : r.state === 'ready' && !r.reported && !r.wanted ? 'Ready' : 'Open')

// Tracking: Grooly looks at the playlist of a request now and then. It starts when the owner has approved the request.
export type Mode = Request['follow']
export const isTracked = (r: Request) => !!r.follow && r.state !== 'asked' && r.state !== 'declined'
export const inTracked = (r: Request) => isTracked(r) || (r.wanted && r.state !== 'asked')
export const modes: [Mode, string, string][] = [['', 'Don’t track', 'Songs added later are not noticed'], ['ask', 'Ask me first', 'New songs wait until you approve them'], ['auto', 'Automatic', 'New songs download by themselves']]

// ---------- Deleting

// The owner may delete every request. Others may delete their own, but not while its songs are on their way.
export const canDelete = (r: Request, owner: boolean) => owner || r.state !== 'approved'
// Taking back one's own request that nobody has answered yet is called cancelling.
export const isCancel = (l: Request[], owner: boolean) => l.length === 1 && !owner && l[0].state === 'asked'

const songs = (n: number) => `${n.toLocaleString('en')} ${n === 1 ? 'song' : 'songs'}`
const names = (l: string[]) => (l.length > 3 ? `${l.length} people` : l.length > 1 ? `${l.slice(0, -1).join(', ')} and ${l.at(-1)}` : l[0])

// What deleting these requests does, for the question before it: what ends first, then what stays.
export function deleting(l: Request[], me: string, owner: boolean): { stays: boolean; text: string }[] {
  const one = l.length === 1, out: { stays: boolean; text: string }[] = []
  const end = (text: string) => out.push({ stays: false, text }), stay = (text: string) => out.push({ stays: true, text })
  const asked = l.filter((r) => r.state === 'asked').length
  if (l.some((r) => r.state === 'approved')) end('Songs that are not here yet are not downloaded')
  if (asked && !isCancel(l, owner)) end(one ? 'Nothing is downloaded for it' : `Nothing is downloaded for ${asked === l.length ? 'them' : asked === 1 ? 'the one that waits for an answer' : `the ${asked} that wait for an answer`}`)
  if (l.some(isTracked)) end(one ? 'Tracking stops: songs added to the playlist later are not noticed' : 'Tracking stops for the playlists among them')
  if (isCancel(l, owner)) end('The owner does not see it any more')
  const others = owner ? [...new Set(l.map((r) => r.by).filter((n) => n !== me))] : []
  if (others.length) end(`${names(others)} will not see ${one ? 'it' : 'them'} any more either`)
  const here = l.reduce((n, r) => n + r.here, 0), lists = l.filter((r) => r.playlist !== '0').length
  const list = lists ? (lists === 1 ? 'the playlist' : 'the playlists') : ''
  if (here) stay(`${one ? songs(here) : 'Songs that are here'}${list ? ` and ${list}` : ''} ${one && here === 1 && !list ? 'stays' : 'stay'}`)
  else if (list) stay(lists === 1 ? 'The playlist stays' : 'The playlists stay')
  return out
}
