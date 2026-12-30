<script lang="ts">
  import { clock, del, get, many, post, put, type Folder } from '../api'
  import { notes, trying } from '../state.svelte'
  import Icon from './Icon.svelte'
  import Switch from './Switch.svelte'
  type Failed = { id: string; title: string; artist: string; ms: number; for: string; by: string; why: string }
  type State = { on: boolean; ready: boolean; version: string; format: 'opus' | 'm4a' | 'mp3'; folder: string; problem: string; until: number; now: { id: string; title: string; artist: string; step: 'looking' | 'downloading' | 'adding'; percent: number } | null; waiting: number; placed: number; failed: Failed[]; updating: boolean }
  type Offer = { title: string; artist: string; album: string; ms: number; video: string; sure: boolean }
  // changed: something arrived, so the lists around this part are out of date.
  let { folders, changed }: { folders: Folder[]; changed: () => void } = $props()
  let d = $state.raw<State | null>(null), error = $state(''), updating = $state(false)
  let picking = $state(''), q = $state(''), offers = $state.raw<Offer[] | null>(null), perr = $state(''), all = $state(false)
  const formats = [['opus', 'Opus', 'Best sound. Kept exactly as YouTube has it'], ['m4a', 'M4A', 'Kept as YouTube has it. For older Apple devices'], ['mp3', 'MP3', 'Plays everywhere. Converted, so larger but not better']] as const
  const steps = { looking: 'Looking for the right recording', downloading: 'Downloading', adding: 'Adding names and cover' }
  const at = (t: number) => new Date(t).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })

  let before = ''
  function take(s: State) {
    d = s
    error = ''
    const now = `${s.waiting} ${s.placed} ${s.failed.length}`
    if (before && before !== now) changed()
    before = now
  }
  const load = () => get<State>('/downloads').then(take).catch((e) => (error = e.message))
  load()
  const lively = $derived(!!d?.on && (!!d.now || d.waiting + d.placed > 0) && !d.until)
  $effect(() => { const t = setInterval(load, lively ? 1500 : 10000); return () => clearInterval(t) })
  const set = async (o: Partial<{ on: boolean; format: string; folder: string }>) => { const s = await trying(() => put<State>('/downloads', o)); if (s) take(s); else load() }
  const act = async (f: () => Promise<unknown>, done?: string) => { await trying(f, done); await load() }

  async function update() {
    updating = true
    const had = d?.version
    const r = await trying(() => post<{ version: string }>('/downloads/update'))
    updating = false
    if (r) notes.say(r.version === had ? 'yt-dlp is already the newest' : `yt-dlp ${r.version} is in use`)
    load()
  }
  async function search(id: string, words = '') {
    offers = null
    perr = ''
    try {
      const r = await get<{ q: string; offers: Offer[] }>(`/downloads/${id}/offers?q=${encodeURIComponent(words)}`)
      if (picking !== id) return
      offers = r.offers
      q = r.q
    } catch (e) { if (picking === id) perr = (e as Error).message }
  }
  function pick(id: string) { if (picking === id) picking = ''; else { picking = id; q = ''; search(id) } }
  const choose = (id: string, video: string) => { picking = ''; act(() => post('/downloads/' + id, { video }), 'Chosen. It downloads next.') }
</script>

