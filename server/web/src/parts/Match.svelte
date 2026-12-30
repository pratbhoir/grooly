<script lang="ts">
  // One song and what was found for it: listen, compare, tick what to use, or search again.
  import { clock, post, type Change, type Review, type Song } from '../api'
  import { notes, over, renamed, trying, undo } from '../state.svelte'
  import { keys } from '../keys'
  import Cover from './Cover.svelte'
  import Listen from './Listen.svelte'
  let { v, changed, covers = false }: { v: Review; changed: (next?: Review) => unknown; covers?: boolean } = $props()
  let listen = $state<ReturnType<typeof Listen>>()

  const names: Record<string, string> = { title: 'Title', artist: 'Artists', album: 'Album', albumArtist: 'Album artist', year: 'Year', genre: 'Genre' }
  let pick = $state(0), busy = $state(false), error = $state(''), searching = $state(false), q = $state(''), every = $state(false)
  let ticked = $state<Record<string, boolean>>({})
  const c = $derived(v.found[pick] ?? v.found[0])
  $effect(() => { v; pick = 0; ticked = {}; error = ''; searching = false; every = false; q = v.query })
  const on = (f: string) => ticked[f] ?? !!c?.changes.some((d) => d.field === f && (d.missing || (v.replace && !d.yours)))
  const chosen = $derived(c?.changes.filter((d) => on(d.field)).map((d) => d.field) ?? [])
  const file = $derived(v.path.split(/[\\/]/).slice(-2).join('/'))
  const length = (off: number, ms: number) => !ms ? 'length not given' : Math.abs(off) <= 3000 ? `${clock(ms)}, same length` : `${clock(ms)}, ${Math.round(Math.abs(off) / 1000)} s ${off > 0 ? 'longer' : 'shorter'}`
  const about = (x: (typeof v.found)[number]) => [x.album, x.year || ''].filter(Boolean).join(' · ')

  // Why a person is asked, in one sentence.
  const why = $derived.by(() => {
    if (!c) return ''
    if (v.artist === 'Unknown artist') return 'Your file does not name a singer, so check by ear.'
    if (v.found.every((x) => !x.ms || Math.abs(x.off) > 3000)) return 'None is the same length as your file.'
    if (new Set(v.found.slice(0, 3).map((x) => x.album.toLowerCase())).size > 1) return 'More than one album has this song.'
    if (c.sources.length < 2) return 'Only one service knows this one.'
    return ''
  })
  async function byHand() {
    const l = await trying(() => post<Song[]>('/songs/these', { ids: [v.id] }))
    if (l?.length) over.edit = l
  }
  async function use() {
    if (busy || !chosen.length) return
    busy = true
    const r = await trying(() => post<Change>('/found/take', { takes: [{ id: v.id, pick, fields: chosen }] }))
    if (r) {
      await renamed()
      if (r.id !== '0') notes.say('Details saved', { label: 'Undo', run: () => undo(r.id) })
      await changed()
    }
    busy = false
  }
  async function pass(never: boolean) {
    busy = true
    if (await trying(() => post('/found/pass', { ids: [v.id], never }))) await changed()
    busy = false
  }
  async function search(e: SubmitEvent) {
    e.preventDefault()
    busy = true
    error = ''
    try { await changed(await post<Review>(`/found/${v.id}/search`, { q })) } catch (x) { error = (x as Error).message }
    busy = false
  }
</script>

