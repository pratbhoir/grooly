import type { Request } from './api'

// A request that still needs somebody, or is still arriving, is open.
export const group = (r: Request) => (r.archived ? 'Archive' : r.state === 'declined' ? 'Rejected' : r.state === 'ready' && !r.reported && !r.wanted ? 'Ready' : 'Open')

// Tracking: Grooly looks at the playlist of a request now and then. It starts when the owner has approved the request.
export type Mode = Request['follow']
export const isTracked = (r: Request) => !!r.follow && r.state !== 'asked' && r.state !== 'declined'
export const inTracked = (r: Request) => isTracked(r) || (r.wanted && r.state !== 'asked')
export const modes: [Mode, string, string][] = [['', 'Don’t track', 'Songs added later are not noticed'], ['ask', 'Ask me first', 'New songs wait until you approve them'], ['auto', 'Automatic', 'New songs download by themselves']]