<Switch title="Download approved songs" sub="Finds each approved song on YouTube Music and saves its sound to your music folder, with names and cover. YouTube’s terms do not allow this without permission, and copying music can be against the law where you live. Use it only for music you may copy." on={!!d?.on} set={(on) => set({ on })} />
{#if error}<p class="err" role="alert">{error}</p>{/if}
{#if d?.on}{@const s = d}
  <div class="set wrap"><span class="words"><b>Kind of file</b><span class="small soft">{formats.find(([k]) => k === s.format)?.[2]}</span></span>
    <div class="tabs" role="group" aria-label="Kind of file">{#each formats as [k, t]}<button type="button" class="f" aria-pressed={s.format === k} onclick={() => set({ format: k })}>{t}</button>{/each}</div></div>
  {#if folders.length > 1}<div class="set wrap"><label for="dlf" class="words"><b>Put new songs in</b><span class="small soft">Under a folder for the artist and the album</span></label><select id="dlf" class="in" style="height:44px;width:auto;max-width:100%" value={s.folder} onchange={(e) => set({ folder: e.currentTarget.value })}>{#each folders as f (f.id)}<option value={f.id}>{f.path}</option>{/each}</select></div>{/if}
  <div class="set wrap"><span class="words"><b>yt-dlp{s.version ? ' ' + s.version : ''}</b><span class="small soft">The free program that gets the sound. YouTube changes often: update it when downloads stop working</span></span><button type="button" class="f" disabled={updating || s.updating} onclick={update}>{updating || s.updating ? 'Updating…' : 'Update'}</button></div>

  <div class="panel live" role="status">
    {#if s.problem}<span class="mark"><Icon name={s.until ? 'clock' : 'alert'} size={26} /></span><span class="words"><b>{s.until ? `Paused until ${at(s.until)}` : 'Downloads cannot go on'}</b><span class="small soft">{s.problem}{s.waiting ? ` ${many(s.waiting, 'song waits', 'songs wait')}.` : ''}</span></span>
    {:else if s.now}{@const n = s.now}<span class="mark"><Icon name="into" size={26} /></span><span class="words"><b class="cut">{n.title}</b><span class="small soft cut">{n.artist ? n.artist + ' · ' : ''}{steps[n.step]}{n.step === 'downloading' && n.percent ? ` · ${n.percent}%` : ''}</span><span class="track" aria-hidden="true"><span class:busy={!n.percent} style="width:{Math.max(n.percent, 12)}%"></span></span></span><span class="num">{s.waiting > 1 ? `${s.waiting - 1} more` : 'Last one'}</span>
    {:else if s.waiting}<span class="mark"><Icon name="clock" size={26} /></span><span class="words"><b>{many(s.waiting, 'song waits', 'songs wait')}</b><span class="small soft">The next one starts by itself. Songs that did not work are tried again later.</span></span>
    {:else if s.placed}<span class="mark"><Icon name="into" size={26} /></span><span class="words"><b>Adding {many(s.placed, 'song')} to the library</b><span class="small soft">Grooly is reading the new files.</span></span>
    {:else}<span class="mark"><Icon name="check" size={26} /></span><span class="words"><b>Nothing to download</b><span class="small soft">Approved songs start by themselves.</span></span>{/if}
  </div>
{/if}

{#if d?.on && d.failed.length}{@const l = d.failed}
  <section class="sec look"><div class="head" style="flex-wrap:wrap"><h3>{many(l.length, 'song needs', 'songs need')} a look</h3><button type="button" class="f" onclick={() => act(() => post('/downloads/again'), 'Trying again')}>Try all again</button></div>
    <ul class="fails">{#each all ? l : l.slice(0, 8) as f (f.id)}<li class="panel"><div class="row"><span class="words"><b>{f.title}{f.ms ? ` · ${clock(f.ms)}` : ''}</b><span class="small soft">{[f.artist, `“${f.for}”`, f.by].filter(Boolean).join(' · ')}</span><span class="small why">{f.why}</span></span>
        <span class="acts"><button type="button" class="f" class:solid={picking === f.id} aria-expanded={picking === f.id} onclick={() => pick(f.id)}>Choose</button><button type="button" class="f" onclick={() => act(() => post('/downloads/' + f.id, {}), 'Trying again')}>Try again</button><button type="button" class="f" onclick={() => act(() => del('/downloads/' + f.id), 'Left out. You can still add a file.')}>Leave out</button></span></div>
      {#if picking === f.id}<div class="pick"><form class="row" style="flex-wrap:nowrap;gap:10px" onsubmit={(e) => { e.preventDefault(); search(f.id, q) }}><label class="hid" for="dlq">Search on YouTube Music</label><input id="dlq" class="in" placeholder="Artist and title" autocomplete="off" maxlength="200" bind:value={q}><button class="f">Search</button></form>
        {#if perr}<p class="err" role="alert">{perr}</p>{:else if !offers}<p class="soft" role="status">Searching…</p>{:else if !offers.length}<p class="soft">Nothing found. Try other words.</p>
        {:else}<ul class="list">{#each offers as o (o.video)}<li class="r"><span class="words"><b class="cut">{o.title}</b><span class="small soft cut">{[o.artist, o.album].filter(Boolean).join(' · ')}</span></span>{#if o.sure}<span class="fits"><Icon name="check" size={18} />Fits</span>{/if}<span class="num">{o.ms ? clock(o.ms) : ''}</span><a class="i" style="width:44px;height:44px" href="https://music.youtube.com/watch?v={o.video}" target="_blank" rel="noreferrer" aria-label="Listen to {o.title} by {o.artist} on YouTube Music" title="Listen on YouTube Music"><Icon name="play" /></a><button type="button" class="f" aria-label="Use {o.title} by {o.artist}" onclick={() => choose(f.id, o.video)}>Use</button></li>{/each}</ul>{/if}</div>{/if}</li>{/each}</ul>
    {#if l.length > 8 && !all}<button type="button" class="f" style="align-self:flex-start" onclick={() => (all = true)}>Show all {l.length}</button>{/if}</section>
{/if}

<style>
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
  h3 { font-size: 18px; line-height: 26px; font-weight: 700 }
  .words { flex: 1; min-width: 0; display: flex; flex-direction: column }
  .wrap { flex-wrap: wrap }
  .wrap .words { min-width: min(260px, 100%) }
  .live { display: flex; align-items: center; gap: 18px; margin: 6px 0 20px }
  .live .words { gap: 2px }
  .mark { width: 48px; height: 48px; border-radius: 50%; background: rgba(255,255,255,.1); display: flex; align-items: center; justify-content: center; flex: none }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 10px }
  .track span { display: block; height: 100%; border-radius: 3px; background: #fff; transition: width .4s }
  .busy { animation: breathe 1.4s ease-in-out infinite alternate }
  @keyframes breathe { from { opacity: .35 } to { opacity: 1 } }
  @media (prefers-reduced-motion: reduce) { .busy { animation: none } }
  .look { padding-bottom: 20px }
  .fails { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 10px }
  .fails .words { min-width: min(260px, 100%) }
  .why { color: #e2e2e2; margin-top: 6px; max-width: 80ch }
  .acts { display: flex; gap: 8px; flex-wrap: wrap }
  .pick { display: flex; flex-direction: column; gap: 12px; margin-top: 16px; padding-top: 16px; border-top: 1px solid rgba(255,255,255,.12) }
  .pick .words { min-width: 0 }
  .fits { display: flex; align-items: center; gap: 6px; font-size: 14px; color: #ddd; flex: none }
  @media (max-width: 760px) { .fits, .pick .num { display: none } .live { gap: 14px } }
</style>
