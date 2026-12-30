import { get } from './api'
import { player, prefs } from './state.svelte'
import { lines, written, type Line } from './words'

export type { Line }
type Answer = { text: string; timed: boolean; letters?: string; music?: boolean; online?: boolean }

// One place for the words of the current song, shared by the player and Sing.
class Lyrics {
  for = $state('')
  original = $state.raw<Line[]>([])
  letters = $state.raw<Line[]>([]) // empty when not needed, or not possible
  timed = $state(false)
  online = $state(false)
  state = $state<'loading' | 'ready' | 'music' | 'none' | 'error'>('loading')
  again = $state<'' | 'asking' | 'same' | 'failed'>('')
  // What is on screen, and so what the current line is counted in.
  lines = $derived(written(this.original, this.letters, this.timed, prefs.script))
  foreign = $derived(this.letters.length > 0) // there is a choice of letters to offer
  now = $derived.by(() => {
    if (!this.timed) return -1
    let i = -1
    for (const l of this.lines) { if (l.at <= player.time + 250) i++; else break }
    return i
  })
  #answer = ''
  async load(id: string) {
    if (this.for === id && this.state !== 'error') return
    this.for = id
    this.state = 'loading'
    this.again = ''
    this.original = []
    this.letters = []
    try {
      const r = await get<Answer>(`/songs/${id}/lyrics`)
      if (this.for === id) this.#show(r)
    } catch { if (this.for === id) this.state = 'error' }
  }
  // Looks online once more; what is on screen stays until there is something else to show.
  async check() {
    const id = this.for
    if (this.again === 'asking') return
    this.again = 'asking'
    try {
      const r = await get<Answer>(`/songs/${id}/lyrics?again=1`)
      if (this.for !== id) return
      const was = this.#answer
      this.#show(r)
      this.again = this.#answer === was ? 'same' : ''
    } catch { if (this.for === id) this.again = 'failed' }
  }
  #show(r: Answer) {
    this.#answer = JSON.stringify([r.text, r.letters, r.music])
    this.timed = r.timed
    this.online = !!r.online
    this.original = lines(r.text, r.timed)
    this.letters = lines(r.letters ?? '', r.timed)
    this.state = this.original.some((l) => l.text) ? 'ready' : r.music ? 'music' : 'none'
  }
}
export const lyrics = new Lyrics()
