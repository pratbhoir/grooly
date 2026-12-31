import { base } from './editing'
import { Caster, type Remote, type Speaker, type Told } from './cast.svelte'
import { apart, mix } from './mix'
import { sourceOf, type Source } from './source'
import { Turns } from './turns'
import { cover, get, post, put, del, type Album, type Artist, type Playlist, type Song, type User } from './api'

// ---------- Where we are
class Router {
  path = $state(location.pathname + location.search)
  parts = $derived(this.path.split('?')[0].split('/').filter(Boolean).map((x) => { try { return decodeURIComponent(x) } catch { return x } }))
  steps = 0
  constructor() {
    history.scrollRestoration = 'manual'
    addEventListener('popstate', () => {
      this.steps = Math.max(0, this.steps - 1)
      this.path = location.pathname + location.search
      const y = history.state?.y ?? 0, end = Date.now() + 1500
      const back = () => { scrollTo(0, y); if (Math.abs(scrollY - y) > 2 && Date.now() < end) requestAnimationFrame(back) }
      requestAnimationFrame(back)
    })
    addEventListener('click', (e) => {
      const a = (e.target as Element).closest?.('a')
      if (!a || e.defaultPrevented || e.button || e.metaKey || e.ctrlKey || e.shiftKey || a.target || a.origin !== location.origin || a.hasAttribute('download')) return
      e.preventDefault()
      this.go(a.pathname + a.search)
    })
  }
  go(path: string, replace = false) {
    if (path === this.path) return
    if (replace) history.replaceState(history.state, '', path)
    else {
      history.replaceState({ y: scrollY }, '')
      history.pushState({}, '', path)
      this.steps++
      scrollTo(0, 0)
    }
    this.path = path
  }
  back(to = '/') { if (this.steps) history.back(); else this.go(to, true) }
}
export const router = new Router()

// ---------- Short messages, menus and questions
class Notes {
  list = $state<{ id: number; text: string; act?: { label: string; run: () => void } }[]>([])
  #n = 0
  say(text: string, act?: { label: string; run: () => void }) {
    const id = ++this.#n
    this.list = [...this.list.slice(-1), { id, text, act }]
    setTimeout(() => this.drop(id), act ? 8000 : 4500)
    return id
  }
  drop(id: number) { this.list = this.list.filter((x) => x.id !== id) }
}
export const notes = new Notes()
export const trying = async <T>(f: () => Promise<T>, done?: string): Promise<T | undefined> => {
  try { const v = await f(); if (done) notes.say(done); return v } catch (e) { notes.say((e as Error).message) }
}

export type Choice = { icon: import('./icons').IconName; label: string; sub?: string; run: () => void; line?: boolean; on?: boolean } // line: a new group begins here
class Overlay {
  menu = $state<{ x: number; y: number; items: Choice[]; from: HTMLElement | null; who?: User } | null>(null) // who: this is the account menu
  adding = $state<string[] | null>(null)
  ask = $state<{ title: string; text?: string; field?: string; value?: string; secret?: boolean; button: string; run: (v: string) => unknown } | null>(null)
  art = $state.raw<Album | null>(null) // whose cover is being chosen
  join = $state.raw<{ kind: 'album'; of: Album } | { kind: 'artist'; of: Artist } | null>(null)
  face = $state.raw<Artist | null>(null) // whose picture is being chosen
  quick = $state(false) // the search that opens over any page
  cast = $state(false) // choosing where to play
  details = $state.raw<Song | null>(null) // whose details are open
  edit = $state.raw<Song[] | null>(null) // whose details are being changed
  seek = false // the edit window opens with looking online
  back = false // it was opened from the details, and goes back there
  told = $state.raw<{ song: string; text: string; change: string; files: import('./editing').FileResult[] } | null>(null) // how the last save went
  update = $state.raw<{ songs: Song[]; name: string } | null>(null) // what is to be looked at again
  find = $state.raw<Song | null>(null) // whose details are being looked up
  clean = $state(false) // passing over many matches at once
  edited = $state(0) // counts up after names change, so pages look again
  joined = $state(0) // counts up, so pages know to look again
  pictured = $state(0)
  all = $state(0)
  get busy() { return !!(this.menu || this.adding || this.ask || this.art || this.face || this.join || this.quick || this.cast || this.details || this.edit || this.update || this.find || this.clean) }
  open(e: MouseEvent, items: Choice[], who?: User) {
    const el = e.currentTarget as HTMLElement, r = el.getBoundingClientRect()
    e.stopPropagation()
    this.menu = { x: r.right, y: r.bottom + 6, items, from: el, who }
  }
}
export const over = new Overlay()