<!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions -->
<article class="panel" tabindex="0" aria-label="{v.title}, {v.artist}" onkeydown={(e) => keys(e, { play: () => listen?.toggle(), apply: use, skip: () => pass(false) })}>
  <div class="who">
    <div class="pic"><Cover id={v.albumId} size={56} /></div>
    <div style="min-width:0">
      <b>{v.title}</b>
      <span class="small soft">{v.artist} · {v.album}</span>
      <span class="small soft">{file} · {clock(v.ms)}</span>
    </div>
  </div>
  <Listen bind:this={listen} id={v.id} ms={v.ms} pick={c ? pick : null} />

  {#if !c}
    <p class="soft">Nothing was found. Type the name below, with a singer, film or album, or paste a YouTube or Spotify link.</p>
  {:else}
    {#if why}<p class="small soft">{why}</p>{/if}
    <fieldset>
      <legend class="small soft">{v.found.length > 1 ? 'Which one is it?' : 'Suggestion'}</legend>
      {#each v.found.slice(0, every || pick > 2 ? v.found.length : 3) as x, i (i)}
        <label class="option" class:picked={pick === i}>
          <input type="radio" name="pick-{v.id}" class:hid={v.found.length < 2} checked={pick === i} onchange={() => { pick = i; ticked = {} }}>
          <span style="min-width:0">
            <b>{x.title} <span class="soft">· {x.artists.join(', ')}</span></b>
            <span class="small soft">{about(x) || 'No album given'} · {length(x.off, x.ms)} · {x.sources.join(' and ')}</span>
            <span class="marks">{#if x.ms && Math.abs(x.off) <= 3000}<i class="good">Same length</i>{/if}{#if x.sources.length > 1}<i class="good">Sources agree</i>{/if}{#if x.kind === 'compilation'}<i>Compilation</i>{/if}{#if x.ms && Math.abs(x.off) > 20000}<i class="bad">Likely not yours</i>{/if}</span>
          </span>
          {#if covers && x.group && pick === i}<img class="art" alt="Suggested cover" src="/api/v1/found/{v.id}/cover?pick={i}" onload={(e) => (e.currentTarget as HTMLElement).classList.add('here')} onerror={(e) => (e.currentTarget as HTMLElement).remove()}>{/if}
        </label>
      {/each}
      {#if v.found.length > 3 && !every && pick <= 2}<div><button type="button" class="f" onclick={() => (every = true)}>Show {v.found.length - 3} more</button></div>{/if}
    </fieldset>
    {#if c.changes.length}
      <ul>
        {#each c.changes as d (d.field)}
          <li><label>
            <input type="checkbox" checked={on(d.field)} onchange={(e) => (ticked[d.field] = e.currentTarget.checked)}>
            <span class="line"><span class="small soft">{names[d.field]}</span><span class="was">{d.now || 'Not set'}{#if d.yours}<span class="small"> (you typed this)</span>{/if}</span><span aria-hidden="true" class="soft">→</span><span class="hid">becomes</span><span class="new">{d.to}</span></span>
          </label></li>
        {/each}
      </ul>
    {:else}<p class="soft">This says the same as what you have.</p>{/if}
  {/if}

  {#if searching || !c}
    <form class="row search" onsubmit={search}>
      <input class="in" aria-label="Search for this song" placeholder="Song, singer, film or album, or a link" maxlength="500" bind:value={q}>
      <button class="p solid" disabled={busy || !q.trim()}>{busy ? 'Searching…' : 'Search'}</button>
    </form>
  {/if}
  {#if error}<p class="err" role="alert">{error}</p>{/if}

  <div class="row" style="gap:10px">
    {#if c?.changes.length}<button type="button" class="f solid" disabled={busy || !chosen.length} onclick={use}>Use {chosen.length === 1 ? '1 detail' : `${chosen.length} details`}</button>{/if}
    {#if c}<button type="button" class="f" aria-expanded={searching} onclick={() => (searching = !searching)}>Not it? Search</button>{/if}
    <button type="button" class="f" disabled={busy} onclick={byHand}>Type it myself</button>
    <button type="button" class="f" disabled={busy} onclick={() => pass(false)}>Leave as it is</button>
    <button type="button" class="f" disabled={busy} onclick={() => pass(true)}>Don’t ask again</button>
  </div>
</article>

<style>
  article { display: flex; flex-direction: column; gap: 14px; min-width: 0 }
  .who { display: flex; gap: 14px; align-items: center }
  .pic { width: 56px; flex: none }
  .who b, .who span, .option b, .option span span { display: block; overflow-wrap: anywhere }
  b { font-weight: 500; font-size: 16px; line-height: 22px }
  b .soft { display: inline; font-weight: 400 }
  .option b .soft { display: inline }
  fieldset { border: 0; margin: 0; padding: 0; min-width: 0; display: flex; flex-direction: column; gap: 6px }
  legend { padding: 0 0 6px }
  .option { display: flex; gap: 12px; align-items: flex-start; padding: 10px 12px; border-radius: 12px; border: 1px solid rgba(255,255,255,.14); cursor: pointer }
  .option.picked { border-color: #fff }
  ul { list-style: none; margin: 0; padding: 0 }
  li + li { border-top: 1px solid rgba(255,255,255,.12) }
  li label { display: flex; gap: 12px; align-items: flex-start; padding: 10px 0; cursor: pointer }
  input[type=radio], input[type=checkbox] { width: 20px; height: 20px; accent-color: #fff; flex: none; margin: 1px 0 0 }
  .line { display: grid; grid-template-columns: 96px minmax(0, 1fr) auto minmax(0, 1fr); gap: 10px; align-items: baseline; overflow-wrap: anywhere; flex: 1; min-width: 0 }
  .was { color: #b3b3b3 }
  .new { color: #8fe3a5; font-weight: 500 }
  input:not(:checked) + .line .new { color: #b3b3b3; font-weight: 400 }
  .search { gap: 10px; flex-wrap: nowrap }
  .marks { display: flex !important; flex-wrap: wrap; gap: 6px; margin-top: 4px }
  .marks:empty { display: none !important }
  i { font-style: normal; font-size: 12px; font-weight: 500; line-height: 16px; padding: 2px 8px; border-radius: 9px; background: rgba(255,255,255,.1); color: #c4c4c4 }
  i.good { color: #8fe3a5 }
  i.bad { color: #ffb4a9 }
  .art { width: 56px; height: 56px; border-radius: 8px; object-fit: cover; flex: none; margin-left: auto; display: none }
  .art:global(.here) { display: block }
  .search .in { flex: 1; min-width: 0 }
  @media (max-width: 760px) { .line { grid-template-columns: minmax(0, 1fr); gap: 2px } .line > [aria-hidden] { display: none } }
</style>
