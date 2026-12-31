// Casting: the server speaks to the speaker and holds the queue. This page is its remote control.
import { del, get, post, put, type Song } from './api'

export type Kind = 'speaker' | 'tv' | 'group'
export type Speaker = { id: string; name: string; model: string; kind: Kind; added: boolean; by: string }
export type Remote = {
  state: 'off' | 'connecting' | 'on'; speaker: { id: string; name: string; kind: Kind }
  playing: boolean; busy: boolean; ms: number; volume: number; fixed: boolean; key: string
  stopAfter: boolean; sleep: number; note: string; noted: number; repeat: 'off' | 'all' | 'one'
  ended?: { message: string; key: string; ms: number }
  queue?: { key: string; song: Song; from?: { kind: string; id: string } }[]
}
export type Told = { queue: { key: string; song: string; from: { kind: string; id: string } }[]; key: string; repeat: string }

type Hooks = {
  told(): Told // the queue as it is here
  took(v: Remote): void // what the speaker does
  adopt(v: Remote): void // take over a queue the server holds, after the page was opened again
  back(key: string, ms: number, why: string): void // the music is here again, paused
  say(text: string): void
}

export class Caster {
  state = $state<Remote['state']>('off')
  speaker = $state.raw<Remote['speaker'] | null>(null)
  volume = $state(0)
  fixed = $state(false)
  get on() { return this.state !== 'off' }
  #hooks: Hooks
  #chain: Promise<unknown> = Promise.resolve() // commands go one after another, in the order they were given
  #waiting = 0 // how many are on their way
  #issued = 0 // counts them, so an older answer is not believed
  #timer = 0
  #sent = '' // the queue the server has
  #noted = 0
  #key = ''
  #ms = 0
  #level: number | null = null // a volume still to be sent
  #sending = false
  #loud = .3 // the volume before it was muted
  #tabs = typeof BroadcastChannel === 'undefined' ? null : new BroadcastChannel('grooly.cast')

  constructor(hooks: Hooks) {
    this.#hooks = hooks
    if (this.#tabs) this.#tabs.onmessage = () => { if (!this.on) this.adopt() } // another tab of this browser began
  }

  #signature = (t: Told) => t.repeat + ' ' + t.queue.map((e) => e.key).join()
  #changes(): Partial<Told> {
    const t = this.#hooks.told(), now = this.#signature(t)
    if (now === this.#sent) return {}
    this.#sent = now
    return { queue: t.queue, repeat: t.repeat }
  }

  async start(to: Speaker, more: { ms: number; play: boolean; stopAfter: boolean; sleep: number }) {
    this.#issued++
    this.#waiting++
    try {
      await this.#chain
      const t = this.#hooks.told()
      const v = await post<Remote>('/cast', { speaker: to.id, origin: location.origin, ...t, ...more })
      this.#sent = this.#signature(t)
      this.#noted = 0
      this.#key = t.key
      this.#ms = more.ms
      this.#level = null
      this.state = v.state
      this.speaker = v.speaker
      this.#tabs?.postMessage('on')
      this.#poll()
    } finally { this.#waiting-- }
  }

  // Is the server casting for this browser already?
  async adopt() {
    const n = this.#issued
    const v = await get<Remote>('/cast?queue=1').catch(() => null)
    if (v?.ended) this.#hooks.say(v.ended.message) // it stopped while this page was closed
    if (!v || n !== this.#issued || v.state === 'off' || !v.queue?.length) return
    this.#noted = v.noted
    this.#hooks.adopt(v)
    this.#sent = this.#signature(this.#hooks.told())
    this.state = v.state
    this.#apply(v)
    this.#poll()
  }

  #poll() {
    clearTimeout(this.#timer)
    this.#timer = window.setTimeout(async () => {
      const n = this.#issued
      const v = await get<Remote>('/cast').catch(() => null) // the speaker goes on if this page loses the server
      if (!this.on) return
      if (v && n === this.#issued && !this.#waiting) this.#apply(v)
      if (this.on) this.#poll()
    }, this.state === 'connecting' ? 500 : 1000)
  }

  #apply(v: Remote) {
    if (v.state === 'off') return this.#over(v.ended?.key ?? this.#key, v.ended?.ms ?? this.#ms, v.ended?.message ?? 'Casting ended.')
    this.state = v.state
    this.speaker = v.speaker
    this.fixed = v.fixed
    if (v.state === 'on') {
      this.#key = v.key
      this.#ms = v.ms
      if (this.#level === null && !this.#sending) this.volume = v.volume
    }
    if (v.noted > this.#noted && v.note) this.#hooks.say(v.note)
    this.#noted = v.noted
    this.#hooks.took(v)
  }

  #over(key: string, ms: number, why: string) {
    if (!this.on) return
    this.forget()
    this.#hooks.back(key, ms, why)
  }

  #command(f: () => Promise<Remote>) {
    this.#issued++
    this.#waiting++
    this.#chain = this.#chain.then(async () => {
      if (!this.on) return void this.#waiting--
      try {
        const v = await f()
        if (!--this.#waiting && this.on) this.#apply(v)
      } catch (e) {
        this.#waiting--
        this.#sent = '' // send the queue again with the next one
        this.#hooks.say((e as Error).message)
      }
    })
  }

  do(action: 'play' | 'pause' | 'seek' | 'jump', more: { key?: string; ms?: number; play?: boolean } = {}) {
    if (this.on) this.#command(() => post<Remote>('/cast/do', { action, ...more, ...this.#changes() }))
  }

  // Tells the server about a changed queue.
  sync() {
    if (!this.on) return
    const c = this.#changes()
    if (c.queue) this.#command(() => put<Remote>('/cast', c))
  }

  timer(v: { stopAfter: boolean; sleep: number }) { if (this.on) this.#command(() => put<Remote>('/cast', v)) }

  // A dragged slider sends the newest value, one at a time.
  setVolume(v: number) {
    if (!this.on || this.fixed) return
    this.volume = this.#level = v
    this.#issued++
    if (this.#sending) return
    this.#sending = true
    void (async () => {
      while (this.#level !== null && this.on) {
        const level = this.#level
        this.#level = null
        await post('/cast/do', { action: 'volume', volume: level }).catch(() => {})
      }
      this.#sending = false
    })()
  }

  mute() {
    if (this.volume > 0) { this.#loud = this.volume; this.setVolume(0) } else this.setVolume(this.#loud)
  }

  async stop() {
    if (!this.on) return
    this.#issued++
    this.#waiting++
    try {
      await this.#chain
      const r = await del<{ key: string; ms: number }>('/cast')
      this.#over(r.key || this.#key, r.key ? r.ms : this.#ms, '')
      this.#tabs?.postMessage('off')
    } catch (e) { this.#hooks.say((e as Error).message) } finally { this.#waiting-- }
  }

  // Lets go here without telling the server: on sign-out, and when it has already ended.
  forget() {
    clearTimeout(this.#timer)
    this.#issued++
    this.state = 'off'
    this.speaker = null
    this.#level = null
  }
}
