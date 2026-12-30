<script lang="ts">
  // Going through what was found: the list on one side, the one being looked at on the other.
  import { tick } from 'svelte'
  import { many, post, type Change, type Health, type Review } from '../api'
  import { grouped, type Group } from '../albums'
  import { notes, over, renamed, trying, undo } from '../state.svelte'
  import AlbumMatch from './AlbumMatch.svelte'
  import Cover from './Cover.svelte'
  import Match from './Match.svelte'
  import { pass } from '../passing'
  import Icon from './Icon.svelte'
  import Skipped from './Skipped.svelte'
  import Tag from './Tag.svelte'

  export type State = 'check' | 'sure' | 'none' | 'skipped'
  // songs is null while the list of another tab is on its way.
  let { songs: given, health, tab = $bindable(), covers, quiet, changed }: { songs: Review[] | null; health: Health; tab: State; covers: boolean; quiet: string[]; changed: () => unknown } = $props()
  const songs = $derived(given ?? [])

  const key = (x: Group | Review) => ('options' in x ? 'g' + x.id : x.id)
  const items = $derived(tab === 'skipped' ? [] : grouped(songs))
  let sel = $state(''), last = 0, shown = $state(30), busy = $state(false)
  const at = $derived.by(() => { const i = items.findIndex((x) => key(x) === sel); return i >= 0 ? i : Math.min(last, items.length - 1) })
  const current = $derived(items[at])
  // Once something is dealt with, the one that took its place is shown.
  $effect(() => { last = Math.max(0, at); if (current && key(current) !== sel) sel = key(current) })
  // The next one starts at its top, also when the last one had been scrolled to its end.
  let side = $state<HTMLElement>()
  const which = $derived(current ? key(current) : '')
  $effect(() => { which; if (side && side.getBoundingClientRect().top < 0) side.scrollIntoView({ block: 'start' }) })
  // The keys go on working on the next card when the one that had them is gone.
  let before = ''
  $effect(() => {
    if (before && which && which !== before && document.activeElement === document.body) side?.querySelector<HTMLElement>('.detail > article')?.focus({ preventScroll: true })
    before = which
  })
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

  // Choosing several to pass over. A row for an album stands for all its songs.
  let picking = $state(false), marked = $state<Record<string, boolean>>({})
  const of = (x: Group | Review) => ('options' in x ? x.songs.map((s) => s.id) : [x.id])
  const chosen = $derived(songs.filter((s) => marked[s.id]).map((s) => s.id))
  const mark = (ids: string[], on: boolean) => (marked = { ...marked, ...Object.fromEntries(ids.map((id) => [id, on])) })
  const stop = () => { picking = false; marked = {} }
  async function drop(never: boolean) {
    busy = true
    const one = songs.find((s) => s.id === chosen[0])
    if (await pass(chosen, never, one?.title)) { stop(); await changed() }
    busy = false
  }
  const tag = (x: Group | Review) => (tab === 'check' && ('options' in x ? x.songs.every((s) => s.unlikely) : x.unlikely) ? 'unlikely' : tab)
  const total = $derived(health[tab])
  const tabs = $derived([['check', 'Check', health.check], ['sure', 'Sure', health.sure], ['none', 'Not found', health.none], ['skipped', 'Skipped', health.skipped]] as const)
</script>

