<script lang="ts">
  // Looking up what songs lack, and reviewing what was found.
  import { del, get, many, post, put, type Change, type Health, type Review } from '../api'
  import { notes, over, renamed, trying, undo } from '../state.svelte'
  import type { Look } from './Tidy.svelte'
  import Match from './Match.svelte'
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
  const lacks = $derived(v ? ([['No artist', v.health.unknown], ['No year', v.health.noYear], ['Guessed from file or folder', v.health.guessed]] as const) : [])
  const tabs = $derived(v ? ([['check', 'To check', v.health.check], ['sure', 'Sure', v.health.sure], ['none', 'Not found', v.health.none]] as const) : [])
  const status = $derived(!v ? '' : v.run.running ? `Looking: ${v.run.done.toLocaleString('en')} of ${v.run.all.toLocaleString('en')}, ${v.run.found.toLocaleString('en')} to see` : v.run.problem ? 'Stopped early' : v.health.waiting ? `${many(v.health.waiting, 'song')} still to look up` : 'Everything has been looked up')
</script>

{#if v && v.health.songs}
  <ul class="health" aria-label="Library health">
    <li><b>{v.health.songs.toLocaleString('en')}</b><span class="small soft">Songs</span></li>
    {#each lacks as [t, n]}<li><b>{n.toLocaleString('en')}</b><span class="small soft">{t}</span></li>{/each}
  </ul>
{/if}

<Names>
<section class="sec"><h2>Missing details</h2>
  {#if error}<p class="err" role="alert">{error}</p><div><button type="button" class="f" onclick={load}>Try again</button></div>
  {:else if !v}<p class="soft" role="status">Loading…</p>
  {:else}
    <div>
      <Switch title="Find missing details online" sub="Sends the names of songs that lack details to musicbrainz.org and lrclib.net, and what you type when you search. Your files are not changed." on={v.on} set={(x) => set({ onlineDetails: x })} />
      {#if v.on}
        <Switch title="Fill in sure matches for new music" sub="Songs that were already here always wait for you." on={v.fill} set={(x) => set({ fillSure: x })} />
        <Switch title="Also ask Apple’s music search" sub="It finds more, also misspelt or Hindi titles. Apple’s terms keep its results for promoting its store, so decide whether your use fits." on={v.apple} set={(x) => set({ askApple: x })} />
        <div class="set"><span style="flex:1;min-width:0" role="status"><b>{status}</b><span class="small soft cut" style="display:block">{v.run.running ? v.run.album || 'You can leave this page.' : v.run.problem || 'About one song a second, so a large library takes a while.'}</span>{#if v.run.running && v.run.all}<span class="track"><span style="width:{(100 * v.run.done) / v.run.all}%"></span></span>{/if}</span>
          {#if v.run.running}<button type="button" class="f" disabled={busy} onclick={() => run(() => del('/found/run'))}>Stop</button>{:else}<button type="button" class="f" disabled={busy || !v.health.waiting} onclick={() => run(() => post('/found/run'))}>Carry on</button>{/if}</div>
      {/if}
    </div>
    {#if v.health.check || v.health.sure || v.health.none}
      <div class="tabs" role="group" aria-label="What was found">{#each tabs as [k, t, n]}<button type="button" class="f" aria-pressed={(tab || 'check') === k} onclick={() => { tab = k; shown = 8 }}>{t} {n}</button>{/each}</div>
      {#if (tab || 'check') === 'sure' && v.songs.length}
        <div class="row" style="justify-content:space-between"><p class="soft">Two services agree, or the album matches your file. Only empty details are filled.</p><button type="button" class="p solid" style="padding:0 22px" disabled={busy} onclick={all}>Fill in all {v.health.sure.toLocaleString('en')}</button></div>
      {/if}
      {#each v.songs.slice(0, shown) as s (s.id)}<Match v={s} changed={load} />{:else}<p class="soft">Nothing here.</p>{/each}
      {#if v.songs.length > shown}<div><button type="button" class="p" style="padding:0 22px" onclick={() => (shown += 20)}>Show more ({v.songs.length - shown} left)</button></div>{/if}
    {/if}
  {/if}
</section>
</Names>

<style>
  .health { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fit, minmax(140px, 1fr)); gap: 12px }
  .health li { display: flex; flex-direction: column; gap: 2px; padding: 16px 18px; border-radius: 16px; background: rgba(255,255,255,.07) }
  .health b { font-size: 28px; line-height: 34px; font-weight: 700 }
  .set b { display: block; font-size: 16px; line-height: 22px; font-weight: 500 }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 10px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
</style>
