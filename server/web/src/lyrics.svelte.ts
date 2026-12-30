import { get } from './api'
import { foreign, toLetters } from './letters'
import { player } from './state.svelte'

export type Line = { at: number; text: string; en: string } // en: the same words in English letters
// One place for the words of the current song, shared by the player and Sing.
class Lyrics {
  for = $state('')
  lines = $state.raw<Line[]>([])
  timed = $state(false)
  foreign = $state(false) // some lines are in a script Grooly can write in English letters
  state = $state<'loading' | 'ready' | 'none' | 'error'>('loading')
  now = $derived.by(() => {
    if (!this.timed) return -1
    let i = -1
    for (const l of this.lines) { if (l.at <= player.time + 250) i++; else break }
    return i
  })
  async load(id: string) {
    if (this.for === id && this.state !== 'error') return
    this.for = id
    this.state = 'loading'
    this.lines = []
    try {
      const r = await get<{ text: string; timed: boolean }>(`/songs/${id}/lyrics`)
      if (this.for !== id) return
      this.timed = r.timed
      this.lines = (r.timed ? parse(r.text) : r.text.split('\n').map((t) => ({ at: 0, text: t.trim() }))).map((l) => ({ ...l, en: toLetters(l.text) }))
      this.foreign = this.lines.some((l) => foreign(l.text))
      this.state = this.lines.some((l) => l.text) ? 'ready' : 'none'
    } catch { if (this.for === id) this.state = 'error' }
  }
}

type Raw = Omit<Line, 'en'>
function parse(t: string): Raw[] {
  const off = +(/\[offset:\s*([+-]?\d+)\]/i.exec(t)?.[1] ?? 0), out: Raw[] = []
  for (const l of t.split(/\r?\n/)) {
    const times = [...l.matchAll(/\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]/g)]
    const text = l.replace(/\[[^\]]*\]/g, '').replace(/<\d+:\d+(?:\.\d+)?>/g, '').trim()
    for (const m of times) out.push({ at: +m[1] * 60000 + +m[2] * 1000 + (m[3] ? +m[3].padEnd(3, '0') : 0) - off, text })
  }
  return out.sort((a, b) => a.at - b.at)
}
export const lyrics = new Lyrics()
