<script lang="ts">
  // Going through what was found: the list on one side, the one being looked at on the other.
  import { tick } from 'svelte'
  import { many, post, type Change, type Health, type Review } from '../api'
  import { grouped, type Group } from '../albums'
  import { notes, renamed, trying, undo } from '../state.svelte'
  import AlbumMatch from './AlbumMatch.svelte'
  import Cover from './Cover.svelte'
  import Match from './Match.svelte'
  import Tag from './Tag.svelte'

  export type State = 'check' | 'sure' | 'none'
  let { songs, health, tab = $bindable(), covers, changed }: { songs: Review[]; health: Health; tab: State; covers: boolean; changed: () => unknown } = $props()

  const key = (x: Group | Review) => ('options' in x ? 'g' + x.id : x.id)
  const items = $derived(grouped(songs))
  let sel = $state(''), last = 0, shown = $state(30), busy = $state(false)
  const at = $derived.by(() => { const i = items.findIndex((x) => key(x) === sel); return i >= 0 ? i : Math.min(last, items.length - 1) })
  const current = $derived(items[at])
  // Once something is dealt with, the one that took its place is shown.
  $effect(() => { last = Math.max(0, at); if (current && key(current) !== sel) sel = key(current) })
  // The next one starts at its top, also when the last one had been scrolled to its end.
  let side = $state<HTMLElement>()
  const which = $derived(current ? key(current) : '')
  $effect(() => { which; if (side && side.getBoundingClientRect().top < 0) side.scrollIntoView({ block: 'start' }) })
  async function move(by: number) {
    const x = items[at + by]
    if (!x) return
    sel = key(x)
    if (at + 1 > shown) shown += 30
    await tick()
    document.querySelector<HTMLElement>('.detail > article')?.focus()
    document.querySelector<HTMLElement>('.items [aria-current]')?.scrollIntoView({ block: 'nearest' })
  }
  async function all() {
    busy = true
    const r = await trying(() => post<Change>('/found/sure'))
    if (r) {
      await renamed()
      if (r.id !== '0') notes.say(`Filled in ${many(r.songs, 'song')}`, { label: 'Undo', run: () => undo(r.id) })
    }
    await changed()
    busy = false
  }
  const tabs = $derived([['check', 'Check', health.check], ['sure', 'Sure', health.sure], ['none', 'Not found', health.none]] as const)
</script>

<div class="review">
  <div class="panel list">
    <div class="tabs" role="group" aria-label="What was found">{#each tabs as [k, t, n]}<button type="button" class="f" aria-pressed={tab === k} onclick={() => { tab = k; sel = ''; last = 0; shown = 30 }}>{t} {n.toLocaleString('en')}</button>{/each}</div>
    {#if tab === 'sure' && songs.length}
      <p class="small soft">Two services agree, or the album matches your file. Only empty details are filled.</p>
      <button type="button" class="f solid" disabled={busy} onclick={all}>Fill in all {health.sure.toLocaleString('en')}</button>
    {/if}
    <ul class="items">
      {#each items.slice(0, shown) as x (key(x))}
        {@const g = 'options' in x}
        <li><button type="button" aria-current={key(x) === sel ? 'true' : undefined} onclick={() => (sel = key(x))}>
          <span class="pic"><Cover id={g ? x.id : x.albumId} size={48} /></span>
          <span class="words"><b class="cut">{g ? x.songs[0].album : x.title}</b><span class="small soft cut">{g ? `Album · ${many(x.songs.length, 'song')}` : `1 song · ${x.artist}`}</span></span>
          <Tag state={tab} />
        </button></li>
      {/each}
    </ul>
    {#if items.length > shown}<button type="button" class="f" onclick={() => (shown += 100)}>{(items.length - shown).toLocaleString('en')} more</button>{/if}
  </div>

  <div class="main-side" bind:this={side}>
    {#if current}
      <div class="pager row"><button type="button" class="f" disabled={at <= 0} onclick={() => move(-1)}>Previous</button><span class="small soft">Review {at + 1} of {items.length}</span><button type="button" class="f" disabled={at >= items.length - 1} onclick={() => move(1)}>Next</button></div>
      <div class="detail">
        {#key key(current)}
          {#if 'options' in current}<AlbumMatch v={current} {changed} {covers} {move} />{:else}<Match v={current} {changed} {covers} {move} />{/if}
        {/key}
      </div>
      <p class="small soft keys">With the card selected: Space plays, ↑ ↓ move, Enter applies, S skips. Listening here does not count as a play.</p>
    {:else}
      <div class="panel empty">{tab === 'check' ? 'Nothing is waiting to be checked.' : tab === 'sure' ? 'No sure matches are waiting.' : 'Nothing is in this list.'}</div>
    {/if}
  </div>
</div>

<style>
  .review { display: grid; grid-template-columns: minmax(280px, 376px) minmax(0, 1fr); gap: 16px; align-items: start }
  .list { display: flex; flex-direction: column; gap: 10px; padding: 14px; min-width: 0; position: sticky; top: 16px; max-height: calc(100vh - 140px) }
  .tabs { gap: 8px }
  .items { list-style: none; margin: 0; padding: 0; overflow-y: auto; min-height: 0; display: flex; flex-direction: column; gap: 4px }
  .items button { width: 100%; display: flex; align-items: center; gap: 12px; padding: 8px; border: 0; border-radius: 12px; background: none; color: #fff; font: inherit; text-align: left; cursor: pointer }
  .items button:hover { background: rgba(255,255,255,.07) }
  .items button[aria-current] { background: rgba(255,255,255,.14) }
  .pic { width: 48px; flex: none }
  .words { flex: 1; min-width: 0 }
  .words b, .words span { display: block }
  b { font-weight: 500; font-size: 15px; line-height: 20px }
  .main-side { scroll-margin-top: 16px; display: flex; flex-direction: column; gap: 10px; min-width: 0 }
  .pager { display: none; justify-content: space-between; flex-wrap: nowrap }
  .empty { padding: 40px 20px }
  @media (max-width: 900px) {
    .review { grid-template-columns: minmax(0, 1fr) }
    .list { position: static; max-height: none }
    .items, .list > button:last-child:not(.solid), .keys { display: none }
    .pager { display: flex }
  }
</style>