// A changed cover shows at once on every page.
const fresh = $state<Record<string, number>>({})
const since = Date.now() // with over.all: every cover is asked for again after an undo
export const changed = (album: string) => { fresh[album] = Date.now(); over.pictured++ }
export const picture = (album: string, size: 96 | 320 | 800 = 320) => cover(album, size) + (fresh[album] || over.all ? `&v=${fresh[album] ?? ''}${over.all ? '.' + since + '.' + over.all : ''}` : '')

// ---------- The person
class Me {
  user = $state<User | null>(null)
  playlists = $state<Playlist[]>([])
  guest = $derived(this.user?.role === 'guest')
  owner = $derived(this.user?.role === 'owner')
  async refresh() { if (this.user && !this.guest) this.playlists = await get<Playlist[]>('/playlists').catch(() => this.playlists) }
}
export const me = new Me()

// Requests for music: how many wait for the owner, and what the page showed last.
class Asks {
  waiting = $state(0)
  changed = $state(0) // counts up when requests were deleted or brought back, so that lists look again
  show = $state('Open')
  whose = $state<'Everyone' | 'Mine'>('Everyone')
  async refresh() { this.waiting = me.owner ? await get<{ waiting: number }>('/requests/waiting').then((v) => v.waiting, () => this.waiting) : 0 }
  touch() { this.changed++; this.refresh() }
}
export const asks = new Asks()

export const signOut = () => trying(async () => { player.clear(); await post('/signout'); location.href = '/' })

// Favourites changed here show at once on every page.
class Likes {
  set = $state<Record<string, boolean>>({})
  is(s: { id: string; liked: boolean }) { return this.set[s.id] ?? s.liked }
  #turns = new Turns()
  #said: Record<string, number> = {} // the message that offers Undo, which goes once the song is back
  #was: Record<string, number> = {} // since when a song taken out was a favourite
  toggle(s: { id: string; liked: boolean; title?: string }, kind: 'songs' | 'albums' | 'artists' = 'songs') {
    const on = !this.is(s)
    if (!on && kind === 'songs') this.#said[s.id] = notes.say(`Removed “${s.title}” from favourites`, { label: 'Undo', run: () => { if (!this.is(s)) this.#save(s.id, kind, true, true) } })
    return this.#save(s.id, kind, on)
  }
  // back: Undo gives a song its old place in the list.
  async #save(id: string, kind: string, on: boolean, back = false) {
    const path = `/${kind}/${id}/like`
    if (on) notes.drop(this.#said[id])
    try {
      await this.#turns.set(kind + id, on, async () => {
        if (on) await put(path + (back && this.#was[id] ? '?was=' + this.#was[id] : ''))
        else this.#was[id] = (await del<{ was?: number }>(path)).was || this.#was[id]
      }, (v) => (this.set[id] = v))
    } catch (e) { notes.say('Favourite not changed. ' + (e as Error).message) }
  }
}
export const likes = new Likes()

