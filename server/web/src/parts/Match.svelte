<script lang="ts">
  // One song and what was found for it: listen, compare, tick what to use, or search again.
  import { untrack } from 'svelte'
  import { clock, post, type Change, type Review, type Song } from '../api'
  import { notes, over, renamed, trying, undo } from '../state.svelte'
  import { keys } from '../keys'
  import Cover from './Cover.svelte'
  import Compare from './Compare.svelte'
  import Icon from './Icon.svelte'
  import Tag from './Tag.svelte'
  import { giveCover, hasCover } from '../covers'
  import Listen from './Listen.svelte'
  let { v, changed, covers = false, move }: { v: Review; changed: (next?: Review) => unknown; covers?: boolean; move?: (by: number) => void } = $props()
  let listen = $state<ReturnType<typeof Listen>>()

  const names: Record<string, string> = { title: 'Title', artist: 'Artists', album: 'Album', albumArtist: 'Album artist', year: 'Year', genre: 'Genre' }
  let pick = $state(0), busy = $state(false), error = $state(''), searching = $state(false), q = $state(''), every = $state(false)
  let ticked = $state<Record<string, boolean>>({})
  const c = $derived(v.found[pick] ?? v.found[0])
  // Only another answer starts the card again: the list is read anew while Grooly is still looking.
  const sig = $derived(v.id + v.state + JSON.stringify(v.found))
  $effect(() => { sig; untrack(() => { pick = 0; ticked = {}; error = ''; searching = false; every = false; q = v.query }) })
  // A cover is offered with the album it belongs to, and ticked only where the song has none.
  let has = $state<boolean | null>(null), coverOn = $state<boolean | null>(null)
  $effect(() => { sig; pick; untrack(() => { coverOn = null }) })
  $effect(() => { const id = v.id; hasCover(id).then((x) => (has = x)) })
  const on = (f: string) => ticked[f] ?? !!c?.changes.some((d) => d.field === f && (d.missing || (v.replace && !d.yours)))
  const chosen = $derived(c?.changes.filter((d) => on(d.field)).map((d) => d.field) ?? [])
  const withCover = $derived(covers && !!c?.group && has !== null && (!c.changes.some((d) => d.field === 'album') || on('album')))
  const takeCover = $derived(withCover && (coverOn ?? !has))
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
  const rows = $derived([
    ...(c?.changes.map((d) => ({ key: d.field, label: names[d.field], now: d.now, to: d.to, on: on(d.field), note: d.yours ? 'you typed this' : undefined })) ?? []),
    ...(withCover ? [{ key: 'cover', label: 'Cover', now: has ? 'from the file (kept)' : 'none', to: 'from Cover Art Archive', on: takeCover, src: `/api/v1/found/${v.id}/cover?pick=${pick}` }] : []),
  ])
  const count = $derived(chosen.length + (takeCover ? 1 : 0))
  async function use() {
    if (busy || !count) return
    busy = true
    const group = c.group!, cover = takeCover
    const r = chosen.length ? await trying(() => post<Change>('/found/take', { takes: [{ id: v.id, pick, fields: chosen }] })) : null
    if (r || !chosen.length) {
      if (cover) await giveCover(v.id, group)
      if (!chosen.length) await trying(() => post('/found/pass', { ids: [v.id], never: false }))
      await renamed()
      if (r && r.id !== '0') notes.say(cover ? 'Details and cover saved' : 'Details saved', { label: 'Undo', run: () => undo(r.id) })
      else if (cover) notes.say('Cover saved')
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
<!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions -->
<article class="panel" tabindex="0" aria-label="{v.title}, {v.artist}" onkeydown={(e) => keys(e, { play: () => listen?.toggle(), apply: use, skip: () => pass(false), move })}>
  <div class="who">
    <div class="pic"><Cover id={v.albumId} size="100%" /></div>
    <div style="min-width:0">
      <b class="name">{v.title}</b>
      <span class="small soft">{v.artist} · {v.album}</span>
      <span class="small soft">{file} · {clock(v.ms)}</span>
      <Tag state={v.state} />
    </div>
  </div>
  {#key v.id}<Listen bind:this={listen} id={v.id} ms={v.ms} pick={c ? pick : null} match={c?.ms ?? 0} />{/key}

  {#if !c}
    <p class="soft">Which song is this? Type it with its singer, film or album, or paste a YouTube or Spotify link.</p>
  {:else}
    {#if why}<p class="why small"><Icon name="alert" size={18} />{why}</p>{/if}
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
        </label>
      {/each}
      {#if v.found.length > 3 && !every && pick <= 2}<div><button type="button" class="f" onclick={() => (every = true)}>Show {v.found.length - 3} more</button></div>{/if}
    </fieldset>
    {#if rows.length}<Compare {rows} set={(k, x) => (k === 'cover' ? (coverOn = x) : (ticked[k] = x))} />
    {:else}<p class="soft">This says the same as what you have.</p>{/if}
  {/if}

  {#if searching || !c}
    <form class="row search" onsubmit={search}>
      <input class="in" aria-label="Search for this song" placeholder="Song, singer, film or album, or a link" maxlength="500" bind:value={q}>
      <button class="p solid" disabled={busy || !q.trim()}>{busy ? 'Searching…' : 'Search'}</button>
    </form>
  {/if}
  {#if error}<p class="err" role="alert">{error}</p>{/if}

  <div class="actions">
    <div>
      <button type="button" class="f" disabled={busy} onclick={() => pass(false)}>{c ? 'Skip' : 'Leave it as it is'}</button>
      <button type="button" class="f" disabled={busy} onclick={() => pass(true)}>Never suggest this</button>
      <button type="button" class="f" disabled={busy} onclick={byHand}>Edit by hand</button>
    </div>
    <div>
      {#if c}<button type="button" class="f" aria-expanded={searching} onclick={() => (searching = !searching)}>Search again</button>{/if}
      {#if rows.length}<button type="button" class="f solid" disabled={busy || !count} onclick={use}>Apply {count === 1 ? '1 detail' : `${count} details`}</button>{/if}
    </div>
  </div>
</article>

<style>
  article { display: flex; flex-direction: column; gap: 14px; min-width: 0 }
  .who { display: flex; gap: 14px; align-items: center }
  .pic { width: 96px; flex: none }
  .name { font-size: 22px; line-height: 28px; font-weight: 700 }
  .why { display: flex; gap: 10px; align-items: center; padding: 10px 14px; border-radius: 10px; background: rgba(255,190,80,.13); color: #ffe2b0 }
  .actions { display: flex; flex-wrap: wrap; gap: 10px; justify-content: space-between }
  .actions > div { display: flex; flex-wrap: wrap; gap: 10px }
  .who b, .who span, .option b, .option span span { display: block; overflow-wrap: anywhere }
  b { font-weight: 500; font-size: 16px; line-height: 22px }
  b .soft { display: inline; font-weight: 400 }
  .option b .soft { display: inline }
  fieldset { border: 0; margin: 0; padding: 0; min-width: 0; display: flex; flex-direction: column; gap: 6px }
  legend { padding: 0 0 6px }
  .option { display: flex; gap: 12px; align-items: flex-start; padding: 10px 12px; border-radius: 12px; border: 1px solid rgba(255,255,255,.14); cursor: pointer }
  .option.picked { border-color: #fff }
  input[type=radio] { width: 20px; height: 20px; accent-color: #fff; flex: none; margin: 1px 0 0 }
  .search { gap: 10px; flex-wrap: nowrap }
  .marks { display: flex !important; flex-wrap: wrap; gap: 6px; margin-top: 4px }
  .marks:empty { display: none !important }
  i { font-style: normal; font-size: 12px; font-weight: 500; line-height: 16px; padding: 2px 8px; border-radius: 9px; background: rgba(255,255,255,.1); color: #c4c4c4 }
  i.good { color: #8fe3a5 }
  i.bad { color: #ffb4a9 }
  .search .in { flex: 1; min-width: 0 }
  @media (max-width: 760px) { .pic { width: 64px } .name { font-size: 18px; line-height: 24px } }
</style>
