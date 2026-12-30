<script lang="ts">
  // The songs of the library: what they lack, what waits for the owner, and going through it.
  import { del, get, many, post, put, type Health, type Review as Song } from '../api'
  import { over, router, trying } from '../state.svelte'
  import type { Look } from './Tidy.svelte'
  import Icon from './Icon.svelte'
  import Names from './Names.svelte'
  import Problems from './Problems.svelte'
  import Review, { type State } from './Review.svelte'
  import Switch from './Switch.svelte'
  let { on: covers }: { on: boolean } = $props() // covers are looked for online

  type V = { on: boolean; apple: boolean; fill: boolean; run: Look; health: Health; songs: Song[]; quiet: string[] }
  let v = $state.raw<V | null>(null), of = $state<State>('check'), tab = $state<State | ''>(''), error = $state(''), busy = $state(false)
  const reviewing = $derived(new URLSearchParams(router.path.split('?')[1] ?? '').get('view') === 'review')
  let asked = 0
  async function load() {
    const n = ++asked
    try {
      let s: State = tab || 'check'
      let x = await get<V>(`/found?state=${s}&limit=500`)
      // Open on the list that has something in it.
      if (!tab) {
        const first = x.health.check ? 'check' : x.health.sure ? 'sure' : x.health.none ? 'none' : 'check'
        if (first !== 'check') x = await get<V>(`/found?state=${(s = first)}&limit=500`)
        if (n === asked) tab = first
      }
      if (n === asked) { v = x; of = s; error = '' }
    } catch (e) { error = (e as Error).message }
  }
  $effect(() => { tab; over.edited; reviewing; load() })
  // While songs are being looked up the lists grow.
  $effect(() => { if (!v?.run.running) return; const t = setTimeout(load, 3000); return () => clearTimeout(t) })

  // How long is left, from how fast it has gone since this page saw it start.
  let from: { at: number; done: number } | null = null, left = $state('')
  $effect(() => {
    const r = v?.run
    if (!r?.running) { from = null; left = ''; return }
    from ??= { at: Date.now(), done: r.done }
    const did = r.done - from.done
    if (did < 3) return
    const minutes = Math.ceil(((r.all - r.done) * (Date.now() - from.at)) / did / 60000)
    left = minutes <= 1 ? 'About a minute left.' : `About ${minutes.toLocaleString('en')} minutes left.`
  })

  let kind = $state('')
  const waiting = $derived(v ? v.health.check + v.health.sure : 0)
  const show = (id: string) => document.getElementById(id)?.scrollIntoView({ behavior: 'smooth', block: 'start' })
  const open = (s: State | '' = '') => { tab = s; router.go('/server?tab=Tidy&of=songs&view=review') }
  const set = async (body: Record<string, boolean>) => { await trying(() => put('/server', body)); await load() }
  const run = async (f: () => Promise<unknown>) => { busy = true; await trying(f); await load(); busy = false }
  const tiles = $derived(v ? ([['', 'All songs', v.health.songs], ['artist', 'Unknown artist', v.health.unknown], ['year', 'No year', v.health.noYear], ['cover', 'No cover', v.health.noCover], ['guessed', 'Guessed names', v.health.guessed]] as const) : [])
</script>