// ---------- How this browser plays
export type Between = 'off' | 'none' | 'fade'
export type Quality = 'original' | 'high' | 'normal' | 'saving'
class Prefs {
  between = $state<Between>('none') // what happens between two songs: the browser's own pause, no gap, or a fade
  fade = $state(6) // seconds
  even = $state(true)
  skip = $state(false) // leave out silence at the start and end of songs
  apart = $state(true)
  quality = $state<Quality>('original')
  script = $state<'letters' | 'original' | 'both'>('both')
  #key = () => 'grooly.prefs.' + me.user?.id
  load() {
    let v: Partial<Pick<Prefs, 'between' | 'fade' | 'even' | 'skip' | 'apart' | 'script' | 'quality'>> = {}
    try { v = JSON.parse(localStorage.getItem(this.#key()) ?? '{}') ?? {} } catch { /* start with the usual ones */ }
    this.between = v.between ?? 'none'
    this.fade = Math.min(Math.max(v.fade ?? 6, 1), 12)
    this.even = v.even ?? true
    this.skip = v.skip ?? false
    this.apart = v.apart ?? true
    this.quality = v.quality ?? 'original'
    this.script = v.script ?? 'both'
  }
  set(v: Partial<Pick<Prefs, 'between' | 'fade' | 'even' | 'skip' | 'apart' | 'script' | 'quality'>>) {
    Object.assign(this, v)
    try { localStorage.setItem(this.#key(), JSON.stringify({ between: this.between, fade: this.fade, even: this.even, skip: this.skip, apart: this.apart, script: this.script, quality: this.quality })) } catch { /* storage can be full or switched off */ }
    player.tune()
  }
}
export const prefs = new Prefs()

// ---------- The player
export type From = { title: string; href: string; kind: string }
const LOUD = 4 // decibels above the usual reference, which leaves most music too quiet in a browser
const START = .03 // seconds a waiting song needs to begin sounding
const OPUS = !!document.createElement('audio').canPlayType('audio/ogg; codecs="opus"')
const AHEAD = 20 // seconds before its turn the next song is loaded
// Some phones let only their own buttons change the volume, so a fade is not possible there.
export const canFade = (() => { const a = new Audio(); a.volume = .5; return a.volume === .5 })()

class Player {
  queue = $state.raw<Song[]>([])
  // New names for songs that are queued. The sound carries on.
  patch(songs: Song[]) {
    if (!songs.length) return
    const by = new Map(songs.map((s) => [s.id, s])), now = (s: Song) => { const n = by.get(s.id); return n ? { ...s, ...n, why: s.why } : s }
    const ready = this.#ready?.id
    this.queue = this.queue.map(now)
    this.#order = this.#order.map(now)
    if (ready) this.#ready = this.queue.find((s) => s.id === ready) ?? null
    this.#describe()
    this.save()
  }
  index = $state(0)
  playing = $state(false)
  waiting = $state(false)
  time = $state(0)
  volume = $state(1)
  muted = $state(false)
  shuffle = $state(false)
  repeat = $state<'off' | 'all' | 'one'>('off')
  from = $state<From | null>(null)
  song = $derived<Song | undefined>(this.queue[this.index])
  length = $derived(this.song?.ms ?? 0)
  sleep = $state<number | 'song' | null>(null) // minutes left, or: stop when this song ends
  #order: Song[] = [] // before shuffling
  #source: Source = { kind: '', id: '' } // what was pressed play on; songs queued on their own carry theirs in “via”
  // Two players: one sounds, the other waits with the next song, so there is no gap between them.
  #a = new Audio()
  #b = new Audio()
  #ready: Song | null = null // what waits in #b
  #single = false // this browser allows only one
  #turn = 0 // timer until the next song takes over
  #ramp = 0 // timer of a fade
  #sleepAt = 0
  #sleeper = 0
  #heard = 0
  #last = 0
  #began = 0
  #failed = 0
  #saved = 0
  // While casting, the server plays and this player only shows it and passes on what is pressed.
  readonly cast = new Caster({ told: () => this.#told(), took: (v) => this.#took(v), adopt: (v) => this.#adopt(v), back: (k, ms, why) => this.#back(k, ms, why), say: (t) => notes.say(t) })
  #keys = new WeakMap<Song, string>() // tells apart the same song standing twice in the queue
  #mark = Math.random().toString(36).slice(2, 8)
  #made = 0
  #from = 0 // the place the speaker last told, and when
  #told_at = 0

  constructor() {
    for (const a of [this.#a, this.#b]) {
      a.preload = 'auto'
      const on = (k: string, f: () => void) => a.addEventListener(k, () => { if (a === this.#a && !this.cast.on) f() })
      on('timeupdate', () => {
        const d = a.currentTime - this.#last
        if (d > 0 && d < 2.5) this.#heard += d * 1000
        this.#last = a.currentTime
        this.time = a.currentTime * 1000
        this.#ahead()
        if (Date.now() - this.#saved > 5000) this.save()
      })
      on('seeking', () => (this.#last = a.currentTime))
      on('playing', () => { this.playing = true; this.waiting = false; this.#failed = 0 })
      on('waiting', () => (this.waiting = true))
      on('pause', () => { if (!a.ended) { this.playing = false; this.save() } })
      on('ended', () => this.#ended())
      a.addEventListener('error', () => {
        if (!a.getAttribute('src') || this.cast.on) return
        if (a !== this.#a) { this.#ready = null; return } // said when its turn comes
        this.playing = this.waiting = false
        notes.say(`“${this.song?.title}” cannot be played in this browser, or its file is not reachable.`)
        if (++this.#failed < 3 && this.index < this.queue.length - 1) this.next()
      })
    }
    addEventListener('pagehide', () => { this.#report(); this.save() })
    setInterval(() => { // between two answers of the server the song goes on
      if (this.cast.on && this.playing && !this.waiting) this.time = Math.min(this.#from + Date.now() - this.#told_at, this.length)
    }, 250)
    const s = navigator.mediaSession
    if (s) {
      s.setActionHandler('play', () => this.play())
      s.setActionHandler('pause', () => this.pause())
      s.setActionHandler('previoustrack', () => this.prev())
      s.setActionHandler('nexttrack', () => this.next())
      s.setActionHandler('seekto', (d) => d.seekTime != null && this.seek(d.seekTime * 1000))
    }
    addEventListener('keydown', (e) => {
      const t = e.target as HTMLElement
      if (e.ctrlKey || e.metaKey || e.altKey || t.closest('input,textarea,select,button,a,dialog,[role=menu]')) return
      if (e.key === ' ' && this.song) { e.preventDefault(); this.toggle() }
      if (e.key === 'ArrowRight' && e.shiftKey) this.next()
      if (e.key === 'ArrowLeft' && e.shiftKey) this.prev()
    })
  }

  // Sends how long the song was really heard. The server decides whether it counts.
  #report() {
    const s = this.song, ms = Math.round(this.#heard)
    this.#heard = 0
    if (s && ms >= 5000 && !me.guest && me.user) post('/plays', { song: s.id, at: this.#began, ms, from: s.via ?? this.#source }, { keepalive: true }).catch(() => {})
  }

  // ---------- Playing on a speaker
  #key(s: Song) {
    let k = this.#keys.get(s)
    if (!k) this.#keys.set(s, (k = this.#mark + ++this.#made))
    return k
  }
  #find = (key: string) => this.queue.findIndex((s) => this.#key(s) === key)
  #told(): Told {
    const a = Math.max(0, this.index - 50)
    return { queue: this.queue.slice(a, a + 1000).map((s) => ({ key: this.#key(s), song: s.id, from: s.via ?? this.#source })), key: this.song ? this.#key(this.song) : '', repeat: this.repeat }
  }
  #place(ms: number) {
    this.time = this.#from = ms
    this.#told_at = Date.now()
  }
  // This browser makes no sound of its own meanwhile.
  #hush() {
    this.#settle()
    for (const a of [this.#a, this.#b]) { a.pause(); a.removeAttribute('src'); a.load() }
    this.#ready = null
  }
  async castTo(to: Speaker) {
    if (!this.song) return notes.say('Play a song first, then choose a speaker.')
    if (this.cast.speaker?.id === to.id) return
    const was = this.playing, here = !this.cast.on
    if (here && was) this.#a.pause()
    const sleep = this.sleep === 'song' || !this.#sleepAt ? 0 : Math.max(1, Math.round((this.#sleepAt - Date.now()) / 1000))
    try {
      await this.cast.start(to, { ms: Math.round(this.time), play: was, stopAfter: this.sleep === 'song', sleep })
    } catch (e) {
      if (here && was) this.#go()
      return notes.say((e as Error).message)
    }
    this.#report() // what was heard here
    this.#hush()
    this.#place(this.time)
    this.playing = was
    this.waiting = true
  }
  stopCasting() { return this.cast.stop() }
  #took(v: Remote) {
    if (v.state !== 'on') { this.waiting = true; return }
    const i = this.#find(v.key)
    this.playing = v.playing
    this.waiting = v.busy
    if (i >= 0 && i !== this.index) { this.index = i; this.#describe(); this.save() }
    this.#place(v.ms)
    // The timers run on the server. This only shows them.
    if (v.stopAfter) { if (this.sleep !== 'song') this.#timer('song') }
    else if (v.sleep > 0) { if (typeof this.sleep !== 'number' || Math.abs(this.#sleepAt - Date.now() - v.sleep * 1000) > 5000) this.#timer(v.sleep / 60) }
    else if (this.sleep !== null) this.#timer(null)
  }
  #adopt(v: Remote) {
    this.#hush()
    const l = v.queue!.map((q) => { const s: Song = { ...q.song, ...(q.from?.kind ? { via: q.from } : {}) }; this.#keys.set(s, q.key); return s })
    this.queue = this.#order = l
    this.index = Math.max(0, this.#find(v.key))
    this.repeat = v.repeat
    this.#describe()
  }
  #back(key: string, ms: number, why: string) {
    const i = this.#find(key)
    if (i >= 0) this.index = i
    this.playing = this.waiting = false
    this.time = ms
    this.#last = ms / 1000
    this.save()
    if (why) notes.say(why)
  }

  // ---------- One song after another
  // The server sends the file itself, or a smaller copy that this browser can play.
  #src = (s: Song) => `/api/v1/songs/${s.id}/audio?quality=${prefs.quality}${OPUS ? '' : '&as=aac'}`
  // The song that follows by itself, if any.
  #after(): number {
    if (this.sleep === 'song' || !this.song) return -1
    if (this.repeat === 'one') return this.index
    if (this.index < this.queue.length - 1) return this.index + 1
    return this.repeat === 'all' ? 0 : -1
  }
  // Seconds of silence to leave out at the start, and seconds left until the music of this song ends.
  #head = (s: Song) => (prefs.skip ? (s.head ?? 0) / 1000 : 0)
  #left = () => this.#a.duration - this.#a.currentTime - (prefs.skip ? (this.song?.tail ?? 0) / 1000 : 0)
  #fadeTo(next: Song) {
    const now = this.song!
    if (prefs.between !== 'fade' || !canFade) return 0
    if (now.albumId === next.albumId && !this.shuffle && this.from?.kind === 'album') return 0 // an album stays as it was made
    return Math.min(prefs.fade, now.ms / 3000, next.ms / 3000)
  }
  // Called all the time while playing: loads the next song, and sets the moment it takes over.
  #ahead() {
    const a = this.#a, left = this.#left(), next = this.queue[this.#after()]
    if (!next || !Number.isFinite(left) || a.paused || this.#ramp) return
    if (prefs.between === 'off' || this.#single) { if (left <= 0 && !a.ended) this.#ended(); return } // the rest is silence
    if (!this.#b.paused) return
    const fade = this.#fadeTo(next), lead = fade || START
    if (left > lead + AHEAD) return
    if (this.#ready !== next) {
      this.#ready = next
      this.#b.src = this.#src(next)
      this.#b.load()
      if (this.#head(next)) this.#b.currentTime = this.#head(next)
    }
    if (left < lead + .6 && !this.#turn) this.#turn = window.setTimeout(() => { this.#turn = 0; this.#cross(next) }, Math.max(0, left - lead) * 1000)
  }
  #cross(next: Song) {
    const old = this.#a, i = this.#after(), fade = this.#fadeTo(next), left = this.#left()
    // Anything may have changed in the last half second. If so, the end of the song decides.
    if (this.queue[i] !== next || this.#ready !== next || old.paused || this.#b.readyState < 3 || !(left < (fade || START) + .5)) return
    this.#report()
    this.index = i
    this.#swap()
    const now = this.#a
    this.#begin(this.#head(next) * 1000)
    if (!fade) { this.tune(); this.#go(); return } // the old one plays its last moment
    const from = old.volume / (this.volume || 1), t0 = performance.now()
    now.volume = 0
    this.#go()
    this.#ramp = window.setInterval(() => {
      const x = Math.min(1, (performance.now() - t0) / fade / 1000)
      if (x === 1) return this.#settle()
      old.volume = Math.min(1, from * this.volume) * Math.cos(x * Math.PI / 2)
      now.volume = this.#level() * Math.sin(x * Math.PI / 2)
    }, 40)
  }
  #swap() {
    [this.#a, this.#b] = [this.#b, this.#a]
    this.#ready = null
    this.#a.muted = this.muted
  }
  // Ends a fade or a planned change at once, for when the person does something else.
  #settle() {
    clearTimeout(this.#turn)
    clearInterval(this.#ramp)
    this.#turn = this.#ramp = 0
    this.#b.pause()
    this.tune()
  }
  #describe() {
    const s = this.song
    if (s && navigator.mediaSession) navigator.mediaSession.metadata = new MediaMetadata({ title: s.title, artist: s.artist, album: s.album, artwork: [{ src: picture(s.albumId, 320), sizes: '320x320', type: 'image/jpeg' }] })
  }
  #begin(at = 0) {
    this.#last = at / 1000
    this.time = at
    this.#began = Date.now()
    this.#describe()
    this.save()
  }
  #load(start: boolean, at = 0) {
    const s = this.song
    if (!s) return
    if (this.cast.on) {
      this.#place(at)
      this.playing = this.waiting = start
      this.#describe()
      this.cast.do('jump', { key: this.#key(s), ms: Math.round(at), play: start })
      return this.save()
    }
    this.#settle()
    const ready = start && !at && this.#ready === s && this.#b.readyState >= 2
    if (start && !at) at = this.#head(s) * 1000
    if (ready) {
      this.#swap()
      this.#b.pause()
    } else {
      this.#a.src = this.#src(s)
      if (at) this.#a.currentTime = at / 1000
    }
    this.tune()
    this.#begin(at)
    if (start) this.#go()
  }
  #go() {
    const a = this.#a
    a.play().catch((e) => {
      if (e.name !== 'NotAllowedError' || a !== this.#a) return
      if (this.#b.currentSrc && !this.#single) { // this browser let only the first player start: stay with that one
        this.#single = true
        this.#settle()
        this.#swap()
        this.#a.src = this.#src(this.song!)
        this.tune()
        this.#go()
      } else { this.playing = false; notes.say('Press play once more: the browser asks for a click first.') }
    })
  }

  // ---------- How loud
  #usual = { queue: null as Song[] | null, gain: 0, known: false } // for songs without a measurement among others that have one
  #level() {
    const s = this.song
    let g = 0
    if (s && prefs.even) {
      if (this.#usual.queue !== this.queue) {
        const l = this.queue.filter((x) => x.gain != null)
        this.#usual = { queue: this.queue, gain: l.length ? l.reduce((n, x) => n + x.gain!, 0) / l.length : 0, known: l.length > 0 }
      }
      const album = this.from?.kind === 'album' && !this.shuffle
      // An album keeps its own differences: one level for all its songs.
      const own = album ? s.albumGain ?? (this.#usual.known ? this.#usual.gain : undefined) : s.gain
      if (this.#usual.known) g = (own ?? this.#usual.gain) + LOUD
    }
    let v = 10 ** (g / 20)
    if (s?.peak && v > 1) v = Math.max(1, Math.min(v, 1 / s.peak)) // turned up, but never so far that it distorts
    const left = this.#sleepAt ? this.#sleepAt - Date.now() : Infinity
    return Math.min(1, this.volume * v) * Math.min(1, Math.max(0, left / 20000))
  }
  tune() { if (!this.#ramp) this.#a.volume = this.#level() }
  setVolume(v: number) { this.volume = v; this.muted = v === 0; this.#a.muted = this.#b.muted = this.muted; this.tune(); this.save() }
  mute() { this.muted = !this.muted; if (!this.muted && this.volume === 0) this.setVolume(.5); this.#a.muted = this.#b.muted = this.muted }

  // ---------- What to play
  #mix(l: Song[], last = '') { return prefs.apart ? apart(l, last) : mix([...l]) }
  start(list: Song[], at = 0, from: From | null = null, shuffle = this.shuffle) {
    const first = list[at], ok = list.filter((s) => s.playable)
    if (!ok.length) return notes.say('None of these songs can be played right now.')
    this.#report()
    this.#order = ok
    this.shuffle = shuffle
    this.from = from
    const i = Math.max(0, ok.indexOf(first))
    this.#source = sourceOf(from, ok[i].id)
    this.queue = shuffle ? [ok[i], ...this.#mix(ok.filter((_, j) => j !== i), ok[i].artistId)] : ok
    this.index = shuffle ? 0 : i
    this.#load(true)
  }
  shuffled(list: Song[], from: From | null = null) { this.start(list, Math.floor(Math.random() * list.length), from, true) }
  play() {
    if (!this.song) return
    if (this.cast.on) { this.playing = true; this.#place(this.time); return this.cast.do('play') }
    if (!this.#a.getAttribute('src')) return this.#load(true, this.time)
    this.#go()
  }
  pause() {
    if (this.cast.on) { this.playing = false; return this.cast.do('pause') }
    this.#settle()
    this.#a.pause()
  }
  toggle() { this.playing ? this.pause() : this.play() }
  jump(i: number) { if (i >= 0 && i < this.queue.length) { this.#report(); this.index = i; this.#load(true) } }
  #ended() {
    if (this.sleep === 'song') {
      this.setSleep(null)
      this.#report()
      this.playing = false
      if (this.index < this.queue.length - 1) this.index++
      this.#load(false)
      notes.say('The sleep timer stopped the music.')
    } else if (this.repeat === 'one') this.jump(this.index)
    else this.next(true)
  }
  ended = $derived(this.index >= this.queue.length - 1 && this.repeat !== 'all') // nothing comes next
  next(end = false) {
    if (this.index < this.queue.length - 1) this.jump(this.index + 1)
    else if (this.repeat === 'all' && this.queue.length) this.jump(0)
    else if (end) { this.#report(); this.playing = false; this.seek(0) }
    else notes.say('This is the last song.')
  }
  prev() { if (this.time > 4000 || this.index === 0) this.seek(0); else this.jump(this.index - 1) }
  seek(ms: number) {
    this.#settle()
    this.time = Math.min(Math.max(ms, 0), this.length)
    if (this.cast.on) { this.#place(this.time); return this.cast.do('seek', { ms: Math.round(this.time) }) }
    if (this.#a.getAttribute('src')) { this.#a.currentTime = this.time / 1000; this.#last = this.time / 1000 }
  }
  setShuffle(on: boolean) {
    const s = this.song
    this.shuffle = on
    if (!s) return
    if (on) { this.queue = [s, ...this.#mix(this.queue.filter((x) => x !== s), s.artistId)]; this.index = 0 }
    else { const l = this.#order.includes(s) ? this.#order : this.queue; this.queue = l; this.index = Math.max(0, l.indexOf(s)) }
    this.save()
  }

  // ---------- Falling asleep
  setSleep(v: number | 'song' | null) {
    this.#timer(v)
    this.cast.timer({ stopAfter: v === 'song', sleep: typeof v === 'number' ? Math.round(v * 60) : 0 })
  }
  #timer(v: number | 'song' | null) {
    clearInterval(this.#sleeper)
    this.sleep = typeof v === 'number' ? Math.ceil(v) : v
    this.#sleepAt = typeof v === 'number' ? Date.now() + v * 60000 : 0
    this.tune()
    if (typeof v === 'number') this.#sleeper = window.setInterval(() => {
      const left = this.#sleepAt - Date.now()
      if (left > 0) { this.sleep = Math.ceil(left / 60000); if (left < 21000) this.tune(); return }
      if (this.cast.on) return this.#timer(null) // the server pauses the speaker, and says so
      this.pause() // before the volume comes back
      this.setSleep(null)
      notes.say('The sleep timer stopped the music.')
    }, 250)
  }
  longer(min: number) { if (this.#sleepAt) this.setSleep(Math.max(0, this.#sleepAt - Date.now()) / 60000 + min) }

  // ---------- The queue
  add(songs: Song[], next: boolean) {
    const can = songs.filter((s) => s.playable), ok = can.map((s) => ({ ...s, via: { kind: 'song', id: can[0].id } })) // copies, so the same song can stand in the queue twice
    if (!ok.length) return notes.say('None of these songs can be played right now.')
    if (!this.song) return this.start(ok, 0, null, false)
    const at = next ? this.index + 1 : this.queue.length
    this.queue = [...this.queue.slice(0, at), ...ok, ...this.queue.slice(at)]
    this.#order = [...this.#order, ...ok]
    this.save()
    notes.say(next ? (ok.length > 1 ? 'These play next' : 'Plays next') : 'Added to the queue')
  }
  remove(i: number) {
    if (i === this.index) return
    const s = this.queue[i]
    this.queue = this.queue.filter((_, j) => j !== i)
    this.#order = this.#order.filter((x) => x !== s)
    if (i < this.index) this.index--
    this.save()
  }
  move(i: number, to: number) {
    if (to < 0 || to >= this.queue.length) return
    const now = this.song, l = [...this.queue]
    l.splice(to, 0, ...l.splice(i, 1))
    this.queue = l
    this.index = l.indexOf(now!)
    this.save()
  }
  clearNext() {
    const queue = this.queue, order = this.#order, rest = new Set(queue.slice(this.index + 1)), now = this.song
    if (!rest.size) return
    this.queue = queue.slice(0, this.index + 1)
    this.#order = order.filter((s) => !rest.has(s))
    this.save()
    notes.say('Nothing plays after this song', { label: 'Undo', run: () => { if (this.song === now) { this.queue = queue; this.#order = order; this.save() } } })
  }
  save() {
    this.cast.sync()
    this.#saved = Date.now()
    if (!me.user) return
    try {
      const a = Math.max(0, this.index - 50)
      localStorage.setItem('grooly.player.' + me.user.id, JSON.stringify({ queue: this.queue.slice(a, a + 500), index: this.index - a, time: this.time, volume: this.volume, shuffle: this.shuffle, repeat: this.repeat, from: this.from, source: this.#source }))
    } catch { /* storage can be full or switched off */ }
  }
  restore() {
    prefs.load()
    try {
      const v = JSON.parse(localStorage.getItem('grooly.player.' + me.user!.id) ?? 'null')
      if (!v?.queue?.length) return
      this.queue = this.#order = v.queue
      this.index = v.index
      this.time = v.time ?? 0
      this.shuffle = v.shuffle
      this.repeat = v.repeat
      this.from = v.from
      this.#source = v.source ?? sourceOf(v.from, v.queue[v.index]?.id ?? '')
      this.setVolume(v.volume ?? 1)
    } catch { /* start empty */ } finally { if (!me.guest) this.cast.adopt() }
  }
  clear() { // when someone signs out
    this.cast.forget()
    this.#report()
    this.setSleep(null)
    this.#settle()
    for (const a of [this.#a, this.#b]) { a.pause(); a.removeAttribute('src') }
    this.#ready = null
    this.queue = this.#order = []
    this.index = this.time = 0
    this.playing = false
    this.from = null
  }
}
export const player = new Player()

// ---------- Menus
export const folderOf = (s: Song) => s.path.replace(/[\\/][^\\/]*$/, '')
export const folderHref = (path: string) => '/library?tab=Folders&path=' + encodeURIComponent(path)

// Names have changed: pages look again, and the queue learns the new ones.
export async function renamed() {
  over.edited++
  const ids = [...new Set(player.queue.map((s) => s.id))].slice(0, 2000)
  if (ids.length) player.patch(await post<Song[]>('/songs/these', { ids }).catch(() => []))
}
export async function undo(change: string) {
  const r = await trying(() => post<{ left?: string[] }>(`/changes/${change}/undo`))
  if (!r) return false
  over.told = null
  notes.say(r.left?.length ? `Undone, but another program changed ${r.left.length === 1 ? '“' + base(r.left[0]) + '”' : r.left.length + ' files'} since, so what it changed was left as it is` : 'Undone')
  over.all++ // a cover may be another one again
  await renamed()
  return true
}

export const songMenu = (s: Song, more: Choice[] = []): Choice[] => [
  { icon: 'queue', label: 'Play next', run: () => player.add([s], true) },
  { icon: 'plus', label: 'Add to the queue', run: () => player.add([s], false) },
  ...(me.guest ? [] : [{ icon: 'save', label: 'Add to a playlist', run: () => (over.adding = [s.id]) } as Choice]),
  { icon: 'file', label: 'Song details', run: () => (over.details = s), line: true },
  ...(me.owner ? [{ icon: 'edit', label: 'Edit details', run: () => (over.edit = [s]) }] as Choice[] : []),
  { icon: 'disc', label: 'Go to the album', run: () => router.go('/album/' + s.albumId), line: true },
  { icon: 'user', label: 'Go to the artist', run: () => router.go('/artist/' + s.artistId) },
  ...(s.path ? [{ icon: 'folder', label: 'Open its folder', run: () => router.go(folderHref(folderOf(s))) } as Choice] : []),
  ...more,
]

// Every song of an album, artist, folder or playlist.
export type Kind = 'album' | 'artist' | 'folder' | 'playlist'
export async function gather(kind: Kind, id: string): Promise<Song[]> {
  if (kind === 'album') return (await get<{ songs: Song[] }>('/albums/' + id)).songs
  if (kind === 'artist') return (await get<{ top: Song[] }>(`/artists/${id}?limit=5000`)).top
  if (kind === 'folder') return (await get<{ songs: Song[] }>('/browse?deep=1&path=' + encodeURIComponent(id))).songs
  return (await get<{ items: { song: Song | null }[] }>('/playlists/' + id)).items.flatMap((i) => i.song ?? [])
}
export const listMenu = (load: () => Promise<Song[]>, more: Choice[] = []): Choice[] => {
  const then = (f: (l: Song[]) => void) => async () => { const l = await trying(load); if (l) f(l) }
  return [
    { icon: 'queue', label: 'Play next', run: then((l) => player.add(l, true)) },
    { icon: 'plus', label: 'Add to the queue', run: then((l) => player.add(l, false)) },
    ...(me.guest ? [] : [{ icon: 'save', label: 'Add all to a playlist', run: then((l) => (over.adding = l.map((s) => s.id))) } as Choice]),
    ...more,
  ]
}
export const sleepMenu = (): Choice[] => [
  ...[15, 30, 45, 60].map((n) => ({ icon: 'moon', label: n === 60 ? 'Stop in 1 hour' : `Stop in ${n} minutes`, run: () => { player.setSleep(n); notes.say(`The music stops in ${n === 60 ? '1 hour' : n + ' minutes'}`) } }) as Choice),
  { icon: 'moon', label: 'Stop when this song ends', on: player.sleep === 'song', run: () => { player.setSleep('song'); notes.say('The music stops when this song ends') } },
  ...(typeof player.sleep === 'number' ? [{ icon: 'plus', label: '5 more minutes', line: true, run: () => player.longer(5) } as Choice] : []),
  ...(player.sleep !== null ? [{ icon: 'x', label: 'Turn off', line: player.sleep === 'song', run: () => { player.setSleep(null); notes.say('Sleep timer off') } } as Choice] : []),
]
export const sleepText = () => (player.sleep === 'song' ? 'Stops after this song' : `Stops in ${player.sleep} min`)