<div class="review" class:wide={tab === 'skipped'}>
  <div class="panel list">
    <div class="tabs" role="group" aria-label="What was found">{#each tabs as [k, t, n]}<button type="button" class="f" aria-pressed={tab === k} onclick={() => { tab = k; sel = ''; last = 0; shown = 30; stop() }}>{t} {n.toLocaleString('en')}</button>{/each}</div>
    {#if tab === 'skipped'}
      {#if given}<Skipped {songs} all={health.skipped} {quiet} />{:else}<p class="soft" role="status">Loading…</p>{/if}
    {:else if songs.length}
      <div class="tools">
        {#if picking}
          <label class="every"><input type="checkbox" checked={chosen.length === songs.length} indeterminate={chosen.length > 0 && chosen.length < songs.length} onchange={(e) => mark(songs.map((s) => s.id), e.currentTarget.checked)}><span>{chosen.length ? `${chosen.length.toLocaleString('en')} chosen` : 'Choose all'}</span></label>
          <button type="button" class="f" class:solid={chosen.length > 0} disabled={busy || !chosen.length} onclick={() => drop(false)}>Skip {chosen.length || ''}</button>
          <button type="button" class="f" disabled={busy || !chosen.length} title="Put them aside and keep them out of later searches" onclick={() => drop(true)}>Never</button>
          <button type="button" class="i" style="width:44px;height:44px" aria-label="Stop choosing" onclick={stop}><Icon name="x" size={20} /></button>
        {:else}
          <span class="small soft every">{many(total, 'song')}</span>
          <button type="button" class="f" onclick={() => (picking = true)}>Select</button>
          <button type="button" class="f with" onclick={() => (over.clean = true)}><Icon name="broom" size={18} />Clean up</button>
        {/if}
      </div>
    {/if}
    {#if tab === 'sure' && songs.length}
      <p class="small soft">Two services agree, or the album matches your file. Only empty details are filled.</p>
      <button type="button" class="f solid" disabled={busy} onclick={all}>Fill in all {health.sure.toLocaleString('en')}</button>
    {/if}
    <ul class="items">
      {#each items.slice(0, shown) as x (key(x))}
        {@const g = 'options' in x}
        <li>{#snippet face()}
          <span class="pic"><Cover id={g ? x.id : x.albumId} size={48} /></span>
          <span class="words"><b class="cut">{g ? x.songs[0].album : x.title}</b><span class="small soft cut">{g ? `Album · ${many(x.songs.length, 'song')}` : `1 song · ${x.artist}`}</span></span>
          <Tag state={tag(x)} />
        {/snippet}
        {#if picking}{@const ids = of(x)}{@const n = ids.filter((id) => marked[id]).length}
          <label class="line"><input type="checkbox" checked={n === ids.length} indeterminate={n > 0 && n < ids.length} onchange={(e) => mark(ids, e.currentTarget.checked)}>{@render face()}</label>
        {:else}<button type="button" class="line" aria-current={key(x) === sel ? 'true' : undefined} onclick={() => (sel = key(x))}>{@render face()}</button>{/if}</li>
      {/each}
    </ul>
    {#if items.length > shown}<button type="button" class="f" onclick={() => (shown += 100)}>{(items.length - shown).toLocaleString('en')} more</button>{/if}
    {#if tab !== 'skipped' && total > songs.length && given}<p class="small soft">The first {songs.length.toLocaleString('en')} are listed. More follow as you go.</p>{/if}
  </div>

  {#if tab !== 'skipped'}<div class="main-side" bind:this={side}>
    {#if current}
      <div class="pager row"><button type="button" class="f" disabled={at <= 0} onclick={() => move(-1)}>Previous</button><span class="small soft">Review {at + 1} of {items.length}</span><button type="button" class="f" disabled={at >= items.length - 1} onclick={() => move(1)}>Next</button></div>
      <div class="detail">
        {#key key(current)}
          {#if 'options' in current}<AlbumMatch v={current} {changed} {covers} {move} />{:else}<Match v={current} {changed} {covers} {move} />{/if}
        {/key}
      </div>
      <p class="small soft keys">With the card selected: Space plays, ↑ ↓ move, Enter applies, S skips. Listening here does not count as a play.</p>
    {:else if !given}<div class="panel empty" role="status">Loading…</div>
    {:else}
      <div class="panel empty">{tab === 'check' ? 'Nothing is waiting to be checked.' : tab === 'sure' ? 'No sure matches are waiting.' : 'Nothing is in this list.'}</div>
    {/if}
  </div>{/if}
</div>

<style>
  .review { display: grid; grid-template-columns: minmax(300px, 420px) minmax(0, 1fr); gap: 16px; align-items: start }
  .review.wide { grid-template-columns: minmax(0, 1fr) }
  .review.wide .list { position: static; max-height: none; padding: 20px }
  .tools { display: flex; align-items: center; gap: 8px; min-height: 44px }
  .every { flex: 1; min-width: 0; display: flex; align-items: center; gap: 12px; padding-left: 8px }
  label { cursor: pointer }
  input { width: 20px; height: 20px; accent-color: #fff; margin: 0; flex: none }
  .with { display: inline-flex; align-items: center; gap: 8px }
  .list { margin: 0 !important; display: flex; flex-direction: column; gap: 10px; padding: 14px; min-width: 0; position: sticky; top: 16px; max-height: calc(100vh - 176px) }
  .tabs { gap: 6px }
  .tabs .f { padding: 0 12px }
  .items { list-style: none; margin: 0; padding: 0; overflow-y: auto; min-height: 0; display: flex; flex-direction: column; gap: 4px }
  .items .line { box-sizing: border-box; width: 100%; display: flex; align-items: center; gap: 12px; padding: 8px; border: 0; border-radius: 12px; background: none; color: #fff; font: inherit; text-align: left; cursor: pointer }
  .items .line:hover { background: rgba(255,255,255,.07) }
  .items .line[aria-current] { background: rgba(255,255,255,.14) }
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
    .items, .tools, .list > button:last-child:not(.solid), .keys { display: none }
    .pager { display: flex }
  }
</style>