{#if error}<p class="err" role="alert">{error}</p><div><button type="button" class="f" onclick={load}>Try again</button></div>
{:else if !v}<p class="soft" role="status">Loading…</p>
{:else if reviewing}
  <div class="row" style="justify-content:space-between">
    <a class="f back" href="/server?tab=Tidy&of=songs"><Icon name="back" size={20} />Songs overview</a>
    <button type="button" class="f narrow" onclick={() => (over.clean = true)}><Icon name="broom" size={18} />Clean up</button>
    {#if v.run.running}<span class="small soft" role="status">Looking: {v.run.done.toLocaleString('en')} of {v.run.all.toLocaleString('en')}. {left}</span>{/if}
  </div>
  <Review songs={of === (tab || 'check') ? v.songs : null} quiet={v.quiet} health={v.health} bind:tab={() => tab || 'check', (x) => (tab = x)} {covers} changed={load} />
{:else}
  <Names>
    {#if v.health.songs}
      <ul class="health" aria-label="Library health">
        {#each tiles as [k, t, n]}<li><button type="button" aria-pressed={kind === k && !!k} onclick={() => { kind = k; show('problems') }}><b>{n.toLocaleString('en')}</b><span class="small">{t}</span></button></li>{/each}
        <li><button type="button" class:loud={waiting > 0} onclick={() => open()}><b>{waiting.toLocaleString('en')}</b><span class="small">Waiting for review</span></button></li>
      </ul>

      <section class="panel banner" aria-label="Finding details">
        <span class="text" role="status">
          {#if v.run.running}
            <b>Finding details: {v.run.done.toLocaleString('en')} of {v.run.all.toLocaleString('en')}</b>
            <span class="small soft cut">{[v.run.album && 'Now: ' + v.run.album + '.', left, 'You can leave this page.'].filter(Boolean).join(' ')}</span>
            {#if v.run.all}<span class="track"><span style="width:{(100 * v.run.done) / v.run.all}%"></span></span>{/if}
            {#if waiting}<span class="small soft">{many(waiting, 'match', 'matches')} to check so far. You can start now.</span>{/if}
          {:else if v.run.problem}<b>Stopped early</b><span class="small soft">{v.run.problem} What is done is kept.</span>
          {:else if waiting}
            <b>{many(waiting, 'match', 'matches')} {waiting === 1 ? 'needs' : 'need'} your eye</b>
            <span class="small soft">{v.run.filled ? `${many(v.run.filled, 'sure match was', 'sure matches were')} filled in by themselves.` : 'Nothing is changed until you apply it.'}</span>
          {:else if !v.on}<b>Finding details is switched off</b><span class="small soft">Turning it on sends song names, artists, albums and lengths. Your files are never sent.</span>
          {:else if v.health.waiting}<b>{many(v.health.waiting, 'song')} still to look up</b><span class="small soft">About one song a second.</span>
          {:else}<b>Everything has been looked up</b><span class="small soft">{v.health.none ? `${many(v.health.none, 'song was', 'songs were')} not found. You can search for them yourself.` : 'New songs are looked up as they arrive.'}</span>{/if}
        </span>
        <span class="buttons">
          {#if v.run.running}<button type="button" class="f" disabled={busy} onclick={() => run(() => del('/found/run'))}>Pause</button>
          {:else if v.on && v.health.waiting}<button type="button" class="f" disabled={busy} onclick={() => run(() => post('/found/run'))}>Carry on</button>{/if}
          {#if !v.on && !waiting}<button type="button" class="f solid" onclick={() => set({ onlineDetails: true })}>Turn on</button>{/if}
          {#if v.run.filled}<button type="button" class="f" onclick={() => show('changes')}>See what was filled</button>{/if}
          {#if waiting}<button type="button" class="f solid" onclick={() => open()}>Review {waiting.toLocaleString('en')}</button>
          {:else if v.health.none}<button type="button" class="f" onclick={() => open('none')}>See the {v.health.none.toLocaleString('en')} not found</button>{/if}
        </span>
      </section>
    {/if}

    <Problems bind:kind online={v.on} changed={load} />

    {#if v.health.songs}
      <section class="sec"><h2>Finding details online</h2>
        <div>
          <Switch title="Find missing details online" sub="Sends the names of songs that lack details to musicbrainz.org and lrclib.net, and what you type when you search. Your files are not changed." on={v.on} set={(x) => set({ onlineDetails: x })} />
          {#if v.on}
            <Switch title="Fill in sure matches for new music" sub="Songs that were already here always wait for you." on={v.fill} set={(x) => set({ fillSure: x })} />
            <Switch title="Also ask Apple’s music search" sub="It finds more, also misspelt or Hindi titles. Apple’s terms keep its results for promoting its store, so decide whether your use fits." on={v.apple} set={(x) => set({ askApple: x })} />
          {/if}
        </div>
      </section>
    {/if}
  </Names>
{/if}

<style>
  .health { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fit, minmax(128px, 1fr)); gap: 12px }
  .health li { display: flex; min-width: 0 }
  .health button { flex: 1; display: flex; flex-direction: column; gap: 2px; text-align: left; padding: 16px; border: 0; border-radius: 12px; background: #1d1d1d; color: #fff; font: inherit; cursor: pointer }
  .health button:hover { background: #2a2a2a }
  .health button[aria-pressed=true] { box-shadow: inset 0 0 0 2px #fff }
  .health button.loud { background: #fff; color: #0f0f0f }
  .health b { font-size: 28px; line-height: 34px; font-weight: 700 }
  .banner { display: flex; align-items: center; gap: 16px; flex-wrap: wrap }
  .text { flex: 1; min-width: 240px; display: flex; flex-direction: column; gap: 2px }
  .text b { font-weight: 500; font-size: 16px; line-height: 22px }
  .buttons { display: flex; gap: 10px; flex-wrap: wrap }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin: 8px 0 }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  .narrow { display: none; align-items: center; gap: 8px }
  @media (max-width: 900px) { .narrow { display: inline-flex } }
  .back { display: inline-flex; align-items: center; gap: 8px; text-decoration: none }
  @media (max-width: 760px) { .health { grid-template-columns: repeat(2, minmax(0, 1fr)) } }
</style>
