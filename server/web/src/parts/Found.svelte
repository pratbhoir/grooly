<script lang="ts">
  // Looking up what songs lack, and reviewing what was found.
  import { del, get, many, post, put, type Change, type Health, type Review } from '../api'
  import { notes, over, renamed, trying, undo } from '../state.svelte'
  import type { Look } from './Tidy.svelte'
  import Match from './Match.svelte'
  import AlbumMatch from './AlbumMatch.svelte'
  import Problems from './Problems.svelte'
  import { grouped } from '../albums'
  let { on: covers }: { on: boolean } = $props() // covers are looked for online
  import Switch from './Switch.svelte'
  import Names from './Names.svelte'

  type State = 'check' | 'sure' | 'none'
  type V = { on: boolean; apple: boolean; fill: boolean; run: Look; health: Health; songs: Review[] }
  let v = $state.raw<V | null>(null), tab = $state<State | ''>(''), error = $state(''), busy = $state(false), shown = $state(8)
  let asked = 0
  async function load() {
    const n = ++asked
    try {
      let x = await get<V>('/found?state=' + (tab || 'check'))
      if (!tab && !x.health.check && x.health.sure) { tab = 'sure'; x = await get<V>('/found?state=sure') }
      if (n === asked) { v = x; error = '' }
    } catch (e) { error = (e as Error).message }
  }
  $effect(() => { tab; over.edited; load() })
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
  const items = $derived(grouped(v?.songs ?? []))
  let kind = $state('')
  const show = (id: string) => document.getElementById(id)?.scrollIntoView({ behavior: 'smooth', block: 'start' })
  const set = async (body: Record<string, boolean>) => { await trying(() => put('/server', body)); await load() }
  const run = async (f: () => Promise<unknown>) => { busy = true; await trying(f); await load(); busy = false }
  async function all() {
    busy = true
    const r = await trying(() => post<Change>('/found/sure'))
    if (r) {
      await renamed()
      if (r.id !== '0') notes.say(`Filled in ${many(r.songs, 'song')}`, { label: 'Undo', run: () => undo(r.id) })
    }
    await load()
    busy = false
  }
  const lacks = $derived(v ? ([['artist', 'No artist', v.health.unknown], ['year', 'No year', v.health.noYear], ['cover', 'No cover', v.health.noCover], ['guessed', 'Guessed names', v.health.guessed]] as const) : [])
  const tabs = $derived(v ? ([['check', 'To check', v.health.check], ['sure', 'Sure', v.health.sure], ['none', 'Not found', v.health.none]] as const) : [])
  const status = $derived(!v ? '' : v.run.running ? `Looking: ${v.run.done.toLocaleString('en')} of ${v.run.all.toLocaleString('en')}, ${v.run.found.toLocaleString('en')} to see` : v.run.problem ? 'Stopped early' : v.health.waiting ? `${many(v.health.waiting, 'song')} still to look up` : 'Everything has been looked up')
</script>

