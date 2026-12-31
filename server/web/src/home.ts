// The rules of the home page: what it shows, and in which order, for each kind of visitor.
import type { Artist, Auto, Song } from './api'
import type { Source } from './source'

export type Recent = Source & { title: string; sub: string; covers: string[]; color: number; artist?: Artist; song?: Song }
export type Tip = 'pick' | 'bring' | 'phone'
export type Stage = 'empty' | 'guest' | 'regular' | 'off' | 'new' | 'away' | 'start'
export type HomeInfo = {
  stage: Stage; songs: number; favourites: number; artists: number; closed: Tip[]; recent: Recent[]; last?: { at: number; song: Song }
  growing: boolean; soon: boolean; plays: number; by: number; needPlays: number; needArtists: number; scanning: boolean; links: boolean
}
export type Part = 'top' | 'grow' | 'recent' | 'lists' | 'two' | 'tips' | 'fresh'

// Somebody new who plays the first song has started, also before the server knows about it.
export const stageNow = (s: Stage, playing: boolean): Stage => (s === 'new' && playing ? 'start' : s)
export const order = (s: Stage): Part[] =>
  s === 'empty' ? [] : s === 'start' ? ['top', 'grow', 'recent', 'lists', 'two', 'tips', 'fresh'] : s === 'regular' || s === 'away' ? ['top', 'lists', 'recent', 'two', 'fresh'] : ['top', 'lists', 'tips', 'two', 'fresh']

// “New and unheard” has a row of its own below. After a break, old favourites come first.
export function rowOf(autos: Auto[], s: Stage): Auto[] {
  const l = autos.filter((a) => a.key !== 'new'), back = l.filter((a) => a.key === 'back')
  return (s === 'away' ? [...back, ...l.filter((a) => a.key !== 'back')] : l).slice(0, 7)
}
export const rowTitle = (l: Auto[], s: Stage) => (s === 'regular' ? 'Made for you' : s === 'away' ? 'Find your way back in' : l.some((a) => !a.key.includes(':')) ? 'Start here' : 'Start with a mood or language')

export const tipsOf = (h: HomeInfo, s: Stage, welcome: boolean): Tip[] =>
  (['pick', 'bring', 'phone'] as const).filter((t) => !h.closed.includes(t) && ['new', 'off', 'start'].includes(s) && (t !== 'pick' || (!welcome && !h.artists)))

// No album stands in two rows.
export function unseen<T extends { id: string }>(l: T[], recent: Recent[], song: Song | undefined, most: number): T[] {
  const seen = new Set([...recent.filter((r) => r.kind === 'album' || r.kind === 'song').map((r) => r.covers[0]), song?.albumId])
  return l.filter((a) => !seen.has(a.id)).slice(0, most)
}