{#if v && v.health.songs}
  <ul class="health" aria-label="Library health">
    <li><button type="button" onclick={() => { kind = ''; show('problems') }}><b>{v.health.songs.toLocaleString('en')}</b><span class="small soft">Songs</span></button></li>
    {#each lacks as [k, t, n]}<li><button type="button" onclick={() => { kind = k; show('problems') }}><b>{n.toLocaleString('en')}</b><span class="small soft">{t}</span></button></li>{/each}
    <li><button type="button" onclick={() => show('missing')}><b>{(v.health.check + v.health.sure).toLocaleString('en')}</b><span class="small soft">Waiting for review</span></button></li>
  </ul>
  {#if v.health.check + v.health.sure}
    <div class="panel row" style="justify-content:space-between"><span role="status"><b>{many(v.health.check + v.health.sure, 'match', 'matches')} {v.health.check + v.health.sure === 1 ? 'needs' : 'need'} your eye</b>{#if v.run.filled}<span class="small soft" style="display:block">{many(v.run.filled, 'song was', 'songs were')} filled in by Grooly. Undo is under Changes.</span>{/if}</span>
      <button type="button" class="f solid" onclick={() => show('missing')}>Review</button></div>
  {/if}
{/if}

<Names>
<section class="sec" id="missing"><h2>Missing details</h2>
  {#if error}<p class="err" role="alert">{error}</p><div><button type="button" class="f" onclick={load}>Try again</button></div>
  {:else if !v}<p class="soft" role="status">Loading…</p>
  {:else}
    <div>
      <Switch title="Find missing details online" sub="Sends the names of songs that lack details to musicbrainz.org and lrclib.net, and what you type when you search. Your files are not changed." on={v.on} set={(x) => set({ onlineDetails: x })} />
      {#if v.on}
        <Switch title="Fill in sure matches for new music" sub="Songs that were already here always wait for you." on={v.fill} set={(x) => set({ fillSure: x })} />
        <Switch title="Also ask Apple’s music search" sub="It finds more, also misspelt or Hindi titles. Apple’s terms keep its results for promoting its store, so decide whether your use fits." on={v.apple} set={(x) => set({ askApple: x })} />
        <div class="set"><span style="flex:1;min-width:0" role="status"><b>{status}</b><span class="small soft cut" style="display:block">{v.run.running ? [v.run.album && 'Now: ' + v.run.album + '.', left, 'You can leave this page.'].filter(Boolean).join(' ') : v.run.problem || (v.run.at && v.run.all ? `Last time: ${(v.run.filled ?? 0).toLocaleString('en')} filled in, ${v.run.found.toLocaleString('en')} for you to check.` : 'About one song a second, so a large library takes a while.')}</span>{#if v.run.running && v.run.all}<span class="track"><span style="width:{(100 * v.run.done) / v.run.all}%"></span></span>{/if}</span>
          {#if v.run.running}<button type="button" class="f" disabled={busy} onclick={() => run(() => del('/found/run'))}>Pause</button>{:else}<button type="button" class="f" disabled={busy || !v.health.waiting} onclick={() => run(() => post('/found/run'))}>Carry on</button>{/if}</div>
      {/if}
    </div>
    {#if v.health.check || v.health.sure || v.health.none}
      <div class="tabs" role="group" aria-label="What was found">{#each tabs as [k, t, n]}<button type="button" class="f" aria-pressed={(tab || 'check') === k} onclick={() => { tab = k; shown = 8 }}>{t} {n}</button>{/each}</div>
      {#if (tab || 'check') === 'sure' && v.songs.length}
        <div class="row" style="justify-content:space-between"><p class="soft">Two services agree, or the album matches your file. Only empty details are filled.</p><button type="button" class="p solid" style="padding:0 22px" disabled={busy} onclick={all}>Fill in all {v.health.sure.toLocaleString('en')}</button></div>
      {/if}
      {#if v.songs.length}<p class="small soft keys">With a card selected: Space plays, ↑ ↓ move, Enter applies, S skips. Listening here does not count as a play.</p>{/if}
      {#each items.slice(0, shown) as s (s.id)}{#if 'options' in s}<AlbumMatch v={s} changed={load} {covers} />{:else}<Match v={s} changed={load} {covers} />{/if}{:else}<p class="soft">Nothing here.</p>{/each}
      {#if items.length > shown}<div><button type="button" class="p" style="padding:0 22px" onclick={() => (shown += 20)}>Show more ({items.length - shown} left)</button></div>{/if}
    {/if}
  {/if}
</section>
{#if v}<Problems bind:kind online={v.on} changed={load} />{/if}
</Names>

<style>
  .health { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fit, minmax(128px, 1fr)); gap: 12px }
  .health li { display: flex; min-width: 0 }
  .health button { flex: 1; display: flex; flex-direction: column; gap: 2px; text-align: left; padding: 16px 18px; border: 0; border-radius: 16px; background: rgba(255,255,255,.07); color: #fff; font: inherit; cursor: pointer }
  .health button:hover { background: rgba(255,255,255,.12) }
  @media (max-width: 760px) { .keys { display: none } .health { grid-template-columns: repeat(2, minmax(0, 1fr)) } }
  .health b { font-size: 28px; line-height: 34px; font-weight: 700 }
  .set b { display: block; font-size: 16px; line-height: 22px; font-weight: 500 }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 10px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
</style>
